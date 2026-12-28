import Foundation

/// Physical and VIA v12 matrix specification for the **CZMAO DS21** (`4B70:4B70`, `mao_b70_ds21_encoder`).
///
/// Verified read-only against the real hardware (`Backups/ds21-factory.json`, 2026-12-22):
///   - VIA protocol v12, 8 dynamic layers, 16 macro slots, 471-byte macro buffer.
///   - Matrix size: 8 rows × 4 cols = 32 cells/layer (64 bytes/layer).
///   - Row 0 = the 4 rotary encoder press switches; Rows 6 & 7 = encoder rotation A & B directions
///     (`0x14` encoder commands return `0xFF` unhandled because encoders live directly in the matrix).
///   - RGB lighting uses VIA v12 channel 3 (QMK RGB Matrix): brightness `0–255`, effect `0–44`,
///     speed `0–255`, color `[hue, sat]`.
struct DS21Slot: Identifiable, Hashable {
    enum Kind: String, Hashable {
        case key
        case knobPress
        case knobTurnA
        case knobTurnB
        case extraCell
    }

    let row: Int
    let col: Int
    let kind: Kind
    /// 0...3 for knob press/turn slots; nil for standard keys.
    let knobIndex: Int?
    let title: String
    /// Position and span in the 4u × 5u numpad keycap grid (used for 3D keycap picking/legends).
    let x: Float
    let y: Float
    let w: Float
    let h: Float
    let rowProfile: Int
    let printedMain: String
    let printedSub: String?
    let homing: Bool

    var index: Int { row * DS21Layout.cols + col }
    var id: Int { index }
    var isKnob: Bool { knobIndex != nil }
}

enum DS21Layout {
    static let vendorID = 0x4B70
    static let productID = 0x4B70
    static let rows = 8
    static let cols = 4
    static let cellsPerLayer = rows * cols
    static let layerCount = 8
    static let macroCount = 16
    static let defaultMacroBufferSize = 471

    static func index(row: Int, col: Int) -> Int { row * cols + col }

    /// The 4 rotary encoder press switches (`r0:c0...c3`).
    static let knobPressSlots: [DS21Slot] = (0..<4).map { i in
        DS21Slot(row: 0, col: i, kind: .knobPress, knobIndex: i, title: "Knob \(i + 1) · Press",
                 x: Float(i) + 0.5, y: -0.5, w: 1, h: 1, rowProfile: 0, printedMain: "K\(i + 1)", printedSub: nil, homing: false)
    }

    /// The 4 rotary encoder Turn A slots (`r6:c0...c3`).
    static let knobTurnASlots: [DS21Slot] = (0..<4).map { i in
        DS21Slot(row: 6, col: i, kind: .knobTurnA, knobIndex: i, title: "Knob \(i + 1) · Turn A",
                 x: Float(i) + 0.5, y: -0.5, w: 1, h: 1, rowProfile: 0, printedMain: "K\(i + 1)A", printedSub: nil, homing: false)
    }

    /// The 4 rotary encoder Turn B slots (`r7:c0...c3`).
    static let knobTurnBSlots: [DS21Slot] = (0..<4).map { i in
        DS21Slot(row: 7, col: i, kind: .knobTurnB, knobIndex: i, title: "Knob \(i + 1) · Turn B",
                 x: Float(i) + 0.5, y: -0.5, w: 1, h: 1, rowProfile: 0, printedMain: "K\(i + 1)B", printedSub: nil, homing: false)
    }

    /// The 17 physical numpad keys rendered on the 3D DS21 model.
    /// Note: on the PCB, `r2:c3` (factory `0x002A` Backspace) shares the top half of vertical `+` (`r3:c3` = `0x0057`),
    /// so it is exposed as an extra editable cell right below the 17 keys.
    static let keys: [DS21Slot] = [
        // Row 1 (tap/hold layer triggers in factory Layer 0)
        DS21Slot(row: 1, col: 0, kind: .key, knobIndex: nil, title: "Num Lock",  x: 0.5, y: 0.5, w: 1, h: 1, rowProfile: 0, printedMain: "Num",   printedSub: nil,   homing: false),
        DS21Slot(row: 1, col: 1, kind: .key, knobIndex: nil, title: "Divide /",  x: 1.5, y: 0.5, w: 1, h: 1, rowProfile: 0, printedMain: "/",     printedSub: nil,   homing: false),
        DS21Slot(row: 1, col: 2, kind: .key, knobIndex: nil, title: "Multiply *", x: 2.5, y: 0.5, w: 1, h: 1, rowProfile: 0, printedMain: "*",     printedSub: nil,   homing: false),
        DS21Slot(row: 1, col: 3, kind: .key, knobIndex: nil, title: "Minus −",   x: 3.5, y: 0.5, w: 1, h: 1, rowProfile: 0, printedMain: "−",     printedSub: nil,   homing: false),
        // Row 2
        DS21Slot(row: 2, col: 0, kind: .key, knobIndex: nil, title: "7",         x: 0.5, y: 1.5, w: 1, h: 1, rowProfile: 1, printedMain: "7",     printedSub: nil,   homing: false),
        DS21Slot(row: 2, col: 1, kind: .key, knobIndex: nil, title: "8",         x: 1.5, y: 1.5, w: 1, h: 1, rowProfile: 1, printedMain: "8",     printedSub: "↑",   homing: false),
        DS21Slot(row: 2, col: 2, kind: .key, knobIndex: nil, title: "9",         x: 2.5, y: 1.5, w: 1, h: 1, rowProfile: 1, printedMain: "9",     printedSub: nil,   homing: false),
        // Vertical 2u `+`
        DS21Slot(row: 3, col: 3, kind: .key, knobIndex: nil, title: "Plus +",    x: 3.5, y: 2.0, w: 1, h: 2, rowProfile: 1, printedMain: "+",     printedSub: nil,   homing: false),
        // Row 3
        DS21Slot(row: 3, col: 0, kind: .key, knobIndex: nil, title: "4",         x: 0.5, y: 2.5, w: 1, h: 1, rowProfile: 2, printedMain: "4",     printedSub: "←",   homing: false),
        DS21Slot(row: 3, col: 1, kind: .key, knobIndex: nil, title: "5",         x: 1.5, y: 2.5, w: 1, h: 1, rowProfile: 2, printedMain: "5",     printedSub: nil,   homing: true),
        DS21Slot(row: 3, col: 2, kind: .key, knobIndex: nil, title: "6",         x: 2.5, y: 2.5, w: 1, h: 1, rowProfile: 2, printedMain: "6",     printedSub: "→",   homing: false),
        // Row 4
        DS21Slot(row: 4, col: 0, kind: .key, knobIndex: nil, title: "1",         x: 0.5, y: 3.5, w: 1, h: 1, rowProfile: 3, printedMain: "1",     printedSub: nil,   homing: false),
        DS21Slot(row: 4, col: 1, kind: .key, knobIndex: nil, title: "2",         x: 1.5, y: 3.5, w: 1, h: 1, rowProfile: 3, printedMain: "2",     printedSub: "↓",   homing: false),
        DS21Slot(row: 4, col: 2, kind: .key, knobIndex: nil, title: "3",         x: 2.5, y: 3.5, w: 1, h: 1, rowProfile: 3, printedMain: "3",     printedSub: nil,   homing: false),
        // Vertical 2u `Enter`
        DS21Slot(row: 4, col: 3, kind: .key, knobIndex: nil, title: "Enter",     x: 3.5, y: 4.0, w: 1, h: 2, rowProfile: 3, printedMain: "Enter", printedSub: nil,   homing: false),
        // Row 5
        DS21Slot(row: 5, col: 0, kind: .key, knobIndex: nil, title: "0",         x: 1.0, y: 4.5, w: 2, h: 1, rowProfile: 4, printedMain: "0",     printedSub: "Ins", homing: false),
        DS21Slot(row: 5, col: 2, kind: .key, knobIndex: nil, title: "Dot .",     x: 2.5, y: 4.5, w: 1, h: 1, rowProfile: 4, printedMain: ".",     printedSub: "Del", homing: false),
    ]

    /// Split-`+` PCB matrix position (`r2:c3`, factory `0x002A` Backspace).
    static let extraSlots: [DS21Slot] = [
        DS21Slot(row: 2, col: 3, kind: .extraCell, knobIndex: nil, title: "Split + / r2:c3",
                 x: 3.5, y: 1.5, w: 1, h: 1, rowProfile: 1, printedMain: "Bspc", printedSub: nil, homing: false)
    ]

    static let all: [DS21Slot] = keys + extraSlots + knobPressSlots + knobTurnASlots + knobTurnBSlots

    static func slot(at index: Int) -> DS21Slot? {
        all.first { $0.index == index }
    }

    static func knobSlots(for knobIndex: Int) -> (press: DS21Slot, turnA: DS21Slot, turnB: DS21Slot) {
        (knobPressSlots[knobIndex], knobTurnASlots[knobIndex], knobTurnBSlots[knobIndex])
    }

    /// Exact factory 8-layer keymap captured read-only from the connected DS21 (`Backups/ds21-factory.json`).
    static let factoryLayers: [[UInt16]] = [
        // Layer 0 — Numpad + 4 knob presses (r0) + 4 knob directions (r6, r7)
        [
            0x0029, 0x00B2, 0x00AE, 0x00A8,
            0x4153, 0x4254, 0x4355, 0x4456,
            0x005F, 0x0060, 0x0061, 0x002A,
            0x005C, 0x005D, 0x005E, 0x0057,
            0x0059, 0x005A, 0x005B, 0x0058,
            0x0062, 0x0000, 0x0063, 0x0000,
            0x004C, 0x002A, 0x004B, 0x004E,
            0x00AC, 0x00AB, 0x00AA, 0x00A9,
        ],
        // Layer 1 — Media (hold Num)
        [
            0x0001, 0x0001, 0x0001, 0x0001,
            0x0001, 0x0053, 0x5222, 0x00B2,
            0x0001, 0x00A9, 0x0001, 0x0001,
            0x00AC, 0x00AE, 0x00AB, 0x0001,
            0x0001, 0x00AA, 0x0001, 0x0001,
            0x00A8, 0x0000, 0x0001, 0x0000,
            0x0001, 0x0001, 0x0001, 0x0001,
            0x0001, 0x0001, 0x0001, 0x0001,
        ],
        // Layer 2 — RGB Matrix controls (hold /)
        [
            0x0001, 0x0001, 0x0001, 0x0001,
            0x0001, 0x0001, 0x0001, 0x7827,
            0x7820, 0x7825, 0x0001, 0x0001,
            0x7824, 0x7C03, 0x7823, 0x7828,
            0x0001, 0x7826, 0x0001, 0x0001,
            0x7821, 0x0000, 0x0001, 0x0000,
            0x0001, 0x0001, 0x0001, 0x0001,
            0x0001, 0x0001, 0x0001, 0x0001,
        ],
        // Layer 3 — Custom (hold *)
        [
            0x0001, 0x0001, 0x0001, 0x0001,
            0x0001, 0x0001, 0x0001, 0x0001,
            0x0001, 0x0001, 0x0001, 0x0001,
            0x0001, 0x0001, 0x0001, 0x0001,
            0x0001, 0x0001, 0x0001, 0x0001,
            0x7013, 0x0000, 0x0001, 0x0000,
            0x0001, 0x0001, 0x0001, 0x0001,
            0x0001, 0x0001, 0x0001, 0x0001,
        ],
        Array(repeating: 0x0001, count: cellsPerLayer),
        Array(repeating: 0x0001, count: cellsPerLayer),
        Array(repeating: 0x0001, count: cellsPerLayer),
        Array(repeating: 0x0001, count: cellsPerLayer),
    ]

    /// Friendly display string for DS21 keycodes including `LT(layer, kc)` (`0x4000...0x4FFF`)
    /// and QMK RGB Matrix keys (`0x7820...0x782A`) used in factory Layers 0–2.
    static func describe(_ code: UInt16, macroNames: [String] = []) -> KeyDef {
        if (0x4000...0x4FFF).contains(code) {
            let layer = Int((code >> 8) & 0x0F)
            let tap = code & 0x00FF
            let tapDef = Keycodes.def(for: tap, macroNames: macroNames, protocolVersion: 12)
            return KeyDef(
                code: code,
                legend: Legend(main: tapDef.legend.main, top: "L\(layer)"),
                name: "Tap \(tapDef.name) / Hold L\(layer)"
            )
        }
        switch code {
        case 0x00A8: return KeyDef(code: code, legend: Legend(main: "Mute", symbol: "speaker.slash"), name: "Mute")
        case 0x00A9: return KeyDef(code: code, legend: Legend(main: "Vol +", symbol: "speaker.wave.3"), name: "Volume Up")
        case 0x00AA: return KeyDef(code: code, legend: Legend(main: "Vol −", symbol: "speaker.wave.1"), name: "Volume Down")
        case 0x00AB: return KeyDef(code: code, legend: Legend(main: "Next", symbol: "forward.end"), name: "Next Track")
        case 0x00AC: return KeyDef(code: code, legend: Legend(main: "Prev", symbol: "backward.end"), name: "Previous Track")
        case 0x00AD: return KeyDef(code: code, legend: Legend(main: "Stop", symbol: "stop"), name: "Stop")
        case 0x00AE: return KeyDef(code: code, legend: Legend(main: "Play", symbol: "playpause"), name: "Play / Pause")
        case 0x00B2: return KeyDef(code: code, legend: Legend(main: "Calc", symbol: "plus.slash.minus"), name: "Calculator")
        case 0x0053: return KeyDef(code: code, legend: Legend(main: "Num"), name: "Num Lock / Clear")
        case 0x0054: return KeyDef(code: code, legend: Legend(main: "/"), name: "Numpad /")
        case 0x0055: return KeyDef(code: code, legend: Legend(main: "*"), name: "Numpad *")
        case 0x0056: return KeyDef(code: code, legend: Legend(main: "−"), name: "Numpad −")
        case 0x0057: return KeyDef(code: code, legend: Legend(main: "+"), name: "Numpad +")
        case 0x0058: return KeyDef(code: code, legend: Legend(main: "Enter"), name: "Numpad Enter")
        case 0x0059...0x0061:
            let d = Int(code - 0x0058)
            return KeyDef(code: code, legend: Legend(main: "\(d)"), name: "Numpad \(d)")
        case 0x0062: return KeyDef(code: code, legend: Legend(main: "0"), name: "Numpad 0")
        case 0x0063: return KeyDef(code: code, legend: Legend(main: "."), name: "Numpad .")
        case 0x7013: return KeyDef(code: code, legend: Legend(main: "0x7013"), name: "Firmware Code 0x7013")
        case 0x7C03: return KeyDef(code: code, legend: Legend(main: "EE_CLR"), name: "Clear EEPROM (Caution)")
        default:
            return Keycodes.def(for: code, macroNames: macroNames, protocolVersion: 12)
        }
    }

    /// Extra DS21-specific categories (Numpad keys + Tap/Hold Layer keys) appended alongside standard VIA v12 categories.
    static func categories(layerCount: Int, macroCount: Int, macroNames: [String]) -> [KeyCategory] {
        var base = Keycodes.categories(layerCount: layerCount, macroCount: macroCount, macroNames: macroNames, protocolVersion: 12)
        let numpadGroup = KeyGroup(title: "Numpad", keys: [
            0x0053, 0x0054, 0x0055, 0x0056, 0x0057, 0x0058,
            0x005F, 0x0060, 0x0061, 0x005C, 0x005D, 0x005E,
            0x0059, 0x005A, 0x005B, 0x0062, 0x0063,
        ].map { describe($0, macroNames: macroNames) })
        let mediaGroup = KeyGroup(title: "Media & Volume (DS21)", keys: [
            0x00A8, 0x00A9, 0x00AA, 0x00AC, 0x00AE, 0x00AB, 0x00AD, 0x00B2,
        ].map { describe($0, macroNames: macroNames) })
        let tapHoldGroup = KeyGroup(title: "Tap Key / Hold Layer (Factory Style)", keys: [
            0x4153, 0x4254, 0x4355, 0x4456, 0x4553, 0x4654, 0x4755,
        ].map { describe($0, macroNames: macroNames) })
        base.insert(KeyCategory(id: "ds21-numpad", title: "Numpad", groups: [numpadGroup, mediaGroup, tapHoldGroup]), at: 0)
        return base
    }
}

/// Standard QMK RGB Matrix effect catalog for the DS21 (`VIA v12` channel 3: `0` = off, `1–44` = effects).
/// Mirrors `LightingCatalog` in `Lighting.swift`. Because VIA v12 does not return mode names from the
/// firmware, these follow the standard 44-effect QMK `rgb_matrix_effects.inc` ordering.
enum DS21LightingCatalog {
    static let defaultEffect: UInt8 = 1
    static let maxBrightness = 255
    static let minSpeed = 0
    static let maxSpeed = 255
    static let maxBrightnessLevel = LightingCatalog.maxBrightness
    static let minSpeedLevel = LightingCatalog.minSpeed
    static let maxSpeedLevel = LightingCatalog.maxSpeed

    static let effects: [LightingEffect] = [
        .init(id: 0,  name: "Off",               firmwareName: "RGB_MATRIX_NONE"),
        .init(id: 1,  name: "Solid Colour",      firmwareName: "RGB_MATRIX_SOLID_COLOR"),
        .init(id: 2,  name: "Alphas & Mods",     firmwareName: "RGB_MATRIX_ALPHAS_MODS"),
        .init(id: 3,  name: "Gradient V",        firmwareName: "RGB_MATRIX_GRADIENT_UP_DOWN"),
        .init(id: 4,  name: "Gradient H",        firmwareName: "RGB_MATRIX_GRADIENT_LEFT_RIGHT"),
        .init(id: 5,  name: "Breathe",           firmwareName: "RGB_MATRIX_BREATHING"),
        .init(id: 6,  name: "Band Sat",          firmwareName: "RGB_MATRIX_BAND_SAT"),
        .init(id: 7,  name: "Band Val",          firmwareName: "RGB_MATRIX_BAND_VAL"),
        .init(id: 8,  name: "Pinwheel Sat",      firmwareName: "RGB_MATRIX_BAND_PINWHEEL_SAT"),
        .init(id: 9,  name: "Pinwheel Val",      firmwareName: "RGB_MATRIX_BAND_PINWHEEL_VAL"),
        .init(id: 10, name: "Spiral Sat",        firmwareName: "RGB_MATRIX_BAND_SPIRAL_SAT"),
        .init(id: 11, name: "Spiral Val",        firmwareName: "RGB_MATRIX_BAND_SPIRAL_VAL"),
        .init(id: 12, name: "Cycle All",         firmwareName: "RGB_MATRIX_CYCLE_ALL"),
        .init(id: 13, name: "Cycle H",           firmwareName: "RGB_MATRIX_CYCLE_LEFT_RIGHT"),
        .init(id: 14, name: "Cycle V",           firmwareName: "RGB_MATRIX_CYCLE_UP_DOWN"),
        .init(id: 15, name: "Chevron",           firmwareName: "RGB_MATRIX_RAINBOW_MOVING_CHEVRON"),
        .init(id: 16, name: "Out / In",          firmwareName: "RGB_MATRIX_CYCLE_OUT_IN"),
        .init(id: 17, name: "Out / In Dual",     firmwareName: "RGB_MATRIX_CYCLE_OUT_IN_DUAL"),
        .init(id: 18, name: "Pinwheel",          firmwareName: "RGB_MATRIX_CYCLE_PINWHEEL"),
        .init(id: 19, name: "Spiral",            firmwareName: "RGB_MATRIX_CYCLE_SPIRAL"),
        .init(id: 20, name: "Dual Beacon",       firmwareName: "RGB_MATRIX_DUAL_BEACON"),
        .init(id: 21, name: "Beacon",            firmwareName: "RGB_MATRIX_RAINBOW_BEACON"),
        .init(id: 22, name: "Pinwheels",         firmwareName: "RGB_MATRIX_RAINBOW_PINWHEELS"),
        .init(id: 23, name: "Raindrops",         firmwareName: "RGB_MATRIX_RAINDROPS"),
        .init(id: 24, name: "Jellybean",         firmwareName: "RGB_MATRIX_JELLYBEAN_RAINDROPS"),
        .init(id: 25, name: "Hue Breathe",       firmwareName: "RGB_MATRIX_HUE_BREATHING"),
        .init(id: 26, name: "Hue Pendulum",      firmwareName: "RGB_MATRIX_HUE_PENDULUM"),
        .init(id: 27, name: "Hue Wave",          firmwareName: "RGB_MATRIX_HUE_WAVE"),
        .init(id: 28, name: "Pixel Fractal",     firmwareName: "RGB_MATRIX_PIXEL_FRACTAL"),
        .init(id: 29, name: "Pixel Flow",        firmwareName: "RGB_MATRIX_PIXEL_FLOW"),
        .init(id: 30, name: "Pixel Rain",        firmwareName: "RGB_MATRIX_PIXEL_RAIN"),
        .init(id: 31, name: "Heatmap",           firmwareName: "RGB_MATRIX_TYPING_HEATMAP"),
        .init(id: 32, name: "Digital Rain",      firmwareName: "RGB_MATRIX_DIGITAL_RAIN"),
        .init(id: 33, name: "Reactive Simple",   firmwareName: "RGB_MATRIX_SOLID_REACTIVE_SIMPLE"),
        .init(id: 34, name: "Reactive",          firmwareName: "RGB_MATRIX_SOLID_REACTIVE"),
        .init(id: 35, name: "Reactive Wide",     firmwareName: "RGB_MATRIX_SOLID_REACTIVE_WIDE"),
        .init(id: 36, name: "Multiwide",         firmwareName: "RGB_MATRIX_SOLID_REACTIVE_MULTIWIDE"),
        .init(id: 37, name: "Reactive Cross",    firmwareName: "RGB_MATRIX_SOLID_REACTIVE_CROSS"),
        .init(id: 38, name: "Multicross",        firmwareName: "RGB_MATRIX_SOLID_REACTIVE_MULTICROSS"),
        .init(id: 39, name: "Reactive Nexus",    firmwareName: "RGB_MATRIX_SOLID_REACTIVE_NEXUS"),
        .init(id: 40, name: "Multinexus",        firmwareName: "RGB_MATRIX_SOLID_REACTIVE_MULTINEXUS"),
        .init(id: 41, name: "Splash",            firmwareName: "RGB_MATRIX_SPLASH"),
        .init(id: 42, name: "Multisplash",       firmwareName: "RGB_MATRIX_MULTISPLASH"),
        .init(id: 43, name: "Solid Splash",      firmwareName: "RGB_MATRIX_SOLID_SPLASH"),
        .init(id: 44, name: "Solid Multisplash", firmwareName: "RGB_MATRIX_SOLID_MULTISPLASH"),
    ]

    /// Curated 18 effects matching the E-68 PRO catalog (same names and order), mapped to their
    /// closest QMK RGB Matrix firmware modes. All 45 raw IDs remain in `effects` for hardware reads.
    static let selectableEffects: [LightingEffect] = {
        let mapping: [(e68ID: Int, ds21ID: Int)] = [
            (6,  1),   // Static         -> RGB_MATRIX_SOLID_COLOR
            (5,  5),   // Breathe        -> RGB_MATRIX_BREATHING
            (1,  13),  // Wave           -> RGB_MATRIX_CYCLE_LEFT_RIGHT
            (2,  27),  // Colour Cloud   -> RGB_MATRIX_HUE_WAVE
            (3,  19),  // Vortex         -> RGB_MATRIX_CYCLE_SPIRAL
            (4,  12),  // Colour Mix     -> RGB_MATRIX_CYCLE_ALL
            (13, 15),  // Wave Bar       -> RGB_MATRIX_RAINBOW_MOVING_CHEVRON
            (12, 7),   // Traverse       -> RGB_MATRIX_BAND_VAL
            (16, 14),  // Scan           -> RGB_MATRIX_CYCLE_UP_DOWN
            (10, 23),  // Starry         -> RGB_MATRIX_RAINDROPS
            (14, 29),  // Meteor         -> RGB_MATRIX_PIXEL_FLOW
            (15, 30),  // Rain           -> RGB_MATRIX_PIXEL_RAIN
            (11, 41),  // Flowers Open   -> RGB_MATRIX_SPLASH
            (7,  33),  // Slow Fade      -> RGB_MATRIX_SOLID_REACTIVE_SIMPLE
            (8,  24),  // Stone          -> RGB_MATRIX_JELLYBEAN_RAINDROPS
            (9,  37),  // Laser          -> RGB_MATRIX_SOLID_REACTIVE_CROSS
            (17, 34),  // Trigger Colour -> RGB_MATRIX_SOLID_REACTIVE
            (18, 16),  // Centre Spread  -> RGB_MATRIX_CYCLE_OUT_IN
        ]
        let byE68 = Dictionary(uniqueKeysWithValues: LightingCatalog.effects.map { ($0.id, $0.name) })
        let byDS21 = Dictionary(uniqueKeysWithValues: effects.map { ($0.id, $0.firmwareName) })
        return mapping.compactMap { pair in
            guard let name = byE68[pair.e68ID], let fw = byDS21[pair.ds21ID] else { return nil }
            return LightingEffect(id: pair.ds21ID, name: name, firmwareName: fw)
        }
    }()

    static let staticEffectIDs: Set<Int> = [0, 1, 2, 3, 4]
    static let reactiveEffectIDs: Set<Int> = [31, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44]

    static func isStatic(_ effect: Int) -> Bool { staticEffectIDs.contains(effect) }
    static func isReactive(_ effect: Int) -> Bool { reactiveEffectIDs.contains(effect) }
    static func isSelectable(_ effect: Int) -> Bool { selectableEffects.contains { $0.id == effect } }

    static func name(of effect: Int) -> String {
        if let curated = selectableEffects.first(where: { $0.id == effect }) {
            return curated.name
        }
        return effects.first { $0.id == effect }?.name ?? "Mode \(effect)"
    }
}

/// QMK RGB Matrix state (VIA v12 channel 3).
struct DS21LightingState: Codable, Equatable {
    var brightness: UInt8 = 255
    var effect: UInt8 = DS21LightingCatalog.defaultEffect
    var speed: UInt8 = 127
    var hue: UInt8 = 0
    var saturation: UInt8 = 255
    var lastBrightness: UInt8 = 255
    var lastEffect: UInt8 = DS21LightingCatalog.defaultEffect
    var musicSync = false
    var musicMode: MusicLightingMode = .equalizer
    var musicSensitivity: Double = 1.0
    var musicColorMode: MusicColorMode = .dynamic
    var musicSyncOffsetMs = 0
    var reactiveTypingRipple = false

    var isOn: Bool { effect != 0 || musicSync }

    enum CodingKeys: String, CodingKey {
        case brightness, effect, speed, hue, saturation, lastBrightness, lastEffect
        case musicSync, musicMode, musicSensitivity, musicColorMode, musicSyncOffsetMs, reactiveTypingRipple
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        brightness = try c.decodeIfPresent(UInt8.self, forKey: .brightness) ?? 255
        effect = try c.decodeIfPresent(UInt8.self, forKey: .effect) ?? DS21LightingCatalog.defaultEffect
        speed = try c.decodeIfPresent(UInt8.self, forKey: .speed) ?? 127
        hue = try c.decodeIfPresent(UInt8.self, forKey: .hue) ?? 0
        saturation = try c.decodeIfPresent(UInt8.self, forKey: .saturation) ?? 255
        lastBrightness = try c.decodeIfPresent(UInt8.self, forKey: .lastBrightness) ?? (brightness > 0 ? brightness : 255)
        let decodedLastEffect = try c.decodeIfPresent(UInt8.self, forKey: .lastEffect) ?? (effect != 0 ? effect : DS21LightingCatalog.defaultEffect)
        lastEffect = decodedLastEffect == 0 ? DS21LightingCatalog.defaultEffect : decodedLastEffect
        musicSync = try c.decodeIfPresent(Bool.self, forKey: .musicSync) ?? false
        musicMode = try c.decodeIfPresent(MusicLightingMode.self, forKey: .musicMode) ?? .equalizer
        musicSensitivity = max(0.2, min(try c.decodeIfPresent(Double.self, forKey: .musicSensitivity) ?? 1.0, 3.0))
        musicColorMode = try c.decodeIfPresent(MusicColorMode.self, forKey: .musicColorMode) ?? .dynamic
        musicSyncOffsetMs = max(-150, min(try c.decodeIfPresent(Int.self, forKey: .musicSyncOffsetMs) ?? 0, 300))
        reactiveTypingRipple = try c.decodeIfPresent(Bool.self, forKey: .reactiveTypingRipple) ?? false
    }

    static func rawBrightness(level: Int) -> UInt8 {
        let clamped = max(0, min(level, DS21LightingCatalog.maxBrightnessLevel))
        return UInt8((Double(clamped) * Double(DS21LightingCatalog.maxBrightness) / Double(DS21LightingCatalog.maxBrightnessLevel)).rounded())
    }

    static func brightnessLevel(raw: UInt8) -> Int {
        guard raw > 0 else { return 0 }
        return max(1, min(DS21LightingCatalog.maxBrightnessLevel, Int((Double(raw) * Double(DS21LightingCatalog.maxBrightnessLevel) / Double(DS21LightingCatalog.maxBrightness)).rounded())))
    }

    static func rawSpeed(level: Int) -> UInt8 {
        switch max(DS21LightingCatalog.minSpeedLevel, min(level, DS21LightingCatalog.maxSpeedLevel)) {
        case 1: return 64
        case 2: return 128
        default: return 220
        }
    }

    static func speedLevel(raw: UInt8) -> Int {
        if raw < 96 { return 1 }
        if raw <= 174 { return 2 }
        return 3
    }

    mutating func apply(_ raw: VIA.RawLighting) {
        brightness = raw.brightness
        if raw.brightness > 0 { lastBrightness = raw.brightness }
        effect = raw.effect
        if raw.effect != 0 { lastEffect = raw.effect }
        speed = raw.speed
        hue = raw.hue
        saturation = raw.saturation
    }
}

/// JSON backup format for the DS21 macropad.
struct DS21Backup: Codable {
    var format = "ds21-studio-backup"
    var version = 1
    var product: String
    var viaProtocol: Int
    var created: Date
    var keymap: [[UInt16]]
    var macros: [[UInt8]]
    var macroNames: [String]
    var lighting: DS21LightingState
}
