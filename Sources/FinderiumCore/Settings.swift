/// Shared preferences. The app writes them, the injected tweak reads them.
/// The domain must stay the same in both processes.

import Foundation

public enum FinderiumDesign: String, CaseIterable {
    case chromium, glacier, pearl, obsidian, candy, mist, aurora, twilight, spectrum
    public var title: String { rawValue.capitalized }
}

public enum FinderiumDefaults {
    public static let liquidGlass = "liquidGlassEnabled"
    public static let clearGlass = "clearGlassEnabled"
    public static let glassGlow = "glassGlowEnabled"
    public static let tabDesign = "tabDesign"
    public static let finderDesign = "finderDesign"

    public static func design(for key: String) -> FinderiumDesign {
        FinderiumDesign(rawValue: defaults().string(forKey: key) ?? "") ?? .chromium
    }

    public static func setDesign(_ design: FinderiumDesign, for key: String) {
        let store = defaults()
        store.set(design.rawValue, forKey: key)
        if key == finderDesign { store.set(design.rawValue, forKey: tabDesign) }
        store.synchronize()
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.finderium.preferencesChanged"), object: nil,
            userInfo: nil, deliverImmediately: true)
    }

    public static let suite = "com.finderium.shared"

    public static let service = "serviceEnabled"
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
            liquidGlass: true,
            clearGlass: true,
            glassGlow: true,
            service: true,
            tabs: true,
            dualMode: true,
            cutPaste: true,
            chromeDigits: false,
            compactTabs: false,
            hideNativeTabBar: true
        ])
    }

    public static func set(_ enabled: Bool, for key: String) {
        let store = defaults()
        store.set(enabled, forKey: key)
        store.synchronize()
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.finderium.preferencesChanged"), object: nil,
            userInfo: nil, deliverImmediately: true
        )
    }

    public static func flag(_ key: String) -> Bool {
        let store = defaults()
        if store.object(forKey: key) == nil { registerDefaults() }
        return store.bool(forKey: key)
    }
}
