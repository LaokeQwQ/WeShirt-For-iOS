import Foundation

public enum ShareLinks {
    public static let defaultOrigin = URL(string: "https://weshirt.laoker.cc")!

    public static func isValidTicket(_ ticket: String) -> Bool {
        guard ticket.count >= 8, ticket.count <= 512 else { return false }
        guard !ticket.hasPrefix("."), !ticket.hasSuffix("."), !ticket.contains("..") else {
            return false
        }
        return ticket.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 48 && v <= 57) // 0-9
                || (v >= 65 && v <= 90) // A-Z
                || (v >= 97 && v <= 122) // a-z
                || v == 45 // -
                || v == 46 // .
                || v == 95 // _
        }
    }

    public static func extractTicket(from url: URL) -> String? {
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            let path = components.path
            if path.hasPrefix("/invite/") {
                let candidate = String(path.dropFirst("/invite/".count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if isValidTicket(candidate) {
                    return candidate
                }
            }
            if let queryTicket = components.queryItems?.first(where: { $0.name == "ticket" })?.value,
               isValidTicket(queryTicket) {
                return queryTicket
            }
            if let fragment = components.fragment,
               let fragmentTicket = extractFragmentQueryValue(fragment: fragment, key: "ticket"),
               isValidTicket(fragmentTicket) {
                return fragmentTicket
            }
        }
        return nil
    }

    public static func socialURL(ticket: String, origin: URL = defaultOrigin) -> URL? {
        guard isValidTicket(ticket) else { return nil }
        return URL(string: "\(origin.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/#/social?ticket=\(ticket)")
    }

    fileprivate static func extractFragmentQueryValue(fragment: String, key: String) -> String? {
        guard let qIndex = fragment.firstIndex(of: "?") else { return nil }
        let query = String(fragment[fragment.index(after: qIndex)...])
        var comps = URLComponents()
        comps.percentEncodedQuery = query
        return comps.queryItems?.first(where: { $0.name == key })?.value
    }
}

public enum IncomingRoute: Equatable, Hashable, Sendable {
    case authCallback(authCode: String?, state: String?, error: String?, errorDescription: String?)
    case invite(ticket: String)
    case room(building: String?)
    case myLaundry
    case channels(channel: String?)
    case settings
    case deprecatedSkillLink(skill: String)
}

public enum UniversalLinkRouter {
    /// Parses only strict same-origin HTTPS Universal Links into safe app routes.
    public static func resolve(
        url: URL,
        expectedOrigin: URL = ShareLinks.defaultOrigin
    ) -> IncomingRoute? {
        guard isSameOrigin(url, expectedOrigin: expectedOrigin) else {
            return nil
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let path = components.path
        if path == "/auth/ios-callback" || path.hasPrefix("/auth/ios-callback/") {
            let items = components.queryItems ?? []
            let authCode = items.first(where: { $0.name == "authCode" && !($0.value ?? "").isEmpty })?.value
                ?? items.first(where: { $0.name == "code" && !($0.value ?? "").isEmpty })?.value
            let state = items.first(where: { $0.name == "state" })?.value
            let error = items.first(where: { $0.name == "error" })?.value
            let errorDescription = items.first(where: { $0.name == "error_description" || $0.name == "message" })?.value
            return .authCallback(authCode: authCode, state: state, error: error, errorDescription: errorDescription)
        }

        if path.hasPrefix("/invite/") {
            if let ticket = ShareLinks.extractTicket(from: url) {
                return .invite(ticket: ticket)
            }
            return nil
        }

        if let fragment = components.fragment {
            let normalizedFragment = fragment.hasPrefix("/") ? fragment : "/\(fragment)"
            let routePath = normalizedFragment.split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
            switch routePath {
            case "/social":
                if let ticket = ShareLinks.extractFragmentQueryValue(fragment: normalizedFragment, key: "ticket"),
                   ShareLinks.isValidTicket(ticket) {
                    return .invite(ticket: ticket)
                }
                return nil
            case "/assistant":
                if let skill = ShareLinks.extractFragmentQueryValue(fragment: normalizedFragment, key: "skill"),
                   !skill.isEmpty {
                    return .deprecatedSkillLink(skill: skill)
                }
                return nil
            case "/room":
                let building = ShareLinks.extractFragmentQueryValue(fragment: normalizedFragment, key: "dorm")
                return .room(building: building)
            case "/my", "/laundry":
                return .myLaundry
            case "/channels":
                let channel = ShareLinks.extractFragmentQueryValue(fragment: normalizedFragment, key: "channel")
                return .channels(channel: channel)
            case "/settings":
                return .settings
            default:
                return nil
            }
        }

        return nil
    }

    public static func isSameOrigin(_ url: URL, expectedOrigin: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              let expectedScheme = expectedOrigin.scheme?.lowercased(),
              scheme == "https",
              scheme == expectedScheme,
              let host = url.host?.lowercased(),
              let expectedHost = expectedOrigin.host?.lowercased(),
              host == expectedHost,
              url.port == expectedOrigin.port,
              url.user == nil,
              url.password == nil else {
            return false
        }
        return true
    }
}
