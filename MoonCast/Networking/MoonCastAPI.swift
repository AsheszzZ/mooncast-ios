import Foundation

enum MoonCastAPIError: LocalizedError {
    case invalidURL
    case unauthorized
    case server(status: Int, message: String)
    case transport(String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "服务器地址无效"
        case .unauthorized:
            return "登录状态已失效，请在网页里重新登录后再试"
        case .server(_, let message):
            return message
        case .transport(let message):
            return "无法连接服务器：\(message)"
        case .decoding(let message):
            return "数据解析失败：\(message)"
        }
    }
}

/// Minimal client for the MoonCast `/api/v1` HTTP API (same endpoints the official Android app uses).
final class MoonCastAPI {
    let origin: String
    var token: String?
    var cookieHeader: String?

    private let session: URLSession

    init(origin: String, token: String? = nil, cookieHeader: String? = nil) {
        var base = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") {
            base.removeLast()
        }
        self.origin = base
        self.token = token?.nonEmpty
        self.cookieHeader = cookieHeader?.nonEmpty

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 180
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    static func checkHealth(origin: String) async throws -> APIHealth {
        try await MoonCastAPI(origin: origin).health()
    }

    func health() async throws -> APIHealth {
        try await sendDecodable("GET", "/api/v1/health", as: APIHealth.self)
    }

    func resolvePlay(fid: String) async throws -> PlayInfo {
        try await sendDecodable("GET", "/api/v1/play/\(Self.encodePath(fid))?client=apk", as: PlayInfo.self)
    }

    func resolveRoomPlay(roomId: String, episodeId: Int64) async throws -> PlayInfo {
        var path = "/api/v1/rooms/\(Self.encodePath(roomId))/play?client=apk"
        if episodeId > 0 {
            path += "&episode_id=\(episodeId)"
        }
        return try await sendDecodable("GET", path, as: PlayInfo.self)
    }

    func preparePreview(
        shareUrl: String,
        sharePwd: String,
        titleHint: String,
        mediaType: String,
        fileIds: [String],
        timeout: TimeInterval = 90
    ) async throws -> PreparePreviewResponse {
        var body: [String: Any] = [
            "share_url": shareUrl,
            "share_pwd": sharePwd,
            "title_hint": titleHint,
            "media_type": mediaType,
            "client_type": "apk",
        ]
        if !fileIds.isEmpty {
            body["file_ids"] = fileIds
        }
        return try await sendDecodable("POST", "/api/v1/preview/prepare", jsonBody: body, timeout: timeout, as: PreparePreviewResponse.self)
    }

    func switchShareFile(sessionId: String, shareFid: String, fileName: String) async throws -> PreparePreviewResponse {
        let body: [String: Any] = [
            "share_fid": shareFid,
            "file_name": fileName,
            "client_type": "apk",
        ]
        return try await sendDecodable(
            "POST",
            "/api/v1/preview/\(Self.encodePath(sessionId))/switch-share-file",
            jsonBody: body,
            timeout: 60,
            as: PreparePreviewResponse.self
        )
    }

    func heartbeatPreview(sessionId: String) async {
        guard sessionId.nonEmpty != nil else { return }
        _ = try? await send(method: "POST", path: "/api/v1/preview/\(Self.encodePath(sessionId))/heartbeat", jsonBody: [:], timeout: 10)
    }

    @discardableResult
    func destroyPreview(sessionId: String) async -> Bool {
        guard let sid = sessionId.nonEmpty else { return false }
        do {
            _ = try await send(method: "DELETE", path: "/api/v1/preview/\(Self.encodePath(sid))", timeout: 10)
            return true
        } catch {
            DiagnosticLog.shared.warn("preview", "destroyPreview failed: \(error.localizedDescription)")
            return false
        }
    }

    func upsertHistory(
        mediaKey: String,
        title: String,
        quarkFid: String,
        episodeName: String,
        positionSec: Double,
        durationSec: Double,
        posterPath: String,
        shareUrl: String,
        sharePwd: String,
        shareFid: String
    ) async {
        guard let key = mediaKey.nonEmpty, positionSec > 0 else { return }
        var body: [String: Any] = [
            "media_key": key,
            "title": title,
            "quark_fid": quarkFid,
            "episode_name": episodeName,
            "position_sec": positionSec,
            "duration_sec": max(0, durationSec.isFinite ? durationSec : 0),
        ]
        if let value = posterPath.nonEmpty { body["poster_path"] = value }
        if let value = shareUrl.nonEmpty { body["share_url"] = value }
        if let value = sharePwd.nonEmpty { body["share_pwd"] = value }
        if let value = shareFid.nonEmpty { body["share_fid"] = value }
        do {
            _ = try await send(method: "PUT", path: "/api/v1/history", jsonBody: body, timeout: 12)
        } catch {
            DiagnosticLog.shared.warn("history", "upsertHistory failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Transport

    private func makeURL(_ path: String) throws -> URL {
        if path.hasPrefix("http://") || path.hasPrefix("https://") {
            guard let url = URL(string: path) else { throw MoonCastAPIError.invalidURL }
            return url
        }
        guard let url = URL(string: origin + path) else { throw MoonCastAPIError.invalidURL }
        return url
    }

    private func send(
        method: String,
        path: String,
        jsonBody: [String: Any]? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> Any {
        let url = try makeURL(path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let timeout = timeout {
            request.timeoutInterval = timeout
        }
        if let token = token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let cookie = cookieHeader, !cookie.isEmpty {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if let jsonBody = jsonBody {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: jsonBody, options: [])
        } else if ["POST", "PUT", "PATCH"].contains(method) {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("{}".utf8)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw MoonCastAPIError.transport(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw MoonCastAPIError.transport("无效的服务器响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = Self.parseErrorMessage(data) ?? "请求失败（HTTP \(http.statusCode)）"
            if http.statusCode == 401 {
                throw MoonCastAPIError.unauthorized
            }
            throw MoonCastAPIError.server(status: http.statusCode, message: message)
        }

        if data.isEmpty {
            return [String: Any]()
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: data) else {
            throw MoonCastAPIError.decoding("响应不是合法 JSON")
        }
        if let dict = parsed as? [String: Any], let inner = dict["data"], !(inner is NSNull) {
            return inner
        }
        return parsed
    }

    private func sendDecodable<T: Decodable>(
        _ method: String,
        _ path: String,
        jsonBody: [String: Any]? = nil,
        timeout: TimeInterval? = nil,
        as type: T.Type
    ) async throws -> T {
        let payload = try await send(method: method, path: path, jsonBody: jsonBody, timeout: timeout)
        let data: Data
        if JSONSerialization.isValidJSONObject(payload) {
            data = try JSONSerialization.data(withJSONObject: payload, options: [])
        } else if let text = payload as? String {
            data = Data(text.utf8)
        } else {
            throw MoonCastAPIError.decoding("响应结构异常")
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw MoonCastAPIError.decoding(error.localizedDescription)
        }
    }

    private static func parseErrorMessage(_ data: Data) -> String? {
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let obj = raw as? [String: Any] else {
            return nil
        }
        for key in ["message", "msg", "error_description", "error"] {
            if let text = obj[key] as? String, !text.isEmpty, text != "ok", text != "0" {
                return text
            }
        }
        return nil
    }

    static func encodePath(_ value: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
