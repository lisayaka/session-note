#!/usr/bin/env python3
"""可选 Claude Code Stop Hook，仅处理本轮明确标记的用户问题与最终回答。"""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import session_note as note


def plain(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(b["text"] for b in content if isinstance(b, dict)
                         and b.get("type") == "text" and isinstance(b.get("text"), str))
    return ""


def current_turn(event):
    # Stop 不保证最后一条回答已经落盘，优先使用事件携带的最终文本。
    question = answer = ident = ""
    with Path(event["transcript_path"]).expanduser().open(encoding="utf-8") as transcript:
        for line in transcript:
            if not line.strip():
                continue
            row = json.loads(line)
            if row.get("isSidechain") or row.get("sessionId", event["session_id"]) != event["session_id"]:
                continue
            message = row.get("message") or {}
            if row.get("type") == "user":
                content = message.get("content")
                if isinstance(content, list) and any(isinstance(b, dict) and b.get("type") == "tool_result" for b in content):
                    continue
                # 出现新用户轮次就清空上轮；遇到合成输入时不回头寻找旧标记。
                question = answer = ident = ""
                if (message.get("role") != "user" or row.get("isMeta") or
                        row.get("isCompactSummary") or row.get("toolUseResult") is not None):
                    continue
                text = plain(content)
                if text.lstrip().startswith(("<command-", "<local-command-", "<task-notification",
                                            "<system-reminder", "<teammate-message", "[Request interrupted")):
                    continue
                question = text
                ident = row.get("uuid") or message.get("id")
            elif row.get("type") == "assistant" and message.get("role") == "assistant":
                answer = plain(message.get("content")) or answer
    answer = event.get("last_assistant_message", answer)
    key = event.get("turn_id") or ident or event.get("message_id") or question + "\0" + answer
    return question, answer, note.digest((event["session_id"] + "\0" + str(key)).encode())


def handle(event):
    if (event.get("hook_event_name") != "Stop" or event.get("stop_hook_active")
            or not event.get("session_id") or not event.get("transcript_path") or not note.STATE.is_file()):
        return
    sid = note.bound(note.state())["session_id"]
    marker = note.config().get("hook_marker", "#记")
    if not isinstance(marker, str) or not marker.strip():
        return
    question, answer, turn = current_turn(event)
    if marker not in question or not isinstance(answer, str) or not answer.strip():
        return
    args = note.parse(["append", "--source", "hook", "--session", sid, "--turn-id", turn,
                       "--text", f"**提问**\n\n{question}\n\n**回答**\n\n{answer}"])
    with note.locked():
        result = note.run(args)
    if "warning" in result:
        print(result["warning"], file=sys.stderr)


if __name__ == "__main__":
    try:
        handle(json.load(sys.stdin.buffer))
    except note.NoteError as exc:
        if exc.code != "inactive":
            print(f"Session Note 提示：{exc}", file=sys.stderr)
    except (OSError, ValueError, TypeError, KeyError, AttributeError, RuntimeError):
        print("Session Note 无法读取当前轮次或保存笔记，请检查配置和文件。", file=sys.stderr)
