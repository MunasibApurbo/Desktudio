import AppKit
import ImageIO
import MunasibSuiteUI
import SwiftUI
import simd

// MARK: - Menu Bar Preferences

enum MenuBarKeys {
    static let showInMenuBar = "showInMenuBar"
    static let keepRunningInMenuBar = "keepRunningInMenuBar"
}

// MARK: - Desk Ambience & Notification Preferences

enum DeskMood: String, CaseIterable, Identifiable {
    case daylight, midnight
    var id: String { rawValue }

    var title: String {
        switch self {
        case .daylight: return "Day"
        case .midnight: return "Night"
        }
    }

    var symbol: String {
        switch self {
        case .daylight: return "sun.max.fill"
        case .midnight: return "moon.stars.fill"
        }
    }

    var next: DeskMood {
        switch self {
        case .daylight: return .midnight
        case .midnight: return .daylight
        }
    }
}

enum DeskScenario: String, CaseIterable, Identifiable {
    static let defaultScenario = DeskScenario.nature

    case swissAlps
    case winter
    case nature
    case blossom
    case ocean
    case canyon
    case cyberpunk
    case room

    var id: String { rawValue }

    var title: String {
        switch self {
        case .swissAlps: return "Swiss Alps"
        case .winter: return "Winter Park"
        case .nature: return "Sunbeam"
        case .blossom: return "Garden"
        case .ocean: return "Ocean Cove"
        case .canyon: return "Red Desert"
        case .cyberpunk: return "City Lights"
        case .room: return "Studio Room"
        }
    }

    var subtitle: String {
        switch self {
        case .swissAlps: return "Alpine valley"
        case .winter: return "Fresh snow"
        case .nature: return "Coastal sunrise and starlight"
        case .blossom: return "Formal garden"
        case .ocean: return "Sandy beach"
        case .canyon: return "Arid plain"
        case .cyberpunk: return "Waterfront skyline"
        case .room: return "Minimal plaster"
        }
    }

    var symbol: String {
        switch self {
        case .swissAlps: return "mountain.2.fill"
        case .winter: return "snowflake"
        case .nature: return "sunrise.fill"
        case .blossom: return "camera.macro"
        case .ocean: return "water.waves"
        case .canyon: return "sun.horizon.fill"
        case .cyberpunk: return "building.2.fill"
        case .room: return "lamp.desk.fill"
        }
    }

    var next: DeskScenario {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }

    var previous: DeskScenario {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx - 1 + all.count) % all.count]
    }
}

enum AmbienceKeys {
    static let deskLampOn = "deskLampOn"
    static let deskMood = "deskMood"
    static let deskScenario = "deskScenario"
    /// Desk lamp light: brightness (0.3...2.5, 1 = normal) and colour (`DeskLampColor` raw value).
    static let deskLampBrightness = "deskLampBrightness"
    static let deskLampColor = "deskLampColor"
    static let notifyLowBattery = "notifyLowBattery"
}

/// Colours the desk lamp's bulb can be set to.
enum DeskLampColor: String, CaseIterable, Identifiable {
    case warm, neutral, cool, amber, rose

    var id: String { rawValue }

    var title: String {
        switch self {
        case .warm: return "Warm white"
        case .neutral: return "Neutral white"
        case .cool: return "Cool white"
        case .amber: return "Amber"
        case .rose: return "Rose"
        }
    }

    /// Linear RGB of the light, brightest channel at 1.
    var tint: SIMD3<Float> {
        switch self {
        case .warm: return SIMD3(1.0, 0.72, 0.44)
        case .neutral: return SIMD3(1.0, 0.92, 0.84)
        case .cool: return SIMD3(0.78, 0.89, 1.0)
        case .amber: return SIMD3(1.0, 0.52, 0.16)
        case .rose: return SIMD3(1.0, 0.24, 0.42)
        }
    }

    var swatch: Color {
        func encoded(_ v: Float) -> Double { Double(v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055) }
        return Color(red: encoded(tint.x), green: encoded(tint.y), blue: encoded(tint.z))
    }
}

enum DeskWallpaperKeys {
    static let token = "desk.monitorWallpaperToken"
}

/// Mirrors the Mac's current desktop background onto the 3D desk monitor screen.
enum MonitorWallpaperStore {
    struct Entry {
        let image: CGImage
        let tint: NSColor
    }

    private static let lock = NSLock()
    private static var cached: Entry?
    private static var lastURL: URL?
    private static var lastModDate: Date?
    private static var observerInstalled = false
    private static var spaceObserver: NSObjectProtocol?

    private static func desktopImageURL() -> URL? {
        let resolve = { () -> URL? in
            guard let screen = NSScreen.main ?? NSScreen.screens.first,
                  let url = NSWorkspace.shared.desktopImageURL(for: screen) else {
                return nil
            }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
               let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil),
               let firstImage = files
                   .filter({ ["heic", "jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) })
                   .min(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                return firstImage
            }
            return url
        }
        if Thread.isMainThread { return resolve() }
        return DispatchQueue.main.sync(execute: resolve)
    }

    private static func installObserverIfNeeded() {
        lock.lock()
        let already = observerInstalled
        observerInstalled = true
        lock.unlock()
        guard !already else { return }
        DispatchQueue.main.async {
            spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification,
                object: nil,
                queue: .main
            ) { _ in
                refreshIfChanged()
            }
        }
    }

    static func currentImage() -> Entry? {
        installObserverIfNeeded()
        guard let url = desktopImageURL() else {
            lock.lock()
            let existing = cached
            lock.unlock()
            return existing
        }
        let modDate = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        lock.lock()
        if url == lastURL && modDate == lastModDate, let existing = cached {
            lock.unlock()
            return existing
        }
        lock.unlock()

        guard let processed = renderScreenImage(from: url) else {
            lock.lock()
            let existing = cached
            lock.unlock()
            return existing
        }
        let entry = Entry(image: processed, tint: averageTint(of: processed))
        lock.lock()
        cached = entry
        lastURL = url
        lastModDate = modDate
        lock.unlock()
        return entry
    }

    /// Re-checks the Mac's desktop background and notifies the 3D scene if it changed.
    static func refreshIfChanged() {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let url = desktopImageURL() else { return }
            let modDate = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
            lock.lock()
            let previous = cached
            let unchanged = (url == lastURL && modDate == lastModDate && previous != nil)
            lock.unlock()
            guard !unchanged else { return }
            guard let updated = currentImage(), updated.image !== previous?.image else { return }
            DispatchQueue.main.async {
                UserDefaults.standard.set(UUID().uuidString, forKey: DeskWallpaperKeys.token)
                NotificationCenter.default.post(name: Notification.Name("E68SceneNeedsRender"), object: nil)
            }
        }
    }

    /// Aspect-fills any uploaded image into a sharp 16:9 sRGB texture matching the 21.5" monitor panel.
    private static func renderScreenImage(from url: URL) -> CGImage? {
        let srcImage: CGImage
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1920,
        ]
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil) {
            srcImage = cg
        } else if let nsImg = NSImage(contentsOf: url),
                  let cg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            srcImage = cg
        } else {
            return nil
        }
        let srcW = CGFloat(srcImage.width)
        let srcH = CGFloat(srcImage.height)
        guard srcW > 1, srcH > 1 else { return nil }

        let targetW = 1280
        let targetH = 720
        guard let ctx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: targetW * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.interpolationQuality = .high
        let scale = max(CGFloat(targetW) / srcW, CGFloat(targetH) / srcH)
        let drawW = srcW * scale
        let drawH = srcH * scale
        let drawRect = CGRect(
            x: (CGFloat(targetW) - drawW) * 0.5,
            y: (CGFloat(targetH) - drawH) * 0.5,
            width: drawW,
            height: drawH
        )
        ctx.draw(srcImage, in: drawRect)
        return ctx.makeImage()
    }

    /// Samples an average ambient tint so the monitor spill light reflects the custom wallpaper.
    private static func averageTint(of image: CGImage) -> NSColor {
        let sw = 16, sh = 9
        var pixels = [UInt8](repeating: 0, count: sw * sh * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: sw,
            height: sh,
            bitsPerComponent: 8,
            bytesPerRow: sw * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return NSColor(srgbRed: 0.84, green: 0.90, blue: 0.98, alpha: 1)
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: sw, height: sh))
        var rSum = 0, gSum = 0, bSum = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            rSum += Int(pixels[i])
            gSum += Int(pixels[i + 1])
            bSum += Int(pixels[i + 2])
        }
        let count = CGFloat(sw * sh)
        // Lift dark wallpapers into a soft neutral-tinted light so the desk stays well-lit.
        let r = 0.45 + 0.55 * (CGFloat(rSum) / (count * 255.0))
        let g = 0.45 + 0.55 * (CGFloat(gSum) / (count * 255.0))
        let b = 0.45 + 0.55 * (CGFloat(bSum) / (count * 255.0))
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }
}

enum MenuBarSettings {
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            MenuBarKeys.showInMenuBar: true,
            MenuBarKeys.keepRunningInMenuBar: true,
            AmbienceKeys.deskLampOn: true,
            AmbienceKeys.deskLampBrightness: 1.0,
            AmbienceKeys.deskLampColor: DeskLampColor.warm.rawValue,
            AmbienceKeys.deskMood: DeskMood.daylight.rawValue,
            AmbienceKeys.deskScenario: DeskScenario.defaultScenario.rawValue,
            AmbienceKeys.notifyLowBattery: true,
            DeskWallpaperKeys.token: "",
        ])
    }

    static var showInMenuBar: Bool {
        (UserDefaults.standard.object(forKey: MenuBarKeys.showInMenuBar) as? Bool) ?? true
    }

    static var keepRunningInMenuBar: Bool {
        (UserDefaults.standard.object(forKey: MenuBarKeys.keepRunningInMenuBar) as? Bool) ?? true
    }

    static var shouldKeepAliveInMenuBar: Bool {
        showInMenuBar && keepRunningInMenuBar
    }
}
