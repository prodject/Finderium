import AppKit
import FinderiumCore
import ServiceManagement

final class SettingsWindowController: NSWindowController {
    private var languageObserver: NSObjectProtocol?
    deinit { if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) } }

    convenience init(service: ServiceController) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = L("Finderium Settings")
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 580, height: 620)
        window.contentViewController = SettingsViewController(service: service)
        window.center()
        self.init(window: window)
        languageObserver = NotificationCenter.default.addObserver(forName: Localization.changed, object: nil, queue: .main) { [weak self] _ in
            self?.window?.title = L("Finderium Settings")
            self?.window?.contentViewController = SettingsViewController(service: service)
        }
    }
}

/// The same behind-window HUD material used by the local-license reference apps.
/// Keep the entire window translucent rather than lowering the opacity of its controls.
private final class SettingsBackdrop: NSVisualEffectView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .hudWindow
        blendingMode = .behindWindow
        appearance = NSAppearance(named: .darkAqua)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateTransparency),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        updateTransparency()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { NSWorkspace.shared.notificationCenter.removeObserver(self) }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTransparency()
    }
    @objc private func updateTransparency() {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        state = reduced ? .inactive : .active
        window?.isOpaque = reduced
        window?.backgroundColor = reduced ? .windowBackgroundColor : .clear
    }
}

private final class FlippedSettingsView: NSView {
    override var isFlipped: Bool { true }
}

final class SettingsViewController: NSViewController {
    private let service: ServiceController
    private let serviceLabel = NSTextField(labelWithString: "")
    private let serviceDetail = NSTextField(wrappingLabelWithString: "")
    private let serviceButton = NSButton()
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let installButton = NSButton()
    private let uninstallButton = NSButton()
    private var designs: [String: NSPopUpButton] = [:]
    private var densityPopup: NSPopUpButton?
    private var shapePopup: NSPopUpButton?
    private var toolbarIconSlider: NSSlider?
    private var toolbarIconLabel: NSTextField?
    private var toolbarTintRow: NSStackView?
    private var toolbarTintSlider: NSSlider?
    private var toolbarTintLabel: NSTextField?
    private var transparencyRow: NSStackView?
    private var transparencySlider: NSSlider?
    private var transparencyLabel: NSTextField?
    private var switches: [String: NSSwitch] = [:]
    private var observers: [NSObjectProtocol] = []
    private var installing = false
    private let generalPage = NSStackView()
    private let tabsPage = NSStackView()
    private let loginSwitch = NSSwitch()
    private let finderIconSwitch = NSSwitch()
    private let automaticUpdates = NSButton(checkboxWithTitle: L("Automatically update"), target: nil, action: nil)
    private let updateButton = NSButton()
    private let updateLabel = NSTextField(wrappingLabelWithString: "")
    private let languagePopup = NSPopUpButton()
    private let loginApprovalButton = NSButton()
    private let extensionVersionLabel = NSTextField(wrappingLabelWithString: "")
    private static var selectedPage = 0
    private var pagePicker: NSSegmentedControl?

    init(service: ServiceController) {
        self.service = service
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    override func loadView() {
        let background = SettingsBackdrop(frame: NSRect(x: 0, y: 0, width: 620, height: 760))
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let document = FlippedSettingsView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        background.addSubview(scroll)
        let stack = vertical(spacing: 18)
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: background.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24)
        ])
        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 14
        let appIcon = Bundle.main.url(forResource: "Finderium", withExtension: "icns")
            .flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage
        let icon = NSImageView()
        icon.image = appIcon
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityLabel("Finderium")
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true
        let heading = vertical(spacing: 4)
        heading.addArrangedSubview(label("Finderium", size: 28, weight: .bold))
        heading.addArrangedSubview(label(L("Finder without limits"), size: 13, secondary: true))
        header.addArrangedSubview(icon)
        header.addArrangedSubview(heading)
        addCard(header, to: stack)

        let picker = NSSegmentedControl(labels: [L("General"), L("Вкладки")], trackingMode: .selectOne,
                                        target: self, action: #selector(pageChanged(_:)))
        picker.selectedSegment = Self.selectedPage
        pagePicker = picker
        addCard(picker, to: stack)
        for page in [generalPage, tabsPage] {
            page.orientation = .vertical
            page.alignment = .leading
            page.spacing = 18
            stack.addArrangedSubview(page)
        }
        generalPage.isHidden = Self.selectedPage != 0
        tabsPage.isHidden = Self.selectedPage != 1

        let serviceRow = NSStackView()
        serviceRow.orientation = .horizontal
        serviceRow.spacing = 16
        let serviceText = vertical(spacing: 4)
        serviceLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        serviceDetail.font = .systemFont(ofSize: 11)
        serviceDetail.textColor = .secondaryLabelColor
        serviceText.addArrangedSubview(serviceLabel)
        serviceText.addArrangedSubview(serviceDetail)
        serviceDetail.widthAnchor.constraint(equalTo: serviceText.widthAnchor).isActive = true
        serviceRow.addArrangedSubview(serviceText)
        serviceRow.addArrangedSubview(NSView())
        serviceButton.target = self
        serviceButton.action = #selector(toggleService)
        serviceButton.bezelStyle = .glass
        serviceButton.setContentHuggingPriority(.required, for: .horizontal)
        serviceRow.addArrangedSubview(serviceButton)
        addCard(serviceRow, to: generalPage)

        let preferences = vertical(spacing: 12)
        loginSwitch.target = self
        loginSwitch.action = #selector(loginChanged(_:))
        loginSwitch.setAccessibilityLabel(L("Launch at login"))
        preferences.addArrangedSubview(NSStackView(views: [label(L("Launch at login"), size: 13), NSView(), loginSwitch]))
        loginApprovalButton.title = L("Open System Settings")
        loginApprovalButton.target = self
        loginApprovalButton.action = #selector(openLoginSettings)
        preferences.addArrangedSubview(loginApprovalButton)
        finderIconSwitch.target = self
        finderIconSwitch.action = #selector(finderIconChanged(_:))
        finderIconSwitch.setAccessibilityLabel(L("Replace Finder icon with app icon"))
        preferences.addArrangedSubview(NSStackView(views: [label(L("Replace Finder icon with app icon"), size: 13), NSView(), finderIconSwitch]))
        languagePopup.addItems(withTitles: AppLanguage.allCases.map(\.title))
        languagePopup.selectItem(at: AppLanguage.allCases.firstIndex(of: Localization.language) ?? 0)
        languagePopup.target = self
        languagePopup.action = #selector(languageChanged(_:))
        languagePopup.setAccessibilityLabel(L("App language"))
        preferences.addArrangedSubview(NSStackView(views: [label(L("App language"), size: 13), NSView(), languagePopup]))
        addCard(preferences, to: generalPage)

        let shortcuts = vertical(spacing: 0)
        addSectionTitle(L("Сочетания клавиш"), to: shortcuts)
        addToggle(L("Вырезать файлы"), detail: L("⌘X помечает выделенное, ⌘V перемещает в выбранную папку."),
            key: FinderiumDefaults.cutPaste, shortcut: "⌘X", to: shortcuts)
        addSeparator(to: shortcuts)
        addToggle(L("Параллельные области Finder"), detail: L("⌘U объединяет две соседние вкладки. Повторное нажатие разделяет их."),
            key: FinderiumDefaults.dualMode, shortcut: "⌘U", to: shortcuts)
        addSeparator(to: shortcuts)
        addToggle(L("Выбор вкладки по номеру"), detail: L("Заменяет штатные сочетания режимов просмотра Finder."),
            key: FinderiumDefaults.chromeDigits, shortcut: "⌘1–9", to: shortcuts)
        let shortcutReference = NSTextField(wrappingLabelWithString: L("⌘T New tab · ⌘W Close tab · ⌃Tab Next tab · ⌃⇧Tab Previous tab · ⌘⇧T Reopen tab · ⌥Tab Switch pane"))
        shortcutReference.font = .systemFont(ofSize: 11)
        shortcutReference.textColor = .secondaryLabelColor
        shortcuts.addArrangedSubview(shortcutReference)
        shortcutReference.widthAnchor.constraint(equalTo: shortcuts.widthAnchor).isActive = true
        addCard(shortcuts, to: generalPage)

        let tabs = vertical(spacing: 0)
        addSectionTitle(L("Вкладки"), to: tabs)
        addDesign(L("Дизайн Finder"), key: FinderiumDefaults.finderDesign, to: tabs)
        addSeparator(to: tabs)
        addDensity(to: tabs)
        addShape(to: tabs)
        addSeparator(to: tabs)
        addDesign(L("Цвет вкладок"), key: FinderiumDefaults.tabDesign, to: tabs)
        let paletteNote = NSTextField(wrappingLabelWithString: L("Дизайн Finder задаёт палитру окна и вкладок. Форму и цвет вкладок можно выбирать отдельно."))
        paletteNote.font = .systemFont(ofSize: 11)
        paletteNote.textColor = .secondaryLabelColor
        tabs.addArrangedSubview(paletteNote)
        paletteNote.widthAnchor.constraint(equalTo: tabs.widthAnchor).isActive = true
        addSeparator(to: tabs)
        addToggle("Liquid Glass", detail: L("Размытие под областью файлов. Прозрачность настраивается отдельно."), key: FinderiumDefaults.liquidGlass, to: tabs)
        addSeparator(to: tabs)
        addToggle(L("Прозрачный фон"), detail: L("Включает прозрачность области файлов независимо от Liquid Glass."), key: FinderiumDefaults.clearGlass, to: tabs)
        addTransparency(to: tabs)
        addSeparator(to: tabs)
        addToggle(L("Окрашивать панель инструментов"), detail: L("Цветной градиент выбранной темы в обычном режиме."), key: FinderiumDefaults.toolbarTint, to: tabs)
        addToolbarTintIntensity(to: tabs)
        addSeparator(to: tabs)
        addToolbarIconSize(to: tabs)
        addSeparator(to: tabs)
        addToggle(L("Окрашивать область файлов"), detail: L("Мягкий цветной градиент выбранной темы. Работает и без прозрачности."), key: FinderiumDefaults.contentTint, to: tabs)
        addSeparator(to: tabs)
        addToggle(L("Цветовая маркировка вкладок"), detail: L("Тонкая цветная полоска над каждой вкладкой."), key: FinderiumDefaults.tabColors, to: tabs)
        addSeparator(to: tabs)
        addToggle(L("Включить вкладки Finderium"), key: FinderiumDefaults.tabs, to: tabs)
        addSeparator(to: tabs)
        addToggle(L("Открывать всё в одном окне"), detail: L("Новые папки открываются вкладками в существующем окне Finderium. Образы дисков — в отдельных окнах."), key: FinderiumDefaults.singleWindow, to: tabs)
        addSeparator(to: tabs)
        addToggle(L("Address bar"), detail: L("Show the folder path with navigation and copying. Each Dual Mode pane has its own address."), key: FinderiumDefaults.addressBar, to: tabs)
        addSeparator(to: tabs)
        addToggle(L("Компактные вкладки"), key: FinderiumDefaults.compactTabs, to: tabs)
        addSeparator(to: tabs)
        addToggle(L("Скрывать штатную строку вкладок"), key: FinderiumDefaults.hideNativeTabBar, to: tabs)
        addCard(tabs, to: tabsPage)

        let footer = vertical(spacing: 10)
        let note = NSTextField(wrappingLabelWithString:
            L("Настройки сохраняются автоматически и применяются в Finder. ⌥Tab переключает активную область. Закрытие этого окна оставляет сервис в строке меню."))
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        footer.addArrangedSubview(note)
        note.widthAnchor.constraint(equalTo: footer.widthAnchor).isActive = true
        messageLabel.font = .systemFont(ofSize: 11)
        messageLabel.textColor = .systemOrange
        footer.addArrangedSubview(messageLabel)
        messageLabel.widthAnchor.constraint(equalTo: footer.widthAnchor).isActive = true
        let installRow = NSStackView()
        installRow.orientation = .horizontal
        installRow.spacing = 10
        installButton.target = self
        installButton.action = #selector(install)
        installButton.bezelStyle = .glass
        uninstallButton.title = L("Удалить расширение")
        uninstallButton.target = self
        uninstallButton.action = #selector(uninstall)
        uninstallButton.bezelStyle = .glass
        installRow.addArrangedSubview(installButton)
        installRow.addArrangedSubview(uninstallButton)
        footer.addArrangedSubview(installRow)
        extensionVersionLabel.font = .systemFont(ofSize: 11)
        extensionVersionLabel.textColor = .secondaryLabelColor
        footer.addArrangedSubview(extensionVersionLabel)
        addCard(footer, to: generalPage)
        let updates = vertical(spacing: 12)
        addSectionTitle(L("Updates"), to: updates)
        automaticUpdates.target = self
        automaticUpdates.action = #selector(automaticUpdatesChanged(_:))
        updates.addArrangedSubview(automaticUpdates)
        updateButton.title = L("Check now")
        updateButton.target = self
        updateButton.action = #selector(checkUpdates)
        updateButton.bezelStyle = .glass
        updates.addArrangedSubview(updateButton)
        updateLabel.font = .systemFont(ofSize: 11)
        updateLabel.textColor = .secondaryLabelColor
        updates.addArrangedSubview(updateLabel)
        updateLabel.widthAnchor.constraint(equalTo: updates.widthAnchor).isActive = true
        addCard(updates, to: generalPage)
        let credits = vertical(spacing: 4)
        credits.alignment = .centerX
        let developer = label("Development by prodject", size: 12, weight: .medium, secondary: true)
        developer.alignment = .center
        let version = label("v.\(AppVersion.current) (\(AppVersion.build))", size: 11, secondary: true)
        version.alignment = .center
        credits.addArrangedSubview(developer)
        credits.addArrangedSubview(version)
        stack.addArrangedSubview(credits)
        for page in [generalPage, tabsPage] {
            for child in page.arrangedSubviews { child.widthAnchor.constraint(equalTo: page.widthAnchor).isActive = true }
        }
        for child in stack.arrangedSubviews { child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        view = background
        observers.append(NotificationCenter.default.addObserver(forName: .finderiumServiceChanged,
            object: service, queue: .main) { [weak self] _ in self?.refresh() })
        observers.append(NotificationCenter.default.addObserver(forName: AppUpdater.changed,
            object: nil, queue: .main) { [weak self] _ in self?.refresh() })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { [weak self] _ in self?.refresh() })
        refresh()
    }

    @objc private func pageChanged(_ sender: NSSegmentedControl) {
        Self.selectedPage = sender.selectedSegment
        generalPage.isHidden = Self.selectedPage != 0
        tabsPage.isHidden = Self.selectedPage != 1
    }
    @objc private func languageChanged(_ sender: NSPopUpButton) {
        guard AppLanguage.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        Localization.language = AppLanguage.allCases[sender.indexOfSelectedItem]
    }
    @objc private func loginChanged(_ sender: NSSwitch) {
        do {
            try LoginItem.setEnabled(sender.state == .on)
            messageLabel.stringValue = LoginItem.needsApproval ? L("Login item requires approval in System Settings.") : ""
        } catch { messageLabel.stringValue = error.localizedDescription }
        refresh()
    }
    @objc private func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
    @objc private func finderIconChanged(_ sender: NSSwitch) {
        FinderiumDefaults.set(sender.state == .on, for: FinderiumDefaults.replaceFinderIcon)
        refresh()
    }
    @objc private func automaticUpdatesChanged(_ sender: NSButton) {
        AppUpdater.shared.automatic = sender.state == .on
        refresh()
    }
    @objc private func checkUpdates() { AppUpdater.shared.check() }

    override func viewWillAppear() {
        super.viewWillAppear()
        refresh()
    }

    private func vertical(spacing: CGFloat) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }
    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        if secondary { label.textColor = .secondaryLabelColor }
        return label
    }
    private func addCard(_ content: NSView, to stack: NSStackView) {
        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = 20
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 20
        glass.layer?.borderWidth = 0.5
        glass.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        let inner = NSView()
        glass.contentView = inner
        content.translatesAutoresizingMaskIntoConstraints = false
        inner.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: inner.leadingAnchor, constant: 18),
            content.trailingAnchor.constraint(equalTo: inner.trailingAnchor, constant: -18),
            content.topAnchor.constraint(equalTo: inner.topAnchor, constant: 16),
            content.bottomAnchor.constraint(equalTo: inner.bottomAnchor, constant: -16)
        ])
        stack.addArrangedSubview(glass)
    }
    private func addSectionTitle(_ text: String, to stack: NSStackView) {
        let title = label(text, size: 12, weight: .semibold, secondary: true)
        stack.addArrangedSubview(title)
        stack.setCustomSpacing(12, after: title)
    }
    private func addSeparator(to stack: NSStackView) {
        let separator = NSBox()
        separator.boxType = .separator
        stack.addArrangedSubview(separator)
        separator.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    private func addToggle(_ title: String, detail: String? = nil, key: String, shortcut: String? = nil, to stack: NSStackView) {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 12
        let text = vertical(spacing: 4)
        text.addArrangedSubview(label(title, size: 13, weight: .medium))
        if let detail {
            let description = NSTextField(wrappingLabelWithString: detail)
            description.font = .systemFont(ofSize: 11)
            description.textColor = .secondaryLabelColor
            text.addArrangedSubview(description)
            description.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true
        }
        row.addArrangedSubview(text)
        if let shortcut {
            let badge = label(shortcut, size: 12, weight: .medium, secondary: true)
            badge.setContentHuggingPriority(.required, for: .horizontal)
            row.addArrangedSubview(badge)
        }
        let toggle = NSSwitch()
        toggle.identifier = NSUserInterfaceItemIdentifier(key)
        toggle.setAccessibilityLabel(title)
        toggle.target = self
        toggle.action = #selector(toggleChanged(_:))
        row.addArrangedSubview(toggle)
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        toggle.trailingAnchor.constraint(equalTo: row.trailingAnchor).isActive = true
        text.leadingAnchor.constraint(equalTo: row.leadingAnchor).isActive = true
        switches[key] = toggle
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: detail == nil ? 40 : 64).isActive = true
    }
    private func addDensity(to stack: NSStackView) {
        let popup = NSPopUpButton()
        popup.addItems(withTitles: FinderiumDensity.allCases.map(\.title))
        popup.setAccessibilityLabel(L("Interface density"))
        popup.target = self
        popup.action = #selector(densityChanged(_:))
        let row = NSStackView(views: [label(L("Interface density"), size: 13, weight: .medium), NSView(), popup])
        row.spacing = 12
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        densityPopup = popup
    }
    @objc private func densityChanged(_ sender: NSPopUpButton) {
        guard FinderiumDensity.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        FinderiumDefaults.setDensity(FinderiumDensity.allCases[sender.indexOfSelectedItem])
        refresh()
    }
    private func addShape(to stack: NSStackView) {
        let popup = NSPopUpButton()
        popup.addItems(withTitles: FinderiumTabShape.allCases.map(\.title))
        popup.setAccessibilityLabel(L("Дизайн вкладок"))
        popup.target = self
        popup.action = #selector(shapeChanged(_:))
        let row = NSStackView(views: [label(L("Дизайн вкладок"), size: 13, weight: .medium), NSView(), popup])
        row.spacing = 12
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        shapePopup = popup
    }
    @objc private func shapeChanged(_ sender: NSPopUpButton) {
        guard FinderiumTabShape.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        FinderiumDefaults.setShape(FinderiumTabShape.allCases[sender.indexOfSelectedItem])
        refresh()
    }
    private func addTransparency(to stack: NSStackView) {
        let slider = NSSlider(value: Double(FinderiumDefaults.transparency), minValue: 0, maxValue: 100,
            target: self, action: #selector(transparencyChanged(_:)))
        slider.isContinuous = false
        slider.setAccessibilityLabel(L("Прозрачность в процентах"))
        let value = label("", size: 12, secondary: true)
        value.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let row = NSStackView(views: [label(L("Прозрачность"), size: 12), slider, value])
        row.spacing = 12
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        transparencyRow = row
        transparencySlider = slider
        transparencyLabel = value
    }
    @objc private func transparencyChanged(_ sender: NSSlider) {
        FinderiumDefaults.setTransparency(Int(sender.doubleValue.rounded()))
        refresh()
    }
    private func addToolbarIconSize(to stack: NSStackView) {
        let slider = NSSlider(value: Double(FinderiumDefaults.toolbarIconScale), minValue: 80, maxValue: 125,
            target: self, action: #selector(toolbarIconSizeChanged(_:)))
        slider.isContinuous = false
        slider.numberOfTickMarks = 10
        slider.allowsTickMarkValuesOnly = true
        slider.setAccessibilityLabel(L("Toolbar icon size"))
        slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 100).isActive = true
        let value = label("", size: 12, secondary: true)
        value.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let reset = NSButton(title: "100%", target: self, action: #selector(resetToolbarIconSize))
        reset.bezelStyle = .glass
        reset.setAccessibilityLabel(L("Reset toolbar icon size"))
        let row = NSStackView(views: [label(L("Toolbar icon size"), size: 12), slider, value, reset])
        row.spacing = 12
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        let note = NSTextField(wrappingLabelWithString: L("80–125%. Icons automatically fit their buttons. 100% restores the native size."))
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        stack.addArrangedSubview(note)
        note.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        toolbarIconSlider = slider
        toolbarIconLabel = value
    }
    @objc private func toolbarIconSizeChanged(_ sender: NSSlider) {
        FinderiumDefaults.setToolbarIconScale(Int(sender.doubleValue.rounded()))
        refresh()
    }
    @objc private func resetToolbarIconSize() {
        FinderiumDefaults.setToolbarIconScale(100)
        refresh()
    }
    private func addToolbarTintIntensity(to stack: NSStackView) {
        let slider = NSSlider(value: Double(FinderiumDefaults.toolbarTintIntensity), minValue: 0, maxValue: 100,
            target: self, action: #selector(toolbarTintChanged(_:)))
        slider.isContinuous = false
        slider.setAccessibilityLabel(L("Интенсивность окраски панели инструментов в процентах"))
        let value = label("", size: 12, secondary: true)
        value.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let row = NSStackView(views: [label(L("Интенсивность цвета"), size: 12), slider, value])
        row.spacing = 12
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        toolbarTintRow = row
        toolbarTintSlider = slider
        toolbarTintLabel = value
    }
    @objc private func toolbarTintChanged(_ sender: NSSlider) {
        FinderiumDefaults.setToolbarTintIntensity(Int(sender.doubleValue.rounded()))
        refresh()
    }
    private func addDesign(_ title: String, key: String, to stack: NSStackView) {
        let popup = NSPopUpButton()
        popup.addItems(withTitles: FinderiumDesign.allCases.map(\.title))
        popup.identifier = NSUserInterfaceItemIdentifier(key)
        popup.setAccessibilityLabel(title)
        popup.target = self
        popup.action = #selector(designChanged(_:))
        let row = NSStackView(views: [label(title, size: 13, weight: .medium), NSView(), popup])
        row.spacing = 12
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        designs[key] = popup
    }
    @objc private func designChanged(_ sender: NSPopUpButton) {
        guard let key = sender.identifier?.rawValue, sender.indexOfSelectedItem >= 0 else { return }
        FinderiumDefaults.setDesign(FinderiumDesign.allCases[sender.indexOfSelectedItem], for: key)
        refresh()
    }
    private func refresh() {
        toolbarIconSlider?.integerValue = FinderiumDefaults.toolbarIconScale
        toolbarIconLabel?.stringValue = "\(FinderiumDefaults.toolbarIconScale)%"
        loginSwitch.state = LoginItem.enabled || LoginItem.needsApproval ? .on : .off
        finderIconSwitch.state = FinderiumDefaults.flag(FinderiumDefaults.replaceFinderIcon) ? .on : .off
        loginApprovalButton.isHidden = !LoginItem.needsApproval
        automaticUpdates.state = AppUpdater.shared.automatic ? .on : .off
        updateButton.isEnabled = !AppUpdater.shared.busy && !installing
        languagePopup.isEnabled = !installing
        extensionVersionLabel.stringValue = "\(L("Extension version")): \(Installer.installedExtensionVersion)" + (Installer.extensionNeedsUpdate ? " · " + L("Update required") : "")
        updateLabel.stringValue = L(AppUpdater.shared.message) + (AppUpdater.shared.detail.isEmpty ? "" : " · " + AppUpdater.shared.detail)
        let flat = FinderiumDefaults.design(for: FinderiumDefaults.finderDesign).usesFlatAppearance
        let fixed = flat
        shapePopup?.isEnabled = true
        switches[FinderiumDefaults.toolbarTint]?.isEnabled = true
        toolbarTintRow?.isHidden = fixed || !FinderiumDefaults.flag(FinderiumDefaults.toolbarTint)
        toolbarTintSlider?.integerValue = FinderiumDefaults.toolbarTintIntensity
        toolbarTintLabel?.stringValue = "\(FinderiumDefaults.toolbarTintIntensity)%"
        transparencySlider?.isEnabled = true
        switches[FinderiumDefaults.liquidGlass]?.isEnabled = true
        switches[FinderiumDefaults.clearGlass]?.isEnabled = true
        for key in [FinderiumDefaults.contentTint, FinderiumDefaults.tabColors] {
            switches[key]?.isEnabled = true
        }
        densityPopup?.selectItem(at: FinderiumDensity.allCases.firstIndex(of: FinderiumDefaults.density) ?? 1)
        shapePopup?.selectItem(at: FinderiumTabShape.allCases.firstIndex(of: FinderiumDefaults.shape) ?? 0)
        transparencyRow?.isHidden = !FinderiumDefaults.flag(FinderiumDefaults.clearGlass)
        transparencySlider?.integerValue = FinderiumDefaults.transparency
        transparencyLabel?.stringValue = "\(FinderiumDefaults.transparency)%"
        for (key, popup) in designs {
            popup.selectItem(at: FinderiumDesign.allCases.firstIndex(of: FinderiumDefaults.design(for: key)) ?? 0)
        }
        serviceLabel.stringValue = service.statusText
        serviceLabel.textColor = service.state == .running ? .controlAccentColor : .labelColor
        serviceDetail.stringValue = service.pendingCutCount > 0
            ? String(format: L("Cut files: %ld. Open the destination folder and press ⌘V."), service.pendingCutCount)
            : Installer.isInstalled
            ? L("Настройки применяются в открытых окнах Finder")
            : L("Для первого запуска установите расширение Finder")
        serviceButton.title = service.requested && service.state != .stopped ? L("Stop service") : L("Start service")
        serviceButton.isEnabled = !service.isBusy && !installing
        installButton.title = Installer.isInstalled ? L("Обновить расширение") : L("Установить расширение")
        installButton.isEnabled = !installing && !AppUpdater.shared.busy
        uninstallButton.isEnabled = Installer.isInstalled && !installing && !AppUpdater.shared.busy
        for (key, toggle) in switches { toggle.state = FinderiumDefaults.flag(key) ? .on : .off }
        if fixed {
            for key in [FinderiumDefaults.liquidGlass,
                        FinderiumDefaults.toolbarTint, FinderiumDefaults.contentTint] {
                switches[key]?.state = .off
                switches[key]?.isEnabled = false
            }
        }
        switches[FinderiumDefaults.compactTabs]?.isEnabled = FinderiumDefaults.flag(FinderiumDefaults.tabs)
        switches[FinderiumDefaults.singleWindow]?.isEnabled = FinderiumDefaults.flag(FinderiumDefaults.tabs)
        switches[FinderiumDefaults.addressBar]?.isEnabled = FinderiumDefaults.flag(FinderiumDefaults.tabs)
        switches[FinderiumDefaults.hideNativeTabBar]?.isEnabled = FinderiumDefaults.flag(FinderiumDefaults.tabs)
        switches[FinderiumDefaults.dualMode]?.isEnabled = FinderiumDefaults.flag(FinderiumDefaults.tabs)
    }
    @objc private func toggleChanged(_ sender: NSSwitch) {
        guard let key = sender.identifier?.rawValue else { return }
        FinderiumDefaults.set(sender.state == .on, for: key)
        refresh()
    }
    @objc private func toggleService() {
        if service.requested && service.state != .stopped { service.stop() } else { service.start() }
    }
    func installExtension() {
        Self.selectedPage = 0
        pagePicker?.selectedSegment = 0
        generalPage.isHidden = false
        tabsPage.isHidden = true
        install()
    }

    @objc private func install() {
        guard AppUpdater.shared.beginExtensionOperation() else { return }
        installing = true
        refresh()
        messageLabel.stringValue = L("Установка расширения…")
        Installer.install { [weak self] error in
            AppUpdater.shared.endExtensionOperation()
            guard let self else { return }
            self.installing = false
            self.messageLabel.stringValue = error ?? L("Расширение установлено.")
            if error == nil { self.service.extensionInstalled() }
            self.refresh()
        }
    }
    @objc private func uninstall() {
        guard AppUpdater.shared.beginExtensionOperation() else { return }
        installing = true
        refresh()
        Installer.uninstall { [weak self] error in
            AppUpdater.shared.endExtensionOperation()
            guard let self else { return }
            self.installing = false
            self.messageLabel.stringValue = error ?? L("Расширение удалено.")
            if error == nil { self.service.stop() }
            self.refresh()
        }
    }
}
