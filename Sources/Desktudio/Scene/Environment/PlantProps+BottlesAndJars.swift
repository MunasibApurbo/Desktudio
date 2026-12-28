import SceneKit
import AppKit
import simd

extension PlantProps {

    // MARK: - Tall Glass Bottle with Lucky Bamboo

    static func buildTallBottlePlant(at pos: SIMD3<Float>, into root: SCNNode) {
        let group = SCNNode()
        group.simdPosition = pos
        root.addChildNode(group)

        DeskRoomAndMat.addContactShadow(
            at: SIMD3(pos.x, 0.005, pos.z),
            radiusX: 2.1,
            radiusZ: 2.1,
            opacity: 0.58,
            into: root
        )

        // Outer glass bottle shell + thick base puck + smooth tall-shoulder optical water volume (IMG_1862/1863)
        let bottleOuterProfile: [(r: Float, y: Float)] = [
            (0.01, 0.0), (1.96, 0.0), (2.18, 0.35), (2.18, 5.75),
            (2.06, 6.65), (1.68, 7.65), (1.16, 8.65), (0.82, 9.45), (0.82, 10.9),
            (0.94, 11.15), (0.84, 11.24), (0.68, 11.14)
        ]
        let bottleBaseProfile: [(r: Float, y: Float)] = [
            (0.01, 0.02), (1.95, 0.02), (2.12, 0.32), (1.98, 0.48), (0.01, 0.48)
        ]
        let bottleWaterProfile: [(r: Float, y: Float)] = [
            (0.01, 0.49), (1.94, 0.50), (1.99, 1.40), (1.99, 5.45),
            (1.94, 6.25), (1.84, 6.72), (1.72, 7.05)
        ]
        addGlassVesselAndWater(
            outerProfile: bottleOuterProfile,
            basePuckProfile: bottleBaseProfile,
            waterProfile: bottleWaterProfile,
            waterTopRadius: 1.72,
            waterTopY: 7.05,
            segments: 48,
            causticPos: pos,
            causticRadius: 2.6,
            into: group,
            causticRoot: root
        )

        // Subtle ROPP screw-thread ridges around bottle neck
        var bottleThreadPts = [SIMD3<Float>]()
        let bottleTurns: Float = 2.2
        let bottleThreadSteps = 44
        for i in 0...bottleThreadSteps {
            let t = Float(i) / Float(bottleThreadSteps)
            let a = t * bottleTurns * 2 * .pi
            let r: Float = 0.835 + 0.018 * sin(min(1, t * 8) * .pi * 0.5) * sin(min(1, (1 - t) * 8) * .pi * 0.5)
            let y: Float = 10.35 + t * 0.60
            bottleThreadPts.append(SIMD3(r * cos(a), y, r * sin(a)))
        }
        let bThreadGeo = MeshBuilder.tube(points: bottleThreadPts, radius: 0.022, segments: 5)
        bThreadGeo.materials = [glassThreadMat]
        let bThreadNode = SCNNode(geometry: bThreadGeo)
        bThreadNode.renderingOrder = 4
        bThreadNode.castsShadow = false
        group.addChildNode(bThreadNode)

        // Compact reddish-brown fibrous root coil resting cleanly on bottom of clear bottle (IMG_1862/1863)
        for rIdx in 0..<24 {
            var state = UInt64(rIdx * 6133 + 4219)
            func nextF() -> Float {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return Float((state >> 33) & 0xFFFF) / 65535.0
            }
            let baseA = nextF() * 2 * .pi
            let spinDir: Float = nextF() > 0.48 ? 1.0 : -1.0
            let twist = spinDir * (2.2 + nextF() * 3.4)
            let startY: Float = 0.54 + nextF() * 0.32
            let peakY: Float = 0.62 + nextF() * 0.44
            let spread: Float = 0.72 + nextF() * 1.02
            var rPts = [SIMD3<Float>]()
            for s in 0...11 {
                let t = Float(s) / 11.0
                let a = baseA + t * twist + 0.35 * sin(t * 7.5 + Float(rIdx))
                let rr = 0.12 + spread * pow(t, 0.72) * (0.85 + 0.22 * sin(t * 6.0))
                let arch = sin(t * .pi) * (peakY - 0.52)
                let y = max(0.50, startY * (1.0 - t) + (0.52 + nextF() * 0.14) * t + arch * 0.45)
                rPts.append(SIMD3(-0.18 + min(1.78, rr) * cos(a), min(1.18, y), 0.04 + min(1.78, rr) * sin(a)))
            }
            let smoothPts = MeshBuilder.catmullRom(rPts, samplesPerSegment: 3)
            let radii = linearRadii(count: smoothPts.count, from: 0.022, to: 0.008)
            let rGeo = MeshBuilder.tube(points: smoothPts, radius: 0.022, radii: radii, segments: 5)
            rGeo.materials = [rIdx % 2 == 0 ? copperRootMat : rootMat]
            let rNode = SCNNode(geometry: rGeo)
            rNode.renderingOrder = 2
            rNode.castsShadow = false
            group.addChildNode(rNode)
        }

        // Single thick segmented lucky bamboo cane emerging through the bottle neck (IMG_1862/1863)
        let caneCtrl: [SIMD3<Float>] = [
            SIMD3(-0.26, 0.50, 0.05),
            SIMD3(-0.14, 4.80, 0.03),
            SIMD3(0.04, 11.00, 0.01),
            SIMD3(0.08, 15.60, -0.01),
            SIMD3(0.04, 19.60, -0.02),
        ]
        let bambooNodes: [Float] = [0.11, 0.23, 0.36, 0.49, 0.62, 0.74, 0.85, 0.94]
        let canePts = MeshBuilder.catmullRom(caneCtrl, samplesPerSegment: 10)
        let caneRadii = caneRadii(count: canePts.count, from: 0.24, to: 0.13, nodeFractions: bambooNodes, swell: 0.12)
        let caneGeo = MeshBuilder.uvTube(
            points: canePts,
            radius: 0.24,
            radii: caneRadii,
            segments: 14,
            uvLengthScale: 1.0 / arcLength(of: canePts)
        )
        caneGeo.materials = [bambooCaneMat]
        let caneNode = SCNNode(geometry: caneGeo)
        caneNode.castsShadow = true
        group.addChildNode(caneNode)

        // 8 substantial broad arching Dracaena lance blades matching IMG_1863 silhouette
        let leafSpecs: [(ctrl: [SIMD3<Float>], width: Float, roll: Float)] = [
            // 1. Lower-left broad leaf rising from mid-cane and arching gracefully left
            ([SIMD3(-0.02, 12.20, 0.04), SIMD3(-1.10, 14.35, 0.18), SIMD3(-2.60, 15.85, 0.30), SIMD3(-4.15, 16.05, 0.42), SIMD3(-5.15, 15.20, 0.50)], 1.28, 0.22),
            // 2. Lower-right broad leaf arcing out and downward-right above jar
            ([SIMD3(0.06, 13.85, 0.02), SIMD3(1.25, 15.55, 0.22), SIMD3(2.65, 15.45, 0.45), SIMD3(3.65, 13.90, 0.62), SIMD3(4.10, 12.35, 0.74)], 1.38, -0.24),
            // 3. Mid-right sweeping horizontal-arch leaf
            ([SIMD3(0.08, 16.40, 0.00), SIMD3(1.55, 17.85, 0.10), SIMD3(3.45, 18.25, 0.18), SIMD3(5.25, 18.00, 0.16), SIMD3(6.65, 17.45, 0.10)], 1.24, -0.14),
            // 4. Mid-left broad arching leaf curving forward-left
            ([SIMD3(0.02, 17.10, 0.03), SIMD3(-1.25, 18.95, 0.32), SIMD3(-2.85, 19.65, 0.56), SIMD3(-4.45, 19.10, 0.72), SIMD3(-5.45, 17.95, 0.80)], 1.48, 0.18),
            // 5. Tall dominant upper-right spear blade reaching high (IMG_1863 apex)
            ([SIMD3(0.05, 18.40, -0.02), SIMD3(0.75, 21.10, -0.08), SIMD3(1.90, 23.60, -0.14), SIMD3(3.15, 25.55, -0.16), SIMD3(4.15, 26.75, -0.18)], 1.34, 0.26),
            // 6. Upper-left high sweeping blade
            ([SIMD3(-0.02, 18.60, -0.02), SIMD3(-1.10, 20.85, -0.10), SIMD3(-2.85, 22.40, -0.14), SIMD3(-4.75, 22.85, -0.08), SIMD3(-6.10, 22.35, 0.04)], 1.30, -0.18),
            // 7. Front-left forward-draping crown leaf
            ([SIMD3(0.04, 17.85, 0.04), SIMD3(-0.55, 19.15, 1.05), SIMD3(-1.25, 19.20, 2.20), SIMD3(-1.85, 18.10, 3.10)], 1.22, 0.10),
            // 8. Back-right upper depth leaf
            ([SIMD3(0.06, 17.65, -0.04), SIMD3(1.15, 19.65, -0.68), SIMD3(2.45, 20.85, -1.38), SIMD3(3.55, 20.90, -1.95)], 1.15, 0.16),
        ]

        for spec in leafSpecs {
            let spine = MeshBuilder.catmullRom(spec.ctrl, samplesPerSegment: 7)
            let leafGeo = MeshBuilder.curvedLeaf(
                spine: spine,
                width: spec.width,
                sheathLengthFraction: 0.14,
                baseWidthFraction: 0.20,
                midribFold: 0.18,
                edgeCurl: 0.08,
                waveAmp: 0.028,
                roll: spec.roll,
                cols: 12
            )
            leafGeo.materials = [bambooLeafMat]
            let lNode = SCNNode(geometry: leafGeo)
            lNode.castsShadow = true
            group.addChildNode(lNode)
        }

        // Slender rolled apical shoot at the crown concealing the cane apex
        let apicalSpine = MeshBuilder.catmullRom([
            SIMD3(0.04, 19.00, -0.02),
            SIMD3(0.08, 20.15, -0.03),
            SIMD3(0.18, 21.55, -0.06),
        ], samplesPerSegment: 5)
        let apicalLeafGeo = MeshBuilder.curvedLeaf(
            spine: apicalSpine,
            width: 0.44,
            sheathLengthFraction: 0.18,
            baseWidthFraction: 0.24,
            midribFold: 0.44,
            edgeCurl: 0.03,
            waveAmp: 0.01,
            lateralHint: SIMD3(0.9, 0, 0.4),
            cols: 8
        )
        apicalLeafGeo.materials = [bambooLeafMat]
        let apicalNode = SCNNode(geometry: apicalLeafGeo)
        apicalNode.castsShadow = true
        group.addChildNode(apicalNode)

        let shootCoreGeo = MeshBuilder.tube(
            points: apicalSpine,
            radius: 0.06,
            radii: linearRadii(count: apicalSpine.count, from: 0.06, to: 0.016),
            segments: 6
        )
        shootCoreGeo.materials = [paleStemMat]
        group.addChildNode(SCNNode(geometry: shootCoreGeo))
    }

    // MARK: - Rounded-Square Wide-Mouth Mason Jar with Dieffenbachia

    static func buildMasonJarPlant(at pos: SIMD3<Float>, into root: SCNNode) {
        let group = SCNNode()
        group.simdPosition = pos
        root.addChildNode(group)

        DeskRoomAndMat.addContactShadow(
            at: SIMD3(pos.x, 0.005, pos.z),
            radiusX: 2.6,
            radiusZ: 2.6,
            opacity: 0.60,
            into: root
        )

        // Continuous superellipse chunky greenish-tint ribbed pickle/mason jar (IMG_1862/1863/1867)
        let jarExponent: Float = 3.25
        let jarSegments = 56
        let jarOuterProfile: [(r: Float, y: Float, squareness: Float)] = [
            (0.01, 0.00, 0.0),
            (2.22, 0.00, 0.15),
            (2.44, 0.28, 0.65),
            (2.48, 0.72, 1.00),
            (2.38, 1.10, 1.00), // Molded lower horizontal grip rib
            (2.48, 1.50, 1.00),
            (2.38, 1.92, 1.00),
            (2.48, 2.34, 1.00),
            (2.38, 2.76, 1.00),
            (2.48, 3.20, 1.00),
            (2.46, 4.18, 0.96),
            (2.26, 4.70, 0.58),
            (2.08, 5.18, 0.12),
            (2.08, 5.95, 0.0),
            (1.94, 6.02, 0.0),
            (1.88, 5.92, 0.0),
        ]
        let jarBaseProfile: [(r: Float, y: Float, squareness: Float)] = [
            (0.01, 0.02, 0.0),
            (2.20, 0.02, 0.15),
            (2.40, 0.28, 0.65),
            (2.30, 0.44, 0.90),
            (0.01, 0.44, 0.0),
        ]
        let jarWaterProfile: [(r: Float, y: Float, squareness: Float)] = [
            (0.01, 0.45, 0.0),
            (2.18, 0.45, 0.88),
            (2.28, 0.78, 1.00),
            (2.28, 4.08, 0.98),
            (2.14, 4.55, 0.65),
            (2.00, 4.92, 0.35),
        ]

        addGlassVesselAndWater(
            outerGeometry: roundedVesselGeometry(profile: jarOuterProfile, exponent: jarExponent, segments: jarSegments),
            baseGeometry: roundedVesselGeometry(profile: jarBaseProfile, exponent: jarExponent, segments: jarSegments),
            waterGeometry: roundedVesselGeometry(profile: jarWaterProfile, exponent: jarExponent, segments: jarSegments),
            waterTopProfileRadius: 2.00,
            waterTopSquareness: 0.35,
            squareExponent: jarExponent,
            waterTopY: 4.92,
            segments: jarSegments,
            greenTinted: true,
            causticPos: pos,
            causticRadius: 3.3,
            into: group,
            causticRoot: root
        )

        // Helical raised glass screw-thread ridges wrapping around the wide jar neck
        var threadPts = [SIMD3<Float>]()
        let turns: Float = 2.15
        let steps = 56
        for i in 0...steps {
            let t = Float(i) / Float(steps)
            let a = t * turns * 2 * .pi
            let r: Float = 2.11 + 0.045 * sin(min(1, t * 8) * .pi * 0.5) * sin(min(1, (1 - t) * 8) * .pi * 0.5)
            let y: Float = 5.38 + t * 0.52
            threadPts.append(SIMD3(r * cos(a), y, r * sin(a)))
        }
        let threadGeo = MeshBuilder.tube(points: threadPts, radius: 0.046, segments: 6)
        threadGeo.materials = [greenFrontGlassMat]
        let threadNode = SCNNode(geometry: threadGeo)
        threadNode.renderingOrder = 4
        threadNode.castsShadow = false
        group.addChildNode(threadNode)

        // Chunky diagonal submerged dieffenbachia cane leaning bottom-right -> upper-left through jar rim
        let caneCtrl: [SIMD3<Float>] = [
            SIMD3(1.18, 0.52, 0.14),
            SIMD3(0.74, 2.05, 0.11),
            SIMD3(0.18, 3.80, 0.08),
            SIMD3(-0.56, 6.20, 0.05),
        ]
        let dieffNodes: [Float] = [0.12, 0.28, 0.44, 0.60, 0.76, 0.90]
        let canePts = MeshBuilder.catmullRom(caneCtrl, samplesPerSegment: 10)
        let caneRadii = caneRadii(count: canePts.count, from: 0.34, to: 0.24, nodeFractions: dieffNodes, swell: 0.09)
        let caneGeo = MeshBuilder.uvTube(
            points: canePts,
            radius: 0.26,
            radii: caneRadii,
            segments: 14,
            uvLengthScale: 1.0 / arcLength(of: canePts)
        )
        caneGeo.materials = [dieffCaneMat]
        let caneNode = SCNNode(geometry: caneGeo)
        caneNode.renderingOrder = 2
        caneNode.castsShadow = false
        group.addChildNode(caneNode)

        // Lush aquatic root tangle sprouting from submerged cane nodes through jar water
        for rIdx in 0..<26 {
            var state = UInt64(rIdx * 11003 + 9187)
            func nextF() -> Float {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return Float((state >> 33) & 0xFFFF) / 65535.0
            }
            let nodeFrac = 0.06 + nextF() * 0.58
            let anchorIdx = min(canePts.count - 1, max(0, Int(nodeFrac * Float(canePts.count - 1))))
            let anchor = canePts[anchorIdx]
            let angle = nextF() * 2 * .pi
            let reach = 0.72 + nextF() * 1.32
            let target = SIMD3<Float>(
                max(-1.82, min(1.82, anchor.x + reach * cos(angle) - 0.30)),
                0.50 + nextF() * (rIdx < 8 ? 1.05 : 0.38),
                max(-1.82, min(1.82, anchor.z + reach * sin(angle)))
            )
            let mid1 = SIMD3<Float>(
                max(-1.82, min(1.82, anchor.x + (target.x - anchor.x) * 0.38 + (nextF() - 0.5) * 0.45)),
                max(0.55, anchor.y * 0.62 + target.y * 0.38),
                max(-1.82, min(1.82, anchor.z + (target.z - anchor.z) * 0.38 + (nextF() - 0.5) * 0.45))
            )
            let mid2 = SIMD3<Float>(
                max(-1.82, min(1.82, anchor.x + (target.x - anchor.x) * 0.75 + (nextF() - 0.5) * 0.52)),
                max(0.51, target.y + 0.20 * nextF()),
                max(-1.82, min(1.82, anchor.z + (target.z - anchor.z) * 0.75 + (nextF() - 0.5) * 0.52))
            )
            let rPts = MeshBuilder.catmullRom([anchor, mid1, mid2, target], samplesPerSegment: 4)
            let rRadii = linearRadii(count: rPts.count, from: 0.024, to: 0.008)
            let rGeo = MeshBuilder.tube(points: rPts, radius: 0.024, radii: rRadii, segments: 5)
            rGeo.materials = [rIdx % 3 == 0 ? copperRootMat : rootMat]
            let rNode = SCNNode(geometry: rGeo)
            rNode.renderingOrder = 2
            rNode.castsShadow = false
            group.addChildNode(rNode)

            if rIdx % 2 == 0 {
                let brAnchor = rPts[rPts.count / 2]
                let brEnd = SIMD3<Float>(
                    max(-1.82, min(1.82, brAnchor.x + (nextF() - 0.5) * 0.85)),
                    0.50 + nextF() * 0.28,
                    max(-1.82, min(1.82, brAnchor.z + (nextF() - 0.5) * 0.85))
                )
                let brPts = MeshBuilder.catmullRom([brAnchor, brEnd], samplesPerSegment: 3)
                let brGeo = MeshBuilder.tube(points: brPts, radius: 0.013, radii: linearRadii(count: brPts.count, from: 0.013, to: 0.006), segments: 5)
                brGeo.materials = [rootMat]
                let brNode = SCNNode(geometry: brGeo)
                brNode.renderingOrder = 2
                brNode.castsShadow = false
                group.addChildNode(brNode)
            }
        }

        // Emerged curved petiole rising continuously from cane apex into broad spotted blade midrib
        let petioleCtrl: [SIMD3<Float>] = [
            SIMD3(-0.56, 6.08, 0.05),
            SIMD3(-0.84, 7.10, 0.12),
            SIMD3(-1.12, 8.20, 0.22),
            SIMD3(-1.42, 9.45, 0.37),
            SIMD3(-1.74, 10.65, 0.56),
            SIMD3(-2.06, 11.75, 0.72),
            SIMD3(-2.34, 12.60, 0.81),
            SIMD3(-2.58, 13.25, 0.85),
        ]
        let petiolePts = MeshBuilder.catmullRom(petioleCtrl, samplesPerSegment: 8)
        let petioleRadii = linearRadii(count: petiolePts.count, from: 0.165, to: 0.020)
        let petioleGeo = MeshBuilder.tube(points: petiolePts, radius: 0.165, radii: petioleRadii, segments: 10)
        petioleGeo.materials = [paleStemMat]
        let petioleNode = SCNNode(geometry: petioleGeo)
        petioleNode.castsShadow = true
        group.addChildNode(petioleNode)

        // Tightly rolled upright new spear shoot protruding vertically out the apex (IMG_1862/1863)
        let spearCtrl: [SIMD3<Float>] = [
            SIMD3(-0.56, 6.10, 0.05),
            SIMD3(-0.50, 7.75, 0.02),
            SIMD3(-0.42, 9.60, -0.02),
            SIMD3(-0.34, 11.35, -0.05),
        ]
        let spearPts = MeshBuilder.catmullRom(spearCtrl, samplesPerSegment: 7)
        let spearGeo = MeshBuilder.curvedLeaf(
            spine: spearPts,
            width: 0.42,
            sheathLengthFraction: 0.20,
            baseWidthFraction: 0.32,
            midribFold: 0.48,
            edgeCurl: 0.05,
            waveAmp: 0.008,
            lateralHint: SIMD3(0.85, 0, 0.52),
            cols: 8
        )
        spearGeo.materials = [dieffLeafMat]
        let spearNode = SCNNode(geometry: spearGeo)
        spearNode.castsShadow = true
        group.addChildNode(spearNode)

        let spearStemGeo = MeshBuilder.tube(
            points: spearPts,
            radius: 0.085,
            radii: linearRadii(count: spearPts.count, from: 0.085, to: 0.016),
            segments: 7
        )
        spearStemGeo.materials = [paleStemMat]
        let spearStemNode = SCNNode(geometry: spearStemGeo)
        spearStemNode.castsShadow = true
        group.addChildNode(spearStemNode)

        // Single broad arching white-speckled cutting leaf angling forward-left (IMG_1862/1863)
        let leafSpine = MeshBuilder.catmullRom([
            SIMD3(-1.32, 8.80, 0.24),
            SIMD3(-1.78, 10.10, 0.48),
            SIMD3(-2.35, 11.40, 0.68),
            SIMD3(-2.85, 12.50, 0.80),
            SIMD3(-3.25, 13.35, 0.84),
        ], samplesPerSegment: 8)
        let leafGeo = MeshBuilder.curvedLeaf(
            spine: leafSpine,
            width: 2.72,
            sheathLengthFraction: 0.10,
            baseWidthFraction: 0.22,
            midribFold: 0.14,
            edgeCurl: 0.05,
            waveAmp: 0.022,
            lateralHint: SIMD3(0.55, 0, 0.84),
            cols: 12
        )
        leafGeo.materials = [dieffLeafMat]
        let leafNode = SCNNode(geometry: leafGeo)
        leafNode.castsShadow = true
        group.addChildNode(leafNode)
    }
}
