/// Shared preferences. The app writes them, the injected tweak reads them.
/// The domain must stay the same in both processes.

import Foundation

public enum FinderiumTabShape: String, CaseIterable {
    case chromium, compact, capsule, slanted, rounded
    public var title: String {
        switch self {
        case .chromium: return "Chromium"
        case .compact: return L("Компактные")
        case .capsule: return L("Капсулы")
        case .slanted: return L("Скошенные")
        case .rounded: return L("Скруглённые")
        }
    }
    public static func legacy(_ design: FinderiumDesign) -> Self {
        switch design {
        case .mist, .minimalList: return .capsule
        case .spectrum, .colorRibbon: return .slanted
        case .obsidian, .charcoalDarkRU, .midnightBlue: return .compact
        default: return .chromium
        }
    }
}

public enum FinderiumDensity: String, CaseIterable {
    case compact, `default`, comfortable
    public var title: String {
        switch self {
        case .compact: return L("Compact")
        case .default: return L("Default")
        case .comfortable: return L("Comfortable")
        }
    }
}

public enum FinderiumDefaults {
    public static let interfaceDensity = "interfaceDensity"
    public static var density: FinderiumDensity {
        FinderiumDensity(rawValue: defaults().string(forKey: interfaceDensity) ?? "") ?? .default
    }
    public static func setDensity(_ density: FinderiumDensity) {
        setValue(density.rawValue, for: interfaceDensity)
    }

    public static let alternativeAppearance = "alternativeAppearanceEnabled"
    public static let liquidGlass = "liquidGlassEnabled"
    public static let clearGlass = "clearGlassEnabled"
    public static let toolbarTint = "toolbarTintEnabled"
    public static let toolbarTintPercent = "toolbarTintPercent"
    public static let toolbarIconScalePercent = "toolbarIconScalePercent"
    public static let contentTint = "contentTintEnabled"
    public static let tabColors = "tabColorsEnabled"
    public static let tabShape = "tabShape"
    public static let transparencyPercent = "transparencyPercent"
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

    public static var shape: FinderiumTabShape {
        FinderiumTabShape(rawValue: defaults().string(forKey: tabShape) ?? "")
            ?? .legacy(design(for: tabDesign))
    }
    public static var transparency: Int {
        let value = defaults().object(forKey: transparencyPercent) as? NSNumber
        return min(100, max(0, value?.intValue ?? 60))
    }
    public static var toolbarIconScale: Int {
        let value = defaults().object(forKey: toolbarIconScalePercent) as? NSNumber
        let percent = value?.doubleValue ?? 100
        guard percent.isFinite else { return 100 }
        return Int(min(125, max(80, percent)).rounded())
    }
    public static func setToolbarIconScale(_ percent: Int) {
        setValue(min(125, max(80, percent)), for: toolbarIconScalePercent)
    }
    public static var toolbarTintIntensity: Int {
        let value = defaults().object(forKey: toolbarTintPercent) as? NSNumber
        return min(100, max(0, value?.intValue ?? 60))
    }
    public static func setToolbarTintIntensity(_ percent: Int) {
        setValue(min(100, max(0, percent)), for: toolbarTintPercent)
    }
    public static func setShape(_ shape: FinderiumTabShape) {
        setValue(shape.rawValue, for: tabShape)
    }
    public static func setTransparency(_ percent: Int) {
        setValue(min(100, max(0, percent)), for: transparencyPercent)
    }
    private static func setValue(_ value: Any, for key: String) {
        let store = defaults()
        store.set(value, forKey: key)
        store.synchronize()
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.finderium.preferencesChanged"), object: nil,
            userInfo: nil, deliverImmediately: true)
    }

    public static let suite = "com.finderium.shared"

    public static let service = "serviceEnabled"
    public static let serviceResumeOnLaunch = "serviceResumeOnLaunch"
    public static let replaceFinderIcon = "replaceFinderIcon"
    /// Older installations only stored the extension's live enable flag.
    public static func shouldResumeService(in store: UserDefaults? = nil) -> Bool {
        let store = store ?? defaults()
        if let saved = store.object(forKey: serviceResumeOnLaunch) as? Bool { return saved }
        return store.object(forKey: service) as? Bool ?? true
    }
    public static let tabs = "tabsEnabled"
    public static let dualMode = "dualModeEnabled"
    public static let cutPaste = "cutPasteEnabled"
    public static let chromeDigits = "chromeDigitsEnabled"
    public static let compactTabs = "compactTabs"
    public static let addressBar = "addressBarEnabled"
    public static let singleWindow = "singleWindowEnabled"
    public static let hideNativeTabBar = "hideNativeTabBar"

    public static func defaults() -> UserDefaults {
        UserDefaults(suiteName: suite) ?? .standard
    }

    public static func registerDefaults() {
        let store = defaults()
        // The appearance switch has been retired. Do not retain a hidden
        // renderer selection that disables the visible effect controls.
        if store.bool(forKey: alternativeAppearance) {
            store.set(false, forKey: alternativeAppearance)
            store.synchronize()
        }
        if store.object(forKey: tabShape) == nil {
            store.set(FinderiumTabShape.legacy(design(for: tabDesign)).rawValue, forKey: tabShape)
            store.synchronize()
        }
        store.register(defaults: [
            interfaceDensity: FinderiumDensity.default.rawValue,
            liquidGlass: false,
            clearGlass: false,
            transparencyPercent: 60,
            toolbarTint: false,
            toolbarTintPercent: 60,
            toolbarIconScalePercent: 100,
            contentTint: false,
            tabColors: false,
            service: true,
            replaceFinderIcon: false,
            tabs: true,
            dualMode: true,
            cutPaste: true,
            chromeDigits: false,
            compactTabs: false,
            addressBar: false,
            singleWindow: false,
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
