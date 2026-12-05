import Foundation

public struct NativeLoginChallengeRequest: Codable, Equatable, Sendable {
    public let installationId: String
    public let state: String
    public let codeChallenge: String
    public let platform: String
    public let bundleId: String

    public init(
        installationId: String,
        state: String,
        codeChallenge: String,
        platform: String = "ios",
        bundleId: String = "com.laoke.weshirt"
    ) {
        self.installationId = installationId
        self.state = state
        self.codeChallenge = codeChallenge
        self.platform = platform
        self.bundleId = bundleId
    }
}

public struct NativeLoginChallengeResponse: Codable, Equatable, Sendable {
    public struct Provider: Codable, Equatable, Sendable {
        public let clientId: String
        public let scope: String
        public let redirectUri: String

        public init(clientId: String, scope: String = "openid", redirectUri: String) {
            self.clientId = clientId
            self.scope = scope
            self.redirectUri = redirectUri
        }
    }

    public let challengeId: String
    public let authorizeUrl: String?
    public let state: String?
    public let expiresAt: Date?
    public let expiresIn: Int?
    public let provider: Provider

    public init(
        challengeId: String,
        authorizeUrl: String? = nil,
        state: String? = nil,
        expiresAt: Date? = nil,
        expiresIn: Int? = nil,
        provider: Provider
    ) {
        self.challengeId = challengeId
        self.authorizeUrl = authorizeUrl
        self.state = state
        self.expiresAt = expiresAt
        self.expiresIn = expiresIn
        self.provider = provider
    }
}

public struct PreparedNativeLogin: Equatable, Sendable {
    public let challengeId: String
    public let state: String
    public let codeVerifier: String
    public let codeChallenge: String
    public let createdAt: Date
    public let expiresAt: Date
    public let authorizeUrl: URL?
    public let appId: String?
    public let redirectUri: String?

    public init(
        challengeId: String,
        state: String,
        codeVerifier: String,
        codeChallenge: String,
        createdAt: Date,
        expiresAt: Date,
        authorizeUrl: URL?,
        appId: String?,
        redirectUri: String?
    ) {
        self.challengeId = challengeId
        self.state = state
        self.codeVerifier = codeVerifier
        self.codeChallenge = codeChallenge
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.authorizeUrl = authorizeUrl
        self.appId = appId
        self.redirectUri = redirectUri
    }
}

public struct NativeLoginCallbackValidation: Equatable, Sendable {
    public let challengeId: String
    public let authCode: String
    public let state: String
    public let codeVerifier: String
    public init(challengeId: String, authCode: String, state: String, codeVerifier: String) {
        self.challengeId = challengeId
        self.authCode = authCode
        self.state = state
        self.codeVerifier = codeVerifier
    }
}

public typealias NativeChallengeRequester = @Sendable (
    _ request: NativeLoginChallengeRequest
) async throws -> NativeLoginChallengeResponse

/// Pre-warms and validates one-time PKCE challenges for native DingTalk login.
/// Retries challenge creation at most once on transient 503 with fresh PKCE state; never replays exchange.
public actor NativeLoginPreparation {
    public static let maxChallengeTTLSeconds: TimeInterval = 5 * 60
    public static let expirySafetyMarginSeconds: TimeInterval = 15
    public static let defaultRetryDelayNanoseconds: UInt64 = 800_000_000
    public static let maxAuthCodeLength = 2048

    private let installationIdProvider: @Sendable () -> String
    private let bundleId: String
    private let retryDelayNanoseconds: UInt64
    private let clock: @Sendable () -> Date
    private let requester: NativeChallengeRequester

    private var prepared: PreparedNativeLogin?
    private var inFlight: Task<PreparedNativeLogin, any Error>?

    public init(
        installationIdProvider: @escaping @Sendable () -> String,
        bundleId: String = "com.laoke.weshirt",
        retryDelayNanoseconds: UInt64 = NativeLoginPreparation.defaultRetryDelayNanoseconds,
        clock: @escaping @Sendable () -> Date = { Date() },
        requester: @escaping NativeChallengeRequester
    ) {
        self.installationIdProvider = installationIdProvider
        self.bundleId = bundleId
        self.retryDelayNanoseconds = retryDelayNanoseconds
        self.clock = clock
        self.requester = requester
    }

    public func currentPrepared() -> PreparedNativeLogin? {
        guard let prepared, isUsable(prepared, at: clock()) else {
            return nil
        }
        return prepared
    }

    public func clear() {
        prepared = nil
    }

    public func prepare(forceRefresh: Bool = false) async throws -> PreparedNativeLogin {
        let now = clock()
        if !forceRefresh, let existing = prepared, isUsable(existing, at: now) {
            return existing
        }
        if let inFlight {
            return try await inFlight.value
        }

        let task = Task<PreparedNativeLogin, any Error> {
            do {
                return try await self.requestOnce()
            } catch let apiError as APIError where apiError.isChallengeTransientUnavailable {
                if self.retryDelayNanoseconds > 0 {
                    try await Task.sleep(nanoseconds: self.retryDelayNanoseconds)
                }
                return try await self.requestOnce()
            }
        }
        inFlight = task
        defer { inFlight = nil }

        let result = try await task.value
        prepared = result
        return result
    }

    public func consumeAndValidateCallback(
        authCode: String?,
        state: String?,
        error: String? = nil,
        errorDescription: String? = nil
    ) throws -> NativeLoginCallbackValidation {
        if let error, !error.isEmpty {
            prepared = nil
            throw APIError.local(
                code: error,
                message: (errorDescription?.isEmpty == false ? errorDescription! : "钉钉授权未完成或已取消"),
                status: 400
            )
        }

        let now = clock()
        guard let active = prepared else {
            throw APIError.local(code: "login_challenge_missing", message: "登录状态已失效，请重新发起登录", status: 400)
        }
        guard now <= active.expiresAt,
              now.timeIntervalSince(active.createdAt) <= Self.maxChallengeTTLSeconds else {
            prepared = nil
            throw APIError.local(code: "login_challenge_expired", message: "登录授权已超时，请重试", status: 400)
        }

        guard let incomingState = state, !incomingState.isEmpty,
              PKCEGenerator.constantTimeEqual(active.state, incomingState) else {
            throw APIError.local(code: "login_state_mismatch", message: "登录校验失败，请重新登录", status: 400)
        }

        guard let code = authCode, Self.isValidAuthCode(code) else {
            throw APIError.local(code: "invalid_auth_code", message: "授权码格式异常，请重新登录", status: 400)
        }

        // Consume single-use challenge so it can never be replayed.
        prepared = nil
        return NativeLoginCallbackValidation(
            challengeId: active.challengeId,
            authCode: code,
            state: active.state,
            codeVerifier: active.codeVerifier
        )
    }

    public static func isValidAuthCode(_ authCode: String) -> Bool {
        guard !authCode.isEmpty, authCode.count <= maxAuthCodeLength else {
            return false
        }
        return authCode.unicodeScalars.allSatisfy { scalar in
            scalar.value >= 0x21 && scalar.value <= 0x7E
        }
    }

    private func requestOnce() async throws -> PreparedNativeLogin {
        let now = clock()
        let state = PKCEGenerator.generateState()
        let verifier = PKCEGenerator.generateCodeVerifier()
        let challenge = PKCEGenerator.codeChallenge(for: verifier)
        let installationId = installationIdProvider()

        let request = NativeLoginChallengeRequest(
            installationId: installationId,
            state: state,
            codeChallenge: challenge,
            platform: "ios",
            bundleId: bundleId
        )
        let response = try await requester(request)

        let hardCapExpiry = now.addingTimeInterval(Self.maxChallengeTTLSeconds)
        let serverExpiry: Date
        if let exp = response.expiresAt {
            serverExpiry = exp
        } else if let ttl = response.expiresIn, ttl > 0 {
            serverExpiry = now.addingTimeInterval(TimeInterval(ttl))
        } else {
            serverExpiry = hardCapExpiry
        }
        let effectiveExpiry = min(serverExpiry, hardCapExpiry)

        guard response.challengeId.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil,
              let echoedState = response.state, PKCEGenerator.constantTimeEqual(state, echoedState),
              !response.provider.clientId.isEmpty else {
            throw APIError.local(code: "invalid_login_challenge", message: "登录校验信息无效，请重试", status: 502)
        }
        let authURL = response.authorizeUrl.flatMap(URL.init(string:))

        return PreparedNativeLogin(
            challengeId: response.challengeId,
            state: state,
            codeVerifier: verifier,
            codeChallenge: challenge,
            createdAt: now,
            expiresAt: effectiveExpiry,
            authorizeUrl: authURL,
            appId: response.provider.clientId,
            redirectUri: response.provider.redirectUri
        )
    }

    private func isUsable(_ candidate: PreparedNativeLogin, at now: Date) -> Bool {
        let safeExpiry = candidate.expiresAt.addingTimeInterval(-Self.expirySafetyMarginSeconds)
        let hardCap = candidate.createdAt.addingTimeInterval(Self.maxChallengeTTLSeconds - Self.expirySafetyMarginSeconds)
        return now < safeExpiry && now < hardCap
    }
}
