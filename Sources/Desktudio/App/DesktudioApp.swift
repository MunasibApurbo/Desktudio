import SwiftUI
import AppKit

@main
enum Main {
    static func main() {
        if E68Perf.enabled {
            E68Perf.processStartTime = CACurrentMediaTime()
        }
        let args = CommandLine.arguments
        if args.contains("--selftest") {
            SelfTest.run()
        } else if let i = args.firstIndex(of: "--backup"), i + 1 < args.count {
            BackupCLI.run(path: args[i + 1])
        } else if args.contains("--apply-ds21-standalone") {
            BackupCLI.applyDS21Standalone()
        } else if args.contains("--daemon") {
            PeripheralHelper.runDaemon()
        } else if let i = args.firstIndex(of: "--render"), i + 1 < args.count {
            SceneRender.run(directory: args[i + 1])
        } else if let i = args.firstIndex(of: "--render-scenarios"), i + 1 < args.count {
            SceneRender.runScenarios(directory: args[i + 1])
        } else if let i = args.firstIndex(of: "--render-closeups"), i + 1 < args.count {
            SceneRender.runCloseups(directory: args[i + 1])
        } else if let i = args.firstIndex(of: "--render-switch"), i + 1 < args.count {
            SceneRender.runSwitch(directory: args[i + 1])
        } else if let i = args.firstIndex(of: "--render-motion"), i + 1 < args.count {
            SceneRender.runMotion(directory: args[i + 1])
        } else {
            SuitePreferenceImport.migrate(from: "local.desktudio", keys: [])
            warmTextSystem()
            DesktudioApp.main()
        }
    }

    /// The first string drawn in a process initialises AppKit's text system, which registers
    /// user defaults. If that first draw happens while SwiftUI is building the window (the 3D
    /// scene paints text into its textures there), SwiftUI's `@AppStorage` observer waits on the
    /// lock SwiftUI already holds and the main thread deadlocks. Drawing once up front avoids it.
    private static func warmTextSystem() {
        guard let ctx = CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        ("E68" as NSString).draw(in: CGRect(x: 0, y: 0, width: 4, height: 4), withAttributes: [.font: NSFont.systemFont(ofSize: 4)])
        NSGraphicsContext.restoreGraphicsState()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = KeyboardStore()
    private var closeObserver: NSObjectProtocol?
    private var statusMenuController: DesktudioStatusMenuController?
    var openMainWindowAction: (() -> Void)?
    var openSettingsAction: (() -> Void)?

    override init() {
        super.init()
        MenuBarSettings.registerDefaults()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        SuiteAppearanceSync.start()
        SuiteUpdates.shared.start()
        PeripheralHelper.takeOverFromDaemon()
        MouseStore.shared.start()
        DS21Store.shared.attachSharedSamplers(
            audio: store.audioMonitor,
            screen: store.screenSampler,
            canStopAudio: { [weak store] in !(store?.lighting.musicSync ?? false) },
            canStopScreen: { [weak store] in !(store?.screenSync ?? false) },
            onLightingModeChanged: { [weak store] in store?.handleDS21PollingState() }
        )
        DS21Store.shared.onToast = { [weak store] text, isError in
            store?.notify(text, isError: isError)
        }
        StudioSession.restoreLighting(store, pad: DS21Store.shared)
        DS21Store.shared.start()
        DS21ProductivityStore.shared.start()
        store.start()
        statusMenuController = DesktudioStatusMenuController(delegate: self, store: store)
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let closingWindow = notification.object as? NSWindow else { return }
            MainActor.assumeIsolated {
                self?.handleWindowDidClose(closingWindow)
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.reconcileInitialWindowPolicy()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
            self.closeObserver = nil
        }
        StudioSession.save(store, pad: DS21Store.shared)
        let handoffToHelper = PeripheralHelper.isEnabled && !MenuBarSettings.shouldKeepAliveInMenuBar
        DS21ProductivityStore.shared.stop(preserveHardware: handoffToHelper)
        DS21Store.shared.shutdown()
        store.shutdown()
        MouseStore.shared.stop()
        MouseRemapper.shared.stop()
        TextExpander.shared.stop()
        PeripheralHelper.releaseLock()
        PeripheralHelper.startAgentIfEnabled()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !MenuBarSettings.shouldKeepAliveInMenuBar
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            store.leaveStudio()
            reopenMainWindow()
        }
        return true
    }

    func reopenMainWindow() {
        if let existing = NSApp.windows.first(where: {
            $0.identifier?.rawValue == "e68-main-window" && ($0.isVisible || $0.isMiniaturized)
        }) {
            NSApp.setActivationPolicy(.regular)
            if existing.isMiniaturized { existing.deminiaturize(nil) }
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            LiveMirror.shared.setWindowVisible(true)
            store.syncKeyTap(active: true)
            if store.isReady {
                store.setKeyTestActive(true)
                store.setLightingWatch(true)
            }
            store.handleDS21PollingState()
        } else if let openMainWindowAction {
            NSApp.setActivationPolicy(.regular)
            openMainWindowAction()
            NSApp.activate(ignoringOtherApps: true)
        } else if let fallback = NSApp.windows.first(where: { $0.identifier?.rawValue == "e68-main-window" }) {
            NSApp.setActivationPolicy(.regular)
            fallback.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func openDeviceStudio(_ device: StudioDevice) {
        switch device {
        case .keyboard: store.enterStudio()
        case .numpad: store.enterNumpadStudio()
        case .mouse: store.enterMouseStudio()
        }
        reopenMainWindow()
    }

    private func reconcileInitialWindowPolicy() {
        guard !hasVisibleMainWindow else { return }
        if MenuBarSettings.shouldKeepAliveInMenuBar {
            LiveMirror.shared.setWindowVisible(false)
            NSApp.setActivationPolicy(.accessory)
        } else {
            reopenMainWindow()
        }
    }

    var hasVisibleMainWindow: Bool {
        NSApp.windows.contains { window in
            guard window.isVisible, window.level == .normal else { return false }
            let className = NSStringFromClass(type(of: window))
            if className.contains("StatusBar") || className.contains("MenuBarExtra") {
                return false
            }
            return window.canBecomeMain || window.identifier?.rawValue == "e68-main-window"
        }
    }

    private func handleWindowDidClose(_ closingWindow: NSWindow) {
        let closingClass = NSStringFromClass(type(of: closingWindow))
        if closingClass.contains("StatusBar") || closingClass.contains("MenuBarExtra") {
            return
        }
        DispatchQueue.main.async {
            StudioSession.save(self.store, pad: DS21Store.shared)
            guard MenuBarSettings.shouldKeepAliveInMenuBar else { return }
            let hasOtherVisibleWindow = NSApp.windows.contains { window in
                guard window !== closingWindow, window.isVisible, window.level == .normal else { return false }
                let className = NSStringFromClass(type(of: window))
                if className.contains("StatusBar") || className.contains("MenuBarExtra") {
                    return false
                }
                return window.canBecomeMain || window.identifier?.rawValue == "e68-main-window"
            }
            if !hasOtherVisibleWindow {
                LiveMirror.shared.setWindowVisible(false)
                self.store.syncKeyTap(active: false)
                self.store.setKeyTestActive(false)
                self.store.setLightingWatch(false)
                DS21Store.shared.setLightingWatch(false)
                self.store.handleDS21PollingState()
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}

struct DesktudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    // Allow updates to restart shortcut handling without restoring a desk window.
    private var menuBarOnly: Bool {
        CommandLine.arguments.contains("--menu-bar-only") && MenuBarSettings.shouldKeepAliveInMenuBar
    }

    var body: some Scene {
        Window("Desktudio", id: "main") {
            ContentView()
                .environmentObject(delegate.store)
                .studioAppearance()
                .frame(minWidth: 920, maxWidth: .infinity, minHeight: 548, maxHeight: .infinity)
                .onAppear {
                    wireDelegate()
                    delegate.store.start()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.automatic)
        .defaultSize(width: 1180, height: 740)
        .restorationBehavior(menuBarOnly ? .disabled : .automatic)
        .defaultLaunchBehavior(menuBarOnly ? .suppressed : .presented)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Navigate") {
                Button("Desk") {
                    navigateIfNotEditing {
                        delegate.store.leaveStudio()
                        delegate.reopenMainWindow()
                    }
                }
                .keyboardShortcut("0", modifiers: .command)
                Divider()
                Button("Numpad Studio") {
                    navigateIfNotEditing { delegate.openDeviceStudio(.numpad) }
                }
                .keyboardShortcut("1", modifiers: .command)
                Button("Keyboard Studio") {
                    navigateIfNotEditing { delegate.openDeviceStudio(.keyboard) }
                }
                .keyboardShortcut("2", modifiers: .command)
                Button("Mouse Studio") {
                    navigateIfNotEditing { delegate.openDeviceStudio(.mouse) }
                }
                .keyboardShortcut("3", modifiers: .command)
            }
        }

        Settings {
            GlassSettingsView(onEnsureMainWindow: {
                delegate.reopenMainWindow()
            })
            .onAppear { wireDelegate() }
        }
    }

    private func wireDelegate() {
        delegate.openMainWindowAction = { openWindow(id: "main") }
        delegate.openSettingsAction = { openSettings() }
    }

    private func navigateIfNotEditing(_ action: () -> Void) {
        guard !(NSApp.keyWindow?.firstResponder is NSText),
              !KeyEventTap.isCapturingShortcut else { return }
        action()
    }
}
