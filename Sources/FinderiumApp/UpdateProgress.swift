import AppKit
import Darwin
import FinderiumCore

private final class UpdatePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// A separate window keeps update progress visible even when Settings is closed.
@MainActor
final class UpdateProgressWindowController: NSWindowController {
    private let heading = NSTextField(labelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private let button = NSButton()
    private let content = NSStackView()
    private let buttonRow = NSStackView()
    var onAction: (() -> Void)?

    init(appIcon: NSImage? = nil) {
        let panel = UpdatePanel(contentRect: NSRect(x: 0, y: 0, width: 390, height: 180),
                                styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.appearance = NSAppearance(named: .darkAqua)
        super.init(window: panel)
        let root = NSView(frame: panel.contentView!.bounds)
        root.wantsLayer = true
        root.layer?.cornerRadius = 24
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true
        let glass = NSGlassEffectView(frame: root.bounds)
        glass.style = .regular
        glass.cornerRadius = 24
        glass.autoresizingMask = [.width, .height]
        let inner = NSView(frame: glass.bounds)
        glass.contentView = inner
        root.addSubview(glass)
        panel.contentView = root
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 10
        content.translatesAutoresizingMaskIntoConstraints = false
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        detail.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        detail.textColor = .secondaryLabelColor
        let icon = NSImageView()
        icon.image = appIcon ?? Bundle.main.url(forResource: "Finderium", withExtension: "icns")
            .flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        let labels = NSStackView(views: [heading, status])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 3
        let header = NSStackView(views: [icon, labels])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12
        progress.style = .bar
        progress.minValue = 0
        progress.maxValue = 1
        progress.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.keyEquivalent = "\u{1b}"
        button.target = self
        button.action = #selector(action)
        buttonRow.orientation = .horizontal
        buttonRow.addArrangedSubview(NSView())
        buttonRow.addArrangedSubview(button)
        for view in [header, progress, detail, buttonRow] { content.addArrangedSubview(view) }
        inner.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: inner.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(equalTo: inner.trailingAnchor, constant: -20),
            content.topAnchor.constraint(equalTo: inner.topAnchor, constant: 18),
            icon.widthAnchor.constraint(equalToConstant: 40),
            icon.heightAnchor.constraint(equalToConstant: 40),
            header.widthAnchor.constraint(equalTo: content.widthAnchor),
            labels.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -52),
            progress.widthAnchor.constraint(equalTo: content.widthAnchor),
            status.widthAnchor.constraint(equalTo: labels.widthAnchor),
            detail.widthAnchor.constraint(equalTo: content.widthAnchor),
            buttonRow.widthAnchor.constraint(equalTo: content.widthAnchor)
        ])
        panel.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(version: String, message: String, detail: String = "", fraction: Double? = nil,
                action: String? = nil) {
        window?.title = L("Updates")
        heading.stringValue = "Finderium \(version)"
        status.stringValue = L(message)
        self.detail.stringValue = detail
        self.detail.isHidden = detail.isEmpty
        progress.isHidden = message == "Update failed"
        progress.isIndeterminate = fraction == nil
        if let fraction {
            progress.stopAnimation(nil)
            progress.doubleValue = min(1, max(0, fraction))
        } else { progress.startAnimation(nil) }
        progress.setAccessibilityLabel(L(message))
        buttonRow.isHidden = action == nil
        if let action { button.title = L(action) }
        window?.contentView?.layoutSubtreeIfNeeded()
        if let window {
            let frame = window.frame
            let height = ceil(content.fittingSize.height + 36)
            window.setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: 390, height: height), display: true)
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.displayIfNeeded()
            window.invalidateShadow()
        }
    }

    func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.contentView?.displayIfNeeded()
        window?.invalidateShadow()
        DispatchQueue.main.async { [weak window] in window?.invalidateShadow() }
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func action() { onAction?() }
}

/// Runs from the current app's executable without starting its service or menu.
/// It survives the main app's exit and watches the replacement helper's stages.
@MainActor
enum UpdateProgressMonitor {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard args.count == 5, args[1] == "--update-progress", let parent = Int32(args[4]) else { return false }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let statusURL = URL(fileURLWithPath: args[2])
        let version = args[3]
        let controller = UpdateProgressWindowController()
        controller.update(version: version, message: "Waiting for Finderium to stop…")
        controller.present()
        let started = Date()
        let finish = {
            try? FileManager.default.removeItem(at: statusURL)
            app.terminate(nil)
        }
        var terminal = false
        var lastPhase = ""
        controller.onAction = finish
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard !terminal else { return }
                let phase = (try? String(contentsOf: statusURL, encoding: .utf8)) ?? ""
                if phase == "cancelled" { terminal = true; finish(); return }
                if phase == "complete" {
                    terminal = true
                    controller.update(version: version, message: "Update installed.", fraction: 1)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: finish)
                    return
                }
                if phase == "failed" || Date().timeIntervalSince(started) > 180 ||
                    (phase == "waiting" && kill(parent, 0) != 0 && Date().timeIntervalSince(started) > 65) {
                    terminal = true
                    controller.update(version: version, message: "Update failed",
                        detail: L("See ~/Library/Logs/Finderium-update.log for details."), fraction: 0, action: "Close")
                    return
                }
                guard phase != lastPhase else { return }
                lastPhase = phase
                let key: String
                switch phase {
                case "copying": key = "Installing update…"
                case "verifying": key = "Verifying application…"
                case "restarting": key = "Restarting Finderium…"
                default: key = "Waiting for Finderium to stop…"
                }
                controller.update(version: version, message: key)
            }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        defer {
            timer.invalidate()
            try? FileManager.default.removeItem(at: statusURL)
        }
        app.run()
        return true
    }
}
