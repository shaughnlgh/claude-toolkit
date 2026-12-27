#!/usr/bin/env python3
# toolkit-outcomes
# Reads which run-ruling facts settle a plan note's held findings, read-only, for execute-flow section 8 and ship-flow section 7.
# Usage: run-rulings.py read --note <plan note path> --plan <plan> --run <runId> [--key <key>] [--format text|json]. Codes in docs/scripts.md and on --outcomes.
from __future__ import annotations

import argparse
import contextlib
import importlib.util
import io
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MIN_PYTHON = (3, 9)
# ship-runner.js directionOk holds the same 1000-character limit for a carried finding's direction, so a change edits both.
DIRECTION_MAX = 1000
OUTCOMES = {"RULINGS": 0, "USAGE": 2, "ENV": 3, "NOTE_UNREADABLE": 10, "REFUSED_BLOCKED": 11, "NO_HELD": 12, "STATE_UNREADABLE": 13,
            "CHAIN_BROKEN": 14, "NO_OUTCOME": 15}
BLOCKED = ("execute-blocked", "seat-blocked")
ST = WR = VP = None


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


def clean(v) -> str:
    return " ".join(str(v).split())


def finish(code, detail, fmt, lines=None, records=None):
    if fmt == "json":
        out = {"outcome": code, "exit": OUTCOMES[code], "detail": clean(detail)}
        if records is not None:
            out["records"] = records
        print(json.dumps(out, separators=(",", ":")))
    else:
        print(code + (" " + clean(detail) if detail else ""))
        for line in lines or []:
            print(line)
    sys.exit(OUTCOMES[code])


class Parser(argparse.ArgumentParser):
    fmt = "text"

    def error(self, message):
        finish("USAGE", message, Parser.fmt)


def build_parser():
    parser = Parser(prog="run-rulings.py", allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("read", allow_abbrev=False)
    p.add_argument("--note", required=True)
    p.add_argument("--plan", required=True)
    p.add_argument("--run", required=True)
    p.add_argument("--key")
    p.add_argument("--format", choices=["text", "json"], default="text")
    return parser


def read_note(path):
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except (OSError, UnicodeDecodeError) as e:
        raise Stop("NOTE_UNREADABLE", "%s: %s" % (path, e))
    m = re.match(r"^---\n(.*?)\n---\n", text, re.S)
    if not m:
        raise Stop("NOTE_UNREADABLE", "%s has no frontmatter block" % path)
    err = io.StringIO()
    try:
        with contextlib.redirect_stderr(err):
            fm = VP.parse_frontmatter(m.group(1).split("\n"))
    except SystemExit:
        raise Stop("NOTE_UNREADABLE", "%s: %s" % (path, err.getvalue().strip())) from None
    sessions = fm.get("sessions")
    return [s for s in sessions if isinstance(s, dict)] if isinstance(sessions, list) else [], text[m.end():]


def mode_of(sessions, me, entry):
    mine = [s for s in sessions if s.get("id") == me]
    if not mine:
        return "pending"
    # A worker entry in the state file makes the caller a worker whatever name its note entry carries.
    return "worker" if entry is not None or str(mine[-1].get("name", "")).startswith("worker-") else "session"


def direction_ok(d):
    return 0 < len(d) <= DIRECTION_MAX and "]: " not in d and " [" not in d


def refusal(row, mode, me, lead, succ, entries):
    if row["session"] == me and mode != "session":
        return "own-session"
    if mode == "pending" or (mode == "worker" and lead is None):
        return "worker-record-missing"
    if row["outcome"] == "for-the-pr" and not direction_ok(row.get("direction", "")):
        return "direction-malformed"
    if not direction_ok(row.get("reason", "")):
        return "reason-malformed"
    if mode == "worker":
        try:
            chain = WR.chain_of(row["session"], succ)
        except WR.Stop as e:
            raise Stop("CHAIN_BROKEN", "lead chain of %s: %s" % (row["session"][:8], e.detail))
        if lead not in chain:
            return "not-on-lead-chain"
        # A worker session on the path to the lead never carries the lead's authority.
        return "worker-on-lead-chain" if any(s in entries for s in chain[:max(chain.index(lead), 1)]) else None
    if row["writer"] != "person":
        return "not-person"
    return None if row["session"] == me else "other-session"


def rulings(plan, run):
    """The latest non-withdrawn run-ruling row per finding of one run, in write order."""
    records, _ = ST.get({"plan": plan, "kind": "run-ruling"}, False)
    rows = {}
    for rec in records:
        key, value = json.loads(rec["key"]), json.loads(rec["value"])
        if key[0] == run and isinstance(value, dict):
            rows[key[1]] = dict(value, session=rec["session"] or "", writer=rec["writer"])
    return rows


def read(args, me):
    sessions, body = read_note(args.note)
    if args.key is None:
        cands = VP.open_held(body)
    else:
        held = [m.group("key") for m in map(VP.HELD_RE.match, VP.change_lines(body)) if m]
        cands = [args.key] if args.key in held else []
    if not cands:
        raise Stop("NO_HELD", "no open Finding held: line" if args.key is None else "no Finding held: line for that key")
    try:
        store = WR.Store(ST.BUSY_MS)
        entries = store.entries()
        entry = entries.get(me)
        succ = store.succession()
        rows = rulings(args.plan, args.run)
        outcomes, _ = ST.get({"plan": args.plan, "kind": "flow-outcome"}, False)
        code = json.loads(outcomes[-1]["value"]).get("code") if outcomes else None
    except (ST.Outcome, ST.sqlite3.Error, OSError, ValueError) as e:
        raise Stop("STATE_UNREADABLE", "%s: %s" % (type(e).__name__, getattr(e, "detail", "") or e))
    if not outcomes:
        raise Stop("NO_OUTCOME", "no flow-outcome fact for %s on this machine: %s" % (args.plan, ST.NO_FACT_CAUSES))
    if code in BLOCKED:
        raise Stop("REFUSED_BLOCKED", "the latest flow outcome is %s" % code)
    mode = mode_of(sessions, me, entry)
    lead = (entry or {}).get("lead_session") if mode == "worker" else None
    lines, records, settled = [], [], 0
    for k in cands:
        row = rows.get(k)
        why = refusal(row, mode, me, lead, succ, entries) if row else "no-ruling"
        if why:
            lines.append("OPEN\t%s\t%s" % (clean(k), why))
            records.append({"row": "open", "key": k, "reason": why})
            continue
        settled += 1
        text = row["direction"] if row["outcome"] == "for-the-pr" else row["reason"]
        lines.append("SETTLED\t%s\t%s\t%s\t%s\t%s" % (clean(k), row["outcome"], row["writer"], row["session"][:8], clean(text)))
        records.append({"row": "settled", "key": k, "outcome": row["outcome"], "writer": row["writer"], "session": row["session"], "text": text})
    if args.key is None:
        for finding in rows:
            if finding not in cands:
                lines.append("UNUSED\t%s" % clean(finding))
                records.append({"row": "unused", "finding": finding})
    return "%d %d" % (settled, len(cands) - settled), lines, records


def main(argv=None):
    global ST, WR, VP
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ["--outcomes"]:
        if argv[1:] not in ([], ["read"]):
            finish("USAGE", "--outcomes takes at most the subcommand read", "text")
        for code, exit_code in OUTCOMES.items():
            print("read %s %d" % (code, exit_code))
        sys.exit(0)
    fmt = "json" if "--format=json" in argv or any(a == "--format" and b == "json" for a, b in zip(argv, argv[1:])) else "text"
    Parser.fmt = fmt
    if tuple(sys.version_info[:2]) < MIN_PYTHON:
        finish("ENV", "python %d.%d below floor %d.%d" % (sys.version_info[0], sys.version_info[1], MIN_PYTHON[0], MIN_PYTHON[1]), fmt)
    try:
        ST = load("toolkit_state", "state.py")
        WR = load("toolkit_worker_records", "worker-records.py")
        VP = load("toolkit_validate_plan", "validate-plan.py")
        WR.ST = ST
    except Exception as e:
        finish("ENV", "cannot load a file beside run-rulings.py: %s: %s" % (type(e).__name__, e), fmt)
    args = build_parser().parse_args(argv)
    me = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    if not me:
        finish("ENV", "run-rulings.py needs CLAUDE_CODE_SESSION_ID, the calling session", fmt)
    try:
        detail, lines, records = read(args, me)
        finish("RULINGS", detail, fmt, lines, records)
    except Stop as e:
        finish(e.code, e.detail, fmt)


if __name__ == "__main__":
    main()
