import CryptoKit
import Darwin
import Foundation

private typealias JSON = [String: Any]
private let defaultFolder = "~/Documents/SessionNotes"
private let inactive = StoreError("记录已停止或目标已改变，请新建或切换笔记后再试。")
private let conflict = "笔记在外部发生了修改。建议在外部编辑器开启自动保存，或在手动编辑保存后再触发外部摘录。"

private struct StoreError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

private func systemError() -> StoreError {
    StoreError("无法操作笔记文件。\(String(cString: strerror(errno)))")
}

private struct Fingerprint: Equatable {
    let mtime: Int64
    let size: Int64
    let inode: ino_t
    let device: dev_t
    let mode: mode_t

    init(_ file: URL) throws {
        var s = stat()
        guard lstat(file.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1 else {
            throw StoreError("文件不存在、是链接或不是普通文件，请检查路径或切换笔记。")
        }
        mtime = Int64(s.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(s.st_mtimespec.tv_nsec)
        size = s.st_size
        inode = s.st_ino
        device = s.st_dev
        mode = s.st_mode
    }
}

private func write(_ bytes: Data, to url: URL, replacing expected: Fingerprint? = nil,
                   exclusive: Bool = false) throws {
    let temp = url.deletingLastPathComponent().appendingPathComponent(".session-note-\(UUID())")
    let fd = Darwin.open(temp.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw systemError() }
    defer { Darwin.close(fd); unlink(temp.path) }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
    try handle.write(contentsOf: bytes)
    try handle.synchronize()
    if let expected {
        guard fchmod(fd, expected.mode & 0o777) == 0 else { throw systemError() }
        guard try Fingerprint(url) == expected else {
            throw StoreError(conflict + " 本次未写入，请重新加载。")
        }
    }
    if exclusive {
        guard renamex_np(temp.path, url.path, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw CocoaError(.fileWriteFileExists) }
            throw systemError()
        }
    } else if rename(temp.path, url.path) != 0 {
        throw systemError()
    }
}

private func save(_ object: JSON, to url: URL) throws {
    let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .withoutEscapingSlashes])
    try write(data + Data([10]), to: url)
}

private func read(_ url: URL, fallback: JSON) throws -> JSON {
    var s = stat()
    if lstat(url.path, &s) != 0, errno == ENOENT { return fallback }
    _ = try Fingerprint(url)
    guard let data = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSON else {
        throw StoreError("\(url.lastPathComponent) 格式无效。")
    }
    return data
}

private struct State {
    var data: JSON
    var sessions: [String: JSON]
    var active: String? { data["active_session_id"] as? String }

    init(_ url: URL) throws {
        data = try read(url, fallback: ["active_session_id": NSNull(), "sessions": JSON()])
        guard data["active_session_id"] is NSNull || data["active_session_id"] is String,
              let rows = data["sessions"] as? [String: JSON] else {
            throw StoreError("会话状态格式无效，请检查 state.json。")
        }
        for (id, row) in rows {
            guard row["session_id"] as? String == id,
                  ["closed", "active"].contains(row["status"] as? String ?? ""),
                  (row["target_file"] as? String)?.hasPrefix("/") == true,
                  ["topic", "created_at", "updated_at"].allSatisfy({ !(row[$0] as? String ?? "").isEmpty })
            else { throw StoreError("会话记录损坏，请检查 state.json。") }
        }
        sessions = rows
    }

    func bound(_ id: String) throws -> JSON {
        guard id == active, let row = sessions[id], row["status"] as? String == "active" else {
            throw inactive
        }
        return row
    }

    mutating func select(_ id: String?) {
        if id == nil { data["last_session_id"] = active }
        for key in sessions.keys {
            sessions[key]?["status"] = key == id ? "active" : "closed"
        }
        data["active_session_id"] = id as Any? ?? NSNull()
    }

    mutating func commit(_ url: URL) throws {
        data["sessions"] = sessions
        try save(data, to: url)
    }

    mutating func record(_ id: String, file: URL, stateURL: URL) throws {
        do {
            let fileInfo = try Fingerprint(file)
            sessions[id]?["file_mtime_ns"] = fileInfo.mtime
            sessions[id]?["file_size"] = fileInfo.size
            try commit(stateURL)
        } catch {
            throw StoreError("已写入 \(file.path)，但状态保存失败，请先核对笔记再重试。")
        }
    }
}

struct NoteStore {
    private let home: URL
    private var base: URL { home.appendingPathComponent(".config/session-note") }
    private var stateURL: URL { base.appendingPathComponent("state.json") }
    private var configURL: URL { base.appendingPathComponent("config.json") }

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    // 每次会话写入都原子替换 state.json，监听父目录才能跨替换继续接收通知。
    func observeState(_ changed: @escaping () -> Void) throws -> DispatchSourceFileSystemObject {
        let fd = try locked { Darwin.open(base.path, O_EVTONLY | O_DIRECTORY | O_NOFOLLOW) }
        guard fd >= 0 else { throw systemError() }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler(handler: changed)
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
        return source
    }

    private func locked<T>(_ action: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard !isLink(base) else { throw StoreError("配置目录不能是符号链接。") }
        let fd = Darwin.open(base.appendingPathComponent("state.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw systemError() }
        defer { Darwin.close(fd) }
        // 与 Python 共用同一 inode，关闭句柄后系统释放锁。
        let end = ProcessInfo.processInfo.systemUptime + 5
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR else { throw systemError() }
            guard ProcessInfo.processInfo.systemUptime < end else {
                throw StoreError("笔记正在写入，请稍后再试。")
            }
            usleep(40_000)
        }
        return try action()
    }

    private func isLink(_ url: URL) -> Bool {
        var s = stat()
        return lstat(url.path, &s) == 0 && s.st_mode & S_IFMT == S_IFLNK
    }

    private func configuration() throws -> JSON {
        let config = try read(configURL, fallback: ["allowed_roots": [defaultFolder],
                                                    "default_notes_dir": defaultFolder])
        guard let roots = config["allowed_roots"] as? [String], !roots.isEmpty,
              roots.allSatisfy({ $0.hasPrefix("/") || $0.hasPrefix("~/") || $0 == "~" }),
              config["default_notes_dir"] == nil || config["default_notes_dir"] is String else {
            throw StoreError("请检查 config.json 中的笔记目录。")
        }
        return config
    }

    private func expanded(_ value: String) throws -> URL {
        guard !value.utf8.contains(0), !value.split(separator: "/").contains("..") else {
            throw StoreError("笔记路径无效，请重新选择目录。")
        }
        if value == "~" { return home }
        if value.hasPrefix("~/") { return home.appendingPathComponent(String(value.dropFirst(2))) }
        guard value.hasPrefix("/") else { throw StoreError("请选择完整的笔记路径。") }
        return URL(fileURLWithPath: value)
    }

    // 创建目录前可能有多层尚不存在，必须先解析最近的已存在父目录。
    private func resolved(_ url: URL) throws -> URL {
        var s = stat()
        if lstat(url.path, &s) != 0 {
            guard errno == ENOENT, url.path != "/" else { throw systemError() }
            return try resolved(url.deletingLastPathComponent()).appendingPathComponent(url.lastPathComponent)
        }
        guard let path = realpath(url.path, nil) else { throw systemError() }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path))
    }

    private func allowed(_ url: URL, config: JSON) throws -> URL {
        let path = try resolved(url)
        for root in config["allowed_roots"] as? [String] ?? [] {
            let candidate = try expanded(root)
            if isLink(candidate) { continue }
            let base = try resolved(candidate)
            if path.pathComponents.starts(with: base.pathComponents) { return path }
        }
        throw StoreError("路径不在允许的笔记目录内，请检查目录或符号链接。")
    }

    private func file(_ row: JSON) throws -> URL {
        guard let path = row["target_file"] as? String else { throw inactive }
        let url = try expanded(path)
        guard !isLink(url), url.pathExtension.lowercased() == "md" else { throw inactive }
        return try allowed(url, config: configuration())
    }

    private func matches(_ text: String, id: String) -> Bool {
        text.hasPrefix("---\nsession_id: \"\(id)\"\n") || text.hasPrefix("---\r\nsession_id: \"\(id)\"\r\n")
    }

    private func note(_ row: JSON, id: String) throws -> (URL, String, Fingerprint) {
        let url = try file(row)
        let before = try Fingerprint(url)
        let text = try String(contentsOf: url, encoding: .utf8)
        guard matches(text, id: id), text.range(of: #"(?m)^## 原始摘录\r?$"#, options: .regularExpression) != nil else {
            throw StoreError("文件与会话不匹配或缺少原始摘录区，请检查后切换笔记。")
        }
        guard try Fingerprint(url) == before else { throw StoreError(conflict) }
        return (url, text, before)
    }

    func snapshot() throws -> (active: String?, notes: [(id: String, topic: String)]) {
        guard !isLink(base) else { throw StoreError("配置目录不能是符号链接。") }
        let state = try State(stateURL)
        let notes = state.sessions.map { (id: $0.key, topic: $0.value["topic"] as? String ?? "") }
            .sorted { $0.id > $1.id }
        guard let id = state.active, let row = try? state.bound(id), let url = try? file(row),
              (try? Fingerprint(url)) != nil, let handle = try? FileHandle(forReadingFrom: url) else {
            return (nil, notes)
        }
        defer { try? handle.close() }
        let start = try handle.read(upToCount: 256) ?? Data()
        return (matches(String(decoding: start, as: UTF8.self), id: id) ? id : nil, notes)
    }

    func currentFile(expectedID: String) throws -> URL {
        try locked { try note(State(stateURL).bound(expectedID), id: expectedID).0 }
    }

    func latestExcerpt(expectedID id: String) throws -> String? {
        let text = try locked { try note(State(stateURL).bound(id), id: id).1 }
        guard let section = text.range(of: #"(?m)^## 原始摘录\r?$"#, options: .regularExpression) else { return nil }
        // 按同一个条目 ID 和边界换行配对，保留正文里的注释、空行与混合换行。
        let pattern = #"(?ms)^<!-- session-note:entry start id=([\w-]+) source=\w+ -->(\r?\n)"#
            + #"### [^\r\n]*\2\2(.*?)\2<!-- session-note:entry end id=\1 -->\r?$"#
        let range = NSRange(section.upperBound..., in: text)
        guard let match = try NSRegularExpression(pattern: pattern).matches(in: text, range: range).last else {
            return nil
        }
        return (text as NSString).substring(with: match.range(at: 3))
    }

    func activate(id: String) throws {
        try locked {
            var state = try State(stateURL)
            guard let row = state.sessions[id] else { throw inactive }
            _ = try note(row, id: id)
            state.select(id)
            try state.commit(stateURL)
        }
    }

    func stop(expectedID: String) throws {
        try locked {
            var state = try State(stateURL)
            _ = try state.bound(expectedID)
            state.select(nil)
            try state.commit(stateURL)
        }
    }

    func setDirectory(_ directory: URL) throws {
        try locked {
            guard directory.isFileURL else { throw StoreError("请选择本地笔记目录。") }
            let url = try resolved(directory)
            var config = try configuration()
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            var roots = config["allowed_roots"] as? [String] ?? []
            if !roots.contains(url.path) { roots.append(url.path) }
            config["allowed_roots"] = roots
            config["default_notes_dir"] = url.path
            try save(config, to: configURL)
        }
    }

    private func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        return formatter.string(from: date).replacingOccurrences(of: "Z", with: "+00:00")
    }

    func create(topic input: String) throws {
        let topic = input.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !topic.isEmpty, !topic.utf8.contains(0) else { throw StoreError("请填写笔记主题。") }
        try locked {
            var state = try State(stateURL)
            let config = try configuration()
            let folder = try allowed(expanded(config["default_notes_dir"] as? String ?? defaultFolder), config: config)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: configURL.path) {
                try save(config, to: configURL)
            }
            let stamp = timestamp(Date())
            let digits = stamp.prefix(19).filter(\.isNumber)
            let id = "sess_\(digits.prefix(8))_\(digits.suffix(6))_\(UUID().uuidString.prefix(8).lowercased())"
            let title = try JSONSerialization.data(withJSONObject: topic, options: [.fragmentsAllowed, .withoutEscapingSlashes])
            let text = """
            ---
            session_id: "\(id)"
            title: \(String(decoding: title, as: UTF8.self))
            created_at: "\(stamp)"
            updated_at: "\(stamp)"
            tags: ["session-note"]
            ---

            # \(topic)

            ## 核心结论

            <!-- 在这里整理要点 -->

            ## 待办与后续问题

            - [ ] 待确认事项

            ## 原始摘录

            <!-- 以下按时间顺序追加原文，请勿在末尾添加固定栏目 -->

            """
            let safe = topic.replacingOccurrences(of: #"[<>:"/\\|?*\x00-\x1f]"#, with: "-", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
            var stem = String(decoding: safe.utf8.prefix(210), as: UTF8.self)
            if stem.isEmpty { stem = "笔记" }
            var number = 1
            while true {
                let suffix = number == 1 ? "" : "-\(number)"
                let url = folder.appendingPathComponent("\(stamp.prefix(10))-\(stem)\(suffix).md")
                _ = try allowed(url, config: config)
                do {
                    try write(Data(text.utf8), to: url, exclusive: true)
                } catch CocoaError.fileWriteFileExists {
                    number += 1
                    continue
                }
                state.sessions[id] = ["session_id": id, "topic": topic, "target_file": url.path,
                                      "created_at": stamp, "updated_at": stamp, "last_hash": NSNull(),
                                      "last_appended_at": NSNull(), "last_hook_turn_id": NSNull()]
                state.select(id)
                try state.record(id, file: url, stateURL: stateURL)
                return
            }
        }
    }

    func append(_ text: String, expectedID id: String) throws -> String {
        var spaces = CharacterSet.whitespacesAndNewlines
        spaces.insert(charactersIn: "\u{1c}\u{1d}\u{1e}\u{1f}")
        spaces.remove(charactersIn: "\u{200b}")
        let body = text.trimmingCharacters(in: spaces)
        guard !body.isEmpty else { throw StoreError("没有可记录的文字。") }
        let hash = SHA256.hash(data: Data(body.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return try locked {
            var state = try State(stateURL)
            var row = try state.bound(id)
            let (url, old, before) = try note(row, id: id)
            let changed = row["file_mtime_ns"] as? Int64 != before.mtime || row["file_size"] as? Int64 != before.size
            let warning = changed ? "。" + conflict : ""
            let now = Date()
            if row["last_hash"] as? String == hash, let last = row["last_appended_at"] as? Double,
               (0..<10).contains(now.timeIntervalSince1970 - last) {
                return "已跳过重复摘录" + warning
            }
            let stamp = timestamp(now)
            let entry = UUID().uuidString.lowercased()
            let time = stamp.dropFirst(11).prefix(8)
            var updated = old.replacingOccurrences(
                of: #"\A(---\r?\nsession_id: [^\n]*\ntitle: [^\n]*\ncreated_at: [^\n]*\nupdated_at: )[^\r\n]*"#,
                with: "$1\"\(stamp)\"", options: .regularExpression)
            updated += "\n<!-- session-note:entry start id=\(entry) source=dropzone -->\n"
            updated += "### \(time) · dropzone\n\n\(text)\n<!-- session-note:entry end id=\(entry) -->\n"
            try write(Data(updated.utf8), to: url, replacing: before)
            row["updated_at"] = stamp
            row["last_hash"] = hash
            row["last_appended_at"] = now.timeIntervalSince1970
            state.sessions[id] = row
            try state.record(id, file: url, stateURL: stateURL)
            return "已记入《\(row["topic"] as? String ?? url.lastPathComponent)》" + warning
        }
    }
}
