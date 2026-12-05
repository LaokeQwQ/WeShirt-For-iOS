import CryptoKit
import Foundation

public struct StoredSession: Codable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let accessExpiresAt: Date
    public let refreshExpiresAt: Date
    public let sessionId: String
    public let userId: String
    public let cachedProfile: UserProfile?
    public let updatedAt: Date

    public init(
        accessToken: String,
        refreshToken: String,
        accessExpiresAt: Date,
        refreshExpiresAt: Date,
        sessionId: String = "",
        userId: String = "",
        cachedProfile: UserProfile? = nil,
        updatedAt: Date = Date()
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.accessExpiresAt = accessExpiresAt
        self.refreshExpiresAt = refreshExpiresAt
        let resolvedSessionId = sessionId.isEmpty
            ? (Self.extractSessionId(fromAccessToken: accessToken)
                ?? Self.extractSessionId(fromRefreshToken: refreshToken)
                ?? "")
            : sessionId
        self.sessionId = resolvedSessionId
        self.userId = userId.isEmpty ? (cachedProfile?.id ?? "") : userId
        self.cachedProfile = cachedProfile
        self.updatedAt = updatedAt
    }

    /// Extracts `<sessionId>` from `ma1.<sessionId>.<sig>` opaque access tokens.
    public static func extractSessionId(fromAccessToken token: String) -> String? {
        extractOpaqueSessionId(token: token, expectedPrefix: "ma1")
    }

    /// Extracts `<sessionId>` from `mr1.<sessionId>.<sig>` opaque refresh tokens.
    public static func extractSessionId(fromRefreshToken token: String) -> String? {
        extractOpaqueSessionId(token: token, expectedPrefix: "mr1")
    }

    private static func extractOpaqueSessionId(token: String, expectedPrefix: String) -> String? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts[0] == expectedPrefix, !parts[1].isEmpty else {
            return nil
        }
        return String(parts[1])
    }

    public static func sameLogicalSession(_ lhs: StoredSession?, _ rhs: StoredSession?) -> Bool {
        guard let lhs, let rhs else { return false }
        if !lhs.sessionId.isEmpty && !rhs.sessionId.isEmpty {
            return lhs.sessionId == rhs.sessionId
        }
        return lhs.refreshToken == rhs.refreshToken
    }

    public static func sameCredentials(_ lhs: StoredSession?, _ rhs: StoredSession?) -> Bool {
        guard let lhs, let rhs else { return false }
        return lhs.accessToken == rhs.accessToken
            && lhs.refreshToken == rhs.refreshToken
            && lhs.sessionId == rhs.sessionId
    }

    public func withCachedProfile(_ profile: UserProfile) -> StoredSession {
        StoredSession(
            accessToken: accessToken,
            refreshToken: refreshToken,
            accessExpiresAt: accessExpiresAt,
            refreshExpiresAt: refreshExpiresAt,
            sessionId: sessionId,
            userId: profile.id.isEmpty ? userId : profile.id,
            cachedProfile: profile,
            updatedAt: Date()
        )
    }

    public func refreshTokenFingerprint() -> String {
        Self.tokenFingerprint(refreshToken)
    }

    public static func tokenFingerprint(_ token: String) -> String {
        guard !token.isEmpty else { return "" }
        let digest = SHA256.hash(data: Data(token.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

public struct SessionFence: Equatable, Hashable, Sendable {
    public let generation: UInt64
    public let sessionId: String
    public let refreshTokenFingerprint: String

    public init(generation: UInt64, sessionId: String, refreshTokenFingerprint: String) {
        self.generation = generation
        self.sessionId = sessionId
        self.refreshTokenFingerprint = refreshTokenFingerprint
    }
}

public struct SessionSnapshot: Equatable, Sendable {
    public let session: StoredSession?
    public let fence: SessionFence

    public init(session: StoredSession?, fence: SessionFence) {
        self.session = session
        self.fence = fence
    }
}

public protocol SessionStorage: Sendable {
    func installationId() -> String
    func readSnapshot() -> SessionSnapshot
    func readSession() -> StoredSession?

    @discardableResult
    func saveNewLogin(_ session: StoredSession) throws -> SessionFence

    @discardableResult
    func compareAndSetCredentials(
        expectedFence: SessionFence,
        expectedRefreshToken: String,
        updated: StoredSession
    ) throws -> Bool

    @discardableResult
    func updateCachedProfile(_ profile: UserProfile, ifSessionMatches sessionId: String) throws -> Bool

    @discardableResult
    func clearIfMatches(expectedFence: SessionFence, expectedSessionId: String) throws -> Bool

    func clearAll() throws
}

/// Thread-safe in-memory session storage implementing identical CAS & fence semantics for tests and previews.
public final class InMemorySessionStore: SessionStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var session: StoredSession?
    private var generation: UInt64 = 0
    private var storedInstallationId: String

    public init(
        initialSession: StoredSession? = nil,
        installationId: String = UUID().uuidString.lowercased()
    ) {
        self.session = initialSession
        self.storedInstallationId = installationId
        if initialSession != nil {
            self.generation = 1
        }
    }

    public func installationId() -> String {
        lock.withLock { storedInstallationId }
    }

    public func readSnapshot() -> SessionSnapshot {
        lock.withLock {
            let fence = SessionFence(
                generation: generation,
                sessionId: session?.sessionId ?? "",
                refreshTokenFingerprint: session?.refreshTokenFingerprint() ?? ""
            )
            return SessionSnapshot(session: session, fence: fence)
        }
    }

    public func readSession() -> StoredSession? {
        lock.withLock { session }
    }

    @discardableResult
    public func saveNewLogin(_ newSession: StoredSession) throws -> SessionFence {
        lock.withLock {
            generation &+= 1
            session = newSession
            return SessionFence(
                generation: generation,
                sessionId: newSession.sessionId,
                refreshTokenFingerprint: newSession.refreshTokenFingerprint()
            )
        }
    }

    @discardableResult
    public func compareAndSetCredentials(
        expectedFence: SessionFence,
        expectedRefreshToken: String,
        updated: StoredSession
    ) throws -> Bool {
        lock.withLock {
            guard let current = session else { return false }
            let fenceMatches = generation == expectedFence.generation
                && current.sessionId == expectedFence.sessionId
                && current.refreshToken == expectedRefreshToken
            guard fenceMatches else { return false }
            generation &+= 1
            session = updated
            return true
        }
    }

    @discardableResult
    public func updateCachedProfile(_ profile: UserProfile, ifSessionMatches sessionId: String) throws -> Bool {
        lock.withLock {
            guard let current = session else { return false }
            if !sessionId.isEmpty && current.sessionId != sessionId {
                return false
            }
            session = current.withCachedProfile(profile)
            return true
        }
    }

    @discardableResult
    public func clearIfMatches(expectedFence: SessionFence, expectedSessionId: String) throws -> Bool {
        lock.withLock {
            guard let current = session else { return false }
            let matchesGeneration = generation == expectedFence.generation
            let matchesSession = expectedSessionId.isEmpty || current.sessionId == expectedSessionId
            let matchesFingerprint = expectedFence.refreshTokenFingerprint.isEmpty
                || current.refreshTokenFingerprint() == expectedFence.refreshTokenFingerprint
            guard matchesGeneration && matchesSession && matchesFingerprint else {
                return false
            }
            generation &+= 1
            session = nil
            return true
        }
    }

    public func clearAll() throws {
        lock.withLock {
            generation &+= 1
            session = nil
        }
    }
}
