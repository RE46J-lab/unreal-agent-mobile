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

/// `POST /pair` の応答（仕様書 7.2）。トークンは画面にもログにも出さない。
nonisolated struct PairReply: Decodable, Equatable, Sendable {
    var token: String
    var device: PairDevice
}

/// ペアリングした端末（仕様書 7.2）。
nonisolated struct PairDevice: Decodable, Equatable, Sendable {
    var id: String
    var name: String
}

/// ブリッジの 4つの呼び出し（仕様書 9.1）。`URLSession` は外から渡せる。
nonisolated struct BridgeClient: Sendable {
    var baseURL: URL
    var session: URLSession
    /// ペアリングで受け取ったトークン（仕様書 11.3）。要求を組み立てるときに付ける。
    var token: String?

    init(baseURL: URL, session: URLSession = .shared, token: String? = nil) {
        self.baseURL = baseURL
        self.session = session
        self.token = token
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

    /// `POST /pair`（仕様書 7.1、7.2）。トークンを持つ前の呼び出しなので、付けない（11.3）。
    ///
    /// 本文は `{"code": "<コード>", "name": "<端末の名前>"}`。応答は `token` と `device`。
    func pair(code: String, name: String) async throws -> PairReply {
        var request = URLRequest(url: url(path: ["pair"]))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(PairBody(code: code, name: name))
        } catch {
            throw BridgeError.decoding
        }
        let data = try await fetch(request, authorized: false)
        do {
            return try JSONDecoder().decode(PairReply.self, from: data)
        } catch {
            throw BridgeError.decoding
        }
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

    /// `GET /commands`（仕様書 11.3）。コマンドの一覧を返す。
    func commands() async throws -> [CommandEntry] {
        let data = try await fetch(path: ["commands"])
        do {
            return try JSONDecoder().decode(CommandList.self, from: data).commands
        } catch {
            throw BridgeError.decoding
        }
    }

    /// `POST /sessions/{id}/input`（仕様書 11.2、11.4）。
    ///
    /// 本文は `{"id": "<UUID>", "text": "<入力した行>"}`。`inputID` は送信1回ごとの UUID で、
    /// 送り直すときは同じものを使う（11.4）。応答は 4.5 の部品1つ。
    func input(id: String, inputID: String, text: String) async throws -> CommandReply {
        try await post(
            path: ["sessions", id, "input"],
            body: InputBody(id: inputID, text: text)
        )
    }

    /// `POST /sessions/{id}/pick`（仕様書 12.3）。選択肢を選んだときの本文。
    ///
    /// 本文は `{"picker": "<ID>", "choice": <数>}`。応答は 4.5 の部品1つ。
    func pick(id: String, picker: String, choice: Int) async throws -> CommandReply {
        try await post(
            path: ["sessions", id, "pick"],
            body: PickChoiceBody(picker: picker, choice: choice)
        )
    }

    /// `POST /sessions/{id}/pick`（仕様書 12.3）。「戻る」の本文。
    ///
    /// 本文は `{"picker": "<ID>", "back": true}`。応答は 4.5 の部品1つ。
    func pickBack(id: String, picker: String) async throws -> CommandReply {
        try await post(path: ["sessions", id, "pick"], body: PickBackBody(picker: picker))
    }

    /// `POST /sessions/{id}/approvals/{operation}`（段階5の仕様書の 5.1、10.1）。
    ///
    /// 本文は `{"allow": <真偽>}`。真なら許可、偽なら拒否。応答は 4.5 の部品1つ。
    /// `{operation}` はパスの1区切りとしてエスケープする（5.1）。
    func decide(id: String, operation: String, allow: Bool) async throws -> CommandReply {
        try await post(
            path: ["sessions", id, "approvals", operation],
            body: ApprovalBody(allow: allow)
        )
    }

    /// `GET /sessions/{id}/export?part=<部品の ID>`（仕様書 8.1、12.6）。
    ///
    /// 応答は `{"text": "…"}`。本文を返す。
    func export(id: String, part: String) async throws -> String {
        let data = try await fetch(
            path: ["sessions", id, "export"],
            query: [URLQueryItem(name: "part", value: part)]
        )
        do {
            return try JSONDecoder().decode(ExportResponse.self, from: data).text
        } catch {
            throw BridgeError.decoding
        }
    }

    /// `GET /sessions/{id}/tools/{part}/{n}`（仕様書 6.4、6.5）。
    ///
    /// 応答は 5.3 の詳細。`{id}` と `{part}` はパスの1区切りとしてエスケープする（6.5）。
    func toolDetail(id: String, part: String, index: Int) async throws -> ToolDetail {
        let data = try await fetch(path: ["sessions", id, "tools", part, String(index)])
        return try ToolDetail.decode(from: data)
    }

    /// `GET /sessions/{id}/stream`（段階2の仕様書の 9章）。
    func stream(id: String, lastEventID: String?) -> EventStream {
        var request = URLRequest(url: url(path: ["sessions", id, "stream"]))
        // 覚えた ID があるときだけ付ける（10.4、15.4 の C3）。
        if let lastEventID, !lastEventID.isEmpty {
            request.setValue(lastEventID, forHTTPHeaderField: "Last-Event-ID")
        }
        return EventStream(request: withAuthorization(request), session: session)
    }

    /// `GET /sessions/{id}/orchestration`（仕様書 5.2、6.3）。
    ///
    /// `update` を、変わるたびに送るストリーム。`{id}` はパスの1区切りとしてエスケープする。
    /// 覚えた ID は使わない（6.3）。
    func orchestrationStream(id: String) -> EventStream {
        let request = URLRequest(url: url(path: ["sessions", id, "orchestration"]))
        return EventStream(request: withAuthorization(request), session: session)
    }

    /// 本文を読む。状態コードが 2xx でなければ `BridgeError` にする（9.3）。
    private func fetch(path: [String], query: [URLQueryItem] = []) async throws -> Data {
        try await fetch(URLRequest(url: url(path: path, query: query)))
    }

    private func fetch(_ request: URLRequest, authorized: Bool = true) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(
                for: authorized ? withAuthorization(request) : request
            )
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

    /// トークンがあれば、要求に `Authorization` を付ける（仕様書 11.3）。
    private func withAuthorization(_ request: URLRequest) -> URLRequest {
        guard let token else {
            return request
        }
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// 本文を JSON で送り、応答の部品1つを読む（11.1）。
    private func post<Body: Encodable>(path: [String], body: Body) async throws -> CommandReply {
        var request = URLRequest(url: url(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            throw BridgeError.decoding
        }
        let data = try await fetch(request)
        do {
            return try CommandReply.decode(from: data)
        } catch {
            throw BridgeError.decoding
        }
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

    /// `POST /sessions/{id}/input` の本文（11.1）。
    private nonisolated struct InputBody: Encodable {
        var id: String
        var text: String
    }

    /// `POST /sessions/{id}/pick` の本文（11.1）。選択肢を選んだとき。
    private nonisolated struct PickChoiceBody: Encodable {
        var picker: String
        var choice: Int
    }

    /// `POST /sessions/{id}/pick` の本文（11.1）。「戻る」のとき。
    private nonisolated struct PickBackBody: Encodable {
        var picker: String
        var back = true
    }

    /// `POST /sessions/{id}/approvals/{operation}` の本文（段階5の仕様書の 5.1）。
    private nonisolated struct ApprovalBody: Encodable {
        var allow: Bool
    }

    /// `POST /pair` の本文（仕様書 7.1）。
    private nonisolated struct PairBody: Encodable {
        var code: String
        var name: String
    }

    /// `GET /sessions/{id}/export` の応答（8.1）。
    private nonisolated struct ExportResponse: Decodable {
        var text: String
    }
}
