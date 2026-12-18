/// Keyboard handling for the injected Finder tweak.
/// The tweak reads the same table, so logic stays testable outside Finder.

public struct KeyCombo: Equatable, Hashable {
    public let key: String
    public let command: Bool
    public let option: Bool
    public let control: Bool
    public let shift: Bool

    public init(key: String, command: Bool = false, option: Bool = false, control: Bool = false, shift: Bool = false) {
        self.key = key.lowercased()
        self.command = command
        self.option = option
        self.control = control
        self.shift = shift
    }
}

public enum ShortcutAction: Equatable {
    case newTab
    case toggleDualMode
    case switchActivePane
    case nextTab
    case previousTab
    case lastTab
    case reopenClosedTab
    case cutItems
    case copyItems
    case pasteItems
    case selectTab(Int)
}

public struct ShortcutProfile: Equatable {
    /// Chrome digits: ⌘1…⌘8 select a tab, ⌘9 selects the last tab.
    public var chromeDigits: Bool
    /// Finder keeps ⌘1…⌘4 for view modes, so the default profile is off.
    public var digitTabCount: Int

    public init(chromeDigits: Bool = false, digitTabCount: Int = 8) {
        self.chromeDigits = chromeDigits
        self.digitTabCount = max(1, min(8, digitTabCount))
    }

    public func action(for combo: KeyCombo) -> ShortcutAction? {
        switch (combo.key, combo.command, combo.option, combo.control, combo.shift) {
        case ("t", true, false, false, false): return .newTab
        case ("u", true, false, false, false): return .toggleDualMode
        case ("tab", false, true, false, false): return .switchActivePane
        case ("tab", false, false, true, false): return .nextTab
        case ("tab", false, false, true, true): return .previousTab
        case ("t", true, false, false, true): return .reopenClosedTab
        case ("x", true, false, false, false): return .cutItems
        case ("c", true, false, false, false): return .copyItems
        case ("v", true, false, false, false): return .pasteItems
        default: break
        }

        guard chromeDigits, combo.command, !combo.option, !combo.control, !combo.shift,
              let number = Int(combo.key) else { return nil }
        if number == 9 { return .lastTab }
        if number >= 1 && number <= digitTabCount { return .selectTab(number - 1) }
        return nil
    }
}
