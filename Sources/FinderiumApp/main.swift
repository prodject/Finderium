import AppKit
import FinderiumCore

final class MenuController: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let statusLine = NSMenuItem()
    private var settingsController: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "tab", accessibilityDescription: "Finderium")
        statusItem.button?.image?.isTemplate = true

        menu.autoenablesItems = false
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Настройки…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Активировать в Finder", action: #selector(inject), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Перезапустить Finder", action: #selector(restartFinder), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Завершить Finderium", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "").target = NSApp
        statusItem.menu = menu

        FinderiumDefaults.registerDefaults()
        refreshStatus()

        if CommandLine.arguments.contains("--check") {
            print("Finderium: \(statusLine.title)")
            NSApp.terminate(nil)
            return
        }
        if Installer.isInstalled {
            Installer.activateInFinder()
        }
    }

    private func refreshStatus() {
        statusLine.title = Installer.statusText
    }

    @objc private func openSettings() {
        if settingsController == nil { settingsController = SettingsWindowController() }
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        refreshStatus()
    }

    @objc private func inject() {
        if !Installer.isInstalled {
            openSettings()
            return
        }
        Installer.activateInFinder()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self.refreshStatus() }
    }

    @objc private func restartFinder() {
        Installer.restartFinder()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Installer.activateInFinder()
            self.refreshStatus()
        }
    }
}

let app = NSApplication.shared
let controller = MenuController()
app.setActivationPolicy(.accessory)
app.delegate = controller
app.run()
