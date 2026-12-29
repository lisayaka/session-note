"""用隔离的 Claude JSONL 会话和 Stop 事件运行入口，不读用户聊天记录。"""
import json
import subprocess
import sys
import unittest

import test_session_note as core

HOOK = core.CLI.parents[1] / "hooks" / "claude_stop_hook.py"


def user(text, uid="u1", **flags):
    return dict(type="user", uuid=uid, message=dict(role="user", content=text), **flags)


def answer(text):
    return dict(type="assistant", message=dict(role="assistant", content=[dict(type="text", text=text)]))


class HookTests(unittest.TestCase):
    setUp = core.SessionNoteTests.setUp
    cli = core.SessionNoteTests.cli
    create = core.SessionNoteTests.create

    def hook(self, *lines, **fields):
        transcript = self.home / "test.jsonl"
        transcript.write_text("".join(json.dumps(line) + "\n" for line in lines), encoding="utf-8")
        payload = dict(hook_event_name="Stop", session_id="test", transcript_path=str(transcript))
        payload.update(fields)
        proc = subprocess.run([sys.executable, str(HOOK)], input=json.dumps(payload).encode(),
                              capture_output=True, cwd=self.home, env=self.env, timeout=10)
        self.assertEqual((proc.returncode, proc.stdout, proc.stderr), (0, b"", b""))

    def test_only_current_real_user(self):
        _, note = self.create()
        before = note.read_bytes()
        for latest in [user("今天呢？"), user("#记", isMeta=True), user("#记", isSidechain=True),
                       user([dict(type="tool_result", content="#记")]), user("<command-name>#记")]:
            self.hook(user("上轮"), answer("#记"), latest, answer("AI 说 #记"))
        self.hook(user("#记 老问题"), answer("上轮"), user("新问题", "u2"), last_assistant_message="#记")
        self.hook(user("#记"), answer("忽略"), hook_event_name="SubagentStop")
        self.hook(user("#记"), answer("忽略"), stop_hook_active=True)
        self.assertEqual(before, note.read_bytes())

    def test_idempotent_and_switch(self):
        a, first = self.create()
        b, second = self.create("旅行")
        event = [user([dict(type="text", text="机票 #记")]), answer("过程"),
                 user([dict(type="tool_result", content="不记录的工具输出")])]
        for _ in range(2):
            self.hook(*event, last_assistant_message="最终答案")
        self.assertEqual(self.cli("status")["entry_count"], 1)
        self.cli("switch", a)
        self.hook(*event, last_assistant_message="最终答案")
        self.hook(user("#记 词汇", "u2"), answer("vocabulary"))
        travel = second.read_text(encoding="utf-8")
        self.assertIn("机票", travel)
        self.assertEqual(travel.count("最终答案"), 1)
        self.assertNotIn("工具输出", travel)
        self.assertNotIn("过程", travel)
        self.assertNotIn("词汇", travel)
        self.assertIn("vocabulary", first.read_text(encoding="utf-8"))
        self.assertNotIn("机票", first.read_text(encoding="utf-8"))

    def test_stopped_or_no_binding_is_silent(self):
        self.hook(user("#记"), answer("无绑定"))
        self.assertFalse(self.state.exists())
        _, note = self.create()
        self.cli("stop")
        before = note.read_bytes()
        self.hook(user("#记"), answer("已停止"))
        self.assertEqual(before, note.read_bytes())

    def test_custom_marker(self):
        _, note = self.create()
        path = self.config / "config.json"
        cfg = json.loads(path.read_bytes())
        cfg["hook_marker"] = "#save"
        path.write_text(json.dumps(cfg), encoding="utf-8")
        self.hook(user("#记"), answer("旧标记"))
        self.hook(user("#save", "u2"), answer("新标记"))
        self.assertNotIn("旧标记", note.read_text(encoding="utf-8"))
        self.assertIn("新标记", note.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
