import Accelerate
import AppKit
import Darwin
import ImageIO
import simd

/// Photographed skies. A scenario that has one is lit and backed by a real 360-degree HDR photograph
/// instead of a generated sky and generated terrain: the photo is what the camera sees behind the desk,
/// what glossy surfaces reflect, and where all the daylight comes from.
enum DeskPhotoSky {

    /// Compact packed RG11B10Float panorama (4 B/px vs 8 B/px half4) ready for direct Metal upload without `CGImage` round-trips.
    final class HalfImage {
        let width: Int
        let height: Int
        let pixels: Data
        let isRG11B10: Bool
        let fingerprint: UInt64

        init(width: Int, height: Int, pixels: Data, isRG11B10: Bool = false, fingerprint: UInt64) {
            self.width = width
            self.height = height
            self.pixels = pixels
            self.isRG11B10 = isRG11B10
            self.fingerprint = fingerprint
        }

        /// Wraps pixels in a `CGImage` only for the SceneKit fallback path.
        func makeCGImage() -> CGImage? {
            let halfData: Data
            if isRG11B10 {
                let count = width * height
                var expanded = Data(count: count * 8)
                pixels.withUnsafeBytes { srcRaw in
                    expanded.withUnsafeMutableBytes { dstRaw in
                        guard let src = srcRaw.bindMemory(to: UInt32.self).baseAddress,
                              let dst = dstRaw.bindMemory(to: UInt16.self).baseAddress else { return }
                        for i in 0..<count {
                            let p = src[i]
                            let f11R = UInt16(p & 0x7FF)
                            let f11G = UInt16((p >> 11) & 0x7FF)
                            let f10B = UInt16((p >> 22) & 0x3FF)
                            dst[i * 4] = f11R << 4
                            dst[i * 4 + 1] = f11G << 4
                            dst[i * 4 + 2] = f10B << 5
                            dst[i * 4 + 3] = 0x3C00
                        }
                    }
                }
                halfData = expanded
            } else {
                halfData = pixels
            }
            guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
                  let provider = CGDataProvider(data: halfData as CFData) else { return nil }
            let info = CGBitmapInfo.floatComponents.rawValue
                | CGImageByteOrderInfo.order16Host.rawValue
                | CGImageAlphaInfo.premultipliedLast.rawValue
            return CGImage(
                width: width,
                height: height,
                bitsPerComponent: 16,
                bitsPerPixel: 64,
                bytesPerRow: width * 8,
                space: space,
                bitmapInfo: CGBitmapInfo(rawValue: info),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
            )
        }
    }

    @inline(__always)
    static func packRG11B10(_ rgb: SIMD3<Float>) -> UInt32 {
        @inline(__always) func toF11(_ v: Float) -> UInt32 {
            let h = Int(Float16(max(0, v)).bitPattern)
            if h <= 0 || (h & 0x8000) != 0 { return 0 }
            if h >= 0x7BE0 { return 0x7BF }
            return UInt32((h + ((h >> 4) & 1) + 7) >> 4)
        }
        @inline(__always) func toF10(_ v: Float) -> UInt32 {
            let h = Int(Float16(max(0, v)).bitPattern)
            if h <= 0 || (h & 0x8000) != 0 { return 0 }
            if h >= 0x7BD0 { return 0x3DF }
            return UInt32((h + ((h >> 5) & 1) + 15) >> 5)
        }
        return toF11(rgb.x) | (toF11(rgb.y) << 11) | (toF10(rgb.z) << 22)
    }

    struct Photo {
        /// Equirectangular linear HDR image (u = azimuth, v = elevation) in half-float RGBA, scaled to scene
        /// exposure, with the sun's disc taken out when the sun is handled as the key light.
        let environment: HalfImage
        /// Unit vector toward the sun, when the photo has one bright enough to cast shadows.
        let sunDirection: SIMD3<Float>?
        /// Linear RGB light on a surface facing the sun, in scene exposure.
        let sunIrradiance: SIMD3<Float>
        /// Brightness of a level white surface under this sky with nothing in the way (scene exposure).
        /// The ground is drawn from the photo and darkened by how far the stored light falls below this.
        let whiteLevel: Float
        /// Average colour of the photographed ground as a surface colour, for the light it bounces upward.
        let groundAlbedo: SIMD3<Float>
    }

    private struct Asset: Equatable {
        let file: String
        /// Brightness a white surface facing straight up should have under this sky (scene exposure).
        let whiteLevel: Float
        /// Night panoramas contain lamps, not a sun; those stay in the picture and are not turned into a key light.
        let findSun: Bool
        /// Turns the panorama about the vertical axis (fraction of a full turn) so its best view sits
        /// behind the monitor and the sun falls across the desk instead of straight into the camera.
        var turn: Float = 0
        var sunbeamGrade = false
    }

    private static func asset(scenario: DeskScenario, mood: DeskMood) -> Asset? {
        let night = mood == .midnight
        switch scenario {
        case .swissAlps:
            return night ? Asset(file: "moonlit_golf_2k.hdr", whiteLevel: 0.38, findSun: true, turn: 0.30)
                         : Asset(file: "alps_field_2k.hdr", whiteLevel: 1.55, findSun: true, turn: 0.38)
        case .winter:
            return night ? Asset(file: "winter_evening_2k.hdr", whiteLevel: 0.11, findSun: false, turn: -0.05)
                         : Asset(file: "snowy_park_01_2k.hdr", whiteLevel: 1.25, findSun: true, turn: -0.35)
        case .nature:
            return night ? Asset(file: "dikhololo_night_2k.hdr", whiteLevel: 0.15, findSun: false, sunbeamGrade: true)
                         : Asset(file: "umhlanga_sunrise_2k.hdr", whiteLevel: 1.22, findSun: true, turn: -0.18, sunbeamGrade: true)
        case .blossom:
            return night ? Asset(file: "moonless_golf_2k.hdr", whiteLevel: 0.26, findSun: false)
                         : Asset(file: "symmetrical_garden_02_2k.hdr", whiteLevel: 1.55, findSun: true, turn: -0.32)
        case .ocean:
            return night ? Asset(file: "umhlanga_sunrise_2k.hdr", whiteLevel: 0.24, findSun: false, turn: -0.32)
                         : Asset(file: "spiaggia_di_mondello_2k.hdr", whiteLevel: 1.60, findSun: true, turn: 0.54)
        case .canyon:
            return night ? Asset(file: "rogland_clear_night_2k.hdr", whiteLevel: 0.20, findSun: false)
                         : Asset(file: "goegap_2k.hdr", whiteLevel: 1.78, findSun: true, turn: 0.30)
        case .cyberpunk:
            return night ? Asset(file: "shanghai_bund_2k.hdr", whiteLevel: 0.20, findSun: false, turn: -0.08)
                         : Asset(file: "the_sky_is_on_fire_2k.hdr", whiteLevel: 1.05, findSun: true, turn: 0.12)
        case .room:
            return nil
        }
    }

    // Only the photo in use is kept: each is a multi-megabyte float image.
    private static var cached: (asset: Asset, photo: Photo)?

    static func clearCache() {
        cached = nil
    }

    static func photo(scenario: DeskScenario, mood: DeskMood) -> Photo? {
        guard let asset = asset(scenario: scenario, mood: mood) else {
            cached = nil
            return nil
        }
        if let cached, cached.asset == asset { return cached.photo }
        // Free the previous world's panorama pixels before decoding the next multi-megabyte HDR image.
        cached = nil
        guard let url = KeyboardScene.resourceURL("Environments/\(asset.file)"),
              let built = autoreleasepool(invoking: { load(url, asset: asset) }) else { return nil }
        cached = (asset, built)
        return built
    }

    private static func load(_ url: URL, asset: Asset) -> Photo? {
        guard let decodedResult = decodeRadianceRGBE(url: url, turn: asset.turn)
            ?? decodeViaImageIO(url: url, turn: asset.turn) else { return nil }
        let w = decodedResult.width, h = decodedResult.height
        let rawPtr = decodedResult.mapping
        let byteCount = decodedResult.byteCount
        defer { _ = munmap(rawPtr, byteCount) }
        let pxBase = rawPtr.assumingMemoryBound(to: Float.self)
        let px = UnsafeMutableBufferPointer(start: pxBase, count: w * h * 4)

        // Row 0 is the zenith. Each pixel covers a patch of sky that shrinks toward the poles.
        let halfH = h / 2
        var cosEl = [Float](repeating: 0, count: halfH)
        var sinEl = [Float](repeating: 0, count: halfH)
        for row in 0..<halfH {
            let el = (0.5 - (Float(row) + 0.5) / Float(h)) * .pi
            cosEl[row] = cos(el)
            sinEl[row] = sin(el)
        }
        let pixelAngle = (Float.pi / Float(h)) * (2 * Float.pi / Float(w))

        @inline(__always) func luminance(_ i: Int) -> Float { 0.2126 * px[i] + 0.7152 * px[i + 1] + 0.0722 * px[i + 2] }

        // Average brightness of the sky dome, to tell the sun apart from bright cloud.
        var skySum: Float = 0, skyWeight: Float = 0
        for row in 0..<halfH {
            let weight = cosEl[row]
            var rowSum: Float = 0
            let rowBase = row * w * 4
            for col in 0..<w { rowSum += min(luminance(rowBase + col * 4), 50) }
            skySum += rowSum * weight
            skyWeight += Float(w) * weight
        }
        let skyMean = skySum / max(skyWeight, 1)

        // The sun: everything far brighter than the sky around it. Its light is moved out of the image and
        // into a key light, which gives sharp shadows the blurred image could not.
        let cap = max(skyMean * 24, 4)
        var sunVector = SIMD3<Float>(repeating: 0)
        var sunLight = SIMD3<Float>(repeating: 0)
        // Integrate diffuse sky light while extracting the sun, avoiding another hemisphere scan.
        var skyWhite: Float = 0
        for row in 0..<halfH {
            let cEl = cosEl[row]
            let sEl = sinEl[row]
            let dOmega = pixelAngle * cEl
            let rowBase = row * w * 4
            var rowSum: Float = 0
            for col in 0..<w {
                let i = rowBase + col * 4
                let lum = luminance(i)
                guard asset.findSun && lum > cap else {
                    rowSum += min(lum, cap)
                    continue
                }
                let keep = cap / lum
                let excess = SIMD3<Float>(px[i], px[i + 1], px[i + 2]) * (1 - keep) * dOmega
                let az = ((Float(col) + 0.5) / Float(w) - 0.5) * 2 * .pi
                sunVector += SIMD3<Float>(sin(az) * cEl, sEl, -cos(az) * cEl) * (0.2126 * excess.x + 0.7152 * excess.y + 0.0722 * excess.z)
                sunLight += excess
                px[i] *= keep; px[i + 1] *= keep; px[i + 2] *= keep
                rowSum += min(luminance(i), cap)
            }
            skyWhite += rowSum * sEl * cEl * pixelAngle
        }
        skyWhite /= .pi
        let sunWhite = (0.2126 * sunLight.x + 0.7152 * sunLight.y + 0.0722 * sunLight.z) * max(simd_normalize(sunVector + SIMD3<Float>(0, 1e-6, 0)).y, 0) / .pi
        let hasSun = asset.findSun && sunWhite > skyWhite * 0.25
        let scale = asset.whiteLevel / max(skyWhite + (hasSun ? sunWhite : 0), 1e-4)

        let limit = SIMD3<Float>(repeating: 60)
        var packed = Data(count: w * h * 4)
        px.withMemoryRebound(to: SIMD4<Float>.self) { pixels in
            packed.withUnsafeMutableBytes { dstRaw in
                guard let dst = dstRaw.bindMemory(to: UInt32.self).baseAddress else { return }
                for i in pixels.indices {
                    let pixel = pixels[i]
                    var rgb = simd_clamp(SIMD3(pixel.x, pixel.y, pixel.z) * scale, .zero, limit)
                    if asset.sunbeamGrade {
                        let lum = 0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z
                        let t = lum / (lum + asset.whiteLevel * 0.62)
                        let tint = SIMD3<Float>(0.51, 0.87, 0.58) + SIMD3<Float>(0.63, 0.24, 0.015) * t
                        rgb = simd_min((rgb * 0.73 + SIMD3<Float>(repeating: lum * 0.27)) * tint * (0.62 + 0.53 * t), limit)
                    }
                    pixels[i] = SIMD4(rgb, 1)
                    dst[i] = Self.packRG11B10(rgb)
                }
            }
        }

        // The ground's own colour: the band of the photo looking down at the ground around the tripod,
        // divided by the light that fell on it.
        var groundSum = SIMD3<Float>(repeating: 0)
        var groundCount: Float = 0
        for row in stride(from: Int(Float(h) * 0.62), to: Int(Float(h) * 0.86), by: 4) {
            for col in stride(from: 0, to: w, by: 8) {
                let i = (row * w + col) * 4
                groundSum += SIMD3<Float>(px[i], px[i + 1], px[i + 2])
                groundCount += 1
            }
        }
        let groundAlbedo = simd_clamp(groundSum / max(groundCount, 1) / max(asset.whiteLevel, 1e-3),
                                      SIMD3<Float>(repeating: 0.03), SIMD3<Float>(repeating: 0.85))

        let fingerprint = computeFingerprint(px: px, width: w, height: h)
        let environment = HalfImage(width: w, height: h, pixels: packed, isRG11B10: true, fingerprint: fingerprint)
        if E68Perf.enabled {
            E68Perf.logLine(String(format: "photo sky %@: %dx%d, sky white %.3f, sun white %.3f (%@), scale %.3f",
                                   asset.file, w, h, skyWhite, sunWhite, hasSun ? "key light" : "left in the image", scale))
        }
        return Photo(environment: environment,
                     sunDirection: hasSun ? simd_normalize(sunVector) : nil,
                     sunIrradiance: hasSun ? sunLight * scale : .zero,
                     whiteLevel: asset.whiteLevel,
                     groundAlbedo: groundAlbedo)
    }

    private struct DecodedBuffer {
        let width: Int
        let height: Int
        let mapping: UnsafeMutableRawPointer
        let byteCount: Int
    }

    /// Parses standard Radiance 32-bit RLE RGBE `.hdr` files directly into anonymous `mmap` memory,
    /// avoiding ImageIO's ~32 MB internal retained decode cache per sky.
    private static func decodeRadianceRGBE(url: URL, turn: Float) -> DecodedBuffer? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count > 32 else { return nil }
        return data.withUnsafeBytes { rawBuf -> DecodedBuffer? in
            guard let src = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return nil }
            let total = rawBuf.count
            // Locate blank line ending the ASCII header.
            var pos = 0
            var headerEnd = -1
            while pos + 1 < total {
                if src[pos] == 0x0A && src[pos + 1] == 0x0A {
                    headerEnd = pos + 2
                    break
                }
                if pos + 3 < total && src[pos] == 0x0D && src[pos + 1] == 0x0A && src[pos + 2] == 0x0D && src[pos + 3] == 0x0A {
                    headerEnd = pos + 4
                    break
                }
                pos += 1
            }
            guard headerEnd > 0, headerEnd < total else { return nil }
            let header = String(decoding: UnsafeBufferPointer(start: src, count: headerEnd), as: UTF8.self)
            guard header.contains("FORMAT=32-bit_rle_rgbe") else { return nil }

            // Parse resolution line: "-Y <h> +X <w>"
            var resEnd = headerEnd
            while resEnd < total && src[resEnd] != 0x0A { resEnd += 1 }
            guard resEnd < total else { return nil }
            let resLine = String(decoding: UnsafeBufferPointer(start: src + headerEnd, count: resEnd - headerEnd), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = resLine.split(separator: " ")
            guard parts.count == 4, parts[0] == "-Y", parts[2] == "+X",
                  let h = Int(parts[1]), let w = Int(parts[3]), w > 0, h > 0, w < 32768 else { return nil }
            pos = resEnd + 1

            let floatCount = w * h * 4
            let byteCount = floatCount * MemoryLayout<Float>.stride
            let rawMap = mmap(nil, byteCount, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0)
            guard rawMap != MAP_FAILED, let rawPtr = rawMap else { return nil }
            let pxBase = rawPtr.assumingMemoryBound(to: Float.self)
            var ok = false
            defer { if !ok { _ = munmap(rawPtr, byteCount) } }

            var expLUT = [Float](repeating: 0, count: 256)
            for e in 1..<256 { expLUT[e] = exp2f(Float(e) - 136.0) }
            let shift = ((Int((turn * Float(w)).rounded()) % w) + w) % w
            var scanline = [UInt8](repeating: 0, count: w * 4)

            scanline.withUnsafeMutableBufferPointer { slBuf in
                guard let sl = slBuf.baseAddress else { return }
                for y in 0..<h {
                    guard pos + 4 <= total else { return }
                    let rle = src[pos] == 2 && src[pos + 1] == 2 && (src[pos + 2] & 0x80) == 0
                        && ((Int(src[pos + 2]) << 8) | Int(src[pos + 3])) == w
                    if rle {
                        pos += 4
                        for ch in 0..<4 {
                            let chBase = ch * w
                            var x = 0
                            while x < w {
                                guard pos < total else { return }
                                let code = Int(src[pos]); pos += 1
                                if code > 128 {
                                    let run = code - 128
                                    guard pos < total, x + run <= w else { return }
                                    let val = src[pos]; pos += 1
                                    memset(sl + chBase + x, Int32(val), run)
                                    x += run
                                } else if code > 0 {
                                    guard pos + code <= total, x + code <= w else { return }
                                    memcpy(sl + chBase + x, src + pos, code)
                                    pos += code
                                    x += code
                                } else {
                                    return
                                }
                            }
                        }
                        let rowOut = pxBase + y * w * 4
                        for x in 0..<w {
                            let e = Int(sl[3 * w + x])
                            var dstX = x + shift
                            if dstX >= w { dstX -= w }
                            let o = rowOut + dstX * 4
                            if e == 0 {
                                o[0] = 0; o[1] = 0; o[2] = 0; o[3] = 1
                            } else {
                                let s = expLUT[e]
                                o[0] = Float(sl[x]) * s
                                o[1] = Float(sl[w + x]) * s
                                o[2] = Float(sl[2 * w + x]) * s
                                o[3] = 1
                            }
                        }
                    } else {
                        guard pos + w * 4 <= total else { return }
                        let rowOut = pxBase + y * w * 4
                        for x in 0..<w {
                            let si = pos + x * 4
                            let e = Int(src[si + 3])
                            var dstX = x + shift
                            if dstX >= w { dstX -= w }
                            let o = rowOut + dstX * 4
                            if e == 0 {
                                o[0] = 0; o[1] = 0; o[2] = 0; o[3] = 1
                            } else {
                                let s = expLUT[e]
                                o[0] = Float(src[si]) * s
                                o[1] = Float(src[si + 1]) * s
                                o[2] = Float(src[si + 2]) * s
                                o[3] = 1
                            }
                        }
                        pos += w * 4
                    }
                }
                ok = true
            }
            guard ok else { return nil }
            return DecodedBuffer(width: w, height: h, mapping: rawPtr, byteCount: byteCount)
        }
    }

    private static func decodeViaImageIO(url: URL, turn: Float) -> DecodedBuffer? {
        let noCacheOpts = [kCGImageSourceShouldAllowFloat: true, kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateImageAtIndex(source, 0, noCacheOpts) else { return nil }
        let w = image.width, h = image.height
        let byteCount = w * h * 4 * MemoryLayout<Float>.stride
        let rawMap = mmap(nil, byteCount, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0)
        guard rawMap != MAP_FAILED, let rawPtr = rawMap else { return nil }
        let pxBase = rawPtr.assumingMemoryBound(to: Float.self)
        let info = CGBitmapInfo.floatComponents.rawValue | CGImageByteOrderInfo.order32Host.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        let decoded: Bool = {
            guard let ctx = CGContext(data: rawPtr, width: w, height: h, bitsPerComponent: 32,
                                      bytesPerRow: w * 16, space: space, bitmapInfo: info) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }()
        guard decoded else {
            _ = munmap(rawPtr, byteCount)
            return nil
        }
        let shift = ((Int((turn * Float(w)).rounded()) % w) + w) % w
        if shift != 0 {
            let rowFloats = w * 4
            let tailFloats = shift * 4
            let headFloats = (w - shift) * 4
            var scratch = [Float](repeating: 0, count: tailFloats)
            scratch.withUnsafeMutableBufferPointer { tmpBuf in
                guard let tmp = tmpBuf.baseAddress else { return }
                let floatSize = MemoryLayout<Float>.stride
                for y in 0..<h {
                    let row = pxBase + y * rowFloats
                    memcpy(tmp, row + headFloats, tailFloats * floatSize)
                    memmove(row + tailFloats, row, headFloats * floatSize)
                    memcpy(row, tmp, tailFloats * floatSize)
                }
            }
        }
        return DecodedBuffer(width: w, height: h, mapping: rawPtr, byteCount: byteCount)
    }

    private static func computeFingerprint(px: UnsafeMutableBufferPointer<Float>, width w: Int, height h: Int) -> UInt64 {
        let gw = 32, gh = 16
        var hash: UInt64 = 0xcbf29ce484222325 ^ UInt64(w) ^ (UInt64(h) << 20)
        guard let base = px.baseAddress else { return hash }
        for gy in 0..<gh {
            let y0 = (gy * h) / gh
            let y1 = max(y0 + 1, ((gy + 1) * h) / gh)
            for gx in 0..<gw {
                let x0 = (gx * w) / gw
                let x1 = max(x0 + 1, ((gx + 1) * w) / gw)
                var sum = SIMD4<Float>.zero
                let count = Float((y1 - y0) * (x1 - x0))
                for y in y0..<y1 {
                    let row = base + y * w * 4
                    for x in x0..<x1 {
                        let p = row + x * 4
                        sum += SIMD4(p[0], p[1], p[2], p[3])
                    }
                }
                let inv = 1.0 / count
                for channel in 0..<4 {
                    let v = sum[channel] * inv
                    hash = (hash ^ UInt64((v * 512).rounded().bitPattern)) &* 0x100000001b3
                }
            }
        }
        return hash
    }
}
