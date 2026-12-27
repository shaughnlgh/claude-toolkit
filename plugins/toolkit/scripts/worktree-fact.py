#!/usr/bin/env python3
# toolkit-outcomes
# Records the lead's worktree fact for a plan after checking the folder with read-only git, and reads back the folder a ship spawn starts in.
# Prints one status line, an outcome code then detail. Usage and codes in docs/scripts.md and on --outcomes.
from __future__ import annotations

import argparse
import importlib.util
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MIN_PYTHON = (3, 9)
OUTCOMES = {"RECORDED": 0, "WORKTREE": 0, "ROOT": 0, "USAGE": 2, "ENV": 3, "REFUSED_PATH": 10, "WRONG_BRANCH": 11, "NOTLEAD": 12, "BUSY": 13,
            "NO_FACT": 14, "STALE": 15, "WRONG_PLACE": 16, "ENV_OLD": 18, "NEEDS_SETUP": 19, "CHAIN_BROKEN": 20}
EVERY = ("ENV_OLD", "USAGE", "ENV")
SUBCOMMANDS = {
    "record": ("RECORDED", "REFUSED_PATH", "WRONG_BRANCH", "NOTLEAD", "BUSY", "NEEDS_SETUP"),
    "of": ("WORKTREE", "ROOT", "NOTLEAD", "BUSY", "NO_FACT", "STALE", "WRONG_PLACE", "NEEDS_SETUP", "CHAIN_BROKEN"),
}
PLAN_RE = re.compile(r"[a-z0-9][a-z0-9-]{0,99}\Z")
KIND = "seat-worktree"
ST = WR = SO = OBS = VP = None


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


def finish(code, detail, fmt):
    if fmt == "json":
        print(json.dumps({"outcome": code, "exit": OUTCOMES[code], "detail": clean(detail)}, separators=(",", ":")))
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


class Parser(argparse.ArgumentParser):
    fmt = "text"

    def error(self, message):
        finish("USAGE", message, Parser.fmt)


def build_parser():
    parser = Parser(prog="worktree-fact.py", allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True)
    for name, flags in (("record", ("--scratchpad", "--plan", "--path", "--branch")), ("of", ("--scratchpad", "--plan", "--note"))):
        p = sub.add_parser(name, allow_abbrev=False)
        for flag in flags:
            p.add_argument(flag, action=WR.Once, required=True)
        p.add_argument("--format", choices=["text", "json"], default="text", action=WR.Once)
    p.add_argument("--cwd", action=WR.Once)
    return parser


def lead_of(scratchpad):
    pad = scratchpad.rstrip("/") or scratchpad
    lead = os.path.basename(os.path.dirname(pad))
    if os.path.basename(pad) != "scratchpad" or not ST.UUID_RE.match(lead):
        raise Stop("USAGE", "--scratchpad must be a folder named scratchpad inside a folder named for the lead's full session id")
    if os.environ.get("CLAUDE_CODE_SESSION_ID", "") != lead:
        raise Stop("NOTLEAD", "run it only from the lead's own session with its own scratchpad")
    return lead


def ref_ok(branch) -> bool:
    if not SO.REF_RE.fullmatch(branch):
        return False
    code, _, _ = OBS.read("git", HERE, ("check-ref-format", "--branch", branch))
    return code == 0


def git_dirs(path) -> tuple:
    """The folder's git dir and common dir as git prints them, or empty strings outside a checkout."""
    env = {k: v for k, v in os.environ.items() if k not in OBS.LOCATION_VARS}
    env.update(OBS.READ_ENV)
    done = subprocess.run(["git", "-C", path] + list(OBS.GIT_OPTS) + ["rev-parse", "--path-format=absolute", "--git-dir", "--git-common-dir"],
                          env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, encoding="utf-8",
                          errors="replace", timeout=OBS.TIMEOUT)
    lines = done.stdout.splitlines()
    return (lines[0], lines[1]) if done.returncode == 0 and len(lines) == 2 else ("", "")


def check_path(path, branch) -> str:
    """Runs every folder and branch check of record and returns the folder's main checkout. A failure raises REFUSED_PATH or WRONG_BRANCH."""
    if not OBS.safe_text(path):
        raise Stop("REFUSED_PATH", "unsafe-text: the path holds a quote, backslash or line break")
    checks = (("not-absolute", os.path.isabs(path)), ("not-normalised", os.path.normpath(path) == path),
              ("not-a-directory", os.path.isdir(path)), ("symlink", not os.path.islink(path) and os.path.realpath(path) == path))
    for check, passed in checks:
        if not passed:
            raise Stop("REFUSED_PATH", "%s: %s" % (check, path))
    git_dir, common = git_dirs(path)
    if not common:
        raise Stop("REFUSED_PATH", "not-a-checkout: %s" % path)
    if git_dir == common:
        raise Stop("REFUSED_PATH", "main-checkout: %s is a main checkout, not a linked worktree" % path)
    main = ST.main_checkout(path)
    if not OBS.seat_path_ok(main, path):
        raise Stop("REFUSED_PATH", "outside-worktrees: %s is not a folder under %s" % (path, os.path.join(main, OBS.WORKTREES_DIR)))
    try:
        where, found = OBS.observe_worktree(main, branch)
    except OBS.Refusal as e:
        raise Stop("WRONG_BRANCH", "%s: %s" % (branch, e.detail))
    if where != "worktree" or not OBS.same_path(found, path):
        raise Stop("WRONG_BRANCH", "%s: git shows that branch %s, not at %s" % (branch, "at " + found if found else "in no worktree", path))
    return main


def record(args):
    if not PLAN_RE.match(args.plan):
        raise Stop("USAGE", "--plan %s is not a plan name" % args.plan)
    if not ref_ok(args.branch):
        raise Stop("USAGE", "--branch %s fails the ref-name rule" % args.branch)
    path = args.path
    main = check_path(path, args.branch)
    ST.check_location()
    ST.put([{"plan": args.plan, "repo": main, "kind": KIND, "value": {"worktree": path}}], "script", "", ST.BUSY_MS)
    return "RECORDED", path


def several(fm) -> bool:
    # Counted as ship-opening.py repo_set counts them, with no git call.
    repos = [e for e in fm.get("repos") or [] if isinstance(e, dict)] if isinstance(fm.get("repos"), list) else []
    modules = [e for e in fm.get("modules") or [] if isinstance(e, dict)] if isinstance(fm.get("modules"), list) else []
    return max(len(repos), 1) + len(modules) > 1


def chain_ids(lead) -> set:
    """The lead's chain less every id that has a worker entry or a worker transcript, since a succession link is declared by its caller."""
    store = WR.Store(ST.BUSY_MS)
    try:
        chain = WR.chain_of(lead, store.succession())
    except WR.Stop as e:
        raise Stop("CHAIN_BROKEN", "lead chain of %s: %s" % (lead[:8], e.detail))
    workers = WR.worker_ids(store)
    kept = set()
    for sid in chain:
        path = WR.transcript_of(sid)
        if sid not in workers and not (path and WR.is_worker_transcript(path)):
            kept.add(sid)
    return kept


def current_fact(rows):
    """The fact left after reading the rows oldest first. A withdrawal counts only from the session that wrote the current fact."""
    cur = None
    for r in rows:
        if not r["withdrawn"]:
            cur = r
        elif cur is not None and r["session"] == cur["session"]:
            cur = None
    return cur


def of(args, lead):
    if not PLAN_RE.match(args.plan):
        raise Stop("USAGE", "--plan %s is not a plan name" % args.plan)
    try:
        fm, _ = SO.read_note(args.note)
    except SO.Stop as e:
        raise Stop("USAGE", "--note %s" % e.detail)
    if several(fm):
        cwd = os.path.abspath(args.cwd if args.cwd is not None else os.getcwd())
        try:
            _, sev, _ = SO.repo_set(fm, cwd, args.plan)
        except SO.Stop as e:
            raise Stop("WRONG_PLACE", e.detail)
        except OBS.CallRefused as e:
            raise Stop("WRONG_PLACE", "the read list refuses %s" % e)
        if sev:
            return "ROOT", cwd
    ST.check_location()
    chain = chain_ids(lead)
    rows, _ = ST.get({"plan": args.plan, "kind": KIND}, True)
    rows = [r for r in rows if r["session"] in chain]
    repo, branch = SO.text_key(fm, "repo"), SO.text_key(fm, "branch")
    if not branch or not repo:
        raise Stop("STALE", "%s: the note has no %s key" % (args.plan, "branch" if not branch else "repo"))
    others = sorted({r["repo"] for r in rows if os.path.basename(r["repo"]) != repo})
    rows = [r for r in rows if os.path.basename(r["repo"]) == repo]
    mains = sorted({r["repo"] for r in rows})
    if len(mains) > 1:
        raise Stop("STALE", "the lead chain holds %s facts in more than one main checkout named %s: %s" % (KIND, repo, ", ".join(mains)))
    fact = current_fact(rows)
    if fact is None:
        where = ", only in %s, which is not the note's repo %s" % (", ".join(others), repo) if others else ""
        raise Stop("NO_FACT", "%s: no worktree fact from the lead chain%s, ready the worktree again" % (args.plan, where))
    path = str((json.loads(fact["value"]) or {}).get("worktree") or "")
    main = fact["repo"]
    try:
        if not ref_ok(branch):
            raise Stop("STALE", "%s: the note's branch %s fails the ref-name rule" % (path, branch))
        if check_path(path, branch) != main:
            raise Stop("STALE", "%s: its main checkout is not %s" % (path, main))
        _, common = git_dirs(path)
        common = os.path.realpath(common)
        if not common.endswith("/.git") or os.path.dirname(common) != main or os.path.basename(main) != repo:
            raise Stop("STALE", "%s: its git common dir %s does not sit in %s" % (path, common, main))
    except (Stop, ST.Refused) as e:
        raise Stop("STALE", e.detail if e.detail.startswith(path) else "%s: %s" % (path, e.detail))
    return "WORKTREE", path


def main(argv=None):
    global ST, WR, SO, OBS, VP
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ["--outcomes"]:
        print_outcomes(argv[1:])
    fmt = "json" if "--format=json" in argv or any(a == "--format" and b == "json" for a, b in zip(argv, argv[1:])) else "text"
    Parser.fmt = fmt
    if tuple(sys.version_info[:2]) < MIN_PYTHON:
        finish("ENV_OLD", "python %d.%d below floor %d.%d" % (sys.version_info[0], sys.version_info[1], MIN_PYTHON[0], MIN_PYTHON[1]), fmt)
    try:
        ST = load("toolkit_state", "state.py")
        WR = load("toolkit_worker_records", "worker-records.py")
        SO = load("toolkit_ship_opening", "ship-opening.py")
        OBS = load("toolkit_observe", os.path.join("lib", "observe.py"))
        VP = load("toolkit_validate_plan", "validate-plan.py")
        WR.ST = ST
        SO.OBS, SO.VP, SO.ST = OBS, VP, ST
    except Exception as e:
        finish("ENV", "cannot load a file beside worktree-fact.py: %s: %s" % (type(e).__name__, e), fmt)
    args = build_parser().parse_args(argv)
    # No setup rule covers record, so an argument that a rule's tail could match must not let it pass as another call.
    if args.command == "record" and any(ST.RULE_TAIL_RE.search(w) for w in argv):
        finish("USAGE", "an argument holds a toolkit script path, pass the text without it", fmt)
    try:
        lead = lead_of(args.scratchpad)
        ST.gate()
        code, detail = record(args) if args.command == "record" else of(args, lead)
        finish(code, detail, fmt)
    except Stop as e:
        finish(e.code, e.detail, fmt)
    except ST.Outcome as e:
        if e.code in ("NEEDS_SETUP", "REFUSED_LOCATION", "SCHEMA_NEWER"):
            code = "NEEDS_SETUP"
        elif e.code in ("BUSY", "ENV_OLD", "USAGE"):
            code = e.code
        else:
            code = "ENV"
        finish(code, e.detail, fmt)
    except OBS.Refusal as e:
        finish("ENV", e.detail, fmt)
    except OBS.CallRefused as e:
        finish("ENV", "the read list refuses %s" % e, fmt)
    except (OSError, subprocess.SubprocessError) as e:
        finish("ENV", "%s: %s" % (type(e).__name__, e), fmt)
    except ST.sqlite3.Error as e:
        if type(e) is ST.sqlite3.DatabaseError:
            finish("NEEDS_SETUP", "state file %s cannot be read: %s: %s" % (ST.state_path(), type(e).__name__, e), fmt)
        finish("BUSY" if ST.is_busy(e) else "ENV", "%s: %s" % (type(e).__name__, e), fmt)


if __name__ == "__main__":
    main()
