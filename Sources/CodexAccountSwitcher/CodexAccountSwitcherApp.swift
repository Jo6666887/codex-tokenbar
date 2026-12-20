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
    private func openHistory() {
        panel.performClose(nil)
        if history == nil {
            let view = HistoryView(manager:model,owner:model.active ?? 0)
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
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    private func update() {
        guard let b = item.button else { return }
        let symbol = model.unread != nil ? "bell.badge.fill" : "terminal"
        b.image = NSImage(systemSymbolName:symbol,accessibilityDescription:"Codex 额度")?
            .withSymbolConfiguration(.init(pointSize:12,weight:.medium))
        let labels = model.slots.enumerated().map { i,slot in
            (model.active == i ? "•" : "") + slot.name + " " + slot.badge(model.now)
        }
        b.title = " " + labels.joined(separator:"   ")
        let info = model.slots.map { slot -> String in
            guard let q = slot.reading?.quota else { return slot.name + " · " + (slot.error?.label ?? "待登录") }
            let windows = q.windows.map { w in
                var line = w.name + "剩 " + w.percent + (w.resetsAt.map { " · " + Beijing.time($0,day:true) + " 重置" } ?? "")
                if slot.current(model.now), let pace = w.weeklyLabel(checkedAt:q.checkedAt, now:model.now) {
                    line += " · " + pace.message
                }
                return line
            }.joined(separator:"，")
            return slot.name + "  " + (slot.current(model.now) ? "" : "上次数据  ") + windows
        }.joined(separator:"\n")
        b.toolTip = "左键查看额度 · 右键切换账号 · 圆点表示上次使用\n" + info
        b.setAccessibilityLabel("Codex 额度 " + labels.joined(separator:"，"))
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
