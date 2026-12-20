import AppKit

func L(_ value: String) -> String { value }
enum FinderiumDefaults {
    static let service = "serviceEnabled"
    static var requested = true
    static func flag(_ key: String) -> Bool { requested }
    static func defaults() -> UserDefaults { .standard }
}
enum LoginItem { static let enabled = false }

final class UpdateProtocol: URLProtocol {
    static var tag = "v9.0.0"
    static var downloads = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        if url.host == "api.github.com" {
            let version = AppVersion.normalized(Self.tag) ?? "invalid"
            let release: [String: Any] = ["tag_name": Self.tag, "draft": false, "prerelease": false, "assets": [
                ["name": "Finderium-\(version).dmg", "browser_download_url": "https://github.com/prodject/Finderium/releases/download/\(Self.tag)/Finderium-\(version).dmg", "digest": "sha256:" + String(repeating: "a", count: 64)]
            ]]
            let bytes = try! JSONSerialization.data(withJSONObject: release)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes)
            client?.urlProtocolDidFinishLoading(self)
        } else {
            Self.downloads += 1
            // Stop before receiving a DMG: no app replacement or system changes.
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
        }
    }
    override func stopLoading() {}
}

@main
struct UpdateConfirmationTests {
    @MainActor static func wait(_ updater: AppUpdater) async {
        for _ in 0..<500 {
            if !updater.busy { return }
            try! await Task.sleep(nanoseconds: 10_000_000)
        }
        fatalError("Updater did not finish")
    }
    @MainActor static func main() async {
        var argc = Int32(2)
        var argumentData = withUnsafeBytes(of: &argc) { Data($0) }
        argumentData.append(Data("/Applications/Finderium.app/Contents/MacOS/Finderium\0\0Finderium\0--settings\0SECRET=--update-progress\0".utf8))
        precondition(AppProcessRole.arguments(in: argumentData) == ["Finderium", "--settings"], "Role detection read environment variables as arguments")
        precondition(!AppProcessRole.isUpdateProgressProcess(ProcessInfo.processInfo.processIdentifier))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UpdateProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var prompts = 0
        let later = AppUpdater(session: session, showsProgress: false, confirmation: { version in
            precondition(version == "9.0.0")
            prompts += 1
            precondition(UpdateProtocol.downloads == 0)
            return false
        })
        later.check(); later.check()
        await wait(later)
        precondition(prompts == 1 && UpdateProtocol.downloads == 0)
        precondition(later.message == "Update postponed.")
        later.check(); await wait(later)
        precondition(prompts == 2 && UpdateProtocol.downloads == 0)

        let install = AppUpdater(session: session, showsProgress: false, confirmation: { _ in
            precondition(UpdateProtocol.downloads == 0)
            return true
        })
        install.check(); await wait(install)
        precondition(UpdateProtocol.downloads == 1)
        precondition(install.message == "Update failed") // fixture intentionally cancels download

        UpdateProtocol.tag = "Release-1.34.1"
        let current = AppUpdater(session: session, showsProgress: false, confirmation: { _ in fatalError("Prompted for installed version") })
        current.check(); await wait(current)
        precondition(current.message == "Finderium is up to date.")
        precondition(UpdateProtocol.downloads == 1)
        for tag in ["1.34.1", "v1.34.1", "Release-1.34.1", "Release-v1.34.1"] {
            precondition(AppVersion.normalized(tag) == "1.34.1")
            precondition(!AppVersion.isNewer(tag, than: "1.34.1"))
        }
        precondition(AppVersion.isNewer("Release-1.34.2", than: "1.34.1"))
        for tag in ["Release-", "Release-1.34.1-beta", "garbage1.34.1", "1..34"] {
            precondition(AppVersion.normalized(tag) == nil)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let candidate = directory.appendingPathComponent("Finderium.app")
        var events: [String] = []
        var acknowledgement: ((Bool) -> Void)?
        let restart = AppUpdater(session: session, showsProgress: false, replacement: { _, _, resume in
            precondition(!FinderiumDefaults.requested && resume, "Service resume preference was lost during shutdown")
            events.append("replace")
        }, termination: { events.append("quit") })
        restart.prepareForRestart = { done in events.append("stop"); acknowledgement = done }
        let installation = Task { try await restart.installPreparedUpdate(candidate: candidate, directory: directory) }
        for _ in 0..<500 where acknowledgement == nil { await Task.yield() }
        precondition(acknowledgement != nil, "Updater did not initiate service shutdown")
        precondition(events == ["stop"], "Replacement or termination started before service acknowledgement")
        FinderiumDefaults.requested = false
        acknowledgement?(true)
        try! await installation.value
        precondition(events == ["stop", "replace", "quit"], "Update did not request automatic app termination")
        var cancelled = false
        let failedStop = AppUpdater(session: session, showsProgress: false, replacement: { _, _, _ in
            fatalError("Replaced the app without stopping its service")
        }, termination: { fatalError("Quit without stopping its service") })
        failedStop.prepareForRestart = { $0(false) }
        failedStop.restartPreparationCancelled = { cancelled = true }
        do {
            try await failedStop.installPreparedUpdate(candidate: candidate, directory: directory)
            fatalError("Failed stop was accepted")
        } catch { precondition(cancelled) }
        print("PASS: update stops the service, preserves resume intent, schedules replacement and quits automatically; stop failure leaves app open")
        print("PASS: Later downloads nothing; Install starts download only after consent; duplicate checks, retry and current version; no real network or installation")
    }
}
