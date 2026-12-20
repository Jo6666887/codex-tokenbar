import Foundation

public enum AccountHealth: String, Codable, CaseIterable, Sendable {
    case unchecked
    case available
    case unavailable
    case expired
}

public struct RateWindow: Codable, Equatable, Sendable {
    public var usedPercent: Double
    public var durationMinutes: Int?
    public var resetsAt: Date?

    public init(usedPercent: Double, durationMinutes: Int?, resetsAt: Date?) {
        self.usedPercent = usedPercent
        self.durationMinutes = durationMinutes
        self.resetsAt = resetsAt
    }

    public var remainingPercent: Double {
        min(100, max(0, 100 - usedPercent))
    }
}

public struct QuotaSnapshot: Codable, Equatable, Sendable {
    public var limitID: String?
    public var limitName: String?
    public var planType: String?
    public var primary: RateWindow?
    public var secondary: RateWindow?
    public var hasCredits: Bool?
    public var unlimitedCredits: Bool?
    public var creditBalance: String?
    public var reachedReason: String?
    public var resetCount: Int?
    public var nextExpiry: Date?
    public var checkedAt: Date

    public init(
        limitID: String? = nil,
        limitName: String? = nil,
        planType: String? = nil,
        primary: RateWindow? = nil,
        secondary: RateWindow? = nil,
        hasCredits: Bool? = nil,
        unlimitedCredits: Bool? = nil,
        creditBalance: String? = nil,
        reachedReason: String? = nil,
        checkedAt: Date = Date()
    ) {
        self.limitID = limitID
        self.limitName = limitName
        self.planType = planType
        self.primary = primary
        self.secondary = secondary
        self.hasCredits = hasCredits
        self.unlimitedCredits = unlimitedCredits
        self.creditBalance = creditBalance
        self.reachedReason = reachedReason
        self.checkedAt = checkedAt
    }
}


public enum SwitcherError: LocalizedError {
    case codexBinaryMissing
    case fileOperation(String)
    public var errorDescription: String? {
        switch self {
        case .codexBinaryMissing: return "未找到 Codex，请检查 ChatGPT 是否已安装。"
        case .fileOperation: return "无法启动独立登录，请检查本机目录权限。"
        }
    }
}

public struct Reading: Codable, Equatable, Sendable {
    public let identity: String
    public let alias: String
    public var quota: QuotaSnapshot
    public init(identity: String, alias: String, quota: QuotaSnapshot) {
        self.identity = identity
        self.alias = alias
        self.quota = quota
    }
}

public enum MeterError: Error, Equatable {
    case signedOut, offline, missing, noWindows, throttled
    public var label: String {
        switch self {
        case .signedOut: return "需要重新登录"
        case .offline: return "连接失败，稍后重试"
        case .missing: return "未找到 Codex"
        case .noWindows: return "官方未返回额度"
        case .throttled: return "查询受限，稍后重试"
        }
    }
}

public extension Reading {
    func canUse(other: Reading?) -> Bool { other?.identity != identity }
}
