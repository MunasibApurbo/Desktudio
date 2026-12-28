import Foundation
import Carbon.HIToolbox

/// VIA v12 exposes the keymap but no live layer selector. Keep the user's
/// numeric bindings in a recoverable snapshot and change only the mode cells.
/// A transparent layer 5 makes an already-latched legacy TG(5) harmless.
struct DS21ModeMap {
    static let toggle = DS21Trigger(matrixIndex: DS21TwoSetup.numKeyIndex,
                                    qmkCode: 0x036F, virtualKey: UInt16(kVK_F20),
                                    modifiers: CGEventFlags([.maskControl, .maskShift]).rawValue)
    // Panel overrides use TO so the next physical press establishes a known
    // firmware layer on legacy maps. Normal operation keeps `native` (`TG(5)` + Layer 5)
    // permanently on the DS21 so pressing Num toggles modes even without the app.
    static let enter: UInt16 = 0x5205
    static let leave: UInt16 = 0x5200
    static let knobMatrixIndices: Set<Int> = Set(
        (0..<4).flatMap { c in
            [DS21Layout.index(row: 0, col: c), DS21Layout.index(row: 6, col: c), DS21Layout.index(row: 7, col: c)]
        }
    )
    let native: [[UInt16]]
    let numeric: [[UInt16]]
    let productivity: [[UInt16]]

    init?(original: [[UInt16]]) {
        guard original.count == DS21Layout.layerCount,
              original.allSatisfy({ $0.count == DS21Layout.cellsPerLayer }),
              ![Self.enter, Self.leave, Self.toggle.qmkCode].contains(original[0][Self.toggle.matrixIndex]) else { return nil }
        var base = original
        let layer = DS21TwoSetup.productivityLayer
        let num = Self.toggle.matrixIndex
        let installed = DS21TwoSetup.isInstalled(in: original)
        guard installed || ([num] + DS21TwoSetup.triggers.map { $0.matrixIndex }).allSatisfy({
            original[layer][$0] <= Keycodes.transparent
        }) else { return nil }
        base[layer][num] = Keycodes.transparent
        base[0][num] = DS21TwoSetup.toggleProductivityCode
        for trigger in DS21TwoSetup.triggers { base[layer][trigger.matrixIndex] = trigger.qmkCode }
        native = base
        for trigger in DS21TwoSetup.triggers { base[layer][trigger.matrixIndex] = Keycodes.transparent }
        base[0][num] = Self.enter
        numeric = base
        for trigger in DS21TwoSetup.triggers {
            base[0][trigger.matrixIndex] = trigger.qmkCode
        }
        base[0][num] = Self.leave
        productivity = base
    }

    func target(_ mode: DS21SetupMode) -> [[UInt16]] {
        mode == .productivity ? productivity : numeric
    }

    func withCustomNumpadKnobs(_ map: [[UInt16]], enabled: Bool) -> [[UInt16]] {
        withCustomNumpadKnobs(map, cells: enabled ? Self.knobMatrixIndices : [])
    }

    /// Replaces only the specified Layer 0 knob cells with silent trigger codes so
    /// unmodified Numpad knobs remain 100% native hardware QMK bindings.
    func withCustomNumpadKnobs(_ map: [[UInt16]], cells: Set<Int>) -> [[UInt16]] {
        let active = cells.intersection(Self.knobMatrixIndices)
        guard !active.isEmpty else { return map }
        var out = map
        for index in active {
            if let trigger = DS21TwoSetup.triggerByMatrix[index] {
                out[0][index] = trigger.qmkCode
            }
        }
        return out
    }

    // VIA can change bindings immediately, but only a switch event can run TO.
    // A panel request makes the next Num press confirm the requested layer.
    func awaitingNum(_ mode: DS21SetupMode) -> [[UInt16]] {
        var map = target(mode)
        map[0][DS21TwoSetup.numKeyIndex] = mode == .productivity ? Self.enter : Self.leave
        return map
    }

    /// True when the live keymap keeps hardware `TG(5)` on `Num`, all 28 Layer 5 triggers intact,
    /// and Layer 0 digits intact (allowing optional silent trigger codes on Layer 0 knob cells).
    func isNative(_ live: [[UInt16]]) -> Bool {
        guard live.count == native.count else { return false }
        for l in live.indices {
            guard live[l].count == native[l].count else { return false }
            if l == 0 {
                for i in live[l].indices {
                    let code = live[l][i]
                    if code == native[0][i] { continue }
                    if Self.knobMatrixIndices.contains(i), code == DS21TwoSetup.triggerByMatrix[i]?.qmkCode { continue }
                    return false
                }
            } else if live[l] != native[l] {
                return false
            }
        }
        return true
    }

    /// Accept interrupted writes, but never overwrite unrelated edits.
    func recognizes(_ live: [[UInt16]], original: [[UInt16]]) -> Bool {
        guard live.count == numeric.count, original.count == numeric.count else { return false }
        for l in live.indices {
            guard live[l].count == numeric[l].count, original[l].count == numeric[l].count else { return false }
            for i in live[l].indices {
                let code = live[l][i]
                if l == 0 && i == Self.toggle.matrixIndex && code == Self.toggle.qmkCode { continue }
                if l == 0 && Self.knobMatrixIndices.contains(i) && code == DS21TwoSetup.triggerByMatrix[i]?.qmkCode { continue }
                if code != native[l][i] && code != original[l][i] && code != numeric[l][i] && code != productivity[l][i] { return false }
            }
        }
        return true
    }
}
