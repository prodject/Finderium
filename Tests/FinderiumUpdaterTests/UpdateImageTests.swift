import AppKit
import CryptoKit

func L(_ value: String) -> String { value }
enum FinderiumDefaults {
    static let service = "serviceEnabled"
    static func flag(_ key: String) -> Bool { true }
    static func defaults() -> UserDefaults { .standard }
}
enum LoginItem { static let enabled = false }

@main
struct UpdateImageTests {
    static let fm = FileManager.default

    static func run(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0, "Command failed: \(path)")
    }

    static func digest(_ image: URL) throws -> String {
        "sha256:" + SHA256.hash(data: try Data(contentsOf: image)).map { String(format: "%02x", $0) }.joined()
    }

    static func directory(_ root: URL) throws -> URL {
        let url = root.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    static func rejected(_ image: URL, root: URL, digest: String, version: String, reason: String) throws {
        let work = try directory(root)
        do {
            _ = try AppUpdater.prepare(image: image, directory: work, digest: digest, version: version)
            preconditionFailure("Accepted invalid update: \(reason)")
        } catch { precondition(error.localizedDescription.contains(reason), error.localizedDescription) }
        precondition(!fm.fileExists(atPath: work.appendingPathComponent("mount/Finderium.app").path), "Image left mounted after failure")
    }

    static func main() throws {
        let root = fm.temporaryDirectory.appendingPathComponent("Finderium-image-tests-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        if CommandLine.arguments.count == 4 {
            let release = URL(fileURLWithPath: CommandLine.arguments[1])
            _ = try AppUpdater.prepare(image: release, directory: directory(root), digest: CommandLine.arguments[2], version: CommandLine.arguments[3])
            print("PASS: published release DMG accepted without installing or launching it")
            if ProcessInfo.processInfo.environment["FINDERIUM_TEST_EXISTING_IMAGE_ONLY"] == "1" { return }
        }
        let payload = try directory(root)
        let app = payload.appendingPathComponent("Finderium.app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        let info: [String: String] = ["CFBundleIdentifier": "com.finderium.app", "CFBundleExecutable": "Finderium",
            "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "9.0.0", "CFBundleVersion": "1",
            "LSMinimumSystemVersion": "10.15"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let code = root.appendingPathComponent("main.c")
        try "int main(void) { return 0; }".write(to: code, atomically: true, encoding: .utf8)
        try run("/usr/bin/xcrun", ["clang", code.path, "-o", macOS.appendingPathComponent("Finderium").path])
        for component in ["Finderium.bundle", "Finderium.osax"] {
            let contents = app.appendingPathComponent("Contents/Resources/build/\(component)/Contents")
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            try Data("<plist version=\"1.0\"><dict/></plist>".utf8).write(to: contents.appendingPathComponent("Info.plist"))
        }
        try run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        let image = root.appendingPathComponent("update.dmg")
        try run("/usr/bin/hdiutil", ["create", "-quiet", "-srcfolder", payload.path, "-format", "UDZO", image.path])
        let checksum = try digest(image)
        let work = try directory(root)
        let candidate = try AppUpdater.prepare(image: image, directory: work, digest: checksum, version: "Release-9.0.0")
        precondition(fm.fileExists(atPath: candidate.appendingPathComponent("Contents/MacOS/Finderium").path))
        precondition(!fm.fileExists(atPath: work.appendingPathComponent("mount/Finderium.app").path), "Image left mounted after success")
        try rejected(image, root: root, digest: "sha256:" + String(repeating: "0", count: 64), version: "9.0.0", reason: "checksum mismatch")
        try rejected(image, root: root, digest: checksum, version: "9.0.1", reason: "identity or version mismatch")
        let escape = app.appendingPathComponent("Contents/escape")
        try fm.createSymbolicLink(at: escape, withDestinationURL: URL(fileURLWithPath: "/etc/passwd"))
        let unsafe = root.appendingPathComponent("unsafe.dmg")
        try run("/usr/bin/hdiutil", ["create", "-quiet", "-srcfolder", payload.path, "-format", "UDZO", unsafe.path])
        try rejected(unsafe, root: root, digest: digest(unsafe), version: "9.0.0", reason: "Invalid update disk image")
        print("PASS: valid DMG via /var alias, checksum/version rejection, escaping symlink rejection, mount cleanup; no installation")
    }
}
