import SwiftUI
import AppKit
import SwitcherCore

struct MenuBarContentView: View {
    @ObservedObject var manager: AccountManager
    private var checking: Bool { manager.slots.contains { $0.checking } }
    @State private var editor: Reading?
    @State private var draft = ""
    @FocusState private var editing: Bool
    private var columns:Int { min(4,manager.slots.count) }
    private var width:CGFloat { max(378,18 + CGFloat(columns) * 180) }
    var body: some View {
        VStack(alignment:.leading, spacing:10) {
            HStack(spacing:8) {
                Image(systemName:"terminal.fill").font(.title3).foregroundStyle(.secondary)
                Text("AI 管理面板").font(.system(size:15,weight:.semibold))
                Spacer()
                Text(checking ? "更新中" : "下次查询 " + Beijing.time(manager.nextPoll))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Button { manager.refresh() } label: { Image(systemName:"arrow.clockwise").frame(width:22,height:22) }
                    .buttonStyle(.borderless).disabled(checking).help("刷新所有账号的额度")
                Divider().frame(height:14)
                Button { manager.addAccount() } label: {
                    Label("新建账号",systemImage:"plus.circle").font(.callout.weight(.medium))
                }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                    .disabled(!manager.canAdd).help("用 Chrome 登录另一个账号")
            }
            if manager.slots.count <= columns {
                cards
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) { cards.padding(.bottom,6) }
                        .onAppear { proxy.scrollTo(manager.loginIndex ?? manager.active ?? 0) }
                        .onChange(of:manager.loginIndex ?? manager.active) { _, index in
                            if let index { proxy.scrollTo(index) }
                        }
                }
            }
            ServiceQuotas(now: manager.now, width: width - 28, sample: manager.claude, grok: manager.grok)
            if let account = editor {
                HStack {
                    Text(account.alias).foregroundStyle(.secondary)
                    TextField("账号备注，留空可恢复邮箱显示",text:$draft)
                        .focused($editing).onSubmit { saveNote(account) }
                        .onAppear { editing = true }
                    Button("取消") { editor = nil }
                    Button("保存") { saveNote(account) }.buttonStyle(.borderedProminent)
                }.controlSize(.small)
            }
            if let text = manager.status {
                HStack(alignment:.top) {
                    Text(text).fixedSize(horizontal:false,vertical:true).font(.callout)
                    Spacer()
                    Button { manager.status = nil } label: { Image(systemName:"xmark") }.buttonStyle(.plain)
                }.foregroundStyle(.secondary)
            }
            if let item = manager.latest, !item.key.hasSuffix(".empty"), !item.key.hasSuffix(".low"), !item.key.hasPrefix("news.") {
                VStack(alignment:.leading,spacing:4) {
                    HStack {
                        Image(systemName:"bell.badge")
                        Text(item.title).bold()
                        Spacer()
                        Button { manager.dismissLatest() } label: { Image(systemName:"xmark") }.buttonStyle(.plain)
                    }
                    Text(item.body).lineLimit(3).fixedSize(horizontal:false,vertical:true)
                }.font(.callout)
            }
            Divider()
            Button {
                manager.openWeb(URL(string:"https://resetradar.wiki/")!)
            } label: {
                HStack(spacing:9) {
                    Image(systemName:"calendar").font(.system(size:15,weight:.medium))
                    Text("公开重置日历").fontWeight(.semibold)
                    Spacer()
                    Text("中文 · 北京时间").font(.callout).foregroundStyle(.secondary)
                    Image(systemName:"arrow.up.right").font(.caption.bold())
                }.frame(maxWidth:.infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("用 Chrome 打开重置雷达，查看历史日历、预告与确认。网站上的预测仅供参考。")
            if let item = manager.news.first {
                Button { manager.openWeb(item.url) } label: {
                    HStack(spacing:6) {
                        Text(item.kind == "reset" ? "最近公开重置" : item.title)
                        Text(Beijing.time(item.at,day:true)).monospacedDigit()
                        Spacer()
                        Text("X 原帖 ↗").foregroundStyle(Color.accentColor)
                    }.frame(maxWidth:.infinity).contentShape(Rectangle())
                }.font(.callout).foregroundStyle(.secondary).buttonStyle(.plain).help(item.chinese)
                if manager.now.timeIntervalSince(item.at) < 86400 && !item.summary.isEmpty {
                    Text(item.chinese).font(.caption).lineLimit(3).foregroundStyle(.secondary)
                }
            } else {
                Text(manager.checkingNews ? "正在核对公开消息…" : "公开消息暂时不可用，稍后自动重试。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing:4) {
                Image(systemName: manager.notifyStatus == "仅菜单栏" ? "bell.slash" : "bell")
                Text("提前 30 分钟提醒")
                Spacer()
                Text(feedStatus).monospacedDigit()
                    .help("每 5 分钟检查公开消息，可能有延迟。账号倒计时来自 Codex。")
            }.font(.caption).foregroundStyle(.secondary)
            Divider()
            HStack(spacing:12) {
                Button { manager.showHistory?() } label: {
                    Label("本地对话",systemImage:"text.bubble").fontWeight(.medium)
                }.buttonStyle(.plain).help("切换查看所有账号的本地对话和归档")
                Spacer()
                Button { manager.runTitles(manual:true) } label: {
                    Label(manager.titleBusy ? "整理中…" : "立即整理标题",systemImage:"sparkles")
                }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                    .disabled(manager.titleBusy || manager.titlePreviewBusy)
                    .help("用本机模型重新检查所有账号今日及漏检的对话，必要时直接更新 Codex 侧栏标题")

                Spacer()
                Menu("设置") {
                    Toggle("每天 23:00 整理会话标题（北京时间）",isOn:$manager.dailyTitles)
                    Divider()
                    Button("打开 CC Switch") {
                        NSWorkspace.shared.openApplication(at:URL(fileURLWithPath:"/Applications/CC Switch.app"),configuration:.init())
                    }
                    Button("查看用量网页") { manager.openWeb(URL(string:"https://chatgpt.com/codex/settings/usage")!) }
                    Divider()
                    Button("测试提醒 · " + manager.notifyStatus) { manager.testAlert() }
                    Button("系统通知设置") {
                        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=cn.mixianai.CodexMeter")!)
                    }
                    Toggle("登录时启动",isOn:Binding(get:{manager.loginItem},set:{_ in manager.toggleStartup()}))
                    Divider()
                    Button("退出 AI 管理面板") { NSApp.terminate(nil) }
                }.menuStyle(.borderlessButton).fixedSize()
            }.font(.callout)
            if !manager.titleReport.isEmpty {
                HStack(spacing:5) {
                    if manager.titleBusy { ProgressView().controlSize(.mini) }
                    Text(manager.titleReport).lineLimit(2)
                    Spacer()
                    Text(manager.dailyTitles ? "每天 23:00" : "自动整理已关")
                }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }.padding(14).frame(width:width).fixedSize(horizontal:false,vertical:true)
    }
    private var feedStatus: String {
        guard let t = manager.newsDate else { return manager.checkingNews ? "正在同步" : "连接中断" }
        let stale = manager.now.timeIntervalSince(t) > 3600
        let label = stale ? "消息上次同步 " : (manager.newsPartial ? "消息部分更新 " : "消息更新 ")
        return label + Beijing.time(t,day:stale)
    }
    private func saveNote(_ account:Reading) {
        manager.setNote(draft,identity:account.identity)
        editor = nil
    }

    private var cards:some View {
        HStack(spacing:10) {
            ForEach(manager.slots.indices,id:\.self) { i in
                meter(i).id(i)
            }
        }
    }

    @ViewBuilder private func meter(_ i:Int) -> some View {
        let slot = manager.slots[i]
        let current = manager.active == i && manager.runningCount(i) > 0
        let color:Color = [.blue, .teal, .purple, .indigo, .pink][i % 5]
        let ready = slot.current(manager.now)
        let reading = slot.reading
        let q = reading?.quota
        let window = q?.tightest
        let name = manager.note(i) ?? reading?.alias ?? "待登录"
        let shape = RoundedRectangle(cornerRadius:14,style:.continuous)
        VStack(spacing:6) {
            HStack(spacing:5) {
                Text(slot.name).font(.system(size:12,weight:.bold,design:.rounded))
                    .frame(width:20,height:20).foregroundStyle(current ? Color.white : color)
                    .background(current ? color : color.opacity(0.12),in:RoundedRectangle(cornerRadius:6))
                Text(verbatim:name).font(.system(size:13,weight:.semibold)).lineLimit(1)
                    .help(name + "  " + (reading?.alias ?? ""))
                Spacer(minLength:0)
                if let reading {
                    Button {
                        draft = manager.note(i) ?? ""
                        editor = reading
                        editing = true
                    } label: {
                        Image(systemName:"pencil").frame(width:20,height:20).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.secondary).help("编辑 " + slot.name + " 号备注")
                }
            }
            HStack(spacing:4) {
                Text(q?.planType.map(Subscription.name) ?? "Codex")
                Circle().fill(manager.runningCount(i) > 0 ? Color.green : Color.secondary.opacity(0.4)).frame(width:6,height:6)
                Text(manager.runningLabel(i)).foregroundStyle(current ? color : .secondary)
            }.font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
            if let window, let q {
                ring(window,color:color,ready:ready)
                    .help("上次查询 " + Beijing.time(q.checkedAt,day:true))
                VStack(spacing:2) {
                    if let reset = window.resetsAt {
                        Text(reset > manager.now ? QuotaTimeFormatter.countdown(until:reset,from:manager.now) + " 后重置" : "等待重置确认")
                            .font(.system(size:13,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        Text(QuotaTimeFormatter.localStamp(reset)).font(.caption).foregroundStyle(.secondary)
                    } else { Text("未公布重置时间").font(.callout) }
                }.frame(height:34).monospacedDigit()
                Group {
                    if let error = slot.error { Text(error.label).foregroundStyle(.orange) }
                    else if !ready { Text("上次数据 · 待更新").foregroundStyle(.secondary) }
                    else if let other = q.windows.first(where:{ $0 != window }) {
                        Text(other.name + "剩余 " + other.percent)
                            .help(other.resetsAt.map { "重置 " + QuotaTimeFormatter.localStamp($0) } ?? "未公布重置时间")
                    } else if let pace = window.weeklyLabel(checkedAt:q.checkedAt,now:manager.now) {
                        Text(pace.message).foregroundStyle(pace.warning ? Color.orange : color)
                            .help(pace.detail + "\n" + pace.hint)
                    } else { Text("已用 " + String(Int(window.usedPercent)) + "%").foregroundStyle(.secondary) }
                }.font(.caption).lineLimit(1).minimumScaleFactor(0.8).frame(height:15)
                if let count = q.resetCount, count > 0 {
                    Text("可用重置 \(count) 次").font(.caption).foregroundStyle(.secondary)
                        .help(q.nextExpiry.map { "最早到期 " + Beijing.time($0,day:true) } ?? "可用重置")
                }
            } else {
                VStack(spacing:10) {
                    Image(systemName:"person.crop.circle.badge.plus").font(.system(size:34)).foregroundStyle(color)
                    Text(slot.error?.label ?? (slot.checking ? "查询中…" : "用 Chrome 独立登录"))
                        .font(.callout).foregroundStyle(.secondary)
                }.frame(height:155)
            }
            Spacer(minLength:0)
            if let issue = slot.issue { Text(issue).font(.caption).foregroundStyle(.orange) }
            actions(i,color:color)
        }.padding(12).frame(width:170,height:manager.slots.contains { ($0.reading?.quota.resetCount ?? 0) > 0 || $0.issue != nil } ? 290 : 266)
            .background(color.opacity(current ? 0.085 : 0.038),in:shape)
            .overlay(shape.strokeBorder(color.opacity(current ? 0.6 : 0.16),lineWidth:current ? 1.4 : 1))
    }

    private func ring(_ window:RateWindow,color:Color,ready:Bool) -> some View {
        let tint:Color = ready ? (window.remainingPercent <= 20 ? .orange : color) : .secondary
        return ZStack {
            Circle().stroke(Color.secondary.opacity(0.14),lineWidth:7)
            Circle().trim(from:0,to:window.remainingPercent / 100)
                .stroke(tint,style:StrokeStyle(lineWidth:7,lineCap:.round))
                .rotationEffect(.degrees(-90))
            VStack(spacing:1) {
                Text(window.percent).font(.system(size:24,weight:.semibold,design:.rounded))
                    .monospacedDigit().foregroundStyle(ready && window.remainingPercent > 20 ? Color.primary : tint)
                Text(window.name + "剩余").font(.system(size:10)).foregroundStyle(.secondary)
            }
        }.frame(width:86,height:86).padding(5).accessibilityElement(children:.combine)
    }

    @ViewBuilder private func actions(_ i:Int,color:Color) -> some View {
        let slot = manager.slots[i]
        let pending = manager.hasPending(i)
        let current = manager.runningCount(i) > 0
        let busy = manager.loginIndex != nil || manager.switching != nil
        Group {
            if manager.loginIndex == i {
                if pending { Text("正在核对…") }
                else { Button("取消登录") { manager.cancel() } }
            } else if pending || slot.issue != nil || slot.error == .signedOut || slot.reading == nil {
                Button(pending ? "重试核对" : (slot.reading == nil ? "登录" : "重新登录")) {
                    if pending { manager.validate(i) } else { manager.beginLogin(i) }
                }.disabled(busy || slot.checking || (!pending && manager.slots.indices.contains(where:manager.hasPending)))
            } else {
                Button { manager.switchAccount(i) } label: {
                    Label(manager.switching == i ? "正在切换" : (current ? "回到窗口" : "打开 " + slot.name + " 号"),
                          systemImage:current ? "arrow.up.forward.app" : "arrow.left.arrow.right")
                        .frame(maxWidth:.infinity,minHeight:26).contentShape(Rectangle())
                }.disabled(busy)
            }
        }.font(.callout.weight(.medium)).buttonStyle(.plain).foregroundStyle(color)
            .frame(maxWidth:.infinity,minHeight:26).background(color.opacity(0.11),in:RoundedRectangle(cornerRadius:7))
    }
}
