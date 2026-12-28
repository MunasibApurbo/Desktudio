import SceneKit
import AppKit
import CoreGraphics
import simd

extension TechProps {

    // MARK: - Apple Pencil & Stitched Terracotta Leather Sleeve (Front-Left Mat)

    static func buildApplePencilAndSleeve(into root: SCNNode) {
        let group = SCNNode()
        group.name = "prop.applePencilSet"
        root.addChildNode(group)

        // Pebbled coral-orange leather sleeve texture with matching tonal perimeter saddle stitching (IMG_1858).
        let sleeveMat = SCNMaterial()
        sleeveMat.lightingModel = .physicallyBased
        let sleeveTex = makeOrangeLeatherTexture()
        sleeveMat.diffuse.contents = sleeveTex.diffuse
        sleeveMat.normal.contents = sleeveTex.normal
        sleeveMat.normal.intensity = 0.22
        sleeveMat.roughness.contents = 0.48
        sleeveMat.metalness.contents = 0.0

        let sleevePos = SIMD3<Float>(-17.8, DeskRoomAndMat.matTopY, 4.95)
        let sleeveYaw: Float = 0.98
        let sleeveW: Float = 1.18
        let sleeveH: Float = 0.135
        let sleeveL: Float = 8.15

        DeskRoomAndMat.addContactShadow(
            at: SIMD3(sleevePos.x, DeskRoomAndMat.matTopY + 0.004, sleevePos.z),
            radiusX: 0.95,
            radiusZ: 4.30,
            opacity: 0.36,
            yaw: sleeveYaw,
            into: group
        )

        let sleeveNode = SCNNode()
        sleeveNode.simdPosition = sleevePos
        sleeveNode.eulerAngles.y = CGFloat(sleeveYaw)
        group.addChildNode(sleeveNode)

        let bodyGeo = MeshBuilder.roundedSlab(
            width: sleeveW,
            height: sleeveH,
            depth: sleeveL,
            cornerRadius: 0.58,
            bevel: 0.052,
            cornerSegments: 12,
            planarUVs: true
        )
        bodyGeo.materials = [sleeveMat]
        let bodyNode = SCNNode(geometry: bodyGeo)
        bodyNode.castsShadow = true
        sleeveNode.addChildNode(bodyNode)

        // Subtle dark recessed pocket slit at upper-left end (-Z local).
        let innerMat = SCNMaterial()
        innerMat.lightingModel = .physicallyBased
        innerMat.diffuse.contents = NSColor(srgbRed: 0.24, green: 0.08, blue: 0.04, alpha: 1)
        innerMat.roughness.contents = 0.85
        let slotGeo = MeshBuilder.roundedSlab(
            width: 0.68,
            height: 0.055,
            depth: 0.18,
            cornerRadius: 0.08,
            bevel: 0.01
        )
        slotGeo.materials = [innerMat]
        let slotNode = SCNNode(geometry: slotGeo)
        slotNode.position = SCNVector3(0, sleeveH - 0.025, -sleeveL * 0.43)
        sleeveNode.addChildNode(slotNode)

        // Apple Pencil (1st Gen) resting flat & parallel beside the upper-right side of the sleeve (IMG_1848).
        let pPos = SIMD3<Float>(-16.5, DeskRoomAndMat.matTopY + 0.228, 3.70)
        let pYaw: Float = 0.95
        DeskRoomAndMat.addContactShadow(
            at: SIMD3(pPos.x, DeskRoomAndMat.matTopY + 0.004, pPos.z),
            radiusX: 0.38,
            radiusZ: 4.70,
            opacity: 0.44,
            yaw: pYaw,
            into: group
        )

        let pencil = SCNNode()
        pencil.simdPosition = pPos
        pencil.eulerAngles.y = CGFloat(pYaw)
        group.addChildNode(pencil)

        let whiteGloss = SCNMaterial()
        whiteGloss.lightingModel = .physicallyBased
        whiteGloss.diffuse.contents = NSColor(srgbRed: 0.85, green: 0.855, blue: 0.86, alpha: 1)
        whiteGloss.roughness.contents = 0.14
        whiteGloss.clearCoat.contents = 0.65
        whiteGloss.clearCoatRoughness.contents = 0.06

        let chromeMat = SCNMaterial()
        chromeMat.lightingModel = .physicallyBased
        chromeMat.diffuse.contents = NSColor(white: 0.80, alpha: 1)
        chromeMat.metalness.contents = 0.94
        chromeMat.roughness.contents = 0.14

        let nibMat = SCNMaterial()
        nibMat.lightingModel = .physicallyBased
        nibMat.diffuse.contents = NSColor(srgbRed: 0.72, green: 0.73, blue: 0.74, alpha: 1)
        nibMat.roughness.contents = 0.42

        // Total length ~ 9.22 u (175.7 mm), radius 0.228 u (8.7 mm OD), oriented along Z.
        let r: Float = 0.228
        let shaftLen: Float = 7.45
        let shaftGeo = SCNCylinder(radius: CGFloat(r), height: CGFloat(shaftLen))
        shaftGeo.radialSegmentCount = 28
        shaftGeo.materials = [whiteGloss]
        let shaftNode = SCNNode(geometry: shaftGeo)
        shaftNode.eulerAngles.x = .pi / 2
        shaftNode.castsShadow = true
        pencil.addChildNode(shaftNode)

        // Chrome band + rounded rear magnetic cap (-Z end)
        let ringGeo = SCNCylinder(radius: CGFloat(r + 0.004), height: 0.09)
        ringGeo.radialSegmentCount = 28
        ringGeo.materials = [chromeMat]
        let ringNode = SCNNode(geometry: ringGeo)
        ringNode.eulerAngles.x = .pi / 2
        ringNode.position = SCNVector3(0, 0, -shaftLen * 0.5 - 0.045)
        pencil.addChildNode(ringNode)

        let capGeo = SCNCapsule(capRadius: CGFloat(r), height: 0.86)
        capGeo.radialSegmentCount = 24
        capGeo.materials = [whiteGloss]
        let capNode = SCNNode(geometry: capGeo)
        capNode.eulerAngles.x = .pi / 2
        capNode.position = SCNVector3(0, 0, -shaftLen * 0.5 - 0.36)
        capNode.castsShadow = true
        pencil.addChildNode(capNode)

        // Tapered white cone + POM writing tip (+Z front-right end)
        let coneH: Float = 0.82
        let coneGeo = SCNCone(topRadius: 0.072, bottomRadius: CGFloat(r), height: CGFloat(coneH))
        coneGeo.radialSegmentCount = 28
        coneGeo.materials = [whiteGloss]
        let coneNode = SCNNode(geometry: coneGeo)
        coneNode.eulerAngles.x = .pi / 2
        coneNode.position = SCNVector3(0, 0, shaftLen * 0.5 + coneH * 0.5)
        coneNode.castsShadow = true
        pencil.addChildNode(coneNode)

        let tipH: Float = 0.24
        let tipGeo = SCNCone(topRadius: 0.022, bottomRadius: 0.072, height: CGFloat(tipH))
        tipGeo.radialSegmentCount = 20
        tipGeo.materials = [nibMat]
        let tipNode = SCNNode(geometry: tipGeo)
        tipNode.eulerAngles.x = .pi / 2
        tipNode.position = SCNVector3(0, 0, shaftLen * 0.5 + coneH + tipH * 0.5)
        pencil.addChildNode(tipNode)
    }

    // MARK: - Carved Coconut-Shell / Dark Wood Footed Goblet (Front-Right Desk)

    static func buildCoconutGoblet(into root: SCNNode) {
        let pos = SIMD3<Float>(30.8, 0.0, 5.4)
        DeskRoomAndMat.addContactShadow(
            at: SIMD3(pos.x, 0.006, pos.z),
            radiusX: 2.05,
            radiusZ: 2.05,
            opacity: 0.56,
            into: root
        )

        let group = SCNNode()
        group.name = "prop.coconutGoblet"
        group.simdPosition = pos
        root.addChildNode(group)

        let tex = makeCoconutShellTexture()
        let shellMat = SCNMaterial()
        shellMat.lightingModel = .physicallyBased
        shellMat.diffuse.contents = tex.diffuse
        shellMat.normal.contents = tex.normal
        shellMat.normal.intensity = 0.28
        shellMat.roughness.contents = 0.44
        shellMat.clearCoat.contents = 0.14
        shellMat.clearCoatRoughness.contents = 0.30

        // Turned wooden foot + stemmed chalice profile with slightly wider hollow thick-walled coconut bowl.
        let profile: [(r: Float, y: Float)] = [
            (0.01, 0.00),
            (1.46, 0.00),
            (1.50, 0.14),
            (1.40, 0.26),
            (0.95, 0.44),
            (0.64, 0.72),
            (0.58, 1.05),
            (0.92, 1.28),
            (1.66, 1.72),
            (2.26, 2.38),
            (2.48, 3.06),
            (2.50, 3.60),
            (2.40, 3.72),
            (2.28, 3.68),
            (2.20, 3.08),
            (1.96, 2.46),
            (1.42, 1.94),
            (0.74, 1.62),
            (0.01, 1.54),
        ]
        let geo = MeshBuilder.lathe(profile: profile, segments: 48)
        geo.materials = [shellMat]
        let node = SCNNode(geometry: geo)
        node.castsShadow = true
        group.addChildNode(node)
    }

    // MARK: - Loose White USB-C Cable Tip (Back-Left of Mat Beside AirPods)

    static func buildLooseWhiteUSBCTip(into root: SCNNode) {
        let whiteCable = SCNMaterial()
        whiteCable.lightingModel = .physicallyBased
        whiteCable.diffuse.contents = NSColor(srgbRed: 0.82, green: 0.82, blue: 0.815, alpha: 1)
        whiteCable.roughness.contents = 0.46

        let chromeMat = SCNMaterial()
        chromeMat.lightingModel = .physicallyBased
        chromeMat.diffuse.contents = NSColor(white: 0.78, alpha: 1)
        chromeMat.metalness.contents = 0.92
        chromeMat.roughness.contents = 0.16

        let cordR: Float = 0.072
        let matCableY = DeskRoomAndMat.matTopY + cordR
        // Tucks over the rear desk rim (z = -25.60), threads cleanly through the gap between
        // pothos bowl #1 (right edge -17.90) and #2 (left edge -16.75), curves behind the AirPods case
        // (x = -16.6, z = -7.2), and aligns the USB-C plug coaxially with the final cord tangent.
        var path = MeshBuilder.catmullRom([
            SIMD3(-17.45, -1.60, -25.90),
            SIMD3(-17.45, -0.20, -25.82),
            SIMD3(-17.45, cordR, -25.45),
            SIMD3(-17.40, cordR, -22.50),
            SIMD3(-17.32, cordR, -15.00),
            SIMD3(-17.24, cordR, -11.75),
            SIMD3(-16.98, matCableY * 0.70, -11.16),
            SIMD3(-16.50, matCableY, -10.55),
            SIMD3(-15.75, matCableY, -10.02),
            SIMD3(-14.90, matCableY, -9.55),
        ], samplesPerSegment: 8)
        for i in 0..<path.count where path[i].z > -25.55 {
            let minY = path[i].z >= -10.92 ? matCableY : cordR
            path[i].y = max(minY, path[i].y)
        }
        let cordGeo = MeshBuilder.tube(points: path, radius: cordR, segments: 12)
        cordGeo.materials = [whiteCable]
        let cordNode = SCNNode(geometry: cordGeo)
        cordNode.castsShadow = true
        root.addChildNode(cordNode)

        let endPt = path.last ?? SIMD3(-14.90, matCableY, -9.55)
        let prevPt = path.count >= 2 ? path[path.count - 2] : SIMD3(-15.75, matCableY, -10.02)
        let endDir = simd_normalize(SIMD3<Float>(endPt.x - prevPt.x, 0, endPt.z - prevPt.z))
        let boot = SCNNode()
        boot.simdPosition = SIMD3(endPt.x, DeskRoomAndMat.matTopY, endPt.z)
        boot.eulerAngles.y = CGFloat(atan2(endDir.x, endDir.z))
        root.addChildNode(boot)

        // Tapered strain-relief collar bridging cord end seamlessly into the white plug overmold.
        let strainGeo = MeshBuilder.tube(
            points: [SIMD3(0, cordR, -0.04), SIMD3(0, cordR, 0.04), SIMD3(0, 0.115, 0.12), SIMD3(0, 0.145, 0.20)],
            radius: cordR, radii: [cordR * 0.98, cordR * 1.15, cordR * 1.28, cordR * 1.38], segments: 12, capEnds: false
        )
        strainGeo.materials = [whiteCable]
        let strainNode = SCNNode(geometry: strainGeo)
        strainNode.castsShadow = true
        boot.addChildNode(strainNode)

        // USB-C plug, to scale (1 unit = 19.05 mm): a rounded white overmold about 11 x 6 x 19 mm, then the
        // 8.4 x 2.6 mm metal shell with fully rounded sides and the dark opening at its tip.
        let sleeveGeo = MeshBuilder.roundedSlab(width: 0.58, height: 0.30, depth: 1.00, cornerRadius: 0.14, bevel: 0.05)
        sleeveGeo.materials = [whiteCable]
        let sleeve = SCNNode(geometry: sleeveGeo)
        sleeve.position = SCNVector3(0, 0.0, 0.66)
        sleeve.castsShadow = true
        boot.addChildNode(sleeve)

        let shellGeo = MeshBuilder.roundedSlab(width: 0.44, height: 0.136, depth: 0.36, cornerRadius: 0.066, bevel: 0.012)
        shellGeo.materials = [chromeMat]
        let shell = SCNNode(geometry: shellGeo)
        shell.position = SCNVector3(0, 0.082, 1.33)
        boot.addChildNode(shell)

        let openingMat = SCNMaterial()
        openingMat.lightingModel = .physicallyBased
        openingMat.diffuse.contents = NSColor(white: 0.02, alpha: 1)
        openingMat.roughness.contents = 0.6
        let openingGeo = MeshBuilder.roundedSlab(width: 0.36, height: 0.066, depth: 0.02, cornerRadius: 0.03, bevel: 0.004)
        openingGeo.materials = [openingMat]
        let opening = SCNNode(geometry: openingGeo)
        opening.position = SCNVector3(0, 0.082, 1.512)
        boot.addChildNode(opening)
    }

    // MARK: - Procedural Textures for Desk Clutter

    private static func makeOrangeLeatherTexture() -> (diffuse: CGImage, normal: CGImage) {
        let w = 256, h = 256
        var hf = [Float](repeating: 0, count: w * h)
        let diffuse = DeskTextures.makePixelImage(w, h) { ptr, _, _, _ in
            for row in 0..<h {
                let fy = Float(row) / Float(h - 1)
                let rowOff = row * w
                for col in 0..<w {
                    let fx = Float(col) / Float(w - 1)
                    let pebble = DeskTextures.tileableNoise2D(fx * 28, fy * 28, periodX: 28, periodY: 28, 0xA91E)
                    let micro = DeskTextures.hash2D(col, row, 0xA91F)
                    let grain = pebble * 0.72 + micro * 0.28
                    let idx = rowOff + col
                    hf[idx] = grain

                    // Subtle tonal perimeter saddle stitching matching IMG_1858 coral-orange leather.
                    let mx = min(fx, 1.0 - fx)
                    let my = min(fy, 1.0 - fy)
                    let mMin = min(mx, my)
                    let onMargin = abs(mMin - 0.055) < 0.007
                    let dashPhase = ((abs(mx - 0.055) < 0.007) ? (fy * 46.0) : (fx * 46.0))
                    let stitchDash = onMargin && (sin(dashPhase * .pi * 2.0) > 0.20)

                    let shade = 0.90 + grain * 0.16
                    var r = 0.84 * shade
                    var g = 0.27 * shade
                    var b = 0.13 * shade
                    if stitchDash {
                        r *= 0.78; g *= 0.72; b *= 0.68
                        hf[idx] += 0.22
                    }
                    let p = idx * 4
                    ptr[p]     = DeskTextures.clampByte(r)
                    ptr[p + 1] = DeskTextures.clampByte(g)
                    ptr[p + 2] = DeskTextures.clampByte(b)
                    ptr[p + 3] = 255
                }
            }
        }
        let normal = DeskTextures.normalFromHeight(hf, width: w, height: h, strength: 1.45)
        return (diffuse, normal)
    }

    private static func makeCoconutShellTexture() -> (diffuse: CGImage, normal: CGImage) {
        let w = 512, h = 512
        var hf = [Float](repeating: 0, count: w * h)
        let diffuse = DeskTextures.makePixelImage(w, h) { ptr, _, _, _ in
            for row in 0..<h {
                let v = Float(row) / Float(h - 1)
                let rowOff = row * w
                // Interior profile runs along the inner wall (v > 0.62 in lathe UV v): dark coconut brown with radial fibrous streaks.
                let isInterior = DeskTextures.smoothstep(0.60, 0.66, v)
                let latheGroove = sin(v * 76.0) * 0.5 + 0.5
                let rimFade = DeskTextures.smoothstep(0.64, 0.74, v)
                let bottomShade = 1.0 - 0.28 * DeskTextures.smoothstep(0.84, 1.0, v)
                for col in 0..<w {
                    let u = Float(col) / Float(w - 1)
                    // Organic speckled coconut-shell flecks matching IMG_1866 (rounded warm-tan fibrous dots, not vertical stripes).
                    let mottle = DeskTextures.tileableNoise2D(u * 12, v * 14, periodX: 12, periodY: 14, 0xC0C0)
                    let fleckLarge = DeskTextures.tileableNoise2D(u * 26, v * 28, periodX: 26, periodY: 28, 0xC0C1)
                    let fleckMed = DeskTextures.tileableNoise2D(u * 54, v * 58, periodX: 54, periodY: 58, 0xC0C2)
                    let fleckFine = DeskTextures.tileableNoise2D(u * 116, v * 124, periodX: 116, periodY: 124, 0xC0C3)
                    let fleckMix = fleckLarge * 0.46 + fleckMed * 0.36 + fleckFine * 0.18
                    let speckle = DeskTextures.smoothstep(0.56, 0.78, fleckMix) * rimFade

                    let outR: Float = 0.082 + mottle * 0.036 + latheGroove * 0.012
                    let outG: Float = 0.044 + mottle * 0.020 + latheGroove * 0.006
                    let outB: Float = 0.024 + mottle * 0.011 + latheGroove * 0.003

                    let inBase = (0.115 + mottle * 0.040) * bottomShade
                    let inR: Float = inBase + speckle * 0.34
                    let inG: Float = inBase * 0.58 + speckle * 0.24
                    let inB: Float = inBase * 0.34 + speckle * 0.145

                    let r = outR * (1 - isInterior) + inR * isInterior
                    let g = outG * (1 - isInterior) + inG * isInterior
                    let b = outB * (1 - isInterior) + inB * isInterior

                    let idx = rowOff + col
                    let outerH = mottle * 0.30 + latheGroove * 0.18
                    let innerH = fleckMix * 0.55 + mottle * 0.20
                    hf[idx] = outerH * (1 - isInterior) + innerH * isInterior
                    let p = idx * 4
                    ptr[p]     = DeskTextures.clampByte(r)
                    ptr[p + 1] = DeskTextures.clampByte(g)
                    ptr[p + 2] = DeskTextures.clampByte(b)
                    ptr[p + 3] = 255
                }
            }
        }
        let normal = DeskTextures.normalFromHeight(hf, width: w, height: h, strength: 1.05)
        return (diffuse, normal)
    }
}
