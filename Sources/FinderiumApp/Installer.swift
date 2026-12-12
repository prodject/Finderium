import AppKit
import Foundation

enum Installer {
    static let tweakBundle = "/Library/Application Support/Finderium/Finderium.bundle"
    static let osaxBundle = "/Library/ScriptingAdditions/Finderium.osax"
    static let statusFile = "/tmp/finderium.status"

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: tweakBundle)
            && FileManager.default.fileExists(atPath: osaxBundle)
    }

    static var sipDisabled: Bool {
        (try? run("/usr/bin/csrutil", ["status"]))?.contains("disabled") ?? false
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
                  let launched = application.launchDate, modified >= launched else { return nil }
            return value
        }
        return nil
    }

    static var statusText: String {
        var lines: [String] = []
        lines.append(sipDisabled ? "SIP выключен" : "SIP включён — инъекция не сработает")
        lines.append(isInstalled ? "Файлы установлены" : "Не установлено")
        if let pid = injectionPid {
            lines.append("Твик активен в Finder (pid \(pid))")
        } else if isInstalled {
            lines.append("Твик найден, но не загружен")
        }
        return lines.joined(separator: " · ")
    }

    /// Sends the event that makes Finder load the scripting addition.
    static func activateInFinder() {
        let source = "tell application \"Finder\" to «event FINIinit»"
        if let script = NSAppleScript(source: source) {
            var error: NSDictionary?
            script.executeAndReturnError(&error)
            if let error {
                NSLog("Finderium activation failed: %@", error)
            }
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
        if let resource = Bundle.main.resourceURL?.appendingPathComponent(name).path {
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
            completion("Скрипт \(name) не найден")
            return
        }
        let command = "/bin/bash '\(path.replacingOccurrences(of: "'", with: "'\\''"))'"
        var error: NSDictionary?
        let source = "do shell script \"\(command.replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        DispatchQueue.main.async {
            completion(error == nil ? nil : "Установка отменена или прервана")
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
