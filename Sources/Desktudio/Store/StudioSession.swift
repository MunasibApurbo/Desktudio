import Foundation

/// Only the interactive application restores samplers. CLI backups and
/// headless renders must see the hardware as it is.
struct StudioSession: Codable {
    let inStudio: Bool
    let device, keyboardTab, mouseTab, numpadTab: String
    let keyboard: LightingState
    let numpad: DS21LightingState
    let keyboardScreen, numpadScreen: Bool

    private static let key = "studio.session.v1"

    @MainActor static func save(_ store: KeyboardStore, pad: DS21Store) {
        let session = StudioSession(inStudio: store.inStudio, device: store.studioDevice.rawValue,
                                    keyboardTab: store.section.rawValue, mouseTab: store.mouseSection.rawValue,
                                    numpadTab: store.numpadSection.rawValue, keyboard: store.lighting,
                                    numpad: pad.lighting, keyboardScreen: store.screenSync, numpadScreen: pad.screenSync)
        if let data = try? JSONEncoder().encode(session) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    @MainActor static func restoreLighting(_ store: KeyboardStore, pad: DS21Store) {
        guard let data = UserDefaults.standard.data(forKey: key),
              (try? JSONDecoder().decode(Self.self, from: data)) != nil else { return }
        // Do not overwrite live hardware lighting with stale session state or auto-start
        // music/screen sync at launch; reload() always reads the device's real state over USB.
        _ = (store, pad)
    }
}

struct MacroDraft: Codable {
    let baseline: [UInt8]
    let steps: [[MacroStep]]

    func matching(_ image: [UInt8], count: Int) -> [[MacroStep]]? {
        baseline == image && steps.count == count ? steps : nil
    }

    static func save(_ key: String, steps: [[MacroStep]], baseline: [UInt8]) {
        if let data = try? JSONEncoder().encode(MacroDraft(baseline: baseline, steps: steps)) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func restore(_ key: String, baseline: [UInt8], count: Int) -> [[MacroStep]]? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let draft = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        return draft.matching(baseline, count: count)
    }
}
