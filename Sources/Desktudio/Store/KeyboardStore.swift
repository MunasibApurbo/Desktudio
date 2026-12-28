import SwiftUI

/// Which desk object the studio close-up is about.
enum StudioDevice: String {
    case keyboard, mouse, numpad
}

enum StudioSection: String, CaseIterable, Identifiable {
    case test, light, macros, more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .test: return "Test"
        case .light: return "Light"
        case .macros: return "Macros"
        case .more: return "More"
        }
    }

    var symbol: String {
        switch self {
        case .test: return "hand.tap"
        case .light: return "light.max"
        case .macros: return "text.append"
        case .more: return "ellipsis"
        }
    }
}

/// Dock sections of the mouse studio.
enum MouseSection: String, CaseIterable, Identifiable {
    case test, dpi, buttons, scroll, more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .test: return "Test"
        case .dpi: return "DPI"
        case .buttons: return "Buttons"
        case .scroll: return "Scroll"
        case .more: return "More"
        }
    }

    var symbol: String {
        switch self {
        case .test: return "hand.tap"
        case .dpi: return "gauge.with.dots.needle.67percent"
        case .buttons: return "computermouse"
        case .scroll: return "arrow.up.and.down"
        case .more: return "ellipsis"
        }
    }
}

@MainActor
final class KeyboardStore: ObservableObject {
    enum Connection: Equatable {
        case searching, loading, ready, bluetooth
        case failed(String)
    }

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let isError: Bool
    }

    // Navigation: the desk overview, or the studio close-up with one section open
    @Published var inStudio = false {
        didSet {
            if inStudio != oldValue {
                handleViewContextChanged()
            }
        }
    }
    @Published var studioDevice: StudioDevice = .keyboard {
        didSet {
            if studioDevice != oldValue {
                handleViewContextChanged()
            }
        }
    }
    @Published var section: StudioSection = .test {
        didSet {
            if section != oldValue {
                handleViewContextChanged()
            }
        }
    }
    @Published var mouseSection: MouseSection = .dpi
    @Published var numpadSection: NumpadSection = .test {
        didSet {
            if numpadSection != oldValue {
                handleDS21PollingState()
            }
        }
    }

    var inKeyboardStudio: Bool { inStudio && studioDevice == .keyboard }
    var inMouseStudio: Bool { inStudio && studioDevice == .mouse }
    var inNumpadStudio: Bool { inStudio && studioDevice == .numpad }

    // Device
    @Published var connection: Connection = .searching
    @Published var device: DeviceInfo?
    @Published var bluetoothDevice: BluetoothDeviceInfo?
    @Published var protocolVersion = 0
    @Published var layerCount = 4
    @Published var macroCount = 16
    @Published var macroBufferSize = 512

    // Keymap
    @Published var keymap: [[UInt16]] = FactoryKeymap.layers
    @Published var activeLayer = 0 {
        didSet {
            let clamped = max(0, min(activeLayer, max(0, layerCount - 1)))
            if activeLayer != clamped {
                activeLayer = clamped
            }
        }
    }
    @Published var selection: Slot?

    // Macros
    @Published var macros: [[MacroStep]] = Array(repeating: [], count: 16) {
        didSet { cachedMacroImage = nil }
    }
    @Published var storedMacroImage: [UInt8] = Array(repeating: 0, count: 16)
    @Published var macroNames: [String]
    private var cachedMacroImage: [UInt8]?

    // Lighting
    @Published var lighting = LightingState() {
        didSet {
            if lighting.reactiveTypingRipple != oldValue.reactiveTypingRipple {
                defaults.set(lighting.reactiveTypingRipple, forKey: "lighting.reactiveTypingRipple")
            }
        }
    }
    /// Screen Glow: backlight follows the colours on screen.
    @Published var screenSync = false

    // Key test & telemetry
    @Published var pressed: Set<Int> = []
    @Published var flashing: Set<Int> = []
    @Published var tested: Set<Int> = []
    @Published var keyCounts: [Int: Int] = [:]
    @Published var showHeatmap = false
    @Published var currentWPM = 0
    @Published var peakWPM = 0
    @Published var knobCWCount = 0
    @Published var knobCCWCount = 0
    var internalKeyCounts: [Int: Int] = [:]
    var internalCurrentWPM = 0
    var internalPeakWPM = 0
    var telemetryDirty = false
    var telemetrySaveTask: Task<Void, Never>?
    var telemetryPublishTask: Task<Void, Never>?
    var wpmDecayTask: Task<Void, Never>?
    var lastTelemetryPublish: ContinuousClock.Instant?
    var telemetryResignObserver: NSObjectProtocol?
    var keystrokeTimestamps: [ContinuousClock.Instant] = []
    var eventPressed: Set<Int> = []
    var eventPressedByCode: [UInt16: Set<Int>] = [:]
    var firmwarePressed: [Int: Int] = [:]
    var learnedOSRawBits: Set<Int> = []
    var learnedFnRawBit: Int?
    var lastRawMatrixDown: Set<Int> = []
    var pendingOSKeyDowns: [ContinuousClock.Instant] = []
    var lastOSKeyEventAt: ContinuousClock.Instant?
    var rawMatrixTasks: [Int: Task<Void, Never>] = [:]
    var flashGeneration: [Int: Int] = [:]
    var flashEpoch: UInt64 = 0

    // Feedback
    @Published var toast: Toast?
    @Published var busy: String?

    let hid = HIDTransport()
    let bluetooth = BluetoothMonitor()
    let audioMonitor = AudioMonitor()
    let screenSampler = ScreenColorSampler()
    let keyTap = KeyEventTap()
    var via: VIA { VIA(hid: hid, version: protocolVersion) }
    let defaults: UserDefaults

    var lightingPending = Set<VIA.LightingValue>()
    var lightingNeedsSave = false
    var lightingPump: Task<Void, Never>?
    var lightingWatch: Task<Void, Never>?
    var reactiveHardwareTask: Task<Void, Never>?
    var reactiveHardwareGeneration: UInt64 = 0
    var isPulsingReactiveHardware = false
    var isRestoringLighting = false
    var restoreLightingGeneration: UInt64 = 0
    var restoreLightingTask: Task<Void, Never>?
    var musicSyncTask: Task<Void, Never>?
    var screenSyncTask: Task<Void, Never>?
    var screenSyncStartGeneration: UInt64 = 0
    var pollTask: Task<Void, Never>?
    private var reloadGeneration: UInt64 = 0
    private var activeBusyCount = 0
    private var assignGenerations: [String: UInt64] = [:]
    private var assignRollbackValues: [String: UInt16] = [:]
    private var started = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        macroNames = defaults.stringArray(forKey: "macroNames") ?? []
        while macroNames.count < 16 { macroNames.append("") }
        lighting.reactiveTypingRipple = defaults.bool(forKey: "lighting.reactiveTypingRipple")
        loadSavedTelemetry()
        telemetryResignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.flushTelemetryToDefaults()
            }
        }
    }

    var isMainWindowVisible: Bool {
        // NSApp is nil in CLI modes such as --backup, where no NSApplication exists.
        guard let app = NSApp, !app.isHidden else { return false }
        return app.windows.contains { window in
            guard window.isVisible,
                  !window.isMiniaturized,
                  window.level == .normal,
                  window.occlusionState.contains(.visible) else { return false }
            let className = NSStringFromClass(type(of: window))
            if className.contains("StatusBar") || className.contains("MenuBarExtra") {
                return false
            }
            return window.canBecomeMain || window.identifier?.rawValue == "e68-main-window"
        }
    }

    func start() {
        guard !started else { return }
        started = true
        ProfileStore.shared.keyboardStore = self
        LiveMirror.shared.store = self
        LiveMirror.shared.start()
        TextExpander.shared.start()
        hid.onConnect = { [weak self] info in
            Task { @MainActor in await self?.connected(info) }
        }
        hid.onDisconnect = { [weak self] in
            Task { @MainActor in self?.disconnected() }
        }
        bluetooth.onConnect = { [weak self] info in
            Task { @MainActor in self?.bluetoothConnected(info) }
        }
        bluetooth.onDisconnect = { [weak self] in
            Task { @MainActor in self?.bluetoothDisconnected() }
        }
        bluetooth.onBatteryUpdate = { [weak self] level in
            Task { @MainActor in
                guard let self else { return }
                self.bluetoothDevice?.batteryLevel = level
                BatteryNotifier.shared.check(
                    deviceName: self.bluetoothDevice?.product ?? "E-68 PRO",
                    level: level,
                    isMouse: false
                )
            }
        }
        hid.start()
        bluetooth.start()
        keyTap.shouldPassThroughEscape = { [weak self] in
            guard let self else { return true }
            return self.inStudio && !(self.inKeyboardStudio && self.section == .test)
        }
        keyTap.shouldSwallowNavigationKeys = { [weak self] in
            guard let self else { return false }
            return (self.inKeyboardStudio && self.section == .test)
                || (self.inNumpadStudio && self.numpadSection == .test)
        }
        keyTap.shouldSwallowTestInput = { [weak self] in
            guard let self else { return false }
            return (self.inKeyboardStudio && self.section == .test)
                || (self.inNumpadStudio && self.numpadSection == .test)
        }
        setupScreenSamplerCallbacks()
        syncKeyTap(active: isMainWindowVisible)
    }

    func syncKeyTap(active: Bool) {
        if active {
            guard !keyTap.isRunning else { return }
            keyTap.start { [weak self] code, down in
                self?.keyEvent(code: code, down: down)
            }
        } else {
            keyTap.stop()
        }
    }

    // MARK: Connection

    private struct Snapshot {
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
                let probe = VIA(hid: hid)
                let version = try probe.protocolVersion()
                let via = VIA(hid: hid, version: version)
                let layers = max(1, min(try via.layerCount(), FactoryKeymap.layers.count))
                let bufferSize = try via.macroBufferSize()
                return Snapshot(
                    protocolVersion: version,
                    layerCount: layers,
                    macroCount: max(1, min(try via.macroCount(), 16)),
                    macroBufferSize: bufferSize,
                    keymap: try via.readKeymap(layers: layers),
                    macroBuffer: try via.readMacroBuffer(size: bufferSize),
                    lighting: try via.readLighting()
                )
            }
            guard gen == reloadGeneration else { return }
            protocolVersion = snap.protocolVersion
            layerCount = snap.layerCount
            macroCount = snap.macroCount
            macroBufferSize = snap.macroBufferSize
            keymap = snap.keymap
            activeLayer = max(0, min(activeLayer, snap.layerCount - 1))
            let deviceMacros = MacroCodec.split(snap.macroBuffer, count: snap.macroCount)
            let image = MacroCodec.image(deviceMacros)
            if !macrosDirty || storedMacroImage != image {
                let draft = CommandLine.arguments.contains("--backup") ? nil : MacroDraft.restore("keyboard.draft", baseline: image, count: snap.macroCount)
                macros = draft ?? deviceMacros
            }
            storedMacroImage = image
            assignGenerations.removeAll()
            assignRollbackValues.removeAll()
            let customLighting = VIA(hid: hid, version: snap.protocolVersion).usesCustomLighting
            if !lighting.musicSync && !screenSync {
                lighting.apply(snap.lighting, usesCustomLighting: customLighting)
                lightingNeedsSave = false
            }
            connection = .ready
            if lighting.musicSync {
                audioMonitor.start()
                startHardwareMusicSync()
            }
            if screenSync {
                restartScreenSyncOnReconnect()
            }
            if isMainWindowVisible {
                setKeyTestActive(true)
                setLightingWatch(true)
            }
        } catch {
            guard gen == reloadGeneration else { return }
            connection = .failed(error.localizedDescription)
        }
    }

    private func disconnected() {
        reloadGeneration &+= 1
        device = nil
        connection = bluetoothDevice != nil ? .bluetooth : .searching
        selection = nil
        learnedOSRawBits = []
        learnedFnRawBit = nil
        lastRawMatrixDown = []
        pendingOSKeyDowns = []
        for task in rawMatrixTasks.values { task.cancel() }
        rawMatrixTasks = [:]
        firmwarePressed = [:]
        activeBusyCount = 0
        busyStack.removeAll()
        busy = nil
        assignGenerations.removeAll()
        assignRollbackValues.removeAll()
        lightingPump?.cancel()
        lightingPump = nil
        lightingPending = []
        lightingNeedsSave = false
        restoreLightingTask?.cancel()
        restoreLightingTask = nil
        restoreLightingGeneration &+= 1
        isRestoringLighting = false
        reactiveHardwareTask?.cancel()
        reactiveHardwareTask = nil
        reactiveHardwareGeneration &+= 1
        isPulsingReactiveHardware = false
        musicSyncTask?.cancel()
        musicSyncTask = nil
        screenSyncStartGeneration &+= 1
        screenSyncTask?.cancel()
        screenSyncTask = nil
        if !DS21Store.shared.screenSync {
            screenSampler.stop()
        }
        if !DS21Store.shared.lighting.musicSync {
            audioMonitor.stop()
        }
        setLightingWatch(false)
        setKeyTestActive(false)
        pressed = []
        flashing = []
        eventPressed = []
        eventPressedByCode = [:]
        flashGeneration = [:]
    }

    private func bluetoothConnected(_ info: BluetoothDeviceInfo) {
        bluetoothDevice = info
        if device == nil && connection != .loading && connection != .ready {
            connection = .bluetooth
        }
    }

    private func bluetoothDisconnected() {
        bluetoothDevice = nil
        if connection == .bluetooth {
            connection = .searching
            selection = nil
            pressed = []
            flashing = []
            eventPressed = []
            flashGeneration = [:]
        }
    }

    var isReady: Bool { connection == .ready }
    var isBluetooth: Bool { connection == .bluetooth }
    var isConnected: Bool { isReady || isBluetooth }
    var activeProductName: String? { device?.product ?? bluetoothDevice?.product }

    func enterStudio() {
        guard !inKeyboardStudio else { return }
        studioDevice = .keyboard
        inStudio = true
        handleDS21PollingState()
        if isReady && isMainWindowVisible {
            if pollTask == nil { setKeyTestActive(true) }
            if lightingWatch == nil { setLightingWatch(true) }
        }
    }

    /// Close-up of the mouse.
    func enterMouseStudio() {
        guard !inMouseStudio else { return }
        studioDevice = .mouse
        inStudio = true
        selection = nil
        handleDS21PollingState()
    }

    /// Close-up of the DS21 numpad / macropad.
    func enterNumpadStudio() {
        guard !inNumpadStudio else { return }
        studioDevice = .numpad
        inStudio = true
        selection = nil
        handleDS21PollingState()
    }

    func leaveStudio() {
        inStudio = false
        selection = nil
        handleDS21PollingState()
    }

    func handleDS21PollingState() {
        let ds21 = DS21Store.shared
        let shouldPoll = inNumpadStudio && (numpadSection == .test
            || numpadSection == .modes
            || (numpadSection == .light
                && !ds21.lighting.musicSync
                && !ds21.screenSync
                && (ds21.lighting.reactiveTypingRipple || DS21LightingCatalog.isReactive(Int(ds21.lighting.effect)))))
        ds21.setBackgroundNumPollAllowed(isMainWindowVisible || !DS21ProductivityStore.shared.standaloneHardware)
        ds21.setMatrixTestActive(shouldPoll)
        ds21.setLightingWatch(isMainWindowVisible, fast: inNumpadStudio && numpadSection == .light)
    }

    // MARK: Feedback

    func notify(_ text: String, isError: Bool = false) {
        let t = Toast(text: text, isError: isError)
        toast = t
        Task {
            try? await Task.sleep(for: .seconds(isError ? 6 : 2.5))
            if toast == t { toast = nil }
        }
    }

    // MARK: Keymap

    private var busyStack: [String] = []

    private func beginBusy(_ label: String) {
        activeBusyCount += 1
        busyStack.append(label)
        busy = label
    }

    private func endBusy(_ label: String) {
        activeBusyCount = max(0, activeBusyCount - 1)
        if let idx = busyStack.lastIndex(of: label) {
            busyStack.remove(at: idx)
        }
        busy = activeBusyCount > 0 ? busyStack.last : nil
    }

    func code(layer: Int, _ slot: Slot) -> UInt16 {
        guard layer >= 0, layer < keymap.count, slot.index >= 0, slot.index < keymap[layer].count else { return 0 }
        return keymap[layer][slot.index]
    }

    func factoryCode(layer: Int, _ slot: Slot) -> UInt16? {
        let layers = FactoryKeymap.layers(for: protocolVersion)
        guard layer >= 0, layer < layers.count, slot.index >= 0, slot.index < layers[layer].count else { return nil }
        return layers[layer][slot.index]
    }

    func isModified(layer: Int, _ slot: Slot) -> Bool {
        guard let factory = factoryCode(layer: layer, slot) else { return false }
        return factory != code(layer: layer, slot)
    }

    func modifiedCount(layer: Int) -> Int {
        Layout.all.filter { isModified(layer: layer, $0) }.count
    }

    func legend(layer: Int, _ slot: Slot) -> Legend {
        Keycodes.def(for: code(layer: layer, slot), macroNames: macroNames, protocolVersion: protocolVersion).legend
    }

    func describe(_ code: UInt16) -> KeyDef {
        Keycodes.def(for: code, macroNames: macroNames, protocolVersion: protocolVersion)
    }

    /// Writes one key immediately and rolls the UI back if the keyboard does not confirm it.
    func assign(_ code: UInt16, layer: Int, slot: Slot) {
        guard isReady, layer >= 0, layer < keymap.count, slot.index >= 0, slot.index < keymap[layer].count else { return }
        let previous = keymap[layer][slot.index]
        guard previous != code else { return }
        let cellKey = "\(layer):\(slot.index)"
        if assignRollbackValues[cellKey] == nil {
            assignRollbackValues[cellKey] = previous
        }
        let opGen = (assignGenerations[cellKey] ?? 0) &+ 1
        assignGenerations[cellKey] = opGen
        let reloadGen = reloadGeneration
        keymap[layer][slot.index] = code
        let via = self.via
        Task {
            do {
                try await hid.run { try via.setKey(layer: layer, index: slot.index, code: code) }
                guard reloadGen == self.reloadGeneration else { return }
                if self.assignGenerations[cellKey] == opGen {
                    self.assignRollbackValues.removeValue(forKey: cellKey)
                }
            } catch {
                guard reloadGen == self.reloadGeneration else { return }
                if self.assignGenerations[cellKey] == opGen {
                    let rollback = self.assignRollbackValues.removeValue(forKey: cellKey) ?? previous
                    if layer >= 0, layer < self.keymap.count, slot.index < self.keymap[layer].count {
                        self.keymap[layer][slot.index] = rollback
                    }
                }
                self.notify("Could not change that key. \(error.localizedDescription)", isError: true)
            }
        }
    }

    /// Brings the keyboard's remappable positions in line with `target`, writing only what differs.
    @discardableResult
    func applyKeymap(_ target: [[UInt16]], layers: [Int]? = nil, label: String) async -> Int? {
        guard isReady else { return nil }
        var changes = [(layer: Int, index: Int, code: UInt16)]()
        for layer in layers ?? Array(0..<min(layerCount, target.count))
        where layer >= 0 && layer < target.count && layer < keymap.count {
            for slot in Layout.all
            where slot.index < target[layer].count && slot.index < keymap[layer].count
                && target[layer][slot.index] != keymap[layer][slot.index] {
                changes.append((layer, slot.index, target[layer][slot.index]))
            }
        }
        guard !changes.isEmpty else { return 0 }
        let reloadGen = reloadGeneration
        beginBusy(label)
        defer { endBusy(label) }
        let via = self.via
        let layerCount = self.layerCount
        do {
            let fresh = try await hid.run { () -> [[UInt16]] in
                for change in changes {
                    try via.setKey(layer: change.layer, index: change.index, code: change.code)
                }
                return try via.readKeymap(layers: layerCount)
            }
            guard reloadGen == reloadGeneration, isReady else { return nil }
            keymap = fresh
            assignGenerations.removeAll()
            assignRollbackValues.removeAll()
            return changes.count
        } catch {
            notify("Stopped part-way. \(error.localizedDescription)", isError: true)
            if reloadGen == reloadGeneration, isReady,
               let fresh = try? await hid.run({ try via.readKeymap(layers: layerCount) }),
               reloadGen == reloadGeneration, isReady {
                keymap = fresh
                assignGenerations.removeAll()
                assignRollbackValues.removeAll()
            }
            return nil
        }
    }

    func restoreFactoryKeymap(layers: [Int]? = nil) async {
        let factory = FactoryKeymap.layers(for: protocolVersion)
        if let n = await applyKeymap(factory, layers: layers, label: "Restoring factory keymap") {
            notify(n == 0 ? "Already matches the factory keymap." : "Restored \(n) key\(n == 1 ? "" : "s") to factory settings.")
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
        defaults.set(macroNames, forKey: "macroNames")
    }

    @discardableResult
    func writeMacros() async -> Bool {
        guard isReady, macrosFit else { return false }
        let image = macroImage
        let size = macroBufferSize
        let reloadGen = reloadGeneration
        let via = self.via
        beginBusy("Writing macros")
        defer { endBusy("Writing macros") }
        do {
            try await hid.run { try via.writeMacroBuffer(image, bufferSize: size) }
            guard reloadGen == reloadGeneration, isReady else { return false }
            storedMacroImage = image
            defaults.removeObject(forKey: "keyboard.draft")
            notify("Macros saved to the keyboard.")
            return true
        } catch {
            notify("Macros were not saved. \(error.localizedDescription)", isError: true)
            return false
        }
    }

    func revertMacros() {
        defaults.removeObject(forKey: "keyboard.draft")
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

    /// Keys on any layer that trigger the given macro slot.
    func keysUsingMacro(_ slot: Int) -> [(layer: Int, slot: Slot)] {
        var hits = [(Int, Slot)]()
        for layer in 0..<min(layerCount, keymap.count) {
            for s in Layout.all where s.index < keymap[layer].count && Keycodes.macroSlot(of: keymap[layer][s.index]) == slot {
                hits.append((layer, s))
            }
        }
        return hits
    }
}
