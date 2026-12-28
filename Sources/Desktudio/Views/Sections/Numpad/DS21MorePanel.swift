import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// More panel mirroring Keyboard Studio's `MorePanel` & Mouse Studio's `MouseMorePanel` segmented tabs.
struct DS21MorePanel: View {
    @AppStorage("ds21.moreTab") private var tab = 0
    private let tabs = ["Backup & Reset", "Device"]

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
                case 0: DS21BackupView()
                default: DS21DeviceView()
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

private struct DS21DeviceView: View {
    @ObservedObject private var ds21 = DS21Store.shared

    var body: some View {
        PanelScroll {
            GroupedSection(title: "Connection") {
                if let d = ds21.device {
                    GroupedRow("Numpad", value: d.product)
                    GroupedRow("Maker", value: d.manufacturer.isEmpty ? "Not reported" : d.manufacturer)
                    GroupedRow("Connected by", value: d.link)
                    GroupedRow("Firmware", value: d.firmware)
                    GroupedRow("USB ID", value: d.usbID)
                } else {
                    switch ds21.connection {
                    case .loading:
                        GroupedRow("Numpad", value: "Reading")
                    case .failed(let message):
                        GroupedRow(label: "Numpad", detail: message) {
                            GroupedValue(text: "Not responding")
                        }
                    default:
                        GroupedRow("Numpad", value: "Not connected")
                    }
                }
            }

            if ds21.isReady {
                GroupedSection(title: "Configuration") {
                    GroupedRow("Protocol", value: "VIA \(ds21.protocolVersion)")
                    GroupedRow("Layers", value: "\(ds21.layerCount)")
                    GroupedRow("Remappable positions", value: "\(DS21Layout.keys.count + DS21Layout.extraSlots.count) keys, \(DS21Layout.knobPressSlots.count) knobs")
                    GroupedRow("Macro slots", value: "\(ds21.macroCount)")
                    GroupedRow("Macro memory", value: "\(ds21.macroBytesUsed) / \(ds21.macroCapacity) B")
                    if let hz = ds21.device?.reportRateHz {
                        GroupedRow("Report rate", value: "\(hz) Hz")
                    }
                    GroupedRow("Lighting channel", value: "RGB Matrix (ch 3)")
                    GroupedRow("Backlight", value: "RGB, \(DS21LightingCatalog.selectableEffects.count) effects")
                }
            }

            GroupedSection(title: "Specifications") {
                GroupedRow("Layout", value: "\(DS21Layout.keys.count) keys, \(DS21Layout.knobPressSlots.count) knobs")
                GroupedRow("Matrix", value: "8 × 4")
                GroupedRow("Case", value: "3D-printed stepped wedge")
                GroupedRow("Sockets", value: "5-pin hot-swappable")
                GroupedRow("Rear ports", value: "USB-C, 2 × USB-A")
                GroupedRow("Connections", value: "USB-C")
            }
        }
    }
}

private struct DS21BackupView: View {
    @ObservedObject private var ds21 = DS21Store.shared
    @EnvironmentObject private var store: KeyboardStore
    @ViewState private var pending: DS21Backup?
    @ViewState private var confirmFactory = false
    @ViewState private var confirmErase = false

    var body: some View {
        PanelScroll {
            GroupedSection(title: "Backup") {
                GroupedRow(label: "Save backup") {
                    Button("Export", action: export)
                        .buttonStyle(.glassCapsule(size: .small))
                        .disabled(!ds21.isReady)
                }
                GroupedRow(label: "Restore backup") {
                    Button("Import", action: importFile)
                        .buttonStyle(.glassCapsule(size: .small))
                        .disabled(!ds21.isReady)
                }
            }

            GroupedSection(title: "Reset") {
                GroupedRow(label: "Factory keymap", detail: changedSummary) {
                    Button("Restore") { confirmFactory = true }
                        .buttonStyle(.glassCapsule(.destructive, size: .small))
                        .disabled(!ds21.isReady || changedSummary == nil)
                }
                GroupedRow(label: "Macros") {
                    Button("Erase") { confirmErase = true }
                        .buttonStyle(.glassCapsule(.destructive, size: .small))
                        .disabled(!ds21.isReady || (ds21.storedMacroImage.allSatisfy { $0 == 0 } && !ds21.macrosDirty))
                }
            }
        }
        .confirmationDialog("Restore the factory keymap on every layer?", isPresented: $confirmFactory) {
            Button("Restore Factory Keys", role: .destructive) {
                Task { await ds21.restoreFactoryKeymap() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Erase all macros from the numpad?", isPresented: $confirmErase) {
            Button("Erase Macros", role: .destructive) {
                Task { await ds21.clearMacros() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Restore this backup to the numpad?",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { backup in
            Button("Restore Backup") {
                Task { await ds21.restore(backup) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { backup in
            Text(differenceSummary(backup))
        }
    }

    private var changedSummary: String? {
        let n = (0..<ds21.layerCount).reduce(0) { $0 + ds21.modifiedCount(layer: $1) }
        return n == 0 ? nil : "\(n) key\(n == 1 ? " differs" : "s differ")"
    }

    private func differenceSummary(_ backup: DS21Backup) -> String {
        var keyChanges = 0
        for layer in 0..<min(ds21.layerCount, backup.keymap.count, ds21.keymap.count) {
            let count = min(backup.keymap[layer].count, ds21.keymap[layer].count)
            for idx in 0..<count where backup.keymap[layer][idx] != ds21.keymap[layer][idx] {
                keyChanges += 1
            }
        }
        let restored = (0..<ds21.macroCount).map { $0 < backup.macros.count ? MacroCodec.decode(backup.macros[$0]) : [] }
        let macrosChanged = MacroCodec.image(restored) != ds21.storedMacroImage
        let lightingChanged = backup.lighting != ds21.lighting

        var parts = [String]()
        if keyChanges > 0 { parts.append("\(keyChanges) key\(keyChanges == 1 ? "" : "s")") }
        if macrosChanged { parts.append("macros") }
        if lightingChanged { parts.append("lighting") }
        if parts.isEmpty { return "No changes." }
        return parts.formatted(.list(type: .and))
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "DS21 backup \(Date().formatted(.iso8601.year().month().day())).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try ds21.encodeBackup(ds21.makeBackup())
            try data.write(to: url, options: .atomic)
            store.notify("Backup saved.")
        } catch {
            store.notify("Could not save backup. \(error.localizedDescription)", isError: true)
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            pending = try ds21.decodeBackup(Data(contentsOf: url))
        } catch {
            store.notify("Not a valid backup.", isError: true)
        }
    }
}
