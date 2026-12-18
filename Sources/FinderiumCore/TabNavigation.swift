public enum TabDirection { case previous, next }

public func adjacentTab(selected: [Bool], direction: TabDirection) -> Int? {
    let active = selected.indices.filter { selected[$0] }
    guard selected.count > 1, active.count == 1 else { return nil }
    let step = direction == .next ? 1 : selected.count - 1
    return (active[0] + step) % selected.count
}

/// In-memory intent only. The caller clears it on disable or Finder termination.
public struct MoveIntent {
    private var changeCount: Int?
    public init() {}
    public mutating func mark(pasteboardChangeCount: Int) { changeCount = pasteboardChangeCount }
    public mutating func clear() { changeCount = nil }
    public mutating func consume(pasteboardChangeCount: Int) -> Bool {
        defer { clear() }
        return changeCount == pasteboardChangeCount
    }
}
