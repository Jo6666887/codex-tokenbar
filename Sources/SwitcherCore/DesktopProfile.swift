import Foundation

public enum DesktopProfile: String, CaseIterable, Sendable {
    case main, independentA, independentB

    public static func target(slot: Int, mainSlot: Int?, hasIndependent: Bool) -> DesktopProfile? {
        guard (0...1).contains(slot) else { return nil }
        if slot == mainSlot { return .main }
        guard hasIndependent else { return nil }
        return slot == 0 ? .independentA : .independentB
    }

    public func dataPath(root: URL) -> URL? {
        switch self {
        case .main: return nil
        case .independentA: return root.appendingPathComponent("DesktopA",isDirectory:true)
        case .independentB: return root.appendingPathComponent("DesktopB",isDirectory:true)
        }
    }

    // Only recognize our two explicit data directories and the ordinary desktop.
    // A third-party profile should never be selected as A.
    public static func identify(arguments: String, root: URL) -> DesktopProfile? {
        guard !arguments.isEmpty else { return nil }
        guard let range = arguments.range(of:"--user-data-dir=") else {
            return arguments.contains("--user-data-dir") ? nil : .main
        }
        let value = arguments[range.upperBound...]
        for p in [Self.independentA, .independentB] {
            guard let path = p.dataPath(root:root)?.path else { continue }
            if value == path || value.hasPrefix(path + " --") { return p }
        }
        return nil
    }
}

public enum Subscription {
    public static func name(_ raw: String) -> String {
        switch raw.lowercased() {
        case "pro": return "Pro 200"
        case "prolite", "pro_lite": return "Pro 100"
        case "promax": return "Pro 500"
        default: return raw.capitalized
        }
    }
}
