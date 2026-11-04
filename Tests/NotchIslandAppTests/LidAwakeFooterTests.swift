import XCTest
import SwiftUI
import AppKit
@testable import NotchIsland
import NotchIslandCore

@MainActor
final class LidAwakeFooterTests: XCTestCase {
    func testLidAwakePreservesOpenWingsAndExtentsForBothMemorySides() async throws {
        for job in [false, true] {
            let model = try makeHeadModel(job: job)
            defer { model.stop() }
            model.click(.head)
            XCTAssertTrue(model.phase.isOpen)
            XCTAssertEqual(model.memorySide, job ? .left : .right)
            XCTAssertEqual(model.job != nil, job)
            let before = model.layout

            model.toggleLidAwake()
            try await waitFor { model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }

            XCTAssertEqual(model.wings.open, before.wingsOpen, "덮개 토글은 펼침 날개 폭을 바꾸면 안 됨: job=\(job)")
            XCTAssertEqual(model.layout.openExtents.left, before.openExtents.left, "펼침 왼쪽 끝: job=\(job)")
            XCTAssertEqual(model.layout.openExtents.right, before.openExtents.right, "펼침 오른쪽 끝: job=\(job)")
            XCTAssertEqual(model.wings.collapsed.left - before.wingsCollapsed.left,
                           IslandModel.lidAwakeIconWidth + HeadSpacing.collapsed.slotGap)
            XCTAssertEqual(model.wings.collapsed.right, before.wingsCollapsed.right)

            model.toggleLidAwake()
            try await waitFor { !model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
            XCTAssertEqual(model.layout, before)
        }
    }

    func testOpenHeadPixelsStayIdenticalWhenLidAwakeIsToggled() async throws {
        for job in [false, true] {
            let model = try makeHeadModel(job: job)
            defer { model.stop() }
            model.click(.head)
            XCTAssertTrue(model.phase.isOpen)
            XCTAssertEqual(model.memorySide, job ? .left : .right)
            let before = try await settledHeadPixels(model)
            XCTAssertGreaterThan(before.filter { $0 != before[0] }.count, 20, "실제 머리줄 내용이 렌더되어야 함")

            model.toggleLidAwake()
            try await waitFor { model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
            let on = try await settledHeadPixels(model)
            XCTAssertEqual(on.count, before.count)
            XCTAssertEqual(zip(before, on).filter { $0 != $1 }.count, 0,
                           "펼침 머리줄에는 해 아이콘·추가 여백이 없어야 함: job=\(job)")

            model.toggleLidAwake()
            try await waitFor { !model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
            let after = try await settledHeadPixels(model)
            XCTAssertEqual(after.count, before.count)
            XCTAssertEqual(zip(before, after).filter { $0 != $1 }.count, 0, "끄면 펼침 머리줄 픽셀을 그대로 복원")
        }
    }

    func testOffFooterActionPreservesExistingWidthAndPixels() throws {
        for sensor in [nil, "fan 확인 중", "fan 100%", "fan 정지", "fan —"] as [String?] {
            let texts = PowerlineTexts(clk: "23:59:59", mem: "mem 127.9/128G ◆",
                                       disk: "disk 1960G 남음", sensor: sensor)
            let existing = PowerlineFooter.row(texts, sensorHelp: "", e: .infinity)
            let available = PowerlineFooter.row(texts, sensorHelp: "", e: .infinity, lidAction: {})
            let width = NSHostingView(rootView: existing).fittingSize.width
            XCTAssertEqual(NSHostingView(rootView: available).fittingSize.width, width)
            for renderedWidth in [width, 684] {
                let before = try columns(existing.frame(width: renderedWidth, height: 24).padding(2))
                let after = try columns(available.frame(width: renderedWidth, height: 24).padding(2))
                XCTAssertEqual(zip(before, after).filter { $0 != $1 }.count, 0,
                               "꺼짐 행은 제어기 유무와 무관하게 같은 픽셀이어야 함: \(sensor ?? "none")")
            }
        }
    }

    func testWidestFooterFitsWithOnCellAndOffAction() throws {
        var widest: CGFloat = 0
        for lid in [nil, "덮개"] as [String?] {
            for sensor in [nil, "fan 확인 중", "fan 100%", "fan 정지", "fan —"] as [String?] {
                for glyph in ["◇", "◈", "◆", "✓", "·"] {
                    let t = PowerlineTexts(clk: "23:59:59", mem: "mem 127.9/128G \(glyph)",
                                           disk: "disk 1960G 남음", sensor: sensor, lid: lid)
                    let row = PowerlineFooter.row(t, sensorHelp: "", e: .infinity, lidAction: {})
                    let width = NSHostingView(rootView: row).fittingSize.width
                    widest = max(widest, width)
                    XCTAssertLessThanOrEqual(width, 684, "lid=\(lid ?? "off"), sensor=\(sensor ?? "none"), width=\(width)")
                    // 자연 폭과 고정 폭의 좌우 픽셀은 같고 Spacer만 늘어나야 한다.
                    let natural = try columns(row.frame(width: width, height: 24).padding(2))
                    let fixed = try columns(row.frame(width: 684, height: 24).padding(2))
                    let prefix = zip(natural, fixed).prefix { $0 == $1 }.count
                    let suffix = zip(natural.reversed(), fixed.reversed()).prefix { $0 == $1 }.count
                    XCTAssertGreaterThanOrEqual(prefix + suffix, natural.count, "684pt에서 잘림·겹침: \(t)")
                }
            }
        }
        print("LidAwake footer maximum natural width = \(widest)pt")
    }

    func testCellFollowsModelAndCollapsedOffRenderingIsRestoredExactly() async throws {
        for job in [false, true] {
            let suite = "com.mighty.notch-island.tests.\(UUID().uuidString)"
            let d = UserDefaults(suiteName: suite)!
            defer { d.removePersistentDomain(forName: suite) }
            let settings = SettingsStore(defaults: d)
            settings.hoverExpand = false
            let controller = LidAwakeTestController()
            let model = IslandModel(settings: settings, sensors: nil, lidAwake: controller, lidAwakeNow: { controller.now })
            model.debugForceReduceMotion()
            if job { model.debugToggleCharging() }
            model.refreshMemorySide()
            let beforeLayout = model.layout
            // 프로세스에서 처음 그린 뒤 약 0.09초 동안은 SF Symbol(cpu·메모리·온도계) 래스터가 임시 모양이다 —
            // 모델을 건드리지 않고 같은 줄을 0.5초 뒤 다시 그리기만 해도 같은 13열이 바뀌고, 그 뒤 3초간은 변하지 않는다
            // (2026-10-27 진단). 덮개 토글과 무관한 렌더 환경 차이라 기준 픽셀은 렌더가 안정된 뒤에 잰다.
            let before = try await settledHeadPixels(model)
            XCTAssertNil(PowerlineTexts(model: model).lid)
            model.toggleLidAwake()
            try await waitFor { model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
            XCTAssertEqual(PowerlineTexts(model: model).lid, "덮개")
            XCTAssertEqual(model.wings.collapsed.left - beforeLayout.wingsCollapsed.left,
                           IslandModel.lidAwakeIconWidth + HeadSpacing.collapsed.slotGap)
            XCTAssertEqual(model.wings.collapsed.right, beforeLayout.wingsCollapsed.right)
            XCTAssertNotEqual(try headPixels(model), before, "접힘에도 켜짐 아이콘이 보여야 함")
            model.toggleLidAwake()
            try await waitFor { !model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
            XCTAssertNil(PowerlineTexts(model: model).lid)
            XCTAssertEqual(model.layout, beforeLayout)
            XCTAssertEqual(try headPixels(model), before, "꺼지면 기존 접힘 줄 픽셀과 폭을 그대로 복원")
            model.stop()
        }
    }

    func testMenuTitleAndMenuBarImageFollowOnBusyAndOffStates() async throws {
        let suite = "com.mighty.notch-island.tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let controller = LidAwakeTestController()
        let model = IslandModel(settings: SettingsStore(defaults: d), sensors: nil, lidAwake: controller)
        XCTAssertTrue(model.lidAwakeMenuTitle.contains("켜기"))
        model.toggleLidAwake()
        XCTAssertTrue(model.lidAwakeMenuTitle.contains("변경 중"))
        try await waitFor { model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
        XCTAssertTrue(model.lidAwakeMenuTitle.contains("끄기"))
        let on = try XCTUnwrap(StatusItemController.menuBarImage(lidAwakeEnabled: true))
        let off = try XCTUnwrap(StatusItemController.menuBarImage(lidAwakeEnabled: false))
        XCTAssertNotEqual(on.tiffRepresentation, off.tiffRepresentation)
        model.toggleLidAwake()
        try await waitFor { !model.lidAwakeStatus.state.isEnabled && !model.lidAwakeStatus.isBusy }
        XCTAssertTrue(model.lidAwakeMenuTitle.contains("켜기"))
    }

    private func makeHeadModel(job: Bool) throws -> IslandModel {
        let suite = "com.mighty.notch-island.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        settings.hoverExpand = false
        settings.localModelEnabled = false
        let controller = LidAwakeTestController()
        let model = IslandModel(settings: settings, sensors: nil, lidAwake: controller, lidAwakeNow: { controller.now })
        model.debugForceReduceMotion()
        if job { model.debugToggleCharging() } else { model.debugSuppressJob() }
        model.refreshMemorySide()
        return model
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("모델 작업이 완료되지 않음")
    }

    /// 같은 모델 상태를 50ms 간격으로 다시 그려 0.3초 동안 바뀌지 않으면 그 픽셀을 기준으로 쓴다(상한 3초).
    private func settledHeadPixels(_ model: IslandModel) async throws -> [Data] {
        let start = Date()
        var last = try headPixels(model), stableSince = Date()
        while Date().timeIntervalSince(stableSince) < 0.3 {
            guard Date().timeIntervalSince(start) < 3 else {
                XCTFail("머리줄 렌더가 3초 안에 안정되지 않음"); return last
            }
            try await Task.sleep(nanoseconds: 50_000_000)
            let next = try headPixels(model)
            if next != last { last = next; stableSince = Date() }
        }
        return last
    }

    private func headPixels(_ model: IslandModel) throws -> [Data] {
        let layout = model.layout
        let wings = model.phase.isOpen
            ? IslandLayout.Wings(left: layout.openExtents.left - layout.notchWidth / 2,
                                 right: layout.openExtents.right - layout.notchWidth / 2)
            : layout.wingsCollapsed
        let view = HeadStrip(model: model, wingLeft: wings.left,
                             wingRight: wings.right, notchWidth: layout.notchWidth)
            .frame(width: wings.left + layout.notchWidth + wings.right,
                   height: layout.notchHeight)
            .frame(width: 900, height: 40).background(Color.black)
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
