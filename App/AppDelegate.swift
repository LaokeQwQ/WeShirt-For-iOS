import BackgroundTasks
import Foundation
import UIKit

@MainActor
public final class WeShirtAppDelegate: NSObject, UIApplicationDelegate {
    public static let backgroundRefreshTaskIdentifier = "com.laoke.weshirt.refresh"

    public weak var appStore: AppStore?
    private var pendingDeviceToken: Data?
    private var pendingRegistrationError: (any Error)?
    private var registeredBGTask = false

    public func attach(store: AppStore) {
        self.appStore = store
        if let pendingDeviceToken {
            store.pushCoordinator.didRegisterForRemoteNotifications(deviceToken: pendingDeviceToken)
            self.pendingDeviceToken = nil
        }
        if let pendingRegistrationError {
            store.pushCoordinator.didFailToRegisterForRemoteNotifications(error: pendingRegistrationError)
            self.pendingRegistrationError = nil
        }
    }

    public func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        registerBackgroundRefreshTaskIfNeeded()
        return true
    }

    public func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        if let store = appStore {
            store.pushCoordinator.didRegisterForRemoteNotifications(deviceToken: deviceToken)
        } else {
            pendingDeviceToken = deviceToken
        }
    }

    public func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: any Error
    ) {
        if let store = appStore {
            store.pushCoordinator.didFailToRegisterForRemoteNotifications(error: error)
        } else {
            pendingRegistrationError = error
        }
    }

    public func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        guard let store = appStore else {
            return .noData
        }
        return await store.pushCoordinator.handleRemoteNotification(userInfo: userInfo)
    }

    private struct SendableRefreshTaskBox: @unchecked Sendable {
        let task: BGAppRefreshTask
    }

    private func registerBackgroundRefreshTaskIfNeeded() {
        guard !registeredBGTask else { return }
        registeredBGTask = true
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.backgroundRefreshTaskIdentifier,
            using: nil
        ) { [weak self] task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let box = SendableRefreshTaskBox(task: refreshTask)
            Task { @MainActor [weak self] in
                await self?.handleBackgroundAppRefresh(box.task)
            }
        }
    }

    private func handleBackgroundAppRefresh(_ task: BGAppRefreshTask) async {
        let work = Task<Bool, Never> { @MainActor [weak self] in
            guard let store = self?.appStore, store.isLoggedIn else {
                return false
            }
            let succeeded = await store.pushCoordinator.performBackgroundRefresh()
            store.handleSceneEnteredBackground()
            return succeeded
        }

        task.expirationHandler = {
            work.cancel()
        }

        let success = await work.value
        task.setTaskCompleted(success: success)
    }
}
