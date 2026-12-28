import AppKit
import Carbon.HIToolbox
import Foundation

/// Active operating mode of the DS21 numpad in the two-setup workflow.
enum DS21SetupMode: String, Codable, CaseIterable, Identifiable {
    case numpad
    case productivity

    var id: String { rawValue }

    var indicatorIndex: Int {
        self == .numpad ? DS21TwoSetup.numKeyIndex : DS21Layout.index(row: 3, col: 1)
    }

    var indicatorRGB: SIMD3<Float> {
        self == .numpad ? SIMD3(0.0, 1.0, 0.62) : SIMD3(repeating: 1.0)
    }

    var title: String {
        switch self {
        case .numpad: "Numpad"
        case .productivity: "Productivity"
        }
    }

    var symbol: String {
        switch self {
        case .numpad: "number"
        case .productivity: "sparkles"
        }
    }
}

/// How the DS21 PCB wires the 8 encoder rotation matrix cells (`r6:c0..c3`, `r7:c0..c3`) to knobs 1–4.
/// Default `.byRow` matches the paired factory codes (`Del/Bspc`, `PgUp/PgDn`, `Prev/Next`, `Vol−/Vol+`).
enum DS21KnobPairing: String, Codable, CaseIterable, Identifiable {
    case byRow
    case byColumn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .byRow: "Row pairs (factory)"
        case .byColumn: "Column pairs"
        }
    }

    func matrixIndex(knob: Int, clockwise: Bool) -> Int {
        switch self {
        case .byRow:
            let row = knob < 2 ? 6 : 7
            let col = (knob % 2) * 2 + (clockwise ? 1 : 0)
            return DS21Layout.index(row: row, col: col)
        case .byColumn:
            let row = clockwise ? 7 : 6
            return DS21Layout.index(row: row, col: knob)
        }
    }

    func knobAction(forMatrixIndex index: Int, invertedKnobs: Set<Int>) -> (knob: Int, clockwise: Bool)? {
        let row = index / DS21Layout.cols
        let col = index % DS21Layout.cols
        guard row == 6 || row == 7 else { return nil }
        let knob: Int
        let rawCW: Bool
        switch self {
        case .byRow:
            knob = (row == 6 ? 0 : 2) + (col / 2)
            rawCW = (col % 2) == 1
        case .byColumn:
            knob = col
            rawCW = (row == 7)
        }
        return (knob, invertedKnobs.contains(knob) ? !rawCW : rawCW)
    }
}

/// A unique, silent, non-printing trigger keycode placed on DS21 Layer 5 so `DS21ProductivityTap`
/// intercepts every key and encoder click/turn with zero collision against the E-68 PRO keyboard
/// and zero EEPROM wear when switching macOS apps.
struct DS21Trigger: Hashable {
    let matrixIndex: Int
    let qmkCode: UInt16
    let virtualKey: UInt16
    let modifiers: UInt64

    var flags: CGEventFlags { CGEventFlags(rawValue: modifiers) }

    static let relevantFlagMask: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
}

/// Layer 5 hardware keymap & macOS trigger lookup table for the DS21 two-setup workflow.
enum DS21TwoSetup {
    /// Dedicated unused VIA v12 layer for Productivity mode (Layers 1–4 stay untouched for factory holds).
    static let productivityLayer = 5
    /// `TG(5)` in modern QMK / VIA v12 (`QK_TOGGLE_LAYER = 0x5260`).
    static let toggleProductivityCode: UInt16 = 0x5260 | UInt16(productivityLayer)
    /// Matrix index of the physical `Num` key (`r1:c0`).
    static let numKeyIndex = DS21Layout.index(row: 1, col: 0)

    /// Ordered list of the 16 remappable physical numpad keys in Productivity mode (all except `Num`).
    static let productivityKeySlots: [DS21Slot] = DS21Layout.keys.filter { $0.index != numKeyIndex }

    private static let modCtrlAlt: UInt64 = CGEventFlags([.maskControl, .maskAlternate]).rawValue
    private static let modCtrlAltShift: UInt64 = CGEventFlags([.maskControl, .maskAlternate, .maskShift]).rawValue
    private static let modCtrlShift: UInt64 = CGEventFlags([.maskControl, .maskShift]).rawValue

    private static let qmkCtrlAlt: UInt16 = 0x0500
    private static let qmkCtrlAltShift: UInt16 = 0x0700
    private static let qmkCtrlShift: UInt16 = 0x0300

    private static let fKeyTable: [(qmk: UInt16, vk: UInt16)] = [
        (0x0068, UInt16(kVK_F13)),
        (0x0069, UInt16(kVK_F14)),
        (0x006A, UInt16(kVK_F15)),
        (0x006B, UInt16(kVK_F16)),
        (0x006C, UInt16(kVK_F17)),
        (0x006D, UInt16(kVK_F18)),
        (0x006E, UInt16(kVK_F19)),
        (0x006F, UInt16(kVK_F20)),
    ]

    /// All 28 silent Layer 5 triggers: 16 numpad keys + 4 knob presses + 8 rotation cells (`r6`, `r7`).
    static let triggers: [DS21Trigger] = {
        var list = [DS21Trigger]()
        list.reserveCapacity(28)

        // 16 physical keys (excluding Num `r1:c0`)
        for (i, slot) in productivityKeySlots.enumerated() {
            let f = fKeyTable[i % 8]
            let isSecondBank = i >= 8
            list.append(DS21Trigger(
                matrixIndex: slot.index,
                qmkCode: (isSecondBank ? qmkCtrlAltShift : qmkCtrlAlt) | f.qmk,
                virtualKey: f.vk,
                modifiers: isSecondBank ? modCtrlAltShift : modCtrlAlt
            ))
        }

        // 4 knob press switches (`r0:c0...c3`)
        for c in 0..<4 {
            let f = fKeyTable[c]
            list.append(DS21Trigger(
                matrixIndex: DS21Layout.index(row: 0, col: c),
                qmkCode: qmkCtrlShift | f.qmk,
                virtualKey: f.vk,
                modifiers: modCtrlShift
            ))
        }

        // Row 6 rotation cells (`r6:c0...c3`).
        // Verified on the physical DS21 (`mao_b70_ds21_encoder`): encoder rotation slots drop 16-bit
        // QMK modifier bits, so they must use unmodified 8-bit HID keycodes (`KC_F13`–`KC_F16`).
        for c in 0..<4 {
            let f = fKeyTable[c]
            list.append(DS21Trigger(
                matrixIndex: DS21Layout.index(row: 6, col: c),
                qmkCode: f.qmk,
                virtualKey: f.vk,
                modifiers: 0
            ))
        }

        // Row 7 rotation cells (`r7:c0...c3`) — unmodified `KC_F17`–`KC_F20`.
        for c in 0..<4 {
            let f = fKeyTable[4 + c]
            list.append(DS21Trigger(
                matrixIndex: DS21Layout.index(row: 7, col: c),
                qmkCode: f.qmk,
                virtualKey: f.vk,
                modifiers: 0
            ))
        }

        return list
    }()

    static let triggerByMatrix: [Int: DS21Trigger] = Dictionary(uniqueKeysWithValues: triggers.map { ($0.matrixIndex, $0) })

    private struct EventKey: Hashable {
        let vk: UInt16
        let mods: UInt64
    }

    private static let triggerByEvent: [EventKey: DS21Trigger] = Dictionary(
        uniqueKeysWithValues: triggers.map { (EventKey(vk: $0.virtualKey, mods: $0.modifiers), $0) }
    )

    static func trigger(forVirtualKey vk: UInt16, flags: CGEventFlags) -> DS21Trigger? {
        let mods = flags.intersection(DS21Trigger.relevantFlagMask).rawValue
        return triggerByEvent[EventKey(vk: vk, mods: mods)]
    }

    /// Builds a target keymap from the current (or factory) keymap changing only Layer 0 `r1:c0` -> `TG(5)`
    /// and Layer 5's 28 silent trigger slots (`r1:c0` on Layer 5 stays `KC_TRNS` so `Num` toggles back cleanly).
    static func makeLayers(from base: [[UInt16]] = DS21Layout.factoryLayers) -> [[UInt16]] {
        var out = base
        while out.count <= productivityLayer {
            out.append(Array(repeating: Keycodes.transparent, count: DS21Layout.cellsPerLayer))
        }
        out[0][numKeyIndex] = toggleProductivityCode

        var layer5 = Array(repeating: Keycodes.transparent, count: DS21Layout.cellsPerLayer)
        // Unused 2u gap cells stay KC_NO (0x0000) to match factory structure.
        layer5[DS21Layout.index(row: 5, col: 1)] = Keycodes.none
        layer5[DS21Layout.index(row: 5, col: 3)] = Keycodes.none
        layer5[numKeyIndex] = Keycodes.transparent
        for trigger in triggers {
            layer5[trigger.matrixIndex] = trigger.qmkCode
        }
        out[productivityLayer] = layer5
        return out
    }

    /// Returns true when Layer 0's `Num` key toggles Layer 5 and all 28 Layer 5 triggers match.
    static func isInstalled(in keymap: [[UInt16]]) -> Bool {
        guard keymap.count > productivityLayer,
              keymap[0].count > numKeyIndex,
              keymap[productivityLayer].count == DS21Layout.cellsPerLayer else { return false }
        guard keymap[0][numKeyIndex] == toggleProductivityCode,
              keymap[productivityLayer][numKeyIndex] == Keycodes.transparent else { return false }
        return triggers.allSatisfy { keymap[productivityLayer][$0.matrixIndex] == $0.qmkCode }
    }
}

/// Logical slot identifiers for the 4 DS21 knobs in a per-app productivity profile.
struct DS21KnobActions: Codable, Hashable {
    static let nowPlaying = DS21KnobActions(ccw: .mediaScrubBack, cw: .mediaScrubForward, press: .playPauseMedia)

    /// Physical factory Layer 0 QMK bindings stored in DS21 EEPROM.
    /// Used to decide which Layer 0 cells need software triggers vs. staying native hardware codes.
    static let numpadHardwareDefaults: [DS21KnobActions] = [
        DS21KnobActions(ccw: .deleteForward, cw: .backspace, press: .escape),
        DS21KnobActions(ccw: .scrollPageUp, cw: .scrollPageDown, press: .calculator),
        DS21KnobActions(ccw: .prevTrack, cw: .nextTrack, press: .playPauseMedia),
        DS21KnobActions(ccw: .volumeDown, cw: .volumeUp, press: .mute),
    ]

    /// Recommended universal actions for the 4 rotary knobs in Numpad mode.
    static let numpadDefaults: [DS21KnobActions] = [
        .nowPlaying,
        DS21KnobActions(ccw: .undo, cw: .redo, press: .calculator),
        DS21KnobActions(ccw: .browserBack, cw: .browserForward, press: .spotlight),
        DS21KnobActions(ccw: .volumeDown, cw: .volumeUp, press: .mute),
    ]

    var ccw: DS21Action
    var cw: DS21Action
    var press: DS21Action
}

/// Every productivity action a DS21 key or rotary encoder can fire inside a macOS app.
enum DS21Action: Codable, Hashable {
    case disabled

    // Scrolling & Video Timeline
    case scrollUp
    case scrollDown
    case scrollPageUp
    case scrollPageDown
    case scrollLeft
    case scrollRight
    case scrollTop
    case scrollBottom
    case mediaScrubBack
    case mediaScrubForward
    case scrubBack
    case scrubForward
    case frameBack
    case frameForward
    case seekBack5
    case seekForward5
    case seekBack10
    case seekForward10
    case playPauseSpace
    case playPauseMedia
    case speedDown
    case speedUp
    case fullscreenVideo

    // Tabs, Browser & Apps
    case prevTab
    case nextTab
    case newTab
    case closeTab
    case reopenTab
    case browserBack
    case browserForward
    case reload
    case addressBar
    case spotlight
    case switchApp
    case quickOpen
    case commandPalette
    case runBuild

    // Editing & Clipboard
    case undo
    case redo
    case cut
    case copy
    case paste
    case selectAll
    case find
    case save
    case duplicate
    case commentLine
    case formatCode
    case toggleSidebar
    case exportFile
    case enter
    case escape
    case backspace
    case deleteForward

    // Spaces, Zoom & Capture
    case missionControl
    case appExpose
    case previousSpace
    case nextSpace
    case zoomIn
    case zoomOut
    case zoomReset
    case screenshot
    case lockScreen
    case calculator

    // Media & Volume
    case volumeUp
    case volumeDown
    case mute
    case prevTrack
    case nextTrack
    case spotifySeekBack
    case spotifySeekForward
    case spotifyShuffle
    case spotifyRepeat
    case spotifyQueue

    // AI & Workspace Apps
    case quickSearch
    case aiChat
    case newChat
    case tempChat
    case toggleAgentPanel
    case toggleTerminal
    case submitPrompt
    case newLine
    case quickInvoke
    // Keep the persisted case name compatible with existing profiles.
    case launchSkydive
    case toggleSidebarShift
    // AI Harness & Prompt Micro-Controls
    case promptCharBack
    case promptCharForward
    case promptWordBack
    case promptWordForward
    case lineStart
    case lineEnd
    case deleteWordBack
    case deleteLineBack
    case historyPrev
    case historyNext
    case acceptSuggestion
    case slashCommand
    case attachContext
    case interruptRun

    // Custom
    case keystroke(Keystroke)
    case typeText(String)

    struct Group: Identifiable {
        let title: String
        let sections: [[DS21Action]]
        var submenus: [Group] = []
        var id: String { title }

        func contains(_ action: DS21Action) -> Bool {
            sections.contains { $0.contains(action) } || submenus.contains { $0.contains(action) }
        }
    }

    static let groups: [Group] = [
        Group(
            title: "Media",
            sections: [
                [.playPauseMedia, .playPauseSpace, .prevTrack, .nextTrack],
                [.volumeUp, .volumeDown, .mute],
                [.mediaScrubBack, .mediaScrubForward, .scrubBack, .scrubForward],
                [.frameBack, .frameForward, .speedDown, .speedUp, .fullscreenVideo],
            ],
            submenus: [
                Group(title: "Fixed Jumps", sections: [
                    [.seekBack5, .seekForward5, .seekBack10, .seekForward10],
                ]),
                Group(title: "Spotify", sections: [
                    [.spotifySeekBack, .spotifySeekForward],
                    [.spotifyShuffle, .spotifyRepeat, .spotifyQueue],
                ]),
            ]
        ),
        Group(title: "Scroll", sections: [
            [.scrollUp, .scrollDown, .scrollLeft, .scrollRight],
            [.scrollPageUp, .scrollPageDown, .scrollTop, .scrollBottom],
        ]),
        Group(title: "Tabs & Browser", sections: [
            [.prevTab, .nextTab, .newTab, .closeTab, .reopenTab],
            [.browserBack, .browserForward, .reload, .addressBar],
        ]),
        Group(title: "Editing", sections: [
            [.undo, .redo],
            [.cut, .copy, .paste, .selectAll],
            [.find, .save, .duplicate],
            [.enter, .escape, .backspace, .deleteForward],
        ]),
        Group(title: "Window & System", sections: [
            [.zoomIn, .zoomOut, .zoomReset],
            [.missionControl, .appExpose, .previousSpace, .nextSpace],
            [.spotlight, .switchApp, .calculator, .screenshot, .lockScreen],
        ]),
        Group(title: "AI & Dev", sections: [
            [.promptCharBack, .promptCharForward, .promptWordBack, .promptWordForward, .lineStart, .lineEnd],
            [.deleteWordBack, .deleteLineBack, .historyPrev, .historyNext],
            [.acceptSuggestion, .slashCommand, .attachContext, .interruptRun],
            [.aiChat, .newChat, .tempChat, .quickSearch, .submitPrompt, .newLine],
            [.toggleSidebar, .toggleSidebarShift, .toggleAgentPanel, .toggleTerminal],
            [.quickOpen, .commandPalette, .runBuild, .commentLine, .formatCode, .exportFile],
            [.quickInvoke, .launchSkydive],
        ]),
    ]

    var allowsRepeat: Bool {
        switch self {
        case .scrollUp, .scrollDown, .scrollPageUp, .scrollPageDown, .scrollLeft, .scrollRight,
             .mediaScrubBack, .mediaScrubForward, .scrubBack, .scrubForward, .frameBack, .frameForward,
             .seekBack5, .seekForward5, .seekBack10, .seekForward10,
             .spotifySeekBack, .spotifySeekForward,
             .promptCharBack, .promptCharForward, .promptWordBack, .promptWordForward,
             .deleteWordBack, .historyPrev, .historyNext,
             .volumeUp, .volumeDown, .undo, .redo, .backspace, .deleteForward, .zoomIn, .zoomOut:
            return true
        default:
            return false
        }
    }

    var title: String {
        switch self {
        case .disabled: "None"
        case .scrollUp: "Scroll Up"
        case .scrollDown: "Scroll Down"
        case .scrollPageUp: "Page Up"
        case .scrollPageDown: "Page Down"
        case .scrollLeft: "Scroll Left"
        case .scrollRight: "Scroll Right"
        case .scrollTop: "Scroll Top"
        case .scrollBottom: "Scroll Bottom"
        case .mediaScrubBack: "Now Playing −"
        case .mediaScrubForward: "Now Playing +"
        case .scrubBack: "Scrub −"
        case .scrubForward: "Scrub +"
        case .frameBack: "Frame −"
        case .frameForward: "Frame +"
        case .seekBack5: "Seek −5s"
        case .seekForward5: "Seek +5s"
        case .seekBack10: "Seek −10s"
        case .seekForward10: "Seek +10s"
        case .playPauseSpace: "Play / Pause (Space)"
        case .playPauseMedia: "Play / Pause (Media)"
        case .speedDown: "Speed −"
        case .speedUp: "Speed +"
        case .fullscreenVideo: "Fullscreen"
        case .prevTab: "Prev Tab"
        case .nextTab: "Next Tab"
        case .newTab: "New Tab"
        case .closeTab: "Close Tab"
        case .reopenTab: "Reopen Tab"
        case .browserBack: "Back"
        case .browserForward: "Forward"
        case .reload: "Reload"
        case .addressBar: "Address Bar"
        case .spotlight: "Spotlight"
        case .switchApp: "Switch App"
        case .quickOpen: "Quick Open"
        case .commandPalette: "Command Palette"
        case .runBuild: "Run"
        case .undo: "Undo"
        case .redo: "Redo"
        case .cut: "Cut"
        case .copy: "Copy"
        case .paste: "Paste"
        case .selectAll: "Select All"
        case .find: "Find"
        case .save: "Save"
        case .duplicate: "Duplicate"
        case .commentLine: "Comment"
        case .formatCode: "Format"
        case .toggleSidebar: "Sidebar"
        case .exportFile: "Export"
        case .enter: "Return"
        case .escape: "Escape"
        case .backspace: "Backspace"
        case .deleteForward: "Delete"
        case .missionControl: "Mission Control"
        case .appExpose: "App Windows"
        case .previousSpace: "Prev Space"
        case .nextSpace: "Next Space"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .zoomReset: "Reset Zoom"
        case .screenshot: "Screenshot"
        case .lockScreen: "Lock Screen"
        case .calculator: "Calculator"
        case .volumeUp: "Volume +"
        case .volumeDown: "Volume −"
        case .mute: "Mute"
        case .prevTrack: "Prev Track"
        case .nextTrack: "Next Track"
        case .spotifySeekBack: "Seek − (⌘⇧←)"
        case .spotifySeekForward: "Seek + (⌘⇧→)"
        case .spotifyShuffle: "Shuffle"
        case .spotifyRepeat: "Repeat"
        case .spotifyQueue: "Queue"
        case .quickSearch: "Quick Search"
        case .aiChat: "AI Chat"
        case .newChat: "New Chat"
        case .tempChat: "Temp Chat"
        case .toggleAgentPanel: "Agent Panel"
        case .toggleTerminal: "Terminal"
        case .submitPrompt: "Submit"
        case .newLine: "New Line"
        case .launchSkydive: "Skydive"
        case .quickInvoke: "Quick Invoke"
        case .toggleSidebarShift: "Sidebar (⌘⇧S)"
        case .promptCharBack: "Char ←"
        case .promptCharForward: "Char →"
        case .promptWordBack: "Word ←"
        case .promptWordForward: "Word →"
        case .lineStart: "Line Start"
        case .lineEnd: "Line End"
        case .deleteWordBack: "Delete Word"
        case .deleteLineBack: "Clear Line"
        case .historyPrev: "Prev Prompt"
        case .historyNext: "Next Prompt"
        case .acceptSuggestion: "Accept (Tab)"
        case .slashCommand: "Slash (/)"
        case .attachContext: "Mention (@)"
        case .interruptRun: "Interrupt (⌃C)"
        case .keystroke(let k): k.display
        case .typeText(let t): "“\(t.prefix(12))”"
        }
    }

    /// Compact legend rendered onto the 3D white DS21 keycaps in Productivity mode.
    var legend: Legend {
        switch self {
        case .disabled: Legend(main: "—")
        case .scrollUp: Legend(main: "Up", top: "Scroll")
        case .scrollDown: Legend(main: "Down", top: "Scroll")
        case .scrollPageUp: Legend(main: "PgUp", top: "Scroll")
        case .scrollPageDown: Legend(main: "PgDn", top: "Scroll")
        case .scrollLeft: Legend(main: "Left", top: "Scroll")
        case .scrollRight: Legend(main: "Right", top: "Scroll")
        case .scrollTop: Legend(main: "Top", top: "⌘↑")
        case .scrollBottom: Legend(main: "End", top: "⌘↓")
        case .mediaScrubBack: Legend(main: "Seek", top: "◀")
        case .mediaScrubForward: Legend(main: "Seek", top: "▶")
        case .scrubBack: Legend(main: "Scrub", top: "◀")
        case .scrubForward: Legend(main: "Scrub", top: "▶")
        case .frameBack: Legend(main: "Frame", top: ",")
        case .frameForward: Legend(main: "Frame", top: ".")
        case .seekBack5: Legend(main: "−5s", top: "←")
        case .seekForward5: Legend(main: "+5s", top: "→")
        case .seekBack10: Legend(main: "−10s", top: "J")
        case .seekForward10: Legend(main: "+10s", top: "L")
        case .playPauseSpace: Legend(main: "Play", top: "Space")
        case .playPauseMedia: Legend(main: "Play", top: "Media")
        case .speedDown: Legend(main: "Slow", top: "⇧,")
        case .speedUp: Legend(main: "Fast", top: "⇧.")
        case .fullscreenVideo: Legend(main: "Full", top: "F")
        case .prevTab: Legend(main: "Prev", top: "Tab")
        case .nextTab: Legend(main: "Next", top: "Tab")
        case .newTab: Legend(main: "New", top: "⌘T")
        case .closeTab: Legend(main: "Close", top: "⌘W")
        case .reopenTab: Legend(main: "Reopen", top: "⌘⇧T")
        case .browserBack: Legend(main: "Back", top: "⌘[")
        case .browserForward: Legend(main: "Fwd", top: "⌘]")
        case .reload: Legend(main: "Reload", top: "⌘R")
        case .addressBar: Legend(main: "URL", top: "⌘L")
        case .spotlight: Legend(main: "Search", top: "⌘␣")
        case .switchApp: Legend(main: "Apps", top: "⌘⇥")
        case .quickOpen: Legend(main: "Open", top: "⌘P")
        case .commandPalette: Legend(main: "Cmd", top: "⌘⇧P")
        case .runBuild: Legend(main: "Run", top: "⌘R")
        case .undo: Legend(main: "Undo", top: "⌘Z")
        case .redo: Legend(main: "Redo", top: "⌘⇧Z")
        case .cut: Legend(main: "Cut", top: "⌘X")
        case .copy: Legend(main: "Copy", top: "⌘C")
        case .paste: Legend(main: "Paste", top: "⌘V")
        case .selectAll: Legend(main: "All", top: "⌘A")
        case .find: Legend(main: "Find", top: "⌘F")
        case .save: Legend(main: "Save", top: "⌘S")
        case .duplicate: Legend(main: "Dup", top: "⌘D")
        case .commentLine: Legend(main: "Cmt", top: "⌘/")
        case .formatCode: Legend(main: "Fmt", top: "⇧⌥F")
        case .toggleSidebar: Legend(main: "Side", top: "⌘B")
        case .exportFile: Legend(main: "Export", top: "⌘⇧E")
        case .enter: Legend(main: "Enter")
        case .escape: Legend(main: "Esc")
        case .backspace: Legend(main: "⌫")
        case .deleteForward: Legend(main: "Del")
        case .missionControl: Legend(main: "Miss", top: "Ctrl")
        case .appExpose: Legend(main: "Apps", top: "⌃↓")
        case .previousSpace: Legend(main: "←", top: "Space")
        case .nextSpace: Legend(main: "→", top: "Space")
        case .zoomIn: Legend(main: "Zoom +", top: "⌘=")
        case .zoomOut: Legend(main: "Zoom −", top: "⌘−")
        case .zoomReset: Legend(main: "Fit", top: "⌘0")
        case .screenshot: Legend(main: "Shot", top: "⌘⇧4")
        case .lockScreen: Legend(main: "Lock", top: "⌃⌘Q")
        case .calculator: Legend(main: "Calc")
        case .volumeUp: Legend(main: "Vol +")
        case .volumeDown: Legend(main: "Vol −")
        case .mute: Legend(main: "Mute")
        case .prevTrack: Legend(main: "Prev", top: "Track")
        case .nextTrack: Legend(main: "Next", top: "Track")
        case .spotifySeekBack: Legend(main: "−5s", top: "⌘⇧←")
        case .spotifySeekForward: Legend(main: "+5s", top: "⌘⇧→")
        case .spotifyShuffle: Legend(main: "Shuf", top: "⌥S")
        case .spotifyRepeat: Legend(main: "Rept", top: "⌥R")
        case .spotifyQueue: Legend(main: "Queue", top: "⌥⇧Q")
        case .quickSearch: Legend(main: "Find", top: "⌘K")
        case .aiChat: Legend(main: "AI", top: "⌘E")
        case .newChat: Legend(main: "New", top: "⌘N")
        case .tempChat: Legend(main: "Temp", top: "⌘⇧N")
        case .toggleAgentPanel: Legend(main: "Agent", top: "⌘L")
        case .toggleTerminal: Legend(main: "Term", top: "⌘J")
        case .submitPrompt: Legend(main: "Send", top: "⌘↩")
        case .newLine: Legend(main: "Line", top: "⇧↩")
        case .launchSkydive: Legend(main: "Skydive", top: "Toggle")
        case .quickInvoke: Legend(main: "Ask", top: "⌥␣")
        case .toggleSidebarShift: Legend(main: "Side", top: "⌘⇧S")
        case .promptCharBack: Legend(main: "←", top: "Char")
        case .promptCharForward: Legend(main: "→", top: "Char")
        case .promptWordBack: Legend(main: "←", top: "Word")
        case .promptWordForward: Legend(main: "→", top: "Word")
        case .lineStart: Legend(main: "Start", top: "⌘←")
        case .lineEnd: Legend(main: "End", top: "⌘→")
        case .deleteWordBack: Legend(main: "Del W", top: "⌥⌫")
        case .deleteLineBack: Legend(main: "Clear", top: "⌘⌫")
        case .historyPrev: Legend(main: "↑", top: "Hist")
        case .historyNext: Legend(main: "↓", top: "Hist")
        case .acceptSuggestion: Legend(main: "Tab", top: "Accept")
        case .slashCommand: Legend(main: "/", top: "Cmd")
        case .attachContext: Legend(main: "@", top: "Ctx")
        case .interruptRun: Legend(main: "Stop", top: "⌃C")
        case .keystroke(let k): Legend(main: k.display)
        case .typeText(let t): Legend(main: String(t.prefix(6)), top: "Text")
        }
    }

    // Skydive can show floating panels above normal windows without taking focus.
    // Check visibility only on a button press, without capturing window contents.
    private static func hasVisibleWindow(pid: pid_t) -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (windows as? [[String: Any]])?.contains {
            $0[kCGWindowOwnerPID as String] as? pid_t == pid &&
            ($0[kCGWindowAlpha as String] as? Double ?? 0) > 0
        } ?? false
    }

    @MainActor
    func perform(browserTabs: Bool = false, scopedBundleID: String? = nil) {
        switch self {
        case .disabled: break
        case .scrollUp: DS21WheelEngine.shared.add(dx: 0, dy: 96)
        case .scrollDown: DS21WheelEngine.shared.add(dx: 0, dy: -96)
        case .scrollPageUp: ActionPerformer.keyIsolated(kVK_PageUp)
        case .scrollPageDown: ActionPerformer.keyIsolated(kVK_PageDown)
        case .scrollLeft: DS21WheelEngine.shared.add(dx: 96, dy: 0)
        case .scrollRight: DS21WheelEngine.shared.add(dx: -96, dy: 0)
        case .scrollTop: ActionPerformer.keyIsolated(kVK_UpArrow, .maskCommand)
        case .scrollBottom: ActionPerformer.keyIsolated(kVK_DownArrow, .maskCommand)
        case .mediaScrubBack: DS21NowPlaying.shared.turn(forward: false, targetBundleID: scopedBundleID)
        case .mediaScrubForward: DS21NowPlaying.shared.turn(forward: true, targetBundleID: scopedBundleID)
        case .scrubBack: DS21Scrubber.shared.scrub(forward: false, scopedBundleID: scopedBundleID)
        case .scrubForward: DS21Scrubber.shared.scrub(forward: true, scopedBundleID: scopedBundleID)
        case .frameBack: ActionPerformer.keyIsolated(kVK_ANSI_Comma)
        case .frameForward: ActionPerformer.keyIsolated(kVK_ANSI_Period)
        case .seekBack5: ActionPerformer.keyIsolated(kVK_LeftArrow)
        case .seekForward5: ActionPerformer.keyIsolated(kVK_RightArrow)
        case .seekBack10: ActionPerformer.keyIsolated(kVK_ANSI_J)
        case .seekForward10: ActionPerformer.keyIsolated(kVK_ANSI_L)
        case .playPauseSpace: ActionPerformer.keyIsolated(kVK_Space)
        case .playPauseMedia: ActionPerformer.media(16)
        case .speedDown: ActionPerformer.keyIsolated(kVK_ANSI_Comma, .maskShift)
        case .speedUp: ActionPerformer.keyIsolated(kVK_ANSI_Period, .maskShift)
        case .fullscreenVideo: ActionPerformer.keyIsolated(kVK_ANSI_F)
        case .prevTab where browserTabs: ActionPerformer.keyIsolated(kVK_ANSI_LeftBracket, [.maskCommand, .maskShift])
        case .nextTab where browserTabs: ActionPerformer.keyIsolated(kVK_ANSI_RightBracket, [.maskCommand, .maskShift])
        case .prevTab: ActionPerformer.keyIsolated(kVK_Tab, [.maskControl, .maskShift])
        case .nextTab: ActionPerformer.keyIsolated(kVK_Tab, .maskControl)
        case .newTab: ActionPerformer.keyIsolated(kVK_ANSI_T, .maskCommand)
        case .closeTab: ActionPerformer.keyIsolated(kVK_ANSI_W, .maskCommand)
        case .reopenTab: ActionPerformer.keyIsolated(kVK_ANSI_T, [.maskCommand, .maskShift])
        case .browserBack: ActionPerformer.keyIsolated(kVK_ANSI_LeftBracket, .maskCommand)
        case .browserForward: ActionPerformer.keyIsolated(kVK_ANSI_RightBracket, .maskCommand)
        case .reload: ActionPerformer.keyIsolated(kVK_ANSI_R, .maskCommand)
        case .addressBar: ActionPerformer.keyIsolated(kVK_ANSI_L, .maskCommand)
        case .spotlight: ActionPerformer.keyIsolated(kVK_Space, .maskCommand)
        case .switchApp: ActionPerformer.keyIsolated(kVK_Tab, .maskCommand)
        case .quickOpen: ActionPerformer.keyIsolated(kVK_ANSI_P, .maskCommand)
        case .commandPalette: ActionPerformer.keyIsolated(kVK_ANSI_P, [.maskCommand, .maskShift])
        case .runBuild: ActionPerformer.keyIsolated(kVK_ANSI_R, .maskCommand)
        case .undo: ActionPerformer.keyIsolated(kVK_ANSI_Z, .maskCommand)
        case .redo: ActionPerformer.keyIsolated(kVK_ANSI_Z, [.maskCommand, .maskShift])
        case .cut: ActionPerformer.keyIsolated(kVK_ANSI_X, .maskCommand)
        case .copy: ActionPerformer.keyIsolated(kVK_ANSI_C, .maskCommand)
        case .paste: ActionPerformer.keyIsolated(kVK_ANSI_V, .maskCommand)
        case .selectAll: ActionPerformer.keyIsolated(kVK_ANSI_A, .maskCommand)
        case .find: ActionPerformer.keyIsolated(kVK_ANSI_F, .maskCommand)
        case .save: ActionPerformer.keyIsolated(kVK_ANSI_S, .maskCommand)
        case .duplicate: ActionPerformer.keyIsolated(kVK_ANSI_D, .maskCommand)
        case .commentLine: ActionPerformer.keyIsolated(kVK_ANSI_Slash, .maskCommand)
        case .formatCode: ActionPerformer.keyIsolated(kVK_ANSI_F, [.maskShift, .maskAlternate])
        case .toggleSidebar: ActionPerformer.keyIsolated(kVK_ANSI_B, .maskCommand)
        case .exportFile: ActionPerformer.keyIsolated(kVK_ANSI_E, [.maskCommand, .maskShift])
        case .enter: ActionPerformer.keyIsolated(kVK_Return)
        case .escape: ActionPerformer.keyIsolated(kVK_Escape)
        case .backspace: ActionPerformer.keyIsolated(kVK_Delete)
        case .deleteForward: ActionPerformer.keyIsolated(kVK_ForwardDelete)
        case .missionControl: ActionPerformer.openApp("/System/Applications/Mission Control.app")
        case .appExpose: ActionPerformer.keyIsolated(kVK_DownArrow, .maskControl)
        case .previousSpace: ActionPerformer.keyIsolated(kVK_LeftArrow, .maskControl)
        case .nextSpace: ActionPerformer.keyIsolated(kVK_RightArrow, .maskControl)
        case .zoomIn: ActionPerformer.keyIsolated(kVK_ANSI_Equal, .maskCommand)
        case .zoomOut: ActionPerformer.keyIsolated(kVK_ANSI_Minus, .maskCommand)
        case .zoomReset: ActionPerformer.keyIsolated(kVK_ANSI_0, .maskCommand)
        case .screenshot: ActionPerformer.keyIsolated(kVK_ANSI_4, [.maskCommand, .maskShift])
        case .lockScreen: ActionPerformer.keyIsolated(kVK_ANSI_Q, [.maskCommand, .maskControl])
        case .calculator: ActionPerformer.openApp("/System/Applications/Calculator.app")
        case .volumeUp: ActionPerformer.media(0)
        case .volumeDown: ActionPerformer.media(1)
        case .mute: ActionPerformer.media(7)
        case .prevTrack: ActionPerformer.media(18)
        case .nextTrack: ActionPerformer.media(17)
        case .spotifySeekBack: ActionPerformer.keyIsolated(kVK_LeftArrow, [.maskCommand, .maskShift])
        case .spotifySeekForward: ActionPerformer.keyIsolated(kVK_RightArrow, [.maskCommand, .maskShift])
        case .spotifyShuffle: ActionPerformer.keyIsolated(kVK_ANSI_S, .maskAlternate)
        case .spotifyRepeat: ActionPerformer.keyIsolated(kVK_ANSI_R, .maskAlternate)
        case .spotifyQueue: ActionPerformer.keyIsolated(kVK_ANSI_Q, [.maskAlternate, .maskShift])
        case .quickSearch: ActionPerformer.keyIsolated(kVK_ANSI_K, .maskCommand)
        case .aiChat: ActionPerformer.keyIsolated(kVK_ANSI_E, .maskCommand)
        case .newChat: ActionPerformer.keyIsolated(kVK_ANSI_N, .maskCommand)
        case .tempChat: ActionPerformer.keyIsolated(kVK_ANSI_N, [.maskCommand, .maskShift])
        case .toggleAgentPanel: ActionPerformer.keyIsolated(kVK_ANSI_L, .maskCommand)
        case .toggleTerminal: ActionPerformer.keyIsolated(kVK_ANSI_J, .maskCommand)
        case .submitPrompt: ActionPerformer.keyIsolated(kVK_Return, .maskCommand)
        case .newLine: ActionPerformer.keyIsolated(kVK_Return, .maskShift)
        case .launchSkydive:
            let workspace = NSWorkspace.shared
            let bundleID = "com.openai.sky.dive"
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .first(where: { !$0.isTerminated }) {
                if app.isHidden {
                    app.unhide()
                } else if app.isActive || Self.hasVisibleWindow(pid: app.processIdentifier) {
                    if !app.hide() {
                        DS21Store.shared.onToast?("Could not hide Skydive.", true)
                    }
                    return
                }
            }
            guard let url = workspace.urlForApplication(withBundleIdentifier: bundleID) else {
                DS21Store.shared.onToast?("Skydive could not be found on this Mac.", true)
                return
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            workspace.openApplication(at: url, configuration: configuration) { _, error in
                if let error {
                    Task { @MainActor in
                        DS21Store.shared.onToast?("Could not open Skydive. \(error.localizedDescription)", true)
                    }
                }
            }
        case .quickInvoke: ActionPerformer.keyIsolated(kVK_Space, .maskAlternate)
        case .toggleSidebarShift: ActionPerformer.keyIsolated(kVK_ANSI_S, [.maskCommand, .maskShift])
        case .promptCharBack: ActionPerformer.keyIsolated(kVK_LeftArrow)
        case .promptCharForward: ActionPerformer.keyIsolated(kVK_RightArrow)
        case .promptWordBack: ActionPerformer.keyIsolated(kVK_LeftArrow, .maskAlternate)
        case .promptWordForward: ActionPerformer.keyIsolated(kVK_RightArrow, .maskAlternate)
        case .lineStart: ActionPerformer.keyIsolated(kVK_LeftArrow, .maskCommand)
        case .lineEnd: ActionPerformer.keyIsolated(kVK_RightArrow, .maskCommand)
        case .deleteWordBack: ActionPerformer.keyIsolated(kVK_Delete, .maskAlternate)
        case .deleteLineBack: ActionPerformer.keyIsolated(kVK_Delete, .maskCommand)
        case .historyPrev: ActionPerformer.keyIsolated(kVK_UpArrow)
        case .historyNext: ActionPerformer.keyIsolated(kVK_DownArrow)
        case .acceptSuggestion: ActionPerformer.keyIsolated(kVK_Tab)
        case .slashCommand: ActionPerformer.type("/")
        case .attachContext: ActionPerformer.type("@")
        case .interruptRun: ActionPerformer.keyIsolated(kVK_ANSI_C, .maskControl)
        case .keystroke(let k): ActionPerformer.keyIsolated(Int(k.keyCode), k.flags)
        case .typeText(let t): ActionPerformer.type(t)
        }
    }
}

/// A per-app Productivity configuration for the DS21's 16 keys and 4 rotary knobs.
struct DS21AppProfile: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var symbol: String
    var isFallback: Bool
    var bundleIdentifiers: [String]
    /// Keyed by DS21 matrix index (`row * 4 + col`).
    var keys: [Int: DS21Action]
    /// Always 4 entries matching Knobs 1–4.
    var knobs: [DS21KnobActions]

    func matches(bundleIdentifier: String?) -> Bool {
        guard !isFallback, let bundleIdentifier, !bundleIdentifier.isEmpty else { return false }
        return bundleIdentifiers.contains { $0.caseInsensitiveCompare(bundleIdentifier) == .orderedSame }
    }

    func action(forKeyIndex index: Int) -> DS21Action {
        keys[index] ?? .disabled
    }

    // Retain the ChatGPT identity so existing edits and editor selection survive.
    static let aiID = UUID(uuidString: "00000000-0000-0000-0000-000000002108")!
    static let aiProfileIDs: Set<UUID> = [
        aiID,
        UUID(uuidString: "00000000-0000-0000-0000-000000002107")!,
        UUID(uuidString: "00000000-0000-0000-0000-000000002110")!,
    ]

    static func unifyAI(_ profiles: [DS21AppProfile]) -> [DS21AppProfile] {
        let sources = profiles.filter { aiProfileIDs.contains($0.id) }
        guard let first = sources.first else { return profiles }
        var shared = sources.first { $0.id == aiID } ?? first
        shared.id = aiID
        shared.name = "AI"
        shared.symbol = "sparkles"
        var seen = Set<String>()
        shared.bundleIdentifiers = sources.flatMap(\.bundleIdentifiers).filter { seen.insert($0.lowercased()).inserted }
        return profiles.compactMap { profile in
            if profile.id == first.id { return shared }
            return aiProfileIDs.contains(profile.id) ? nil : profile
        }
    }

    static let oldGeneralID = UUID(uuidString: "00000000-0000-0000-0000-000000002101")!
    static let oldCodingID = UUID(uuidString: "00000000-0000-0000-0000-000000002103")!
    static let mediaID = UUID(uuidString: "00000000-0000-0000-0000-000000002105")!
    static let musicID = UUID(uuidString: "00000000-0000-0000-0000-000000002106")!
    static let browsersID = UUID(uuidString: "00000000-0000-0000-0000-000000002109")!
    static let designID = UUID(uuidString: "00000000-0000-0000-0000-000000002111")!
    static let oldBrowsingID = UUID(uuidString: "00000000-0000-0000-0000-000000002102")!
    static let oldVideoID = UUID(uuidString: "00000000-0000-0000-0000-000000002104")!

    /// Quiet, universal fallback used only when no saved profile matches the frontmost app.
    /// Kept out of `defaults` so the profile picker stays focused on the user's real profiles.
    static let unmatchedFallback = DS21AppProfile(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000002190")!,
        name: "Default",
        symbol: "circle.dashed",
        isFallback: true,
        bundleIdentifiers: [],
        keys: keyMap(
            div: .spotlight, mul: .find, minus: .closeTab,
            n7: .prevTab, n8: .reopenTab, n9: .nextTab, plus: .newTab,
            n4: .undo, n5: .selectAll, n6: .redo
        ),
        knobs: [
            .nowPlaying,
            DS21KnobActions(ccw: .zoomOut, cw: .zoomIn, press: .zoomReset),
            DS21KnobActions(ccw: .scrollUp, cw: .scrollDown, press: .find),
            DS21KnobActions(ccw: .volumeDown, cw: .volumeUp, press: .mute),
        ]
    )

    /// Removes retired General/Coding profiles and switches Spotify to Music.
    static func migrateToMusicAndPrune(_ profiles: [DS21AppProfile]) -> [DS21AppProfile] {
        var result = profiles.filter { profile in
            let isGeneral = profile.id == oldGeneralID || (profile.isFallback && profile.name.caseInsensitiveCompare("General") == .orderedSame)
            let isCoding = profile.id == oldCodingID || profile.name.caseInsensitiveCompare("Coding") == .orderedSame
            return !isGeneral && !isCoding
        }
        let musicBundle = "com.apple.Music"
        let spotifyBundle = "com.spotify.client"
        for index in result.indices {
            if result[index].id == musicID || result[index].name.caseInsensitiveCompare("Spotify") == .orderedSame {
                result[index].name = "Music"
                result[index].symbol = "music.note"
                result[index].isFallback = false
                result[index].bundleIdentifiers.removeAll { $0.caseInsensitiveCompare(spotifyBundle) == .orderedSame }
                if !result[index].bundleIdentifiers.contains(where: { $0.caseInsensitiveCompare(musicBundle) == .orderedSame }) {
                    result[index].bundleIdentifiers.append(musicBundle)
                }
            } else {
                result[index].bundleIdentifiers.removeAll { $0.caseInsensitiveCompare(musicBundle) == .orderedSame }
            }
        }
        return result.isEmpty ? defaults : result
    }

    /// Reorganizes Music, AI, Video, and Design while leaving Browsers untouched.
    static func reorganizePreservingBrowsers(_ existing: [DS21AppProfile]) -> [DS21AppProfile] {
        let keptBrowser = existing.first { $0.id == browsersID }
        let customProfiles = existing.filter { profile in
            let builtInIDs: Set<UUID> = [oldGeneralID, oldCodingID, oldBrowsingID, oldVideoID, musicID, mediaID, designID, browsersID]
            return !builtInIDs.contains(profile.id) && !aiProfileIDs.contains(profile.id) && !profile.isFallback
        }
        var rebuilt = defaults.map { def in
            if def.id == browsersID, let keptBrowser {
                return keptBrowser
            }
            return def
        }
        rebuilt.append(contentsOf: customProfiles)
        return rebuilt
    }

    /// Retain the customized Dia layout and collect the former Browsing links.
    static func unifyBrowsers(_ profiles: [DS21AppProfile]) -> [DS21AppProfile] {
        var result = profiles.filter { $0.id != oldBrowsingID && $0.id != oldVideoID }
        guard let template = defaults.first(where: { $0.id == browsersID }) else { return result }
        if !result.contains(where: { $0.id == browsersID }) { result.append(template) }
        let oldLinks = profiles.first { $0.id == oldBrowsingID }?.bundleIdentifiers ?? []
        let links = profiles.first { $0.id == browsersID }?.bundleIdentifiers ?? []
        var seen = Set<String>()
        let combined = (links + oldLinks + template.bundleIdentifiers).filter { seen.insert($0.lowercased()).inserted }
        for index in result.indices {
            if result[index].id == browsersID {
                result[index].name = template.name
                result[index].symbol = template.symbol
                result[index].bundleIdentifiers = combined
            } else {
                result[index].bundleIdentifiers.removeAll { seen.contains($0.lowercased()) }
            }
        }
        return result
    }

    static let sharedShortcuts: [Int: DS21Action] = [
        DS21Layout.index(row: 4, col: 0): .cut,
        DS21Layout.index(row: 4, col: 1): .copy,
        DS21Layout.index(row: 4, col: 2): .paste,
        DS21Layout.index(row: 5, col: 0): .launchSkydive,
        DS21Layout.index(row: 5, col: 2): .keystroke(Keystroke(
            keyCode: UInt16(kVK_ANSI_S), modifiers: CGEventFlags.maskControl.rawValue, display: "⌃S")),
    ]

    static func keyMap(
        div: DS21Action, mul: DS21Action, minus: DS21Action,
        n7: DS21Action, n8: DS21Action, n9: DS21Action, plus: DS21Action,
        n4: DS21Action, n5: DS21Action, n6: DS21Action
    ) -> [Int: DS21Action] {
        [
            DS21Layout.index(row: 1, col: 1): div,
            DS21Layout.index(row: 1, col: 2): mul,
            DS21Layout.index(row: 1, col: 3): minus,
            DS21Layout.index(row: 2, col: 0): n7,
            DS21Layout.index(row: 2, col: 1): n8,
            DS21Layout.index(row: 2, col: 2): n9,
            DS21Layout.index(row: 3, col: 3): plus,
            DS21Layout.index(row: 3, col: 0): n4,
            DS21Layout.index(row: 3, col: 1): n5,
            DS21Layout.index(row: 3, col: 2): n6,
            DS21Layout.index(row: 4, col: 3): .enter,
        ].merging(sharedShortcuts) { _, shortcut in shortcut }
    }

    static let defaults: [DS21AppProfile] = [
        DS21AppProfile(
            id: browsersID,
            name: "Browsers",
            symbol: "globe",
            isFallback: false,
            bundleIdentifiers: [
                "company.thebrowser.dia",
                "company.thebrowser.Browser",       // Arc
                "app.zen-browser.zen",              // Zen
                "com.apple.Safari",
                "com.apple.SafariTechnologyPreview",
                "com.google.Chrome",
                "com.google.Chrome.canary",
                "com.google.Chrome.beta",
                "org.chromium.Chromium",
                "com.brave.Browser",
                "com.brave.Browser.nightly",
                "com.microsoft.edgemac",
                "com.vivaldi.Vivaldi",
                "com.operasoftware.Opera",
                "com.operasoftware.OperaGX",
                "com.kagi.kagimacOS",               // Orion
                "ai.perplexity.comet",              // Comet
                "org.mozilla.firefox",
                "org.mozilla.firefoxdeveloperedition",
                "org.mozilla.nightly",
                "one.ablaze.floorp",
                "org.mozilla.librewolf",
                "net.waterfox.waterfox",
                "net.mullvad.mullvadbrowser",
                "com.duckduckgo.macos.browser",
            ],
            keys: keyMap(
                div: .aiChat, mul: .reload, minus: .closeTab,
                n7: .prevTab, n8: .reopenTab, n9: .nextTab, plus: .newTab,
                n4: .speedDown, n5: .fullscreenVideo, n6: .speedUp
            ),
            knobs: [
                .nowPlaying,
                DS21KnobActions(ccw: .zoomOut, cw: .zoomIn, press: .zoomReset),
                DS21KnobActions(ccw: .prevTab, cw: .nextTab, press: .reopenTab),
                DS21KnobActions(ccw: .scrubBack, cw: .scrubForward, press: .playPauseSpace),
            ]
        ),
        DS21AppProfile(
            id: musicID,
            name: "Music",
            symbol: "music.note",
            isFallback: false,
            bundleIdentifiers: ["com.apple.Music"],
            keys: keyMap(
                div: .find, mul: .addressBar, minus: .closeTab,
                n7: .prevTrack, n8: .playPauseSpace, n9: .nextTrack, plus: .newChat,
                n4: .undo, n5: .selectAll, n6: .redo
            ),
            knobs: [
                .nowPlaying,
                DS21KnobActions(ccw: .volumeDown, cw: .volumeUp, press: .mute),
                DS21KnobActions(ccw: .prevTrack, cw: .nextTrack, press: .addressBar),
                DS21KnobActions(ccw: .scrollUp, cw: .scrollDown, press: .find),
            ]
        ),
        DS21AppProfile(
            id: aiID,
            name: "AI",
            symbol: "sparkles",
            isFallback: false,
            bundleIdentifiers: ["com.openai.codex", "com.google.antigravity", "com.meta.endo"],
            keys: keyMap(
                div: .quickSearch, mul: .find, minus: .closeTab,
                n7: .prevTab, n8: .acceptSuggestion, n9: .nextTab, plus: .newChat,
                n4: .toggleSidebar, n5: .newLine, n6: .submitPrompt
            ),
            knobs: [
                DS21KnobActions(ccw: .undo, cw: .redo, press: .newChat),
                DS21KnobActions(ccw: .scrollUp, cw: .scrollDown, press: .scrollBottom),
                DS21KnobActions(ccw: .zoomOut, cw: .zoomIn, press: .zoomReset),
                DS21KnobActions(ccw: .volumeDown, cw: .volumeUp, press: .mute),
            ]
        ),
        DS21AppProfile(
            id: mediaID,
            name: "Video",
            symbol: "film",
            isFallback: false,
            bundleIdentifiers: [
                "com.colliderli.iina",
                "com.apple.QuickTimePlayerX",
                "com.apple.TV",
                "com.blackmagic-design.DaVinciResolve",
                "org.videolan.vlc",
            ],
            keys: keyMap(
                div: .find, mul: .fullscreenVideo, minus: .closeTab,
                n7: .prevTrack, n8: .playPauseSpace, n9: .nextTrack, plus: .zoomReset,
                n4: .speedDown, n5: .mute, n6: .speedUp
            ),
            knobs: [
                .nowPlaying,
                DS21KnobActions(ccw: .volumeDown, cw: .volumeUp, press: .mute),
                DS21KnobActions(ccw: .frameBack, cw: .frameForward, press: .playPauseSpace),
                DS21KnobActions(ccw: .zoomOut, cw: .zoomIn, press: .fullscreenVideo),
            ]
        ),
        DS21AppProfile(
            id: designID,
            name: "Design",
            symbol: "paintbrush.pointed",
            isFallback: false,
            bundleIdentifiers: [
                "com.figma.Desktop",
                "com.canva.affinity",
                "com.canva.CanvaDesktop",
                "com.stillframe.capture",
                "com.apple.Preview",
                "com.apple.Photos",
            ],
            keys: keyMap(
                div: .quickSearch, mul: .find, minus: .closeTab,
                n7: .undo, n8: .selectAll, n9: .redo, plus: .save,
                n4: .duplicate, n5: .toggleSidebar, n6: .exportFile
            ),
            knobs: [
                DS21KnobActions(ccw: .zoomOut, cw: .zoomIn, press: .zoomReset),
                DS21KnobActions(ccw: .scrollLeft, cw: .scrollRight, press: .duplicate),
                DS21KnobActions(ccw: .scrollUp, cw: .scrollDown, press: .save),
                DS21KnobActions(ccw: .volumeDown, cw: .volumeUp, press: .mute),
            ]
        ),
    ]
}
