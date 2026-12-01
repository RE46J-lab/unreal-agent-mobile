//
//  OrchestrationAgents.swift
//  UnrealAgentMobile
//

import Foundation

/// 5.2 の `update`。
nonisolated struct OrchestrationUpdate: Decodable, Equatable, Sendable {
    /// この接続でまだ送っていないもの、または前に送ったものから変わったもの（5.2）。
    var agents: [OrchestrationAgent]
    /// 表示する順の ID。毎回、全部（5.2）。
    var order: [String]
    /// 親の状態を読み終えたか（5.2）。
    var loaded: Bool
    /// 出しきれなかった子の数（5.2）。
    var hidden: Int

    init(
        agents: [OrchestrationAgent] = [],
        order: [String] = [],
        loaded: Bool = false,
        hidden: Int = 0
    ) {
        self.agents = agents
        self.order = order
        self.loaded = loaded
        self.hidden = hidden
    }

    private enum CodingKeys: String, CodingKey {
        case agents
        case order
        case loaded
        case hidden
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // `agents` と `order` は必ず読む。読めない update は、読めないものとして扱う（6.3）。
        agents = try container.decode([OrchestrationAgent].self, forKey: .agents)
            .filter { !$0.id.isEmpty }
        order = try container.decode([String].self, forKey: .order)
        // 型の合わない項目だけを既定値にする（6.3）。
        loaded = (try? container.decodeIfPresent(Bool.self, forKey: .loaded)) ?? false
        hidden = (try? container.decodeIfPresent(Int.self, forKey: .hidden)) ?? 0
    }

    /// JSON を `update` として読む（6.3）。
    ///
    /// `agents` か `order` が読めないときは、読めないものとして扱う。
    static func decode(from data: Data) throws -> OrchestrationUpdate {
        do {
            return try JSONDecoder().decode(OrchestrationUpdate.self, from: data)
        } catch {
            throw OrchestrationUpdateDecodingError.invalidUpdate
        }
    }
}

/// `update` として読めなかったときのエラー（6.3）。
nonisolated enum OrchestrationUpdateDecodingError: Error, Equatable, Sendable {
    case invalidUpdate
}

/// 5.2 の `agents[]` の1件。
nonisolated struct OrchestrationAgent: Identifiable, Decodable, Equatable, Sendable {
    /// `main` か、セッションの ID（5.2）。
    var id: String
    /// 親子の深さ。メインは0、子は1、孫は2（5.2）。
    var depth: Int
    /// 題（5.2）。
    var label: String
    /// `running`、`waiting` など。知らない語も、その文字のまま持つ（5.2、6.2）。
    var status: String
    /// 選ばれているモデル。分からなければ nil（5.2）。
    var model: ModelInfo?
    /// 作られた時刻（5.2）。
    var startedAt: Date?
    /// 終了報告の時刻。子だけ（5.2）。
    var endedAt: Date?
    /// 最後に動いた時刻。子だけ（5.2）。
    var lastActivityAt: Date?
    /// いまの作業の1行（5.2）。
    var activity: String?
    /// 操作。動いている子だけ（5.2）。
    var operations: [OrchestrationOperation]
    /// 終了報告。終わった子だけ（5.2）。
    var finish: OrchestrationFinish?

    init(
        id: String,
        depth: Int = 0,
        label: String = "",
        status: String = "unknown",
        model: ModelInfo? = nil,
        startedAt: Date? = nil,
        endedAt: Date? = nil,
        lastActivityAt: Date? = nil,
        activity: String? = nil,
        operations: [OrchestrationOperation] = [],
        finish: OrchestrationFinish? = nil
    ) {
        self.id = id
        self.depth = depth
        self.label = label
        self.status = status
        self.model = model
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.lastActivityAt = lastActivityAt
        self.activity = activity
        self.operations = operations
        self.finish = finish
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case depth
        case label
        case status
        case model
        case startedAt
        case endedAt
        case lastActivityAt
        case activity
        case operations
        case finish
    }

    private enum ModelKeys: String, CodingKey {
        case provider
        case model
        case name
        case effort
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // `id` のないエージェントは捨てる（6.3）。ここでは空にして、`update` が落とす。
        id = Self.string(container, .id) ?? ""
        // 型の合わない項目だけを既定値にする（6.3）。
        depth = Self.int(container, .depth) ?? 0
        label = Self.string(container, .label) ?? ""
        status = Self.string(container, .status) ?? "unknown"
        model = Self.model(container)
        startedAt = Self.date(container, .startedAt)
        endedAt = Self.date(container, .endedAt)
        lastActivityAt = Self.date(container, .lastActivityAt)
        activity = Self.string(container, .activity)
        operations = Self.operations(container)
        finish = Self.finish(container)
    }

    /// メインの行か（5.2）。`id` が `main`。
    var isMain: Bool {
        id == "main"
    }

    /// 終わった子か（6.2）。`done`、`failed`、`canceled`、`ended`。
    var isFinished: Bool {
        switch status {
        case "done", "failed", "canceled", "ended":
            return true
        default:
            return false
        }
    }

    /// 状態の語（6.2 の表）。知らない `status` は、その文字のまま返す。
    var statusWord: String {
        switch status {
        case "running":
            return "作業中"
        case "waiting":
            return "待機中"
        case "canceling":
            return "取消中"
        case "done":
            return "完了"
        case "failed":
            return "失敗"
        case "canceled":
            return "取消"
        case "ended":
            return "終了"
        case "stopped":
            return "停止"
        case "unknown":
            return "不明"
        default:
            return status
        }
    }

    /// カードに出す文を、時刻から組み立てる（6.2）。
    func cardText(now: Date) -> OrchestrationCardText {
        OrchestrationCardText(
            status: statusWord,
            elapsed: elapsedText(now: now),
            activity: activityText(now: now)
        )
    }

    /// 経過（6.2）。`startedAt` から、終わった子は `endedAt` まで、それ以外は今まで。
    ///
    /// 負になるときは0。`startedAt` がないときと、終わった子で `endedAt` がないときは出さない。
    func elapsedText(now: Date) -> String? {
        guard let startedAt else {
            return nil
        }
        let end: Date
        if isFinished && !isMain {
            guard let endedAt else {
                return nil
            }
            end = endedAt
        } else {
            end = now
        }
        let seconds = max(0, end.timeIntervalSince(startedAt))
        return "\(Int(seconds / 60))分"
    }

    /// いまの作業の1行（6.2）。
    ///
    /// `running` で `lastActivityAt` から5分以上たっていれば、代わりに「動きなし N分」を返す。
    /// 出すものがなければ nil。
    func activityText(now: Date) -> String? {
        if status == "running", let lastActivityAt {
            let seconds = now.timeIntervalSince(lastActivityAt)
            if seconds >= 5 * 60 {
                return "動きなし \(Int(seconds / 60))分"
            }
        }
        return activity
    }

    private static func string(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> String? {
        let text: String? = try? container.decodeIfPresent(String.self, forKey: key)
        guard let text, !text.isEmpty else {
            return nil
        }
        return text
    }

    private static func int(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> Int? {
        let number: Int? = try? container.decodeIfPresent(Int.self, forKey: key)
        return number
    }

    private static func date(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> Date? {
        guard let text = string(container, key) else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    private static func model(_ container: KeyedDecodingContainer<CodingKeys>) -> ModelInfo? {
        guard let fields = try? container.nestedContainer(keyedBy: ModelKeys.self, forKey: .model) else {
            return nil
        }
        return ModelInfo(
            provider: optionalString(fields, .provider),
            model: optionalString(fields, .model),
            name: optionalString(fields, .name),
            effort: optionalString(fields, .effort)
        )
    }

    private static func optionalString(
        _ container: KeyedDecodingContainer<ModelKeys>,
        _ key: ModelKeys
    ) -> String? {
        let text: String? = try? container.decodeIfPresent(String.self, forKey: key)
        guard let text, !text.isEmpty else {
            return nil
        }
        return text
    }

    private static func operations(
        _ container: KeyedDecodingContainer<CodingKeys>
    ) -> [OrchestrationOperation] {
        let operations: [OrchestrationOperation]? = try? container.decodeIfPresent(
            [OrchestrationOperation].self,
            forKey: .operations
        )
        return operations ?? []
    }

    private static func finish(
        _ container: KeyedDecodingContainer<CodingKeys>
    ) -> OrchestrationFinish? {
        let finish: OrchestrationFinish? = try? container.decodeIfPresent(
            OrchestrationFinish.self,
            forKey: .finish
        )
        return finish
    }
}

/// 5.2 の `operations[]` の1件。
nonisolated struct OrchestrationOperation: Decodable, Equatable, Sendable {
    /// 操作の名前（5.2）。
    var name: String
    /// 対象（5.2）。
    var target: String
    /// 状態（5.2）。
    var status: String

    init(name: String = "", target: String = "", status: String = "") {
        self.name = name
        self.target = target
        self.status = status
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case target
        case status
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        target = (try? container.decodeIfPresent(String.self, forKey: .target)) ?? ""
        status = (try? container.decodeIfPresent(String.self, forKey: .status)) ?? ""
    }
}

/// 5.2 の `finish`。終了報告。
nonisolated struct OrchestrationFinish: Decodable, Equatable, Sendable {
    /// 要約（5.2）。
    var summary: String
    /// 変更したファイル（5.2）。
    var changedFiles: [String]
    /// テスト（5.2）。
    var tests: [String]
    /// 支障（5.2）。
    var blockers: [String]

    init(
        summary: String = "",
        changedFiles: [String] = [],
        tests: [String] = [],
        blockers: [String] = []
    ) {
        self.summary = summary
        self.changedFiles = changedFiles
        self.tests = tests
        self.blockers = blockers
    }

    private enum CodingKeys: String, CodingKey {
        case summary
        case changedFiles
        case tests
        case blockers
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        summary = (try? container.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        changedFiles = (try? container.decodeIfPresent([String].self, forKey: .changedFiles)) ?? []
        tests = (try? container.decodeIfPresent([String].self, forKey: .tests)) ?? []
        blockers = (try? container.decodeIfPresent([String].self, forKey: .blockers)) ?? []
    }
}

/// カードに出す、組み立て済みの文（6.2）。画面は文言を組み立てない。
nonisolated struct OrchestrationCardText: Equatable, Sendable {
    /// 状態の語（6.2 の表）。
    var status: String
    /// 経過。出さないときは nil（6.2）。
    var elapsed: String?
    /// いまの作業の1行。`running` で5分以上動きがなければ「動きなし N分」（6.2）。
    var activity: String?
}

/// 画面に出すカード1枚（6.2）。
nonisolated struct OrchestrationCard: Identifiable, Equatable, Sendable {
    /// カードの中身。
    var agent: OrchestrationAgent
    /// 字下げの段。動いている子だけ `depth` から決める（6.2）。
    var indent: Int

    var id: String {
        agent.id
    }
}

/// 画面に出す並びと分け方（6.2）。
nonisolated struct OrchestrationLayout: Equatable, Sendable {
    /// メインのカード。
    var main: OrchestrationCard?
    /// 動いている子のカード。`order` の順（6.2）。
    var running: [OrchestrationCard]
    /// 終わった子のカード。`order` の順（6.2）。
    var finished: [OrchestrationCard]
    /// 終わった子のうち、失敗した数（6.2）。
    var finishedFailures: Int
}

/// 反映したオーケストレーションの全体（6.3）。
///
/// 1回の `update` は `applying` で1つの値にしてから置き換える。途中の状態を画面に出さないため。
nonisolated struct OrchestrationAgents: Equatable, Sendable {
    /// ID ごとの中身（6.3）。
    private(set) var agents: [String: OrchestrationAgent]
    /// 表示する順の ID（5.2）。
    private(set) var order: [String]
    /// 親の状態を読み終えたか（5.2）。
    private(set) var loaded: Bool
    /// 出しきれなかった子の数（5.2）。
    private(set) var hidden: Int

    init() {
        agents = [:]
        order = []
        loaded = false
        hidden = 0
    }

    /// 1回の `update` を反映した、新しい全体を返す（6.3）。
    ///
    /// `agents` を ID ごとに置き換え、`order`、`loaded`、`hidden` を置き換え、
    /// `order` にない子を捨てる。
    func applying(_ update: OrchestrationUpdate) -> OrchestrationAgents {
        var next = self
        for agent in update.agents {
            next.agents[agent.id] = agent
        }
        next.order = update.order
        next.loaded = update.loaded
        next.hidden = update.hidden
        let shown = Set(update.order)
        next.agents = next.agents.filter { shown.contains($0.key) }
        return next
    }

    /// `order` の順に、画面に出す形へ分ける（6.2）。
    var layout: OrchestrationLayout {
        var main: OrchestrationCard?
        var running: [OrchestrationCard] = []
        var finished: [OrchestrationCard] = []
        var failures = 0
        for id in order {
            guard let agent = agents[id] else {
                continue
            }
            if agent.isMain {
                main = OrchestrationCard(agent: agent, indent: 0)
            } else if agent.isFinished {
                finished.append(OrchestrationCard(agent: agent, indent: 0))
                if agent.status == "failed" {
                    failures += 1
                }
            } else {
                running.append(OrchestrationCard(agent: agent, indent: Self.indent(for: agent.depth)))
            }
        }
        return OrchestrationLayout(
            main: main,
            running: running,
            finished: finished,
            finishedFailures: failures
        )
    }

    /// 動いている子の字下げの段（6.2）。1は0段、2で1段、3段まで。
    private static func indent(for depth: Int) -> Int {
        min(max(depth - 1, 0), 3)
    }
}
