#!/usr/bin/env python3
# toolkit-outcomes
# Records the steps and changed files of a straight to execute note as state file facts, and prints the Done and Owed lines and the ship question.
# Prints one status line, an outcome code then detail, and lines after it. Usage and codes in docs/scripts.md and on --outcomes.
from __future__ import annotations

import argparse
import importlib.util
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MIN_PYTHON = (3, 9)
STEP_KIND, PATH_KIND = "direct-step", "direct-changed-path"
DEFERRABLE = ("tests", "check")
REOWED = ("build", "tests", "red team", "docs")
EARLY_SKIP = "skipped before the seat fix"
FILES = {"text": "direct-step-text-%s.md", "paths": "direct-step-paths-%s.md", "capture": "direct-step-capture-%s.md"}
OLD_REFUSAL = ("the note was started on an older toolkit version: finish it on that version, or start the work again through crawl as a new "
               "plan note")
OUTCOMES = {"WROTE": 0, "OWED": 0, "LATER": 0, "SETTLED": 0, "QUESTION": 0, "USAGE": 2, "ENV": 3,
            "NOTE_UNREADABLE": 10, "REFUSED_VALUE": 11, "REFUSED_NOTE": 12, "STATE_UNREADABLE": 13,
            "STATE_REFUSED": 14, "NOTE_CHANGED": 15, "STEPS_OWED": 16, "NO_CEILING": 17, "ENV_OLD": 18, "UNRECORDED": 19}
EVERY = ("USAGE", "ENV", "ENV_OLD")
SUBCOMMANDS = {"put": ("WROTE", "NOTE_UNREADABLE", "REFUSED_VALUE", "REFUSED_NOTE", "STATE_UNREADABLE", "STATE_REFUSED", "NOTE_CHANGED"),
               "read": ("OWED", "LATER", "SETTLED", "UNRECORDED", "NOTE_UNREADABLE", "REFUSED_VALUE", "REFUSED_NOTE", "STATE_UNREADABLE"),
               "ship-question": ("QUESTION", "STEPS_OWED", "NO_CEILING", "NOTE_UNREADABLE", "REFUSED_VALUE", "REFUSED_NOTE", "STATE_UNREADABLE")}
SHIP_QUESTION = ("Go into the ship flow now, up to the ceiling %s?",
                 "- `run the ship flow` or `yes`: ships the slice up to that ceiling (recommended).",
                 "- `no`: nothing ships. Ask for the ship flow by name when you are ready.")
AFTER_LINE = "the note line is written and the fact is not, run the same call again"
AFTER_FACT = "the fact is written and the status block is not refreshed, run the same call again"
CONTROL_RE = re.compile(r"[\x00-\x1f\x7f]")
ST = VP = NR = WF = STEPS = None
STATE_ERRORS: tuple = ()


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


def finish(code, detail="", lines=()):
    print(code + (" " + " ".join(str(detail).split()) if detail else ""))
    for line in lines:
        print(line)
    sys.exit(OUTCOMES[code])


def print_outcomes(names):
    if len(names) > 1 or (names and names[0] not in SUBCOMMANDS):
        finish("USAGE", "--outcomes takes at most one subcommand: %s" % ", ".join(SUBCOMMANDS))
    for name in names or SUBCOMMANDS:
        for code in OUTCOMES:
            if code in SUBCOMMANDS[name] or code in EVERY:
                print("%s %s %d" % (name, code, OUTCOMES[code]))
    sys.exit(0)


class Parser(argparse.ArgumentParser):
    def error(self, message):
        finish("USAGE", message)


def build_parser():
    parser = Parser(prog="direct-steps.py", allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True)
    subs = {name: sub.add_parser(name, allow_abbrev=False) for name in SUBCOMMANDS}
    for p in subs.values():
        p.add_argument("--note", required=True)
        p.add_argument("--plan", required=True)
    p = subs["put"]
    p.add_argument("--scratchpad", required=True)
    p.add_argument("--step", choices=STEPS)
    p.add_argument("--state", choices=("done", "skipped", "later", "deferred"))
    for flag in ("--e2e-skip", "--paths", "--reopen"):
        p.add_argument(flag, action="store_true")
    p = subs["read"]
    p.add_argument("--scratchpad")
    p.add_argument("--capture", action="store_true")
    p.add_argument("--since-reopen", action="store_true")
    return parser


def state_call(fn, *args):
    try:
        return fn(*args)
    except STATE_ERRORS as e:
        raise Stop("STATE_UNREADABLE", "%s: %s" % (type(e).__name__, getattr(e, "detail", "") or e))


def step_rows(plan, history=False) -> list:
    rows, _ = state_call(ST.get, {"plan": plan, "kind": STEP_KIND}, history)
    return [dict(r, v=json.loads(r["value"])) for r in rows]


def old_version(plan, body) -> bool:
    # A Step done, Step later or Changed path line marks a note this version does not run, unless the plan already holds a step fact.
    if not any(l.startswith(("Step done:", "Step later:", "Changed path:")) for l in VP.change_lines("\n".join(body))):
        return False
    return not step_rows(plan)


def straight(args) -> dict:
    note = NR.read_note(args.note, args.plan)
    fm = note["fm"]
    if fm.get("route") != "execute":
        raise Stop("REFUSED_NOTE", "route is not execute, older route values finish on the older version")
    if fm.get("status") != "in-progress":
        raise Stop("REFUSED_NOTE", "status is not in-progress")
    if WF.several(fm):
        raise Stop("REFUSED_NOTE", "a several-repos note, the route builds one repo")
    if old_version(args.plan, note["body"]):
        raise Stop("REFUSED_NOTE", OLD_REFUSAL)
    return note


def check_pad(pad):
    try:
        ST.scratchpad_path(pad)
    except ValueError as e:
        raise Stop("REFUSED_VALUE", str(e)) from None


def scratch_file(pad, kind, plan) -> str:
    check_pad(pad)
    path = os.path.join(pad, FILES[kind] % plan)
    if os.path.islink(path) or not os.path.isfile(path):
        raise Stop("REFUSED_VALUE", "%s is not a regular file in the scratchpad" % (FILES[kind] % plan))
    return path


def file_lines(path) -> list:
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.read().split("\n")
    except (OSError, UnicodeDecodeError) as e:
        raise Stop("REFUSED_VALUE", "%s cannot be read as UTF-8 text: %s" % (os.path.basename(path), e))
    while lines and lines[-1] == "":
        lines.pop()
    return lines


def one_line(path) -> str:
    lines = file_lines(path)
    if len(lines) != 1 or not lines[0].strip() or CONTROL_RE.search(lines[0]) or NR.MARKER in lines[0]:
        raise Stop("REFUSED_VALUE", "%s must hold one non-empty line with no control character and no status block marker"
                   % os.path.basename(path))
    return lines[0]


def repo_path(p) -> str:
    parts = p.split("/")
    if (p.startswith("/") or any(s in ("", "..") for s in parts) or CONTROL_RE.search(p)
            or p.startswith(".claude/worktrees/")):
        raise Stop("REFUSED_VALUE", "%r is not a repo-relative path outside .claude/worktrees/" % p)
    return p


def path_list(path) -> list:
    out = []
    for p in file_lines(path):
        if repo_path(p) not in out:
            out.append(p)
    return out


def states(plan) -> dict:
    state = {s: "owed" for s in STEPS}
    for r in step_rows(plan):
        state[r["v"]["step"]] = "owed" if r["v"]["state"] == "reopened" else r["v"]["state"]
    return state


def reopen_facts(plan) -> tuple:
    current, latest = states(plan), {r["v"]["step"]: r["v"]["state"] for r in step_rows(plan)}
    steps = [s for s in REOWED if s == "build" or current[s] == "done" or latest.get(s) == "reopened"]
    kept = [s for s in REOWED[1:] if current[s] == "skipped"]
    build = [r["v"]["state"] for r in step_rows(plan, True) if r["v"]["step"] == "build" and r["v"]["state"] != "reopened"]
    named = [s + (" (was skipped)" if s == "build" and build[-1:] == ["skipped"] else "") for s in steps]
    what = "reopened " + ", ".join(named) + (" (kept skipped: %s)" % ", ".join(kept) if kept else "")
    return [{"step": s, "state": "reopened"} for s in steps], what


def reopen_cut(plan) -> int:
    return max([r["id"] for r in step_rows(plan, True) if r["v"]["state"] == "reopened"] or [0])


def note_lines(step, state, text, e2e) -> list:
    # dual write: direct-step. The Step skipped and Validation deferred lines stay for ship-flow and execute-flow, which read them as text.
    if state == "skipped":
        out = ["Step skipped: check (e2e: skip)"] if e2e else ['Step skipped: %s: "%s"' % (step, text)]
        return out + (['Remember: skipped by the user: "%s"' % text] if step == "remember" else [])
    if state == "deferred":
        return ["Validation deferred: %s (needs the seat)" % step]
    return []


def write(note, plan, lines):
    latest, history = NR.facts(plan)
    body, _ = NR.place(note["body"], NR.render(latest, history, note["fm"]), note["offset"])
    text = NR.compose(note["fm_lines"], NR.append_lines(body, lines))
    if text != note["text"]:
        NR.write_note(note, text)


def put_args(args):
    entry = args.step is not None or args.state is not None
    if (args.reopen or args.paths) and entry:
        raise Stop("REFUSED_VALUE", "--reopen and --paths take no --step or --state")
    if args.reopen and args.paths:
        raise Stop("REFUSED_VALUE", "--reopen and --paths go in separate calls")
    if not (args.reopen or args.paths) and (args.step is None or args.state is None):
        raise Stop("USAGE", "put takes --step with --state, or --paths, or --reopen")
    if args.state == "deferred" and args.step not in DEFERRABLE:
        raise Stop("REFUSED_VALUE", "only %s are deferred to the seat" % " and ".join(DEFERRABLE))
    if args.e2e_skip and not (args.step == "check" and args.state == "skipped"):
        raise Stop("REFUSED_VALUE", "--e2e-skip goes only with --step check --state skipped")
    check_pad(args.scratchpad)


def cmd_put(args):
    put_args(args)
    NR.lock_note(args.note, "STATE_REFUSED")
    note = straight(args)
    if args.paths:
        facts = [{"kind": PATH_KIND, "value": {"path": p}} for p in path_list(scratch_file(args.scratchpad, "paths", args.plan))]
        if not facts:
            raise Stop("REFUSED_VALUE", "%s names no path" % (FILES["paths"] % args.plan))
        lines, what = [], "%d changed paths" % len(facts)
    elif args.reopen:
        values, what = reopen_facts(args.plan)
        facts, lines = [{"kind": STEP_KIND, "value": v} for v in values], []
    else:
        value = {"step": args.step, "state": args.state}
        text = None
        if args.e2e_skip:
            value["text"] = "e2e: skip"
        elif args.state != "deferred":
            text = value["text"] = one_line(scratch_file(args.scratchpad, "text", args.plan))
        facts = [{"kind": STEP_KIND, "value": value}]
        lines, what = note_lines(args.step, args.state, text, args.e2e_skip), "%s %s" % (args.step, args.state)
    facts = [dict(f, plan=args.plan) for f in facts]
    latest, history = NR.facts(args.plan)
    # A dry run of the note writes below, so a note the writer refuses stops the put before any fact is written.
    NR.append_lines(NR.place(note["body"], NR.render(latest, history, note["fm"]), note["offset"])[0], lines)
    try:
        ST.check_location()
    except ST.Outcome as e:
        raise Stop("STATE_REFUSED", "%s %s" % (e.code, e.detail))
    if not os.environ.get("CLAUDE_CODE_SESSION_ID", ""):
        raise Stop("STATE_REFUSED", "a fact needs CLAUDE_CODE_SESSION_ID, nothing was written")
    if lines:
        write(note, args.plan, lines)
        note = straight(args)
    try:
        ST.put(facts, "script", "", ST.BUSY_MS)
    except (ST.Outcome, ST.sqlite3.Error, OSError) as e:
        code = getattr(e, "code", type(e).__name__)
        raise Stop("STATE_REFUSED", "%s %s%s" % (code, getattr(e, "detail", "") or e, ": " + AFTER_LINE if lines else ""))
    try:
        write(note, args.plan, [])
    except (Stop, NR.Stop) as e:
        raise Stop(e.code, "%s: %s" % (AFTER_FACT, e.detail)) from None
    except OSError as e:
        raise Stop("ENV", "%s: %s: %s" % (AFTER_FACT, type(e).__name__, e)) from None
    return "WROTE", what, []


def listing(state, wanted, marks) -> str:
    named = [s + (" (%s)" % state[s] if state[s] in marks else "") for s in STEPS if state[s] in wanted]
    return ", ".join(named) or "none"


def summary(plan):
    state = states(plan)
    owed = [s for s in STEPS if state[s] == "owed"]
    code = "OWED" if owed else "LATER" if "later" in state.values() else "SETTLED"
    cut = reopen_cut(plan)
    shown = dict(state, **{r["v"]["step"]: EARLY_SKIP for r in step_rows(plan)
                       if r["v"]["step"] in REOWED[1:] and r["v"]["state"] == "skipped" and r["id"] < cut})
    lines = ["Done: " + listing(shown, ("done", "skipped", EARLY_SKIP), ("skipped", EARLY_SKIP)),
             "Owed: " + listing(state, ("owed", "later"), ("later",)),
             "Deferred to the seat: " + listing(state, ("deferred",), ())]
    return code, "next " + (owed[0] if owed else "none"), lines


def unrecorded(args) -> list:
    capture = path_list(scratch_file(args.scratchpad, "capture", args.plan))
    if args.since_reopen:
        cut = reopen_cut(args.plan)
        rows, _ = state_call(ST.get, {"plan": args.plan, "kind": PATH_KIND}, True)
        rows = [r for r in rows if r["id"] > cut]
    else:
        rows, _ = state_call(ST.get, {"plan": args.plan, "kind": PATH_KIND}, False)
    known = {json.loads(r["value"]).get("path") for r in rows}
    return [p for p in capture if p not in known]


def cmd_read(args):
    if args.since_reopen and not args.capture:
        raise Stop("USAGE", "--since-reopen goes with --capture")
    if args.capture and args.scratchpad is None:
        raise Stop("USAGE", "--capture needs --scratchpad")
    straight(args)
    code, detail, lines = summary(args.plan)
    missing = unrecorded(args) if args.capture else []
    if missing:
        return "UNRECORDED", detail, lines + ["unrecorded: " + p for p in missing]
    return code, detail, lines


def cmd_ship_question(args):
    note = straight(args)
    code, _, lines = summary(args.plan)
    if code != "SETTLED":
        raise Stop("STEPS_OWED", lines[1])
    ceiling = note["fm"].get("ceiling")
    if ceiling not in VP.RUN_OPTION_VALUES["ceiling"]:
        raise Stop("NO_CEILING", "the note's ceiling key holds none of %s" % ", ".join(sorted(VP.RUN_OPTION_VALUES["ceiling"])))
    return "QUESTION", "", [lines[0], "Owed: none", SHIP_QUESTION[0] % ceiling] + list(SHIP_QUESTION[1:])


def main(argv=None):
    global ST, VP, NR, WF, STEPS, STATE_ERRORS
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ["--outcomes"]:
        print_outcomes(argv[1:])
    if tuple(sys.version_info[:2]) < MIN_PYTHON:
        finish("ENV_OLD", "python %d.%d below floor %d.%d" % (sys.version_info[0], sys.version_info[1], MIN_PYTHON[0], MIN_PYTHON[1]))
    try:
        ST = load("toolkit_state", "state.py")
        VP = load("toolkit_validate_plan", "validate-plan.py")
        NR = load("toolkit_note_record", "note-record.py")
        WF = load("toolkit_worktree_fact", "worktree-fact.py")
        STEPS = ST.DIRECT_STEPS
    except Exception as e:
        finish("ENV", "cannot load a file beside direct-steps.py: %s: %s" % (type(e).__name__, e))
    args = build_parser().parse_args(argv)
    if args.command == "put" and any(ST.RULE_TAIL_RE.search(w) for w in argv):
        finish("USAGE", "an argument holds a toolkit script path, pass the text without it")
    try:
        ST.gate()
        STATE_ERRORS = (ST.Outcome, ST.sqlite3.Error, OSError, ValueError)
        NR.ST, NR.VP, NR.STATE_ERRORS = ST, VP, STATE_ERRORS
        NR.UUID_ANY = re.compile(ST.UUID_RE.pattern.replace("\\Z", ""), re.I)
        NR.MARKER = VP.STATUS_HASH_LINE.split(" ")[1]
        if not VP.SLUG_RE.match(args.plan):
            raise Stop("REFUSED_VALUE", "--plan %s is not a plan slug" % args.plan)
        finish(*{"put": cmd_put, "read": cmd_read, "ship-question": cmd_ship_question}[args.command](args))
    except (Stop, NR.Stop) as e:
        finish(e.code if e.code in OUTCOMES else "ENV", e.detail)
    except ST.Outcome as o:
        finish(o.code if o.code in ("ENV", "ENV_OLD") else "ENV", o.detail)
    except Exception as e:
        finish("ENV", "%s: %s" % (type(e).__name__, e))


if __name__ == "__main__":
    main()
