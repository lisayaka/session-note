#!/usr/bin/env python3
"""Session Note 本地笔记。所有入口先锁定状态，再校验绑定和磁盘文件。"""
import argparse
import contextlib
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import secrets
import shlex
import stat
import subprocess
import sys
import tempfile
import time

BASE = Path.home() / ".config" / "session-note"
CONFIG = BASE / "config.json"
STATE = BASE / "state.json"
DEFAULT = "~/Documents/SessionNotes"
INACTIVE = "没有匹配的记录中笔记。请新建（init）或切换（switch）后再试。"
CONFLICT = "笔记在外部发生了修改。建议在外部编辑器开启自动保存，或在手动编辑保存后再触发外部摘录。"
HEADINGS = ["## 核心结论", "## 待办与后续问题", "## 原始摘录"]
ENTRY = re.compile(r"^<!-- session-note:entry start id=([\w-]+) source=\w+ -->\r?$", re.M)


class NoteError(Exception):
    def __init__(self, message, code="invalid"):
        super().__init__(message)
        self.code = code


@contextlib.contextmanager
def locked():
    BASE.mkdir(mode=0o700, parents=True, exist_ok=True)
    lock = BASE / "state.lock"
    if BASE.is_symlink() or lock.is_symlink():
        raise NoteError("配置目录或锁文件不能是符号链接。")
    fd = os.open(lock, os.O_RDWR | os.O_CREAT | getattr(os, "O_NOFOLLOW", 0), 0o600)
    try:
        if os.name == "nt":
            import msvcrt
            acquire = lambda: msvcrt.locking(fd, msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            acquire = lambda: fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        deadline = time.monotonic() + 5
        while True:
            try:
                acquire()
                break
            except (BlockingIOError, PermissionError):
                if time.monotonic() >= deadline:
                    raise NoteError("笔记正在写入，请稍后再试。", "busy")
                time.sleep(0.04)
        yield
    finally:
        # 保留同一个锁文件，进程退出或关闭句柄时内核自动解锁。
        os.close(fd)


def load(path, default):
    if path.is_symlink():
        raise NoteError(f"{path.name} 不能是符号链接。")
    if not path.exists():
        return default
    fingerprint(path)
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise NoteError(f"{path.name} 格式无效。")
    return data


def fingerprint(path):
    s = path.lstat()
    if not stat.S_ISREG(s.st_mode) or s.st_nlink != 1:
        raise NoteError("请使用独立的普通笔记文件，不能使用链接或特殊文件。")
    return s.st_mtime_ns, s.st_size, s.st_dev, s.st_ino, s.st_mode


def replace(path, data, expected=None):
    fd, temp = tempfile.mkstemp(dir=path.parent, prefix=".session-note-")
    try:
        with os.fdopen(fd, "wb") as out:
            out.write(data)
            out.flush()
            os.fsync(fd)
        if expected:
            os.chmod(temp, stat.S_IMODE(expected[-1]) & 0o777)
            if fingerprint(path) != expected:
                raise NoteError(CONFLICT + " 本次未写入，请重新加载。", "conflict")
        os.replace(temp, path)
    finally:
        Path(temp).unlink(missing_ok=True)


def save(path, obj):
    replace(path, (json.dumps(obj, ensure_ascii=False, indent=2) + "\n").encode())


def config():
    cfg = load(CONFIG, {"allowed_roots": [DEFAULT], "default_notes_dir": DEFAULT})
    roots = cfg.get("allowed_roots")
    if not isinstance(roots, list) or not roots or not all(isinstance(r, str) and r and
            Path(r).expanduser().is_absolute() for r in roots):
        raise NoteError("请检查 config.json 的 allowed_roots。")
    if not isinstance(cfg.get("default_notes_dir", DEFAULT), str):
        raise NoteError("默认笔记目录无效。")
    return cfg


def state():
    data = load(STATE, {"active_session_id": None, "sessions": {}})
    sessions = data.get("sessions")
    if (not isinstance(sessions, dict) or "active_session_id" not in data or
            not isinstance(data["active_session_id"], (str, type(None)))):
        raise NoteError("state.json 格式无效，请检查原文件。")
    for sid, item in sessions.items():
        if (not isinstance(item, dict) or item.get("session_id") != sid or
                item.get("status") not in ("active", "closed") or
                not all(isinstance(item.get(k), str) and item[k]
                        for k in ("target_file", "topic", "created_at", "updated_at")) or
                not Path(item["target_file"]).is_absolute()):
            raise NoteError("会话记录损坏，请检查 state.json。")
    return data


def allowed(cfg, value):
    path = Path(value).expanduser()
    real = path.resolve()
    for root in cfg["allowed_roots"]:
        base = Path(root).expanduser()
        if not base.is_symlink() and real.is_relative_to(base.resolve()):
            return real
    raise NoteError("路径不在允许的笔记目录内，请检查目录或符号链接。", "outside_root")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def clean(value):
    return " ".join(value.split())


def template(item):
    meta = {"session_id": item["session_id"], "title": item["topic"],
            "created_at": item["created_at"], "updated_at": item["updated_at"],
            "tags": ["session-note"]}
    header = "\n".join(f"{k}: {json.dumps(v, ensure_ascii=False)}" for k, v in meta.items())
    return f"""---
{header}
---

# {item['topic']}

## 核心结论

<!-- 在这里整理要点 -->

## 待办与后续问题

- [ ] 待确认事项

## 原始摘录

<!-- 以下按时间顺序追加原文，请勿在末尾添加固定栏目 -->
"""


def activate(data, item):
    if not item:
        data["last_session_id"] = data["active_session_id"]
    for row in data["sessions"].values():
        row["status"] = "closed"
    if item:
        item["status"] = "active"
    data["active_session_id"] = item["session_id"] if item else None
    save(STATE, data)


def create(cfg, data, topic, directory, now):
    topic = clean(topic)
    if not topic or "\x00" in topic:
        raise NoteError("请填写笔记主题。")
    folder = allowed(cfg, directory)
    folder.mkdir(parents=True, exist_ok=True)
    stem = re.sub(r'[<>:"/\\|?*\x00-\x1f]', "-", topic).strip(" .") or "笔记"
    stem = stem.encode()[:210].decode("utf-8", "ignore")
    sid = now.strftime("sess_%Y%m%d_%H%M%S_") + secrets.token_hex(4)
    stamp = now.isoformat(timespec="seconds")
    item = dict(session_id=sid, topic=topic, status="active", created_at=stamp,
                updated_at=stamp, last_hash=None, last_appended_at=None, last_hook_turn_id=None)
    index = 1
    while True:
        suffix = "" if index == 1 else f"-{index}"
        path = folder / f"{now.date()}-{stem}{suffix}.md"
        allowed(cfg, path)
        try:
            fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            break
        except FileExistsError:
            index += 1
    with os.fdopen(fd, "wb") as note:
        note.write(template(item).encode())
        note.flush()
        os.fsync(fd)
    item["target_file"] = str(path)
    item["file_mtime_ns"], item["file_size"] = fingerprint(path)[:2]
    data["sessions"][sid] = item
    try:
        activate(data, item)
    except OSError as exc:
        raise NoteError(f"笔记已创建在 {path}，但会话登记失败，请先核对文件。{exc}", "partial") from exc
    return item


def bound(data, sid=None):
    current = data["active_session_id"]
    item = data["sessions"].get(current)
    if not item or item["status"] != "active" or (sid is not None and sid != current):
        raise NoteError(INACTIVE, "inactive")
    return item


def select(cfg, data, key, by_file=False):
    sessions = data["sessions"]
    if not by_file and key in sessions:
        return sessions[key]
    path = allowed(cfg, key)
    for row in sessions.values():
        if path == Path(row["target_file"]):
            return row
    raise NoteError("找不到已登记的笔记，请先查看列表（list）。", "unknown")


def read_note(cfg, item):
    original = Path(item["target_file"])
    path = allowed(cfg, original)
    if original.is_symlink() or path.suffix.lower() != ".md" or not path.is_file():
        raise NoteError("目标文件不存在或无效。" + INACTIVE, "missing")
    before = fingerprint(path)
    text = path.read_bytes().decode("utf-8")
    if fingerprint(path) != before:
        raise NoteError(CONFLICT + " 请重新加载。", "conflict")
    header = text.splitlines()
    if (len(header) < 2 or header[0] != "---" or
            header[1] != f'session_id: "{item["session_id"]}"' or
            not re.search(r"^## 原始摘录\r?$", text, re.M)):
        raise NoteError("文件与会话不匹配或缺少原始摘录区。" + INACTIVE, "mismatch")
    return path, text, before


def excerpt(args, now, entry_id):
    body = args.text
    if args.raw_block:
        longest = max((len(m[0]) for m in re.finditer(r"`+", body)), default=0)
        fence = "`" * max(3, longest + 1)
        body = f"{fence}\n{body}\n{fence}"
    title = clean(args.title)
    heading = f"### {now:%H:%M:%S} · {args.source}" + (f" · {title}" if title else "")
    return (f"\n<!-- session-note:entry start id={entry_id} source={args.source} -->\n"
            f"{heading}\n\n{body}\n<!-- session-note:entry end id={entry_id} -->\n")


def organize(args, text):
    if digest(text.encode()) != args.revision:
        raise NoteError(CONFLICT + " 请重新加载后再整理。", "conflict")
    headings = list(re.finditer(r"^## .+?\r?$", text, re.M))[:3]
    if ([h[0].rstrip("\r") for h in headings] != HEADINGS or
            re.search(r"^## ", args.text, re.M) or
            "<!-- session-note:entry " in text[:headings[2].start()]):
        raise NoteError("栏目已改变或新内容包含其他栏目，请检查后再整理。")
    i = 0 if args.section == "summary" else 1
    return text[:headings[i].end()].rstrip("\r") + "\n\n" + args.text.strip() + "\n\n" + text[headings[i+1].start():]


def edit(args, data, item, path, text, before, now):
    result = dict(session_id=item["session_id"], target_file=str(path))
    if (item.get("file_mtime_ns"), item.get("file_size")) != before[:2]:
        result["warning"] = CONFLICT
    if args.command == "append":
        stamp = now.timestamp()
        key = digest(args.text.strip().encode())[:16]
        turn = args.turn_id
        eid = "h" + digest(turn.encode())[:32] if turn else secrets.token_hex(12)
        repeated = turn and (any(row.get("last_hook_turn_id") == turn for row in data["sessions"].values()) or
                             f"<!-- session-note:entry start id={eid} " in text)
        if repeated or (not args.no_dedup and key == item.get("last_hash") and
                        0 <= stamp - (item.get("last_appended_at") or 0) < 10):
            return dict(result, status="duplicate_skipped")
        text += excerpt(args, now, eid)
        item.update(last_hash=key, last_appended_at=stamp)
        if turn:
            item["last_hook_turn_id"] = turn
    else:
        text = organize(args, text)
    item["updated_at"] = now.isoformat(timespec="seconds")
    text = re.sub(r'(?m)\A(---\r?\nsession_id: [^\n]*\ntitle: [^\n]*\ncreated_at: [^\n]*\nupdated_at: )[^\r\n]*',
                  lambda m: m[1] + json.dumps(item["updated_at"]), text)
    replace(path, text.encode(), before)
    item["file_mtime_ns"], item["file_size"] = fingerprint(path)[:2]
    try:
        save(STATE, data)
    except OSError as exc:
        raise NoteError(f"笔记已写入，但状态保存失败，请先核对笔记再重试。{exc}", "partial") from exc
    return dict(result, status="appended" if args.command == "append" else "organized")


def run(args):
    cfg = config()
    if args.command == "set-dir":
        folder = Path(args.directory).expanduser().resolve()
        folder.mkdir(parents=True, exist_ok=True)
        if str(folder) not in cfg["allowed_roots"]:
            cfg["allowed_roots"].append(str(folder))
        cfg["default_notes_dir"] = str(folder)
        save(CONFIG, cfg)
        return dict(status="configured", default_notes_dir=str(folder))
    data = state()
    sessions, active = data["sessions"], data["active_session_id"]
    now = dt.datetime.now().astimezone()
    default = cfg.get("default_notes_dir", DEFAULT)
    cmd = args.command
    if cmd == "list":
        folder = allowed(cfg, default)
        recent = sorted(sessions.values(), key=lambda s: (s["updated_at"], s.get("file_mtime_ns", 0)), reverse=True)
        files = [p for p in folder.glob("*.md") if not p.is_symlink() and p.is_file()]
        files.sort(key=lambda p: p.stat().st_mtime_ns, reverse=True)
        return dict(status="ok", active_session_id=active, sessions=recent[:args.limit],
                    files=[str(p) for p in files[:args.limit]])
    if cmd == "init":
        if not CONFIG.exists():
            save(CONFIG, cfg)
        item = create(cfg, data, args.topic, args.dir or default, now)
        return dict(item, active_session_id=item["session_id"], entry_count=0)
    if cmd == "status" and not active:
        return dict(status="closed", active_session_id=None, target_file=None,
                    entry_count=0, updated_at=None)
    if cmd == "switch":
        item = select(cfg, data, args.target)
    elif cmd == "resume" and args.file:
        item = select(cfg, data, args.file, True)
    elif cmd in ("resume", "open") and args.session:
        item = sessions.get(args.session)
        if not item:
            raise NoteError("会话不存在，请查看列表（list）。", "unknown")
    elif cmd == "resume" and not active and sessions:
        item = sessions.get(data.get("last_session_id")) or max(
            sessions.values(), key=lambda s: (s["updated_at"], s.get("file_mtime_ns", 0)))
    else:
        item = bound(data, getattr(args, "session", None))
    if cmd == "stop":
        activate(data, None)
        return dict(item, active_session_id=None)
    path, text, before = read_note(cfg, item)
    if cmd in ("append", "organize"):
        return edit(args, data, item, path, text, before, now)
    if cmd == "switch" or (cmd == "resume" and args.activate):
        activate(data, item)
    result = dict(item, active_session_id=data["active_session_id"], entry_count=len(ENTRY.findall(text)))
    if cmd == "resume":
        result.update(content=text, revision=digest(text.encode()))
    if (item.get("file_mtime_ns"), item.get("file_size")) != before[:2]:
        result["warning"] = CONFLICT
    return result


def open_note(path, editor):
    if editor:
        executable = os.path.expanduser(editor)
        argv = [executable] if Path(executable).is_file() else shlex.split(editor, posix=os.name != "nt")
        if os.name == "nt":
            argv = [part.strip('"') for part in argv]
        if not argv:
            raise NoteError("请指定编辑器。")
    elif os.name == "nt":
        os.startfile(path)
        return
    else:
        argv = ["open" if sys.platform == "darwin" else "xdg-open"]
    subprocess.run(argv + [path], check=True, stdout=subprocess.DEVNULL)


def show_dropzone(app):
    if sys.platform != "darwin":
        raise NoteError("拖拽窗只支持 Mac，仍可在聊天中要求摘录。", "unsupported")
    # 只启动已安装版本或用户指明的应用，避免误打开系统登记的旧构建。
    paths = [Path(app).expanduser()] if app else [
        folder / "SessionNoteDropZone.app" for folder in (Path.home() / "Applications", Path("/Applications"))
    ]
    for path in paths:
        if not path.is_absolute() or path.suffix != ".app" or not path.is_dir():
            continue
        with (path / "Contents/Info.plist").open("rb") as handle:
            info = plistlib.load(handle)
        if info.get("CFBundleIdentifier") != "org.sessionnote.dropzone":
            raise NoteError("所选应用并非 Session Note 拖拽窗，未打开。", "invalid_app")
        subprocess.run(["/usr/bin/open", "-g", str(path)], check=True)
        return
    raise NoteError("未找到拖拽窗。可将 SessionNoteDropZone.app 放入应用程序，或直接说“记下这段”。",
                    "not_installed")


class Parser(argparse.ArgumentParser):
    def error(self, message):
        raise NoteError(message, "usage")


def parse(argv):
    parser = Parser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    for cmd in ("init", "append", "organize", "switch", "stop", "status", "list", "resume", "open", "set-dir", "dropzone"):
        p = sub.add_parser(cmd)
        p.add_argument("--json", action="store_true", help="以 JSON 输出")
        if cmd == "init":
            p.add_argument("--topic", required=True)
            p.add_argument("--dir")
            p.add_argument("--open", action="store_true")
        if cmd in ("open", "init"):
            p.add_argument("--editor")
        if cmd in ("append", "organize", "stop", "open", "dropzone"):
            p.add_argument("--session", required=cmd in ("organize", "dropzone"))
        if cmd == "dropzone":
            p.add_argument("--app", help="用户选择的 SessionNoteDropZone.app 绝对路径")
        if cmd in ("append", "organize"):
            group = p.add_mutually_exclusive_group(required=True)
            group.add_argument("--text")
            group.add_argument("--stdin", action="store_true")
        if cmd == "append":
            p.add_argument("--source", choices=["chat", "dropzone", "hotkey", "hook", "popclip"], default="chat")
            p.add_argument("--title", default="")
            p.add_argument("--turn-id")
            p.add_argument("--no-dedup", action="store_true")
            p.add_argument("--raw-block", action="store_true")
        if cmd == "organize":
            p.add_argument("--section", required=True, choices=["summary", "todos"])
            p.add_argument("--revision", required=True)
        if cmd == "switch":
            p.add_argument("target")
        if cmd == "list":
            p.add_argument("--limit", type=int, default=10)
        if cmd == "resume":
            group = p.add_mutually_exclusive_group()
            group.add_argument("--session")
            group.add_argument("--file")
            p.add_argument("--activate", action="store_true")
        if cmd == "set-dir":
            p.add_argument("directory")
    args = parser.parse_args(argv)
    if getattr(args, "stdin", False):
        args.text = sys.stdin.buffer.read().decode("utf-8")
    if hasattr(args, "text") and not args.text.strip():
        raise NoteError("没有可记录的内容。")
    if getattr(args, "limit", 1) < 1:
        raise NoteError("条数应大于零。")
    return args


def main(argv):
    as_json = "--json" in argv
    if as_json:
        sys.stdout.reconfigure(encoding="utf-8")
    try:
        if argv[:1] == ["--json"]:
            argv = argv[1:] + ["--json"]
        args = parse(argv)
        opening = args.command == "open" or getattr(args, "open", False)
        with locked():
            result = run(args)
            if opening:
                editor = args.editor or config().get("editor")
        if args.command == "dropzone":
            try:
                show_dropzone(args.app)
            except (OSError, subprocess.CalledProcessError, plistlib.InvalidFileException) as exc:
                raise NoteError(f"未能唤起拖拽窗。{exc}", "open_failed") from exc
            result["dropzone"] = "launch_requested"
        if opening:
            try:
                open_note(result["target_file"], editor)
                result["editor"] = "open_requested"
            except (OSError, subprocess.CalledProcessError, ValueError, NoteError) as exc:
                result.update(status="error", code="open_failed",
                              message=f"笔记已保存在 {result['target_file']}，打开失败。{exc}")
    except (NoteError, OSError, RuntimeError, ValueError, TypeError) as exc:
        result = dict(status="error", code=getattr(exc, "code", "invalid"), message=str(exc))
    if not as_json and "content" in result:
        print(result["content"], end="")
    elif not as_json and result["status"] == "error":
        print(result["message"], file=sys.stderr)
    else:
        print(json.dumps(result, ensure_ascii=False, indent=None if as_json else 2))
    return 1 if result["status"] == "error" else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
