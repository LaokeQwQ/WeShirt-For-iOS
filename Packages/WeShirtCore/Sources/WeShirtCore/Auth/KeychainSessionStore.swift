import Foundation
import Security

public enum KeychainStoreError: Error, Equatable, LocalizedError, Sendable {
    case securityError(OSStatus)
    case encodingFailed
    case decodingFailed

    public var errorDescription: String? {
        switch self {
        case let .securityError(status):
            return "钥匙串操作失败（OSStatus: \(status)）"
        case .encodingFailed:
            return "会话数据序列化失败"
        case .decodingFailed:
            return "会话数据反序列化失败"
        }
    }

    public var isMissingEntitlement: Bool {
        if case let .securityError(status) = self {
            return status == errSecMissingEntitlement
        }
        return false
    }
}

/// Private single-process Keychain store for `WeShirtApp` ONLY.
/// Never configures `kSecAttrAccessGroup` so extensions/widgets cannot read or rotate tokens.
public final class KeychainSessionStore: SessionStorage, @unchecked Sendable {
    public static let defaultService = "com.laoke.weshirt.session"
    public static let defaultSessionAccount = "primary_session"
    public static let defaultInstallationAccount = "installation_id"

    public let service: String
    public let sessionAccount: String
    public let installationAccount: String

    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var cachedInstallationId: String?

    public init(
        service: String = KeychainSessionStore.defaultService,
        sessionAccount: String = KeychainSessionStore.defaultSessionAccount,
        installationAccount: String = KeychainSessionStore.defaultInstallationAccount
    ) {
        self.service = service
        self.sessionAccount = sessionAccount
        self.installationAccount = installationAccount
    }

    /// Builds the base Keychain query without `kSecAttrAccessGroup` (strictly app-private).
    public static func makeBaseQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// Builds the Keychain write attributes enforcing `AfterFirstUnlockThisDeviceOnly` without Keychain Sharing.
    public static func makeWriteAttributes(service: String, account: String, data: Data) -> [String: Any] {
        var query = makeBaseQuery(service: service, account: account)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        query[kSecValueData as String] = data
        return query
    }

    public func installationId() -> String {
        lock.withLock {
            if let cachedInstallationId, !cachedInstallationId.isEmpty {
                return cachedInstallationId
            }
            if let data = try? readDataLocked(account: installationAccount),
               let existing = String(data: data, encoding: .utf8),
               !existing.isEmpty {
                cachedInstallationId = existing
                return existing
            }
            let generated = UUID().uuidString.lowercased()
            if let data = generated.data(using: .utf8) {
                try? writeDataLocked(account: installationAccount, data: data)
            }
            cachedInstallationId = generated
            return generated
        }
    }

    public func readSnapshot() -> SessionSnapshot {
        lock.withLock {
            let current = readSessionLocked()
            let fence = SessionFence(
                generation: generation,
                sessionId: current?.sessionId ?? "",
                refreshTokenFingerprint: current?.refreshTokenFingerprint() ?? ""
            )
            return SessionSnapshot(session: current, fence: fence)
        }
    }

    public func readSession() -> StoredSession? {
        lock.withLock { readSessionLocked() }
    }

    @discardableResult
    public func saveNewLogin(_ session: StoredSession) throws -> SessionFence {
        try lock.withLock {
            try writeSessionLocked(session)
            generation &+= 1
            return SessionFence(
                generation: generation,
                sessionId: session.sessionId,
                refreshTokenFingerprint: session.refreshTokenFingerprint()
            )
        }
    }

    @discardableResult
    public func compareAndSetCredentials(
        expectedFence: SessionFence,
        expectedRefreshToken: String,
        updated: StoredSession
    ) throws -> Bool {
        try lock.withLock {
            guard let current = readSessionLocked() else { return false }
            let fenceMatches = generation == expectedFence.generation
                && current.sessionId == expectedFence.sessionId
                && current.refreshToken == expectedRefreshToken
            guard fenceMatches else { return false }
            try writeSessionLocked(updated)
            generation &+= 1
            return true
        }
    }

    @discardableResult
    public func updateCachedProfile(_ profile: UserProfile, ifSessionMatches sessionId: String) throws -> Bool {
        try lock.withLock {
            guard let current = readSessionLocked() else { return false }
            if !sessionId.isEmpty && current.sessionId != sessionId {
                return false
            }
            try writeSessionLocked(current.withCachedProfile(profile))
            return true
        }
    }

    @discardableResult
    public func clearIfMatches(expectedFence: SessionFence, expectedSessionId: String) throws -> Bool {
        try lock.withLock {
            guard let current = readSessionLocked() else { return false }
            let matchesGeneration = generation == expectedFence.generation
            let matchesSession = expectedSessionId.isEmpty || current.sessionId == expectedSessionId
            let matchesFingerprint = expectedFence.refreshTokenFingerprint.isEmpty
                || current.refreshTokenFingerprint() == expectedFence.refreshTokenFingerprint
            guard matchesGeneration && matchesSession && matchesFingerprint else {
                return false
            }
            try deleteDataLocked(account: sessionAccount)
            generation &+= 1
            return true
        }
    }

    public func clearAll() throws {
        try lock.withLock {
            try deleteDataLocked(account: sessionAccount)
            generation &+= 1
        }
    }

    private func readSessionLocked() -> StoredSession? {
        guard let data = try? readDataLocked(account: sessionAccount) else {
            return nil
        }
        return try? WeShirtDateCoding.makeDecoder().decode(StoredSession.self, from: data)
    }

    private func writeSessionLocked(_ session: StoredSession) throws {
        guard let data = try? WeShirtDateCoding.makeEncoder().encode(session) else {
            throw KeychainStoreError.encodingFailed
        }
        try writeDataLocked(account: sessionAccount, data: data)
    }

    private func readDataLocked(account: String) throws -> Data? {
        var query = Self.makeBaseQuery(service: service, account: account)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainStoreError.securityError(status)
        }
        return result as? Data
    }

    private func writeDataLocked(account: String, data: Data) throws {
        let baseQuery = Self.makeBaseQuery(service: service, account: account)
        let updateAttributes: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            let addQuery = Self.makeWriteAttributes(service: service, account: account, data: data)
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainStoreError.securityError(addStatus)
            }
            return
        }
        throw KeychainStoreError.securityError(updateStatus)
    }

    private func deleteDataLocked(account: String) throws {
        let query = Self.makeBaseQuery(service: service, account: account)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.securityError(status)
        }
    }
}
