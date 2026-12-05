import BackgroundTasks
import Foundation
import Observation
import UIKit
import UserNotifications
import WeShirtCore

/// Coordinates APNs device token registration, UNUserNotificationCenter presentation/routing,
/// revision dedup + coalescing, TASK_REGISTERED silent wake-ups, and BGAppRefreshTask scheduling.
@Observable
@MainActor
public final class PushNotificationCoordinator: NSObject, UNUserNotificationCenterDelegate {
    public let localScheduler: LocalReminderScheduler

    public var authorizationStatus: UNAuthorizationStatus = .notDetermined
    public var apnsTokenHex: String?
    public var liveActivityPushToStartTokenHex: String?
    public var isRegisteredWithServer: Bool = false
    public var lastRegistrationError: String?

    @ObservationIgnored public var onRouteDestination: ((NotificationDestination) -> Void)?
    @ObservationIgnored public var onSilentTaskRegisteredWakeup: (() async -> Bool)?
    @ObservationIgnored public var onDeviceTokenUpdated: (() -> Void)?

    @ObservationIgnored private let center: UNUserNotificationCenter
    @ObservationIgnored private var revisionLedger = EventRevisionLedger(maxEntries: 256)
    @ObservationIgnored private var noticeCoalescing = TaskNoticeCoalescing()

    public var isSystemAuthorized: Bool {
        authorizationStatus == .authorized
            || authorizationStatus == .provisional
            || authorizationStatus == .ephemeral
    }

    public var apnsEnvironment: String {
        if let configured = Bundle.main.infoDictionary?["WeShirtAPNsEnvironment"] as? String {
            let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed == "sandbox" || trimmed == "production" {
                return trimmed
            }
        }
        #if DEBUG
        return "sandbox"
        #else
        return "production"
        #endif
    }

    public init(center: UNUserNotificationCenter = .current()) {
        self.center = center
        self.localScheduler = LocalReminderScheduler(center: center)
        super.init()
    }

    public func configureCategoriesAndDelegate() {
        center.delegate = self
        localScheduler.registerCategories()
    }

    public func refreshAuthorizationStatus() async {
        let settings = await center.notificationSettings()
        self.authorizationStatus = settings.authorizationStatus
        if isSystemAuthorized {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    @discardableResult
    public func requestAuthorizationAndRegister() async -> Bool {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            await refreshAuthorizationStatus()
            if granted {
                UIApplication.shared.registerForRemoteNotifications()
            }
            return granted
        } catch {
            lastRegistrationError = error.localizedDescription
            await refreshAuthorizationStatus()
            return false
        }
    }

    public func didRegisterForRemoteNotifications(deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        guard !hex.isEmpty else { return }
        self.apnsTokenHex = hex
        self.lastRegistrationError = nil
        onDeviceTokenUpdated?()
    }

    public func didFailToRegisterForRemoteNotifications(error: any Error) {
        self.lastRegistrationError = error.localizedDescription
    }

    public func updateLiveActivityPushToStartToken(_ tokenHex: String?) async {
        self.liveActivityPushToStartTokenHex = tokenHex
    }

    public func syncInstallationRegistration(
        apiClient: APIClient,
        installationId: String,
        appVersion: String,
        notificationsEnabled: Bool
    ) async {
        if notificationsEnabled {
            guard let token = apnsTokenHex, !token.isEmpty else {
                UIApplication.shared.registerForRemoteNotifications()
                return
            }
            let request = MobileInstallationRequest(
                provider: "apns",
                token: token,
                notificationsEnabled: true,
                appVersion: appVersion,
                platform: "ios",
                pushEnvironment: apnsEnvironment,
                liveActivityPushToStartToken: liveActivityPushToStartTokenHex
            )
            do {
                _ = try await apiClient.registerInstallation(installationId: installationId, request)
                isRegisteredWithServer = true
                lastRegistrationError = nil
            } catch {
                isRegisteredWithServer = false
                lastRegistrationError = (error as? APIError)?.formattedDisplayText ?? error.localizedDescription
            }
        } else {
            do {
                _ = try await apiClient.disableInstallationNotifications(
                    installationId: installationId,
                    appVersion: appVersion
                )
                isRegisteredWithServer = false
                lastRegistrationError = nil
            } catch {
                lastRegistrationError = (error as? APIError)?.formattedDisplayText ?? error.localizedDescription
            }
        }
    }

    public func handleRemoteNotification(userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        guard let payload = NotificationPayload.parse(userInfo: userInfo) else {
            return .noData
        }
        if let eventId = payload.eventId, !eventId.isEmpty {
            guard revisionLedger.shouldAccept(eventKey: eventId, revision: max(1, payload.revision)) else {
                return .noData
            }
        }

        if payload.kind == .taskRegistered {
            let updated = await performBackgroundRefresh()
            return updated ? .newData : .noData
        }
        return .newData
    }

    public func performBackgroundRefresh() async -> Bool {
        guard let handler = onSilentTaskRegisteredWakeup else {
            return false
        }
        return await handler()
    }

    public func scheduleNextBackgroundRefresh(hasActiveTasks: Bool) {
        let taskId = WeShirtAppDelegate.backgroundRefreshTaskIdentifier
        if !hasActiveTasks {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskId)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: taskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    // MARK: - Foreground Dedup & Deep-Link Routing Helpers

    private func presentationOptions(for payload: NotificationPayload?) -> UNNotificationPresentationOptions {
        guard let payload else {
            return [.banner, .sound, .list]
        }

        if let eventId = payload.eventId, !eventId.isEmpty {
            guard revisionLedger.shouldAccept(eventKey: eventId, revision: max(1, payload.revision)) else {
                return []
            }
        }

        if let taskId = payload.taskId, !taskId.isEmpty {
            let mappedKind: TaskNoticeKind?
            switch payload.kind {
            case .taskFinished: mappedKind = .taskFinished
            case .estimatedEnd: mappedKind = .estimatedEnd
            case .queueThreeMinutes: mappedKind = .queueThreeMinutes
            default: mappedKind = nil
            }
            if let mappedKind {
                let decision = noticeCoalescing.evaluate(taskId: taskId, kind: mappedKind)
                if case .suppressDuplicate = decision {
                    return []
                }
                if mappedKind == .taskFinished {
                    // Server-confirmed completion replaces any pending local estimated reminder.
                    localScheduler.cancelReminders(forTaskId: taskId)
                }
            }
        }

        if payload.kind == .taskRegistered {
            Task {
                _ = await self.performBackgroundRefresh()
            }
            return []
        }

        return [.banner, .sound, .list]
    }

    private func routeFromTap(payload: NotificationPayload?) {
        guard let payload else { return }
        onRouteDestination?(payload.destination)
    }

    // MARK: - UNUserNotificationCenterDelegate

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let payload = NotificationPayload.parse(userInfo: notification.request.content.userInfo)
        return await MainActor.run {
            self.presentationOptions(for: payload)
        }
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let payload = NotificationPayload.parse(userInfo: response.notification.request.content.userInfo)
        await MainActor.run {
            self.routeFromTap(payload: payload)
        }
    }
}
