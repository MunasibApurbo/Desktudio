import SwiftUI

/// Root window chrome for the 3D desk overview: floating Numpad / Keyboard / Mouse studio switcher.
/// Top-bar device pills and ambience controls live in `ContentView`'s shared glass bar.
struct DeskChrome: View {
    @EnvironmentObject private var store: KeyboardStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var numpadTick = 0
    @ViewState private var keyboardTick = 0
    @ViewState private var mouseTick = 0

    var body: some View {
        VStack {
            Spacer()

            HStack(spacing: Space.xs) {
                Button {
                    if !reduceMotion { numpadTick += 1 }
                    store.enterNumpadStudio()
                } label: {
                    HoverLabel(title: "Numpad", systemImage: "square.grid.3x3", size: SuiteIcon.control, weight: .medium, trigger: numpadTick)
                }
                .help("Open Numpad Studio (⌘1)")
                Button {
                    if !reduceMotion { keyboardTick += 1 }
                    store.enterStudio()
                } label: {
                    HoverLabel(title: "Keyboard", systemImage: "keyboard", size: SuiteIcon.control, weight: .medium, trigger: keyboardTick)
                }
                .keyboardShortcut(.defaultAction)
                .help("Open Keyboard Studio (⌘2)")
                Button {
                    if !reduceMotion { mouseTick += 1 }
                    store.enterMouseStudio()
                } label: {
                    HoverLabel(title: "Mouse", systemImage: "computermouse", size: SuiteIcon.control, weight: .medium, trigger: mouseTick)
                }
                .help("Open Mouse Studio (⌘3)")
            }
            .buttonStyle(.glassCapsule)
            .environment(\.insideGlassPanel, true)
            .padding(4)
            .glassSurface(elevation: .medium)
            .padding(.bottom, Space.l)
        }
    }
}

/// All three devices inside a shared minimal floating pill (southpaw order: Numpad · Keyboard · Mouse).
struct DeskDevicePills: View {
    var inToolbar = false
    @EnvironmentObject private var store: KeyboardStore
    @ObservedObject private var ds21 = DS21Store.shared
    @ObservedObject private var mouse = MouseStore.shared
    private let env = GlassEnvironment()

    private var numpadValue: String {
        guard ds21.isReady else { return "Offline" }
        return DeviceStatusPill.shortLink(ds21.device?.link ?? "USB")
    }

    private var keyboardValue: String {
        switch store.connection {
        case .ready:
            return DeviceStatusPill.shortLink(store.device?.link ?? "USB")
        case .bluetooth:
            let pct = store.bluetoothDevice?.batteryLevel.map { ", \($0)%" } ?? ""
            return "BT\(pct)"
        case .loading:
            return "Reading"
        case .failed:
            return "Error"
        case .searching:
            return "Offline"
        }
    }

    private var mouseValue: String {
        guard let info = mouse.info else { return "Offline" }
        let link = DeviceStatusPill.shortLink(info.link)
        let pct = info.battery.map { ", \($0)%" } ?? ""
        return "\(link)\(pct)"
    }

    var body: some View {
        let content = HStack(spacing: 0) {
            Button {
                store.enterNumpadStudio()
            } label: {
                NumpadStatusPill(compact: true, bare: true)
            }
            .buttonStyle(PressScaleButtonStyle())
            .help("Open Numpad Studio (⌘1) · \(numpadValue)")
            .accessibilityLabel("DS21 Numpad")
            .accessibilityValue(numpadValue)

            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1, height: 12)
                .accessibilityHidden(true)

            Button {
                store.enterStudio()
            } label: {
                StatusPill(compact: true, bare: true)
            }
            .buttonStyle(PressScaleButtonStyle())
            .help("Open Keyboard Studio (⌘2) · \(keyboardValue)")
            .accessibilityLabel("E-68 Keyboard")
            .accessibilityValue(keyboardValue)

            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1, height: 12)
                .accessibilityHidden(true)

            Button {
                store.enterMouseStudio()
            } label: {
                MouseStatusPill(compact: true, bare: true)
            }
            .buttonStyle(PressScaleButtonStyle())
            .help("Open Mouse Studio (⌘3) · \(mouseValue)")
            .accessibilityLabel("G7 Mouse")
            .accessibilityValue(mouseValue)
        }
        .accessibilityElement(children: .contain)
        .environment(\.insideGlassPanel, true)
        .padding(.horizontal, 4)
        .frame(height: Hit.bar)
        .fixedSize()

        if inToolbar && !env.resolver.isSolid {
            content
        } else {
            content.glassSurface(elevation: .low)
        }
    }
}

/// World, day or night, lamp inside a shared floating pill.
struct DeskAmbienceBar: View {
    var inToolbar = false
    private let env = GlassEnvironment()
    @AppStorage(AmbienceKeys.deskLampOn) private var deskLampOn = true
    @AppStorage(AmbienceKeys.deskLampBrightness) private var deskLampBrightness = 1.0
    @AppStorage(AmbienceKeys.deskLampColor) private var deskLampColor: DeskLampColor = .warm
    @AppStorage(AmbienceKeys.deskMood) private var deskMood: DeskMood = .daylight
    @AppStorage(AmbienceKeys.deskScenario) private var deskScenario: DeskScenario = .defaultScenario

    var body: some View {
        let content = HStack(spacing: 1) {
            ScenarioPickerControl(scenario: $deskScenario)
            AmbienceToggle(symbol: deskMood.symbol, label: "Night Lighting", isOn: Binding(
                get: { deskMood == .midnight },
                set: { night in withAnimation(Motion.swap) { deskMood = night ? .midnight : .daylight } }
            ))
            DeskLampControl(isOn: $deskLampOn, brightness: $deskLampBrightness, color: $deskLampColor)
        }
        .accessibilityElement(children: .contain)
        .environment(\.insideGlassPanel, true)
        .padding(.horizontal, 3)
        .frame(height: Hit.bar)

        if inToolbar && !env.resolver.isSolid {
            content
        } else {
            content.glassSurface(elevation: .low)
        }
    }
}

/// Icon toggle inside the desk's ambience bar.
private struct AmbienceToggle: View {
    let symbol: String
    let label: String
    @Binding var isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false
    @ViewState private var hoverTick = 0

    var body: some View {
        Button {
            if !reduceMotion { hoverTick += 1 }
            isOn.toggle()
        } label: {
            HoverSymbol(
                systemName: symbol,
                font: .system(size: SuiteIcon.toolbar, weight: .medium),
                active: isOn,
                hoverTick: hoverTick
            )
            .imageScale(.medium)
            .foregroundStyle(isOn ? Color.primary : Ink.secondary)
            .frame(width: SuiteIcon.toolbarFrame, height: Hit.compact)
            .glassSelectable(Capsule(), selected: isOn, hovering: hovering)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// The desk lamp: click to open its switch, brightness and colour.
private struct DeskLampControl: View {
    @Binding var isOn: Bool
    @Binding var brightness: Double
    @Binding var color: DeskLampColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var showPanel = false
    @ViewState private var hovering = false
    @ViewState private var hoverTick = 0

    var body: some View {
        Button {
            if !reduceMotion { hoverTick += 1 }
            showPanel.toggle()
        } label: {
            HoverSymbol(
                systemName: isOn ? "lamp.desk.fill" : "lamp.desk",
                font: .system(size: SuiteIcon.toolbar, weight: .medium),
                active: isOn,
                hoverTick: hoverTick
            )
            .imageScale(.medium)
            .foregroundStyle(isOn ? Color.primary : Ink.secondary)
            .frame(width: SuiteIcon.toolbarFrame, height: Hit.compact)
            .glassSelectable(Capsule(), selected: isOn, hovering: hovering)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
        .onHover { hovering = $0 }
        .help("Desk Lamp")
        .accessibilityLabel("Desk Lamp")
        .accessibilityValue(isOn ? "On" : "Off")
        .popover(isPresented: $showPanel, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Desk lamp", isOn: $isOn)
                    .toggleStyle(AccentSwitchStyle())
                    .font(.studioMeta.weight(.medium))

                HStack(spacing: 8) {
                    Image(systemName: "sun.min")
                        .accessibilityHidden(true)
                    Slider(value: $brightness, in: 0.3...2.5)
                        .controlSize(.small)
                        .accessibilityLabel("Desk Lamp Brightness")
                    Image(systemName: "sun.max.fill")
                        .accessibilityHidden(true)
                }
                .font(.studioMeta)
                .foregroundStyle(Ink.secondary)
                .disabled(!isOn)

                HStack(spacing: 4) {
                    ForEach(DeskLampColor.allCases) { option in
                        Button {
                            color = option
                        } label: {
                            Circle()
                                .fill(option.swatch)
                                .frame(width: 20, height: 20)
                                .overlay(Circle().strokeBorder(Color.primary.opacity(option == color ? 0.9 : 0.18), lineWidth: option == color ? 2 : 1))
                                .frame(width: Hit.compact, height: Hit.compact)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(option.title)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(option == color ? .isSelected : [])
                    }
                }
                .disabled(!isOn)
                .opacity(isOn ? 1 : 0.45)
            }
            .padding(14)
            .frame(width: 190)
            .environment(\.insideGlassPanel, true)
            .studioAppearance()
        }
    }
}

/// The current world as an icon and name; opens a small grid of all of them.
private struct ScenarioPickerControl: View {
    @Binding var scenario: DeskScenario
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var showPicker = false
    @ViewState private var hovering = false
    @ViewState private var hoverTick = 0

    var body: some View {
        Button {
            if !reduceMotion { hoverTick += 1 }
            showPicker.toggle()
        } label: {
            HStack(spacing: 6) {
                HoverSymbol(
                    systemName: scenario.symbol,
                    font: .system(size: SuiteIcon.toolbar, weight: .medium),
                    active: showPicker,
                    hoverTick: hoverTick
                )
                .imageScale(.medium)
                ViewThatFits(in: .horizontal) {
                    Text(scenario.title)
                        .font(.studioMeta.weight(.medium))
                        .lineLimit(1)
                    EmptyView()
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: Hit.compact)
            .glassSelectable(Capsule(), selected: showPicker, hovering: hovering)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
        .onHover { hovering = $0 }
        .help("World: \(scenario.title)")
        .accessibilityLabel("World")
        .accessibilityValue(scenario.title)
        .popover(isPresented: $showPicker, arrowEdge: .top) {
            ScenarioPickerPopover(selection: $scenario)
        }
    }
}

private struct ScenarioPickerPopover: View {
    @Binding var selection: DeskScenario
    private let columns = Array(repeating: GridItem(.fixed(132), spacing: 4), count: 2)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(DeskScenario.allCases) { item in
                ScenarioRow(item: item, selected: item == selection) {
                    selection = item
                }
            }
        }
        .padding(8)
        .environment(\.insideGlassPanel, true)
        .studioAppearance()
    }
}

private struct ScenarioRow: View {
    let item: DeskScenario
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
            HStack(spacing: 8) {
                HoverSymbol(
                    systemName: item.symbol,
                    font: .system(size: SuiteIcon.row, weight: .medium),
                    active: selected,
                    hoverTick: hoverTick
                )
                .imageScale(.medium)
                .foregroundStyle(selected ? Color.primary : Ink.secondary)
                .frame(width: SuiteIcon.rowFrame)
                Text(item.title)
                    .font(.studioMeta.weight(selected ? .semibold : .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .frame(height: Hit.compact)
            .glassSelectable(RoundedRectangle(cornerRadius: Corner.inner, style: .continuous), selected: selected, hovering: hovering)
            .contentShape(RoundedRectangle(cornerRadius: Corner.inner, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle())
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
