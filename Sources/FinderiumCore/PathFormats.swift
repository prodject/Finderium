/// "Copy path" formats. UNC needs a known server and share,
/// so a local object never returns that format.

import Foundation

public enum PathFormat: String, CaseIterable {
    case posix
    case fileURL
    case terminal
    case unc
}

public func formatPath(_ posixPath: String, as format: PathFormat) -> String? {
    switch format {
    case .posix:
        return posixPath
    case .fileURL:
        return URL(fileURLWithPath: posixPath).absoluteString
    case .terminal:
        return terminalEscaped(posixPath)
    case .unc:
        // Local paths have no server or share. Caller passes a UNC value instead.
        return nil
    }
}

/// One literal shell argument for sh, bash and zsh.
public func terminalEscaped(_ path: String) -> String {
    if path.isEmpty { return "''" }
    return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// UNC path for a network object. Both parts must be non-empty.
public func uncPath(server: String, share: String, components: [String]) -> String? {
    let cleanServer = server.trimmingCharacters(in: .whitespaces)
    let cleanShare = share.trimmingCharacters(in: .whitespaces)
    guard !cleanServer.isEmpty, !cleanShare.isEmpty else { return nil }
    let tail = components.filter { !$0.isEmpty }.joined(separator: "\\")
    return "\\\\" + cleanServer + "\\" + cleanShare + (tail.isEmpty ? "" : "\\" + tail)
}
