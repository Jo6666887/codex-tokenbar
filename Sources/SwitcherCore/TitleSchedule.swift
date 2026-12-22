import Foundation

public enum TitleSchedule {
    public static var calendar:Calendar {
        var c = Calendar(identifier:.gregorian)
        c.timeZone = TimeZone(identifier:"Asia/Shanghai")!
        return c
    }
    public static func due(at now:Date) -> Date {
        let c = calendar
        let tonight = c.date(bySettingHour:23,minute:0,second:0,of:now)!
        return now >= tonight ? tonight : c.date(byAdding:.day,value:-1,to:tonight)!
    }
    public static func since(at now:Date,previous:Date?,manual:Bool) -> Date {
        let start = calendar.startOfDay(for:now)
        guard let previous else { return start }
        return manual ? min(start,previous) : previous
    }
    public static func lastChat(_ turns:[[String:Any]]) -> Date? {
        let stamps = turns.compactMap { turn -> Double? in
            guard let items = turn["items"] as? [[String:Any]],items.contains(where:{
                ["userMessage","agentMessage"].contains($0["type"] as? String ?? "")
            }) else { return nil }
            return (turn["completedAt"] as? NSNumber ?? turn["startedAt"] as? NSNumber)?.doubleValue
        }
        return stamps.max().map { Date(timeIntervalSince1970:$0) }
    }
}
