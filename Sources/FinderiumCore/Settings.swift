/// Shared preferences. The app writes them, the injected tweak reads them.
/// The domain must stay the same in both processes.

import Foundation

public enum FinderiumDefaults {
    public static let suite = "com.finderium.shared"

    public static let tabs = "tabsEnabled"
    public static let dualMode = "dualModeEnabled"
    public static let cutPaste = "cutPasteEnabled"
    public static let chromeDigits = "chromeDigitsEnabled"
    public static let compactTabs = "compactTabs"
    public static let hideNativeTabBar = "hideNativeTabBar"

    public static func defaults() -> UserDefaults {
        UserDefaults(suiteName: suite) ?? .standard
    }

    public static func registerDefaults() {
        defaults().register(defaults: [
            tabs: true,
            dualMode: true,
            cutPaste: true,
            chromeDigits: false,
            compactTabs: false,
            hideNativeTabBar: true
        ])
    }

    public static func flag(_ key: String) -> Bool {
        let store = defaults()
        if store.object(forKey: key) == nil { registerDefaults() }
        return store.bool(forKey: key)
    }
}
