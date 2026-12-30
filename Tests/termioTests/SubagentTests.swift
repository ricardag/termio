import XCTest

@testable import termio

final class SubagentTests: XCTestCase {
    /// The three endings a record can show, and the order the list puts them in.
    func testReadsEachSubagentsStateFromItsRecord() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("subagents-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("conversation/subagents", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ id: String, lastLine: String) throws {
            try Data(#"{"agentType":"Explore","description":"\#(id)"}"#.utf8)
                .write(to: folder.appendingPathComponent("\(id).meta.json"))
            try Data((lastLine + "\n").utf8).write(to: folder.appendingPathComponent("\(id).jsonl"))
        }
        try write("agent-done", lastLine: #"{"type":"assistant","message":{"stop_reason":"end_turn"}}"#)
        try write("agent-busy", lastLine: #"{"type":"assistant","message":{"stop_reason":"tool_use"}}"#)
        try write("agent-cut", lastLine: #"{"type":"user","message":{"content":"[Request interrupted by user]"}}"#)

        let found = Subagent.load(transcriptPath: root.appendingPathComponent("conversation.jsonl").path)

        XCTAssertEqual(found.first?.id, "agent-busy")
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0.state) }),
                       ["agent-done": .finished, "agent-busy": .running, "agent-cut": .stopped])
    }

    func testReadsGrokAndCodexSubagents() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("subagents-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ path: String, _ text: String) throws {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Data((text + "\n").utf8).write(to: file)
        }
        try write("grok/conversation/subagents/one/meta.json", #"{"description":"Review","status":"completed"}"#)

        let parent = "01a28fe2-b3e2-7e02-9ef9-559000000000"
        let child = #"{"type":"session_meta","payload":{"source":{"subagent":{"thread_spawn":{"parent_thread_id":"\#(parent)","agent_path":"/root/checks"}}}}}"#
        try write("codex/2026/12/30/rollout-b.jsonl",
                  child + "\n" + #"{"type":"event_msg","payload":{"type":"task_complete"}}"#)

        let grok = Subagent.load(transcriptPath: root.appendingPathComponent("grok/conversation/chat_history.jsonl").path)
        let codex = Subagent.load(transcriptPath: root
            .appendingPathComponent("codex/2026/12/30/rollout-2026-12-30T10-00-00-\(parent).jsonl").path)

        XCTAssertEqual(grok.map(\.title), ["Review"])
        XCTAssertEqual(grok.map(\.state), [.finished])
        XCTAssertEqual(codex.map(\.title), ["checks"])
        XCTAssertEqual(codex.map(\.state), [.finished])
    }
}
