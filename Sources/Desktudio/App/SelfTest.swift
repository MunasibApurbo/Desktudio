import SwiftUI
import AppKit
import Carbon.HIToolbox
import SceneKit
import Metal
import simd

/// `Desktudio --selftest`: exercises the real keyboard through the same code the app uses.
/// Pass --offline to skip live device checks and audio capture.
enum SelfTest {
    private static var failures = 0
    private static var finished = false
    private static var btInfo: BluetoothDeviceInfo?

    private static let sampleMacros: [[MacroStep]] = [
        [MacroStep(kind: .text, text: "Hello, E68!"), MacroStep(kind: .delay, milliseconds: 250), MacroStep(kind: .tap, key: 0x28)],
        [MacroStep(kind: .down, key: 0xE3), MacroStep(kind: .tap, key: 0x06), MacroStep(kind: .up, key: 0xE3)],
    ] + Array(repeating: [], count: 14)

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if !ok { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  (\(detail))")")
    }

    static func run() -> Never {
        let offline = CommandLine.arguments.contains("--offline")
        check("Desk frame rates respect power limits and background activity",
              DeskFrameBudget.fps(active: true, live: true, constrained: false) == 60 &&
              DeskFrameBudget.fps(active: true, live: true, constrained: true) == 30 &&
              DeskFrameBudget.fps(active: false, live: true, constrained: false) == 12 &&
              DeskFrameBudget.fps(active: false, live: false, constrained: true) == 6)
        runOfflineTests(offline: offline)
        if offline || failures > 0 { finish() }

        let hid = HIDTransport()
        let bluetooth = BluetoothMonitor()
        bluetooth.onConnect = { info in
            btInfo = info
        }
        hid.onConnect = { info in
            guard !finished else { return }
            finished = true
            bluetooth.stop()
            DispatchQueue.global().async { executeVIA(hid, info) }
        }
        hid.start()
        bluetooth.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            guard !finished else { return }
            finished = true
            bluetooth.stop()
            if let bt = btInfo {
                check("Bluetooth keyboard detected", true, "\(bt.product) (\(bt.hardwareID), \(bt.link), address \(bt.formattedAddress))")
            }
            print("INFO  No USB/2.4G keyboard connected; skipped VIA EEPROM checks")
            finish()
        }
        RunLoop.main.run()
        exit(0)
    }

    private static func runOfflineTests(offline: Bool) {
        for scheme in [ColorScheme.light, .dark] {
            for contrast in [false, true] {
                let solid = GlassResolver(preference: .solid, scheme: scheme, reduceTransparency: false, highContrast: contrast)
                let reduced = GlassResolver(preference: .glass, scheme: scheme, reduceTransparency: true, highContrast: contrast)
                let glass = GlassResolver(preference: .glass, scheme: scheme, reduceTransparency: false, highContrast: contrast)
                check("Glass and opaque surfaces (\(scheme), increased contrast \(contrast))",
                      !glass.isSolid && reduced.isSolid && solid.isSolid
                      && reduced.solidFill == BrandSolid.surface(isDark: scheme == .dark)
                      && reduced.primaryInk == solid.primaryInk
                      && reduced.fill(.card) == solid.fill(.card)
                      && reduced.rimWidth == (contrast ? 1.25 : 0.8))
            }
        }

        var restoredValue = 0
        do {
            try temporaryChange {
                restoredValue = 1
                throw HIDError.verifyFailed("Simulated readback failure")
            } restore: {
                restoredValue = 0
            }
            check("Propagate failed readback", false)
        } catch {
            check("Restore original value after failed readback", restoredValue == 0)
        }

        // Test 1: Macro codec round-trip & edge cases
        let image = MacroCodec.image(sampleMacros)
        let decoded = MacroCodec.split(image + [UInt8](repeating: 0, count: 64), count: 16)
        check("macro codec round-trips", MacroCodec.image(decoded) == image)
        let edgeEncoded = MacroCodec.encode([MacroStep(kind: .tap, key: 0), MacroStep(kind: .text, text: "a\tb\nc")])
        let edgeDecoded = MacroCodec.decode(edgeEncoded)
        let malformedDecoded = MacroCodec.decode([0x01, 0x04, UInt8(ascii: "1"), UInt8(ascii: "2"), UInt8(ascii: "x")])
        check("macro codec skips key=0, handles tabs/newlines & malformed delays",
              !edgeEncoded.contains(0)
              && edgeDecoded.count == 5
              && edgeDecoded[1].kind == .tap && edgeDecoded[1].key == 0x2B
              && edgeDecoded[3].kind == .tap && edgeDecoded[3].key == 0x28
              && malformedDecoded.count == 1 && malformedDecoded[0].kind == .text && malformedDecoded[0].text == "x")

        // Test 2: Layout integrity (67 keys + 3 knob actions = 70 unique slots)
        check("layout has 67 keys + 3 knob actions", Layout.keys.count == 67 && Layout.all.count == 70)
        check("layout positions are unique", Set(Layout.all.map(\.index)).count == 70)
        check("DS21 lighting catalog covers modes 0–44 and matches E-68 PRO's 18 effects",
              DS21LightingCatalog.effects.count == 45
              && DS21LightingCatalog.selectableEffects.count == LightingCatalog.selectableEffects.count
              && DS21LightingCatalog.selectableEffects.map(\.name) == LightingCatalog.selectableEffects.map(\.name)
              && Set(DS21LightingCatalog.selectableEffects.map(\.id)).count == 18
              && Set(DS21LightingCatalog.effects.map(\.id)) == Set(0...44)
              && DS21LightingCatalog.defaultEffect == 1
              && DS21LightingCatalog.isStatic(1)
              && !DS21LightingCatalog.isStatic(13)
              && DS21LightingCatalog.isReactive(33)
              && DS21LightingCatalog.isReactive(44)
              && !DS21LightingCatalog.isReactive(25)
              && (0...9).allSatisfy { DS21LightingState.brightnessLevel(raw: DS21LightingState.rawBrightness(level: $0)) == $0 }
              && (1...3).allSatisfy { DS21LightingState.speedLevel(raw: DS21LightingState.rawSpeed(level: $0)) == $0 }
              && DS21LightingState.brightnessLevel(raw: 1) == 1
              && DS21LightingState.brightnessLevel(raw: 250) == 9
              && DS21LightingCatalog.name(of: 1) == "Static"
              && DS21LightingCatalog.name(of: 31) == "Heatmap")
        do {
            let legacyDS21 = "{\"brightness\": 0, \"effect\": 13, \"speed\": 100, \"hue\": 42, \"saturation\": 200}".data(using: .utf8)!
            var decodedDS21 = try JSONDecoder().decode(DS21LightingState.self, from: legacyDS21)
            let legacyOk = decodedDS21.lastEffect == 13 && decodedDS21.isOn && decodedDS21.lastBrightness == 255
            decodedDS21.apply(VIA.RawLighting(brightness: 0, effect: 0, speed: 90, hue: 50, saturation: 210))
            let applyOk = !decodedDS21.isOn && decodedDS21.lastEffect == 13 && decodedDS21.lastBrightness == 255
            var coverSnap = AudioSnapshot()
            coverSnap.isPlaying = true
            coverSnap.amplitude = 0.8
            coverSnap.coverHue = 0.35
            coverSnap.coverSaturation = 0.9
            coverSnap.secondaryCoverHue = 0.82
            coverSnap.secondaryCoverSaturation = 0.85
            coverSnap.hasCoverColor = true
            var coverSettings = MusicLightEngine.Settings(decodedDS21)
            coverSettings.mode = .equalizer
            coverSettings.colorMode = .dynamic
            var engine = MusicLightEngine()
            let frame = engine.step(coverSnap, settings: coverSettings, now: 10.0)
            let coverUsed = abs(ColorMath.shortestHueDelta(from: frame.hue, to: 0.35)) < 0.05
                && abs(ColorMath.shortestHueDelta(from: frame.accentHue, to: 0.82)) < 0.05
            check("DS21 lighting legacy decode, isOn & cover-color sync", legacyOk && applyOk && coverUsed)
        } catch {
            check("DS21 lighting legacy decode, isOn & cover-color sync", false, error.localizedDescription)
        }

        // Test 3: LightingState Codable, clamping, Backup validation, ColorMath & TextExpander
        do {
            let musicState = LightingState(effect: 6, brightness: 8, speed: 2, hue: 140, saturation: 255, lastEffect: 6,
                                           musicSync: true, musicMode: .pulse, musicSensitivity: 1.5, musicColorMode: .fire)
            let stateData = try JSONEncoder().encode(musicState)
            let decodedState = try JSONDecoder().decode(LightingState.self, from: stateData)
            check("music lighting state codable round-trip", decodedState.musicSync == true && decodedState.musicMode == .pulse && decodedState.musicSensitivity == 1.5 && decodedState.musicColorMode == .fire)

            let legacyJSON = "{\"effect\": 5, \"brightness\": 7, \"speed\": 1, \"hue\": 100, \"saturation\": 200, \"lastEffect\": 5}".data(using: .utf8)!
            let legacyState = try JSONDecoder().decode(LightingState.self, from: legacyJSON)
            check("legacy lighting state backwards compatibility", legacyState.musicSync == false && legacyState.musicMode == .equalizer && legacyState.reactiveTypingRipple == false)

            let corruptJSON = "{\"effect\": -5, \"brightness\": 99, \"speed\": 0}".data(using: .utf8)!
            let clampedLighting = try JSONDecoder().decode(LightingState.self, from: corruptJSON)
            check("lighting state clamps out-of-range JSON values",
                  clampedLighting.effect == 0
                  && clampedLighting.brightness == LightingCatalog.maxBrightness
                  && clampedLighting.speed == LightingCatalog.minSpeed)

            try MainActor.assumeIsolated {
                let backup = Backup(
                    product: "E-68 PRO",
                    firmware: "1.02",
                    created: Date(timeIntervalSince1970: 1_700_000_000),
                    keymap: FactoryKeymap.layers,
                    macros: sampleMacros.map { MacroCodec.encode($0) },
                    macroNames: ["One", "Two"] + Array(repeating: "", count: 14),
                    lighting: musicState
                )
                let decodedBackup = try KeyboardStore.decodeBackup(try KeyboardStore.encode(backup))
                var badFormat = backup; badFormat.format = "other"
                var badVersion = backup; badVersion.version = 2
                var badCells = backup; badCells.keymap = [[1, 2]]
                let rejectsBadFormat = (try? KeyboardStore.decodeBackup(KeyboardStore.encode(badFormat))) == nil
                let rejectsBadVersion = (try? KeyboardStore.decodeBackup(KeyboardStore.encode(badVersion))) == nil
                let rejectsBadCells = (try? KeyboardStore.decodeBackup(KeyboardStore.encode(badCells))) == nil
                check("backup encode/decode & schema validation",
                      decodedBackup.keymap == FactoryKeymap.layers
                      && decodedBackup.macros.count == 16
                      && decodedBackup.macroNames[0] == "One"
                      && rejectsBadFormat && rejectsBadVersion && rejectsBadCells)

                let wrapValues: [Float] = [.nan, .infinity, -.infinity, -1e-8, 1.0, 2.3]
                let wrapOk = wrapValues.allSatisfy {
                    let w = ColorMath.wrapHue($0)
                    return w.isFinite && w >= 0 && w < 1
                } && abs(ColorMath.wrapHue(2.3) - 0.3) < 1e-4
                let rendered = TextExpander.render("hi\r\n{cursor}end")
                let dateRendered = TextExpander.render("on {date} at {time}", now: Date(timeIntervalSince1970: 1_700_000_000))
                check("color wrapHue & text expander rendering",
                      wrapOk
                      && rendered.0 == "hi\nend" && rendered.1 == 3
                      && !dateRendered.0.contains("{date}") && !dateRendered.0.contains("{time}"))
            }

            let wpState = LightingState(effect: 6, brightness: 7, speed: 2, hue: 90, saturation: 240, lastEffect: 6,
                                        musicSync: true, musicMode: .wave, musicSensitivity: 1.2, musicColorMode: .wallpaper, reactiveTypingRipple: true)
            let wpDecoded = try JSONDecoder().decode(LightingState.self, from: try JSONEncoder().encode(wpState))
            let wpPalette = WallpaperColorSampler.shared.currentPalette()
            var wpEngine = MusicLightEngine()
            let wpFrame = wpEngine.step(AudioSnapshot(), settings: .init(wpDecoded), now: 100.0)
            check("wallpaper color sync & reactive ripple state",
                  wpDecoded.musicColorMode == .wallpaper && wpDecoded.reactiveTypingRipple == true
                  && wpPalette.hue >= 0 && wpPalette.hue <= 1 && wpFrame.level >= 0)

            let unknownMusicJSON = "{\"musicMode\": \"unknown_mode\", \"musicColorMode\": \"unknown_color\", \"musicSensitivity\": 99}".data(using: .utf8)!
            let unknownMusicState = try JSONDecoder().decode(LightingState.self, from: unknownMusicJSON)
            let initClamped = LightingState(effect: -5, brightness: 99, speed: 0, lastEffect: 999, musicSensitivity: .nan)
            let v11ScaleOk = LightingState.rawBrightness(level: 9, usesCustomLighting: true) == 9
                && LightingState.brightnessLevel(raw: 9, usesCustomLighting: true) == 9
                && LightingState.rawSpeed(level: 1, usesCustomLighting: true) == 0
                && LightingState.rawSpeed(level: 2, usesCustomLighting: true) == 2
                && LightingState.rawSpeed(level: 3, usesCustomLighting: true) == 4
                && LightingState.speedLevel(raw: 0, usesCustomLighting: true) == 1
                && LightingState.speedLevel(raw: 2, usesCustomLighting: true) == 2
                && LightingState.speedLevel(raw: 4, usesCustomLighting: true) == 3
            let v11ConvertOk = Keycodes.convert(0x5101, fromV11: false, toV11: true) == 0x5221
                && Keycodes.convert(0x5221, fromV11: true, toV11: false) == 0x5101
                && Keycodes.convert(0x5CC2, fromV11: false, toV11: true) == 0x7820
                && Keycodes.convert(0x782A, fromV11: true, toV11: false) == 0x5CCC
                && Keycodes.convert(0x5F87, fromV11: false, toV11: true) == 0x7F07
                && Keycodes.convert(0x5F12, fromV11: false, toV11: true) == 0x7700
                && Keycodes.convert(0x5C00, fromV11: false, toV11: true) == 0x7C00
                && Keycodes.looksLikeV11(keymap: FactoryKeymap.layersV11)
                && !Keycodes.looksLikeV11(keymap: FactoryKeymap.layers)
                && Keycodes.canonicalLightingCode(0x7820) == 0x5CC2
            let replyMatchOk = HIDTransport.matchesReply([0x07, 0x03, 0x04, 0x10, 0xFF] + [UInt8](repeating: 0, count: 27), to: [0x07, 0x03, 0x04, 0x10, 0xFF])
                && !HIDTransport.matchesReply([0x07, 0x03, 0x02, 0x06] + [UInt8](repeating: 0, count: 28), to: [0x07, 0x03, 0x04, 0x10, 0xFF])
                && HIDTransport.matchesReply([0x05, 0x03, 0x06, 0x00, 0x00, 0x04] + [UInt8](repeating: 0, count: 26), to: [0x05, 0x03, 0x06, 0x00, 0x00, 0x04])
                && !HIDTransport.matchesReply([0x05, 0x03, 0x06, 0x01, 0x00, 0x04] + [UInt8](repeating: 0, count: 26), to: [0x05, 0x03, 0x06, 0x00, 0x00, 0x04])
                && HIDTransport.matchesReply([0x0F, 0x01, 0xFF, 0x01, 0x00] + [UInt8](repeating: 0, count: 27), to: [0x0F, 0x01, 0xFF, 0x01, 0x00])
                && !HIDTransport.matchesReply([0x0F, 0x00, 0x00, 0x1C] + [UInt8](repeating: 0, count: 28), to: [0x0F, 0x01, 0xFF, 0x01, 0x00])
            let clampUnitOk = MouseStore.clampUnit(.nan, fallback: 0.5) == 0.5
                && MouseStore.clampUnit(.infinity, fallback: 0.5) == 0.5
                && MouseStore.clampUnit(-2.0, fallback: 0.5) == 0.0
                && MouseStore.clampUnit(2.0, fallback: 0.5) == 1.0
            check("VIA v9/v11 conversion, lighting clamp/fallback, HID reply match & NaN guard",
                  unknownMusicState.musicMode == .equalizer
                  && unknownMusicState.musicColorMode == .dynamic
                  && unknownMusicState.musicSensitivity == 3.0
                  && initClamped.effect == 0 && initClamped.brightness == 9 && initClamped.speed == 1
                  && initClamped.lastEffect == 255 && initClamped.musicSensitivity == 1.0
                  && v11ScaleOk && v11ConvertOk && replyMatchOk && clampUnitOk)
        } catch {
            check("lighting state codable round-trip", false, error.localizedDescription)
        }

        // Test 3b: StudioProfile & Telemetry heatmap math
        do {
            let defaults = StudioProfile.defaults
            let encoded = try JSONEncoder().encode(defaults)
            let decoded = try JSONDecoder().decode([StudioProfile].self, from: encoded)
            let matchOk = decoded.count == 3
                && decoded[1].matches(bundleIdentifier: "com.apple.dt.Xcode")
                && !decoded[1].matches(bundleIdentifier: "com.apple.Music")
                && decoded[2].matches(bundleIdentifier: "com.apple.Music")
            let c0 = KeyboardStore.heatmapColor(intensity: 0)
            let cMid = KeyboardStore.heatmapColor(intensity: 0.5)
            let cHot = KeyboardStore.heatmapColor(intensity: 1.0)
            check("studio profiles & heatmap thermal ramp", matchOk && c0 != cHot && cMid != cHot)
        } catch {
            check("studio profiles codable round-trip", false, error.localizedDescription)
        }

        do {
            var custom = DS21TwoSetup.makeLayers()
            custom[0][0] = 0x0004
            guard let modes = DS21ModeMap(original: custom) else { throw HIDError.verifyFailed("DS21 mode map") }
            check("DS21 panel confirmation selects the requested layer without reversing the keys",
                  modes.awaitingNum(.productivity)[0][DS21TwoSetup.numKeyIndex] == 0x5205
                  && modes.awaitingNum(.numpad)[0][DS21TwoSetup.numKeyIndex] == 0x5200
                  && modes.recognizes(modes.awaitingNum(.productivity), original: custom)
                  && DS21TwoSetup.triggers.allSatisfy {
                      modes.awaitingNum(.productivity)[0][$0.matrixIndex] == $0.qmkCode
                      && modes.awaitingNum(.numpad)[0][$0.matrixIndex] == custom[0][$0.matrixIndex]
                  })
            let capability: [UInt8] = [1, 0, 12, 68, 83, 50, 49, 76, 1]
            check("Only Studio DS21 firmware enables remote layer writes",
                  VIA.ds21Layer(in: [1, 0, 12] + Array(repeating: 0, count: 29)) == nil
                  && VIA.ds21Layer(in: capability + [5]) == 5
                  && VIA.ds21Layer(in: capability + [0]) == 0
                  && VIA.ds21Layer(in: capability + [7]) == nil)
            var partial = modes.numeric
            partial[0][0] = modes.productivity[0][0]
            var foreign = partial
            foreign[1][1] = 0x1234
            let toggle = DS21ModeMap.toggle
            check("DS21 mode switch preserves custom keys and accepts interrupted writes",
                  modes.numeric[0][0] == 0x0004 && modes.productivity[0][0] != 0x0004
                  && modes.numeric[0][toggle.matrixIndex] == 0x5205
                  && modes.productivity[0][toggle.matrixIndex] == 0x5200
                  && modes.native == custom && DS21TwoSetup.isInstalled(in: modes.native)
                  && DS21TwoSetup.trigger(forVirtualKey: toggle.virtualKey, flags: toggle.flags) == nil
                  && DS21TwoSetup.triggers.allSatisfy { modes.productivity[0][$0.matrixIndex] == $0.qmkCode
                      && modes.numeric[5][$0.matrixIndex] == Keycodes.transparent }
                  && modes.recognizes(partial, original: custom)
                  && !modes.recognizes(foreign, original: custom)
                  && DS21ModeMap(original: modes.productivity) == nil)
            let singleKnobCells: Set<Int> = [DS21Layout.index(row: 0, col: 0), DS21Layout.index(row: 6, col: 0), DS21Layout.index(row: 6, col: 1)]
            let singleKnobMap = modes.withCustomNumpadKnobs(modes.numeric, cells: singleKnobCells)
            let customKnobsMap = modes.withCustomNumpadKnobs(modes.numeric, enabled: true)
            let customKnobsOk = modes.recognizes(customKnobsMap, original: custom)
                && modes.recognizes(singleKnobMap, original: custom)
                && modes.isNative(modes.native)
                && modes.isNative(modes.withCustomNumpadKnobs(modes.native, cells: singleKnobCells))
                && !modes.isNative(modes.numeric)
                && !modes.isNative(modes.productivity)
                && !modes.isNative(modes.awaitingNum(.productivity))
                && DS21ProductivityTap.isLayer0KeypadKey(virtualKey: UInt16(kVK_ANSI_Keypad5), flags: .maskNumericPad)
                && DS21ProductivityTap.isLayer0KeypadKey(virtualKey: UInt16(kVK_ANSI_KeypadEnter), flags: [])
                && !DS21ProductivityTap.isLayer0KeypadKey(virtualKey: UInt16(kVK_ANSI_Keypad5), flags: .maskCommand)
                && !DS21ProductivityTap.isLayer0KeypadKey(virtualKey: UInt16(kVK_ANSI_5), flags: [])
                && DS21KnobActions.numpadDefaults.count == 4
                && singleKnobCells.allSatisfy { singleKnobMap[0][$0] == DS21TwoSetup.triggerByMatrix[$0]?.qmkCode }
                && DS21ModeMap.knobMatrixIndices.subtracting(singleKnobCells).allSatisfy { singleKnobMap[0][$0] == modes.numeric[0][$0] }
                && DS21ModeMap.knobMatrixIndices.allSatisfy { customKnobsMap[0][$0] == DS21TwoSetup.triggerByMatrix[$0]?.qmkCode }
                && (try? JSONDecoder().decode([DS21KnobActions].self, from: JSONEncoder().encode(DS21KnobActions.numpadDefaults))) == DS21KnobActions.numpadDefaults
            check("Numpad custom knobs encode, map only knob cells, and remain recognized", customKnobsOk)
            let hwCompiled = DS21HardwareCompiler.compile(
                originalKeymap: custom,
                numpadKnobs: [
                    .nowPlaying,
                    DS21KnobActions(ccw: .undo, cw: .redo, press: .calculator),
                    DS21KnobActions(ccw: .browserBack, cw: .browserForward, press: .spotlight),
                    DS21KnobActions(ccw: .volumeDown, cw: .volumeUp, press: .mute),
                ],
                profiles: DS21AppProfile.defaults,
                primaryProfileID: DS21AppProfile.browsersID,
                knobPairing: .byRow,
                invertedKnobs: [],
                existingMacros: Array(repeating: [], count: DS21Layout.macroCount),
                existingMacroNames: Array(repeating: "", count: DS21Layout.macroCount),
                ownedMacroSlots: [],
                useEncoderMacros: true
            )
            let hwNoMacro = DS21HardwareCompiler.compile(
                originalKeymap: custom,
                numpadKnobs: DS21KnobActions.numpadDefaults,
                profiles: DS21AppProfile.defaults,
                primaryProfileID: DS21AppProfile.designID,
                knobPairing: .byRow,
                invertedKnobs: [],
                existingMacros: Array(repeating: [], count: DS21Layout.macroCount),
                existingMacroNames: Array(repeating: "", count: DS21Layout.macroCount),
                ownedMacroSlots: [],
                useEncoderMacros: false
            )
            let prod = DS21TwoSetup.productivityLayer
            let flush = DS21ProductivityStore.shouldFlushStandalone
            check("DS21 quit writes only backed-up pending changes",
                  !flush(false, false, true) && !flush(true, true, true)
                  && !flush(true, false, false) && flush(true, false, true))
            check("DS21 standalone hardware compiler emits all 5 profiles on free layers with TO cycling",
                  hwCompiled.keymap[0][DS21TwoSetup.numKeyIndex] == 0x5205 // TO(5)
                  && hwCompiled.keymap[0][DS21Layout.index(row: 1, col: 3)] == 0x0056 // plain - so L4 is free
                  && hwCompiled.profileLayers.count == 5
                  && hwCompiled.profileLayers[DS21AppProfile.browsersID] == 5
                  && [5, 6, 7, 4, 1].allSatisfy { hwCompiled.keymap[$0][DS21TwoSetup.numKeyIndex] == 0x5200 } // TO(0) back to Numpad
                  && hwCompiled.keymap[5][DS21Layout.index(row: 5, col: 0)] == 0x5206 // 0 cycles 5->6
                  && hwCompiled.keymap[6][DS21Layout.index(row: 5, col: 0)] == 0x5207 // 0 cycles 6->7
                  && hwCompiled.keymap[7][DS21Layout.index(row: 5, col: 0)] == 0x5204 // 0 cycles 7->4
                  && hwCompiled.keymap[4][DS21Layout.index(row: 5, col: 0)] == 0x5201 // 0 cycles 4->1
                  && hwCompiled.keymap[1][DS21Layout.index(row: 5, col: 0)] == 0x5205 // 0 cycles 1->5
                  && hwCompiled.keymap[prod][DS21Layout.index(row: 4, col: 1)] == 0x0806 // Cmd+C
                  && hwCompiled.keymap[prod][DS21Layout.index(row: 5, col: 2)] == 0x0116 // Ctrl+S
                  && hwCompiled.keymap[0][DS21Layout.index(row: 0, col: 2)] == 0x082C // Cmd+Space
                  && hwCompiled.keymap[0][DS21Layout.index(row: 6, col: 2)] >= Keycodes.macroBaseV11
                  && hwCompiled.keymap[0][DS21Layout.index(row: 6, col: 3)] >= Keycodes.macroBaseV11
                  && !hwCompiled.ownedMacroSlots.isEmpty
                  && MacroCodec.image(hwCompiled.macros).count <= VIA.usableMacroBytes(bufferSize: DS21Layout.defaultMacroBufferSize)
                  && DS21HardwareCompiler.matches(compiled: hwCompiled, keymap: hwCompiled.keymap, macroImage: MacroCodec.image(hwCompiled.macros))
                  && hwNoMacro.ownedMacroSlots.isEmpty
                  && hwNoMacro.profileLayers[DS21AppProfile.designID] == 5
                  && hwNoMacro.keymap[prod][DS21Layout.index(row: 2, col: 0)] == 0x081D // Cmd+Z on key 7
                  && DS21HardwareCompiler.looksLikeStandalone(hwCompiled.keymap)
                  && !DS21HardwareCompiler.looksLikeStandalone(DS21Layout.factoryLayers)
                  && DS21HardwareCompiler.qmkCode(for: .scrollUp, browserTabs: false) == 0x00D9
                  && DS21HardwareCompiler.qmkCode(for: .scrollDown, browserTabs: false) == 0x00DA
                  && DS21HardwareCompiler.qmkCode(for: .scrollLeft, browserTabs: false) == 0x00DB
                  && DS21HardwareCompiler.qmkCode(for: .scrollRight, browserTabs: false) == 0x00DC
                  && !DS21NowPlaying.script.contains("MRMediaRemoteRegisterForNowPlayingNotifications")
                  && DS21NowPlaying.script.contains("MISS|"))
            let session = StudioSession(inStudio: true, device: "numpad", keyboardTab: "light", mouseTab: "dpi",
                                        numpadTab: "modes", keyboard: LightingState(), numpad: DS21LightingState(),
                                        keyboardScreen: false, numpadScreen: true)
            let saved = try JSONDecoder().decode(StudioSession.self, from: JSONEncoder().encode(session))
            let draft = MacroDraft(baseline: [0], steps: sampleMacros)
            let restored = try JSONDecoder().decode(MacroDraft.self, from: JSONEncoder().encode(draft))
            check("Studio session and device-matched macro drafts survive relaunch",
                  saved.numpadScreen && saved.numpadTab == "modes" && saved.device == "numpad"
                  && restored.matching([0], count: sampleMacros.count) == sampleMacros
                  && restored.matching([1], count: sampleMacros.count) == nil)
        } catch {
            check("DS21 mode and session restoration", false, error.localizedDescription)
        }

        // Test 3c: DS21 two-setup keymap, trigger uniqueness, knob pairing & per-app profiles
        do {
            let triggers = DS21TwoSetup.triggers
            let uniqueMatrix = Set(triggers.map(\.matrixIndex)).count == 28
            let uniqueQMK = Set(triggers.map(\.qmkCode)).count == 28
            let uniqueEvents = Set(triggers.map { "\($0.virtualKey):\($0.modifiers)" }).count == 28
            let eventLookupOk = triggers.allSatisfy {
                DS21TwoSetup.trigger(forVirtualKey: $0.virtualKey, flags: $0.flags.union([.maskSecondaryFn]))?.matrixIndex == $0.matrixIndex
            }
            let layers = DS21TwoSetup.makeLayers(from: DS21Layout.factoryLayers)
            let installedOk = DS21TwoSetup.isInstalled(in: layers) && !DS21TwoSetup.isInstalled(in: DS21Layout.factoryLayers)
            let untouchedLayersOk = (1...4).allSatisfy { layers[$0] == DS21Layout.factoryLayers[$0] }
                && layers[6] == DS21Layout.factoryLayers[6]
                && layers[7] == DS21Layout.factoryLayers[7]
            let onlyNumChangedOnL0 = (0..<DS21Layout.cellsPerLayer).allSatisfy { idx in
                idx == DS21TwoSetup.numKeyIndex
                    ? layers[0][idx] == 0x5265
                    : layers[0][idx] == DS21Layout.factoryLayers[0][idx]
            }
            let r0 = DS21KnobPairing.byRow.knobAction(forMatrixIndex: DS21Layout.index(row: 6, col: 0), invertedKnobs: [])
            let r1 = DS21KnobPairing.byRow.knobAction(forMatrixIndex: DS21Layout.index(row: 6, col: 1), invertedKnobs: [])
            let r3 = DS21KnobPairing.byRow.knobAction(forMatrixIndex: DS21Layout.index(row: 7, col: 2), invertedKnobs: [3])
            let rowPairOk = r0?.knob == 0 && r0?.clockwise == false
                && r1?.knob == 0 && r1?.clockwise == true
                && r3?.knob == 3 && r3?.clockwise == true
            let c0 = DS21KnobPairing.byColumn.knobAction(forMatrixIndex: DS21Layout.index(row: 6, col: 2), invertedKnobs: [])
            let c1 = DS21KnobPairing.byColumn.knobAction(forMatrixIndex: DS21Layout.index(row: 7, col: 2), invertedKnobs: [])
            let colPairOk = c0?.knob == 2 && c0?.clockwise == false
                && c1?.knob == 2 && c1?.clockwise == true
            let encodedProfiles = try JSONEncoder().encode(DS21AppProfile.defaults)
            let decodedProfiles = try JSONDecoder().decode([DS21AppProfile].self, from: encodedProfiles)
            let browsingMatch = decodedProfiles.first { $0.matches(bundleIdentifier: "com.apple.Safari") }?.name == "Browsers"
            let retiredRemoved = !decodedProfiles.contains { $0.id == DS21AppProfile.oldGeneralID || $0.id == DS21AppProfile.oldCodingID }
            let videoRemoved = !decodedProfiles.contains { $0.id == DS21AppProfile.oldVideoID }
            let noUnknownMatch = decodedProfiles.first { $0.matches(bundleIdentifier: "com.example.Unknown") } == nil
            check("Productivity dot sends Control-S and zero toggles Skydive once per press", decodedProfiles.allSatisfy { profile in
                guard case .keystroke(let dot) = profile.action(forKeyIndex: DS21Layout.index(row: 5, col: 2)),
                      profile.action(forKeyIndex: DS21Layout.index(row: 5, col: 0)) == .launchSkydive else { return false }
                return dot.keyCode == kVK_ANSI_S && dot.flags == .maskControl
                    && !DS21Action.launchSkydive.allowsRepeat
            })
            check("Dia clipboard row and app-specific controls", decodedProfiles.allSatisfy { profile in
                let row = (0..<4).map { profile.action(forKeyIndex: DS21Layout.index(row: 4, col: $0)) }
                return row == [.cut, .copy, .paste, .enter] && profile.keys.count == 16 && profile.knobs.count == 4
            } && decodedProfiles.first { $0.name == "Music" }?.keys[9] == .playPauseSpace
              && decodedProfiles.first { $0.name == "AI" }?.keys[15] == .newChat
              && decodedProfiles.first { $0.name == "Browsers" }?.keys[13] == .fullscreenVideo)
            check("Media profiles use Now Playing on knob one; AI and Design use app-native controls",
                  decodedProfiles.filter { ["Browsers", "Music", "Video"].contains($0.name) }.allSatisfy { $0.knobs.first == .nowPlaying }
                  && decodedProfiles.first { $0.name == "AI" }?.knobs[0] == DS21KnobActions(ccw: .undo, cw: .redo, press: .newChat)
                  && decodedProfiles.first { $0.name == "AI" }?.knobs[1] == DS21KnobActions(ccw: .scrollUp, cw: .scrollDown, press: .scrollBottom)
                  && decodedProfiles.first { $0.name == "Design" }?.knobs.first?.ccw == .zoomOut)
            let viewport = CGRect(x: 10, y: 30, width: 800, height: 600)
            check("Browser media detection excludes hidden videos and ordinary pages",
                  DS21BrowserMedia.isVisiblePlayer(role: "AXGroup", subrole: "AXVideo", frame: viewport, viewport: viewport)
                  && DS21BrowserMedia.isVisiblePlayer(role: "AXAudio", subrole: "", frame: viewport, viewport: viewport)
                  && !DS21BrowserMedia.isVisiblePlayer(role: "AXGroup", subrole: "AXVideo",
                                                  frame: viewport.offsetBy(dx: 0, dy: 700), viewport: viewport)
                  && !DS21BrowserMedia.isVisiblePlayer(role: "AXWebArea", subrole: "", frame: viewport, viewport: viewport))
            let plusIdx = DS21Layout.index(row: 3, col: 3)
            let minusIdx = DS21Layout.index(row: 1, col: 3)
            let browsingKnobsOk = decodedProfiles.first(where: { $0.name == "Browsers" }).map {
                $0.knobs[3].ccw == .scrubBack && $0.knobs[3].cw == .scrubForward
                    && $0.knobs[1].ccw == .zoomOut && $0.knobs[1].cw == .zoomIn && $0.knobs[1].press == .zoomReset
                    && $0.knobs[0] == .nowPlaying
                    && $0.keys[plusIdx] == .newTab && $0.keys[minusIdx] == .closeTab
            } ?? false
            var oldDia = decodedProfiles.first { $0.id == DS21AppProfile.browsersID }!
            oldDia.name = "Dia"
            oldDia.keys[9] = .undo
            var oldBrowser = oldDia
            oldBrowser.id = DS21AppProfile.oldBrowsingID
            oldBrowser.name = "Browsing"
            oldBrowser.bundleIdentifiers = ["my.other.browser", "com.apple.Safari"]
            var video = oldDia
            video.id = DS21AppProfile.oldVideoID
            let browsers = DS21AppProfile.unifyBrowsers([oldBrowser, video, oldDia])
            check("Single Browsers profile keeps Dia edits and imported browser links",
                  browsers.count == 1 && browsers.first?.name == "Browsers" && browsers.first?.keys[9] == .undo
                  && browsers.first?.matches(bundleIdentifier: "my.other.browser") == true
                  && DS21AppProfile.unifyBrowsers(browsers) == browsers)
            let diaMatch = decodedProfiles.first { $0.matches(bundleIdentifier: "company.thebrowser.dia") }?.name == "Browsers"
            let musicMatch = decodedProfiles.filter { $0.matches(bundleIdentifier: "com.apple.Music") }.map(\.name) == ["Music"]
            let musicKnob1Scrubs = decodedProfiles.first(where: { $0.name == "Music" }).map {
                $0.knobs.count == 4 && $0.knobs[0] == .nowPlaying
            } ?? false
            let encodersUnmodified = triggers.filter {
                let r = $0.matrixIndex / DS21Layout.cols
                return r == 6 || r == 7
            }.allSatisfy { $0.modifiers == 0 && ($0.qmkCode & 0xFF00) == 0 }
            let aiApps = ["com.google.antigravity", "com.openai.codex", "com.meta.endo"]
            let unified = aiApps.allSatisfy { bundle in
                decodedProfiles.filter { $0.matches(bundleIdentifier: bundle) }.map(\.id) == [DS21AppProfile.aiID]
            }
            var legacyAI = decodedProfiles.first { $0.id == DS21AppProfile.aiID }!
            legacyAI.bundleIdentifiers = ["com.openai.chat"]
            legacyAI.keys[9] = .undo
            var legacyMuse = legacyAI
            legacyMuse.id = UUID(uuidString: "00000000-0000-0000-0000-000000002110")!
            legacyMuse.bundleIdentifiers = ["com.meta.endo", "COM.OPENAI.CHAT"]
            legacyMuse.keys[9] = .redo
            let merged = DS21AppProfile.unifyAI([legacyMuse, legacyAI])
            check("AI profile merges app links and preserves ChatGPT edits", unified && merged.count == 1
                  && merged.first?.keys[9] == .undo && merged.first?.bundleIdentifiers.count == 2
                  && DS21AppProfile.unifyAI(merged) == merged)
            let zenMatch = decodedProfiles.first { $0.matches(bundleIdentifier: "app.zen-browser.zen") }?.name == "Browsers"
            let diaScriptOk = DS21Scrubber.script(forBundleID: "company.thebrowser.dia", delta: "0.50")?.contains("execute (active tab of front window) javascript") == true
            let safariScriptOk = DS21Scrubber.script(forBundleID: "com.apple.Safari", delta: "0.50")?.contains("do JavaScript") == true
            let spotifyScriptOk = DS21Scrubber.script(forBundleID: "com.spotify.client", delta: "0.50")?.contains("set player position to t") == true
            let legacyWithShadow = [
                DS21AppProfile.defaults[0],
                DS21AppProfile(
                    id: UUID(uuidString: "00000000-0000-0000-0000-000000002199")!,
                    name: "Browsing",
                    symbol: "globe",
                    isFallback: false,
                    bundleIdentifiers: ["company.thebrowser.dia", "com.apple.Safari"],
                    keys: DS21AppProfile.defaults[0].keys,
                    knobs: DS21AppProfile.defaults[0].knobs
                ),
            ]
            let legacyWithMusicAndRetired = [
                DS21AppProfile(
                    id: DS21AppProfile.oldGeneralID, name: "General", symbol: "sparkles", isFallback: true,
                    bundleIdentifiers: [], keys: DS21AppProfile.defaults[0].keys, knobs: DS21AppProfile.defaults[0].knobs
                ),
                DS21AppProfile(
                    id: DS21AppProfile.oldCodingID, name: "Coding", symbol: "chevron.left.forwardslash.chevron.right", isFallback: false,
                    bundleIdentifiers: ["com.apple.dt.Xcode"], keys: DS21AppProfile.defaults[0].keys, knobs: DS21AppProfile.defaults[0].knobs
                ),
                DS21AppProfile(
                    id: DS21AppProfile.musicID, name: "Spotify", symbol: "music.note", isFallback: false,
                    bundleIdentifiers: ["com.spotify.client"], keys: DS21AppProfile.defaults[0].keys, knobs: DS21AppProfile.defaults[0].knobs
                ),
                DS21AppProfile(
                    id: DS21AppProfile.mediaID, name: "Media", symbol: "waveform", isFallback: false,
                    bundleIdentifiers: ["com.apple.Music", "org.videolan.vlc"], keys: DS21AppProfile.defaults[0].keys, knobs: DS21AppProfile.defaults[0].knobs
                ),
            ]
            let pruned = DS21AppProfile.migrateToMusicAndPrune(legacyWithMusicAndRetired)
            let videoProfileMatch = decodedProfiles.first { $0.matches(bundleIdentifier: "com.colliderli.iina") }?.name == "Video"
            let designMatch = decodedProfiles.first { $0.matches(bundleIdentifier: "com.stillframe.capture") }?.name == "Design"
                && decodedProfiles.first { $0.matches(bundleIdentifier: "com.figma.Desktop") }?.name == "Design"
            var customBrowser = decodedProfiles.first { $0.id == DS21AppProfile.browsersID }!
            customBrowser.keys[15] = .reload
            let customProfile = DS21AppProfile(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000002188")!,
                name: "Custom", symbol: "star", isFallback: false, bundleIdentifiers: ["com.example.Custom"],
                keys: DS21AppProfile.defaults[0].keys, knobs: DS21AppProfile.defaults[0].knobs
            )
            let reorganized = DS21AppProfile.reorganizePreservingBrowsers([customBrowser, customProfile])
            let reorganizeOk = reorganized.first { $0.id == DS21AppProfile.browsersID }?.keys[15] == .reload
                && reorganized.contains { $0.name == "Custom" }
                && reorganized.contains { $0.name == "Music" }
                && reorganized.contains { $0.name == "AI" }
                && reorganized.contains { $0.name == "Video" }
                && reorganized.contains { $0.name == "Design" }
                && !reorganized.contains { $0.name == "General" || $0.name == "Coding" }
            let pruneOk = pruned.map(\.name) == ["Music", "Media"]
                && pruned.filter { $0.matches(bundleIdentifier: "com.apple.Music") }.map(\.name) == ["Music"]
                && pruned.first { $0.matches(bundleIdentifier: "com.spotify.client") } == nil
                && DS21AppProfile.migrateToMusicAndPrune(pruned) == pruned
                && videoProfileMatch && designMatch && reorganizeOk
            let migrated = DS21ProductivityStore.migrateToDedicatedApps(legacyWithShadow)
            let migrateOk = migrated.first { $0.matches(bundleIdentifier: "company.thebrowser.dia") }?.name == "Browsers"
                && migrated.first { $0.matches(bundleIdentifier: "com.apple.Safari") }?.name == "Browsers"
                && migrated.first { $0.matches(bundleIdentifier: "com.apple.Music") }?.name == "Music"
                && migrated.first { $0.matches(bundleIdentifier: "com.google.antigravity") }?.name == "AI"
                && migrated.first { $0.matches(bundleIdentifier: "com.openai.codex") }?.name == "AI"
                && migrated.first { $0.matches(bundleIdentifier: "com.meta.endo") }?.name == "AI"
            check("DS21 two-setup triggers, TG(5) layers, knob pairing & per-app profiles",
                  uniqueMatrix && uniqueQMK && uniqueEvents && eventLookupOk
                  && installedOk && untouchedLayersOk && onlyNumChangedOnL0
                  && rowPairOk && colPairOk
                  && browsingMatch && diaMatch && musicMatch && musicKnob1Scrubs && encodersUnmodified && unified
                  && zenMatch && diaScriptOk && safariScriptOk && spotifyScriptOk && migrateOk && pruneOk
                  && retiredRemoved && videoRemoved && noUnknownMatch && browsingKnobsOk)
        } catch {
            check("DS21 two-setup profiles codable round-trip", false, error.localizedDescription)
        }

        // Test 4: AudioMonitor initialization and 16-band FFT snapshot generation
        let audioMonitor = AudioMonitor()
        if !offline {
            audioMonitor.start()
            Thread.sleep(forTimeInterval: 0.15)
        }
        let audioSnap = audioMonitor.snapshot()
        check("audio monitor initializes and produces 16 bands", audioSnap.bands.count == 16 && audioSnap.waveform.count == 32 && audioSnap.amplitude >= 0)
        audioMonitor.stop()

        // Test 5: KeyboardScene 3D environment & hardware build verification
        let world = KeyboardScene()
        world.setAmbience(deskLampOn: true, mood: .daylight, scenario: .swissAlps)
        var padLighting = DS21LightingState()
        padLighting.effect = 0
        world.setDS21Lighting(padLighting)
        var indicatorsOK = true
        for mode in [DS21SetupMode.numpad, .productivity, .numpad] {
            world.setDS21ModeIndicator(mode)
            world.stepFrame(atTime: CACurrentMediaTime())
            let lit = world.ds21LastSlotRGB.filter { $0.value != (0, 0, 0) }
            indicatorsOK = indicatorsOK && lit.count == 1 && lit[mode.indicatorIndex] != nil
        }
        world.setDS21ModeIndicator(nil)
        world.stepFrame(atTime: CACurrentMediaTime())
        check("Num and 5 mode indicators switch and clear with static lighting",
              indicatorsOK && world.ds21LastSlotRGB.values.allSatisfy { $0 == (0, 0, 0) })
        let keycapsOk = Layout.keys.count == 67 && Layout.keys.allSatisfy { world.capNodes[$0.index]?.name == "k\($0.index)" }
        let knobOk = world.knob.parent != nil
            && world.knob.name == "k\(Layout.knobPress.index)"
            && world.capNodes[Layout.knobPress.index] === world.knob
        let mouseRoot = world.scene.rootNode.childNode(withName: TechProps.MouseParts.root, recursively: true)
        let mouseWheel = mouseRoot?.childNode(withName: TechProps.MouseParts.wheel, recursively: true)
        let mouseLeft = mouseRoot?.childNode(withName: TechProps.MouseParts.left, recursively: true)
        let mouseRight = mouseRoot?.childNode(withName: TechProps.MouseParts.right, recursively: true)
        let mouseBack = mouseRoot?.childNode(withName: TechProps.MouseParts.back, recursively: true)
        let mouseForward = mouseRoot?.childNode(withName: TechProps.MouseParts.forward, recursively: true)
        let mouseLED = mouseRoot?.childNode(withName: TechProps.MouseParts.dpiLED, recursively: true)
        let mouseOk = mouseRoot != nil && mouseWheel != nil && mouseLeft != nil && mouseRight != nil && mouseBack != nil && mouseForward != nil && mouseLED != nil
        world.setAmbience(deskLampOn: false, mood: .midnight, scenario: .room)
        var allScenariosOk = DeskScenario.allCases.count == 8
        for scenario in DeskScenario.allCases {
            world.setAmbience(deskLampOn: true, mood: .daylight, scenario: scenario)
            if scenario != .room && world.scenarioRoot.childNodes.isEmpty {
                allScenariosOk = false
            }
            if NSImage(systemSymbolName: scenario.symbol, accessibilityDescription: nil) == nil {
                allScenariosOk = false
            }
        }
        world.setAmbience(deskLampOn: true, mood: .daylight, scenario: .swissAlps)
        check("3D scene supports all 8 switchable world scenarios", allScenariosOk,
              "\(DeskScenario.allCases.count) scenarios")
        world.setHeatmap([Layout.keys[0].index: 1.0, Layout.knobPress.index: 0.5], active: true)
        world.setHeatmap([:], active: false)
        var waveState = LightingState()
        waveState.effect = 1
        waveState.brightness = 9
        waveState.reactiveTypingRipple = true
        world.setLighting(waveState)
        world.setPressed([2 * 16 + 4])
        if let testRenderer = MTLCreateSystemDefaultDevice().map({ SCNRenderer(device: $0, options: nil) }) {
            testRenderer.scene = world.scene
            testRenderer.pointOfView = world.cameraNode
            world.renderer(testRenderer, updateAtTime: CACurrentMediaTime())
        }
        let litKeys = world.glowSlots.filter { $0.lastR > 0 || $0.lastG > 0 || $0.lastB > 0 }.count
        let uniqueColors = Set(world.glowSlots.map { "\($0.lastR),\($0.lastG),\($0.lastB)" }).count
        let reactiveAlive = !world.ripples.isEmpty && !world.lasers.isEmpty && !world.fades.isEmpty
        world.setPressed([])
        check("3D scene builds 67 keycaps, rotary knob, and MCHOSE G7 nodes", keycapsOk && knobOk && mouseOk)
        check("3D per-key RGB effects & reactive key ripples", litKeys == 67 && uniqueColors > 10 && reactiveAlive,
              "\(litKeys)/67 keys lit, \(uniqueColors) distinct colours")

        if let dev = MTLCreateSystemDefaultDevice(), dev.supportsRaytracing, let pathTracer = PathTracerRenderer(device: dev) {
            let pickBounds = CGSize(width: 1280, height: 800)
            world.setGoal(KeyboardScene.homePose, immediately: true)
            world.viewAspect = Float(pickBounds.width / pickBounds.height)
            let pickRenderer = SCNRenderer(device: dev, options: nil)
            pickRenderer.scene = world.scene
            pickRenderer.pointOfView = world.cameraNode
            world.renderer(pickRenderer, updateAtTime: CACurrentMediaTime() + 0.05)

            let camT = world.cameraNode.simdWorldTransform
            let camPos = SIMD3<Float>(camT.columns.3.x, camT.columns.3.y, camT.columns.3.z)
            let camRight = simd_normalize(SIMD3<Float>(camT.columns.0.x, camT.columns.0.y, camT.columns.0.z))
            let camUp = simd_normalize(SIMD3<Float>(camT.columns.1.x, camT.columns.1.y, camT.columns.1.z))
            let camForward = -simd_normalize(SIMD3<Float>(camT.columns.2.x, camT.columns.2.y, camT.columns.2.z))
            let fovDeg = Float(world.cameraNode.camera?.fieldOfView ?? 56)
            let tanHalf = tan((fovDeg * .pi / 180.0) * 0.5)
            let aspect = Float(pickBounds.width / pickBounds.height)
            let projectWorld: (SIMD3<Float>) -> CGPoint? = { p in
                let rel = p - camPos
                let depth = simd_dot(rel, camForward)
                guard depth > 0.1 else { return nil }
                let ndcX = simd_dot(rel, camRight) / (depth * tanHalf * aspect)
                let ndcY = simd_dot(rel, camUp) / (depth * tanHalf)
                guard abs(ndcX) < 1.0 && abs(ndcY) < 1.0 else { return nil }
                return CGPoint(
                    x: CGFloat(ndcX * 0.5 + 0.5) * pickBounds.width,
                    y: CGFloat(ndcY * 0.5 + 0.5) * pickBounds.height
                )
            }
            let geometryNodesUnder: (SCNNode) -> [SCNNode] = { root in
                var list: [SCNNode] = []
                root.enumerateHierarchy { node, _ in
                    if node.geometry != nil && !node.isHidden && node.opacity > 0.01 { list.append(node) }
                }
                return list
            }
            let pickFirstHit: ([SCNNode], (SCNNode) -> Bool) -> Bool = { candidates, predicate in
                for node in candidates {
                    let (bMin, bMax) = node.boundingBox
                    let localCenter = SIMD3<Float>(
                        Float(bMin.x + bMax.x) * 0.5,
                        Float(bMin.y + bMax.y) * 0.5,
                        Float(bMin.z + bMax.z) * 0.5
                    )
                    guard let pt = projectWorld(node.simdConvertPosition(localCenter, to: nil)),
                          let hit = pathTracer.pickNode(at: pt, in: pickBounds, world: world) else { continue }
                    if predicate(hit) { return true }
                }
                return false
            }

            let targetKey = Layout.keys[0].index
            let keyPickOk: Bool = {
                guard let cap = world.capNodes[targetKey],
                      let pt = projectWorld(cap.simdConvertPosition(SIMD3<Float>(0, 0.25, 0), to: nil)),
                      let hit = pathTracer.pickNode(at: pt, in: pickBounds, world: world),
                      world.isKeyboard(hit) else { return false }
                var cur: SCNNode? = hit
                while let n = cur {
                    if let idx = KeyboardScene.keyIndex(of: n) { return idx == targetKey }
                    cur = n.parent
                }
                return false
            }()
            let mousePickOk = mouseLeft.map { left in
                pickFirstHit([left]) { world.isMouse($0) }
            } ?? false
            let propPickOk: (KeyboardScene.DeskProp) -> Bool = { prop in
                guard let root = world.scene.rootNode.childNode(withName: prop.rawValue, recursively: true) else { return false }
                let sorted = geometryNodesUnder(root).sorted {
                    $0.simdConvertPosition(.zero, to: nil).y > $1.simdConvertPosition(.zero, to: nil).y
                }
                return pickFirstHit(sorted) { KeyboardScene.deskProp(of: $0) == prop }
            }
            let monitorPickOk = propPickOk(.monitor)
            let deskLampPickOk = propPickOk(.deskLamp)
            check("hardware ray-traced mouse picking hits keycap, mouse, monitor, and desk lamp",
                  keyPickOk && mousePickOk && monitorPickOk && deskLampPickOk,
                  "key=\(keyPickOk) mouse=\(mousePickOk) monitor=\(monitorPickOk) deskLamp=\(deskLampPickOk)")
        }

        // Test 6: KeyboardStore telemetry WPM + MouseStore configuration & live discovery check
        MainActor.assumeIsolated {
            let suite = "Desktudio.Tests." + UUID().uuidString
            guard let defaults = UserDefaults(suiteName: suite) else {
                check("Temporary test preferences", false)
                return
            }
            defer { defaults.removePersistentDomain(forName: suite) }
            let tempStore = KeyboardStore(defaults: defaults)
            check("Fresh launch starts at the desk", !tempStore.inStudio)
            tempStore.enterStudio()
            check("Keyboard opens on Test when selected", tempStore.inKeyboardStudio && tempStore.section == .test)
            tempStore.leaveStudio()
            check("Returning from Test shows the desk", !tempStore.inStudio)
            let knobSlot = Layout.knobCW.index
            let keySlot = Layout.keys[0].index
            let beforeKnobCount = tempStore.internalKeyCounts[knobSlot] ?? 0
            tempStore.recordKeystroke(slotIndex: knobSlot, countsForWPM: false)
            let knobExcludedFromWPM = (tempStore.internalKeyCounts[knobSlot] ?? 0) == beforeKnobCount + 1
                && tempStore.internalCurrentWPM == 0
                && tempStore.keystrokeTimestamps.isEmpty
            for _ in 0..<6 {
                tempStore.recordKeystroke(slotIndex: keySlot, countsForWPM: true)
            }
            let wpmRises = tempStore.internalCurrentWPM > 0 && tempStore.keystrokeTimestamps.count == 6
            tempStore.recomputeWPM(at: ContinuousClock.now.advanced(by: .seconds(20)))
            let wpmDecaysToZero = tempStore.internalCurrentWPM == 0 && tempStore.keystrokeTimestamps.isEmpty
            let heatmapNonEmpty = (tempStore.normalizedHeatmap[keySlot] ?? 0) > 0
            tempStore.knobCWCount = 3
            tempStore.knobCCWCount = 2
            tempStore.resetTelemetry()
            let telemetryResetOk = tempStore.knobCWCount == 0
                && tempStore.knobCCWCount == 0
                && tempStore.internalKeyCounts.isEmpty
                && tempStore.keyCounts.isEmpty
                && tempStore.internalCurrentWPM == 0
                && tempStore.internalPeakWPM == 0
            check("keyboard WPM knob exclusion, decay, heatmap & telemetry reset",
                  knobExcludedFromWPM && wpmRises && wpmDecaysToZero && heatmapNonEmpty && telemetryResetOk)

            let mouseActionsMap: [MouseButton: MouseAction] = [
                .middle: .missionControl,
                .back: .sniper,
                .forward: .keystroke(Keystroke(keyCode: 0, modifiers: 0x100000, display: "⌘A")),
            ]
            let customGestures = GestureMap(up: .dpiCycle, down: .disabled, left: .previousSpace, right: .nextSpace, tap: .standard)
            var actionCodableOk = false
            do {
                let decodedActions = try JSONDecoder().decode([MouseButton: MouseAction].self, from: JSONEncoder().encode(mouseActionsMap))
                let decodedGestures = try JSONDecoder().decode(GestureMap.self, from: JSONEncoder().encode(customGestures))
                actionCodableOk = decodedActions == mouseActionsMap && decodedGestures == customGestures
            } catch {
                actionCodableOk = false
            }
            _ = stageColor(-1)
            _ = stageColor(99)
            check("mouse actions & gestures codable + stageColor bounds", actionCodableOk)

            let stagesOk = DPIStage.defaults.count == 5
                && DPIStage.defaults.allSatisfy(\.enabled)
                && DPIStage.defaults.map(\.dpi) == [400, 800, 1600, 3200, 6400]
                && DPIStage.palette.count == 8
            let multiplierMathOk = abs(MouseStore.multiplier(effectiveDPI: 400, hardwareDPI: 1600) - 0.25) < 1e-9
                && abs(MouseStore.multiplier(effectiveDPI: 3200, hardwareDPI: 1600) - 2.0) < 1e-9
                && abs(MouseStore.multiplier(effectiveDPI: 12000, hardwareDPI: 400) - 8.0) < 1e-9
                && abs(MouseStore.multiplier(effectiveDPI: 100, hardwareDPI: 12000) - 0.05) < 1e-9
            let mouse = MouseStore(defaults: defaults)
            let profiles = ProfileStore(defaults: defaults, mouse: mouse)
            mouse.speed = 1.5
            mouse.scrollQuarterSteps = 0
            mouse.debounceMS = -8
            check("Clamped mouse values persist", defaults.double(forKey: "mouse.speed") == 1
                  && defaults.integer(forKey: "mouse.scrollQuarterSteps") == 1
                  && defaults.object(forKey: "mouse.debounceMS") as? Int == 0)
            let expectedInstanceMultiplier = MouseStore.multiplier(effectiveDPI: mouse.effectiveDPI, hardwareDPI: mouse.hardwareDPI)
            let instanceOk = abs(mouse.multiplier - expectedInstanceMultiplier) < 1e-9

            var stageLogicOk = false
            mouse.batchUpdate {
                mouse.showStageHUD = false
                mouse.stages = DPIStage.defaults
                mouse.selectStage(3, announce: false) // 3200 DPI
                let beforeID = mouse.currentStage?.id
                mouse.stages[0].enabled = false
                let preservedAfterDisable = mouse.currentStage?.id == beforeID && mouse.stageIndex == 2 && mouse.effectiveDPI == 3200
                mouse.stages.remove(at: 0)
                let preservedAfterRemove = mouse.currentStage?.id == beforeID && mouse.stageIndex == 2 && mouse.effectiveDPI == 3200
                mouse.selectStage(99, announce: false)
                let clampedHigh = mouse.stageIndex == 3 // 4 enabled stages remaining (800, 1600, 3200, 6400 -> max index 3)
                mouse.selectStage(-5, announce: false)
                let clampedLow = mouse.stageIndex == 0
                mouse.cycleStage()
                let cycled = mouse.stageIndex == 1
                mouse.sniperActive = true
                mouse.customEnabled = false
                let sniperCleared = !mouse.sniperActive

                // Verify ProfileStore activation does not hijack MouseStore.customEnabled when false.
                profiles.activate(
                    StudioProfile(name: "DPI Test", symbol: "sparkles", bundleIdentifiers: [], lighting: LightingState(), activeLayer: 0, mouseStageIndex: 3),
                    notifyUser: false
                )
                let profileDidNotHijackDPI = !mouse.customEnabled && mouse.stageIndex == 1

                // Verify out-of-range stage DPI and negative colorIndex sanitization.
                mouse.stages = [
                    DPIStage(dpi: 10, enabled: true, colorIndex: -3),
                    DPIStage(dpi: 99999, enabled: true, colorIndex: 15),
                ]
                let clampedStageVals = mouse.stages.count == 2
                    && mouse.stages[0].dpi == 50
                    && mouse.stages[0].colorIndex == 5
                    && mouse.stages[1].dpi == 12000
                    && mouse.stages[1].colorIndex == 7

                stageLogicOk = preservedAfterDisable && preservedAfterRemove && clampedHigh && clampedLow && cycled && sniperCleared && profileDidNotHijackDPI && clampedStageVals
            }

            check("Mouse configuration and stage selection", stagesOk && multiplierMathOk && instanceOk && stageLogicOk)
            if !offline {
                let live = MouseStore.shared
                live.refresh(applySettings: false)
                if let info = live.info {
                    live.apply()
                    check("Apply current mouse settings", !live.lastApplyFailed, info.product)
                } else {
                    print("INFO  No MCHOSE G7 connected")
                }
            }

            let shortLinkOk = DeviceStatusPill.shortLink("USB cable + Bluetooth") == "USB"
                && DeviceStatusPill.shortLink("2.4 GHz receiver + Bluetooth") == "2.4G"
                && DeviceStatusPill.shortLink("Bluetooth") == "BT"
                && DeviceStatusPill.shortLink("USB cable") == "USB"
                && DeviceStatusPill.shortLink("2.4 GHz receiver") == "2.4G"
            check("status pill shortLink preserves primary transport", shortLinkOk)

            // Test 7: Mouse appliedDPI / raw linear multiplier + MouseRemapper & ActionPerformer helpers
            mouse.batchUpdate {
                mouse.showStageHUD = false
                mouse.customEnabled = true
                mouse.accelerationOff = true
                mouse.hardwareDPI = 400
                mouse.stages = [DPIStage(dpi: 12000, enabled: true, colorIndex: 0), DPIStage(dpi: 50, enabled: true, colorIndex: 1)]
                mouse.selectStage(0, announce: false)
            }
            let clampedHighDPI = mouse.appliedDPI == 3200 && abs(mouse.multiplier - 8.0) < 1e-9
            mouse.batchUpdate {
                mouse.hardwareDPI = 12000
                mouse.selectStage(1, announce: false)
            }
            let clampedLowDPI = mouse.appliedDPI == 600 && abs(mouse.multiplier - 0.05) < 1e-9
            mouse.batchUpdate {
                mouse.hardwareDPI = 1600
                mouse.stages = DPIStage.defaults
                mouse.selectStage(2, announce: false)
            }
            let exactLinearDPI = mouse.appliedDPI == 1600 && abs(mouse.multiplier - 1.0) < 1e-9
            mouse.batchUpdate {
                mouse.hardwareDPI = 3200
                mouse.customEnabled = true
                mouse.accelerationOff = true
                mouse.speed = 0.9
                mouse.stages = [DPIStage(dpi: 1200, enabled: true, colorIndex: 2)]
                mouse.stageIndex = 0
                mouse.sniperDPI = 800
                mouse.sniperActive = true
                mouse.showStageHUD = false
                mouse.bindings = [.middle: .missionControl, .back: .copy]
                mouse.gestures = [.forward: GestureMap(up: .paste)]
                mouse.gestureDistance = 90
                mouse.reverseScroll = true
                mouse.scrollQuarterSteps = 12
                mouse.debounceMS = 25
            }
            mouse.restoreDefaults()
            let restoreDefaultsOk = mouse.hardwareDPI == 3200
                && !mouse.customEnabled
                && !mouse.accelerationOff
                && abs(mouse.speed - 0.5) < 1e-9
                && !mouse.sniperActive
                && mouse.sniperDPI == 400
                && mouse.showStageHUD
                && mouse.stages.map(\.dpi) == DPIStage.defaults.map(\.dpi)
                && mouse.stages.allSatisfy(\.enabled)
                && mouse.stageIndex == 2
                && mouse.bindings.isEmpty
                && mouse.gestures.isEmpty
                && mouse.gestureDistance == 50
                && !mouse.reverseScroll
                && mouse.scrollQuarterSteps == 4
                && mouse.debounceMS == 0
            check("MouseStore.restoreDefaults resets all non-hardware settings", restoreDefaultsOk)

            check("mouse appliedDPI & raw linear multiplier bounds", clampedHighDPI && clampedLowDPI && exactLinearDPI)

            var zeroBufferThrows = false
            do {
                try VIA(hid: HIDTransport()).writeMacroBuffer([], bufferSize: 0)
            } catch {
                zeroBufferThrows = true
            }
            check("VIA macro buffer zero-size guard", VIA.usableMacroBytes(bufferSize: 0) == 0 && zeroBufferThrows)

            var scaler = ScrollScaler()
            let seq: (Double, [Int64]) -> [Int64] = { k, inputs in
                scaler.reset()
                return inputs.enumerated().map { idx, lines in
                    scaler.scaleAxis1(lines: lines, multiplier: k, nowNs: UInt64(idx + 1) * 50_000_000)
                }
            }
            let q25Ok = seq(0.25, [1, 1, 1, 1]) == [0, 0, 0, 1] && abs(scaler.axis1.remainder) < 1e-9
            let q50Ok = seq(0.5, [1, 1, 1, 1]) == [0, 1, 0, 1]
            let q75Ok = seq(0.75, [1, 1, 1, 1]) == [0, 1, 1, 1]
            let q125Ok = seq(1.25, [1, 1, 1, 1]) == [1, 1, 1, 2]
            let q400Ok = seq(4.0, [1, 1]) == [4, 4]
            let revOk = seq(-1.0, [1, -2]) == [-1, 2]

            scaler.reset()
            let revBefore = scaler.scaleAxis1(lines: 1, multiplier: 0.75, nowNs: 10_000_000)
            let revFirst = scaler.scaleAxis1(lines: -1, multiplier: 0.75, nowNs: 20_000_000)
            let revSecond = scaler.scaleAxis1(lines: -1, multiplier: 0.75, nowNs: 30_000_000)
            let reverseResetsOk = revBefore == 0 && revFirst == 0 && revSecond == -1

            scaler.reset()
            let idleBefore = scaler.scaleAxis1(lines: 1, multiplier: 0.75, nowNs: 10_000_000)
            let idleAfter = scaler.scaleAxis1(lines: 1, multiplier: 0.75, nowNs: 700_000_000)
            let idleResetsOk = idleBefore == 0 && idleAfter == 0

            let axis2Independent = scaler.scaleAxis2(lines: 1, multiplier: 0.5, nowNs: 10_000_000) == 0
                && scaler.scaleAxis2(lines: 1, multiplier: 0.5, nowNs: 20_000_000) == 1
            check("scroll fractional accumulator (0.25x/0.5x/0.75x/1.25x/4x/-1x, reverse & idle reset)",
                  q25Ok && q50Ok && q75Ok && q125Ok && q400Ok && revOk && reverseResetsOk && idleResetsOk && axis2Independent)

            var clickTracker = ClickStateTracker()
            let p0 = CGPoint(x: 100, y: 100)
            let pNear = CGPoint(x: 102, y: 101)
            let pFar = CGPoint(x: 150, y: 150)
            let c1d = clickTracker.nextClickState(for: .left, down: true, at: p0, now: 1.0, doubleClickInterval: 0.5)
            let c1u = clickTracker.nextClickState(for: .left, down: false, at: p0, now: 1.02, doubleClickInterval: 0.5)
            let c2d = clickTracker.nextClickState(for: .left, down: true, at: pNear, now: 1.2, doubleClickInterval: 0.5)
            let c2u = clickTracker.nextClickState(for: .left, down: false, at: pNear, now: 1.22, doubleClickInterval: 0.5)
            let c3d = clickTracker.nextClickState(for: .left, down: true, at: pNear, now: 1.4, doubleClickInterval: 0.5)
            let cRight = clickTracker.nextClickState(for: .right, down: true, at: pNear, now: 1.41, doubleClickInterval: 0.5)
            let cTimeout = clickTracker.nextClickState(for: .left, down: true, at: pNear, now: 2.5, doubleClickInterval: 0.5)
            let cMoved = clickTracker.nextClickState(for: .left, down: true, at: pFar, now: 2.6, doubleClickInterval: 0.5)
            check("click state tracker (1->2->3, timeout & distance reset)",
                  c1d == 1 && c1u == 1 && c2d == 2 && c2u == 2 && c3d == 3 && cRight == 1 && cTimeout == 1 && cMoved == 1)

            var debounce = ButtonDebounceTracker()
            let up1 = debounce.shouldSuppress(button: 3, isDown: false, nowNs: 100_000_000, debounceMS: 15)
            let chatterDown = debounce.shouldSuppress(button: 3, isDown: true, nowNs: 105_000_000, debounceMS: 15)
            let chatterUp = debounce.shouldSuppress(button: 3, isDown: false, nowNs: 106_000_000, debounceMS: 15)
            // Simulate a dropped debounced up followed by a real press after debounceMS:
            _ = debounce.shouldSuppress(button: 3, isDown: false, nowNs: 200_000_000, debounceMS: 15)
            _ = debounce.shouldSuppress(button: 3, isDown: true, nowNs: 205_000_000, debounceMS: 15)
            let realDownAfter = debounce.shouldSuppress(button: 3, isDown: true, nowNs: 250_000_000, debounceMS: 15)
            let realUpAfter = debounce.shouldSuppress(button: 3, isDown: false, nowNs: 280_000_000, debounceMS: 15)
            check("button debounce filters chatter & clears stale state on fresh down",
                  !up1 && chatterDown && chatterUp && !realDownAfter && !realUpAfter)

            var meter = PollingRateMeter()
            for i in 0...10 {
                meter.record(nowNs: UInt64(10 + i) * 1_000_000)
            }
            let activeSample = meter.sample(nowNs: 30_000_000)
            let idleBurstSample = meter.sample(nowNs: 250_000_000)
            let afterIdleSample = meter.sample(nowNs: 300_000_000)
            check("polling rate meter captures burst peak before idle reset",
                  activeSample.currentRate == 1000 && activeSample.sampledPeak == 1000
                  && idleBurstSample.currentRate == 0 && idleBurstSample.sampledPeak == 1000
                  && afterIdleSample.currentRate == 0 && afterIdleSample.sampledPeak == nil)

            let fnKeys = [kVK_F1, kVK_F5, kVK_F11, kVK_F12, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown]
            let fnFlagsOk = fnKeys.allSatisfy { ActionPerformer.effectiveKeyFlags(for: $0).contains(.maskSecondaryFn) }
            let arrowFlags = ActionPerformer.effectiveKeyFlags(for: kVK_LeftArrow)
            let letterFlags = ActionPerformer.effectiveKeyFlags(for: kVK_ANSI_A)
            let multilineSegments = ActionPerformer.typeSegments(for: "ab\nc\r\nd\re")
            let expectedMultiline: [ActionPerformer.TypeSegment] = [
                .unicode(Array("ab".utf16)),
                .returnKey,
                .unicode(Array("c".utf16)),
                .returnKey,
                .unicode(Array("d".utf16)),
                .returnKey,
                .unicode(Array("e".utf16)),
            ]
            let chunkedSegments = ActionPerformer.typeSegments(for: String(repeating: "x", count: 45))
            let emoji = ActionPerformer.typeSegments(for: String(repeating: "a", count: 19) + "🌅")
            check("Text batches keep surrogate pairs together", emoji.last == .unicode(Array("🌅".utf16)))
            let chunkCounts = chunkedSegments.map { segment -> Int in
                if case .unicode(let units) = segment { return units.count }
                return -1
            }
            check("ActionPerformer.key & typeSegments (secondaryFn, newlines, 20-unit UTF-16 chunks)",
                  fnFlagsOk
                  && arrowFlags.contains([.maskSecondaryFn, .maskNumericPad])
                  && !letterFlags.contains(.maskSecondaryFn)
                  && multilineSegments == expectedMultiline
                  && chunkCounts == [20, 20, 5])
        }
    }

    /// A failed readback can mean the device accepted the write but lost its reply.
    /// Always attempt restoration, and report recovery failures separately.
    private static func temporaryChange(_ test: () throws -> Void, restore: () throws -> Void) throws {
        do {
            try test()
        } catch {
            let original = error
            do { try restore() }
            catch { throw HIDError.verifyFailed("Restoration failed: \(error.localizedDescription). Original error: \(original.localizedDescription)") }
            throw original
        }
        try restore()
    }

    private static func executeVIA(_ hid: HIDTransport, _ info: DeviceInfo) {
        let probe = VIA(hid: hid)
        print("Keyboard: \(info.product) by \(info.manufacturer), \(info.usbID), firmware \(info.firmware), via \(info.link)")
        do {
            let version = try probe.protocolVersion()
            let via = VIA(hid: hid, version: version)
            let customLighting = via.usesCustomLighting
            check("VIA protocol version is supported (9 or 11)", version == 9 || version == 11, "got \(version)")
            let layers = try via.layerCount()
            check("layer count", layers == 4, "got \(layers)")
            let macroCount = try via.macroCount()
            let bufferSize = try via.macroBufferSize()
            check("macro storage", macroCount == 16 && bufferSize == 512, "\(macroCount) slots, \(bufferSize) bytes")

            guard failures == 0 else { finish() }
            let keymap = try via.readKeymap(layers: layers)
            let expectedFactory = FactoryKeymap.layers(for: version)
            var diffs = 0
            for layer in 0..<min(layers, expectedFactory.count) {
                diffs += Layout.all.filter { keymap[layer][$0.index] != expectedFactory[layer][$0.index] }.count
            }
            check("keymap read (\(layers) layers)", keymap.count == layers, "\(diffs) positions differ from factory")

            // Key write on a matrix cell with no switch behind it.
            let spare = 6 * VIA.cols
            let layer = layers - 1
            let original = try via.readKey(layer: layer, index: spare)
            try temporaryChange {
                try via.setKey(layer: layer, index: spare, code: 0x0004)
            } restore: {
                try via.setKey(layer: layer, index: spare, code: original)
            }
            check("key write, verify and restore", try via.readKey(layer: layer, index: spare) == original)

            // Macro memory: write a test image, then put back exactly what was there.
            let before = try via.readMacroBuffer(size: bufferSize)
            let usable = VIA.usableMacroBytes(bufferSize: bufferSize)
            if before[usable...].allSatisfy({ $0 == 0 }) {
                var content = Array(before[..<usable])
                while content.last == 0 { content.removeLast() }
                let long = MacroCodec.image([[MacroStep(kind: .text, text: String(repeating: "Desktudio macro test. ", count: 12))]] + sampleMacros)
                try temporaryChange {
                    try via.writeMacroBuffer(long, bufferSize: bufferSize)
                    check("macro write and verify (\(long.count) bytes)", true)
                } restore: {
                    try via.writeMacroBuffer(content, bufferSize: bufferSize)
                }
                check("macro memory restored", try via.readMacroBuffer(size: bufferSize) == before)
            } else {
                check("macro write (skipped: tail of buffer in use)", true)
            }

            let rows = try via.matrixState()
            check("live switch state readable", rows.count == VIA.rows, rows.map { String($0, radix: 16) }.joined(separator: " "))

            // Lighting: nudge speed and hue, confirm the keyboard reports them, then put them back.
            let lit = try via.readLighting()
            var speedOk = true
            try temporaryChange {
                for lvl in LightingCatalog.minSpeed...LightingCatalog.maxSpeed {
                    try via.setLighting(.speed, [LightingState.rawSpeed(level: lvl, usesCustomLighting: customLighting)])
                    Thread.sleep(forTimeInterval: 0.05)
                    let rawBack = try via.readLighting().speed
                    let lvlBack = LightingState.speedLevel(raw: rawBack, usesCustomLighting: customLighting)
                    if lvlBack != lvl {
                        speedOk = false
                    }
                }
            } restore: {
                try via.setLighting(.speed, [lit.speed])
                guard try via.readLighting().speed == lit.speed else {
                    throw HIDError.verifyFailed("Lighting speed was not restored")
                }
            }
            check("lighting speed levels round-trip", speedOk)

            let other = lit.hue &+ 7

            var hueOK = false
            try temporaryChange {
                try via.setLighting(.color, [other, lit.saturation])
                let changed = try via.readLighting()
                hueOK = changed.hue == other && changed.saturation == lit.saturation
            } restore: {
                try via.setLighting(.color, [lit.hue, lit.saturation])
                let after = try via.readLighting()
                guard after.hue == lit.hue && after.saturation == lit.saturation else {
                    throw HIDError.verifyFailed("Lighting colour was not restored")
                }
            }
            check("lighting write, read back and restore", hueOK,
                  "effect \(lit.effect), brightness level \(LightingState.brightnessLevel(raw: lit.brightness, usesCustomLighting: customLighting)), hue \(lit.hue)")
        } catch {
            check("keyboard communication", false, error.localizedDescription)
        }
        finish()
    }

    private static func finish() -> Never {
        print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
        exit(failures == 0 ? 0 : 1)
    }
}
