import AppKit
import ApplicationServices
import CoreBluetooth
import Foundation

/// Single source of truth for macOS privacy permissions used by Desktudio.
/// - Performs read-only status checks (never triggers system prompts on launch).
/// - Prompts natively once per permission, then deep-links directly into the matching
///   System Settings pane when re-clicked or previously denied.
@MainActor
final class PermissionManager: ObservableObject {
    static let shared = PermissionManager()

    enum Kind: String, CaseIterable, Identifiable {
        case accessibility
        case screenRecording
        case bluetooth
        case systemAudio
        case inputMonitoring

        var id: String { rawValue }

        var title: String {
            switch self {
            case .accessibility: return "Accessibility"
            case .screenRecording: return "Screen Recording"
            case .bluetooth: return "Bluetooth"
            case .systemAudio: return "System Audio"
            case .inputMonitoring: return "Input Monitoring"
            }
        }

        var symbol: String {
            switch self {
            case .accessibility: return "figure.stand"
            case .screenRecording: return "tv.and.mediabox"
            case .bluetooth: return "dot.radiowaves.left.and.right"
            case .systemAudio: return "waveform"
            case .inputMonitoring: return "keyboard"
            }
        }

        var purpose: String {
            switch self {
            case .accessibility: return "Mouse remaps, test blocking, shortcuts"
            case .screenRecording: return "Screen Glow lighting sync"
            case .bluetooth: return "Wireless battery levels"
            case .systemAudio: return "Sound Wave music lighting"
            case .inputMonitoring: return "App-assisted DS21 modes"
            }
        }

        var settingsURL: URL? {
            let suffix: String
            switch self {
            case .accessibility: suffix = "Privacy_Accessibility"
            case .screenRecording: suffix = "Privacy_ScreenCapture"
            case .bluetooth: suffix = "Privacy_Bluetooth"
            case .systemAudio: suffix = "Privacy_AudioCapture"
            case .inputMonitoring: suffix = "Privacy_ListenEvent"
            }
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(suffix)")
        }

        fileprivate var promptedKey: String { "permissions.prompted.\(rawValue)" }
    }

    enum Status: Equatable {
        case allowed
        case denied
        case onDemand
    }

    @Published private(set) var statuses: [Kind: Status] = [:]

    private let defaults = UserDefaults.standard
    private var activeObserver: NSObjectProtocol?

    private init() {
        refresh()
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
    }

    deinit {
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
    }

    func status(for kind: Kind) -> Status {
        statuses[kind] ?? .onDemand
    }

    func refresh(audioStatus: AudioCaptureStatus? = nil) {
        var next: [Kind: Status] = [:]
        next[.accessibility] = AXIsProcessTrusted() ? .allowed : .denied
        next[.screenRecording] = CGPreflightScreenCaptureAccess() ? .allowed : .denied
        next[.inputMonitoring] = CGPreflightListenEventAccess() ? .allowed : .denied

        switch CBCentralManager.authorization {
        case .allowedAlways:
            next[.bluetooth] = .allowed
        case .denied, .restricted:
            next[.bluetooth] = .denied
        case .notDetermined:
            next[.bluetooth] = .onDemand
        @unknown default:
            next[.bluetooth] = .onDemand
        }

        if let audioStatus {
            switch audioStatus {
            case .unavailable:
                next[.systemAudio] = .denied
            case .active:
                next[.systemAudio] = .allowed
            case .idle:
                next[.systemAudio] = .onDemand
            }
        } else {
            // Keep prior explicit allowed/denied result; macOS exposes no preflight API for process taps.
            next[.systemAudio] = statuses[.systemAudio] ?? .onDemand
        }

        let prevBT = statuses[.bluetooth]
        if statuses != next {
            statuses = next
            if prevBT != .allowed && next[.bluetooth] == .allowed {
                MouseStore.shared.refresh(applySettings: false)
                MouseStore.shared.bleBatteryReader?.refresh()
            }
        }
    }

    func opensSettings(_ kind: Kind) -> Bool {
        switch kind {
        case .systemAudio: return true
        case .bluetooth: return status(for: kind) == .denied
        default: return defaults.bool(forKey: kind.promptedKey)
        }
    }

    /// Requests the permission natively on first ask; opens the exact System Settings pane thereafter.
    @discardableResult
    func request(_ kind: Kind) -> Bool {
        let alreadyPrompted = defaults.bool(forKey: kind.promptedKey)
        switch kind {
        case .accessibility:
            if AXIsProcessTrusted() { refresh(); return true }
            if !alreadyPrompted {
                defaults.set(true, forKey: kind.promptedKey)
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                let granted = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
                refresh()
                return granted
            }
            openSettings(for: kind)
            return false

        case .inputMonitoring:
            if CGPreflightListenEventAccess() { refresh(); return true }
            if !alreadyPrompted {
                defaults.set(true, forKey: kind.promptedKey)
                let granted = CGRequestListenEventAccess()
                refresh()
                return granted
            }
            openSettings(for: kind)
            return false

        case .screenRecording:
            if CGPreflightScreenCaptureAccess() { refresh(); return true }
            if !alreadyPrompted {
                defaults.set(true, forKey: kind.promptedKey)
                let granted = CGRequestScreenCaptureAccess()
                refresh()
                return granted
            }
            openSettings(for: kind)
            return false

        case .bluetooth:
            switch CBCentralManager.authorization {
            case .allowedAlways:
                refresh()
                return true
            case .notDetermined:
                defaults.set(true, forKey: kind.promptedKey)
                MouseStore.shared.bleBatteryReader?.refresh()
                return false
            case .denied, .restricted:
                openSettings(for: kind)
                return false
            @unknown default:
                openSettings(for: kind)
                return false
            }

        case .systemAudio:
            openSettings(for: kind)
            return false
        }
    }

    func openSettings(for kind: Kind) {
        guard let url = kind.settingsURL else { return }
        NSWorkspace.shared.open(url)
    }

    func recordAudioStatus(_ captureStatus: AudioCaptureStatus) {
        refresh(audioStatus: captureStatus)
    }
}
