import Darwin
import Foundation
import FlickCore

/// OS, CPU and memory facts. Port of `probe_system` (`lib.rs`), with
/// `ProcessInfo` and `sysctl` in place of `sysinfo`.
enum SystemProbe {
    static func probe() -> SystemCapabilities {
        let info = ProcessInfo.processInfo
        let v = info.operatingSystemVersion
        let os = OSKind.current
        return SystemCapabilities(
            os: os,
            osVersion: "\(os.rawValue) \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)",
            arch: arch,
            cpuModel: sysctlString("machdep.cpu.brand_string")?.trimmingCharacters(in: .whitespaces).nilIfEmpty,
            cpuThreads: max(info.activeProcessorCount, 1),
            memoryBytes: info.physicalMemory > 0 ? Int(clamping: info.physicalMemory) : nil,
            // As the desktop off Windows: no GPU enumeration.
            gpus: []
        )
    }

    /// `std::env::consts::ARCH` spelling, as the desktop reports it.
    static var arch: String {
        #if arch(arm64)
        "aarch64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "unknown"
        #endif
    }

    /// A string `sysctl`, `nil` when the key does not exist (e.g. on iOS).
    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
