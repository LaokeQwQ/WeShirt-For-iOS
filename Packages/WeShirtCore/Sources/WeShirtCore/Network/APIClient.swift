import Foundation

public enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
}

public enum RequestAuthMode: Sendable {
    case none
    case bearer
    case optionalBearer
    case adminToken(String)
}

public struct RequestOptions: Sendable {
    public let authMode: RequestAuthMode
    public let allow401RefreshRetry: Bool
    public let idempotencyKey: String?
    public let retryTransientRegistration: Bool
    public let timeoutSeconds: TimeInterval
    public let extraHeaders: [String: String]

    public init(
        authMode: RequestAuthMode = .bearer,
        allow401RefreshRetry: Bool = false,
        idempotencyKey: String? = nil,
        retryTransientRegistration: Bool = false,
        timeoutSeconds: TimeInterval = 20,
        extraHeaders: [String: String] = [:]
    ) {
        self.authMode = authMode
        self.allow401RefreshRetry = allow401RefreshRetry
        self.idempotencyKey = idempotencyKey
        self.retryTransientRegistration = retryTransientRegistration
        self.timeoutSeconds = timeoutSeconds
        self.extraHeaders = extraHeaders
    }
}

/// Core pure-Foundation HTTP + SSE API client with single-process token refresh & bounded idempotency retry.
public final class APIClient: Sendable {
    public static let defaultRegistrationRetryDelaysNanoseconds: [UInt64] = [
        1_500_000_000,
        4_000_000_000,
    ]

    public let endpoint: ServiceEndpoint
    public let session: URLSession
    public let tokenCoordinator: TokenRefreshCoordinator?
    public let registrationRetryDelaysNanoseconds: [UInt64]
    public let userAgent: String

    public init(
        endpoint: ServiceEndpoint = ServiceEndpoint(),
        session: URLSession = .shared,
        tokenCoordinator: TokenRefreshCoordinator? = nil,
        registrationRetryDelaysNanoseconds: [UInt64] = APIClient.defaultRegistrationRetryDelaysNanoseconds,
        userAgent: String = "WeShirt-iOS/1.0"
    ) {
        self.endpoint = endpoint
        self.session = session
        self.tokenCoordinator = tokenCoordinator
        self.registrationRetryDelaysNanoseconds = registrationRetryDelaysNanoseconds
        self.userAgent = userAgent
    }

    public func sendJSON<T: Decodable & Sendable>(
        method: HTTPMethod,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: (any Encodable & Sendable)? = nil,
        options: RequestOptions
    ) async throws -> T {
        let encodedBody = try body.map { try WeShirtDateCoding.makeEncoder().encode($0) }
        let (data, _) = try await executeData(
            method: method,
            path: path,
            queryItems: queryItems,
            bodyData: encodedBody,
            contentType: encodedBody != nil ? "application/json; charset=utf-8" : nil,
            options: options
        )
        do {
            return try WeShirtDateCoding.makeDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.local(
                code: "decode_failed",
                message: "响应数据解析失败，请稍后重试",
                status: 502
            )
        }
    }

    public func sendVoid(
        method: HTTPMethod,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: (any Encodable & Sendable)? = nil,
        options: RequestOptions
    ) async throws {
        let encodedBody = try body.map { try WeShirtDateCoding.makeEncoder().encode($0) }
        _ = try await executeData(
            method: method,
            path: path,
            queryItems: queryItems,
            bodyData: encodedBody,
            contentType: encodedBody != nil ? "application/json; charset=utf-8" : nil,
            options: options
        )
    }

    public func sendRawData(
        method: HTTPMethod,
        path: String,
        queryItems: [URLQueryItem] = [],
        bodyData: Data? = nil,
        contentType: String? = nil,
        options: RequestOptions
    ) async throws -> (Data, HTTPURLResponse) {
        try await executeData(
            method: method,
            path: path,
            queryItems: queryItems,
            bodyData: bodyData,
            contentType: contentType,
            options: options
        )
    }

    public func buildMultipartBody(
        boundary: String,
        fields: [String: String] = [:],
        fileFieldName: String,
        filename: String,
        mimeType: String,
        fileData: Data
    ) -> Data {
        var body = Data()
        for (key, value) in fields.sorted(by: { $0.key < $1.key }) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"\(fileFieldName)\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(fileData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }

    /// Streams `/api/assistant/chat/stream` with bounded SSE parsing and zero auto-replay.
    public func streamAssistantRaw(
        path: String = "/api/assistant/chat/stream",
        queryItems: [URLQueryItem] = [],
        body: any Encodable & Sendable,
        decoder: AssistantSSEDecoder = AssistantSSEDecoder()
    ) -> AsyncThrowingStream<AssistantSSEEvent, any Error> {
        let encodedBodyResult = Result { try WeShirtDateCoding.makeEncoder().encode(body) }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let bodyData = try encodedBodyResult.get()
                    let token = try await self.resolveAccessToken(mode: .bearer)
                    var request = self.makeURLRequest(
                        method: .post,
                        path: path,
                        queryItems: queryItems,
                        bodyData: bodyData,
                        contentType: "application/json; charset=utf-8",
                        accessToken: token,
                        options: RequestOptions(
                            authMode: .bearer,
                            allow401RefreshRetry: false,
                            timeoutSeconds: 90,
                            extraHeaders: ["Accept": "text/event-stream"]
                        )
                    )
                    request.timeoutInterval = 90

                    let (asyncBytes, response) = try await self.session.bytes(for: request)
                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw APIError.local(code: "invalid_response", message: "未收到有效服务端响应", status: 0)
                    }
                    if !(200...299).contains(httpResponse.statusCode) {
                        var errorData = Data()
                        for try await byte in asyncBytes {
                            errorData.append(byte)
                            if errorData.count >= 65_536 { break }
                        }
                        throw APIError.parseServerError(
                            status: httpResponse.statusCode,
                            data: errorData,
                            headers: httpResponse.allHeaderFields
                        )
                    }

                    var parser = AssistantSSEDecoder.StreamParser(limits: decoder)
                    var chunk = Data()
                    chunk.reserveCapacity(4096)

                    for try await byte in asyncBytes {
                        try Task.checkCancellation()
                        chunk.append(byte)
                        if byte == 0x0A || chunk.count >= 4096 {
                            let events = try parser.feed(chunk)
                            chunk.removeAll(keepingCapacity: true)
                            for event in events {
                                continuation.yield(event)
                            }
                        }
                    }
                    if !chunk.isEmpty {
                        let events = try parser.feed(chunk)
                        for event in events {
                            continuation.yield(event)
                        }
                    }
                    let tail = try parser.finish()
                    for event in tail {
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.normalizeTransportError(error))
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - Execution Pipeline

    private func executeData(
        method: HTTPMethod,
        path: String,
        queryItems: [URLQueryItem],
        bodyData: Data?,
        contentType: String?,
        options: RequestOptions
    ) async throws -> (Data, HTTPURLResponse) {
        if options.retryTransientRegistration {
            var attempt = 0
            while true {
                do {
                    return try await executeWithOptional401Refresh(
                        method: method,
                        path: path,
                        queryItems: queryItems,
                        bodyData: bodyData,
                        contentType: contentType,
                        options: options
                    )
                } catch let apiError as APIError where apiError.isRegistrationRetryable && attempt < registrationRetryDelaysNanoseconds.count {
                    let delay = registrationRetryDelaysNanoseconds[attempt]
                    attempt += 1
                    if delay > 0 {
                        try await Task.sleep(nanoseconds: delay)
                    }
                }
            }
        }

        return try await executeWithOptional401Refresh(
            method: method,
            path: path,
            queryItems: queryItems,
            bodyData: bodyData,
            contentType: contentType,
            options: options
        )
    }

    private func executeWithOptional401Refresh(
        method: HTTPMethod,
        path: String,
        queryItems: [URLQueryItem],
        bodyData: Data?,
        contentType: String?,
        options: RequestOptions
    ) async throws -> (Data, HTTPURLResponse) {
        let initialToken = try await resolveAccessToken(mode: options.authMode)
        do {
            return try await performSingleRequest(
                method: method,
                path: path,
                queryItems: queryItems,
                bodyData: bodyData,
                contentType: contentType,
                accessToken: initialToken,
                options: options
            )
        } catch let apiError as APIError where apiError.status == 401
            && options.allow401RefreshRetry
            && isBearerMode(options.authMode)
            && tokenCoordinator != nil {
            let refreshedToken = try await tokenCoordinator!.refresh(rejectedAccessToken: initialToken)
            return try await performSingleRequest(
                method: method,
                path: path,
                queryItems: queryItems,
                bodyData: bodyData,
                contentType: contentType,
                accessToken: refreshedToken,
                options: options
            )
        }
    }

    private func performSingleRequest(
        method: HTTPMethod,
        path: String,
        queryItems: [URLQueryItem],
        bodyData: Data?,
        contentType: String?,
        accessToken: String?,
        options: RequestOptions
    ) async throws -> (Data, HTTPURLResponse) {
        let request = makeURLRequest(
            method: method,
            path: path,
            queryItems: queryItems,
            bodyData: bodyData,
            contentType: contentType,
            accessToken: accessToken,
            options: options
        )

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.normalizeTransportError(error)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.local(code: "invalid_response", message: "未收到有效服务端响应", status: 0)
        }

        if (200...299).contains(httpResponse.statusCode) {
            return (data, httpResponse)
        }

        throw APIError.parseServerError(
            status: httpResponse.statusCode,
            data: data,
            headers: httpResponse.allHeaderFields
        )
    }

    private func makeURLRequest(
        method: HTTPMethod,
        path: String,
        queryItems: [URLQueryItem],
        bodyData: Data?,
        contentType: String?,
        accessToken: String?,
        options: RequestOptions
    ) -> URLRequest {
        let url = endpoint.url(path: path, queryItems: queryItems)
        var request = URLRequest(url: url, timeoutInterval: options.timeoutSeconds)
        request.httpMethod = method.rawValue
        request.httpBody = bodyData
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        if let idempotencyKey = options.idempotencyKey, !idempotencyKey.isEmpty {
            request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
        }

        switch options.authMode {
        case .none:
            break
        case .bearer, .optionalBearer:
            if let accessToken, !accessToken.isEmpty {
                request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            }
        case let .adminToken(token):
            if !token.isEmpty {
                request.setValue(token, forHTTPHeaderField: "X-Admin-Token")
            }
        }

        for (header, value) in options.extraHeaders {
            request.setValue(value, forHTTPHeaderField: header)
        }
        return request
    }

    private func resolveAccessToken(mode: RequestAuthMode) async throws -> String? {
        switch mode {
        case .none, .adminToken:
            return nil
        case .bearer:
            guard let tokenCoordinator else {
                throw APIError.local(code: "unauthenticated", message: "请先登录账号", status: 401)
            }
            return try await tokenCoordinator.validAccessToken()
        case .optionalBearer:
            guard let tokenCoordinator else { return nil }
            return try? await tokenCoordinator.validAccessToken()
        }
    }

    private func isBearerMode(_ mode: RequestAuthMode) -> Bool {
        switch mode {
        case .bearer, .optionalBearer:
            return true
        case .none, .adminToken:
            return false
        }
    }

    private static func normalizeTransportError(_ error: any Error) -> any Error {
        if let apiError = error as? APIError {
            return apiError
        }
        if error is CancellationError {
            return error
        }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled {
                return CancellationError()
            }
            if urlError.code == .timedOut {
                return APIError.local(code: "request_timeout", message: "网络请求超时，请稍后重试", status: 408)
            }
            return APIError.local(code: "network_error", message: "网络连接失败，请检查网络后重试", status: 0)
        }
        return APIError.local(code: "network_error", message: "请求失败，请稍后重试", status: 0)
    }
}
