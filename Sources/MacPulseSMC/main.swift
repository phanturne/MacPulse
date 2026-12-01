import Foundation
import IOKit

// MARK: - AppleSMC Structs (Exact 80-byte C ABI layout)

private struct SMCVersion {
    var major: UInt8 = 0
    var minor: UInt8 = 0
    var build: UInt8 = 0
    var reserved: UInt8 = 0
    var release: UInt16 = 0
}

private struct SMCPLimitData {
    var version: UInt16 = 0
    var length: UInt16 = 0
    var cpuPLimit: UInt32 = 0
    var gpuPLimit: UInt32 = 0
    var memPLimit: UInt32 = 0
}

private struct SMCKeyInfoData {
    var dataSize: UInt32 = 0
    var dataType: UInt32 = 0
    var dataAttributes: UInt8 = 0
    var pad0: UInt8 = 0
    var pad1: UInt8 = 0
    var pad2: UInt8 = 0
}

private typealias SMCBytes = (
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
)

private struct SMCKeyData {
    var key: UInt32 = 0
    var vers: SMCVersion = SMCVersion()
    var pLimitData: SMCPLimitData = SMCPLimitData()
    var keyInfo: SMCKeyInfoData = SMCKeyInfoData()
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var pad: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: SMCBytes = (
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    )
}

private let kKernelIndexSMC: UInt32 = 2
private let kSMCCmdReadBytes: UInt8 = 5
private let kSMCCmdWriteBytes: UInt8 = 6
private let kSMCCmdReadIndex: UInt8 = 8
private let kSMCCmdReadKeyInfo: UInt8 = 9

private func fourCC(_ s: String) -> UInt32 {
    var result: UInt32 = 0
    for byte in s.utf8.prefix(4) {
        result = (result << 8) | UInt32(byte)
    }
    return result
}

private final class AppleSMCClient {
    private var conn: io_connect_t = 0

    init() throws {
        precondition(MemoryLayout<SMCKeyData>.size == 80, "SMCKeyData ABI mismatch: \(MemoryLayout<SMCKeyData>.size)")
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else {
            throw NSError(domain: "MacPulseSMC", code: 1, userInfo: [NSLocalizedDescriptionKey: "AppleSMC service not found"])
        }
        defer { IOObjectRelease(service) }
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard kr == kIOReturnSuccess else {
            throw NSError(domain: "MacPulseSMC", code: Int(kr), userInfo: [NSLocalizedDescriptionKey: "Failed to open AppleSMC (kr=\(kr))"])
        }
    }

    deinit {
        if conn != 0 {
            IOServiceClose(conn)
        }
    }

    private func call(_ input: inout SMCKeyData) throws -> SMCKeyData {
        var output = SMCKeyData()
        var outputSize = MemoryLayout<SMCKeyData>.size
        let kr = IOConnectCallStructMethod(
            conn,
            kKernelIndexSMC,
            &input,
            MemoryLayout<SMCKeyData>.size,
            &output,
            &outputSize
        )
        guard kr == kIOReturnSuccess else {
            throw NSError(domain: "MacPulseSMC", code: Int(kr), userInfo: [NSLocalizedDescriptionKey: "SMC call failed (kr=\(kr))"])
        }
        return output
    }

    func listKeys(prefix: String) -> [String] {
        guard let countBytes = try? readBytes("#KEY"), countBytes.count == 4 else { return [] }
        let total = Int(countBytes[0]) << 24 | Int(countBytes[1]) << 16 | Int(countBytes[2]) << 8 | Int(countBytes[3])
        var matches: [String] = []
        for idx in 0..<total {
            var input = SMCKeyData()
            input.data8 = kSMCCmdReadIndex
            input.data32 = UInt32(idx)
            guard let out = try? call(&input), out.result == 0 else { continue }
            let k = out.key
            let chars: [UInt8] = [
                UInt8((k >> 24) & 0xFF),
                UInt8((k >> 16) & 0xFF),
                UInt8((k >> 8) & 0xFF),
                UInt8(k & 0xFF)
            ]
            let name = String(decoding: chars, as: UTF8.self)
            if name.hasPrefix(prefix) {
                matches.append(name)
            }
        }
        return matches
    }

    func keyInfo(_ key: String) throws -> SMCKeyInfoData {
        var input = SMCKeyData()
        input.key = fourCC(key)
        input.data8 = kSMCCmdReadKeyInfo
        let out = try call(&input)
        guard out.result == 0 else {
            throw NSError(domain: "MacPulseSMC", code: Int(out.result), userInfo: [NSLocalizedDescriptionKey: "SMC key \(key) unavailable (result=\(out.result))"])
        }
        return out.keyInfo
    }

    func readBytes(_ key: String) throws -> [UInt8] {
        let info = try keyInfo(key)
        var input = SMCKeyData()
        input.key = fourCC(key)
        input.keyInfo.dataSize = info.dataSize
        input.data8 = kSMCCmdReadBytes
        let out = try call(&input)
        guard out.result == 0 else {
            throw NSError(domain: "MacPulseSMC", code: Int(out.result), userInfo: [NSLocalizedDescriptionKey: "SMC read \(key) failed (result=\(out.result))"])
        }
        return withUnsafeBytes(of: out.bytes) { raw in
            Array(raw.prefix(Int(info.dataSize)))
        }
    }

    func writeBytes(_ key: String, _ data: [UInt8], knownInfo: SMCKeyInfoData? = nil) throws {
        let info = try knownInfo ?? keyInfo(key)
        var input = SMCKeyData()
        input.key = fourCC(key)
        input.keyInfo.dataSize = info.dataSize
        input.data8 = kSMCCmdWriteBytes
        withUnsafeMutableBytes(of: &input.bytes) { raw in
            for (idx, byte) in data.prefix(Int(info.dataSize)).enumerated() {
                raw[idx] = byte
            }
        }
        let out = try call(&input)
        guard out.result == 0 else {
            throw NSError(domain: "MacPulseSMC", code: Int(out.result), userInfo: [NSLocalizedDescriptionKey: "SMC write \(key) failed (result=\(out.result))"])
        }
    }
}

// MARK: - CLI Commands

private func printStatus(_ smc: AppleSMCClient) {
    let keys = ["CH0B", "CH0C", "CH0I", "CHTE", "CHTC", "CHIE"]
    var payload: [String: String] = [:]
    for key in keys {
        if let bytes = try? smc.readBytes(key) {
            payload[key] = bytes.map { String(format: "%02x", $0) }.joined()
        }
    }
    if let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
       let str = String(data: jsonData, encoding: .utf8) {
        print(str)
    } else {
        print("{}")
    }
}

private func isWritable(_ info: SMCKeyInfoData) -> Bool {
    (info.dataAttributes & 0x40) != 0
}

private func setCharging(_ smc: AppleSMCClient, enabled: Bool) throws {
    // 1. Legacy Apple Silicon (macOS 12-15): CH0B + CH0C = 00 enables, 02 pauses.
    var wroteAny = false
    let legacyByte: UInt8 = enabled ? 0x00 : 0x02
    for key in ["CH0B", "CH0C"] {
        if let info = try? smc.keyInfo(key), isWritable(info) {
            try smc.writeBytes(key, [legacyByte], knownInfo: info)
            wroteAny = true
        }
    }
    if wroteAny { return }

    // 2. Writable 4-byte charge-inhibit key (CHTE / CHTC) if firmware allows writes.
    for key in ["CHTE", "CHTC"] {
        if let info = try? smc.keyInfo(key), isWritable(info), info.dataSize >= 4 {
            try smc.writeBytes(key, enabled ? [0x00, 0x00, 0x00, 0x00] : [0x01, 0x00, 0x00, 0x00], knownInfo: info)
            return
        }
    }

    // 3. macOS Tahoe (26.x) Apple Silicon: CHIE (1-byte adapter inhibit, RW) is the writable control channel.
    //    0x08 inhibits AC charging/adapter (hysteresis hold/discharge), 0x00 restores normal AC charging.
    if let info = try? smc.keyInfo("CHIE"), isWritable(info) {
        try smc.writeBytes("CHIE", [enabled ? 0x00 : 0x08], knownInfo: info)
        return
    }

    throw NSError(domain: "MacPulseSMC", code: 2, userInfo: [NSLocalizedDescriptionKey: "No writable charging SMC key found"])
}

private func setDischarging(_ smc: AppleSMCClient, forced: Bool) throws {
    // Legacy Apple Silicon: CH0I = 01 forces discharge, 00 restores AC.
    // macOS Tahoe (26.x): CHIE = 08 inhibits adapter (forces discharge), 00 restores AC.
    if let info = try? smc.keyInfo("CH0I"), isWritable(info) {
        try smc.writeBytes("CH0I", [forced ? 0x01 : 0x00], knownInfo: info)
    } else if let info = try? smc.keyInfo("CHIE"), isWritable(info) {
        try smc.writeBytes("CHIE", [forced ? 0x08 : 0x00], knownInfo: info)
    } else {
        throw NSError(domain: "MacPulseSMC", code: 3, userInfo: [NSLocalizedDescriptionKey: "No writable discharge SMC key found"])
    }
}

private func runPurge() throws {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/sbin/purge")
    try proc.run()
    proc.waitUntilExit()
    if proc.terminationStatus != 0 {
        throw NSError(domain: "MacPulseSMC", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "purge exited with status \(proc.terminationStatus)"])
    }
}

// MARK: - Entry Point

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else {
    fputs("Usage: macpulse-smc <status|charge-on|charge-off|discharge-on|discharge-off|purge>\n", stderr)
    exit(2)
}

do {
    switch command {
    case "status":
        let smc = try AppleSMCClient()
        printStatus(smc)
    case "probe":
        let smc = try AppleSMCClient()
        let prefix = args.count > 1 ? args[1] : "CH"
        let chKeys = smc.listKeys(prefix: prefix)
        for k in chKeys {
            let info = try? smc.keyInfo(k)
            let attrs = info?.dataAttributes ?? 0
            let writable = (attrs & 0x40) != 0 ? "W" : "-"
            let readable = (attrs & 0x80) != 0 ? "R" : "-"
            if prefix.isEmpty && writable != "W" { continue }
            let bytes = (try? smc.readBytes(k))?.map { String(format: "%02x", $0) }.joined() ?? "err"
            print("\(k) [\(readable)\(writable) attr=\(String(format: "0x%02x", attrs)) size=\(info?.dataSize ?? 0)]: \(bytes)")
        }
    case "charge-on":
        let smc = try AppleSMCClient()
        try setCharging(smc, enabled: true)
    case "charge-off":
        let smc = try AppleSMCClient()
        try setCharging(smc, enabled: false)
    case "discharge-on":
        let smc = try AppleSMCClient()
        try setDischarging(smc, forced: true)
    case "discharge-off":
        let smc = try AppleSMCClient()
        try setDischarging(smc, forced: false)
    case "purge":
        try runPurge()
        print("{\"purge\":\"ok\"}")
    default:
        fputs("Unknown command: \(command)\n", stderr)
        exit(2)
    }
} catch {
    fputs("Error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
