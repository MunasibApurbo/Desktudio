import SwiftUI

/// The whole app is one 3D scene with glass controls floating over it:
/// the desk overview first, then the studio close-up for configuring.
struct ContentView: View {
    @Environment(\.openSettings) private var openSettings
    @EnvironmentObject private var store: KeyboardStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var backTick = 0
    @ViewState private var switchTickA = 0
    @ViewState private var switchTickB = 0
    @ViewState private var settingsTick = 0
    private static var didOpenStartupStudio = false

    private var hasRightInspector: Bool {
        if store.inMouseStudio {
            return store.mouseSection == .dpi || store.mouseSection == .buttons || store.mouseSection == .scroll
        }
        if store.inNumpadStudio {
            return store.numpadSection == .modes || store.numpadSection == .light
        }
        if store.inStudio {
            return store.isReady && store.section == .light
        }
        return false
    }

    var body: some View {
        GeometryReader { geo in
            let inspectorWidth = hasRightInspector ? StudioLayout.sidePanelWidth(for: geo.size.width) + Space.edge : 0
            ZStack {
                SceneView(store: store, rightInspectorWidth: inspectorWidth)
                    .ignoresSafeArea()

            Group {
                if store.inMouseStudio {
                    MouseChrome()
                        .transition(.opacity)
                } else if store.inNumpadStudio {
                    NumpadChrome()
                        .transition(.opacity)
                } else if store.inStudio {
                    StudioChrome()
                        .transition(.opacity)
                } else {
                    DeskChrome()
                        .transition(.opacity)
                }

                if let toast = store.toast {
                    ToastView(toast: toast)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, Space.m)
                        .allowsHitTesting(false)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.smooth(duration: 0.4), value: store.inStudio)
            .animation(.smooth(duration: 0.4), value: store.studioDevice)
            .animation(Motion.select, value: store.section)
            .animation(Motion.select, value: store.mouseSection)
            .animation(Motion.select, value: store.numpadSection)
            .animation(.snappy(duration: 0.22), value: store.toast)
            .animation(.snappy(duration: 0.18), value: store.busy)

            if let busy = store.busy {
                ZStack {
                    Color.black.opacity(0.06)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(busy).font(.studioBody.weight(.medium))
                    }
                    .padding(.horizontal, 18)
                    .frame(height: 40)
                    .glassSurface(elevation: .medium)
                }
                .transition(.opacity)
                .animation(.snappy(duration: 0.18), value: store.busy)
            }
        }
        }
        .toolbar {
            studioToolbarContent
        }
        .onExitCommand {
            if store.inNumpadStudio, DS21Store.shared.selection != nil {
                DS21Store.shared.selection = nil
            } else if store.selection != nil {
                store.selection = nil
            } else if store.inStudio {
                store.leaveStudio()
            }
        }
        .buttonBorderShape(.capsule)
        .background(MainWindowChrome().allowsHitTesting(false))
        .onAppear {
            store.start()
            openStartupStudio()
            LiveMirror.shared.setWindowVisible(true)
            store.syncKeyTap(active: true)
            if store.isReady {
                store.setKeyTestActive(true)
                store.setLightingWatch(true)
            }
            store.handleDS21PollingState()
            MouseStore.shared.refresh(applySettings: false)
            MouseStore.shared.bleBatteryReader?.refresh()
        }
        .onDisappear {
            LiveMirror.shared.setWindowVisible(false)
            store.syncKeyTap(active: false)
            store.setKeyTestActive(false)
            store.setLightingWatch(false)
            DS21Store.shared.setLightingWatch(false)
        }
    }

    @ToolbarContentBuilder
    private var studioToolbarContent: some ToolbarContent {
        if store.inStudio {
            ToolbarItem(placement: .navigation) {
                Button {
                    if !reduceMotion { backTick += 1 }
                    store.leaveStudio()
                } label: {
                    HoverLabel(title: "Desk", systemImage: "chevron.left", size: SuiteIcon.control, weight: .medium, trigger: backTick)
                }
                .help("Back to Desk (⌘0 / Esc)")
            }
            ToolbarSpacer(.fixed, placement: .navigation)
            ToolbarItem(placement: .navigation) {
                activeStatusPill
                    .fixedSize(horizontal: true, vertical: false)
            }
            ToolbarSpacer(.flexible)
            let others = otherStudioButtons
            if others.indices.contains(0) {
                ToolbarItem(placement: .primaryAction) {
                    studioSwitchButton(others[0], trigger: $switchTickA)
                }
            }
            if others.indices.contains(1) {
                ToolbarSpacer(.fixed)
                ToolbarItem(placement: .primaryAction) {
                    studioSwitchButton(others[1], trigger: $switchTickB)
                }
            }
            ToolbarSpacer(.fixed)
            ToolbarItem(placement: .primaryAction) {
                settingsToolbarButton
            }
        } else {
            ToolbarItem(placement: .navigation) {
                DeskDevicePills(inToolbar: true)
                    .accessibilityElement(children: .contain)
            }
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) {
                DeskAmbienceBar(inToolbar: true)
                    .accessibilityElement(children: .contain)
            }
            ToolbarSpacer(.fixed)
            ToolbarItem(placement: .primaryAction) {
                settingsToolbarButton
            }
        }
    }

    private var settingsToolbarButton: some View {
        Button {
            if !reduceMotion { settingsTick += 1 }
            openSettings()
        } label: {
            HoverSymbol(
                systemName: SuiteIcon.settingsSymbol,
                font: .system(size: SuiteIcon.toolbar, weight: .medium),
                hoverTick: settingsTick
            )
            .imageScale(.medium)
            .frame(width: SuiteIcon.toolbarFrame, height: SuiteIcon.toolbarFrame)
            .contentShape(Circle())
        }
        .help("Settings (⌘,)")
        .accessibilityLabel("Settings")
    }

    @ViewBuilder
    private var activeStatusPill: some View {
        if store.inMouseStudio {
            MouseStatusPill(bare: true)
        } else if store.inNumpadStudio {
            NumpadStatusPill(bare: true)
        } else {
            StatusPill(bare: true)
        }
    }

    private var otherStudioButtons: [(title: String, symbol: String, help: String, action: () -> Void)] {
        if store.inMouseStudio {
            return [
                ("Numpad", "square.grid.3x3", "Switch to Numpad (⌘1)", { store.enterNumpadStudio() }),
                ("Keyboard", "keyboard", "Switch to Keyboard (⌘2)", { store.enterStudio() }),
            ]
        } else if store.inNumpadStudio {
            return [
                ("Keyboard", "keyboard", "Switch to Keyboard (⌘2)", { store.enterStudio() }),
                ("Mouse", "computermouse", "Switch to Mouse (⌘3)", { store.enterMouseStudio() }),
            ]
        } else {
            return [
                ("Numpad", "square.grid.3x3", "Switch to Numpad (⌘1)", { store.enterNumpadStudio() }),
                ("Mouse", "computermouse", "Switch to Mouse (⌘3)", { store.enterMouseStudio() }),
            ]
        }
    }

    private func studioSwitchButton(_ item: (title: String, symbol: String, help: String, action: () -> Void), trigger: Binding<Int>) -> some View {
        Button {
            if !reduceMotion { trigger.wrappedValue += 1 }
            item.action()
        } label: {
            HoverLabel(title: item.title, systemImage: item.symbol, size: SuiteIcon.control, weight: .medium, trigger: trigger.wrappedValue)
        }
        .help(item.help)
    }
}

extension ContentView {
    /// `-e68.startIn mouse.buttons` (or `keyboard.light`) on the command line opens straight into
    /// a studio section; handy for screenshots and for jumping back to where you were working.
    fileprivate func openStartupStudio() {
        guard !Self.didOpenStartupStudio else { return }
        Self.didOpenStartupStudio = true
        guard let target = UserDefaults.standard.string(forKey: "e68.startIn") else { return }
        let parts = target.split(separator: ".").map(String.init)
        if parts.first == "mouse" {
            store.enterMouseStudio()
            if let raw = parts.dropFirst().first, let section = MouseSection(rawValue: raw) { store.mouseSection = section }
        } else if parts.first == "numpad" || parts.first == "ds21" {
            store.enterNumpadStudio()
            if let raw = parts.dropFirst().first, let section = NumpadSection(rawValue: raw) { store.numpadSection = section }
        } else if parts.first == "keyboard" {
            store.enterStudio()
            if let raw = parts.dropFirst().first, let section = StudioSection(rawValue: raw) { store.section = section }
        }
    }
}

/// Configures the main window's unified transparent toolbar so macOS places the
/// traffic light buttons at their standard concentric inset (centered at y = 26 pt)
/// while keeping toolbar buttons natively interactive inside `NSToolbarView`.
private struct MainWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> ChromeView { ChromeView() }
    func updateNSView(_ nsView: ChromeView, context: Context) {}

    final class ChromeView: NSView {
        private static let minWindowSize = NSSize(width: 920, height: 620)
        private static let minContentSize = NSSize(width: 920, height: 548)
        private var resizeObserver: NSObjectProtocol?

        deinit {
            if let resizeObserver {
                NotificationCenter.default.removeObserver(resizeObserver)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let resizeObserver {
                NotificationCenter.default.removeObserver(resizeObserver)
                self.resizeObserver = nil
            }
            guard let window else { return }
            window.identifier = NSUserInterfaceItemIdentifier("e68-main-window")
            window.styleMask.insert([.resizable, .fullSizeContentView])
            window.minSize = Self.minWindowSize
            window.contentMinSize = Self.minContentSize
            window.resizeIncrements = NSSize(width: 1, height: 1)
            if window.frameAutosaveName != "DesktudioMainWindow" {
                window.setFrameAutosaveName("DesktudioMainWindow")
                _ = window.setFrameUsingName("DesktudioMainWindow")
            }
            window.toolbarStyle = .unified
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            window.isMovableByWindowBackground = true
            enforceMinimumSize(on: window)
            resizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification,
                object: window,
                queue: .main
            ) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard self != nil, let window else { return }
                    self?.enforceMinimumSize(on: window)
                }
            }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                self.enforceMinimumSize(on: window)
            }
        }

        private func enforceMinimumSize(on window: NSWindow) {
            if window.minSize.width < Self.minWindowSize.width || window.minSize.height < Self.minWindowSize.height {
                window.minSize = Self.minWindowSize
            }
            let frame = window.frame
            let targetW = max(frame.width, Self.minWindowSize.width)
            let targetH = max(frame.height, Self.minWindowSize.height)
            if targetW != frame.width || targetH != frame.height {
                let adjusted = NSRect(x: frame.minX, y: frame.maxY - targetH, width: targetW, height: targetH)
                window.setFrame(adjusted, display: true)
            }
        }
    }
}

// MARK: - Toast

private struct ToastView: View {
    let toast: KeyboardStore.Toast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .symbolRenderingMode(.multicolor)
                .font(.body)
                .symbolEffect(.bounce.up.byLayer, options: .nonRepeating, value: reduceMotion ? "" : toast.text)
            Text(toast.text)
                .font(.studioBody.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .hudSurface()
        .frame(maxWidth: 480)
    }
}
