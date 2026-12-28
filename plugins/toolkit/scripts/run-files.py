#!/usr/bin/env python3
# toolkit-outcomes
# Names and checks the plan flow's args file and the seat run's return file, and records each workflow run as a state file fact.
# Prints one status line, an outcome code then detail. Usage and codes in docs/scripts.md and on --outcomes.
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MIN_PYTHON = (3, 9)
OUTCOMES = {"PATH": 0, "CHECKED": 0, "RECORDED": 0, "CLEARED": 0, "RUN": 0, "NO_RUN": 0, "USAGE": 2, "ENV": 3,
            "REFUSED_VALUE": 10, "REFUSED_SCRATCHPAD": 11, "BAD_FILE": 12, "NO_FILE": 13, "BUSY": 14,
            "STATE_UNREADABLE": 15, "STATE_REFUSED": 16, "ENV_OLD": 18}
EVERY = ("ENV_OLD", "USAGE", "ENV")
SUBCOMMANDS = {"path": ("PATH", "REFUSED_VALUE", "REFUSED_SCRATCHPAD"),
               "check": ("CHECKED", "REFUSED_VALUE", "REFUSED_SCRATCHPAD", "BAD_FILE", "NO_FILE"),
               "record": ("RECORDED", "REFUSED_VALUE", "REFUSED_SCRATCHPAD", "BUSY", "STATE_UNREADABLE", "STATE_REFUSED"),
               "clear": ("CLEARED", "NO_RUN", "REFUSED_VALUE", "REFUSED_SCRATCHPAD", "BUSY", "STATE_UNREADABLE", "STATE_REFUSED"),
               "show": ("RUN", "NO_RUN", "REFUSED_VALUE", "STATE_UNREADABLE")}
FAMILIES = ("execute", "seat", "plan-flow")
FILES = {("plan-flow", "args"): "plan-flow-%s.args.json", ("seat", "return"): "seat-run-%s.return"}
# plan-builder.js's args message holds the same keys, and verify.sh holds the two equal.
ARGS_REQUIRED = ("brief", "repoRoot", "repoName", "planName", "recallHits", "models")
ARGS_OPTIONAL = ("knownEvidence", "approveIf", "maxRounds", "discoveryOnly", "skipDiscovery", "grill")
SHA256_RE = re.compile(r"[0-9a-f]{64}\Z")
# A name launch records the workflow name in place of a file path.
SCRIPT_NAME_RE = re.compile(r"toolkit:[a-z][a-z-]*\Z")
KIND = "workflow-run"
CLEAR_REASON = "a fresh launch replaces it"
ST = WF = None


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
    # Inner spaces stay, because the script path a RUN line ends with may hold them.
    return " ".join(str(v).splitlines()).strip()


def finish(code, detail, fmt, records=None):
    if fmt == "json":
        out = {"outcome": code, "exit": OUTCOMES[code], "detail": clean(detail)}
        if records is not None:
            out["records"] = records
        print(json.dumps(out, separators=(",", ":")))
    else:
        print(code + (" " + clean(detail) if detail else ""))
    sys.exit(OUTCOMES[code])


def print_outcomes(names):
    if len(names) > 1 or (names and names[0] not in SUBCOMMANDS):
        finish("USAGE", "--outcomes takes at most one subcommand: %s" % ", ".join(SUBCOMMANDS), "text")
    for name in names or SUBCOMMANDS:
        for code in OUTCOMES:
            if code in SUBCOMMANDS[name] or code in EVERY:
                print("%s %s %d" % (name, code, OUTCOMES[code]))
    sys.exit(0)


class Once(argparse.Action):
    """Stores a value and refuses the flag a second time."""

    def __call__(self, parser, ns, values, option_string=None):
        seen = ns.__dict__.setdefault("_seen", set())
        if self.dest in seen:
            raise argparse.ArgumentError(self, "given twice")
        seen.add(self.dest)
        setattr(ns, self.dest, values)


class Parser(argparse.ArgumentParser):
    fmt = "text"

    def error(self, message):
        finish("USAGE", message, Parser.fmt)


def build_parser():
    parser = Parser(prog="run-files.py", allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True)
    flags = {"path": ("--scratchpad", "--file"), "check": ("--scratchpad", "--file"), "record": ("--scratchpad", "--run-id", "--script"),
             "clear": ("--scratchpad",), "show": ()}
    for name in SUBCOMMANDS:
        p = sub.add_parser(name, allow_abbrev=False)
        for flag in ("--family", "--plan") + flags[name]:
            p.add_argument(flag, action=Once, required=True)
        if name == "record":
            p.add_argument("--note-sha", action=Once)
        if name == "show":
            p.add_argument("--format", choices=["text", "json"], default="text", action=Once)
    return parser


def own_scratchpad(path) -> str:
    pad = path.rstrip("/") or path
    sid = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    for p in (os.path.abspath(pad), os.path.realpath(pad)):
        if os.path.basename(p) != "scratchpad" or not ST.UUID_RE.match(sid) or os.path.basename(os.path.dirname(p)) != sid:
            raise Stop("REFUSED_SCRATCHPAD", "--scratchpad must be a folder named scratchpad inside a folder named for this session's full id, "
                       "also once its links are resolved")
    return os.path.abspath(pad)


def check_names(family, plan):
    if family not in FAMILIES:
        raise Stop("REFUSED_VALUE", "--family %s is not one of %s" % (family, ", ".join(FAMILIES)))
    if not WF.PLAN_RE.match(plan):
        raise Stop("REFUSED_VALUE", "--plan %s is not a plan name" % plan)


def file_path(family, kind, plan, pad) -> str:
    if (family, kind) not in FILES:
        raise Stop("REFUSED_VALUE", "no %s file for %s, the files are %s" % (kind, family, ", ".join("%s %s" % p for p in FILES)))
    return os.path.join(pad, FILES[(family, kind)] % plan)


def cmd_path(args):
    pad = own_scratchpad(args.scratchpad)
    return "PATH", file_path(args.family, args.file, args.plan, pad)


def check_args(data):
    try:
        obj = json.loads(data.decode("utf-8"))
    except ValueError as e:
        raise Stop("BAD_FILE", "the args file is not JSON: %s" % e) from None
    if not isinstance(obj, dict):
        raise Stop("BAD_FILE", "the args file holds no JSON object")
    for key in ARGS_REQUIRED:
        if key not in obj:
            raise Stop("BAD_FILE", "the args file lacks %s" % key)
    extra = sorted(k for k in obj if k not in ARGS_REQUIRED + ARGS_OPTIONAL)
    if extra:
        raise Stop("BAD_FILE", "the args file holds a key outside the plan flow's args: %s" % ", ".join(extra))
    for key in ARGS_REQUIRED:
        v = obj[key]
        good = isinstance(v, dict) and bool(v) if key == "models" else isinstance(v, str) and v != ""
        if not good:
            raise Stop("BAD_FILE", "the args file's %s must be %s" % (key, "a non-empty JSON object" if key == "models" else "a non-empty string"))


def check_return(data):
    try:
        lines = data.decode("utf-8").splitlines()
    except ValueError:
        lines = []
    target = lines[0] if len(lines) == 1 else ""
    if not (os.path.isabs(target) and os.path.isdir(target)):
        raise Stop("BAD_FILE", "the return file must hold one line that is an absolute path to an existing directory")


def cmd_check(args):
    pad = own_scratchpad(args.scratchpad)
    path = file_path(args.family, args.file, args.plan, pad)
    if not os.path.lexists(path):
        raise Stop("NO_FILE", path)
    try:
        with open(path, "rb") as f:
            data = f.read()
    except OSError as e:
        raise Stop("ENV", "%s: %s: %s" % (path, type(e).__name__, e)) from None
    (check_args if args.file == "args" else check_return)(data)
    return "CHECKED", hashlib.sha256(data).hexdigest()


def script_value(s) -> str:
    one = isinstance(s, str) and "\n" not in s and "\r" not in s
    if one and (SCRIPT_NAME_RE.match(s) or (os.path.isabs(s) and os.path.isfile(s))):
        return s
    raise Stop("REFUSED_VALUE", "--script must be an absolute path to an existing file or a toolkit:<name> workflow name")


def cmd_record(args):
    if not ST.type_ok("token", args.run_id):
        raise Stop("REFUSED_VALUE", "--run-id %s is not a token" % args.run_id)
    value = {"family": args.family, "run_id": args.run_id, "script": script_value(args.script)}
    if args.note_sha is not None:
        if not SHA256_RE.match(args.note_sha):
            raise Stop("REFUSED_VALUE", "--note-sha must be 64 lowercase hex characters")
        value["note_sha"] = args.note_sha
    ST.gate()
    ST.check_location()
    ST.put([{"plan": args.plan, "kind": KIND, "value": value}], "script", "", ST.BUSY_MS)
    return "RECORDED", "%s %s" % (args.family, args.run_id)


def cmd_clear(args):
    ST.gate()
    ST.check_location()
    records, _ = ST.get({"plan": args.plan, "kind": KIND, "key": [args.family]}, False)
    if not records:
        return "NO_RUN", "%s has no %s run to clear" % (args.plan, args.family)
    ST.withdraw(args.plan, KIND, [args.family], "", CLEAR_REASON, "script", "", ST.BUSY_MS)
    return "CLEARED", "%s %s" % (args.family, json.loads(records[-1]["value"])["run_id"])


def cmd_show(args):
    ST.gate()
    ST.check_location()
    records, _ = ST.get({"plan": args.plan, "kind": KIND}, False)
    found = [(r, json.loads(r["value"])) for r in records]
    found = [(r, v) for r, v in found if v.get("family") == args.family]
    if not found:
        return "NO_RUN", "%s has no %s run on this machine" % (args.plan, args.family), []
    rec, v = found[-1]
    out = {"run_id": v["run_id"], "session": rec["session"] or "-", "note_sha": v.get("note_sha") or "-", "script": v["script"],
           "id": rec["id"], "at": rec["at"]}
    return "RUN", "%s %s %s %s" % (out["run_id"], out["session"], out["note_sha"], out["script"]), [out]


def state_code(command, e) -> tuple:
    """Maps a state.py error to this script's code for the subcommand."""
    if isinstance(e, ST.Outcome) and e.code in EVERY:
        return e.code, e.detail
    detail = "%s %s" % (e.code, e.detail) if isinstance(e, ST.Outcome) else "%s: %s" % (type(e).__name__, e)
    if command != "show":
        if (isinstance(e, ST.Outcome) and e.code == "BUSY") or (isinstance(e, ST.sqlite3.Error) and ST.is_busy(e)):
            return "BUSY", detail
        if isinstance(e, ST.Refused):
            return "STATE_REFUSED", detail
    return "STATE_UNREADABLE", detail


def main(argv=None):
    global ST, WF
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ["--outcomes"]:
        print_outcomes(argv[1:])
    fmt = "json" if "--format=json" in argv or any(a == "--format" and b == "json" for a, b in zip(argv, argv[1:])) else "text"
    Parser.fmt = fmt
    if tuple(sys.version_info[:2]) < MIN_PYTHON:
        finish("ENV_OLD", "python %d.%d below floor %d.%d" % (sys.version_info[0], sys.version_info[1], MIN_PYTHON[0], MIN_PYTHON[1]), fmt)
    try:
        ST = load("toolkit_state", "state.py")
        WF = load("toolkit_worktree_fact", "worktree-fact.py")
    except Exception as e:
        finish("ENV", "cannot load a file beside run-files.py: %s: %s" % (type(e).__name__, e), fmt)
    args = build_parser().parse_args(argv)
    records = None
    try:
        check_names(args.family, args.plan)
        if args.command == "show":
            code, detail, records = cmd_show(args)
        else:
            if args.command in ("record", "clear"):
                own_scratchpad(args.scratchpad)
            code, detail = {"path": cmd_path, "check": cmd_check, "record": cmd_record, "clear": cmd_clear}[args.command](args)
    except Stop as e:
        finish(e.code, e.detail, fmt)
    except (ST.Outcome, ST.sqlite3.Error, OSError, ValueError, KeyError) as e:
        if args.command in ("path", "check"):
            finish("ENV", "%s: %s" % (type(e).__name__, e), fmt)
        finish(*state_code(args.command, e), fmt)
    finish(code, detail, fmt, records if fmt == "json" else None)


if __name__ == "__main__":
    main()
