import AppKit

func L(_ value: String) -> String { value }

@main
struct UpdateProgressTests {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let backdrop = NSWindow(contentRect: NSRect(x:0,y:0,width:500,height:300), styleMask: [.borderless], backing: .buffered, defer: false)
        backdrop.isReleasedWhenClosed = false
        backdrop.backgroundColor = .white
        backdrop.center()
        backdrop.orderFront(nil)
        defer { backdrop.close() }
        precondition(CommandLine.arguments.count == 2)
        let icon = NSImage(contentsOfFile: CommandLine.arguments[1])!
        let controller = UpdateProgressWindowController(appIcon: icon)
        defer { controller.close() }
        controller.update(version: "1.38.1", message: "Downloading update…", detail: "35% · 2.1 MB / 6 MB", fraction: 0.35, action: "Cancel")
        let window = controller.window!
        precondition(window.contentView?.subviews.first is NSGlassEffectView, "Update window lost Liquid Glass")
        precondition(window.contentView?.layer?.masksToBounds == true && window.contentView?.layer?.cornerRadius == 24,
                     "The resizing glass window must clip its outline and shadow to the same rounded shape")
        precondition(!window.isOpaque && window.backgroundColor == .clear)
        precondition(window.frame.width == 390 && window.frame.height <= 190, "Download window has excess padding: \(window.frame)")
        controller.present()
        let end = Date().addingTimeInterval(0.35)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        // The reported outline appeared after the window shrank for the wait
        // stage, especially on a light background. Capture that transition.
        controller.update(version: "1.38.1", message: "Waiting for Finderium to stop…")
        let settled = Date().addingTimeInterval(0.3)
        while Date() < settled { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        if let path = ProcessInfo.processInfo.environment["FINDERIUM_TEST_PROGRESS_SCREENSHOT"] {
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-l", String(window.windowNumber), path]
            try capture.run()
            capture.waitUntilExit()
            precondition(capture.terminationStatus == 0)
        }
        controller.update(version: "1.38.1", message: "Installing update…")
        precondition(window.frame.height <= 120, "Installation window has excess padding: \(window.frame)")
        controller.update(version: "1.38.1", message: "Update failed", detail: "See ~/Library/Logs/Finderium-update.log for details.", fraction: 0, action: "Close")
        precondition(window.frame.height <= 200, "Error window has excess padding: \(window.frame)")
        print("PASS: compact Liquid Glass progress window, download/installation/error sizing; no installation")
    }
}
