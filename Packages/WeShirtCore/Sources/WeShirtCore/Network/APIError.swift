import Foundation
import Security

public struct APIError: Error, Equatable, LocalizedError, Sendable {
    public let status: Int
    public let code: String
    public let message: String
    public let eventId: String
    public let blockedUntil: Date?
    public let retryAfterSeconds: Int?

    public init(
        status: Int,
        code: String,
        message: String,
        eventId: String = APIError.generateClientEventId(),
        blockedUntil: Date? = nil,
        retryAfterSeconds: Int? = nil
    ) {
        self.status = status
        self.code = code
        self.message = message
        self.eventId = eventId.isEmpty ? APIError.generateClientEventId() : eventId
        self.blockedUntil = blockedUntil
        self.retryAfterSeconds = retryAfterSeconds
    }

    public static func generateClientEventId() -> String {
        var bytes = [UInt8](repeating: 0, count: 12)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            let hex = bytes.map { String(format: "%02x", $0) }.joined()
            return "client_\(hex)"
        }
        let fallback = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(24)
        return "client_\(fallback)"
    }

    public static func local(
        code: String,
        message: String,
        status: Int = 0,
        blockedUntil: Date? = nil,
        eventId: String? = nil
    ) -> APIError {
        APIError(
            status: status,
            code: code,
            message: message,
            eventId: eventId ?? generateClientEventId(),
            blockedUntil: blockedUntil
        )
    }

    private struct ErrorEnvelope: Decodable {
        struct Nested: Decodable {
            let code: String?
            let message: String?
            let status: Int?
            let eventId: String?
            let blockedUntil: Date?
        }
        let error: Nested?
        let code: String?
        let message: String?
        let status: Int?
        let eventId: String?
        let blockedUntil: Date?
    }

    /// Parses server error body and `X-Event-ID` header, falling back to a `client_<24hex>` event ID.
    public static func parseServerError(
        status: Int,
        data: Data?,
        headers: [AnyHashable: Any] = [:]
    ) -> APIError {
        let headerEventId = headerValue(named: "X-Event-ID", in: headers)
        let retryAfter = headerValue(named: "Retry-After", in: headers).flatMap(Int.init)

        var code = defaultCode(for: status)
        var message = defaultMessage(for: status)
        var bodyEventId: String?
        var blockedUntil: Date?

        if let data, !data.isEmpty,
           let envelope = try? WeShirtDateCoding.makeDecoder().decode(ErrorEnvelope.self, from: data) {
            if let nested = envelope.error {
                if let c = nested.code, !c.isEmpty { code = c }
                if let m = nested.message, !m.isEmpty { message = m }
                if let e = nested.eventId, !e.isEmpty { bodyEventId = e }
                if let b = nested.blockedUntil { blockedUntil = b }
            } else {
                if let c = envelope.code, !c.isEmpty { code = c }
                if let m = envelope.message, !m.isEmpty { message = m }
                if let e = envelope.eventId, !e.isEmpty { bodyEventId = e }
                if let b = envelope.blockedUntil { blockedUntil = b }
            }
        }

        let resolvedEventId = [headerEventId, bodyEventId]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? generateClientEventId()

        return APIError(
            status: status,
            code: code,
            message: message,
            eventId: resolvedEventId,
            blockedUntil: blockedUntil,
            retryAfterSeconds: retryAfter
        )
    }

    public var isAccessRejection: Bool {
        status == 401
            || code == "unauthenticated"
            || code == "invalid_access_token"
            || code == "invalid_token"
            || code == "token_expired"
    }

    public var shouldClearSessionOnRefreshFailure: Bool {
        status == 401
            || status == 403
            || code == "invalid_refresh_token"
            || code == "refresh_token_reused"
            || code == "account_disabled"
            || code == "session_revoked"
    }

    public var isChallengeTransientUnavailable: Bool {
        status == 503
            || code == "mobile_unavailable"
            || code == "mobile_busy"
            || code == "mobile_store_unavailable"
    }

    public var requiresDingTalkOrganization: Bool {
        status == 403 && code == "account_not_in_org"
    }

    public var isRegistrationRetryable: Bool {
        if status == 0 || status == 408 || status == 500 || status == 502 || status == 503 || status == 504 {
            return true
        }
        return status == 409 && code == "idempotency_in_progress"
    }

    public var isModerationPending: Bool {
        status == 202 || code == "moderation_pending" || code == "content_under_review"
    }

    public var isAssistantSafetyBlock: Bool {
        blockedUntil != nil || code == "assistant_blocked" || code == "safety_blocked"
    }

    public var formattedDisplayText: String {
        if status > 0 {
            return "\(message)\n状态码 \(status) · 事件 \(eventId)"
        }
        return "\(message)\n事件 \(eventId)"
    }

    public var errorDescription: String? {
        formattedDisplayText
    }

    private static func headerValue(named target: String, in headers: [AnyHashable: Any]) -> String? {
        let lower = target.lowercased()
        for (key, value) in headers {
            if String(describing: key).lowercased() == lower {
                return String(describing: value)
            }
        }
        return nil
    }

    private static func defaultCode(for status: Int) -> String {
        switch status {
        case 400: return "bad_request"
        case 401: return "unauthenticated"
        case 403: return "forbidden"
        case 404: return "not_found"
        case 408: return "request_timeout"
        case 409: return "conflict"
        case 429: return "rate_limited"
        case 500...599: return "server_error"
        default: return "request_failed"
        }
    }

    private static func defaultMessage(for status: Int) -> String {
        switch status {
        case 400: return "请求参数不正确，请检查后重试"
        case 401: return "登录状态已失效，请重新登录"
        case 403: return "当前账号无权执行此操作"
        case 404: return "请求的内容不存在或已删除"
        case 408: return "请求超时，请稍后重试"
        case 409: return "操作正在处理中或状态已变化，请稍后重试"
        case 429: return "操作过于频繁，请稍后再试"
        case 500...599: return "服务暂时不可用，请稍后重试"
        default: return "网络请求失败，请检查网络连接"
        }
    }
}
