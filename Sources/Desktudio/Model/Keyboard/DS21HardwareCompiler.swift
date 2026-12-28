import Carbon.HIToolbox
import Foundation

/// Compiles Numpad (Layer 0) and up to 5 Productivity profiles (Layers `5, 6, 7, 4, 1`)
/// into pure standalone QMK keycodes directly on the DS21 (`4B70:4B70`).
///
/// Switching with zero app running:
/// - **Numpad (Layer 0)**: `Num` (`TO(5)`) enters the primary Productivity profile (white `5` light ON).
///   `Hold /` keeps factory RGB Matrix controls on Layer 2; `Hold *` keeps Layer 3.
/// - **Productivity (Layers 5, 6, 7, 4, 1)**: `Num` (`TO(0)`) returns straight to Numpad from any profile,
///   and the wide `0` key cycles to the next compiled profile (`5 → 6 → 7 → 4 → 1 → 5`) whenever that
///   key is assigned to an app-only action (`launchSkydive`).
enum DS21HardwareCompiler {
    /// Free VIA v12 layers reserved for standalone Productivity profiles (Layer 5 first for the white `5` LED).
    /// Layer 2 (`Hold /` RGB Matrix) and Layer 3 (`Hold *`) stay untouched.
    static let profileLayerOrder: [Int] = [5, 6, 7, 4, 1]
    static let toBaseV12: UInt16 = 0x5200

    static func toLayer(_ layer: Int) -> UInt16 {
        toBaseV12 | UInt16(layer & 0x0F)
    }

    struct Compiled {
        let keymap: [[UInt16]]
        let macros: [[MacroStep]]
        let macroImage: [UInt8]
        let macroNames: [String]
        let ownedMacroSlots: Set<Int>
        let profileLayers: [UUID: Int]
        let appRequiredSlots: Set<Int>
        let simplifiedEncoderSlots: Set<Int>
        let outOfMacroSpace: Bool
    }

    static func qmkModifiers(for flags: CGEventFlags) -> UInt16 {
        var bits: UInt16 = 0
        if flags.contains(.maskControl) { bits |= 0x0100 }
        if flags.contains(.maskShift) { bits |= 0x0200 }
        if flags.contains(.maskAlternate) { bits |= 0x0400 }
        if flags.contains(.maskCommand) { bits |= 0x0800 }
        return bits
    }

    private static func qmkModifierHIDCodes(_ modBits: UInt16) -> [UInt8] {
        var out = [UInt8]()
        if modBits & 0x0100 != 0 { out.append(0xE0) } // LCtrl
        if modBits & 0x0200 != 0 { out.append(0xE1) } // LShift
        if modBits & 0x0400 != 0 { out.append(0xE2) } // LOpt
        if modBits & 0x0800 != 0 { out.append(0xE3) } // LCmd
        return out
    }

    /// Best QMK 16-bit keycode for an action on a key switch or knob press.
    /// Returns `nil` for actions that only macOS software can perform (e.g. launching Skydive).
    static func qmkCode(for action: DS21Action, browserTabs: Bool) -> UInt16? {
        switch action {
        case .disabled: return Keycodes.none
        case .scrollUp: return 0x00D9          // MS_WHLU / KC_WH_U (QMK 0.19+ / VIA v12)
        case .scrollDown: return 0x00DA        // MS_WHLD / KC_WH_D
        case .scrollLeft: return 0x00DB        // MS_WHLL / KC_WH_L
        case .scrollRight: return 0x00DC       // MS_WHLR / KC_WH_R
        case .scrollPageUp: return 0x004B
        case .scrollPageDown: return 0x004E
        case .scrollTop: return 0x0852         // Cmd+Up
        case .scrollBottom: return 0x0851      // Cmd+Down
        case .mediaScrubBack, .scrubBack, .seekBack5, .promptCharBack: return 0x0050
        case .mediaScrubForward, .scrubForward, .seekForward5, .promptCharForward: return 0x004F
        case .frameBack: return 0x0036         // ,
        case .frameForward: return 0x0037      // .
        case .seekBack10: return 0x000D        // J
        case .seekForward10: return 0x000F     // L
        case .playPauseSpace: return 0x002C
        case .playPauseMedia: return 0x00AE
        case .speedDown: return 0x0236         // Shift+,
        case .speedUp: return 0x0237           // Shift+.
        case .fullscreenVideo: return 0x0009   // F
        case .prevTab: return browserTabs ? 0x0A2F : 0x032B  // Cmd+Shift+[ or Ctrl+Shift+Tab
        case .nextTab: return browserTabs ? 0x0A30 : 0x012B  // Cmd+Shift+] or Ctrl+Tab
        case .newTab: return 0x0817            // Cmd+T
        case .closeTab: return 0x081A          // Cmd+W
        case .reopenTab: return 0x0A17         // Cmd+Shift+T
        case .browserBack: return 0x082F       // Cmd+[
        case .browserForward: return 0x0830    // Cmd+]
        case .reload, .runBuild: return 0x0815 // Cmd+R
        case .addressBar, .toggleAgentPanel: return 0x080F // Cmd+L
        case .spotlight: return 0x082C         // Cmd+Space
        case .switchApp: return 0x082B         // Cmd+Tab
        case .quickOpen: return 0x0813         // Cmd+P
        case .commandPalette: return 0x0A13    // Cmd+Shift+P
        case .undo: return 0x081D              // Cmd+Z
        case .redo: return 0x0A1D              // Cmd+Shift+Z
        case .cut: return 0x081B               // Cmd+X
        case .copy: return 0x0806              // Cmd+C
        case .paste: return 0x0819             // Cmd+V
        case .selectAll: return 0x0804         // Cmd+A
        case .find: return 0x0809              // Cmd+F
        case .save: return 0x0816              // Cmd+S
        case .duplicate: return 0x0807         // Cmd+D
        case .commentLine: return 0x0838       // Cmd+/
        case .formatCode: return 0x0609        // Shift+Opt+F
        case .toggleSidebar: return 0x0805     // Cmd+B
        case .exportFile: return 0x0A08        // Cmd+Shift+E
        case .enter: return 0x0028
        case .escape: return 0x0029
        case .backspace: return 0x002A
        case .deleteForward: return 0x004C
        case .missionControl: return 0x0152    // Ctrl+Up
        case .appExpose: return 0x0151         // Ctrl+Down
        case .previousSpace: return 0x0150     // Ctrl+Left
        case .nextSpace: return 0x014F         // Ctrl+Right
        case .zoomIn: return 0x082E            // Cmd+=
        case .zoomOut: return 0x082D           // Cmd+-
        case .zoomReset: return 0x0827         // Cmd+0
        case .screenshot: return 0x0A21        // Cmd+Shift+4
        case .lockScreen: return 0x0914        // Ctrl+Cmd+Q
        case .calculator: return 0x00B2
        case .volumeUp: return 0x00A9
        case .volumeDown: return 0x00AA
        case .mute: return 0x00A8
        case .prevTrack: return 0x00AC
        case .nextTrack: return 0x00AB
        case .spotifySeekBack: return 0x0A50   // Cmd+Shift+Left
        case .spotifySeekForward: return 0x0A4F // Cmd+Shift+Right
        case .spotifyShuffle: return 0x0416    // Opt+S
        case .spotifyRepeat: return 0x0415     // Opt+R
        case .spotifyQueue: return 0x0614      // Opt+Shift+Q
        case .quickSearch: return 0x080E       // Cmd+K
        case .aiChat: return 0x0808            // Cmd+E
        case .newChat: return 0x0811           // Cmd+N
        case .tempChat: return 0x0A11          // Cmd+Shift+N
        case .toggleTerminal: return 0x080D    // Cmd+J
        case .submitPrompt: return 0x0828      // Cmd+Return
        case .newLine: return 0x0228           // Shift+Return
        case .quickInvoke: return 0x042C       // Opt+Space
        case .toggleSidebarShift: return 0x0A16 // Cmd+Shift+S
        case .promptWordBack: return 0x0450    // Opt+Left
        case .promptWordForward: return 0x044F // Opt+Right
        case .lineStart: return 0x0850         // Cmd+Left
        case .lineEnd: return 0x084F           // Cmd+Right
        case .deleteWordBack: return 0x042A    // Opt+Backspace
        case .deleteLineBack: return 0x082A    // Cmd+Backspace
        case .historyPrev: return 0x0052       // Up
        case .historyNext: return 0x0051       // Down
        case .acceptSuggestion: return 0x002B  // Tab
        case .slashCommand: return 0x0038      // /
        case .attachContext: return 0x021F     // Shift+2 (@)
        case .interruptRun: return 0x0106      // Ctrl+C
        case .keystroke(let ks):
            guard let usage = MacKeyMap.usage[ks.keyCode] else { return nil }
            return qmkModifiers(for: ks.flags) | UInt16(usage)
        case .launchSkydive, .typeText:
            return nil
        }
    }

    /// Safe unmodified 8-bit HID fallback for encoder rotation slots on stock DS21 firmware
    /// (which drops high-byte modifier bits on matrix rows 6 & 7).
    private static func unmodifiedEncoderFallback(for action: DS21Action) -> UInt16? {
        switch action {
        case .scrollUp, .scrollTop, .missionControl: return 0x0052
        case .scrollDown, .scrollBottom, .appExpose: return 0x0051
        case .scrollLeft, .previousSpace, .browserBack, .prevTab, .promptWordBack, .lineStart, .spotifySeekBack, .scrubBack, .mediaScrubBack, .seekBack5:
            return 0x0050
        case .scrollRight, .nextSpace, .browserForward, .nextTab, .promptWordForward, .lineEnd, .spotifySeekForward, .scrubForward, .mediaScrubForward, .seekForward5:
            return 0x004F
        case .scrollPageUp: return 0x004B
        case .scrollPageDown: return 0x004E
        case .zoomIn: return 0x002E
        case .zoomOut: return 0x002D
        case .deleteWordBack, .deleteLineBack: return 0x002A
        case .undo, .redo: return nil
        default: return nil
        }
    }

    private static func macroSteps(for qmk: UInt16) -> [MacroStep] {
        let modBits = qmk & 0xFF00
        let key = UInt8(qmk & 0x00FF)
        guard key != 0 else { return [] }
        let mods = qmkModifierHIDCodes(modBits)
        var steps = mods.map { MacroStep(kind: .down, key: $0) }
        steps.append(MacroStep(kind: .tap, key: key))
        steps.append(contentsOf: mods.reversed().map { MacroStep(kind: .up, key: $0) })
        return steps
    }

    static func actionNeedsApp(_ action: DS21Action) -> Bool {
        action == .launchSkydive
    }

    static func actionIsSimplifiedOnStandalone(_ action: DS21Action) -> Bool {
        switch action {
        case .mediaScrubBack, .mediaScrubForward, .scrubBack, .scrubForward:
            return true
        default:
            return false
        }
    }

    /// Assigns `primaryProfileID` to Layer 5 (white `5` light) and places remaining profiles
    /// on the other free DS21 layers (`6, 7, 4, 1`).
    static func layerAssignments(for profiles: [DS21AppProfile], primaryProfileID: UUID?) -> [(profile: DS21AppProfile, layer: Int)] {
        guard !profiles.isEmpty else { return [] }
        let ordered: [DS21AppProfile]
        if let primaryProfileID, let idx = profiles.firstIndex(where: { $0.id == primaryProfileID }) {
            ordered = Array(profiles[idx...]) + Array(profiles[..<idx])
        } else {
            ordered = profiles
        }
        return Array(zip(ordered.prefix(profileLayerOrder.count), profileLayerOrder))
    }

    static func compile(
        originalKeymap: [[UInt16]],
        numpadKnobs: [DS21KnobActions],
        profiles: [DS21AppProfile],
        primaryProfileID: UUID?,
        knobPairing: DS21KnobPairing,
        invertedKnobs: Set<Int>,
        existingMacros: [[MacroStep]],
        existingMacroNames: [String],
        ownedMacroSlots: Set<Int>,
        macroCount: Int = DS21Layout.macroCount,
        macroBufferSize: Int = DS21Layout.defaultMacroBufferSize,
        useEncoderMacros: Bool = false
    ) -> Compiled {
        var keymap = originalKeymap
        while keymap.count < DS21Layout.layerCount {
            keymap.append(Array(repeating: Keycodes.transparent, count: DS21Layout.cellsPerLayer))
        }
        let assignments = layerAssignments(for: profiles, primaryProfileID: primaryProfileID)
        var profileLayers = [UUID: Int]()
        for pair in assignments { profileLayers[pair.profile.id] = pair.layer }

        // Start from existing macros, freeing only slots previously owned by standalone compilation.
        var macros = existingMacros
        while macros.count < macroCount { macros.append([]) }
        var macroNames = existingMacroNames
        while macroNames.count < macroCount { macroNames.append("") }
        for slot in ownedMacroSlots where slot >= 0 && slot < macroCount {
            macros[slot] = []
            macroNames[slot] = ""
        }

        let usableBytes = VIA.usableMacroBytes(bufferSize: macroBufferSize)
        var newOwned = Set<Int>()
        var macroBySteps: [[MacroStep]: UInt16] = [:]
        var outOfMacroSpace = false

        func allocateMacro(steps: [MacroStep], label: String) -> UInt16? {
            guard !steps.isEmpty else { return nil }
            if let existing = macroBySteps[steps] { return existing }
            guard let free = (0..<macroCount).first(where: { macros[$0].isEmpty && !newOwned.contains($0) }) else {
                outOfMacroSpace = true
                return nil
            }
            let prev = macros[free]
            macros[free] = steps
            if MacroCodec.image(macros).count > usableBytes {
                macros[free] = prev
                outOfMacroSpace = true
                return nil
            }
            newOwned.insert(free)
            macroNames[free] = label
            let code = Keycodes.macroBaseV11 + UInt16(free)
            macroBySteps[steps] = code
            return code
        }

        var appRequired = Set<Int>()
        var simplified = Set<Int>()

        func encodeSlot(_ action: DS21Action, matrixIndex: Int, isEncoderTurn: Bool, fallback: UInt16, browserTabs: Bool, spotifySeek: Bool, nextProfileLayer: Int?) -> UInt16 {
            if actionNeedsApp(action) {
                // In multi-profile standalone mode, wide `0` cycles to the next hardware profile layer!
                if let nextProfileLayer, matrixIndex == DS21Layout.index(row: 5, col: 0) {
                    return toLayer(nextProfileLayer)
                }
                appRequired.insert(matrixIndex)
                return Keycodes.none
            }
            if actionIsSimplifiedOnStandalone(action) {
                simplified.insert(matrixIndex)
            }
            if case .typeText(let text) = action {
                let clean = MacroCodec.sanitize(text)
                guard !clean.isEmpty else { return Keycodes.none }
                let steps = [MacroStep(kind: .text, text: clean)]
                return allocateMacro(steps: steps, label: "DS21: \(clean.prefix(16))") ?? Keycodes.none
            }
            let resolvedAction: DS21Action
            if spotifySeek && useEncoderMacros && isEncoderTurn {
                switch action {
                case .mediaScrubBack, .scrubBack: resolvedAction = .spotifySeekBack
                case .mediaScrubForward, .scrubForward: resolvedAction = .spotifySeekForward
                default: resolvedAction = action
                }
            } else {
                resolvedAction = action
            }
            guard let qmk = qmkCode(for: resolvedAction, browserTabs: browserTabs) else {
                return Keycodes.none
            }
            if isEncoderTurn && qmk > 0x00FF {
                if useEncoderMacros, let macroCode = allocateMacro(steps: macroSteps(for: qmk), label: "DS21: \(resolvedAction.title)") {
                    return macroCode
                }
                simplified.insert(matrixIndex)
                return unmodifiedEncoderFallback(for: resolvedAction) ?? fallback
            }
            return qmk
        }

        // Layer 0: Numpad. `Num` uses TO(5) to enter the primary profile (white `5` light ON).
        // Replace `LT(4, -)` with plain keypad `-` (`0x0056`) so Layer 4 stays dedicated to standalone profiles.
        keymap[0][DS21TwoSetup.numKeyIndex] = toLayer(assignments.first?.layer ?? DS21TwoSetup.productivityLayer)
        if assignments.contains(where: { $0.layer == 4 }) {
            keymap[0][DS21Layout.index(row: 1, col: 3)] = 0x0056
        }
        for k in 0..<min(4, numpadKnobs.count) {
            let knob = numpadKnobs[k]
            let pressIdx = DS21Layout.index(row: 0, col: k)
            let ccwIdx = knobPairing.matrixIndex(knob: k, clockwise: invertedKnobs.contains(k))
            let cwIdx = knobPairing.matrixIndex(knob: k, clockwise: !invertedKnobs.contains(k))
            keymap[0][pressIdx] = encodeSlot(knob.press, matrixIndex: pressIdx, isEncoderTurn: false, fallback: originalKeymap[0][pressIdx], browserTabs: false, spotifySeek: false, nextProfileLayer: nil)
            keymap[0][ccwIdx] = encodeSlot(knob.ccw, matrixIndex: ccwIdx, isEncoderTurn: true, fallback: originalKeymap[0][ccwIdx], browserTabs: false, spotifySeek: false, nextProfileLayer: nil)
            keymap[0][cwIdx] = encodeSlot(knob.cw, matrixIndex: cwIdx, isEncoderTurn: true, fallback: originalKeymap[0][cwIdx], browserTabs: false, spotifySeek: false, nextProfileLayer: nil)
        }

        // Compile every assigned Productivity profile directly onto its own DS21 hardware layer (`5, 6, 7, 4, 1`).
        for (pos, entry) in assignments.enumerated() {
            let profile = entry.profile
            let layer = entry.layer
            let nextLayer = assignments.count > 1 ? assignments[(pos + 1) % assignments.count].layer : nil
            let browserTabs = profile.id == DS21AppProfile.browsersID
            let spotifySeek = profile.id == DS21AppProfile.musicID

            var layerMap = Array(repeating: Keycodes.none, count: DS21Layout.cellsPerLayer)
            // `Num` returns straight to Layer 0 (Numpad) from any standalone Productivity profile.
            layerMap[DS21TwoSetup.numKeyIndex] = toLayer(0)

            for slot in DS21TwoSetup.productivityKeySlots {
                layerMap[slot.index] = encodeSlot(
                    profile.action(forKeyIndex: slot.index),
                    matrixIndex: slot.index,
                    isEncoderTurn: false,
                    fallback: Keycodes.none,
                    browserTabs: browserTabs,
                    spotifySeek: spotifySeek,
                    nextProfileLayer: nextLayer
                )
            }
            for k in 0..<min(4, profile.knobs.count) {
                let knob = profile.knobs[k]
                let pressIdx = DS21Layout.index(row: 0, col: k)
                let ccwIdx = knobPairing.matrixIndex(knob: k, clockwise: invertedKnobs.contains(k))
                let cwIdx = knobPairing.matrixIndex(knob: k, clockwise: !invertedKnobs.contains(k))
                layerMap[pressIdx] = encodeSlot(knob.press, matrixIndex: pressIdx, isEncoderTurn: false, fallback: Keycodes.none, browserTabs: browserTabs, spotifySeek: spotifySeek, nextProfileLayer: nil)
                layerMap[ccwIdx] = encodeSlot(knob.ccw, matrixIndex: ccwIdx, isEncoderTurn: true, fallback: Keycodes.none, browserTabs: browserTabs, spotifySeek: spotifySeek, nextProfileLayer: nil)
                layerMap[cwIdx] = encodeSlot(knob.cw, matrixIndex: cwIdx, isEncoderTurn: true, fallback: Keycodes.none, browserTabs: browserTabs, spotifySeek: spotifySeek, nextProfileLayer: nil)
            }
            keymap[layer] = layerMap
        }

        // Clear any unused reserved profile layers so stale bindings can never fire.
        let usedLayers = Set(assignments.map(\.layer))
        for unused in profileLayerOrder where !usedLayers.contains(unused) {
            keymap[unused] = Array(repeating: Keycodes.transparent, count: DS21Layout.cellsPerLayer)
        }

        return Compiled(
            keymap: keymap,
            macros: macros,
            macroImage: MacroCodec.image(macros),
            macroNames: macroNames,
            ownedMacroSlots: newOwned,
            profileLayers: profileLayers,
            appRequiredSlots: appRequired,
            simplifiedEncoderSlots: simplified,
            outOfMacroSpace: outOfMacroSpace
        )
    }

    static let managedLayers: [Int] = [0] + profileLayerOrder

    /// True when the live keymap uses standalone `TO(...)` switching (`Num = TO(profile)` on L0, `TO(0)` on a profile layer).
    static func looksLikeStandalone(_ keymap: [[UInt16]]) -> Bool {
        let num = DS21TwoSetup.numKeyIndex
        guard keymap.count > DS21TwoSetup.productivityLayer,
              keymap[0].count > num else { return false }
        let l0Num = keymap[0][num]
        guard profileLayerOrder.contains(where: { toLayer($0) == l0Num }) else { return false }
        return profileLayerOrder.contains { layer in
            layer < keymap.count && keymap[layer].count > num && keymap[layer][num] == toLayer(0)
        }
    }

    static func matches(compiled: Compiled, keymap: [[UInt16]], macroImage: [UInt8]) -> Bool {
        for layer in managedLayers {
            guard layer < keymap.count, layer < compiled.keymap.count else { return false }
            for slot in DS21Layout.all {
                let i = slot.index
                if keymap[layer][i] != compiled.keymap[layer][i] { return false }
            }
        }
        return compiled.macroImage == macroImage
    }
}
