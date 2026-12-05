import Foundation

/// Wire response for `/api/mobile/auth/exchange` and `/api/mobile/auth/refresh`.
public struct MobileAuthTokensResponse: Codable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let accessExpiresAt: Date?
    public let refreshExpiresAt: Date?
    public let accessExpiresIn: Int?
    public let refreshExpiresIn: Int?
    public let sessionId: String?
    public let user: UserProfile?

    public init(
        accessToken: String,
        refreshToken: String,
        accessExpiresAt: Date? = nil,
        refreshExpiresAt: Date? = nil,
        accessExpiresIn: Int? = nil,
        refreshExpiresIn: Int? = nil,
        sessionId: String? = nil,
        user: UserProfile? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.accessExpiresAt = accessExpiresAt
        self.refreshExpiresAt = refreshExpiresAt
        self.accessExpiresIn = accessExpiresIn
        self.refreshExpiresIn = refreshExpiresIn
        self.sessionId = sessionId
        self.user = user
    }

    public func toStoredSession(
        preservingProfile fallbackProfile: UserProfile? = nil,
        now: Date = Date()
    ) -> StoredSession {
        let resolvedAccessExp = accessExpiresAt ?? now.addingTimeInterval(TimeInterval(accessExpiresIn ?? 900))
        let resolvedRefreshExp = refreshExpiresAt ?? now.addingTimeInterval(TimeInterval(refreshExpiresIn ?? 30 * 86400))
        let profile = user ?? fallbackProfile
        return StoredSession(
            accessToken: accessToken,
            refreshToken: refreshToken,
            accessExpiresAt: resolvedAccessExp,
            refreshExpiresAt: resolvedRefreshExp,
            sessionId: sessionId ?? "",
            userId: profile?.id ?? "",
            cachedProfile: profile,
            updatedAt: now
        )
    }
}

public typealias TokenRefreshExecutor = @Sendable (
    _ refreshToken: String,
    _ installationId: String
) async throws -> MobileAuthTokensResponse

/// Single-process actor coordinating proactive and reactive 401 refresh with CAS persistence.
public actor TokenRefreshCoordinator {
    public static let defaultProactiveMarginSeconds: TimeInterval = 30

    private let storage: any SessionStorage
    private let proactiveMarginSeconds: TimeInterval
    private let clock: @Sendable () -> Date
    private var executor: TokenRefreshExecutor?

    private struct InFlightRefresh {
        let id: UUID
        let fence: SessionFence
        let task: Task<StoredSession, any Error>
    }

    private var inFlight: InFlightRefresh?

    public init(
        storage: any SessionStorage,
        proactiveMarginSeconds: TimeInterval = TokenRefreshCoordinator.defaultProactiveMarginSeconds,
        clock: @escaping @Sendable () -> Date = { Date() },
        executor: TokenRefreshExecutor? = nil
    ) {
        self.storage = storage
        self.proactiveMarginSeconds = proactiveMarginSeconds
        self.clock = clock
        self.executor = executor
    }

    public func setExecutor(_ executor: @escaping TokenRefreshExecutor) {
        self.executor = executor
    }

    public func currentSession() -> StoredSession? {
        storage.readSession()
    }

    public func installationId() -> String {
        storage.installationId()
    }

    @discardableResult
    public func saveNewLogin(_ session: StoredSession) throws -> SessionFence {
        try storage.saveNewLogin(session)
    }

    public func clearAll() throws {
        try storage.clearAll()
    }

    /// Returns a valid access token, proactively refreshing when within 30s of expiry.
    public func validAccessToken(now: Date? = nil) async throws -> String {
        let currentNow = now ?? clock()
        let snapshot = storage.readSnapshot()
        guard let session = snapshot.session else {
            throw APIError.local(code: "unauthenticated", message: "请先登录账号", status: 401)
        }
        if session.accessExpiresAt.timeIntervalSince(currentNow) > proactiveMarginSeconds {
            return session.accessToken
        }
        return try await refresh(rejectedAccessToken: session.accessToken)
    }

    /// Coalesces concurrent refreshes for the same session and persists rotated credentials via CAS.
    /// Runs refresh + CAS in an unstructured task so parent view cancellation never drops a rotated `mr1` token.
    public func refresh(rejectedAccessToken: String? = nil) async throws -> String {
        let snapshot = storage.readSnapshot()
        guard let current = snapshot.session else {
            throw APIError.local(code: "unauthenticated", message: "请先登录账号", status: 401)
        }

        // Another request already rotated the token while our request carried an older token.
        if let rejected = rejectedAccessToken,
           !rejected.isEmpty,
           rejected != current.accessToken {
            if current.accessExpiresAt.timeIntervalSince(clock()) > proactiveMarginSeconds {
                return current.accessToken
            }
        }

        if let existing = inFlight, existing.fence == snapshot.fence {
            let rotated = try await existing.task.value
            return rotated.accessToken
        }

        guard let executor else {
            throw APIError.local(code: "refresh_unconfigured", message: "令牌刷新未初始化", status: 500)
        }

        let refreshId = UUID()
        let expectedFence = snapshot.fence
        let expectedRefreshToken = current.refreshToken
        let expectedSessionId = current.sessionId
        let fallbackProfile = current.cachedProfile
        let storageRef = self.storage
        let clockRef = self.clock

        let detachedTask = Task<StoredSession, any Error> {
            do {
                let response = try await executor(expectedRefreshToken, storageRef.installationId())
                let updated = response.toStoredSession(preservingProfile: fallbackProfile, now: clockRef())
                let swapped = try storageRef.compareAndSetCredentials(
                    expectedFence: expectedFence,
                    expectedRefreshToken: expectedRefreshToken,
                    updated: updated
                )
                if swapped {
                    return updated
                }
                // A newer login or concurrent write changed the fence; never clobber it.
                if let latest = storageRef.readSession() {
                    return latest
                }
                throw APIError.local(code: "unauthenticated", message: "登录状态已更新，请重新登录", status: 401)
            } catch {
                if let apiError = error as? APIError, apiError.shouldClearSessionOnRefreshFailure {
                    _ = try? storageRef.clearIfMatches(
                        expectedFence: expectedFence,
                        expectedSessionId: expectedSessionId
                    )
                }
                throw error
            }
        }

        inFlight = InFlightRefresh(id: refreshId, fence: expectedFence, task: detachedTask)

        defer {
            if inFlight?.id == refreshId {
                inFlight = nil
            }
        }

        let result = try await detachedTask.value
        return result.accessToken
    }
}
