import AppKit
import FinderiumCore
import Foundation
import Darwin

enum Installer {
    static let tweakBundle = "/Library/Application Support/Finderium/Finderium.bundle"
    static let osaxBundle = "/Library/ScriptingAdditions/Finderium.osax"
    static let statusFile = "/tmp/finderium.status"

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: tweakBundle)
            && FileManager.default.fileExists(atPath: osaxBundle)
    }

    private static func componentVersion(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = info["CFBundleVersion"] as? String else { return nil }
        return version
    }

    static var installedExtensionVersion: String {
        guard isInstalled else { return L("Not installed") }
        let url = URL(fileURLWithPath: tweakBundle).appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: url),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return L("Unknown") }
        let version = info["CFBundleShortVersionString"] as? String ?? L("Unknown")
        let build = info["CFBundleVersion"] as? String ?? L("Unknown")
        return "\(version) (\(build))"
    }

    static var extensionNeedsUpdate: Bool {
        guard let resources = Bundle.main.resourceURL,
              FileManager.default.fileExists(atPath: tweakBundle) || FileManager.default.fileExists(atPath: osaxBundle) else { return false }
        let pairs = [("Finderium.bundle", tweakBundle), ("Finderium.osax", osaxBundle)]
        let diskMismatch = pairs.contains { name, installed in
            guard let bundled = componentVersion(resources.appendingPathComponent("build/\(name)")) else { return false }
            return componentVersion(URL(fileURLWithPath: installed)) != bundled
        }
        if diskMismatch { return true }
        // Disk files can be current while Finder still has an older image in memory.
        guard injectionPid != nil,
              let bundled = componentVersion(resources.appendingPathComponent("build/Finderium.bundle")),
              let status = try? String(contentsOfFile: statusFile, encoding: .utf8) else { return false }
        let loaded = status.split(whereSeparator: { $0.isWhitespace }).first(where: { $0.hasPrefix("build=") })
        return loaded.map { String($0.dropFirst(6)) } != bundled
    }

    static var sipDisabled: Bool {
        guard let status = try? run("/usr/bin/csrutil", ["status"]) else { return false }
        return status.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces) == "System Integrity Protection status: disabled." }
    }

    static var injectionPid: String? {
        guard let text = try? String(contentsOfFile: statusFile, encoding: .utf8) else { return nil }
        for part in text.split(separator: " ") where part.hasPrefix("pid=") {
            let value = String(part.dropFirst(4))
            guard let pid = pid_t(value), pid > 0,
                  let application = NSRunningApplication(processIdentifier: pid),
                  application.bundleIdentifier == "com.apple.finder", !application.isTerminated,
                  let attributes = try? FileManager.default.attributesOfItem(atPath: statusFile),
                  let modified = attributes[.modificationDate] as? Date,
                  let launched = application.launchDate ?? processLaunchDate(pid), modified >= launched else { return nil }
            return value
        }
        return nil
    }

    private static func processLaunchDate(_ pid: pid_t) -> Date? {
        // Finder can report no NSRunningApplication.launchDate on this macOS.
        // Use the kernel start time to retain the stale-status/PID-reuse check.
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
    }

    static var statusText: String {
        var lines: [String] = []
        lines.append(sipDisabled ? L("SIP выключен") : L("SIP включён — инъекция не сработает"))
        lines.append(isInstalled ? L("Файлы установлены") : L("Не установлено"))
        if let pid = injectionPid {
            lines.append("\(L("Extension active in Finder")) (pid \(pid))")
        } else if isInstalled {
            lines.append(L("Твик найден, но не загружен"))
        }
        return lines.joined(separator: " · ")
    }

    /// Acknowledgement from the current Finder process, not just a stored preference.
    static var serviceAcknowledged: Bool? {
        guard injectionPid != nil,
              let text = try? String(contentsOfFile: statusFile, encoding: .utf8),
              let field = text.split(whereSeparator: { $0.isWhitespace }).first(where: { $0.hasPrefix("service=") })
        else { return nil }
        switch field {
        case "service=1": return true
        case "service=0": return false
        default: return nil
        }
    }

    static var pendingCutItemCount: Int {
        guard injectionPid != nil,
              let text = try? String(contentsOfFile: statusFile, encoding: .utf8),
              let field = text.split(whereSeparator: { $0.isWhitespace }).first(where: { $0.hasPrefix("cut=") }),
              let count = Int(field.dropFirst(4)), count >= 0 else { return 0 }
        return count
    }

    /// Sends the loading event off the UI thread; existing instances need only a preferences notification.
    static func activateInFinder(completion: @escaping (String?) -> Void = { _ in }) {
        DispatchQueue.global(qos: .userInitiated).async {
            let source = "tell application \"Finder\" to «event FINIinit»"
            var error: NSDictionary?
            let script = NSAppleScript(source: source)
            script?.executeAndReturnError(&error)
            let message = error.map { "Finder: \($0[NSAppleScript.errorBriefMessage] ?? L("Could not load the extension"))" }
                ?? (script == nil ? L("Не удалось создать команду запуска Finder") : nil)
            DispatchQueue.main.async { completion(message) }
        }
    }

    static func restartFinder() {
        _ = try? run("/usr/bin/killall", ["Finder"])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            _ = try? run("/usr/bin/open", ["-a", "Finder"])
        }
    }

    static func install(completion: @escaping (String?) -> Void) {
        runScript("install.sh", completion: completion)
    }

    static func uninstall(completion: @escaping (String?) -> Void) {
        runScript("uninstall.sh", completion: completion)
    }

    /// The scripts sit next to the source tree or in the app bundle.
    private static func scriptPath(_ name: String) -> String? {
        var candidates: [String] = []
        if let resource = Bundle.main.resourceURL?.appendingPathComponent("scripts/\(name)").path {
            candidates.append(resource)
        }
        if let executable = Bundle.main.executableURL?.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() {
            candidates.append(executable.appendingPathComponent("scripts/\(name)").path)
        }
        candidates.append(FileManager.default.currentDirectoryPath + "/scripts/\(name)")
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func runScript(_ name: String, completion: @escaping (String?) -> Void) {
        guard let path = scriptPath(name) else {
            completion("\(L("Script not found")): \(name)")
            return
        }
        let command = "/bin/bash '\(path.replacingOccurrences(of: "'", with: "'\\''"))'"
        var error: NSDictionary?
        let source = "do shell script \"\(command.replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        DispatchQueue.main.async {
            completion(error == nil ? nil : L("Установка отменена или прервана"))
        }
    }

    @discardableResult
    static func run(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self)
    }
}
