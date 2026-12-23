import Foundation

/// Read only the desktop client's weekly quota snapshot. No session credentials required.
public struct GrokUsage {
    public let remaining: Double
    public let sampled: Date
    public let reset: Date
    private let expiry: Date

    private struct Cache: Decodable {
        struct Value: Decodable {
            struct Reading: Decodable {
                struct Usage: Decodable {
                    let percentUsed: Double
                    let nextResetMs: Double
                    let hasNonZeroIncludedLimit: Bool?
                    let readForTeamId: String?
                }
                let usage: Usage
                let readAtMs: Double
            }
            let kind: String
            let selectedTeamId: String?
            let reading: Reading
            let expiresAtMs: Double
        }
        let value: Value
    }

    public init?(payload: Data) {
        guard let v = try? JSONDecoder().decode(Cache.self, from: payload).value,
              v.kind == "present" else { return nil }
        let u = v.reading.usage
        guard v.selectedTeamId == u.readForTeamId, u.hasNonZeroIncludedLimit != false,
              (0...100).contains(u.percentUsed), v.reading.readAtMs > 0,
              u.nextResetMs > v.reading.readAtMs, u.nextResetMs < 253402300800000,
              v.expiresAtMs > v.reading.readAtMs else { return nil }
        remaining = 100 - u.percentUsed
        sampled = Date(timeIntervalSince1970: v.reading.readAtMs / 1000)
        reset = Date(timeIntervalSince1970: u.nextResetMs / 1000)
        expiry = Date(timeIntervalSince1970: v.expiresAtMs / 1000)
    }

    public func remaining(at now: Date) -> Double? {
        now >= sampled && now < min(reset, expiry) ? remaining : nil
    }

    public static func load(root: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Grok Bot")) -> GrokUsage? {
        struct Status: Decodable { let signedIn: Bool }
        guard let data = try? Data(contentsOf: root.appendingPathComponent("desktop-status.json")),
              (try? JSONDecoder().decode(Status.self, from: data))?.signedIn == true else { return nil }
        let directory = root.appendingPathComponent("sand-client-persistence")
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: Array(keys)) else { return nil }
        var match: GrokUsage?
        for file in files where file.pathExtension == "kblob" {
            guard let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true,
                  info.isSymbolicLink == false, let size = info.fileSize, size <= 65536,
                  let handle = try? FileHandle(forReadingFrom: file) else { continue }
            defer { try? handle.close() }
            guard let head = try? handle.read(upToCount: 512), let end = head.firstIndex(of: 10),
                  let name = try? JSONDecoder().decode(String.self, from: head.prefix(upTo: end)),
                  name.hasPrefix("sand.client.slice.account."), name.hasSuffix(".weekly-usage.cache")
            else { continue }
            // Don't guess the active account if multiple accounts have cached usage.
            guard match == nil, let tail = try? handle.read(upToCount: 65536) ?? Data(),
                  let usage = GrokUsage(payload: Data(head.dropFirst(end + 1)) + tail) else { return nil }
            match = usage
        }
        return match
    }
}
