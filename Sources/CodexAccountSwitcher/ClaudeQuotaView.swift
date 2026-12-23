import SwiftUI
import SwitcherCore

struct ClaudeQuotaView: View {
    let now: Date
    @State private var sample: ClaudeUsage?
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Claude").fontWeight(.semibold)
                if let sample {
                    Text("上报 " + Beijing.time(sample.sampled, day: true))
                        .foregroundStyle(now.timeIntervalSince(sample.sampled) > 900 ? Color.orange : Color.secondary)
                } else {
                    Button("接入 Claude Code") { connect() }.buttonStyle(.borderless)
                }
                Spacer()
                Link("官方用量 ↗", destination: URL(string: "https://claude.ai/settings/usage")!)
            }
            HStack(spacing: 12) {
                quota("5 小时", sample?.five_hour)
                Divider().frame(height: 34)
                quota("每周", sample?.seven_day)
            }
            if !message.isEmpty && sample == nil {
                Text(message).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.caption).monospacedDigit().padding(10)
        .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .onChange(of: now, initial: true) { _, _ in
            sample = try? JSONDecoder().decode(ClaudeUsage.self, from: Data(contentsOf: ClaudeUsage.file))
        }
    }

    private func quota(_ name: String, _ window: ClaudeUsage.Window?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let window, let value = window.remaining(at: now) {
                HStack {
                    Text(name)
                    Spacer()
                    Text("剩余 " + value.formatted(.number.precision(.fractionLength(0...2))) + "%")
                        .bold().foregroundStyle(value <= 20 ? Color.orange : Color.primary)
                }
                ProgressView(value: value, total: 100).tint(.orange)
                Text(QuotaTimeFormatter.countdown(until: window.reset, from: now) + "后重置")
                    .help("北京时间 " + QuotaTimeFormatter.localStamp(window.reset))
            } else {
                Text(name + "剩余  —").bold()
                Text(window == nil ? "等待 Claude Code 上报" : "已到重置时间，待更新")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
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
