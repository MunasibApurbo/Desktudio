import SwiftUI
import AppKit
import ServiceManagement

/// Native Liquid Glass Settings window matching the studio panels (`GroupedSection`,
/// `GlassSegmented`, `AccentSwitchStyle`, and capsule buttons) — zero generic grouped `Form` chrome.
struct GlassSettingsView: View {
    @ObservedObject private var mirror = LiveMirror.shared
    @ObservedObject private var permissions = PermissionManager.shared
    var onEnsureMainWindow: (() -> Void)? = nil

    private var glass = GlassEnvironment()
    @AppStorage(GlassKeys.appearance) private var appearance: AppearancePreference = .system
    @AppStorage(MenuBarKeys.showInMenuBar) private var showInMenuBar = true
    @AppStorage(MenuBarKeys.keepRunningInMenuBar) private var keepRunningInMenuBar = true
    @AppStorage(PeripheralHelper.enabledKey) private var helperEnabled = false
    @AppStorage(AmbienceKeys.deskLampOn) private var deskLampOn = true
    @AppStorage(AmbienceKeys.deskMood) private var deskMood: DeskMood = .daylight
    @AppStorage(AmbienceKeys.deskScenario) private var deskScenario: DeskScenario = .defaultScenario
    @AppStorage(AmbienceKeys.notifyLowBattery) private var notifyLowBattery = true
    @ViewState private var tab = 0
    @ViewState private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @ViewState private var requiresApproval = SMAppService.mainApp.status == .requiresApproval
    @ViewState private var loginItemNote: String?

    private func destination(_ index: Int, _ title: String, _ symbol: String) -> some View {
        SettingsDestinationButton(title: title, symbol: symbol, selected: tab == index) {
            tab = index
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.1"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                destination(0, "General", "gearshape")
                destination(2, "Appearance", "paintpalette")
                destination(1, "Permissions", "hand.raised")
                Divider().padding(.vertical, Space.s).padding(.horizontal, Space.s)
                destination(3, "Desk", "desktopcomputer")
            }
            .padding(.horizontal, Space.s)
            .frame(width: 164)

            Divider().opacity(0.6)
            Group {
                switch tab {
                case 0: generalTab
                case 1: permissionsTab
                case 2: appearanceTab
                default: deskTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.bottom, Space.l)
        .frame(width: 580, height: 520)
        .background {
            if glass.resolver.isSolid {
                glass.resolver.solidFill.ignoresSafeArea()
            } else {
                LiquidGlassWindowBacking()
                    .ignoresSafeArea()
            }
        }
        .foregroundStyle(glass.resolver.primaryInk)
        .background(SettingsWindowChrome().allowsHitTesting(false))
        .environment(\.insideGlassPanel, true)
        .studioAppearance()
        .onAppear {
            refreshLoginItemStatus()
            permissions.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLoginItemStatus()
            permissions.refresh()
        }
        .onChange(of: appearance) { _, next in
            SuiteAppearanceSync.publish(appearance: next)
        }
        .onChange(of: glass.preference) { _, next in
            SuiteAppearanceSync.publish(glassStyle: next)
        }
    }

    // MARK: - General

    private var generalTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                GroupedSection(title: "Startup & Menu Bar") {
                    GroupedRow(label: "Launch at login") {
                        Toggle("", isOn: Binding(
                            get: { launchAtLogin },
                            set: { updateLaunchAtLogin($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(AccentSwitchStyle())
                    }

                    GroupedRow(label: "Show in menu bar") {
                        Toggle("", isOn: $showInMenuBar)
                            .labelsHidden()
                            .toggleStyle(AccentSwitchStyle())
                            .onChange(of: showInMenuBar) { _, shown in
                                if !shown {
                                    NSApp.setActivationPolicy(.regular)
                                    onEnsureMainWindow?()
                                }
                            }
                    }

                    GroupedRow(label: "Keep running when closed") {
                        Toggle("", isOn: $keepRunningInMenuBar)
                            .labelsHidden()
                            .toggleStyle(AccentSwitchStyle())
                            .disabled(!showInMenuBar)
                    }

                    GroupedRow(label: "Background helper") {
                        Toggle("", isOn: Binding(
                            get: { helperEnabled },
                            set: { enabled in
                                helperEnabled = enabled
                                PeripheralHelper.isEnabled = enabled
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(AccentSwitchStyle())
                    }

                    if let loginItemNote {
                        GroupedRow(label: "Login Item") {
                            Text(loginItemNote)
                                .font(.studioMeta)
                                .foregroundStyle(Ink.secondary)
                                .lineLimit(1)
                        }
                    } else if requiresApproval {
                        GroupedRow(label: "Login Item approval") {
                            Button("Allow") {
                                SMAppService.openSystemSettingsLoginItems()
                            }
                            .buttonStyle(.glassCapsule(.prominent, size: .small))
                        }
                    }
                }

                GroupedSection(title: "System") {
                    GroupedRow(label: "Low battery alerts") {
                        Toggle("", isOn: $notifyLowBattery)
                            .labelsHidden()
                            .toggleStyle(AccentSwitchStyle())
                    }

                    GroupedRow(label: "Live Mirror") {
                        Toggle("", isOn: $mirror.enabled)
                            .labelsHidden()
                            .toggleStyle(AccentSwitchStyle())
                    }
                }

                GroupedSection(title: "About") {
                    GroupedRow(label: "Desktudio") {
                        SuiteSupportMenu(app: "Desktudio", privacy: "Desktudio communicates with connected devices. Depending on the features you enable, it can monitor input, automate apps or sample screen colors and system audio for lighting. Diagnostic reports stay local unless you share them.")
                        Text("Version \(appVersion)")
                            .font(.studioBody)
                            .foregroundStyle(Ink.secondary)
                    }

                    GroupedRow(label: "Updates") { SuiteUpdateControls() }
                    GroupedRow(label: "Made by") {
                        Text("Munasib Apurbo")
                            .font(.studioBody)
                            .foregroundStyle(Ink.secondary)
                    }
                }
            }
            .padding(.horizontal, Space.xl)
            .padding(.top, Space.s)
        }
        .scrollBounceBehavior(.basedOnSize)
        .overlayScrollThumb(top: 6, bottom: 12, trailing: 4)
    }

    // MARK: - Permissions

    private var permissionsTab: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            GroupedSection(title: "Permissions") {
                ForEach(PermissionManager.Kind.allCases) { kind in
                    permissionRow(for: kind)
                }
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.s)
        .onAppear { permissions.refresh() }
    }

    private func permissionRow(for kind: PermissionManager.Kind) -> some View {
        let status = permissions.status(for: kind)
        return HStack(alignment: .center, spacing: Space.m) {
            Image(systemName: kind.symbol)
                .font(.system(size: SuiteIcon.row, weight: .medium))
                .imageScale(.medium)
                .foregroundStyle(status == .allowed ? Color.primary : Ink.secondary)
                .frame(width: SuiteIcon.rowFrame, height: SuiteIcon.rowFrame)
                .accessibilityHidden(true)

            Text(kind.title)
                .font(.studioBody)
                .help(kind.purpose)
                .accessibilityHint(kind.purpose)

            Spacer(minLength: Space.s)

            switch status {
            case .allowed:
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: SuiteIcon.checkmark, weight: .semibold))
                        .imageScale(.medium)
                        .foregroundStyle(Ink.secondary)
                    Text("Allowed")
                        .font(.studioMeta.weight(.medium))
                        .foregroundStyle(Ink.secondary)
                }
                .fixedSize()
            case .onDemand, .denied:
                Button(permissions.opensSettings(kind) ? "Open Settings" : "Allow") {
                    permissions.request(kind)
                }
                .buttonStyle(.glassCapsule(.prominent, size: .small))
                .fixedSize()
            }
        }
        .frame(minHeight: Hit.row)
    }

    // MARK: - Appearance

    private var appearanceTab: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            GroupedSection(title: "Theme") {
                GroupedRow(label: "Appearance") {
                    GlassSegmented(
                        selection: $appearance,
                        options: AppearancePreference.allCases.map { ($0, $0 == .system ? "System" : $0.title) },
                        size: .small,
                        fill: true
                    )
                    .frame(width: 244)
                    .accessibilityLabel("Appearance")
                }

                GroupedRow(label: "Window style") {
                    GlassSegmented(
                        selection: glass.$preference,
                        options: GlassPreference.allCases.map { ($0, $0.title) },
                        size: .small,
                        fill: true
                    )
                    .frame(width: 244)
                    .accessibilityLabel("Window style")
                }
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.s)
    }

    // MARK: - Desk

    private var deskTab: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            GroupedSection(title: "Environment") {
                GroupedRow(label: "Scene") {
                    Menu {
                        ForEach(DeskScenario.allCases) { scenario in
                            Button {
                                deskScenario = scenario
                            } label: {
                                Label(
                                    scenario.title,
                                    systemImage: deskScenario == scenario ? "checkmark.circle.fill" : scenario.symbol
                                )
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: deskScenario.symbol)
                                .font(.system(size: SuiteIcon.control, weight: .medium))
                                .imageScale(.medium)
                            Text(deskScenario.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: SuiteIcon.chevron, weight: .semibold))
                                .imageScale(.medium)
                                .foregroundStyle(Ink.secondary)
                        }
                        .padding(.horizontal, 12)
                        .frame(width: 152, height: Hit.compact)
                        .nestedSurface(Capsule(), role: .control)
                        .contentShape(Capsule())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }

                GroupedRow(label: "Lighting") {
                    GlassSegmented(
                        selection: $deskMood,
                        options: DeskMood.allCases.map { ($0, $0.title) },
                        size: .small,
                        fill: true
                    )
                    .frame(width: 244)
                    .accessibilityLabel("Desk lighting")
                }

                GroupedRow(label: "Desk lamp") {
                    Toggle("Desk lamp", isOn: $deskLampOn)
                        .labelsHidden()
                        .toggleStyle(AccentSwitchStyle())
                }
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.s)
    }

    // MARK: - Login Item

    private func refreshLoginItemStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        requiresApproval = status == .requiresApproval
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        loginItemNote = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshLoginItemStatus()
        } catch {
            refreshLoginItemStatus()
            if Bundle.main.bundleURL.pathExtension != "app" {
                loginItemNote = "Available in Desktudio.app"
            } else {
                loginItemNote = error.localizedDescription
            }
        }
    }
}

/// Integrates the Settings titlebar seamlessly into the frosted Liquid Glass backing
/// and centers the window on screen to match sibling suite apps.
private struct SettingsWindowChrome: NSViewRepresentable {
    private static var centered = false

    func makeNSView(context: Context) -> AlignView { AlignView() }
    func updateNSView(_ nsView: AlignView, context: Context) {}

    final class AlignView: NSView {
        private var resizeObserver: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            if window.toolbar == nil {
                window.toolbar = NSToolbar(identifier: "DesktudioSettingsToolbar")
            }
            window.toolbarStyle = .unified
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            configureGlassWindowBacking(window)
            window.isMovableByWindowBackground = true
            window.styleMask.insert(.fullSizeContentView)

            guard !SettingsWindowChrome.centered else { return }
            let align: () -> Void = { [weak window, weak self] in
                guard let window else { return }
                let screenFrame = (window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
                let suiteTopY = round(screenFrame.minY + (screenFrame.height - 586) * 0.62) + 586
                let w = max(window.frame.width, 580)
                let h = max(window.frame.height, 586)
                window.setFrameOrigin(NSPoint(x: round(screenFrame.midX - w / 2), y: suiteTopY - h))
                if window.frame.height >= 580 {
                    SettingsWindowChrome.centered = true
                    if let obs = self?.resizeObserver {
                        NotificationCenter.default.removeObserver(obs)
                        self?.resizeObserver = nil
                    }
                }
            }
            align()
            resizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                guard self != nil else { return }
                align()
            }
            DispatchQueue.main.async(execute: align)
        }

        deinit {
            if let resizeObserver {
                NotificationCenter.default.removeObserver(resizeObserver)
            }
        }
    }
}

private struct SettingsDestinationButton: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    @ViewState private var hovered = false
    @ViewState private var clickTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            if !reduceMotion { clickTick += 1 }
            action()
        } label: {
            HStack(spacing: Space.s) {
                HoverSymbol(
                    systemName: symbol,
                    font: .system(size: SuiteIcon.sidebar, weight: .medium),
                    active: selected,
                    hoverTick: clickTick
                )
                .imageScale(.medium)
                .frame(width: 16)
                .accessibilityHidden(true)
                Text(title).lineLimit(1)
            }
            .font(.studioBody.weight(selected ? .semibold : .regular))
            .padding(.horizontal, Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Hit.regular)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsDestinationStyle(selected: selected, hovered: hovered))
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SettingsDestinationStyle: ButtonStyle {
    let selected: Bool
    let hovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: Corner.inner, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.18 : selected ? 0.12 : hovered ? 0.06 : 0))
            }
    }
}
