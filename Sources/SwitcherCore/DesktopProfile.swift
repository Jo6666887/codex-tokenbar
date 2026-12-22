import Foundation

public struct DesktopProfile: RawRepresentable, Equatable, Sendable {
    public static let names = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init)
    public let slot: Int?
    public static let main = DesktopProfile(slot:nil)
    public static let independentA = independent(0)
    public static let independentB = independent(1)

    private init(slot:Int?) { self.slot = slot }
    public static func independent(_ index:Int) -> Self {
        precondition(names.indices.contains(index))
        return Self(slot:index)
    }
    public var rawValue:String { slot.map { "independent" + Self.names[$0] } ?? "main" }
    public init?(rawValue:String) {
        if rawValue == "main" { self = .main }
        else if let index = Self.names.firstIndex(where:{ "independent" + $0 == rawValue }) {
            self = .independent(index)
        } else { return nil }
    }

    public static func homeName(_ index:Int) -> String {
        // B predates support for additional accounts.
        index == 1 ? "default" : names[index]
    }

    public static func target(slot: Int, mainSlot: Int?, hasIndependent: Bool) -> DesktopProfile? {
        guard names.indices.contains(slot) else { return nil }
        if slot == mainSlot { return .main }
        return hasIndependent ? independent(slot) : nil
    }

    public func dataPath(root: URL) -> URL? {
        slot.map { root.appendingPathComponent("Desktop" + Self.names[$0],isDirectory:true) }
    }

    // A third-party profile should never be selected as A.
    public static func identify(arguments: String, root: URL) -> DesktopProfile? {
        guard !arguments.isEmpty else { return nil }
        guard let range = arguments.range(of:"--user-data-dir=") else {
            return arguments.contains("--user-data-dir") ? nil : .main
        }
        let value = arguments[range.upperBound...]
        for index in names.indices {
            let p = independent(index)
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
