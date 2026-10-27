import XCTest
import SwiftUI
import AppKit
@testable import NotchIsland
import NotchIslandCore

/// 펼친 머리줄(PromptRow)의 '덮개 닫아도 안 자기' 해 버튼 — 켜짐/꺼짐과 무관하게 같은 자리에 있고, 모양·색으로만 구분된다.
@MainActor
final class LidAwakeHeadButtonTests: XCTestCase {
    private let rowWidth: CGFloat = 684
    private let pad: CGFloat = 2
    /// 줄 오른쪽 끝에서 [해 버튼 26] [간격 10] [닫기 26] 순서 — 렌더 이미지(패딩 포함) 기준 해 버튼의 가로 범위.
    private var lidColumns: Range<Int> {
        let end = Int(rowWidth + pad) - 26 - 10
        return (end - 26)..<end
    }

    func testButtonStaysInPlaceAndOnOffRenderDifferOnlyInsideTheButton() async throws {
        let controller = LidAwakeTestController()
        let model = try makeModel(controller)
        let noControl = try makeModel(nil)

        let off = try await settledPixels(model)
        let withoutButton = try await settledPixels(noControl)
        // 꺼짐일 때도 버튼이 그려진다 — 컨트롤러가 없는 모델(버튼 없음)과 버튼 자리 픽셀이 다르다.
        XCTAssertEqual(differingColumns(off, withoutButton).isEmpty, false, "꺼짐에도 해 버튼이 있어야 함")
        XCTAssertTrue(differingColumns(off, withoutButton).allSatisfy { lidColumns.contains($0) },
                      "꺼짐 버튼 유무는 버튼 자리 밖 픽셀을 바꾸면 안 됨: \(differingColumns(off, withoutButton))")

        model.toggleLidAwake()
        try await waitFor { model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
        let on = try await settledPixels(model)

        // 켜짐일 때도 버튼이 같은 자리에 남아 있다 — 버튼이 없는 모델과 비교해 버튼 자리에 그림이 있어야 한다(사라지면 0열).
        let onVsNone = differingColumns(on, withoutButton)
        XCTAssertGreaterThanOrEqual(onVsNone.count, 20, "켜짐에서 해 버튼이 사라짐: \(onVsNone.count)열")
        XCTAssertTrue(onVsNone.allSatisfy { lidColumns.contains($0) }, "켜짐 버튼이 자리 밖을 바꿈: \(onVsNone)")

        let diff = differingColumns(off, on)
        XCTAssertFalse(diff.isEmpty, "켜짐과 꺼짐의 머리줄 픽셀이 같음 — 상태 구분이 안 됨")
        XCTAssertTrue(diff.allSatisfy { lidColumns.contains($0) },
                      "켜짐/꺼짐 차이는 해 버튼 자리 안에만 있어야 함(범위 \(lidColumns), 실제 \(diff))")
        // 윤곽 -> 채움 + 굵은 주황 테두리라 버튼 가로 폭 대부분의 열이 바뀐다(아이콘 한 점만 달라진 게 아님).
        XCTAssertGreaterThanOrEqual(diff.count, 20, "버튼 테두리·채움까지 바뀌어야 함: \(diff.count)열")

        model.toggleLidAwake()
        try await waitFor { !model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
        let back = try await settledPixels(model)
        XCTAssertEqual(differingColumns(off, back), [], "끄면 꺼짐 모양으로 정확히 복원")
        model.stop()
        noControl.stop()
    }

    // MARK: - 도우미

    private func makeModel(_ controller: LidAwakeTestController?) throws -> IslandModel {
        let suite = "com.mighty.notch-island.tests.\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { d.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: d)
        settings.hoverExpand = false
        let model = IslandModel(settings: settings, sensors: nil, lidAwake: controller,
                                lidAwakeNow: { controller?.now ?? Date(timeIntervalSince1970: 1_000) })
        model.debugForceReduceMotion()
        return model
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("모델 작업이 완료되지 않음")
    }

    private func differingColumns(_ a: [Data], _ b: [Data]) -> [Int] {
        XCTAssertEqual(a.count, b.count, "이미지 폭이 다름")
        return zip(a, b).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
    }

    /// 프로세스에서 처음 그린 뒤 약 0.09초 동안은 SF Symbol 래스터가 임시 모양이다(LidAwakeFooterTests.settledHeadPixels 와 같은 사유).
    /// 같은 모델 상태를 50ms 간격으로 다시 그려 0.3초 동안 바뀌지 않으면 그 픽셀을 쓴다(상한 3초).
    private func settledPixels(_ model: IslandModel) async throws -> [Data] {
        let start = Date()
        var last = try rowPixels(model), stableSince = Date()
        while Date().timeIntervalSince(stableSince) < 0.3 {
            guard Date().timeIntervalSince(start) < 3 else {
                XCTFail("머리줄 렌더가 3초 안에 안정되지 않음"); return last
            }
            try await Task.sleep(nanoseconds: 50_000_000)
            let next = try rowPixels(model)
            if next != last { last = next; stableSince = Date() }
        }
        return last
    }

    private func rowPixels(_ model: IslandModel) throws -> [Data] {
        let view = PromptRow(model: model, t: .infinity)
            .frame(width: rowWidth, height: 32)
            .padding(pad)
            .background(Color.black)
        return try columns(view)
    }

    private func columns<V: View>(_ view: V) throws -> [Data] {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let cg = try XCTUnwrap(renderer.cgImage)
        var bytes = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: cg.width, height: cg.height,
            bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return (0..<cg.width).map { x in
            var column = Data()
            for y in 0..<cg.height { column.append(contentsOf: bytes[(y * cg.width + x) * 4..<(y * cg.width + x + 1) * 4]) }
            return column
        }
    }
}
