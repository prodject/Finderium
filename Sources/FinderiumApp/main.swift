import AppKit
import FinderiumCore

/// A small template mark: a smiling Finder window with a second tab above it.
/// AppKit supplies the menu bar foreground color, including selected-menu contrast.
private enum FinderiumMenuIcon {
    static let active = make(opacity: 1)
    static let stopped = make(opacity: 0.55)

    private static func make(opacity: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            NSColor.black.withAlphaComponent(opacity).setStroke()
            let rearTab = NSBezierPath()
            rearTab.move(to: NSPoint(x: 6, y: 15))
            rearTab.line(to: NSPoint(x: 6, y: 15.5))
            rearTab.curve(to: NSPoint(x: 8, y: 17), controlPoint1: NSPoint(x: 6, y: 16.5), controlPoint2: NSPoint(x: 7, y: 17))
            rearTab.line(to: NSPoint(x: 15, y: 17))
            rearTab.curve(to: NSPoint(x: 17, y: 15), controlPoint1: NSPoint(x: 16.3, y: 17), controlPoint2: NSPoint(x: 17, y: 16.3))
            rearTab.lineWidth = 1.3
            rearTab.stroke()
            let window = NSBezierPath(roundedRect: NSRect(x: 2, y: 1.5, width: 16, height: 13), xRadius: 3, yRadius: 3)
            window.lineWidth = 1.35
            window.stroke()
            let seam = NSBezierPath()
            seam.move(to: NSPoint(x: 10.5, y: 14))
            seam.line(to: NSPoint(x: 9.5, y: 8))
            seam.line(to: NSPoint(x: 11, y: 8))
            seam.line(to: NSPoint(x: 10.5, y: 2))
            seam.lineWidth = 1
            seam.stroke()
            NSColor.black.withAlphaComponent(opacity).setFill()
            for x: CGFloat in [6, 13.5] {
                NSBezierPath(roundedRect: NSRect(x: x, y: 9, width: 1.4, height: 2.4), xRadius: 0.7, yRadius: 0.7).fill()
            }
            let smile = NSBezierPath()
            smile.move(to: NSPoint(x: 6, y: 6))
            smile.curve(to: NSPoint(x: 14, y: 6), controlPoint1: NSPoint(x: 8, y: 3.5), controlPoint2: NSPoint(x: 12, y: 3.5))
            smile.lineWidth = 1.15
            smile.lineCapStyle = .round
            smile.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Finderium"
        return image
    }
}

final class MenuController: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let statusLine = NSMenuItem()
    private let startItem = NSMenuItem(title: L("Start service"), action: #selector(startService), keyEquivalent: "")
    private let stopItem = NSMenuItem(title: L("Stop service"), action: #selector(stopService), keyEquivalent: "")
    private let service = ServiceController()
    private var settingsController: SettingsWindowController?
    private var observer: NSObjectProtocol?
    private var exiting = false
    private var languageObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        FinderiumDefaults.registerDefaults()
        if CommandLine.arguments.contains("--check") {
            print("Finderium: \(Installer.statusText)")
            NSApp.terminate(nil)
            return
        }
        guard StartupRequirements.allowLaunch() else {
            NSApp.terminate(nil)
            return
        }
        // A second launch opens the existing menu app's settings.
        if let identifier = Bundle.main.bundleIdentifier,
           let existing = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier &&
                !$0.isTerminated && !AppProcessRole.isUpdateProgressProcess($0.processIdentifier) }) {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("com.finderium.showSettings"), object: nil, deliverImmediately: true)
            existing.activate(options: [])
            NSApp.terminate(nil)
            return
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = FinderiumMenuIcon.active
        statusItem.button?.setAccessibilityLabel("Finderium")
        menu.autoenablesItems = false
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        startItem.target = self
        stopItem.target = self
        menu.addItem(startItem)
        menu.addItem(stopItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Settings"), action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: L("Exit"), action: #selector(exitApp), keyEquivalent: "q").target = self
        statusItem.menu = menu
        let mainMenu = NSMenu()
        let applicationItem = NSMenuItem()
        let applicationMenu = NSMenu(title: "Finderium")
        applicationMenu.addItem(withTitle: L("Settings"), action: #selector(openSettings), keyEquivalent: ",").target = self
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(withTitle: L("Exit"), action: #selector(exitApp), keyEquivalent: "q").target = self
        applicationItem.submenu = applicationMenu
        mainMenu.addItem(applicationItem)
        NSApp.mainMenu = mainMenu
        observer = NotificationCenter.default.addObserver(forName: .finderiumServiceChanged, object: service, queue: .main) { [weak self] _ in
            self?.refreshStatus()
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(openSettings),
            name: Notification.Name("com.finderium.showSettings"), object: nil)
        refreshStatus()
        languageObserver = NotificationCenter.default.addObserver(forName: Localization.changed, object: nil, queue: .main) { [weak self] _ in
            self?.localizeMenus()
            self?.refreshStatus()
        }
        if CommandLine.arguments.contains("--resume-service") {
            FinderiumDefaults.set(true, for: FinderiumDefaults.service)
        }
        if CommandLine.arguments.contains("--resume-login") { try? LoginItem.setEnabled(true) }
        AppUpdater.shared.prepareForRestart = { [weak self] done in
            guard let self else { done(false); return }
            self.exiting = true
            self.refreshStatus()
            self.service.stop(preserveStartupState: true, failure: { [weak self] _ in
                self?.exiting = false
                self?.refreshStatus()
                done(false)
            }, completion: { done(true) })
        }
        AppUpdater.shared.restartPreparationCancelled = { [weak self] in
            self?.exiting = false
            self?.refreshStatus()
        }
        DispatchQueue.main.async { [weak self] in
            self?.offerExtensionUpdate()
            self?.service.begin()
            AppUpdater.shared.begin()
        }
        if CommandLine.arguments.contains("--settings") { openSettings() }
    }

    private func localizeMenus() {
        func update(_ menu: NSMenu) {
            for item in menu.items {
                switch item.action {
                case #selector(startService): item.title = L("Start service")
                case #selector(stopService): item.title = L("Stop service")
                case #selector(openSettings): item.title = L("Settings")
                case #selector(exitApp): item.title = L("Exit")
                default: break
                }
                if let submenu = item.submenu { update(submenu) }
            }
        }
        update(menu)
        if let mainMenu = NSApp.mainMenu { update(mainMenu) }
    }

    private func offerExtensionUpdate() {
        guard Installer.extensionNeedsUpdate else { return }
        let alert = NSAlert()
        alert.messageText = L("Update extension now?")
        alert.informativeText = L("The bundled Finder extension differs from the installed version. Updating restarts Finder.")
        alert.addButton(withTitle: L("Update"))
        alert.addButton(withTitle: L("Later"))
        if alert.runModal() == .alertFirstButtonReturn {
            openSettings()
            (settingsController?.window?.contentViewController as? SettingsViewController)?.installExtension()
        }
    }

    private func refreshStatus() {
        statusLine.title = service.statusText
        if service.pendingCutCount > 0 {
            let cutIcon = NSImage(systemSymbolName: "scissors", accessibilityDescription: L("Finderium: cut files"))
            cutIcon?.isTemplate = true
            statusItem.button?.image = cutIcon
        } else {
            statusItem.button?.image = service.state == .stopped ? FinderiumMenuIcon.stopped : FinderiumMenuIcon.active
        }
        statusItem.button?.toolTip = "Finderium · \(service.statusText)"
        startItem.isEnabled = !service.isBusy && service.state != .running && !exiting
        stopItem.isEnabled = service.state != .stopped && service.state != .stopping && !exiting
    }

    @objc private func openSettings() {
        if settingsController == nil { settingsController = SettingsWindowController(service: service) }
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func startService() {
        service.start()
        if !Installer.isInstalled { openSettings() }
    }
    @objc private func stopService() { service.stop() }
    @objc private func exitApp() { NSApp.terminate(nil) }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // A second instance and --check never own the service.
        guard statusItem != nil else { return .terminateNow }
        if service.state == .stopped && !service.requested { return .terminateNow }
        exiting = true
        refreshStatus()
        DispatchQueue.main.async { [weak self] in
            self?.service.stop(preserveStartupState: true, completion: { NSApp.reply(toApplicationShouldTerminate: true) })
        }
        // Stop failure leaves the app open and allows a later retry.
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.service.state != .stopped else { return }
            NSApp.reply(toApplicationShouldTerminate: false)
            AppUpdater.shared.terminationCancelled()
            self.exiting = false
            self.refreshStatus()
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }
}

MainActor.assumeIsolated {
    if !UpdateProgressMonitor.runIfRequested(), Bundle.main.bundleIdentifier != "com.finderium.updater-progress" {
        let app = NSApplication.shared
        let controller = MenuController()
        app.setActivationPolicy(.accessory)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}
