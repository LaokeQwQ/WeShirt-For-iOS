import Foundation
#if canImport(AuthenticationServices)
import AuthenticationServices
#endif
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
    /// Uses native DingTalk SDK when bundled and installed, otherwise falls back
    /// to system `ASWebAuthenticationSession` OAuth with `weshirt://auth/callback`.
    public let preferNativeSDK: Bool
    public let issuedAt: Date

    public init(
        clientId: String,
        redirectUri: String,
        state: String,
        scope: String = "openid",
        targetAppUniversalLink: String = DingTalkAuthRequest.standardUniversalLink,
        preferNativeSDK: Bool = true,
        issuedAt: Date = Date()
    ) {
        self.clientId = clientId
        self.redirectUri = redirectUri
        self.state = state
        self.scope = scope
        self.targetAppUniversalLink = targetAppUniversalLink
        self.preferNativeSDK = preferNativeSDK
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
            "当前构建未集成钉钉官方 iOS 授权组件。"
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
            "无法发起钉钉授权（\(detail)），请稍后重试。"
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

#if canImport(AuthenticationServices) && canImport(UIKit)
@MainActor
private final class WebAuthPresentationContextProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScenes = scenes.filter { $0.activationState == .foregroundActive }
        let candidateScenes = activeScenes.isEmpty ? scenes : activeScenes
        let windows = candidateScenes.flatMap(\.windows)
        if let window = windows.first(where: \.isKeyWindow) {
            return window
        }
        if let visibleWindow = windows.first(where: { !$0.isHidden }) ?? windows.first {
            return visibleWindow
        }
        if let firstScene = candidateScenes.first {
            return UIWindow(windowScene: firstScene)
        }
        return ASPresentationAnchor()
    }
}
#endif

/// DingTalk authorization bridge.
/// Uses the native DingTalk SDK when bundled and installed, and otherwise runs
/// DingTalk OAuth 2.0 via system `ASWebAuthenticationSession` returning to
/// `weshirt://auth/callback`, so self-signed builds without Universal Links or
/// proprietary SDK binaries can sign in cleanly.
@MainActor
public final class DingTalkAuthBridge: DingTalkAuthorizing {
    public static let callbackScheme = "weshirt"
    public static let callbackPathPrefix = "/auth/ios-callback"
    public static let webAuthBaseURL = "https://login.dingtalk.com/oauth2/auth"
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
    #if canImport(AuthenticationServices) && canImport(UIKit)
    private var activeWebSession: ASWebAuthenticationSession?
    private var activeWebSessionID: UUID?
    private var presentationContextProvider: WebAuthPresentationContextProvider?
    #endif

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

        return try await withCheckedThrowingContinuation { continuation in
            pending = PendingAuthorization(request: request, continuation: continuation)
            do {
                if request.preferNativeSDK && Self.hasBundledNativeSDK && isDingTalkInstalled {
                    try launchNativeDingTalkSDK(request)
                } else {
                    try launchWebAuthenticationSession(request)
                }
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
        } catch DingTalkAuthError.stateMismatch {
            // A late URL from an earlier login must not end the current session.
            return false
        } catch {
            finishPending(with: .failure(error))
            return true
        }
    }

    /// Invoked when the app returns to foreground while an external native SDK
    /// authorization is pending. Ignored while an in-app web auth sheet is active.
    public func handleApplicationDidBecomeActive() {
        #if canImport(AuthenticationServices) && canImport(UIKit)
        if activeWebSession != nil { return }
        #endif
        guard pending != nil else { return }
        returnGraceTask?.cancel()
        returnGraceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.returnGraceNanoseconds)
            guard !Task.isCancelled, let self, self.pending != nil else { return }
            self.finishPending(with: .failure(DingTalkAuthError.callbackTimeout))
        }
    }

    private static var hasBundledNativeSDK: Bool {
        #if canImport(DTAuthorizeSDK) && canImport(UIKit)
        true
        #else
        false
        #endif
    }

    private func finishPending(with result: Result<DingTalkAuthCallback, Error>) {
        returnGraceTask?.cancel()
        returnGraceTask = nil
        #if canImport(AuthenticationServices) && canImport(UIKit)
        activeWebSession?.cancel()
        activeWebSession = nil
        activeWebSessionID = nil
        presentationContextProvider = nil
        #endif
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

    private func launchWebAuthenticationSession(_ request: DingTalkAuthRequest) throws {
        let authURL = try Self.buildWebAuthURL(for: request)
        #if canImport(AuthenticationServices) && canImport(UIKit)
        let provider = WebAuthPresentationContextProvider()
        let sessionID = UUID()
        let session = ASWebAuthenticationSession(
            url: authURL,
            callbackURLScheme: Self.callbackScheme
        ) { [weak self] callbackURL, error in
            let capturedURL = callbackURL
            let capturedCode = (error as? ASWebAuthenticationSessionError)?.code
            let capturedDesc = error?.localizedDescription
            Task { @MainActor [weak self] in
                self?.handleWebAuthCompletion(
                    sessionID: sessionID,
                    callbackURL: capturedURL,
                    errorCode: capturedCode,
                    errorDescription: capturedDesc
                )
            }
        }
        session.presentationContextProvider = provider
        session.prefersEphemeralWebBrowserSession = false
        self.presentationContextProvider = provider
        self.activeWebSession = session
        self.activeWebSessionID = sessionID
        guard session.start() else {
            throw DingTalkAuthError.launchFailed("无法打开系统登录页")
        }
        #else
        throw DingTalkAuthError.launchFailed("当前平台不支持系统登录页")
        #endif
    }

    #if canImport(AuthenticationServices) && canImport(UIKit)
    private func handleWebAuthCompletion(
        sessionID: UUID,
        callbackURL: URL?,
        errorCode: ASWebAuthenticationSessionError.Code?,
        errorDescription: String?
    ) {
        guard sessionID == activeWebSessionID, let active = pending else { return }

        if let callbackURL {
            do {
                guard let parsed = try Self.parseCallbackURL(
                    callbackURL,
                    expectedHost: expectedCallbackHost,
                    expectedState: active.request.state,
                    issuedAt: active.request.issuedAt,
                    now: clock()
                ) else {
                    finishPending(with: .failure(DingTalkAuthError.invalidCallback))
                    return
                }
                finishPending(with: .success(parsed))
            } catch {
                finishPending(with: .failure(error))
            }
            return
        }

        if errorCode == .canceledLogin {
            finishPending(with: .failure(DingTalkAuthError.cancelled))
        } else {
            finishPending(with: .failure(DingTalkAuthError.launchFailed(errorDescription ?? "授权会话异常结束")))
        }
    }
    #endif

    /// Builds the official DingTalk OAuth 2.0 authorization URL matching the backend contract.
    public static func buildWebAuthURL(for request: DingTalkAuthRequest) throws -> URL {
        let clientId = request.clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let redirectUri = request.redirectUri.trimmingCharacters(in: .whitespacesAndNewlines)
        let state = request.state.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope = request.scope.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !clientId.isEmpty else {
            throw DingTalkAuthError.launchFailed("钉钉应用标识为空")
        }
        guard let parsedRedirect = URL(string: redirectUri),
              parsedRedirect.scheme?.lowercased() == "https",
              parsedRedirect.host?.isEmpty == false else {
            throw DingTalkAuthError.launchFailed("回调地址无效")
        }
        guard !state.isEmpty else {
            throw DingTalkAuthError.launchFailed("登录校验状态缺失")
        }

        guard var components = URLComponents(string: webAuthBaseURL) else {
            throw DingTalkAuthError.launchFailed("授权地址构造失败")
        }
        components.queryItems = [
            URLQueryItem(name: "redirect_uri", value: redirectUri),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "scope", value: scope.isEmpty ? "openid" : scope),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state),
        ]
        guard let url = components.url else {
            throw DingTalkAuthError.launchFailed("授权地址无效")
        }
        return url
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

    /// Accepts the Universal Link and web callback paths, their subpaths, or an SDK callback.
    /// Returns `nil` for unrelated URLs.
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
        let path = components.path
        let isUniversalCallback = scheme == "https"
            && host == expectedHost.lowercased()
            && (path == callbackPathPrefix || path.hasPrefix(callbackPathPrefix + "/"))
        let isCustomAuthCallback = scheme == callbackScheme
            && host == "auth"
            && (path == "/callback" || path.hasPrefix("/callback/"))
        let isSDKSchemeCallback = scheme != "https" && scheme != "http" && scheme != callbackScheme
            && (components.queryItems?.contains(where: { $0.name == "authCode" || $0.name == "code" || $0.name == "error" }) == true)

        guard isUniversalCallback || isCustomAuthCallback || isSDKSchemeCallback else {
            return nil
        }

        if now.timeIntervalSince(issuedAt) > callbackMaxAgeSeconds || now.timeIntervalSince(issuedAt) < -30 {
            throw DingTalkAuthError.callbackExpired
        }

        let items = components.queryItems ?? []
        guard let returnedState = items.first(where: { $0.name == "state" })?.value,
              !returnedState.isEmpty else {
            throw DingTalkAuthError.invalidCallback
        }
        guard constantTimeEquals(returnedState, expectedState) else {
            throw DingTalkAuthError.stateMismatch
        }

        if let err = items.first(where: { $0.name == "error" })?.value?.lowercased(), !err.isEmpty {
            if err == "access_denied" || err == "cancelled" || err == "cancel" {
                throw DingTalkAuthError.cancelled
            }
            throw DingTalkAuthError.invalidCallback
        }

        let code = items.first(where: { $0.name == "authCode" && !($0.value ?? "").isEmpty })?.value
            ?? items.first(where: { $0.name == "code" && !($0.value ?? "").isEmpty })?.value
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
