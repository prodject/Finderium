import AppKit

func L(_ value: String) -> String { value }

@main
struct UpdateProgressTests {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        precondition(CommandLine.arguments.count == 2)
        let icon = NSImage(contentsOfFile: CommandLine.arguments[1])!
        let controller = UpdateProgressWindowController(appIcon: icon)
        defer { controller.close() }
        controller.update(version: "1.37", message: "Downloading update…", detail: "35% · 2.1 MB / 6 MB", fraction: 0.35, action: "Cancel")
        let window = controller.window!
        precondition(window.contentView is NSGlassEffectView, "Update window lost Liquid Glass")
        precondition(!window.isOpaque && window.backgroundColor == .clear)
        precondition(window.frame.width == 390 && window.frame.height <= 190, "Download window has excess padding: \(window.frame)")
        controller.present()
        let end = Date().addingTimeInterval(0.35)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        if let path = ProcessInfo.processInfo.environment["FINDERIUM_TEST_PROGRESS_SCREENSHOT"] {
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
            try capture.run()
            capture.waitUntilExit()
            precondition(capture.terminationStatus == 0)
        }
        controller.update(version: "1.37", message: "Installing update…")
        precondition(window.frame.height <= 120, "Installation window has excess padding: \(window.frame)")
        controller.update(version: "1.37", message: "Update failed", detail: "See ~/Library/Logs/Finderium-update.log for details.", fraction: 0, action: "Close")
        precondition(window.frame.height <= 200, "Error window has excess padding: \(window.frame)")
        print("PASS: compact Liquid Glass progress window, download/installation/error sizing; no installation")
    }
}
