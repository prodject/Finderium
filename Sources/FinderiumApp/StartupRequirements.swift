import AppKit
import Darwin
import FinderiumCore

/// Gate application startup before creating menus, starting updates or loading Finder code.
enum StartupRequirements {
    private static let requiredBootArgument = "-arm64e_preview_abi"

    private static func containsBootArgument(_ value: String) -> Bool {
        value.split(whereSeparator: { $0.isWhitespace }).contains(Substring(requiredBootArgument))
    }

    private static var bootArgumentActive: Bool {
        var size = 0
        guard sysctlbyname("kern.bootargs", nil, &size, nil, 0) == 0, size > 0 else { return false }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootargs", &bytes, &size, nil, 0) == 0 else { return false }
        return containsBootArgument(String(cString: bytes))
    }

    private static var savedBootArguments: String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/nvram")
        process.arguments = ["-x", "-p"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        guard let value = plist["boot-args"] else { return "" }
        if let value = value as? String { return value }
        if let value = value as? Data { return String(data: value, encoding: .utf8) }
        return nil
    }
    private static let libraryPreference = URL(fileURLWithPath:
        "/Library/Preferences/com.apple.security.libraryvalidation.plist")

    private static var libraryValidationDisabled: Bool {
        guard let data = try? Data(contentsOf: libraryPreference),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let value = plist["DisableLibraryValidation"] as? NSNumber,
              CFGetTypeID(value) == CFBooleanGetTypeID() else { return false }
        return value.boolValue
    }

    private static var restartRequired: Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: libraryPreference.path),
              let modified = attributes[.modificationDate] as? Date else { return false }
        var bootTime = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &bootTime, &size, nil, 0) == 0 else { return true }
        let boot = Date(timeIntervalSince1970: Double(bootTime.tv_sec) + Double(bootTime.tv_usec) / 1_000_000)
        return modified > boot
    }

    static func allowLaunch() -> Bool {
        while true {
            let sipDisabled = Installer.sipDisabled
            let validationDisabled = libraryValidationDisabled
            let reboot = validationDisabled && restartRequired
            let bootActive = bootArgumentActive
            let bootSaved = savedBootArguments.map(containsBootArgument) ?? false
            guard !sipDisabled || !validationDisabled || reboot || !bootActive else { return true }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("Finderium cannot start yet")
            var issues: [String] = []
            if !sipDisabled { issues.append(L("SIP is enabled or its status could not be verified. Disable SIP in macOS Recovery, then restart your Mac.")) }
            if !validationDisabled { issues.append(L("Library Validation is enabled or its status could not be verified.")) }
            if reboot { issues.append(L("Library Validation settings changed after startup. Restart your Mac before opening Finderium.")) }
            if !bootActive {
                issues.append(L(bootSaved ? "The boot argument is saved. Restart your Mac to activate it." :
                    "The required boot argument -arm64e_preview_abi is not active. Add it, then restart your Mac."))
            }
            issues.append(L("These changes reduce macOS security. Finderium will remain blocked until the requirements are satisfied."))
            alert.informativeText = issues.joined(separator: "\n\n")
            // SIP must be changed in Recovery. Never imply that an app can switch it off.
            let canDisableValidation = sipDisabled && !validationDisabled
            let canAddBootArgument = sipDisabled && !bootActive && !bootSaved
            alert.addButton(withTitle: canDisableValidation ? L("Disable Library Validation…") :
                canAddBootArgument ? L("Add boot argument…") : L("Setup instructions"))
            alert.addButton(withTitle: L("Check again"))
            alert.addButton(withTitle: L("Quit"))
            NSApp.activate(ignoringOtherApps: true)
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                if canDisableValidation { disableLibraryValidation() }
                else if canAddBootArgument { addBootArgument() }
                else {
                    let link = sipDisabled ? "https://totalfinder.binaryage.com/sip" :
                        "https://developer.apple.com/documentation/security/disabling-and-enabling-system-integrity-protection"
                    NSWorkspace.shared.open(URL(string: link)!)
                }
            case .alertSecondButtonReturn: continue
            default: return false
            }
        }
    }

    private static func disableLibraryValidation() {
        // Explicit action in the blocking dialog, followed by macOS administrator authorization.
        let command = "/usr/bin/defaults write /Library/Preferences/com.apple.security.libraryvalidation.plist DisableLibraryValidation -bool true"
        runAdministratorCommand(command, failureTitle: "Could not change Library Validation")
    }

    private static func addBootArgument() {
        // Never replace an unreadable NVRAM value or discard other boot options.
        guard let current = savedBootArguments else {
            let alert = NSAlert()
            alert.messageText = L("Could not read boot arguments. No changes were made.")
            alert.runModal()
            return
        }
        guard !containsBootArgument(current) else { return }
        let updated = current + (current.isEmpty || current.last?.isWhitespace == true ? "" : " ") + requiredBootArgument
        let argument = "boot-args=" + updated
        let quoted = "'" + argument.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
        runAdministratorCommand("/usr/sbin/nvram " + quoted, failureTitle: "Could not add boot argument")
    }

    private static func runAdministratorCommand(_ command: String, failureTitle: String) {
        var error: NSDictionary?
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
        guard let script = NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges") else { return }
        script.executeAndReturnError(&error)
        if let error {
            let alert = NSAlert()
            alert.messageText = L(failureTitle)
            alert.informativeText = error[NSAppleScript.errorMessage] as? String ?? L("Installation was cancelled or failed")
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }
}
