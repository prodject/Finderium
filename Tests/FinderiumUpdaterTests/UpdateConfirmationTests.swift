import AppKit

func L(_ value: String) -> String { value }
enum FinderiumDefaults {
    static let service = "serviceEnabled"
    static func flag(_ key: String) -> Bool { true }
    static func defaults() -> UserDefaults { .standard }
}
enum LoginItem { static let enabled = false }
enum AppVersion {
    static let current = "1.34"
    static func normalized(_ value: String) -> String? {
        let text = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.count <= 4 && parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy({ $0.isASCII && $0.isNumber }) }) ? text : nil
    }
    static func isNewer(_ candidate: String, than installed: String) -> Bool {
        guard let a = normalized(candidate), let b = normalized(installed) else { return false }
        return a.compare(b, options: .numeric) == .orderedDescending
    }
}

final class UpdateProtocol: URLProtocol {
    static var tag = "v9.0.0"
    static var downloads = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        if url.host == "api.github.com" {
            let version = String(Self.tag.dropFirst())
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
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UpdateProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var prompts = 0
        let later = AppUpdater(session: session) { version in
            precondition(version == "9.0.0")
            prompts += 1
            precondition(UpdateProtocol.downloads == 0)
            return false
        }
        later.check(); later.check()
        await wait(later)
        precondition(prompts == 1 && UpdateProtocol.downloads == 0)
        precondition(later.message == "Update postponed.")
        later.check(); await wait(later)
        precondition(prompts == 2 && UpdateProtocol.downloads == 0)

        let install = AppUpdater(session: session) { _ in
            precondition(UpdateProtocol.downloads == 0)
            return true
        }
        install.check(); await wait(install)
        precondition(UpdateProtocol.downloads == 1)
        precondition(install.message == "Update failed") // fixture intentionally cancels download

        UpdateProtocol.tag = "v1.34"
        let current = AppUpdater(session: session) { _ in fatalError("Prompted for installed version") }
        current.check(); await wait(current)
        precondition(current.message == "Finderium is up to date.")
        precondition(UpdateProtocol.downloads == 1)
        print("PASS: Later downloads nothing; Install starts download only after consent; duplicate checks, retry and current version; no real network or installation")
    }
}
