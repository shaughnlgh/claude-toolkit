#!/usr/bin/env python3
# toolkit-outcomes
# Decides ship-flow section 7b's waits, relaunches and round budgets from ship-runner result codes and watch-mr.sh exits, read-only.
# Reads only the files it is handed, writes no file, puts no state and runs no host or git command. Usage and codes in docs/scripts.md and on --outcomes.
from __future__ import annotations

import argparse
import json
import os
import re
import shlex
import sys

MIN_PYTHON = (3, 9)
OUTCOMES = {
    "WAIT": 0, "RELAUNCH_MERGE": 0, "BUDGETS": 0, "USAGE": 2, "ENV": 3, "READ_HOLD": 10, "RELAUNCH_RELEASE": 10,
    "REPORT": 11, "STOP_STUCK": 11, "CAP": 12, "STOP_WAIT": 12, "LISTS_DIFFER": 13, "STOP_MISMATCH": 13,
    "CODES_MISSING": 14, "UNKNOWN_CODE": 15, "UNKNOWN_LABEL": 16, "ENV_OLD": 17,
}
COMMON = ["USAGE", "ENV", "ENV_OLD"]
CHECKS = ["LISTS_DIFFER", "CODES_MISSING", "UNKNOWN_CODE", "UNKNOWN_LABEL"]
SUB_CODES = {
    "decide": ["WAIT", "READ_HOLD", "REPORT", "CAP"] + CHECKS + COMMON,
    "after": ["RELAUNCH_MERGE", "RELAUNCH_RELEASE", "STOP_STUCK", "STOP_WAIT", "STOP_MISMATCH"] + COMMON,
    "budgets": ["BUDGETS"] + CHECKS + COMMON,
}
# ship-runner.js CODES, STAGE_LABELS and NONE_MINUTES hold the same values, and verify.sh holds them equal.
CODES = (
    "agent-returned-nothing", "agent-reported-blockers", "agent-denied", "unknown-code", "prep-fetch-failed",
    "prep-detached-head", "prep-wrong-branch", "protected-branch", "auth-failed", "foreign-staged-paths",
    "listed-paths-unchanged", "remote-not-at-head", "mr-targets-other-branch", "mr-not-merged", "tag-on-other-commit",
    "record-commit-unread", "carried-finding-outside-paths", "commit-made-nothing", "strict-push-refused",
    "push-left-remote-behind", "carried-read-head-mismatch", "mr-create-returned-nothing", "mr-still-draft",
    "pipeline-start-no-id", "reviewer-not-added", "reviewer-not-listed", "pipeline-none", "pipeline-other-commit",
    "pipeline-pending", "pipeline-red", "fix-not-pushed", "fix-pushed-nothing", "pipeline-all-skipped", "bot-review-missing",
    "review-request-posted-twice", "review-request-did-nothing", "bot-review-in-progress", "requested-review-pending",
    "requested-review-account-mismatch", "carried-commit-made-nothing", "carried-hold-outside-paths",
    "carried-hold-message-changed", "carried-read-pending", "carried-fix-outside-paths", "carried-finding-unresolved",
    "carried-verify-failed", "thread-verify-failed", "pushback-not-posted", "thread-already-fixed-not-closed",
    "thread-fix-outside-files", "thread-fix-missed-file", "thread-fix-stray-instance", "thread-fix-not-closed",
    "ruled-fix-outside-paths", "ruled-fix-hands-off", "ruled-fix-no-test", "ruled-fix-not-built", "ruled-fix-weakens-test",
    "ruled-fix-verify-failed", "ruled-fix-commit-differs", "ruled-fix-not-closed", "ruling-malformed", "ruling-stale",
    "ruling-no-verify", "ruling-strict", "unrecorded-commits", "merge-refused", "merge-changes-requested", "merge-not-mergeable",
    "merge-not-landed", "pipeline-not-green", "pipeline-other-head", "review-not-landed", "review-account-mismatch",
    "review-refused", "mr-draft", "threads-unfetched", "threads-open", "changes-requested", "carried-untested",
    "ruled-fix-unvalidated", "seat-other-head", "fix-files-unread", "fix-outside-paths", "reviewed-files-unread",
    "reviewed-hands-off", "post-merge-target-moved", "post-merge-rerun-failed", "post-merge-rerun-no-result",
    "post-merge-pending", "post-merge-red-no-run", "post-merge-red", "tag-not-pushed", "release-entry-missing",
)
STAGE_LABELS = (
    "prep:fetch", "prep:state", "commit:paths", "push:branch", "mr:create", "mr:reviewers", "mr:ready", "mr:reviewer",
    "pipeline:start", "pipeline:watch", "pipeline:watch:carried", "pipeline:watch:ready", "pipeline:watch:threads",
    "pipeline:watch:merge", "pipeline:fix", "carried:commit", "carried:fix", "carried:recheck", "review:request",
    "review:landed", "threads:wait", "threads:settle", "threads:fetch", "threads:verdict", "threads:pushback", "threads:fix",
    "threads:verify", "threads:ruled", "threads:ruled-check", "threads:ruled-push", "merge:paths", "merge:mr", "postmerge:watch",
    "postmerge:rerun", "postmerge:rewatch", "release:tag", "release:entry", "cleanup:state", "cleanup:run",
)
NONE_MINUTES = 2
BOUND = 180
CAP_COUNT = 3
THREAD_ROUNDS = 3
WAIT_MODES = {
    "pipeline-pending": "pipeline", "bot-review-missing": "threads", "bot-review-in-progress": "review",
    "requested-review-pending": "requested", "post-merge-pending": "post-merge",
}
READ_CODE = "carried-read-pending"
MODES = ("pipeline", "threads", "review", "requested", "post-merge")


class Stop(Exception):
    def __init__(self, code, detail="", **extra):
        super().__init__(detail)
        self.code = code
        self.detail = detail
        self.extra = extra


def clean(v) -> str:
    return " ".join(str(v).split())


def finish(code, detail, fmt, extra=None):
    extra = extra or {}
    if fmt == "json":
        out = {"outcome": code, "exit": OUTCOMES[code], "detail": clean(detail)}
        out.update(extra)
        print(json.dumps(out, separators=(",", ":")))
    else:
        print(code + (" " + clean(detail) if detail else ""))
        if extra.get("command"):
            print(extra["command"])
    sys.exit(OUTCOMES[code])


class Parser(argparse.ArgumentParser):
    fmt = "text"

    def error(self, message):
        finish("USAGE", message, Parser.fmt)


def count(v: str) -> int:
    if not re.fullmatch(r"[0-9]{1,6}", v):
        raise argparse.ArgumentTypeError("must be a whole number, got %r" % v)
    return int(v)


def exit_code(v: str) -> int:
    if not re.fullmatch(r"[0-9]{1,3}", v):
        raise argparse.ArgumentTypeError("must be an exit code, got %r" % v)
    return int(v)


def build_parser():
    parser = Parser(prog="ship-wait.py", allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True)
    d = sub.add_parser("decide", allow_abbrev=False)
    d.add_argument("--result", required=True)
    d.add_argument("--launch", required=True)
    d.add_argument("--count", required=True, type=count)
    d.add_argument("--plugin-root", required=True)
    a = sub.add_parser("after", allow_abbrev=False)
    a.add_argument("--mode", required=True, choices=MODES)
    a.add_argument("--exit", required=True, type=exit_code, dest="exit_code")
    a.add_argument("--status", required=True)
    a.add_argument("--launch", required=True)
    b = sub.add_parser("budgets", allow_abbrev=False)
    b.add_argument("--first-launch", required=True)
    b.add_argument("--result", required=True, action="append")
    for p in (d, a, b):
        p.add_argument("--format", choices=["text", "json"], default="text")
    return parser


def load(path: str, what: str) -> dict:
    try:
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
    except OSError as e:
        raise Stop("ENV", "cannot read the %s file %s: %s" % (what, path, e.strerror or e))
    try:
        data = json.loads(text)
    except ValueError as e:
        raise Stop("USAGE", "the %s file %s is not JSON: %s" % (what, path, e))
    if not isinstance(data, dict):
        raise Stop("USAGE", "the %s file %s is not a JSON object" % (what, path))
    return data


def obj(v) -> dict:
    return v if isinstance(v, dict) else {}


def check(r: dict, path: str) -> list:
    """Fails closed on a result a reader cannot trust and returns its blockedCodes."""
    for key in ("blocked", "incomplete", "handoff"):
        if key not in r:
            raise Stop("CODES_MISSING", "the result %s has no %s key" % (path, key))
    blocked, incomplete = r["blocked"], r["incomplete"]
    if not isinstance(blocked, list) or not isinstance(incomplete, list):
        raise Stop("CODES_MISSING", "the result %s holds blocked or incomplete that is not a list" % path)
    if blocked and "blockedCodes" not in r:
        raise Stop("CODES_MISSING", "the result %s has %d blocked entries and no blockedCodes" % (path, len(blocked)))
    codes = r.get("blockedCodes", [])
    merge = r.get("mergeReasonCodes") or []
    skipped = r.get("rulingsSkipped") or []
    if not isinstance(codes, list) or not isinstance(merge, list) or not isinstance(skipped, list):
        raise Stop("CODES_MISSING", "the result %s holds blockedCodes, mergeReasonCodes or rulingsSkipped that is not a list" % path)
    if len(codes) != len(blocked):
        raise Stop("LISTS_DIFFER", "the result %s holds %d blocked entries and %d blockedCodes" % (path, len(blocked), len(codes)))
    for c in codes + merge + [obj(s).get("code") for s in skipped]:
        if c not in CODES or c == "unknown-code":
            raise Stop("UNKNOWN_CODE", "the result %s holds the code %s, which CODES lacks or the runner wrote for a code its table lacks" % (path, json.dumps(c)))
    for label in incomplete:
        stem = re.sub(r":[0-9]+\Z", "", label) if isinstance(label, str) else label
        if stem not in STAGE_LABELS:
            raise Stop("UNKNOWN_LABEL", "the result %s holds the stage label %s, whose stem STAGE_LABELS lacks" % (path, json.dumps(label)))
    return codes


def need(v, what: str):
    if v is None or v == "" or isinstance(v, (dict, list, bool)):
        raise Stop("REPORT", "the wait needs %s, which the result and the launch lack" % what)
    return str(v)


def watcher(mode: str, r: dict, launch: dict, root: str) -> str:
    mr = obj(r.get("mr")) or obj(launch.get("mr"))
    head = r.get("headSha")
    base = ["bash", os.path.join(root, "scripts", "watch-mr.sh"), need(launch.get("host"), "host"),
            need(launch.get("remotePath"), "remotePath"), need(mr.get("number"), "mr.number")]
    if mode == "pipeline":
        pipe = obj(r.get("pipeline"))
        argv = base + ["pipeline", "--sha", need(pipe.get("sha") or head, "pipeline.sha or headSha"), "--bound", str(BOUND)]
        if launch.get("noCiConfig") is True:
            argv += ["--none", str(NONE_MINUTES)]
        if pipe.get("pipelineId") is not None:
            argv += ["--pipeline", need(pipe.get("pipelineId"), "pipeline.pipelineId")]
        for name in launch.get("reviewStatuses") or []:
            argv += ["--review-status", need(name, "a reviewStatuses name")]
    elif mode == "threads":
        argv = base + ["threads", "--sha", need(head, "headSha"), "--bound", str(BOUND)]
        for login in launch.get("botAuthors") or []:
            argv += ["--bot", need(login, "a botAuthors login")]
    elif mode == "review":
        argv = base + ["review", "--sha", need(head, "headSha"), "--bound", str(BOUND)]
        for login in dict.fromkeys((launch.get("botAuthors") or []) + (launch.get("botLogins") or [])):
            argv += ["--bot", need(login, "a bot login")]
    elif mode == "requested":
        argv = base + ["review", "--sha", need(head, "headSha"), "--bound", str(BOUND), "--bot",
                       need(launch.get("reviewBot") or launch.get("reviewer"), "reviewBot or reviewer"), "--requested"]
        # The runner's settleReview drops the same entries: the head and any that are not lowercase hex.
        for sha in r.get("reviewShas") or []:
            if sha != head and isinstance(sha, str) and re.fullmatch(r"[0-9a-f]{7,64}", sha):
                argv += ["--also-sha", need(sha, "a reviewShas entry")]
    else:
        argv = base + ["post-merge", "--sha", need(obj(r.get("merged")).get("sha"), "merged.sha"), "--branch",
                       need(launch.get("baseBranch") or launch.get("defaultBranch"), "baseBranch or defaultBranch"),
                       "--bound", str(BOUND), "--none", str(NONE_MINUTES)]
    return " ".join(shlex.quote(x) for x in argv)


def decide(args):
    root = args.plugin_root
    if not os.path.isfile(os.path.join(root, "scripts", "watch-mr.sh")):
        raise Stop("USAGE", "--plugin-root %s holds no scripts/watch-mr.sh" % root)
    launch = load(args.launch, "launch")
    r = load(args.result, "result")
    codes = check(r, args.result)
    merge = r.get("mergeReasonCodes") or []
    named = " ".join(codes + merge) or "none"
    # A same-ask relaunch keeps the ceiling and rebuilds no ruledShas, so a ruled fix merges only on a later ask.
    if any(obj(t).get("ruled") is True for t in obj(r.get("threads")).get("fixed") or []):
        raise Stop("REPORT", "the run pushed a ruled fix, which merges only on a later ask, codes %s" % named, codes=codes)
    one = codes[0] if r["handoff"] is None and not r["incomplete"] and len(codes) == 1 else None
    if one in WAIT_MODES or one == READ_CODE:
        if args.count >= CAP_COUNT:
            raise Stop("CAP", "%s at wait count %d, the cap is %d watchers or read relaunches" % (one, args.count, CAP_COUNT), codes=codes)
        if one == READ_CODE:
            raise Stop("READ_HOLD", "%s waits for a read of the held commit before the read relaunch" % one, codes=codes)
        mode = WAIT_MODES[one]
        command = watcher(mode, r, launch, root)
        raise Stop("WAIT", "%s waits in mode %s" % (one, mode), codes=codes, mode=mode, command=command)
    raise Stop("REPORT", "codes %s" % named, codes=codes)


def after(args):
    launch = load(args.launch, "launch")
    e, status = args.exit_code, clean(args.status)
    if args.mode == "post-merge":
        if e in (0, 10, 13):
            raise Stop("RELAUNCH_RELEASE", "watch exit %d: %s" % (e, status))
        raise Stop("STOP_WAIT", "watch exit %d: %s" % (e, status))
    if e in (0, 10, 15, 16) or (e == 13 and launch.get("noCiConfig") is True):
        raise Stop("RELAUNCH_MERGE", "watch exit %d: %s" % (e, status))
    if e == 11:
        m = re.fullmatch(r"STUCK (\S+) ([0-9]+)", status)
        minutes = int(m.group(2)) if m else None
        raise Stop("STOP_STUCK", "the pipeline sat stuck for %s minutes: %s" % (minutes if m else "unknown", status), minutes=minutes)
    if e == 17:
        m = re.fullmatch(r"MISMATCH (\S+) (\S+) (\S+)", status)
        login, kind = (m.group(2), m.group(3)) if m else (None, None)
        raise Stop("STOP_MISMATCH", "the review came from %s of type %s, not the configured account: %s" % (login, kind, status),
                   login=login, type=kind)
    raise Stop("STOP_WAIT", "watch exit %d: %s" % (e, status))


def rounds(r: dict, part: str) -> int:
    n = obj(r.get(part)).get("rounds")
    return n if isinstance(n, int) and not isinstance(n, bool) and n > 0 else 0


def budgets(args):
    first = load(args.first_launch, "first launch")
    results = [(p, load(p, "result")) for p in args.result]
    for p, r in results:
        check(r, p)
    fix = first.get("maxFixRounds", 1)
    if not isinstance(fix, int) or isinstance(fix, bool) or fix < 0:
        raise Stop("USAGE", "the first launch's maxFixRounds is not a whole number: %s" % json.dumps(fix))
    fix = max(0, fix - sum(rounds(r, "pipeline") for _, r in results))
    thread = max(0, THREAD_ROUNDS - sum(rounds(r, "threads") for _, r in results))
    raise Stop("BUDGETS", "maxFixRounds %d maxThreadRounds %d" % (fix, thread), maxFixRounds=fix, maxThreadRounds=thread)


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ["--outcomes"]:
        if argv[1:] not in ([], ["decide"], ["after"], ["budgets"]):
            finish("USAGE", "--outcomes takes at most one subcommand, decide, after or budgets", "text")
        for sub in argv[1:] or list(SUB_CODES):
            for code in SUB_CODES[sub]:
                print("%s %s %d" % (sub, code, OUTCOMES[code]))
        sys.exit(0)
    fmt = "json" if "--format=json" in argv or any(a == "--format" and b == "json" for a, b in zip(argv, argv[1:])) else "text"
    Parser.fmt = fmt
    if tuple(sys.version_info[:2]) < MIN_PYTHON:
        finish("ENV_OLD", "python %d.%d below floor %d.%d" % (sys.version_info[0], sys.version_info[1], MIN_PYTHON[0], MIN_PYTHON[1]), fmt)
    args = build_parser().parse_args(argv)
    try:
        {"decide": decide, "after": after, "budgets": budgets}[args.command](args)
    except Stop as e:
        finish(e.code, e.detail, fmt, e.extra)
    except Exception as e:
        finish("ENV", "%s: %s" % (type(e).__name__, e), fmt)


if __name__ == "__main__":
    main()
