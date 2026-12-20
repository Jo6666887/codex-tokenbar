import Foundation

public enum Beijing {
    public static func time(_ date: Date, day: Bool = false) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = day ? "M/d HH:mm" : "HH:mm"
        return f.string(from: date)
    }
}

public extension RateWindow {
    var name: String {
        guard let m = durationMinutes, m > 0 else { return "额度" }
        switch m {
        case 10080: return "每周"
        case 1440: return "每天"
        case _ where m % 1440 == 0: return "\(m/1440) 天"
        case _ where m % 60 == 0: return "\(m/60) 小时"
        default: return "\(m) 分钟"
        }
    }
    var percent: String {
        if remainingPercent > 0 && remainingPercent < 1 { return "<1%" }
        return "\(Int(remainingPercent.rounded(.down)))%"
    }
}
public extension QuotaSnapshot {
    var windows: [RateWindow] { [primary, secondary].compactMap { $0 } }
    var tightest: RateWindow? { windows.min { $0.remainingPercent < $1.remainingPercent } }
    func fresh(_ now: Date) -> Bool {
        now.timeIntervalSince(checkedAt) < 900 &&
            windows.allSatisfy { ($0.resetsAt ?? .distantFuture) > now }
    }
}

public struct Notice: Equatable, Codable, Sendable {
    public let key, title, body: String
    public init(_ key: String, _ title: String, _ body: String) {
        self.key = key
        self.title = title
        self.body = body
    }
}

public enum Changes {
    public static func evaluate(_ reading: Reading, previous: Reading?, slot: String, at now: Date) -> [Notice] {
        let q = reading.quota
        let old = previous.flatMap { $0.identity == reading.identity ? $0.quota : nil }
        let base = reading.identity
        guard q.fresh(now) else { return [] }
        var output = [Notice]()
        if let n = q.resetCount, n > (old?.resetCount ?? 0) {
            output.append(Notice("\(base).bank.\(n).\(Int((q.nextExpiry ?? now).timeIntervalSince1970/86400))",
                                 "\(slot) 有 \(n) 次可用重置", "需手动使用，当前额度不会因此自动回升。"))
        }
        if let exp = q.nextExpiry, (q.resetCount ?? 0) > 0, (0...86400).contains(exp.timeIntervalSince(now)) {
            output.append(Notice("\(base).expires.\(Int(exp.timeIntervalSince1970))",
                                 "\(slot) 有重置机会即将到期", "最早于 \(Beijing.time(exp, day: true)) 到期，可在 ChatGPT 用量设置中查看。"))
        }
        for w in q.windows {
            let before = old?.windows.first { $0.durationMinutes == w.durationMinutes }
            let end = w.resetsAt.map { Int($0.timeIntervalSince1970) } ?? Int(now.timeIntervalSince1970/86400)
            let key = "\(base).\(w.durationMinutes ?? -1).\(end)"
            let t = w.resetsAt.map { Beijing.time($0, day: true) } ?? ""
            let suffix = t.isEmpty ? "" : "，预计 \(t) 重置"
            let prefix = "\(slot) · \(w.name)"
            if w.remainingPercent <= 20 {
                let level = w.remainingPercent == 0 ? "empty" : "low"
                output.append(Notice("\(key).\(level)", "\(prefix)额度剩 \(w.percent)", "当前可用 \(w.percent)\(suffix)。"))
            }
            if let date = w.resetsAt, (0...1800).contains(date.timeIntervalSince(now)) {
                output.append(Notice("\(key).soon", "\(prefix)额度即将重置", "还剩 \(w.percent)，预计 \(t) 重置。"))
            }
            if let b = before, w.remainingPercent > b.remainingPercent,
                (w.remainingPercent - b.remainingPercent >= 5 ||
                 b.resetsAt.map({ $0 <= now }) == true || w.remainingPercent == 100 || b.remainingPercent == 0) {
                output.append(Notice("\(key).back.\(Int(w.remainingPercent/10))", "\(prefix)额度已回升",
                                     "实测从 \(b.percent) 升至 \(w.percent)\(suffix)。"))
            }
        }
        return output
    }
}

public struct Signal: Codable, Equatable, Sendable {
    public let at: Date
    public let url: URL
    public let kind: String
    public let summary: String
    public var id: String { "\(url.lastPathComponent)-\(kind)" }
    public var title: String {
        switch kind {
        case "reset": return "公开重置消息"
        case "bank": return "赠送重置机会"
        case "boost": return "临时提额消息"
        default: return "重置预告"
        }
    }
    public var chinese: String {
        if summary.unicodeScalars.contains(where:{ (0x4e00...0x9fff).contains($0.value) }) { return summary }
        switch kind {
        case "watch": return "出现新的公开预告，生效时间和范围请看原帖。"
        case "bank": return "有发放重置机会的消息，请查看账号的可用次数。"
        case "boost": return "出现临时提额消息，适用套餐请看原帖。"
        default: return "有重置完成的消息，请查看两个账号的实际剩余额度。"
        }
    }
    public var notice: Notice {
        let detail = kind == "watch" ? "尚未确认到账" : "是否覆盖你的账号以实测为准"
        return Notice("news.\(id)", "Codex · \(title)", "\(detail)。\(chinese.prefix(92))")
    }
}
public struct Feed: Sendable {
    public let checked: Date
    public let events: [Signal]
    public let degraded: Bool
}
public enum News {
    public enum Source: String, CaseIterable, Sendable {
        case radar = "https://resetradar.wiki/api/resets.json"
        case tracker = "https://codex-reset.com/api/forecast"
        case github = "https://raw.githubusercontent.com/YichangLIU0/codex-reset-monitor/monitor-state/status.json"
    }
    static func date(_ s: Any?) -> Date? {
        guard let raw = s as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
    }
    static func event(_ url: Any?, _ stamp: Any?, _ kind: String, _ text: Any?) -> Signal? {
        guard let value = url as? String,
              value.range(of: #"^https://x\.com/(thsottiaux|sama|gdb|OpenAI|OpenAIDevs|dkundel|OpenAI_Codex|codex)/status/[0-9]{12,24}$"#, options: [.regularExpression,.caseInsensitive]) != nil,
              let link = URL(string:value), let at = date(stamp) else { return nil }
        let summary = (text as? String ?? "").components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty && !$0.hasPrefix("https://") }.joined(separator: " ")
        return Signal(at: at, url: link, kind: kind, summary: String(summary.prefix(250)))
    }
    public static func parse(_ data: Data, source: Source) -> Feed? {
        typealias Dict = [String:Any]
        guard data.count < 1_000_000, let d = try? JSONSerialization.jsonObject(with: data) as? Dict else { return nil }
        var items = [Signal]()
        switch source {
        case .radar:
            guard let products = d["products"] as? [Dict],
                  let codex = products.first(where: { $0["id"] as? String == "codex" }),
                  let events = codex["events"] as? [Dict] else { return nil }
            for record in events.prefix(12) {
                guard let sources = record["sources"] as? [Dict],
                      let source = sources.first(where: { $0["profileOnly"] as? Bool != true }),
                      let note = record["noteZh"] as? String, !note.isEmpty else { continue }
                let kind: String
                switch record["kind"] as? String {
                case "usage_reset":
                    let pending = record["timestampBasis"] as? String == "announcement" &&
                        !["确认完成","全部推送完成","已生效","已重置","已到账","已完成"].contains(where:note.contains)
                    kind = pending ? "watch" : "reset"
                case "reset_card": kind = "bank"
                case "special","other","limit_increase","boost":
                    guard ["提额","提升额度","额度翻倍","双倍额度","上限提高","提高上限","限时加量"].contains(where:note.contains) else { continue }
                    kind = "boost"
                default: continue
                }
                if let signal = event(source["url"],source["date"] ?? record["date"],kind,note) {
                    items.append(signal)
                }
            }
            // This feed timestamps each public post, not the site's own checks.
            return Feed(checked: Date(), events:items, degraded:false)
        case .github:
            guard let monitor = d["monitor"] as? Dict, let checked = date(monitor["lastSuccessAt"]),
                  let recent = d["recent"] as? [Dict] else { return nil }
            for p in recent {
                let text = p["text"] as? String ?? ""
                for ev in p["events"] as? [Dict] ?? [] {
                    let status = ev["status"] as? String ?? ""
                    let type = ev["type"] as? String ?? ""
                    let kind: String
                    if type == "bank_credit" && ["announced","scheduled","completed"].contains(status) { kind = "bank" }
                    else if type == "reset" && ["announced","scheduled","completed"].contains(status) {
                        kind = status == "completed" ? "reset" : "watch"
                    } else if ["capacity_increase","limit_increase","boost"].contains(type) && status != "uncertain" {
                        kind = "boost"
                    } else { continue }
                    if let item = event(p["url"], p["postCreatedAt"], kind, ev["evidence"] ?? text) { items.append(item) }
                }
            }
            let degraded = (monitor["lastRunStatus"] as? String ?? "").contains("degraded")
            return Feed(checked: checked, events: items, degraded: degraded)
        case .tracker:
            guard let checked = date(d["updated_at"]), d["latest_alert"] != nil else { return nil }
            if let alert = d["latest_alert"] as? Dict {
                let state = alert["state"] as? String ?? ""
                let type = alert["kind"] as? String ?? ""
                if ["confirmed","announced","scheduled","incoming","watch","pending","active","completed","live","strong"].contains(state) || type == "watch" && state == "strong_watch" {
                    let done = ["confirmed","completed","live"].contains(state)
                    let kind = type.contains("bank") ? "bank" : (done ? "reset" : "watch")
                    if let entry = event(alert["confirmation_url"] ?? alert["url"],alert["confirmed_at"] ?? alert["source_at"],kind,alert["summary"]) { items.append(entry) }
                }
            }
            for key in ["official_signal", "tease_signal"] {
                guard let a = d[key] as? Dict, let item = event(a["url"] ?? a["source_url"],a["source_at"] ?? a["at"] ?? a["created_at"],"watch",a["summary"] ?? a["quote"]) else { continue }
                if !items.contains(where: { $0.url == item.url }) { items.append(item) }
            }
            return Feed(checked: checked, events: items, degraded: false)
        }
    }
    public static func fetch(_ source: Source) async -> Feed? {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 16
        let client = URLSession(configuration: config)
        defer { client.finishTasksAndInvalidate() }
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt)*1_500_000_000) }
            do {
                let (data,res) = try await client.data(from: URL(string: source.rawValue)!)
                guard let http = res as? HTTPURLResponse else { return nil }
                if (400...499).contains(http.statusCode) { return nil }
                if http.statusCode == 200, let parsed = parse(data, source: source) { return parsed }
            } catch { continue }
        }
        return nil
    }
}
