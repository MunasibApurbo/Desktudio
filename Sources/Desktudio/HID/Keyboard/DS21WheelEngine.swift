import AppKit
import CoreGraphics
import Foundation

/// 120 Hz smooth momentum scroll engine for DS21 rotary encoders.
/// Uses EMA-smoothed velocity scaling, instant direction-reversal response, and an exponential
/// ease-out drain as continuous pixel wheel events (`isContinuous = 1`) with zero CPU at rest.
final class DS21WheelEngine: @unchecked Sendable {
    static let shared = DS21WheelEngine()

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "e68.ds21.wheel", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var pendingX: Double = 0
    private var pendingY: Double = 0
    private var lastEventTime: CFAbsoluteTime = 0
    private var smoothDt: Double = 0.25

    private init() {}

    func add(dx: Double, dy: Double) {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        let dt = lastEventTime > 0 ? max(0.012, now - lastEventTime) : 0.4
        lastEventTime = now
        // Cancel opposing inertia immediately when reversing a knob for crisp, direct feel.
        if dx != 0 && pendingX != 0 && (dx > 0) != (pendingX > 0) { pendingX = 0; smoothDt = 0.28 }
        if dy != 0 && pendingY != 0 && (dy > 0) != (pendingY > 0) { pendingY = 0; smoothDt = 0.28 }
        smoothDt = dt > 0.45 ? 0.35 : (smoothDt * 0.65 + dt * 0.35)
        // Smooth precision-wheel acceleration: slow click = 1.0x, continuous spin ramps up to 2.8x.
        let speed = min(1.0, max(0.0, (0.28 - smoothDt) / 0.25))
        let gain = 1.0 + speed * speed * 1.8
        pendingX += dx * gain
        pendingY += dy * gain
        // Serialize creation, activation and reset. Never discard a suspended source.
        if timer == nil {
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now(), repeating: .milliseconds(8), leeway: .milliseconds(1))
            source.setEventHandler { [weak self] in self?.tick() }
            timer = source
            source.activate()
        }
        lock.unlock()
    }

    func reset() {
        lock.lock()
        pendingX = 0
        pendingY = 0
        lastEventTime = 0
        smoothDt = 0.25
        timer?.cancel()
        timer = nil
        lock.unlock()
    }

    private func tick() {
        lock.lock()
        let px = pendingX
        let py = pendingY
        if abs(px) < 0.5 && abs(py) < 0.5 {
            pendingX = 0
            pendingY = 0
            let stop = timer
            timer = nil
            lock.unlock()
            stop?.cancel()
            return
        }
        // Silky ~16% exponential ease-out per 8 ms frame (120 Hz) with zero dead-zone tail.
        var stepX = px * 0.16
        var stepY = py * 0.16
        if abs(px) >= 0.5 && abs(stepX) < 1 { stepX = px > 0 ? 1 : -1 }
        if abs(py) >= 0.5 && abs(stepY) < 1 { stepY = py > 0 ? 1 : -1 }
        let outX = Int32(stepX.rounded())
        let outY = Int32(stepY.rounded())
        pendingX -= Double(outX)
        pendingY -= Double(outY)
        lock.unlock()

        if outX != 0 || outY != 0 {
            ActionPerformer.scrollPixels(x: outX, y: outY)
        }
    }
}
