"""Run with: python3 -B tests/test_sessions.py"""
import json
import os
import re
import sys
import tempfile
import unittest
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
import sessions  # noqa: E402

MARKUP = '<img src="https://example.invalid/tracker">'


class SessionsTest(unittest.TestCase):
    def test_titles_are_one_bounded_line(self):
        self.assertEqual(sessions.clean("a\n\x1b[31m b\t c"), "a [31m b c")
        self.assertEqual(len(sessions.clean("x" * 5000)), 160)
        self.assertEqual(sessions.clean(None), "")

    def test_ids_cannot_be_options_or_paths(self):
        for bad in ("--help", "-r", "../x", "a b", "$(id)", "", None, "a\n"):
            self.assertFalse(sessions.valid_id(bad), bad)
        self.assertTrue(sessions.valid_id("0c9c5245-8542-449c-8c6c-c6fda29668c8"))

    def write(self, home, *parts, lines):
        path = os.path.join(home, *parts)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as file:
            file.write("\n".join(json.dumps(line) for line in lines) + "\nnot json\n")

    def test_claude(self):
        with tempfile.TemporaryDirectory() as home, mock.patch.object(sessions, "client_home", return_value=home):
            self.write(home, "projects", "p", "one.jsonl", lines=[
                {"type": "user", "cwd": "/w", "message": {"content": MARKUP + " fix"}},
                {"type": "ai-title", "aiTitle": "Old"}, {"type": "ai-title", "aiTitle": MARKUP}])
            self.write(home, "projects", "p", "empty.jsonl", lines=[{"type": "mode"}])
            found = sessions.claude_sessions()
        self.assertEqual([(i["id"], i["title"], i["cwd"], i["live"]) for i in found], [("one", MARKUP, "/w", False)])

    def test_codex(self):
        with tempfile.TemporaryDirectory() as home, mock.patch.object(sessions, "client_home", return_value=home):
            self.write(home, "sessions", "2026", "01", "02", "rollout-x.jsonl", lines=[
                {"type": "session_meta", "payload": {"id": "abc", "cwd": "/w"}},
                {"type": "event_msg", "payload": {"type": "user_message", "message": "Hello"}}])
            found = sessions.codex_sessions()
        self.assertEqual([(i["id"], i["title"], i["cwd"]) for i in found], [("abc", "Hello", "/w")])

    def test_pi(self):
        with tempfile.TemporaryDirectory() as home, mock.patch.dict(os.environ, PI_CODING_AGENT_SESSION_DIR=home):
            self.write(home, "--w--", "t_abc.jsonl", lines=[
                {"type": "session", "id": "abc", "cwd": "/w"},
                {"type": "message", "message": {"role": "user", "content": [{"type": "text", "text": "Hello"}]}},
                {"type": "session_info", "name": "Named"}])
            found = sessions.pi_sessions()
        self.assertEqual([(i["id"], i["title"], i["cwd"]) for i in found], [("abc", "Named", "/w")])

    def test_a_running_session_is_never_resumed(self):
        item = dict(sessions.session("pi", "abc", "t", "/", 0), live=True, pid=1)
        with mock.patch.dict(sessions.READERS, pi=lambda: [item]), \
                mock.patch.object(sessions, "focus_running", return_value=False), \
                mock.patch.object(sessions, "launch") as launch:
            self.assertEqual(sessions.jump("pi", "abc"), "hidden")
            launch.assert_not_called()

    def test_every_text_is_plain_and_the_tooltip_static(self):
        with open(os.path.join(ROOT, "BarWidget.qml")) as file:
            qml = file.read()
        self.assertEqual(re.findall(r"\bText \{\n\s*(.*)", qml), ["textFormat: Text.PlainText"])
        for value in re.findall(r"tooltipText: (.*)", qml):
            self.assertRegex(value, r'^strings\.t\("[a-z.]+"\)$')


if __name__ == "__main__":
    unittest.main()
