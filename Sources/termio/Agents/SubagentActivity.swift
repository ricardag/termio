import SwiftUI

/// One subagent a conversation spawned, read from what the agent writes to disk:
/// - Claude Code: `<transcript>/subagents/agent-<id>.meta.json` and its own `.jsonl`.
/// - Grok: `subagents/<id>/meta.json` beside the transcript, which carries a status.
/// - Codex: a rollout of its own, whose first line names the parent thread.
struct Subagent: Identifiable, Equatable, Sendable {
    enum State: Sendable {
        case running, finished, stopped
    }

    var id: String
    var title: String
    var kind: String
    var model: String?
    var state: State
    var lastActivity: Date

    /// A record this quiet with no ending written is taken as abandoned, not running.
    private static let silenceLimit: TimeInterval = 10 * 60
    /// Older agents belong to an earlier stretch of the conversation and are not listed.
    private static let relevance: TimeInterval = 2 * 60 * 60

    private struct Record: Decodable {
        var agentType: String?
        var description: String?
        var model: String?
        var finished: Bool?
    }

    /// The conversation's recent subagents, running ones first, then newest first.
    /// Empty for an agent that records none of these.
    static func load(transcriptPath: String, now: Date = Date()) -> [Subagent] {
        let transcript = URL(fileURLWithPath: transcriptPath)
        let found: [Subagent]
        if transcript.lastPathComponent.hasPrefix("rollout-") {
            found = codex(parent: transcript, now: now)
        } else if transcript.lastPathComponent == "chat_history.jsonl" {
            found = grok(folder: transcript.deletingLastPathComponent().appendingPathComponent("subagents"), now: now)
        } else {
            found = claude(folder: transcript.deletingPathExtension().appendingPathComponent("subagents"), now: now)
        }
        return found.sorted { left, right in
            if (left.state == .running) != (right.state == .running) { return left.state == .running }
            return left.lastActivity > right.lastActivity
        }
    }

    private static func claude(folder: URL, now: Date) -> [Subagent] {
        contents(of: folder).compactMap { file -> Subagent? in
            guard file.lastPathComponent.hasSuffix(".meta.json") else { return nil }
            let id = String(file.lastPathComponent.dropLast(".meta.json".count))
            let log = folder.appendingPathComponent("\(id).jsonl")
            guard let lastActivity = recentActivity(of: log, now: now),
                  let data = try? Data(contentsOf: file),
                  let record = try? JSONDecoder().decode(Record.self, from: data) else { return nil }
            let state: State = record.finished == true
                ? .finished : claudeEnding(of: log) ?? unended(lastActivity, now: now)
            return Subagent(id: id, title: record.description ?? id, kind: record.agentType ?? "",
                            model: record.model, state: state, lastActivity: lastActivity)
        }
    }

    private static func grok(folder: URL, now: Date) -> [Subagent] {
        contents(of: folder).compactMap { directory -> Subagent? in
            let file = directory.appendingPathComponent("meta.json")
            guard let lastActivity = recentActivity(of: file, now: now),
                  let data = try? Data(contentsOf: file),
                  let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            let state: State
            switch record["status"] as? String {
            case "completed": state = .finished
            case "cancelled", "failed": state = .stopped
            default: state = .running
            }
            let id = directory.lastPathComponent
            return Subagent(id: id, title: record["description"] as? String ?? id,
                            kind: record["subagent_type"] as? String ?? "",
                            model: record["effective_model_id"] as? String, state: state,
                            lastActivity: lastActivity)
        }
    }

    private static func codex(parent: URL, now: Date) -> [Subagent] {
        // `rollout-<time>-<thread id>.jsonl`, filed as `sessions/<year>/<month>/<day>/`.
        let parentID = String(parent.deletingPathExtension().lastPathComponent.suffix(36)).lowercased()
        let sessions = parent.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        // A rollout stays in the folder of the day it began, so the last few days are read.
        let days = contents(of: sessions)
            .flatMap(contents(of:)).flatMap(contents(of:))
            .sorted { $0.path > $1.path }
            .prefix(7)
        return days.flatMap(contents(of:)).compactMap { log -> Subagent? in
            guard let lastActivity = recentActivity(of: log, now: now),
                  let head = firstLine(of: log),
                  let entry = try? JSONSerialization.jsonObject(with: head) as? [String: Any],
                  let meta = entry["payload"] as? [String: Any],
                  let source = meta["source"] as? [String: Any],
                  let subagent = source["subagent"] as? [String: Any],
                  let spawn = subagent["thread_spawn"] as? [String: Any],
                  (spawn["parent_thread_id"] as? String)?.lowercased() == parentID else { return nil }
            let path = spawn["agent_path"] as? String
            return Subagent(id: log.lastPathComponent,
                            title: path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? log.lastPathComponent,
                            kind: spawn["agent_nickname"] as? String ?? "", model: nil,
                            state: codexEnding(of: log) ?? unended(lastActivity, now: now),
                            lastActivity: lastActivity)
        }
    }

    private static func contents(of folder: URL) -> [URL] {
        // A missing folder is the normal case: nothing has been spawned.
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    private static func recentActivity(of file: URL, now: Date) -> Date? {
        guard let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              now.timeIntervalSince(date) < relevance else { return nil }
        return date
    }

    private static func unended(_ lastActivity: Date, now: Date) -> State {
        now.timeIntervalSince(lastActivity) < silenceLimit ? .running : .stopped
    }

    private static func firstLine(of file: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        // Codex's opening record carries its instructions, tens of kilobytes of them.
        guard let head = try? handle.read(upToCount: 262_144) else { return nil }
        return head.split(separator: UInt8(ascii: "\n"), maxSplits: 1).first.map { Data($0) }
    }

    /// The log's last records, newest first. Only the tail: a log grows to megabytes.
    private static func lastEntries(of log: URL) -> [[String: Any]] {
        guard let handle = try? FileHandle(forReadingFrom: log) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(),
              (try? handle.seek(toOffset: size > 65_536 ? size - 65_536 : 0)) != nil,
              let tail = try? handle.readToEnd() else { return [] }
        return tail.split(separator: UInt8(ascii: "\n")).reversed()
            .compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    private static func codexEnding(of log: URL) -> State? {
        for entry in lastEntries(of: log) where entry["type"] as? String == "event_msg" {
            switch (entry["payload"] as? [String: Any])?["type"] as? String {
            case "task_complete": return .finished
            case "turn_aborted": return .stopped
            case "task_started": return nil
            default: continue
            }
        }
        return nil
    }

    /// How a Claude subagent's own log says it ended, or nil while it has not.
    private static func claudeEnding(of log: URL) -> State? {
        for entry in lastEntries(of: log) {
            guard let type = entry["type"] as? String, type == "assistant" || type == "user",
                  let message = entry["message"] as? [String: Any] else { continue }
            if type == "assistant" { return message["stop_reason"] as? String == "end_turn" ? .finished : nil }
            return String(describing: message["content"] ?? "").contains("[Request interrupted") ? .stopped : nil
        }
        return nil
    }
}

/// The pane header's count of the conversation's subagents, opening the list of them.
struct SubagentBadge: View {
    let sessionID: Session.ID
    @EnvironmentObject var store: TermioStore
    @State private var subagents: [Subagent] = []
    @State private var isListShown = false

    private var transcriptPath: String? { store.transcriptPaths[sessionID] }

    var body: some View {
        // A stack rather than a bare condition, so the reading task runs while there is nothing to show.
        HStack(spacing: 0) {
            if !subagents.isEmpty { badge }
        }
        .task(id: transcriptPath) {
            subagents = []
            guard let transcriptPath else {
                // Not every agent's hook carries the path; the store can find it on disk.
                if let found = store.resolveTranscriptPath(for: sessionID) {
                    store.transcriptPaths[sessionID] = found
                }
                return
            }
            while !Task.isCancelled {
                let found = await Task.detached { Subagent.load(transcriptPath: transcriptPath) }.value
                if found != subagents { subagents = found }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var badge: some View {
        let running = subagents.filter { $0.state == .running }.count
        let finished = subagents.filter { $0.state == .finished }.count
        return Button { isListShown.toggle() } label: {
            HStack(spacing: 5) {
                Text(localized("Agents"))
                if running > 0 {
                    Label("\(running)", systemImage: "circle.dotted").foregroundStyle(.blue)
                }
                if finished > 0 {
                    Label("\(finished)", systemImage: "checkmark").foregroundStyle(.green)
                }
            }
            .labelStyle(.titleAndIcon)
            .font(.system(size: 11, weight: .bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.14), in: Rectangle())
            .fixedSize()
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isListShown, arrowEdge: .bottom) { list }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(subagents) { subagent in
                    HStack(alignment: .top, spacing: 8) {
                        mark(for: subagent.state).frame(width: 14)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(subagent.title).font(.system(size: 13, weight: .medium)).lineLimit(2)
                            Text([stateName(subagent.state), subagent.kind, subagent.model]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(12)
        }
        .frame(width: 360)
        .frame(maxHeight: 340)
    }

    @ViewBuilder
    private func mark(for state: Subagent.State) -> some View {
        switch state {
        case .running: ProgressView().controlSize(.small).scaleEffect(0.7)
        case .finished: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .stopped: Image(systemName: "stop.circle").foregroundStyle(.secondary)
        }
    }

    private func stateName(_ state: Subagent.State) -> String {
        switch state {
        case .running: localized("Running")
        case .finished: localized("Finished")
        case .stopped: localized("Stopped")
        }
    }
}
