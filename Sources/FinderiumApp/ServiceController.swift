import AppKit
import FinderiumCore

extension Notification.Name {
    static let finderiumServiceChanged = Notification.Name("FinderiumServiceChanged")
}

/// Coordinates the menu app with the extension already loaded inside Finder.
/// Stopping restores Finder in place; it does not unload code or restart Finder.
final class ServiceController {
    enum State: Equatable {
        case stopped, starting, running, stopping, unavailable(String)
    }

    private(set) var state: State = .stopped {
        didSet {
            if oldValue != state {
                NotificationCenter.default.post(name: .finderiumServiceChanged, object: self)
            }
        }
    }
    private(set) var pendingCutCount = 0 {
        didSet {
            if oldValue != pendingCutCount {
                NotificationCenter.default.post(name: .finderiumServiceChanged, object: self)
            }
        }
    }
    private var timer: Timer?
    private var finderObserver: NSObjectProtocol?
    private var deadline: Date?
    private var activationPending = false
    private var exitCompletion: (() -> Void)?
    private var exitFailure: ((String) -> Void)?
    private let now: () -> Date
    init(now: @escaping () -> Date = Date.init) { self.now = now }

    var requested: Bool { FinderiumDefaults.flag(FinderiumDefaults.service) }
    var isBusy: Bool { state == .starting || state == .stopping }
    var statusText: String {
        switch state {
        case .stopped: return L("Сервис остановлен")
        case .starting: return L("Запуск сервиса…")
        case .running: return pendingCutCount > 0 ? "\(L("Сервис работает")) · \(L("Cut files")): \(pendingCutCount)" : L("Сервис работает")
        case .stopping: return L("Остановка сервиса…")
        case .unavailable(let message): return L(message)
        }
    }

    func begin() {
        // The extension is stopped during app/system termination. Restore the
        // user's last Start/Stop choice independently of that temporary stop.
        FinderiumDefaults.set(FinderiumDefaults.shouldResumeService(), for: FinderiumDefaults.service)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        finderObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == "com.apple.finder", self?.requested == true else { return }
            self?.start()
        }
        if requested && Installer.isInstalled { start() }
    }

    deinit {
        timer?.invalidate()
        if let finderObserver { NSWorkspace.shared.notificationCenter.removeObserver(finderObserver) }
    }

    func start() {
        guard !isBusy else { return }
        guard Installer.isInstalled else {
            state = .unavailable("Установите расширение Finder в настройках")
            return
        }
        FinderiumDefaults.set(true, for: FinderiumDefaults.serviceResumeOnLaunch)
        FinderiumDefaults.set(true, for: FinderiumDefaults.service)
        state = .starting
        deadline = now().addingTimeInterval(5)
        if Installer.injectionPid != nil {
            refresh()
            return
        }
        activationPending = true
        Installer.activateInFinder { [weak self] error in
            guard let self else { return }
            self.activationPending = false
            if let error, self.requested {
                self.state = .unavailable(error)
                self.deadline = nil
            } else {
                self.refresh()
            }
        }
    }

    func extensionInstalled() {
        state = .stopped
        deadline = nil
        start()
    }

    func stop(preserveStartupState: Bool = false, failure: ((String) -> Void)? = nil, completion: (() -> Void)? = nil) {
        exitCompletion = completion
        exitFailure = failure
        FinderiumDefaults.set(preserveStartupState ? requested : false, for: FinderiumDefaults.serviceResumeOnLaunch)
        FinderiumDefaults.set(false, for: FinderiumDefaults.service)
        state = .stopping
        deadline = now().addingTimeInterval(5)
        refresh()
    }

    private func refresh() {
        pendingCutCount = requested ? Installer.pendingCutItemCount : 0
        if !requested {
            // No Finder process containing our extension also counts as stopped.
            if !activationPending && (Installer.injectionPid == nil || Installer.serviceAcknowledged == false) {
                state = .stopped
                deadline = nil
                let completion = exitCompletion
                exitCompletion = nil
                exitFailure = nil
                completion?()
                return
            }
        } else if Installer.serviceAcknowledged == true {
            state = .running
            deadline = nil
            return
        } else if state == .running {
            state = .unavailable("Finder перезапущен — ожидается запуск расширения")
        }
        if let deadline, now() > deadline {
            self.deadline = nil
            state = .unavailable(Installer.injectionPid != nil && Installer.serviceAcknowledged == nil
                ? "Обновите расширение Finder для управления сервисом"
                : "Finder не подтвердил изменение состояния сервиса")
            // Exit stays pending until Finder acknowledges stop or the user
            // explicitly cancels it. Never silently leave an active extension.
            if let failure = exitFailure {
                exitFailure = nil
                exitCompletion = nil
                failure(statusText)
            } else if exitCompletion != nil {
                let alert = NSAlert()
                alert.messageText = L("Не удалось подтвердить остановку Finderium")
                alert.informativeText = L("Проверьте установленную версию расширения. Приложение останется открытым.")
                alert.addButton(withTitle: "OK")
                alert.runModal()
                exitCompletion = nil
            }
        }
    }
}
