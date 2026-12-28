import AppKit
import SwiftUI

/// Minimal native macOS menu bar menu matching Stillframe's status item UX while keeping
/// essential controls for E-68 PRO, DS21, and MCHOSE G7 one click away.
@MainActor
final class DesktudioStatusMenuController: NSObject, NSMenuDelegate {
    private let delegate: AppDelegate
    private let store: KeyboardStore
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private var defaultsObserver: NSObjectProtocol?

    init(delegate: AppDelegate, store: KeyboardStore) {
        self.delegate = delegate
        self.store = store
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncVisibility() }
        }
        syncVisibility()
    }

    deinit {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
    }

    func syncVisibility() {
        let shouldShow = MenuBarSettings.showInMenuBar
        if shouldShow {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                if let button = item.button {
                    button.image = DesktudioLogo.menuIcon
                    button.setAccessibilityLabel("Desktudio")
                    button.target = self
                    button.action = #selector(statusItemClicked(_:))
                    button.sendAction(on: [.leftMouseDown, .rightMouseDown])
                }
                statusItem = item
            }
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        MouseStore.shared.refresh(applySettings: false)
        MouseStore.shared.bleBatteryReader?.refresh()
        sender.highlight(true)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 5), in: sender)
        sender.highlight(false)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    private func makeItem(_ title: String, symbol: String? = nil, action: Selector? = nil, key: String = "", checked: Bool = false, enabled: Bool = true, represented: Any? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = action == nil ? nil : self
        item.isEnabled = enabled
        item.state = checked ? .on : .off
        item.representedObject = represented
        if let symbol {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                .withSymbolConfiguration(SuiteIcon.menuConfig())
        }
        return item
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        // E-68 PRO submenu
        let kbTitle: String = {
            if let pct = store.bluetoothDevice?.batteryLevel { return "E-68 (\(pct)%)" }
            return "E-68"
        }()
        let kbRoot = makeItem(kbTitle, symbol: "keyboard", enabled: true)
        let kbMenu = NSMenu(title: kbTitle)
        kbMenu.autoenablesItems = false
        let kbReady = store.isReady
        let kbLight = store.lighting
        kbMenu.addItem(makeItem("Backlight", symbol: "light.max", action: #selector(toggleKBBacklight), checked: kbLight.isOn || store.screenSync, enabled: kbReady))
        let kbEffectRoot = makeItem("Effect", symbol: "sparkles", enabled: kbReady && !kbLight.musicSync && !store.screenSync)
        let kbEffectMenu = NSMenu(title: "Effect")
        kbEffectMenu.autoenablesItems = false
        for eff in LightingCatalog.selectableEffects {
            kbEffectMenu.addItem(makeItem(eff.name, action: #selector(selectKBEffect(_:)), checked: kbLight.effect == eff.id, enabled: kbReady, represented: eff.id))
        }
        kbEffectRoot.submenu = kbEffectMenu
        kbMenu.addItem(kbEffectRoot)
        kbMenu.addItem(makeItem("Sound Wave", symbol: "waveform", action: #selector(toggleKBSoundWave), checked: kbLight.musicSync, enabled: kbReady))
        kbMenu.addItem(makeItem("Screen Glow", symbol: "tv.and.mediabox", action: #selector(toggleKBScreenGlow), checked: store.screenSync, enabled: kbReady))
        kbMenu.addItem(.separator())
        kbMenu.addItem(makeItem("Open E-68", symbol: "macwindow", action: #selector(openKBStudio)))
        kbRoot.submenu = kbMenu
        menu.addItem(kbRoot)

        // DS21 submenu
        let ds21 = DS21Store.shared
        let npRoot = makeItem("DS21", symbol: "square.grid.3x3", enabled: true)
        let npMenu = NSMenu(title: "DS21")
        npMenu.autoenablesItems = false
        let npReady = ds21.isReady
        let npLight = ds21.lighting
        npMenu.addItem(makeItem("Backlight", symbol: "light.max", action: #selector(toggleNPBacklight), checked: npLight.isOn || ds21.screenSync, enabled: npReady))
        let npEffectRoot = makeItem("Effect", symbol: "sparkles", enabled: npReady && !npLight.musicSync && !ds21.screenSync)
        let npEffectMenu = NSMenu(title: "Effect")
        npEffectMenu.autoenablesItems = false
        for eff in DS21LightingCatalog.selectableEffects {
            npEffectMenu.addItem(makeItem(eff.name, action: #selector(selectNPEffect(_:)), checked: Int(npLight.effect) == eff.id, enabled: npReady, represented: eff.id))
        }
        npEffectRoot.submenu = npEffectMenu
        npMenu.addItem(npEffectRoot)
        npMenu.addItem(makeItem("Sound Wave", symbol: "waveform", action: #selector(toggleNPSoundWave), checked: npLight.musicSync, enabled: npReady))
        npMenu.addItem(makeItem("Screen Glow", symbol: "tv.and.mediabox", action: #selector(toggleNPScreenGlow), checked: ds21.screenSync, enabled: npReady))
        npMenu.addItem(.separator())
        npMenu.addItem(makeItem("Open DS21", symbol: "macwindow", action: #selector(openNPStudio)))
        npRoot.submenu = npMenu
        menu.addItem(npRoot)

        // MCHOSE G7 submenu
        let mouse = MouseStore.shared
        let mTitle: String = {
            if let pct = mouse.info?.battery { return "G7 (\(pct)%)" }
            return "G7"
        }()
        let mRoot = makeItem(mTitle, symbol: "computermouse", enabled: true)
        let mMenu = NSMenu(title: mTitle)
        mMenu.autoenablesItems = false
        let mReady = mouse.info != nil
        let enabledStages = mouse.stages.filter(\.enabled)
        if !enabledStages.isEmpty {
            let dpiRoot = makeItem("DPI", symbol: "gauge.with.dots.needle.67percent", enabled: mReady)
            let dpiMenu = NSMenu(title: "DPI")
            dpiMenu.autoenablesItems = false
            for (idx, stage) in enabledStages.enumerated() {
                dpiMenu.addItem(makeItem("\(stage.dpi) DPI", action: #selector(selectDPIStage(_:)), checked: mouse.customEnabled && !mouse.sniperActive && mouse.clampedStageIndex == idx, enabled: mReady, represented: idx))
            }
            dpiRoot.submenu = dpiMenu
            mMenu.addItem(dpiRoot)
        }
        mMenu.addItem(makeItem("Custom DPI", symbol: "slider.horizontal.3", action: #selector(toggleCustomDPI), checked: mouse.customEnabled, enabled: mReady))
        mMenu.addItem(makeItem("Raw 1:1", symbol: "scope", action: #selector(toggleRawAccel), checked: mouse.accelerationOff, enabled: mReady))
        mMenu.addItem(makeItem("Reverse Wheel", symbol: "arrow.up.arrow.down", action: #selector(toggleReverseScroll), checked: mouse.reverseScroll, enabled: mReady))
        mMenu.addItem(.separator())
        mMenu.addItem(makeItem("Open G7", symbol: "macwindow", action: #selector(openMouseStudio)))
        mRoot.submenu = mMenu
        menu.addItem(mRoot)

        menu.addItem(.separator())
        menu.addItem(makeItem("Studio", symbol: "macwindow.badge.plus", action: #selector(openMain)))
        SuiteUpdates.shared.addUpdateIfAvailable(to: menu)
        menu.addItem(makeItem("Settings", symbol: SuiteIcon.settingsSymbol, action: #selector(openSettingsMenu), key: ","))
        menu.addItem(.separator())
        menu.addItem(makeItem("Quit Desktudio", symbol: "power", action: #selector(quit), key: "q"))
    }

    // MARK: - Actions

    @objc private func toggleKBBacklight() { store.setBacklightOn(!store.lighting.isOn) }
    @objc private func selectKBEffect(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? Int else { return }
        if !store.lighting.isOn { store.setBacklightOn(true) }
        store.updateLighting([.effect]) { $0.effect = id }
    }
    @objc private func toggleKBSoundWave() { store.setMusicSync(!store.lighting.musicSync) }
    @objc private func toggleKBScreenGlow() { store.setScreenSync(!store.screenSync) }
    @objc private func openKBStudio() { delegate.openDeviceStudio(.keyboard) }

    @objc private func toggleNPBacklight() { DS21Store.shared.setBacklightOn(!DS21Store.shared.lighting.isOn) }
    @objc private func selectNPEffect(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? Int else { return }
        let ds21 = DS21Store.shared
        if !ds21.lighting.isOn { ds21.setBacklightOn(true) }
        ds21.updateLighting([.effect, .brightness]) {
            $0.effect = UInt8(id)
            if $0.brightness == 0 {
                $0.brightness = $0.lastBrightness > 0 ? $0.lastBrightness : UInt8(DS21LightingCatalog.maxBrightness)
            }
        }
    }
    @objc private func toggleNPSoundWave() { DS21Store.shared.setMusicSync(!DS21Store.shared.lighting.musicSync) }
    @objc private func toggleNPScreenGlow() { DS21Store.shared.setScreenSync(!DS21Store.shared.screenSync) }
    @objc private func openNPStudio() { delegate.openDeviceStudio(.numpad) }

    @objc private func selectDPIStage(_ sender: NSMenuItem) {
        guard let idx = sender.representedObject as? Int else { return }
        MouseStore.shared.selectStage(idx, announce: false)
    }
    @objc private func toggleCustomDPI() { MouseStore.shared.customEnabled.toggle() }
    @objc private func toggleRawAccel() {
        MouseStore.shared.batchUpdate {
            if !MouseStore.shared.customEnabled && !MouseStore.shared.accelerationOff {
                MouseStore.shared.customEnabled = true
            }
            MouseStore.shared.accelerationOff.toggle()
        }
    }
    @objc private func toggleReverseScroll() { MouseStore.shared.reverseScroll.toggle() }
    @objc private func openMouseStudio() { delegate.openDeviceStudio(.mouse) }

    @objc private func openMain() { delegate.reopenMainWindow() }
    @objc private func openSettingsMenu() {
        NSApp.activate()
        if let openSettings = delegate.openSettingsAction {
            openSettings()
        } else {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }
}
