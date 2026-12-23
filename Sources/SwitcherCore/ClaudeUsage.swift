import Foundation

public struct ClaudeUsage: Codable {
    public struct Window: Codable {
        public let used_percentage: Double
        public let resets_at: Double
        public var reset: Date { Date(timeIntervalSince1970: resets_at) }
        public func remaining(at now: Date) -> Double? {
            guard (0...100).contains(used_percentage), resets_at < 253402300800, reset > now else { return nil }
            return 100 - used_percentage
        }
    }

    public let five_hour: Window?
    public let seven_day: Window?
    public let sampled: Date

    private struct Payload: Decodable {
        struct Limits: Decodable {
            let five_hour: Window?
            let seven_day: Window?
            enum CodingKeys: CodingKey { case five_hour, seven_day }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                five_hour = try? c.decode(Window.self, forKey: .five_hour)
                seven_day = try? c.decode(Window.self, forKey: .seven_day)
            }
        }
        let rate_limits: Limits?
    }

    public init(input: Data, now: Date) throws {
        let limits = try JSONDecoder().decode(Payload.self, from: input).rate_limits
        five_hour = limits?.five_hour
        seven_day = limits?.seven_day
        sampled = now
    }

    public static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/CodexMeter/ClaudeUsage.json")
    }

    public static func capture() throws {
        let sample = try ClaudeUsage(input: FileHandle.standardInput.readDataToEndOfFile(), now: Date())
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(sample).write(to: file, options: .atomic)
        let labels = [("5h", sample.five_hour), ("7d", sample.seven_day)].compactMap { name, window -> String? in
            guard let value = window?.remaining(at: sample.sampled) else { return nil }
            return "\(name) \(value.formatted(.number.precision(.fractionLength(0...1))))%"
        }
        print(labels.isEmpty ? "Claude Code" : "剩余 " + labels.joined(separator: " · "))
    }
}
