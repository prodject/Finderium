import AppKit
import Darwin
import FinderiumCore

/// Gate application startup before creating menus, starting updates or loading Finder code.
enum StartupRequirements {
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
            guard !sipDisabled || !validationDisabled || reboot else { return true }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("Finderium cannot start yet")
            var issues: [String] = []
            if !sipDisabled { issues.append(L("SIP is enabled or its status could not be verified. Disable SIP in macOS Recovery, then restart your Mac.")) }
            if !validationDisabled { issues.append(L("Library Validation is enabled or its status could not be verified.")) }
            if reboot { issues.append(L("Library Validation settings changed after startup. Restart your Mac before opening Finderium.")) }
            issues.append(L("These changes reduce macOS security. Finderium will remain blocked until the requirements are satisfied."))
            alert.informativeText = issues.joined(separator: "\n\n")
            // SIP must be changed in Recovery. Never imply that an app can switch it off.
            let canDisableValidation = sipDisabled && !validationDisabled
            alert.addButton(withTitle: canDisableValidation ? L("Disable Library Validation…") : L("Setup instructions"))
            alert.addButton(withTitle: L("Check again"))
            alert.addButton(withTitle: L("Quit"))
            NSApp.activate(ignoringOtherApps: true)
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                if canDisableValidation { disableLibraryValidation() }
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
        var error: NSDictionary?
        guard let script = NSAppleScript(source: "do shell script \"\(command)\" with administrator privileges") else { return }
        script.executeAndReturnError(&error)
        if let error {
            let alert = NSAlert()
            alert.messageText = L("Could not change Library Validation")
            alert.informativeText = error[NSAppleScript.errorMessage] as? String ?? L("Installation was cancelled or failed")
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }
}
