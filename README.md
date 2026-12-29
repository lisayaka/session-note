# Session Note · 会话笔记

说 **“开启会话笔记”**，左边继续聊天，右边看同一份 Markdown。想留下某句话就说“记一下刚才那段”。装了可选 Mac 伴侣，也可以直接把选中文字拖进小窗，不用再发消息。

第一次使用可以在浏览器打开[图文指南](guide.html)，切换英语口语和周末旅行两个例子。已经装好 Skill 的用户可以直接在新对话里试用。

## 先试一本英语笔记

| 你对 AI 说 | 会发生什么 |
| --- | --- |
| 帮我开一本「英语口语」会话笔记。 | 新建笔记并优先在当前对话右侧打开。 |
| “我马上到”怎么用朋友之间的语气说？ | 正常聊天，答案不会自动记入。 |
| 把刚才的两句英文原样记下来。 | 例句放在最下面，保留换行。 |
| 把两句的语气区别整理到要点里，明天复习列为待办。 | 更新上方两栏，原文保留。 |
| 停止记录。 | 本地自动摘录暂停，笔记仍保留。 |
| 接着上次的英语口语笔记考我。 | 先读取笔记再提问。想继续写，可以说“切回英语口语并恢复记录”。 |

在能打开本地文件的 Codex 桌面对话里，开启、切换和恢复记录都会请求在右侧显示对应笔记。重复开启同一本时沿用原文件。继续聊天时可以留着右侧编辑，手动修改后先保存。窗口和编辑权限取决于宿主；普通 ChatGPT 对话不一定具有 Codex 的本机文件能力。

**没有右侧分屏时**，助手会说明原因，改用编辑器打开同一文件或提供直接打开入口。Mac 可以说“用系统文本编辑打开当前笔记”，把两个窗口并排，无需 IDE。若看到的内容没有刷新，先另存未保存的改动，再重新打开同一份文件。不要通过新建笔记来刷新画面。

默认保存在“文稿 → SessionNotes”。想换地方，直接说“把我的默认笔记目录改成文稿里的学习笔记，我允许在这里保存”。旧文件留在原处。

若只有应用内文档，笔记保存在那里，本地悬浮窗不能直接写入。纯聊天时说“导出完整笔记”，复制保存为 `.md`，换对话时再发回来。长对话请及时导出。

## 在 Mac 上拖入文字

独立 App 无需 Python 或 IDE。解压 `SessionNoteDropZone-macOS-arm64.zip`，把 `SessionNoteDropZone.app` 放进系统或个人的「应用程序」文件夹。然后说 **“开启会话笔记，带上悬浮窗”**。笔记已开时只需说“打开拖拽窗”。也可以直接双击 App。它使用同一台 Mac、同一用户的当前笔记，不需要重新配对。

本地试用包适用于 Apple 芯片、macOS 13 或更高版本，仅做了本机临时签名，未在 Apple 公证。若系统阻止运行，请使用 Skill 或自行从源码构建，保留系统安全设置。

1. 点击悬浮窗右侧的「⋯」或菜单栏笔记图标。可先「选择默认笔记目录」，再「新建笔记」。如果已经用 AI 创建过，直接确认窗口显示的名字。
2. 在聊天里选中文字，拖到显示“记录中”的小窗。部分应用无法拖出文字，这时先复制，点「粘贴」。窗口获得键盘焦点后也可按 ⌘V。没有全局快捷键，不需要辅助功能权限。
3. 松开后看小窗中间的最新原文。这是从已保存的笔记里读回的，较长内容可以滚动。右侧若未自动刷新，可点小窗的打开按钮在默认应用中查看。小窗接收来源应用提供的纯文字，不还原来源没给出的 Markdown 标记、颜色、图片或富文本样式。
4. 要换主题，先「切换笔记」。用「停止记录」暂停所有本地入口。仅「退出悬浮窗」会关闭小窗，其他入口的记录状态不变。

## 笔记长什么样

下方是一个简化示例。在编辑器中可以自由补充正文，保留开头的会话编号、三个栏目和最后的摘录区。

```markdown
---
session_id: "sess_20261229_103000_a1b2"
title: "英语口语"
created_at: "2026-12-29T10:30:00+08:00"
updated_at: "2026-12-29T10:32:00+08:00"
tags: ["session-note"]
---

# 英语口语

## 核心结论

“Almost there!” 更简短，适合朋友间发消息。

## 待办与后续问题

- [ ] 明天复习两种说法

## 原始摘录

<!-- session-note:entry start id=e1 source=chat -->
### 10:32:00 · chat

I'll be there in a minute.
Almost there!
<!-- session-note:entry end id=e1 -->
```

## 保存与隐私

- 本地工具只在本机读写，不联网、不后台读取剪贴板。AI 处理的内容仍受所用应用的数据规则影响。放在云盘同步目录的文件可能由系统另行同步。
- 一次只记录到一本。切换后先看名称，暂停后必须显式切换或新建。文件被删除、改名或移到授权范围外时会拒绝写入。
- **手动编辑后请先保存，或开启自动保存，再从外部摘录。** 工具能检测磁盘上的时间和大小变化，不能看见其他编辑器里尚未保存的文字。若编辑器提示文件已变化，先另存草稿，再重新打开磁盘上的版本合并。直接保存旧窗口可能覆盖新摘录。
- 只保存你想留下的内容。原文里的 Markdown 也会保留，遇到不完整的代码块可要求“按纯文本代码块记下”。

## 安装与本地命令

在支持 Agent Skills 的应用中添加包含 [SKILL.md](SKILL.md) 的 `session-note` 目录。Codex 可放在 `~/.codex/skills/session-note`。重新打开会话后可说“用 $session-note 开一本旅行笔记”。本地脚本只用 Python 3.9+ 标准库，无需项目、Git 或指定编辑器。没有本地运行能力时可用上面的文档或对话方式。

以下命令供想自己操作的人使用。在技能目录运行，Windows 可将 `python3` 换为 `py -3`。各命令末尾均可加 `--json`。

```sh
python3 scripts/session_note.py init --topic "周末旅行" --open
python3 scripts/session_note.py append --text "周六上午逛博物馆"
python3 scripts/session_note.py status
python3 scripts/session_note.py list --limit 10
python3 scripts/session_note.py stop
python3 scripts/session_note.py resume
python3 scripts/session_note.py switch "<从列表取得的会话编号或已登记的完整路径>"
python3 scripts/session_note.py open
```

- `set-dir "<用户选择的目录>"` 将该目录加入允许列表并设为默认。只授权实际要存笔记的目录。`init --dir` 只能选已允许的目录或其子目录。配置在 `~/.config/session-note/config.json`，可设置 `allowed_roots`、`default_notes_dir` 和可选的 `editor`。状态保存在相邻的 `state.json`。请勿手动删除使用中的 `state.lock`，关闭进程后系统自动释放锁。
- `append --stdin` 接受 UTF-8 原文。`--raw-block` 可安全嵌套反引号。相同笔记十秒内连续收到首尾去空白后相同的正文会跳过，确需重复可加 `--no-dedup`。自动化调用用 `--session` 固定目标，避免操作期间被切换。`--turn-id` 保证同一轮只写一次。
- `resume --file "<路径>"` 或 `resume --session "<编号>"` 只读取已登记的笔记，另加 `--activate` 才恢复记录。`organize --session "<编号>" --section summary --revision "<resume 返回的版本>" --stdin` 只替换指定栏正文，待办用 `todos`。遇到版本变化请重新读取并合并。
- `dropzone --session "<当前编号>"` 在 Mac 上请求唤起伴侣，支持 `--app "<用户选择的 .app 绝对路径>"`。当前编号过期、已停止或没有安装伴侣时不会自动建档或换本。CLI 本身不能操控聊天侧栏，侧栏由具备该能力的宿主打开。

## 可选的自动摘录与快捷方式

以下功能默认均不启用，不影响普通聊天或本地 App。示例使用已安装到 `~/.codex/skills/session-note` 的脚本。

### Claude Code

只在自己发出的问题中加入 `#记`，例如“#记 请给我两个问路的英文例句”。回答结束后，脚本从当前轮读取用户原话和最后的回答，作为同一条摘录写入正在记录的本地笔记。标记出现在用户原文的任何位置都可能触发，包括用户引用的内容。单独出现在 AI 回复或工具结果中不会触发。可以在本地配置中用 `"hook_marker": "#save"` 换标记。停止后静默跳过。

按 [Claude Code Stop 官方说明](https://code.claude.com/docs/en/hooks#stop) 在个人设置 `~/.claude/settings.json` 中合并下列配置，已有其他 Hook 时只追加新的条目。这里演示 macOS / Linux，路径不同时请替换为实际路径。不要直接覆盖已有设置。

```json
{
  "hooks": {
    "Stop": [{
      "hooks": [{
        "type": "command",
        "command": "python3 -I -B -X utf8 \"$HOME/.codex/skills/session-note/hooks/claude_stop_hook.py\""
      }]
    }]
  }
}
```

脚本需要能读取事件指定的本地会话记录来确认用户输入。最终回答优先取事件的 `last_assistant_message`，无法确认用户或没有答案时跳过。它只使用本机记录，不能根据云端对话自动选择不同的本地笔记。多窗口共用一个当前目标，触发前先确认目标。移除自己的这条配置即可关闭。

### VS Code / Cursor 与 PopClip

- 在支持 VSIX 的扩展面板里选「从 VSIX 安装」，选择 [session-note.vsix](companion/vscode-ext/session-note.vsix)。选中文字后点状态栏「摘录」，或执行「会话笔记：摘录选中文本」。快捷键为 Mac 上的 ⌘⌥⇧N，其他系统用 Ctrl+Alt+Shift+N。参见 [VS Code 安装说明](https://code.visualstudio.com/docs/configure/extensions/extension-marketplace#_install-from-a-vsix)。
- 已有 PopClip 的 Mac 用户可查看并双击 [SessionNote.popcliptxt](extras/popclip/SessionNote.popcliptxt)，按应用提示确认本地脚本。选中文字再点「记下」。勾号表示处理成功，包含跳过重复内容。叉号表示未成功。参见 [PopClip 配置](https://www.popclip.app/dev/snippets)和[脚本说明](https://www.popclip.app/dev/shell-script-actions)。
- 两个入口均使用上述固定位置的 CLI，需能运行 Python 3.9+，Windows 使用 `py -3`。没有活动笔记时请先新建或切换。悬浮窗不依赖这两个扩展。

## 构建与验证

在源码根目录运行。前两项分别使用 Python 标准库和 Node 内置测试工具。原生构建仅针对 macOS，测试用 Swift 6 工具链自带的 Swift Testing，互通测试会在临时目录调用 Python。独立 App 运行不需要这些开发工具。

```sh
python3 -B -m unittest discover -s tests -v
node --test tests/test_extension.js
swift test --disable-xctest --package-path companion/macos-dropzone
bash companion/macos-dropzone/scripts/bundle_app.sh
companion/macos-dropzone/dist/SessionNoteDropZone.app/Contents/MacOS/SessionNoteDropZone --self-test
```

`swift build` 生成开发用可执行文件。打包脚本另行组装标准应用目录、校验 Info.plist 并临时签名，可传入一个输出目录，已存在同名应用时会停止。自检用临时目录和原生 NSItemProvider 传入多行代码，不读取真实剪贴板。测试与本次未覆盖场景见[验收记录](ACCEPTANCE.md)。

### 公开分发前检查

- [ ] 确认产品名称、图标、唯一 Bundle ID、版本、开源许可证和支持的芯片架构。在干净账户验证首次打开、目录授权、停止和卸载后笔记保留。
- [ ] 用自己的 Developer ID Application 证书、Hardened Runtime 和安全时间戳正式签名，核验签名和所需权限。本地临时签名不能替代这一步。
- [ ] 创建 DMG，确认拖入「应用程序」安装流程。按 [Apple 公证说明](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) 使用 notarytool 提交待发布制品，审核通过后装订票据并验证。检查 Gatekeeper、离线首次启动和不同来源客户端拖拽。
- [ ] 如提供 Homebrew，按 [Cask Cookbook](https://docs.brew.sh/Cask-Cookbook) 填写版本、下载地址、SHA-256 和应用名。核对发布制品一致性，测试安装、升级和卸载，不删除用户笔记。
