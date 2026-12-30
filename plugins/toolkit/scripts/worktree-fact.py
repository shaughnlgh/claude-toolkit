#!/usr/bin/env python3
# toolkit-outcomes
# Readies a plan's worktree with read-only git, records the worktree fact of the session that readied it, and reads that fact back.
# Prints one status line, an outcome code then detail, and record lines after it. Usage and codes in docs/scripts.md and on --outcomes.
from __future__ import annotations

import argparse
import importlib.util
import json
import os
import re
import subprocess
import sys
import types
import unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
MIN_PYTHON = (3, 9)
OUTCOMES = {"RECORDED": 0, "WORKTREE": 0, "MODULE": 0, "ROOT": 0, "REUSE": 0, "ADD": 0, "MAIN": 0, "NO_LINKED_WORKTREE": 0, "USAGE": 2, "ENV": 3,
            "REFUSED_PATH": 10, "WRONG_BRANCH": 11, "NOTLEAD": 12, "BUSY": 13, "NO_FACT": 14, "STALE": 15, "WRONG_PLACE": 16,
            "ENV_OLD": 18, "NEEDS_SETUP": 19, "CHAIN_BROKEN": 20, "WORKER_SESSION": 21, "IN_WORKTREE": 22, "NOT_OWNED": 23,
            "BRANCH_IN_MAIN": 24, "BRANCH_ELSEWHERE": 25, "BAD_REF": 26, "SET_HEAD": 27, "NO_START": 28, "MANY_PLANS": 29,
            "HELD_DIRTY": 30, "SEVERAL": 31, "WRONG_REPO": 32, "NO_VAULT": 33, "READ_FAILED": 34, "FETCH_CONFIG": 35,
            "OTHER_SESSION": 36}
EVERY = ("ENV_OLD", "USAGE", "ENV")
SUBCOMMANDS = {
    "record": ("RECORDED", "REFUSED_PATH", "WRONG_BRANCH", "NOTLEAD", "BUSY", "NEEDS_SETUP", "WORKER_SESSION", "NO_FACT", "OTHER_SESSION",
               "READ_FAILED"),
    "of": ("WORKTREE", "MODULE", "ROOT", "NOTLEAD", "BUSY", "NO_FACT", "STALE", "WRONG_PLACE", "NEEDS_SETUP", "CHAIN_BROKEN", "READ_FAILED",
           "OTHER_SESSION"),
    "ready": ("REUSE", "ADD", "MAIN", "NO_LINKED_WORKTREE", "REFUSED_PATH", "IN_WORKTREE", "NOT_OWNED", "BRANCH_IN_MAIN", "BRANCH_ELSEWHERE",
              "BAD_REF", "SET_HEAD", "NO_START", "MANY_PLANS", "HELD_DIRTY", "SEVERAL", "WRONG_REPO", "NO_VAULT", "READ_FAILED",
              "FETCH_CONFIG"),
}
PLAN_RE = re.compile(r"[a-z0-9][a-z0-9-]{0,99}\Z")
KIND = "seat-worktree"
MODULE_KIND = "module-checkout"
LISTED, SUBJECT_MAX = 50, 100
# Character categories a commit subject may not print: controls, format and bidi marks, surrogates, private use, unassigned, line and paragraph separators.
UNPRINTED = ("Cc", "Cf", "Cs", "Co", "Cn", "Zl", "Zp")
# Invisible characters outside those categories: the grapheme joiner, Hangul fillers, Khmer inherent vowels and variation selectors.
HIDDEN_RE = re.compile("[\u034f\u115f\u1160\u17b4\u17b5\u180b-\u180d\u180f\u3164\uffa0\ufe00-\ufe0f\U000e0100-\U000e01ef]")
SHA_RE = re.compile(r"[0-9a-f]{40}(?:[0-9a-f]{24})?")
COMMIT_RE = re.compile(SHA_RE.pattern + " ")
LOG = ("--no-replace-objects", "log", "-z", "--max-count=%d" % LISTED, "--no-decorate", "--no-show-signature", "--format=%H %s")
COUNT = ("--no-replace-objects", "rev-list", "--count")
COUNT_RE = re.compile(r"[0-9]+\n")
# A <source>:<destination> refspec, a refs/ refspec with no destination, or a negative ^refs/ refspec.
REFSPEC_RE = re.compile(r"\+?([^:\s]+):([^:\s]+)|\+?refs/[^:\s]+:?|\^(refs/[^:\s]+)")
ST = WR = SO = OBS = VP = TR = None


class Stop(Exception):
    def __init__(self, code, detail="", records=()):
        super().__init__(detail)
        self.code = code
        self.detail = detail
        self.records = list(records)


def load(name, rel):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, rel))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def clean(v) -> str:
    return " ".join(str(v).split())


def finish(code, detail, fmt, records=()):
    records = [(k, re.sub(r"[\r\n]+", " ", str(v))) for k, v in records]
    if fmt == "json":
        out = {"outcome": code, "exit": OUTCOMES[code], "detail": clean(detail)}
        if records:
            out["records"] = [{"name": k, "value": v} for k, v in records]
        print(json.dumps(out, separators=(",", ":")))
    else:
        print(code + (" " + clean(detail) if detail else ""))
        for k, v in records:
            print("%s: %s" % (k, v))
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
    subs = {}
    for name, flags in (("record", ("--scratchpad", "--plan", "--path", "--branch")), ("of", ("--plan", "--note")), ("ready", ("--note",))):
        p = subs[name] = sub.add_parser(name, allow_abbrev=False)
        for flag in flags:
            p.add_argument(flag, action=WR.Once, required=True)
        p.add_argument("--format", choices=["text", "json"], default="text", action=WR.Once)
    who = subs["of"].add_mutually_exclusive_group(required=True)
    who.add_argument("--scratchpad", action=WR.Once)
    who.add_argument("--lead", action=WR.Once)
    for p in subs.values():
        p.add_argument("--detached", action="store_true")
    for flag in ("--module", "--within"):
        subs["record"].add_argument(flag, action=WR.Once)
    subs["of"].add_argument("--exact", action="store_true")
    subs["of"].add_argument("--path", action=WR.Once)
    p = subs["ready"]
    p.add_argument("--for", dest="for_", choices=["lead", "run", "close"], required=True, action=WR.Once)
    p.add_argument("--run", choices=["fresh", "rerun"], action=WR.Once)
    p.add_argument("--self", action="append")
    for flag in ("--path", "--vault-root"):
        p.add_argument(flag, action=WR.Once)
    for p in (subs["of"], subs["ready"]):
        p.add_argument("--cwd", action=WR.Once)
        p.add_argument("--repo", action=WR.Once)
    return parser


def session_of(scratchpad):
    pad = scratchpad.rstrip("/") or scratchpad
    sid = os.path.basename(os.path.dirname(pad))
    if os.path.basename(pad) != "scratchpad" or not ST.UUID_RE.match(sid):
        raise Stop("USAGE", "--scratchpad must be a folder named scratchpad inside a folder named for the calling session's full id")
    if os.environ.get("CLAUDE_CODE_SESSION_ID", "") != sid:
        raise Stop("NOTLEAD", "the call did not run in this session's own scratchpad")
    return sid


def ref_ok(branch) -> bool:
    if not SO.REF_RE.fullmatch(branch):
        return False
    code, _, _ = OBS.read("git", HERE, ("check-ref-format", "--branch", branch))
    return code == 0


def git_dirs(path, second="--git-common-dir") -> tuple:
    """The folder's git dir and common dir, or the read named second, as git prints them, or empty strings outside a checkout."""
    env = {k: v for k, v in os.environ.items() if k not in OBS.LOCATION_VARS}
    env.update(OBS.READ_ENV)
    done = subprocess.run(["git", "-C", path] + list(OBS.GIT_OPTS) + ["rev-parse", "--path-format=absolute", "--git-dir", second],
                          env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, encoding="utf-8",
                          errors="replace", timeout=OBS.TIMEOUT)
    lines = done.stdout.splitlines()
    return (lines[0], lines[1]) if done.returncode == 0 and len(lines) == 2 else ("", "")


def detached_at(main, path) -> bool:
    """True when git lists the folder as a linked worktree with no branch, as a seat run leaves it."""
    return any(b is None for p, b in worktree_blocks(main) if OBS.same_path(p, path) and not OBS.same_path(p, main))


def check_path(path, branch, detached=False) -> str:
    """Runs every folder and branch check of record and returns the folder's main checkout. A failure raises REFUSED_PATH, WRONG_BRANCH or READ_FAILED.
    With detached, a folder with a detached HEAD passes while git shows the branch in the main checkout or in no worktree."""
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
        if detached and where != "worktree" and detached_at(main, path):
            return main
    except OBS.Refusal as e:
        raise Stop("WRONG_BRANCH" if e.code == "BAD_VALUE" else "READ_FAILED", "%s: %s" % (branch, e.detail))
    if where != "worktree" or not OBS.same_path(found, path):
        raise Stop("WRONG_BRANCH", "%s: git shows that branch %s, not at %s" % (branch, "at " + found if found else "in no worktree", path))
    return main


def refuse_worker(sid):
    # A worker never names its own worktree: this stops a misrouted call, and the record prompt is the boundary.
    store = WR.Store(ST.BUSY_MS)
    path = WR.transcript_of(sid)
    if sid in WR.worker_ids(store) or (path and WR.is_worker_transcript(path)):
        raise Stop("WORKER_SESSION", "%s is a worker session, and only the session that readied the worktree records it" % sid[:8])


def record(args, sid):
    if not PLAN_RE.match(args.plan):
        raise Stop("USAGE", "--plan %s is not a plan name" % args.plan)
    if not ref_ok(args.branch):
        raise Stop("USAGE", "--branch %s fails the ref-name rule" % args.branch)
    if (args.module is None) != (args.within is None):
        raise Stop("USAGE", "--module and --within go together")
    if args.module is not None and not OBS.MODULE_NAME_RE.fullmatch(args.module):
        raise Stop("USAGE", "--module %s is not a package name" % args.module)
    ST.check_location()
    refuse_worker(sid)
    path = args.path
    if args.module is not None:
        return record_module(args, sid)
    main = check_path(path, args.branch, args.detached)
    ST.put([{"plan": args.plan, "repo": main, "kind": KIND, "value": {"worktree": path}}], "script", "", ST.BUSY_MS)
    return "RECORDED", path


def module_place(path, within):
    if not OBS.safe_text(path):
        raise Stop("REFUSED_PATH", "unsafe-text: the path holds a quote, backslash or line break")
    checks = (("not-absolute", os.path.isabs(path)), ("not-normalised", os.path.normpath(path) == path),
              ("symlink", os.path.realpath(path) == path), ("outside-within", path.startswith(within.rstrip("/") + "/")))
    for check, passed in checks:
        if not passed:
            raise Stop("REFUSED_PATH", "%s: %s" % (check, path))


def module_repo(path, branch):
    """Raises REFUSED_PATH unless the folder is its own repo, WRONG_BRANCH unless it sits on the branch, and READ_FAILED on a failed read."""
    if git_dirs(path, "--show-toplevel") != (os.path.join(path, ".git"), path):
        raise Stop("REFUSED_PATH", "not-own-repo: %s is not the top of its own repo" % path)
    try:
        on = must(OBS.read("git", path, ("branch", "--show-current")), "git branch --show-current").strip()
    except OBS.Refusal as e:
        raise Stop("READ_FAILED", e.detail)
    if on != branch:
        raise Stop("WRONG_BRANCH", "%s: %s sits on %s" % (branch, path, on or "no branch"))


def record_module(args, sid):
    path, within = args.path, args.within
    module_place(path, within)
    try:
        main = ST.main_checkout(within)
    except ST.Refused as e:
        if e.code == "READ_FAILED":
            raise
        raise Stop("NO_FACT", "%s is no checkout, so no worktree fact names it" % within)
    fact = current_fact(ST.get({"plan": args.plan, "kind": KIND, "repo": main}, True)[0])
    if fact is None or json.loads(fact["value"]).get("worktree") != within:
        raise Stop("NO_FACT", "%s is not the current worktree fact of %s in %s, ready and record it first" % (within, args.plan, main))
    if fact["session"] != sid:
        raise Stop("OTHER_SESSION", "%s was recorded by session %s, not this one, so ready and record it again" % (within, fact["session"][:8]))
    module_repo(path, args.branch)
    value = {"package": args.module, "path": path, "branch": args.branch, "within": within}
    ST.put([{"plan": args.plan, "repo": main, "kind": MODULE_KIND, "value": value}], "script", "", ST.BUSY_MS)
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


def default_branch(branch, plan) -> str:
    return branch or "worktree-" + plan


def branch_of(fm, plan) -> str:
    return default_branch(SO.text_key(fm, "branch"), plan)


def current_fact(rows):
    """The fact left after reading the rows oldest first. A withdrawal counts only from the session that wrote the current fact."""
    cur = None
    for r in rows:
        if not r["withdrawn"]:
            cur = r
        elif cur is not None and r["session"] == cur["session"]:
            cur = None
    return cur


READ_CODES = ("ENV", "HOST_READ_FAILED")


def blocks_of(fm, cwd, plan, code) -> list:
    try:
        return SO.repo_set(fm, cwd, plan)[0]
    except SO.Stop as e:
        raise Stop(code, e.detail)
    except OBS.CallRefused as e:
        raise Stop(code, "the read list refuses %s" % e)
    except OBS.Refusal as e:
        raise Stop("READ_FAILED", e.detail)


def target(fm, blocks, cwd, plan, name, code) -> tuple:
    """The main checkout, the branch and whether it is the note's repo, for a top-level repo or an external module package of the repo set."""
    note_repo = SO.text_key(fm, "repo")
    for b in blocks:
        if b["kind"] == "top" and b["name"] == name:
            return b["main"], b["branch"], name == note_repo
    mods = [b["module"] for b in blocks if b["kind"] == "module" and b["name"] == name]
    if not mods:
        raise Stop("USAGE", "--repo %s names no top-level repo or module package of the note" % name)
    rec = OBS.module_roots(os.path.join(cwd, note_repo), None, cwd, mods[:1], plan)[0]
    soft = rec["refusal"]
    if soft and not soft["yields"]:
        raise Stop("READ_FAILED" if soft["code"] in READ_CODES else code, "%s: %s" % (name, soft["detail"]))
    if rec["kind"] == "nested":
        raise Stop("USAGE", "a nested module is recorded by record --module after the execute report")
    return rec["main"], rec["branch"], False


def seat_rows(args, lead) -> list:
    """The plan's worktree fact rows: every session's with --exact, else the lead chain's."""
    rows, _ = ST.get({"plan": args.plan, "kind": KIND}, True)
    if args.exact:
        return rows
    chain = chain_ids(lead)
    return [r for r in rows if r["session"] in chain]


def latest(rows, lead, exact, what):
    """The current fact of one key's rows. With exact, a fact another session wrote is OTHER_SESSION."""
    fact = current_fact(rows)
    if fact is not None and exact and fact["session"] != lead:
        raise Stop("OTHER_SESSION", "%s: the current fact was recorded by session %s, not %s" % (what, fact["session"][:8], lead[:8]))
    return fact


def worktree_of(fact, branch, detached) -> str:
    """The fact's worktree once it passes the record checks on the branch and its git common dir sits in the fact's main checkout."""
    path = str((json.loads(fact["value"]) or {}).get("worktree") or "")
    main = fact["repo"]
    try:
        if not ref_ok(branch):
            raise Stop("STALE", "%s: the note's branch %s fails the ref-name rule" % (path, branch))
        if check_path(path, branch, detached) != main:
            raise Stop("STALE", "%s: its main checkout is not %s" % (path, main))
        _, common = git_dirs(path)
        common = os.path.realpath(common)
        if not common.endswith("/.git") or os.path.dirname(common) != main:
            raise Stop("STALE", "%s: its git common dir %s does not sit in %s" % (path, common, main))
    except (Stop, ST.Refused) as e:
        if e.code == "READ_FAILED":
            raise Stop("READ_FAILED", e.detail)
        raise Stop("STALE", e.detail if e.detail.startswith(path) else "%s: %s" % (path, e.detail))
    return path


def repo_fact(args, lead, rows, main, branch, name) -> str:
    main = os.path.realpath(main)
    fact = latest([r for r in rows if r["repo"] == main], lead, args.exact, name)
    if fact is None:
        who = "session %s" % lead[:8] if args.exact else "the lead chain"
        raise Stop("NO_FACT", "%s: no worktree fact of %s from %s, ready the worktree again" % (name, args.plan, who))
    return worktree_of(fact, branch, args.detached)


def listed(main, path):
    try:
        blocks = worktree_blocks(main)
    except OBS.Refusal as e:
        raise Stop("READ_FAILED", e.detail)
    if not any(b is not None and OBS.same_path(p, path) for p, b in blocks):
        raise Stop("STALE", "%s: git lists no worktree of %s on a branch there" % (path, main))


def module_current(plan, lead, main, v, seen=None):
    """Raises STALE unless the checkout's within is still the session's current listed worktree fact and the checkout still passes record --module.
    seen holds the (main, within) pairs already checked in one read."""
    path, within = str(v.get("path") or ""), str(v.get("within") or "")
    if seen is None or (main, within) not in seen:
        seat = current_fact(ST.get({"plan": plan, "kind": KIND, "repo": main}, True)[0])
        if seat is None or seat["session"] != lead or json.loads(seat["value"]).get("worktree") != within:
            raise Stop("STALE", "%s: its project worktree %s is no current worktree fact of session %s" % (path, within, lead[:8]))
        listed(main, within)
        if seen is not None:
            seen.add((main, within))
    try:
        module_place(path, within)
        module_repo(path, str(v.get("branch") or ""))
    except Stop as e:
        if e.code == "READ_FAILED":
            raise
        raise Stop("STALE", e.detail)


def module_fact(args, lead, rec, seen):
    main = os.path.realpath(rec["main"])
    rows, _ = ST.get({"plan": args.plan, "kind": MODULE_KIND, "repo": main, "key": (rec["name"],)}, True)
    fact = latest(rows, lead, True, rec["name"])
    if fact is None:
        raise Stop("NO_FACT", "%s: no module checkout fact of %s from session %s, record it after the execute report"
                   % (rec["name"], args.plan, lead[:8]))
    v = json.loads(fact["value"])
    if (v.get("path"), v.get("branch")) != (rec["root"], rec["branch"]):
        raise Stop("STALE", "%s: the fact names %s on %s, not %s on %s" % (rec["name"], v.get("path"), v.get("branch"), rec["root"], rec["branch"]))
    module_current(args.plan, lead, main, v, seen)


def every_fact(args, lead, fm, blocks, cwd):
    """Raises on the first top-level repo, external module or nested module that holds no current fact of the exact session."""
    ST.check_location()
    rows, wts, name, seen = seat_rows(args, lead), {}, "", set()
    try:
        for b in blocks:
            if b["kind"] == "top":
                name = b["name"]
                wts[name] = repo_fact(args, lead, rows, b["main"], default_branch(b["branch"], args.plan), name)
        mods = [b["module"] for b in blocks if b["kind"] == "module"]
        note_repo = SO.text_key(fm, "repo")
        for rec in OBS.module_roots(os.path.join(cwd, note_repo), wts.get(note_repo), cwd, mods, args.plan) if mods else []:
            name, soft = rec["name"], rec["refusal"]
            if soft and not soft["yields"]:
                raise Stop("READ_FAILED" if soft["code"] in READ_CODES else "STALE", soft["detail"])
            if rec["kind"] == "external":
                repo_fact(args, lead, rows, rec["main"], rec["branch"], name)
            else:
                module_fact(args, lead, rec, seen)
    except Stop as e:
        raise Stop(e.code, e.detail if e.detail.startswith(name + ":") else "%s: %s" % (name, e.detail))


def of_path(args, lead):
    """The exact session's current worktree or module checkout fact of this plan that names --path, over every main checkout."""
    d = args.path
    ST.check_location()
    hits = []
    for kind, field in ((KIND, "worktree"), (MODULE_KIND, "path")):
        groups = {}
        for r in ST.get({"plan": args.plan, "kind": kind}, True)[0]:
            groups.setdefault((r["repo"], r["key"]), []).append(r)
        for rows in groups.values():
            cur = current_fact(rows)
            if cur is not None and json.loads(cur["value"]).get(field) == d:
                hits.append((kind, cur))
    own = [(k, r) for k, r in hits if r["session"] == lead]
    if not own and hits:
        raise Stop("OTHER_SESSION", "%s: the current fact was recorded by session %s, not %s" % (d, hits[0][1]["session"][:8], lead[:8]))
    if not own:
        raise Stop("NO_FACT", "%s: no current worktree or module checkout fact of %s names it" % (d, args.plan))
    kind, fact = own[0]
    if kind == KIND:
        listed(fact["repo"], d)
        return "WORKTREE", d
    module_current(args.plan, lead, fact["repo"], json.loads(fact["value"]))
    return "MODULE", d


def of(args, lead):
    if not PLAN_RE.match(args.plan):
        raise Stop("USAGE", "--plan %s is not a plan name" % args.plan)
    if args.path is not None and (not args.exact or args.repo is not None):
        raise Stop("USAGE", "--path goes only with --exact and never with --repo")
    try:
        fm, _ = SO.read_note(args.note)
    except SO.Stop as e:
        raise Stop("USAGE", "--note %s" % e.detail)
    if args.path is not None:
        return of_path(args, lead)
    sev = several(fm)
    if args.repo is not None and not sev:
        raise Stop("USAGE", "--repo goes only with a several-repos note")
    if sev:
        cwd = os.path.abspath(args.cwd if args.cwd is not None else os.getcwd())
        blocks = blocks_of(fm, cwd, args.plan, "WRONG_PLACE")
        if args.repo is not None:
            main, branch, _ = target(fm, blocks, cwd, args.plan, args.repo, "WRONG_PLACE")
            ST.check_location()
            return "WORKTREE", repo_fact(args, lead, seat_rows(args, lead), main, default_branch(branch, args.plan), args.repo)
        if args.exact:
            every_fact(args, lead, fm, blocks, cwd)
        return "ROOT", cwd
    ST.check_location()
    rows = seat_rows(args, lead)
    repo, branch = SO.text_key(fm, "repo"), branch_of(fm, args.plan)
    if not repo:
        raise Stop("STALE", "%s: the note has no repo key" % args.plan)
    others = sorted({r["repo"] for r in rows if os.path.basename(r["repo"]) != repo})
    rows = [r for r in rows if os.path.basename(r["repo"]) == repo]
    mains = sorted({r["repo"] for r in rows})
    if len(mains) > 1:
        holder = "the state file" if args.exact else "the lead chain"
        raise Stop("STALE", "%s holds %s facts in more than one main checkout named %s: %s" % (holder, KIND, repo, ", ".join(mains)))
    fact = latest(rows, lead, args.exact, repo)
    if fact is None:
        where = ", only in %s, which is not the note's repo %s" % (", ".join(others), repo) if others else ""
        who = "session %s" % lead[:8] if args.exact else "the lead chain"
        raise Stop("NO_FACT", "%s: no worktree fact from %s%s, ready the worktree again" % (args.plan, who, where))
    return "WORKTREE", worktree_of(fact, branch, args.detached)


def q(v) -> str:
    return "'%s'" % v


def run_line(main, cmd) -> tuple:
    return ("run", "cd %s && %s" % (q(main), cmd))


def must(code_out, what):
    code, out, err = code_out
    if code != 0:
        raise Stop("READ_FAILED", "%s exited %d: %s" % (what, code, err.strip()[:200]))
    return out


def fetch_specs(main) -> list:
    code, out, err = OBS.read("git", main, ("config", "--get-all", "remote.origin.fetch"))
    if code == 1 and not out:
        return []
    return must((code, out, err), "git config --get-all remote.origin.fetch").splitlines()


def covers(main, specs, name) -> bool:
    """True when one fetch refspec maps refs/heads/* or refs/heads/<name> onto the same name under refs/remotes/origin/.
    A refspec with no destination maps nothing, and a negative refspec that matches refs/heads/<name> stops, because no added line passes it."""
    hit, ref = False, "refs/heads/" + name
    for spec in specs:
        m = REFSPEC_RE.fullmatch(spec)
        if not m:
            raise Stop("FETCH_CONFIG", "remote.origin.fetch in %s holds %r, which is no refspec this read takes, so fix the clone's "
                       "fetch config by hand" % (main, spec))
        neg = m.group(3)
        head, star, tail = (neg or "").partition("*")
        if neg == ref or star and len(ref) >= len(head) + len(tail) and ref.startswith(head) and ref.endswith(tail):
            raise Stop("FETCH_CONFIG", "remote.origin.fetch in %s holds %r, which excludes %s, so fix the clone's fetch config by hand"
                       % (main, spec, ref))
        hit = hit or m.groups()[:2] in (("refs/heads/*", "refs/remotes/origin/*"), (ref, "refs/remotes/origin/" + name))
    return hit


def fetch_lines(main, name) -> list:
    add = [] if covers(main, fetch_specs(main), name) else [run_line(main, "git remote set-branches --add origin %s" % q(name))]
    return add + [run_line(main, "git fetch origin %s" % q(name))]


def safe_ref(ref) -> bool:
    return bool(ref) and OBS.safe_text(ref) and ref_ok(ref)


def default_of(main):
    code, out, _ = OBS.read("git", main, ("symbolic-ref", "--short", "refs/remotes/origin/HEAD"))
    name = out.strip()[len("origin/"):] if code == 0 and out.strip().startswith("origin/") else ""
    return name if safe_ref(name) else None


def base_of(fm, main, default, own) -> tuple:
    base = (SO.text_key(fm, "base_branch") if own else "") or SO.claude_line(main, "Base branch: ")
    if base and not safe_ref(base):
        raise Stop("BAD_REF", "the base branch %s is no safe branch name" % base)
    return (base, True) if base else (default, False)


def install_of(main, name) -> str:
    line = SO.claude_line(main, "Worktree install: ")
    if line:
        return line.replace("<worktree>", "%s/%s" % (OBS.WORKTREES_DIR, name))
    parts = []
    if os.path.isfile(os.path.join(main, "composer.lock")):
        try:
            with open(os.path.join(main, ".env"), encoding="utf-8", errors="replace") as f:
                warden = any(x.startswith("WARDEN_ENV_NAME=") for x in f.read().splitlines())
        except FileNotFoundError:
            warden = False
        parts.append("warden env exec -T php-fpm composer install -d /var/www/html/%s/%s --no-interaction --no-scripts" % (OBS.WORKTREES_DIR, name)
                     if warden else "composer install --no-interaction")
    if os.path.isfile(os.path.join(main, "package-lock.json")):
        parts.append("npm ci")
    return " && ".join(parts) or "none"


def seat_of(main, selves):
    argv = ["bash", os.path.join(HERE, "seat-check.sh"), main]
    for sid in selves:
        argv += ["--self", sid]
    env = {k: v for k, v in os.environ.items() if k not in OBS.LOCATION_VARS}
    env.update(OBS.READ_ENV)
    try:
        done = subprocess.run(argv, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, encoding="utf-8",
                              errors="replace", timeout=OBS.TIMEOUT)
        code, out, err = done.returncode, done.stdout, done.stderr
    except subprocess.TimeoutExpired:
        code, out, err = 2, "", "error: seat-check.sh timed out"
    lines = dict(x.split(": ", 1) for x in out.splitlines() if ": " in x and not x.startswith("holder: "))
    holders = [("holder", x[len("holder: "):]) for x in out.splitlines() if x.startswith("holder: ")]
    if code not in (0, 10) or not lines.get("dirty", "").isdigit():
        errors = [x for x in err.splitlines() if x.startswith("error: ")]
        cause = errors[-1][len("error: "):] if errors else "seat-check.sh exited %d" % code
        return types.SimpleNamespace(state="error", dirty=None, branch=None, records=[("seat", "error"), ("dirty", "unknown"), ("error", cause[:200])])
    state = "held" if code == 10 else "free"
    return types.SimpleNamespace(state=state, dirty=int(lines["dirty"]), branch=lines.get("branch", ""),
                                 records=[("seat", state), ("dirty", lines["dirty"])] + holders)


def table(seat, dirty, run, on, branch, base, named, default) -> str:
    if seat == "error":
        return "main"
    if seat == "held":
        return "stop" if dirty and run == "rerun" else "worktree"
    if run == "rerun":
        return "main"
    if dirty:
        return "worktree"
    if on in ("main", "master", "detached") or on in (default, base):
        return "worktree"
    if branch:
        return "main" if on == branch else "worktree"
    return "worktree" if named else "main"


def vault_root(args) -> str:
    if args.vault_root:
        return args.vault_root
    try:
        vault, folder = TR.load_config()
    except TR.ConfigError as exc:
        raise Stop("NO_VAULT", "the vault config cannot be read: %s" % exc)
    return os.path.join(vault, folder)


def worktree_blocks(main) -> list:
    """(path, branch or None) per worktree that git lists, read through must."""
    out = must(OBS.read("git", main, ("worktree", "list", "--porcelain")), "git worktree list")
    blocks = []
    for block in out.strip().split("\n\n"):
        lines = block.splitlines()
        if lines and lines[0].startswith("worktree "):
            heads = [x[len("branch refs/heads/"):] for x in lines if x.startswith("branch refs/heads/")]
            blocks.append((lines[0][len("worktree "):], heads[0] if heads else None))
    return blocks


def unreadable(e):
    raise Stop("NO_VAULT", "a vault folder cannot be read, so the plan note count is unknown: %s" % e)


def owned(wt, main, branch, cut, plan, args):
    on = [b for p, b in worktree_blocks(main) if OBS.same_path(p, wt) and not OBS.same_path(p, main)]
    if not on:
        raise Stop("NOT_OWNED", "%s is no linked worktree of %s" % (wt, main))
    seat_left = False
    if args.detached and on[0] is None and os.path.basename(wt) == plan:
        try:
            seat_left = OBS.observe_worktree(main, cut)[0] != "worktree"
        except OBS.Refusal as e:
            if e.code != "BAD_VALUE":
                raise Stop("READ_FAILED", e.detail)
            raise Stop("NOT_OWNED", "%s holds no branch, and %s" % (wt, e.detail))
    if not seat_left and (on[0] != cut or (not branch and os.path.basename(wt) != plan)):
        raise Stop("NOT_OWNED", "%s holds %s, which is not this plan's" % (wt, "branch " + on[0] if on[0] else "no branch"))
    if branch:
        return
    root = vault_root(args)
    if not os.path.isdir(root):
        raise Stop("NO_VAULT", "the vault root %s is no folder" % root)
    found = [os.path.join(d, f) for d, _, fs in os.walk(root, onerror=unreadable) for f in fs if f == "plan - %s.md" % plan]
    if len(found) > 1:
        raise Stop("MANY_PLANS", "more than one plan note is named for %s: %s" % (plan, ", ".join(sorted(found))))
    if not found:
        raise Stop("NOT_OWNED", "no plan note under %s is named for %s" % (root, plan))


def base_warning(main, default) -> list:
    out = must(OBS.read("git", main, ("for-each-ref", "--sort=-committerdate", "--sort=-symref", "--count=2",
                                      "--format=%(refname:lstrip=3) %(symref:lstrip=3) %(objectname) %(committerdate:relative)",
                                      "refs/remotes/origin")), "git for-each-ref")
    rows = [x.split(" ", 3) for x in out.splitlines()]
    if not rows or len(rows[0]) < 4 or rows[0][0] != "HEAD":
        return []
    text = "cut from origin/%s, whose tip is %s" % (default, rows[0][3])
    if len(rows) > 1 and len(rows[1]) == 4 and rows[1][0] != default and rows[1][2] != rows[0][2]:
        text += ", while origin/%s is newer (%s)" % (rows[1][0], rows[1][3])
    return [("warning", text + ". If the work targets another branch, add a Base branch: <branch> line to %s/CLAUDE.md or set the note's "
             "base_branch." % main)]


def switch_target(main, branch, base):
    """The branch a main checkout that sits on the plan's branch switches to: the base branch, else a local main or master."""
    if base and base != branch:
        return base
    return next((b for b in ("main", "master") if b != branch and local_tip(main, b)), None)


def adopted(main, branch):
    """A linked worktree under .claude/worktrees that holds the note's branch, as execute-flow section 1 adopts one under another folder name."""
    return next((p for p, on in worktree_blocks(main) if on == branch and not OBS.same_path(p, main) and OBS.seat_path_ok(main, p)), None)


def add_case(main, wt, cut, branch, base, named, default, recs):
    if branch:
        for path, on in worktree_blocks(main):
            if on == branch and OBS.same_path(path, main):
                to = switch_target(main, branch, base)
                handoff = [run_line(main, "git switch %s" % q(to))] if to else []
                raise Stop("BRANCH_IN_MAIN", "%s sits on %s, switch it away before the worktree takes the branch" % (main, branch), handoff)
            if on == branch:
                raise Stop("BRANCH_ELSEWHERE", "%s holds %s, and git refuses a second checkout of a branch" % (path, branch), [("worktree", path)])
        local = local_tip(main, branch)
    code, _, err = OBS.read("git", main, ("remote", "get-url", "origin"))
    if code not in (0, 2):
        raise Stop("READ_FAILED", "git remote get-url exited %d: %s" % (code, err.strip()[:200]))
    origin = code == 0
    if branch and (local or origin and must(OBS.read("git", main, ("ls-remote", "origin", "refs/heads/" + branch)), "git ls-remote").strip()):
        if local:
            return "ADD", wt, recs + [("branch", branch), run_line(main, "git worktree add %s %s" % (q(wt), q(branch)))]
        return "ADD", wt, recs + [("branch", branch)] + fetch_lines(main, branch) + [
            run_line(main, "git worktree add --track -b %s %s %s" % (q(branch), q(wt), q("origin/" + branch)))]
    if origin and not base:
        raise Stop("SET_HEAD", "origin/HEAD is not set in %s and no base branch is named" % main,
                   [run_line(main, "git remote set-head origin --auto")])
    if origin:
        lines = fetch_lines(main, base)
        warning = [] if named else base_warning(main, default)
        return "ADD", wt, recs + [("branch", cut)] + lines + [
            run_line(main, "git worktree add --no-track -b %s %s %s" % (q(cut), q(wt), q("origin/" + base)))] + warning
    if named:
        if not local_tip(main, base):
            raise Stop("BAD_REF", "the base branch %s has no local branch and %s has no origin" % (base, main))
        return "ADD", wt, recs + [("branch", cut), run_line(main, "git worktree add -b %s %s %s" % (q(cut), q(wt), q(base)))]
    on = must(OBS.read("git", main, ("branch", "--show-current")), "git branch --show-current").strip()
    if on not in ("main", "master"):
        raise Stop("NO_START", "%s has no origin and sits on %s, so a new branch would carry that branch's commits" % (main, on or "no branch"))
    return "ADD", wt, recs + [("branch", cut), run_line(main, "git worktree add -b %s %s" % (q(cut), q(wt)))]


def soft_read(cwd, args) -> tuple:
    """OBS.read, with a read past its time bound returned as exit None."""
    try:
        return OBS.read("git", cwd, args)
    except OBS.Refusal as e:
        if e.code != "HOST_READ_FAILED":
            raise
        return None, "", ""


def failed(what, code, err) -> str:
    if code is None:
        return "%s timed out after %d seconds" % (what, OBS.TIMEOUT)
    return "%s exited %d: %s" % (what, code, printable(err)[:200])


def exact_sha(main, ref) -> tuple:
    """(sha, "") for exactly this ref, ("", the read and its error) when git calls it not valid, else (None, the read and its error)."""
    code, out, err = soft_read(main, ("show-ref", "--verify", "--hash", ref))
    if code == 0 and SHA_RE.fullmatch(out.strip()):
        sha = out.strip()
        # A case-insensitive filesystem lets a loose ref named the same but for case answer show-ref, and for-each-ref lists names exactly.
        code, out, err = soft_read(main, ("for-each-ref", "--format=%(objectname) %(refname)", ref))
        if code != 0:
            return None, failed("git for-each-ref", code, err)
        if out != "%s %s\n" % (sha, ref):
            return None, "git for-each-ref does not list %s alone at the commit git show-ref printed" % ref
        return sha, ""
    why = "git show-ref printed no sha" if code == 0 else failed("git show-ref", code, err)
    return ("" if code == 128 and err.strip() == "fatal: '%s' - not a valid ref" % ref else None), why


def local_tip(main, name) -> str:
    """The local branch's full tip sha, or an empty string when git holds no such branch. Any other read result raises READ_FAILED."""
    ref = "refs/heads/" + name
    tip, why = exact_sha(main, ref)
    if tip is None:
        raise Stop("READ_FAILED", why)
    if tip:
        return tip
    # show-ref prints the same error for a broken loose ref as for a missing one, and rev-parse warns on the broken one.
    code, _, err = OBS.read("git", main, ("rev-parse", "--verify", "--quiet", ref))
    if code not in (0, 1) or err.strip():
        raise Stop("READ_FAILED", "git rev-parse exited %d: %s" % (code, err.strip()[:200]))
    return ""


def printable(text) -> str:
    return " ".join("".join(" " if unicodedata.category(c) in UNPRINTED else c for c in HIDDEN_RE.sub(" ", text)).split())


def subject(text) -> str:
    text = printable(text)
    return text if len(text) <= SUBJECT_MAX else text[:SUBJECT_MAX - 3] + "..."


def commit_records(main, start, why, end, prefix, where) -> list:
    """The count of commits at end that start lacks, the newest 50 and the unlisted number, or why they stay unread."""
    if not start:
        return [(prefix + "commits", "unread, " + why)]
    span = "%s..%s" % (start, end)
    code, out, err = soft_read(main, COUNT + (span, "--"))
    if code != 0:
        return [(prefix + "commits", "unread, " + failed("git rev-list --count", code, err))]
    if not COUNT_RE.fullmatch(out):
        return [(prefix + "commits", "unread, git rev-list --count printed no count")]
    total = int(out)
    code, out, err = soft_read(main, LOG + (span, "--"))
    if code != 0:
        return [(prefix + "commits", "unread, " + failed("git log", code, err))]
    entries = [x for x in out.split("\0") if x]
    if not all(COMMIT_RE.match(x) for x in entries):
        return [(prefix + "commits", "unread, git log printed an entry that is no commit line")]
    recs = [(prefix + "commits", "%d %s" % (total, where))]
    for sha, _, text in (x.partition(" ") for x in entries):
        recs.append((prefix + "commit", " ".join(filter(None, (sha, subject(text))))))
    left = total - LISTED
    return recs + ([(prefix + "unlisted", "1 commit is not listed" if left == 1 else "%d commits are not listed" % left)] if left > 0 else [])


def inventory(main, base, cut, tip, wt) -> list:
    """The close's records: a named branch's local tip and the commits origin/<base> lacks, then a detached plan worktree's HEAD and its own."""
    start, why = "", "the base branch is unset"
    if base and base == cut:
        why = "the base branch is the plan branch"
    elif base and (tip or wt):
        start, why = exact_sha(main, "refs/remotes/origin/" + base)
    recs = []
    if cut:
        recs.append(("local", tip or "absent"))
        recs += commit_records(main, start, why, tip, "", "on %s that origin/%s lacks" % (cut, base)) if tip else []
    if wt:
        code, out, err = soft_read(wt, ("rev-parse", "HEAD"))
        head = out.strip() if code == 0 and SHA_RE.fullmatch(out.strip()) else ""
        if not head:
            why = "git rev-parse HEAD printed no sha" if code == 0 else failed("git rev-parse HEAD", code, err)
            return recs + [("detached-commits", "unread, " + why)]
        recs += [("detached", head)] + commit_records(main, start, why, head, "detached-", "at the detached HEAD that origin/%s lacks" % base)
    return recs


def close_case(main, wt, cut, recs):
    out = must(OBS.read("git", main, ("worktree", "list", "--porcelain")), "git worktree list")
    blocks = [(b[0][len("worktree "):], b) for b in (x.splitlines() for x in out.strip().split("\n\n")) if b and b[0].startswith("worktree ")]
    if not any(OBS.same_path(path, main) for path, _ in blocks):
        raise Stop("READ_FAILED", "git worktree list printed no block for the main checkout")
    held = False
    for path, lines in blocks:
        if "branch refs/heads/" + cut not in lines:
            continue
        if not OBS.same_path(path, main):
            raise Stop("BRANCH_ELSEWHERE", "%s holds %s" % (path, cut), [("worktree", path)])
        held = True
    tip = local_tip(main, cut)
    for path, lines in blocks if tip else ():
        if not OBS.same_path(path, main) and OBS.seat_path_ok(main, path) and "detached" in lines and "HEAD " + tip in lines:
            raise Stop("NOT_OWNED", "%s is a detached worktree at the commit of %s that the close cannot tie to this plan" % (path, cut))
    return "NO_LINKED_WORKTREE", wt, recs + [("branch", cut)] + ([("checkout", main)] if held else []), tip


def ready_checks(args, fm):
    plan, sev = SO.text_key(fm, "plan"), several(fm)
    if sev and args.repo is None:
        raise Stop("SEVERAL", "a several-repos note readies only under --for lead, with --repo <name> once per repo")
    if args.repo is not None and not sev:
        raise Stop("USAGE", "--repo goes only with a several-repos note")
    if not PLAN_RE.match(plan):
        raise Stop("REFUSED_PATH", "the note's plan key cannot name a worktree folder")
    cwd = os.path.realpath(args.cwd or os.getcwd())
    if sev:
        main, branch, own = target(fm, blocks_of(fm, cwd, plan, "WRONG_REPO"), cwd, plan, args.repo, "WRONG_REPO")
        git_dir, common = git_dirs(main)
        if not common or git_dir != common:
            raise Stop("WRONG_REPO", "%s is no main checkout" % main)
        return ready_repo(args, fm, main, branch, own)
    git_dir, common = git_dirs(cwd)
    if not common:
        raise Stop("WRONG_REPO", "%s is no checkout" % cwd)
    main = ST.main_checkout(cwd)
    if os.path.basename(main) != SO.text_key(fm, "repo"):
        raise Stop("WRONG_REPO", "%s is not the note's repo" % main)
    if git_dir != common:
        raise Stop("IN_WORKTREE", main)
    return ready_repo(args, fm, main, SO.text_key(fm, "branch"), True)


def ready_repo(args, fm, main, branch, own):
    plan = SO.text_key(fm, "plan")
    if not OBS.safe_text(main):
        raise Stop("USAGE", "the main checkout path cannot enter a command line")
    if branch and not safe_ref(branch):
        raise Stop("BAD_REF", "the note's branch is no safe branch name")
    wt = args.path or os.path.join(main, OBS.WORKTREES_DIR, plan)
    if not args.path and branch and not os.path.isdir(wt):
        wt = adopted(main, branch) or wt
    if not (OBS.seat_path_ok(main, wt) and OBS.safe_text(wt)):
        raise Stop("REFUSED_PATH", "the worktree path is not one folder under the main checkout's .claude/worktrees")
    default = default_of(main)
    base, named = base_of(fm, main, default, own)
    recs = [("default", default or "unset"), ("base", base or "unset")]
    recs += [] if args.for_ == "close" else [("install", install_of(main, os.path.basename(wt)))]
    seat = seat_of(main, args.self or []) if args.for_ == "run" else None
    recs += seat.records if seat else []
    cut = default_branch(branch, plan)
    if os.path.isdir(wt):
        owned(wt, main, branch, cut, plan, args)
        if args.for_ != "close":
            return "REUSE", wt, recs + [("branch", cut)]
        blocks = worktree_blocks(main)
        held = any(on == cut and OBS.same_path(p, main) for p, on in blocks)
        detached = any(on is None and OBS.same_path(p, wt) for p, on in blocks)
        tail = inventory(main, base, branch, local_tip(main, cut) if branch else None, wt if detached else None)
        return "REUSE", wt, recs + [("branch", cut)] + ([("checkout", main)] if held else []) + tail
    if seat:
        where = table(seat.state, seat.dirty, args.run, seat.branch, branch, base, named, default)
        if where == "main":
            return "MAIN", main, recs
        if where == "stop":
            raise Stop("HELD_DIRTY", "the main checkout is held and dirty on a rerun", seat.records)
    if args.for_ == "close":
        code, path, lane, tip = close_case(main, wt, cut, recs)
        return code, path, lane + (inventory(main, base, branch, tip, None) if branch else [])
    return add_case(main, wt, cut, branch, base, named, default, recs)


def ready(args):
    if (args.for_ == "run") != (args.run is not None):
        raise Stop("USAGE", "--run fresh or rerun goes with --for run and only with it")
    if args.self and args.for_ != "run":
        raise Stop("USAGE", "--self goes only with --for run")
    if args.repo is not None and args.for_ != "lead":
        raise Stop("USAGE", "--repo goes only with --for lead")
    if any(not ST.UUID_RE.match(s) for s in args.self or []):
        raise Stop("USAGE", "--self takes a full session id")
    if args.for_ == "close":
        args.detached = True
    try:
        fm, _ = SO.read_note(args.note)
    except SO.Stop as e:
        raise Stop("USAGE", "--note %s" % e.detail)
    try:
        return ready_checks(args, fm)
    except OBS.Refusal as e:
        raise Stop("READ_FAILED", e.detail)
    except OBS.CallRefused as e:
        raise Stop("READ_FAILED", "the read list refuses %s" % e)
    except ST.Refused as e:
        raise Stop("READ_FAILED", e.detail)
    except subprocess.TimeoutExpired as e:
        raise Stop("READ_FAILED", "%s timed out" % (e.cmd[0] if e.cmd else "a read"))


def main(argv=None):
    global ST, WR, SO, OBS, VP, TR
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
        TR = load("toolkit_topic_recall", "topic-recall.py")
        WR.ST = ST
        SO.OBS, SO.VP, SO.ST = OBS, VP, ST
    except Exception as e:
        finish("ENV", "cannot load a file beside worktree-fact.py: %s: %s" % (type(e).__name__, e), fmt)
    args = build_parser().parse_args(argv)
    # No setup rule covers record, so an argument that a rule's tail could match must not let it pass as another call.
    if args.command == "record" and any(ST.RULE_TAIL_RE.search(w) for w in argv):
        finish("USAGE", "an argument holds a toolkit script path, pass the text without it", fmt)
    try:
        if args.command == "ready":
            code, detail, records = ready(args)
            finish(code, detail, fmt, records)
        if args.scratchpad is not None:
            lead = session_of(args.scratchpad)
        elif ST.UUID_RE.match(args.lead):
            lead = args.lead
        else:
            raise Stop("USAGE", "--lead takes a full session id")
        ST.gate()
        code, detail = record(args, lead) if args.command == "record" else of(args, lead)
        finish(code, detail, fmt)
    except Stop as e:
        finish(e.code, e.detail, fmt, e.records)
    except ST.Outcome as e:
        if e.code in ("NEEDS_SETUP", "REFUSED_LOCATION", "SCHEMA_NEWER"):
            code = "NEEDS_SETUP"
        elif e.code in ("BUSY", "ENV_OLD", "USAGE", "READ_FAILED"):
            code = e.code
        else:
            code = "ENV"
        finish(code, e.detail, fmt)
    except OBS.Refusal as e:
        finish("ENV", e.detail, fmt)
    except OBS.CallRefused as e:
        finish("ENV", "the read list refuses %s" % e, fmt)
    except subprocess.TimeoutExpired as e:
        finish("READ_FAILED", "%s timed out" % (e.cmd[0] if e.cmd else "a read"), fmt)
    except (OSError, subprocess.SubprocessError) as e:
        finish("ENV", "%s: %s" % (type(e).__name__, e), fmt)
    except ST.sqlite3.Error as e:
        if type(e) is ST.sqlite3.DatabaseError:
            finish("NEEDS_SETUP", "state file %s cannot be read: %s: %s" % (ST.state_path(), type(e).__name__, e), fmt)
        finish("BUSY" if ST.is_busy(e) else "ENV", "%s: %s" % (type(e).__name__, e), fmt)


if __name__ == "__main__":
    main()
