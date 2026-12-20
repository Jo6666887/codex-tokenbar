import Foundation

/// Projects the latest complete sample, including idle time since the weekly reset.
/// An estimate is display-only. It must never trigger an alert, reset or switch.
public enum WeeklyPace: Equatable, Sendable {
    case exhausted
    case warmingUp
    case unused
    case onTrack
    case early(Date)
    case left(Double)

    public static func estimate(_ window: RateWindow, checkedAt: Date, now: Date) -> WeeklyPace? {
        guard window.durationMinutes == 10080, let reset = window.resetsAt,
              (0..<900).contains(now.timeIntervalSince(checkedAt)), reset > now,
              (0...100).contains(window.usedPercent) else { return nil }
        let week: TimeInterval = 7 * 86400
        let elapsed = week - reset.timeIntervalSince(checkedAt)
        guard (0..<week).contains(elapsed) else { return nil }
        if window.usedPercent == 100 { return .exhausted }
        guard elapsed >= 3600 else { return .warmingUp }
        if window.usedPercent == 0 { return .unused }
        let projected = window.usedPercent * week / elapsed
        // Avoid reporting very small differences as a precise shortage or surplus.
        if abs(projected - 100) < 0.5 { return .onTrack }
        if projected < 100 { return .left(100 - projected) }
        let finish = checkedAt.addingTimeInterval(elapsed * window.remainingPercent / window.usedPercent)
        guard finish > now else { return nil }
        return .early(finish)
    }
}

public struct PaceLabel: Sendable {
    public let message: String
    public let detail: String
    public let hint: String
    public let warning: Bool
}

public extension RateWindow {
    func weeklyLabel(checkedAt: Date, now: Date) -> PaceLabel? {
        guard let pace = WeeklyPace.estimate(self, checkedAt: checkedAt, now: now),
              let reset = resetsAt else { return nil }
        let remaining = reset.timeIntervalSince(checkedAt)
        let days = (604800 - remaining) / 86400
        func pct(_ n: Double) -> String {
            n > 0 && n < 0.1 ? "<0.1%" : String(format: "%.1f%%", n)
        }
        let rate = days > 0 ? pct(usedPercent / days) : "—"
        let budget = remaining >= 86400 ? "剩下每天可用约 " + pct(remainingPercent * 86400 / remaining) : "距重置不足一天"
        let hint = "用本轮已用额度除以重置后经过的时间，按 7 天估算，含休息时间。\n按周总额计算，日均已用 " + rate + "，" + budget + "。\n北京时间，预测随额度刷新，实际以官方数据为准。"
        switch pace {
        case .exhausted:
            return PaceLabel(message:"本周已用完", detail:"等待重置", hint:"本轮周额度已耗尽。", warning:true)
        case .warmingUp:
            return PaceLabel(message:"刚重置，暂不预测", detail:"累计 1 小时后估算", hint:"本轮样本还太短。", warning:false)
        case .unused:
            return PaceLabel(message:"本周暂未消耗", detail:budget, hint:hint, warning:false)
        case .onTrack:
            return PaceLabel(message:"预计重置时刚好用完", detail:"日均 " + rate, hint:hint, warning:false)
        case .left(let left):
            let amount = left < 1 ? "<1%" : "\(min(99,Int(left.rounded())))%"
            return PaceLabel(message:"预计重置时剩 " + amount, detail:"日均 " + rate, hint:hint, warning:false)
        case .early(let stop):
            let ahead = QuotaTimeFormatter.countdown(until:reset, from:stop).replacingOccurrences(of:" ",with:"")
            return PaceLabel(message:"预计提前 " + ahead + " 用完", detail:Beijing.time(stop,day:true) + " 见底", hint:hint, warning:true)
        }
    }
}
