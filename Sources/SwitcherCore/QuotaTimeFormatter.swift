import Foundation

public enum QuotaTimeFormatter {
    public struct Part: Equatable, Sendable {
        public let value: Int
        public let unit: String
        init(_ value: Int, _ unit: String) {
            self.value = value
            self.unit = unit
        }
    }
    public static func parts(until reset: Date, from now: Date) -> [Part] {
        let duration = reset.timeIntervalSince(now)
        guard duration > 0 else { return [] }
        let seconds = Int(duration)
        if seconds >= 86400 {
            let days = seconds / 86400
            let hours = (seconds / 3600) % 24
            return [Part(days,"天")] + (hours > 0 ? [Part(hours,"小时")] : [])
        }
        if seconds >= 3600 {
            let hours = seconds / 3600
            let minutes = (seconds / 60) % 60
            return [Part(hours,"小时")] + (minutes > 0 ? [Part(minutes,"分")] : [])
        }
        return [Part(max(1,seconds/60),"分钟")]
    }
    public static func compact(until reset: Date, from now: Date) -> String {
        let seconds = reset.timeIntervalSince(now)
        if seconds <= 0 { return "待核" }
        if seconds < 60 { return "<1分" }
        if seconds >= 86400 { return "\(Int(seconds/86400))天" }
        if seconds >= 3600 { return "\(Int(seconds/3600))时" }
        return "\(Int(seconds/60))分"
    }
    public static func countdown(until resetDate: Date, from referenceDate: Date = Date()) -> String {
        if resetDate <= referenceDate { return "等待核实" }
        if resetDate.timeIntervalSince(referenceDate) < 60 { return "不到 1 分钟" }
        return parts(until:resetDate,from:referenceDate).map { "\($0.value) \($0.unit)" }.joined(separator:" ")
    }
    public static func localStamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier:"zh_CN")
        f.timeZone = TimeZone(identifier:"Asia/Shanghai")
        f.dateFormat = "M月d日 E HH:mm"
        return f.string(from:date)
    }
}
