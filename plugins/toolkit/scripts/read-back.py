#!/usr/bin/env python3
# toolkit-outcomes
# Prints the user's own typed turns and answered question forms from the calling session's own transcript, from before its newest compaction, and marks slash commands, ! inputs, session prompts and turns whose pasted text cannot be set apart as items that never count.
# Prints one status line, an outcome code then detail, then the items. Writes nothing. Usage and codes in docs/scripts.md and on --outcomes.
from __future__ import annotations

import argparse
import glob
import importlib.util
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MIN_PYTHON = (3, 9)
OUTCOMES = {"READBACK": 0, "NONE": 0, "USAGE": 2, "ENV": 3, "NOTSELF": 10, "NOTRANSCRIPT": 11, "AMBIGUOUS": 12, "WORKER": 13, "ENV_OLD": 18}
DEFAULT_LIMIT = 60
OPEN_RE = re.compile(r'<pasted_content id="([^"<>]+)">')
PASTE_TAG_RE = re.compile(r"<\s*(?:/\s*)?pasted[\s_-]*content", re.I)
FORM_KEYS = {"questions", "answers", "annotations"}
PROMPT_LINE = "[a prompt that started or resumed this session, not counted]"
UNSURE_PASTE_LINE = "[a turn whose pasted text cannot be set apart from typed words, not counted]"
ST = WR = None


class Stop(Exception):
    def __init__(self, code, detail=""):
        super().__init__(detail)
        self.code = code
        self.detail = detail


def load(name, rel):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, rel))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def finish(code, detail=""):
    print(code + (" " + " ".join(str(detail).split()) if detail else ""))
    sys.exit(OUTCOMES[code])


class Parser(argparse.ArgumentParser):
    def error(self, message):
        finish("USAGE", message)


def limit_n(v):
    if not re.fullmatch(r"[0-9]{1,6}", v) or int(v) < 1:
        raise argparse.ArgumentTypeError("--limit takes a whole number from 1")
    return int(v)


def build_parser():
    p = Parser(prog="read-back.py", allow_abbrev=False)
    p.add_argument("--scratchpad", action=WR.Once, required=True)
    p.add_argument("--all", action=WR.Once, nargs=0, default=False)
    p.add_argument("--limit", action=WR.Once, type=limit_n, default=DEFAULT_LIMIT)
    return p


def own_id(scratchpad):
    sid = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    pad = scratchpad.rstrip("/")
    if not ST.UUID_RE.match(sid) or os.path.basename(pad) != "scratchpad" or os.path.basename(os.path.dirname(pad)) != sid:
        raise Stop("NOTSELF", "run it only from this session with its own scratchpad")
    return sid


def transcript(sid):
    root = str(ST.config_dir() / "projects")
    hits = sorted(p for p in glob.glob(os.path.join(glob.escape(root), "*", glob.escape(sid) + ".jsonl")) if os.path.isfile(p))
    if not hits:
        raise Stop("NOTRANSCRIPT", "no file %s" % os.path.join(root, "*", sid + ".jsonl"))
    if len(hits) > 1:
        raise Stop("AMBIGUOUS", "two transcripts hold this session id: %s and %s" % (hits[0], hits[1]))
    return os.path.realpath(hits[0])


def tag(text, name):
    m = re.search(r"<%s>(.*?)</%s>" % (name, name), text, re.S)
    return m.group(1).strip() if m else ""


def pasted(inner):
    inner = inner.strip("\n")
    return "[pasted text, %d lines, not typed by the user]" % (inner.count("\n") + 1 if inner else 0)


def typed(text):
    m = PASTE_TAG_RE.search(text)
    if not m:
        return "typed", [text]
    # A block can only open at the first tag, since every exact opening tag is one.
    o = OPEN_RE.match(text, m.start())
    if not o:
        return "pasted", [UNSURE_PASTE_LINE]
    close = '</pasted_content id="%s">' % o.group(1)
    q = text.find(close, o.end())
    if q == -1 or PASTE_TAG_RE.search(text, q + len(close)):
        return "pasted", [UNSURE_PASTE_LINE]
    return "typed", [text[:m.start()] + pasted(text[o.end():q]) + text[q + len(close):]]


def note_calls(rec, sid, calls):
    content = rec.get("message", {}).get("content") if isinstance(rec.get("message"), dict) else None
    if rec.get("isSidechain") or rec.get("sessionId") != sid or not isinstance(content, list):
        return
    for c in content:
        if isinstance(c, dict) and c.get("type") == "tool_use" and c.get("name") == "AskUserQuestion" and isinstance(c.get("id"), str):
            calls[c["id"]] = c.get("input")


def form(rec, content, calls):
    tur = rec.get("toolUseResult")
    if not isinstance(tur, dict) or set(tur) != FORM_KEYS or not isinstance(tur.get("answers"), dict):
        return None
    res = next((c for c in content if isinstance(c, dict) and c.get("type") == "tool_result"), None)
    if res is None or res.get("is_error") or not isinstance(res.get("tool_use_id"), str):
        return None
    call = calls.get(res["tool_use_id"])
    if not isinstance(call, dict) or "answers" in call:
        return None
    lines = []
    for q, a in tur["answers"].items():
        if isinstance(q, str) and isinstance(a, str):
            lines += ["question: " + q, "answer: " + a]
    return ("form", lines) if lines else None


def kind_of(rec, text):
    origin = rec.get("origin")
    human = isinstance(origin, dict) and origin.get("kind") == "human"
    local = rec.get("rowSource") == "local" and origin is None
    head = text.lstrip()
    if head.startswith("<command-message>") and human or head.startswith("<command-name>") and local:
        name = (tag(text, "command-name") or tag(text, "command-message")).lstrip("/")
        args = tag(text, "command-args")
        return "slash", ["[a slash command, not counted]", "/" + name + (" " + args if args else "")]
    if head.startswith("<bash-input>") and local:
        return "bang", ["[a ! input, not counted]", "! " + tag(text, "bash-input")]
    if human and rec.get("promptSource") in ("typed", "queued"):
        return typed(text)
    return None


def item(rec, sid, calls):
    if rec.get("type") != "user" or rec.get("isSidechain") or rec.get("isMeta") or rec.get("sessionId") != sid:
        return None
    ts = WR.rec_ts(rec)
    content = rec.get("message", {}).get("content") if isinstance(rec.get("message"), dict) else None
    if ts is None:
        return None
    if isinstance(content, list):
        found = form(rec, content, calls)
    elif not isinstance(content, str) or not content.strip() or rec.get("isCompactSummary") or "toolUseResult" in rec:
        return None
    else:
        found = kind_of(rec, content)
        if found and rec.get("sessionKind") == "bg":
            found = ("prompt", [PROMPT_LINE])
    return (ts,) + found if found else None


def scan(path, sid):
    items, calls, cut = [], {}, None
    with open(path, "rb") as f:
        for raw in f:
            rec = WR.loads(raw)
            if rec is None:
                continue
            if rec.get("type") == "system" and rec.get("subtype") == "compact_boundary":
                cut = len(items)
            elif rec.get("type") == "assistant":
                note_calls(rec, sid, calls)
            else:
                found = item(rec, sid, calls)
                if found:
                    items.append(found)
    return items, cut


def main(argv=None):
    global ST, WR
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ["--outcomes"]:
        if argv[1:]:
            finish("USAGE", "--outcomes takes no subcommand")
        for code, n in OUTCOMES.items():
            print("- %s %d" % (code, n))
        sys.exit(0)
    if tuple(sys.version_info[:2]) < MIN_PYTHON:
        finish("ENV_OLD", "python %d.%d below floor %d.%d" % (sys.version_info[0], sys.version_info[1], MIN_PYTHON[0], MIN_PYTHON[1]))
    try:
        ST = load("toolkit_state", "state.py")
        WR = load("toolkit_worker_records", "worker-records.py")
        WR.ST = ST
    except Exception as e:
        finish("ENV", "cannot load a file beside read-back.py: %s: %s" % (type(e).__name__, e))
    args = build_parser().parse_args(argv)
    try:
        sid = own_id(args.scratchpad)
        path = transcript(sid)
        if WR.is_worker_transcript(path):
            raise Stop("WORKER", "%s reads as a worker's transcript" % path)
        items, cut = scan(path, sid)
    except Stop as e:
        finish(e.code, e.detail)
    except OSError as e:
        finish("ENV", "%s: %s" % (type(e).__name__, e))
    if cut is None and not args.all:
        finish("NONE", "no compaction in %s" % path)
    keep = items if args.all else items[:cut]
    shown = keep[-args.limit:]
    print("READBACK %d items from %s" % (len(shown), path))
    for ts, kind, lines in shown:
        print("item %s %s" % (ts, kind))
        for line in "\n".join(lines).split("\n"):
            print("> " + line)
    if len(keep) > len(shown):
        print("more: %d older items not printed" % (len(keep) - len(shown)))
    sys.exit(0)


if __name__ == "__main__":
    main()
