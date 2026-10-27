import AppKit
import Combine
import NotchIslandCore

/// 메뉴바 아이콘: 설정 · 숨기기 · 종료 (+ 디버그 강제 트리거). 노치가 안 보이는 상황에서도 항상 접근할 수 있는 탈출구.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let model: IslandModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let hideItem = NSMenuItem(title: "섬 숨기기", action: nil, keyEquivalent: "")
    private(set) var lidAwakeItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var lidAwakeSubscription: AnyCancellable?
    var openSettings: (() -> Void)?

    init(model: IslandModel) {
        self.model = model
        super.init()
        if let b = item.button {
            b.image = LogoImage.menuBarImage()   // 템플릿 이미지(isTemplate = true) · 접근성 "Notch Island" — Support/LogoImage.swift
            b.toolTip = "Notch Island"
        }
        menu.delegate = self
        let settings = NSMenuItem(title: "설정…", action: #selector(settingsAction), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        hideItem.target = self; hideItem.action = #selector(toggleHide)
        menu.addItem(hideItem)
        lidAwakeItem.target = self; lidAwakeItem.action = #selector(toggleLidAwake)
        menu.addItem(lidAwakeItem)
        menu.addItem(.separator())

        let debug = NSMenu()
        for (title, sel) in [("메모리 압박 알림 강제", #selector(debugMemory)), ("열 상태 알림 강제", #selector(debugThermal)),
                             ("충전기 연결 알림 강제", #selector(debugCharger)), ("충전 진행 팟 표시 켜기/끄기 (가짜)", #selector(debugJob)), ("긴 진행 라벨 켜기/끄기 (메모리 칸 이동 확인)", #selector(debugLongJob))] {
            let mi = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            mi.target = self
            debug.addItem(mi)
        }
        let dbg = NSMenuItem(title: "디버그", action: nil, keyEquivalent: "")
        dbg.submenu = debug
        menu.addItem(dbg)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Notch Island 종료", action: #selector(quitAction), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        item.menu = menu
        menu.autoenablesItems = false
        lidAwakeSubscription = model.$lidAwakeStatus.removeDuplicates().sink { [weak self] status in
            self?.updateLidAwake(status)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        hideItem.title = model.isUserHidden ? "섬 보이기" : "섬 숨기기"
        updateLidAwake(model.lidAwakeStatus)
    }

    static func menuBarImage(lidAwakeEnabled: Bool) -> NSImage? {
        lidAwakeEnabled
            ? NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: "Notch Island · 덮개 닫아도 안 자기 켜짐")
            : LogoImage.menuBarImage()
    }

    private func updateLidAwake(_ status: LidAwakePresentation) {
        // Published의 willSet에서 오므로 새 값은 인자로 받는다.
        lidAwakeItem.state = status.state.isEnabled ? .on : .off
        lidAwakeItem.isEnabled = model.lidAwakeAvailable && !status.isBusy
        lidAwakeItem.title = status.menuTitle
        lidAwakeItem.toolTip = status.error
        item.button?.image = Self.menuBarImage(lidAwakeEnabled: status.state.isEnabled)
        item.button?.toolTip = status.error ?? (status.state.isEnabled ? "Notch Island · 덮개 닫아도 안 자기 켜짐" : "Notch Island")
    }

    @objc private func settingsAction() { openSettings?() }
    @objc private func toggleHide() { model.setUserHidden(!model.isUserHidden) }
    @objc private func toggleLidAwake() { model.toggleLidAwake() }
    @objc private func debugMemory() { model.debugTrigger(.memory) }
    @objc private func debugThermal() { model.debugTrigger(.thermal) }
    @objc private func debugCharger() { model.debugTrigger(.charger) }
    @objc private func debugLongJob() { model.debugToggleLongJob() }
    @objc private func debugJob() { model.debugToggleCharging() }
    @objc private func quitAction() { NSApp.terminate(nil) }
}
