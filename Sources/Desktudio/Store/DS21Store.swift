import SwiftUI

/// Dock sections of the DS21 Numpad Studio.
enum NumpadSection: String, CaseIterable, Identifiable {
    case test, modes, light, macros, more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .test: return "Test"
        case .modes: return "Modes"
        case .light: return "Light"
        case .macros: return "Macros"
        case .more: return "More"
        }
    }

    var symbol: String {
        switch self {
        case .test: return "hand.tap"
        case .modes: return "square.2.layers.3d"
        case .light: return "light.max"
        case .macros: return "text.append"
        case .more: return "ellipsis"
        }
    }
}

/// Live VIA v12 store for the **CZMAO DS21** (`4B70:4B70`, `mao_b70_ds21_encoder`).
/// Opens only its `0xFF60:0x61` raw HID interface (never `0xFF31:0x74`), verifies every key/macro
/// write by reading back, and avoids continuous flash writes for RGB Matrix updates.
@MainActor
final class DS21Store: ObservableObject {
    static let shared = DS21Store()

    enum Connection: Equatable {
        case searching, loading, ready
        case failed(String)
    }

    // Connection & identity
    @Published var connection: Connection = .searching
    @Published var device: DeviceInfo?
    @Published var protocolVersion = 12
    @Published var layerCount = DS21Layout.layerCount
    @Published var macroCount = DS21Layout.macroCount
    @Published var macroBufferSize = DS21Layout.defaultMacroBufferSize

    // Keymap & selection
    @Published var keymap: [[UInt16]] = DS21Layout.factoryLayers
    @Published var activeLayer = 0 {
        didSet {
            if activeLayer >= layerCount { activeLayer = 0 }
        }
    }
    @Published var selection: DS21Slot? = DS21Layout.keys.first
    @Published var activeKnob = 0

    // Macros
    @Published var macros: [[MacroStep]] = Array(repeating: [], count: DS21Layout.macroCount) {
        didSet { cachedMacroImage = nil }
    }
    @Published var storedMacroImage: [UInt8] = Array(repeating: 0, count: DS21Layout.macroCount)
    @Published var macroNames: [String]
    private var cachedMacroImage: [UInt8]?

    // Lighting (VIA v12 channel 3 QMK RGB Matrix)
    @Published var lighting = DS21LightingState() {
        didSet {
            if lighting.musicMode != oldValue.musicMode { defaults.set(lighting.musicMode.rawValue, forKey: "ds21.lighting.musicMode") }
            if lighting.musicSensitivity != oldValue.musicSensitivity { defaults.set(lighting.musicSensitivity, forKey: "ds21.lighting.musicSensitivity") }
            if lighting.musicColorMode != oldValue.musicColorMode { defaults.set(lighting.musicColorMode.rawValue, forKey: "ds21.lighting.musicColorMode") }
            if lighting.musicSyncOffsetMs != oldValue.musicSyncOffsetMs { defaults.set(lighting.musicSyncOffsetMs, forKey: "ds21.lighting.musicSyncOffsetMs") }
            if lighting.reactiveTypingRipple != oldValue.reactiveTypingRipple { defaults.set(lighting.reactiveTypingRipple, forKey: "ds21.lighting.reactiveTypingRipple") }
        }
    }
    @Published var screenSync = false
    weak var audioMonitor: AudioMonitor?
    weak var screenSampler: ScreenColorSampler?
    var canStopAudio: (() -> Bool)?
    var canStopScreen: (() -> Bool)?
    var onLightingModeChanged: (() -> Void)?

    // Live Key/Knob matrix state
    @Published var pressed: Set<Int> = []
    @Published var tested: Set<Int> = []
    @Published var totalPresses = 0
    @Published var totalKnobTurns = 0
    @Published var lastMatrixLabel: String?
    @Published var knobTurns: [Int] = [0, 0, 0, 0] // cumulative signed turns for 3D spin animation
    @Published var busy: String?

    let hid = HIDTransport(
        vendorID: DS21Layout.vendorID,
        productIDs: [DS21Layout.productID],
        queueLabel: "e68.ds21.hid"
    )
    var via: VIA {
        VIA(hid: hid, version: protocolVersion, rows: DS21Layout.rows, cols: DS21Layout.cols)
    }

    var onToast: ((String, Bool) -> Void)?
    var onMapLoaded: (() -> Void)?
    var onExplicitRestore: (() -> Void)?
    var onNumPressed: (() -> Void)?
    var onDisconnect: (() -> Void)?
    private let defaults = UserDefaults.standard
    private var started = false
    private var reloadGeneration: UInt64 = 0
    private var assignGenerations: [String: UInt64] = [:]
    private var assignRollbackValues: [String: UInt16] = [:]
    private var lightingPending = Set<VIA.LightingValue>()
    private var lightingNeedsSave = false
    private var lightingPump: Task<Void, Never>?
    private var lightingPumpGeneration: UInt64 = 0
    private var restoreLightingTask: Task<Void, Never>?
    private var restoreLightingGeneration: UInt64 = 0
    private var isRestoringLighting = false
    private var musicSyncTask: Task<Void, Never>?
    private var musicSyncGeneration: UInt64 = 0
    private var screenSyncTask: Task<Void, Never>?
    private var screenSyncGeneration: UInt64 = 0
    private var screenSyncStartGeneration: UInt64 = 0
    private var pollTask: Task<Void, Never>?
    private var pollGeneration: UInt64 = 0
    private var lightingWatchTask: Task<Void, Never>?
    private var lightingWatchGeneration: UInt64 = 0
    private var lightingWatchActive = false
    private var lightingWatchFast = false
    private var lastMatrixDown: Set<Int> = []
    private var numDown = false
    private var testingActive = false
    private var allowBackgroundNumPoll = true

    private init() {
        macroNames = defaults.stringArray(forKey: "ds21.macroNames") ?? []
        while macroNames.count < DS21Layout.macroCount { macroNames.append("") }
        if let rawMode = defaults.string(forKey: "ds21.lighting.musicMode"),
           let mode = MusicLightingMode(rawValue: rawMode) { lighting.musicMode = mode }
        if defaults.object(forKey: "ds21.lighting.musicSensitivity") != nil {
            lighting.musicSensitivity = max(0.2, min(defaults.double(forKey: "ds21.lighting.musicSensitivity"), 3.0))
        }
        if let rawColor = defaults.string(forKey: "ds21.lighting.musicColorMode"),
           let cm = MusicColorMode(rawValue: rawColor) { lighting.musicColorMode = cm }
        lighting.musicSyncOffsetMs = max(-150, min(defaults.integer(forKey: "ds21.lighting.musicSyncOffsetMs"), 300))
        lighting.reactiveTypingRipple = defaults.bool(forKey: "ds21.lighting.reactiveTypingRipple")
    }

    func attachSharedSamplers(
        audio: AudioMonitor,
        screen: ScreenColorSampler,
        canStopAudio: @escaping () -> Bool,
        canStopScreen: @escaping () -> Bool,
        onLightingModeChanged: @escaping () -> Void
    ) {
        self.audioMonitor = audio
        self.screenSampler = screen
        self.canStopAudio = canStopAudio
        self.canStopScreen = canStopScreen
        self.onLightingModeChanged = onLightingModeChanged
    }

    var screenSyncFollowsBrightness: Bool {
        get { defaults.object(forKey: "ds21.screenSync.followBrightness") as? Bool ?? true }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: "ds21.screenSync.followBrightness")
        }
    }

    var isReady: Bool { connection == .ready }
    var isConnected: Bool { isReady }

    func start() {
        guard !started else { return }
        started = true
        hid.onConnect = { [weak self] info in
            Task { @MainActor in await self?.connected(info) }
        }
        hid.onDisconnect = { [weak self] in
            Task { @MainActor in self?.disconnected() }
        }
        hid.start()
    }

    func shutdown() {
        let needsLighting = lightingNeedsSave || lightingPump != nil || isRestoringLighting
        if macrosDirty {
            MacroDraft.save("ds21.draft", steps: macros, baseline: storedMacroImage)
        } else if isReady {
            defaults.removeObject(forKey: "ds21.draft")
        }
        pollGeneration &+= 1
        pollTask?.cancel()
        pollTask = nil
        lightingWatchGeneration &+= 1
        lightingWatchTask?.cancel()
        lightingWatchTask = nil
        lightingPumpGeneration &+= 1
        lightingPump?.cancel()
        lightingPump = nil
        lightingPending.removeAll()
        restoreLightingGeneration &+= 1
        restoreLightingTask?.cancel()
        restoreLightingTask = nil
        isRestoringLighting = false
        let hadSync = lighting.musicSync || screenSync
        if lighting.musicSync {
            lighting.musicSync = false
            musicSyncGeneration &+= 1
            musicSyncTask?.cancel()
            musicSyncTask = nil
            if canStopAudio?() ?? true { audioMonitor?.stop() }
        }
        if screenSync {
            screenSyncStartGeneration &+= 1
            screenSyncGeneration &+= 1
            screenSync = false
            screenSyncTask?.cancel()
            screenSyncTask = nil
            if canStopScreen?() ?? true { screenSampler?.stop() }
        }
        if isReady && (needsLighting || hadSync) {
            lightingNeedsSave = false
            let via = self.via
            let state = self.lighting
            let saved = hid.runSynchronously({
                try via.setLighting(.effect, [state.effect], timeout: 0.15, attempts: 1)
                try via.setLighting(.brightness, [state.brightness], timeout: 0.15, attempts: 1)
                try via.setLighting(.speed, [state.speed], timeout: 0.15, attempts: 1)
                try via.setLighting(.color, [state.hue, state.saturation], timeout: 0.15, attempts: 1)
                if needsLighting {
                    try via.saveLighting()
                }
                _ = try via.readLighting()
            }, timeout: 2.0)
            if !saved { NSLog("Could not save DS21 lighting on quit") }
        }
        if isReady, macrosDirty, macrosFit {
            let via = self.via, image = macroImage, size = macroBufferSize
            if hid.runSynchronously({
                try via.writeMacroBuffer(image, bufferSize: size)
            }, timeout: 3.0) {
                defaults.removeObject(forKey: "ds21.draft")
            }
        }
        hid.stop()
    }

    func refreshMatrixPolling() {
        setMatrixTestActive(testingActive)
    }

    func setBackgroundNumPollAllowed(_ allowed: Bool) {
        guard allowBackgroundNumPoll != allowed else { return }
        allowBackgroundNumPoll = allowed
        setMatrixTestActive(testingActive)
    }

    func setMatrixTestActive(_ active: Bool) {
        testingActive = active
        if !active { pressed = []; lastMatrixDown = [] }
        let wantsPoll = active || (allowBackgroundNumPoll && onNumPressed != nil)
        if wantsPoll && isReady {
            guard pollTask == nil else { return }
            pollGeneration &+= 1
            let gen = pollGeneration
            let hid = self.hid
            let via = self.via
            pollTask = Task { [weak self] in
                defer {
                    if let self, self.pollGeneration == gen {
                        self.pollTask = nil
                    }
                }
                while !Task.isCancelled {
                    guard let self, self.pollGeneration == gen, self.isReady else { break }
                    // Poll at 8 ms while testing/watching actively so short encoder pulses are caught reliably.
                    let intervalMs = self.testingActive ? 8 : 120
                    if self.testingActive || self.onNumPressed != nil {
                        if let rows = try? await hid.run({ try via.matrixState() }) {
                            guard self.pollGeneration == gen else { break }
                            let down = rows.count > 1 && rows[1] & 1 != 0
                            if down && !self.numDown { self.onNumPressed?() }
                            self.numDown = down
                            if self.testingActive { self.handleMatrixRows(rows) }
                        }
                    }
                    try? await Task.sleep(for: .milliseconds(intervalMs))
                }
            }
        } else {
            pollGeneration &+= 1
            pollTask?.cancel()
            pollTask = nil
            pressed = []
            lastMatrixDown = []
            numDown = false
        }
    }

    /// Reads DS21 hardware lighting periodically so changes made on the numpad (`Hold /`) show up in real time.
    func setLightingWatch(_ active: Bool, fast: Bool = false) {
        lightingWatchActive = active
        lightingWatchFast = fast
        lightingWatchGeneration &+= 1
        lightingWatchTask?.cancel()
        lightingWatchTask = nil
        guard active, isReady else { return }
        let gen = lightingWatchGeneration
        let via = self.via
        lightingWatchTask = Task { [weak self] in
            defer {
                if let self, self.lightingWatchGeneration == gen {
                    self.lightingWatchTask = nil
                }
            }
            while !Task.isCancelled {
                guard let self, self.lightingWatchGeneration == gen, self.lightingWatchActive else { break }
                if self.isReady,
                   !self.lighting.musicSync,
                   !self.screenSync,
                   self.lightingPump == nil,
                   !self.isRestoringLighting,
                   self.busy == nil,
                   self.lightingPending.isEmpty,
                   let raw = try? await self.hid.run({ try via.readLighting() }),
                   self.lightingWatchGeneration == gen,
                   self.isReady,
                   !self.lighting.musicSync,
                   !self.screenSync,
                   self.lightingPump == nil,
                   !self.isRestoringLighting,
                   self.busy == nil,
                   self.lightingPending.isEmpty {
                    let prev = self.lighting
                    var next = prev
                    next.apply(raw)
                    if next != prev {
                        self.lighting = next
                        if prev.effect != next.effect { self.onLightingModeChanged?() }
                    }
                }
                let isActive = NSApp?.isActive ?? false
                let intervalMs = !isActive ? 2000 : (fast ? 450 : 900)
                try? await Task.sleep(for: .milliseconds(intervalMs))
            }
        }
    }

    /// One-shot live refresh (used when opening the Menu Bar popover).
    func refreshLightingNow() {
        guard isReady, !lighting.musicSync, !screenSync, lightingPump == nil, !isRestoringLighting, busy == nil, lightingPending.isEmpty else { return }
        let via = self.via
        Task { [weak self] in
            guard let self,
                  let raw = try? await self.hid.run({ try via.readLighting() }),
                  self.isReady, !self.lighting.musicSync, !self.screenSync,
                  self.lightingPump == nil, !self.isRestoringLighting,
                  self.busy == nil, self.lightingPending.isEmpty else { return }
            let prev = self.lighting
            var next = prev
            next.apply(raw)
            if next != prev {
                self.lighting = next
                if prev.effect != next.effect { self.onLightingModeChanged?() }
            }
        }
    }

    func clearTest() {
        tested = []
        pressed = []
        totalPresses = 0
        totalKnobTurns = 0
        lastMatrixLabel = nil
    }

    func recordProductivityKnobTurn(knob: Int, clockwise: Bool) {
        guard knob >= 0, knob < knobTurns.count else { return }
        knobTurns[knob] += clockwise ? 1 : -1
        activeKnob = knob
    }

    private func handleMatrixRows(_ rows: [UInt16]) {
        var nowDown = Set<Int>()
        for (r, mask) in rows.prefix(DS21Layout.rows).enumerated() {
            for c in 0..<DS21Layout.cols where (mask & (1 << c)) != 0 {
                nowDown.insert(r * DS21Layout.cols + c)
            }
        }
        if nowDown == lastMatrixDown { return }
        let newlyPressed = nowDown.subtracting(lastMatrixDown)
        lastMatrixDown = nowDown
        if pressed != nowDown { pressed = nowDown }
        if !newlyPressed.isEmpty {
            tested.formUnion(newlyPressed)
            for idx in newlyPressed {
                let row = idx / DS21Layout.cols, col = idx % DS21Layout.cols
                lastMatrixLabel = "r\(row):c\(col)"
                if let slot = DS21Layout.slot(at: idx), let k = slot.knobIndex {
                    activeKnob = k
                    if slot.kind == .knobTurnA {
                        knobTurns[k] -= 1
                        totalKnobTurns += 1
                    } else if slot.kind == .knobTurnB {
                        knobTurns[k] += 1
                        totalKnobTurns += 1
                    } else {
                        totalPresses += 1
                    }
                } else {
                    totalPresses += 1
                }
            }
        }
    }

    private func notify(_ text: String, isError: Bool = false) {
        onToast?(text, isError)
    }

    private(set) var supportsLayerControl = false
    private(set) var detectedLayer: UInt8?

    private struct Snapshot {
        var supportsLayerControl: Bool
        var detectedLayer: UInt8?
        var protocolVersion: Int
        var layerCount: Int
        var macroCount: Int
        var macroBufferSize: Int
        var keymap: [[UInt16]]
        var macroBuffer: [UInt8]
        var lighting: VIA.RawLighting
    }

    private func connected(_ info: DeviceInfo) async {
        device = info
        connection = .loading
        await reload()
    }

    func reload() async {
        reloadGeneration &+= 1
        let gen = reloadGeneration
        let hid = self.hid
        do {
            let snap = try await hid.run {
                let probe = VIA(hid: hid, version: 12, rows: DS21Layout.rows, cols: DS21Layout.cols)
                let versionReply = try probe.hid.request([1])
                let version = Int(versionReply[1]) << 8 | Int(versionReply[2])
                let via = VIA(hid: hid, version: version, rows: DS21Layout.rows, cols: DS21Layout.cols)
                let layers = max(1, min(try via.layerCount(), DS21Layout.layerCount))
                let bufferSize = try via.macroBufferSize()
                let mCount = max(1, min(try via.macroCount(), DS21Layout.macroCount))
                let layer = VIA.ds21Layer(in: versionReply)
                return Snapshot(
                    supportsLayerControl: layer != nil,
                    detectedLayer: layer,
                    protocolVersion: version,
                    layerCount: layers,
                    macroCount: mCount,
                    macroBufferSize: bufferSize,
                    keymap: try via.readKeymap(layers: layers),
                    macroBuffer: try via.readMacroBuffer(size: bufferSize),
                    lighting: try via.readLighting()
                )
            }
            guard gen == reloadGeneration else { return }
            supportsLayerControl = snap.supportsLayerControl
            detectedLayer = snap.detectedLayer
            protocolVersion = snap.protocolVersion
            layerCount = snap.layerCount
            macroCount = snap.macroCount
            macroBufferSize = snap.macroBufferSize
            keymap = snap.keymap
            activeLayer = max(0, min(activeLayer, snap.layerCount - 1))
            let deviceMacros = MacroCodec.split(snap.macroBuffer, count: snap.macroCount)
            let image = MacroCodec.image(deviceMacros)
            if !macrosDirty || storedMacroImage != image {
                let draft = CommandLine.arguments.contains("--backup") ? nil : MacroDraft.restore("ds21.draft", baseline: image, count: snap.macroCount)
                macros = draft ?? deviceMacros
            }
            storedMacroImage = image
            if !lighting.musicSync && !screenSync {
                lighting.apply(snap.lighting)
                lightingNeedsSave = false
            }
            assignGenerations.removeAll()
            assignRollbackValues.removeAll()
            connection = .ready
            onMapLoaded?()
            setMatrixTestActive(testingActive)
            if lightingWatchActive { setLightingWatch(true, fast: lightingWatchFast) }
            if lighting.musicSync {
                audioMonitor?.start()
                startHardwareMusicSync()
            } else if screenSync {
                restartScreenSyncOnReconnect()
            }
            onLightingModeChanged?()
        } catch {
            guard gen == reloadGeneration else { return }
            connection = .failed(error.localizedDescription)
        }
    }

    private func disconnected() {
        onDisconnect?()
        reloadGeneration &+= 1
        device = nil
        supportsLayerControl = false
        detectedLayer = nil
        connection = .searching
        busy = nil
        pollGeneration &+= 1
        pollTask?.cancel()
        pollTask = nil
        lightingWatchGeneration &+= 1
        lightingWatchTask?.cancel()
        lightingWatchTask = nil
        lightingPumpGeneration &+= 1
        lightingPump?.cancel()
        lightingPump = nil
        restoreLightingGeneration &+= 1
        restoreLightingTask?.cancel()
        restoreLightingTask = nil
        isRestoringLighting = false
        musicSyncGeneration &+= 1
        musicSyncTask?.cancel()
        musicSyncTask = nil
        screenSyncStartGeneration &+= 1
        screenSyncGeneration &+= 1
        screenSyncTask?.cancel()
        screenSyncTask = nil
        if lighting.musicSync, canStopAudio?() ?? true { audioMonitor?.stop() }
        if screenSync, canStopScreen?() ?? true { screenSampler?.stop() }
        lightingPending.removeAll()
        lightingNeedsSave = false
        pressed = []
        lastMatrixDown = []
        numDown = false
        assignGenerations.removeAll()
        assignRollbackValues.removeAll()
    }

    // MARK: Keymap & Knobs

    func code(layer: Int, _ slot: DS21Slot) -> UInt16 {
        guard layer >= 0, layer < keymap.count, slot.index >= 0, slot.index < keymap[layer].count else { return 0 }
        return keymap[layer][slot.index]
    }

    func factoryCode(layer: Int, _ slot: DS21Slot) -> UInt16? {
        guard layer >= 0, layer < DS21Layout.factoryLayers.count,
              slot.index >= 0, slot.index < DS21Layout.factoryLayers[layer].count else { return nil }
        return DS21Layout.factoryLayers[layer][slot.index]
    }

    func isModified(layer: Int, _ slot: DS21Slot) -> Bool {
        guard let f = factoryCode(layer: layer, slot) else { return false }
        return f != code(layer: layer, slot)
    }

    func modifiedCount(layer: Int) -> Int {
        DS21Layout.all.filter { isModified(layer: layer, $0) }.count
    }

    func legend(layer: Int, _ slot: DS21Slot) -> Legend {
        DS21Layout.describe(code(layer: layer, slot), macroNames: macroNames).legend
    }

    func describe(_ code: UInt16) -> KeyDef {
        DS21Layout.describe(code, macroNames: macroNames)
    }

    func assign(_ code: UInt16, layer: Int, slot: DS21Slot) {
        guard isReady, layer >= 0, layer < keymap.count, slot.index >= 0, slot.index < keymap[layer].count else { return }
        let prev = keymap[layer][slot.index]
        guard prev != code else { return }
        let key = "\(layer):\(slot.index)"
        if assignRollbackValues[key] == nil {
            assignRollbackValues[key] = prev
        }
        let gen = (assignGenerations[key] ?? 0) &+ 1
        assignGenerations[key] = gen
        let reloadGen = reloadGeneration
        keymap[layer][slot.index] = code
        let via = self.via
        Task {
            do {
                try await hid.run { try via.setKey(layer: layer, index: slot.index, code: code) }
                guard reloadGen == reloadGeneration, assignGenerations[key] == gen else { return }
                assignRollbackValues.removeValue(forKey: key)
            } catch {
                guard reloadGen == reloadGeneration, assignGenerations[key] == gen else { return }
                let rollback = assignRollbackValues.removeValue(forKey: key) ?? prev
                if layer < keymap.count, slot.index < keymap[layer].count {
                    keymap[layer][slot.index] = rollback
                }
                notify("DS21 didn’t keep that key. \(error.localizedDescription)", isError: true)
            }
        }
    }

    func applyKeymap(_ target: [[UInt16]], layers: [Int]? = nil, label: String) async -> Int? {
        guard isReady, busy == nil else { return nil }
        let indices = (layers ?? Array(0..<layerCount)).filter { $0 >= 0 && $0 < min(layerCount, target.count, keymap.count) }
        var changes = [(layer: Int, index: Int, code: UInt16)]()
        for l in indices {
            for s in DS21Layout.all where s.index < target[l].count && s.index < keymap[l].count {
                let desired = target[l][s.index]
                if keymap[l][s.index] != desired {
                    changes.append((l, s.index, desired))
                }
            }
        }
        guard !changes.isEmpty else { return 0 }
        busy = label
        defer { busy = nil }
        let reloadGen = reloadGeneration
        let layers = layerCount
        let expected = keymap
        let via = self.via
        do {
            let fresh = try await hid.run {
                let before = try via.readKeymap(layers: layers)
                guard before == expected else { throw HIDError.verifyFailed("DS21 changed. Reload before trying again.") }
                var written = 0
                do {
                    for ch in changes {
                        written += 1
                        try via.setKey(layer: ch.layer, index: ch.index, code: ch.code)
                    }
                    let after = try via.readKeymap(layers: layers)
                    guard changes.allSatisfy({ after[$0.layer][$0.index] == $0.code }) else {
                        throw HIDError.verifyFailed("DS21 keymap mismatch")
                    }
                    return after
                } catch {
                    for ch in changes.prefix(written).reversed() {
                        try? via.setKey(layer: ch.layer, index: ch.index, code: before[ch.layer][ch.index])
                    }
                    throw error
                }
            }
            guard reloadGen == reloadGeneration, isReady else { return nil }
            keymap = fresh
            assignGenerations.removeAll()
            assignRollbackValues.removeAll()
            return changes.count
        } catch {
            if reloadGen == reloadGeneration, isReady { await reload() }
            notify("DS21 restore stopped. \(error.localizedDescription)", isError: true)
            return nil
        }
    }

    func applyStandalone(
        keymap targetKeymap: [[UInt16]],
        macros targetMacros: [[MacroStep]],
        macroNames targetMacroNames: [String],
        label: String
    ) async -> Bool {
        guard isReady, busy == nil else { return false }
        let layers = DS21HardwareCompiler.managedLayers
        let targetImage = MacroCodec.image(targetMacros)
        let macrosChanged = targetImage != storedMacroImage
        let keymapChanged = layers.contains { layer in
            layer < keymap.count && layer < targetKeymap.count && DS21Layout.all.contains { slot in
                slot.index < keymap[layer].count && slot.index < targetKeymap[layer].count
                    && keymap[layer][slot.index] != targetKeymap[layer][slot.index]
            }
        }
        guard macrosChanged || keymapChanged else {
            if macroNames != targetMacroNames {
                macroNames = targetMacroNames
                defaults.set(macroNames, forKey: "ds21.macroNames")
            }
            return true
        }
        guard targetImage.count <= macroCapacity else {
            notify("DS21 macro buffer is full.", isError: true)
            return false
        }
        busy = label
        defer { busy = nil }
        let reloadGen = reloadGeneration
        let totalLayers = layerCount
        let bufferSize = macroBufferSize
        let via = self.via
        do {
            let freshKeymap = try await hid.run { () -> [[UInt16]] in
                if macrosChanged {
                    try via.writeMacroBuffer(targetImage, bufferSize: bufferSize)
                }
                let before = try via.readKeymap(layers: totalLayers)
                var changes = [(layer: Int, index: Int, code: UInt16)]()
                for l in layers where l < before.count && l < targetKeymap.count {
                    for s in DS21Layout.all where s.index < before[l].count && s.index < targetKeymap[l].count {
                        if before[l][s.index] != targetKeymap[l][s.index] {
                            changes.append((l, s.index, targetKeymap[l][s.index]))
                        }
                    }
                }
                for ch in changes {
                    try via.setKey(layer: ch.layer, index: ch.index, code: ch.code)
                }
                if changes.isEmpty { return before }
                let after = try via.readKeymap(layers: totalLayers)
                guard changes.allSatisfy({ after[$0.layer][$0.index] == $0.code }) else {
                    throw HIDError.verifyFailed("DS21 keymap mismatch")
                }
                return after
            }
            guard reloadGen == reloadGeneration, isReady else { return false }
            keymap = freshKeymap
            macros = targetMacros
            storedMacroImage = targetImage
            macroNames = targetMacroNames
            defaults.set(macroNames, forKey: "ds21.macroNames")
            defaults.removeObject(forKey: "ds21.draft")
            assignGenerations.removeAll()
            assignRollbackValues.removeAll()
            return true
        } catch {
            if reloadGen == reloadGeneration, isReady { await reload() }
            notify("Could not save DS21 standalone setup. \(error.localizedDescription)", isError: true)
            return false
        }
    }

    @discardableResult
    func applyStandaloneSynchronously(
        keymap targetKeymap: [[UInt16]],
        macros targetMacros: [[MacroStep]],
        macroNames targetMacroNames: [String],
        timeout: TimeInterval = 6.0
    ) -> Bool {
        guard isReady else { return false }
        let targetImage = MacroCodec.image(targetMacros)
        guard targetImage.count <= macroCapacity else { return false }
        let macrosChanged = targetImage != storedMacroImage
        let layers = DS21HardwareCompiler.managedLayers
        let totalLayers = layerCount
        let bufferSize = macroBufferSize
        let via = self.via
        let ok = hid.runSynchronously({
            if macrosChanged {
                try via.writeMacroBuffer(targetImage, bufferSize: bufferSize)
            }
            let before = try via.readKeymap(layers: totalLayers)
            var changes = [(layer: Int, index: Int, code: UInt16)]()
            for l in layers where l < before.count && l < targetKeymap.count {
                for s in DS21Layout.all where s.index < before[l].count && s.index < targetKeymap[l].count {
                    if before[l][s.index] != targetKeymap[l][s.index] {
                        changes.append((l, s.index, targetKeymap[l][s.index]))
                    }
                }
            }
            for ch in changes {
                try via.setKey(layer: ch.layer, index: ch.index, code: ch.code)
            }
            guard !changes.isEmpty else { return }
            let after = try via.readKeymap(layers: totalLayers)
            guard changes.allSatisfy({ after[$0.layer][$0.index] == $0.code }) else {
                throw HIDError.verifyFailed("DS21 keymap mismatch")
            }
        }, timeout: timeout)
        if ok {
            var updated = keymap
            for l in layers where l < updated.count && l < targetKeymap.count {
                for s in DS21Layout.all where s.index < updated[l].count && s.index < targetKeymap[l].count {
                    updated[l][s.index] = targetKeymap[l][s.index]
                }
            }
            keymap = updated
            macros = targetMacros
            storedMacroImage = targetImage
            macroNames = targetMacroNames
            defaults.set(targetMacroNames, forKey: "ds21.macroNames")
            defaults.removeObject(forKey: "ds21.draft")
            return true
        }
        return false
    }

    func restoreFactoryKeymap(layers: [Int]? = nil) async {
        if let n = await applyKeymap(DS21Layout.factoryLayers, layers: layers, label: "Restoring DS21 factory keys") {
            onExplicitRestore?()
            onMapLoaded?()
            notify(n == 0 ? "DS21 already matches the factory keymap." : "Restored \(n) DS21 key\(n == 1 ? "" : "s").")
        }
    }

    // MARK: Lighting (VIA v12 Channel 3 RGB Matrix — debounced, saves only after idle)

    func applyWallpaperColor() {
        Task { @MainActor [weak self] in
            let wp = await WallpaperColorSampler.shared.refreshAndFetch()
            guard let self, self.isReady, !self.screenSync,
                  (!self.lighting.musicSync || self.lighting.musicColorMode == .custom) else { return }
            let h = UInt8(min(255, max(0, Int((wp.hue * 255).rounded()))))
            let s = UInt8(min(255, max(0, Int((wp.saturation * 255).rounded()))))
            self.updateLighting([.color]) {
                $0.hue = h
                $0.saturation = s
            }
            self.notify("DS21 colour set from your wallpaper.")
        }
    }

    private func cancelLightingTasksForModeSwitch() {
        lightingPumpGeneration &+= 1
        lightingPump?.cancel()
        lightingPump = nil
        lightingPending.removeAll()
        restoreLightingGeneration &+= 1
        restoreLightingTask?.cancel()
        restoreLightingTask = nil
        isRestoringLighting = false
    }

    func setBacklightOn(_ on: Bool) {
        if !on {
            var hadLiveSync = false
            if screenSync {
                disableScreenSyncWithoutRestoring()
                hadLiveSync = true
            }
            if lighting.musicSync {
                lighting.musicSync = false
                musicSyncGeneration &+= 1
                musicSyncTask?.cancel()
                musicSyncTask = nil
                if canStopAudio?() ?? true { audioMonitor?.stop() }
                hadLiveSync = true
            }
            cancelLightingTasksForModeSwitch()
            onLightingModeChanged?()
            if lighting.effect == 0 {
                if hadLiveSync {
                    updateLighting([.effect, .brightness, .speed, .color]) { $0.effect = 0 }
                }
                return
            }
            updateLighting(hadLiveSync ? [.effect, .brightness, .speed, .color] : [.effect]) { $0.effect = 0 }
            return
        }
        updateLighting([.effect, .brightness]) { state in
            if state.effect == 0 {
                state.effect = state.lastEffect > 0 ? state.lastEffect : DS21LightingCatalog.defaultEffect
            }
            if state.brightness == 0 {
                state.brightness = state.lastBrightness > 0 ? state.lastBrightness : UInt8(DS21LightingCatalog.maxBrightness)
            }
        }
    }

    func setReactiveRipple(_ on: Bool) {
        lighting.reactiveTypingRipple = on
        onLightingModeChanged?()
    }

    func setMusicSync(_ active: Bool) {
        guard lighting.musicSync != active else { return }
        lighting.musicSync = active
        if active {
            cancelLightingTasksForModeSwitch()
            if screenSync { disableScreenSyncWithoutRestoring() }
            if lighting.brightness == 0 {
                lighting.brightness = lighting.lastBrightness > 0 ? lighting.lastBrightness : UInt8(DS21LightingCatalog.maxBrightness)
            }
            if lighting.effect == 0 {
                lighting.effect = lighting.lastEffect > 0 ? lighting.lastEffect : DS21LightingCatalog.defaultEffect
            }
            audioMonitor?.start()
            startHardwareMusicSync()
            notify("DS21 Sound Wave on")
        } else {
            musicSyncGeneration &+= 1
            musicSyncTask?.cancel()
            musicSyncTask = nil
            lightingPumpGeneration &+= 1
            lightingPump?.cancel()
            lightingPump = nil
            lightingPending.removeAll()
            if canStopAudio?() ?? true { audioMonitor?.stop() }
            restoreStandardLighting()
            notify("DS21 Sound Wave off")
        }
        onLightingModeChanged?()
    }

    func setMusicMode(_ mode: MusicLightingMode) { lighting.musicMode = mode }
    func setMusicSensitivity(_ sensitivity: Double) { lighting.musicSensitivity = max(0.2, min(sensitivity, 3.0)) }
    func setMusicColorMode(_ mode: MusicColorMode) {
        lighting.musicColorMode = mode
        if mode == .custom && lighting.musicSync && isReady {
            let via = self.via
            let h = lighting.hue, s = lighting.saturation
            Task { _ = try? await self.hid.run { try via.setLighting(.color, [h, s], timeout: 0.12, attempts: 1) } }
        }
    }
    func setMusicSyncOffset(_ ms: Int) { lighting.musicSyncOffsetMs = max(-150, min(ms, 300)) }

    private func disableScreenSyncWithoutRestoring() {
        screenSyncStartGeneration &+= 1
        screenSyncGeneration &+= 1
        screenSync = false
        screenSyncTask?.cancel()
        screenSyncTask = nil
        if canStopScreen?() ?? true { screenSampler?.stop() }
    }

    func handleScreenSamplerUnexpectedStop() {
        guard screenSync else { return }
        disableScreenSyncWithoutRestoring()
        restoreStandardLighting()
        onLightingModeChanged?()
        notify("DS21 Screen Glow stopped")
    }

    func setScreenSync(_ active: Bool) {
        guard active != screenSync else { return }
        guard active else {
            disableScreenSyncWithoutRestoring()
            lightingPumpGeneration &+= 1
            lightingPump?.cancel()
            lightingPump = nil
            lightingPending.removeAll()
            restoreStandardLighting()
            onLightingModeChanged?()
            notify("DS21 Screen Glow off")
            return
        }
        guard ScreenColorSampler.hasPermission else {
            PermissionManager.shared.request(.screenRecording)
            notify("Allow Desktudio under Screen Recording, then turn Screen Glow on again.", isError: true)
            return
        }
        cancelLightingTasksForModeSwitch()
        if lighting.musicSync {
            lighting.musicSync = false
            musicSyncGeneration &+= 1
            musicSyncTask?.cancel()
            musicSyncTask = nil
            if canStopAudio?() ?? true { audioMonitor?.stop() }
        }
        startScreenSamplerAndLoop(notifyUser: true)
    }

    private func restartScreenSyncOnReconnect() {
        startScreenSamplerAndLoop(notifyUser: false)
    }

    private func startScreenSamplerAndLoop(notifyUser: Bool) {
        screenSyncStartGeneration &+= 1
        let gen = screenSyncStartGeneration
        screenSync = true
        onLightingModeChanged?()
        Task {
            guard let sampler = self.screenSampler else {
                guard gen == self.screenSyncStartGeneration else { return }
                self.screenSync = false
                self.onLightingModeChanged?()
                return
            }
            do {
                try await sampler.start()
                guard gen == self.screenSyncStartGeneration, self.screenSync else {
                    if self.canStopScreen?() ?? true { sampler.stop() }
                    return
                }
                guard self.isReady else {
                    if self.canStopScreen?() ?? true { sampler.stop() }
                    return
                }
                if self.lighting.brightness == 0 {
                    self.lighting.brightness = self.lighting.lastBrightness > 0 ? self.lighting.lastBrightness : UInt8(DS21LightingCatalog.maxBrightness)
                }
                if self.lighting.effect == 0 {
                    self.lighting.effect = self.lighting.lastEffect > 0 ? self.lighting.lastEffect : DS21LightingCatalog.defaultEffect
                }
                self.startScreenSyncLoop()
                if notifyUser { self.notify("DS21 Screen Glow on") }
            } catch {
                guard gen == self.screenSyncStartGeneration else { return }
                self.screenSync = false
                self.onLightingModeChanged?()
                self.notify("Screen Glow could not start. \(error.localizedDescription)", isError: true)
            }
        }
    }

    func startHardwareMusicSync() {
        musicSyncGeneration &+= 1
        let gen = musicSyncGeneration
        musicSyncTask?.cancel()
        musicSyncTask = nil
        guard isReady, let audio = audioMonitor else { return }
        let via = self.via
        musicSyncTask = Task { [weak self] in
            defer {
                if let self, self.musicSyncGeneration == gen {
                    self.musicSyncTask = nil
                }
            }
            guard let self else { return }
            while !Task.isCancelled && (self.lightingPump != nil || self.isRestoringLighting) {
                try? await Task.sleep(for: .milliseconds(30))
            }
            guard !Task.isCancelled, self.musicSyncGeneration == gen, self.isReady, self.lighting.musicSync else { return }
            let initH = self.lighting.hue, initS = self.lighting.saturation
            // QMK RGB Matrix mode 1 = solid color (kept in RAM; never commits EEPROM while streaming).
            var effectApplied = (try? await self.hid.run { () throws -> Void in
                try via.setLighting(.effect, [1])
                try via.setLighting(.color, [initH, initS])
            }) != nil
            var engine = MusicLightEngine()
            var lastRaw = -1, lastHue = -1, lastSat = -1
            var lastKeepAlive = Date.distantPast
            var hidLatency: Double = 0.014
            let clock = ContinuousClock()
            while !Task.isCancelled {
                let frameStart = clock.now
                guard self.musicSyncGeneration == gen, self.lighting.musicSync else { break }
                guard self.isReady, self.lightingPump == nil, !self.isRestoringLighting else {
                    try? await Task.sleep(for: .milliseconds(60))
                    continue
                }
                if !effectApplied {
                    effectApplied = (try? await self.hid.run {
                        try via.setLighting(.effect, [1], timeout: 0.08, attempts: 1)
                    }) != nil
                    if !effectApplied {
                        try? await Task.sleep(for: .milliseconds(40))
                        continue
                    }
                }
                let state = self.lighting
                let delay = MusicLightEngine.delay(
                    outputLatency: audio.outputLatency(),
                    userOffsetMs: state.musicSyncOffsetMs,
                    consumerLatency: hidLatency
                )
                let snap = audio.snapshot(delay: delay)
                let now = Date()
                let frame = engine.step(snap, settings: MusicLightEngine.Settings(state), now: now.timeIntervalSinceReferenceDate)
                let maxRaw = Float(max(1, state.brightness))
                let raw = Int((frame.level * maxRaw).rounded())
                let hueByte = Int((frame.hue * 255).rounded()) & 0xFF
                let satByte = min(255, max(0, Int((frame.saturation * 255).rounded())))
                let hueDelta = lastHue < 0 ? 255 : min(abs(hueByte - lastHue), 256 - abs(hueByte - lastHue))
                let keepAlive = now.timeIntervalSince(lastKeepAlive) > 1.2
                let sendBright = keepAlive || abs(raw - lastRaw) >= 2 || (raw == 0) != (lastRaw == 0)
                let sendColor = keepAlive || hueDelta >= 2 || abs(satByte - lastSat) >= 3
                if sendBright || sendColor {
                    let b = UInt8(max(0, min(255, raw))), h = UInt8(hueByte), sa = UInt8(satByte)
                    let t0 = clock.now
                    let ok = (try? await self.hid.run { () throws -> Void in
                        if sendBright { try via.setLighting(.brightness, [b], timeout: 0.05, attempts: 1) }
                        if sendColor { try via.setLighting(.color, [h, sa], timeout: 0.05, attempts: 1) }
                    }) != nil
                    if ok {
                        let writes = Double((sendBright ? 1 : 0) + (sendColor ? 1 : 0))
                        let took = t0.duration(to: clock.now)
                        let seconds = Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18
                        hidLatency = hidLatency * 0.9 + min(0.08, seconds / max(1, writes)) * 0.1
                        if sendBright { lastRaw = raw }
                        if sendColor { lastHue = hueByte; lastSat = satByte }
                        if keepAlive { lastKeepAlive = now }
                    }
                }
                let elapsed = frameStart.duration(to: clock.now)
                let idle = !snap.isPlaying && frame.energy < 0.005 && frame.flash == 0
                let targetFrame = Duration.milliseconds(idle ? 80 : 22)
                if elapsed < targetFrame {
                    try? await Task.sleep(for: targetFrame - elapsed)
                } else {
                    try? await Task.sleep(for: .milliseconds(4))
                }
            }
        }
    }

    private func startScreenSyncLoop() {
        screenSyncGeneration &+= 1
        let gen = screenSyncGeneration
        screenSyncTask?.cancel()
        screenSyncTask = nil
        guard isReady, screenSync, let sampler = screenSampler else { return }
        let via = self.via
        screenSyncTask = Task { [weak self] in
            defer {
                if let self, self.screenSyncGeneration == gen {
                    self.screenSyncTask = nil
                }
            }
            guard let self else { return }
            while !Task.isCancelled && (self.lightingPump != nil || self.isRestoringLighting) {
                try? await Task.sleep(for: .milliseconds(30))
            }
            guard !Task.isCancelled, self.screenSyncGeneration == gen, self.isReady, self.screenSync else { return }
            var effectApplied = (try? await self.hid.run { try via.setLighting(.effect, [1]) }) != nil
            var hue = sampler.current.hue, sat = sampler.current.saturation, level = sampler.current.brightness
            var lastHue = -1, lastSat = -1, lastRaw = -1
            var lastKeepAlive = Date.distantPast
            while !Task.isCancelled {
                guard self.screenSyncGeneration == gen, self.screenSync else { break }
                guard self.isReady, self.lightingPump == nil, !self.isRestoringLighting else {
                    try? await Task.sleep(for: .milliseconds(60))
                    continue
                }
                if !effectApplied {
                    effectApplied = (try? await self.hid.run {
                        try via.setLighting(.effect, [1], timeout: 0.08, attempts: 1)
                    }) != nil
                    if !effectApplied {
                        try? await Task.sleep(for: .milliseconds(40))
                        continue
                    }
                }
                let s = sampler.current
                var dh = s.hue - hue
                if dh > 0.5 { dh -= 1 } else if dh < -0.5 { dh += 1 }
                hue = (hue + dh * 0.22).truncatingRemainder(dividingBy: 1)
                if hue < 0 { hue += 1 }
                sat += (s.saturation - sat) * 0.22
                level += (s.brightness - level) * 0.18
                let maxRaw = Float(max(1, self.lighting.brightness))
                let scale: Float = self.screenSyncFollowsBrightness ? min(1, 0.12 + level * 1.4) : 1
                let raw = Int((maxRaw * scale).rounded())
                let hueByte = Int((hue * 255).rounded()) & 0xFF
                let satByte = min(255, max(0, Int((sat * 255).rounded())))
                let now = Date()
                let keepAlive = now.timeIntervalSince(lastKeepAlive) > 1.5
                let hueDelta = lastHue < 0 ? 255 : min(abs(hueByte - lastHue), 256 - abs(hueByte - lastHue))
                let sendColor = keepAlive || hueDelta >= 2 || abs(satByte - lastSat) >= 3
                let sendBright = keepAlive || abs(raw - lastRaw) >= 2
                if sendColor || sendBright {
                    let h = UInt8(hueByte), sa = UInt8(satByte), b = UInt8(max(0, min(255, raw)))
                    let ok = (try? await self.hid.run { () throws -> Void in
                        if sendColor { try via.setLighting(.color, [h, sa], timeout: 0.05, attempts: 1) }
                        if sendBright { try via.setLighting(.brightness, [b], timeout: 0.05, attempts: 1) }
                    }) != nil
                    if ok {
                        if sendColor { lastHue = hueByte; lastSat = satByte }
                        if sendBright { lastRaw = raw }
                        if keepAlive { lastKeepAlive = now }
                    }
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private func restoreStandardLighting() {
        guard isReady else { return }
        let via = self.via
        let state = self.lighting
        restoreLightingTask?.cancel()
        restoreLightingTask = nil
        restoreLightingGeneration &+= 1
        let gen = restoreLightingGeneration
        isRestoringLighting = true
        restoreLightingTask = Task { [weak self] in
            defer {
                if let self, self.restoreLightingGeneration == gen {
                    self.isRestoringLighting = false
                    self.restoreLightingTask = nil
                }
            }
            guard let self,
                  !Task.isCancelled,
                  self.restoreLightingGeneration == gen,
                  self.isReady,
                  !self.lighting.musicSync,
                  !self.screenSync,
                  self.lightingPump == nil else { return }
            do {
                let actual = try await self.hid.run { () -> VIA.RawLighting in
                    try via.setLighting(.effect, [state.effect])
                    try via.setLighting(.brightness, [state.brightness])
                    try via.setLighting(.speed, [state.speed])
                    try via.setLighting(.color, [state.hue, state.saturation])
                    try via.saveLighting()
                    return try via.readLighting()
                }
                guard self.restoreLightingGeneration == gen else { return }
                if self.lightingPending.isEmpty && !self.lighting.musicSync && !self.screenSync {
                    self.lightingNeedsSave = false
                    self.reconcileHardwareLighting(actual, expected: state)
                }
            } catch {
                guard self.restoreLightingGeneration == gen else { return }
                self.lightingNeedsSave = true
            }
        }
    }

    func updateLighting(_ changed: Set<VIA.LightingValue>, mutate: (inout DS21LightingState) -> Void) {
        var next = lighting
        mutate(&next)
        if next.brightness > 0 { next.lastBrightness = next.brightness }
        if next.effect != 0 { next.lastEffect = next.effect }
        let turnsOffSync = changed.contains(.effect) && (screenSync || lighting.musicSync)
        guard next != lighting || turnsOffSync else { return }
        let prev = lighting
        var values = changed
        if changed.contains(.effect) {
            restoreLightingGeneration &+= 1
            restoreLightingTask?.cancel()
            restoreLightingTask = nil
            isRestoringLighting = false
            if screenSync {
                disableScreenSyncWithoutRestoring()
                values.formUnion([.brightness, .speed, .color])
            }
            if next.musicSync {
                next.musicSync = false
                musicSyncGeneration &+= 1
                musicSyncTask?.cancel()
                musicSyncTask = nil
                if canStopAudio?() ?? true { audioMonitor?.stop() }
                values.formUnion([.brightness, .speed, .color])
            }
        } else if !next.musicSync && !screenSync && isRestoringLighting {
            restoreLightingGeneration &+= 1
            restoreLightingTask?.cancel()
            restoreLightingTask = nil
            isRestoringLighting = false
            values.formUnion([.effect, .brightness, .speed, .color])
        }
        lighting = next
        if prev.effect != next.effect || prev.reactiveTypingRipple != next.reactiveTypingRipple || turnsOffSync {
            onLightingModeChanged?()
        }
        if (next.musicSync || screenSync) && !changed.contains(.effect) {
            lightingNeedsSave = true
            return
        }
        guard isReady else { return }
        lightingPending.formUnion(values)
        lightingNeedsSave = true
        scheduleLightingPump()
    }

    private func scheduleLightingPump() {
        lightingPumpGeneration &+= 1
        let gen = lightingPumpGeneration
        lightingPump?.cancel()
        lightingPump = Task { [weak self] in
            defer {
                if let self, self.lightingPumpGeneration == gen {
                    self.lightingPump = nil
                }
            }
            try? await Task.sleep(for: .milliseconds(70))
            guard !Task.isCancelled, let self, self.lightingPumpGeneration == gen, self.isReady else { return }
            let pending = self.lightingPending
            self.lightingPending.removeAll()
            guard !pending.isEmpty else { return }
            let state = self.lighting
            let via = self.via
            do {
                try await self.hid.run {
                    if pending.contains(.effect) { try via.setLighting(.effect, [state.effect]) }
                    if pending.contains(.brightness) { try via.setLighting(.brightness, [state.brightness]) }
                    if pending.contains(.speed) { try via.setLighting(.speed, [state.speed]) }
                    if pending.contains(.color) { try via.setLighting(.color, [state.hue, state.saturation]) }
                }
            } catch {
                guard self.lightingPumpGeneration == gen else { return }
                self.lightingPending.formUnion(pending)
                self.lightingNeedsSave = true
                self.notify("DS21 lighting update failed. \(error.localizedDescription)", isError: true)
                return
            }
            try? await Task.sleep(for: .milliseconds(480))
            guard !Task.isCancelled,
                  self.lightingPumpGeneration == gen,
                  self.isReady,
                  self.lightingPending.isEmpty,
                  self.lightingNeedsSave,
                  !self.lighting.musicSync,
                  !self.screenSync else { return }
            do {
                let actual = try await self.hid.run { () -> VIA.RawLighting in
                    try via.saveLighting()
                    return try via.readLighting()
                }
                guard self.lightingPumpGeneration == gen,
                      self.lightingPending.isEmpty,
                      !self.lighting.musicSync,
                      !self.screenSync else { return }
                self.lightingNeedsSave = false
                self.reconcileHardwareLighting(actual, expected: state)
            } catch {
                guard self.lightingPumpGeneration == gen else { return }
                // Writes already landed; keep lightingNeedsSave true so shutdown() retries saving to EEPROM.
                self.lightingNeedsSave = true
                self.notify("Could not save DS21 lighting. \(error.localizedDescription)", isError: true)
            }
        }
    }

    /// Folds firmware-clamped or rounded readback (e.g. `255 -> 250` on DS21 QMK `RGB_MATRIX_MAXIMUM_BRIGHTNESS`)
    /// into app state instead of rejecting valid writes with a mismatch error.
    private func reconcileHardwareLighting(_ actual: VIA.RawLighting, expected: DS21LightingState) {
        let wanted = VIA.RawLighting(
            brightness: expected.brightness,
            effect: expected.effect,
            speed: expected.speed,
            hue: expected.hue,
            saturation: expected.saturation
        )
        guard actual != wanted else { return }
        NSLog(
            "DS21 lighting reconciled (sent eff=%u bri=%u spd=%u h=%u s=%u -> read eff=%u bri=%u spd=%u h=%u s=%u)",
            wanted.effect, wanted.brightness, wanted.speed, wanted.hue, wanted.saturation,
            actual.effect, actual.brightness, actual.speed, actual.hue, actual.saturation
        )
        let prevEffect = lighting.effect
        var reconciled = lighting
        reconciled.apply(actual)
        lighting = reconciled
        if prevEffect != reconciled.effect {
            onLightingModeChanged?()
        }
    }

    // MARK: Macros

    var macroCapacity: Int { VIA.usableMacroBytes(bufferSize: macroBufferSize) }
    var macroImage: [UInt8] {
        if let cached = cachedMacroImage { return cached }
        let encoded = MacroCodec.image(macros)
        cachedMacroImage = encoded
        return encoded
    }
    var macroBytesUsed: Int { macroImage.count }
    var macrosDirty: Bool { macroImage != storedMacroImage }
    var macrosFit: Bool { macroBytesUsed <= macroCapacity }

    func setMacroName(_ name: String, slot: Int) {
        guard slot >= 0, slot < macroNames.count else { return }
        macroNames[slot] = name
        defaults.set(macroNames, forKey: "ds21.macroNames")
    }

    @discardableResult
    func writeMacros() async -> Bool {
        guard isReady, macrosFit else { return false }
        let image = macroImage
        let size = macroBufferSize
        let reloadGen = reloadGeneration
        let via = self.via
        busy = "Saving DS21 macros"
        defer { busy = nil }
        do {
            try await hid.run { try via.writeMacroBuffer(image, bufferSize: size) }
            guard reloadGen == reloadGeneration, isReady else { return false }
            storedMacroImage = image
            defaults.removeObject(forKey: "ds21.draft")
            notify("Macros saved to the DS21.")
            return true
        } catch {
            notify("DS21 macros were not saved. \(error.localizedDescription)", isError: true)
            return false
        }
    }

    func revertMacros() {
        defaults.removeObject(forKey: "ds21.draft")
        macros = MacroCodec.split(storedMacroImage, count: macroCount)
    }

    func clearMacros() async {
        let previous = macros
        let reloadGen = reloadGeneration
        let empty = Array(repeating: [MacroStep](), count: macroCount)
        macros = empty
        if !(await writeMacros()), reloadGen == reloadGeneration, macros == empty {
            macros = previous
        }
    }

    /// Keys and knob actions on any layer that trigger the given macro slot.
    func keysUsingMacro(_ slot: Int) -> [(layer: Int, slot: DS21Slot)] {
        var hits = [(Int, DS21Slot)]()
        for layer in 0..<min(layerCount, keymap.count) {
            for s in DS21Layout.all where s.index < keymap[layer].count && Keycodes.macroSlot(of: keymap[layer][s.index]) == slot {
                hits.append((layer, s))
            }
        }
        return hits
    }

    // MARK: Backup

    func makeBackup() -> DS21Backup {
        DS21Backup(
            product: device?.product ?? "mao_b70_ds21_encoder",
            viaProtocol: protocolVersion,
            created: Date(),
            keymap: keymap,
            macros: macros.map { MacroCodec.encode($0) },
            macroNames: macroNames,
            lighting: lighting
        )
    }

    func encodeBackup(_ backup: DS21Backup) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(backup)
    }

    func decodeBackup(_ data: Data) throws -> DS21Backup {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let b = try dec.decode(DS21Backup.self, from: data)
        guard b.format == "ds21-studio-backup", b.version == 1 else {
            throw HIDError.verifyFailed("unsupported backup file")
        }
        guard !b.keymap.isEmpty, b.keymap.allSatisfy({ $0.count == DS21Layout.cellsPerLayer }) else {
            throw HIDError.verifyFailed("invalid DS21 keymap dimensions")
        }
        return b
    }

    func restore(_ backup: DS21Backup) async {
        guard isReady else { return }
        guard await applyKeymap(backup.keymap, label: "Restoring DS21 backup") != nil else { return }
        onExplicitRestore?()
        let decoded = (0..<macroCount).map { $0 < backup.macros.count ? MacroCodec.decode(backup.macros[$0]) : [] }
        if MacroCodec.image(decoded) != storedMacroImage {
            let previousMacros = macros
            macros = decoded
            if !(await writeMacros()) {
                macros = previousMacros
            }
        }
        for i in 0..<min(macroNames.count, backup.macroNames.count) {
            setMacroName(backup.macroNames[i], slot: i)
        }
        var targetLighting = backup.lighting
        let wantsMusicSync = targetLighting.musicSync
        targetLighting.musicSync = false
        updateLighting([.brightness, .effect, .speed, .color]) { $0 = targetLighting }
        if wantsMusicSync {
            setMusicSync(true)
        }
        notify("DS21 backup restored.")
    }
}
