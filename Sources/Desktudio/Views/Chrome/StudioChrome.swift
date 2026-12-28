import SwiftUI

// MARK: - Keyboard Studio

struct StudioChrome: View {
    @EnvironmentObject private var store: KeyboardStore

    var body: some View {
        GeometryReader { geo in
            let sideWidth = StudioLayout.sidePanelWidth(for: geo.size.width)
            let sideMax = StudioLayout.sidePanelMaxHeight(for: geo.size.height)
            let wideHeight = StudioLayout.widePanelHeight(for: geo.size.height)
            VStack(spacing: Space.m) {
                panel(sideWidth: sideWidth, wideHeight: wideHeight)
                    .environment(\.sidePanelMaxHeight, sideMax)
                    .padding(.top, Space.m)
                    .padding(.horizontal, Space.edge)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: panelAlignment)

                Dock(selection: $store.section)
                    .padding(.bottom, Space.l)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// Side panels hang from the top bar like an inspector; wide panels and HUDs sit on the dock.
    private var panelAlignment: Alignment {
        guard store.isReady || store.section == .more || (store.section == .test && store.isConnected) else { return .center }
        return store.section == .light ? .topTrailing : .bottom
    }

    @ViewBuilder
    private func panel(sideWidth: CGFloat, wideHeight: CGFloat) -> some View {
        if store.section == .test && store.isConnected {
            TestHUD()
        } else if !store.isReady && store.section != .more {
            VStack(spacing: 6) {
                Group {
                    if case .loading = store.connection {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: disconnectedSymbol)
                            .font(.system(size: SuiteIcon.emptyState, weight: .regular))
                            .imageScale(.large)
                            .foregroundStyle(Ink.secondary)
                    }
                }
                .frame(height: 28)
                Text(disconnectedHeadline)
                    .font(.studioHeading)
                if let disconnectedDetail {
                    Text(disconnectedDetail)
                        .font(.studioDetail)
                        .foregroundStyle(Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if case .failed = store.connection {
                    Button("Retry") {
                        Task { await store.reload() }
                    }
                    .buttonStyle(.glassCapsule(.prominent, size: .small))
                    .padding(.top, 4)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 440)
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.l)
            .glassPanel()
        } else {
            switch store.section {
            case .test:
                TestHUD()
            case .light:
                LightPanel()
                    .frame(width: sideWidth)
                    .glassPanel()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            case .macros:
                MacrosView()
                    .frame(maxWidth: 900)
                    .frame(height: wideHeight)
                    .glassPanel()
            case .more:
                MorePanel()
                    .frame(maxWidth: 760)
                    .frame(height: wideHeight)
                    .glassPanel()
            }
        }
    }

    private var disconnectedHeadline: String {
        switch store.connection {
        case .loading: return "Reading the keyboard"
        case .bluetooth: return "Connected over Bluetooth"
        case .failed: return "Keyboard not responding"
        case .searching, .ready: return "Keyboard not connected"
        }
    }

    private var disconnectedSymbol: String {
        switch store.connection {
        case .bluetooth: return "antenna.radiowaves.left.and.right"
        case .failed: return "exclamationmark.triangle"
        default: return "cable.connector"
        }
    }

    private var disconnectedDetail: String? {
        switch store.connection {
        case .failed(let message): return message
        default: return nil
        }
    }
}

// MARK: - Mouse Studio

struct MouseChrome: View {
    @EnvironmentObject private var store: KeyboardStore

    var body: some View {
        GeometryReader { geo in
            let sideWidth = StudioLayout.sidePanelWidth(for: geo.size.width)
            let sideMax = StudioLayout.sidePanelMaxHeight(for: geo.size.height)
            let wideHeight = StudioLayout.widePanelHeight(for: geo.size.height)
            VStack(spacing: Space.m) {
                panel(sideWidth: sideWidth, wideHeight: wideHeight)
                    .environment(\.sidePanelMaxHeight, sideMax)
                    .padding(.top, Space.m)
                    .padding(.horizontal, Space.edge)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: panelAlignment)

                Dock(selection: $store.mouseSection)
                    .padding(.bottom, Space.l)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var panelAlignment: Alignment {
        switch store.mouseSection {
        case .dpi, .buttons, .scroll: return .topTrailing
        case .test, .more: return .bottom
        }
    }

    @ViewBuilder
    private func panel(sideWidth: CGFloat, wideHeight: CGFloat) -> some View {
        switch store.mouseSection {
        case .test:
            MouseTestHUD()
        case .dpi:
            sidePanel(width: sideWidth) { DPIPanel() }
        case .buttons:
            sidePanel(width: sideWidth) { ButtonsPanel() }
        case .scroll:
            sidePanel(width: sideWidth) { ScrollPanel() }
        case .more:
            MouseMorePanel()
                .frame(maxWidth: 760)
                .frame(height: wideHeight)
                .glassPanel()
        }
    }

    /// Same placement as the keyboard's Light panel: on the right, the mouse on the left.
    private func sidePanel<P: View>(width: CGFloat, @ViewBuilder _ content: () -> P) -> some View {
        content()
            .frame(width: width)
            .glassPanel()
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

// MARK: - DS21 Numpad Studio

struct NumpadChrome: View {
    @EnvironmentObject private var store: KeyboardStore
    @ObservedObject private var ds21 = DS21Store.shared

    var body: some View {
        GeometryReader { geo in
            let sideWidth = StudioLayout.sidePanelWidth(for: geo.size.width)
            let sideMax = StudioLayout.sidePanelMaxHeight(for: geo.size.height)
            let wideHeight = StudioLayout.widePanelHeight(for: geo.size.height)
            VStack(spacing: Space.m) {
                panel(sideWidth: sideWidth, wideHeight: wideHeight)
                    .environment(\.sidePanelMaxHeight, sideMax)
                    .padding(.top, Space.m)
                    .padding(.horizontal, Space.edge)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: panelAlignment)

                Dock(selection: $store.numpadSection)
                    .padding(.bottom, Space.l)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var panelAlignment: Alignment {
        guard ds21.isReady || store.numpadSection == .more || store.numpadSection == .modes || (store.numpadSection == .test && ds21.isReady) else { return .center }
        return store.numpadSection == .light || store.numpadSection == .modes ? .topTrailing : .bottom
    }

    @ViewBuilder
    private func panel(sideWidth: CGFloat, wideHeight: CGFloat) -> some View {
        if !ds21.isReady && store.numpadSection != .more && store.numpadSection != .modes {
            VStack(spacing: 6) {
                Group {
                    if case .loading = ds21.connection {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: ds21DisconnectedSymbol)
                            .font(.system(size: SuiteIcon.emptyState, weight: .regular))
                            .imageScale(.large)
                            .foregroundStyle(Ink.secondary)
                    }
                }
                .frame(height: 28)
                Text(ds21Headline)
                    .font(.studioHeading)
                if let ds21Detail {
                    Text(ds21Detail)
                        .font(.studioDetail)
                        .foregroundStyle(Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if case .failed = ds21.connection {
                    Button("Retry") { Task { await ds21.reload() } }
                        .buttonStyle(.glassCapsule(.prominent, size: .small))
                        .padding(.top, 4)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 440)
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.l)
            .glassPanel()
        } else {
            switch store.numpadSection {
            case .test:
                DS21TestHUD()
            case .modes:
                DS21ModesPanel()
                    .frame(width: sideWidth)
                    .glassPanel()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            case .light:
                DS21LightPanel()
                    .frame(width: sideWidth)
                    .glassPanel()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            case .macros:
                DS21MacrosView()
                    .frame(maxWidth: 900)
                    .frame(height: wideHeight)
                    .glassPanel()
            case .more:
                DS21MorePanel()
                    .frame(maxWidth: 760)
                    .frame(height: wideHeight)
                    .glassPanel()
            }
        }
    }

    private var ds21DisconnectedSymbol: String {
        if case .failed = ds21.connection { return "exclamationmark.triangle" }
        return "cable.connector"
    }

    private var ds21Headline: String {
        switch ds21.connection {
        case .loading: return "Reading the numpad"
        case .failed: return "Numpad not responding"
        case .searching, .ready: return "Numpad not connected"
        }
    }

    private var ds21Detail: String? {
        switch ds21.connection {
        case .failed(let msg): return msg
        default: return nil
        }
    }
}

// MARK: - Shared Chrome

enum SidePanel {
    static let width: CGFloat = 296
    /// Never taller than this, even in a very tall window, so the panel stays a panel.
    static let maxHeight: CGFloat = 560
}

enum StudioLayout {
    /// Panel top inset (12) + gap to dock (12) + dock height (58) + dock bottom inset (16).
    private static let verticalChromeOverhead: CGFloat = Space.m + Space.m + 58 + Space.l

    static func sidePanelWidth(for containerWidth: CGFloat) -> CGFloat {
        SidePanel.width
    }

    static func availablePanelHeight(for containerHeight: CGFloat) -> CGFloat {
        max(220, containerHeight - verticalChromeOverhead)
    }

    static func sidePanelMaxHeight(for containerHeight: CGFloat) -> CGFloat {
        min(SidePanel.maxHeight, availablePanelHeight(for: containerHeight))
    }

    static func widePanelHeight(for containerHeight: CGFloat) -> CGFloat {
        let available = availablePanelHeight(for: containerHeight)
        return min(available, max(220, min((available * 0.72).rounded(), 480)))
    }
}

// MARK: - Dock & More

/// A studio's sections, shown as the glass dock at the bottom.
private protocol DockSection: CaseIterable, Identifiable, Hashable where AllCases: RandomAccessCollection {
    var title: String { get }
    var symbol: String { get }
}

extension StudioSection: DockSection {}
extension MouseSection: DockSection {}
extension NumpadSection: DockSection {}

private struct Dock<Section: DockSection>: View {
    @Binding var selection: Section
    @Namespace private var dockNamespace

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(Section.allCases), id: \.self) { section in
                DockItem(
                    title: section.title,
                    symbol: section.symbol,
                    selected: selection == section
                ) {
                    guard selection != section else { return }
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
                    withAnimation(Motion.select) {
                        selection = section
                    }
                }
                .selectionAnchor(section, in: dockNamespace)
            }
        }
        .slidingSelection(selection, in: dockNamespace)
        .environment(\.insideGlassPanel, true)
        .padding(5)
        .glassSurface(elevation: .medium)
    }
}

private struct DockItem: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false
    @ViewState private var hoverTick = 0

    var body: some View {
        Button {
            if !reduceMotion { hoverTick += 1 }
            action()
        } label: {
            VStack(spacing: 3) {
                HoverSymbol(
                    systemName: symbol,
                    font: .system(size: SuiteIcon.hud, weight: .medium),
                    active: selected,
                    hoverTick: hoverTick
                )
                .imageScale(.medium)
                .frame(height: 20)
                Text(title)
                    .font(.studioMeta.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(selected || hovering ? Color.primary : Ink.secondary)
            .animation(Motion.select, value: selected)
            .animation(.smooth(duration: 0.15), value: hovering)
            .frame(width: 68, height: 48)
            .background {
                if hovering && !selected {
                    GlassHoverIndicator(shape: Capsule())
                        .transition(.opacity)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct MorePanel: View {
    @ViewState private var tab = 0
    private let tabs = ["Profiles", "Fn Shortcuts", "Snippets", "Backup & Reset", "Device"]

    var body: some View {
        VStack(spacing: 0) {
            GlassSegmented(
                selection: $tab,
                options: tabs.enumerated().map { ($0.offset, $0.element) }
            )
            .padding(.top, Space.l)
            .padding(.bottom, Space.xs)

            Group {
                switch tab {
                case 0: ProfilesView()
                case 1: ShortcutsView()
                case 2: SnippetsView()
                case 3: BackupView()
                default: DeviceView()
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}
