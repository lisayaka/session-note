import Foundation

// 使用与悬浮窗相同的投放接收路径，只在独立临时目录自检。
func checkBundle() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let store = NoteStore(home: root)
    try store.setDirectory(root.appendingPathComponent("我的笔记"))
    try store.create(topic: "周末旅行")
    guard let id = try store.snapshot().active else { throw CocoaError(.fileReadCorruptFile) }
    let sample = "多行原文\n```swift\nlet n = 3\n```"
    let provider = NSItemProvider(object: sample as NSString)
    let done = DispatchSemaphore(value: 0)
    guard receiveText([provider], store: store, target: id, completion: { result in
        if case .success = result { done.signal() }
    }), done.wait(timeout: .now() + 5) == .success else { throw CocoaError(.fileWriteUnknown) }
    let file = try store.currentFile(expectedID: id)
    let content = try String(contentsOf: file, encoding: .utf8)
    guard content.contains(sample), content.contains("source=dropzone") else {
        throw CocoaError(.fileReadCorruptFile)
    }
    try store.stop(expectedID: id)
    guard try store.snapshot().active == nil else { throw CocoaError(.fileReadCorruptFile) }
    print("通过：原生目录选择、建档、NSItemProvider 多行投放、内容回读、停止。")
}
