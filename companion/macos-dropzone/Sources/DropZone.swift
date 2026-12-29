import AppKit
import SwiftUI
import UniformTypeIdentifiers

private let textTypes: [UTType] = [.utf8PlainText, .plainText]

// 在接收时绑定目标，异步解码期间如果切换了笔记，存储层会拒绝写入。
@discardableResult
func receiveText(_ providers: [NSItemProvider], store: NoteStore, target: String,
                 completion: @escaping (Result<String, Error>) -> Void) -> Bool {
    guard let provider = providers.first(where: { candidate in
              textTypes.contains { candidate.hasItemConformingToTypeIdentifier($0.identifier) }
          }),
          let type = textTypes.first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) })
    else { return false }
    provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
        completion(Result {
            if let error { throw error }
            guard let data, let text = String(data: data, encoding: .utf8) else {
                throw NSError(domain: "SessionNote", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "无法读取这段文字。请复制后点击「粘贴」。"
                ])
            }
            return try store.append(text, expectedID: target)
        })
    }
    return true
}

final class FloatingPanel: NSPanel {
    var pasteText: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isKeyWindow && event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
            && event.charactersIgnoringModifiers?.lowercased() == "v" {
            pasteText?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@main
final class DropZone: NSObject, NSApplicationDelegate, NSMenuDelegate, ObservableObject {
    let store = NoteStore()
    private var panel: FloatingPanel!
    private var statusItem: NSStatusItem!
    @Published private(set) var target: String?
    @Published private(set) var topic = "尚未选择笔记"
    @Published private(set) var feedback = ""
    @Published private(set) var excerpt: String?
    private var changes: DispatchSourceFileSystemObject?
    private var dismiss: DispatchWorkItem?

    static func main() {
        if CommandLine.arguments.dropFirst().first == "--self-test" {
            do { try checkBundle() }
            catch {
                FileHandle.standardError.write(Data("自检未通过。\(error.localizedDescription)\n".utf8))
                exit(1)
            }
            return
        }
        let app = NSApplication.shared
        let delegate = DropZone()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "note.text.badge.plus",
                                         accessibilityDescription: "会话笔记")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let frame = NSRect(x: screen.maxX - 328, y: screen.midY - 88, width: 310, height: 176)
        panel = FloatingPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.pasteText = { [weak self] in self?.paste() }
        panel.contentView = NSHostingView(rootView: PanelContent(model: self))
        do {
            changes = try store.observeState { [weak self] in self?.refresh() }
        } catch {
            alert("无法自动跟随笔记变化，请移入悬浮窗刷新。\(error.localizedDescription)")
        }
        refresh()
        panel.orderFrontRegardless()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        refresh()
        panel.orderFrontRegardless()
        return true
    }

    func refresh() {
        do {
            let state = try store.snapshot()
            if target != state.active { feedback = "" }
            target = state.active
            topic = state.notes.first { $0.id == state.active }?.topic ?? "从菜单新建或切换笔记"
            excerpt = try target.flatMap { try store.latestExcerpt(expectedID: $0) }
        } catch {
            target = nil
            excerpt = nil
            feedback = ""
            topic = error.localizedDescription
        }
        statusItem.button?.toolTip = topic
    }

    private func alert(_ message: String) {
        let dialog = NSAlert()
        dialog.messageText = "会话笔记"
        dialog.informativeText = message
        dialog.window.level = .floating
        dialog.runModal()
    }

    private func finish(_ result: Result<String, Error>) {
        refresh()
        dismiss?.cancel()
        switch result {
        case .failure(let error): feedback = ""; alert(error.localizedDescription)
        case .success(let message):
            if message.count > 30 { feedback = ""; alert(message); return }
            feedback = message
            let action = DispatchWorkItem { [weak self] in self?.feedback = "" }
            dismiss = action
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: action)
        }
    }

    private func destination() -> String? {
        let previous = target
        refresh()
        guard let target else {
            alert("已停止或笔记不可用，未写入。请从菜单新建或切换笔记。")
            return nil
        }
        if let previous, previous != target {
            alert("已切换到《\(topic)》，请核对后重新投放。")
            return nil
        }
        return target
    }

    func drop(_ providers: [NSItemProvider], enteredOn: String?) -> Bool {
        guard let id = destination() else { return false }
        if let enteredOn, enteredOn != id {
            alert("拖动期间已切换笔记，未写入，请确认笔记名后再拖入。")
            return false
        }
        let accepted = receiveText(providers, store: store, target: id) { result in
            DispatchQueue.main.async { self.finish(result) }
        }
        if !accepted { alert("请拖入纯文本，或复制后点击「粘贴」。") }
        return accepted
    }

    @objc func paste() {
        guard let id = destination() else { return }
        guard let text = NSPasteboard.general.string(forType: .string) else {
            alert("没有可粘贴的文字。")
            return
        }
        finish(Result { try store.append(text, expectedID: id) })
    }

    func showMenu() {
        statusItem.menu?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ action: Selector?, id: String? = nil) -> NSMenuItem {
            let option = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            option.target = self
            option.representedObject = id
            return option
        }
        _ = item("新建笔记…", #selector(newNote))
        _ = item("选择默认笔记目录…", #selector(selectDirectory))
        do {
            let state = try store.snapshot()
            if let active = state.active {
                _ = item("打开当前笔记", #selector(openNote), id: active)
                _ = item("停止记录", #selector(stop), id: active)
            }
            if !state.notes.isEmpty {
                let list = NSMenu()
                item("切换笔记", nil).submenu = list
                let byTopic = Dictionary(grouping: state.notes, by: { $0.topic })
                for row in state.notes {
                    var name = String(row.topic.prefix(35))
                    if byTopic[row.topic]!.count > 1 || row.topic.count > 35 {
                        name += " · " + row.id.dropFirst(5)
                    }
                    let option = list.addItem(withTitle: name, action: #selector(activate), keyEquivalent: "")
                    option.target = self
                    option.representedObject = row.id
                    option.toolTip = row.id
                    if row.id == state.active { option.state = .on }
                }
            }
        } catch {
            _ = item(error.localizedDescription, nil)
        }
        menu.addItem(.separator())
        _ = item("退出悬浮窗", #selector(quit))
    }

    private func change(_ body: () throws -> Void) {
        do { try body() } catch { alert(error.localizedDescription) }
        feedback = ""
        refresh()
    }

    @objc private func newNote() {
        let dialog = NSAlert()
        dialog.messageText = "新建会话笔记"
        dialog.informativeText = "新建后会切换到这本笔记。"
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 256, height: 24))
        name.placeholderString = "例如：周末旅行"
        dialog.accessoryView = name
        dialog.addButton(withTitle: "创建")
        dialog.addButton(withTitle: "取消")
        dialog.window.initialFirstResponder = name
        NSApp.activate(ignoringOtherApps: true)
        if dialog.runModal() == .alertFirstButtonReturn {
            change { try store.create(topic: name.stringValue) }
        }
    }

    @objc private func selectDirectory() {
        let dialog = NSOpenPanel()
        dialog.canChooseFiles = false
        dialog.canChooseDirectories = true
        dialog.canCreateDirectories = true
        dialog.message = "允许在此目录保存新笔记。已有笔记保留在原处。"
        dialog.prompt = "设为默认目录"
        NSApp.activate(ignoringOtherApps: true)
        if dialog.runModal() == .OK, let url = dialog.url {
            change { try store.setDirectory(url) }
        }
    }

    @objc private func activate(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        change { try store.activate(id: id) }
    }

    @objc private func stop(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        change { try store.stop(expectedID: id) }
    }

    @objc private func openNote(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        openFile(id)
    }

    func openFile(_ id: String) {
        change {
            let url = try store.currentFile(expectedID: id)
            if !NSWorkspace.shared.open(url) { alert("无法打开笔记，请为 Markdown 文件选择编辑器。") }
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

struct PanelContent: View {
    @ObservedObject var model: DropZone
    @State private var receiving = false
    @State private var hovering = false
    @State private var enteredOn: String?
    private var recording: Bool { model.target != nil }
    private var tint: Color { recording ? .mint : .orange }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: receiving ? "arrow.down.doc.fill" : "note.text")
                    .foregroundStyle(tint).scaleEffect(receiving ? 1.18 : 1)
                Text(model.topic).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if let id = model.target {
                    Button { model.openFile(id) } label: { Image(systemName: "arrow.up.forward.square") }
                        .buttonStyle(.plain).help("在默认应用打开当前笔记").accessibilityLabel("打开当前笔记")
                }
                Button(action: model.showMenu) { Image(systemName: "ellipsis.circle").font(.title3) }
                    .buttonStyle(.plain).help("管理会话笔记").accessibilityLabel("管理会话笔记")
            }
            Group {
                if let excerpt = model.excerpt {
                    ScrollView {
                        Text(verbatim: excerpt)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .id(excerpt)
                    .accessibilityLabel("最近一次保存的原文")
                } else {
                    Text(recording ? "拖入文字或点「粘贴」。保存后，最新一条原文会留在这里。" : "选择或新建一本笔记后，就能拖入文字。")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.body)
            .padding(10)
            .frame(height: 88)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
            HStack(spacing: 6) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(model.feedback.isEmpty ? (receiving && recording ? "松开即可摘录" :
                    (recording ? "记录中 · 拖入文字" : "已停止")) : model.feedback)
                    .font(.subheadline).lineLimit(1)
                Spacer(minLength: 0)
                Button("粘贴", action: model.paste).controlSize(.small)
                    .disabled(!recording)
                    .help("将剪贴板文字记入笔记（窗口聚焦时也可按 ⌘V）")
            }
        }
        .padding(.horizontal, 15).frame(width: 310, height: 176)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(tint.opacity(receiving ? 1 : (hovering ? 0.65 : 0.25)),
                                                          lineWidth: receiving ? 3 : 1))
        .animation(.easeInOut(duration: 0.16), value: receiving)
        .animation(.easeInOut(duration: 0.16), value: model.feedback)
        .onHover { inside in hovering = inside; if inside { model.refresh() } }
        .onChange(of: receiving) { if $0 { enteredOn = model.target } }
        .onDrop(of: textTypes, isTargeted: $receiving) { providers in
            model.drop(providers, enteredOn: enteredOn)
        }
    }
}
