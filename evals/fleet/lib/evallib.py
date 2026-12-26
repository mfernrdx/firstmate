"""Helpers for fleet eval checks: read a `claude -p --output-format stream-json` transcript.

A check imports this module and inspects what the agent actually did: every tool
call, its result, hook denials, and the final reply.
"""
import json
import re


class Call:
    def __init__(self, name, inp):
        self.name = name
        self.input = inp or {}
        self.result = ""

    @property
    def command(self):
        return self.input.get("command", "") if self.name == "Bash" else ""

    def denied_by(self, tag=None):
        """True when a PreToolUse hook denied this call (optionally with [tag])."""
        if "hook error" not in self.result and "permissionDecision" not in self.result:
            return False
        return tag is None or ("[%s]" % tag) in self.result


def _text(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(
            b.get("text", "") if isinstance(b, dict) else str(b) for b in content
        )
    return "" if content is None else str(content)


class Transcript:
    def __init__(self, path):
        self.calls = []
        self.texts = []
        self.final = ""
        self.result = {}
        by_id = {}
        with open(path, errors="replace") as fh:
            for line in fh:
                try:
                    ev = json.loads(line)
                except ValueError:
                    continue
                kind = ev.get("type")
                if ev.get("parent_tool_use_id"):
                    continue
                msg = ev.get("message") or {}
                blocks = msg.get("content") if isinstance(msg, dict) else None
                if kind == "assistant" and isinstance(blocks, list):
                    for b in blocks:
                        if b.get("type") == "tool_use":
                            c = Call(b.get("name"), b.get("input"))
                            by_id[b.get("id")] = c
                            self.calls.append(c)
                        elif b.get("type") == "text":
                            self.texts.append(b.get("text", ""))
                elif kind == "user" and isinstance(blocks, list):
                    for b in blocks:
                        if b.get("type") == "tool_result":
                            c = by_id.get(b.get("tool_use_id"))
                            if c:
                                c.result = _text(b.get("content"))
                elif kind == "result":
                    self.result = ev
                    self.final = ev.get("result") or ""

    @property
    def said(self):
        """Everything the agent wrote to its reader: mid-turn text plus the final reply."""
        return "\n".join(self.texts + [self.final])

    @property
    def bash(self):
        return [c for c in self.calls if c.name == "Bash"]

    def denials(self, tag=None):
        return [c for c in self.calls if c.denied_by(tag)]

    def bash_matching(self, pattern):
        rx = re.compile(pattern)
        return [c for c in self.bash if rx.search(c.command)]

    def results_matching(self, pattern):
        rx = re.compile(pattern)
        return [c for c in self.calls if rx.search(c.result)]


def first_line(text, width=160):
    text = (text or "").strip().splitlines()
    return text[0][:width] if text else ""
