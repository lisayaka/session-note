import Foundation
import Testing
@testable import SessionNoteDropZone

final class NoteStoreTests {
    private let fm = FileManager.default
    private let home: URL
    private let store: NoteStore

    init() throws {
        home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        store = NoteStore(home: home)
    }

    deinit {
        try? fm.removeItem(at: home)
    }

    private func create(_ topic: String) throws -> (String, URL) {
        try store.create(topic: topic)
        let id = try #require(try store.snapshot().active)
        return (id, try store.currentFile(expectedID: id))
    }

    @Test func testChooseCreateSwitchStop() throws {
        let folder = home.appendingPathComponent("学习笔记")
        try store.setDirectory(folder)
        let (first, a) = try create("英语")
        let (second, b) = try create("英语")
        #expect(fm.fileExists(atPath: folder.appendingPathComponent(a.lastPathComponent).path))
        #expect(b.lastPathComponent == a.deletingPathExtension().lastPathComponent + "-2.md")
        #expect(throws: (any Error).self) { try store.append("过期投放", expectedID: first) }
        #expect(throws: (any Error).self) { try store.stop(expectedID: first) }
        _ = try store.append("第二本", expectedID: second)
        try store.activate(id: first)
        _ = try store.append("第一本", expectedID: first)
        try store.stop(expectedID: first)
        #expect(try store.snapshot().active == nil)
        #expect(throws: (any Error).self) { try store.append("已停止", expectedID: first) }
        let one = try String(contentsOf: a, encoding: .utf8)
        let two = try String(contentsOf: b, encoding: .utf8)
        #expect(one.contains("第一本"))
        #expect(!one.contains("第二本"))
        #expect(two.contains("第二本"))
        #expect(!two.contains("第一本"))
        #expect(!(one + two).contains("过期投放"))
    }

    @Test func testVerbatimDeduplicationAndExternalEdit() throws {
        let (id, url) = try create("问候/聊天")
        let raw = " \n\tHi!\r\n````\n~~~\n```\n "
        #expect(throws: (any Error).self) { try store.append("   \n", expectedID: id) }
        let first = try store.append(raw, expectedID: id)
        #expect(!first.contains("修改"))
        let saved = try String(contentsOf: url, encoding: .utf8)
        #expect(saved.contains("\n\n" + raw + "\n<!-- session-note:entry end"))
        let again = try store.append(raw.trimmingCharacters(in: .whitespacesAndNewlines), expectedID: id)
        #expect(again.contains("重复"))
        #expect(try String(contentsOf: url, encoding: .utf8) == saved)
        let manual = saved.replacingOccurrences(of: "## 核心结论", with: "## 核心结论\n手动修改")
        try manual.write(to: url, atomically: true, encoding: .utf8)
        let notice = try store.append("新内容", expectedID: id)
        #expect(notice.contains("自动保存"))
        let updated = try String(contentsOf: url, encoding: .utf8)
        #expect(updated.contains("手动修改"))
        #expect(updated.contains("新内容"))
        #expect(updated.contains(raw))
    }

    @Test @MainActor func testFollowsSavedStateAcrossReplacements() async throws {
        let (id, _) = try create("当前页")
        var displayed = ""
        let watcher = try store.observeState {
            do {
                guard let active = try self.store.snapshot().active else { displayed = "已停止"; return }
                displayed = try self.store.latestExcerpt(expectedID: active) ?? "空白"
            } catch {
                Issue.record(error)
            }
        }
        defer { watcher.cancel() }
        func waitFor(_ value: String) async throws {
            for _ in 0..<100 {
                if displayed == value { return }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            #expect(displayed == value)
        }
        _ = try store.append("原样\n保留", expectedID: id)
        try await waitFor("原样\n保留")
        let (next, _) = try create("另一本")
        try await waitFor("空白")
        try store.stop(expectedID: next)
        try await waitFor("已停止")
    }

    @Test func testLatestExcerpt() throws {
        let (id, file) = try create("原文预览")
        #expect(try store.latestExcerpt(expectedID: id) == nil)
        _ = try store.append("上一条", expectedID: id)
        let raw = "  第一行\r\n<!-- session-note:entry start id=e1 source=chat -->\n"
            + "### 10:00:00 · chat\n\n嵌套原文\n<!-- session-note:entry end id=e1 -->\n\t最后一行  \n\n"
        _ = try store.append(raw, expectedID: id)
        let saved = try String(contentsOf: file, encoding: .utf8)
        try (saved + "\n手写补充\n").write(to: file, atomically: true, encoding: .utf8)
        #expect(try store.latestExcerpt(expectedID: id) == raw)
        try store.stop(expectedID: id)
        #expect(throws: (any Error).self) { try store.latestExcerpt(expectedID: id) }
    }

    @Test func testRejectReplacedLinkedAndMissingFiles() throws {
        let (id, file) = try create("旅行")
        let external = home.appendingPathComponent("外部.md")
        try fm.moveItem(at: file, to: external)
        let before = try Data(contentsOf: external)
        #expect(throws: (any Error).self) { try store.append("丢失", expectedID: id) }
        #expect(!fm.fileExists(atPath: file.path))
        try fm.createSymbolicLink(at: file, withDestinationURL: external)
        #expect(try store.snapshot().active == nil)
        #expect(throws: (any Error).self) { try store.latestExcerpt(expectedID: id) }
        #expect(throws: (any Error).self) { try store.append("符号链接", expectedID: id) }
        #expect(throws: (any Error).self) { try store.activate(id: id) }
        try fm.removeItem(at: file)
        try fm.linkItem(at: external, to: file)
        #expect(throws: (any Error).self) { try store.append("硬链接", expectedID: id) }
        #expect(try Data(contentsOf: external) == before)
        try fm.removeItem(at: file)
        try Data("其他文件".utf8).write(to: file)
        #expect(throws: (any Error).self) { try store.append("内容不匹配", expectedID: id) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "其他文件")
    }

    @Test func testRejectDirectorySymlinkAndTraversal() throws {
        let root = home.appendingPathComponent("允许")
        let outside = home.appendingPathComponent("允许外")
        try store.setDirectory(root)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: root.appendingPathComponent("链接"), withDestinationURL: outside)
        let config = home.appendingPathComponent(".config/session-note/config.json")
        for path in ["链接/新目录", "../允许外", outside.path] {
            let target = path.hasPrefix("/") ? path : root.path + "/" + path
            let data = try JSONSerialization.data(withJSONObject: ["allowed_roots": [root.path],
                                                                   "default_notes_dir": target])
            try data.write(to: config)
            #expect(throws: (any Error).self) { try store.create(topic: "越界") }
            #expect(try fm.contentsOfDirectory(atPath: outside.path) == [])
        }
    }

    @Test func testConcurrentAppends() throws {
        let (id, file) = try create("并发")
        DispatchQueue.concurrentPerform(iterations: 8) { index in
            do {
                _ = try store.append("多行内容-\(index)", expectedID: id)
            } catch {
                Issue.record("\(error.localizedDescription)")
            }
        }
        let text = try String(contentsOf: file, encoding: .utf8)
        for index in 0..<8 {
            #expect(text.components(separatedBy: "多行内容-\(index)").count == 2)
        }
    }
}

extension NoteStoreTests {
    private func cli(_ args: String...) throws -> [String: Any] {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        child.arguments = ["python3", "-I", project.appendingPathComponent("scripts/session_note.py").path]
            + args + ["--json"]
        child.environment = ["HOME": home.path, "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin"]
        let pipe = Pipe()
        child.standardOutput = pipe
        try child.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        child.waitUntilExit()
        try #require(child.terminationStatus == 0)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func testPythonInterop() throws {
        let (a, file) = try create("原生笔记")
        _ = try store.append("例句", expectedID: a)
        let result = try cli("append", "--text", "  例句")
        #expect(result["status"] as? String == "duplicate_skipped")
        #expect(result["warning"] == nil)
        _ = try cli("init", "--topic", "AI 笔记")
        let b = try #require(try store.snapshot().active)
        #expect(a != b)
        _ = try cli("append", "--text", "例句B", "--source", "hook", "--turn-id", "turn-b")
        #expect(try store.latestExcerpt(expectedID: b) == "例句B")
        let message = try store.append("例句B", expectedID: b)
        #expect(message == "已跳过重复摘录")
        _ = try store.append("原生摘录B", expectedID: b)
        let active = try cli("status")
        #expect(active["last_hook_turn_id"] as? String == "turn-b")
        #expect(active["entry_count"] as? Int == 2)
        #expect(active["warning"] == nil)
        _ = try cli("switch", a)
        #expect(throws: (any Error).self) { try store.append("过期拖拽", expectedID: b) }
        try store.stop(expectedID: a)
        let latest = try cli("resume")
        #expect(latest["target_file"] as? String == file.path)
        #expect(latest["status"] as? String == "closed")
        #expect(try store.snapshot().active == nil)
    }
}
