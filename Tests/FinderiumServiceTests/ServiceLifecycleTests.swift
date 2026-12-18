import AppKit

// In-memory adapters: exercise the production controller without changing the
// user's preferences, invoking the installer or communicating with Finder.
func L(_ text: String) -> String { text }
enum FinderiumDefaults {
    static let service = "serviceEnabled"
    static let serviceResumeOnLaunch = "serviceResumeOnLaunch"
    static var values: [String: Bool] = [:]
    static func flag(_ key: String) -> Bool { values[key] ?? true }
    static func set(_ value: Bool, for key: String) { values[key] = value }
    static func shouldResumeService() -> Bool { values[serviceResumeOnLaunch] ?? flag(service) }
}
enum Installer {
    static var isInstalled = true
    static var injectionPid: String? = "test-finder"
    static var pendingCutItemCount = 0
    static var serviceAcknowledged: Bool? { FinderiumDefaults.flag(FinderiumDefaults.service) }
    static func activateInFinder(completion: @escaping (String?) -> Void) { completion(nil) }
}

@main
struct ServiceLifecycleTests {
    static func main() {
        FinderiumDefaults.values = [FinderiumDefaults.service: true]
        let beforeRestart = ServiceController()
        beforeRestart.begin()
        precondition(beforeRestart.state == .running)
        var acknowledged = false
        beforeRestart.stop(preserveStartupState: true) { acknowledged = true }
        precondition(acknowledged && beforeRestart.state == .stopped)
        precondition(!beforeRestart.requested)
        precondition(FinderiumDefaults.shouldResumeService())

        let afterRestart = ServiceController()
        afterRestart.begin()
        precondition(afterRestart.requested && afterRestart.state == .running)
        afterRestart.stop()
        precondition(!FinderiumDefaults.shouldResumeService())
        let afterManualStop = ServiceController()
        afterManualStop.begin()
        precondition(!afterManualStop.requested && afterManualStop.state == .stopped)

        // The same shutdown path is used by application replacement/update.
        afterManualStop.start()
        afterManualStop.stop(preserveStartupState: true)
        let afterUpdate = ServiceController()
        afterUpdate.begin()
        precondition(afterUpdate.state == .running)
        afterUpdate.stop()

        // Migrate an installation that was explicitly stopped before upgrading.
        FinderiumDefaults.values = [FinderiumDefaults.service: false]
        let legacyStopped = ServiceController()
        legacyStopped.begin()
        precondition(!legacyStopped.requested && legacyStopped.state == .stopped)
        print("PASS: shutdown/relaunch, explicit Stop, start-after-stop, update/relaunch, legacy stopped state; no Finder changes")
    }
}
