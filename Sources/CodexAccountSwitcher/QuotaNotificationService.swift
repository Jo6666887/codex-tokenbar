import AppKit
import Foundation
import Security
import SwitcherCore
import UserNotifications

enum QuotaNotificationAuthorizationStatus {
    case notDetermined
    case denied
    case authorized
    case provisional
    case ephemeral
    case compatibility
}

final class QuotaNotificationService: NSObject,
    UNUserNotificationCenterDelegate,
    NSUserNotificationCenterDelegate {
    private let center: UNUserNotificationCenter
    private let legacyCenter: NSUserNotificationCenter
    private let defaults: UserDefaults
    private let compatibilityModeKey = "quotaNotificationCompatibilityMode"

    var opened: (() -> Void)?

    override init() {
        center = .current()
        legacyCenter = .default
        defaults = .standard
        super.init()
        center.delegate = self
        legacyCenter.delegate = self
    }

    func requestAuthorization() async throws -> Bool {
        if shouldPreferCompatibilityMode {
            defaults.set(true, forKey: compatibilityModeKey)
            return true
        }

        do {
            let granted = try await center.requestAuthorization(
                options: [.alert]
            )
            if granted {
                defaults.set(false, forKey: compatibilityModeKey)
            }
            return granted
        } catch {
            guard shouldUseCompatibilityMode(for: error) else { throw error }
            // UserNotifications rejects ad-hoc signed local builds on some macOS
            // versions. The legacy local center still supports on-device alerts.
            defaults.set(true, forKey: compatibilityModeKey)
            return true
        }
    }

    func authorizationStatus() async -> QuotaNotificationAuthorizationStatus {
        if shouldPreferCompatibilityMode {
            return .compatibility
        }

        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized: return .authorized
        case .provisional: return .provisional
        case .ephemeral: return .ephemeral
        @unknown default: return .notDetermined
        }
    }

    func deliver(_ item: Notice) async -> Bool {
        let status = await authorizationStatus()
        if status == .compatibility {
            let n = makeLegacyNotification(identifier: item.key, title: item.title, body: item.body)
            legacyCenter.deliver(n)
            return true
        }
        guard status == .authorized || status == .provisional || status == .ephemeral else { return false }
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = item.body
        do {
            try await center.add(UNNotificationRequest(identifier: item.key, content: content, trigger: nil))
            return true
        } catch { return false }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        DispatchQueue.main.async {
            self.opened?()
        }
        completionHandler()
    }

    nonisolated func userNotificationCenter(
        _ center: NSUserNotificationCenter,
        shouldPresent notification: NSUserNotification
    ) -> Bool {
        true
    }

    nonisolated func userNotificationCenter(
        _ center: NSUserNotificationCenter,
        didActivate notification: NSUserNotification
    ) {
        DispatchQueue.main.async {
            self.opened?()
        }
    }

    private func makeLegacyNotification(
        identifier: String,
        title: String,
        body: String,
        profileID: UUID? = nil
    ) -> NSUserNotification {
        let notification = NSUserNotification()
        notification.identifier = identifier
        notification.title = title
        notification.informativeText = body
        notification.soundName = nil
        if let profileID {
            notification.userInfo = ["profileID": profileID.uuidString]
        }
        return notification
    }

    private func shouldUseCompatibilityMode(for error: Error) -> Bool {
        let error = error as NSError
        return error.domain == "UNErrorDomain" && error.code == 1
    }

    private var shouldPreferCompatibilityMode: Bool {
        defaults.bool(forKey: compatibilityModeKey) || !hasSigningTeamIdentifier
    }

    private var hasSigningTeamIdentifier: Bool {
        var code: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess,
              let code else {
            return false
        }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess,
              let staticCode else {
            return false
        }

        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &information) == errSecSuccess,
              let dictionary = information as? [String: Any],
              let teamIdentifier = dictionary[kSecCodeInfoTeamIdentifier as String]
                as? String else {
            return false
        }
        return !teamIdentifier.isEmpty
    }

}
