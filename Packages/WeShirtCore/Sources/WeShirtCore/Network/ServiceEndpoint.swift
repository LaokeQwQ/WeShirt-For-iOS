import Foundation

public enum ServiceEndpointError: Error, Equatable, LocalizedError, Sendable {
    case invalidURL
    case insecureScheme
    case userInfoNotAllowed
    case nonRootPathNotAllowed
    case queryOrFragmentNotAllowed
    case overrideNotAllowedInRelease

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "服务地址格式不正确"
        case .insecureScheme:
            return "仅允许使用 HTTPS 服务地址"
        case .userInfoNotAllowed:
            return "服务地址不能包含用户名或密码"
        case .nonRootPathNotAllowed:
            return "服务地址必须为根路径，不能附加子路径"
        case .queryOrFragmentNotAllowed:
            return "服务地址不能包含查询参数或锚点"
        case .overrideNotAllowedInRelease:
            return "正式版已锁定官方服务地址，不允许修改"
        }
    }
}

public struct ServiceEndpoint: Equatable, Hashable, Sendable {
    public static let productionOrigin = URL(string: "https://weshirt.laoker.cc")!

    #if DEBUG
    public static let defaultAllowDebugOverride = true
    #else
    public static let defaultAllowDebugOverride = false
    #endif

    public let baseURL: URL

    public init(baseURL: URL = ServiceEndpoint.productionOrigin) {
        self.baseURL = baseURL
    }

    public var originString: String {
        baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Validates a debug origin override: strict HTTPS, non-empty host, root path only, no userinfo/query/fragment.
    public static func validateOverrideOrigin(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed) else {
            throw ServiceEndpointError.invalidURL
        }
        guard components.scheme?.lowercased() == "https" else {
            throw ServiceEndpointError.insecureScheme
        }
        guard let host = components.host, !host.isEmpty else {
            throw ServiceEndpointError.invalidURL
        }
        guard components.user == nil && components.password == nil else {
            throw ServiceEndpointError.userInfoNotAllowed
        }
        guard components.query == nil && components.fragment == nil else {
            throw ServiceEndpointError.queryOrFragmentNotAllowed
        }
        guard components.path.isEmpty || components.path == "/" else {
            throw ServiceEndpointError.nonRootPathNotAllowed
        }

        var normalized = URLComponents()
        normalized.scheme = "https"
        normalized.host = host.lowercased()
        normalized.port = components.port
        guard let url = normalized.url else {
            throw ServiceEndpointError.invalidURL
        }
        return url
    }

    /// Resolves an optional override string. In Release builds, overrides are strictly rejected.
    public static func resolve(
        overrideRaw: String?,
        allowDebugOverride: Bool = ServiceEndpoint.defaultAllowDebugOverride
    ) throws -> ServiceEndpoint {
        guard let raw = overrideRaw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return ServiceEndpoint(baseURL: productionOrigin)
        }
        if !allowDebugOverride {
            if let candidate = try? validateOverrideOrigin(raw), candidate == productionOrigin {
                return ServiceEndpoint(baseURL: productionOrigin)
            }
            throw ServiceEndpointError.overrideNotAllowedInRelease
        }
        let validated = try validateOverrideOrigin(raw)
        return ServiceEndpoint(baseURL: validated)
    }

    /// Safe fallback resolver that always falls back to productionOrigin in Release builds.
    public static func resolveOrProduction(
        overrideRaw: String?,
        allowDebugOverride: Bool = ServiceEndpoint.defaultAllowDebugOverride
    ) -> ServiceEndpoint {
        (try? resolve(overrideRaw: overrideRaw, allowDebugOverride: allowDebugOverride))
            ?? ServiceEndpoint(baseURL: productionOrigin)
    }

    public func url(path: String, queryItems: [URLQueryItem] = []) -> URL {
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) ?? URLComponents()
        components.path = cleanPath
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        return components.url ?? baseURL.appendingPathComponent(cleanPath)
    }
}
