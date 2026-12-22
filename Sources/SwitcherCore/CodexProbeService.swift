import AppKit
import CryptoKit
import Darwin
import Foundation

public enum CodexBinaryLocator {
    private static let appRelativePaths = [
        "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
        "Contents/Resources/codex-cli/bin/codex",
        "Contents/Resources/codex"
    ]

    public static func locate() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let applications = [
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex"),
            URL(fileURLWithPath: "/Applications/ChatGPT.app"),
            URL(fileURLWithPath: "/Applications/Codex.app"),
            home.appendingPathComponent("Applications/ChatGPT.app"),
            home.appendingPathComponent("Applications/Codex.app")
        ].compactMap { $0 }
        let fallbackBinaries = [
            URL(fileURLWithPath: "/opt/homebrew/bin/codex"),
            URL(fileURLWithPath: "/usr/local/bin/codex"),
            home.appendingPathComponent(".local/bin/codex")
        ]

        return locate(applications: applications, fallbackBinaries: fallbackBinaries)
    }

    static func locate(applications: [URL], fallbackBinaries: [URL]) -> URL? {
        let fileManager = FileManager.default
        // The desktop app now bundles a native CLI under codex-cli. Prefer it
        // over a separately installed npm launcher, which may require Node.
        for relativePath in appRelativePaths {
            for application in applications {
                let candidate = application.appendingPathComponent(relativePath)
                if fileManager.isExecutableFile(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        return fallbackBinaries.first {
            fileManager.isExecutableFile(atPath: $0.path)
        }
    }
}

public final class CodexProbeService {
    private let binaryURL: URL?

    public init(binaryURL: URL? = nil) {
        self.binaryURL = binaryURL
    }


    // Give each CLI its own persistent home. Only the CLI handles sign-in data.
    public func probe(home: URL, timeout: TimeInterval = 15) throws -> Reading {
        let replies = try request(home:home, quota:true, timeout:timeout)
        guard let quota = replies.1 else { throw MeterError.offline }
        return try Self.parse(account:replies.0, response:quota)
    }

    // Local preflight only. Switching should still work when usage is rate limited.
    public func loginIdentity(home: URL, timeout: TimeInterval = 5) throws -> String {
        let reply = try request(home:home, quota:false, timeout:timeout).0
        guard reply["error"] == nil else { throw MeterError.offline }
        return try Self.maskedAccount(reply).identity
    }

    func historyRequest(home:URL, identity:String, method:String, parameters:[String:Any]) throws -> [String:Any] {
        guard method == "thread/list" || method == "thread/turns/list" else { throw MeterError.offline }
        let replies = try request(home:home, quota:false, timeout:25, history:(method,parameters))
        guard try Self.maskedAccount(replies.0).identity == identity else { throw MeterError.signedOut }
        guard let result = replies.1?["result"] as? [String:Any] else { throw MeterError.offline }
        return result
    }

    func setThreadName(home:URL,identity:String,id:String,name:String) throws {
        guard try loginIdentity(home:home) == identity else { throw MeterError.signedOut }
        let responses = try request(home:home,quota:false,timeout:20,history:("thread/name/set",["threadId":id,"name":name]))
        guard try Self.maskedAccount(responses.0).identity == identity, responses.1?["result"] != nil else { throw MeterError.offline }
    }

    private func request(home:URL, quota:Bool, timeout:TimeInterval, history:(String,[String:Any])? = nil) throws -> ([String:Any], [String:Any]?) {
        guard let binaryURL = binaryURL ?? CodexBinaryLocator.locate() else {
            throw MeterError.missing
        }
        guard FileManager.default.fileExists(atPath: home.appendingPathComponent("auth.json").path) else {
            throw MeterError.signedOut
        }

        let process = Process()
        let inputPipe = Pipe()
        let outputPipe = Pipe()

        let collector = ProtocolResponseCollector(expectedIDs: quota || history != nil ? [1, 2] : [1])


        process.executableURL = binaryURL
        process.arguments = ["-c", "cli_auth_credentials_store=\"file\"", "app-server", "--stdio"]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment
        environment["CODEX_HOME"] = home.path
        for key in ["CODEX_ACCESS_TOKEN", "CODEX_API_KEY", "OPENAI_API_KEY"] {
            environment.removeValue(forKey: key)
        }
        environment["NO_COLOR"] = "1"
        process.environment = environment

        outputPipe.fileHandleForReading.readabilityHandler = { handle in
            collector.accept(handle.availableData)
        }
        process.terminationHandler = { _ in
            collector.processEnded()
        }

        do {
            try process.run()
            var requests = Self.protocolRequests(quota:quota)
            if let (method,parameters) = history {
                requests += try JSONSerialization.data(withJSONObject:["id":2,"method":method,"params":parameters])
                requests.append(10)
            }
            try inputPipe.fileHandleForWriting.write(contentsOf: requests)
        } catch {
            outputPipe.fileHandleForReading.readabilityHandler = nil
            if process.isRunning { process.terminate() }
            throw MeterError.offline
        }

        let completed = collector.wait(timeout: timeout)

        try? inputPipe.fileHandleForWriting.close()
        if process.isRunning {
            process.terminate()
        }

        for _ in 0..<12 where process.isRunning { Thread.sleep(forTimeInterval: 0.05) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        outputPipe.fileHandleForReading.readabilityHandler = nil
        guard completed, let account = collector.response(for: 1) else { throw MeterError.offline }
        return (account, collector.response(for: 2))
    }

    public static func parse(account: [String: Any], response: [String: Any]) throws -> Reading {
        for reply in [account, response] {
            if let message = errorMessage(in: reply)?.lowercased() {
                if ["401", "unauthorized", "revoked", "expired", "not logged in", "not authenticated", "sign in", "invalid_grant"].contains(where: message.contains) {
                    throw MeterError.signedOut
                }
                if message.contains("429") { throw MeterError.throttled }
                throw MeterError.offline
            }
        }
        let masked = try maskedAccount(account)
        guard let raw = response["result"] as? [String: Any],
              let snapshot = ((raw["rateLimitsByLimitId"] as? [String: Any])?["codex"] ?? raw["rateLimits"]) as? [String: Any]
        else { throw MeterError.noWindows }
        var q = parseQuota(snapshot, fallbackPlan: masked.plan)
        guard q.primary != nil || q.secondary != nil else { throw MeterError.noWindows }
        let resets = raw["rateLimitResetCredits"] as? [String: Any]
        q.resetCount = (resets?["availableCount"] as? NSNumber)?.intValue
        let credits = resets?["credits"] as? [[String: Any]] ?? []
        q.nextExpiry = credits.compactMap { ($0["expiresAt"] as? NSNumber)?.doubleValue }
            .map { Date(timeIntervalSince1970: $0) }.filter { $0 > Date() }.min()
        return Reading(identity: masked.identity, alias: masked.alias, quota: q)
    }

    private static func maskedAccount(_ account:[String:Any]) throws -> (identity:String, alias:String, plan:String?) {
        guard let result = account["result"] as? [String: Any],
              let user = result["account"] as? [String: Any], user["type"] as? String == "chatgpt",
              let email = (user["email"] as? String)?.lowercased(), !email.isEmpty
        else { throw MeterError.signedOut }
        let digest = SHA256.hash(data: Data(email.utf8)).prefix(16).map { String(format:"%02x", $0) }.joined()
        let name = email.prefix(while: { $0 != "@" })
        return (digest, String(name.prefix(5)) + "…", user["planType"] as? String)
    }

    private static func protocolRequests(quota:Bool) -> Data {
        let lines = [
            "{\"method\":\"initialize\",\"id\":0,\"params\":{\"clientInfo\":{\"name\":\"codex-account-switcher\",\"title\":\"Codex Account Switcher\",\"version\":\"0.3.4\"},\"capabilities\":{\"experimentalApi\":true,\"requestAttestation\":false}}}",
            "{\"method\":\"initialized\"}",
            "{\"method\":\"account/read\",\"id\":1,\"params\":{\"refreshToken\":false}}",
            "{\"method\":\"account/rateLimits/read\",\"id\":2}"
        ]
        return Data((lines.prefix(quota ? 4 : 3).joined(separator: "\n") + "\n").utf8)
    }

    private static func errorMessage(in response: [String: Any]?) -> String? {
        guard let error = response?["error"] else { return nil }
        if let dictionary = error as? [String: Any] {
            if let message = dictionary["message"] as? String {
                return message
            }
            if let data = try? JSONSerialization.data(withJSONObject: dictionary),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
        }
        return String(describing: error)
    }

    private static func parseQuota(
        _ snapshot: [String: Any],
        fallbackPlan: String?
    ) -> QuotaSnapshot {
        let credits = snapshot["credits"] as? [String: Any]
        return QuotaSnapshot(
            limitID: snapshot["limitId"] as? String,
            limitName: snapshot["limitName"] as? String,
            planType: snapshot["planType"] as? String ?? fallbackPlan,
            primary: parseWindow(snapshot["primary"]),
            secondary: parseWindow(snapshot["secondary"]),
            hasCredits: credits?["hasCredits"] as? Bool,
            unlimitedCredits: credits?["unlimited"] as? Bool,
            creditBalance: credits?["balance"] as? String,
            reachedReason: snapshot["rateLimitReachedType"] as? String,
            checkedAt: Date()
        )
    }

    private static func parseWindow(_ value: Any?) -> RateWindow? {
        guard
            let dictionary = value as? [String: Any],
            let used = dictionary["usedPercent"] as? NSNumber
        else {
            return nil
        }
        let duration = (dictionary["windowDurationMins"] as? NSNumber)?.intValue
        let resetTimestamp = (dictionary["resetsAt"] as? NSNumber)?.doubleValue
        return RateWindow(
            usedPercent: used.doubleValue,
            durationMinutes: duration,
            resetsAt: resetTimestamp.map { Date(timeIntervalSince1970: $0) }
        )
    }
}

private final class ProtocolResponseCollector {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private let expectedIDs: Set<Int>
    private var buffer = Data()
    private var responses: [Int: [String: Any]] = [:]
    private var didSignal = false

    init(expectedIDs: Set<Int>) {
        self.expectedIDs = expectedIDs
    }

    func accept(_ data: Data) {
        guard !data.isEmpty else {
            processEnded()
            return
        }

        lock.lock()
        buffer.append(data)
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[..<newlineIndex])
            buffer.removeSubrange(...newlineIndex)
            if
                !line.isEmpty,
                let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                let number = object["id"] as? NSNumber
            {
                responses[number.intValue] = object
            }
        }
        signalIfCompleteLocked()
        lock.unlock()
    }

    func processEnded() {
        lock.lock()
        if !didSignal {
            didSignal = true
            semaphore.signal()
        }
        lock.unlock()
    }

    func wait(timeout: TimeInterval) -> Bool {
        let result = semaphore.wait(timeout: .now() + timeout)
        guard result == .success else { return false }
        lock.lock()
        let complete = expectedIDs.isSubset(of: Set(responses.keys))
        lock.unlock()
        return complete
    }

    func response(for id: Int) -> [String: Any]? {
        lock.lock()
        let response = responses[id]
        lock.unlock()
        return response
    }

    private func signalIfCompleteLocked() {
        guard
            !didSignal,
            expectedIDs.isSubset(of: Set(responses.keys))
        else {
            return
        }
        didSignal = true
        semaphore.signal()
    }
}
