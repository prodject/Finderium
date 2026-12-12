import AppKit
import FinderiumCore

/// Settings window. The background is Liquid Glass on macOS 26 and newer.
final class SettingsWindowController: NSWindowController {
    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 540),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Finderium"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.center()
        window.contentViewController = SettingsViewController()
        self.init(window: window)
    }
}

final class SettingsViewController: NSViewController {
    private let stack = NSStackView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(labelWithString: "")
    private var uninstallButton: NSButton!
    private var installButton: NSButton!

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 540))

        let glass = makeGlassBackground()
        glass.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(glass)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            glass.topAnchor.constraint(equalTo: container.topAnchor),
            glass.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -18)
        ])

        buildContent()
        view = container
    }

    private func makeGlassBackground() -> NSView {
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassClass.init(frame: .zero)
            glass.setValue(1, forKey: "style")
            glass.setValue(18.0, forKey: "cornerRadius")
            return glass
        }
        let visual = NSVisualEffectView()
        visual.material = .underWindowBackground
        visual.blendingMode = .behindWindow
        visual.state = .active
        return visual
    }

    private func buildContent() {
        let title = NSTextField(labelWithString: "Finderium")
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        let subtitle = NSTextField(labelWithString: "Вкладки, Dual Mode и рабочие сочетания внутри Finder")
        subtitle.textColor = .secondaryLabelColor
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(subtitle)

        statusLabel.stringValue = Installer.statusText
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.font = .systemFont(ofSize: 12)
        stack.addArrangedSubview(statusLabel)
        stack.addArrangedSubview(separator())

        addToggle("Строка вкладок в окне Finder", key: FinderiumDefaults.tabs)
        addToggle("Dual Mode: две области по ⌘U", key: FinderiumDefaults.dualMode)
        addToggle("Перемещение файлов через ⌘X и ⌘V", key: FinderiumDefaults.cutPaste)
        addToggle("Выбор вкладок ⌘1…⌘8 и ⌘9", key: FinderiumDefaults.chromeDigits)
        addToggle("Компактные вкладки", key: FinderiumDefaults.compactTabs)
        addToggle("Скрывать штатную строку вкладок Finder", key: FinderiumDefaults.hideNativeTabBar)

        stack.addArrangedSubview(separator())

        let keys = NSTextField(wrappingLabelWithString: """
        ⌘T новая вкладка · ⌘W закрыть · ⌃Tab следующая · ⌃⇧Tab предыдущая
        ⌘U Dual Mode · ⌥Tab сменить область · ⌘⇧T вернуть закрытую папку
        ⌘X вырезать файлы · ⌘V переместить · ⌘C копировать
        """)
        keys.font = .systemFont(ofSize: 12)
        keys.textColor = .secondaryLabelColor
        stack.addArrangedSubview(keys)

        messageLabel.textColor = .systemOrange
        messageLabel.font = .systemFont(ofSize: 12)
        stack.addArrangedSubview(messageLabel)

        stack.addArrangedSubview(NSView())

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 10

        installButton = NSButton(title: "Установить", target: self, action: #selector(install))
        uninstallButton = NSButton(title: "Удалить", target: self, action: #selector(uninstall))
        buttons.addArrangedSubview(installButton)
        buttons.addArrangedSubview(uninstallButton)

        let activate = NSButton(title: "Активировать", target: self, action: #selector(activate))
        let restart = NSButton(title: "Перезапустить Finder", target: self, action: #selector(restartFinder))
        buttons.addArrangedSubview(NSView())
        buttons.addArrangedSubview(activate)
        buttons.addArrangedSubview(restart)
        stack.addArrangedSubview(buttons)
        buttons.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        refreshInstallState()
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.widthAnchor.constraint(equalToConstant: 480).isActive = true
        return box
    }

    private func addToggle(_ title: String, key: String) {
        let button = NSButton(checkboxWithTitle: title, target: self, action: #selector(toggleChanged(_:)))
        button.identifier = NSUserInterfaceItemIdentifier(key)
        button.state = FinderiumDefaults.flag(key) ? .on : .off
        stack.addArrangedSubview(button)
    }

    private func refreshInstallState() {
        let installed = Installer.isInstalled
        installButton.title = installed ? "Переустановить" : "Установить"
        uninstallButton.isEnabled = installed
        statusLabel.stringValue = Installer.statusText
        if !Installer.sipDisabled {
            messageLabel.stringValue = "SIP включён. Finder не загрузит твик."
        }
    }

    @objc private func toggleChanged(_ sender: NSButton) {
        guard let key = sender.identifier?.rawValue else { return }
        FinderiumDefaults.defaults().set(sender.state == .on, forKey: key)
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name("com.finderium.preferencesChanged"), object: nil,
            userInfo: nil, deliverImmediately: true
        )
    }

    @objc private func install() {
        messageLabel.stringValue = "Ожидание пароля администратора…"
        Installer.install { [weak self] error in
            self?.messageLabel.stringValue = error ?? "Готово. Нажмите «Активировать»."
            self?.refreshInstallState()
        }
    }

    @objc private func uninstall() {
        Installer.uninstall { [weak self] error in
            self?.messageLabel.stringValue = error ?? "Finderium удалён."
            self?.refreshInstallState()
        }
    }

    @objc private func activate() {
        Installer.activateInFinder()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshInstallState()
            self?.messageLabel.stringValue = Installer.injectionPid == nil
                ? "Твик пока не ответил. Проверьте журнал Finder."
                : "Твик активен."
        }
    }

    @objc private func restartFinder() {
        Installer.restartFinder()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            Installer.activateInFinder()
            self?.refreshInstallState()
        }
    }
}
