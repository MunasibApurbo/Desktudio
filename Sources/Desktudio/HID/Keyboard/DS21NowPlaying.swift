import Foundation

/// Persistent MediaRemote scrubbing worker. Seeks immediately when idle,
/// coalesces rapid turns at a player-tuned cadence (80 ms Spotify, 65 ms others),
/// and emits `MISS|<scope>|<delta>` when MediaRemote has no matching client.
final class DS21NowPlaying: @unchecked Sendable {
    static let shared = DS21NowPlaying()
    private let queue = DispatchQueue(label: "e68.ds21.nowplaying", qos: .userInteractive)
    private var worker: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var lastTurn = 0.0
    private var smoothDt = 0.30
    private var lastDirection = false
    /// Invoked on a background queue when MediaRemote has no active client/info for the requested scope.
    var onMiss: ((Double, String) -> Void)?

    /// Launches the MediaRemote helper ahead of time so the first knob detent has zero cold-start lag.
    func prewarm() {
        queue.async { [self] in
            ensureWorker()
        }
    }

    func shutdown() {
        queue.async { [self] in
            close()
        }
    }

    func turn(forward: Bool, targetBundleID: String? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        queue.async { [self] in
            let dt = lastTurn > 0 ? max(0.012, now - lastTurn) : 0.40
            lastTurn = now
            if lastDirection != forward || dt > 0.34 {
                smoothDt = 0.30
            } else {
                smoothDt = smoothDt * 0.68 + dt * 0.32
            }
            lastDirection = forward
            // Smoothstep flywheel curve: exact 1.0s on slow clicks, gliding gently up to 4.5s on rapid spins.
            let t = min(1.0, max(0.0, (0.28 - smoothDt) / 0.24))
            let curved = t * t * (3.0 - 2.0 * t)
            let seconds = (forward ? 1.0 : -1.0) * (1.0 + 3.5 * curved)
            enqueue(delta: seconds, targetBundleID: targetBundleID)
        }
    }

    /// Sends an already velocity-scaled relative duration delta straight to the warm MediaRemote worker.
    /// When `targetBundleID` is non-nil, only scrubs if that app is the active Now Playing client.
    func turn(delta: Double, targetBundleID: String? = nil) {
        guard delta.isFinite, abs(delta) > 0.001 else { return }
        queue.async { [self] in
            enqueue(delta: delta, targetBundleID: targetBundleID)
        }
    }

    @discardableResult
    private func ensureWorker() -> Bool {
        if worker?.isRunning == true, input != nil { return true }
        close()
        guard let swift = CoverArtWatcher.findSwiftExecutable() else { return false }
        let process = Process()
        let inPipe = Pipe()
        let outPipe = Pipe()
        process.executableURL = swift
        process.arguments = ["-e", Self.script]
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        worker = process
        input = inPipe.fileHandleForWriting
        let outHandle = outPipe.fileHandleForReading
        output = outHandle
        var buffer = Data()
        let bufferLock = NSLock()
        outHandle.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            var lines: [String] = []
            bufferLock.lock()
            buffer.append(chunk)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[..<nl]
                buffer.removeSubrange(...nl)
                if let line = String(data: lineData, encoding: .utf8),
                   line.hasPrefix("MISS|") {
                    lines.append(line)
                }
            }
            bufferLock.unlock()
            for line in lines {
                let parts = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                guard parts.count == 3,
                      let delta = Double(parts[2]),
                      delta.isFinite, abs(delta) > 0.001 else { continue }
                let scope = String(parts[1])
                self?.onMiss?(delta, scope)
            }
        }
        return true
    }

    private func enqueue(delta: Double, targetBundleID: String?) {
        guard ensureWorker() else { return }
        let scope = targetBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        do { try input?.write(contentsOf: Data("\(delta)|\(scope)\n".utf8)) } catch {
            close()
            guard ensureWorker() else { return }
            try? input?.write(contentsOf: Data("\(delta)|\(scope)\n".utf8))
        }
    }

    private func close() {
        output?.readabilityHandler = nil
        try? input?.close()
        input = nil
        try? output?.close()
        output = nil
        if let worker, worker.isRunning {
            worker.terminate()
        }
        worker = nil
    }

    // Immediate first seek + fixed-cadence coalescing with exact trailing flush:
    // - Keeps a single virtual `goalPos` updated on every knob detent.
    // - Sends immediately when idle, then paces subsequent seeks to match the player's decoder
    //   (80 ms / ~12.5 Hz for Spotify; 65 ms / ~15 Hz for others), landing cleanly on `goalPos`.
    // - Deliberately skips `MRMediaRemoteRegisterForNowPlayingNotifications` because registering
    //   it under `dispatchMain()` freezes `DispatchQueue.main` on macOS 27 after the first seek;
    //   re-anchoring every idle gap (>1.5s) and checking `previousID` stays fresh in ~1.5–10 ms.
    static let script = #"""
    import Foundation
    typealias ReadInfo = @convention(c) (DispatchQueue, @escaping ([String: Any]?) -> Void) -> Void
    typealias Seek = @convention(c) (Double) -> Void
    typealias GetClient = @convention(c) (DispatchQueue, @escaping (AnyObject?) -> Void) -> Void
    typealias ClientBundle = @convention(c) (AnyObject) -> Unmanaged<CFString>?

    guard let library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW),
          let readSymbol = dlsym(library, "MRMediaRemoteGetNowPlayingInfo"),
          let seekSymbol = dlsym(library, "MRMediaRemoteSetElapsedTime") else { exit(1) }
    let readInfo = unsafeBitCast(readSymbol, to: ReadInfo.self)
    let seek = unsafeBitCast(seekSymbol, to: Seek.self)
    let getClient = dlsym(library, "MRMediaRemoteGetNowPlayingClient").map { unsafeBitCast($0, to: GetClient.self) }
    let getClientBundle = dlsym(library, "MRNowPlayingClientGetBundleIdentifier").map { unsafeBitCast($0, to: ClientBundle.self) }

    var requestGen: UInt64 = 0
    var pending = 0.0
    var pendingScope = ""
    var anchoring = false
    var flushScheduled = false
    var hasDirtyGoal = false

    var previousID: String?
    var cachedDuration: Double?
    var cachedRate = 0.0
    var cachedScope = ""
    var cachedClientBundle: String?
    var goalPos = 0.0
    var lastTargetClock = 0.0
    var lastSeekAt = -10.0
    var lastSentPos = -Double.infinity
    var lastDetentAt = -10.0

    @Sendable func nowMono() -> Double {
        ProcessInfo.processInfo.systemUptime
    }

    @Sendable func clamp(_ value: Double, _ duration: Double) -> Double {
        min(duration, max(0.0, value))
    }

    @Sendable func seekInterval() -> Double {
        if cachedClientBundle?.caseInsensitiveCompare("com.spotify.client") == .orderedSame {
            return 0.080
        }
        return 0.065
    }

    @Sendable func resetAnchor() {
        cachedDuration = nil
        cachedRate = 0.0
        cachedClientBundle = nil
        previousID = nil
        hasDirtyGoal = false
    }

    @Sendable func advanceVirtualClock(to now: Double, duration: Double) {
        if lastTargetClock > 0 && now > lastTargetClock && cachedRate != 0 {
            goalPos = clamp(goalPos + (now - lastTargetClock) * cachedRate, duration)
        }
        lastTargetClock = now
    }

    @Sendable func emitSeekIfNeeded(now: Double) {
        guard hasDirtyGoal, let duration = cachedDuration, duration > 0 else { return }
        advanceVirtualClock(to: now, duration: duration)
        hasDirtyGoal = false
        let target = clamp(goalPos, duration)
        guard target.isFinite, abs(target - lastSentPos) >= 0.04 else { return }
        lastSentPos = target
        lastSeekAt = now
        seek(target)
    }

    @Sendable func scheduleFlush() {
        guard !flushScheduled else { return }
        let elapsed = nowMono() - lastSeekAt
        let wait = max(0.0, seekInterval() - elapsed)
        if wait <= 0.002 {
            emitSeekIfNeeded(now: nowMono())
            return
        }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            flushScheduled = false
            emitSeekIfNeeded(now: nowMono())
        }
    }

    @Sendable func applyDelta(_ delta: Double, duration: Double, now: Double) {
        advanceVirtualClock(to: now, duration: duration)
        goalPos = clamp(goalPos + delta, duration)
        lastDetentAt = now
        hasDirtyGoal = true
        scheduleFlush()
    }

    @Sendable func emitMiss(delta: Double, scope: String) {
        let msg = "MISS|\(scope)|\(delta)\n"
        FileHandle.standardOutput.write(Data(msg.utf8))
    }

    @Sendable func anchorAndApply(gen: UInt64, scope: String, clientBundle: String?) {
        readInfo(.main) { info in
            guard gen == requestGen else { return }
            anchoring = false
            let delta = pending
            pending = 0
            guard delta != 0 else { return }
            guard let info,
                  let duration = info["kMRMediaRemoteNowPlayingInfoDuration"] as? Double,
                  let elapsed = info["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? Double,
                  duration.isFinite, duration > 0, elapsed.isFinite else {
                emitMiss(delta: delta, scope: scope)
                return
            }
            let id = info["kMRMediaRemoteNowPlayingInfoContentItemIdentifier"] as? String
                ?? info["kMRMediaRemoteNowPlayingInfoTitle"] as? String
            let wallNow = Date()
            let monoNow = nowMono()
            let rate = info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? Double ?? 0
            let timestamp = info["kMRMediaRemoteNowPlayingInfoTimestamp"] as? Date ?? wallNow
            let position = clamp(elapsed + max(0, wallNow.timeIntervalSince(timestamp)) * rate, duration)
            if id != previousID || scope != cachedScope || (monoNow - lastDetentAt) > 1.5 {
                goalPos = position
                lastTargetClock = monoNow
                lastSentPos = position
            }
            previousID = id
            cachedDuration = duration
            cachedRate = rate
            cachedScope = scope
            cachedClientBundle = clientBundle
            applyDelta(delta, duration: duration, now: monoNow)
        }
    }

    @Sendable func handleInput(delta: Double, scope: String) {
        if getppid() == 1 { exit(0) }
        if scope != pendingScope {
            requestGen &+= 1
            pending = 0
            pendingScope = scope
            anchoring = false
            resetAnchor()
        }
        let monoNow = nowMono()
        let cacheValid = cachedDuration != nil && cachedDuration! > 0
            && scope == cachedScope
            && (monoNow - lastDetentAt) <= 1.5
            && (scope.isEmpty || cachedClientBundle?.caseInsensitiveCompare(scope) == .orderedSame)
        if cacheValid, let duration = cachedDuration, !anchoring {
            applyDelta(delta, duration: duration, now: monoNow)
            return
        }
        pending += delta
        guard !anchoring else { return }
        anchoring = true
        requestGen &+= 1
        let gen = requestGen
        if !scope.isEmpty {
            guard let getClient, let getClientBundle else {
                let d = pending
                anchoring = false
                pending = 0
                resetAnchor()
                if d != 0 { emitMiss(delta: d, scope: scope) }
                return
            }
            getClient(.main) { client in
                guard gen == requestGen else { return }
                guard let client,
                      let bundle = getClientBundle(client)?.takeUnretainedValue() as String?,
                      bundle.caseInsensitiveCompare(scope) == .orderedSame else {
                    let d = pending
                    anchoring = false
                    pending = 0
                    resetAnchor()
                    if d != 0 { emitMiss(delta: d, scope: scope) }
                    return
                }
                anchorAndApply(gen: gen, scope: scope, clientBundle: bundle)
            }
            return
        }
        // Even in global mode, read the active client bundle ID so Spotify gets its tuned cadence.
        if let getClient, let getClientBundle {
            getClient(.main) { client in
                guard gen == requestGen else { return }
                let bundle = client.flatMap { getClientBundle($0)?.takeUnretainedValue() as String? }
                anchorAndApply(gen: gen, scope: "", clientBundle: bundle)
            }
            return
        }
        anchorAndApply(gen: gen, scope: "", clientBundle: nil)
    }

    DispatchQueue.global().async {
        while let line = readLine() {
            let parts = line.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard let first = parts.first, let delta = Double(first), delta.isFinite else { continue }
            let scope = parts.count > 1 ? String(parts[1]) : ""
            DispatchQueue.main.async {
                handleInput(delta: delta, scope: scope)
            }
        }
        exit(0)
    }
    dispatchMain()
    """#
}
