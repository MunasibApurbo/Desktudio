import SceneKit
import AppKit
import simd

/// Procedural 3D model of the **DS21** programmable numpad / macropad (17 keys + 4 fluted rotary knobs,
/// rear USB-C + dual USB-A pass-through ports, stepped two-piece 3D-printed wedge chassis, red MX switches),
/// styled to match Desktudio's monochrome cool-white & jet-black Panda theme.
///
/// Coordinates (local frame, 1u = 19.05 mm):
///   +X right, +Y up (perpendicular to the tilted PCB/plate plane), +Z toward the user.
///   Placed southpaw at `x = -12.6, z = -0.38` on the Ukiru desk mat, mirroring the MCHOSE G7 (`+12.6`)
///   with the front chin aligned flush with the E-68 PRO (`z = +3.06`).
enum DS21Model {
    // MARK: - World Placement & Chassis Dimensions (1u = 19.05 mm)

    static let worldCenter = SIMD3<Float>(-12.60, 0, -0.38)
    static let tiltRad: Float = 6.5 * .pi / 180.0
    static let bodyPosYOffset: Float = 0.44    // local origin Y above matTopY; matches E-68 PRO front chin height (~1.09u)
    static let footHeight: Float = 0.045       // ~0.85 mm low silicone feet

    // Outer shell footprint: 4u key grid + 0.28u side walls; 5u key rows + raised rear knob deck.
    static let xMin: Float = -2.28
    static let xMax: Float =  2.28
    static let zMin: Float = -3.44             // rear wall (behind 4 knobs)
    static let zMax: Float =  3.44             // front chin (aligns world z with E-68 PRO front at +3.06)
    static let cornerRadius: Float = 0.24

    // Recessed 4×5 keywell bounds (1u = 19.05 mm).
    static let wellXMin: Float = -2.04
    static let wellXMax: Float =  2.04
    static let wellZMin: Float = -1.86
    static let wellZMax: Float =  3.18
    static let plateY: Float = 0.56
    static let capBaseY: Float = 0.72
    static let topLipY: Float = 1.05           // outer upper bezel rim around keywell & knob deck
    static let knobDeckY: Float = 1.05         // raised flat deck under the 4 encoders
    static let knobCenterZ: Float = -2.64
    static let knobXs: [Float] = [-1.52, -0.51, 0.51, 1.52]

    /// Local Y of the flat bottom shell surface at a given local Z so world Y rests level on rubber feet.
    static func bottomY(atZ z: Float) -> Float {
        let dyWorld = footHeight - bodyPosYOffset
        return (dyWorld + z * sin(tiltRad)) / cos(tiltRad)
    }

    /// World Y of a point on the flat bottom shell at local `(0, y, z)` (helper for seam heights).
    private static func localY(atWorldYAboveMat wy: Float, z: Float) -> Float {
        let dyWorld = wy - bodyPosYOffset
        return (dyWorld + z * sin(tiltRad)) / cos(tiltRad)
    }

    /// Signature DS21 stepped parting seam between lower base and upper lid (matched to side-profile photo):
    /// low and parallel to the desk along the front key section, kinking diagonally upward behind the keywell,
    /// then running straight back high above the rear USB-C and dual USB-A ports.
    static func seamY(atZ z: Float) -> Float {
        let frontWorldY: Float = 0.26
        let rearWorldY: Float = 1.00
        // Crisp angled ramp across z = -0.58 (front kink) to z = -1.62 (rear knob deck corner).
        let u = min(max((-0.58 - z) / 1.04, 0), 1)
        let s = u * u * (3 - 2 * u)
        return localY(atWorldYAboveMat: frontWorldY + (rearWorldY - frontWorldY) * s, z: z)
    }

    /// Live handles enabling interactive clicking, layer legend swaps, key press animation,
    /// knob rotation, and real RGB Matrix plate glow updates.
    struct Rig {
        let rootNode: SCNNode
        var capNodes: [Int: SCNNode] = [:]
        var sideMaterials: [Int: SCNMaterial] = [:]
        var topMaterials: [Int: SCNMaterial] = [:]
        var topSizes: [Int: SIMD2<Float>] = [:]
        var isTallKey: [Int: Bool] = [:]
        var restY: [Int: Float] = [:]
        var knobNodes: [Int: SCNNode] = [:]
        var knobMaterials: [Int: SCNMaterial] = [:]
        var plateMaterial: SCNMaterial
    }

    // MARK: - Build Entry Point

    @discardableResult
    static func build(into root: SCNNode) -> Rig {
        let matY = DeskRoomAndMat.matTopY

        // Soft ambient-occlusion shadow decal beneath the tilted DS21 chassis on the Ukiru mat.
        DeskRoomAndMat.addContactShadow(
            at: SIMD3(worldCenter.x, matY + 0.004, worldCenter.z + 0.05),
            radiusX: 2.75,
            radiusZ: 3.92,
            opacity: 0.42,
            into: root
        )

        let group = SCNNode()
        group.name = "prop.ds21"
        group.eulerAngles.x = CGFloat(tiltRad)
        group.simdPosition = SIMD3(worldCenter.x, matY + bodyPosYOffset, worldCenter.z)
        root.addChildNode(group)

        // Subtle cool-white / faint FDM micro-grain material matching the E-68 PRO electrophoresis white chassis.
        let microNormal = DeskTextures.pbtMicroNormal()
        let caseWhite = SCNMaterial()
        caseWhite.lightingModel = .physicallyBased
        caseWhite.diffuse.contents = NSColor(srgbRed: 0.872, green: 0.872, blue: 0.868, alpha: 1)
        caseWhite.metalness.contents = 0.04
        caseWhite.roughness.contents = 0.36
        caseWhite.clearCoat.contents = 0.14
        caseWhite.clearCoatRoughness.contents = 0.28
        caseWhite.normal.contents = microNormal
        caseWhite.normal.wrapS = .repeat
        caseWhite.normal.wrapT = .repeat
        caseWhite.normal.contentsTransform = SCNMatrix4MakeScale(4, 5, 1)
        caseWhite.normal.intensity = 0.032
        caseWhite.isDoubleSided = true

        // Subtle 3D-printed layer-line normal map for the side walls (kept very delicate per AGENTS.md).
        let sideWhite = caseWhite.copy() as? SCNMaterial ?? caseWhite
        sideWhite.normal.contents = makeLayerLineNormal()
        sideWhite.normal.wrapS = .repeat
        sideWhite.normal.wrapT = .repeat
        sideWhite.normal.contentsTransform = SCNMatrix4MakeScale(1, 2.2, 1)
        sideWhite.normal.intensity = 0.028

        let seamDark = plastic(NSColor(srgbRed: 0.38, green: 0.39, blue: 0.41, alpha: 1), roughness: 0.72)
        let knobWhite = plastic(NSColor(srgbRed: 0.876, green: 0.876, blue: 0.872, alpha: 1), roughness: 0.30, metalness: 0.04, coat: 0.22)
        knobWhite.normal.contents = microNormal
        knobWhite.normal.wrapS = .repeat
        knobWhite.normal.wrapT = .repeat
        knobWhite.normal.contentsTransform = SCNMatrix4MakeScale(2, 2, 1)
        knobWhite.normal.intensity = 0.03

        // 1. Two-piece stepped wedge chassis + inner keywell + rear screw bosses + silicone feet.
        buildChassis(into: group, topMat: caseWhite, sideMat: sideWhite, seamMat: seamDark)
        buildRubberFeet(into: group)

        // 2. White frosted switch plate + subtle cool-blue/cyan bounce glow matching E-68 PRO's default hue.
        let plateMat = buildPlateAndGlow(into: group)
        var rig = Rig(rootNode: group, plateMaterial: plateMat)

        // 3. 17 sculpted Cherry-profile numpad keycaps (all white per owner preference)
        //    plus visible MX Red switch housings/cross-stems underneath.
        buildKeysAndSwitches(into: group, microNormal: microNormal, rig: &rig)

        // 4. 4 fluted/knurled DS21 rotary encoders across the raised top deck (all crisp cool-white, no top ticks).
        buildKnobs(into: group, whiteMat: knobWhite, rig: &rig)

        // 5. Rear hardware I/O bay (center USB-C + flanking brass-contact USB-A ports).
        buildRearPorts(into: group)

        // 6. Matching satin off-white USB-C cable seated into the rear center port, routed cleanly off the mat.
        buildRearCable(into: root)
        return rig
    }

    // MARK: - Materials & Texture Helpers

    private static func plastic(
        _ color: NSColor,
        roughness: CGFloat,
        metalness: CGFloat = 0.0,
        coat: CGFloat = 0.0,
        coatRoughness: CGFloat = 0.22
    ) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.roughness.contents = roughness
        m.metalness.contents = metalness
        if coat > 0 {
            m.clearCoat.contents = coat
            m.clearCoatRoughness.contents = coatRoughness
        }
        return m
    }

    /// Very subtle horizontal FDM layer-line normal map so the 3D-printed shell catches crisp soft sheen
    /// without ever looking like rough sandpaper under low light.
    private static func makeLayerLineNormal() -> CGImage {
        let w = 64, h = 256
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let phase = Float(y) / Float(h) * 2 * .pi * 24.0
            let ny = sin(phase) * 0.22
            let nz = sqrt(max(0.01, 1 - ny * ny))
            let gy = UInt8(min(max(Int(((ny * 0.5 + 0.5) * 255).rounded()), 0), 255))
            let bz = UInt8(min(max(Int(((nz * 0.5 + 0.5) * 255).rounded()), 0), 255))
            for x in 0..<w {
                let i = (y * w + x) * 4
                pixels[i] = 128
                pixels[i + 1] = gy
                pixels[i + 2] = bz
                pixels[i + 3] = 255
            }
        }
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let img = CGImage(
                  width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                  space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else {
            return DeskTextures.pbtMicroNormal()
        }
        return img
    }

    // MARK: - Perimeter & Chassis Construction

    private static func roundedRectRing(
        x0: Float, x1: Float, z0: Float, z1: Float, radius: Float, cornerSegs: Int = 6, sideSubdivs: Int = 0
    ) -> [SIMD2<Float>] {
        let r = min(radius, (x1 - x0) * 0.46, (z1 - z0) * 0.46)
        let corners: [(cx: Float, cz: Float, startA: Float, endA: Float)] = [
            (x1 - r, z1 - r, Float.pi * 0.5, 0),
            (x1 - r, z0 + r, 0, -Float.pi * 0.5),
            (x0 + r, z0 + r, -Float.pi * 0.5, -Float.pi),
            (x0 + r, z1 - r, Float.pi, Float.pi * 0.5),
        ]
        var pts = [SIMD2<Float>]()
        pts.reserveCapacity(4 * (cornerSegs + 1) + 2 * sideSubdivs)
        for (cIdx, c) in corners.enumerated() {
            for i in 0...cornerSegs {
                let t = Float(i) / Float(cornerSegs)
                let a = c.startA + (c.endA - c.startA) * t
                pts.append(SIMD2(c.cx + r * cos(a), c.cz + r * sin(a)))
            }
            // Subdivide the long +X (after corner 0) and -X (after corner 2) side walls so the stepped
            // parting seam follows the exact Photo 4 kink instead of cutting a straight diagonal chord.
            if sideSubdivs > 0 && (cIdx == 0 || cIdx == 2) {
                let start = pts.last!
                let nextC = corners[(cIdx + 1) % 4]
                let end = SIMD2<Float>(nextC.cx + r * cos(nextC.startA), nextC.cz + r * sin(nextC.startA))
                for s in 1...sideSubdivs {
                    let t = Float(s) / Float(sideSubdivs + 1)
                    pts.append(start + (end - start) * t)
                }
            }
        }
        return pts
    }

    private struct LoftRing {
        let inset: Float
        let yFn: (Float) -> Float
        let hardBreakBefore: Bool
    }

    private static func perimeterLoft(rings: [LoftRing], capBottom: Bool = false) -> SCNGeometry {
        let ring2D: [[SIMD2<Float>]] = rings.map { r in
            roundedRectRing(
                x0: xMin + r.inset, x1: xMax - r.inset,
                z0: zMin + r.inset, z1: zMax - r.inset,
                radius: max(0.04, cornerRadius - r.inset), cornerSegs: 6, sideSubdivs: 28
            )
        }
        let n = ring2D[0].count
        var cum = [[Float]]()
        for pts in ring2D {
            var c = [Float](repeating: 0, count: n)
            for i in 1..<n { c[i] = c[i - 1] + simd_length(pts[i] - pts[i - 1]) }
            cum.append(c)
        }

        var positions = [SIMD3<Float>]()
        var normals = [SIMD3<Float>]()
        var uvs = [SIMD2<Float>]()
        var indices = [Int32]()

        func addTri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>,
                    _ ua: SIMD2<Float>, _ ub: SIMD2<Float>, _ uc: SIMD2<Float>) {
            let fn = simd_cross(b - a, c - a)
            let len = simd_length(fn)
            let normal = len > 1e-7 ? fn / len : SIMD3<Float>(0, 1, 0)
            let base = Int32(positions.count)
            positions += [a, b, c]
            normals += [normal, normal, normal]
            uvs += [ua, ub, uc]
            indices += [base, base + 1, base + 2]
        }

        // Split bands by `hardBreakBefore` so chamfer breaks remain razor crisp while corners stay silky smooth.
        var bandStart = 0
        for r in 0..<(rings.count - 1) {
            if r + 1 < rings.count && rings[r + 1].hardBreakBefore || r == rings.count - 2 {
                let bandEnd = r + 1
                let bCount = bandEnd - bandStart + 1
                let vBase = Int32(positions.count)
                var bandPos = [SIMD3<Float>]()
                var bandNorm = [SIMD3<Float>]()
                bandPos.reserveCapacity(bCount * n)
                bandNorm.reserveCapacity(bCount * n)
                for k in bandStart...bandEnd {
                    for i in 0..<n {
                        let p2 = ring2D[k][i]
                        let y = rings[k].yFn(p2.y)
                        bandPos.append(SIMD3(p2.x, y, p2.y))
                        bandNorm.append(.zero)
                        uvs.append(SIMD2(cum[k][i] * 0.14, y * 0.55))
                    }
                }
                for row in 0..<(bCount - 1) {
                    for i in 0..<n {
                        let next = (i + 1) % n
                        let a = row * n + i
                        let b = row * n + next
                        let c = (row + 1) * n + next
                        let d = (row + 1) * n + i
                        let triN1 = simd_cross(bandPos[b] - bandPos[a], bandPos[d] - bandPos[a])
                        let triN2 = simd_cross(bandPos[c] - bandPos[b], bandPos[d] - bandPos[b])
                        bandNorm[a] += triN1; bandNorm[b] += triN1; bandNorm[d] += triN1
                        bandNorm[b] += triN2; bandNorm[c] += triN2; bandNorm[d] += triN2
                        indices += [vBase + Int32(a), vBase + Int32(b), vBase + Int32(d),
                                    vBase + Int32(b), vBase + Int32(c), vBase + Int32(d)]
                    }
                }
                for idx in bandNorm.indices {
                    let len = simd_length(bandNorm[idx])
                    bandNorm[idx] = len > 1e-7 ? bandNorm[idx] / len : SIMD3(0, 1, 0)
                }
                // For vertical outer side bands (same inset across rows), use pure horizontal perimeter normals
                // so the diagonal stepped seam kink never tilts vertex normals into faint vertical shading ripples.
                if abs(rings[bandStart].inset - rings[bandEnd].inset) < 1e-4 {
                    for row in 0..<bCount {
                        let pts = ring2D[bandStart + row]
                        for i in 0..<n {
                            let prev = pts[(i - 1 + n) % n]
                            let next = pts[(i + 1) % n]
                            let tang = next - prev
                            // CCW in XZ viewed from +Y: outward normal of tangent (tx, tz) is (-tz, 0, tx).
                            let out = SIMD3<Float>(-tang.y, 0, tang.x)
                            let l = simd_length(out)
                            if l > 1e-7 { bandNorm[row * n + i] = out / l }
                        }
                    }
                }
                positions += bandPos
                normals += bandNorm
                bandStart = bandEnd
            }
        }

        if capBottom {
            let botPts = ring2D[0].map { SIMD3($0.x, rings[0].yFn($0.y), $0.y) }
            let center = SIMD3<Float>(0, rings[0].yFn(0), 0)
            for i in 0..<n {
                let next = (i + 1) % n
                let a = botPts[i], b = botPts[next]
                addTri(center, b, a, SIMD2(0.5, 0.5), SIMD2(b.x * 0.2, b.z * 0.2), SIMD2(a.x * 0.2, a.z * 0.2))
            }
        }

        return makeGeometry(positions: positions, normals: normals, uvs: uvs, indices: indices)
    }

    private static func buildChassis(into group: SCNNode, topMat: SCNMaterial, sideMat: SCNMaterial, seamMat: SCNMaterial) {
        // Lower housing (flat desk-resting bottom rising to the stepped parting line).
        let lowerGeo = perimeterLoft(
            rings: [
                LoftRing(inset: 0.06, yFn: { bottomY(atZ: $0) }, hardBreakBefore: false),
                LoftRing(inset: 0.00, yFn: { bottomY(atZ: $0) + 0.065 }, hardBreakBefore: true),
                LoftRing(inset: 0.00, yFn: { seamY(atZ: $0) - 0.024 }, hardBreakBefore: false),
                LoftRing(inset: 0.024, yFn: { seamY(atZ: $0) - 0.008 }, hardBreakBefore: true),
            ],
            capBottom: true
        )
        lowerGeo.materials = [sideMat]
        let lowerNode = SCNNode(geometry: lowerGeo)
        lowerNode.castsShadow = true
        group.addChildNode(lowerNode)

        // Subtle recessed shadow band inside the stepped parting seam.
        let seamGeo = perimeterLoft(
            rings: [
                LoftRing(inset: 0.028, yFn: { seamY(atZ: $0) - 0.012 }, hardBreakBefore: false),
                LoftRing(inset: 0.028, yFn: { seamY(atZ: $0) + 0.016 }, hardBreakBefore: false),
            ]
        )
        seamGeo.materials = [seamMat]
        let seamNode = SCNNode(geometry: seamGeo)
        seamNode.castsShadow = false
        group.addChildNode(seamNode)

        // Upper lid (from stepped parting seam up to the sleek chamfered top bezel).
        // Subdivide the vertical wall into 4 even rows so quads stay nearly square for smooth light-cache shading.
        let upperGeo = perimeterLoft(
            rings: [
                LoftRing(inset: 0.024, yFn: { seamY(atZ: $0) + 0.012 }, hardBreakBefore: false),
                LoftRing(inset: 0.00, yFn: { seamY(atZ: $0) + 0.030 }, hardBreakBefore: true),
                LoftRing(inset: 0.00, yFn: { z in let y0 = seamY(atZ: z) + 0.030; return y0 + (topLipY - 0.055 - y0) * 0.25 }, hardBreakBefore: false),
                LoftRing(inset: 0.00, yFn: { z in let y0 = seamY(atZ: z) + 0.030; return y0 + (topLipY - 0.055 - y0) * 0.50 }, hardBreakBefore: false),
                LoftRing(inset: 0.00, yFn: { z in let y0 = seamY(atZ: z) + 0.030; return y0 + (topLipY - 0.055 - y0) * 0.75 }, hardBreakBefore: false),
                LoftRing(inset: 0.00, yFn: { _ in topLipY - 0.055 }, hardBreakBefore: false),
                LoftRing(inset: 0.055, yFn: { _ in topLipY }, hardBreakBefore: true),
            ]
        )
        upperGeo.materials = [sideMat]
        let upperNode = SCNNode(geometry: upperGeo)
        upperNode.castsShadow = true
        group.addChildNode(upperNode)

        // Seamless top bezel & recessed keywell wall (rounded outer rim -> crisp rounded-rect 4×5 keywell hole).
        // Avoids sharp box corners poking outside the rounded 3D-printed chassis corners.
        let innerR: Float = 0.055
        let outerTopPts = roundedRectRing(
            x0: xMin + 0.055, x1: xMax - 0.055,
            z0: zMin + 0.055, z1: zMax - 0.055,
            radius: max(0.04, cornerRadius - 0.055), cornerSegs: 6
        )
        let innerWellPts = roundedRectRing(
            x0: wellXMin, x1: wellXMax,
            z0: wellZMin, z1: wellZMax,
            radius: innerR, cornerSegs: 6
        )
        // Outer top ring -> slightly stepped inner lip -> straight vertical inner walls down to the plate.
        let wellBevelPts = roundedRectRing(
            x0: wellXMin - 0.035, x1: wellXMax + 0.035,
            z0: wellZMin - 0.035, z1: wellZMax + 0.035,
            radius: innerR + 0.025, cornerSegs: 6
        )
        let nPts = outerTopPts.count
        var tPos = [SIMD3<Float>](), tNorm = [SIMD3<Float>](), tUV = [SIMD2<Float>](), tIdx = [Int32]()
        func addQuad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, normal n: SIMD3<Float>? = nil) {
            let fn = n ?? simd_normalize(simd_cross(b - a, d - a))
            let base = Int32(tPos.count)
            tPos += [a, b, c, d]
            tNorm += [fn, fn, fn, fn]
            tUV += [SIMD2(a.x * 0.25 + 0.5, a.z * 0.16 + 0.5),
                    SIMD2(b.x * 0.25 + 0.5, b.z * 0.16 + 0.5),
                    SIMD2(c.x * 0.25 + 0.5, c.z * 0.16 + 0.5),
                    SIMD2(d.x * 0.25 + 0.5, d.z * 0.16 + 0.5)]
            tIdx += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
        for i in 0..<nPts {
            let nxt = (i + 1) % nPts
            let oA = SIMD3(outerTopPts[i].x, topLipY, outerTopPts[i].y)
            let oB = SIMD3(outerTopPts[nxt].x, topLipY, outerTopPts[nxt].y)
            let bA = SIMD3(wellBevelPts[i].x, topLipY, wellBevelPts[i].y)
            let bB = SIMD3(wellBevelPts[nxt].x, topLipY, wellBevelPts[nxt].y)
            let wA = SIMD3(innerWellPts[i].x, topLipY - 0.032, innerWellPts[i].y)
            let wB = SIMD3(innerWellPts[nxt].x, topLipY - 0.032, innerWellPts[nxt].y)
            let pA = SIMD3(innerWellPts[i].x, plateY - 0.02, innerWellPts[i].y)
            let pB = SIMD3(innerWellPts[nxt].x, plateY - 0.02, innerWellPts[nxt].y)
            // Flat bezel top (normal +Y; oA->oB CCW x oA->bA inward = +Y)
            addQuad(oA, oB, bB, bA, normal: SIMD3(0, 1, 0))
            // Chamfered inner keywell shoulder
            addQuad(bA, bB, wB, wA)
            // Vertical inner keywell wall down to switch plate
            addQuad(wA, wB, pB, pA)
        }
        let deckGeo = makeGeometry(positions: tPos, normals: tNorm, uvs: tUV, indices: tIdx)
        deckGeo.materials = [topMat]
        let deckNode = SCNNode(geometry: deckGeo)
        deckNode.castsShadow = true
        group.addChildNode(deckNode)

        // Subtle countersunk corner screw pockets on the lower-rear housing (exact match to Photo 3).
        let pocketMat = plastic(NSColor(srgbRed: 0.72, green: 0.73, blue: 0.75, alpha: 1), roughness: 0.58)
        let screwMat = plastic(NSColor(srgbRed: 0.80, green: 0.81, blue: 0.83, alpha: 1), roughness: 0.30, metalness: 0.82)
        for sx in [-1.96, 1.96] as [Float] {
            let recess = SCNCylinder(radius: 0.095, height: 0.04)
            recess.radialSegmentCount = 20
            recess.materials = [pocketMat]
            let rNode = SCNNode(geometry: recess)
            rNode.eulerAngles.x = .pi / 2
            rNode.position = SCNVector3(sx, localY(atWorldYAboveMat: 0.86, z: zMin), zMin - 0.002)
            group.addChildNode(rNode)

            let screw = SCNCylinder(radius: 0.058, height: 0.03)
            screw.radialSegmentCount = 16
            screw.materials = [screwMat]
            let sNode = SCNNode(geometry: screw)
            sNode.eulerAngles.x = .pi / 2
            sNode.position = SCNVector3(sx, localY(atWorldYAboveMat: 0.86, z: zMin), zMin - 0.012)
            group.addChildNode(sNode)
        }
    }

    private static func buildRubberFeet(into group: SCNNode) {
        let footMat = plastic(NSColor(srgbRed: 0.14, green: 0.145, blue: 0.155, alpha: 1), roughness: 0.86)
        let positions: [(Float, Float)] = [(-1.72, -2.92), (1.72, -2.92), (-1.72, 2.92), (1.72, 2.92)]
        for (fx, fz) in positions {
            let pad = SCNCylinder(radius: 0.24, height: CGFloat(footHeight + 0.02))
            pad.radialSegmentCount = 20
            pad.materials = [footMat]
            let node = SCNNode(geometry: pad)
            node.position = SCNVector3(fx, bottomY(atZ: fz) - footHeight * 0.45, fz)
            node.castsShadow = false
            group.addChildNode(node)
        }
    }

    // MARK: - Plate & Subtle Matching Backlight Bounce

    private static func buildPlateAndGlow(into group: SCNNode) -> SCNMaterial {
        let w = wellXMax - wellXMin
        let d = wellZMax - wellZMin
        let cz = (wellZMin + wellZMax) * 0.5

        // Matte white polycarbonate switch plate; emission is updated live by `updateDS21Backlight`.
        let plateMat = plastic(NSColor(srgbRed: 0.82, green: 0.83, blue: 0.85, alpha: 1), roughness: 0.46)
        plateMat.emission.contents = NSColor.black
        plateMat.emission.intensity = 1.45

        let plate = SCNBox(width: CGFloat(w - 0.02), height: 0.03, length: CGFloat(d - 0.02), chamferRadius: 0)
        plate.materials = [plateMat]
        let plateNode = SCNNode(geometry: plate)
        plateNode.name = "ds21.plate"
        plateNode.position = SCNVector3(0, plateY, cz)
        plateNode.castsShadow = false
        group.addChildNode(plateNode)
        return plateMat
    }

    // MARK: - Keycaps & MX Red Switches

    private static func buildKeysAndSwitches(into group: SCNNode, microNormal: CGImage, rig: inout Rig) {
        let gridOriginX: Float = -2.0
        let gridOriginZ: Float = -1.84
        let rowTilt: [Float] = [0.09, 0.05, -0.01, -0.07, -0.08]
        let rowHeight: [Float] = [0.50, 0.44, 0.41, 0.44, 0.46]

        let switchHousingMat = plastic(NSColor(srgbRed: 0.72, green: 0.73, blue: 0.76, alpha: 1), roughness: 0.42)
        let redStemMat = plastic(NSColor(srgbRed: 0.78, green: 0.14, blue: 0.14, alpha: 1), roughness: 0.36)

        for key in DS21Layout.keys {
            let kx = gridOriginX + key.x
            let kz = gridOriginZ + key.y

            // Sculpted Cherry-profile keycap (custom 1u×2u mesh for vertical + and Enter).
            let capGeo: SCNGeometry
            let topDims: SIMD2<Float>
            let isTall = key.h > 1.5
            if isTall {
                let built = verticalDoubleCap(height: key.rowProfile == 1 ? 0.43 : 0.45, tilt: key.rowProfile == 1 ? 0.01 : -0.04)
                capGeo = built.geometry
                topDims = built.top
            } else {
                let built = CapMesh.make(width: key.w, height: rowHeight[key.rowProfile], tilt: rowTilt[key.rowProfile], convex: false)
                capGeo = built.geometry
                topDims = built.top
            }

            // All 17 DS21 keycaps are white per owner preference.
            let baseColor = KeyboardScene.capWhite
            let rough: CGFloat = 0.60
            let sideMat = plastic(baseColor, roughness: rough)
            sideMat.normal.contents = microNormal
            sideMat.normal.wrapS = .repeat
            sideMat.normal.wrapT = .repeat
            sideMat.normal.contentsTransform = SCNMatrix4MakeScale(2.5, 1.4, 1)
            sideMat.normal.intensity = 0.045
            sideMat.shaderModifiers = [.surface: """
                float skirt = pow(clamp(1.0 - _surface.normalTexcoord.y, 0.0, 1.0), 2.10);
                _surface.emission.rgb *= skirt;
            """]

            let topMat = plastic(baseColor, roughness: rough)
            topMat.diffuse.contents = paintLegend(
                main: key.printedMain,
                sub: key.printedSub,
                dark: false,
                background: baseColor,
                topSize: topDims,
                isTall: isTall
            )
            topMat.diffuse.minificationFilter = .linear
            topMat.diffuse.magnificationFilter = .linear
            topMat.diffuse.mipFilter = .linear
            topMat.diffuse.maxAnisotropy = 16
            topMat.normal.contents = microNormal
            topMat.normal.wrapS = .repeat
            topMat.normal.wrapT = .repeat
            topMat.normal.contentsTransform = SCNMatrix4MakeScale(2, 2, 1)
            topMat.normal.intensity = 0.04

            capGeo.materials = [sideMat, topMat]
            let capNode = SCNNode(geometry: capGeo)
            capNode.name = "ds21.k\(key.index)"
            capNode.position = SCNVector3(kx, capBaseY, kz)
            capNode.castsShadow = true
            group.addChildNode(capNode)

            rig.capNodes[key.index] = capNode
            rig.sideMaterials[key.index] = sideMat
            rig.topMaterials[key.index] = topMat
            rig.topSizes[key.index] = topDims
            rig.isTallKey[key.index] = isTall
            rig.restY[key.index] = capBaseY

            // Tactile homing bar on `5` (matches Photo 2).
            if key.homing {
                let bar = SCNBox(width: 0.24, height: 0.016, length: 0.036, chamferRadius: 0.008)
                bar.materials = [sideMat]
                let barNode = SCNNode(geometry: bar)
                barNode.position = SCNVector3(0, rowHeight[key.rowProfile] - 0.022, 0.19)
                capNode.addChildNode(barNode)
            }

            // MX Red linear switch body + cross-stem tucked underneath every cap (exact match to Photo 5).
            let swBox = SCNBox(width: 0.64, height: 0.16, length: 0.64, chamferRadius: 0.03)
            swBox.materials = [switchHousingMat]
            let swNode = SCNNode(geometry: swBox)
            swNode.position = SCNVector3(kx, plateY + 0.09, kz)
            swNode.castsShadow = false
            group.addChildNode(swNode)

            let stem = SCNBox(width: 0.22, height: 0.07, length: 0.22, chamferRadius: 0.01)
            stem.materials = [redStemMat]
            let stemNode = SCNNode(geometry: stem)
            stemNode.position = SCNVector3(kx, plateY + 0.19, kz)
            stemNode.castsShadow = false
            group.addChildNode(stemNode)
        }
    }

    /// Sculpted 1u × 2u vertical Cherry-profile cap for `+` and `Enter`, sharing `CapMesh`'s exact rounded
    /// shoulder, tapered walls, smooth welded normals, and planar top UV mapping.
    private static func verticalDoubleCap(height: Float, tilt: Float) -> (geometry: SCNGeometry, top: SIMD2<Float>) {
        let hwB: Float = (1.0 - 0.055) / 2
        let hdB: Float = (2.0 - 0.055) / 2
        let top = SIMD2<Float>((1.0 - 0.055) - 0.25, (2.0 - 0.055) - 0.235)
        let hwT = top.x / 2, hdT = top.y / 2
        let zT: Float = -0.024
        let corner = 6, edgeSteps = 3
        let count = 4 * (corner + edgeSteps)

        func outline(_ f: Float) -> [SIMD2<Float>] {
            let hw = hwB + (hwT - hwB) * f, hd = hdB + (hdT - hdB) * f
            let r = 0.048 + (0.095 - 0.048) * f, cz = zT * f
            var pts = [SIMD2<Float>]()
            let signs: [(Float, Float)] = [(1, 1), (-1, 1), (-1, -1), (1, -1)]
            let cornerPts: [[SIMD2<Float>]] = signs.enumerated().map { c, sign in
                (0...corner).map { i in
                    let a = (Float(c) + Float(i) / Float(corner)) * .pi / 2
                    return SIMD2(sign.0 * (hw - r) + r * cos(a), cz + sign.1 * (hd - r) + r * sin(a))
                }
            }
            for c in 0..<4 {
                let cur = cornerPts[c], nxt = cornerPts[(c + 1) % 4]
                for i in 0..<corner { pts.append(cur[i]) }
                let endA = cur[corner], startB = nxt[0]
                for s in 0..<edgeSteps {
                    let t = Float(s) / Float(edgeSteps)
                    pts.append(endA + (startB - endA) * t)
                }
            }
            return pts
        }
        func lift(_ p: SIMD2<Float>, _ y: Float, _ f: Float) -> SIMD3<Float> {
            let across = max(0, 1 - (p.x / hwT) * (p.x / hwT))
            let dish: Float = 0.032 * across
            return SIMD3(p.x, y + f * tilt * (p.y - zT * f) * -1 - dish * pow(f, 6), p.y)
        }

        var positions = [SIMD3<Float>](), uvs = [SIMD2<Float>]()
        var body = [Int32](), face = [Int32]()
        let rings: [(Float, Float)] = [
            (0, 0), (0.035, 0.05), (0.80, height - 0.095), (0.91, height - 0.042), (0.975, height - 0.011), (1.0, height),
        ]
        for (f, y) in rings {
            for (i, p) in outline(f).enumerated() {
                positions.append(lift(p, y, f))
                uvs.append(SIMD2(Float(i) / Float(count) * 4.0, f))
            }
        }
        func bridge(_ lower: Int, _ upper: Int, into indices: inout [Int32]) {
            for i in 0..<count {
                let a = Int32(lower + i), b = Int32(lower + (i + 1) % count)
                let d = Int32(upper + i), c = Int32(upper + (i + 1) % count)
                indices += [a, d, b, b, d, c]
            }
        }
        for k in 0..<(rings.count - 1) { bridge(k * count, (k + 1) * count, into: &body) }

        let topRing = outline(1)
        let faceStart = positions.count
        let shrink: [Float] = [1, 0.72, 0.44, 0.18]
        for s in shrink {
            for p in topRing {
                let q = SIMD2(p.x * s, zT + (p.y - zT) * s)
                positions.append(lift(q, height, 1))
                uvs.append(SIMD2((q.x + hwT) / (2 * hwT), (q.y - zT + hdT) / (2 * hdT)))
            }
        }
        for k in 0..<(shrink.count - 1) { bridge(faceStart + k * count, faceStart + (k + 1) * count, into: &face) }
        let centre = Int32(positions.count)
        positions.append(lift(SIMD2(0, zT), height, 1))
        uvs.append(SIMD2(0.5, 0.5))
        let last = faceStart + (shrink.count - 1) * count
        for i in 0..<count { face += [Int32(last + i), centre, Int32(last + (i + 1) % count)] }

        return (CapMesh.assemble(positions, uvs, [body, face]), top)
    }

    /// Crisp `AvenirNext-DemiBold` keycap legends matching `LegendPainter`'s exact ink tones.
    static func paintLegend(
        main: String, sub: String?, dark: Bool, background: NSColor, topSize: SIMD2<Float>, isTall: Bool,
        whiteIndicator: Bool = false
    ) -> CGImage {
        let scale: CGFloat = 320
        let w = max(32, Int(CGFloat(topSize.x) * scale))
        let h = max(32, Int(CGFloat(topSize.y) * scale))
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.interpolationQuality = .high
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(true)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        background.setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill()

        let ink = dark ? NSColor(white: 0.92, alpha: 1) : NSColor(white: 0.14, alpha: 1)
        let subInk = dark ? NSColor(white: 0.78, alpha: 1) : NSColor(white: 0.28, alpha: 1)
        let W = CGFloat(w), H = CGFloat(h)

        func font(_ size: CGFloat) -> NSFont {
            NSFont(name: "AvenirNext-DemiBold", size: size) ?? .systemFont(ofSize: size, weight: .semibold)
        }
        func drawText(_ text: String, size: CGFloat, color: NSColor, x: CGFloat?, yTop: CGFloat?) {
            var f = font(size)
            var attr = NSAttributedString(string: text, attributes: [.font: f, .foregroundColor: color])
            let maxW = W * 0.78
            if attr.size().width > maxW, maxW > 0 {
                f = font(size * maxW / attr.size().width)
                attr = NSAttributedString(string: text, attributes: [.font: f, .foregroundColor: color])
            }
            let drawX = x ?? (W - attr.size().width) * 0.5
            let drawY = yTop.map { H - $0 - attr.size().height } ?? (H - attr.size().height) * 0.5
            attr.draw(at: NSPoint(x: drawX, y: drawY))
        }

        let isPrintedDigit = main.count == 1 && "0123456789.".contains(main)
        if whiteIndicator {
            // Keep the white status light distinct from a white cap in daylight.
            let bezel = NSRect(x: W * 0.70, y: H * 0.70, width: W * 0.19, height: H * 0.19)
            NSColor(white: 0.19, alpha: 1).setFill()
            NSBezierPath(ovalIn: bezel).fill()
            NSColor.white.setFill()
            NSBezierPath(ovalIn: bezel.insetBy(dx: W * 0.026, dy: H * 0.026)).fill()
            drawText("5", size: H * 0.24, color: ink, x: W * 0.16, yTop: H * 0.09)
            drawText(main, size: H * 0.24, color: ink, x: nil, yTop: H * 0.46)
        } else if isTall {
            if let sub {
                drawText(sub, size: W * 0.20, color: subInk, x: nil, yTop: H * 0.24)
                drawText(main, size: W * 0.28, color: ink, x: nil, yTop: H * 0.45)
            } else {
                drawText(main, size: main == "+" ? W * 0.46 : W * 0.28, color: ink, x: nil, yTop: nil)
            }
        } else if main == "0" {
            drawText("0", size: H * 0.30, color: ink, x: nil, yTop: H * 0.16)
            if let sub { drawText(sub, size: H * 0.18, color: subInk, x: nil, yTop: H * 0.59) }
        } else if main == "Num" && sub == nil {
            drawText("Num", size: H * 0.24, color: ink, x: nil, yTop: nil)
        } else if main == "." {
            drawText(".", size: H * 0.36, color: ink, x: nil, yTop: H * 0.10)
            if let sub { drawText(sub, size: H * 0.20, color: subInk, x: nil, yTop: H * 0.58) }
        } else if isPrintedDigit, let sub {
            drawText(main, size: H * 0.32, color: ink, x: W * 0.18, yTop: H * 0.10)
            drawText(sub, size: H * 0.24, color: subInk, x: W * 0.20, yTop: H * 0.54)
        } else if let sub {
            drawText(sub, size: H * 0.18, color: subInk, x: nil, yTop: H * 0.16)
            drawText(main, size: H * 0.24, color: ink, x: nil, yTop: H * 0.46)
        } else if main == "/" || main == "*" || main == "−" {
            drawText(main, size: H * 0.36, color: ink, x: nil, yTop: nil)
        } else if isPrintedDigit {
            drawText(main, size: H * 0.34, color: ink, x: W * 0.18, yTop: H * 0.14)
        } else {
            drawText(main, size: H * 0.25, color: ink, x: nil, yTop: nil)
        }

        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    // MARK: - 4 Fluted / Knurled Rotary Encoders (Photo 2 & 3)

    private static func buildKnobs(into group: SCNNode, whiteMat: SCNMaterial, rig: inout Rig) {
        let shaftMat = plastic(NSColor(srgbRed: 0.72, green: 0.74, blue: 0.77, alpha: 1), roughness: 0.26, metalness: 0.88)
        let tickMat = plastic(NSColor(srgbRed: 0.36, green: 0.38, blue: 0.42, alpha: 1), roughness: 0.44, metalness: 0.12)
        let knobGeo = flutedKnobGeometry(outerRadius: 0.385, innerRadius: 0.312, height: 0.49, flutes: 10)
        let tickGeo = SCNBox(width: 0.044, height: 0.014, length: 0.135, chamferRadius: 0.016)
        tickGeo.materials = [tickMat]

        for (i, kx) in knobXs.enumerated() {
            // Satin metal encoder collar peeking cleanly beneath each knob.
            let collar = SCNCylinder(radius: 0.24, height: 0.08)
            collar.radialSegmentCount = 24
            collar.materials = [shaftMat]
            let collarNode = SCNNode(geometry: collar)
            collarNode.position = SCNVector3(kx, knobDeckY + 0.02, knobCenterZ)
            collarNode.castsShadow = false
            group.addChildNode(collarNode)

            let matCopy = whiteMat.copy() as? SCNMaterial ?? whiteMat
            let copy = SCNGeometry(sources: knobGeo.sources, elements: knobGeo.elements)
            copy.materials = [matCopy]
            let knobNode = SCNNode(geometry: copy)
            knobNode.name = "ds21.knob\(i)"
            knobNode.position = SCNVector3(kx, knobDeckY + 0.052, knobCenterZ)
            knobNode.eulerAngles.y = 0
            knobNode.castsShadow = true

            // Subtle machined top index groove so encoder rotation is immediately readable.
            let tickNode = SCNNode(geometry: tickGeo)
            tickNode.name = "ds21.knobTick\(i)"
            tickNode.position = SCNVector3(0, 0.486, -0.155)
            tickNode.castsShadow = false
            knobNode.addChildNode(tickNode)

            group.addChildNode(knobNode)

            rig.knobNodes[i] = knobNode
            rig.knobMaterials[i] = matCopy
            rig.restY[DS21Layout.knobPressSlots[i].index] = knobDeckY + 0.052
        }
    }

    /// Faithful DS21 fluted cylinder knob with 10 sculpted vertical ribs, chamfered top rim, and shallow top dish.
    private static func flutedKnobGeometry(outerRadius: Float, innerRadius: Float, height: Float, flutes: Int) -> SCNGeometry {
        let segs = flutes * 12
        func ribRadius(angle: Float, tHeight: Float) -> Float {
            // Smooth rounded-trapezoid ribs around the skirt matching Photo 2's 3D-printed knurled encoders.
            let wave = cos(Float(flutes) * angle)
            let rib = pow(max(0, wave * 0.5 + 0.5), 1.55)
            // Taper the flutes gently near the bottom and top chamfers.
            let endFade = min(max(tHeight / 0.14, 0), 1) * min(max((1.0 - tHeight) / 0.16, 0), 1)
            let taper: Float = 1.0 - 0.05 * tHeight
            let base = innerRadius + (outerRadius - innerRadius) * (0.20 + 0.80 * rib)
            let blend = innerRadius * 0.96 + (base - innerRadius * 0.96) * (0.45 + 0.55 * endFade)
            return blend * taper
        }

        // Profile stations: (heightFraction, radialScale, isTopFlat)
        let profile: [(fY: Float, rScale: Float)] = [
            (0.00, 0.92),
            (0.06, 0.99),
            (0.16, 1.00),
            (0.84, 1.00),
            (0.93, 0.96),
            (0.985, 0.89),
            (1.00, 0.83),
            (0.992, 0.62),
            (0.984, 0.30),
        ]

        var positions = [SIMD3<Float>]()
        var uvs = [SIMD2<Float>]()
        var indices = [Int32]()
        for (pIdx, st) in profile.enumerated() {
            let y = st.fY * height
            for i in 0..<segs {
                let u = Float(i) / Float(segs)
                let a = u * 2 * .pi
                let r = pIdx >= 6
                    ? (outerRadius * 0.92) * st.rScale
                    : ribRadius(angle: a, tHeight: st.fY) * st.rScale
                positions.append(SIMD3(r * cos(a), y, r * sin(a)))
                uvs.append(SIMD2(u * 2.0, st.fY))
            }
        }
        for k in 0..<(profile.count - 1) {
            for i in 0..<segs {
                let next = (i + 1) % segs
                let a = Int32(k * segs + i), b = Int32(k * segs + next)
                let d = Int32((k + 1) * segs + i), c = Int32((k + 1) * segs + next)
                indices += [a, d, b, b, d, c]
            }
        }
        let centerIdx = Int32(positions.count)
        positions.append(SIMD3(0, height * 0.982, 0))
        uvs.append(SIMD2(0.5, 0.5))
        let lastRow = (profile.count - 1) * segs
        for i in 0..<segs {
            let next = (i + 1) % segs
            indices += [Int32(lastRow + i), centerIdx, Int32(lastRow + next)]
        }

        return CapMesh.assemble(positions, uvs, [indices])
    }

    // MARK: - Rear Hardware I/O Ports (Center USB-C + Flanking USB-A Hub, Photo 3)

    static var usbcWorldPortPosition: SIMD3<Float> {
        let localY = localY(atWorldYAboveMat: 0.62, z: zMin)
        let localZ = zMin
        let wy = DeskRoomAndMat.matTopY + bodyPosYOffset + localY * cos(tiltRad) - localZ * sin(tiltRad)
        let wz = worldCenter.z + localY * sin(tiltRad) + localZ * cos(tiltRad)
        return SIMD3(worldCenter.x, wy, wz)
    }

    private static func buildRearPorts(into group: SCNNode) {
        let darkCavity = plastic(NSColor(srgbRed: 0.04, green: 0.042, blue: 0.048, alpha: 1), roughness: 0.85)
        let steelMat = plastic(NSColor(srgbRed: 0.72, green: 0.73, blue: 0.75, alpha: 1), roughness: 0.24, metalness: 0.90)
        // Warm brass/gold contact pins visible inside both USB-A shells (Photo 3).
        let brassMat = plastic(NSColor(srgbRed: 0.82, green: 0.64, blue: 0.28, alpha: 1), roughness: 0.26, metalness: 0.92)
        let portWorldY: Float = 0.62
        let portLocalY = localY(atWorldYAboveMat: portWorldY, z: zMin)

        // Center USB Type-C port
        let cFrame = MeshBuilder.roundedSlab(width: 0.48, height: 0.18, depth: 0.08, cornerRadius: 0.08, bevel: 0.012)
        cFrame.materials = [steelMat]
        let cFrameNode = SCNNode(geometry: cFrame)
        cFrameNode.position = SCNVector3(0, portLocalY - 0.09, zMin - 0.002)
        group.addChildNode(cFrameNode)

        let cHole = MeshBuilder.roundedSlab(width: 0.40, height: 0.11, depth: 0.07, cornerRadius: 0.048, bevel: 0.006)
        cHole.materials = [darkCavity]
        let cHoleNode = SCNNode(geometry: cHole)
        cHoleNode.position = SCNVector3(0, portLocalY - 0.055, zMin - 0.012)
        group.addChildNode(cHoleNode)

        // Flanking USB-A pass-through ports at x = ±1.18
        for px in [-1.18, 1.18] as [Float] {
            let aFrame = MeshBuilder.roundedSlab(width: 0.76, height: 0.34, depth: 0.08, cornerRadius: 0.03, bevel: 0.010)
            aFrame.materials = [steelMat]
            let aFrameNode = SCNNode(geometry: aFrame)
            aFrameNode.position = SCNVector3(px, portLocalY - 0.17, zMin - 0.002)
            group.addChildNode(aFrameNode)

            let aHole = SCNBox(width: 0.66, height: 0.24, length: 0.07, chamferRadius: 0.01)
            aHole.materials = [darkCavity]
            let aHoleNode = SCNNode(geometry: aHole)
            aHoleNode.position = SCNVector3(px, portLocalY, zMin - 0.012)
            group.addChildNode(aHoleNode)

            let tongue = SCNBox(width: 0.56, height: 0.068, length: 0.055, chamferRadius: 0.008)
            tongue.materials = [brassMat]
            let tongueNode = SCNNode(geometry: tongue)
            tongueNode.position = SCNVector3(px, portLocalY + 0.042, zMin - 0.032)
            group.addChildNode(tongueNode)
        }
    }

    // MARK: - Rear USB-C Cable (routed neatly behind DS21, clearing AirPods, E-68 cable & pothos bowl)

    private static func buildRearCable(into root: SCNNode) {
        let cableMat = plastic(NSColor(srgbRed: 0.82, green: 0.82, blue: 0.80, alpha: 1), roughness: 0.44, metalness: 0.01)
        let sleeveMat = plastic(NSColor(white: 0.78, alpha: 1), roughness: 0.22, metalness: 0.88)

        let cableR: Float = 0.082
        let matY = DeskRoomAndMat.matTopY
        let matCableY = matY + cableR
        let portPos = usbcWorldPortPosition
        let outDir = SIMD3<Float>(0, sin(tiltRad), -cos(tiltRad))

        let sleeve = MeshBuilder.roundedSlab(width: 0.34, height: 0.10, depth: 0.08, cornerRadius: 0.04, bevel: 0.008)
        sleeve.materials = [sleeveMat]
        let sleeveNode = SCNNode(geometry: sleeve)
        sleeveNode.pivot = SCNMatrix4MakeTranslation(0, 0.05, 0)
        sleeveNode.simdPosition = portPos + outDir * 0.004
        sleeveNode.eulerAngles.x = CGFloat(tiltRad)
        root.addChildNode(sleeveNode)

        let plug = MeshBuilder.roundedSlab(width: 0.40, height: 0.18, depth: 0.58, cornerRadius: 0.072, bevel: 0.028, cornerSegments: 6)
        plug.materials = [cableMat]
        let plugNode = SCNNode(geometry: plug)
        plugNode.pivot = SCNMatrix4MakeTranslation(0, 0.09, 0)
        plugNode.simdPosition = portPos + outDir * 0.31
        plugNode.eulerAngles.x = CGFloat(tiltRad)
        plugNode.castsShadow = true
        root.addChildNode(plugNode)

        let bootDists: [Float] = [0.56, 0.64, 0.72, 0.82]
        let bootRadii: [Float] = [cableR * 1.30, cableR * 1.24, cableR * 1.12, cableR * 0.98]
        let bootGeo = MeshBuilder.tube(
            points: bootDists.map { portPos + outDir * $0 },
            radius: cableR, radii: bootRadii, segments: 12, capEnds: false
        )
        bootGeo.materials = [cableMat]
        let bootNode = SCNNode(geometry: bootGeo)
        bootNode.castsShadow = true
        root.addChildNode(bootNode)

        // Plug straight back out of the DS21 boot, glide smoothly onto the mat, step cleanly off the rim,
        // pass clear of pothos #2 (-14.0, -15.2, R=2.75), tuck into the rear lane behind the monitor ring
        // (center 2.8, -16.25, R~5.15; E-68 cable runs ahead at z=-21.75), and enter Mac mini TB4 port (-0.78).
        let miniPos = TechProps.MacMini.position
        let miniYaw = TechProps.MacMini.yaw
        let mc = cos(miniYaw), ms = sin(miniYaw)
        let tbLocalX: Float = -0.78
        let tbLocalY: Float = 0.99
        let tbLocalZ: Float = -TechProps.MacMini.halfDepth + 0.033
        let miniPortPos = miniPos + SIMD3<Float>(tbLocalX * mc + tbLocalZ * ms, tbLocalY, -tbLocalX * ms + tbLocalZ * mc)
        let miniRearOut = SIMD3<Float>(-ms, 0, -mc)

        let miniSleeve = MeshBuilder.roundedSlab(width: 0.34, height: 0.11, depth: 0.08, cornerRadius: 0.045, bevel: 0.008)
        miniSleeve.materials = [sleeveMat]
        let miniSleeveNode = SCNNode(geometry: miniSleeve)
        miniSleeveNode.pivot = SCNMatrix4MakeTranslation(0, 0.055, 0)
        miniSleeveNode.simdPosition = miniPortPos + miniRearOut * 0.005
        miniSleeveNode.eulerAngles.y = CGFloat(miniYaw)
        root.addChildNode(miniSleeveNode)

        let miniPlug = MeshBuilder.roundedSlab(width: 0.40, height: 0.22, depth: 0.58, cornerRadius: 0.085, bevel: 0.028, cornerSegments: 6)
        miniPlug.materials = [cableMat]
        let miniPlugNode = SCNNode(geometry: miniPlug)
        miniPlugNode.pivot = SCNMatrix4MakeTranslation(0, 0.11, 0)
        miniPlugNode.simdPosition = miniPortPos + miniRearOut * 0.305
        miniPlugNode.eulerAngles.y = CGFloat(miniYaw)
        miniPlugNode.castsShadow = true
        root.addChildNode(miniPlugNode)

        let miniBootDists: [Float] = [0.56, 0.64, 0.72, 0.82]
        let miniBootGeo = MeshBuilder.tube(
            points: miniBootDists.map { miniPortPos + miniRearOut * $0 },
            radius: cableR, radii: bootRadii, segments: 12, capEnds: false
        )
        miniBootGeo.materials = [cableMat]
        let miniBootNode = SCNNode(geometry: miniBootGeo)
        miniBootNode.castsShadow = true
        root.addChildNode(miniBootNode)

        let ctrl: [SIMD3<Float>] = [
            portPos + outDir * 0.78,
            portPos + outDir * 1.02,
            SIMD3<Float>(portPos.x, (portPos.y + matCableY) * 0.58, portPos.z - 1.55),
            SIMD3<Float>(portPos.x, matCableY + 0.07, portPos.z - 2.25),
            SIMD3<Float>(portPos.x, matCableY, portPos.z - 2.90),
            SIMD3<Float>(-12.35, matCableY, -8.50),
            SIMD3<Float>(-10.85, matCableY, -10.80), // still on mat before rim z = -11.0
            SIMD3<Float>(-10.65, (matCableY + cableR) * 0.5, -11.20), // smooth step down off mat rim
            SIMD3<Float>(-10.45, cableR, -12.05),    // flush on walnut desk, clear of pothos #2 (right edge -11.25)
            SIMD3<Float>(-10.30, cableR, -15.50),
            SIMD3<Float>(-9.35, cableR, -19.00),
            SIMD3<Float>(-5.80, cableR, -21.95),
            SIMD3<Float>(-0.80, cableR, -22.25),
            SIMD3<Float>(2.80, cableR, -22.25),      // back lane behind monitor ring & E-68 cable (z=-21.75)
            SIMD3<Float>(10.80, cableR, -22.10),
            SIMD3<Float>(15.60, cableR, -21.35),
            SIMD3<Float>(16.95, cableR, -20.05),
            SIMD3<Float>(17.02, 0.56, -18.75),
            miniPortPos + miniRearOut * 0.96,
            miniPortPos + miniRearOut * 0.76,
            miniPortPos + miniRearOut * 0.58,
        ]
        var path = MeshBuilder.catmullRom(ctrl, samplesPerSegment: 6)
        for i in 0..<path.count {
            let tRim = max(0, min(1, (path[i].z - (-11.32)) / 0.40))
            let minY = cableR + (matCableY - cableR) * tRim
            path[i].y = max(minY, path[i].y)
        }
        let cableGeo = MeshBuilder.tube(points: path, radius: cableR, segments: 12)
        cableGeo.materials = [cableMat]
        let cableNode = SCNNode(geometry: cableGeo)
        cableNode.castsShadow = true
        root.addChildNode(cableNode)
    }

    // MARK: - Geometry Assembly

    private static func makeGeometry(
        positions: [SIMD3<Float>], normals: [SIMD3<Float>], uvs: [SIMD2<Float>], indices: [Int32]
    ) -> SCNGeometry {
        let vSrc = SCNGeometrySource(
            data: positions.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: .vertex, vectorCount: positions.count,
            usesFloatComponents: true, componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0, dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let nSrc = SCNGeometrySource(
            data: normals.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: .normal, vectorCount: normals.count,
            usesFloatComponents: true, componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0, dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let uvSrc = SCNGeometrySource(
            data: uvs.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: .texcoord, vectorCount: uvs.count,
            usesFloatComponents: true, componentsPerVector: 2,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0, dataStride: MemoryLayout<SIMD2<Float>>.stride
        )
        let elem = SCNGeometryElement(
            data: indices.withUnsafeBufferPointer { Data(buffer: $0) },
            primitiveType: .triangles, primitiveCount: indices.count / 3,
            bytesPerIndex: MemoryLayout<Int32>.size
        )
        return SCNGeometry(sources: [vSrc, nSrc, uvSrc], elements: [elem])
    }
}
