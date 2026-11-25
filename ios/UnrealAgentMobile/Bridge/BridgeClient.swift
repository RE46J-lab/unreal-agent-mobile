//
//  BridgeClient.swift
//  UnrealAgentMobile
//

import Foundation

/// `GET /sessions/{id}/history` の応答（段階2の仕様書の 10.2）。
nonisolated struct HistoryPage: Equatable, Sendable {
    var parts: [Part]
    var more: Bool

    init(parts: [Part], more: Bool) {
        self.parts = parts
        self.more = more
    }
}

/// ブリッジの 4つの呼び出し（仕様書 9.1）。`URLSession` は外から渡せる。
nonisolated struct BridgeClient: Sendable {
    var baseURL: URL
    var session: URLSession

    init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    /// `GET /sessions`（段階1の仕様書の 6章）。
    func sessions() async throws -> [SessionSummary] {
        let data = try await fetch(path: ["sessions"])
        do {
            return try JSONDecoder().decode(SessionsResponse.self, from: data).sessions
        } catch {
            throw BridgeError.decoding
        }
    }

    /// `POST /sessions/{id}/open`（段階2の仕様書の 6章）。本文は空。
    func open(id: String) async throws {
        var request = URLRequest(url: url(path: ["sessions", id, "open"]))
        request.httpMethod = "POST"
        // 応答の本文は読まない。状態コードだけを見る。
        _ = try await fetch(request)
    }

    /// `GET /sessions/{id}/history?before=<id>`（段階2の仕様書の 10章）。
    func history(id: String, before: String) async throws -> HistoryPage {
        let data = try await fetch(
            path: ["sessions", id, "history"],
            query: [URLQueryItem(name: "before", value: before)]
        )
        // `parts` は部品ごとに `Part.decode` で読む（15.3 の A1、A2）。
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let body = object as? [String: Any],
              let rawParts = body["parts"] as? [Any],
              let more = body["more"] as? Bool
        else {
            throw BridgeError.decoding
        }
        var parts: [Part] = []
        parts.reserveCapacity(rawParts.count)
        for raw in rawParts {
            guard let partData = try? JSONSerialization.data(withJSONObject: raw),
                  let part = try? Part.decode(from: partData)
            else {
                throw BridgeError.decoding
            }
            parts.append(part)
        }
        return HistoryPage(parts: parts, more: more)
    }

    /// `GET /sessions/{id}/stream`（段階2の仕様書の 9章）。
    func stream(id: String, lastEventID: String?) -> EventStream {
        var request = URLRequest(url: url(path: ["sessions", id, "stream"]))
        // 覚えた ID があるときだけ付ける（10.4、15.4 の C3）。
        if let lastEventID, !lastEventID.isEmpty {
            request.setValue(lastEventID, forHTTPHeaderField: "Last-Event-ID")
        }
        return EventStream(request: request, session: session)
    }

    /// 本文を読む。状態コードが 2xx でなければ `BridgeError` にする（9.3）。
    private func fetch(path: [String], query: [URLQueryItem] = []) async throws -> Data {
        try await fetch(URLRequest(url: url(path: path, query: query)))
    }

    private func fetch(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw BridgeError.transport
        }
        guard let http = response as? HTTPURLResponse else {
            throw BridgeError.decoding
        }
        guard (200..<300).contains(http.statusCode) else {
            throw BridgeError.from(status: http.statusCode, body: data)
        }
        return data
    }

    /// 呼び出しの URL を組み立てる（9.1）。
    private func url(path: [String], query: [URLQueryItem] = []) -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return baseURL
        }
        let basePath = components.percentEncodedPath
        let prefix = basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath
        // `{id}` を含め、それぞれをパスの1区切りとしてエスケープする。
        let segments = path.map(Self.escapedPathSegment)
        components.percentEncodedPath = prefix + "/" + segments.joined(separator: "/")
        if !query.isEmpty {
            components.queryItems = query
        }
        return components.url ?? baseURL
    }

    /// RFC 3986 の unreserved だけを残す。`{id}` の区切りの `/` もエスケープされる。
    private static let unreservedCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private static func escapedPathSegment(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreservedCharacters) ?? text
    }
}
