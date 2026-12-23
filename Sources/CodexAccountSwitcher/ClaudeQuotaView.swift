import SwiftUI
import SwitcherCore

struct ServiceQuotas: View {
    let now: Date
    let width: CGFloat
    let sample: ClaudeUsage?
    let grok: GrokUsage?
    @State private var message = ""
    private let clay = Color(red: 0.86, green: 0.43, blue: 0.27)
    private let blue = Color.indigo
    private var column: CGFloat { (width - 20) / 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Text("Claude").font(.callout.bold())
                        if let sample {
                            Text((width > 400 ? "上报 " : "") + Beijing.time(sample.sampled, day: width > 400))
                                .foregroundStyle(now.timeIntervalSince(sample.sampled) > 900 ? Color.orange : .secondary)
                                .help("最近上报 " + Beijing.time(sample.sampled, day: true))
                        } else {
                            Button("接入") { connect() }
                        }
                        Spacer(minLength: 0)
                        Link("用量 ↗", destination: URL(string: "https://claude.ai/settings/usage")!)
                    }.padding(.horizontal, 12).frame(height: 18)
                    HStack(spacing: 10) {
                        claude("5 小时", sample?.five_hour)
                        claude("每周", sample?.seven_day)
                    }
                }.frame(width: column * 2 + 10).panelStyle(clay)
                VStack(spacing: 8) {
                    HStack(spacing: 3) {
                        Button {
                            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anysphere.sand") {
                                NSWorkspace.shared.open(url)
                            } else {
                                NSWorkspace.shared.open(URL(string: "https://grok.com/")!)
                            }
                        } label: { Text("Grok Bot ↗").font(.callout.bold()) }
                        .buttonStyle(.plain).help("打开 Grok Bot")
                        Spacer(minLength: 0)
                        if let grok, width > 400 {
                            Text(Beijing.time(grok.sampled))
                                .foregroundStyle(now.timeIntervalSince(grok.sampled) > 900 ? Color.orange : .secondary)
                        }
                    }.padding(.horizontal, 10).frame(height: 18)
                    gauge("每周剩余", grok?.remaining(at: now), blue,
                          grok.map { $0.remaining(at: now) == nil ? "等待更新" :
                              QuotaTimeFormatter.countdown(until: $0.reset, from: now) + "后重置" } ?? "等待同步")
                        .help(grok.map { "上报 " + Beijing.time($0.sampled, day: true) + " · 重置 " + QuotaTimeFormatter.localStamp($0.reset) }
                              ?? "打开 Grok Bot 账户菜单查看用量，等待客户端更新")
                }.frame(width: column).panelStyle(blue)
            }
            if !message.isEmpty && sample == nil {
                Text(message).fixedSize(horizontal: false, vertical: true)
            }
        }.font(.caption).monospacedDigit().buttonStyle(.borderless)
    }

    private func claude(_ name: String, _ window: ClaudeUsage.Window?) -> some View {
        let value = window?.remaining(at: now)
        let detail = window.map { value == nil ? "已重置 · 待上报" :
            QuotaTimeFormatter.countdown(until: $0.reset, from: now) + "后重置" } ?? "等待上报"
        return gauge(name + "剩余", value, clay, detail)
            .help(window.map { "北京时间 " + QuotaTimeFormatter.localStamp($0.reset) } ?? "等待 Claude Code 上报")
    }

    private func gauge(_ label: String, _ value: Double?, _ color: Color, _ detail: String) -> some View {
        VStack(spacing: 7) {
            ZStack {
                Circle().stroke(color.opacity(0.17), style: StrokeStyle(lineWidth: 5, dash: value == nil ? [3, 3] : []))
                if let value, value > 0 {
                    Circle().trim(from: 0, to: value / 100)
                        .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                VStack(spacing: 0) {
                    Text(value.map { $0.formatted(.number.precision(.fractionLength(0...2))) + "%" } ?? "—")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(value == nil ? Color.secondary : ((value ?? 100) <= 20 ? .orange : .primary))
                    Text(label).font(.system(size: 9)).foregroundStyle(.secondary)
                }.frame(width: 54).lineLimit(1).minimumScaleFactor(0.65)
            }.frame(width: 66, height: 66).padding(3)
            Text(detail).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(width: column).accessibilityElement(children: .combine)
    }

    private func connect() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        let file = dir.appendingPathComponent("settings.json")
        guard let executable = Bundle.main.executableURL else { return }
        let command = "'" + executable.path.replacingOccurrences(of: "'", with: "'\\''") + "' --claude-status"
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: file.path) {
                let settings = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
                if (settings?["statusLine"] as? [String: Any])?["command"] as? String != command {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    message = "已复制命令。请在 ~/.claude/settings.json 中手动配置 statusLine.command，原配置已保留。"
                    return
                }
            } else {
                let settings = ["statusLine": ["type": "command", "command": command]]
                try JSONSerialization.data(withJSONObject: settings, options: .prettyPrinted)
                    .write(to: file, options: .withoutOverwriting)
            }
            message = "已接入。请用订阅账号登录最新版 Claude Code，重启会话后发送一条消息。"
        } catch {
            message = "接入失败：" + error.localizedDescription
        }
    }
}

private extension View {
    func panelStyle(_ color: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return padding(.vertical, 10)
            .background(color.opacity(0.065), in: shape)
            .overlay(shape.strokeBorder(color.opacity(0.2)))
    }
}
