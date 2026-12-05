import Foundation
#if canImport(UIKit)
import UIKit
#endif
#if canImport(DTAuthorizeSDK)
import DTAuthorizeSDK
#endif

public struct DingTalkAuthRequest: Equatable, Sendable {
    public static let standardUniversalLink = "https://applink.dingtalk.com"

    public let clientId: String
    public let redirectUri: String
    public let state: String
    public let scope: String
    public let targetAppUniversalLink: String
    /// Native-only login policy: web/Safari/WebView fallback is permanently disabled.
    public let forbidWebAuth: Bool = true
    public let issuedAt: Date

    public init(
        clientId: String,
        redirectUri: String,
        state: String,
        scope: String = "openid",
        targetAppUniversalLink: String = DingTalkAuthRequest.standardUniversalLink,
        issuedAt: Date = Date()
    ) {
        self.clientId = clientId
        self.redirectUri = redirectUri
        self.state = state
        self.scope = scope
        self.targetAppUniversalLink = targetAppUniversalLink
        self.issuedAt = issuedAt
    }
}

public struct DingTalkAuthCallback: Equatable, Sendable {
    public let authCode: String
    public let state: String
    public let receivedAt: Date

    public init(authCode: String, state: String, receivedAt: Date = Date()) {
        self.authCode = authCode
        self.state = state
        self.receivedAt = receivedAt
    }
}

public enum DingTalkAuthError: Error, Equatable, LocalizedError, Sendable {
    case notInstalled
    case sdkNotBundled
    case unsupportedVersion
    case cancelled
    case callbackTimeout
    case invalidCallback
    case stateMismatch
    case callbackExpired
    case concurrentRequest
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled:
            "未检测到钉钉客户端，请先安装钉钉后再登录。"
        case .sdkNotBundled:
            "当前构建未集成钉钉官方 iOS 授权组件，请联系维护者重新打包。"
        case .unsupportedVersion:
            "当前钉钉版本过低，请更新钉钉客户端后再登录。"
        case .cancelled:
            "已取消钉钉授权。"
        case .callbackTimeout:
            "未收到钉钉授权结果，请重新点击登录。"
        case .invalidCallback:
            "钉钉回调参数无效，请重新发起登录。"
        case .stateMismatch:
            "登录校验状态不匹配，请重新发起登录。"
        case .callbackExpired:
            "登录授权已超时，请重新发起登录。"
        case .concurrentRequest:
            "正在等待上一次钉钉授权返回，请稍候。"
        case .launchFailed(let detail):
            "无法拉起钉钉客户端（\(detail)），请确认已安装最新钉钉。"
        }
    }
}

@MainActor
public protocol DingTalkAuthorizing: AnyObject {
    var isDingTalkInstalled: Bool { get }
    func startAuthorization(_ request: DingTalkAuthRequest) async throws -> DingTalkAuthCallback
    @discardableResult
    func handleIncomingURL(_ url: URL) -> Bool
    func handleApplicationDidBecomeActive()
}

/// Pure native DingTalk authorization bridge.
/// Enforces `forbidWebAuth = true` and strictly refuses Safari / WebView fallback.
@MainActor
public final class DingTalkAuthBridge: DingTalkAuthorizing {
    public static let callbackPathPrefix = "/auth/ios-callback"
    public static let callbackMaxAgeSeconds: TimeInterval = 300
    public static let returnGraceNanoseconds: UInt64 = 1_500_000_000

    private struct PendingAuthorization {
        let request: DingTalkAuthRequest
        let continuation: CheckedContinuation<DingTalkAuthCallback, Error>
    }

    private let expectedCallbackHost: String
    private let clock: @Sendable () -> Date
    private var pending: PendingAuthorization?
    private var returnGraceTask: Task<Void, Never>?

    public init(
        expectedCallbackHost: String = "weshirt.laoker.cc",
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.expectedCallbackHost = expectedCallbackHost.lowercased()
        self.clock = clock
    }

    public var isDingTalkInstalled: Bool {
        #if canImport(UIKit)
        guard let probe = URL(string: "dingtalk://") else { return false }
        return UIApplication.shared.canOpenURL(probe)
        #else
        return false
        #endif
    }

    public func startAuthorization(_ request: DingTalkAuthRequest) async throws -> DingTalkAuthCallback {
        guard pending == nil else {
            throw DingTalkAuthError.concurrentRequest
        }
        guard isDingTalkInstalled else {
            throw DingTalkAuthError.notInstalled
        }
        guard request.forbidWebAuth else {
            throw DingTalkAuthError.launchFailed("禁止回退浏览器授权")
        }

        return try await withCheckedThrowingContinuation { continuation in
            pending = PendingAuthorization(request: request, continuation: continuation)
            do {
                try launchNativeDingTalkSDK(request)
            } catch {
                finishPending(with: .failure(error))
            }
        }
    }

    @discardableResult
    public func handleIncomingURL(_ url: URL) -> Bool {
        guard let active = pending else { return false }
        let now = clock()

        do {
            guard let callback = try Self.parseCallbackURL(
                url,
                expectedHost: expectedCallbackHost,
                expectedState: active.request.state,
                issuedAt: active.request.issuedAt,
                now: now
            ) else {
                return false
            }
            finishPending(with: .success(callback))
            return true
        } catch {
            finishPending(with: .failure(error))
            return true
        }
    }

    /// Starts the 1.5-second grace window when returning from DingTalk without an immediate callback.
    public func handleApplicationDidBecomeActive() {
        guard pending != nil else { return }
        returnGraceTask?.cancel()
        returnGraceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.returnGraceNanoseconds)
            guard let self, !Task.isCancelled, self.pending != nil else { return }
            self.finishPending(with: .failure(DingTalkAuthError.callbackTimeout))
        }
    }

    private func finishPending(with result: Result<DingTalkAuthCallback, Error>) {
        returnGraceTask?.cancel()
        returnGraceTask = nil
        guard let active = pending else { return }
        pending = nil
        active.continuation.resume(with: result)
    }

    private func launchNativeDingTalkSDK(_ request: DingTalkAuthRequest) throws {
        #if canImport(DTAuthorizeSDK) && canImport(UIKit)
        let sdkRequest = ADTOpenAuthReq()
        sdkRequest.appId = request.clientId
        sdkRequest.redirectUri = request.redirectUri
        sdkRequest.responseType = "code"
        sdkRequest.scope = request.scope
        sdkRequest.state = request.state
        sdkRequest.targetAppUniversalLink = request.targetAppUniversalLink
        sdkRequest.forbidWebAuth = true

        guard let presenter = Self.topViewController() else {
            throw DingTalkAuthError.launchFailed("当前窗口未就绪")
        }
        let sent = ADTOpenAuthAPI.send(sdkRequest, on: presenter)
        if !sent {
            throw DingTalkAuthError.unsupportedVersion
        }
        #else
        throw DingTalkAuthError.sdkNotBundled
        #endif
    }

    #if canImport(UIKit)
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let keyWindow = scenes.flatMap(\.windows).first(where: \.isKeyWindow)
        var cursor = keyWindow?.rootViewController
        while let presented = cursor?.presentedViewController {
            cursor = presented
        }
        return cursor
    }
    #endif

    /// Parses and validates either a Universal Link callback (`https://<host>/auth/ios-callback*`)
    /// or a DingTalk SDK scheme callback. Returns `nil` for unrelated URLs.
    public static func parseCallbackURL(
        _ url: URL,
        expectedHost: String = "weshirt.laoker.cc",
        expectedState: String,
        issuedAt: Date,
        now: Date = Date()
    ) throws -> DingTalkAuthCallback? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let scheme = (components.scheme ?? "").lowercased()
        let host = (components.host ?? "").lowercased()
        let isUniversalCallback = scheme == "https"
            && host == expectedHost.lowercased()
            && components.path.hasPrefix(callbackPathPrefix)
        let isSDKSchemeCallback = scheme != "https" && scheme != "http"
            && (components.queryItems?.contains(where: { $0.name == "authCode" || $0.name == "code" || $0.name == "error" }) == true)

        guard isUniversalCallback || isSDKSchemeCallback else {
            return nil
        }

        if now.timeIntervalSince(issuedAt) > callbackMaxAgeSeconds || now.timeIntervalSince(issuedAt) < -30 {
            throw DingTalkAuthError.callbackExpired
        }

        let items = components.queryItems ?? []
        if let err = items.first(where: { $0.name == "error" })?.value?.lowercased(), !err.isEmpty {
            if err == "access_denied" || err == "cancelled" || err == "cancel" {
                throw DingTalkAuthError.cancelled
            }
            throw DingTalkAuthError.invalidCallback
        }

        guard let returnedState = items.first(where: { $0.name == "state" })?.value,
              !returnedState.isEmpty else {
            throw DingTalkAuthError.invalidCallback
        }
        guard constantTimeEquals(returnedState, expectedState) else {
            throw DingTalkAuthError.stateMismatch
        }

        let code = items.first(where: { $0.name == "authCode" })?.value
            ?? items.first(where: { $0.name == "code" })?.value
        guard let authCode = code, !authCode.isEmpty, authCode.count <= 2048 else {
            throw DingTalkAuthError.invalidCallback
        }

        return DingTalkAuthCallback(authCode: authCode, state: returnedState, receivedAt: now)
    }

    public static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }
}
