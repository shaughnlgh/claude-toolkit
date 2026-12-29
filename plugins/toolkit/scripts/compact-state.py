#!/usr/bin/env python3
# toolkit-outcomes
# Prints the state header of a compact handoff: repo, branch, plan note, git ceiling and the uncommitted paths, held under the handoff cap.
# Prints one status line, an outcome code then detail, and the header lines after it. Reads only and writes no file. Usage and codes in docs/scripts.md and on --outcomes.
from __future__ import annotations

import argparse
import importlib.util
import os
import re
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
MIN_PYTHON = (3, 9)
CAP, RESERVE = 3000, 1000
OUTCOMES = {"STATE": 0, "USAGE": 2, "ENV": 3, "OVER_CAP": 10, "ENV_OLD": 18}
EVERY = ("ENV_OLD", "USAGE", "ENV")
SUBCOMMANDS = {"header": ("STATE", "OVER_CAP")}
CONTROL_RE = re.compile(r"[\x00-\x1f\x7f]")
ST = VP = RO = OBS = None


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
    parser = Parser(prog="compact-state.py", allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("header", allow_abbrev=False)
    p.add_argument("--scratchpad", required=True)
    p.add_argument("--repo", action="append", required=True)
    p.add_argument("--note")
    return parser


def clean(text) -> str:
    return CONTROL_RE.sub("?", text)


def git(root, *args):
    try:
        code, out, err = OBS.read("git", root, args)
    except OBS.CallRefused as e:
        raise Stop("ENV", "git %s in %s was refused: the call is not on the read list or the folder path holds a quote or a line break"
                   % (e.args_shape, clean(root))) from None
    except OBS.Refusal as e:
        raise Stop("ENV", e.detail) from None
    return code, out, err


def repo_root(path):
    code, out, err = git(path, "rev-parse", "--show-toplevel")
    if code == 0 and out.strip():
        return out.strip()
    probe = path
    while True:
        if os.path.lexists(os.path.join(probe, ".git")):
            raise Stop("ENV", "git rev-parse --show-toplevel failed in %s: %s" % (clean(path), clean(err.strip())))
        parent = os.path.dirname(probe)
        if parent == probe:
            return None
        probe = parent


def repo_name(root) -> str:
    code, out, err = git(root, "rev-parse", "--path-format=absolute", "--git-common-dir")
    if code != 0:
        raise Stop("ENV", "git rev-parse --git-common-dir failed in %s: %s" % (root, err.strip()))
    common = out.strip().rstrip("/")
    return os.path.basename(os.path.dirname(common) if common.endswith(".git") else root)


def branch(root) -> str:
    code, out, err = git(root, "branch", "--show-current")
    if code != 0:
        raise Stop("ENV", "git branch --show-current failed in %s: %s" % (root, err.strip()))
    return out.strip() or "none"


def uncommitted(root) -> list:
    code, out, err = git(root, "status", "--porcelain", "-uall", "-z", "--", OBS.WORKTREE_EXCLUDE)
    if code != 0:
        raise Stop("ENV", "git status failed in %s: %s" % (root, err.strip()))
    fields, paths, i = out.split("\0"), [], 0
    while i < len(fields):
        entry = fields[i]
        i += 1
        if len(entry) < 4:
            continue
        # A rename or copy entry is followed by its old path, which the header leaves out.
        if "R" in entry[:2] or "C" in entry[:2]:
            i += 1
        paths.append(entry[3:])
    return paths


def ceiling_line(pad) -> str:
    try:
        _, lines = RO.read_cache(pad)
    except RO.Stop as e:
        raise Stop("ENV", e.detail) from None
    if lines is None:
        return "git ceiling: unasked"
    first = lines[0]
    slug = first[len("plan: "):] if first.startswith("plan: ") else ""
    if not VP.SLUG_RE.match(slug):
        return "git ceiling: <unset> for plan <unset>"
    try:
        ceiling = RO.cache_keys(pad, slug).get("ceiling")
    except RO.Stop as e:
        raise Stop("ENV", e.detail) from None
    return "git ceiling: %s for plan %s" % (ceiling if ceiling in VP.RUN_OPTION_VALUES["ceiling"] else "<unset>", slug)


def size(lines) -> int:
    return sum(len(line.encode("utf-8")) + 1 for line in lines)


def top(path) -> str:
    return path.split("/", 1)[0] if "/" in path else "."


def grouped(paths, key) -> list:
    counts = {}
    for prefix, path in paths:
        k = (prefix, key(path))
        counts[k] = counts.get(k, 0) + 1
    return ["- uncommitted: %s%s/ (%d paths)" % (prefix, folder, n) for (prefix, folder), n in counts.items()]


def bullets(paths, budget) -> list | None:
    """paths holds (prefix, path) pairs. Returns the first form that fits the budget, or None when none fits."""
    if not paths:
        return []
    tops = {(prefix, top(path)) for prefix, path in paths}
    for form in (["- uncommitted: %s%s" % (prefix, path) for prefix, path in paths],
                 grouped(paths, lambda p: os.path.dirname(p) or "."),
                 grouped(paths, top),
                 ["- uncommitted: %d paths in %d top folders" % (len(paths), len(tops))]):
        if size(form) <= budget:
            return form
    return None


def check_pad(pad):
    try:
        return ST.scratchpad_path(pad)
    except ValueError as e:
        raise Stop("USAGE", str(e)) from None


def cmd_header(args):
    pad = check_pad(args.scratchpad)
    if args.note is not None and (not args.note or CONTROL_RE.search(args.note)):
        raise Stop("USAGE", "--note must be one line of text")
    several = len(args.repo) > 1
    head, paths = ["# Compact handoff"], []
    for given in args.repo:
        path = os.path.abspath(given)
        if not os.path.isdir(path) or CONTROL_RE.search(path):
            raise Stop("USAGE", "--repo %s is not a folder" % clean(given))
        root = repo_root(path)
        if root is None:
            head += ["repo: none", "branch: none"]
            continue
        name = repo_name(root)
        head += ["repo: %s (%s)" % (clean(name), clean(root)), "branch: %s" % clean(branch(root))]
        paths += [(clean(name) + "/" if several else "", clean(p)) for p in uncommitted(root)]
    head += ["plan note: %s" % (args.note if args.note not in (None, "-") else "none"), ceiling_line(pad), "open:"]
    used = size(head)
    if used > CAP - RESERVE:
        raise Stop("OVER_CAP", "the header holds %d bytes before any open item, over the %d byte limit" % (used, CAP - RESERVE))
    form = bullets(paths, CAP - RESERVE - used)
    if form is None:
        raise Stop("OVER_CAP", "%d uncommitted paths do not fit in %d bytes in any grouping" % (len(paths), CAP - RESERVE - used))
    lines = head + form
    used = size(lines)
    return "STATE", "%d bytes used, %d bytes left for last skill, done, next and the other open items" % (used, CAP - used), lines


def main(argv=None):
    global ST, VP, RO, OBS
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ["--outcomes"]:
        print_outcomes(argv[1:])
    if tuple(sys.version_info[:2]) < MIN_PYTHON:
        finish("ENV_OLD", "python %d.%d below floor %d.%d" % (sys.version_info[0], sys.version_info[1], MIN_PYTHON[0], MIN_PYTHON[1]))
    try:
        ST = load("toolkit_state", "state.py")
        VP = load("toolkit_validate_plan", "validate-plan.py")
        RO = load("toolkit_run_options", "run-options.py")
        OBS = load("toolkit_observe", os.path.join("lib", "observe.py"))
    except Exception as e:
        finish("ENV", "cannot load a file beside compact-state.py: %s: %s" % (type(e).__name__, e))
    args = build_parser().parse_args(argv)
    try:
        finish(*cmd_header(args))
    except Stop as e:
        finish(e.code, e.detail)
    except Exception as e:
        finish("ENV", "%s: %s" % (type(e).__name__, e))


if __name__ == "__main__":
    main()
