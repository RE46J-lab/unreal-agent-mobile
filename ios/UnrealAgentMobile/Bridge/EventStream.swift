//
//  EventStream.swift
//  UnrealAgentMobile
//

import Foundation

/// 1回のストリームの接続（仕様書 10.1）。
///
/// 状態コードが 200 なら、届いたバイト列を `SSEParser` に渡し、イベントを順に
/// `onEvent` へ渡す。200 でなければ、本文を読んで `BridgeError` にして投げる。
nonisolated struct EventStream: Sendable {
    var request: URLRequest
    var session: URLSession

    init(request: URLRequest, session: URLSession) {
        self.request = request
        self.session = session
    }

    func run(_ onEvent: @escaping @Sendable (SSEEvent) async -> Void) async throws {
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            throw BridgeError.transport
        }
        guard let http = response as? HTTPURLResponse else {
            throw BridgeError.decoding
        }
        guard http.statusCode == 200 else {
            // 200 でなければ、本文を読み切って `BridgeError` にする（9.3、12.3）。
            throw BridgeError.from(status: http.statusCode, body: try await Self.readAll(bytes))
        }

        var parser = SSEParser()
        var chunk: [UInt8] = []
        chunk.reserveCapacity(512)
        do {
            // `lines` は空の行を飛ばすので使わない（10.2）。バイト列のまま渡す。
            for try await byte in bytes {
                chunk.append(byte)
                // 行の終わりごとに渡し、イベントを待たせない。
                if byte == 0x0A || byte == 0x0D {
                    for event in parser.append(chunk) {
                        await onEvent(event)
                    }
                    chunk.removeAll(keepingCapacity: true)
                }
            }
        } catch {
            // 接続が途中で切れた。呼び出し側は、つなぎ直す（12.1）。
            throw BridgeError.transport
        }
        if !chunk.isEmpty {
            for event in parser.append(chunk) {
                await onEvent(event)
            }
        }
        // 接続が終わったら `finish()` を呼ぶ（10.2）。
        parser.finish()
    }

    /// 本文を最後まで読む。エラーの応答は小さいので、まとめて読んでよい。
    private static func readAll(_ bytes: URLSession.AsyncBytes) async throws -> Data {
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
            }
        } catch {
            throw BridgeError.transport
        }
        return data
    }
}
