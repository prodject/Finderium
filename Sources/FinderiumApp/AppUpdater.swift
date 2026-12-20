import AppKit
import CryptoKit
import Darwin
import FinderiumCore

private final class UpdateDownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let update: @Sendable (Int64, Int64) -> Void
    init(update: @escaping @Sendable (Int64, Int64) -> Void) { self.update = update }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        update(totalBytesWritten, totalBytesExpectedToWrite)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

/// Public stable releases; no token or private repository access is needed.
@MainActor
final class AppUpdater {
    static let shared = AppUpdater()
    static let changed = Notification.Name("com.finderium.updaterChanged")
    private static let preference = "automaticUpdates"
    private var timer: Timer?
    private var extensionOperation = false
    private var pendingDirectory: URL?
    private var monitorStatus: URL?
    private var operation: Task<Void, Never>?
    private var progressWindow: UpdateProgressWindowController?
    private var progressVersion = ""
    private let showsProgress: Bool
    var prepareForRestart: ((@escaping (Bool) -> Void) -> Void)?
    var restartPreparationCancelled: (() -> Void)?
    private let replacementScheduler: ((URL, URL, Bool) throws -> Void)?
    private let requestTermination: @MainActor () -> Void
    private let session: URLSession
    private let confirmation: ((String) -> Bool)?
    private(set) var busy = false
    private(set) var message = "Ready to check for updates."
    private(set) var detail = ""
    init(session: URLSession = .shared, showsProgress: Bool = true,
         replacement: ((URL, URL, Bool) throws -> Void)? = nil,
         termination: @escaping @MainActor () -> Void = { NSApp.terminate(nil) },
         confirmation: ((String) -> Bool)? = nil) {
        self.session = session
        self.showsProgress = showsProgress
        self.replacementScheduler = replacement
        self.requestTermination = termination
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
    private func report(_ key: String, detail: String = "", fraction: Double? = nil) {
        message = key
        self.detail = detail
        progressWindow?.update(version: progressVersion, message: key, detail: detail, fraction: fraction,
            action: key == "Downloading update…" ? "Cancel" : key == "Update failed" ? "Close" : nil)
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
        operation = Task { [self] in
            defer {
                operation = nil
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
                progressVersion = version
                lastDownloadPercent = nil
                if showsProgress {
                    progressWindow = UpdateProgressWindowController()
                    progressWindow?.onAction = { [weak self] in
                        guard let self else { return }
                        if self.busy { self.operation?.cancel() }
                        else { self.progressWindow?.close(); self.progressWindow = nil }
                    }
                }
                report("Downloading update…", detail: release.tag_name)
                progressWindow?.present()
                let observer = UpdateDownloadProgress { [weak self] received, expected in
                    Task { @MainActor in self?.downloadProgress(received: received, expected: expected) }
                }
                let (download, downloadResponse) = try await session.download(from: asset.browser_download_url, delegate: observer)
                guard (downloadResponse as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError(L("Download failed")) }
                let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("Finderium-update-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                      attributes: [.posixPermissions: 0o700])
                let image = directory.appendingPathComponent("Finderium.dmg")
                try FileManager.default.moveItem(at: download, to: image)
                var handedOff = false
                defer { if !handedOff { try? FileManager.default.removeItem(at: directory) } }
                report("Verifying update…")
                let candidate = try await Task.detached {
                    try Self.prepare(image: image, directory: directory, digest: digest, version: release.tag_name) { [weak self] phase in
                        Task { @MainActor in
                            guard let self, ["Verifying update…", "Opening update disk image…", "Preparing update…", "Verifying application…"].contains(self.message) else { return }
                            self.report(phase)
                        }
                    }
                }.value
                try Task.checkCancellation()
                try await installPreparedUpdate(candidate: candidate, directory: directory)
                handedOff = true
            } catch {
                if Task.isCancelled {
                    progressWindow?.close()
                    progressWindow = nil
                    report("Update cancelled.")
                } else { report("Update failed", detail: error.localizedDescription) }
            }
        }
    }

    func installPreparedUpdate(candidate: URL, directory: URL) async throws {
        var handedOff = false
        defer { if !handedOff { restartPreparationCancelled?() } }
        // Stop while the normal event loop is still running. Asking AppKit to
        // terminate first can strand the asynchronous stop/reply handshake.
        let resumeService = FinderiumDefaults.flag(FinderiumDefaults.service)
        report("Waiting for Finderium to stop…")
        guard let prepareForRestart else { throw UpdateError(L("Could not stop Finderium for the update.")) }
        let stopped = await withCheckedContinuation { continuation in
            prepareForRestart { continuation.resume(returning: $0) }
        }
        guard stopped else { throw UpdateError(L("Could not stop Finderium for the update.")) }
        report("Installing update…")
        if let replacementScheduler { try replacementScheduler(candidate, directory, resumeService) }
        else { try scheduleReplacement(candidate: candidate, directory: directory, resumeService: resumeService) }
        pendingDirectory = directory
        progressWindow?.close()
        progressWindow = nil
        handedOff = true
        requestTermination()
    }

    private var lastDownloadPercent: Int?
    private func downloadProgress(received: Int64, expected: Int64) {
        guard busy, message == "Downloading update…" else { return }
        let fraction = expected > 0 ? min(1, max(0, Double(received) / Double(expected))) : nil
        let percent = fraction.map { Int($0 * 100) }
        if let percent, percent == lastDownloadPercent { return }
        lastDownloadPercent = percent
        let bytes = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
        let detail = expected > 0 ? "\(percent!)% · \(bytes) / \(ByteCountFormatter.string(fromByteCount: expected, countStyle: .file))" : bytes
        report("Downloading update…", detail: detail, fraction: fraction)
    }

    private func confirmInstallation(version: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L("Would you like to install the update?")
        alert.informativeText = L("The update will be downloaded and installed, then the application will restart.")
        alert.addButton(withTitle: L("Install update"))
        alert.addButton(withTitle: L("Later"))
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    func terminationCancelled() {
        guard let directory = pendingDirectory else { return }
        _ = FileManager.default.createFile(atPath: directory.appendingPathComponent("cancelled").path, contents: nil)
        try? "cancelled".write(to: monitorStatus ?? directory.appendingPathComponent("progress"), atomically: true, encoding: .utf8)
        monitorStatus = nil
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

    nonisolated static func prepare(image: URL, directory: URL, digest: String, version: String,
                                   progress: @Sendable (String) -> Void = { _ in }) throws -> URL {
        let handle = try FileHandle(forReadingFrom: image)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty { hash.update(data: chunk) }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard "sha256:\(actual)" == digest.lowercased() else { throw UpdateError(L("Update checksum mismatch")) }
        progress("Opening update disk image…")
        let mount = directory.appendingPathComponent("mount")
        let attachment = try run("/usr/bin/hdiutil", ["attach", image.path, "-readonly", "-nobrowse", "-noautoopen",
                                                       "-mountpoint", mount.path, "-plist"])
        // A successful attachment must always be detached, including validation failures.
        defer {
            let path = (try? canonicalPath(mount.path)) ?? mount.path
            do { _ = try run("/usr/bin/hdiutil", ["detach", path]) }
            catch {
                // Validation can leave Foundation's directory reader alive
                // until its autorelease pool drains. This is our private,
                // read-only mount; no application is ever launched from it.
                do { _ = try run("/usr/bin/hdiutil", ["detach", path, "-force"]) }
                catch { NSLog("[Finderium] Could not detach update image: %@", error.localizedDescription) }
            }
        }
        guard let data = attachment.data(using: .utf8),
              let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entities = info["system-entities"] as? [[String: Any]],
              entities.contains(where: {
                  guard let path = $0["mount-point"] as? String else { return false }
                  guard let reported = try? canonicalPath(path), let requested = try? canonicalPath(mount.path) else { return false }
                  return reported == requested
              }) else {
            throw UpdateError(L("Invalid update disk image"))
        }
        let source = mount.appendingPathComponent("Finderium.app")
        let sourcePath = try canonicalPath(source.path)
        guard FileManager.default.fileExists(atPath: source.appendingPathComponent("Contents/Info.plist").path),
              sourcePath == (try canonicalPath(mount.path)) + "/Finderium.app" else { throw UpdateError(L("Invalid update disk image")) }
        // Reject links escaping the application before copying from the read-only image.
        if let enumerator = FileManager.default.enumerator(at: source, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
            for case let url as URL in enumerator {
                guard try canonicalPath(url.path).hasPrefix(sourcePath + "/") else {
                    throw UpdateError(L("Invalid update disk image"))
                }
            }
        } else { throw UpdateError(L("Invalid update disk image")) }
        progress("Preparing update…")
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
        progress("Verifying application…")
        _ = try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", candidate.path])
        for name in ["Finderium.bundle", "Finderium.osax"] {
            guard FileManager.default.fileExists(atPath: candidate.appendingPathComponent("Contents/Resources/build/\(name)/Contents/Info.plist").path) else {
                throw UpdateError(L("Update is missing its Finder extension"))
            }
        }
        return candidate
    }

    /// Foundation and hdiutil can spell the same location as /var or /private/var.
    /// Resolve existing paths through the filesystem before comparing boundaries.
    nonisolated private static func canonicalPath(_ path: String) throws -> String {
        guard let resolved = realpath(path, nil) else { throw UpdateError(L("Invalid update disk image")) }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// A separate process survives app termination. It stages on the destination volume,
    /// retains a rollback copy, and starts the new app as the logged-in user.
    private func scheduleReplacement(candidate: URL, directory: URL, resumeService: Bool) throws {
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
        parent="$1"; source_app="$2"; destination="$3"; user_id="$4"; work="$5"; log="$6"; resume_service="$7"; resume_login="$8"; progress_file="$9"
        exec >>"$log" 2>&1
        report() { printf '%s' "$1" > "$progress_file"; }
        trap 'rm -rf "$work"' EXIT
        for ((i=0;i<60;i++)); do
            if [[ -e "$work/cancelled" ]]; then report cancelled; echo "Finderium cancelled the update"; exit 1; fi
            if ! kill -0 "$parent" 2>/dev/null; then break; fi
            sleep 1
        done
        if [[ -e "$work/cancelled" ]]; then report cancelled; exit 1; fi
        if kill -0 "$parent" 2>/dev/null; then report failed; echo "Finderium did not exit; update cancelled"; exit 1; fi
        stage="${destination}.new-$$"
        backup="${destination}.previous-$$"
        rollback() {
            report failed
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
        report copying
        /usr/bin/ditto "$source_app" "$stage"
        report verifying
        /usr/bin/codesign --verify --deep --strict "$stage"
        if [[ "$(id -u)" == 0 ]]; then /usr/sbin/chown -R "$user_id":staff "$stage"; fi
        if [[ -e "$destination" ]]; then mv "$destination" "$backup"; fi
        mv "$stage" "$destination"
        report restarting
        launch
        trap - ERR
        rm -rf "$backup" || true
        report complete
        """#
        try source.write(to: script, atomically: true, encoding: .utf8)
        let progressFile = FileManager.default.temporaryDirectory.appendingPathComponent("Finderium-update-progress-\(UUID().uuidString)")
        guard let helper = Bundle.main.url(forResource: "FinderiumUpdate", withExtension: "app"),
              let executable = Bundle(url: helper)?.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw UpdateError(L("Update progress helper is missing. Reinstall Finderium."))
        }
        guard FileManager.default.createFile(atPath: progressFile.path, contents: Data("waiting".utf8), attributes: [.posixPermissions: 0o600]) else {
            throw UpdateError(L("Could not create update log"))
        }
        let monitor = Process()
        monitor.executableURL = executable
        monitor.arguments = ["--update-progress", progressFile.path, progressVersion, String(ProcessInfo.processInfo.processIdentifier)]
        monitor.standardInput = FileHandle.nullDevice
        monitor.standardOutput = FileHandle.nullDevice
        monitor.standardError = FileHandle.nullDevice
        do { try monitor.run() }
        catch { try? FileManager.default.removeItem(at: progressFile); throw error }
        monitorStatus = progressFile
        var scheduled = false
        defer { if !scheduled { try? "failed".write(to: progressFile, atomically: true, encoding: .utf8) } }
        let arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier), candidate.path,
                         destination, String(getuid()), directory.path, log.path, resumeService ? "1" : "0",
                         LoginItem.enabled ? "1" : "0", progressFile.path]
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
        scheduled = true
    }
}
