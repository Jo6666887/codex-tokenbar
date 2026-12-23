import Foundation
import SwitcherCore

private func equal<T: Equatable>(_ a:T,_ b:T, line: UInt = #line) {
    precondition(a == b, "Check failed at line \(line)")
}

@main
struct QuotaTests {
    static func main() async throws {
        let t = QuotaTests()
        let date = Date(timeIntervalSince1970: 1000)
        let usage = try ClaudeUsage(input: Data(#"{"rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1100},"seven_day":{"used_percentage":100,"resets_at":2000}}}"#.utf8), now: date)
        equal(usage.five_hour?.remaining(at: date), 76.5)
        equal(usage.seven_day?.remaining(at: date), 0)
        equal(usage.five_hour?.remaining(at: date.addingTimeInterval(100)), nil)
        let partial = try ClaudeUsage(input: Data(#"{"rate_limits":{"five_hour":{},"seven_day":{"used_percentage":0,"resets_at":2000}}}"#.utf8), now: date)
        equal(partial.five_hour?.remaining(at: date), nil)
        equal(partial.seven_day?.remaining(at: date), 100)
        let empty = try ClaudeUsage(input: Data("{}".utf8), now: date)
        equal(empty.seven_day?.remaining(at: date), nil)
        let payload = #"{"value":{"kind":"present","reading":{"readAtMs":1000000,"usage":{"percentUsed":42.5,"nextResetMs":1200000}},"expiresAtMs":1300000}}"#
        let grok = GrokUsage(payload: Data(payload.utf8))
        equal(grok?.remaining(at: date), 57.5)
        equal(grok?.remaining(at: date.addingTimeInterval(200)), nil)
        equal(grok?.remaining(at: date.addingTimeInterval(-1)), nil)
        for invalid in ["-1", "101", "null"] {
            equal(GrokUsage(payload: Data(payload.replacingOccurrences(of: "42.5", with: invalid).utf8))?.remaining, nil)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("sand-client-persistence")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = Data(("\"sand.client.slice.account.test.weekly-usage.cache\"\n" + payload).utf8)
        try fixture.write(to: directory.appendingPathComponent("test.kblob"))
        equal(GrokUsage.load(root: root)?.remaining, nil)
        try Data(#"{"signedIn":true}"#.utf8).write(to: root.appendingPathComponent("desktop-status.json"))
        equal(GrokUsage.load(root: root)?.remaining, 57.5)
        try fixture.write(to: directory.appendingPathComponent("second.kblob"))
        equal(GrokUsage.load(root: root)?.remaining, nil)
        try t.testLimitParsing()
        t.testTwoWindows()
        t.testExpiry()
        t.testWarning()
        t.testNoFalseReset()
        t.testBanked()
        try t.testWatch()
        t.testExcludeForecast()
        try t.testAccountIsolation()
        try t.testErrors()
        t.testCountdown()
        t.testCalendar()
        t.testPace()
        t.testProfileRouting()
        t.testDesktopProcess()
        t.testPlans()
        t.testVisibleMessages()
        t.testDailyTitles()
        print("PASS: 19 test groups")
        if CommandLine.arguments.contains("--profiles") {
            let fm = FileManager.default
            let first = fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
            let second = fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("CodexMeter/default")
            let cli = CodexProbeService()
            let a = try cli.loginIdentity(home:first)
            let b = try cli.loginIdentity(home:second)
            precondition(a != b && !a.isEmpty && !b.isEmpty)
            print("PASS: two distinct signed-in profiles")
            if CommandLine.arguments.contains("--history") {
                for (folder,identity) in [(first,a),(second,b)] {
                    let reader = LocalConversations(home:folder,identity:identity)
                    for archived in [false,true] {
                        let all = try reader.list(archived:archived)
                        guard let item = all.first else { throw MeterError.noWindows }
                        let page = try reader.page(item)
                        precondition(!page.0.isEmpty)
                        print("PASS scoped list and conversation preview",folder == first ? "A" : "B",archived,all.count)
                        do {
                            _ = try LocalConversations(home:folder,identity:identity == a ? b : a).page(item)
                            preconditionFailure("wrong identity accepted")
                        } catch MeterError.signedOut {}
                    }
                }
            }
        }
        if CommandLine.arguments.contains("--live") {
            for source in News.Source.allCases {
                if let f = await News.fetch(source) {
                    print(source,Beijing.time(f.checked,day:true),f.events.count,f.events.first?.kind ?? "none")
                } else { print(source,"unavailable") }
            }
        }
    }
    func testVisibleMessages() {
        let sample:[[String:Any]] = [
            ["id":"1","type":"userMessage","content":[["type":"text","text":"hello"]]],
            ["id":"2","type":"commandExecution","text":"tool"],
            ["id":"3","type":"agentMessage","phase":"commentary","text":"progress"],
            ["id":"4","type":"agentMessage","phase":"final_answer","text":"reply"]
        ]
        let visible = LocalConversations.messages(in:[["items":sample]])
        equal(visible.map{$0.text},["hello","reply"])
        equal(visible.map{$0.fromUser},[true,false])
    }
    func testDailyTitles() {
        let date = ISO8601DateFormatter()
        let now = date.date(from:"2026-12-22T15:00:00Z")!
        equal(TitleSchedule.due(at:now),now)
        equal(TitleSchedule.due(at:now.addingTimeInterval(-1)),now.addingTimeInterval(-86400))
        equal(TitleSchedule.due(at:now.addingTimeInterval(36000)),now)
        let previous = now.addingTimeInterval(-86400)
        equal(TitleSchedule.since(at:now,previous:previous,manual:true),previous)
        equal(TitleSchedule.since(at:now,previous:now,manual:true),now.addingTimeInterval(-82800))
        equal(TitleSchedule.since(at:now,previous:previous,manual:false),previous)
        equal(TitleSchedule.lastChat([["startedAt":42,"items":[["type":"userMessage"]]],["completedAt":44,"items":[["type":"agentMessage"]]],["startedAt":50,"items":[["type":"commandExecution"]]]]),Date(timeIntervalSince1970:44))
        equal(TitleSchedule.lastChat([]),nil)
    }
    func testProfileRouting() {
        equal(DesktopProfile.target(slot:0,mainSlot:0,hasIndependent:false),.main)
        equal(DesktopProfile.target(slot:1,mainSlot:0,hasIndependent:true),.independentB)
        equal(DesktopProfile.target(slot:1,mainSlot:1,hasIndependent:true),.main)
        equal(DesktopProfile.target(slot:0,mainSlot:1,hasIndependent:true),.independentA)
        equal(DesktopProfile.target(slot:0,mainSlot:nil,hasIndependent:false),nil)
        equal(DesktopProfile.target(slot:26,mainSlot:0,hasIndependent:true),nil)
    }
    func testDesktopProcess() {
        let root = URL(fileURLWithPath:"/tmp/Library/Application Support/CodexMeter")
        let exe = "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT"
        equal(DesktopProfile.identify(arguments:exe,root:root),.main)
        equal(DesktopProfile.identify(arguments:"",root:root),nil)
        equal(DesktopProfile.homeName(0),"A")
        equal(DesktopProfile.homeName(1),"default")
        equal(DesktopProfile.homeName(2),"C")
        equal(DesktopProfile.independentB.rawValue,"independentB")
        equal(DesktopProfile(rawValue:"independentAA"),nil)
        for i in DesktopProfile.names.indices {
            let profile = DesktopProfile.independent(i)
            equal(DesktopProfile(rawValue:profile.rawValue),profile)
            equal(DesktopProfile.target(slot:i,mainSlot:nil,hasIndependent:true),profile)
            equal(DesktopProfile.target(slot:i,mainSlot:i,hasIndependent:false),.main)
            let args = exe + " --user-data-dir=" + profile.dataPath(root:root)!.path
            equal(DesktopProfile.identify(arguments:args,root:root),profile)
            equal(DesktopProfile.identify(arguments:args+" --flag",root:root),profile)
            equal(DesktopProfile.identify(arguments:args+"-other",root:root),nil)
        }
        equal(DesktopProfile.identify(arguments:exe+" --user-data-dir /other",root:root),nil)
    }
    func testPlans() {
        equal(Subscription.name("pro"),"Pro 200")
        equal(Subscription.name("PROLITE"),"Pro 100")
        equal(Subscription.name("plus"),"Plus")
    }
    func testAccountIsolation() throws {
        func sampleID(_ email:String) throws -> String {
            try CodexProbeService.parse(account:["result":["account":["type":"chatgpt","email":email]]],response:["result":["rateLimits":["primary":["usedPercent":23]]]]).identity
        }
        let a = try sampleID("demo@sample.org")
        let b = try sampleID("DEMO@sample.org")
        let c = try sampleID("other@sample.org")
        precondition(a == b && a != c)
        let first = sample(10,3600,a)
        precondition(!sample(25,3600,b).canUse(other:first))
        precondition(sample(25,3600,c).canUse(other:first))
    }
    func testErrors() throws {
        for (message, e) in [("HTTP 401",MeterError.signedOut),("429",.throttled),("network",.offline)] {
            do { _ = try CodexProbeService.parse(account:[:],response:["error":["message":message]]); fatalError() }
            catch let x as MeterError { equal(x,e) }
        }
    }

    let now = Date(timeIntervalSince1970: 1797573900)
    func sample(_ used: Double, _ delta: Double = 3600, _ id: String = "mock") -> Reading {
        Reading(identity:id, alias:"test", quota:QuotaSnapshot(primary:RateWindow(usedPercent:used,durationMinutes:10080,resetsAt:now.addingTimeInterval(delta)),checkedAt:now))
    }
    func testLimitParsing() throws {
        let r = try CodexProbeService.parse(account: ["result":["account":["type":"chatgpt","email":"a@example.org"]]], response: ["result":["rateLimits":["primary":["usedPercent":16,"resetsAt":1798109905,"windowDurationMins":10080]],"rateLimitResetCredits":["availableCount":0]]])
        equal(r.quota.tightest?.percent,"84%")
        precondition(r.quota.secondary == nil)
        equal(r.quota.resetCount,0)
        equal(Beijing.time(r.quota.primary!.resetsAt!,day:true),"12/24 18:58")
    }
    func testCountdown() {
        for (seconds, expected) in [(86400*4+3600*4+59*60, "4天"), (86399,"23时"), (3600,"1时"),(3599,"59分"),(59,"<1分"),(0,"待核")] {
            equal(QuotaTimeFormatter.compact(until:now.addingTimeInterval(Double(seconds)),from:now),expected)
        }
        equal(QuotaTimeFormatter.countdown(until:now.addingTimeInterval(86400*6+3600*4+2100),from:now),"6 天 4 小时")
        equal(QuotaTimeFormatter.countdown(until:now.addingTimeInterval(3665),from:now),"1 小时 1 分")
    }
    func testTwoWindows() {
        var r = sample(30)
        r.quota.secondary = RateWindow(usedPercent:87,durationMinutes:300,resetsAt:nil)
        equal(r.quota.tightest?.percent,"13%")
        equal(r.quota.tightest?.name,"5 小时")
    }
    func testExpiry() {
        precondition(!sample(1,-1).quota.fresh(now))
        precondition(!sample(1).quota.fresh(now.addingTimeInterval(901)))
    }
    func testWarning() {
        let r = sample(80,1750)
        let items = Changes.evaluate(r,previous:nil,slot:"A",at:now)
        equal(items.count,2)
        precondition(items[0].key.hasSuffix(".low"))
        precondition(items[1].key.hasSuffix(".soon"))
        equal(items,Changes.evaluate(r,previous:r,slot:"A",at:now))
    }
    func testNoFalseReset() {
        equal(Changes.evaluate(sample(22),previous:sample(22,-1),slot:"B",at:now).count,0)
        equal(Changes.evaluate(sample(0),previous:sample(94,-1,"other"),slot:"B",at:now).count,0)
        equal(Changes.evaluate(sample(0),previous:sample(94,-1),slot:"B",at:now).count,1)
    }
    func testBanked() {
        var r = sample(30)
        r.quota.resetCount = 2
        r.quota.nextExpiry = now.addingTimeInterval(900)
        equal(Changes.evaluate(r,previous:sample(40,3600,"other"),slot:"B",at:now).count,2)
    }
    func testWatch() throws {
        let raw = #"{"monitor":{"lastSuccessAt":"2026-12-18T01:10:00Z"},"recent":[{"url":"https://x.com/thsottiaux/status/2131602423676641488","postCreatedAt":"2026-12-18T01:00:00Z","events":[{"type":"reset","status":"scheduled"},{"type":"mention","status":"uncertain"}]}]}"#
        guard let d = News.parse(Data(raw.utf8),source:.github) else { fatalError() }
        equal(d.events.map(\.kind), ["watch"])
        equal(News.parse(Data(raw.replacingOccurrences(of:"x.com",with:"x.com.other.org").utf8),source:.github)?.events.count,0)
    }
    func testCalendar() {
        let raw = #"{"products":[{"id":"codex","events":[{"kind":"usage_reset","timestampBasis":"announcement","noteZh":"明天重置","sources":[{"url":"https://x.com/thsottiaux/status/2131602423676641488","date":"2026-12-17T04:00:00Z"}]}]}]}"#
        let feed = News.parse(Data(raw.utf8),source:.radar)
        equal(feed?.events.first?.kind,"watch")
        equal(feed?.events.first?.chinese,"明天重置")
        let confirmed = raw.replacingOccurrences(of:"announcement",with:"confirmation")
        equal(News.parse(Data(confirmed.utf8),source:.radar)?.events.first?.kind,"reset")
        let card = raw.replacingOccurrences(of:"usage_reset",with:"reset_card")
        equal(News.parse(Data(card.utf8),source:.radar)?.events.first?.kind,"bank")
        let boost = raw.replacingOccurrences(of:"usage_reset",with:"special").replacingOccurrences(of:"明天重置",with:"双倍额度")
        equal(News.parse(Data(boost.utf8),source:.radar)?.events.first?.kind,"boost")
    }
    func testExcludeForecast() {
        let raw = #"{"updated_at":"2026-12-18T01:10:00Z","probabilities":{"rounded_24h":99},"latest_alert":null}"#
        equal(News.parse(Data(raw.utf8),source:.tracker)?.events.count,0)
    }
}

extension QuotaTests {
    func testPace() {
        let now = Date(timeIntervalSince1970:1800000000)
        func predict(_ used:Double,_ hours:Double,_ age:Double = 0,_ minutes:Int = 10080) -> WeeklyPace? {
            let w = RateWindow(usedPercent:used,durationMinutes:minutes,resetsAt:now.addingTimeInterval((168-hours)*3600))
            return WeeklyPace.estimate(w,checkedAt:now,now:now.addingTimeInterval(age))
        }
        equal(predict(25,84), .left(50))
        equal(predict(50,84), .onTrack)
        equal(predict(100,68), .exhausted)
        equal(predict(0,24), .unused)
        equal(predict(90,0.5), .warmingUp)
        equal(predict(60,84,900), nil)
        equal(predict(60,84,-1), nil)
        equal(predict(60,84,0,300), nil)
        equal(predict(30,168), nil)
        equal(predict(30,-1), nil)
        equal(predict(101,24), nil)
        equal(predict(99,1,90), nil)
        equal(predict(25,21), .early(now.addingTimeInterval(63*3600)))
        equal(predict(25,21,300), predict(25,21))
        let shot = Date(timeIntervalSince1970:1797575040)
        let w = RateWindow(usedPercent:19,durationMinutes:10080,resetsAt:shot.addingTimeInterval(148*3600+34*60))
        let label = w.weeklyLabel(checkedAt:shot,now:shot)
        equal(label?.message,"预计提前 2天17小时 用完")
        print("Sample:",label?.message ?? "",label?.detail ?? "")
    }
}
