import AppKit
import ApplicationServices
import Darwin
import Foundation
import OSLog

/// Headless LaunchAgent (`Desktudio --daemon`) that keeps DS21 modes, scrubbing,
/// text snippets, mouse settings, and keyboard battery alerts active after quit.
enum PeripheralHelper {
    static let label = "local.desktudio.helper"
    static let enabledKey = "helper.keepPeripheralsActive"
    private static let guiWillStartNotification = Notification.Name("local.desktudio.guiWillStart")
    private static let log = Logger(subsystem: "local.desktudio", category: "helper")

    private static var lockFD: Int32 = -1
    private static var signalSources: [DispatchSourceSignal] = []
    private static var guiObserver: NSObjectProtocol?
    private static var isShuttingDown = false

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? false }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            if !newValue {
                uninstallAgent(force: true)
            } else {
                writePlist()
            }
        }
    }

    static var lockURL: URL {
        URL.applicationSupportDirectory.appending(path: "Desktudio/helper.lock")
    }

    static var statusURL: URL {
        URL.applicationSupportDirectory.appending(path: "Desktudio/helper-status.json")
    }

    private static var lastMessage = ""
    private static var lastStatusPayload: Data?
    private static var statusTimer: Timer?
    private static var bluetooth: BluetoothMonitor?
    private static var keyboardName = "E-68 PRO"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/LaunchAgents/\(label).plist")
    }

    private static var daemonExecutablePath: String {
        let installed = "/Applications/Desktudio.app/Contents/MacOS/Desktudio"
        if Bundle.main.bundleURL.path == "/Applications/Desktudio.app",
           FileManager.default.isExecutableFile(atPath: installed) {
            return installed
        }
        return Bundle.main.executableURL?.path ?? ProcessInfo.processInfo.arguments[0]
    }

    // MARK: - Single-owner file lock (prevents GUI and daemon from fighting over HID / taps)

    @discardableResult
    static func acquireLock(waitSeconds: TimeInterval) -> Bool {
        if lockFD >= 0 { return true }
        let dir = lockURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else {
            log.error("Could not open helper lock file")
            return false
        }
        let deadline = Date().addingTimeInterval(waitSeconds)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            if Date() >= deadline {
                close(fd)
                return false
            }
            usleep(40_000)
        }
        lockFD = fd
        return true
    }

    static func releaseLock() {
        guard lockFD >= 0 else { return }
        _ = flock(lockFD, LOCK_UN)
        close(lockFD)
        lockFD = -1
    }

    // MARK: - GUI <-> Daemon handoff

    /// Called by the GUI app on launch: stops any running `--daemon` cleanly so the GUI owns HID & taps.
    static func takeOverFromDaemon() {
        DistributedNotificationCenter.default().postNotificationName(
            guiWillStartNotification, object: nil, userInfo: nil, deliverImmediately: true
        )
        _ = acquireLock(waitSeconds: 2.5)
        if isEnabled {
            writePlist()
        } else {
            uninstallAgent()
        }
    }

    /// Called by the GUI app on quit (after shutting down stores & releasing the lock).
    static func startAgentIfEnabled() {
        guard isEnabled else {
            uninstallAgent()
            return
        }
        guard writePlist() else { return }
        let uid = getuid()
        _ = runLaunchctl(["bootout", "gui/\(uid)/\(label)"])
        let ok = runLaunchctl(["bootstrap", "gui/\(uid)", plistURL.path])
        if !ok {
            _ = runLaunchctl(["kickstart", "gui/\(uid)/\(label)"])
        }
    }

    static func uninstallAgent(force: Bool = false) {
        let hasPlist = FileManager.default.fileExists(atPath: plistURL.path)
        guard force || hasPlist else { return }
        let uid = getuid()
        _ = runLaunchctl(["bootout", "gui/\(uid)/\(label)"])
        if hasPlist {
            try? FileManager.default.removeItem(at: plistURL)
        }
    }

    static func isAgentLoaded() -> Bool {
        let uid = getuid()
        return runLaunchctl(["print", "gui/\(uid)/\(label)"])
    }

    @discardableResult
    static func writePlist() -> Bool {
        let exec = daemonExecutablePath
        guard FileManager.default.isExecutableFile(atPath: exec) else { return false }
        let dir = plistURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [exec, "--daemon"],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Background",
                "LimitLoadToSessionType": "Aqua",
                "ThrottleInterval": 3,
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
            return true
        } catch {
            log.error("Could not write LaunchAgent plist: \(error.localizedDescription)")
            return false
        }
    }

    @discardableResult
    private static func runLaunchctl(_ args: [String]) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = args
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - Headless peripheral daemon (`Desktudio --daemon`)

    static func runDaemon() -> Never {
        // Wait briefly for the quitting GUI app to release its lock; exit cleanly if GUI stays open.
        guard acquireLock(waitSeconds: 2.0) else {
            exit(0)
        }
        guard isEnabled else {
            releaseLock()
            exit(0)
        }

        // Do not initialize NSApplication.shared here: checking in with LaunchServices under
        // `local.desktudio` makes Finder/Dock/Spotlight route launches of the GUI app to this
        // windowless daemon instead of spawning the app. RunLoop.main still drives NSWorkspace,
        // DistributedNotificationCenter, timers, HID callbacks, and CGEvent taps.
        MainActor.assumeIsolated {

            let shutdownAndExit: (Bool) -> Void = { preserveHardware in
                guard !isShuttingDown else { return }
                isShuttingDown = true
                if let guiObserver {
                    DistributedNotificationCenter.default().removeObserver(guiObserver)
                    self.guiObserver = nil
                }
                statusTimer?.invalidate()
                statusTimer = nil
                bluetooth?.stop()
                bluetooth = nil
                for src in signalSources { src.cancel() }
                signalSources.removeAll()
                DS21ProductivityStore.shared.stop(preserveHardware: preserveHardware)
                DS21Store.shared.shutdown()
                MouseStore.shared.stop()
                MouseRemapper.shared.stop()
                TextExpander.shared.stop()
                releaseLock()
                exit(0)
            }

            guiObserver = DistributedNotificationCenter.default().addObserver(
                forName: guiWillStartNotification,
                object: nil,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    log.notice("GUI app starting; daemon releasing peripherals")
                    shutdownAndExit(true)
                }
            }

            for sig in [SIGTERM, SIGINT] {
                signal(sig, SIG_IGN)
                let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
                src.setEventHandler {
                    MainActor.assumeIsolated {
                        shutdownAndExit(false)
                    }
                }
                src.resume()
                signalSources.append(src)
            }

            DS21Store.shared.onToast = { text, isError in
                lastMessage = "\(isError ? "ERR: " : "")\(text)"
                writeStatus()
            }
            let bt = BluetoothMonitor()
            bt.onConnect = { info in
                Task { @MainActor in
                    keyboardName = info.product
                    writeStatus()
                }
            }
            bt.onBatteryUpdate = { level in
                Task { @MainActor in
                    BatteryNotifier.shared.check(deviceName: keyboardName, level: level, isMouse: false)
                }
            }
            bluetooth = bt
            bt.start()
            MouseStore.shared.start()
            DS21Store.shared.start()
            DS21ProductivityStore.shared.start()
            TextExpander.shared.start()
            writeStatus()
            let t = Timer(timeInterval: 15.0, repeats: true) { _ in
                MainActor.assumeIsolated { writeStatus() }
            }
            t.tolerance = 3.0
            RunLoop.main.add(t, forMode: .common)
            statusTimer = t
            log.notice("Desktudio peripheral helper started (headless)")
        }

        RunLoop.main.run()
        releaseLock()
        exit(0)
    }

    @MainActor
    private static func writeStatus() {
        let pad = DS21Store.shared
        let prod = DS21ProductivityStore.shared
        let remapper = MouseRemapper.shared
        let l0 = pad.keymap.first ?? []
        let l0Hex: (Range<Int>) -> [String] = { range in
            guard l0.count >= range.upperBound else { return [] }
            return l0[range].map { String(format: "0x%04x", $0) }
        }
        let dict: [String: Any] = [
            "pid": Int(getpid()),
            "axTrusted": AXIsProcessTrusted(),
            "inputMonitoringTrusted": CGPreflightListenEventAccess(),
            "postEventTrusted": CGPreflightPostEventAccess(),
            "ds21Connection": String(describing: pad.connection),
            "ds21Ready": pad.isReady,
            "ds21Mode": prod.activeSetup.rawValue,
            "ds21Standalone": prod.standaloneHardware,
            "ds21Installed": prod.isInstalledOnHardware,
            "ds21TapRunning": prod.tapRunning,
            "ds21L0r0": l0Hex(0..<4),
            "ds21L0r1": l0Hex(4..<8),
            "ds21L0r6": l0Hex(24..<28),
            "ds21L0r7": l0Hex(28..<32),
            "frontmostApp": prod.frontmostBundleID ?? "none",
            "activeProfile": prod.activeAppProfile.name,
            "mouseTapRunning": remapper.running,
            "mouseTrusted": remapper.trusted,
            "keyboardName": keyboardName,
            "lastMessage": lastMessage,
        ]
        if let payload = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]),
           payload != lastStatusPayload {
            lastStatusPayload = payload
            try? payload.write(to: statusURL, options: .atomic)
        }
    }
}
