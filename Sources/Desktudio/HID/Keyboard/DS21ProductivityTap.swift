import AppKit
import ApplicationServices
import Carbon.HIToolbox
import OSLog

/// Active session event tap running on a dedicated high-priority run-loop thread so SwiftUI/SceneKit
/// work cannot stall it. Only consume the chords used by the connected DS21.
@MainActor
final class DS21ProductivityTap: ObservableObject {
    nonisolated private static let log = Logger(subsystem: "local.desktudio", category: "ds21.tap")

    @Published private(set) var trusted = AXIsProcessTrusted()
    @Published private(set) var inputMonitoringTrusted = CGPreflightListenEventAccess()
    @Published private(set) var running = false

    var onTrigger: ((DS21Trigger, Bool) -> Void)?
    /// Passive notification when a real keypad digit/operator/Enter key passes through untouched.
    /// Proves the DS21 hardware is currently on Layer 0 (Numpad) without swallowing typing.
    var onLayer0Key: (() -> Void)?

    func listen(modeKey: Bool, actions: Bool) {
        box.lock.withLock {
            box.modeKey = modeKey
            box.actions = actions
        }
    }

    func watchLayer0Keys(_ enabled: Bool) {
        box.lock.withLock {
            box.watchLayer0Keys = enabled
        }
    }

    nonisolated static let layer0KeypadVirtualKeys: Set<UInt16> = [
        UInt16(kVK_ANSI_Keypad0),
        UInt16(kVK_ANSI_Keypad1),
        UInt16(kVK_ANSI_Keypad2),
        UInt16(kVK_ANSI_Keypad3),
        UInt16(kVK_ANSI_Keypad4),
        UInt16(kVK_ANSI_Keypad5),
        UInt16(kVK_ANSI_Keypad6),
        UInt16(kVK_ANSI_Keypad7),
        UInt16(kVK_ANSI_Keypad8),
        UInt16(kVK_ANSI_Keypad9),
        UInt16(kVK_ANSI_KeypadDecimal),
        UInt16(kVK_ANSI_KeypadPlus),
        UInt16(kVK_ANSI_KeypadMinus),
        UInt16(kVK_ANSI_KeypadMultiply),
        UInt16(kVK_ANSI_KeypadDivide),
        UInt16(kVK_ANSI_KeypadEnter),
    ]

    nonisolated static func isLayer0KeypadKey(virtualKey: UInt16, flags: CGEventFlags) -> Bool {
        layer0KeypadVirtualKeys.contains(virtualKey)
            && flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty
    }

    private final class TapBox: @unchecked Sendable {
        let lock = NSLock()
        var tap: CFMachPort?
        var source: CFRunLoopSource?
        var runLoop: CFRunLoop?
        var thread: Thread?
        var stopping = false
        var swallowedKeyCodes: Set<UInt16> = []
        var onTrigger: ((DS21Trigger, Bool) -> Void)?
        var onLayer0Key: (() -> Void)?
        var modeKey = false
        var actions = false
        var watchLayer0Keys = false
    }

    private let box = TapBox()
    private var retry: Timer?
    private var activeObserver: NSObjectProtocol?
    private var started = false

    nonisolated private static let mask: CGEventMask = [
        CGEventType.keyDown, .keyUp,
    ].reduce(0) { $0 | (1 << $1.rawValue) }

    func start() {
        started = true
        syncCallbacks()
        install()
        if activeObserver == nil {
            activeObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.install() }
            }
        }
        ensureRetryIfNeeded()
    }

    func stop() {
        started = false
        stopRetry()
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
            self.activeObserver = nil
        }
        tearDownTap()
        running = false
    }

    func syncCallbacks() {
        let trigger = onTrigger
        let layer0 = onLayer0Key
        box.lock.lock()
        box.onTrigger = trigger
        box.onLayer0Key = layer0
        box.lock.unlock()
    }

    func requestAccess() {
        if PermissionManager.shared.request(.accessibility) {
            trusted = true
            install()
        }
    }

    func requestInputMonitoring() {
        if PermissionManager.shared.request(.inputMonitoring) {
            inputMonitoringTrusted = true
            install()
        }
    }

    private func ensureRetryIfNeeded() {
        guard started, !running || !trusted || !inputMonitoringTrusted else {
            stopRetry()
            return
        }
        guard retry == nil else { return }
        let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.install() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        retry = timer
    }

    private func stopRetry() {
        retry?.invalidate()
        retry = nil
    }

    private func tearDownTap() {
        box.lock.lock()
        box.stopping = true
        let rl = box.runLoop
        let port = box.tap
        box.lock.unlock()
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
        }
        if let rl {
            CFRunLoopStop(rl)
        }
    }

    private func install() {
        syncCallbacks()
        let nowTrusted = AXIsProcessTrusted()
        if trusted != nowTrusted {
            trusted = nowTrusted
            Self.log.notice("Accessibility trust changed: \(nowTrusted)")
        }
        let nowListen = CGPreflightListenEventAccess()
        if inputMonitoringTrusted != nowListen {
            inputMonitoringTrusted = nowListen
            Self.log.notice("Input Monitoring trust changed: \(nowListen)")
        }

        box.lock.lock()
        let existingTap = box.tap
        let existingThread = box.thread
        box.lock.unlock()

        if let existingTap {
            if !nowTrusted {
                tearDownTap()
                running = false
                ensureRetryIfNeeded()
                return
            }
            if !CGEvent.tapIsEnabled(tap: existingTap) {
                CGEvent.tapEnable(tap: existingTap, enable: true)
            }
            if !running { running = true }
            stopRetry()
            return
        }
        if existingThread != nil {
            ensureRetryIfNeeded()
            return
        }
        guard nowTrusted else {
            running = false
            ensureRetryIfNeeded()
            return
        }

        let box = self.box
        let ready = DispatchSemaphore(value: 0)
        final class StartupResult: @unchecked Sendable { var ok = false }
        let startup = StartupResult()

        box.lock.lock()
        box.stopping = false
        box.swallowedKeyCodes.removeAll()
        let thread = Thread {
            guard let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: Self.mask,
                callback: Self.callback,
                userInfo: Unmanaged.passUnretained(box).toOpaque()
            ), let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
                box.lock.lock()
                box.thread = nil
                box.lock.unlock()
                startup.ok = false
                ready.signal()
                return
            }
            let rl = CFRunLoopGetCurrent()
            box.lock.lock()
            if box.stopping {
                box.thread = nil
                box.lock.unlock()
                CFMachPortInvalidate(port)
                startup.ok = false
                ready.signal()
                return
            }
            box.tap = port
            box.source = src
            box.runLoop = rl
            box.lock.unlock()

            CFRunLoopAddSource(rl, src, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            startup.ok = true
            ready.signal()

            while true {
                box.lock.lock()
                let stop = box.stopping
                box.lock.unlock()
                if stop { break }
                CFRunLoopRunInMode(.defaultMode, 0.5, false)
            }

            if let rl {
                CFRunLoopRemoveSource(rl, src, .commonModes)
            }
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
            box.lock.lock()
            box.tap = nil
            box.source = nil
            box.runLoop = nil
            box.thread = nil
            box.swallowedKeyCodes.removeAll()
            box.lock.unlock()
        }
        thread.name = "e68.ds21.tap"
        thread.qualityOfService = .userInteractive
        box.thread = thread
        box.lock.unlock()
        thread.start()

        _ = ready.wait(timeout: .now() + 1.0)
        if startup.ok {
            running = true
            stopRetry()
            Self.log.notice("DS21 productivity event tap active (dedicated thread)")
        } else {
            Self.log.error("CGEvent.tapCreate failed (ax=\(nowTrusted) listen=\(nowListen) post=\(CGPreflightPostEventAccess()))")
            running = false
            ensureRetryIfNeeded()
        }
    }

    nonisolated private static let callback: CGEventTapCallBack = { _, type, event, info in
        guard let info else { return Unmanaged.passUnretained(event) }
        let box = Unmanaged<TapBox>.fromOpaque(info).takeUnretainedValue()
        let keep = handleEvent(box: box, type: type, event: event)
        return keep ? Unmanaged.passUnretained(event) : nil
    }

    /// Returns `true` to pass the event through untouched, or `false` to swallow it.
    nonisolated private static func handleEvent(box: TapBox, type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            log.warning("Event tap disabled (\(type.rawValue)); re-enabling")
            box.lock.lock()
            let port = box.tap
            box.lock.unlock()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return true
        case .keyDown:
            if event.getIntegerValueField(.eventSourceUserData) == ActionPerformer.marker {
                return true
            }
            let vk = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            let toggle = DS21ModeMap.toggle
            let isToggle = vk == toggle.virtualKey && event.flags.intersection(DS21Trigger.relevantFlagMask) == toggle.flags
            if let trigger = isToggle ? toggle : DS21TwoSetup.trigger(forVirtualKey: vk, flags: event.flags) {
                let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                box.lock.lock()
                guard isToggle ? box.modeKey : box.actions else {
                    box.lock.unlock()
                    return true
                }
                box.swallowedKeyCodes.insert(vk)
                let handler = box.onTrigger
                box.lock.unlock()
                DispatchQueue.main.async {
                    handler?(trigger, isRepeat)
                }
                return false
            }
            if isLayer0KeypadKey(virtualKey: vk, flags: event.flags) {
                box.lock.lock()
                let handler = box.watchLayer0Keys ? box.onLayer0Key : nil
                box.lock.unlock()
                if let handler {
                    DispatchQueue.main.async {
                        handler()
                    }
                }
            }
            return true
        case .keyUp:
            if event.getIntegerValueField(.eventSourceUserData) == ActionPerformer.marker {
                return true
            }
            let vk = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            box.lock.lock()
            let swallowed = box.swallowedKeyCodes.remove(vk) != nil
            box.lock.unlock()
            return !swallowed
        default:
            return true
        }
    }
}
