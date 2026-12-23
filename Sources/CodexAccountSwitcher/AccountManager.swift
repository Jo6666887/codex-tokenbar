import AppKit
import Foundation
import ServiceManagement
import SwiftUI
import SwitcherCore

struct Slot {
    let name: String
    var reading: Reading?
    var error: MeterError?
    var issue: String?
    var checking = false
    var configured = false
    func current(_ time: Date) -> Bool {
        error == nil && issue == nil && reading?.quota.fresh(time) == true
    }
    func badge(_ time: Date) -> String {
        if issue != nil || error == .signedOut { return "!" }
        guard let q = reading?.quota, let remaining = q.tightest else { return error == nil ? "–" : "?" }
        if q.windows.contains(where: { ($0.resetsAt ?? .distantFuture) <= time }) { return "↻" }
        if time.timeIntervalSince(q.checkedAt) >= 900 { return "?" }
        let duration = remaining.resetsAt.map { QuotaTimeFormatter.compact(until: $0, from: time) + " " } ?? ""
        return duration + remaining.percent + (error == nil ? "" : "·")
    }
}

@MainActor
final class AccountManager: ObservableObject {
    @Published var slots = [Slot(name: "A"), Slot(name: "B")]
    @Published private(set) var notes = UserDefaults.standard.dictionary(forKey:"accountNotes") as? [String:String] ?? [:]
    func note(_ i:Int) -> String? {
        slots[i].reading.flatMap { notes[$0.identity] }
    }
    func setNote(_ value:String, identity:String) {
        let trimmed = value.trimmingCharacters(in:.whitespacesAndNewlines)
        notes[identity] = trimmed.isEmpty ? nil : trimmed
        prefs.set(notes,forKey:"accountNotes")
        changed?()
    }
    @Published var titleBusy = false
    @Published var titlePreviewBusy = false
    @Published var titleRevision = 0
    @Published var titleReport = UserDefaults.standard.string(forKey:"titleReport") ?? ""
    @Published var dailyTitles = UserDefaults.standard.bool(forKey:"dailyTitles") {
        didSet {
            prefs.set(dailyTitles,forKey:"dailyTitles")
            if dailyTitles { prefs.set(TitleSchedule.calendar.startOfDay(for:Date()),forKey:"titlesEnabledAt") }
        }
    }
    @Published var claude: ClaudeUsage?
    @Published var grok: GrokUsage?
    private var readingServices = false

    private func updateServices() {
        guard !readingServices else { return }
        readingServices = true
        Task {
            let result = await Task.detached(priority: .utility) {
                (try? JSONDecoder().decode(ClaudeUsage.self, from: Data(contentsOf: ClaudeUsage.file)),
                 GrokUsage.load())
            }.value
            claude = result.0
            grok = result.1
            readingServices = false
            changed?()
        }
    }

    @Published var now = Date()
    @Published var nextPoll = Date()
    @Published private(set) var systemSlot: Int? = 0
    @Published private(set) var selectedProfile: DesktopProfile = .main
    @Published private(set) var switching: Int?
    var active: Int? {
        if let index = selectedProfile.slot { return slots.indices.contains(index) ? index : nil }
        return systemSlot
    }

    private var unusedSlot: Int? {
        slots.indices.dropFirst().first { i in
            !slots[i].configured && slots[i].reading == nil && !hasPending(i)
                && !hasLogin(folder(i)) && !protectedHome(i)
        }
    }
    var canAdd: Bool {
        loginIndex == nil && switching == nil && pendingURLs.isEmpty &&
            (slots.count < DesktopProfile.names.count || unusedSlot != nil)
    }
    func addAccount() {
        guard canAdd else { return }
        let index = unusedSlot ?? slots.count
        if index == slots.count {
            slots.append(Slot(name:DesktopProfile.names[index]))
            prefs.set(slots.count,forKey:"slotCount")
        }
        slots[index].issue = nil
        beginLogin(index)
        changed?()
    }

    private func duplicate(_ reading:Reading, excluding index:Int) -> Int? {
        slots.indices.first { $0 != index && !reading.canUse(other:slots[$0].reading) }
    }
    var closePanel: (() -> Void)?
    var showHistory: (() -> Void)?
    func reader(_ i:Int) -> LocalConversations? {
        guard let r = slots[i].reading, slots[i].issue == nil, slots[i].error != .signedOut,
              let p = DesktopProfile.target(slot:i,mainSlot:systemSlot,hasIndependent:slots[i].configured)
        else { return nil }
        return LocalConversations(home:p == .main ? systemHome : folder(i),identity:r.identity)
    }
    @Published private(set) var runningProfiles:[DesktopProfile] = []
    func runningCount(_ i:Int) -> Int {
        runningProfiles.filter { ($0.slot ?? systemSlot) == i }.count
    }
    func runningLabel(_ i:Int) -> String {
        let count = runningCount(i)
        if count > 1 { return "已开 \(count) 个实例" }
        return count == 0 ? "未打开" : (active == i ? "当前" : "已打开")
    }
    private func updateRunning() {
        let profiles = desktop.profiles()
        if profiles != runningProfiles { runningProfiles = profiles; changed?() }
    }
    private lazy var desktop = DesktopSwitcher(root:root)
    @Published var loginIndex: Int?
    @Published var status: String?
    @Published var checkingNews = false
    @Published var newsDate: Date?
    @Published var newsPartial = false
    @Published var news: [Signal] = []
    @Published var unread: Notice?
    @Published var latest: Notice?
    @Published var loginItem = false
    @Published var notifyStatus = ""
    var changed: (() -> Void)?
    var showPanel: (() -> Void)?
    private let prefs = UserDefaults.standard
    private let notifications = QuotaNotificationService()
    private let root = FileManager.default.urls(for:.applicationSupportDirectory, in:.userDomainMask)[0].appendingPathComponent("CodexMeter", isDirectory:true)
    private var systemHome: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex") }
    private lazy var login = IsolatedLoginService(baseDirectory: root)
    private var timer: Timer?
    private var busy = false
    private var checkAgain = false
    private var nextNews = Date()
    private var seen: [String] = []
    private var pendingURLs = [Int: URL]()
    private let binary = CodexBinaryLocator.locate()
    private var lastUpdate = Date.distantPast

    private func folder(_ i: Int) -> URL { root.appendingPathComponent(DesktopProfile.homeName(i),isDirectory:true) }
    private func hasLogin(_ url: URL) -> Bool { FileManager.default.fileExists(atPath:url.appendingPathComponent("auth.json").path) }

    init() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories:true, attributes:[.posixPermissions:0o700])
        var local = root
        var attrs = URLResourceValues()
        attrs.isExcludedFromBackup = true
        try? local.setResourceValues(attrs)
        let count = max(2, prefs.integer(forKey:"slotCount"))
        slots = DesktopProfile.names.prefix(count).map { Slot(name:$0) }
        for i in slots.indices {
            slots[i].configured = hasLogin(folder(i))
            slots[i].reading = load("reading\(i)")
            if let id = prefs.string(forKey:"pending\(i)"), UUID(uuidString:id) != nil {
                let pending = root.appendingPathComponent("PendingLogins").appendingPathComponent(id)
                if hasLogin(pending) { pendingURLs[i] = pending }
            }
        }
        if let last = prefs.string(forKey:"desktopProfile"), let saved = DesktopProfile(rawValue:last) {
            selectedProfile = saved
        }
        if let last = prefs.object(forKey:"systemSlot") as? Int, slots.indices.contains(last) { systemSlot = last }
        unread = load("unread")
        latest = unread
        seen = prefs.stringArray(forKey:"seen") ?? []
        news = load("news") ?? []
        newsDate = prefs.object(forKey:"newsDate") as? Date
    }

    private func load<T: Decodable>(_ key: String) -> T? {
        guard let data = prefs.data(forKey:key) else { return nil }
        return try? JSONDecoder().decode(T.self,from:data)
    }
    private func save<T: Encodable>(_ x: T, _ key: String) {
        if let d = try? JSONEncoder().encode(x) { prefs.set(d,forKey:key) }
    }
    private func select(_ profile: DesktopProfile) {
        selectedProfile = profile
        prefs.set(profile.rawValue, forKey:"desktopProfile")
        changed?()
    }

    func protectedHome(_ i:Int) -> Bool {
        let fm = FileManager.default
        let path = folder(i)
        let kind:DesktopProfile = .independent(i)
        return fm.fileExists(atPath:path.appendingPathComponent("sessions").path)
            || fm.fileExists(atPath:path.appendingPathComponent("archived_sessions").path)
            || kind.dataPath(root:root).map { fm.fileExists(atPath:$0.path) } == true
    }

    private func report(_ message:String) {
        status = message
        showPanel?()
    }

    func toggleDesktop() {
        guard let active else { report("请在卡片上选择要打开的账号。"); return }
        for offset in 1..<slots.count {
            let i = (active + offset) % slots.count
            if slots[i].reading != nil && slots[i].issue == nil && slots[i].error != .signedOut {
                switchAccount(i)
                return
            }
        }
        report("请先登录其他账号。")
    }

    func switchAccount(_ i: Int, signIn: Bool = false) {
        guard switching == nil, loginIndex == nil, slots.indices.contains(i) else { return }
        updateRunning()
        guard runningCount(i) < 2 else {
            report("检测到这个账号有多个运行实例，已停止启动。请先核对打开的窗口。")
            return
        }
        let slot = slots[i]
        guard let expected = slot.reading?.identity,
              let target = DesktopProfile.target(slot:i,mainSlot:systemSlot,hasIndependent:slot.configured || protectedHome(i))
        else { report("请先登录 \(slot.name) 号。"); return }
        let home = target == .main ? systemHome : folder(i)
        status = nil
        switching = i
        Task {
            defer { switching = nil; changed?() }
            do {
                if !signIn {
                    guard let cli = binary else { throw MeterError.missing }
                    let actual = try await Task.detached(priority:.userInitiated) {
                        try CodexProbeService(binaryURL:cli).loginIdentity(home:home)
                    }.value
                    guard expected == actual, slots[i].reading?.identity == expected else {
                        report("登录已变化，未切换。请刷新后核对 \(slot.name) 号。")
                        refresh()
                        return
                    }
                }
                try await desktop.open(target,home:home)
                updateRunning()
                select(target)
                closePanel?()
                if signIn { nextPoll = Date().addingTimeInterval(20) }
            } catch MeterError.signedOut {
                slots[i].error = .signedOut
                report("\(slot.name) 号需要重新登录。")
            } catch is MeterError {
                report("暂时无法核对 \(slot.name) 号的本机登录，请重试。")
            } catch DesktopSwitcher.Failure.ambiguous {
                report("检测到同一账号有多个实例，已停止启动。请先核对打开的窗口。")
            } catch DesktopSwitcher.Failure.unidentified {
                report("无法识别 ChatGPT 窗口，请先核对已经打开的客户端。")
            } catch {
                report("无法打开 \(slot.name) 号窗口，请检查 ChatGPT 是否安装在「应用程序」。")
            }
        }
    }

    func start() {
        desktop.onSelection = { [weak self] p in self?.select(p) }
        desktop.onRunningChange = { [weak self] in self?.updateRunning() }
        desktop.observe()
        updateRunning()
        notifications.opened = { [weak self] in self?.showPanel?() }
        if !prefs.bool(forKey:"initialSetup") || CommandLine.arguments.contains("--configure-login") {
            prefs.set(true,forKey:"initialSetup")
            if [.notFound, .notRegistered].contains(SMAppService.mainApp.status) {
                do { try SMAppService.mainApp.register() }
                catch { prefs.set((error as NSError).code, forKey:"loginItemError") }
            }
        }
        loginItem = SMAppService.mainApp.status == .enabled
        prefs.set(loginItem,forKey:"launchVerified")
        prefs.set(SMAppService.mainApp.status.rawValue, forKey:"loginItemStatus")
        if let i = pendingURLs.keys.first { validate(i) }
        else if CommandLine.arguments.contains("--connect-b") && !slots[1].configured && slots[1].reading == nil {
            beginLogin(1)
        }
        Task {
            do {
                let enabled = try await notifications.requestAuthorization()
                notifyStatus = enabled ? "已启用" : "系统未允许"
                if await notifications.authorizationStatus() == .compatibility { notifyStatus = "本机通知" }
            } catch { notifyStatus = "仅菜单栏" }
        }
        let clock = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer = clock
        RunLoop.main.add(clock,forMode:.common)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick()
    }

    func tick() {
        updateRunning()
        now = Date()
        updateServices()
        scheduleTitles()
        if now >= nextPoll { refresh() }
        if now >= nextNews { fetchNews() }
        changed?()
    }

    func opened() {
        updateRunning()
        now = Date()
        updateServices()
        if now.timeIntervalSince(lastUpdate) >= 90 { refresh() }
        if now >= nextNews { fetchNews() }
        unread = nil
        prefs.removeObject(forKey:"unread")
        changed?()
    }

    func read(_ home: URL) async -> Result<Reading,MeterError> {
        guard let cli = binary else { return .failure(.missing) }
        return await Task.detached(priority:.utility) {
            for i in 0..<3 {
                if i != 0 { try? await Task.sleep(nanoseconds:UInt64(i)*1_500_000_000) }
                do { return .success(try CodexProbeService(binaryURL:cli).probe(home:home)) }
                catch let e as MeterError where e != .offline { return .failure(e) }
                catch { continue }
            }
            return .failure(.offline)
        }.value
    }

    func refresh() {
        guard !busy else { return }
        busy = true
        now = Date()
        updateServices()
        nextPoll = now.addingTimeInterval(300)
        for i in slots.indices { slots[i].checking = slots[i].configured || slots[i].reading != nil || i == 0 }
        changed?()
        Task {
            let system = await read(systemHome)
            var readSystem: Int?
            let previous = systemSlot ?? 0
            var systemError: MeterError?
            switch system {
            case .success(let r):
                if let index = slots.firstIndex(where: { $0.reading?.identity == r.identity }) {
                    readSystem = index
                } else if slots[0].reading == nil {
                    readSystem = 0
                } else {
                    status = "Codex 已换到其他账号，原账号可独立登录。"
                }
                if let i = readSystem { apply(r, i) }
                systemSlot = readSystem
                if let readSystem { prefs.set(readSystem,forKey:"systemSlot") }
            case .failure(let e):
                systemError = e
                // A network failure says nothing about the desktop currently in front.
            }
            for i in slots.indices where i != readSystem {
                slots[i].configured = hasLogin(folder(i))
                if slots[i].configured {
                    switch await read(folder(i)) {
                    case .failure(let e): slots[i].error = e
                    case .success(let r):
                        if duplicate(r, excluding:i) != nil || (slots[i].reading != nil && slots[i].reading?.identity != r.identity) {
                            slots[i].issue = "账号不符，请重新登录"
                        } else { apply(r,i) }
                    }
                } else if slots[i].reading != nil || (i == previous && systemError != nil) {
                    slots[i].error = systemError ?? .signedOut
                }
            }
            now = Date()
            updateServices()
            lastUpdate = now
            var wait: Double = slots.contains(where: { $0.error == .offline }) || !pendingURLs.isEmpty ? 60 : 300
            for i in slots.indices {
                slots[i].checking = false
                if let q = slots[i].reading?.quota, slots[i].error == nil {
                    for w in q.windows {
                        guard let d = w.resetsAt else { continue }
                        let delta = d.timeIntervalSince(now)
                        if delta > 1800 { wait = min(wait, delta - 1800) }
                        if delta > 0 { wait = min(wait, delta+3) }
                        if delta <= 0 { wait = min(wait,60) }
                    }
                }
            }
            nextPoll = now.addingTimeInterval(max(15,wait))
            busy = false
            if let i = pendingURLs.keys.first, loginIndex == nil { validate(i) }
            changed?()
            if checkAgain { checkAgain = false; refresh() }
        }
    }

    private func apply(_ r: Reading, _ i: Int) {
        let old = slots[i].reading
        slots[i].error = nil
        slots[i].issue = nil
        slots[i].reading = r
        slots[i].checking = false
        save(r,"reading\(i)")
        for alert in Changes.evaluate(r,previous:old,slot:"\(slots[i].name) 号",at:Date()) { post(alert) }
    }

    func fetchNews() {
        guard !checkingNews else { return }
        checkingNews = true
        nextNews = Date().addingTimeInterval(300)
        Task {
            async let tracker = News.fetch(.tracker)
            async let github = News.fetch(.github)
            async let radar = News.fetch(.radar)
            let results = await [tracker,github,radar]
            let feeds = results.compactMap { $0 }
            let time = Date()
            let fresh = feeds.filter { (-300...3600).contains(time.timeIntervalSince($0.checked)) }
            newsPartial = fresh.filter { !$0.degraded }.count < 2
            if let updated = results.prefix(2).compactMap({ $0?.checked }).max(), updated <= time.addingTimeInterval(300) {
                newsDate = max(newsDate ?? .distantPast,updated)
                prefs.set(newsDate,forKey:"newsDate")
            }
            let recent = feeds.flatMap(\.events).filter { $0.at <= time.addingTimeInterval(120) }
            var unique = [String:Signal]()
            for item in (news + recent) {
                if let old = unique[item.id], old.summary == old.chinese, item.summary != item.chinese { continue }
                unique[item.id] = item
            }
            let confirmed = Set(unique.values.filter { $0.kind == "reset" }.map(\.url))
            unique = unique.filter { $0.value.kind != "watch" || !confirmed.contains($0.value.url) }
            news = Array(unique.values.sorted { $0.at > $1.at }.prefix(8))
            save(news,"news")
            let actionable = Set(fresh.flatMap(\.events).map(\.id))
            var alerted = false
            for e in news.prefix(3) where actionable.contains(e.id) && time.timeIntervalSince(e.at) < 6*3600 {
                if !seen.contains(e.notice.key) {
                    if !alerted { post(e.notice); alerted = true }
                    else { remember(e.notice.key) }
                }
            }
            if alerted && !busy { refresh() }
            checkingNews = false
            changed?()
        }
    }
    private func remember(_ key: String) {
        seen.append(key)
        seen = Array(seen.suffix(220))
        prefs.set(seen,forKey:"seen")
    }
    func post(_ message: Notice) {
        guard !seen.contains(message.key) else { return }
        remember(message.key)
        latest = message
        unread = message
        save(message,"latest")
        save(message,"unread")
        changed?()
        Task {
            if !(await notifications.deliver(message)) { notifyStatus = "仅菜单栏" }
        }
    }
    func closed() {
        if unread == nil { dismissLatest() }
    }
    func dismissLatest() { latest = nil; prefs.removeObject(forKey:"latest") }
    func testAlert() {
        post(Notice("test.\(UUID())","AI 管理面板 · 测试提醒","低于或等于 20%、重置前 30 分钟、额度回升和 X 新消息都会在这里提醒。"))
    }
    func toggleStartup() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
            loginItem = SMAppService.mainApp.status == .enabled
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch { SMAppService.openSystemSettingsLoginItems() }
    }
    func cancel() { login.cancel() }
    func openWeb(_ url: URL) {
        let app = URL(fileURLWithPath:"/Applications/Google Chrome.app")
        guard Bundle(url:app)?.bundleIdentifier == "com.google.Chrome" else {
            status = "找不到 Google Chrome，请先打开它。"; return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([url],withApplicationAt:app,configuration:configuration) { [weak self] browser, e in
            if url.host?.hasSuffix("openai.com") == true {
                UserDefaults.standard.set(browser?.bundleIdentifier,forKey:"lastLoginBrowser")
            }
            if e != nil { Task { @MainActor in self?.status = "无法打开 Google Chrome，请重试。" } }
        }
    }

    func beginLogin(_ i: Int) {
        guard loginIndex == nil, switching == nil, pendingURLs.isEmpty else { return }
        if (protectedHome(i) || systemSlot == i) && slots[i].reading != nil {
            switchAccount(i, signIn:true)
            return
        }
        loginIndex = i
        prefs.set("waiting",forKey:"loginPhase")
        status = "请在 Google Chrome 中选择 \(slots[i].name) 号对应的 ChatGPT 账号。"
        do {
            try login.start(onAuthorizationReady: { [weak self] url in
                self?.openWeb(url)
            },onProgress: { _ in },completion: { [weak self] result in
                guard let self else { return }
                switch result {
                case .failure(let error):
                    self.loginIndex = nil
                    self.prefs.set("unfinished",forKey:"loginPhase")
                    self.status = (error as? IsolatedLoginServiceError).map {
                        if case .cancelled = $0 { return "已取消登录。" }
                        if case .loginFailed(let detail) = $0, detail.contains("exchange") || detail.contains("sending request") {
                            return "Codex 连接授权服务失败，网络恢复后请重试。"
                        }
                        return "登录未完成，请重新登录。"
                    } ?? "登录未完成，请重试。"
                case .success(let directory):
                    self.pendingURLs[i] = directory
                    self.prefs.set(directory.lastPathComponent,forKey:"pending\(i)")
                    self.validate(i)
                }
            })
        } catch {
            loginIndex = nil; status = "独立登录启动失败，请检查 Codex。"
        }
    }
    func hasPending(_ i: Int) -> Bool { pendingURLs[i] != nil }
    func validate(_ i: Int) {
        guard loginIndex == nil || loginIndex == i, let directory = pendingURLs[i] else { return }
        status = "正在核对账号和额度…"
        loginIndex = i
        prefs.set("validating",forKey:"loginPhase")
        Task {
            defer { loginIndex = nil; changed?() }
            let result = await read(directory)
            guard case .success(let r) = result else {
                prefs.set("retry",forKey:"loginPhase")
                status = "授权已保留，暂时无法核对额度。稍后会自动重试。"
                return
            }
            if let other = duplicate(r, excluding:i) {
                status = "Chrome 选中的是 \(slots[other].name) 号 \(r.alias)，请点登录并选另一个账号。"
                prefs.set("duplicate",forKey:"loginPhase")
                slots[i].issue = "与 \(slots[other].name) 号重复"
                pendingURLs[i] = nil
                prefs.removeObject(forKey:"pending\(i)")
                post(Notice("login.\(UUID())","两个账号相同","请在 Chrome 的授权页选择另一个账号，原来的登录未变。"))
                return
            }
            if i != 0 && slots[0].reading == nil {
                status = "已授权，等 A 号读到额度后自动核对。"
                return
            }
            guard !protectedHome(i) else {
                status = "这个账号已有本地对话，已保留原目录。请在对应的 ChatGPT 窗口登录。"
                pendingURLs[i] = nil
                prefs.removeObject(forKey:"pending\(i)")
                return
            }
            let dest = folder(i)
            let fm = FileManager.default
            let saved = root.appendingPathComponent("Previous-\(UUID())",isDirectory:true)
            do {
                let existed = fm.fileExists(atPath:dest.path)
                if existed { try fm.moveItem(at:dest,to:saved) }
                do { try fm.moveItem(at:directory,to:dest) }
                catch {
                    if existed { try? fm.moveItem(at:saved,to:dest) }
                    throw error
                }
                pendingURLs[i] = nil
                prefs.removeObject(forKey:"pending\(i)")
                prefs.set("connected",forKey:"loginPhase")
                slots[i].configured = true
                apply(r,i)
                status = nil
                changed?()
                if busy { checkAgain = true } else { refresh() }
            } catch { status = "登录目录保存失败，请重试。" }
        }
    }
}
