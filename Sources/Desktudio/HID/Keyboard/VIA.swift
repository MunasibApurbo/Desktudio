import Foundation

/// The subset of the VIA protocol (version 9 and version 11) that the E-68 PRO firmware
/// implements, including the places where it deviates from stock QMK. Every behaviour noted
/// here was measured on the real keyboard (USB `bcdDevice` 1.02).
struct VIA {
    let hid: HIDTransport
    var version: Int = 9
    var rows: Int = VIA.rows
    var cols: Int = VIA.cols

    var usesCustomLighting: Bool { version >= 11 }
    var cellsPerLayer: Int { rows * cols }

    static let rows = 8
    static let cols = 16
    static let cellsPerLayer = rows * cols
    /// Payload bytes that fit in one 32-byte packet after the 4-byte header.
    static let chunk = 28
    private enum Command: UInt8 {
        case protocolVersion = 0x01
        case keyboardValue = 0x02
        case setKeycode = 0x05
        case lightingSet = 0x07
        case lightingGet = 0x08
        case lightingSave = 0x09
        case macroCount = 0x0C
        case macroBufferSize = 0x0D
        case macroGetBuffer = 0x0E
        case macroSetBuffer = 0x0F
        case macroReset = 0x10
        case layerCount = 0x11
        case keymapGetBuffer = 0x12
    }

    // MARK: Identity

    func protocolVersion() throws -> Int {
        let r = try hid.request([Command.protocolVersion.rawValue])
        return Int(r[1]) << 8 | Int(r[2])
    }

    func layerCount() throws -> Int {
        Int(try hid.request([Command.layerCount.rawValue])[1])
    }

    func macroCount() throws -> Int {
        Int(try hid.request([Command.macroCount.rawValue])[1])
    }

    func macroBufferSize() throws -> Int {
        let r = try hid.request([Command.macroBufferSize.rawValue])
        return Int(r[1]) << 8 | Int(r[2])
    }

    // MARK: Keymap

    private func readKeymapBytes(offset: Int, count: Int) throws -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(count)
        var position = offset
        while out.count < count {
            let n = min(Self.chunk, count - out.count)
            let r = try hid.request([Command.keymapGetBuffer.rawValue, UInt8(position >> 8), UInt8(position & 0xff), UInt8(n)])
            out += r[4..<(4 + n)]
            position += n
        }
        return out
    }

    func readKeymap(layers: Int) throws -> [[UInt16]] {
        let cells = cellsPerLayer
        let bytes = try readKeymapBytes(offset: 0, count: layers * cells * 2)
        return (0..<layers).map { layer in
            (0..<cells).map { cell in
                let i = (layer * cells + cell) * 2
                return UInt16(bytes[i]) << 8 | UInt16(bytes[i + 1])
            }
        }
    }

    func readKey(layer: Int, index: Int) throws -> UInt16 {
        let b = try readKeymapBytes(offset: (layer * cellsPerLayer + index) * 2, count: 2)
        return UInt16(b[0]) << 8 | UInt16(b[1])
    }

    /// Writes one key and reads it back. The firmware ignores bulk keymap writes (0x13)
    /// and its single-key read (0x04) returns junk, so writes go through 0x05 and
    /// verification goes through the buffer read.
    func setKey(layer: Int, index: Int, code: UInt16) throws {
        let row = UInt8(index / cols), col = UInt8(index % cols)
        _ = try hid.request([Command.setKeycode.rawValue, UInt8(layer), row, col, UInt8(code >> 8), UInt8(code & 0xff)])
        let stored = try readKey(layer: layer, index: index)
        guard stored == code else {
            throw HIDError.verifyFailed(String(format: "layer %d row %d col %d holds 0x%04X", layer, row, col, stored))
        }
    }

    // MARK: Macros

    /// The last few bytes of the buffer cannot be reached with full-size chunks, so they stay unused.
    static func usableMacroBytes(bufferSize: Int) -> Int {
        guard bufferSize > 0 else { return 0 }
        return (bufferSize / chunk) * chunk
    }

    func readMacroBuffer(size: Int) throws -> [UInt8] {
        guard size > 0 else { return [] }
        var out = [UInt8]()
        out.reserveCapacity(size)
        while out.count < size {
            let n = min(Self.chunk, size - out.count)
            let r = try hid.request([Command.macroGetBuffer.rawValue, UInt8(out.count >> 8), UInt8(out.count & 0xff), UInt8(n)])
            out += r[4..<(4 + n)]
        }
        return out
    }

    /// Replaces the whole macro buffer.
    ///
    /// The firmware stages writes in RAM and commits them when the final buffer byte is
    /// written as zero. It also drops the last 14 bytes of any chunk declared as 14–27
    /// bytes long, so every chunk is sent zero-padded at the full 28 bytes.
    func writeMacroBuffer(_ data: [UInt8], bufferSize: Int) throws {
        guard bufferSize > 0 else {
            throw HIDError.verifyFailed("macro buffer size is zero")
        }
        let usable = Self.usableMacroBytes(bufferSize: bufferSize)
        guard data.count <= usable else {
            throw HIDError.verifyFailed("macro image (\(data.count) B) exceeds usable buffer (\(usable) B)")
        }
        if bufferSize % Self.chunk == 0, data.count == bufferSize, data.last != 0 {
            throw HIDError.verifyFailed("final macro buffer byte must be zero to commit")
        }
        let last = bufferSize - 1
        let lastHi = UInt8(last >> 8), lastLo = UInt8(last & 0xff)
        let set = Command.macroSetBuffer.rawValue

        _ = try hid.request([Command.macroReset.rawValue])
        _ = try hid.request([set, lastHi, lastLo, 1, 0xff])
        var failure: Error?
        do {
            var offset = 0
            while offset < data.count {
                var piece = Array(data[offset..<min(offset + Self.chunk, data.count)])
                piece += [UInt8](repeating: 0, count: Self.chunk - piece.count)
                _ = try hid.request([set, UInt8(offset >> 8), UInt8(offset & 0xff), UInt8(Self.chunk)] + piece)
                offset += Self.chunk
            }
        } catch {
            failure = error
        }
        // Always close the transaction, otherwise the buffer keeps reading back as 0xFF.
        if failure != nil {
            _ = try? hid.request([set, lastHi, lastLo, 1, 0x00], attempts: 1)
        } else {
            _ = try hid.request([set, lastHi, lastLo, 1, 0x00])
        }
        if let failure { throw failure }

        Thread.sleep(forTimeInterval: 0.2)
        let stored = try readMacroBuffer(size: bufferSize)
        let expected = data + [UInt8](repeating: 0, count: bufferSize - data.count)
        guard stored == expected else { throw HIDError.verifyFailed("macro memory differs after writing") }
    }

    // MARK: Lighting

    /// Lighting value IDs.
    ///
    /// - **VIA v9 firmware (measured 2026-11-23):** channel 3 values 1–4 are ignored, and the
    ///   values that drive the LEDs are the legacy 0x80-series IDs (`0x80` brightness 0–234 in
    ///   steps of 26, `0x81` effect 0–18, `0x82` speed stored but ignored by animation, `0x83`
    ///   color `[hue, sat]`, save `[0x09]`).
    /// - **VIA v11 firmware (measured on USB 2026-12-21, `0x000B`):** legacy 0x80–0x83 IDs
    ///   return all zeros. Channel 3 values 1–4 on the E-68 PRO:
    ///   `[0x03, 0x01]` brightness `0–9`, `[0x03, 0x02]` effect `0–18`, `[0x03, 0x03]` speed
    ///   `0–4` (echoes verbatim), `[0x03, 0x04]` color `[hue, sat]`, save `[0x09, 0x03]`.
    /// - On both, Fn + Delete (RGB on/off, `0x5CC2` on v9 / `0x7820` on v11) toggles a separate
    ///   hardware enable flag that none of these IDs expose.
    static let rgbMatrixChannel: UInt8 = 0x03

    enum LightingValue: UInt8 {
        case brightness = 0x80, effect = 0x81, speed = 0x82, color = 0x83

        var customID: UInt8 {
            switch self {
            case .brightness: return 0x01
            case .effect: return 0x02
            case .speed: return 0x03
            case .color: return 0x04
            }
        }
    }

    struct RawLighting: Equatable {
        var brightness: UInt8
        var effect: UInt8
        var speed: UInt8
        var hue: UInt8
        var saturation: UInt8
    }

    func setLighting(_ value: LightingValue, _ bytes: [UInt8], timeout: TimeInterval = 0.4, attempts: Int = 3) throws {
        if usesCustomLighting {
            _ = try hid.request([Command.lightingSet.rawValue, Self.rgbMatrixChannel, value.customID] + bytes, timeout: timeout, attempts: attempts)
        } else {
            _ = try hid.request([Command.lightingSet.rawValue, value.rawValue] + bytes, timeout: timeout, attempts: attempts)
        }
    }

    func readLighting() throws -> RawLighting {
        func get(_ value: LightingValue) throws -> [UInt8] {
            if usesCustomLighting {
                let r = try hid.request([Command.lightingGet.rawValue, Self.rgbMatrixChannel, value.customID])
                return [r[3], r[4]]
            }
            let r = try hid.request([Command.lightingGet.rawValue, value.rawValue])
            return [r[2], r[3]]
        }
        let color = try get(.color)
        return RawLighting(
            brightness: try get(.brightness)[0],
            effect: try get(.effect)[0],
            speed: try get(.speed)[0],
            hue: color[0],
            saturation: color[1]
        )
    }

    /// Asks the keyboard to keep the current lighting across power cycles.
    func saveLighting() throws {
        if usesCustomLighting {
            _ = try hid.request([Command.lightingSave.rawValue, Self.rgbMatrixChannel])
        } else {
            _ = try hid.request([Command.lightingSave.rawValue])
        }
    }

    // MARK: Live switch state

    /// One bitmask per matrix row; bit `col` is set while that switch is held.
    /// The firmware replies with [0x02, 0x03, offset, row0_hi, row0_lo, row1_hi, ...].
    /// Matrix data begins at index 3 (offset byte is at index 2).
    func matrixState() throws -> [UInt16] {
        let r = try hid.request([Command.keyboardValue.rawValue, 0x03], timeout: 0.15, attempts: 1)
        let stride = cols > 8 ? 2 : 1
        return (0..<rows).map { row in
            let offset = 3 + row * stride
            guard offset + stride - 1 < r.count else { return 0 }
            if stride == 2 {
                return UInt16(r[offset]) << 8 | UInt16(r[offset + 1])
            }
            return UInt16(r[offset])
        }
    }
}

extension VIA {
    // Only the optional DS21 Studio firmware advertises this capability.
    private static let ds21Tag = Array("DS21L".utf8) + [UInt8(1)]

    static func ds21Layer(in reply: [UInt8]) -> UInt8? {
        guard reply.count >= 10, reply.starts(with: [1, 0, 12] + ds21Tag),
              reply[9] == 0 || reply[9] == 5 else { return nil }
        return reply[9]
    }

    func selectDS21Layer(productivity: Bool) throws {
        let desired: UInt8 = productivity ? 5 : 0
        guard let current = Self.ds21Layer(in: try hid.request([1])) else {
            throw HIDError.verifyFailed("DS21 firmware lacks Studio layer control")
        }
        guard current != desired else { return }
        let command = [UInt8(0xE5)] + Self.ds21Tag + [desired]
        let ack = try hid.request(command)
        let actual = Self.ds21Layer(in: try hid.request([1]))
        guard ack.starts(with: command + [desired]), actual == desired else {
            throw HIDError.verifyFailed("DS21 layer change was not confirmed")
        }
    }
}
