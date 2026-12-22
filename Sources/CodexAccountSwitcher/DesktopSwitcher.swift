import AppKit
import SwitcherCore

@MainActor
final class DesktopSwitcher {
    private let root: URL
    private let bundle = "com.openai.codex"
    private var cache = [pid_t:(Date, DesktopProfile)]()
    private var observer: NSObjectProtocol?
    var onSelection: ((DesktopProfile) -> Void)?

    init(root: URL) { self.root = root }

    private func profile(_ app: NSRunningApplication) -> DesktopProfile? {
        guard !app.isTerminated, app.bundleIdentifier == bundle,
              let date = app.launchDate else { return nil }
        let pid = app.processIdentifier
        if let (last, profile) = cache[pid], date == last { return profile }
        // Only read argv for a known desktop process. Never inspect its environment.
        let ps = Process()
        let output = Pipe()
        ps.executableURL = URL(fileURLWithPath:"/bin/ps")
        ps.arguments = ["-ww","-p",String(pid),"-o","args="]
        ps.standardOutput = output
        ps.standardError = FileHandle.nullDevice
        do { try ps.run() } catch { return nil }
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        guard ps.terminationStatus == 0,
              let args = String(data:bytes,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines),
              let kind = DesktopProfile.identify(arguments:args,root:root) else { return nil }
        cache[pid] = (date,kind)
        return kind
    }

    private var running: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier:bundle).filter { !$0.isTerminated }
    }
    func profiles() -> [DesktopProfile] {
        running.compactMap { profile($0) }
    }
    var onRunningChange: (() -> Void)?
    private var lifecycle:[NSObjectProtocol] = []
    func observe() {
        for event in [NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didTerminateApplicationNotification] {
            lifecycle.append(NSWorkspace.shared.notificationCenter.addObserver(forName:event,object:nil,queue:.main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == "com.openai.codex" else { return }
                Task { @MainActor in self?.onRunningChange?() }
            })
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            Task { @MainActor in
                guard let self, let p = self.profile(app) else { return }
                self.onSelection?(p)
            }
        }
        if let app = NSWorkspace.shared.frontmostApplication, let p = profile(app) {
            onSelection?(p)
        } else if running.count == 1, let app = running.first, let p = profile(app) {
            onSelection?(p)
        }
    }

    enum Failure: Error { case unavailable, unidentified, ambiguous, launch }
    func open(_ target: DesktopProfile, home: URL) async throws {
        let instances = running
        let matches = instances.filter { profile($0) == target }
        guard matches.count < 2 else { throw Failure.ambiguous }
        if let app = matches.first {
            if app.isHidden { app.unhide() }
            NSApp.yieldActivation(to:app)
            guard app.isActive || app.activate(options:[]) else { throw Failure.launch }
            return
        }
        guard !instances.contains(where:{profile($0) == nil}) else { throw Failure.unidentified }
        let url = URL(fileURLWithPath:"/Applications/ChatGPT.app")
        guard Bundle(url:url)?.bundleIdentifier == bundle else { throw Failure.unavailable }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = true
        if let path = target.dataPath(root:root) {
            try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            config.environment = ["CODEX_HOME":home.path,"CODEX_ELECTRON_USER_DATA_PATH":path.path]
            config.arguments = ["--user-data-dir=" + path.path]
        }
        let app = try await NSWorkspace.shared.openApplication(at:url,configuration:config)
        guard app.bundleIdentifier == bundle, profile(app) == target else { throw Failure.unidentified }
    }
}
