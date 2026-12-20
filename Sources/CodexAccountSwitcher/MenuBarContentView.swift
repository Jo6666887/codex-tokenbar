import SwiftUI
import AppKit
import SwitcherCore

struct MenuBarContentView: View {
    @ObservedObject var manager: AccountManager
    private var checking: Bool { manager.slots.contains { $0.checking } }
    var body: some View {
        VStack(alignment:.leading, spacing:13) {
            HStack(spacing:8) {
                Image(systemName:"terminal.fill").font(.title3).foregroundStyle(.secondary)
                Text("Codex 重置倒计时").font(.system(size:16,weight:.semibold))
                Spacer()
                Text(checking ? "更新中" : "下次查询 " + Beijing.time(manager.nextPoll))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Button { manager.refresh() } label: { Image(systemName:"arrow.clockwise").frame(width:22,height:22) }
                    .buttonStyle(.borderless).disabled(checking).help("刷新两个账号的额度")
            }
            ForEach(manager.slots.indices,id:\.self) { i in
                meter(i)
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
                }.buttonStyle(.plain).help("切换查看两个账号的本地对话和归档")
                Spacer()
                Label("右键菜单栏切号",systemImage:"computermouse")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Menu("设置") {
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
                    Button("退出 Codex 额度") { NSApp.terminate(nil) }
                }.menuStyle(.borderlessButton).fixedSize()
            }.font(.callout)
        }.padding(16).frame(width:382).fixedSize(horizontal:false,vertical:true)
    }
    private var feedStatus: String {
        guard let t = manager.newsDate else { return manager.checkingNews ? "正在同步" : "连接中断" }
        let stale = manager.now.timeIntervalSince(t) > 3600
        let label = stale ? "消息上次同步 " : (manager.newsPartial ? "消息部分更新 " : "消息更新 ")
        return label + Beijing.time(t,day:stale)
    }
    @ViewBuilder private func meter(_ i:Int) -> some View {
        let slot = manager.slots[i]
        let current = manager.active == i
        let color: Color = i == 0 ? .accentColor : .teal
        let ready = slot.current(manager.now)
        let name = slot.reading?.alias ?? (i == 0 ? "当前账号" : "第二个账号")
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:7) {
                Text(slot.name).font(.system(size:12,weight:.bold,design:.rounded))
                    .frame(width:22,height:22).background(current ? color : color.opacity(0.13),in:RoundedRectangle(cornerRadius:6)).foregroundStyle(current ? Color.white : color)
                Text(verbatim:name).fontWeight(.semibold).lineLimit(1)
                if let plan = slot.reading?.quota.planType { Text(Subscription.name(plan)).font(.callout.weight(.semibold)).foregroundStyle(color).fixedSize() }
                Spacer(minLength:3)
                if manager.switching == i {
                    ProgressView().controlSize(.small)
                    Text("正在切换").font(.caption).foregroundStyle(.secondary)
                } else if slot.reading != nil && slot.issue == nil && slot.error != .signedOut {
                    Button {
                        manager.switchAccount(i)
                    } label: {
                        Label(current ? "回到窗口" : "切到 " + slot.name + " 号",
                              systemImage:current ? "arrow.up.forward.app" : "arrow.left.arrow.right")
                            .font(.system(size:12,weight:.medium)).fixedSize()
                            .padding(.horizontal,9).frame(height:24)
                            .foregroundStyle(current ? color : Color.white)
                            .background(current ? color.opacity(0.10) : (i == 0 ? Color.accentColor : Color(red:0,green:0.47,blue:0.48)),
                                        in:RoundedRectangle(cornerRadius:7))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .disabled(manager.switching != nil || manager.loginIndex != nil)
                        .help("打开这个账号的独立窗口和本地对话，保留另一边的任务。")
                } else if slot.checking { ProgressView().controlSize(.mini) }
            }
            .help(slot.reading.map { "上次查询 " + Beijing.time($0.quota.checkedAt,day:true) } ?? "待登录")
            if let q = slot.reading?.quota {
                ForEach(Array(q.windows.enumerated()),id:\.offset) { j,w in
                    if j != 0 { Divider() }
                    let tint:Color = !ready ? .secondary : (w.remainingPercent <= 20 ? .orange : color)
                    HStack(alignment:.center,spacing:8) {
                        VStack(alignment:.leading,spacing:4) {
                            if let d = w.resetsAt {
                                if d > manager.now {
                                    HStack(alignment:.firstTextBaseline,spacing:4) {
                                        if d.timeIntervalSince(manager.now) < 60 {
                                            Text("不到 1 分钟").font(.title3.bold())
                                        } else {
                                            let parts = QuotaTimeFormatter.parts(until:d,from:manager.now)
                                            ForEach(Array(parts.enumerated()),id:\.offset) { idx,part in
                                                Text("\(part.value)")
                                                    .font(.system(size:idx == 0 ? 33 : 25,weight:.semibold,design:.rounded))
                                                    .monospacedDigit()
                                                    .contentTransition(.numericText())
                                                Text(part.unit).font(.system(size:14,weight:.medium))
                                                    .padding(.trailing,idx == 0 ? 3 : 0)
                                            }
                                        }
                                        Text("后重置").font(.system(size:13)).foregroundStyle(.secondary)
                                    }.lineLimit(1).minimumScaleFactor(0.85)
                                } else {
                                    Text("等待重置确认").font(.headline)
                                }
                                Text(QuotaTimeFormatter.localStamp(d)).font(.callout).foregroundStyle(.secondary)
                                    .monospacedDigit().fixedSize()
                            } else {
                                Text("未公布重置时间").font(.headline)
                            }
                        }.foregroundStyle(ready ? Color.primary : Color.secondary)
                        Spacer(minLength:0)
                        VStack(alignment:.trailing,spacing:7) {
                            HStack(alignment:.firstTextBaseline,spacing:4) {
                                Text(w.durationMinutes == 10080 ? "周剩余" : w.name + "剩余")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(w.percent).font(.system(size:17,weight:.semibold,design:.rounded)).foregroundStyle(tint)
                            }.fixedSize()
                            GeometryReader { proxy in
                                ZStack(alignment:.leading) {
                                    Capsule().fill(Color.secondary.opacity(0.16))
                                    Capsule().fill(tint).frame(width:proxy.size.width * w.remainingPercent / 100)
                                }
                            }.frame(width:88,height:5)
                        }
                    }
                    if ready, let pace = w.weeklyLabel(checkedAt:q.checkedAt, now:manager.now) {
                        HStack(spacing:5) {
                            Image(systemName:pace.warning ? "hourglass" : "chart.line.uptrend.xyaxis")
                            Text(pace.message).fontWeight(.medium)
                            Spacer(minLength:3)
                            Text(pace.detail).foregroundStyle(.secondary)
                        }
                        .font(.callout).monospacedDigit().lineLimit(1).minimumScaleFactor(0.83)
                        .foregroundStyle(pace.warning ? Color.orange : color)
                        .help(pace.hint)
                    }
                }
                if let count = q.resetCount, count > 0 {
                    HStack {
                        Text("可用重置 \(count) 次")
                        Spacer()
                        if let exp = q.nextExpiry {
                            Text("最早 \(Beijing.time(exp,day:true)) 到期")
                        }
                    }.font(.callout).foregroundStyle(.secondary)
                }
            }
            if manager.loginIndex == i {
                HStack {
                    Text("等待 Chrome 登录…")
                    Spacer()
                    if !manager.hasPending(i) { Button("取消") { manager.cancel() } }
                }.font(.callout)
            } else if manager.hasPending(i) || slot.issue != nil || slot.error == .signedOut || (slot.reading == nil && !slot.checking && slot.error == nil) {
                HStack {
                    Text(slot.issue ?? (slot.error == .signedOut ? "请重新授权此账号" : "用 Chrome 独立登录"))
                        .foregroundStyle(.secondary).font(.callout)
                    Spacer()
                    let retry = manager.hasPending(i)
                    Button(retry ? "重试核对" : (i == 1 && slot.reading == nil ? "登录第二个账号" : "重新登录")) {
                        if retry { manager.validate(i) } else { manager.beginLogin(i) }
                    }.buttonStyle(.borderedProminent).controlSize(.small).disabled(manager.loginIndex != nil)
                }
            } else if let error = slot.error {
                Text(error.label).font(.caption).foregroundStyle(.orange)
            } else if slot.reading != nil && !ready {
                Text("等待官方更新，上次数据仅供参考").font(.caption).foregroundStyle(.orange)
            }
        }.padding(.horizontal,14).padding(.vertical,12)
            .background(color.opacity(0.055), in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(color.opacity(0.14)))
    }
}
