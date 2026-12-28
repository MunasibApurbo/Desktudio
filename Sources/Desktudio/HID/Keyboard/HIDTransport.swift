import Foundation
import IOKit
import IOKit.hid

struct DeviceInfo: Equatable {
    var product: String
    var manufacturer: String
    var vendorID: Int
    var productID: Int
    var versionBCD: Int
    var transport: String
    var reportRateHz: Int? = nil

    /// USB `bcdDevice`, e.g. 0x0102 → "1.02".
    var firmware: String {
        String(format: "%x.%02x", (versionBCD >> 8) & 0xff, versionBCD & 0xff)
    }

    var usbID: String {
        String(format: "%04X:%04X", vendorID, productID)
    }

    var link: String {
        productID == HIDTransport.donglePID ? "2.4 GHz receiver" : "USB cable"
    }
}

/// Reads the live HID `ReportInterval` (µs) from IORegistry without opening the typing interface.
enum HIDReportRate {
    static func hz(vendorID: Int, productID: Int) -> Int? {
        var iter: io_iterator_t = 0
        guard let matching = IOServiceMatching("AppleUserHIDEventDriver") else { return nil }
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iter) }
        var bestInterval = Int.max
        while case let service = IOIteratorNext(iter), service != 0 {
            defer { IOObjectRelease(service) }
            guard let vid = IORegistryEntryCreateCFProperty(service, kIOHIDVendorIDKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber,
                  let pid = IORegistryEntryCreateCFProperty(service, kIOHIDProductIDKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber,
                  vid.intValue == vendorID, pid.intValue == productID,
                  let interval = IORegistryEntryCreateCFProperty(service, kIOHIDReportIntervalKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber,
                  interval.intValue > 0 else { continue }
            bestInterval = min(bestInterval, interval.intValue)
        }
        guard bestInterval < Int.max else { return nil }
        return max(1, Int((1_000_000.0 / Double(bestInterval)).rounded()))
    }
}

enum HIDError: LocalizedError {
    case notConnected
    case sendFailed(IOReturn)
    case timeout
    case verifyFailed(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: return "The keyboard is not connected."
        case .sendFailed(let code): return String(format: "The keyboard rejected the request (0x%08X).", UInt32(bitPattern: code))
        case .timeout: return "The keyboard did not answer in time."
        case .verifyFailed(let what): return "The device did not keep the change (\(what))."
        }
    }
}

/// Talks to the keyboard's raw-HID configuration interface (usage page 0xFF60, usage 0x61).
/// Only that vendor interface is opened; the typing interface is never touched,
/// so macOS does not ask for Input Monitoring permission.
final class HIDTransport {
    static let vendorID = 0x320F
    static let wiredPID = 0x5055
    static let donglePID = 0x5088
    static let usagePage = 0xFF60
    static let usage = 0x61
    static let packetSize = 32

    let vendorID: Int
    let productIDs: [Int]
    let usagePage: Int
    let usage: Int
    let queueLabel: String

    init(
        vendorID: Int = HIDTransport.vendorID,
        productIDs: [Int] = [HIDTransport.wiredPID, HIDTransport.donglePID],
        usagePage: Int = HIDTransport.usagePage,
        usage: Int = HIDTransport.usage,
        queueLabel: String = "e68.hid"
    ) {
        self.vendorID = vendorID
        self.productIDs = productIDs
        self.usagePage = usagePage
        self.usage = usage
        self.queueLabel = queueLabel
        self.io = DispatchQueue(label: "\(queueLabel).io", qos: .userInitiated)
    }

    var onConnect: ((DeviceInfo) -> Void)?
    var onDisconnect: (() -> Void)?

    private var manager: IOHIDManager?
    private var runLoop: CFRunLoop?
    private var threadDone: DispatchSemaphore?
    private var attachedDevices: [IOHIDDevice] = []
    private var device: IOHIDDevice?
    private let lock = NSCondition()
    private var inbox: [[UInt8]] = []
    private static let maxInboxCount = 32
    private let io: DispatchQueue
    private var started = false
    private var stopping = false
    private(set) var openStatus: IOReturn = kIOReturnSuccess

    deinit {
        stop()
    }

    func start() {
        lock.lock()
        guard !started else {
            lock.unlock()
            return
        }
        started = true
        stopping = false
        let done = DispatchSemaphore(value: 0)
        threadDone = done
        lock.unlock()

        let thread = Thread { [weak self] in
            defer { done.signal() }
            guard let self else { return }
            let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            let matches: [[String: Any]] = self.productIDs.map {
                [
                    kIOHIDVendorIDKey: self.vendorID,
                    kIOHIDProductIDKey: $0,
                    kIOHIDDeviceUsagePageKey: self.usagePage,
                    kIOHIDDeviceUsageKey: self.usage,
                ]
            }
            IOHIDManagerSetDeviceMatchingMultiple(m, matches as CFArray)
            let ctx = Unmanaged.passUnretained(self).toOpaque()

            IOHIDManagerRegisterDeviceMatchingCallback(m, { ctx, _, _, dev in
                guard let ctx else { return }
                Unmanaged<HIDTransport>.fromOpaque(ctx).takeUnretainedValue().attached(dev)
            }, ctx)

            IOHIDManagerRegisterDeviceRemovalCallback(m, { ctx, _, _, dev in
                guard let ctx else { return }
                Unmanaged<HIDTransport>.fromOpaque(ctx).takeUnretainedValue().detached(dev)
            }, ctx)

            IOHIDManagerRegisterInputReportCallback(m, { ctx, _, sender, _, _, report, length in
                guard let ctx, length >= 0 else { return }
                let bytes = Array(UnsafeBufferPointer(start: report, count: length))
                Unmanaged<HIDTransport>.fromOpaque(ctx).takeUnretainedValue().received(bytes, from: sender)
            }, ctx)

            guard let rl = CFRunLoopGetCurrent() else {
                self.lock.lock()
                self.started = false
                self.openStatus = kIOReturnError
                self.lock.unlock()
                return
            }
            IOHIDManagerScheduleWithRunLoop(m, rl, CFRunLoopMode.defaultMode.rawValue)
            let status = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
            self.lock.lock()
            self.openStatus = status
            if self.stopping {
                self.lock.unlock()
                IOHIDManagerUnscheduleFromRunLoop(m, rl, CFRunLoopMode.defaultMode.rawValue)
                IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone))
                return
            }
            self.manager = m
            self.runLoop = rl
            self.lock.unlock()

            while true {
                self.lock.lock()
                let shouldStop = self.stopping
                self.lock.unlock()
                if shouldStop { break }
                CFRunLoopRunInMode(.defaultMode, 0.25, false)
            }

            IOHIDManagerUnscheduleFromRunLoop(m, rl, CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone))
            self.lock.lock()
            self.manager = nil
            self.runLoop = nil
            self.attachedDevices.removeAll()
            self.device = nil
            self.inbox.removeAll()
            self.lock.broadcast()
            self.lock.unlock()
        }
        thread.name = "\(queueLabel).runloop"
        thread.start()
    }

    func stop() {
        lock.lock()
        guard started else {
            lock.unlock()
            return
        }
        stopping = true
        let rl = runLoop
        let done = threadDone
        device = nil
        inbox.removeAll()
        lock.broadcast()
        lock.unlock()

        if let rl {
            CFRunLoopStop(rl)
        }
        if let done, CFRunLoopGetCurrent() !== rl {
            _ = done.wait(timeout: .now() + 1.5)
        }

        lock.lock()
        started = false
        threadDone = nil
        lock.unlock()
    }

    // MARK: Device lifecycle (run-loop thread)

    private func priority(of dev: IOHIDDevice) -> Int {
        let pid = IOHIDDeviceGetProperty(dev, kIOHIDProductIDKey as CFString) as? Int ?? 0
        if let idx = productIDs.firstIndex(of: pid) {
            return productIDs.count - idx
        }
        return 0
    }

    private static func deviceInfo(for dev: IOHIDDevice) -> DeviceInfo {
        func string(_ key: String) -> String { IOHIDDeviceGetProperty(dev, key as CFString) as? String ?? "" }
        func int(_ key: String) -> Int { IOHIDDeviceGetProperty(dev, key as CFString) as? Int ?? 0 }
        let vid = int(kIOHIDVendorIDKey)
        let pid = int(kIOHIDProductIDKey)
        return DeviceInfo(
            product: string(kIOHIDProductKey),
            manufacturer: string(kIOHIDManufacturerKey),
            vendorID: vid,
            productID: pid,
            versionBCD: int(kIOHIDVersionNumberKey),
            transport: string(kIOHIDTransportKey),
            reportRateHz: HIDReportRate.hz(vendorID: vid, productID: pid)
        )
    }

    private func attached(_ dev: IOHIDDevice) {
        lock.lock()
        if !attachedDevices.contains(where: { $0 === dev }) {
            attachedDevices.append(dev)
        }
        let shouldActivate: Bool
        if let current = device {
            shouldActivate = priority(of: dev) > priority(of: current)
        } else {
            shouldActivate = true
        }
        if shouldActivate {
            device = dev
            inbox.removeAll()
            lock.broadcast()
        }
        lock.unlock()
        guard shouldActivate else { return }

        let info = Self.deviceInfo(for: dev)
        DispatchQueue.main.async { self.onConnect?(info) }
    }

    private func detached(_ dev: IOHIDDevice) {
        lock.lock()
        attachedDevices.removeAll { $0 === dev }
        let wasOurs = device === dev
        var replacement: IOHIDDevice?
        if wasOurs {
            replacement = attachedDevices.max(by: { priority(of: $0) < priority(of: $1) })
            device = replacement
            inbox.removeAll()
            lock.broadcast()
        }
        lock.unlock()
        guard wasOurs else { return }
        if let replacement {
            let info = Self.deviceInfo(for: replacement)
            DispatchQueue.main.async { self.onConnect?(info) }
        } else {
            DispatchQueue.main.async { self.onDisconnect?() }
        }
    }

    private func received(_ bytes: [UInt8], from sender: UnsafeMutableRawPointer?) {
        lock.lock()
        if let sender, let active = device, Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue() !== active {
            lock.unlock()
            return
        }
        if inbox.count >= Self.maxInboxCount {
            inbox.removeFirst()
        }
        inbox.append(bytes)
        lock.broadcast()
        lock.unlock()
    }

    // MARK: Requests

    /// Runs blocking HID work on the serial I/O queue.
    func run<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            io.async { continuation.resume(with: Result { try work() }) }
        }
    }

    /// Runs a quick fire-and-forget HID restore synchronously with a tight deadline (used on app quit).
    @discardableResult
    func runSynchronously(_ work: @escaping @Sendable () throws -> Void, timeout: TimeInterval = 0.4) -> Bool {
        let sem = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var ok = false }
        let box = Box()
        io.async {
            do {
                try work()
                box.ok = true
            } catch {
                box.ok = false
            }
            sem.signal()
        }
        guard sem.wait(timeout: .now() + timeout) == .success else { return false }
        return box.ok
    }

    /// Sends one 32-byte command and waits for the reply that echoes its command byte.
    /// Every command this app sends is idempotent, so a lost reply is simply retried.
    func request(_ payload: [UInt8], timeout: TimeInterval = 0.4, attempts: Int = 3) throws -> [UInt8] {
        var lastError: Error = HIDError.timeout
        for _ in 0..<attempts {
            do {
                return try exchange(payload, timeout: timeout)
            } catch HIDError.notConnected {
                throw HIDError.notConnected
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func exchange(_ payload: [UInt8], timeout: TimeInterval) throws -> [UInt8] {
        precondition(!payload.isEmpty && payload.count <= Self.packetSize)
        lock.lock()
        guard let dev = device else {
            lock.unlock()
            throw HIDError.notConnected
        }
        inbox.removeAll()
        lock.unlock()

        var packet = [UInt8](repeating: 0, count: Self.packetSize)
        packet.replaceSubrange(0..<payload.count, with: payload)
        let status = IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0, packet, packet.count)
        guard status == kIOReturnSuccess else { throw HIDError.sendFailed(status) }

        let deadline = Date().addingTimeInterval(timeout)
        lock.lock()
        defer { lock.unlock() }
        while true {
            while !inbox.isEmpty {
                let reply = inbox.removeFirst()
                if Self.matchesReply(reply, to: payload) { return reply }
            }
            guard let active = device else { throw HIDError.notConnected }
            if active !== dev { throw HIDError.timeout }
            if !lock.wait(until: deadline) { throw HIDError.timeout }
        }
    }

    static func matchesReply(_ reply: [UInt8], to payload: [UInt8]) -> Bool {
        guard reply.count >= Self.packetSize, reply.first == payload.first else { return false }
        let cmd = payload[0]
        if (cmd == 0x02 || cmd == 0x07 || cmd == 0x08 || cmd == 0x0E || cmd == 0x12), payload.count >= 2 {
            guard reply[1] == payload[1] else { return false }
            if (cmd == 0x0E || cmd == 0x12), payload.count >= 3 {
                guard reply[2] == payload[2] else { return false }
            }
            if (cmd == 0x07 || cmd == 0x08), payload[1] < 0x80, payload.count >= 3 {
                guard reply[2] == payload[2] else { return false }
            }
        }
        if (cmd == 0x05 || cmd == 0x0F), payload.count >= 4 {
            guard reply[1] == payload[1], reply[2] == payload[2], reply[3] == payload[3] else { return false }
        }
        return true
    }
}
