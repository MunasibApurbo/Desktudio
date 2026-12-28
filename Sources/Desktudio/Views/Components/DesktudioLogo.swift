import AppKit

/// Shared by the menu bar, Settings and the app bundle's icon generator.
enum DesktudioLogo {
    static let olive = NSColor(srgbRed: 39.0 / 255, green: 60.0 / 255, blue: 35.0 / 255, alpha: 1)
    static let citron = NSColor(srgbRed: 239.0 / 255, green: 242.0 / 255, blue: 139.0 / 255, alpha: 1)

    enum Style { case light, dark, mask, menu }
    static let menuIcon: NSImage = {
        let image = icon(.menu, points: 18)
        image.isTemplate = true
        return image
    }()

    static let lightSettingsIcon = icon(.light, points: 44)
    static let darkSettingsIcon = icon(.dark, points: 44)

    private static func icon(_ style: Style, points: Int) -> NSImage {
        let size = NSSize(width: points, height: points)
        let image = NSImage(size: size)
        for scale in [1, 2] {
            if let rep = bitmap(pixels: points * scale, style: style) {
                rep.size = size
                image.addRepresentation(rep)
            }
        }
        return image
    }

    static func bitmap(pixels: Int, style: Style) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        let scale = CGFloat(pixels) / 1024
        context.cgContext.scaleBy(x: scale, y: scale)
        draw(style, in: context.cgContext)
        return rep
    }

    private static func draw(_ style: Style, in context: CGContext) {
        if style == .menu {
            // Fit the 528 × 532 mark into 16 points with a two-point gap at 1x and 2x.
            context.translateBy(x: 512, y: 512)
            context.scaleBy(x: 1024.0 / (18 * 33), y: 1024.0 / (18 * 33))
            context.translateBy(x: -524, y: -522)
            NSColor.black.setFill()
        } else if style == .mask {
            // Icon Composer supplies the tile and its padding. Export just the mark.
            context.scaleBy(x: 1024.0 / 824, y: 1024.0 / 824)
            context.translateBy(x: -100, y: -100)
            NSColor.white.setFill()
        } else {
            let background = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                          xRadius: 186, yRadius: 186)
            (style == .dark ? olive : citron).setFill()
            background.fill()
            (style == .dark ? citron : olive).setFill()
        }

        // The gap between the sun and its light is the desktop.
        let sun = NSBezierPath()
        sun.appendArc(withCenter: NSPoint(x: 560, y: 558), radius: 228,
                      startAngle: 0, endAngle: 180)
        sun.close()
        sun.fill()

        let beam = NSBezierPath()
        beam.move(to: NSPoint(x: 446, y: 486))
        beam.line(to: NSPoint(x: 674, y: 486))
        beam.line(to: NSPoint(x: 488, y: 254))
        beam.line(to: NSPoint(x: 260, y: 254))
        beam.close()
        beam.fill()
    }
}
