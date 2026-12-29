"""在独立临时用户目录中运行真实 CLI。"""

import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import time
import unittest
from concurrent.futures import ThreadPoolExecutor


CLI = Path(__file__).resolve().parents[1] / "scripts" / "session_note.py"


class SessionNoteTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name).resolve()
        self.env = dict(os.environ, HOME=str(self.home), USERPROFILE=str(self.home),
                        PYTHONUTF8="1", PYTHONDONTWRITEBYTECODE="1")
        self.config = self.home / ".config" / "session-note"
        self.state = self.config / "state.json"
        self.notes = self.home / "Documents" / "SessionNotes"

    def cli(self, *args, stdin="", fail=False):
        process = subprocess.run(
            [sys.executable, str(CLI), *map(str, args), "--json"],
            input=stdin.encode(), capture_output=True, timeout=15,
            cwd=self.home, env=self.env,
        )
        self.assertEqual(process.returncode != 0, fail, (process.stdout, process.stderr))
        result = json.loads(process.stdout)
        if fail:
            self.assertEqual(result["status"], "error")
        return result

    def create(self, topic="英语口语", *args):
        result = self.cli("init", "--topic", topic, *args)
        return result["session_id"], Path(result["target_file"])

    def test_plain_folder_workflow(self):
        folder = self.home / "我的笔记"
        self.cli("set-dir", folder)
        settings = json.loads((self.config / "config.json").read_bytes())
        self.assertIn(str(folder), settings["allowed_roots"])
        self.assertEqual(settings["default_notes_dir"], str(folder))
        sid, note = self.create()
        self.assertEqual(note.parent, folder)
        self.assertRegex(note.name, r"^\d{4}-\d{2}-\d{2}-英语口语\.md$")
        self.cli("append", "--text", "How's it going?", "--session", sid)
        text = note.read_text(encoding="utf-8")
        self.assertLess(text.index("## 核心结论"), text.index("## 待办与后续问题"))
        self.assertLess(text.index("## 待办与后续问题"), text.index("## 原始摘录"))
        self.assertLess(text.index("## 原始摘录"), text.index("How's it going?"))
        edited = text.replace("## 核心结论", "## 核心结论\n\n熟人间的问候")
        note.write_bytes(edited.encode())
        self.assertEqual(self.cli("resume", "--file", note)["content"], edited)
        self.assertEqual(self.cli("resume")["content"], edited)

    def test_organize_only_selected_section_and_reject_stale_revision(self):
        sid, note = self.create()
        self.cli("append", "--text", "## 摘录里的标题\n原始内容")
        original = self.cli("resume")
        args = ("organize", "--session", sid, "--section", "summary",
                "--revision", original["revision"], "--text", "日常表达")
        self.cli(*args)
        updated = self.cli("resume")
        self.assertIn("日常表达", updated["content"])
        self.assertEqual(original["content"].split("## 待办与后续问题")[1],
                         updated["content"].split("## 待办与后续问题")[1])
        self.cli("organize", "--session", sid, "--section", "todos",
                 "--revision", updated["revision"], "--stdin", stdin="- [ ] 练习")
        before = note.read_bytes()
        self.cli(*args, fail=True)
        self.assertEqual(note.read_bytes(), before)
        self.assertIn("日常表达", before.decode())
        self.assertIn("- [ ] 练习", before.decode())
        self.assertEqual(before.decode().split("## 原始摘录")[1],
                         original["content"].split("## 原始摘录")[1])

    def test_default_location_unique_names_and_listing(self):
        sid, first = self.create()
        other, second = self.create()
        self.assertEqual(first.parent, self.notes)
        self.assertNotEqual(sid, other)
        self.assertEqual(second.name, first.stem + "-2.md")
        self.assertIn(sid, first.read_text(encoding="utf-8"))
        (self.notes / "手写.md").write_text("普通笔记", encoding="utf-8")
        listing = self.cli("list")
        self.assertEqual(len(listing["sessions"]), 2)
        self.assertEqual(len(listing["files"]), 3)
        self.assertEqual(len(self.cli("list", "--limit", "1")["files"]), 1)

    def test_switch_stop_and_read_only_resume(self):
        self.cli("append", "--text", "无绑定", fail=True)
        a, first = self.create("英语")
        b, second = self.create("旅行")
        self.cli("append", "--text", "过期绑定", "--session", a, fail=True)
        self.cli("stop", "--session", a, fail=True)
        self.assertEqual(self.cli("status")["active_session_id"], b)
        self.cli("switch", a)
        self.cli("append", "--text", "问候语", "--source", "dropzone")
        self.cli("switch", second)
        self.cli("append", "--text", "机票", "--source", "hook")
        self.cli("stop", "--session", b)
        self.cli("append", "--text", "已暂停", fail=True)
        self.cli("append", "--text", "已暂停", "--session", b, fail=True)
        self.cli("resume", "--session", a)
        stopped = self.cli("status")
        self.assertIsNone(stopped["active_session_id"])
        self.assertEqual(stopped["status"], "closed")
        self.cli("resume", "--file", first, "--activate")
        active = self.cli("status")
        self.assertEqual(active["active_session_id"], a)
        self.assertEqual(active["entry_count"], 1)
        self.assertEqual(active["status"], "active")
        self.assertIn("问候语", first.read_text(encoding="utf-8"))
        self.assertNotIn("机票", first.read_text(encoding="utf-8"))
        self.assertIn("机票", second.read_text(encoding="utf-8"))
        self.assertNotIn("问候语", second.read_text(encoding="utf-8"))

    def test_no_fallback_for_invalid_state_or_missing_file(self):
        _, first = self.create()
        sid, second = self.create("旅行")
        original = self.state.read_bytes()
        before = first.read_bytes(), second.read_bytes()
        for key in (None, "missing", sid):
            state = json.loads(original)
            state["active_session_id"] = key
            if key == sid:
                state["sessions"][sid]["status"] = "closed"
            self.state.write_text(json.dumps(state), encoding="utf-8")
            self.cli("append", "--text", "不应写入", fail=True)
            self.assertEqual((first.read_bytes(), second.read_bytes()), before)
        self.state.write_bytes(original)
        second.unlink()
        self.cli("append", "--text", "不可回退", fail=True)
        self.cli("switch", sid, fail=True)
        self.assertFalse(second.exists())
        self.assertEqual(first.read_bytes(), before[0])

    def test_outside_allowed_root(self):
        sid, note = self.create()
        sibling = self.notes.with_name("SessionNotes-other")
        self.cli("init", "--topic", "越界", "--dir", self.notes / ".." / sibling.name, fail=True)
        self.assertFalse(sibling.exists())
        external = self.home / "外部.md"
        external.write_bytes(note.read_bytes())
        self.cli("switch", external, fail=True)
        self.cli("resume", "--file", external, fail=True)
        state = json.loads(self.state.read_bytes())
        state["sessions"][sid]["target_file"] = str(external)
        self.state.write_text(json.dumps(state), encoding="utf-8")
        self.cli("append", "--text", "越界", fail=True)
        self.cli("switch", sid, fail=True)
        self.assertEqual(external.read_bytes(), note.read_bytes())

    def test_symlink_escape(self):
        sid, note = self.create()
        external = self.home / "外部"
        external.mkdir()
        alias = self.notes / "链接"
        try:
            alias.symlink_to(external, target_is_directory=True)
        except (NotImplementedError, OSError) as exc:
            self.skipTest(str(exc))
        self.cli("init", "--dir", alias, "--topic", "越界", fail=True)
        self.assertEqual(list(external.iterdir()), [])
        target = external / note.name
        note.rename(target)
        original = target.read_bytes()
        note.symlink_to(target)
        self.cli("append", "--text", "不能写入", fail=True)
        self.cli("switch", sid, fail=True)
        self.assertEqual(target.read_bytes(), original)

    def test_deduplication_and_hook_replay(self):
        sid, _ = self.create()
        self.cli("append", "--text", "  摘录\n")
        state = json.loads(self.state.read_bytes())
        current = state["sessions"][sid]
        self.assertEqual(current["last_hash"], hashlib.sha256("摘录".encode()).hexdigest()[:16])
        self.assertEqual(self.cli("append", "--text", "摘录")["status"], "duplicate_skipped")
        current["last_appended_at"] = int(time.time()) - 11
        self.state.write_text(json.dumps(state), encoding="utf-8")
        self.cli("append", "--text", "摘录")
        args = ("--turn-id", "turn-1", "--source", "hook", "--no-dedup")
        self.cli("append", "--text", "摘录", *args)
        replay = self.cli("append", "--text", "不同文本", *args)
        self.assertEqual(replay["status"], "duplicate_skipped")
        self.assertEqual(self.cli("status")["entry_count"], 3)

    def test_verbatim_and_safe_fence(self):
        _, note = self.create()
        body = "  `inline`\n~~~\n````python\n\tprint(1)  \n```\n``````   "
        self.cli("append", "--stdin", "--title", "原文", stdin=body)
        text = note.read_text(encoding="utf-8")
        self.assertIn("\n\n" + body + "\n<!-- session-note:entry end", text)
        self.cli("append", "--stdin", "--no-dedup", "--raw-block", stdin=body)
        added = note.read_text(encoding="utf-8")[len(text):]
        fence = "`" * 7
        self.assertIn(f"{fence}\n{body}\n{fence}", added)

    def test_editor_stale_buffer_is_detected_on_next_write(self):
        _, note = self.create()
        # 模拟未保存的编辑器缓冲区晚于外部追加落盘，锁无法拦住它。
        buffer = note.read_text(encoding="utf-8").replace("## 核心结论", "## 核心结论\n手工改动")
        self.cli("append", "--text", "被旧缓冲区覆盖")
        note.write_text(buffer, encoding="utf-8")
        result = self.cli("append", "--text", "保存后追加")
        self.assertTrue(result["warning"])
        text = note.read_text(encoding="utf-8")
        self.assertIn("手工改动", text)
        self.assertIn("保存后追加", text)
        self.assertNotIn("被旧缓冲区覆盖", text)

    def test_concurrent_writers(self):
        _, note = self.create()
        entries = [f"并发-{n:02d}" for n in range(12)]
        with ThreadPoolExecutor(max_workers=6) as pool:
            list(pool.map(lambda body: self.cli("append", "--text", body), entries))
            results = list(pool.map(lambda _: self.cli("append", "--text", "同一轮",
                                                       "--turn-id", "one"), range(6)))
        self.assertEqual(sum(r["status"] == "duplicate_skipped" for r in results), 5)
        self.assertEqual(self.cli("status")["entry_count"], len(entries) + 1)
        text = note.read_text(encoding="utf-8")
        for body in entries + ["同一轮"]:
            self.assertEqual(text.count(body), 1)

    def test_open_with_local_editor(self):
        editor = self.home / "editor.py"
        editor.write_text("import pathlib, sys\n"
                          "pathlib.Path(__file__).with_suffix('.txt').write_text(sys.argv[1], encoding='utf-8')\n",
                          encoding="utf-8")
        _, note = self.create("英语 口语")
        self.cli("open", "--editor", f'"{sys.executable}" "{editor}"')
        opened = editor.with_suffix(".txt")
        self.assertEqual(Path(opened.read_text(encoding="utf-8")), note)

    def test_display_failure_keeps_created_note_and_binding(self):
        result = self.cli("init", "--topic", "无法打开", "--open",
                          "--editor", str(self.home / "missing-editor"), fail=True)
        self.assertEqual(result["code"], "open_failed")
        self.assertTrue(Path(result["target_file"]).is_file())
        self.assertEqual(self.cli("status")["active_session_id"], result["session_id"])
        self.assertEqual(len(self.cli("list")["sessions"]), 1)

    def test_dropzone_requires_live_binding_and_recognized_app(self):
        sid, _ = self.create()
        other, _ = self.create("旅行")
        app = self.home / "Wrong.app"
        (app / "Contents").mkdir(parents=True)
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "other"}))
        def launch(key):
            return self.cli("dropzone", "--session", key, "--app", app, fail=True)["code"]
        self.assertEqual(launch(sid), "inactive")
        self.assertEqual(launch(other), "invalid_app" if sys.platform == "darwin" else "unsupported")
        self.assertEqual(self.cli("status")["session_id"], other)
        self.cli("stop")
        self.assertEqual(launch(other), "inactive")


if __name__ == "__main__":
    unittest.main()
