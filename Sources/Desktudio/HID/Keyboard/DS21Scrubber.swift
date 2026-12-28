import AppKit
import Carbon.HIToolbox
import Foundation
import OSLog

/// Velocity-aware timeline scrubber for DS21 rotary encoders.
/// Uses precompiled AppleScript handlers for native/browser apps with
/// MediaRemote and arrow-key fallbacks.
final class DS21Scrubber: @unchecked Sendable {
    static let shared = DS21Scrubber()
    private static let log = Logger(subsystem: "local.desktudio", category: "ds21.scrub")
    static let spotifyBundleID = "com.spotify.client"
    static let quickTimeBundleID = "com.apple.QuickTimePlayerX"
    static let diaBundleID = "company.thebrowser.dia"

    /// Chromium-family browsers implementing `execute active tab of front window javascript`.
    static let chromiumBundleIDs: Set<String> = [
        diaBundleID,                        // Dia
        "company.thebrowser.Browser",       // Arc
        "com.google.Chrome",                // Google Chrome
        "com.google.Chrome.canary",         // Chrome Canary
        "com.google.Chrome.beta",           // Chrome Beta
        "org.chromium.Chromium",            // Chromium
        "com.brave.Browser",                // Brave
        "com.brave.Browser.nightly",        // Brave Nightly
        "com.microsoft.edgemac",            // Microsoft Edge
        "com.vivaldi.Vivaldi",              // Vivaldi
        "com.operasoftware.Opera",          // Opera
        "com.operasoftware.OperaGX",        // Opera GX
        "ai.perplexity.comet",              // Comet
    ]

    /// WebKit-family browsers implementing `do JavaScript ... in current tab of front window`.
    static let webkitBundleIDs: Set<String> = [
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview",
        "com.kagi.kagimacOS",               // Orion
    ]

    private let queue = DispatchQueue(label: "e68.ds21.scrub", qos: .userInteractive)
    private let lock = NSLock()

    // Velocity smoothing (EMA of inter-detent time).
    private var lastTurnTime: CFAbsoluteTime = 0
    private var smoothDt: Double = 0.25
    private var lastDirection: Bool?

    // Virtual playhead state for native players (Spotify & QuickTime).
    private var virtualBundleID: String?
    private var virtualPos: Double?
    private var virtualDuration: Double?
    private var virtualDirty = false
    private var lastVirtualActivity: CFAbsoluteTime = 0

    // Pending relative delta and target scope for browser JS / fallback players.
    private var pendingDeltaByBundle: [String: Double] = [:]
    private var lastScopeByBundle: [String: String?] = [:]

    private var isFlushing = false
    private var lastArrowSeekAt: CFAbsoluteTime = 0
    private var lastArrowForward: Bool?

    private var compiledScripts: [String: NSAppleScript] = [:]
    private var failCooldownUntil: [String: CFAbsoluteTime] = [:]

    private init() {
        DS21NowPlaying.shared.onMiss = { [weak self] delta, scope in
            self?.handleNowPlayingMiss(delta: delta, scope: scope)
        }
    }

    /// Fallback when MediaRemote returns `nil` (e.g. paused Spotify) or mismatches the focused app.
    /// Never calls back into `DS21NowPlaying` so there is zero recursion risk.
    func handleNowPlayingMiss(delta: Double, scope: String) {
        let now = CFAbsoluteTimeGetCurrent()
        let spotifyRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.spotifyBundleID).isEmpty
        if scope.caseInsensitiveCompare(Self.spotifyBundleID) == .orderedSame {
            queueDirectNativeOrKeyFallback(bundleID: Self.spotifyBundleID, delta: delta, now: now)
            return
        }
        if !scope.isEmpty {
            if Self.chromiumBundleIDs.contains(scope) || Self.webkitBundleIDs.contains(scope) {
                emitArrowSeek(delta: delta, bundleID: scope)
            } else if spotifyRunning && scope.caseInsensitiveCompare("com.apple.Music") != .orderedSame {
                return
            } else if scope.caseInsensitiveCompare("com.apple.QuickTimePlayerX") == .orderedSame {
                queueDirectNativeOrKeyFallback(bundleID: Self.quickTimeBundleID, delta: delta, now: now)
            }
            return
        }
        // Global Numpad mode: fall back to running Spotify (even while paused) or arrow seek in a browser.
        if spotifyRunning {
            queueDirectNativeOrKeyFallback(bundleID: Self.spotifyBundleID, delta: delta, now: now)
            return
        }
        if let frontID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
           Self.chromiumBundleIDs.contains(frontID) || Self.webkitBundleIDs.contains(frontID) {
            emitArrowSeek(delta: delta, bundleID: frontID)
        }
    }

    private func queueDirectNativeOrKeyFallback(bundleID: String, delta: Double, now: CFAbsoluteTime) {
        lock.lock()
        let cooling = (failCooldownUntil[bundleID] ?? 0) > now
        lock.unlock()
        if cooling {
            emitArrowSeek(delta: delta, bundleID: bundleID)
            return
        }
        lock.lock()
        lastScopeByBundle[bundleID] = nil
        if virtualBundleID == bundleID,
           let cur = virtualPos,
           (now - lastVirtualActivity) < 0.9 {
            var next = cur + delta
            if let dur = virtualDuration, dur > 0 {
                next = min(dur, max(0, next))
            } else {
                next = max(0, next)
            }
            virtualPos = next
            virtualDirty = true
            lastVirtualActivity = now
        } else {
            if virtualBundleID != bundleID {
                virtualBundleID = bundleID
                virtualPos = nil
                virtualDuration = nil
            }
            pendingDeltaByBundle[bundleID, default: 0] += delta
            lastVirtualActivity = now
        }
        let shouldStart = !isFlushing
        if shouldStart { isFlushing = true }
        lock.unlock()
        if shouldStart {
            queue.async { [weak self] in
                self?.flushLoop()
            }
        }
    }

    private func emitArrowSeek(delta: Double, bundleID: String) {
        let forward = delta >= 0
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        // Pace keyboard fallback seeks (~8.3 Hz) so rapid spins don't flood video decoders.
        // Always let a direction reversal through immediately for crisp feel.
        let reversed = lastArrowForward != nil && lastArrowForward != forward
        if !reversed && (now - lastArrowSeekAt) < 0.120 {
            lock.unlock()
            return
        }
        lastArrowSeekAt = now
        lastArrowForward = forward
        lock.unlock()
        Task { @MainActor in
            // Only send keyboard shortcut fallbacks when the target app actually has focus.
            let frontID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            guard let frontID, frontID.caseInsensitiveCompare(bundleID) == .orderedSame else { return }
            if bundleID.caseInsensitiveCompare(Self.spotifyBundleID) == .orderedSame {
                ActionPerformer.keyIsolated(forward ? kVK_RightArrow : kVK_LeftArrow, [.maskCommand, .maskShift])
            } else {
                ActionPerformer.keyIsolated(forward ? kVK_RightArrow : kVK_LeftArrow)
            }
        }
    }

    /// When `scopedBundleID` is nil (universal mode), scrubs the active Now Playing media globally.
    /// When non-nil (Productivity mode), only scrubs media belonging to that app.
    func scrub(forward: Bool, scopedBundleID: String? = nil) {
        let now = CFAbsoluteTimeGetCurrent()
        let bundleID = scopedBundleID ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        lock.lock()
        let dt = lastTurnTime > 0 ? max(0.014, now - lastTurnTime) : 0.45
        lastTurnTime = now
        if lastDirection != nil && lastDirection != forward {
            // Reset acceleration immediately when reversing direction for crisp control.
            smoothDt = 0.28
        } else {
            smoothDt = dt > 0.45 ? 0.35 : (smoothDt * 0.62 + dt * 0.38)
        }
        lastDirection = forward

        let isNative = bundleID == Self.spotifyBundleID || bundleID == Self.quickTimeBundleID
        // Smoothstep flywheel curve: exact 1.0s on slow clicks, gliding gently up to 4.5s on rapid spins.
        let speed = min(1.0, max(0.0, (0.28 - smoothDt) / 0.24))
        let curved = speed * speed * (3.0 - 2.0 * speed)
        let step = 1.0 + curved * 3.5
        let signed = forward ? step : -step
        let cooling = bundleID.map { (failCooldownUntil[$0] ?? 0) > now } ?? true
        lock.unlock()

        // Route Spotify directly through the persistent MediaRemote scrubber (1.5 ms, zero AppleEvent stalls).
        if bundleID == Self.spotifyBundleID {
            emitFallbackSeek(delta: signed, scopedBundleID: scopedBundleID)
            return
        }

        guard let bundleID, !cooling, Self.supportsAppleScript(bundleID) else {
            emitFallbackSeek(delta: signed, scopedBundleID: scopedBundleID)
            return
        }

        lock.lock()
        lastScopeByBundle[bundleID] = scopedBundleID
        if isNative {
            // If we already anchored a virtual playhead recently for this app, advance it in RAM instantly.
            if virtualBundleID == bundleID,
               let cur = virtualPos,
               (now - lastVirtualActivity) < 0.9 {
                var next = cur + signed
                if let dur = virtualDuration, dur > 0 {
                    next = min(dur, max(0, next))
                } else {
                    next = max(0, next)
                }
                virtualPos = next
                virtualDirty = true
                lastVirtualActivity = now
            } else {
                // Anchor on the flush worker using the player's current position, then apply accumulated delta.
                if virtualBundleID != bundleID {
                    virtualBundleID = bundleID
                    virtualPos = nil
                    virtualDuration = nil
                }
                pendingDeltaByBundle[bundleID, default: 0] += signed
                lastVirtualActivity = now
            }
        } else {
            pendingDeltaByBundle[bundleID, default: 0] += signed
        }
        let shouldStart = !isFlushing
        if shouldStart { isFlushing = true }
        lock.unlock()

        if shouldStart {
            queue.async { [weak self] in
                self?.flushLoop()
            }
        }
    }

    private func emitFallbackSeek(delta: Double, scopedBundleID: String?) {
        // Forward the exact velocity-scaled delta straight to MediaRemote Now Playing.
        // nil = universal (Numpad mode), non-nil = only the currently opened app (Productivity mode).
        DS21NowPlaying.shared.turn(delta: delta, targetBundleID: scopedBundleID)
    }

    private func flushLoop() {
        while true {
            lock.lock()

            // 1. Prefer draining a dirty virtual playhead for native players (Spotify / QuickTime).
            if let vBundle = virtualBundleID,
               virtualDirty,
               let target = virtualPos {
                virtualDirty = false
                let delta = pendingDeltaByBundle.removeValue(forKey: vBundle) ?? 0
                let fallbackForward = lastDirection ?? true
                lock.unlock()

                let ok = setNativePosition(bundleID: vBundle, seconds: target)
                if !ok {
                    let fallback = delta != 0 ? delta : (fallbackForward ? 1.0 : -1.0)
                    emitArrowSeek(delta: fallback, bundleID: vBundle)
                }
                // Steady ~13 Hz cadence keeps native players responsive without choking decoders.
                Thread.sleep(forTimeInterval: 0.075)
                continue
            }

            // 2. Otherwise handle any pending relative delta (first native anchor or browser JS).
            guard let (bundleID, delta) = pendingDeltaByBundle.first else {
                isFlushing = false
                lock.unlock()
                return
            }
            pendingDeltaByBundle.removeValue(forKey: bundleID)
            let scope = lastScopeByBundle[bundleID] ?? nil
            let isNative = bundleID == Self.spotifyBundleID || bundleID == Self.quickTimeBundleID
            lock.unlock()

            guard abs(delta) > 0.001 else { continue }

            if isNative {
                // Anchor virtual playhead once, apply accumulated delta, then set position.
                guard let (cur, dur) = readNativeState(bundleID: bundleID) else {
                    emitArrowSeek(delta: delta, bundleID: bundleID)
                    continue
                }
                var target = cur + delta
                if let dur, dur > 0 {
                    target = min(dur, max(0, target))
                } else {
                    target = max(0, target)
                }
                lock.lock()
                if virtualBundleID == bundleID {
                    // Fold in any detents that arrived while readNativeState was running.
                    let extra = pendingDeltaByBundle.removeValue(forKey: bundleID) ?? 0
                    if extra != 0 {
                        target += extra
                        if let dur, dur > 0 {
                            target = min(dur, max(0, target))
                        } else {
                            target = max(0, target)
                        }
                    }
                    virtualPos = target
                    virtualDuration = dur
                    virtualDirty = false
                    lastVirtualActivity = CFAbsoluteTimeGetCurrent()
                }
                lock.unlock()

                if !setNativePosition(bundleID: bundleID, seconds: target) {
                    emitArrowSeek(delta: delta, bundleID: bundleID)
                }
                Thread.sleep(forTimeInterval: 0.075)
            } else {
                let ok = runBrowserScrub(bundleID: bundleID, delta: delta)
                if !ok {
                    emitFallbackSeek(delta: delta, scopedBundleID: scope)
                    continue
                }
                Thread.sleep(forTimeInterval: 0.055)
            }
        }
    }

    private func compiledScript(for bundleID: String) -> NSAppleScript? {
        lock.lock()
        if let existing = compiledScripts[bundleID] {
            lock.unlock()
            return existing
        }
        lock.unlock()

        guard let source = Self.handlerSource(forBundleID: bundleID),
              let script = NSAppleScript(source: source) else { return nil }
        var err: NSDictionary?
        guard script.compileAndReturnError(&err) else {
            Self.log.notice("Scrub compile failed for \(bundleID): \(String(describing: err))")
            return nil
        }
        lock.lock()
        compiledScripts[bundleID] = script
        lock.unlock()
        return script
    }

    private func readNativeState(bundleID: String) -> (position: Double, duration: Double?)? {
        guard let script = compiledScript(for: bundleID) else { return nil }
        var err: NSDictionary?
        let desc = script.executeAppleEvent(Self.subroutineEvent("readState", args: []), error: &err)
        if let err {
            recordFailure(bundleID: bundleID, error: err)
            return nil
        }
        guard let text = desc.stringValue, text != "none" else { return nil }
        let parts = text.split(separator: "|")
        guard let first = parts.first, let pos = Double(first) else { return nil }
        let dur = parts.count > 1 ? Double(parts[1]) : nil
        return (pos, dur)
    }

    private func setNativePosition(bundleID: String, seconds: Double) -> Bool {
        guard let script = compiledScript(for: bundleID) else { return false }
        var err: NSDictionary?
        let desc = script.executeAppleEvent(
            Self.subroutineEvent("setPos", args: [NSAppleEventDescriptor(double: seconds)]),
            error: &err
        )
        if let err {
            recordFailure(bundleID: bundleID, error: err)
            return false
        }
        return desc.stringValue != "none"
    }

    private func runBrowserScrub(bundleID: String, delta: Double) -> Bool {
        guard let script = compiledScript(for: bundleID) else { return false }
        var err: NSDictionary?
        let desc = script.executeAppleEvent(
            Self.subroutineEvent("scrubBy", args: [NSAppleEventDescriptor(double: delta)]),
            error: &err
        )
        if let err {
            recordFailure(bundleID: bundleID, error: err)
            return false
        }
        return desc.stringValue != "none"
    }

    private func recordFailure(bundleID: String, error: NSDictionary) {
        let code = (error[NSAppleScript.errorNumber] as? Int) ?? 0
        let msg = (error[NSAppleScript.errorMessage] as? String) ?? String(describing: error)
        // If a browser forbids JS AppleEvents (e.g. Dia without launch flag, `-10006`) or Automation
        // was denied (`-1743`), skip AppleScript for the rest of the session so Now Playing scrubbing stays instant.
        let cooldown: Double = (code == -10006 || code == -1743) ? 86400.0 : 10.0
        Self.log.notice("Scrub failed for \(bundleID) (\(code)): \(msg)")
        lock.lock()
        failCooldownUntil[bundleID] = CFAbsoluteTimeGetCurrent() + cooldown
        if virtualBundleID == bundleID {
            virtualPos = nil
            virtualDuration = nil
            virtualDirty = false
        }
        lock.unlock()
    }

    private static func subroutineEvent(_ name: String, args: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor.appleEvent(
            withEventClass: AEEventClass(kASAppleScriptSuite),
            eventID: AEEventID(kASSubroutineEvent),
            targetDescriptor: NSAppleEventDescriptor.currentProcess(),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setParam(NSAppleEventDescriptor(string: name.lowercased()), forKeyword: AEKeyword(keyASSubroutineName))
        let list = NSAppleEventDescriptor.list()
        for (i, arg) in args.enumerated() {
            list.insert(arg, at: i + 1)
        }
        event.setParam(list, forKeyword: AEKeyword(keyDirectObject))
        return event
    }

    static func supportsAppleScript(_ bundleID: String) -> Bool {
        bundleID == spotifyBundleID
            || bundleID == quickTimeBundleID
            || webkitBundleIDs.contains(bundleID)
            || chromiumBundleIDs.contains(bundleID)
    }

    /// Pre-compilable AppleScript handler source for fast zero-reparse scrubbing.
    static func handlerSource(forBundleID bundleID: String) -> String? {
        if bundleID == spotifyBundleID {
            return """
            on readState()
                tell application id "\(bundleID)"
                    if player state is not stopped then
                        set p to player position
                        set d to (duration of current track) / 1000.0
                        return (p as text) & "|" & (d as text)
                    end if
                    return "none"
                end tell
            end readState
            on setPos(targetSec)
                tell application id "\(bundleID)"
                    if player state is not stopped then
                        set player position to targetSec
                        return "ok"
                    end if
                    return "none"
                end tell
            end setPos
            """
        }
        if bundleID == quickTimeBundleID {
            return """
            on readState()
                tell application id "\(bundleID)"
                    if (count of documents) > 0 then
                        set p to current time of document 1
                        set d to duration of document 1
                        return (p as text) & "|" & (d as text)
                    end if
                    return "none"
                end tell
            end readState
            on setPos(targetSec)
                tell application id "\(bundleID)"
                    if (count of documents) > 0 then
                        set current time of document 1 to targetSec
                        return "ok"
                    end if
                    return "none"
                end tell
            end setPos
            """
        }
        let jsPrefix = "(function(){var list=[];function walk(r){r.querySelectorAll('video').forEach(function(v){if(v.readyState>0&&!isNaN(v.duration))list.push(v);});r.querySelectorAll('*').forEach(function(el){if(el.shadowRoot)walk(el.shadowRoot);});}walk(document);if(!list.length)return 'none';var v=list.find(function(x){return !x.paused;})||list[0];v.currentTime=Math.max(0,Math.min(v.duration,v.currentTime+("
        let jsSuffix = ")));return 'ok';})()"
        if webkitBundleIDs.contains(bundleID) {
            return """
            on scrubBy(d)
                set js to "\(jsPrefix)" & (d as text) & "\(jsSuffix)"
                tell application id "\(bundleID)"
                    do JavaScript js in current tab of front window
                end tell
            end scrubBy
            """
        }
        if chromiumBundleIDs.contains(bundleID) {
            return """
            on scrubBy(d)
                set js to "\(jsPrefix)" & (d as text) & "\(jsSuffix)"
                tell application id "\(bundleID)"
                    execute (active tab of front window) javascript js
                end tell
            end scrubBy
            """
        }
        return nil
    }

    /// One-shot script helper kept for self-tests and inspection.
    static func script(forBundleID bundleID: String, delta: String) -> String? {
        if bundleID == spotifyBundleID {
            return """
            tell application id "\(bundleID)"
                if player state is not stopped then
                    set d to (duration of current track) / 1000.0
                    set t to (player position) + (\(delta))
                    if t < 0 then set t to 0
                    if t > d then set t to d
                    set player position to t
                    return "ok"
                end if
                return "none"
            end tell
            """
        }
        if bundleID == quickTimeBundleID {
            return """
            tell application id "\(bundleID)"
                if (count of documents) > 0 then
                    set t to (current time of document 1) + (\(delta))
                    if t < 0 then set t to 0
                    set current time of document 1 to t
                end if
            end tell
            """
        }
        let js = "(function(){var list=[];function walk(r){r.querySelectorAll('video').forEach(function(v){if(v.readyState>0&&!isNaN(v.duration))list.push(v);});r.querySelectorAll('*').forEach(function(el){if(el.shadowRoot)walk(el.shadowRoot);});}walk(document);if(!list.length)return 'none';var v=list.find(function(x){return !x.paused;})||list[0];v.currentTime=Math.max(0,Math.min(v.duration,v.currentTime+(\(delta))));return 'ok';})()"
        if webkitBundleIDs.contains(bundleID) {
            return """
            tell application id "\(bundleID)"
                do JavaScript "\(js)" in current tab of front window
            end tell
            """
        }
        if chromiumBundleIDs.contains(bundleID) {
            return """
            tell application id "\(bundleID)"
                execute (active tab of front window) javascript "\(js)"
            end tell
            """
        }
        return nil
    }
}
