import AppKit
import Foundation

/// Screen Glow: the backlight takes the colour of what is on screen, edges first.
extension KeyboardStore {
    func setupScreenSamplerCallbacks() {
        screenSampler.onUnexpectedStop = { [weak self] in
            Task { @MainActor [weak self] in
                if let self, self.screenSync {
                    self.disableScreenSyncWithoutRestoring()
                    self.restoreStandardLighting()
                    self.notify("Screen Glow stopped")
                }
                if DS21Store.shared.screenSync {
                    DS21Store.shared.handleScreenSamplerUnexpectedStop()
                }
            }
        }
    }

    var screenSyncFollowsBrightness: Bool {
        get { defaults.object(forKey: "screenSync.followBrightness") as? Bool ?? true }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: "screenSync.followBrightness")
        }
    }

    func disableScreenSyncWithoutRestoring() {
        screenSyncStartGeneration &+= 1
        screenSync = false
        screenSyncTask?.cancel()
        screenSyncTask = nil
        if !DS21Store.shared.screenSync {
            screenSampler.stop()
        }
    }

    func setScreenSync(_ active: Bool) {
        guard active != screenSync else { return }
        guard active else {
            disableScreenSyncWithoutRestoring()
            restoreStandardLighting()
            notify("Screen Glow off")
            return
        }
        guard ScreenColorSampler.hasPermission else {
            PermissionManager.shared.request(.screenRecording)
            notify("Allow Desktudio under Screen Recording, then turn Screen Glow on again.", isError: true)
            return
        }
        reactiveHardwareTask?.cancel()
        reactiveHardwareTask = nil
        reactiveHardwareGeneration &+= 1
        isPulsingReactiveHardware = false
        restoreLightingTask?.cancel()
        restoreLightingTask = nil
        restoreLightingGeneration &+= 1
        isRestoringLighting = false
        if lighting.musicSync {
            cancelMusicSyncAndAudioWithoutRestoring()
            lighting.musicSync = false
        }
        startScreenSamplerAndLoop()
    }

    func restartScreenSyncOnReconnect() {
        startScreenSamplerAndLoop()
    }

    private func startScreenSamplerAndLoop() {
        screenSyncStartGeneration &+= 1
        let gen = screenSyncStartGeneration
        screenSync = true
        Task {
            do {
                try await screenSampler.start()
                guard gen == self.screenSyncStartGeneration, self.screenSync else {
                    if !DS21Store.shared.screenSync { screenSampler.stop() }
                    return
                }
                guard self.isReady else {
                    if !DS21Store.shared.screenSync { screenSampler.stop() }
                    return
                }
                var next = lighting
                if next.effect == 0 {
                    next.effect = next.lastEffect == 0 ? 6 : next.lastEffect
                }
                if next.brightness == 0 {
                    next.brightness = 6
                }
                if next != lighting { lighting = next }
                startScreenSyncLoop()
                notify("Screen Glow on")
            } catch {
                guard gen == self.screenSyncStartGeneration else { return }
                screenSync = false
                notify("Screen Glow could not start. \(error.localizedDescription)", isError: true)
            }
        }
    }

    func startScreenSyncLoop() {
        screenSyncTask?.cancel()
        screenSyncTask = nil
        guard isReady, screenSync else { return }
        let via = self.via
        let customLighting = via.usesCustomLighting
        let brightThreshold = customLighting ? 1 : 3
        let sampler = self.screenSampler
        screenSyncTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled && (self.lightingPump != nil || self.isRestoringLighting) {
                try? await Task.sleep(for: .milliseconds(40))
            }
            guard !Task.isCancelled, self.isReady, self.screenSync else { return }
            var effectApplied = (try? await self.hid.run { try via.setLighting(.effect, [6]) }) != nil

            var hue = sampler.current.hue
            var sat = sampler.current.saturation
            var level = sampler.current.brightness
            var lastHue = -1, lastSat = -1, lastRaw = -1
            var lastKeepAlive = Date.distantPast

            while !Task.isCancelled {
                guard self.screenSync else { break }
                guard self.isReady, self.lightingPump == nil, !self.isRestoringLighting else {
                    try? await Task.sleep(for: .milliseconds(120))
                    continue
                }
                if !effectApplied {
                    effectApplied = (try? await self.hid.run {
                        try via.setLighting(.effect, [6], timeout: 0.08, attempts: 1)
                    }) != nil
                    if !effectApplied {
                        try? await Task.sleep(for: .milliseconds(40))
                        continue
                    }
                }
                let s = sampler.current
                // Ease toward the target so scene cuts glide instead of strobing; hue goes the short way round.
                var dh = s.hue - hue
                if dh > 0.5 { dh -= 1 } else if dh < -0.5 { dh += 1 }
                hue = (hue + dh * 0.22).truncatingRemainder(dividingBy: 1)
                if hue < 0 { hue += 1 }
                sat += (s.saturation - sat) * 0.22
                level += (s.brightness - level) * 0.18

                let maxRaw = Float(LightingState.rawBrightness(level: max(1, self.lighting.brightness), usesCustomLighting: customLighting))
                let scale: Float = self.screenSyncFollowsBrightness ? min(1, 0.12 + level * 1.4) : 1
                let raw = Int((maxRaw * scale).rounded())
                let hueByte = Int((hue * 255).rounded()) & 0xFF
                let satByte = min(255, max(0, Int((sat * 255).rounded())))

                let now = Date()
                let keepAlive = now.timeIntervalSince(lastKeepAlive) > 1.5
                let hueDelta = lastHue < 0 ? 255 : min(abs(hueByte - lastHue), 256 - abs(hueByte - lastHue))
                let sendColor = keepAlive || hueDelta >= 2 || abs(satByte - lastSat) >= 3
                let sendBright = keepAlive || abs(raw - lastRaw) >= brightThreshold

                if sendColor || sendBright {
                    let h = UInt8(hueByte), sa = UInt8(satByte), b = UInt8(max(0, min(255, raw)))
                    let ok = (try? await self.hid.run { () throws -> Void in
                        if sendColor { try via.setLighting(.color, [h, sa], timeout: 0.05, attempts: 1) }
                        if sendBright { try via.setLighting(.brightness, [b], timeout: 0.05, attempts: 1) }
                    }) != nil
                    if ok {
                        if sendColor {
                            lastHue = hueByte
                            lastSat = satByte
                        }
                        if sendBright { lastRaw = raw }
                        if keepAlive { lastKeepAlive = now }
                    }
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
            if !Task.isCancelled {
                self.screenSyncTask = nil
            }
        }
    }

    /// Puts the board back on the user's own effect, brightness, speed and colour,
    /// and commits to EEPROM so the restored lighting persists across power cycles.
    func restoreStandardLighting(synchronous: Bool = false, saveToEEPROM: Bool = true) {
        guard isReady else { return }
        let via = self.via
        let customLighting = via.usesCustomLighting
        let state = self.lighting
        let shouldSave = saveToEEPROM || lightingNeedsSave
        restoreLightingTask?.cancel()
        restoreLightingTask = nil
        restoreLightingGeneration &+= 1
        let gen = restoreLightingGeneration
        if synchronous {
            let succeeded = hid.runSynchronously({
                try via.setLighting(.effect, [UInt8(state.effect)])
                try via.setLighting(.brightness, [LightingState.rawBrightness(level: state.brightness, usesCustomLighting: customLighting)])
                try via.setLighting(.speed, [LightingState.rawSpeed(level: state.speed, usesCustomLighting: customLighting)])
                try via.setLighting(.color, [state.hue, state.saturation])
                if shouldSave {
                    try via.saveLighting()
                }
            }, timeout: 1.2)
            if succeeded && shouldSave && lightingPending.isEmpty {
                lightingNeedsSave = false
            }
            return
        }
        isRestoringLighting = true
        restoreLightingTask = Task { [weak self] in
            defer {
                if let self, self.restoreLightingGeneration == gen {
                    self.isRestoringLighting = false
                    self.restoreLightingTask = nil
                }
            }
            guard let self,
                  !Task.isCancelled,
                  self.restoreLightingGeneration == gen,
                  self.isReady,
                  !self.lighting.musicSync,
                  !self.screenSync,
                  self.lightingPump == nil else { return }
            do {
                try await self.hid.run {
                    try via.setLighting(.effect, [UInt8(state.effect)])
                    try via.setLighting(.brightness, [LightingState.rawBrightness(level: state.brightness, usesCustomLighting: customLighting)])
                    try via.setLighting(.speed, [LightingState.rawSpeed(level: state.speed, usesCustomLighting: customLighting)])
                    try via.setLighting(.color, [state.hue, state.saturation])
                    if shouldSave {
                        try via.saveLighting()
                    }
                }
                guard self.restoreLightingGeneration == gen else { return }
                if shouldSave && self.lightingPending.isEmpty && !self.lighting.musicSync && !self.screenSync {
                    self.lightingNeedsSave = false
                }
            } catch {
                guard self.restoreLightingGeneration == gen else { return }
                if shouldSave {
                    self.lightingNeedsSave = true
                }
            }
        }
    }
}
