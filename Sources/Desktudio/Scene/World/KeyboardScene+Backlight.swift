import SceneKit
import AppKit
import simd

extension KeyboardScene {
    // MARK: Per-frame work

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        stepFrame(atTime: time)
    }

    func stepFrame(atTime time: TimeInterval) {
        lock.lock()
        let rawDt = time - lastTime
        lastTime = time
        // When waking from an idle pause, rawDt can be seconds long; step one nominal frame instead of jumping.
        let dt: Float = (rawDt <= 0 || rawDt > 0.08) ? (1.0 / 60.0) : Float(rawDt)

        var shouldApplyPose = false
        if !isCameraSettled {
            let converged = abs(pose.distance - goal.distance) < 1e-4
                && abs(pose.pitch - goal.pitch) < 1e-4
                && abs(pose.yaw - goal.yaw) < 1e-4
                && abs(pose.fov - goal.fov) < 1e-4
                && simd_length_squared(pose.target - goal.target) < 1e-8
            if converged {
                pose = goal
                isCameraSettled = true
                cameraInteractive = false
            } else {
                let speed: Float = cameraInteractive ? 12.0 : 6.5
                pose = pose.mixed(toward: goal, 1 - exp(-dt * speed))
            }
            shouldApplyPose = true
        }

        // Step mechanical springs (keycaps, rotary knob, mouse scroll wheel) cleanly on CPU
        // so both SceneKit and our Metal path tracer stay smoothly animated.
        let blendFast = dt > 0 ? (1 - exp(-dt * 28.0)) : 1.0
        var keyUpdates = [(Int, Float)]()
        var removedKeys = [Int]()
        for (idx, target) in keyTargetY {
            let cur = Float(capNodes[idx]?.position.y ?? CGFloat(target))
            if abs(cur - target) < 5e-4 || dt <= 0 {
                keyUpdates.append((idx, target))
                removedKeys.append(idx)
            } else {
                keyUpdates.append((idx, cur + (target - cur) * blendFast))
            }
        }
        for idx in removedKeys { keyTargetY.removeValue(forKey: idx) }

        var newKnobYaw: Float?
        if abs(knobCurrentYaw - knobTargetYaw) > 1e-4 {
            knobCurrentYaw = abs(knobTargetYaw - knobCurrentYaw) < 5e-4 || dt <= 0
                ? knobTargetYaw
                : knobCurrentYaw + (knobTargetYaw - knobCurrentYaw) * blendFast
            newKnobYaw = knobCurrentYaw
        }
        var newWheelX: Float?
        if abs(wheelCurrentX - wheelTargetX) > 1e-4 {
            wheelCurrentX = abs(wheelTargetX - wheelCurrentX) < 5e-4 || dt <= 0
                ? wheelTargetX
                : wheelCurrentX + (wheelTargetX - wheelCurrentX) * blendFast
            newWheelX = wheelCurrentX
        }
        var newWheelY: Float?
        if wheelHasRestY && abs(wheelCurrentY - wheelTargetY) > 1e-4 {
            wheelCurrentY = abs(wheelTargetY - wheelCurrentY) < 5e-4 || dt <= 0
                ? wheelTargetY
                : wheelCurrentY + (wheelTargetY - wheelCurrentY) * blendFast
            newWheelY = wheelCurrentY
        }

        var ds21KeyUpdates = [(Int, Float)]()
        var ds21RemovedKeys = [Int]()
        for (idx, target) in ds21KeyTargetY {
            let node = ds21Rig?.capNodes[idx] ?? DS21Layout.slot(at: idx)?.knobIndex.flatMap { ds21Rig?.knobNodes[$0] }
            let cur = Float(node?.position.y ?? CGFloat(target))
            if abs(cur - target) < 5e-4 || dt <= 0 {
                ds21KeyUpdates.append((idx, target))
                ds21RemovedKeys.append(idx)
            } else {
                ds21KeyUpdates.append((idx, cur + (target - cur) * blendFast))
            }
        }
        for idx in ds21RemovedKeys { ds21KeyTargetY.removeValue(forKey: idx) }

        var ds21KnobUpdates = [(Int, Float)]()
        var ds21KnobFlashes: [Float]? = nil
        for i in 0..<4 {
            let target = ds21KnobTargetYaw[i]
            let cur = ds21KnobCurrentYaw[i]
            if abs(target - cur) > 1e-4 {
                let next = abs(target - cur) < 5e-4 || dt <= 0 ? target : cur + (target - cur) * blendFast
                ds21KnobCurrentYaw[i] = next
                ds21KnobUpdates.append((i, next))
            }
            if ds21KnobFlashActive[i] {
                let elapsed = time - ds21KnobFlashTime[i]
                let weight: Float = elapsed >= 0.35 ? 0 : Float(1.0 - max(0, elapsed) / 0.35)
                if ds21KnobFlashes == nil { ds21KnobFlashes = [0, 0, 0, 0] }
                ds21KnobFlashes?[i] = weight
                if weight <= 0.001 {
                    ds21KnobFlashActive[i] = false
                }
            }
        }

        let state = lighting
        let ds21State = ds21Lighting
        let indicator = ds21ModeIndicator
        let ds21ScreenActive = ds21ScreenSync
        let ds21FollowsBright = ds21ScreenSyncFollowsBrightness
        let tNow = currentSceneTime(time)
        var activeRipples: [ReactiveRipple] = []
        var activeLasers: [ReactiveLaser] = []
        var activeFades: [Int: ReactiveFade] = [:]
        var activeDS21Ripples: [ReactiveRipple] = []
        var activeDS21Fades: [Int: ReactiveFade] = [:]
        if !state.musicSync {
            if isReactiveLightingLocked {
                if !ripples.isEmpty { ripples.removeAll { tNow - $0.time > 3.5 || $0.time > tNow + 0.1 } }
                if !lasers.isEmpty { lasers.removeAll { tNow - $0.time > 2.5 || $0.time > tNow + 0.1 } }
                if !fades.isEmpty { fades = fades.filter { tNow - $0.value.time < 3.0 && $0.value.time <= tNow + 0.1 } }
                if pendingReactiveDemo {
                    pendingReactiveDemo = false
                    let demoKeys = [2 * 16 + 5, 2 * 16 + 7, 3 * 16 + 6, 2 * 16 + 4, 1 * 16 + 6]
                    let demoKey = demoKeys[Int(max(0, tNow) * 0.45) % demoKeys.count]
                    addReactiveEventLocked(key: demoKey, at: tNow)
                }
                activeRipples = ripples
                activeLasers = lasers
                activeFades = fades
            } else {
                pendingReactiveDemo = false
                if !ripples.isEmpty { ripples.removeAll() }
                if !lasers.isEmpty { lasers.removeAll() }
                if !fades.isEmpty { fades.removeAll() }
            }
        }
        if !ds21State.musicSync && !ds21ScreenActive && isDS21ReactiveLightingLocked {
            if !ds21Ripples.isEmpty { ds21Ripples.removeAll { tNow - $0.time > 3.0 || $0.time > tNow + 0.1 } }
            if !ds21Fades.isEmpty { ds21Fades = ds21Fades.filter { tNow - $0.value.time < 2.2 && $0.value.time <= tNow + 0.1 } }
            activeDS21Ripples = ds21Ripples
            activeDS21Fades = ds21Fades
        } else {
            if !ds21Ripples.isEmpty { ds21Ripples.removeAll() }
            if !ds21Fades.isEmpty { ds21Fades.removeAll() }
        }
        let isReactiveRest = (state.effect == 7 || state.effect == 8 || state.effect == 9 || state.effect == 17)
        let isStaticEffect = !state.musicSync && (state.brightness == 0 || state.effect == 0 || state.effect == 6 || isReactiveRest)
            && activeRipples.isEmpty && activeLasers.isEmpty && activeFades.isEmpty && pressed.isEmpty
        let needsBacklightUpdate = !isStaticEffect || !staticBacklightClean
        let ds21Effect = Int(ds21State.effect)
        let isDS21StaticEffect = !ds21State.musicSync && !ds21ScreenActive
            && (ds21State.brightness == 0 || DS21LightingCatalog.isStatic(ds21Effect) || DS21LightingCatalog.isReactive(ds21Effect))
            && activeDS21Ripples.isEmpty && activeDS21Fades.isEmpty && ds21Pressed.isEmpty
        let needsDS21BacklightUpdate = !isDS21StaticEffect || !ds21StaticBacklightClean
        let monitor = (state.musicSync || ds21State.musicSync) ? audioMonitor : nil
        let ds21Sampler = ds21ScreenActive ? screenSampler : nil
        let pressedSnapshot = pressed
        let ds21PressedSnapshot = ds21Pressed
        lock.unlock()

        if shouldApplyPose {
            applyPose()
        }
        if !keyUpdates.isEmpty || newKnobYaw != nil || newWheelX != nil || newWheelY != nil || !ds21KeyUpdates.isEmpty || !ds21KnobUpdates.isEmpty {
            for (idx, y) in keyUpdates { capNodes[idx]?.position.y = CGFloat(y) }
            if let y = newKnobYaw { knob.simdEulerAngles.y = y }
            if newWheelX != nil || newWheelY != nil, let wheel = wheelNodeCached {
                if let x = newWheelX { wheel.simdEulerAngles.x = x }
                if let y = newWheelY { wheel.position.y = CGFloat(y) }
            }
            for (idx, y) in ds21KeyUpdates {
                if let cap = ds21Rig?.capNodes[idx] {
                    cap.position.y = CGFloat(y)
                } else if let k = DS21Layout.slot(at: idx)?.knobIndex {
                    ds21Rig?.knobNodes[k]?.position.y = CGFloat(y)
                }
            }
            for (k, yaw) in ds21KnobUpdates {
                ds21Rig?.knobNodes[k]?.simdEulerAngles.y = yaw
            }
            transformRevision &+= 1
        }
        if let flashes = ds21KnobFlashes {
            updateDS21KnobEmissions(flashWeights: flashes)
            materialRevision &+= 1
        }

        if needsBacklightUpdate || needsDS21BacklightUpdate {
            let sharedAudio: AudioSnapshot? = {
                guard let monitor else { return nil }
                let delayOffset = state.musicSync ? state.musicSyncOffsetMs : ds21State.musicSyncOffsetMs
                let audioDelay = MusicLightEngine.delay(
                    outputLatency: monitor.outputLatency(),
                    userOffsetMs: delayOffset,
                    consumerLatency: 0.025
                )
                return monitor.snapshot(delay: audioDelay)
            }()
            if needsBacklightUpdate {
                let audio: AudioSnapshot
                if state.musicSync, let sharedAudio {
                    audio = sharedAudio
                } else {
                    audio = audioSnapshot
                }
                updateBacklight(state, time: tNow, audio: audio, pressed: pressedSnapshot,
                                ripples: activeRipples, lasers: activeLasers, fades: activeFades)
                if isStaticEffect {
                    lock.lock()
                    if lighting == state { staticBacklightClean = true }
                    lock.unlock()
                }
            }
            if needsDS21BacklightUpdate {
                let ds21Audio: AudioSnapshot
                if ds21State.musicSync, let monitor {
                    let audioDelay = MusicLightEngine.delay(
                        outputLatency: monitor.outputLatency(),
                        userOffsetMs: ds21State.musicSyncOffsetMs,
                        consumerLatency: 0.025
                    )
                    ds21Audio = monitor.snapshot(delay: audioDelay)
                } else {
                    ds21Audio = audioSnapshot
                }
                updateDS21Backlight(
                    ds21State,
                    indicator: indicator,
                    screenSync: ds21ScreenActive,
                    followsBrightness: ds21FollowsBright,
                    sampler: ds21Sampler,
                    time: tNow,
                    audio: ds21Audio,
                    pressed: ds21PressedSnapshot,
                    ripples: activeDS21Ripples,
                    fades: activeDS21Fades
                )
                if isDS21StaticEffect {
                    lock.lock()
                    if ds21Lighting == ds21State && ds21ScreenSync == ds21ScreenActive && ds21ModeIndicator == indicator {
                        ds21StaticBacklightClean = true
                    }
                    lock.unlock()
                }
            }
        }

        lock.lock()
        let cb = consumeIdleTransitionLocked(now: CACurrentMediaTime())
        lock.unlock()
        if let cb {
            DispatchQueue.main.async { cb(false) }
        }
    }

    /// Real-time visualization of firmware lighting effects plus live music-reactive audio visualizer.
    private func updateBacklight(
        _ s: LightingState,
        time: Float,
        audio: AudioSnapshot,
        pressed pressedSnapshot: Set<Int>,
        ripples activeRipples: [ReactiveRipple],
        lasers activeLasers: [ReactiveLaser],
        fades activeFades: [Int: ReactiveFade]
    ) {
        let level = (s.effect == 0 && !s.musicSync) ? 0 : Float(s.brightness) / Float(LightingCatalog.maxBrightness)
        let hueNorm = Float(s.hue) / 255
        let satNorm = Float(s.saturation) / 255
        let base = SIMD3<Float>(Self.rgb(hue: hueNorm, saturation: satNorm))
        var slotRGBs = [SIMD3<Float>](repeating: .zero, count: glowSlots.count)
        var anySlotChanged = false
        var knobColor = SIMD3<Float>.zero

        if s.musicSync {
            // Same engine as the HID pump: the board's single colour + level is the truth, and the
            // per-key pattern below only shades around it, so screen and keyboard pulse together.
            let f = musicEngine.step(audio, settings: .init(s), now: Date().timeIntervalSinceReferenceDate)
            let primary: SIMD3<Float>
            let accent: SIMD3<Float>
            if s.musicColorMode == .dynamic && audio.hasCoverColor {
                // Keep the true unblended cover pair so bars/waves/rings show clear contrast between both cover colours.
                primary = SIMD3(Self.rgb(hue: audio.coverHue, saturation: max(0.75, audio.coverSaturation)))
                accent = SIMD3(Self.rgb(hue: audio.secondaryCoverHue, saturation: max(0.75, audio.secondaryCoverSaturation)))
            } else if s.musicColorMode == .wallpaper {
                let wp = WallpaperColorSampler.shared.currentPalette()
                primary = SIMD3(Self.rgb(hue: wp.hue, saturation: max(0.75, wp.saturation)))
                accent = SIMD3(Self.rgb(hue: wp.secondaryHue, saturation: max(0.75, wp.secondarySaturation)))
            } else {
                primary = f.rgb
                accent = f.accentRGB
            }
            let sens = Float(s.musicSensitivity)
            let depth: Float = f.isPlaying ? 0.96 : 0.0
            // Pulse ring: launched by each beat, expands outward as the flash decays.
            let ringRadius = (1 - f.flash) * 9.0
            let meterFill = min(16, f.energy * 16.5)

            for i in glowSlots.indices {
                let slot = glowSlots[i]
                let x = slot.x, z = slot.z
                let col = slot.col
                let vLevel = slot.vLevel
                var pattern: Float = 1
                var accentMix: Float = 0

                switch s.musicMode {
                case .equalizer:
                    let height = min(1, audio.bands[col] * sens) * 4.8
                    let diff = height - vLevel
                    pattern = diff >= 1 ? 1.0 : (diff > 0 ? 0.18 + 0.82 * diff : 0.025)
                    accentMix = diff > 0 ? min(1, (vLevel / 4.0) * 0.85) : 0

                case .pulse:
                    let d = sqrt(x * x + z * z)
                    let ring = expf(-(d - ringRadius) * (d - ringRadius) * 0.55) * f.flash
                    let core = max(0, 1 - d / 5.5) * f.energy * 0.65
                    pattern = min(1, 0.03 + ring * 1.3 + core)
                    accentMix = min(1, ring * 0.95)

                case .wave:
                    let n = audio.waveform.count
                    let w0 = n > 0 ? audio.waveform[min(n - 1, col * 2)] : 0
                    let w1 = n > 1 ? audio.waveform[min(n - 1, col * 2 + 1)] : w0
                    let center = 2.0 + 0.5 * (w0 + w1) * 2.35 * min(1, f.energy * 1.5 + 0.25)
                    let dist = abs(vLevel - center)
                    let spine = expf(-dist * dist * 1.35)
                    pattern = 0.03 + 0.97 * spine
                    accentMix = spine * max(0.55, f.flash * 0.95)

                case .vuMeter:
                    let c = Float(col)
                    pattern = c < meterFill - 1 ? 1.0 : (c < meterFill ? 0.18 + 0.82 * (meterFill - c) : 0.025)
                    accentMix = c >= 12 ? 0.92 : (c >= 8 ? 0.55 : 0)
                }

                var c = primary + (accent - primary) * accentMix
                if s.musicColorMode == .fire && s.musicMode == .equalizer {
                    c = SIMD3(Self.rgb(hue: min(0.16, f.hue + vLevel * 0.032), saturation: f.saturation))
                } else if s.musicColorMode == .dynamic && s.musicMode == .equalizer && !audio.hasCoverColor {
                    let eqHue = (f.hue + Float(col) * 0.032 + vLevel * 0.04).truncatingRemainder(dividingBy: 1.0)
                    c = SIMD3(Self.rgb(hue: eqHue < 0 ? eqHue + 1 : eqHue, saturation: 0.95))
                }
                let envelopeGain: Float = f.isPlaying ? (0.68 + 0.32 * f.level) : f.level
                let gain = envelopeGain * ((1 - depth) + depth * pattern * 1.25)
                var out = c * level * gain
                let peak = max(out.x, max(out.y, out.z))
                if peak > 1.0 { out /= peak }
                if slot.index == 1 * 16 + 13 { knobColor = out }
                if updateSlotColor(at: i, rgb: out, into: &slotRGBs[i]) { anySlotChanged = true }
            }
        } else {
            let speedFactor = max(0.25, Float(s.speed) * 0.5)
            let t = time * speedFactor

            for i in glowSlots.indices {
                let slot = glowSlots[i]
                let index = slot.index
                let x = slot.x, z = slot.z
                let isDown = pressedSnapshot.contains(index)
                var c = base
                var gain: Float = 1.0

                switch s.effect {
                case 0: // Off
                    gain = 0.0

                case 6: // Static
                    c = base
                    gain = isDown ? 1.30 : 1.0

                case 5: // Breathe
                    c = base
                    let phase = sin(t * 1.8)
                    gain = 0.08 + 0.92 * pow(0.5 + 0.5 * phase, 1.6)
                    if isDown { gain = max(gain, 1.25) }

                case 1: // Wave (Smooth rainbow wave left-to-right)
                    let hue = (x / 14.0 - t * 0.7).truncatingRemainder(dividingBy: 1.0) + 1.0
                    c = SIMD3(Self.rgb(hue: hue, saturation: 1.0))
                    gain = isDown ? 1.28 : 1.05

                case 2: // Colour Cloud (Organic 2D shifting cloud colors)
                    let n1 = sin(x * 0.35 + t * 0.6)
                    let n2 = cos(z * 0.75 - t * 0.45)
                    let hue = (n1 * 0.3 + n2 * 0.3 + t * 0.15 + 2.0)
                    c = SIMD3(Self.rgb(hue: hue, saturation: 0.96))
                    gain = isDown ? 1.28 : 1.05

                case 3: // Vortex (Swirling rainbow around center)
                    let angle = atan2(z, x)
                    let dist = sqrt(x * x + z * z)
                    let hue = (angle / (2 * .pi) - dist * 0.06 + t * 0.8 + 2.0)
                    c = SIMD3(Self.rgb(hue: hue, saturation: 1.0))
                    gain = isDown ? 1.28 : 1.05

                case 4: // Colour Mix (Diagonal blended rainbow waves)
                    let diag = (x * 0.8 + z * 1.4)
                    let hue = (diag / 14.0 - t * 0.5 + 2.0)
                    c = SIMD3(Self.rgb(hue: hue, saturation: 1.0))
                    gain = isDown ? 1.28 : 1.05

                case 13: // Wave Bar (Vertical gradient bars sweeping horizontally)
                    let bar = sin(x * 0.8 - t * 2.2)
                    gain = 0.18 + 0.90 * pow(max(0, bar), 2.0)
                    let hue = (x / 16.0 + t * 0.25 + hueNorm + 2.0)
                    c = SIMD3(Self.rgb(hue: hue, saturation: max(0.75, satNorm)))

                case 12: // Traverse (Chaser travelling along keys)
                    let pathPos = Float(index % 16) + Float(index / 16) * 16.0
                    let chaser = (t * 22.0).truncatingRemainder(dividingBy: 80.0)
                    let chaserPos = chaser < 0 ? chaser + 80.0 : chaser
                    let dist = min(abs(pathPos - chaserPos), 80.0 - abs(pathPos - chaserPos))
                    gain = max(0.14, exp(-dist * 0.32))
                    c = SIMD3(Self.rgb(hue: pathPos / 80.0 + t * 0.2 + hueNorm + 2.0, saturation: max(0.75, satNorm)))

                case 16: // Scan (Back-and-forth scanner bar)
                    let scanX = sin(t * 1.8) * 7.2
                    let dist = abs(x - scanX)
                    gain = max(0.10, exp(-dist * dist * 0.55))
                    c = base

                case 10: // Starry (Individual twinkling stars)
                    let p = Float((index * 197) % 314) / 50.0
                    let twinkle = sin(t * 2.8 + p)
                    gain = max(0.10, pow(max(0, twinkle), 3.6))
                    c = SIMD3(Self.rgb(hue: Float((index * 47) % 100) / 100.0 + t * 0.05 + hueNorm + 2.0, saturation: max(0.75, satNorm)))

                case 14: // Meteor (Diagonal falling streaks)
                    let pos = ((x * 0.7 + z * 1.5) - t * 7.0).truncatingRemainder(dividingBy: 10.0)
                    let streak = (pos < 0 ? pos + 10.0 : pos)
                    gain = max(0.10, exp(-streak * 0.75))
                    c = SIMD3(Self.rgb(hue: x * 0.04 - t * 0.15 + hueNorm + 2.0, saturation: max(0.75, satNorm)))

                case 15: // Rain (Falling raindrops along columns)
                    let colOffset = Float((index * 73) % 16) * 0.8
                    let drop = ((z + 2.5) - (t * 4.5 + colOffset).truncatingRemainder(dividingBy: 6.0))
                    let trail = (drop < 0 ? drop + 6.0 : drop)
                    gain = max(0.10, exp(-trail * 1.5))
                    c = SIMD3(Self.rgb(hue: Float(index % 16) / 16.0 + hueNorm + 0.58, saturation: max(0.75, satNorm)))

                case 11: // Flowers Open (Blooming flower petals expanding)
                    let r = sqrt(x * x + z * z)
                    let theta = atan2(z, x)
                    let petals = sin(theta * 5.0 + t * 1.2)
                    let wave = sin(r * 1.4 - t * 2.4 + petals * 0.7)
                    gain = 0.20 + 0.88 * (0.5 + 0.5 * wave)
                    c = SIMD3(Self.rgb(hue: r * 0.08 - t * 0.25 + hueNorm + 2.0, saturation: max(0.75, satNorm)))

                case 18: // Centre Spread (Concentric rings spreading from center)
                    let r = sqrt(x * x + z * z)
                    let ring = sin(r * 1.3 - t * 3.0)
                    gain = 0.16 + 0.90 * pow(max(0, ring), 2.0)
                    c = SIMD3(Self.rgb(hue: r * 0.08 - t * 0.2 + hueNorm + 2.0, saturation: max(0.75, satNorm)))

                case 8: // Stone (Ripple expanding outwards from pressed or demo keys)
                    var rippleSum: Float = 0
                    for rip in activeRipples {
                        let elapsed = max(0, time - rip.time)
                        let radius = elapsed * speedFactor * 10.0
                        let d = sqrt((x - rip.x) * (x - rip.x) + (z - rip.z) * (z - rip.z))
                        let ringDist = abs(d - radius)
                        let ring = exp(-ringDist * ringDist * 1.5) * exp(-elapsed * 0.85)
                        rippleSum += ring
                    }
                    gain = max(0.12, min(1.3, rippleSum + (isDown ? 1.15 : 0.0)))
                    c = base

                case 9: // Laser (Horizontal laser beam shooting across row)
                    var laserSum: Float = 0
                    for las in activeLasers {
                        let elapsed = max(0, time - las.time)
                        let rowDist = abs(z - las.z)
                        if rowDist < 0.65 {
                            let beamFront = elapsed * speedFactor * 18.0
                            let distFromOrigin = abs(x - las.originX)
                            let onBeam = abs(distFromOrigin - beamFront)
                            let laserIntensity = exp(-onBeam * 0.7) * exp(-elapsed * 1.2)
                            laserSum += laserIntensity
                        }
                    }
                    gain = max(0.12, min(1.3, laserSum + (isDown ? 1.15 : 0.0)))
                    c = base

                case 7: // Slow Fade (Key lights up on press, slowly fades out)
                    var fadeVal: Float = 0
                    if let fade = activeFades[index] {
                        let elapsed = max(0, time - fade.time)
                        fadeVal = max(0, 1.0 - elapsed / 1.6)
                    }
                    gain = max(0.10, isDown ? 1.2 : fadeVal)
                    c = base

                case 17: // Trigger Colour (Key lights up with a vibrant cycling color on press)
                    var fadeVal: Float = 0
                    var triggerHue = hueNorm
                    if let fade = activeFades[index] {
                        let elapsed = max(0, time - fade.time)
                        fadeVal = max(0, 1.0 - elapsed / 1.6)
                        triggerHue = fade.hue
                    }
                    gain = max(0.14, isDown ? 1.2 : fadeVal)
                    c = (fadeVal > 0.05 || isDown) ? SIMD3(Self.rgb(hue: triggerHue, saturation: 1.0)) : base

                default:
                    c = base
                    gain = 1.0
                }

                if s.reactiveTypingRipple && !activeRipples.isEmpty {
                    var rippleBoost: Float = 0
                    var rippleRGB = base
                    for rip in activeRipples {
                        let elapsed = max(0, time - rip.time)
                        let radius = elapsed * speedFactor * 11.5
                        let d = sqrt((x - rip.x) * (x - rip.x) + (z - rip.z) * (z - rip.z))
                        let ringDist = abs(d - radius)
                        let ring = exp(-ringDist * ringDist * 1.7) * exp(-elapsed * 1.0)
                        if ring > rippleBoost {
                            rippleBoost = ring
                            rippleRGB = SIMD3(Self.rgb(hue: rip.hue, saturation: 0.95))
                        }
                    }
                    if rippleBoost > 0.02 {
                        c = c * (1 - min(1, rippleBoost)) + rippleRGB * min(1, rippleBoost * 1.25)
                        gain = max(gain, min(1.38, gain + rippleBoost * 0.9))
                    }
                }

                let out = c * level * gain * 1.30
                if index == 1 * 16 + 13 { knobColor = out }
                if updateSlotColor(at: i, rgb: out, into: &slotRGBs[i]) { anySlotChanged = true }
            }
        }

        if anySlotChanged {
            flushPlateGlowTexture(slotRGBs: slotRGBs)
        }

        // Update rotary knob halo only when quantized RGB changes.
        let kr = min(max(knobColor.x, 0), 1), kg = min(max(knobColor.y, 0), 1), kb = min(max(knobColor.z, 0), 1)
        let kqr = Int16((kr * 255).rounded()), kqg = Int16((kg * 255).rounded()), kqb = Int16((kb * 255).rounded())
        let knobChanged = kqr != lastKnobR || kqg != lastKnobG || kqb != lastKnobB
        if knobChanged {
            lastKnobR = kqr
            lastKnobG = kqg
            lastKnobB = kqb
            knobGlowMaterial.multiply.contents = (kqr == 0 && kqg == 0 && kqb == 0)
                ? NSColor.black
                : NSColor(srgbRed: CGFloat(kr), green: CGFloat(kg), blue: CGFloat(kb), alpha: 1)
        }
        if anySlotChanged || knobChanged {
            backlightRevision &+= 1
        }
    }

    /// Real-time 3D RGB Matrix & sync preview on the DS21 numpad (plate glow + all 17 white keycap skirts).
    private func updateDS21Backlight(
        _ s: DS21LightingState,
        indicator: DS21SetupMode?,
        screenSync: Bool,
        followsBrightness: Bool,
        sampler: ScreenColorSampler?,
        time: Float,
        audio: AudioSnapshot,
        pressed pressedSnapshot: Set<Int>,
        ripples activeRipples: [ReactiveRipple],
        fades activeFades: [Int: ReactiveFade]
    ) {
        guard let rig = ds21Rig else { return }
        let level = (s.effect == 0 && !s.musicSync && !screenSync) ? 0 : Float(s.brightness) / 255.0
        let hueNorm = Float(s.hue) / 255.0
        let satNorm = Float(s.saturation) / 255.0
        let base = Self.rgb(hue: hueNorm, saturation: satNorm)
        let speedFactor = max(0.25, Float(s.speed) / 96.0)
        let t = time * speedFactor

        var anyChanged = false
        var ds21SlotRGBs = [Int: SIMD3<Float>](minimumCapacity: DS21Layout.keys.count)
        let masks = ensureDS21PixelMasks()

        let musicFrame: MusicLightFrame? = s.musicSync
            ? ds21MusicEngine.step(audio, settings: MusicLightEngine.Settings(s), now: Date().timeIntervalSinceReferenceDate)
            : nil
        var screenColor = base
        var screenGain: Float = 1.0
        if screenSync, let sample = sampler?.current {
            let target = Self.rgb(hue: sample.hue, saturation: sample.saturation)
            ds21SmoothedScreen += (target - ds21SmoothedScreen) * 0.25
            ds21SmoothedScreenLevel += (sample.brightness - ds21SmoothedScreenLevel) * 0.2
            screenColor = ds21SmoothedScreen
            screenGain = followsBrightness ? min(1.0, 0.14 + ds21SmoothedScreenLevel * 1.4) : 1.0
        }

        for slot in DS21Layout.keys {
            let idx = slot.index
            let x = slot.x - 2.0
            let z = slot.y - 2.5
            let isDown = pressedSnapshot.contains(idx)
            var c = base
            var gain: Float = 1.0

            if let f = musicFrame {
                let primary: SIMD3<Float>
                let accent: SIMD3<Float>
                if s.musicColorMode == .dynamic && audio.hasCoverColor {
                    primary = Self.rgb(hue: audio.coverHue, saturation: max(0.75, audio.coverSaturation))
                    accent = Self.rgb(hue: audio.secondaryCoverHue, saturation: max(0.75, audio.secondaryCoverSaturation))
                } else if s.musicColorMode == .wallpaper {
                    let wp = WallpaperColorSampler.shared.currentPalette()
                    primary = Self.rgb(hue: wp.hue, saturation: max(0.75, wp.saturation))
                    accent = Self.rgb(hue: wp.secondaryHue, saturation: max(0.75, wp.secondarySaturation))
                } else {
                    primary = f.rgb
                    accent = f.accentRGB
                }
                let sens = Float(s.musicSensitivity)
                let depth: Float = f.isPlaying ? 0.96 : 0.0
                let ringRadius = (1 - f.flash) * 3.8
                let meterFill = min(4.0, f.energy * 4.4)
                let col = slot.w > 1.5 ? 0 : max(0, min(3, Int(slot.x)))
                let vRow = 4.5 - slot.y
                var pattern: Float = 1.0
                var accentMix: Float = 0.0
                switch s.musicMode {
                case .equalizer:
                    let bStart = min(max(0, audio.bands.count - 1), col * 4)
                    let bEnd = min(audio.bands.count, bStart + 4)
                    var peakBand: Float = 0
                    if bStart < bEnd {
                        for b in bStart..<bEnd { peakBand = max(peakBand, audio.bands[b]) }
                    }
                    let height = min(1.0, peakBand * sens) * 4.8
                    let diff = height - vRow
                    pattern = diff >= 1 ? 1.0 : (diff > 0 ? 0.22 + 0.78 * diff : 0.015)
                    accentMix = diff > 0 ? min(1, (vRow / 3.5) * 0.95) : 0
                case .pulse:
                    let d = sqrt(x * x + z * z)
                    let ring = expf(-(d - ringRadius) * (d - ringRadius) * 0.9) * f.flash
                    let core = max(0, 1 - d / 3.4) * f.energy * 0.65
                    pattern = min(1, 0.02 + ring * 1.3 + core)
                    accentMix = min(1, ring * 0.95)
                case .wave:
                    let n = audio.waveform.count
                    var wPeak: Float = 0
                    if n > 0 {
                        let s0 = min(n - 1, col * 8)
                        let s1 = min(n, s0 + 8)
                        for j in s0..<s1 where abs(audio.waveform[j]) > abs(wPeak) {
                            wPeak = audio.waveform[j]
                        }
                    }
                    let center = 2.0 + wPeak * 2.35 * min(1, f.energy * 1.5 + 0.25)
                    let dist = abs(vRow - center)
                    let spine = expf(-dist * dist * 1.35)
                    pattern = 0.02 + 0.98 * spine
                    accentMix = spine * max(0.55, f.flash * 0.95)
                case .vuMeter:
                    let cf = Float(col)
                    pattern = cf < meterFill - 1 ? 1.0 : (cf < meterFill ? 0.22 + 0.78 * (meterFill - cf) : 0.015)
                    accentMix = cf >= 3 ? 0.95 : (cf >= 2 ? 0.58 : 0)
                }
                c = primary + (accent - primary) * accentMix
                if s.musicColorMode == .fire && s.musicMode == .equalizer {
                    c = Self.rgb(hue: min(0.16, f.hue + vRow * 0.032), saturation: f.saturation)
                } else if s.musicColorMode == .dynamic && s.musicMode == .equalizer && !audio.hasCoverColor {
                    let eqHue = (f.hue + Float(col) * 0.09 + vRow * 0.045).truncatingRemainder(dividingBy: 1.0)
                    c = Self.rgb(hue: eqHue < 0 ? eqHue + 1 : eqHue, saturation: 0.95)
                }
                let envelopeGain: Float = f.isPlaying ? (0.68 + 0.32 * f.level) : f.level
                gain = envelopeGain * ((1 - depth) + depth * pattern * 1.25)
            } else if screenSync {
                c = screenColor
                gain = screenGain * (isDown ? 1.25 : 1.0)
            } else {
                let fx = Self.ds21EffectColor(
                    effect: Int(s.effect),
                    slot: slot,
                    x: x,
                    z: z,
                    time: time,
                    t: t,
                    speedFactor: speedFactor,
                    hueNorm: hueNorm,
                    satNorm: satNorm,
                    base: base,
                    isDown: isDown,
                    ripples: activeRipples,
                    fades: activeFades
                )
                c = fx.rgb
                gain = fx.gain
            }

            if s.reactiveTypingRipple && !s.musicSync && !screenSync && !activeRipples.isEmpty {
                var rippleBoost: Float = 0
                var rippleRGB = base
                for rip in activeRipples {
                    let elapsed = max(0, time - rip.time)
                    let radius = elapsed * speedFactor * 4.5
                    let d = sqrt((slot.x - rip.x) * (slot.x - rip.x) + (slot.y - rip.z) * (slot.y - rip.z))
                    let ringDist = abs(d - radius)
                    let ring = exp(-ringDist * ringDist * 1.8) * exp(-elapsed * 1.1)
                    if ring > rippleBoost {
                        rippleBoost = ring
                        rippleRGB = Self.rgb(hue: rip.hue, saturation: 0.95)
                    }
                }
                if rippleBoost > 0.02 {
                    c = c * (1 - min(1, rippleBoost)) + rippleRGB * min(1, rippleBoost * 1.25)
                    gain = max(gain, min(1.38, gain + rippleBoost * 0.95))
                }
            }

            var out = c * level * gain * (musicFrame != nil ? 1.0 : 1.30)
            if let indicator, idx == indicator.indicatorIndex {
                out = indicator.indicatorRGB * max(0.5, level)
            }
            let peak = max(out.x, max(out.y, out.z))
            if peak > 1.0 { out /= peak }
            let cr = max(out.x, 0), cg = max(out.y, 0), cb = max(out.z, 0)
            ds21SlotRGBs[idx] = SIMD3(cr, cg, cb)

            let qr = Int16((cr * 255).rounded()), qg = Int16((cg * 255).rounded()), qb = Int16((cb * 255).rounded())
            let prev = ds21LastSlotRGB[idx]
            if prev == nil || prev! != (qr, qg, qb) {
                ds21LastSlotRGB[idx] = (qr, qg, qb)
                // Match E-68 PRO white keycaps (0.72) now that DS21 uses the exact same skirt height fade.
                let sideGain: Float = 0.72
                rig.sideMaterials[idx]?.emission.contents = (qr == 0 && qg == 0 && qb == 0)
                    ? NSColor.black
                    : NSColor(srgbRed: CGFloat(cr * sideGain), green: CGFloat(cg * sideGain), blue: CGFloat(cb * sideGain), alpha: 1)
                anyChanged = true
            }
        }

        if anyChanged || ds21LastPlateRGB.0 < 0 {
            ds21LastPlateRGB = (0, 0, 0)
            flushDS21PlateGlowTexture(slotRGBs: ds21SlotRGBs, masks: masks, plateMaterial: rig.plateMaterial)
        }

        if anyChanged {
            backlightRevision &+= 1
        }
    }

    private static func ds21EffectColor(
        effect: Int,
        slot: DS21Slot,
        x: Float,
        z: Float,
        time: Float,
        t: Float,
        speedFactor: Float,
        hueNorm: Float,
        satNorm: Float,
        base: SIMD3<Float>,
        isDown: Bool,
        ripples: [ReactiveRipple],
        fades: [Int: ReactiveFade]
    ) -> (rgb: SIMD3<Float>, gain: Float) {
        let idx = slot.index
        let r = sqrt(x * x + z * z)
        let angle = atan2(z, x)
        let pressBoost: Float = isDown ? 1.28 : 1.0
        let sat = max(0.72, satNorm)

        switch effect {
        case 0: // Off
            return (.zero, 0)
        case 1: // Solid Colour
            return (base, isDown ? 1.30 : 1.0)
        case 2: // Alphas & Mods (digits vs operators/Enter/Num)
            let isMod = slot.row == 1 || slot.col == 3
            return (isMod ? rgb(hue: hueNorm + 0.14, saturation: satNorm) : base, pressBoost)
        case 3: // Gradient V
            return (rgb(hue: hueNorm + (z + 2.0) * 0.08, saturation: satNorm), pressBoost)
        case 4: // Gradient H
            return (rgb(hue: hueNorm + (x + 1.5) * 0.11, saturation: satNorm), pressBoost)
        case 5: // Breathe
            let phase = sin(t * 1.8)
            let g = 0.08 + 0.92 * pow(0.5 + 0.5 * phase, 1.6)
            return (base, isDown ? max(g, 1.25) : g)
        case 6: // Band Sat
            let dx = x - sin(t * 1.7) * 1.8
            let band = exp(-(dx * dx) * 1.6)
            return (rgb(hue: hueNorm, saturation: satNorm * (1 - band * 0.9)), pressBoost)
        case 7: // Band Val
            let dx = x - sin(t * 1.7) * 1.8
            let band = exp(-(dx * dx) * 1.6)
            return (base, max(0.10, isDown ? 1.25 : 0.10 + band * 0.95))
        case 8: // Pinwheel Sat
            let s = 0.5 + 0.5 * sin(angle * 3.0 - t * 2.4)
            return (rgb(hue: hueNorm, saturation: satNorm * s), pressBoost)
        case 9: // Pinwheel Val
            let v = 0.5 + 0.5 * sin(angle * 3.0 - t * 2.4)
            return (base, max(0.10, isDown ? 1.25 : 0.12 + v * 0.93))
        case 10: // Spiral Sat
            let s = 0.5 + 0.5 * sin(angle + r * 1.8 - t * 2.5)
            return (rgb(hue: hueNorm, saturation: satNorm * s), pressBoost)
        case 11: // Spiral Val
            let v = 0.5 + 0.5 * sin(angle + r * 1.8 - t * 2.5)
            return (base, max(0.10, isDown ? 1.25 : 0.14 + v * 0.92))
        case 12: // Cycle All
            return (rgb(hue: t * 0.25 + hueNorm, saturation: sat), pressBoost)
        case 13: // Cycle H
            return (rgb(hue: x * 0.22 - t * 0.45 + 2.0, saturation: 1.0), pressBoost)
        case 14: // Cycle V
            return (rgb(hue: z * 0.18 - t * 0.45 + 2.0, saturation: 1.0), pressBoost)
        case 15: // Chevron
            return (rgb(hue: (x * 0.24 - abs(z) * 0.14) - t * 0.45 + 2.0, saturation: 1.0), pressBoost)
        case 16: // Out / In
            return (rgb(hue: r * 0.24 - t * 0.48 + 2.0, saturation: 1.0), pressBoost)
        case 17: // Out / In Dual
            let d = min(abs(x + 0.75), abs(x - 0.75)) + abs(z) * 0.65
            return (rgb(hue: d * 0.28 - t * 0.48 + 2.0, saturation: 1.0), pressBoost)
        case 18: // Pinwheel
            return (rgb(hue: angle / (2 * .pi) - t * 0.42 + 2.0, saturation: 1.0), pressBoost)
        case 19: // Spiral
            return (rgb(hue: angle / (2 * .pi) + r * 0.18 - t * 0.45 + 2.0, saturation: 1.0), pressBoost)
        case 20: // Dual Beacon
            let b = abs(sin(angle * 2.0 - t * 2.6))
            return (rgb(hue: angle / (2 * .pi) + t * 0.22 + 2.0, saturation: 1.0), max(0.16, b * pressBoost))
        case 21: // Beacon
            let b = 0.5 + 0.5 * cos(angle - t * 2.6)
            return (rgb(hue: angle / (2 * .pi) + t * 0.22 + 2.0, saturation: 1.0), max(0.14, pow(b, 2.2) * pressBoost))
        case 22: // Pinwheels
            let localAngle = atan2(z, x < 0 ? x + 0.9 : x - 0.9)
            return (rgb(hue: localAngle / (2 * .pi) + (x < 0 ? -t : t) * 0.48 + 2.0, saturation: 1.0), pressBoost)
        case 23: // Raindrops
            let p = Float((idx * 197) % 314) / 50.0
            let tw = max(0, sin(t * 2.6 + p))
            return (rgb(hue: hueNorm + Float((idx * 29) % 16) * 0.015, saturation: satNorm), max(0.18, pow(tw, 2.2) * pressBoost))
        case 24: // Jellybean
            let p = Float((idx * 197) % 314) / 50.0
            let tw = max(0, sin(t * 2.8 + p))
            return (rgb(hue: Float((idx * 53) % 100) / 100.0 + t * 0.18, saturation: 0.95), max(0.20, pow(tw, 1.8) * pressBoost))
        case 25: // Hue Breathe
            return (rgb(hue: hueNorm + 0.09 * sin(t * 1.8), saturation: satNorm), pressBoost)
        case 26: // Hue Pendulum
            let p = sin(t * 1.9) * 1.4
            return (rgb(hue: hueNorm + (x - p) * 0.08, saturation: satNorm), pressBoost)
        case 27: // Hue Wave
            let w = sin(x * 1.1 - t * 2.6)
            return (rgb(hue: hueNorm + w * 0.09, saturation: satNorm), max(0.45, (0.78 + 0.25 * w) * pressBoost))
        case 28: // Pixel Fractal
            let band = abs(sin(abs(x) * 2.2 - t * 3.0))
            let spark = (sin(z * 3.1 + t * 2.3) > -0.25) ? Float(1.0) : Float(0.25)
            return (base, max(0.10, band * spark * pressBoost))
        case 29: // Pixel Flow
            let seq = Float(idx % 20) / 20.0
            let pulse = max(0, sin((seq - t * 0.55) * 2 * .pi))
            return (rgb(hue: seq + t * 0.35 + hueNorm, saturation: sat), max(0.16, pulse * pressBoost))
        case 30: // Pixel Rain
            let p = Float((idx * 127) % 97) / 15.0
            let drop = max(0, sin(t * 3.4 + p))
            return (rgb(hue: Float((idx * 41) % 100) / 100.0 + t * 0.12, saturation: 0.95), max(0.08, pow(drop, 4.0) * pressBoost))
        case 31: // Heatmap
            var heat: Float = 0
            if let fade = fades[idx] {
                heat = max(0, 1.0 - max(0, time - fade.time) / 2.2)
            }
            if isDown { heat = 1.0 }
            let h = (1.0 - heat) * 0.62
            return (heat > 0.02 ? rgb(hue: h, saturation: 0.96) : base, max(0.10, heat * 1.25))
        case 32: // Digital Rain
            let colOffset = Float((slot.col * 73 + 17) % 11) * 0.55
            let drop = (z + 2.5) - (t * 3.4 + colOffset).truncatingRemainder(dividingBy: 5.5)
            let trail = drop < 0 ? drop + 5.5 : drop
            let g = max(0.06, exp(-trail * 1.3))
            return (rgb(hue: 0.33, saturation: 0.95), isDown ? 1.25 : g)
        case 33, 34: // Reactive Simple / Reactive
            var fadeVal: Float = 0
            var trigHue = hueNorm
            if let fade = fades[idx] {
                fadeVal = max(0, 1.0 - max(0, time - fade.time) / 1.4)
                trigHue = fade.hue
            }
            let c = (effect == 34 && (fadeVal > 0.04 || isDown)) ? rgb(hue: trigHue, saturation: 0.95) : base
            return (c, max(0.10, isDown ? 1.28 : fadeVal))
        case 35, 36: // Reactive Wide / Multiwide
            let list = effect == 35 ? ripples.suffix(1) : ripples[...]
            var sum: Float = 0
            for rip in list {
                let elapsed = max(0, time - rip.time)
                let d = hypot(slot.x - rip.x, slot.y - rip.z)
                sum += exp(-d * d * 0.75) * exp(-elapsed * 1.4)
            }
            return (base, max(0.10, min(1.30, sum + (isDown ? 1.2 : 0))))
        case 37, 38: // Reactive Cross / Multicross
            let list = effect == 37 ? ripples.suffix(1) : ripples[...]
            var sum: Float = 0
            for rip in list {
                let elapsed = max(0, time - rip.time)
                let cross = (abs(slot.x - rip.x) < 0.65 || abs(slot.y - rip.z) < 0.65) ? Float(1.0) : Float(0.0)
                sum += cross * exp(-elapsed * 1.6)
            }
            return (base, max(0.10, min(1.30, sum + (isDown ? 1.2 : 0))))
        case 39, 40: // Reactive Nexus / Multinexus
            let list = effect == 39 ? ripples.suffix(1) : ripples[...]
            var sum: Float = 0
            for rip in list {
                let elapsed = max(0, time - rip.time)
                let front = elapsed * speedFactor * 4.2
                if abs(slot.x - rip.x) < 0.65 {
                    sum += exp(-abs(abs(slot.y - rip.z) - front) * 1.2) * exp(-elapsed * 1.2)
                }
                if abs(slot.y - rip.z) < 0.65 {
                    sum += exp(-abs(abs(slot.x - rip.x) - front) * 1.2) * exp(-elapsed * 1.2)
                }
            }
            return (base, max(0.10, min(1.30, sum + (isDown ? 1.2 : 0))))
        case 41, 42, 43, 44: // Splash / Multisplash / Solid Splash / Solid Multisplash
            let isMulti = (effect == 42 || effect == 44)
            let isRainbow = (effect == 41 || effect == 42)
            let list = isMulti ? ripples[...] : ripples.suffix(1)
            var sum: Float = 0
            var splashHue = hueNorm
            for rip in list {
                let elapsed = max(0, time - rip.time)
                let radius = elapsed * speedFactor * 4.2
                let d = hypot(slot.x - rip.x, slot.y - rip.z)
                let dr = d - radius
                let ring = exp(-(dr * dr) * 1.7) * exp(-elapsed * 1.05)
                if ring > sum && isRainbow { splashHue = rip.hue + d * 0.14 }
                sum += ring
            }
            let c = isRainbow ? rgb(hue: splashHue, saturation: 0.96) : base
            return (c, max(0.10, min(1.30, sum + (isDown ? 1.2 : 0))))
        default:
            let wave = 0.5 + 0.5 * sin(x * 0.9 + z * 0.7 - t * 2.1)
            return (rgb(hue: hueNorm + (wave - 0.5) * 0.06, saturation: satNorm), 0.24 + 0.86 * wave)
        }
    }

    private static let plateGlowColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private func ensureDS21PixelMasks() -> [Int: [PlatePixelWeight]] {
        if let existing = ds21PixelMasks { return existing }
        let gw = Self.ds21PlateGlowWidth
        let gh = Self.ds21PlateGlowHeight
        let halfW = Self.ds21PlateGlowPlaneW * 0.5
        let halfH = Self.ds21PlateGlowPlaneH * 0.5
        let centerZ = (DS21Model.wellZMin + DS21Model.wellZMax) * 0.5

        func smoothstep(_ e0: Float, _ e1: Float, _ v: Float) -> Float {
            let u = min(max((v - e0) / (e1 - e0), 0), 1)
            return u * u * (3 - 2 * u)
        }

        var masks = [Int: [PlatePixelWeight]](minimumCapacity: DS21Layout.keys.count)
        for slot in DS21Layout.keys {
            let x = -2.0 + slot.x
            let z = (-1.84 + slot.y) - centerZ
            let innerX = max(0, slot.w * 0.5 - 0.03)
            let outerX = slot.w * 0.5 + 0.06
            let innerZ = max(0, slot.h * 0.5 - 0.03)
            let outerZ = slot.h * 0.5 + 0.06
            let pxMin = max(0, Int(floor(((x - outerX + halfW) / Self.ds21PlateGlowPlaneW) * Float(gw))))
            let pxMax = min(gw - 1, Int(ceil(((x + outerX + halfW) / Self.ds21PlateGlowPlaneW) * Float(gw))))
            let pyMin = max(0, Int(floor(((z - outerZ + halfH) / Self.ds21PlateGlowPlaneH) * Float(gh))))
            let pyMax = min(gh - 1, Int(ceil(((z + outerZ + halfH) / Self.ds21PlateGlowPlaneH) * Float(gh))))

            var list = [PlatePixelWeight]()
            list.reserveCapacity((pxMax - pxMin + 1) * (pyMax - pyMin + 1))
            for py in pyMin...pyMax {
                let kz = ((Float(py) + 0.5) / Float(gh) - 0.5) * Self.ds21PlateGlowPlaneH
                let wz = 1.0 - smoothstep(innerZ, outerZ, abs(kz - z))
                if wz <= 0.005 { continue }
                let edgeZ = smoothstep(0.0, 0.12, halfH - abs(kz))
                for px in pxMin...pxMax {
                    let kx = ((Float(px) + 0.5) / Float(gw) - 0.5) * Self.ds21PlateGlowPlaneW
                    let wx = 1.0 - smoothstep(innerX, outerX, abs(kx - x))
                    if wx <= 0.005 { continue }
                    let edgeX = smoothstep(0.0, 0.12, halfW - abs(kx))
                    let w = wx * wz * edgeX * edgeZ
                    if w > 0.01 {
                        list.append(PlatePixelWeight(offset: py * gw + px, weight: w))
                    }
                }
            }
            masks[slot.index] = list
        }
        ds21PixelMasks = masks
        return masks
    }

    private func flushDS21PlateGlowTexture(slotRGBs: [Int: SIMD3<Float>], masks: [Int: [PlatePixelWeight]], plateMaterial: SCNMaterial) {
        let allBlack = !ds21LastSlotRGB.values.contains { $0.0 > 0 || $0.1 > 0 || $0.2 > 0 }
        if allBlack {
            if !ds21PlateGlowAllBlack {
                ds21PlateGlowAllBlack = true
                plateMaterial.emission.contents = NSColor.black
            }
            return
        }
        ds21PlateGlowAllBlack = false
        for p in ds21PlateGlowAccum.indices {
            ds21PlateGlowAccum[p] = .zero
            ds21PlateGlowWeight[p] = 0
        }
        for (idx, rgb) in slotRGBs {
            guard let mask = masks[idx] else { continue }
            for pw in mask {
                ds21PlateGlowWeight[pw.offset] += pw.weight
                if rgb.x > 0.0005 || rgb.y > 0.0005 || rgb.z > 0.0005 {
                    ds21PlateGlowAccum[pw.offset] += rgb * pw.weight
                }
            }
        }
        for p in ds21PlateGlowAccum.indices {
            let wSum = ds21PlateGlowWeight[p]
            let c = wSum > 1.0 ? (ds21PlateGlowAccum[p] / wSum) : ds21PlateGlowAccum[p]
            let b = p * 4
            ds21PlateGlowBytes[b]     = UInt8(min(max(c.x, 0), 1) * 255 + 0.5)
            ds21PlateGlowBytes[b + 1] = UInt8(min(max(c.y, 0), 1) * 255 + 0.5)
            ds21PlateGlowBytes[b + 2] = UInt8(min(max(c.z, 0), 1) * 255 + 0.5)
            ds21PlateGlowBytes[b + 3] = 255
        }
        if usesHardwareRayTracer {
            // Metal path tracer samples ds21PlateGlowBytes directly; keep scalar emission black to prevent double glow.
            plateMaterial.emission.contents = NSColor.black
            return
        }
        let data = Data(ds21PlateGlowBytes)
        if let provider = CGDataProvider(data: data as CFData),
           let img = CGImage(
               width: Self.ds21PlateGlowWidth,
               height: Self.ds21PlateGlowHeight,
               bitsPerComponent: 8,
               bitsPerPixel: 32,
               bytesPerRow: Self.ds21PlateGlowWidth * 4,
               space: Self.plateGlowColorSpace,
               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
               provider: provider,
               decode: nil,
               shouldInterpolate: true,
               intent: .defaultIntent
           ) {
            plateMaterial.emission.contents = img
        }
    }

    private func updateSlotColor(at i: Int, rgb out: SIMD3<Float>, into clampedOut: inout SIMD3<Float>) -> Bool {
        let cr = min(max(out.x, 0), 1), cg = min(max(out.y, 0), 1), cb = min(max(out.z, 0), 1)
        clampedOut = SIMD3<Float>(cr, cg, cb)
        let qr = Int16((cr * 255).rounded()), qg = Int16((cg * 255).rounded()), qb = Int16((cb * 255).rounded())
        let slot = glowSlots[i]
        guard qr != slot.lastR || qg != slot.lastG || qb != slot.lastB else { return false }
        glowSlots[i].lastR = qr
        glowSlots[i].lastG = qg
        glowSlots[i].lastB = qb

        if qr == 0 && qg == 0 && qb == 0 {
            if !slot.lastSideZero {
                glowSlots[i].lastSideZero = true
                slot.sideMaterial.emission.contents = NSColor.black
            }
        } else {
            glowSlots[i].lastSideZero = false
            // Inverse-height shader fades skirt scatter smoothly above the bottom lip, so strong base scatter never washes out caps.
            let sideGain: Float = slot.isDark ? 0.20 : 0.72
            slot.sideMaterial.emission.contents = NSColor(
                srgbRed: CGFloat(cr * sideGain),
                green: CGFloat(cg * sideGain),
                blue: CGFloat(cb * sideGain),
                alpha: 1
            )
        }
        return true
    }

    private func flushPlateGlowTexture(slotRGBs: [SIMD3<Float>]) {
        let allBlack = !glowSlots.contains { $0.lastR > 0 || $0.lastG > 0 || $0.lastB > 0 }
        if allBlack {
            if !plateGlowAllBlack {
                plateGlowAllBlack = true
                if !usesHardwareRayTracer {
                    plateGlowMaterial.emission.contents = NSColor.black
                }
            }
            return
        }

        plateGlowAllBlack = false
        for p in plateGlowAccum.indices {
            plateGlowAccum[p] = .zero
        }
        for i in glowSlots.indices {
            let rgb = slotRGBs[i]
            if rgb.x <= 0.0005 && rgb.y <= 0.0005 && rgb.z <= 0.0005 { continue }
            for pw in glowSlots[i].pixelMask {
                plateGlowAccum[pw.offset] += rgb * pw.weight
            }
        }
        for p in plateGlowAccum.indices {
            let c = plateGlowAccum[p]
            let b = p * 4
            plateGlowBytes[b]     = UInt8(min(max(c.x, 0), 1) * 255 + 0.5)
            plateGlowBytes[b + 1] = UInt8(min(max(c.y, 0), 1) * 255 + 0.5)
            plateGlowBytes[b + 2] = UInt8(min(max(c.z, 0), 1) * 255 + 0.5)
            plateGlowBytes[b + 3] = 255
        }
        // The Metal path tracer reads plateGlowBytes directly, avoiding per-frame CGImage allocations.
        guard !usesHardwareRayTracer else { return }
        let data = Data(plateGlowBytes)
        if let provider = CGDataProvider(data: data as CFData),
           let img = CGImage(
               width: Self.plateGlowWidth,
               height: Self.plateGlowHeight,
               bitsPerComponent: 8,
               bitsPerPixel: 32,
               bytesPerRow: Self.plateGlowWidth * 4,
               space: Self.plateGlowColorSpace,
               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
               provider: provider,
               decode: nil,
               shouldInterpolate: true,
               intent: .defaultIntent
           ) {
            plateGlowMaterial.emission.contents = img
        }
    }

    private static func rgb(hue: Float, saturation: Float) -> SIMD3<Float> {
        let h = (hue - hue.rounded(.down)) * 6
        let f = h - h.rounded(.down)
        let p = 1 - saturation, q = 1 - saturation * f, t = 1 - saturation * (1 - f)
        switch Int(h) % 6 {
        case 0: return SIMD3(1, t, p)
        case 1: return SIMD3(q, 1, p)
        case 2: return SIMD3(p, 1, t)
        case 3: return SIMD3(p, q, 1)
        case 4: return SIMD3(t, p, 1)
        default: return SIMD3(1, p, q)
        }
    }
}
