import AppKit
import Darwin
import FinderiumCore
import ServiceManagement

/// The system owns login-item state, including changes made in System Settings.
enum LoginItem {
    static var enabled: Bool { SMAppService.mainApp.status == .enabled }
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }
    static func setEnabled(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() }
        else { try SMAppService.mainApp.unregister() }
    }
}

enum AppProcessRole {
    static func isUpdateProgressProcess(_ pid: pid_t) -> Bool {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4, size <= 262_144 else { return false }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0,
              let args = arguments(in: Data(bytes.prefix(size))) else { return false }
        return args.count == 5 && args[1] == "--update-progress" && Int32(args[4]) != nil
    }

    // Read argc arguments only. Environment variables are deliberately excluded.
    static func arguments(in data: Data) -> [String]? {
        guard data.count > 4 else { return nil }
        let argc = data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0, argc <= 128 else { return nil }
        let bytes = [UInt8](data)
        var cursor = 4
        while cursor < bytes.count && bytes[cursor] != 0 { cursor += 1 }
        while cursor < bytes.count && bytes[cursor] == 0 { cursor += 1 }
        var result: [String] = []
        for _ in 0..<argc {
            let start = cursor
            while cursor < bytes.count && bytes[cursor] != 0 { cursor += 1 }
            guard cursor < bytes.count, let arg = String(bytes: bytes[start..<cursor], encoding: .utf8) else { return nil }
            result.append(arg)
            cursor += 1
        }
        return result
    }
}

enum AppVersion {
    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown" }

    /// Stable numeric release tags only; prereleases are handled by GitHub's release flags.
    static func normalized(_ value: String) -> String? {
        var text = value
        if text.lowercased().hasPrefix("release-") { text = String(text.dropFirst(8)) }
        if text.hasPrefix("v") { text = String(text.dropFirst()) }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 4,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy({ $0.isASCII && $0.isNumber }) && Int($0) != nil }) else { return nil }
        return text
    }
    static func isNewer(_ candidate: String, than installed: String) -> Bool {
        guard let lhs = normalized(candidate), let rhs = normalized(installed) else { return false }
        var a = lhs.split(separator: ".").compactMap { Int($0) }
        var b = rhs.split(separator: ".").compactMap { Int($0) }
        let count = max(a.count, b.count)
        a += Array(repeating: 0, count: count - a.count)
        b += Array(repeating: 0, count: count - b.count)
        return b.lexicographicallyPrecedes(a)
    }
}
