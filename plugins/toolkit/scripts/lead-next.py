#!/usr/bin/env python3
# toolkit-outcomes
"""Prints the lead's one next step for each status line of one worker script call, and never acts. Usage and codes in docs/scripts.md and on --outcomes."""
from __future__ import annotations

import argparse
import importlib.util
import json
import os
import re
import shlex
import stat
import subprocess
import sys

HERE = os.path.dirname(os.path.realpath(__file__))
ROOT = os.path.dirname(HERE)
MIN_PYTHON = (3, 9)
MAX_BYTES = 65536
ECHO_MAX = 300
STATUS_TIMEOUT_S = 60
INPUT_NAME = "lead-next.in"
SOURCES = ("spawn", "wake", "watch", "status", "adopt", "remove")
OUTCOMES = {"ADVISED": 0, "OFFER": 0, "USAGE": 2, "ENV": 3, "UNMATCHED": 10, "NO_RECORD": 11, "RECORDS_UNREAD": 12, "NO_EVENT": 13, "ENV_OLD": 18,
            "NOTE_UNREADABLE": 19, "REFUSED_VALUE": 20, "REFUSED_NOTE": 21}
SUB_CODES = {"advise": ("ADVISED", "USAGE", "ENV", "UNMATCHED", "NO_RECORD", "RECORDS_UNREAD", "NO_EVENT", "ENV_OLD"),
             "offer": ("OFFER", "USAGE", "ENV", "NOTE_UNREADABLE", "REFUSED_VALUE", "REFUSED_NOTE", "ENV_OLD")}
ROUTES = ("plan-guide", "wayfinder")
CHECKS = ("READY", "NOBG")
KEY_RE = re.compile(r"[a-z0-9][a-z0-9-]{0,62}\Z")
RENAME_LINE = ("Optional: run `/rename lead-<name>`, with a name for the whole job this session leads, so session lists show this session as "
               "the lead. Skipping it changes nothing.")
WORKER_FORM = ("The plan note is scaffolded. Start worker-plan-<key> to plan it?",
               "- `start the worker` or `yes`: starts worker-plan-<key> in the background to run the plan flow on the note with the crawl's "
               "evidence, and to stop for your approval here (recommended). I tell you here when it needs you or finishes.",
               "- `no`: the plan note stays scaffolded and nothing starts. Say `start the worker` when you are ready.")
TWO_OPTION_FORM = ("The plan note is scaffolded. Run the plan flow on it now?",
                   "- `run the plan flow` or `yes`: plans the note in this session with the plan-builder workflow and stops for your approval "
                   "(recommended).",
                   "- `plan by hand` or `no`: planning continues in this session under plan-guide.")
NO_NAME_FORM = ("This session has no name I can read, so I cannot start a worker under it yet. Run `/rename lead-<name>`, with a name for the "
                "whole job this session leads, or tell me this session's name when `/rename` is not available.")
UUID_RE = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\Z")
SHORT_RE = re.compile(r"[0-9a-f]{8}\Z")
TASK_RE = re.compile(r"[A-Za-z0-9]{1,32}\Z")
WRAPPER_RE = re.compile(r"Exit code ([0-9]{1,3})\Z")
TRAILER_RE = re.compile(r"\[exited with code ([0-9]{1,3})\]\Z")
EVENTS = ("NEEDS", "PUSH", "UNREAD", "SHAPE", "IDLE", "NOSTART", "GONE", "UNOWNED", "LIMIT")
NEEDS_RECORD = ("idle", "nostart", "limit")
LATER = ", the worker watch records it on a later round"
INMAIN_HEAD = "a worker of type "
INMAIN_MID = " is inside a main checkout or a bare repo"
QUOTED = ("Scratchpad moved:", "Scratchpad carry failed:")
NOFULL = "notice: the worker's full session id could not be read"
# The status and adopt codes of worker-records.py at their exits, as its --outcomes prints them.
STATUS_CODES = {"STATUS": 0, "USAGE": 2, "ENV": 3, "BAD_ID": 11, "BUSY": 13, "PARTIAL": 14, "ENV_OLD": 18, "NEEDS_SETUP": 19,
                "CHAIN_BROKEN": 20}
ADOPT_CODES = {"ADOPTED": 0, "USAGE": 2, "ENV": 3, "BAD_ID": 11, "BUSY": 13, "ENV_OLD": 18, "NEEDS_SETUP": 19, "CHAIN_BROKEN": 20,
               "LEAD_LIVE": 22, "WORKER_NOT_LIVE": 23, "ALREADY_OWNED": 24, "UNREADABLE": 26, "PROOF_UNREADABLE": 30, "REFUSED_WRITER": 31,
               "NO_ENTRY": 33}
SPAWN_WORDS = {("READY", 0): "ready", ("NOBG", 12): "nobg", ("NOMODE", 13): "nomode", ("UNRECORDED", 14): "unrecorded",
               ("INMAIN", 15): "inmain", ("UNTRUSTED", 16): "untrusted", ("SEATED", 18): "seated", ("NOWORKTREE", 19): "noworktree",
               ("STALEWORKTREE", 19): "noworktree", ("CWDDIFFERS", 19): "cwddiffers", ("NOTROOT", 19): "notroot", ("REREADY", 19): "reready",
               ("READFAILED", 19): "readfailed"}
WAKE_WORDS = {("NOBG", 12): "wake_nobg", ("UNRECORDED", 14): "wake_unrecorded", ("UNTRUSTED", 16): "wake_untrusted", ("NOTLEAD", 17): "notlead",
              ("UNKNOWN", 17): "wake_unknown", ("NOTOWNED", 17): "wake_notowned", ("ACTIVE", 17): "wake_active", ("WAITING", 17): "wake_waiting",
              ("LIMITED", 17): "wake_limited", ("NOLIST", 17): "wake_nolist"}
WATCH_EXITS = {("BOUND", 10): "bound", ("NONE", 11): "none", ("RUNNING", 12): "running"}
REMOVE_WORDS = {("UNKNOWN", 12): "remove_unknown", ("NOTOWNED", 13): "remove_notowned"}
STATUS_CONTEXT = ("worker:", "linked:", "pending:", "note:")
STAND = "the other blocks stand"
IDLE_WHY = "the script cannot read the report, so the Seat bullet and the Stop and removal bullet decide which condition holds"

INPUT = None
INPUT_READ = False
TASK_MODE = False


class Once(argparse.Action):
    """Stores a value and refuses the flag a second time."""

    def __call__(self, parser, ns, values, option_string=None):
        seen = ns.__dict__.setdefault("_seen", set())
        if self.dest in seen:
            raise argparse.ArgumentError(self, "given twice")
        seen.add(self.dest)
        setattr(ns, self.dest, True if self.nargs == 0 else values)


class Parser(argparse.ArgumentParser):
    def error(self, message):
        usage(message)


def one_line(text) -> str:
    return " ".join(str(text).split())


def finish(code: str, detail: str = ""):
    print(code + (" " + one_line(detail) if detail else ""))
    sys.exit(OUTCOMES[code])


def task_fallback() -> str:
    return "write %s with the exit's lines and run again with --exit and without --task" % (INPUT or "<scratchpad>/" + INPUT_NAME)


def usage(why: str):
    if TASK_MODE:
        why += ", " + task_fallback()
    elif INPUT is not None and (INPUT_READ or is_regular(INPUT)):
        why += ", write %s again with the Write tool and run again" % INPUT
    finish("USAGE", why)


def is_regular(path: str) -> bool:
    try:
        return stat.S_ISREG(os.lstat(path).st_mode)
    except OSError:
        return False


def lead_of(value: str) -> tuple[str | None, str]:
    """The lead id that a --scratchpad value names, else None and the reason."""
    pad = value.rstrip("/") or value
    parent = os.path.basename(os.path.dirname(pad))
    if os.path.basename(pad) != "scratchpad" or not UUID_RE.match(parent):
        return None, "--scratchpad must be a folder named scratchpad inside a folder named for the lead's full session id"
    if os.path.islink(pad) or not os.path.isdir(pad):
        return None, "--scratchpad %s is not a folder" % one_line(value)[:ECHO_MAX]
    sid = os.environ.get("CLAUDE_CODE_SESSION_ID")
    if sid and sid != parent:
        return None, "--scratchpad belongs to session %s, not to this session %s" % (parent, one_line(sid)[:64])
    return parent, ""


def input_path(argv: list[str]) -> str | None:
    """The input file path once exactly one valid --scratchpad of this session is given, else None."""
    values = []
    for i, a in enumerate(argv):
        if a == "--scratchpad":
            values.append(argv[i + 1] if i + 1 < len(argv) else "")
        elif a.startswith("--scratchpad="):
            values.append(a[len("--scratchpad="):])
    if len(values) != 1 or not values[0]:
        return None
    lead, _ = lead_of(values[0])
    return None if lead is None else os.path.join(values[0].rstrip("/") or values[0], INPUT_NAME)


def drop_input(path: str | None) -> None:
    if path is None or not is_regular(path):
        return
    try:
        os.unlink(path)
    except OSError as e:
        sys.stderr.write("warning: %s could not be removed: %s\n" % (path, e))


def identity(scratchpad: str) -> str:
    lead, why = lead_of(scratchpad)
    if lead is None:
        usage(why)
    return lead


def read_capped(path: str, refuse) -> bytes:
    """Reads a regular file of at most MAX_BYTES without following a symlink, else calls refuse with the reason."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | getattr(os, "O_NONBLOCK", 0))
    except FileNotFoundError:
        refuse("missing")
    except OSError as e:
        refuse("not readable: %s" % e.strerror)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            refuse("not a regular file")
        if st.st_size > MAX_BYTES:
            refuse("over %d bytes" % MAX_BYTES)
        chunks, total = [], 0
        while True:
            b = os.read(fd, 65536)
            if not b:
                break
            total += len(b)
            if total > MAX_BYTES:
                refuse("over %d bytes" % MAX_BYTES)
            chunks.append(b)
        return b"".join(chunks)
    finally:
        os.close(fd)


def split_lines(data: bytes) -> list[str]:
    out = []
    for raw in data.decode("utf-8", "replace").split("\n"):
        line = raw.rstrip()
        if line:
            out.append(line)
    return out


def read_input(exit_code: int | None) -> tuple[int, list[str]]:
    global INPUT_READ
    path = INPUT
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        usage("write %s with the Write tool for this event first" % path)
    except OSError as e:
        finish("ENV", "%s: %s" % (path, e.strerror))
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
        usage("%s is a symlink or not a regular file, so it is left in place, remove it and write the file with the Write tool" % path)

    def refuse(why):
        usage("%s is %s" % (path, why))

    data = read_capped(path, refuse)
    INPUT_READ = True
    drop_input(path)
    lines = split_lines(data)
    if lines:
        m = WRAPPER_RE.match(lines[0])
        if m:
            if int(m.group(1)) != exit_code:
                usage("the input's Exit code %s line differs from --exit %d" % (m.group(1), exit_code))
            lines = lines[1:]
    return exit_code, lines


def read_task(scratchpad: str, task: str, exit_code: int | None) -> tuple[int | None, list[str]]:
    pad = scratchpad.rstrip("/") or scratchpad
    path = os.path.join(os.path.dirname(pad), "tasks", task + ".output")

    def refuse(why):
        usage("task %s output not readable as a finished task: %s" % (task, why))

    lines = split_lines(read_capped(path, refuse))
    if not lines:
        refuse("empty")
    last = lines[-1].strip()
    m = TRAILER_RE.match(last)
    if m:
        got = int(m.group(1))
    elif last == "[killed]":
        got = None
    else:
        refuse("no trailer")
    if exit_code is not None and got != exit_code:
        usage("task %s %s and --exit is %d" % (task, "was killed" if got is None else "ended with exit %d" % got, exit_code))
    return got, lines[:-1]


def fields(line: str, keep_right: int) -> list[str] | None:
    """The first word, the middle and keep_right fields from the right, split on whitespace, or None when too few."""
    parts = line.split(None, 1)
    if len(parts) < 2:
        return None
    rest = parts[1].rsplit(None, keep_right)
    if len(rest) != keep_right + 1:
        return None
    return [parts[0]] + rest


def echo(line: str) -> str:
    return re.sub(r"[\x00-\x08\x0a-\x1f\x7f]", " ", line)[:ECHO_MAX]


def classify(source: str, exit_code: int | None, line: str) -> tuple[str, dict] | None:
    """Looks up a line by source, first word and exit, and returns its case and fields, or None."""
    words = line.split()
    word = words[0]
    if source in ("spawn", "wake"):
        if line.startswith("pending:") and exit_code == 0:
            return ("pending_later" if line.endswith(LATER) else "pending_unavailable"), {}
        if source == "spawn" and line.startswith(NOFULL):
            return ("nofull", {}) if exit_code == 0 else None
        if source == "spawn" and (line.startswith("warning:") or line.startswith(QUOTED)):
            return ("quote_start" if exit_code in (0, 14) else "quote_failed"), {}
        if line.startswith("error:"):
            if exit_code == 14:
                return "context_unrecorded", {}
            if exit_code in (2, 3):
                return source + "_failed", {}
            return None
        if source == "spawn" and exit_code == 15 and line.startswith(INMAIN_HEAD) and INMAIN_MID in line:
            return "context_inmain", {}
        if source == "spawn" and exit_code == 19 and (word, 19) not in SPAWN_WORDS:
            return "context_worktree", {}
        if exit_code == 0:
            if source == "spawn" and word == "CWD" and len(words) >= 2:
                return "context", {}
            if source == "spawn" and word == "STARTED" and len(words) in (3, 4) and SHORT_RE.match(words[1]) \
                    and (len(words) == 3 or UUID_RE.match(words[3])):
                return "started", {"short": words[1], "name": words[2]}
            if source == "spawn" and word == "READY" and len(words) >= 2:
                return "ready", {}
            if source == "wake" and word in ("WOKEN", "COPIED") and len(words) >= 3 and SHORT_RE.match(words[1]):
                return word.lower(), {"short": words[1], "name": " ".join(words[2:])}
            return None
        case = (SPAWN_WORDS if source == "spawn" else WAKE_WORDS).get((word, exit_code))
        return (case, {"rest": " ".join(words[1:])}) if case else None
    if source == "watch":
        if line.startswith("warning:"):
            return "quote_events", {}
        if exit_code is None:
            return None
        if line.startswith("error:"):
            if exit_code == 2:
                return "watch_usage", {}
            if exit_code == 3:
                if "ENV_OLD" in line or "python3 not found" in line:
                    return "watch_unavailable", {}
                return "watch_failed", {}
            return None
        if exit_code != 0:
            case = WATCH_EXITS.get((word, exit_code))
            return (case, {}) if case and len(words) == 1 else None
        return classify_event(word, line, words)
    if source in ("status", "adopt"):
        codes = STATUS_CODES if source == "status" else ADOPT_CODES
        if codes.get(word) == exit_code:
            return "code_" + word.lower(), {}
        if exit_code in ((0, 14) if source == "status" else (0,)):
            if source == "adopt":
                return ("context", {}) if line.startswith("linked:") else None
            return classify_status_line(line, words)
        return None
    if exit_code == 0 and word == "REMOVED" and len(words) == 3:
        return "removed", {}
    if exit_code == 14 and word == "UNRECORDED" and len(words) >= 3 and SHORT_RE.match(words[-1]):
        return "remove_unrecorded", {"short": words[-1]}
    if exit_code == 11 and word == "REFUSED" and len(words) >= 3 and SHORT_RE.match(words[2]):
        return "remove_refused", {"short": words[2], "first": " ".join(words[3:]) or "no output"}
    if exit_code in (2, 3) and line.startswith("error:"):
        return "remove_error", {}
    case = REMOVE_WORDS.get((word, exit_code))
    return (case, {}) if case and len(words) >= 2 else None


def classify_event(word: str, line: str, words: list[str]) -> tuple[str, dict] | None:
    if word == "LIMIT" and len(words) > 1 and words[1] == "self":
        ok = len(words) == 5 and words[2] == "-" and words[3].isdigit() and UUID_RE.match(words[4])
        return ("limit_self", {}) if ok else None
    if word == "UNOWNED":
        return ("unowned", {}) if len(words) >= 2 and re.match(r"[0-9]+:\Z", words[1]) else None
    keep = {"NEEDS": 2, "PUSH": 3, "UNREAD": 3, "SHAPE": 2, "IDLE": 2, "NOSTART": 1, "GONE": 1, "LIMIT": 3}.get(word)
    f = fields(line, keep) if keep else None
    if f is None or not SHORT_RE.match(f[2]):
        return None
    data = {"name": f[1], "short": f[2]}
    if word == "NEEDS":
        return ("needs", dict(data, kind=f[3])) if f[3] in ("permission", "input") else None
    if word == "PUSH":
        return ("push", data) if re.match(r"[0-9]+m\Z", f[4]) else None
    if word == "UNREAD":
        return ("unread", dict(data, age=f[3])) if re.match(r"[0-9]+m\Z", f[3]) else None
    if word == "SHAPE":
        return ("shape", data) if f[3] == "receipt" else None
    if word == "LIMIT":
        return ("limit", dict(data, sid=f[4])) if f[3].isdigit() and UUID_RE.match(f[4]) else None
    return word.lower(), data


def classify_status_line(line: str, words: list[str]) -> tuple[str, dict] | None:
    if line.startswith(STATUS_CONTEXT):
        return "context", {}
    if line.startswith("records:"):
        return "records_none", {}
    if words[0] == "outside:" and len(words) >= 2 and words[1].isdigit():
        return ("context", {}) if words[1] == "0" else ("outside_some", {})
    if words[0] == "outside-entry:":
        f = fields(line, 3)
        if f is None or f[2] != "lead" or not UUID_RE.match(f[4]):
            return None
        if f[3] in ("gone", "unproven"):
            return "outside_orphan", {"wid": f[4]}
        return ("context_live", {}) if f[3] == "live" else None
    if words[0] == "unrecorded:" and len(words) >= 3:
        if words[-1] == "pending":
            return "context", {}
        return ("unrecorded_bare", {}) if words[-1] == "-" else None
    return None


def status_records(scratchpad: str, busy_ms: int | None = None) -> tuple[str, str, list[dict]]:
    """One worker-records.py status call: (outcome, detail, records), with outcome NONE_READ when no outcome could be read."""
    cmd = ["python3", "-I", os.path.join(HERE, "worker-records.py"), "status", "--scratchpad", scratchpad, "--format", "json"]
    if busy_ms is not None:
        cmd += ["--busy-ms", str(busy_ms)]
    try:
        done = subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=STATUS_TIMEOUT_S)
    except FileNotFoundError:
        return "NONE_READ", "python3 not found", []
    except subprocess.TimeoutExpired:
        return "NONE_READ", "no answer in %d s" % STATUS_TIMEOUT_S, []
    except OSError as e:
        return "NONE_READ", "%s: %s" % (type(e).__name__, e), []
    text = done.stdout.decode("utf-8", "replace").strip()
    try:
        out = json.loads(text.splitlines()[-1] if text else "")
    except ValueError:
        return "NONE_READ", "exit %d with no JSON line: %s" % (done.returncode, one_line(text or done.stderr.decode("utf-8", "replace"))[:200]), []
    if not isinstance(out, dict):
        return "NONE_READ", "exit %d with a JSON line that is no object" % done.returncode, []
    recs = out.get("records")
    return str(out.get("outcome")), one_line(out.get("detail") or "")[:200], recs if isinstance(recs, list) else []


def worker_row(records: list[dict], short: str) -> dict | None:
    rows = [r for r in records if isinstance(r, dict) and r.get("row") == "worker" and r.get("short") == short]
    return rows[-1] if rows else None


def is_seat_name(name: str) -> bool:
    return bool(re.search(r"-seat(-[2-9])?$", name))


def idle_advice(row: dict, remove_cmd: str, nostart: bool = False) -> tuple[str, str]:
    kind, name = str(row.get("type") or ""), str(row.get("name") or "")
    first = "read its messages since its last event first. " if nostart else "read its last message first. "
    silent = "If no message came: tell the user it did not start." if nostart else "If no message came: tell the user it stopped without reporting."
    question = "If it is a question: answer it. "
    blocked = "If the report holds any other blocked reason: take it to the user as written and remove nothing. "
    remove = "Otherwise, when its job is done and no continue message follows: remove it with `%s`." % remove_cmd
    if kind == "plan":
        return (first + "If it is a report: take it to the user for plan approval, and remove nothing before the user approves or drops the "
                "plan. " + question + silent, "a plan worker's report is accepted only once the user approves the plan or drops it")
    if kind == "execute" and is_seat_name(name):
        return (first + "Read the orchestration Seat bullet for this report first and follow it, it decides this worker's removal and the next "
                "start together, and remove nothing here. " + question + silent, IDLE_WHY)
    if kind == "ship":
        return (first + "Read the orchestration Seat bullet for this report first: if it covers the report, follow it and remove nothing here. "
                "If the report's Next: line is the run the ship flow continue: send that continue and remove nothing. " + blocked + question
                + silent + " " + remove, IDLE_WHY)
    if kind in ("execute", "build"):
        return (first + "Read the orchestration Seat bullet for this report first: if it covers the report, follow it, it decides the removal "
                "and the next start together, and remove nothing here. If the lead sends it a continue message: remove nothing. " + blocked
                + question + silent + " " + remove, IDLE_WHY)
    return (first + "If the report holds a blocked reason: take it to the user as written and remove nothing. " + question + silent + " "
            + remove, IDLE_WHY)


class Ctx:
    def __init__(self, source, exit_code, scratchpad, lead, repeat, busy_ms=None):
        self.source, self.exit, self.sp, self.lead, self.repeat, self.busy_ms = source, exit_code, scratchpad, lead, repeat, busy_ms
        self.records = None
        self.partial = False
        self.unread = None

    def script(self, name: str) -> str:
        return shlex.quote(os.path.join(ROOT, "scripts", name))

    def watch(self, hold: str = "") -> str:
        cmd = "bash %s wait --scratchpad %s --self %s" % (self.script("worker-watch.sh"), shlex.quote(self.sp), self.lead)
        return cmd + (" --hold %s" % hold if hold else "")

    def arm(self, hold: str = "") -> str:
        return "`%s` as a Bash call with run_in_background: true" % self.watch(hold)

    def remove(self, short: str) -> str:
        return "bash %s --scratchpad %s --id %s" % (self.script("worker-remove.sh"), shlex.quote(self.sp), short)

    def records_py(self, rest: str) -> str:
        return "python3 -I %s %s" % (self.script("worker-records.py"), rest)

    def task_file(self) -> str:
        return shlex.quote(os.path.join(self.sp.rstrip("/") or self.sp, "worker-task.md"))


def unmatched(ctx: Ctx) -> tuple[str, str, str]:
    at = "after a kill" if ctx.exit is None else "at exit %d" % ctx.exit
    return ("UNMATCHED", "nothing for this line, quote it to the user and act on no worker named in it",
            "lead-next.py knows no %s line of this shape %s, %s" % (ctx.source, at, STAND))


def worker_advice(ctx: Ctx, case: str, data: dict) -> tuple[str, str, str]:
    """Advice for an IDLE, NOSTART or worker LIMIT line, which needs the worker's record."""
    if ctx.unread is not None:
        return ("RECORDS_UNREAD", "tell the user this line and act on no worker until status reads: worker-records.py status gave %s"
                % ctx.unread, "the advice for this line needs the worker's record, %s" % STAND)
    row = worker_row(ctx.records, data["short"])
    if row is None:
        removed = "if the lead removed this worker: nothing, this line is that removal. Otherwise: " if case != "limit" else ""
        return ("NO_RECORD", "%stell the user this line, and act on no worker with short id %s until status lists it" % (removed, data["short"]),
                "status lists no removed worker, and the watch records a running worker on a later round, %s" % STAND)
    stale = " States may be stale, because status read PARTIAL." if ctx.partial else ""
    if case == "limit":
        plan = str(row.get("plan") or "-")
        text = "%s: the usage limit has reset, continue where you stopped" % (plan if plan != "-" else data["name"])
        wake = "bash %s --wake %s --scratchpad %s --task-file %s" % (ctx.script("worker-spawn.sh"), shlex.quote(data["sid"]),
                                                                     shlex.quote(ctx.sp), ctx.task_file())
        return ("ADVISED", "tell the user in one line that the usage limit of %s reset, and send it \"%s\" with SendMessage. If the send fails: "
                "write that text, naming your current session name, to %s with the Write tool and run `%s`.%s"
                % (data["name"], text, ctx.task_file(), wake, stale), "a worker's usage limit has reset and it waits for a continue message")
    do, why = idle_advice(row, ctx.remove(data["short"]), nostart=case == "nostart")
    if case == "nostart":
        do = "if the lead removed this worker: nothing, this line is that removal. Otherwise: " + do
    return "ADVISED", do + stale, why


def advice(ctx: Ctx, case: str, data: dict) -> tuple[str, str, str]:
    if case in NEEDS_RECORD:
        return worker_advice(ctx, case, data)
    sp, rest = shlex.quote(ctx.sp), data.get("rest", "")
    again = "offer `start the worker` again"
    table = {
        "context": ("nothing, context", "this line informs the other blocks"),
        "context_unrecorded": ("nothing, context", "the UNRECORDED block quotes this line"),
        "context_inmain": ("nothing, context", "the INMAIN block carries the action"),
        "context_worktree": ("nothing, context", "the exit 19 block carries the action"),
        "context_live": ("nothing, context", "a live lead owns this worker"),
        "pending_later": ("nothing, context", "the worker runs, and the watch armed for its start records it on a later round"),
        "pending_unavailable": ("tell the user in one line that worker records are unavailable on this machine and why, from this line",
                                "the worker runs, and with no python3 at the floors no later round records it"),
        "quote_start": ("quote this line to the user in one line, the start stands", "a notice on stderr changes no other block"),
        "quote_failed": ("quote this line to the user in one line, no worker started, and the other blocks give the failure",
                         "a notice on stderr changes no other block"),
        "nofull": ("say in one line that this worker holds no merge grant and stops at mr, the start stands, and when it reports at mr follow "
                   "the orchestration Grant bullet for a worker stopped at mr", "the merge grant needs the worker's full session id on the "
                   "STARTED line"),
        "quote_events": ("quote this line to the user in one line, the events stand", "a notice on stderr changes no other block"),
        "started": ("if no watch runs: arm it with %s and no --hold, whatever the record state. Otherwise: nothing, the running watch picks up "
                    "the new worker on its next round." % ctx.arm(),
                    "the watch treats a new worker as pending until it first reads busy or waiting"),
        "ready": ("offer `start the worker`", "the main checkout is trusted and this session can start a worker"),
        "woken": ("if no watch runs: arm it with %s. Otherwise: nothing." % ctx.arm(data.get("short", "")),
                  "the session keeps its id and the merge grant"),
        "copied": ("follow the orchestration Grant bullet when the merge still lies ahead, and if no watch runs: arm it with %s."
                   % ctx.arm(data.get("short", "")), "a copy runs under a new id with no merge grant"),
        "nobg": ("tell the user this session is not a lead and offer to run the flow in the user's own session, with no paste fallback",
                 "this Claude Code cannot start a background session here, or the session runs one flow itself"),
        "nomode": ("say in one line that the permission mode was not recorded for this call and %s" % again,
                   "the mode record is missing or older than the task file"),
        "unrecorded": ("quote the error: line, say in one line that a --merge spawn got no merge grant, and offer no run here",
                       "the worker runs with no record, and the watch records it on a later round while it runs"),
        "inmain": ("say in one line that the worker must start in a linked worktree, make the plan's worktree by plan-guide, After approval, "
                   "Readying the worktree, then %s" % again, "a worker that writes repo files never starts in a main checkout"),
        "wake_nobg": ("tell the user this session is not a lead, so it cannot wake the worker session, and wake nothing",
                      "this Claude Code cannot start a background session here, or the session runs one flow itself"),
        "wake_unrecorded": ("quote the error: line, say in one line that the wake printed no session id, so the resumed session counts as a copy "
                            "that got no merge grant, and offer no run here", "the resumed session runs with no record, and the watch records it "
                            "on a later round while it runs"),
        "wake_untrusted": ("tell the user the fix is the trust step of crawl's Trust check, and after the user's done run `bash %s --check --cwd %s` "
                           "before you run the same --wake call again" % (ctx.script("worker-spawn.sh"), shlex.quote(rest) if rest else "<main>"),
                           "Claude Code refuses claude --bg --resume in a main checkout it has not recorded as trusted"),
        "untrusted": ("tell the user the fix is the trust step of crawl's Trust check, and after the user's done run `bash %s --check --cwd %s` "
                      "before you %s" % (ctx.script("worker-spawn.sh"), shlex.quote(rest) if rest else "<main>", again),
                      "Claude Code refuses claude --bg in a main checkout it has not recorded as trusted"),
        "seated": ("start no closing ship worker while a seat run holds %s, and offer it again after the seat run's report" % (rest or "it"),
                   "the closing cleanup runs in the main checkout"),
        "noworktree": ("ready the plan's worktree again by plan-guide, After approval, Readying the worktree, which records the worktree fact, "
                       "or, when the line before it says a module has no module checkout fact, run that module's owed `record --module` from this session, "
                       "then %s" % again, "a ship worker starts only in the worktree that a worktree fact of the lead's chain records, and a "
                       "--merge ship worker only on this session's module checkout facts too"),
        "cwddiffers": ("%s with --cwd set to the path this line names" % again, "the worktree fact records another folder than the --cwd passed"),
        "notroot": ("%s from the projects root that holds every repo of the note" % again,
                    "a ship worker of a several-repos note starts in the projects root"),
        "reready": ("ready each repo again by plan-guide, After approval, Readying the worktree, record each one from this session, run every "
                    "owed `record --module` again, then %s" % again, "a --merge ship worker starts only on worktree and module checkout facts "
                    "that this lead session recorded"),
        "readfailed": ("name the failed read from the line before it and start nothing", "a repo or state read failed, so the plan's worktree "
                       "fact could not be checked"),
        "spawn_failed": ("say in one line why the start failed, from its error: line when it printed one, name the user's fix (a single quote "
                         "in a path is one such case) and %s, and never offer the lead's own session as the place to run the flow" % again,
                         "worker-spawn.sh exits 2 on a refused argument and 3 on a failed step, and no worker started"),
        "wake_failed": ("say in one line why the wake failed, from its error: line when it printed one, name the user's fix and run the wake "
                        "again once it is fixed, never in another session", "worker-spawn.sh exits 2 on a refused argument and 3 on a failed "
                        "step, and no session was woken"),
        "notlead": ("run --wake only from the lead's own session with its own scratchpad", "--wake needs the session that --scratchpad names"),
        "wake_unknown": ("act on no worker", "no worker entry on the lead chain records the id"),
        "wake_active": ("wait for its report or message it, and never resume it", "the session list shows the worker running"),
        "wake_waiting": ("answer what it owes, or tell the user it waits on them, and never resume it",
                         "the session list shows the worker waiting"),
        "wake_limited": ("wait until the reset at epoch %s plus 60 seconds and for the worker watch's LIMIT line for it, then run the same --wake "
                         "call again" % (rest.split()[-1] if len(rest.split()) > 1 else "<reset>"),
                         "the worker's usage limit has not reset by the worker watch's record"),
        "wake_nolist": ("run the same --wake call again shortly and never resume it another way", "the session list could not be read"),
        "wake_notowned": ("ask the user before an adopt, as the orchestration Worker status bullet says", "the worker is on another lead's chain"),
        "watch_exit0": ("re-arm now with %s before you act on any other block" % ctx.arm(),
                        "a watch exit 0 ends the watch, and a usage limit that hits the lead while it acts must still find a watch armed"),
        "watch_killed": ("if the user asked for the watch off: nothing. Otherwise: re-arm with %s." % ctx.arm(),
                         "a killed watch, or one a signal ended at exit 130, prints no exit line"),
        "needs": ("tell the user in one line that %s needs them (%s), permission prompts first, answered in agent view with ← then Space to peek"
                  % (data.get("name"), data.get("kind")), "a worker waits on the user"),
        "push": ("load PushNotification through ToolSearch with select:PushNotification and send one push naming %s, or tell the user push is "
                 "not available" % data.get("name"), "a worker has waited on the user past the push delay"),
        "unread": ("tell the user in one line that %s has not received a lead message after %s" % (data.get("name"), data.get("age")),
                   "the worker's transcript does not show the message"),
        "shape": ("tell the user in one line that the receipts of %s are unreadable" % data.get("name"),
                  "a lead message is in a record shape the toolkit does not know"),
        "gone": ("if the lead removed this worker: nothing, this line is that removal. Otherwise: tell the user in one line that %s disappeared "
                 "mid-task." % data.get("name"), "the worker's session is no longer listed"),
        "unowned": ("tell the user in one line which background sessions are unowned, from this line",
                    "background sessions under the lead's folder have no worker entry"),
        "limit_self": ("continue the turn the limit interrupted", "the lead's own usage limit has reset"),
        "bound": ("re-arm with %s" % ctx.arm(), "the watch reached its --bound"),
        "none": ("arm no watch", "every owned worker is settled or gone"),
        "running": ("arm nothing", "a watch already runs"),
        "watch_usage": ("quote the error: line and arm nothing until the call is fixed", "worker-watch.sh refused its arguments"),
        "watch_unavailable": ("tell the user in one line that worker records are unavailable on this machine and why, from this line, and re-arm "
                              "only once the interpreter is fixed", "no watch round can read worker records without python3 at the floors"),
        "code_status": ("read the list", "status read every worker"),
        "code_partial": ("read the list and tell the user the states may be stale", "status could not read the session list"),
        "code_bad_id": ("quote this line and act on no worker", "the call named no valid id"),
        "code_chain_broken": ("quote this line and act on no worker", "the lead chain cannot be read"),
        "code_needs_setup": ("tell the user to run /toolkit:setup, and act on no worker until it is done", "the state file needs setup"),
        "code_env_old": ("tell the user in one line that worker records are unavailable on this machine and why, from this line, and re-arm the "
                         "watch only once the interpreter is fixed", "worker records need newer Python and SQLite"),
        "code_usage": ("quote this line and fix the call", "worker-records.py refused its arguments"),
        "code_env": ("quote this line to the user and act on no worker", "worker-records.py could not run"),
        "code_adopted": ("tell the user in one line that the worker is on this lead's chain", "the adopt recorded the worker"),
        "code_already_owned": ("tell the user in one line that the worker is on this lead's chain", "the worker was already on the chain"),
        "code_lead_live": ("tell the user in one line that that lead still runs", "a live lead owns the worker"),
        "code_proof_unreadable": ("tell the user the session list could not be read, and ask again later", "the adopt needs the session list"),
        "code_worker_not_live": ("quote this line and act on no worker", "the worker does not run"),
        "code_no_entry": ("quote this line and act on no worker", "nothing records the worker"),
        "code_unreadable": ("quote this line and act on no worker", "the worker's first record names no lead"),
        "code_refused_writer": ("quote this line and act on no worker", "the adopt runs only in the lead's own session on the user's typed yes"),
        "records_none": ("report this line to the user as is", "the state file holds no worker entry here"),
        "outside_some": ("tell the user this line, and when this status call did not carry --outside run `%s`"
                         % ctx.records_py("status --scratchpad %s --outside" % sp),
                         "workers outside the lead chain are listed only with --outside"),
        "outside_orphan": ("ask the user one question with the recommended answer first, and only on the typed yes run `%s`"
                           % ctx.records_py("adopt --by-user --scratchpad %s --worker %s" % (sp, data.get("wid"))),
                           "a worker whose lead is gone or unproven is adopted only on the user's word"),
        "unrecorded_bare": ("tell the user this line", "a background session that no worker entry records"),
        "removed": ("list this line in the decisions-made list, with no question", "the worker is stopped, removed and recorded"),
        "remove_unknown": ("act on no worker, nothing ran", "no worker entry records the id"),
        "remove_notowned": ("ask the user before an adopt, as the orchestration Worker status bullet says", "the worker is on another lead's chain"),
        "remove_unrecorded": ("run `%s` again" % ctx.remove(data.get("short", "")), "the session is gone but the removal was not recorded"),
        "remove_error": ("quote the error: line and fix the call", "worker-remove.sh refused its arguments or a step failed"),
    }
    if case == "code_busy":
        if ctx.repeat:
            return "ADVISED", "quote this line and act on no worker", "the state file stayed busy on a second call"
        return "ADVISED", "run the same call once more, and give its result to lead-next.py with --repeat", "the state file was busy"
    if case == "watch_failed":
        if ctx.repeat:
            return ("ADVISED", "quote the error: line and tell the user in one line that the worker watch is off until they ask for it again",
                    "the watch exited 3 twice in a row")
        return "ADVISED", "re-arm once with %s, and give a second exit 3 to lead-next.py with --repeat" % ctx.arm(), "one failed watch exit"
    if case == "remove_refused":
        if ctx.repeat:
            return ("ADVISED", "hand the user `! claude stop %s` then `! claude rm %s`, one line each, to run" % (data["short"], data["short"]),
                    "the removal was refused twice")
        return ("ADVISED", "quote the failing command's first output line (%s) and run `%s` once more in the closing step after its cleanup, then "
                "give its result to lead-next.py with --repeat" % (data["first"], ctx.remove(data["short"])),
                "the worker stays stopped or running as the line shows")
    do, why = table[case]
    return "ADVISED", do, why


def advise(ctx: Ctx, lines: list[str], killed: bool) -> tuple[str, list[tuple[str, str, str, str]], int]:
    """Returns the summary outcome, one (outcome, line, do, why) block per synthetic and distinct input line, and the synthetic count."""
    distinct = list(dict.fromkeys(lines))
    if ctx.source == "watch" and ctx.exit == 0 and not any(l.split()[0] in EVENTS for l in distinct):
        finish("NO_EVENT", "re-arm now with `%s`, then write %s with every line of the exit and run again with --exit 0, because a watch exit 0 "
               "always prints at least one event line and this input holds none"
               % (ctx.watch(), os.path.join(ctx.sp.rstrip("/") or ctx.sp, INPUT_NAME)))
    cases = [classify(ctx.source, ctx.exit, line) for line in distinct]
    if any(c is not None and c[0] in NEEDS_RECORD for c in cases):
        outcome, detail, recs = status_records(ctx.sp, ctx.busy_ms)
        if outcome in ("STATUS", "PARTIAL"):
            ctx.records, ctx.partial = recs, outcome == "PARTIAL"
        else:
            ctx.unread = (outcome + " " + detail).strip()
    blocks = []
    if ctx.source == "watch" and ctx.exit == 0:
        blocks.append(("ADVISED", "(watch exit 0)") + advice(ctx, "watch_exit0", {})[1:])
    if killed:
        blocks.append(("ADVISED", "(watch killed)") + advice(ctx, "watch_killed", {})[1:])
    elif not distinct:
        synthetic = "%s_failed" % ctx.source if ctx.source in ("spawn", "wake") and ctx.exit in (2, 3) else None
        if ctx.source == "watch" and ctx.exit == 130:
            synthetic = "watch_killed"
        got = advice(ctx, synthetic, {}) if synthetic else unmatched(ctx)
        blocks.append((got[0], "(no output at exit %d)" % ctx.exit) + got[1:])
    for line, case in zip(distinct, cases):
        got = unmatched(ctx) if case is None else advice(ctx, case[0], case[1])
        blocks.append((got[0], echo(line)) + got[1:])
    kinds = [b[0] for b in blocks]
    summary = next((k for k in ("UNMATCHED", "RECORDS_UNREAD", "NO_RECORD") if k in kinds), "ADVISED")
    return summary, blocks, len(blocks) - len(distinct)


class Refuse(Exception):
    def __init__(self, code, detail=""):
        super().__init__(detail)
        self.code, self.detail = code, detail


def load(name: str, rel: str):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, rel))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def worker_key(ticket: str, plan: str, pn) -> str:
    """The ticket in lowercase when it is a tracker key or issue-<n>, else the plan value, checked against worker-spawn.sh's --key rule."""
    key = ticket.lower() if pn.JIRA_KEY_RE.match(ticket) or pn.ISSUE_RE.match(ticket) else plan
    if not KEY_RE.match(key):
        raise Refuse("REFUSED_VALUE", "worker key %s is not 1 to 63 lowercase letters, digits and hyphens" % one_line(key)[:80])
    return key


def offer(args) -> tuple[str, list[str]]:
    rename = args.own_name == "-" or not args.own_name.startswith("lead-")
    if args.route == "wayfinder":
        return ("OFFER rename", [RENAME_LINE]) if rename else ("OFFER none", [])
    try:
        st, vp = load("toolkit_state", "state.py"), load("toolkit_validate_plan", "validate-plan.py")
        nr, pn = load("toolkit_note_record", "note-record.py"), load("toolkit_plan_naming", "plan-naming.py")
    except Exception as e:
        raise Refuse("ENV", "cannot load a file beside lead-next.py: %s: %s" % (type(e).__name__, e)) from None
    nr.ST, nr.VP = st, vp
    if not vp.SLUG_RE.match(args.plan):
        raise Refuse("REFUSED_VALUE", "--plan %s is not a plan slug" % one_line(args.plan)[:80])
    try:
        fm = nr.read_note(args.note, args.plan)["fm"]
    except nr.Stop as e:
        raise Refuse(e.code if e.code in SUB_CODES["offer"] else "ENV", e.detail) from None
    except st.Outcome as o:
        raise Refuse("ENV", o.detail) from None
    if args.check == "NOBG":
        return "OFFER two-option", ([RENAME_LINE, ""] if rename else []) + list(TWO_OPTION_FORM)
    if args.own_name == "-":
        return "OFFER no-own-name", [NO_NAME_FORM]
    if "'" in args.own_name or "'" in args.note:
        raise Refuse("REFUSED_VALUE", "a single quote in --own-name or --note breaks the quoted worker start, rename the session or move the note")
    key = worker_key(str(fm.get("ticket") or ""), args.plan, pn)
    return "OFFER worker key %s" % key, ([RENAME_LINE, ""] if rename else []) + [l.replace("<key>", key) for l in WORKER_FORM]


def run_offer(args) -> None:
    if args.route == "plan-guide" and None in (args.note, args.plan, args.check):
        usage("offer --route plan-guide needs --note, --plan and --check")
    if args.route == "wayfinder" and (args.note, args.plan, args.check) != (None, None, None):
        usage("offer --route wayfinder takes only --own-name")
    try:
        first, lines = offer(args)
    except Refuse as e:
        finish(e.code, e.detail)
    print(first)
    for line in lines:
        print(line)
    sys.exit(OUTCOMES["OFFER"])


def exit_arg(text: str) -> int:
    if not re.match(r"[0-9]{1,3}\Z", text) or int(text) > 255:
        raise argparse.ArgumentTypeError("--exit %s is not a whole number from 0 to 255" % one_line(text)[:32])
    return int(text)


def busy_arg(text: str) -> int:
    if not re.match(r"[0-9]+\Z", text) or not 1 <= int(text) < STATUS_TIMEOUT_S * 1000:
        raise argparse.ArgumentTypeError("--busy-ms %s is not a whole number from 1 to %d" % (one_line(text)[:32], STATUS_TIMEOUT_S * 1000 - 1))
    return int(text)


def build_parser() -> Parser:
    parser = Parser(prog="lead-next.py", allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True, parser_class=Parser)
    p = sub.add_parser("advise", allow_abbrev=False)
    p.add_argument("--source", choices=SOURCES, required=True, action=Once)
    p.add_argument("--exit", dest="exit_code", type=exit_arg, action=Once)
    p.add_argument("--task", action=Once)
    p.add_argument("--scratchpad", required=True, action=Once)
    p.add_argument("--repeat", nargs=0, default=False, action=Once)
    p.add_argument("--busy-ms", dest="busy_ms", type=busy_arg, action=Once)
    o = sub.add_parser("offer", allow_abbrev=False)
    o.add_argument("--route", choices=ROUTES, required=True, action=Once)
    o.add_argument("--own-name", dest="own_name", required=True, action=Once)
    o.add_argument("--note", action=Once)
    o.add_argument("--plan", action=Once)
    o.add_argument("--check", choices=CHECKS, action=Once)
    return parser


def run(argv: list[str]) -> None:
    global TASK_MODE
    if argv[:1] == ["--outcomes"]:
        if len(argv) > 2 or argv[1:] and argv[1] not in SUB_CODES:
            finish("USAGE", "--outcomes takes at most one subcommand: %s" % ", ".join(SUB_CODES))
        for name in argv[1:] or SUB_CODES:
            for code, n in OUTCOMES.items():
                if code in SUB_CODES[name]:
                    print("%s %s %d" % (name, code, n))
        sys.exit(0)
    TASK_MODE = argv[:1] == ["advise"] and any(a == "--task" or a.startswith("--task=") for a in argv)
    if sys.version_info[:2] < MIN_PYTHON:
        finish("ENV_OLD", "lead-next.py needs Python %s and this machine has Python %s"
               % (".".join(map(str, MIN_PYTHON)), ".".join(map(str, sys.version_info[:3]))))
    args = build_parser().parse_args(argv)
    if args.command == "offer":
        run_offer(args)
    if args.task is not None:
        if args.source != "watch":
            usage("--task is for --source watch only")
        if not TASK_RE.match(args.task):
            usage("--task %s is not 1 to 32 letters and digits" % one_line(args.task)[:40])
    elif args.exit_code is None:
        usage("--exit is required without --task")
    lead = identity(args.scratchpad)
    if INPUT is None:
        usage("--scratchpad must be given once, as this session's scratchpad folder")
    if args.task is not None:
        exit_code, lines = read_task(args.scratchpad, args.task, args.exit_code)
    else:
        exit_code, lines = read_input(args.exit_code)
    ctx = Ctx(args.source, exit_code, args.scratchpad, lead, bool(args.repeat), args.busy_ms)
    summary, blocks, synthetic = advise(ctx, lines, killed=args.task is not None and exit_code is None)
    unmatched_n = sum(1 for b in blocks if b[0] == "UNMATCHED")
    print("%s %d blocks, %d unmatched" % (summary, len(blocks), unmatched_n))
    for b in blocks:
        print("line: %s" % b[1])
        print("do: %s" % b[2])
        print("why: %s" % b[3])
    print("lines %d blocks %d" % (len(lines), len(blocks) - synthetic))
    sys.exit(OUTCOMES[summary])


def main(argv=None) -> None:
    global INPUT
    argv = sys.argv[1:] if argv is None else argv
    INPUT = input_path(argv) if argv[:1] == ["advise"] else None
    try:
        try:
            run(argv)
        except OSError as e:
            finish("ENV", "%s: %s" % (type(e).__name__, e))
    finally:
        drop_input(INPUT)


if __name__ == "__main__":
    main()
