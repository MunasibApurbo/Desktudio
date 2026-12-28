import AppKit
import CoreGraphics
import ImageIO
import simd

extension DeskTextures {
    // MARK: - ASUS VZ229E Display, Chin & OnePlus 6 Lock Screen

    /// Keep the monitor independent of the user's desktop in shared renders.
    static func asusScreen() -> CGImage { cachedAsusScreen }
    static func makeAsusScreen() -> CGImage {
        // Frame the valley below the sun in the bundled 2048 × 1024 panorama.
        let valley = CGRect(x: 252, y: 286, width: 640, height: 360)
        guard let url = KeyboardScene.resourceURL("Environments/alps_field_2k.hdr"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let panorama = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldAllowFloat: true] as CFDictionary),
              let photo = panorama.cropping(to: valley) else {
            return makeImage(16, 9) { ctx, w, h in
                ctx.setFillColor(gray: 0.04, alpha: 1)
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        return makeImage(photo.width, photo.height) { ctx, w, h in
            ctx.draw(photo, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    /// ASUS monitor chin plate texture with fine brushed dark gunmetal striations, silver ASUS emblem, and right OSD icons.
    static func asusChin() -> CGImage { cachedAsusChin }
    static func makeAsusChin() -> CGImage {
        // Drawn at 2x logical resolution: crisp at desk distance while cutting texture footprint by 4x.
        let w = 2048, h = 128
        return makeImage(w, h) { ctx, fullW, fullH in
            ctx.scaleBy(x: 2, y: 2)
            let W = fullW / 2, H = fullH / 2
            ctx.setFillColor(NSColor(srgbRed: 0.068, green: 0.071, blue: 0.078, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))

            // Crisp horizontal brushed anodized aluminum hairlines (IMG_1869/1870)
            for y in 0..<Int(fullH) {
                let s = hash2D(0, y, 0xA505)
                let lum = 0.048 + CGFloat(s) * 0.046 + ((y & 1) == 0 ? 0.010 : 0.0)
                ctx.setFillColor(NSColor(white: lum, alpha: 0.88).cgColor)
                ctx.fill(CGRect(x: 0, y: CGFloat(y) * 0.5, width: W, height: 0.5))
            }

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont(name: "AvenirNext-HeavyItalic", size: 22) ?? NSFont.boldSystemFont(ofSize: 22),
                .foregroundColor: NSColor(srgbRed: 0.90, green: 0.91, blue: 0.93, alpha: 1),
                .kern: 3.2,
            ]
            let txt = NSAttributedString(string: "ASUS", attributes: attrs)
            txt.draw(at: NSPoint(x: (W - txt.size().width) / 2, y: (H - txt.size().height) / 2))
            NSGraphicsContext.restoreGraphicsState()

            // Six subtle silver-grey OSD indicator icons along the right chin (5 tiny squares + power icon).
            let iconY: CGFloat = 17.0
            let iconColor = NSColor(white: 0.74, alpha: 0.92).cgColor
            ctx.setFillColor(iconColor)
            ctx.setStrokeColor(iconColor)
            ctx.setLineWidth(1.5)
            for idx in 0..<5 {
                let ix = W * 0.715 + CGFloat(idx) * 34.0
                let dotRect = CGRect(x: ix - 2.6, y: iconY - 2.6, width: 5.2, height: 5.2)
                ctx.addPath(CGPath(roundedRect: dotRect, cornerWidth: 1.0, cornerHeight: 1.0, transform: nil))
                ctx.fillPath()
            }
            let pwrX = W * 0.715 + 5.0 * 34.0
            let pwrPath = CGMutablePath()
            pwrPath.addArc(center: CGPoint(x: pwrX, y: iconY), radius: 5.2, startAngle: .pi * 0.72, endAngle: .pi * 0.28, clockwise: true)
            ctx.addPath(pwrPath)
            ctx.strokePath()
            ctx.move(to: CGPoint(x: pwrX, y: iconY + 1.0))
            ctx.addLine(to: CGPoint(x: pwrX, y: iconY + 6.4))
            ctx.strokePath()
        }
    }

    // MARK: - iPad (11th Gen) Liquid Retina Screen

    /// Cached 11-inch landscape iPad screen loaded from `Resources/ipad-screen.jpg`,
    /// falling back to a procedural screen if the resource file is missing.
    static func iPadScreen() -> CGImage { cachedIPadScreen }
    static func makeIPadScreen() -> CGImage {
        if let url = KeyboardScene.resourceURL("ipad-screen.jpg"),
           let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return makeImage(cg.width, cg.height) { ctx, W, H in
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
            }
        }
        let w = 1536, h = 1066
        let logicalW: CGFloat = 1024, logicalH: CGFloat = 711
        return makeImage(w, h) { ctx, pxW, pxH in
            let W = logicalW, H = logicalH
            ctx.saveGState()
            ctx.translateBy(x: 0, y: pxH)
            ctx.scaleBy(x: pxW / logicalW, y: -(pxH / logicalH))

            // Frosted warm charcoal-slate Now Playing backdrop (balanced luminance so it never blooms on the desk)
            let bgGrad = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                colors: [
                    NSColor(srgbRed: 0.255, green: 0.250, blue: 0.258, alpha: 1).cgColor,
                    NSColor(srgbRed: 0.195, green: 0.192, blue: 0.200, alpha: 1).cgColor,
                    NSColor(srgbRed: 0.155, green: 0.152, blue: 0.160, alpha: 1).cgColor,
                ] as CFArray,
                locations: [0.0, 0.55, 1.0]
            )!
            ctx.drawLinearGradient(bgGrad, start: .zero, end: CGPoint(x: W, y: H), options: [])

            // Top iPadOS status bar (subtle clock/date on left, Wi-Fi + battery pill on right)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            let statusAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                .foregroundColor: NSColor(white: 0.90, alpha: 0.92),
            ]
            "9:18 PM  Thu Nov 12".draw(at: NSPoint(x: 22, y: 12), withAttributes: statusAttrs)
            "74".draw(at: NSPoint(x: W - 50, y: 12), withAttributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .bold),
                .foregroundColor: NSColor(white: 0.92, alpha: 0.95),
            ])
            NSGraphicsContext.restoreGraphicsState()

            // Minimal Wi-Fi arcs + battery glyph on top-right
            ctx.setStrokeColor(NSColor(white: 0.90, alpha: 0.88).cgColor)
            ctx.setLineWidth(1.6)
            for (i, r) in [CGFloat(4), 7.5, 11].enumerated() {
                let p = CGMutablePath()
                p.addArc(center: CGPoint(x: W - 72, y: 24), radius: r, startAngle: -.pi * 0.78, endAngle: -.pi * 0.22, clockwise: false)
                ctx.addPath(p)
                ctx.setLineWidth(i == 0 ? 2.0 : 1.5)
                ctx.strokePath()
            }
            let batRect = CGRect(x: W - 54, y: 11, width: 26, height: 14)
            ctx.setStrokeColor(NSColor(white: 0.84, alpha: 0.70).cgColor)
            ctx.setLineWidth(1.3)
            ctx.addPath(CGPath(roundedRect: batRect, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
            ctx.strokePath()
            ctx.setFillColor(NSColor(white: 0.90, alpha: 0.82).cgColor)
            ctx.fill(CGRect(x: batRect.maxX + 1.5, y: batRect.midY - 2.5, width: 2, height: 5))

            // Left: Album artwork card with soft drop shadow & original Twilight Ridge + Vinyl Rings design
            let artRect = CGRect(x: 78, y: 170, width: 374, height: 374)
            let artRadius: CGFloat = 14
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 14), blur: 28, color: NSColor(white: 0, alpha: 0.42).cgColor)
            ctx.setFillColor(NSColor(srgbRed: 0.10, green: 0.11, blue: 0.13, alpha: 1).cgColor)
            ctx.addPath(CGPath(roundedRect: artRect, cornerWidth: artRadius, cornerHeight: artRadius, transform: nil))
            ctx.fillPath()
            ctx.restoreGState()

            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: artRect, cornerWidth: artRadius, cornerHeight: artRadius, transform: nil))
            ctx.clip()

            let skyGrad = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                colors: [
                    NSColor(srgbRed: 0.84, green: 0.83, blue: 0.80, alpha: 1).cgColor,
                    NSColor(srgbRed: 0.54, green: 0.56, blue: 0.59, alpha: 1).cgColor,
                    NSColor(srgbRed: 0.14, green: 0.16, blue: 0.20, alpha: 1).cgColor,
                ] as CFArray,
                locations: [0.0, 0.56, 1.0]
            )!
            ctx.drawLinearGradient(skyGrad, start: CGPoint(x: artRect.midX, y: artRect.minY),
                                   end: CGPoint(x: artRect.midX, y: artRect.maxY), options: [])

            // Soft horizon sun disc + concentric acoustic grooves
            ctx.setFillColor(NSColor(srgbRed: 0.96, green: 0.89, blue: 0.74, alpha: 0.78).cgColor)
            ctx.fillEllipse(in: CGRect(x: artRect.midX - 58, y: artRect.minY + 128, width: 116, height: 116))
            for rIdx in 0..<7 {
                let rad = CGFloat(68 + rIdx * 18)
                ctx.setStrokeColor(NSColor(white: 1.0, alpha: 0.14 - CGFloat(rIdx) * 0.015).cgColor)
                ctx.setLineWidth(1.2)
                ctx.strokeEllipse(in: CGRect(x: artRect.midX - rad, y: artRect.minY + 186 - rad, width: rad * 2, height: rad * 2))
            }

            // Layered dusk mountain ridge silhouette across lower third of artwork
            let ridge1 = CGMutablePath()
            ridge1.move(to: CGPoint(x: artRect.minX, y: artRect.maxY))
            ridge1.addLine(to: CGPoint(x: artRect.minX, y: artRect.minY + 242))
            ridge1.addCurve(to: CGPoint(x: artRect.minX + 180, y: artRect.minY + 216),
                            control1: CGPoint(x: artRect.minX + 64, y: artRect.minY + 218),
                            control2: CGPoint(x: artRect.minX + 122, y: artRect.minY + 240))
            ridge1.addCurve(to: CGPoint(x: artRect.maxX, y: artRect.minY + 234),
                            control1: CGPoint(x: artRect.minX + 248, y: artRect.minY + 190),
                            control2: CGPoint(x: artRect.minX + 314, y: artRect.minY + 244))
            ridge1.addLine(to: CGPoint(x: artRect.maxX, y: artRect.maxY))
            ridge1.closeSubpath()
            ctx.setFillColor(NSColor(srgbRed: 0.17, green: 0.18, blue: 0.21, alpha: 0.92).cgColor)
            ctx.addPath(ridge1)
            ctx.fillPath()

            let ridge2 = CGMutablePath()
            ridge2.move(to: CGPoint(x: artRect.minX, y: artRect.maxY))
            ridge2.addLine(to: CGPoint(x: artRect.minX, y: artRect.minY + 286))
            ridge2.addCurve(to: CGPoint(x: artRect.maxX, y: artRect.minY + 276),
                            control1: CGPoint(x: artRect.minX + 128, y: artRect.minY + 260),
                            control2: CGPoint(x: artRect.minX + 260, y: artRect.minY + 306))
            ridge2.addLine(to: CGPoint(x: artRect.maxX, y: artRect.maxY))
            ridge2.closeSubpath()
            ctx.setFillColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1.0).cgColor)
            ctx.addPath(ridge2)
            ctx.fillPath()

            // Minimal original album typography inside upper sky of artwork
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            let coverStyle = NSMutableParagraphStyle()
            coverStyle.alignment = .center
            "QUIET".draw(in: CGRect(x: artRect.minX + 20, y: artRect.minY + 38, width: artRect.width - 40, height: 40), withAttributes: [
                .font: NSFont.systemFont(ofSize: 28, weight: .light),
                .foregroundColor: NSColor(srgbRed: 0.72, green: 0.58, blue: 0.24, alpha: 0.92),
                .kern: 9.0,
                .paragraphStyle: coverStyle,
            ])
            "HOURS".draw(in: CGRect(x: artRect.minX + 20, y: artRect.minY + 72, width: artRect.width - 40, height: 42), withAttributes: [
                .font: NSFont.systemFont(ofSize: 32, weight: .semibold),
                .foregroundColor: NSColor(srgbRed: 0.68, green: 0.54, blue: 0.20, alpha: 0.95),
                .kern: 10.0,
                .paragraphStyle: coverStyle,
            ])
            "DESKTUDIO  ·  SESSIONS".draw(in: CGRect(x: artRect.minX + 20, y: artRect.maxY - 36, width: artRect.width - 40, height: 20), withAttributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: NSColor(white: 0.78, alpha: 0.76),
                .kern: 3.2,
                .paragraphStyle: coverStyle,
            ])
            NSGraphicsContext.restoreGraphicsState()
            ctx.restoreGState()

            // Right half: Track metadata, action icons, and synced lyric lines
            let textX: CGFloat = 532
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            "Afterglow on Walnut".draw(at: NSPoint(x: textX, y: 74), withAttributes: [
                .font: NSFont.systemFont(ofSize: 19, weight: .semibold),
                .foregroundColor: NSColor(white: 0.94, alpha: 1.0),
            ])
            "E68 Acoustic Collective".draw(at: NSPoint(x: textX, y: 100), withAttributes: [
                .font: NSFont.systemFont(ofSize: 17.5, weight: .regular),
                .foregroundColor: NSColor(white: 0.74, alpha: 0.92),
            ])

            let lyrics: [(text: String, alpha: CGFloat)] = [
                ("Late evening amber light", 0.96),
                ("Spills across the walnut desk", 0.50),
                ("Quiet keys keep steady time", 0.36),
                ("While the copper rain winds down", 0.28),
                ("Until the dawn horizon clears", 0.20),
            ]
            for (idx, line) in lyrics.enumerated() {
                let y = CGFloat(152 + idx * 82)
                line.text.draw(in: CGRect(x: textX, y: y, width: 410, height: 74), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 31, weight: .bold),
                    .foregroundColor: NSColor(white: 0.96, alpha: line.alpha),
                ])
            }
            NSGraphicsContext.restoreGraphicsState()

            // Top-right favorite star + more menu dots
            ctx.setStrokeColor(NSColor(white: 0.88, alpha: 0.84).cgColor)
            ctx.setLineWidth(1.6)
            let starCenter = CGPoint(x: W - 114, y: 92)
            let star = CGMutablePath()
            for k in 0..<10 {
                let a = -.pi / 2 + CGFloat(k) * .pi / 5
                let r: CGFloat = (k % 2 == 0) ? 11.5 : 4.8
                let pt = CGPoint(x: starCenter.x + cos(a) * r, y: starCenter.y + sin(a) * r)
                if k == 0 { star.move(to: pt) } else { star.addLine(to: pt) }
            }
            star.closeSubpath()
            ctx.addPath(star)
            ctx.strokePath()

            ctx.setFillColor(NSColor(white: 0.88, alpha: 0.84).cgColor)
            for d in 0..<3 {
                ctx.fillEllipse(in: CGRect(x: W - 76 + CGFloat(d) * 9, y: 90, width: 4, height: 4))
            }

            // Bottom frosted player icons: lyrics pill, AirPlay arcs, queue lines
            ctx.setFillColor(NSColor(white: 1.0, alpha: 0.16).cgColor)
            ctx.fillEllipse(in: CGRect(x: 540 - 20, y: 634 - 20, width: 40, height: 40))
            ctx.setStrokeColor(NSColor(white: 0.94, alpha: 0.90).cgColor)
            ctx.setLineWidth(1.6)
            ctx.addPath(CGPath(roundedRect: CGRect(x: 530, y: 625, width: 20, height: 15), cornerWidth: 4, cornerHeight: 4, transform: nil))
            ctx.strokePath()

            for r in [CGFloat(5), 9, 13] {
                let p = CGMutablePath()
                p.addArc(center: CGPoint(x: 750, y: 636), radius: r, startAngle: -.pi * 1.15, endAngle: .pi * 0.15, clockwise: false)
                ctx.addPath(p)
                ctx.strokePath()
            }
            for lineIdx in 0..<3 {
                let ly = 626 + CGFloat(lineIdx) * 6
                ctx.move(to: CGPoint(x: 942, y: ly))
                ctx.addLine(to: CGPoint(x: 964, y: ly))
                ctx.strokePath()
            }

            ctx.restoreGState()
        }
    }
}
