import AppKit
import CryptoKit
import Darwin
import FinderiumCore

/// Public stable releases; no token or private repository access is needed.
@MainActor
final class AppUpdater {
    static let shared = AppUpdater()
    static let changed = Notification.Name("com.finderium.updaterChanged")
    private static let preference = "automaticUpdates"
    private var timer: Timer?
    private var extensionOperation = false
    private var pendingDirectory: URL?
    private let session: URLSession
    private let confirmation: ((String) -> Bool)?
    private(set) var busy = false
    private(set) var message = "Ready to check for updates."
    private(set) var detail = ""
    init(session: URLSession = .shared, confirmation: ((String) -> Bool)? = nil) {
        self.session = session
        self.confirmation = confirmation
    }
    var automatic: Bool {
        get { FinderiumDefaults.defaults().bool(forKey: Self.preference) }
        set {
            FinderiumDefaults.defaults().set(newValue, forKey: Self.preference)
            if newValue { check() }
        }
    }

    private struct Release: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }
    private struct Asset: Decodable {
        let name: String
        let browser_download_url: URL
        let digest: String?
    }
    private struct UpdateError: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    func begin() {
        if automatic { check() }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in if self?.automatic == true { self?.check() } }
        }
    }
    private func report(_ key: String, detail: String = "") {
        message = key
        self.detail = detail
        NotificationCenter.default.post(name: Self.changed, object: self)
    }
    func beginExtensionOperation() -> Bool {
        guard !busy, !extensionOperation else { return false }
        extensionOperation = true
        return true
    }
    func endExtensionOperation() { extensionOperation = false }

    func check() {
        guard !busy else { return }
        guard !extensionOperation else { report("Extension installation is in progress."); return }
        busy = true
        report("Checking for updates…")
        Task {
            defer {
                busy = pendingDirectory != nil
                NotificationCenter.default.post(name: Self.changed, object: self)
            }
            do {
                var request = URLRequest(url: URL(string: "https://api.github.com/repos/prodject/Finderium/releases/latest")!)
                request.timeoutInterval = 30
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("Finderium/\(AppVersion.current)", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await session.data(for: request)
                guard let response = response as? HTTPURLResponse else { throw UpdateError(L("Invalid update response")) }
                if response.statusCode == 404 { report("No published releases yet."); return }
                guard response.statusCode == 200 else { throw UpdateError("GitHub HTTP \(response.statusCode)") }
                let release = try JSONDecoder().decode(Release.self, from: data)
                guard !release.draft, !release.prerelease,
                      AppVersion.normalized(release.tag_name) != nil else { throw UpdateError(L("Invalid release version")) }
                guard AppVersion.isNewer(release.tag_name, than: AppVersion.current) else {
                    report("Finderium is up to date."); return
                }
                guard let asset = release.assets.first(where: { Self.matchesAsset($0.name, version: release.tag_name) }),
                      asset.browser_download_url.scheme == "https",
                      asset.browser_download_url.host == "github.com",
                      asset.browser_download_url.path.hasPrefix("/prodject/Finderium/releases/download/"),
                      let digest = asset.digest, digest.hasPrefix("sha256:"), digest.count == 71 else {
                    throw UpdateError(L("Release must include a Finderium DMG with a SHA-256 digest"))
                }
                let version = AppVersion.normalized(release.tag_name)!
                report("Update available", detail: version)
                guard confirmation?(version) ?? confirmInstallation(version: version) else {
                    report("Update postponed.", detail: version)
                    return
                }
                report("Downloading update…", detail: release.tag_name)
                let (download, downloadResponse) = try await session.download(from: asset.browser_download_url)
                guard (downloadResponse as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError(L("Download failed")) }
                let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("Finderium-update-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                      attributes: [.posixPermissions: 0o700])
                let image = directory.appendingPathComponent("Finderium.dmg")
                try FileManager.default.moveItem(at: download, to: image)
                var handedOff = false
                defer { if !handedOff { try? FileManager.default.removeItem(at: directory) } }
                let candidate = try await Task.detached {
                    try Self.prepare(image: image, directory: directory, digest: digest, version: release.tag_name)
                }.value
                report("Installing update…", detail: release.tag_name)
                try scheduleReplacement(candidate: candidate, directory: directory)
                handedOff = true
                pendingDirectory = directory
                NSApp.terminate(nil) // The app delegate first waits for Finder to acknowledge service stop.
            } catch {
                report("Update failed", detail: error.localizedDescription)
            }
        }
    }

    private func confirmInstallation(version: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(format: L("A new version of Finderium %@ is available."), version)
        alert.informativeText = L("Would you like to install the update? Finderium will download it, replace the application, and restart.")
        alert.addButton(withTitle: L("Install update"))
        alert.addButton(withTitle: L("Later"))
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    func terminationCancelled() {
        guard let directory = pendingDirectory else { return }
        _ = FileManager.default.createFile(atPath: directory.appendingPathComponent("cancelled").path, contents: nil)
        pendingDirectory = nil
        busy = false
        report("Update postponed because Finderium could not stop its service.")
    }

    nonisolated private static func run(_ executable: String, _ arguments: [String]) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        let output = Pipe()
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = output
        let errorURL = FileManager.default.temporaryDirectory.appendingPathComponent("Finderium-command-\(UUID().uuidString).log")
        guard FileManager.default.createFile(atPath: errorURL.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw UpdateError(L("Could not create update log"))
        }
        let errors = try FileHandle(forWritingTo: errorURL)
        defer { try? errors.close(); try? FileManager.default.removeItem(at: errorURL) }
        task.standardError = errors
        try task.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw UpdateError("\(URL(fileURLWithPath: executable).lastPathComponent) (\(task.terminationStatus)): \((try? String(contentsOf: errorURL, encoding: .utf8)) ?? String(decoding: bytes, as: UTF8.self))") }
        return String(decoding: bytes, as: UTF8.self)
    }

    nonisolated private static func matchesAsset(_ name: String, version: String) -> Bool {
        guard let version = AppVersion.normalized(version) else { return false }
        return ["Finderium-v.\(version).dmg", "Finderium-v\(version).dmg", "Finderium-\(version).dmg"].contains(name)
    }

    nonisolated private static func prepare(image: URL, directory: URL, digest: String, version: String) throws -> URL {
        let handle = try FileHandle(forReadingFrom: image)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty { hash.update(data: chunk) }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard "sha256:\(actual)" == digest.lowercased() else { throw UpdateError(L("Update checksum mismatch")) }
        let mount = directory.appendingPathComponent("mount")
        let attachment = try run("/usr/bin/hdiutil", ["attach", image.path, "-readonly", "-nobrowse", "-noautoopen",
                                                       "-mountpoint", mount.path, "-plist"])
        // A successful attachment must always be detached, including validation failures.
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount.path]) }
        guard let data = attachment.data(using: .utf8),
              let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entities = info["system-entities"] as? [[String: Any]],
              entities.contains(where: { ($0["mount-point"] as? String) == mount.path }) else {
            throw UpdateError(L("Invalid update disk image"))
        }
        let source = mount.appendingPathComponent("Finderium.app")
        guard FileManager.default.fileExists(atPath: source.appendingPathComponent("Contents/Info.plist").path),
              source.resolvingSymlinksInPath().path == source.path else { throw UpdateError(L("Invalid update disk image")) }
        // Reject links escaping the application before copying from the read-only image.
        if let enumerator = FileManager.default.enumerator(at: source, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
            for case let url as URL in enumerator {
                guard url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(source.standardizedFileURL.path + "/") else {
                    throw UpdateError(L("Invalid update disk image"))
                }
            }
        } else { throw UpdateError(L("Invalid update disk image")) }
        let candidate = directory.appendingPathComponent("Finderium.app")
        _ = try run("/usr/bin/ditto", [source.path, candidate.path])
        guard let bundle = Bundle(url: candidate), bundle.bundleIdentifier == "com.finderium.app",
              let bundledVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              AppVersion.normalized(bundledVersion) == AppVersion.normalized(version),
              let minimum = bundle.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String,
              AppVersion.normalized(minimum) != nil,
              let executable = bundle.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw UpdateError(L("Update app identity or version mismatch"))
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        guard !AppVersion.isNewer(minimum, than: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)") else {
            throw UpdateError(L("This update requires a newer macOS version"))
        }
        _ = try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", candidate.path])
        for name in ["Finderium.bundle", "Finderium.osax"] {
            guard FileManager.default.fileExists(atPath: candidate.appendingPathComponent("Contents/Resources/build/\(name)/Contents/Info.plist").path) else {
                throw UpdateError(L("Update is missing its Finder extension"))
            }
        }
        return candidate
    }

    /// A separate process survives app termination. It stages on the destination volume,
    /// retains a rollback copy, and starts the new app as the logged-in user.
    private func scheduleReplacement(candidate: URL, directory: URL) throws {
        let destination = "/Applications/Finderium.app"
        let script = directory.appendingPathComponent("replace.sh")
        let log = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Finderium-update.log")
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: log.path) {
            guard FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw UpdateError(L("Could not create update log"))
            }
        }
        let source = #"""
        #!/bin/bash
        set -euo pipefail
        parent="$1"; source_app="$2"; destination="$3"; user_id="$4"; work="$5"; log="$6"; resume_service="$7"; resume_login="$8"
        exec >>"$log" 2>&1
        trap 'rm -rf "$work"' EXIT
        for ((i=0;i<60;i++)); do
            if [[ -e "$work/cancelled" ]]; then echo "Finderium cancelled the update"; exit 1; fi
            if ! kill -0 "$parent" 2>/dev/null; then break; fi
            sleep 1
        done
        if [[ -e "$work/cancelled" ]]; then exit 1; fi
        if kill -0 "$parent" 2>/dev/null; then echo "Finderium did not exit; update cancelled"; exit 1; fi
        stage="${destination}.new-$$"
        backup="${destination}.previous-$$"
        rollback() {
            rm -rf "$stage"
            if [[ -d "$backup" ]]; then rm -rf "$destination"; mv "$backup" "$destination"; fi
            if [[ -d "$destination" ]]; then launch || true; fi
        }
        launch() {
            args=(--settings)
            if [[ "$resume_service" == 1 ]]; then args+=(--resume-service); fi
            if [[ "$resume_login" == 1 ]]; then args+=(--resume-login); fi
            if [[ "$(id -u)" == 0 ]]; then /bin/launchctl asuser "$user_id" /usr/bin/sudo -u "#$user_id" /usr/bin/open -n "$destination" --args "${args[@]}"
            else /usr/bin/open -n "$destination" --args "${args[@]}"; fi
        }
        trap rollback ERR
        /usr/bin/ditto "$source_app" "$stage"
        /usr/bin/codesign --verify --deep --strict "$stage"
        if [[ "$(id -u)" == 0 ]]; then /usr/sbin/chown -R "$user_id":staff "$stage"; fi
        if [[ -e "$destination" ]]; then mv "$destination" "$backup"; fi
        mv "$stage" "$destination"
        launch
        trap - ERR
        rm -rf "$backup" || true
        """#
        try source.write(to: script, atomically: true, encoding: .utf8)
        let arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier), candidate.path,
                         destination, String(getuid()), directory.path, log.path, FinderiumDefaults.flag(FinderiumDefaults.service) ? "1" : "0",
                         LoginItem.enabled ? "1" : "0"]
        if FileManager.default.isWritableFile(atPath: "/Applications") &&
            (!FileManager.default.fileExists(atPath: destination) || FileManager.default.isWritableFile(atPath: destination)) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        } else {
            let quote: (String) -> String = { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            let command = "/usr/bin/nohup /bin/bash " + arguments.map(quote).joined(separator: " ") + " </dev/null >/dev/null 2>&1 &"
            let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            var error: NSDictionary?
            guard let authorization = NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges") else { throw UpdateError(L("Installation was cancelled or failed")) }
            authorization.executeAndReturnError(&error)
            if error != nil { throw UpdateError(L("Installation was cancelled or failed")) }
        }
    }
}
