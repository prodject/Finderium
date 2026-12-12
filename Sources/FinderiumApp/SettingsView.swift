import AppKit
import FinderiumCore

final class SettingsWindowController: NSWindowController {
    convenience init(service: ServiceController) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Finderium Settings"
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 580, height: 620)
        window.contentViewController = SettingsViewController(service: service)
        window.center()
        self.init(window: window)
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
    private var shapePopup: NSPopUpButton?
    private var toolbarTintRow: NSStackView?
    private var toolbarTintSlider: NSSlider?
    private var toolbarTintLabel: NSTextField?
    private var transparencyRow: NSStackView?
    private var transparencySlider: NSSlider?
    private var transparencyLabel: NSTextField?
    private var switches: [String: NSSwitch] = [:]
    private var observers: [NSObjectProtocol] = []
    private var installing = false

    init(service: ServiceController) {
        self.service = service
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    override func loadView() {
        let background = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 620, height: 760))
        background.material = .underWindowBackground
        background.blendingMode = .behindWindow
        background.state = .active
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
        let icon = NSImageView(image: NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: nil)!)
        icon.contentTintColor = .controlAccentColor
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 32, weight: .medium)
        icon.widthAnchor.constraint(equalToConstant: 46).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 46).isActive = true
        let heading = vertical(spacing: 4)
        heading.addArrangedSubview(label("Finderium", size: 28, weight: .bold))
        heading.addArrangedSubview(label("Ваш Finder. Больше возможностей.", size: 13, secondary: true))
        header.addArrangedSubview(icon)
        header.addArrangedSubview(heading)
        stack.addArrangedSubview(header)

        let serviceRow = NSStackView()
        serviceRow.orientation = .horizontal
        serviceRow.spacing = 16
        let serviceText = vertical(spacing: 4)
        serviceLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        serviceDetail.font = .systemFont(ofSize: 11)
        serviceDetail.textColor = .secondaryLabelColor
        serviceText.addArrangedSubview(serviceLabel)
        serviceText.addArrangedSubview(serviceDetail)
        serviceRow.addArrangedSubview(serviceText)
        serviceRow.addArrangedSubview(NSView())
        serviceButton.target = self
        serviceButton.action = #selector(toggleService)
        serviceButton.bezelStyle = .rounded
        serviceButton.setContentHuggingPriority(.required, for: .horizontal)
        serviceRow.addArrangedSubview(serviceButton)
        addCard(serviceRow, to: stack)

        let shortcuts = vertical(spacing: 0)
        addSectionTitle("Сочетания клавиш", to: shortcuts)
        addToggle("Вырезать файлы", detail: "⌘X помечает выделенное, ⌘V перемещает в выбранную папку.",
            key: FinderiumDefaults.cutPaste, shortcut: "⌘X", to: shortcuts)
        addSeparator(to: shortcuts)
        addToggle("Параллельные области Finder", detail: "⌘U объединяет две соседние вкладки. Повторное нажатие разделяет их.",
            key: FinderiumDefaults.dualMode, shortcut: "⌘U", to: shortcuts)
        addSeparator(to: shortcuts)
        addToggle("Выбор вкладки по номеру", detail: "Заменяет штатные сочетания режимов просмотра Finder.",
            key: FinderiumDefaults.chromeDigits, shortcut: "⌘1–9", to: shortcuts)
        addCard(shortcuts, to: stack)

        let tabs = vertical(spacing: 0)
        addSectionTitle("Вкладки", to: tabs)
        addToggle("Использовать альтернативный вид", detail: "Прежние материалы, градиенты и свечение. Форму вкладок и прозрачность можно менять.", key: FinderiumDefaults.alternativeAppearance, to: tabs)
        addSeparator(to: tabs)
        addDesign("Дизайн Finder", key: FinderiumDefaults.finderDesign, to: tabs)
        addSeparator(to: tabs)
        addShape(to: tabs)
        addSeparator(to: tabs)
        addDesign("Цвет вкладок", key: FinderiumDefaults.tabDesign, to: tabs)
        tabs.addArrangedSubview(label("Дизайн Finder задаёт палитру окна и вкладок. Форму и цвет вкладок можно выбирать отдельно.", size: 11, secondary: true))
        addSeparator(to: tabs)
        addToggle("Liquid Glass", detail: "Размытие под областью файлов. Прозрачность настраивается отдельно.", key: FinderiumDefaults.liquidGlass, to: tabs)
        addSeparator(to: tabs)
        addToggle("Прозрачный фон", detail: "Включает прозрачность области файлов независимо от Liquid Glass.", key: FinderiumDefaults.clearGlass, to: tabs)
        addTransparency(to: tabs)
        addSeparator(to: tabs)
        addToggle("Окрашивать панель инструментов", detail: "Цветной градиент выбранной темы в обычном режиме.", key: FinderiumDefaults.toolbarTint, to: tabs)
        addToolbarTintIntensity(to: tabs)
        addSeparator(to: tabs)
        addToggle("Окрашивать область файлов", detail: "Мягкий цветной градиент выбранной темы. Работает и без прозрачности.", key: FinderiumDefaults.contentTint, to: tabs)
        addSeparator(to: tabs)
        addToggle("Цветовая маркировка вкладок", detail: "Тонкая цветная полоска над каждой вкладкой.", key: FinderiumDefaults.tabColors, to: tabs)
        addSeparator(to: tabs)
        addToggle("Включить вкладки Finderium", key: FinderiumDefaults.tabs, to: tabs)
        addSeparator(to: tabs)
        addToggle("Компактные вкладки", key: FinderiumDefaults.compactTabs, to: tabs)
        addSeparator(to: tabs)
        addToggle("Скрывать штатную строку вкладок", key: FinderiumDefaults.hideNativeTabBar, to: tabs)
        addCard(tabs, to: stack)

        let footer = vertical(spacing: 10)
        let note = NSTextField(wrappingLabelWithString:
            "Настройки сохраняются автоматически и применяются в Finder. ⌥Tab переключает активную область. Закрытие этого окна оставляет сервис в строке меню.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        footer.addArrangedSubview(note)
        messageLabel.font = .systemFont(ofSize: 11)
        messageLabel.textColor = .systemOrange
        footer.addArrangedSubview(messageLabel)
        let installRow = NSStackView()
        installRow.orientation = .horizontal
        installRow.spacing = 10
        installButton.target = self
        installButton.action = #selector(install)
        installButton.bezelStyle = .rounded
        uninstallButton.title = "Удалить расширение"
        uninstallButton.target = self
        uninstallButton.action = #selector(uninstall)
        uninstallButton.bezelStyle = .rounded
        installRow.addArrangedSubview(installButton)
        installRow.addArrangedSubview(uninstallButton)
        footer.addArrangedSubview(installRow)
        stack.addArrangedSubview(footer)
        for child in stack.arrangedSubviews { child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        view = background
        observers.append(NotificationCenter.default.addObserver(forName: .finderiumServiceChanged,
            object: service, queue: .main) { [weak self] _ in self?.refresh() })
        refresh()
    }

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
    private func addShape(to stack: NSStackView) {
        let popup = NSPopUpButton()
        popup.addItems(withTitles: FinderiumTabShape.allCases.map(\.title))
        popup.setAccessibilityLabel("Дизайн вкладок")
        popup.target = self
        popup.action = #selector(shapeChanged(_:))
        let row = NSStackView(views: [label("Дизайн вкладок", size: 13, weight: .medium), NSView(), popup])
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
        slider.setAccessibilityLabel("Прозрачность в процентах")
        let value = label("", size: 12, secondary: true)
        value.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let row = NSStackView(views: [label("Прозрачность", size: 12), slider, value])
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
    private func addToolbarTintIntensity(to stack: NSStackView) {
        let slider = NSSlider(value: Double(FinderiumDefaults.toolbarTintIntensity), minValue: 0, maxValue: 100,
            target: self, action: #selector(toolbarTintChanged(_:)))
        slider.isContinuous = false
        slider.setAccessibilityLabel("Интенсивность окраски панели инструментов в процентах")
        let value = label("", size: 12, secondary: true)
        value.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let row = NSStackView(views: [label("Интенсивность цвета", size: 12), slider, value])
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
        let alternative = FinderiumDefaults.flag(FinderiumDefaults.alternativeAppearance)
        shapePopup?.isEnabled = true
        switches[FinderiumDefaults.toolbarTint]?.isEnabled = !alternative
        toolbarTintRow?.isHidden = alternative || !FinderiumDefaults.flag(FinderiumDefaults.toolbarTint)
        toolbarTintSlider?.integerValue = FinderiumDefaults.toolbarTintIntensity
        toolbarTintLabel?.stringValue = "\(FinderiumDefaults.toolbarTintIntensity)%"
        transparencySlider?.isEnabled = true
        switches[FinderiumDefaults.liquidGlass]?.isEnabled = true
        switches[FinderiumDefaults.clearGlass]?.isEnabled = true
        for key in [FinderiumDefaults.contentTint, FinderiumDefaults.tabColors] {
            switches[key]?.isEnabled = !alternative
        }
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
            ? "Вырезано файлов: \(service.pendingCutCount). Откройте папку назначения и нажмите ⌘V."
            : Installer.isInstalled
            ? "Настройки применяются в открытых окнах Finder"
            : "Для первого запуска установите расширение Finder"
        serviceButton.title = service.requested && service.state != .stopped ? "Stop service" : "Start service"
        serviceButton.isEnabled = !service.isBusy && !installing
        installButton.title = Installer.isInstalled ? "Обновить расширение" : "Установить расширение"
        installButton.isEnabled = !installing
        uninstallButton.isEnabled = Installer.isInstalled && !installing
        for (key, toggle) in switches { toggle.state = FinderiumDefaults.flag(key) ? .on : .off }
        switches[FinderiumDefaults.compactTabs]?.isEnabled = FinderiumDefaults.flag(FinderiumDefaults.tabs)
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
    @objc private func install() {
        installing = true
        refresh()
        messageLabel.stringValue = "Установка расширения…"
        Installer.install { [weak self] error in
            guard let self else { return }
            self.installing = false
            self.messageLabel.stringValue = error ?? "Расширение установлено."
            if error == nil { self.service.start() }
            self.refresh()
        }
    }
    @objc private func uninstall() {
        installing = true
        refresh()
        Installer.uninstall { [weak self] error in
            guard let self else { return }
            self.installing = false
            self.messageLabel.stringValue = error ?? "Расширение удалено."
            if error == nil { self.service.stop() }
            self.refresh()
        }
    }
}
