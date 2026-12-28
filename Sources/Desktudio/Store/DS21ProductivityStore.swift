import AppKit
import Foundation
import Combine
import OSLog

/// Installs a verified device map per mode. Per-app actions switch in memory.
@MainActor
final class DS21ProductivityStore: ObservableObject {
    static let shared = DS21ProductivityStore()
    private static let log = Logger(subsystem: "local.desktudio", category: "ds21.store")

    private static let profilesKey = "ds21.productivity.profiles"
    private static let schemaVersionKey = "ds21.productivity.schemaVersion"
    private static let currentSchemaVersion = 17
    private static let knobPairingKey = "ds21.productivity.knobPairing"
    private static let invertedKnobsKey = "ds21.productivity.invertedKnobs"
    private static let numpadKnobsKey = "ds21.numpad.knobs"
    private static let numpadKnobsVersionKey = "ds21.numpad.knobsVersion"
    private static let currentNumpadKnobsVersion = 3
    private static let standaloneHardwareKey = "ds21.standaloneHardware"
    private static let hardwareProfileIDKey = "ds21.hardwareProfileID"
    private static let encoderMacrosKey = "ds21.encoderMacrosEnabled"
    private static let standaloneMacroSlotsKey = "ds21.standaloneMacroSlots"
    private static let standaloneSyncDirtyKey = "ds21.standaloneSyncDirty"

    /// When true (default), real QMK keycodes and optional VIA macros are stored on DS21 Layer 0 & Layer 5
    /// so the numpad works completely standalone with Desktudio quit (zero background process).
    @Published var standaloneHardware: Bool {
        didSet {
            defaults.set(standaloneHardware, forKey: Self.standaloneHardwareKey)
            guard oldValue != standaloneHardware, started else { return }
            applyModeArchitectureChange()
        }
    }
    /// Which Productivity profile is stored directly in DS21 Layer 5 when `standaloneHardware` is enabled.
    @Published var hardwareProfileID: UUID? {
        didSet {
            defaults.set(hardwareProfileID?.uuidString, forKey: Self.hardwareProfileIDKey)
        }
    }
    /// When true, modified encoder turns (Undo/Redo, Zoom, Back/Forward, Tabs) are compiled into VIA macros.
    @Published var encoderMacrosEnabled: Bool {
        didSet {
            defaults.set(encoderMacrosEnabled, forKey: Self.encoderMacrosKey)
            if oldValue != encoderMacrosEnabled, started, standaloneHardware {
                scheduleStandaloneSync()
            }
        }
    }
    private var ownedStandaloneMacroSlots: Set<Int> {
        didSet { defaults.set(Array(ownedStandaloneMacroSlots).sorted(), forKey: Self.standaloneMacroSlotsKey) }
    }
    private var standaloneSyncTask: Task<Void, Never>?
    private var standaloneRetryTask: Task<Void, Never>?
    private var pendingStandaloneRetry = false
    private var standaloneSyncDirty = false {
        didSet { defaults.set(standaloneSyncDirty, forKey: Self.standaloneSyncDirtyKey) }
    }

    @Published var profiles: [DS21AppProfile] {
        didSet {
            saveProfiles()
            if started && standaloneHardware && oldValue != profiles {
                if let hwID = hardwareProfileID, !profiles.contains(where: { $0.id == hwID }) {
                    hardwareProfileID = profiles.first?.id
                }
                scheduleStandaloneSync()
            }
        }
    }
    @Published var numpadKnobs: [DS21KnobActions] {
        didSet {
            saveNumpadKnobs()
            if oldValue != numpadKnobs {
                if standaloneHardware {
                    if started { scheduleStandaloneSync() }
                } else {
                    syncNumpadKnobsToHardware()
                }
            }
        }
    }
    /// Last known active hardware layer mode (`.numpad` = Layer 0, `.productivity` = Layer 5).
    @Published private(set) var activeSetup: DS21SetupMode = .numpad {
        didSet {
            if !suppressModePersist {
                defaults.set(activeSetup.rawValue, forKey: "ds21.mode")
            }
            updateLayer0Watch()
        }
    }
    /// Mode currently displayed/edited in the Modes panel. Follows `activeSetup` on hardware switches;
    /// on stock VIA v12 firmware (no remote layer command), switching the panel tab edits without overwriting `TG(5)`.
    @Published var editingMode: DS21SetupMode = .numpad
    /// Profile selected for editing inside the Modes panel.
    @Published var editingProfileID: UUID? {
        didSet { defaults.set(editingProfileID?.uuidString, forKey: "ds21.editingProfile") }
    }
    /// Last non-Desktudio macOS app that had focus (drives automatic per-app Productivity switching).
    @Published private(set) var frontmostBundleID: String?
    @Published private(set) var frontmostAppName: String?
    /// How PCB rows 6 & 7 map to Knobs 1–4 (changeable without reflashing the DS21).
    @Published var knobPairing: DS21KnobPairing {
        didSet {
            defaults.set(knobPairing.rawValue, forKey: Self.knobPairingKey)
            if oldValue != knobPairing {
                if standaloneHardware {
                    if started { scheduleStandaloneSync() }
                } else {
                    syncNumpadKnobsToHardware()
                }
            }
        }
    }
    @Published var invertedKnobs: Set<Int> {
        didSet {
            defaults.set(Array(invertedKnobs).sorted(), forKey: Self.invertedKnobsKey)
            if oldValue != invertedKnobs {
                if standaloneHardware {
                    if started { scheduleStandaloneSync() }
                } else {
                    syncNumpadKnobsToHardware()
                }
            }
        }
    }
    /// Most recently triggered Layer 5 matrix cell, for brief row highlight feedback.
    @Published private(set) var lastTriggered: (matrixIndex: Int, serial: Int)?
    @Published private(set) var trusted = false
    @Published private(set) var inputMonitoringTrusted = false
    @Published private(set) var tapRunning = false

    let tap = DS21ProductivityTap()
    private let defaults = UserDefaults.standard
    private var appObserver: NSObjectProtocol?
    private var started = false
    private var suppressModePersist = false
    private var pendingNumpadKnobSync = false
    private var syncingNumpadKnobs = false
    private var triggerClearTask: Task<Void, Never>?
    private var triggerSerial = 0

    private init() {
        if let data = defaults.data(forKey: Self.profilesKey),
           var decoded = try? JSONDecoder().decode([DS21AppProfile].self, from: data),
           !decoded.isEmpty {
            let storedVersion = defaults.integer(forKey: Self.schemaVersionKey)
            if storedVersion < Self.currentSchemaVersion {
                if storedVersion < 3 {
                    let scrubTargets: Set<String> = ["Browsing", "Video & Design", "Media"]
                    for i in decoded.indices where scrubTargets.contains(decoded[i].name) && !decoded[i].knobs.isEmpty {
                        if decoded[i].knobs[0].ccw == .seekBack5 && decoded[i].knobs[0].cw == .seekForward5 {
                            decoded[i].knobs[0].ccw = .scrubBack
                            decoded[i].knobs[0].cw = .scrubForward
                        }
                    }
                    if let bIdx = decoded.firstIndex(where: { $0.name == "Browsing" }),
                       let defaultBrowsing = DS21AppProfile.defaults.first(where: { $0.id == DS21AppProfile.browsersID }) {
                        for id in defaultBrowsing.bundleIdentifiers {
                            let exists = decoded[bIdx].bundleIdentifiers.contains {
                                $0.caseInsensitiveCompare(id) == .orderedSame
                            }
                            if !exists { decoded[bIdx].bundleIdentifiers.append(id) }
                        }
                    }
                }
                if storedVersion < 4 {
                    decoded = Self.migrateToDedicatedApps(decoded)
                }
                if storedVersion < 6 {
                    let swapTargets: Set<String> = ["Spotify", "Dia", "Browsing", "Media"]
                    for idx in decoded.indices where swapTargets.contains(decoded[idx].name) && decoded[idx].knobs.count == 4 {
                        if decoded[idx].knobs[0].ccw == .scrubBack && decoded[idx].knobs[3].ccw == .volumeDown {
                            let oldScrub = decoded[idx].knobs[0]
                            let oldVol = decoded[idx].knobs[3]
                            decoded[idx].knobs[0] = oldVol
                            decoded[idx].knobs[3] = oldScrub
                        }
                    }
                }
                if storedVersion < 7 {
                    let plusIdx = DS21Layout.index(row: 3, col: 3)
                    let minusIdx = DS21Layout.index(row: 1, col: 3)
                    let n8Idx = DS21Layout.index(row: 2, col: 1)
                    let browserTargets: Set<String> = ["Dia", "Browsing"]
                    for idx in decoded.indices where browserTargets.contains(decoded[idx].name) {
                        if decoded[idx].keys[plusIdx] == .reopenTab {
                            decoded[idx].keys[plusIdx] = .newTab
                            if decoded[idx].keys[n8Idx] == .newTab {
                                decoded[idx].keys[n8Idx] = .reopenTab
                            }
                        }
                        decoded[idx].keys[minusIdx] = .closeTab
                        if !decoded[idx].knobs.isEmpty,
                           decoded[idx].knobs[0].ccw == .volumeDown || decoded[idx].knobs[0].ccw == .scrubBack {
                            decoded[idx].knobs[0] = DS21KnobActions(ccw: .zoomOut, cw: .zoomIn, press: .zoomReset)
                        }
                    }
                }
                if storedVersion < 9 {
                    for index in decoded.indices {
                        decoded[index].keys.merge(DS21AppProfile.sharedShortcuts) { _, shortcut in shortcut }
                    }
                }
                if storedVersion < 10 {
                    for index in decoded.indices where !decoded[index].knobs.isEmpty {
                        decoded[index].knobs[0] = .nowPlaying
                    }
                }
                if storedVersion < 11 {
                    decoded = DS21AppProfile.unifyAI(decoded)
                }
                if storedVersion < 12 {
                    decoded = DS21AppProfile.unifyBrowsers(decoded)
                }
                if storedVersion < 13 {
                    decoded = DS21AppProfile.migrateToMusicAndPrune(decoded)
                }
                if storedVersion < 17 {
                    decoded = DS21AppProfile.reorganizePreservingBrowsers(decoded)
                }
                if let migrated = try? JSONEncoder().encode(decoded) {
                    defaults.set(migrated, forKey: Self.profilesKey)
                    defaults.set(Self.currentSchemaVersion, forKey: Self.schemaVersionKey)
                }
            }
            profiles = decoded.isEmpty ? DS21AppProfile.defaults : decoded
        } else {
            defaults.set(Self.currentSchemaVersion, forKey: Self.schemaVersionKey)
            profiles = DS21AppProfile.defaults
        }
        if let raw = defaults.string(forKey: Self.knobPairingKey),
           let pairing = DS21KnobPairing(rawValue: raw) {
            knobPairing = pairing
        } else {
            knobPairing = .byRow
        }
        invertedKnobs = Set(defaults.array(forKey: Self.invertedKnobsKey) as? [Int] ?? [])
        if let data = defaults.data(forKey: Self.numpadKnobsKey),
           var decodedKnobs = try? JSONDecoder().decode([DS21KnobActions].self, from: data),
           decodedKnobs.count == 4 {
            let storedKnobVersion = defaults.integer(forKey: Self.numpadKnobsVersionKey)
            if storedKnobVersion < Self.currentNumpadKnobsVersion {
                // Upgrade Numpad Knobs 2–3 to Undo/Redo+Calc and Back/Forward+Spotlight while keeping Knob 1 & 4.
                let recommended = DS21KnobActions.numpadDefaults
                let v2K2 = DS21KnobActions(ccw: .scrollUp, cw: .scrollDown, press: .calculator)
                let v2K3 = DS21KnobActions(ccw: .previousSpace, cw: .nextSpace, press: .missionControl)
                if decodedKnobs[1] == DS21KnobActions.numpadHardwareDefaults[1] || decodedKnobs[1] == v2K2 {
                    decodedKnobs[1] = recommended[1]
                }
                if decodedKnobs[2] == DS21KnobActions.numpadHardwareDefaults[2] || decodedKnobs[2] == v2K3 {
                    decodedKnobs[2] = recommended[2]
                }
                if let encoded = try? JSONEncoder().encode(decodedKnobs) {
                    defaults.set(encoded, forKey: Self.numpadKnobsKey)
                }
                defaults.set(Self.currentNumpadKnobsVersion, forKey: Self.numpadKnobsVersionKey)
            }
            numpadKnobs = decodedKnobs
        } else {
            defaults.set(Self.currentNumpadKnobsVersion, forKey: Self.numpadKnobsVersionKey)
            numpadKnobs = DS21KnobActions.numpadDefaults
        }
        standaloneHardware = defaults.object(forKey: Self.standaloneHardwareKey) as? Bool ?? true
        encoderMacrosEnabled = defaults.object(forKey: Self.encoderMacrosKey) as? Bool ?? false
        ownedStandaloneMacroSlots = Set(defaults.array(forKey: Self.standaloneMacroSlotsKey) as? [Int] ?? [])
        standaloneSyncDirty = defaults.bool(forKey: Self.standaloneSyncDirtyKey)
        let initialActive = DS21SetupMode(rawValue: defaults.string(forKey: "ds21.mode") ?? "") ?? .numpad
        activeSetup = initialActive
        editingMode = initialActive
        let savedID = defaults.string(forKey: "ds21.editingProfile").flatMap(UUID.init(uuidString:))
        let selection = savedID.map { id in
            if DS21AppProfile.aiProfileIDs.contains(id) { return DS21AppProfile.aiID }
            if id == DS21AppProfile.oldBrowsingID || id == DS21AppProfile.oldVideoID { return DS21AppProfile.browsersID }
            return id
        }
        let initialEditID = profiles.first { $0.id == selection }?.id
            ?? profiles.first(where: { $0.id == DS21AppProfile.browsersID })?.id
            ?? profiles.first?.id
        editingProfileID = initialEditID
        let savedHW = defaults.string(forKey: Self.hardwareProfileIDKey).flatMap(UUID.init(uuidString:))
        hardwareProfileID = profiles.first { $0.id == savedHW }?.id
            ?? initialEditID
            ?? profiles.first?.id
    }

    /// Adds dedicated Music, AI, and Browsers profiles without discarding custom edits.
    nonisolated static func migrateToDedicatedApps(_ existing: [DS21AppProfile]) -> [DS21AppProfile] {
        var out = existing
        let dedicatedNames = ["Music", "AI", "Browsers"]
        let dedicatedDefaults = dedicatedNames.compactMap { name in
            DS21AppProfile.defaults.first { $0.name == name }
        }
        var toInsert: [DS21AppProfile] = []
        for def in dedicatedDefaults {
            let alreadyExists = out.contains {
                $0.id == def.id || $0.name.caseInsensitiveCompare(def.name) == .orderedSame
            }
            if !alreadyExists {
                toInsert.append(def)
                // Remove shadowed bundle IDs from broader legacy profiles so the new dedicated profile wins.
                for idx in out.indices where !out[idx].isFallback {
                    out[idx].bundleIdentifiers.removeAll { existingID in
                        def.bundleIdentifiers.contains { $0.caseInsensitiveCompare(existingID) == .orderedSame }
                    }
                }
            }
        }
        if !toInsert.isEmpty {
            let insertAt = out.firstIndex(where: \.isFallback).map { $0 + 1 } ?? 0
            out.insert(contentsOf: toInsert, at: insertAt)
        }
        return out
    }

    var fallbackProfile: DS21AppProfile {
        profiles.first(where: \.isFallback) ?? DS21AppProfile.unmatchedFallback
    }

    /// Profile explicitly linked to the currently focused macOS app, or `nil` if none matches.
    var matchedAppProfile: DS21AppProfile? {
        profiles.first(where: { $0.matches(bundleIdentifier: frontmostBundleID) })
    }

    /// Profile executed for the currently focused macOS app (uses `unmatchedFallback` when no profile matches).
    var activeAppProfile: DS21AppProfile {
        matchedAppProfile ?? fallbackProfile
    }

    var editingProfile: DS21AppProfile {
        profiles.first(where: { $0.id == editingProfileID }) ?? activeAppProfile
    }

    /// Layer 0 knob cells that actually differ from physical hardware factory defaults (or are flipped).
    /// Unmodified knobs stay on native hardware QMK codes with zero software latency.
    var customNumpadKnobCells: Set<Int> {
        let hardware = DS21KnobActions.numpadHardwareDefaults
        var cells = Set<Int>()
        for k in 0..<min(numpadKnobs.count, hardware.count) {
            let cur = numpadKnobs[k]
            let def = hardware[k]
            if cur.press != def.press {
                cells.insert(DS21Layout.index(row: 0, col: k))
            }
            if invertedKnobs.contains(k) || cur.ccw != def.ccw || cur.cw != def.cw {
                cells.insert(knobPairing.matrixIndex(knob: k, clockwise: false))
                cells.insert(knobPairing.matrixIndex(knob: k, clockwise: true))
            }
        }
        return cells
    }

    var hardwareProfile: DS21AppProfile {
        profiles.first(where: { $0.id == hardwareProfileID }) ?? editingProfile
    }

    private var savedOriginalKeymapCache: (loaded: Bool, keymap: [[UInt16]]?) = (false, nil)
    private struct StandaloneCacheKey: Equatable {
        let primaryID: UUID
        let numpadKnobs: [DS21KnobActions]
        let profiles: [DS21AppProfile]
        let knobPairing: DS21KnobPairing
        let invertedKnobs: Set<Int>
        let ownedMacroSlots: Set<Int>
        let encoderMacrosEnabled: Bool
        let macroCount: Int
        let macroBufferSize: Int
        let baseKeymap: [[UInt16]]
        let storedMacroImage: [UInt8]
        let macroNames: [String]
    }
    private var standaloneCache: (key: StandaloneCacheKey, compiled: DS21HardwareCompiler.Compiled)?

    /// Compiles Layer 0 (`Numpad` + `Num = TO(5)`) and up to 5 Productivity profiles
    /// across free DS21 hardware layers (`5, 6, 7, 4, 1`), with `0` cycling between profiles.
    /// Results are memoized so SwiftUI renders never re-run disk reads or macro encoding.
    func compileStandalone(for profileOverride: DS21AppProfile? = nil) -> DS21HardwareCompiler.Compiled {
        let pad = DS21Store.shared
        let baseKeymap = original?.keymap ?? loadSavedOriginalKeymap() ?? DS21Layout.factoryLayers
        let primaryID = profileOverride?.id ?? hardwareProfileID ?? editingProfile.id
        let key = StandaloneCacheKey(
            primaryID: primaryID,
            numpadKnobs: numpadKnobs,
            profiles: profiles,
            knobPairing: knobPairing,
            invertedKnobs: invertedKnobs,
            ownedMacroSlots: ownedStandaloneMacroSlots,
            encoderMacrosEnabled: encoderMacrosEnabled,
            macroCount: pad.macroCount,
            macroBufferSize: pad.macroBufferSize,
            baseKeymap: baseKeymap,
            storedMacroImage: pad.storedMacroImage,
            macroNames: pad.macroNames
        )
        if let standaloneCache, standaloneCache.key == key {
            return standaloneCache.compiled
        }
        let compiled = DS21HardwareCompiler.compile(
            originalKeymap: baseKeymap,
            numpadKnobs: numpadKnobs,
            profiles: profiles,
            primaryProfileID: primaryID,
            knobPairing: knobPairing,
            invertedKnobs: invertedKnobs,
            existingMacros: pad.macrosDirty ? MacroCodec.split(pad.storedMacroImage, count: pad.macroCount) : pad.macros,
            existingMacroNames: pad.macroNames,
            ownedMacroSlots: ownedStandaloneMacroSlots,
            macroCount: pad.macroCount,
            macroBufferSize: pad.macroBufferSize,
            useEncoderMacros: encoderMacrosEnabled
        )
        standaloneCache = (key, compiled)
        return compiled
    }

    /// Hardware layer (`5, 6, 7, 4, 1`) assigned to a profile in standalone mode, if compiled.
    func standaloneLayer(for profileID: UUID) -> Int? {
        guard standaloneHardware else { return nil }
        return compileStandalone(for: hardwareProfile).profileLayers[profileID]
    }

    private func loadSavedOriginalKeymap() -> [[UInt16]]? {
        if savedOriginalKeymapCache.loaded {
            return savedOriginalKeymapCache.keymap
        }
        let loaded: [[UInt16]]?
        if let data = try? Data(contentsOf: backupURL),
           let saved = try? DS21Store.shared.decodeBackup(data) {
            loaded = saved.keymap
        } else {
            loaded = nil
        }
        savedOriginalKeymapCache = (true, loaded)
        return loaded
    }

    var isInstalledOnHardware: Bool {
        let pad = DS21Store.shared
        guard pad.isReady else { return false }
        if standaloneHardware {
            let compiled = compileStandalone(for: hardwareProfile)
            return DS21HardwareCompiler.matches(compiled: compiled, keymap: pad.keymap, macroImage: pad.storedMacroImage)
        }
        guard let modes else { return false }
        return modes.isNative(pad.keymap)
    }

    var numpadKnobsCustomized: Bool {
        numpadKnobs != DS21KnobActions.numpadDefaults
    }

    var awaitingNum: Bool {
        guard let modes else { return false }
        let live = DS21Store.shared.keymap
        guard live.count > 0, live[0].count > DS21TwoSetup.numKeyIndex else { return false }
        let num = live[0][DS21TwoSetup.numKeyIndex]
        return !modes.isNative(live) && (num == DS21ModeMap.enter || num == DS21ModeMap.leave)
    }

    var needsNumToMatchPanel: Bool {
        DS21Store.shared.isReady
            && isInstalledOnHardware
            && !DS21Store.shared.supportsLayerControl
            && editingMode != activeSetup
    }

    @Published private(set) var requestedMode: DS21SetupMode?
    private var knownLayer: DS21SetupMode?

    private func setHardwareMode(_ mode: DS21SetupMode, persist: Bool = true, syncPanel: Bool = true) {
        let prevSuppress = suppressModePersist
        suppressModePersist = !persist
        if activeSetup != mode { activeSetup = mode }
        suppressModePersist = prevSuppress
        knownLayer = mode
        if syncPanel && editingMode != mode { editingMode = mode }
        updateLayer0Watch()
    }

    private func updateLayer0Watch() {
        let hasNative = modes?.isNative(DS21Store.shared.keymap) == true
            || DS21TwoSetup.isInstalled(in: DS21Store.shared.keymap)
        tap.watchLayer0Keys(DS21Store.shared.isReady && hasNative && activeSetup == .productivity)
    }

    func selectFromPanel(_ mode: DS21SetupMode) {
        let pad = DS21Store.shared
        editingMode = mode
        if pad.isReady && pad.supportsLayerControl {
            select(mode, panel: true)
        } else if !standaloneHardware && pad.isReady && !isInstalledOnHardware {
            installNativeMap(targetMode: mode)
        }
    }

    func profile(forBundleID bundleID: String?) -> DS21AppProfile {
        if let match = profiles.first(where: { $0.matches(bundleIdentifier: bundleID) }) {
            return match
        }
        return fallbackProfile
    }

    func start() {
        guard !started else { return }
        started = true
        linkInstalledBrowsers()

        if let front = NSWorkspace.shared.frontmostApplication,
           let id = front.bundleIdentifier,
           id != Bundle.main.bundleIdentifier {
            frontmostBundleID = id
            frontmostAppName = front.localizedName ?? id
        }

        appObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier
            let name = app?.localizedName
            Task { @MainActor [weak self] in
                self?.handleActivatedApp(bundleID: id, name: name)
            }
        }

        tap.onTrigger = { [weak self] trigger, isRepeat in
            self?.handleTrigger(trigger, isRepeat: isRepeat)
        }
        tap.onLayer0Key = { [weak self] in
            self?.handleLayer0Key()
        }
        tap.$trusted.assign(to: &$trusted)
        tap.$inputMonitoringTrusted.assign(to: &$inputMonitoringTrusted)
        observation = tap.$running.removeDuplicates().sink { [weak self] running in
            guard let self else { return }
            self.tapRunning = running
            if running {
                Task { @MainActor in
                    guard self.started else { return }
                    if self.waitingForAccess {
                        self.select(self.activeSetup)
                    } else if self.modes != nil {
                        self.syncNumpadKnobsToHardware()
                    }
                    self.updateLayer0Watch()
                }
            }
        }
        if !standaloneHardware {
            _ = DS21Scrubber.shared
            tap.start()
            DS21NowPlaying.shared.prewarm()
        }

        DS21Store.shared.onNumPressed = { [weak self] in
            guard let self, !self.switching else { return }
            if self.standaloneHardware {
                let now = ProcessInfo.processInfo.systemUptime
                guard now - self.lastNumPress > 0.18 else { return }
                self.lastNumPress = now
                let next: DS21SetupMode = self.activeSetup == .numpad ? .productivity : .numpad
                self.setHardwareMode(next, persist: true, syncPanel: true)
            } else if self.modes != nil {
                self.physicalNumPressed()
            } else if DS21TwoSetup.isInstalled(in: DS21Store.shared.keymap) {
                let next: DS21SetupMode = self.activeSetup == .numpad ? .productivity : .numpad
                self.setHardwareMode(next, persist: true, syncPanel: true)
            }
        }
        DS21Store.shared.onMapLoaded = { [weak self] in self?.loadedMap() }
        DS21Store.shared.onExplicitRestore = { [weak self] in
            self?.standaloneSyncDirty = false
            self?.pendingStandaloneRetry = false
            self?.standaloneSyncTask?.cancel()
            self?.standaloneRetryTask?.cancel()
            self?.modes = nil
            self?.original = nil
        }
        DS21Store.shared.onDisconnect = { [weak self] in
            guard let self else { return }
            self.tap.listen(modeKey: false, actions: false)
            self.tap.watchLayer0Keys(false)
            self.knownLayer = nil
            self.modes = nil
            self.original = nil
            // QMK always boots on Layer 0 (Numpad) after power loss / replug.
            self.setHardwareMode(.numpad, persist: false, syncPanel: true)
        }
        if DS21Store.shared.isReady {
            loadedMap()
            DS21Store.shared.refreshMatrixPolling()
        }
    }

    /// Stops taps and workers. Pass `preserveHardware: true` when handing off directly
    /// between the GUI app and the headless `--daemon` helper so EEPROM is not rewritten twice.
    func stop(preserveHardware: Bool = false) {
        guard started else { return }
        started = false
        standaloneSyncTask?.cancel()
        standaloneSyncTask = nil
        standaloneRetryTask?.cancel()
        standaloneRetryTask = nil
        pendingStandaloneRetry = false
        if standaloneHardware {
            // Keep real QMK keycodes and optional VIA macros permanently saved in DS21 EEPROM on quit.
            let pad = DS21Store.shared
            if pad.isReady, pad.protocolVersion == 12, !switching, pad.busy == nil,
               standaloneSyncDirty {
                let compiled = compileStandalone()
                let matches = DS21HardwareCompiler.matches(
                    compiled: compiled, keymap: pad.keymap, macroImage: pad.storedMacroImage
                )
                if matches {
                    standaloneSyncDirty = false
                } else if Self.shouldFlushStandalone(pending: standaloneSyncDirty, matches: matches,
                                                     backedUp: verifiedStandaloneBackup() != nil) {
                    let saved = DS21Store.shared.applyStandaloneSynchronously(
                        keymap: compiled.keymap,
                        macros: compiled.macros,
                        macroNames: compiled.macroNames,
                        timeout: 6.0
                    )
                    if saved {
                        ownedStandaloneMacroSlots = compiled.ownedMacroSlots
                        standaloneSyncDirty = false
                    } else {
                        standaloneSyncDirty = true
                        Self.log.error("Could not flush DS21 standalone keymap/macros on quit")
                    }
                }
            }
        } else if !preserveHardware, let modes, let original, DS21Store.shared.isReady,
                  DS21Store.shared.keymap != modes.native || switching {
            // In background per-app mode, keep `modes.native` (`Num = TG(5)`, Layer 0 digits + factory knobs, Layer 5 triggers).
            let pad = DS21Store.shared
            let via = pad.via
            let target = modes.native
            let restored = pad.hid.runSynchronously({
                let live = try via.readKeymap(layers: DS21Layout.layerCount)
                guard modes.recognizes(live, original: original.keymap) else { return }
                for layer in [0, DS21TwoSetup.productivityLayer] {
                    for i in live[layer].indices where live[layer][i] != target[layer][i] {
                        try via.setKey(layer: layer, index: i, code: target[layer][i])
                    }
                }
            }, timeout: 3)
            if !restored { Self.log.error("Could not restore DS21 native TG(5) map on quit") }
        }
        tap.stop()
        DS21WheelEngine.shared.reset()
        DS21NowPlaying.shared.shutdown()
        if let appObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appObserver)
            self.appObserver = nil
        }
        observation?.cancel()
        observation = nil
        DS21Store.shared.onNumPressed = nil
        DS21Store.shared.onMapLoaded = nil
        DS21Store.shared.onExplicitRestore = nil
        DS21Store.shared.onDisconnect = nil
    }

    func requestAccess() { tap.requestAccess() }
    func requestInputMonitoring() { tap.requestInputMonitoring() }

    private func handleActivatedApp(bundleID: String?, name: String?) {
        guard let bundleID, !bundleID.isEmpty else { return }
        if let ownID = Bundle.main.bundleIdentifier,
           bundleID.caseInsensitiveCompare(ownID) == .orderedSame {
            return
        }
        frontmostBundleID = bundleID
        frontmostAppName = name ?? bundleID
    }

    /// Launch Services also knows about browsers outside the built-in list.
    /// Ask for handlers only, without making a network request.
    private func linkInstalledBrowsers() {
        guard let index = profiles.firstIndex(where: { $0.id == DS21AppProfile.browsersID }) else { return }
        var seen = Set(profiles.flatMap(\.bundleIdentifiers).map { $0.lowercased() })
        let added = ["https", "http"].flatMap { scheme in
            NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "\(scheme)://example.org/")!)
        }.compactMap { Bundle(url: $0)?.bundleIdentifier }.filter { seen.insert($0.lowercased()).inserted }
        if !added.isEmpty { profiles[index].bundleIdentifiers.append(contentsOf: added) }
    }

    private var lastNumPress = -Double.infinity

    // The same switch can reach us through both the VIA matrix and the Mac event tap.
    private func physicalNumPressed() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastNumPress > 0.18 else { return }
        lastNumPress = now
        if let modes, modes.isNative(DS21Store.shared.keymap) {
            let next: DS21SetupMode = activeSetup == .productivity ? .numpad : .productivity
            Self.log.notice("DS21 Num toggled -> \(next.rawValue) (native TG(5))")
            setHardwareMode(next, persist: true, syncPanel: true)
            return
        }
        let next: DS21SetupMode = awaitingNum ? activeSetup : (activeSetup == .productivity ? .numpad : .productivity)
        Self.log.notice("DS21 Num upgraded legacy map -> \(next.rawValue)")
        knownLayer = next
        installNativeMap(targetMode: next, remoteSwitch: false)
    }

    private func handleLayer0Key() {
        guard !switching, DS21Store.shared.isReady, activeSetup != .numpad else { return }
        let hasNative = modes?.isNative(DS21Store.shared.keymap) == true
            || DS21TwoSetup.isInstalled(in: DS21Store.shared.keymap)
        guard hasNative else { return }
        Self.log.notice("DS21 Layer 0 keypad event synced activeSetup -> numpad")
        setHardwareMode(.numpad, persist: true, syncPanel: true)
    }

    func toggleMode() {
        let next: DS21SetupMode = (DS21Store.shared.supportsLayerControl ? activeSetup : editingMode) == .productivity ? .numpad : .productivity
        selectFromPanel(next)
    }

    /// Re-aligns tracked mode if the DS21 hardware layer was toggled while the app wasn't running
    /// and no key has been pressed yet.
    func flipTrackedHardwareMode() {
        let next: DS21SetupMode = activeSetup == .productivity ? .numpad : .productivity
        setHardwareMode(next, persist: true, syncPanel: true)
    }

    private func recordTrigger(_ matrixIndex: Int) {
        triggerSerial &+= 1
        let serial = triggerSerial
        lastTriggered = (matrixIndex, serial)
        triggerClearTask?.cancel()
        triggerClearTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self, self.lastTriggered?.serial == serial else { return }
            self.lastTriggered = nil
        }
    }

    func handleTrigger(_ trigger: DS21Trigger, isRepeat: Bool) {
        guard !switching, DS21Store.shared.isReady else { return }
        if trigger == DS21ModeMap.toggle {
            if !isRepeat { physicalNumPressed() }
            return
        }
        let live = DS21Store.shared.keymap
        let isLayer0CustomKnob = DS21ModeMap.knobMatrixIndices.contains(trigger.matrixIndex)
            && live.count > 0 && trigger.matrixIndex < live[0].count
            && live[0][trigger.matrixIndex] == trigger.qmkCode
            && customNumpadKnobCells.contains(trigger.matrixIndex)
        if activeSetup == .numpad && isLayer0CustomKnob,
           let action = resolveNumpadKnobAction(forMatrixIndex: trigger.matrixIndex) {
            if isRepeat && !action.allowsRepeat { return }
            recordTrigger(trigger.matrixIndex)
            if let knobInfo = knobPairing.knobAction(forMatrixIndex: trigger.matrixIndex, invertedKnobs: invertedKnobs) {
                DS21Store.shared.recordProductivityKnobTurn(knob: knobInfo.knob, clockwise: knobInfo.clockwise)
            }
            // Numpad mode always scrubs globally (universal media scrubber).
            action.perform(scopedBundleID: nil)
            return
        }
        if activeSetup != .productivity {
            Self.log.notice("DS21 Layer 5 trigger synced activeSetup -> productivity")
            setHardwareMode(.productivity, persist: true, syncPanel: true)
        }
        let profile = activeAppProfile
        let action = resolveAction(forMatrixIndex: trigger.matrixIndex, in: profile)
        if isRepeat && !action.allowsRepeat { return }

        recordTrigger(trigger.matrixIndex)
        Self.log.debug("Trigger m\(trigger.matrixIndex) -> \(action.title) (\(profile.name) / \(self.frontmostBundleID ?? "none"))")

        if let knobInfo = knobPairing.knobAction(forMatrixIndex: trigger.matrixIndex, invertedKnobs: invertedKnobs) {
            DS21Store.shared.recordProductivityKnobTurn(knob: knobInfo.knob, clockwise: knobInfo.clockwise)
        }
        let browser = profiles.contains { $0.id == DS21AppProfile.browsersID && $0.matches(bundleIdentifier: frontmostBundleID) }
        // Productivity mode only scrubs media belonging to the currently opened app.
        let scopedBundleID = frontmostBundleID ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        action.perform(browserTabs: browser, scopedBundleID: scopedBundleID)
    }

    func resolveAction(forMatrixIndex index: Int, in profile: DS21AppProfile) -> DS21Action {
        let row = index / DS21Layout.cols
        let col = index % DS21Layout.cols
        if row == 0, col < profile.knobs.count {
            return profile.knobs[col].press
        }
        if let knobInfo = knobPairing.knobAction(forMatrixIndex: index, invertedKnobs: invertedKnobs),
           knobInfo.knob < profile.knobs.count {
            return knobInfo.clockwise ? profile.knobs[knobInfo.knob].cw : profile.knobs[knobInfo.knob].ccw
        }
        return profile.action(forKeyIndex: index)
    }

    func resolveNumpadKnobAction(forMatrixIndex index: Int) -> DS21Action? {
        let row = index / DS21Layout.cols
        let col = index % DS21Layout.cols
        if row == 0, col < numpadKnobs.count {
            return numpadKnobs[col].press
        }
        if let knobInfo = knobPairing.knobAction(forMatrixIndex: index, invertedKnobs: invertedKnobs),
           knobInfo.knob < numpadKnobs.count {
            return knobInfo.clockwise ? numpadKnobs[knobInfo.knob].cw : numpadKnobs[knobInfo.knob].ccw
        }
        return nil
    }

    /// 3D keycap legends shown on the DS21 when Productivity mode is active.
    func productivityLegends(for profile: DS21AppProfile? = nil) -> [Int: Legend] {
        let target = profile ?? (editingProfileID.flatMap { id in profiles.first { $0.id == id } } ?? activeAppProfile)
        let cycleIdx = DS21Layout.index(row: 5, col: 0)
        var out = [Int: Legend](minimumCapacity: DS21Layout.keys.count)
        for slot in DS21Layout.keys {
            if slot.index == DS21TwoSetup.numKeyIndex {
                out[slot.index] = Legend(main: "Num", top: "Mode")
            } else if standaloneHardware && slot.index == cycleIdx && target.action(forKeyIndex: slot.index) == .launchSkydive && profiles.count > 1 {
                out[slot.index] = Legend(main: "Next", top: "Mode")
            } else {
                out[slot.index] = target.action(forKeyIndex: slot.index).legend
            }
        }
        return out
    }

    // MARK: Hardware modes

    private var original: DS21Backup?
    private var modes: DS21ModeMap?
    private var switching = false
    private var observation: AnyCancellable?
    private var waitingForAccess = false
    private var backupURL: URL {
        URL.applicationSupportDirectory.appending(path: "Desktudio/DS21-before-modes.json")
    }

    private func loadedMap() {
        let pad = DS21Store.shared
        tap.listen(modeKey: false, actions: false)
        tap.watchLayer0Keys(false)
        modes = nil
        original = nil
        guard pad.isReady, pad.protocolVersion == 12 else { return }
        if standaloneHardware {
            tap.stop()
            if let data = try? Data(contentsOf: backupURL),
               let saved = try? pad.decodeBackup(data) {
                original = saved
                modes = DS21ModeMap(original: saved.keymap)
            }
            if pad.supportsLayerControl, let hwLayer = pad.detectedLayer {
                setHardwareMode(hwLayer == 5 ? .productivity : .numpad, persist: true, syncPanel: true)
            } else {
                knownLayer = activeSetup
                editingMode = activeSetup
            }
            let compiled = compileStandalone()
            if !DS21HardwareCompiler.matches(compiled: compiled, keymap: pad.keymap, macroImage: pad.storedMacroImage) {
                let isLegacyTriggerMap = modes?.recognizes(pad.keymap, original: original?.keymap ?? []) == true
                    || DS21TwoSetup.isInstalled(in: pad.keymap)
                if standaloneSyncDirty || (original != nil && (isLegacyTriggerMap || DS21HardwareCompiler.looksLikeStandalone(pad.keymap))) {
                    applyStandaloneNow(notifyOnSuccess: false)
                }
            }
            return
        }
        if let data = try? Data(contentsOf: backupURL),
           let saved = try? pad.decodeBackup(data),
           let map = DS21ModeMap(original: saved.keymap),
           map.recognizes(pad.keymap, original: saved.keymap) {
            original = saved
            modes = map
            if pad.supportsLayerControl, let hwLayer = pad.detectedLayer {
                setHardwareMode(hwLayer == 5 ? .productivity : .numpad, persist: true, syncPanel: true)
            } else {
                knownLayer = activeSetup
                editingMode = activeSetup
            }
            let cells = tap.running ? customNumpadKnobCells : []
            let desired = map.withCustomNumpadKnobs(map.native, cells: cells)
            tap.listen(modeKey: pad.keymap[0][DS21TwoSetup.numKeyIndex] == DS21ModeMap.toggle.qmkCode,
                       actions: true)
            updateLayer0Watch()
            if !switching {
                if !map.isNative(pad.keymap) {
                    installNativeMap(targetMode: activeSetup, remoteSwitch: pad.supportsLayerControl)
                } else if pad.keymap != desired {
                    syncNumpadKnobsToHardware()
                }
            }
        } else if DS21HardwareCompiler.looksLikeStandalone(pad.keymap) {
            let saved = (try? Data(contentsOf: backupURL)).flatMap { try? pad.decodeBackup($0) }
            let baseKeymap = saved?.keymap ?? DS21Layout.factoryLayers
            if let map = DS21ModeMap(original: baseKeymap) ?? DS21ModeMap(original: DS21Layout.factoryLayers) {
                original = saved
                modes = map
                restoreNativeFromStandalone(map: map)
            }
        } else {
            let legacy = DS21TwoSetup.isInstalled(in: pad.keymap)
            tap.listen(modeKey: false, actions: legacy)
            tap.watchLayer0Keys(legacy && activeSetup == .productivity)
        }
    }

    func select(_ mode: DS21SetupMode, physical: Bool = false, panel: Bool = false) {
        let pad = DS21Store.shared
        guard !switching, pad.busy == nil else { return }
        if standaloneHardware {
            if panel && !pad.supportsLayerControl {
                editingMode = mode
                return
            }
            if !pad.isReady {
                editingMode = mode
                return
            }
            applyStandaloneNow(profileID: editingProfile.id, notifyOnSuccess: true)
            if pad.supportsLayerControl {
                let via = pad.via
                Task { [weak self] in
                    guard let self else { return }
                    do {
                        try await pad.hid.run { try via.selectDS21Layer(productivity: mode == .productivity) }
                        self.setHardwareMode(mode, persist: true, syncPanel: true)
                    } catch {
                        pad.onToast?("DS21 layer change unconfirmed. Press Num to switch.", true)
                    }
                }
            }
            return
        }
        if !pad.isReady {
            editingMode = mode
            return
        }
        if panel && !pad.supportsLayerControl {
            editingMode = mode
            if !isInstalledOnHardware {
                installNativeMap(targetMode: activeSetup, remoteSwitch: false)
            }
            return
        }
        installNativeMap(targetMode: mode, remoteSwitch: pad.supportsLayerControl && !physical)
    }

    private func applyModeArchitectureChange() {
        let pad = DS21Store.shared
        standaloneSyncTask?.cancel()
        standaloneSyncTask = nil
        if standaloneHardware {
            tap.stop()
            DS21NowPlaying.shared.shutdown()
            if pad.isReady { applyStandaloneNow(profileID: editingProfile.id, notifyOnSuccess: true) }
        } else {
            tap.start()
            DS21NowPlaying.shared.prewarm()
            if pad.isReady {
                // Restore original base keymap if coming from standalone, then install native TG(5) + Layer 5 triggers.
                if let saved = original, let map = DS21ModeMap(original: saved.keymap) {
                    modes = map
                    restoreNativeFromStandalone(map: map)
                } else {
                    loadedMap()
                }
            }
        }
        pad.onLightingModeChanged?()
    }

    private func restoreNativeFromStandalone(map: DS21ModeMap) {
        let pad = DS21Store.shared
        guard pad.isReady, !switching else { return }
        let target = map.withCustomNumpadKnobs(map.native, cells: tap.running ? customNumpadKnobCells : [])
        let baseMacros = pad.macrosDirty
            ? MacroCodec.split(pad.storedMacroImage, count: pad.macroCount)
            : pad.macros
        let emptyMacros = baseMacros.enumerated().map { i, m in ownedStandaloneMacroSlots.contains(i) ? [] : m }
        let emptyNames = pad.macroNames.enumerated().map { i, n in ownedStandaloneMacroSlots.contains(i) ? "" : n }
        switching = true
        Task {
            defer { switching = false }
            if await pad.applyStandalone(keymap: target, macros: emptyMacros, macroNames: emptyNames, label: "Enabling per-app mode") {
                ownedStandaloneMacroSlots = []
                setHardwareMode(.numpad, persist: true, syncPanel: true)
                tap.listen(modeKey: false, actions: true)
                updateLayer0Watch()
                pad.onToast?("Per-app mode active.", false)
            }
        }
    }

    private func scheduleStandaloneSync() {
        guard standaloneHardware else { return }
        standaloneSyncDirty = true
        standaloneSyncTask?.cancel()
        standaloneSyncTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self, self.standaloneHardware else { return }
            self.applyStandaloneNow(notifyOnSuccess: false)
        }
    }

    nonisolated static func shouldFlushStandalone(pending: Bool, matches: Bool, backedUp: Bool) -> Bool {
        pending && !matches && backedUp
    }

    private func verifiedStandaloneBackup() -> DS21Backup? {
        guard let data = try? Data(contentsOf: backupURL),
              let saved = try? DS21Store.shared.decodeBackup(data),
              saved.viaProtocol == 12,
              saved.keymap.count == DS21Layout.layerCount else { return nil }
        return saved
    }

    func applyStandaloneNow(profileID: UUID? = nil, notifyOnSuccess: Bool = true) {
        let pad = DS21Store.shared
        if let profileID { hardwareProfileID = profileID }
        guard pad.isReady else {
            standaloneSyncDirty = true
            return
        }
        guard !switching, pad.busy == nil else {
            standaloneSyncDirty = true
            pendingStandaloneRetry = true
            if !switching {
                standaloneRetryTask?.cancel()
                standaloneRetryTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled, let self, self.standaloneHardware else { return }
                    self.applyStandaloneNow(notifyOnSuccess: notifyOnSuccess)
                }
            }
            return
        }
        guard pad.protocolVersion == 12 else {
            pad.onToast?("DS21 standalone mode requires VIA 12.", true)
            return
        }
        if !FileManager.default.fileExists(atPath: backupURL.path) {
            var snapshot = pad.makeBackup()
            snapshot.macros = MacroCodec.split(pad.storedMacroImage, count: pad.macroCount).map { MacroCodec.encode($0) }
            do {
                try FileManager.default.createDirectory(at: backupURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try pad.encodeBackup(snapshot).write(to: backupURL, options: .atomic)
            } catch {
                pad.onToast?("Could not back up DS21. \(error.localizedDescription)", true)
                return
            }
        }
        guard let saved = verifiedStandaloneBackup() else {
            pad.onToast?("DS21 backup could not be verified. No changes were written.", true)
            return
        }
        if original == nil, let map = DS21ModeMap(original: saved.keymap) {
            original = saved
            savedOriginalKeymapCache = (true, saved.keymap)
            modes = map
        }
        pendingStandaloneRetry = false
        let targetProfile = hardwareProfile
        let compiled = compileStandalone(for: targetProfile)
        if DS21HardwareCompiler.matches(compiled: compiled, keymap: pad.keymap, macroImage: pad.storedMacroImage) {
            standaloneSyncDirty = false
            ownedStandaloneMacroSlots = compiled.ownedMacroSlots
            return
        }
        switching = true
        Task {
            let ok = await pad.applyStandalone(
                keymap: compiled.keymap,
                macros: compiled.macros,
                macroNames: compiled.macroNames,
                label: "Saving modes to DS21"
            )
            switching = false
            if ok {
                ownedStandaloneMacroSlots = compiled.ownedMacroSlots
                if pendingStandaloneRetry {
                    pendingStandaloneRetry = false
                    applyStandaloneNow(notifyOnSuccess: notifyOnSuccess)
                    return
                }
                standaloneSyncDirty = false
                if notifyOnSuccess {
                    let count = compiled.profileLayers.count
                    let msg: String
                    if compiled.outOfMacroSpace {
                        msg = "Saved \(count) modes (macro memory full)."
                    } else if !encoderMacrosEnabled && !compiled.simplifiedEncoderSlots.isEmpty {
                        msg = "Saved \(count) modes (macros off)."
                    } else {
                        msg = "Saved \(count) modes to DS21."
                    }
                    pad.onToast?(msg, false)
                }
            } else {
                standaloneSyncDirty = true
            }
        }
    }

    private func installNativeMap(targetMode: DS21SetupMode, remoteSwitch: Bool = false) {
        let pad = DS21Store.shared
        guard !switching, pad.busy == nil, pad.isReady else { return }
        guard pad.protocolVersion == 12 else {
            pad.onToast?("DS21 mode switching requires VIA 12.", true)
            return
        }
        waitingForAccess = !tap.running
        if modes == nil {
            var snapshot = pad.makeBackup()
            snapshot.macros = MacroCodec.split(pad.storedMacroImage, count: pad.macroCount).map { MacroCodec.encode($0) }
            guard let map = DS21ModeMap(original: snapshot.keymap) else {
                pad.onToast?("Cannot identify the original DS21 keys. Restore a numpad backup first.", true)
                return
            }
            do {
                try FileManager.default.createDirectory(at: backupURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try pad.encodeBackup(snapshot).write(to: backupURL, options: .atomic)
            } catch {
                pad.onToast?("Could not back up DS21. \(error.localizedDescription)", true)
                return
            }
            original = snapshot
            modes = map
        }
        guard let modes, let original,
              modes.recognizes(pad.keymap, original: original.keymap) else { return }
        let cells = tap.running ? customNumpadKnobCells : []
        let target = modes.withCustomNumpadKnobs(modes.native, cells: cells)
        if pad.keymap == target && !remoteSwitch {
            setHardwareMode(targetMode, persist: true, syncPanel: true)
            tap.listen(modeKey: false, actions: true)
            return
        }
        let previous = activeSetup
        requestedMode = remoteSwitch ? targetMode : nil
        switching = true
        Task {
            defer { switching = false; requestedMode = nil }
            guard pad.isReady, modes.recognizes(pad.keymap, original: original.keymap) else { return }
            let label = remoteSwitch ? "Switching DS21 to \(targetMode.title)" : "Setting up DS21 mode key"
            let wrote: Bool
            if pad.keymap == target {
                wrote = true
            } else {
                wrote = await pad.applyKeymap(target, layers: [0, DS21TwoSetup.productivityLayer], label: label) != nil && pad.keymap == target
            }
            if wrote {
                tap.listen(modeKey: false, actions: true)
                if remoteSwitch {
                    let via = pad.via
                    do {
                        try await pad.hid.run { try via.selectDS21Layer(productivity: targetMode == .productivity) }
                    } catch {
                        setHardwareMode(previous, persist: true, syncPanel: true)
                        pad.onToast?("DS21 layer change unconfirmed. Press Num to switch.", true)
                        return
                    }
                }
                setHardwareMode(targetMode, persist: true, syncPanel: true)
            } else {
                setHardwareMode(previous, persist: true, syncPanel: false)
                if pad.isReady { loadedMap() }
            }
        }
    }

    // MARK: Profile Editing

    func setKeyAction(_ action: DS21Action, matrixIndex: Int, profileID: UUID) {
        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { return }
        profiles[idx].keys[matrixIndex] = action
    }

    func setKnobAction(_ action: DS21Action, knob: Int, part: KnobPart, profileID: UUID) {
        guard let idx = profiles.firstIndex(where: { $0.id == profileID }),
              knob >= 0, knob < profiles[idx].knobs.count else { return }
        switch part {
        case .ccw: profiles[idx].knobs[knob].ccw = action
        case .cw: profiles[idx].knobs[knob].cw = action
        case .press: profiles[idx].knobs[knob].press = action
        }
    }

    func setNumpadKnobAction(_ action: DS21Action, knob: Int, part: KnobPart) {
        guard knob >= 0, knob < numpadKnobs.count else { return }
        switch part {
        case .ccw: numpadKnobs[knob].ccw = action
        case .cw: numpadKnobs[knob].cw = action
        case .press: numpadKnobs[knob].press = action
        }
    }

    func resetNumpadKnobs() {
        numpadKnobs = DS21KnobActions.numpadDefaults
    }

    private func syncNumpadKnobsToHardware() {
        guard started, !standaloneHardware, !switching,
              let modes, let original, DS21Store.shared.isReady else { return }
        let pad = DS21Store.shared
        guard !syncingNumpadKnobs, pad.busy == nil else {
            pendingNumpadKnobSync = true
            return
        }
        let live = pad.keymap
        guard modes.isNative(live) else {
            pendingNumpadKnobSync = false
            return
        }
        // Preserve Layer 0 Num = TG(5) and all of Layer 5; update only Layer 0 knob cells.
        let cells: Set<Int> = tap.running ? customNumpadKnobCells : []
        var target = live
        for index in DS21ModeMap.knobMatrixIndices {
            if cells.contains(index), let trigger = DS21TwoSetup.triggerByMatrix[index] {
                target[0][index] = trigger.qmkCode
            } else {
                target[0][index] = modes.native[0][index]
            }
        }
        guard live != target else {
            pendingNumpadKnobSync = false
            return
        }
        tap.listen(modeKey: false, actions: true)
        updateLayer0Watch()
        syncingNumpadKnobs = true
        pendingNumpadKnobSync = false
        Task {
            defer {
                syncingNumpadKnobs = false
                if pendingNumpadKnobSync {
                    pendingNumpadKnobSync = false
                    syncNumpadKnobsToHardware()
                }
            }
            guard modes.recognizes(pad.keymap, original: original.keymap) else { return }
            _ = await pad.applyKeymap(target, layers: [0], label: "Updating DS21 knobs")
        }
    }

    enum KnobPart { case ccw, cw, press }

    func toggleInvertKnob(_ knob: Int) {
        if invertedKnobs.contains(knob) {
            invertedKnobs.remove(knob)
        } else {
            invertedKnobs.insert(knob)
        }
    }

    func toggleAppLink(bundleID: String, profileID: UUID) {
        guard let idx = profiles.firstIndex(where: { $0.id == profileID }), !profiles[idx].isFallback else { return }
        if let existing = profiles[idx].bundleIdentifiers.firstIndex(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }) {
            profiles[idx].bundleIdentifiers.remove(at: existing)
        } else {
            // Keep each app uniquely owned by the profile the user just linked it to.
            var updated = profiles
            for other in updated.indices where other != idx {
                updated[other].bundleIdentifiers.removeAll { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
            }
            updated[idx].bundleIdentifiers.append(bundleID)
            profiles = updated
        }
    }

    @discardableResult
    func addProfile(name: String, symbol: String = "app.badge") -> DS21AppProfile? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let base = fallbackProfile
        let created = DS21AppProfile(
            id: UUID(),
            name: trimmed,
            symbol: symbol,
            isFallback: false,
            bundleIdentifiers: [],
            keys: base.keys,
            knobs: base.knobs
        )
        profiles.append(created)
        editingProfileID = created.id
        return created
    }

    func deleteProfile(id: UUID) {
        guard profiles.count > 1, profiles.contains(where: { $0.id == id }) else { return }
        profiles.removeAll { $0.id == id }
        if editingProfileID == id {
            editingProfileID = profiles.first?.id
        }
    }

    func resetProfiles() {
        profiles = DS21AppProfile.defaults
        linkInstalledBrowsers()
        editingProfileID = profiles.first(where: { $0.id == DS21AppProfile.browsersID })?.id
            ?? profiles.first?.id
    }

    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Self.profilesKey)
        }
    }

    private func saveNumpadKnobs() {
        if let data = try? JSONEncoder().encode(numpadKnobs) {
            defaults.set(data, forKey: Self.numpadKnobsKey)
        }
    }
}
