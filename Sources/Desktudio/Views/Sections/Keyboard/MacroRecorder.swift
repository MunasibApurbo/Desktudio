import AppKit
import Foundation

/// Captures typing inside the app window and turns it into macro steps.
final class MacroRecorder: ObservableObject {
    nonisolated(unsafe) static var isRecordingActive = false
    @Published var isRecording = false
    @Published var count = 0

    private var captured = [MacroStep]()
    private var heldModifiers = Set<UInt8>()
    private var monitor: Any?
    private var resignObserver: NSObjectProtocol?
    var onAutoStop: (([MacroStep]) -> Void)?

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        if isRecording { Self.isRecordingActive = false }
    }

    func start() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
        captured = []
        heldModifiers = []
        count = 0
        isRecording = true
        Self.isRecordingActive = true
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isRecording else { return }
            let steps = self.stop()
            self.onAutoStop?(steps)
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown,
               event.modifierFlags.contains(.command),
               event.charactersIgnoringModifiers == "q" {
                let steps = self.stop()
                self.onAutoStop?(steps)
                return event
            }
            if event.type == .keyDown,
               event.keyCode == 53,
               event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                let steps = self.stop()
                self.onAutoStop?(steps)
                return nil
            }
            self.handle(event)
            return nil
        }
    }

    func stop() -> [MacroStep] {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        isRecording = false
        Self.isRecordingActive = false
        // Release anything still held so a macro can never leave a modifier stuck.
        for key in heldModifiers.sorted() { captured.append(MacroStep(kind: .up, key: key)) }
        heldModifiers = []
        return MacroCodec.simplify(captured)
    }

    private func handle(_ event: NSEvent) {
        guard let usage = MacKeyMap.usage[event.keyCode] else { return }
        switch event.type {
        case .keyDown:
            guard !event.isARepeat else { return }
            captured.append(MacroStep(kind: .down, key: usage))
        case .keyUp:
            captured.append(MacroStep(kind: .up, key: usage))
        case .flagsChanged:
            if usage == 0x39 {
                // Caps Lock fires one flagsChanged per toggle; record a clean tap.
                captured.append(MacroStep(kind: .tap, key: 0x39))
                break
            }
            let rawFlags = UInt64(event.modifierFlags.rawValue)
            for spec in KeyEventTap.modifiers where spec.keyCode == event.keyCode {
                let isDown = spec.isDown(rawFlags: rawFlags, genericMatch: event.modifierFlags.contains(spec.nsGenericFlag))
                if isDown {
                    if heldModifiers.insert(spec.usage).inserted {
                        captured.append(MacroStep(kind: .down, key: spec.usage))
                    }
                } else if heldModifiers.remove(spec.usage) != nil {
                    captured.append(MacroStep(kind: .up, key: spec.usage))
                }
            }
            for spec in KeyEventTap.modifiers where heldModifiers.contains(spec.usage)
                && !spec.isDown(rawFlags: rawFlags, genericMatch: event.modifierFlags.contains(spec.nsGenericFlag)) {
                heldModifiers.remove(spec.usage)
                captured.append(MacroStep(kind: .up, key: spec.usage))
            }
        default:
            return
        }
        count = captured.count
    }
}
