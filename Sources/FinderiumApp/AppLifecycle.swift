import AppKit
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
