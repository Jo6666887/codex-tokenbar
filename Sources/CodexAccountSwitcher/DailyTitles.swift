import Foundation
import CryptoKit
import SwitcherCore

struct TitleBatch {
    struct Result {
        var accounts = 0, reviewed = 0, renamed = 0, failures = 0
        var summary:String {
            let failed = failures == 0 ? "" : " · \(failures) 项待重试"
            return "\(accounts) 个账号 · 复核 \(reviewed) 条 · 改名 \(renamed) 条" + failed
        }
    }
    let readers:[(String, LocalConversations)]
    let script:URL
    let start:Date
    let manual:Bool
    let initial:Date
    var dryRun = false

    func run(progress:@escaping @Sendable (String)->Void) -> Result {
        var result = Result()
        var engine = TitleEngine(script:script)
        let prefs = UserDefaults.standard
        for (account, reader) in readers {
            let key = "titleScan." + reader.identity
            let prior = max(initial,prefs.object(forKey:key) as? Date ?? initial)
            let since = TitleSchedule.since(at:start,previous:prior,manual:manual)
            let store = TitleStore(reader:reader)
            progress("正在检查 " + account + " 号…")
            let errors = result.failures
            do {
                let rows = try reader.list(archived:false).filter { $0.updated >= since }
                result.accounts += 1
                for (index,row) in rows.enumerated() {
                    progress("\(account) 号 · \(index+1)/\(rows.count) · 已改 \(result.renamed) 条")
                    do {
                        let old = store.load(row)
                        if !manual, old?.written == row.title, old?.updated == row.updated { continue }
                        let recent = try reader.recent(row)
                        guard recent.messages.contains(where:{ $0.fromUser }),
                              (recent.lastChat ?? row.updated) >= since else { continue }
                        let signature = fingerprint(recent.messages)
                        let stamp = "titleChat." + reader.identity + "." + row.id
                        let same = prefs.string(forKey:stamp) == signature
                        if !manual && same { continue }
                        // A manual review still runs inference, but never churns an already reviewed title.
                        let name = try engine.propose(row,reader:reader,page:recent,review:true)
                        result.reviewed += 1
                        let previouslySynced = old?.written == row.title && old?.updated == row.updated
                        let edited = old?.written != nil && old?.written != row.title
                        if !same && !previouslySynced && !edited && !name.isEmpty && name != row.title {
                            if !dryRun {
                                var record = old ?? TitleRecord(updated:row.updated,suggestion:name)
                                record.suggestion = name
                                try store.save(record,row)
                                try store.sync(row,name:name)
                            }
                            result.renamed += 1
                        }
                        if !dryRun { prefs.set(signature,forKey:stamp) }
                    } catch {
                        result.failures += 1
                        engine = TitleEngine(script:script)
                    }
                }
                // Never advance a failed account past unprocessed conversations.
                if !manual && !dryRun && errors == result.failures { prefs.set(start,forKey:key) }
                if errors != result.failures && !dryRun && prefs.object(forKey:key) == nil { prefs.set(prior,forKey:key) }
            } catch { result.failures += 1 }
        }
        return result
    }

    private func fingerprint(_ messages:[LocalMessage]) -> String {
        var hash = SHA256()
        for message in messages {
            hash.update(data:Data((message.id + "\u{0}" + message.text + "\u{0}").utf8))
        }
        return Data(hash.finalize()).base64EncodedString()
    }
}

@MainActor extension AccountManager {
    func scheduleTitles() {
        guard dailyTitles, !titleBusy, !titlePreviewBusy else { return }
        let prefs = UserDefaults.standard
        let due = TitleSchedule.due(at:now)
        if prefs.object(forKey:"titlesEnabledAt") == nil {
            prefs.set(TitleSchedule.calendar.startOfDay(for:now),forKey:"titlesEnabledAt")
        }
        let last = prefs.object(forKey:"titleDailyRun") as? Date ?? prefs.object(forKey:"titlesEnabledAt") as? Date ?? now
        if due > last { runTitles(manual:false) }
    }

    func runTitles(manual:Bool) {
        guard !titleBusy, !titlePreviewBusy else { return }
        let prefs = UserDefaults.standard
        let start = Date()
        guard TitleEngine.available, let script = Bundle.main.url(forResource:"title_model",withExtension:"py") else {
            titleReport = "本机模型不可用"
            return
        }
        var readers:[(String, LocalConversations)] = []
        var missing = 0
        for i in slots.indices where slots[i].reading != nil || slots[i].configured {
            if let source = reader(i) { readers.append((slots[i].name,source)) }
            else { missing += 1 }
        }
        guard !readers.isEmpty else { titleReport = "请先登录账号"; return }
        let initial = prefs.object(forKey:"titlesEnabledAt") as? Date ?? TitleSchedule.calendar.startOfDay(for:start)
        let batch = TitleBatch(readers:readers,script:script,start:start,manual:manual,initial:initial)
        titleBusy = true
        titleReport = "正在检查所有账号…"
        Task {
            let task = Task.detached(priority:.utility) { [weak self] in
                batch.run { [weak self] message in
                    Task { @MainActor in if self?.titleBusy == true { self?.titleReport = message } }
                }
            }
            var result = await task.value
            result.failures += missing
            if !manual { prefs.set(start,forKey:"titleDailyRun") }
            titleReport = Beijing.time(Date(),day:true) + " · " + result.summary
            prefs.set(titleReport,forKey:"titleReport")
            titleBusy = false
            if result.renamed > 0 { titleRevision += 1 }
        }
    }
}
