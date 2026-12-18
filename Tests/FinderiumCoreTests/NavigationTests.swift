import FinderiumCore
import Foundation

@main
struct NavigationTests {
    static func main() {
        testAdjacentAndWrap()
        testAmbiguousOrMissingSelection()
        testMoveIntentIsSingleUse()
        testMoveIntentInvalidation()
        testShortcutTable()
        testChromeDigits()
        testPathFormats()
        testTerminalEscaping()
        testUNC()
        testServiceLaunchPreference()
        testLocalizationCatalogLoads()
        print("11 scenarios passed")
    }
    static func testLocalizationCatalogLoads() {
        // Loading the real catalog catches duplicate dictionary keys, which
        // otherwise trap before the menu bar app can finish initialization.
        precondition(["Later", "Позже"].contains(Localization.text("Later")))
        precondition(!Localization.text("Install update").isEmpty)
        precondition(!Localization.text("Replace Finder icon with app icon").isEmpty)
    }
    static func testServiceLaunchPreference() {
        let suite = "com.finderium.tests.service.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        precondition(FinderiumDefaults.shouldResumeService(in: store))
        store.set(false, forKey: FinderiumDefaults.service)
        precondition(!FinderiumDefaults.shouldResumeService(in: store))
        store.set(true, forKey: FinderiumDefaults.service)
        precondition(FinderiumDefaults.shouldResumeService(in: store))
        store.set(true, forKey: FinderiumDefaults.serviceResumeOnLaunch)
        store.set(false, forKey: FinderiumDefaults.service)
        precondition(FinderiumDefaults.shouldResumeService(in: store))
        store.set(false, forKey: FinderiumDefaults.serviceResumeOnLaunch)
        store.set(true, forKey: FinderiumDefaults.service)
        precondition(!FinderiumDefaults.shouldResumeService(in: store))
    }
    static func testAdjacentAndWrap() {
        precondition(adjacentTab(selected: [true,false,false], direction: .previous) == 2)
        precondition(adjacentTab(selected: [false,false,true], direction: .next) == 0)
        precondition(adjacentTab(selected: [false,true,false], direction: .next) == 2)
    }
    static func testAmbiguousOrMissingSelection() {
        for flags in [[], [true], [false,false], [true,true]] {
            precondition(adjacentTab(selected: flags, direction: .previous) == nil)
        }
    }
    static func testMoveIntentIsSingleUse() {
        var intent = MoveIntent()
        intent.mark(pasteboardChangeCount: 3)
        precondition(intent.consume(pasteboardChangeCount: 3))
        precondition(!intent.consume(pasteboardChangeCount: 3))
    }
    static func testMoveIntentInvalidation() {
        var intent = MoveIntent()
        intent.mark(pasteboardChangeCount: 4)
        precondition(!intent.consume(pasteboardChangeCount: 5))
        precondition(!intent.consume(pasteboardChangeCount: 4))
        intent.mark(pasteboardChangeCount: 6)
        intent.clear()
        precondition(!intent.consume(pasteboardChangeCount: 6))
    }
    static func testShortcutTable() {
        let profile = ShortcutProfile()
        precondition(profile.action(for: KeyCombo(key: "t", command: true)) == .newTab)
        precondition(profile.action(for: KeyCombo(key: "u", command: true)) == .toggleDualMode)
        precondition(profile.action(for: KeyCombo(key: "tab", option: true)) == .switchActivePane)
        precondition(profile.action(for: KeyCombo(key: "tab", control: true)) == .nextTab)
        precondition(profile.action(for: KeyCombo(key: "tab", control: true, shift: true)) == .previousTab)
        precondition(profile.action(for: KeyCombo(key: "x", command: true)) == .cutItems)
        precondition(profile.action(for: KeyCombo(key: "c", command: true)) == .copyItems)
        precondition(profile.action(for: KeyCombo(key: "v", command: true)) == .pasteItems)
        precondition(profile.action(for: KeyCombo(key: "t", command: true, shift: true)) == .reopenClosedTab)
        precondition(profile.action(for: KeyCombo(key: "u")) == nil)
        precondition(profile.action(for: KeyCombo(key: "x", command: true, option: true)) == nil)
    }
    static func testChromeDigits() {
        let off = ShortcutProfile()
        precondition(off.action(for: KeyCombo(key: "1", command: true)) == nil)
        let on = ShortcutProfile(chromeDigits: true)
        precondition(on.action(for: KeyCombo(key: "1", command: true)) == .selectTab(0))
        precondition(on.action(for: KeyCombo(key: "8", command: true)) == .selectTab(7))
        precondition(on.action(for: KeyCombo(key: "9", command: true)) == .lastTab)
        precondition(on.action(for: KeyCombo(key: "0", command: true)) == nil)
    }
    static func testPathFormats() {
        precondition(formatPath("/tmp/a b", as: .posix) == "/tmp/a b")
        precondition(formatPath("/tmp/a b", as: .fileURL) == "file:///tmp/a%20b")
        precondition(formatPath("/tmp/a b", as: .unc) == nil)
        precondition(formatPath("/tmp/a's", as: .terminal) == "'/tmp/a'\\''s'")
    }
    static func testTerminalEscaping() {
        precondition(terminalEscaped("/a b/$c") == "'/a b/$c'")
        precondition(terminalEscaped("") == "''")
    }
    static func testUNC() {
        precondition(uncPath(server: "nas", share: "media", components: ["a", "b"]) == "\\\\nas\\media\\a\\b")
        precondition(uncPath(server: " ", share: "media", components: []) == nil)
    }
}
