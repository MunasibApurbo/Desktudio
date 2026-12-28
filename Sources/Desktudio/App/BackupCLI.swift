import Foundation
/// `Desktudio --backup <file>`: connects without a window, reads the keyboard and writes the same
/// backup file as Backup › Export. Used before risky experiments.
enum BackupCLI {
    static func run(path: String) -> Never {
        Task { @MainActor in
            if CommandLine.arguments.contains("--ds21") {
                let pad = DS21Store.shared
                pad.start()
                for _ in 0..<150 {
                    if pad.isReady { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                guard pad.isReady else {
                    print("FAIL  DS21 unavailable (\(pad.connection))")
                    exit(1)
                }
                do {
                    try pad.encodeBackup(pad.makeBackup()).write(to: URL(fileURLWithPath: path), options: .atomic)
                    print("OK    DS21 backup written to \(path)")
                    exit(0)
                } catch {
                    print("FAIL  \(error.localizedDescription)")
                    exit(1)
                }
            }
            let store = KeyboardStore()
            store.start()
            for _ in 0..<150 {
                try? await Task.sleep(for: .milliseconds(100))
                if store.isReady { break }
            }
            guard store.isReady else {
                print("FAIL  keyboard not ready over USB/2.4 GHz")
                exit(1)
            }
            // Give macro and lighting reads a moment to land after the keymap.
            try? await Task.sleep(for: .seconds(2))
            do {
                let url = URL(fileURLWithPath: path)
                try KeyboardStore.encode(store.makeBackup()).write(to: url, options: .atomic)
                print("OK    backup written to \(url.path) (\(store.keymap.count) layers, \(store.macros.filter { !$0.isEmpty }.count) macros)")
                exit(0)
            } catch {
                print("FAIL  \(error.localizedDescription)")
                exit(1)
            }
        }
        RunLoop.main.run()
        exit(0)
    }

    /// Compiles Numpad + all saved Productivity modes and writes them directly to the connected DS21,
    /// reading back every managed layer to verify EEPROM matches. Does not open any window.
    static func applyDS21Standalone() -> Never {
        Task { @MainActor in
            let pad = DS21Store.shared
            let prod = DS21ProductivityStore.shared
            pad.onToast = { msg, isErr in
                print("\(isErr ? "ERR " : "INFO")  \(msg)")
            }
            pad.start()
            for _ in 0..<150 {
                if pad.isReady { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard pad.isReady else {
                print("FAIL  DS21 unavailable (\(pad.connection))")
                exit(1)
            }
            guard pad.protocolVersion == 12 else {
                print("FAIL  DS21 requires VIA 12 (got \(pad.protocolVersion))")
                exit(1)
            }
            let compiled = prod.compileStandalone(for: prod.hardwareProfile)
            let ok = await pad.applyStandalone(
                keymap: compiled.keymap,
                macros: compiled.macros,
                macroNames: compiled.macroNames,
                label: "Saving modes to DS21"
            )
            guard ok else {
                print("FAIL  DS21 standalone write/verify failed")
                exit(1)
            }
            let ordered = compiled.profileLayers.sorted { $0.value < $1.value }
            let summary = ordered.map { id, layer in
                let name = prod.profiles.first(where: { $0.id == id })?.name ?? id.uuidString
                return "L\(layer)=\(name)"
            }.joined(separator: ", ")
            print("OK    DS21 standalone verified (\(summary); Num=TO(5)/TO(0), 0=cycle)")
            for layer in DS21HardwareCompiler.managedLayers where layer < pad.keymap.count {
                let row0 = pad.keymap[layer][0..<4].map { String(format: "0x%04x", $0) }.joined(separator: " ")
                let row1 = pad.keymap[layer][4..<8].map { String(format: "0x%04x", $0) }.joined(separator: " ")
                let row5 = pad.keymap[layer][20..<24].map { String(format: "0x%04x", $0) }.joined(separator: " ")
                let row6 = pad.keymap[layer][24..<28].map { String(format: "0x%04x", $0) }.joined(separator: " ")
                let row7 = pad.keymap[layer][28..<32].map { String(format: "0x%04x", $0) }.joined(separator: " ")
                print("      L\(layer) r0:\(row0) | r1:\(row1) | r5:\(row5) | r6:\(row6) | r7:\(row7)")
            }
            exit(0)
        }
        RunLoop.main.run()
        exit(0)
    }
}
