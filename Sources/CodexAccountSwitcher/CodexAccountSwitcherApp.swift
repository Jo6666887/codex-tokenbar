import SwiftUI
import AppKit
import SwitcherCore
import Darwin

@main @MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private var item: NSStatusItem!
    private let panel = NSPopover()
    private var model: AccountManager!
    private var history: NSWindow?
    private func openHistory(slot:Int? = nil) {
        panel.performClose(nil)
        if history == nil {
            let view = HistoryView(manager:model,owner:slot ?? model.active ?? 0)
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:920,height:630),
                                  styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false
            window.title = "Codex 本地对话"
            window.contentView = NSHostingView(rootView:view)
            window.setContentSize(NSSize(width:920,height:630))
            window.center()
            window.delegate = self
            history = window
        }
        NSApp.activate(ignoringOtherApps:true)
        history?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === history { history = nil }
    }
    static func main() {
        umask(0o077)
        signal(SIGPIPE, SIG_IGN)
        if CommandLine.arguments.dropFirst().first == "--claude-status" {
            do { try ClaudeUsage.capture() } catch { exit(1) }
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        item.autosaveName = "CodexMeter"
        let manager = AccountManager()
        model = manager
        let host = NSHostingController(rootView:MenuBarContentView(manager:manager))
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        panel.contentViewController = host
        panel.delegate = self
        panel.behavior = .transient
        panel.animates = false
        if let button = item.button {
            button.target = self
            button.action = #selector(toggle)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium)
        }
        manager.changed = { [weak self] in self?.update() }
        manager.showHistory = { [weak self] in self?.openHistory() }
        manager.closePanel = { [weak self] in self?.panel.performClose(nil) }
        manager.showPanel = { [weak self] in self?.show() }
        update()
        manager.start()
        if let option = CommandLine.arguments.dropFirst().first,
           let slot = ["--history-A","--history-B","--history-C"].firstIndex(of:option),
           manager.slots.indices.contains(slot) { openHistory(slot:slot) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    private func update() {
        guard let b = item.button else { return }
        let palette:[NSColor] = [.systemBlue,.systemTeal,.systemPurple,.systemIndigo,.systemPink]
        var gauges = model.slots.enumerated().map { i,slot -> MenuRings.Gauge in
            let w = slot.reading?.quota.tightest
            let valid = slot.current(model.now) && w != nil
            let text = valid ? String(w!.percent.dropLast()) : (slot.error != nil || slot.issue != nil ? "!" : "–")
            let fraction = valid ? (w!.remainingPercent / 100) : 0
            return .init(label:text,fraction:fraction,color:fraction <= 0.2 ? .systemOrange : palette[i % palette.count],active:model.active == i)
        }
        let services: [(String, Double?, NSColor)] = [
            ("Claude 5 小时", model.claude?.five_hour?.remaining(at: model.now), .systemOrange),
            ("Claude 每周", model.claude?.seven_day?.remaining(at: model.now), .systemOrange),
            ("Grok Bot 每周", model.grok?.remaining(at: model.now), .systemIndigo)
        ]
        let serviceLabels = services.map { name, value, color in
            let label = value.map { $0 > 0 && $0 < 1 ? "<1" : String(Int($0)) } ?? "–"
            gauges.append(.init(label: label, fraction: (value ?? 0) / 100, color: color, active: false))
            return name + (value == nil ? " 待更新" : " 剩余 " + label + "%")
        }
        b.title = ""
        b.imagePosition = .imageOnly
        b.image = MenuRings.image(gauges,unread:model.unread != nil,serviceStart:model.slots.count)
        let labels = model.slots.enumerated().map { i,slot in
            (model.active == i ? "•" : "") + slot.name + " " + slot.badge(model.now)
        }
        let info = model.slots.enumerated().map { i,slot -> String in
            guard let q = slot.reading?.quota else { return slot.name + " · " + (slot.error?.label ?? "待登录") }
            let windows = q.windows.map { w in
                var line = w.name + "剩 " + w.percent + (w.resetsAt.map { " · " + Beijing.time($0,day:true) + " 重置" } ?? "")
                if slot.current(model.now), let pace = w.weeklyLabel(checkedAt:q.checkedAt, now:model.now) {
                    line += " · " + pace.message
                }
                return line
            }.joined(separator:"，")
            let title = slot.name + " " + model.runningLabel(i) + (model.note(i).map { " · " + $0 } ?? "")
            return title + "  " + (slot.current(model.now) ? "" : "上次数据  ") + windows
        }.joined(separator:"\n")
        b.toolTip = "左键查看额度 · 右键切换账号 · 数字为剩余百分比 · 下划线标记最近使用\n" + info + "\n" + serviceLabels.joined(separator:"\n")
        b.setAccessibilityLabel("AI 管理面板 " + (labels + serviceLabels).joined(separator:"，"))
    }
    private func show() {
        guard let button = item.button, !panel.isShown else { return }
        model.opened()
        NSApp.activate(ignoringOtherApps: true)
        panel.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
        panel.contentViewController?.view.window?.makeKey()
    }
    func popoverDidClose(_ notification: Notification) { model.closed() }
    @objc private func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            model.toggleDesktop()
        } else if panel.isShown { panel.performClose(nil) } else { show() }
    }
}
