import AppKit
import FinderiumCore

final class MenuController: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let statusLine = NSMenuItem()
    private let startItem = NSMenuItem(title: "Start service", action: #selector(startService), keyEquivalent: "")
    private let stopItem = NSMenuItem(title: "Stop service", action: #selector(stopService), keyEquivalent: "")
    private let service = ServiceController()
    private var settingsController: SettingsWindowController?
    private var observer: NSObjectProtocol?
    private var exiting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        FinderiumDefaults.registerDefaults()
        if CommandLine.arguments.contains("--check") {
            print("Finderium: \(Installer.statusText)")
            NSApp.terminate(nil)
            return
        }
        // A second launch opens the existing menu app's settings.
        if let identifier = Bundle.main.bundleIdentifier,
           let existing = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("com.finderium.showSettings"), object: nil, deliverImmediately: true)
            existing.activate(options: [])
            NSApp.terminate(nil)
            return
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: "Finderium")
        statusItem.button?.image?.isTemplate = true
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
        menu.addItem(withTitle: "Settings", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Exit", action: #selector(exitApp), keyEquivalent: "q").target = self
        statusItem.menu = menu
        let mainMenu = NSMenu()
        let applicationItem = NSMenuItem()
        let applicationMenu = NSMenu(title: "Finderium")
        applicationMenu.addItem(withTitle: "Settings", action: #selector(openSettings), keyEquivalent: ",").target = self
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(withTitle: "Exit", action: #selector(exitApp), keyEquivalent: "q").target = self
        applicationItem.submenu = applicationMenu
        mainMenu.addItem(applicationItem)
        NSApp.mainMenu = mainMenu
        observer = NotificationCenter.default.addObserver(forName: .finderiumServiceChanged, object: service, queue: .main) { [weak self] _ in
            self?.refreshStatus()
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(openSettings),
            name: Notification.Name("com.finderium.showSettings"), object: nil)
        refreshStatus()
        service.begin()
        if CommandLine.arguments.contains("--settings") { openSettings() }
    }

    private func refreshStatus() {
        statusLine.title = service.statusText
        let symbol = service.pendingCutCount > 0 ? "scissors" : "rectangle.split.2x1"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Finderium")
        statusItem.button?.image?.isTemplate = true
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
            self?.service.stop { NSApp.reply(toApplicationShouldTerminate: true) }
        }
        // Stop failure leaves the app open and allows a later retry.
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.service.state != .stopped else { return }
            NSApp.reply(toApplicationShouldTerminate: false)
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

let app = NSApplication.shared
let controller = MenuController()
app.setActivationPolicy(.accessory)
app.delegate = controller
app.run()
