#!/usr/bin/env python3
# toolkit-outcomes
# Keeps the lead's worker records in the state file: worker entries, the lead chain, sent messages, receipts and watch state.
# Prints one status line, an outcome code then detail, then the subcommand's lines. Usage and outcome codes in docs/scripts.md and on --outcomes.
from __future__ import annotations

import argparse
import calendar
import datetime
import glob
import importlib.util
import json
import os
import re
import signal
import subprocess
import sys
import time
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
MIN_PYTHON = (3, 9)
MIN_SQLITE = (3, 35, 0)
BUSY_MS = 10000
MIB = 1024 * 1024
TAIL_BYTES = 32 * MIB
CANDIDATE_TAIL = 4 * MIB
LOOKBACK = MIB
MAX_LINKS = 32
MAX_CANDIDATES = 16
AGENTS_TIMEOUT_S = 4.0
SELF_LINK_MS = 5000
FIRST_LINES = 500
WORKER_LINE = "You are the worker session"
KINDS6 = ("worker-entry", "lead-succession", "message-sent", "message-receipt", "worker-watch-state", "lead-watch-state")
LIVE_EVENTS = ("spawned", "woken", "adopted")
ENTRY_FIELDS = ("worker_session", "short", "name", "type", "plan", "lead_session", "spawned_by", "event", "cwd", "from_session")
UUID_FIELD = re.compile(rb'(?<!\\)"uuid"\s*:\s*"([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})"')
SHORT_RE = re.compile(r"[0-9a-f]{8}\Z")
DIGITS_RE = re.compile(r"[0-9]+\Z")
LEAD_LINE_RE = re.compile(r"session id ([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.")
ISO_RE = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?Z\Z")
PLAN_NOTE_RE = re.compile(r"plan - (.+)\.md\Z")
TITLE_RE = re.compile(rb'"customTitle":"([^"]*)"')

OUTCOMES = {
    "RECORDED": 0, "LINKED": 0, "NONE": 0, "CHAIN": 0, "STATUS": 0, "ADOPTED": 0, "SENT": 0, "SKIPPED": 0, "READ": 0, "WROTE": 0,
    "RESOLVED": 0, "USAGE": 2, "ENV": 3, "UNLISTED": 10, "BAD_ID": 11, "AGENTS_FAILED": 12, "BUSY": 13, "PARTIAL": 14,
    "NOT_OWNED": 16, "UNKNOWN": 17, "ENV_OLD": 18, "NEEDS_SETUP": 19, "CHAIN_BROKEN": 20, "DEADLINE": 21, "LEAD_LIVE": 22,
    "WORKER_NOT_LIVE": 23, "ALREADY_OWNED": 24, "UNREADABLE": 26, "AMBIGUOUS": 27, "SHAPE": 28, "BAD_LINE": 29,
    "PROOF_UNREADABLE": 30, "REFUSED_WRITER": 31, "NO_ENTRY": 33,
}
EVERY = ("ENV_OLD", "USAGE", "ENV")
SUBCOMMANDS = {
    "record": ("RECORDED", "UNLISTED", "BAD_ID", "AGENTS_FAILED", "UNKNOWN", "NOT_OWNED", "CHAIN_BROKEN", "BUSY", "NEEDS_SETUP"),
    "resolve": ("RESOLVED", "AMBIGUOUS", "NOT_OWNED", "UNKNOWN", "BAD_ID", "AGENTS_FAILED", "CHAIN_BROKEN", "BUSY", "NEEDS_SETUP"),
    "removed": ("RECORDED", "UNKNOWN", "NOT_OWNED", "BAD_ID", "CHAIN_BROKEN", "BUSY", "NEEDS_SETUP"),
    "adopt": ("ADOPTED", "ALREADY_OWNED", "WORKER_NOT_LIVE", "LEAD_LIVE", "PROOF_UNREADABLE", "UNREADABLE", "NO_ENTRY", "REFUSED_WRITER",
              "BAD_ID", "CHAIN_BROKEN", "BUSY", "NEEDS_SETUP"),
    "succession": ("LINKED", "NONE", "SHAPE", "DEADLINE", "BAD_ID", "BUSY", "NEEDS_SETUP"),
    "session-start": ("LINKED", "NONE", "SHAPE", "DEADLINE", "BAD_ID", "BUSY", "NEEDS_SETUP"),
    "sent": ("SENT", "SKIPPED", "SHAPE", "CHAIN_BROKEN", "BUSY", "NEEDS_SETUP"),
    "chain": ("CHAIN", "CHAIN_BROKEN", "BAD_ID", "BUSY", "NEEDS_SETUP"),
    "status": ("STATUS", "PARTIAL", "BAD_ID", "CHAIN_BROKEN", "BUSY", "NEEDS_SETUP"),
    "watch-read": ("READ", "PARTIAL", "BAD_ID", "CHAIN_BROKEN", "BUSY", "NEEDS_SETUP"),
    "watch-write": ("WROTE", "BAD_LINE", "BAD_ID", "BUSY", "NEEDS_SETUP"),
}
# Subcommands that no setup allow rule covers, so their permission prompt stays. verify.sh reads this list to check setup.md.
UNCOVERED = ("adopt",)
# state.py's REFUSED_VALUE becomes a code in each subcommand's own list.
REFUSED_VALUE_AS = {"record": "USAGE", "removed": "USAGE", "adopt": "UNREADABLE", "succession": "SHAPE", "session-start": "SHAPE",
                    "sent": "SHAPE", "watch-read": "PARTIAL", "watch-write": "BAD_LINE"}

ST = None
T0 = time.monotonic()


class Stop(Exception):
    def __init__(self, code, detail=""):
        super().__init__(detail)
        self.code = code
        self.detail = detail


def one_line(text) -> str:
    return " ".join(str(text).split())


def clean(v, cut=0) -> str:
    s = "" if v is None else str(v)
    s = s.replace("\t", " ").replace("\r", " ").replace("\n", " ")
    return s[:cut] if cut else s


def dash(v, cut=0) -> str:
    return clean(v, cut) if v not in (None, "") else "-"


def finish(code: str, detail: str, fmt: str, lines=None, records=None, extra=None):
    detail = one_line(detail)
    if fmt == "json":
        out = {"outcome": code, "exit": OUTCOMES[code], "detail": detail}
        if records is not None:
            out["records"] = records
        out.update(extra or {})
        print(json.dumps(out, separators=(",", ":")))
    else:
        print(code + (" " + detail if detail else ""))
        for line in lines or []:
            print(line)
    sys.exit(OUTCOMES[code])


def print_outcomes(names):
    if len(names) > 1 or (names and names[0] not in SUBCOMMANDS):
        finish("USAGE", "--outcomes takes at most one subcommand: %s" % ", ".join(SUBCOMMANDS), "text")
    for name in names or SUBCOMMANDS:
        for code in OUTCOMES:
            if code in SUBCOMMANDS[name] or code in EVERY:
                print("%s %s %d" % (name, code, OUTCOMES[code]))
    sys.exit(0)


def version_gate(fmt):
    try:
        import sqlite3
        sq = tuple(sqlite3.sqlite_version_info)
        sq_text = sqlite3.sqlite_version
    except ImportError:
        sq, sq_text = (0,), "none"
    py = tuple(sys.version_info[:3])
    if py < MIN_PYTHON or sq < MIN_SQLITE:
        finish("ENV_OLD", "worker records are unavailable: they need Python %s and SQLite %s and this machine has Python %s and SQLite %s, so no "
               "worker is recorded and the worker watch cannot record one until the interpreter is upgraded"
               % (".".join(map(str, MIN_PYTHON)), ".".join(map(str, MIN_SQLITE)), ".".join(map(str, py)), sq_text), fmt)


def load_state():
    spec = importlib.util.spec_from_file_location("toolkit_state", os.path.join(HERE, "state.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def now_ts() -> str:
    return datetime.datetime.now(datetime.timezone.utc).strftime(ST.TS_FORM)


def epoch(ts) -> int:
    return calendar.timegm(time.strptime(ts, ST.TS_FORM)) if ts else 0


def ts_of(n: int) -> str:
    return datetime.datetime.fromtimestamp(n, datetime.timezone.utc).strftime(ST.TS_FORM)


def is_uuid(v) -> bool:
    return isinstance(v, str) and bool(ST.UUID_RE.match(v))


def deadline_in(ms):
    return time.monotonic() + ms / 1000.0


_LOCATION_CHECKED = []


def check_location():
    if not _LOCATION_CHECKED:
        ST.check_location()
        _LOCATION_CHECKED.append(True)


def put(facts, writer, session, busy_ms):
    if not facts:
        return 0
    check_location()
    return ST.put([{"plan": "", "repo": "", "kind": k, "value": v} for k, v in facts], writer, session, busy_ms)


class Store:
    """One read of the six worker kinds, oldest fact first: every worker-entry fact and the latest fact of each other key."""

    def __init__(self, busy_ms):
        self.exists = ST.state_path().is_file()
        self.facts = []
        if self.exists:
            check_location()
            conn = ST.open_db(False, busy_ms)
            if conn is not None:
                try:
                    if ST.user_version(conn) > 0:
                        sql = ("SELECT id, at, kind, key, value, writer, session, withdrawn FROM facts f WHERE plan = '' AND repo = '' AND (%s) "
                               "AND (kind = 'worker-entry' OR NOT EXISTS (SELECT 1 FROM facts g WHERE g.plan = f.plan AND g.repo = f.repo "
                               "AND g.kind = f.kind AND g.key = f.key AND g.id > f.id)) ORDER BY id"
                               % " OR ".join(["(kind = ? AND kind_version = ?)"] * len(KINDS6)))
                        params = [x for k in KINDS6 for x in (k, ST.KINDS[k]["version"])]
                        for row in conn.execute(sql, params).fetchall():
                            f = dict(zip(("id", "at", "kind", "key", "value", "writer", "session", "withdrawn"), row))
                            try:
                                f["value"] = json.loads(f["value"])
                            except ValueError:
                                continue
                            if isinstance(f["value"], dict):
                                self.facts.append(f)
                finally:
                    conn.close()
        self.latest = {}
        for f in self.facts:
            self.latest[(f["kind"], f["key"])] = f

    def latest_of(self, kind):
        return [f for (k, _), f in self.latest.items() if k == kind and not f["withdrawn"]]

    def succession(self) -> dict:
        return {f["value"]["session"]: f["value"]["previous"] for f in self.latest_of("lead-succession")}

    def entries(self) -> dict:
        # A person-written row counts only as the user's own adopt.
        out, done = {}, set()
        for f in reversed(self.facts):
            if f["kind"] != "worker-entry" or f["key"] in done:
                continue
            if f["withdrawn"]:
                done.add(f["key"])
                continue
            v = f["value"]
            if f["writer"] == "person" and v.get("event") != "adopted":
                continue
            done.add(f["key"])
            e = dict(v)
            e["_id"], e["_at"] = f["id"], f["at"]
            out[v["worker_session"]] = e
        return out

    def entry_ids(self):
        ids = set()
        for f in self.facts:
            if f["kind"] == "worker-entry" and not f["withdrawn"]:
                ids.update(x for x in (f["value"].get("lead_session"), f["value"].get("spawned_by")) if x)
        return ids

    def entry_count(self) -> int:
        return sum(1 for f in self.facts if f["kind"] == "worker-entry" and not f["withdrawn"])

    def sent(self) -> dict:
        out = {}
        for f in self.latest_of("message-sent"):
            v = dict(f["value"])
            v["_at"] = f["at"]
            out[(v["worker_session"], v["message_id"])] = v
        return out

    def receipts(self) -> dict:
        return {(f["value"]["worker_session"], f["value"]["message_id"]): f["value"] for f in self.latest_of("message-receipt")}

    def watch_state(self, ws, chain_ids):
        best = None
        for f in self.latest_of("worker-watch-state"):
            v = f["value"]
            if v["worker_session"] == ws and v["lead_session"] in chain_ids and (best is None or f["id"] > best["id"]):
                best = f
        return best["value"] if best else None

    def lead_watch(self, lead):
        f = self.latest.get(("lead-watch-state", json.dumps([lead])))
        return f["value"] if f and not f["withdrawn"] else None


def worker_ids(store) -> set:
    """Every worker session a worker-entry fact names, withdrawn or not, so a caller reads worker entries without naming the kind."""
    return {f["value"]["worker_session"] for f in store.facts if f["kind"] == "worker-entry" and is_uuid(f["value"].get("worker_session"))}


def live(e) -> bool:
    return e is not None and e.get("event") in LIVE_EVENTS


def chain_of(lead, succ) -> list:
    ids = [lead]
    while ids[-1] in succ:
        prev = succ[ids[-1]]
        if prev in ids:
            raise Stop("CHAIN_BROKEN", "loop at %s" % prev[:8])
        if len(ids) > MAX_LINKS:
            raise Stop("CHAIN_BROKEN", "longer than %d links" % MAX_LINKS)
        ids.append(prev)
    return ids


def heads_of(lead, succ) -> list:
    prevs, out = set(succ.values()), []
    for sid in [lead] + sorted(succ):
        if sid in prevs or sid in out:
            continue
        try:
            if lead in chain_of(sid, succ):
                out.append(sid)
        except Stop:
            continue
    return out


def entry_record(e) -> dict:
    rec = {f: e.get(f) for f in ENTRY_FIELDS}
    rec["short"] = e["worker_session"][:8]
    return rec


def entry_line(e) -> str:
    return "\t".join(dash(v) for v in entry_record(e).values())


def entry_value(e, **changes) -> dict:
    v = {k: e[k] for k in ("worker_session", "name", "type", "plan", "lead_session", "spawned_by", "event", "cwd") if k in e}
    if e.get("from_session"):
        v["from_session"] = e["from_session"]
    v.update(changes)
    return {k: x for k, x in v.items() if x is not None}


def agents_once(timeout):
    lib = os.path.join(HERE, "lib", "agents-list.sh")
    try:
        p = subprocess.Popen(["bash", "-c", '. "$1" && agents_json --all', "worker-records", lib], stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, start_new_session=True)
    except OSError as e:
        return None, "cannot start bash: %s" % e
    try:
        out, _ = p.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except OSError:
            pass
        p.communicate()
        return None, "no answer within %.1f s" % timeout
    except Stop:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except OSError:
            pass
        raise
    try:
        data = json.loads(out.decode("utf-8", "replace"))
    except ValueError:
        return None, "no JSON array, exit %d" % p.returncode
    if not isinstance(data, list):
        return None, "not a JSON array"
    return [r for r in data if isinstance(r, dict)], ""


def read_rows(tries, deadline=None):
    detail = "no time left"
    for n in range(tries):
        if n:
            if deadline is not None and time.monotonic() + 1 >= deadline:
                break
            time.sleep(1)
        left = AGENTS_TIMEOUT_S if deadline is None else min(AGENTS_TIMEOUT_S, deadline - time.monotonic())
        if left <= 0:
            detail = "no time left"
            break
        rows, detail = agents_once(left)
        if rows is not None:
            return rows, ""
    return None, detail


def rows_from_stdin():
    try:
        data = json.loads(sys.stdin.read())
    except ValueError:
        return None
    return [r for r in data if isinstance(r, dict)] if isinstance(data, list) else None


def row_live(r) -> bool:
    return r is not None and r.get("pid") is not None


def row_of(rows, sid):
    for r in rows or []:
        if r.get("sessionId") == sid:
            return r
    return None


def lead_state(sid, rows) -> str:
    if rows is None:
        return "unknown"
    named = [r for r in rows if r.get("sessionId") == sid]
    if any(row_live(r) for r in named):
        return "live"
    return "gone" if named else "unproven"


def chain_state(lead_session, rows, skip, succ):
    """Returns the state and the first live id over the recorded lead and the heads of its chain."""
    heads = [i for i in heads_of(lead_session, succ) if i not in skip]
    ids = ([lead_session] if lead_session not in skip else []) + [i for i in heads if i != lead_session]
    states = [(lead_state(i, rows), i) for i in ids]
    for s, i in states:
        if s == "live":
            return "live", i
    if rows is None:
        return "unknown", None
    if heads and all(lead_state(i, rows) == "gone" for i in heads):
        return "gone", None
    return "unproven", None


def background_row(r) -> bool:
    return row_live(r) and r.get("kind") == "background" and is_uuid(r.get("sessionId"))


def row_state(r) -> str:
    if r is None:
        return "unlisted"
    if r.get("pid") is None:
        return "ended"
    if (r.get("waitingFor") or "") != "" or r.get("status") == "waiting" or r.get("state") == "blocked":
        return "waiting"
    if r.get("state") == "working" and r.get("status") != "idle":
        return "running"
    return "idle"


def projects_dir() -> str:
    return os.environ.get("TOOLKIT_PROJECTS_DIR") or str(ST.config_dir() / "projects")


_TRANSCRIPTS = {}


def transcript_of(sid):
    if sid not in _TRANSCRIPTS:
        best, best_m = None, -1
        for p in glob.glob(os.path.join(glob.escape(projects_dir()), "*", glob.escape(sid) + ".jsonl")):
            try:
                m = os.stat(p).st_mtime_ns
            except OSError:
                continue
            if os.path.isfile(p) and m > best_m:
                best, best_m = p, m
        _TRANSCRIPTS[sid] = best
    return _TRANSCRIPTS[sid]


def loads(raw):
    try:
        rec = json.loads(raw)
    except ValueError:
        return None
    return rec if isinstance(rec, dict) else None


def read_tail(path, n):
    with open(path, "rb") as f:
        f.seek(0, 2)
        size = f.tell()
        start = max(0, size - n)
        f.seek(start)
        return start, f.read(size - start)


def uuids(path, tail_bytes, strict=False) -> dict:
    try:
        start, data = read_tail(path, tail_bytes)
    except OSError:
        if strict:
            raise
        return {}
    return {m.group(1).decode(): start + m.start() for m in UUID_FIELD.finditer(data)}


_FIRST = {}


def first_user(path):
    if path not in _FIRST:
        found = None
        try:
            with open(path, "rb") as f:
                for n, raw in enumerate(f):
                    if n >= FIRST_LINES:
                        break
                    if b'"user"' not in raw:
                        continue
                    rec = loads(raw)
                    if rec is not None and rec.get("type") == "user":
                        found = rec
                        break
        except (OSError, TypeError):
            found = None
        _FIRST[path] = found
    return _FIRST[path]


def user_text(rec):
    msg = rec.get("message") if isinstance(rec, dict) else None
    content = msg.get("content") if isinstance(msg, dict) else None
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        for item in content:
            if isinstance(item, dict) and item.get("type") == "text":
                return item.get("text") if isinstance(item.get("text"), str) else None
    return None


def first_lead_id(path):
    """Returns (lead id, first prompt text) from a worker template's first user record, else None."""
    text = user_text(first_user(path)) if path else None
    if not isinstance(text, str) or not text.startswith(WORKER_LINE):
        return None
    m = LEAD_LINE_RE.search(text.split("\n", 1)[0])
    return (m.group(1), text) if m else None


def plan_of(text) -> str:
    for line in (text or "").split("\n"):
        if line.startswith("Plan note: "):
            rest = line[len("Plan note: "):].strip()
            if len(rest) >= 2 and rest[0] == rest[-1] and rest[0] in "\"'":
                rest = rest[1:-1]
            m = PLAN_NOTE_RE.match(os.path.basename(rest))
            return m.group(1) if m and "\n" not in m.group(1) and SLUG.match(m.group(1)) else "-"
    return "-"


def last_title(path):
    """The newest customTitle, read backwards one MiB at a time, else None."""
    with open(path, "rb") as f:
        end, carry = f.seek(0, 2), b""
        while end > 0:
            start = max(0, end - MIB)
            f.seek(start)
            chunk = f.read(end - start) + carry
            titles = TITLE_RE.findall(chunk)
            if titles:
                return titles[-1]
            carry, end = chunk[:4096], start
    return None


def is_worker_transcript(path) -> bool:
    text = user_text(first_user(path))
    if isinstance(text, str) and text.startswith(WORKER_LINE):
        return True
    try:
        title = last_title(path)
    except OSError:
        return False
    return title is not None and title.startswith(b"worker-")


def has_message_records(path) -> bool:
    _, data = read_tail(path, TAIL_BYTES)
    for raw in data.split(b"\n"):
        if b'"type"' in raw:
            rec = loads(raw)
            if rec is not None and rec.get("type") in ("user", "assistant"):
                return True
    return False


def rec_ts(rec):
    t = rec.get("timestamp")
    if not isinstance(t, str) or not ISO_RE.match(t):
        return None
    s = t[:19] + "Z"
    try:
        datetime.datetime.strptime(s, ST.TS_FORM)
    except ValueError:
        return None
    return s


def plain_user(rec) -> bool:
    if rec.get("type") != "user" or "toolUseResult" in rec:
        return False
    msg = rec.get("message")
    content = msg.get("content") if isinstance(msg, dict) else None
    if isinstance(content, str):
        return True
    return isinstance(content, list) and not any(isinstance(i, dict) and i.get("type") == "tool_result" for i in content)


def receipt_shape(rec: dict, mid: str) -> str | None:
    o = rec.get("origin") if rec.get("type") == "user" else None
    if isinstance(o, dict) and o.get("kind") == "peer" and o.get("msg_id") == mid:
        return "user-origin"
    a = rec.get("attachment") if rec.get("type") == "attachment" else None
    o = a.get("origin") if isinstance(a, dict) and a.get("type") == "queued_command" else None
    if isinstance(o, dict) and o.get("kind") == "peer" and o.get("msg_id") == mid:
        return "queued-attachment"
    return None


def pinned_msg_id(rec):
    for mid in (rec.get("origin", {}).get("msg_id") if isinstance(rec.get("origin"), dict) else None,
                rec.get("attachment", {}).get("origin", {}).get("msg_id")
                if isinstance(rec.get("attachment"), dict) and isinstance(rec["attachment"].get("origin"), dict) else None):
        if is_uuid(mid) and receipt_shape(rec, mid):
            return mid
    return None


def lines_of(data, at_start):
    """Splits bytes into (offset, line) pairs, dropping a first part line when the read did not start at a line start."""
    out, pos = [], 0
    parts = data.split(b"\n")
    for n, raw in enumerate(parts[:-1]):
        if n or at_start:
            out.append((pos, raw))
        pos += len(raw) + 1
    return out, pos


def wanted(raw) -> bool:
    return b"msg_id" in raw or b'"type":"user"' in raw or b'"type": "user"' in raw


def scan(path, from_bytes, from_mtime_ns):
    st = os.stat(path)
    size, mtime = st.st_size, st.st_mtime_ns
    if from_bytes is not None and size == from_bytes and mtime == from_mtime_ns:
        return [], (from_bytes, mtime), from_bytes, from_bytes
    if from_bytes is None:
        start = max(0, size - TAIL_BYTES)
    else:
        start = 0 if size < from_bytes else from_bytes
    with open(path, "rb") as f:
        f.seek(start)
        data = f.read(size - start)
    at_start = start == 0 or from_bytes is not None
    pairs, used = lines_of(data, at_start)
    recs = []
    for off, raw in pairs:
        if raw.strip() and wanted(raw):
            rec = loads(raw)
            if rec is not None:
                recs.append((start + off, raw, rec))
    end = start + used
    return recs, (end, mtime), start, end


def look_back(path, cursor_bytes):
    start = max(0, cursor_bytes - LOOKBACK)
    with open(path, "rb") as f:
        f.seek(start)
        data = f.read(cursor_bytes - start)
    pairs, _ = lines_of(data + b"\n" if data and not data.endswith(b"\n") else data, start == 0)
    out = []
    for off, raw in pairs:
        if raw.strip() and wanted(raw):
            rec = loads(raw)
            if rec is not None:
                out.append((start + off, raw, rec))
    return out


def read_cursor(path) -> dict:
    out = {}
    try:
        if not os.path.isfile(path):
            return out
        with open(path, encoding="utf-8", errors="replace") as f:
            text = f.read()
    except OSError:
        return out
    for line in text.split("\n"):
        parts = line.split("\t")
        if len(parts) != 3 or not is_uuid(parts[0]) or not DIGITS_RE.match(parts[1]) or not DIGITS_RE.match(parts[2]):
            continue
        out.setdefault(parts[0], (int(parts[1]), int(parts[2])))
    return out


def write_cursor(path, cursor, owned_ids) -> bool:
    tmp = "%s.%d.tmp" % (path, os.getpid())
    try:
        fd = os.open(tmp, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            for sid in sorted(owned_ids):
                if sid in cursor:
                    f.write("%s\t%d\t%d\n" % (sid, cursor[sid][0], cursor[sid][1]))
        os.replace(tmp, path)
        return True
    except OSError:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        return False


def link(session, transcript, writer, deadline, busy_ms, store=None):
    """The succession rule, shared by the hook path and the self link. Returns (code, detail, worker transcript).
    A transcript that cannot be read raises OSError, so a read failure never reads as no predecessor."""
    if not transcript or not os.path.isfile(transcript) or os.path.getsize(transcript) == 0:
        return "NONE", "no transcript", False
    exists = ST.state_path().is_file()
    if exists:
        store = store if store is not None else Store(busy_ms)
        succ = store.succession()
        if session in succ:
            return "NONE", "already linked", False
    if is_worker_transcript(transcript):
        return "NONE", "worker transcript", True
    if not exists:
        return "NONE", "no state file", False
    mine = uuids(transcript, TAIL_BYTES, strict=True)
    if not mine:
        if has_message_records(transcript):
            return "SHAPE", "the transcript holds user or assistant records and no message uuid field", False
        return "NONE", "no message records", False
    folder = os.path.dirname(transcript)
    ids = (set(succ) | set(succ.values()) | store.entry_ids()) - {session}
    cands = []
    for cid in ids:
        p = os.path.join(folder, cid + ".jsonl")
        if is_uuid(cid) and os.path.isfile(p):
            cands.append((os.stat(p).st_mtime_ns, cid, p))
    cands.sort(key=lambda c: (-c[0], c[1]))
    best, best_rank = None, None
    for mtime, cid, p in cands[:MAX_CANDIDATES]:
        if time.monotonic() >= deadline:
            return "DEADLINE", "the link deadline passed before every candidate was read", False
        try:
            if session in chain_of(cid, succ):
                continue
        except Stop:
            continue
        theirs = uuids(p, CANDIDATE_TAIL, strict=True)
        # Only a candidate whose newest record this transcript holds qualifies, because one that wrote after the fork may be a live lead.
        if not theirs or max(theirs, key=theirs.get) not in mine:
            continue
        rank = (max(mine[u] for u in theirs if u in mine), mtime)
        if best_rank is None or rank > best_rank:
            best, best_rank = cid, rank
    if best is None:
        return "NONE", "no earlier lead has its newest message uuid in this transcript", False
    if time.monotonic() >= deadline:
        return "DEADLINE", "the link deadline passed before the write", False
    put([("lead-succession", {"session": session, "previous": best})], writer, session, busy_ms)
    return "LINKED", best, False


def self_link(lead, busy_ms, store):
    """Links a lead whose start hook missed it. Never changes the caller's outcome. Returns (linked previous id or None, wrote)."""
    try:
        if not store.exists or lead in store.succession():
            return None, False
        kept = store.lead_watch(lead) or {}
        if kept.get("succession_checked"):
            return None, False
        transcript = transcript_of(lead)
        code, detail, _ = link(lead, transcript, "script", deadline_in(SELF_LINK_MS), busy_ms, store)
        if code == "LINKED":
            return detail, True
        # A transcript that keeps no readable message uuid gives SHAPE on every try, so it is marked like one with no predecessor.
        if code in ("NONE", "SHAPE") and transcript and ST.state_path().is_file():
            value = dict(kept, lead_session=lead, succession_checked=now_ts())
            put([("lead-watch-state", value)], "script", lead, busy_ms)
            return None, True
    except (Stop, ST.Outcome, ST.sqlite3.Error, OSError):
        return None, False
    return None, False


def linked_store(lead, busy_ms):
    """Runs the self link and returns (linked previous id or None, one Store read after any fact the link wrote)."""
    store = Store(busy_ms)
    linked, wrote = self_link(lead, busy_ms, store)
    return linked, (Store(busy_ms) if wrote else store)


def owned_entries(ents, chain_set):
    return sorted((e for e in ents.values() if live(e) and e["lead_session"] in chain_set), key=lambda e: e["_id"])


def heal_candidates(rows, ents, chain_set, owned):
    """This lead's live background rows with no worker entry that the heal records: (row, lead id, text, old entry or None)."""
    out, first_uuids = [], None
    for r in rows or []:
        sid = r.get("sessionId")
        if not background_row(r) or sid in ents or not isinstance(r.get("cwd"), str) or not r.get("cwd"):
            continue
        found = first_lead_id(transcript_of(sid))
        if found is None or found[0] not in chain_set:
            continue
        if first_uuids is None:
            first_uuids = {}
            for e in owned:
                rec = first_user(transcript_of(e["worker_session"])) if transcript_of(e["worker_session"]) else None
                u = rec.get("uuid") if rec else None
                if is_uuid(u) and (u not in first_uuids or e["_id"] > first_uuids[u]["_id"]):
                    first_uuids[u] = e
        mine = first_user(transcript_of(sid)) or {}
        old = first_uuids.get(mine.get("uuid")) if is_uuid(mine.get("uuid")) else None
        if old is None and not ST.WORKER_SESSION_RE.match(str(r.get("name") or "")):
            continue
        out.append((r, found[0], found[1], old))
    return out


def resumed_at(copy_path, old_path) -> str:
    """The whole-second time of the copy's first plain user record after the newest uuid it shares with the old transcript, else now."""
    theirs = uuids(old_path, TAIL_BYTES) if old_path else {}
    shared = [off for u, off in uuids(copy_path, TAIL_BYTES).items() if u in theirs]
    if shared:
        try:
            with open(copy_path, "rb") as f:
                f.seek(max(shared))
                f.readline()
                for raw in f:
                    rec = loads(raw)
                    if rec is not None and plain_user(rec):
                        return rec_ts(rec) or now_ts()
        except OSError:
            pass
    return now_ts()


def pending_messages(sent, receipts, ws):
    return sorted((m for (w, mid), m in sent.items() if w == ws and m["result"] == "sent" and (w, mid) not in receipts),
                  key=lambda m: (m["sent_at"], m["message_id"]))


def identity(args):
    if args.lead is not None:
        if not is_uuid(args.lead):
            raise Stop("BAD_ID", "--lead %s is not a full lowercase session id" % clean(args.lead, 64))
        return args.lead
    pad = args.scratchpad.rstrip("/") or args.scratchpad
    parent = os.path.basename(os.path.dirname(pad))
    if os.path.basename(pad) != "scratchpad" or not is_uuid(parent):
        raise Stop("BAD_ID", "--scratchpad must be a folder named scratchpad inside a folder named for the lead's full session id")
    return parent


def need_uuid(v, flag):
    if not is_uuid(v):
        raise Stop("BAD_ID", "%s %s is not a full lowercase session id" % (flag, clean(v, 64)))
    return v


def find_live(ents, chain_set, wid):
    """Returns (code, entry) for a worker id among live entries: RESOLVED, NOT_OWNED or UNKNOWN."""
    e = ents.get(wid)
    if not live(e):
        return "UNKNOWN", None
    return ("RESOLVED", e) if e["lead_session"] in chain_set else ("NOT_OWNED", e)


def cmd_record(args):
    lead = need_uuid(args.lead, "--lead")
    if not SHORT_RE.match(args.short):
        raise Stop("BAD_ID", "--short %s is not an 8-character lowercase hex id" % clean(args.short, 64))
    if args.woken_from is not None and args.sent_at is None:
        raise Stop("USAGE", "--woken-from needs --sent-at")
    if args.sent_at is not None:
        if args.woken_from is None:
            raise Stop("USAGE", "--sent-at needs --woken-from")
        if not ST.type_ok("timestamp", args.sent_at) or epoch(args.sent_at) > time.time() + 60:
            raise Stop("USAGE", "--sent-at must be a UTC time in the form %s and no more than 60 s after the clock" % ST.TS_FORM)
        need_uuid(args.woken_from, "--woken-from")
    linked, store = linked_store(lead, args.busy_ms)
    for n in range(args.tries):
        if n:
            time.sleep(1)
        rows, why = read_rows(1)
        row = next((r for r in rows if r.get("id") == args.short), None) if rows is not None else None
        if row is not None:
            break
    if rows is None:
        raise Stop("AGENTS_FAILED", "agents: %s" % why)
    if row is None:
        raise Stop("UNLISTED", "%s is not listed by claude agents" % args.short)
    sid = row.get("sessionId")
    if not is_uuid(sid) or not sid.startswith(args.short):
        raise Stop("BAD_ID", "%s is listed with a session id that is not a full lowercase id starting with it" % args.short)
    base = {"worker_session": sid, "name": args.name, "type": args.type, "plan": args.plan, "lead_session": lead, "cwd": args.cwd}
    if args.woken_from is None:
        facts = [("worker-entry", dict(base, spawned_by=lead, event="spawned"))]
    else:
        code, old = find_live(store.entries(), set(chain_of(lead, store.succession())), args.woken_from)
        if code == "UNKNOWN":
            raise Stop("UNKNOWN", "%s is no live worker entry" % args.woken_from[:8])
        if code == "NOT_OWNED":
            raise Stop("NOT_OWNED", "%s belongs to lead %s" % (args.woken_from[:8], old["lead_session"][:8]))
        if sid == args.woken_from:
            facts = [("worker-entry", entry_value(old, event="woken", cwd=args.cwd, name=args.name, type=args.type, plan=args.plan,
                                                  lead_session=lead))]
        else:
            facts = [("worker-entry", dict(base, spawned_by=old["spawned_by"], event="woken", from_session=args.woken_from))]
            # A resume of a session that still runs starts a copy beside it, so the running original keeps its live entry.
            if not row_live(row_of(rows, args.woken_from)):
                facts.append(("worker-entry", entry_value(old, event="superseded")))
        facts.append(("message-sent", {"worker_session": sid, "message_id": str(uuid.uuid4()), "lead_session": lead,
                                       "sent_at": args.sent_at, "result": "sent", "via": "resume"}))
    put(facts, "script", lead, args.busy_ms)
    return "RECORDED", "%s %s %s" % (sid[:8], args.name, sid), linked_lines(linked), [{"worker_session": sid, "short": sid[:8], "name": args.name}]


def linked_lines(linked):
    return ["linked: %s" % linked[:8]] if linked else []


def cmd_resolve(args):
    lead = identity(args)
    wid = args.id
    if not (SHORT_RE.match(wid) or is_uuid(wid)):
        raise Stop("BAD_ID", "--id %s is neither an 8-character hex id nor a full lowercase session id" % clean(wid, 64))
    linked, store = linked_store(lead, args.busy_ms)
    chain_set = set(chain_of(lead, store.succession()))
    hits = [e for e in store.entries().values() if live(e) and (e["worker_session"] == wid or e["worker_session"][:8] == wid)]
    mine = [e for e in hits if e["lead_session"] in chain_set]
    if len(mine) == 1:
        e, extra = mine[0], None
        if args.live:
            rows, why = read_rows(3)
            if rows is None:
                raise Stop("AGENTS_FAILED", "agents: %s" % why)
            extra = {"live": {"state": row_state(row_of(rows, e["worker_session"])),
                              "reset": (store.watch_state(e["worker_session"], chain_set) or {}).get("reset", "")}}
        return "RESOLVED", "%s %s" % (e["worker_session"][:8], e["name"]), linked_lines(linked) + [entry_line(e)], [entry_record(e)], extra
    if len(mine) > 1:
        raise Stop("AMBIGUOUS", "%s matches %s" % (wid, " and ".join(sorted(e["worker_session"] for e in mine))))
    if hits:
        raise Stop("NOT_OWNED", "%s belongs to lead %s" % (wid[:8], hits[0]["lead_session"][:8]))
    raise Stop("UNKNOWN", "%s is no live worker entry" % wid[:8])


def cmd_removed(args):
    lead = identity(args)
    wid = need_uuid(args.worker, "--worker")
    linked, store = linked_store(lead, args.busy_ms)
    code, e = find_live(store.entries(), set(chain_of(lead, store.succession())), wid)
    if code == "UNKNOWN":
        raise Stop("UNKNOWN", "%s is no live worker entry" % wid[:8])
    if code == "NOT_OWNED":
        raise Stop("NOT_OWNED", "%s belongs to lead %s" % (wid[:8], e["lead_session"][:8]))
    put([("worker-entry", entry_value(e, event="removed"))], "script", lead, args.busy_ms)
    return "RECORDED", "%s %s removed" % (wid[:8], e["name"]), linked_lines(linked), [entry_record(dict(e, event="removed"))]


def cmd_adopt(args):
    lead = identity(args)
    wid = need_uuid(args.worker, "--worker")
    if not args.by_user:
        raise Stop("USAGE", "adopt runs only as adopt --by-user, on the user's typed yes")
    stamped = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    if not stamped:
        raise Stop("REFUSED_WRITER", "--by-user needs CLAUDE_CODE_SESSION_ID")
    if stamped != lead:
        raise Stop("REFUSED_WRITER", "the lead id differs from the stamped session")
    linked, store = linked_store(lead, args.busy_ms)
    succ = store.succession()
    chain = chain_of(lead, succ)
    chain_set = set(chain)
    e = store.entries().get(wid)
    if e is not None:
        if not live(e):
            raise Stop("WORKER_NOT_LIVE", "%s is %s" % (wid[:8], e["event"]))
        if e["lead_session"] in chain_set:
            raise Stop("ALREADY_OWNED", "%s: already on this lead's chain" % wid[:8])
        rows, why = read_rows(3)
        if rows is None:
            raise Stop("PROOF_UNREADABLE", "agents: %s" % why)
        state, live_id = chain_state(e["lead_session"], rows, chain_set, succ)
        if state == "live":
            raise Stop("LEAD_LIVE", "%s: its agents row has a pid" % live_id[:8])
        value = entry_value(e, lead_session=lead, event="adopted", from_session=e["lead_session"])
    else:
        rows, why = read_rows(3)
        if rows is None:
            raise Stop("PROOF_UNREADABLE", "agents: %s" % why)
        r = row_of(rows, wid)
        if r is None:
            raise Stop("NO_ENTRY", "%s has no worker entry and no agents row" % wid[:8])
        m = ST.WORKER_SESSION_RE.match(str(r.get("name") or ""))
        if not row_live(r) or r.get("kind") != "background" or not m:
            raise Stop("WORKER_NOT_LIVE", "%s has no live background row with a worker name" % wid[:8])
        found = first_lead_id(transcript_of(wid))
        if found is None:
            raise Stop("UNREADABLE", "%s: its first user record names no lead session id" % wid[:8])
        if found[0] in chain_set:
            raise Stop("ALREADY_OWNED", "%s: names this lead's chain, the worker watch records it on its next round" % wid[:8])
        state, live_id = chain_state(found[0], rows, chain_set, succ)
        if state == "live":
            raise Stop("LEAD_LIVE", "%s: its agents row has a pid" % live_id[:8])
        value = {"worker_session": wid, "name": r.get("name"), "type": m.group(1), "plan": plan_of(found[1]), "lead_session": lead,
                 "spawned_by": found[0], "event": "adopted", "cwd": r.get("cwd") if isinstance(r.get("cwd"), str) else "",
                 "from_session": found[0]}
    put([("worker-entry", value)], "person", stamped, args.busy_ms)
    return "ADOPTED", "%s %s from lead %s" % (wid[:8], value["name"], value["from_session"][:8]), linked_lines(linked), [entry_record(value)]


def cmd_succession(args):
    session = need_uuid(args.session, "--session")
    code, detail, _ = link(session, args.transcript, "hook", T0 + args.deadline_ms / 1000.0, args.busy_ms)
    return code, detail, [], []


def over_bound(*_):
    raise Stop("DEADLINE", "the call passed its total bound")


def cmd_session_start(args):
    session = need_uuid(args.session, "--session")
    total = T0 + args.total_ms / 1000.0
    # macOS has no timeout binary, so the call bounds itself. The margin lets the agents read's own bound end first.
    signal.signal(signal.SIGALRM, over_bound)
    signal.setitimer(signal.ITIMER_REAL, max(total - time.monotonic(), 0) + 0.2)
    try:
        store = Store(args.busy_ms) if ST.state_path().is_file() else None
        code, detail, worker = link(session, args.transcript, "hook", T0 + args.deadline_ms / 1000.0, args.busy_ms, store)
        lines = []
        # A fresh session owns no workers, and only a lead that owns some or has one pending gets the brief.
        if not worker and store is not None and (args.source in ("resume", "compact") or code == "LINKED"):
            try:
                if code == "LINKED":
                    store = Store(args.busy_ms)
                rows, _ = read_rows(1, total) if time.monotonic() < total else (None, "no time left")
                data = status_data(session, rows, store, None)
                if data["workers"] or data["pending"]:
                    lines.append("brief: " + ("unlisted: " if rows is None else "") + brief_text(data))
            except (Stop, ST.Outcome, ST.sqlite3.Error, OSError):
                lines.append("brief: unlisted")
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)
    return code, detail, lines, [{"brief": lines[0][len("brief: "):]}] if lines else []


def cmd_sent(args):
    try:
        payload = json.loads(sys.stdin.read())
    except ValueError:
        payload = None
    if not isinstance(payload, dict):
        raise Stop("SHAPE", "stdin is not one JSON object")
    session = payload.get("session_id")
    if not is_uuid(session):
        raise Stop("SHAPE", "the payload has no full lowercase session_id")
    if payload.get("tool_name") != "SendMessage":
        raise Stop("SKIPPED", "not a SendMessage call")
    tin = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
    to = tin.get("to") or tin.get("recipient")
    if not isinstance(to, str) or not to:
        raise Stop("SKIPPED", "no recipient")
    if not ST.state_path().is_file():
        raise Stop("SKIPPED", "no state file")
    store = Store(args.busy_ms)
    chain_set = set(chain_of(session, store.succession()))
    hits = [e for e in owned_entries(store.entries(), chain_set)
            if e["name"] == to or e["worker_session"] == to or (SHORT_RE.match(to) and e["worker_session"][:8] == to)]
    if not hits:
        raise Stop("SKIPPED", "the recipient is no live worker entry of this lead")
    e = max(hits, key=lambda x: x["_id"])
    resp = payload.get("tool_response")
    if isinstance(resp, str):
        resp = loads(resp)
    if not isinstance(resp, dict):
        raise Stop("SHAPE", "the SendMessage response is not one JSON object")
    if not isinstance(resp.get("success"), bool):
        raise Stop("SHAPE", "the SendMessage response has no boolean success")
    mid = resp.get("msg_id")
    if resp["success"] and not is_uuid(mid):
        raise Stop("SHAPE", "the SendMessage response has success and no uuid msg_id")
    if not is_uuid(mid):
        mid = str(uuid.uuid4())
    result = "sent" if resp["success"] else "failed"
    put([("message-sent", {"worker_session": e["worker_session"], "message_id": mid, "lead_session": session, "sent_at": now_ts(),
                           "result": result, "via": "send"})], "hook", session, args.busy_ms)
    return "SENT", "%s %s %s" % (e["worker_session"][:8], mid, result), [], [{"worker_session": e["worker_session"], "message_id": mid, "result": result}]


def cmd_chain(args):
    lead = need_uuid(args.lead, "--lead")
    store = Store(args.busy_ms)
    succ = store.succession()
    ids = chain_of(lead, succ)
    records = [{"session": i, "previous": succ.get(i)} for i in ids]
    return "CHAIN", "%d" % len(ids), ["%s\t%s" % (r["session"], r["previous"] or "-") for r in records], records


def status_data(lead, rows, store, plan):
    succ = store.succession()
    chain_set = set(chain_of(lead, succ))
    ents = store.entries()
    owned_all = owned_entries(ents, chain_set)
    owned = [e for e in owned_all if plan is None or e["plan"] == plan]
    sent, receipts = store.sent(), store.receipts()
    workers, unread_total = [], 0
    for e in owned:
        ws = e["worker_session"]
        r = row_of(rows, ws)
        state = row_state(r)
        unread = pending_messages(sent, receipts, ws)
        unread_total += len(unread)
        got = [v["received_at"] for (w, _), v in receipts.items() if w == ws]
        waiting = clean((r or {}).get("waitingFor") or "", 64)
        owes = (["receipt:%d" % len(unread)] if unread else []) + (["answer:%s" % waiting] if waiting else []) + (["removal"] if state == "ended" else [])
        watch = store.watch_state(ws, chain_set)
        workers.append({"row": "worker", "worker_session": ws, "short": ws[:8], "name": e["name"], "type": e["type"], "plan": e["plan"],
                        "lead_session": e["lead_session"], "spawned_by": e["spawned_by"], "event": e["event"], "cwd": e["cwd"],
                        "state": state, "status": (r or {}).get("status"), "waitingFor": waiting or None,
                        "unread": [{"message_id": m["message_id"], "sent_at": m["sent_at"], "via": m["via"]} for m in unread],
                        "last_receipt_at": max(got) if got else None,
                        "watch": {"sig": watch["sig"], "since": watch["since"]} if watch else None, "_owes": ",".join(owes) or "none"})
    outside = [e for e in sorted(ents.values(), key=lambda x: x["_id"]) if live(e) and e["lead_session"] not in chain_set]
    pending = unrecorded = None
    if rows is not None:
        pending = [c[0] for c in heal_candidates(rows, ents, chain_set, owned_all)]
        pend_ids = {r.get("sessionId") for r in pending}
        unrecorded = []
        for r in rows:
            sid = r.get("sessionId")
            if not background_row(r) or sid in ents or sid in pend_ids:
                continue
            if ST.WORKER_SESSION_RE.match(str(r.get("name") or "")) or first_lead_id(transcript_of(sid)) is not None:
                unrecorded.append(r)
    return {"lead": lead, "succ": succ, "chain_set": chain_set, "rows": rows, "workers": workers, "unread": unread_total,
            "outside": outside, "pending": pending, "unrecorded": unrecorded, "entry_count": store.entry_count(), "exists": store.exists}


def brief_text(data) -> str:
    w, p = data["workers"], data["pending"]
    k = len(data["outside"]) + len(data["unrecorded"] or [])
    if not w and not p and not k:
        return ""
    text = ", ".join("%s (%s, %s)" % (clean(x["name"], 32), x["short"], x["state"]) for x in w[:3]) or "no workers"
    if len(w) > 3:
        text += " and %d more" % (len(w) - 3)
    if p:
        text += "; pending %d" % len(p)
    if k:
        text += "; outside %d" % k
    return text


def cmd_status(args):
    lead = identity(args)
    if args.plan is not None and not (SLUG.match(args.plan) and "\n" not in args.plan):
        raise Stop("USAGE", "--plan %s is not a plan slug" % clean(args.plan, 64))
    linked, store = linked_store(lead, args.busy_ms)
    rows, why = read_rows(3)
    data = status_data(lead, rows, store, args.plan)
    code = "STATUS" if rows is not None else "PARTIAL"
    detail = "%d live %d unread" % (len(data["workers"]), data["unread"]) + ("" if rows is not None else " agents: %s" % why)
    if args.brief:
        text = brief_text(data) or "no workers"
        return code, detail, [text], [{"row": "brief", "text": text}]
    lines, records = linked_lines(linked), []
    for x in data["workers"]:
        lines.append("worker: " + "\t".join([clean(x["name"]), x["short"], clean(x["type"]), clean(x["plan"]), x["state"], dash(x["waitingFor"]),
                                              x["_owes"], clean(x["cwd"])]))
        records.append({k: v for k, v in x.items() if not k.startswith("_")})
    pend = data["pending"]
    lines.append("pending: %s" % ("unknown" if pend is None else len(pend)))
    records.append({"row": "pending", "count": None if pend is None else len(pend)})
    if args.outside:
        states = []
        for e in data["outside"]:
            s, _ = chain_state(e["lead_session"], rows, data["chain_set"], data["succ"])
            states.append(s)
            lines.append("outside-entry: " + "\t".join([clean(e["name"]), e["worker_session"][:8], e["lead_session"][:8], "lead " + s, e["worker_session"]]))
            records.append({"row": "outside-entry", "worker_session": e["worker_session"], "short": e["worker_session"][:8], "name": e["name"],
                            "lead_session": e["lead_session"], "lead_state": s})
        if "unproven" in states:
            lines.append("note: lead unproven means no session list entry shows that lead running or ended, as with a plain terminal lead.")
        marked = [(r, "pending") for r in pend or []] + [(r, "-") for r in data["unrecorded"] or []]
        for r, mark in marked:
            sid = r["sessionId"]
            lines.append("unrecorded: " + "\t".join([dash(r.get("name"), 64), sid[:8], dash(r.get("cwd"), 1024), sid, mark]))
            records.append({"row": "unrecorded", "worker_session": sid, "short": sid[:8], "name": r.get("name"), "cwd": r.get("cwd"),
                            "pending": mark == "pending"})
    if not data["exists"] or data["entry_count"] == 0:
        lines.append("records: none under %s. A lead started under another Claude config folder keeps its records in that folder." % ST.state_dir())
        records.append({"row": "records", "state_dir": str(ST.state_dir()), "worker_entries": 0})
    a = len(data["outside"])
    if data["unrecorded"] is None:
        lines.append("outside: %d (entries %d, unrecorded rows unknown)" % (a, a))
        records.append({"row": "outside", "count": a, "entries": a, "unrecorded_rows": None})
    else:
        b = len(data["unrecorded"])
        lines.append("outside: %d (entries %d, unrecorded rows %d)" % (a + b, a, b))
        records.append({"row": "outside", "count": a + b, "entries": a, "unrecorded_rows": b})
    return code, detail, lines, records


def heal_facts(cands, lead, rows):
    """The facts that record each heal candidate, the healed (id, name, entry, superseded entry or None) tuples and the resume messages it sends."""
    facts, healed, sent = [], [], []
    for r, lead_id, text, old in cands:
        sid = r["sessionId"]
        gone = None
        if old is not None:
            value = entry_value(old, worker_session=sid, event="woken", from_session=old["worker_session"], cwd=r["cwd"])
            msg = {"worker_session": sid, "message_id": str(uuid.uuid4()), "lead_session": lead,
                   "sent_at": resumed_at(transcript_of(sid), transcript_of(old["worker_session"])), "result": "sent", "via": "resume"}
            facts.append(("worker-entry", value))
            # A resume of a session that still runs starts a copy beside it, so the running original keeps its live entry.
            if not row_live(row_of(rows, old["worker_session"])):
                gone = old
                facts.append(("worker-entry", entry_value(old, event="superseded")))
            facts.append(("message-sent", msg))
            sent.append(msg)
        else:
            name = r["name"]
            value = {"worker_session": sid, "name": name, "type": ST.WORKER_SESSION_RE.match(name).group(1), "plan": plan_of(text),
                     "lead_session": lead_id, "spawned_by": lead_id, "event": "spawned", "cwd": r["cwd"]}
            facts.append(("worker-entry", value))
        healed.append((sid, value["name"], value, gone))
    return facts, healed, sent


def receipts_for(e, path, cursor, sent, receipts, chain, facts, lines, now):
    """Scans one owned worker's transcript and appends receipt and observed facts. Returns the new cursor pair and the shape marks."""
    ws = e["worker_session"]
    prev = cursor.get(ws)
    recs, pair, start, end = scan(path, prev[0] if prev else None, prev[1] if prev else None)
    lines.append(("scan", ws, start, end))
    pend = pending_messages(sent, receipts, ws)
    # A fact's at is cut to whole seconds, so a fact written in the same second as the last scan still counts as later.
    late = {m["message_id"] for m in pend if m.get("_at") and prev and (epoch(m["_at"]) + 1) * 10 ** 9 > prev[1]}
    back = look_back(path, min(prev[0], os.path.getsize(path))) if late else []
    marks = set()
    for m in pend:
        mid = m["message_id"]
        pool = (back if mid in late else []) + recs
        hit = None
        for _, raw, rec in pool:
            if m["via"] == "resume":
                ts = rec_ts(rec)
                if plain_user(rec) and ts and ts >= m["sent_at"]:
                    hit = (rec, "resume-user")
                    break
            else:
                shape = receipt_shape(rec, mid)
                if shape:
                    hit = (rec, shape)
                    break
                if mid.encode() in raw:
                    marks.add(mid)
        if hit:
            receipts[(ws, mid)] = {"worker_session": ws, "message_id": mid, "received_at": rec_ts(hit[0]) or now, "shape": hit[1]}
            facts.append(("message-receipt", receipts[(ws, mid)]))
            marks.discard(mid)
    oldest = next((m for m in pend if m["via"] == "send" and (ws, m["message_id"]) not in receipts), None)
    for _, raw, rec in recs:
        o = rec.get("origin") if rec.get("type") == "user" else None
        if oldest and isinstance(o, dict) and o.get("kind") == "peer" and "msg_id" not in o and "handback" not in o and "handback" not in rec:
            ts = rec_ts(rec)
            if ts is None or ts >= oldest["sent_at"]:
                marks.add(oldest["message_id"])
        mid = pinned_msg_id(rec)
        if mid is None or (ws, mid) in sent or (ws, mid) in receipts:
            continue
        sender = observed_sender(chain, mid)
        if sender is None:
            continue
        msg = {"worker_session": ws, "message_id": mid, "lead_session": sender[0], "sent_at": sender[1] or rec_ts(rec) or now,
               "result": "sent", "via": "observed"}
        sent[(ws, mid)] = msg
        receipts[(ws, mid)] = {"worker_session": ws, "message_id": mid, "received_at": rec_ts(rec) or now, "shape": receipt_shape(rec, mid)}
        facts += [("message-sent", msg), ("message-receipt", receipts[(ws, mid)])]
    return pair, marks


_SENDERS = {}


def senders_of(sid) -> dict:
    """The message id to sent time map of one chain transcript's sender records, read once per process."""
    if sid not in _SENDERS:
        out, path = {}, transcript_of(sid)
        try:
            data = read_tail(path, TAIL_BYTES)[1] if path else b""
        except OSError:
            data = b""
        for raw in data.split(b"\n"):
            if b"msg_id" in raw and b"toolUseResult" in raw:
                rec = loads(raw)
                r = rec.get("toolUseResult") if rec is not None and rec.get("type") == "user" else None
                if isinstance(r, dict) and is_uuid(r.get("msg_id")) and r["msg_id"] not in out:
                    out[r["msg_id"]] = rec_ts(rec)
        _SENDERS[sid] = out
    return _SENDERS[sid]


def observed_sender(chain, mid):
    """Returns (session, sent time or None) of the chain transcript that holds a sender record for the message id, else None."""
    for sid in chain:
        found = senders_of(sid)
        if mid in found:
            return sid, found[mid]
    return None


def cmd_watch_read(args):
    lead = need_uuid(args.lead, "--lead")
    pad = os.path.dirname(args.cursor)
    if os.path.basename(args.cursor) != "worker-watch.cursor" or os.path.basename(pad) != "scratchpad" or not os.path.isdir(pad):
        raise Stop("USAGE", "--cursor must name worker-watch.cursor inside a folder named scratchpad")
    _, store = linked_store(lead, args.busy_ms)
    partial = ""
    if args.rows == "-":
        rows = rows_from_stdin()
        if rows is None:
            partial = "stdin is not a JSON array of agents rows"
    else:
        rows, why = read_rows(1)
        if rows is None:
            partial = "agents: %s" % why
    succ = store.succession()
    chain = chain_of(lead, succ)
    chain_set = set(chain)
    ents = store.entries()
    owned = owned_entries(ents, chain_set)
    facts, healed, sent = [], [], store.sent()
    if rows is not None:
        hf, healed, msgs = heal_facts(heal_candidates(rows, ents, chain_set, owned), lead, rows)
        facts += hf
        nxt = max([e["_id"] for e in ents.values()] or [0])
        for sid, name, value, gone in healed:
            nxt += 1
            ents[sid] = dict(value, _id=nxt, _at=now_ts())
            if gone is not None:
                ents[gone["worker_session"]] = dict(gone, event="superseded")
        for m in msgs:
            sent[(m["worker_session"], m["message_id"])] = dict(m, _at=now_ts())
        owned = owned_entries(ents, chain_set)
    receipts, now = store.receipts(), now_ts()
    cursor = read_cursor(args.cursor)
    scans, marks, new_cursor = [], set(), dict(cursor)
    for e in owned:
        path = transcript_of(e["worker_session"])
        if not path:
            continue
        try:
            pair, m = receipts_for(e, path, cursor, sent, receipts, chain, facts, scans, now)
        except OSError:
            continue
        new_cursor[e["worker_session"]] = pair
        marks |= m
    put(facts, "script", lead, args.busy_ms)
    out = []
    for e in owned:
        out.append(("owned", e["worker_session"][:8], clean(e["name"]), clean(e["type"]), clean(e["plan"]), epoch(e["_at"]), e["worker_session"]))
    # Only a listed row can read as unowned, so the recorded lines name only listed sessions.
    listed = {r.get("sessionId") for r in rows or []}
    for sid in sorted(ents):
        if sid in listed:
            out.append(("recorded", sid))
    for sid, name, _, _ in healed:
        out.append(("healed", sid, clean(name)))
    for e in owned:
        w = store.watch_state(e["worker_session"], chain_set)
        if w:
            out.append(("state", e["worker_session"], clean(w["sig"]), epoch(w["since"]), epoch(w.get("pushed_at")), w.get("reset") or "",
                        epoch(w.get("unread_through")), epoch(w.get("shape_at"))))
    for e in owned:
        for m in pending_messages(sent, receipts, e["worker_session"]):
            out.append(("pending", e["worker_session"], m["message_id"], epoch(m["sent_at"]), "shape" if m["message_id"] in marks else "ok"))
    out += scans
    lw = store.lead_watch(lead) or {}
    out.append(("lead", ",".join(lw.get("unowned") or []), lw.get("self_reset") or ""))
    if not write_cursor(args.cursor, new_cursor, [e["worker_session"] for e in owned]):
        out.append(("cursor", "unwritable"))
    lines = ["\t".join(str(v) for v in row) for row in out]
    records = [{"section": row[0], "fields": list(row[1:])} for row in out]
    code = "PARTIAL" if partial else "READ"
    return code, ("%d owned" % len(owned)) + (" " + partial if partial else ""), lines, records


def watch_value(stored_or_new):
    return tuple((stored_or_new or {}).get(k) for k in ("sig", "since", "pushed_at", "reset", "unread_through", "shape_at"))


def cmd_watch_write(args):
    lead = need_uuid(args.lead, "--lead")
    text = sys.stdin.read()
    store = Store(args.busy_ms)
    try:
        chain_set = set(chain_of(lead, store.succession()))
    except Stop as e:
        raise Stop("BAD_LINE", "cannot read the owned workers: %s" % e.detail)
    owned = {e["worker_session"] for e in owned_entries(store.entries(), chain_set)}
    states, lead_line = {}, None
    for n, line in enumerate(text.split("\n"), 1):
        if not line.strip():
            continue
        f = line.split("\t")
        if f[0] == "state" and len(f) == 8:
            ws = f[1]
            if not is_uuid(ws):
                raise Stop("BAD_LINE", "line %d: %s is not a full lowercase session id" % (n, clean(ws, 64)))
            if ws in states:
                raise Stop("BAD_LINE", "line %d: a second state line for %s" % (n, ws[:8]))
            if not all(DIGITS_RE.match(x) for x in (f[3], f[4], f[6], f[7])):
                raise Stop("BAD_LINE", "line %d: an epoch is not a whole number" % n)
            v = {"lead_session": lead, "worker_session": ws, "sig": f[2], "since": ts_of(int(f[3]))}
            for k, x in (("pushed_at", f[4]), ("unread_through", f[6]), ("shape_at", f[7])):
                if int(x):
                    v[k] = ts_of(int(x))
            if f[5]:
                v["reset"] = f[5]
            # A worker removed or superseded since the watch read it keeps no watch state, and the rest of the round stands.
            if ws in owned:
                states[ws] = v
        elif f[0] == "lead" and len(f) == 3:
            if lead_line is not None:
                raise Stop("BAD_LINE", "line %d: a second lead line" % n)
            lead_line = ([u for u in f[1].split(",") if is_uuid(u)], f[2])
        else:
            raise Stop("BAD_LINE", "line %d: neither a state line of 8 fields nor a lead line of 3" % n)
    facts = []
    for ws, v in states.items():
        if watch_value(v) != watch_value(store.watch_state(ws, chain_set)):
            facts.append(("worker-watch-state", v))
    if lead_line is not None:
        kept = store.lead_watch(lead) or {}
        unowned = list(dict.fromkeys(lead_line[0]))
        if (unowned or None, lead_line[1] or None) != (kept.get("unowned") or None, kept.get("self_reset") or None):
            v = {"lead_session": lead}
            if unowned:
                v["unowned"] = unowned
            if lead_line[1]:
                v["self_reset"] = lead_line[1]
            if kept.get("succession_checked"):
                v["succession_checked"] = kept["succession_checked"]
            facts.append(("lead-watch-state", v))
    put(facts, "script", lead, args.busy_ms)
    return "WROTE", "%d" % len(facts), [], []


class Once(argparse.Action):
    """Stores a value and refuses the flag a second time."""

    def __call__(self, parser, ns, values, option_string=None):
        seen = ns.__dict__.setdefault("_seen", set())
        if self.dest in seen:
            raise argparse.ArgumentError(self, "given twice")
        seen.add(self.dest)
        setattr(ns, self.dest, True if self.nargs == 0 else values)


class Parser(argparse.ArgumentParser):
    fmt = "text"

    def error(self, message):
        finish("USAGE", message, Parser.fmt)


def positive(text):
    if not re.match(r"[0-9]+\Z", text) or int(text) < 1:
        raise argparse.ArgumentTypeError("%s is not a whole number of 1 or more" % text)
    return int(text)


def build_parser():
    parser = Parser(prog="worker-records.py", allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True)

    def add(name, busy=BUSY_MS, ident=False):
        p = sub.add_parser(name, allow_abbrev=False)
        p.add_argument("--busy-ms", type=positive, default=busy, action=Once)
        p.add_argument("--format", choices=["text", "json"], default="text", action=Once)
        if ident:
            g = p.add_mutually_exclusive_group(required=True)
            g.add_argument("--lead", action=Once)
            g.add_argument("--scratchpad", action=Once)
        return p

    def flag(p, name):
        p.add_argument(name, action=Once, nargs=0, default=False)

    p = add("record")
    for name in ("--lead", "--short", "--name", "--type", "--plan", "--cwd"):
        p.add_argument(name, action=Once, required=True)
    p.add_argument("--woken-from", action=Once)
    p.add_argument("--sent-at", action=Once)
    p.add_argument("--tries", type=positive, choices=(1, 2, 3), default=1, action=Once)
    p = add("resolve", ident=True)
    p.add_argument("--id", action=Once, required=True)
    flag(p, "--live")
    add("removed", ident=True).add_argument("--worker", action=Once, required=True)
    p = add("adopt", ident=True)
    p.add_argument("--worker", action=Once, required=True)
    flag(p, "--by-user")
    for name, deadline in (("succession", 1200), ("session-start", 1200)):
        p = add(name)
        p.add_argument("--session", action=Once, required=True)
        p.add_argument("--transcript", action=Once, required=True)
        p.add_argument("--deadline-ms", type=positive, default=deadline, action=Once)
    p.add_argument("--source", action=Once, required=True)
    p.add_argument("--total-ms", type=positive, default=1800, action=Once)
    add("sent")
    add("chain").add_argument("--lead", action=Once, required=True)
    p = add("status", ident=True)
    p.add_argument("--plan", action=Once)
    flag(p, "--outside")
    flag(p, "--brief")
    p = add("watch-read")
    p.add_argument("--lead", action=Once, required=True)
    p.add_argument("--cursor", action=Once, required=True)
    p.add_argument("--rows", choices=["-"], action=Once)
    add("watch-write").add_argument("--lead", action=Once, required=True)
    return parser


COMMANDS = {"record": cmd_record, "resolve": cmd_resolve, "removed": cmd_removed, "adopt": cmd_adopt, "succession": cmd_succession,
            "session-start": cmd_session_start, "sent": cmd_sent, "chain": cmd_chain, "status": cmd_status, "watch-read": cmd_watch_read,
            "watch-write": cmd_watch_write}
SLUG = None


def main(argv=None):
    global ST, SLUG
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ["--outcomes"]:
        print_outcomes(argv[1:])
    fmt = "json" if "--format=json" in argv or any(a == "--format" and b == "json" for a, b in zip(argv, argv[1:])) else "text"
    Parser.fmt = fmt
    version_gate(fmt)
    try:
        ST = load_state()
        SLUG = ST.slug_re()
    except Exception as e:
        finish("ENV", "cannot load state.py or validate-plan.py beside worker-records.py: %s: %s" % (type(e).__name__, e), fmt)
    args = build_parser().parse_args(argv)
    # No setup rule covers adopt, so an argument that a rule's tail could match must not let it pass as another call.
    if args.command in UNCOVERED and any(ST.RULE_TAIL_RE.search(w) for w in argv):
        finish("USAGE", "an argument holds a toolkit script path, pass the text without it", fmt)
    try:
        code, detail, *rest = COMMANDS[args.command](args)
        finish(code, detail, fmt, *rest)
    except Stop as e:
        finish(e.code, e.detail, fmt)
    except ST.Outcome as e:
        if e.code == "REFUSED_VALUE":
            code = REFUSED_VALUE_AS.get(args.command, "ENV")
        elif e.code in ("NEEDS_SETUP", "REFUSED_LOCATION", "SCHEMA_NEWER"):
            code = "NEEDS_SETUP"
        elif e.code in ("BUSY", "REFUSED_WRITER", "ENV", "ENV_OLD", "USAGE"):
            code = e.code
        else:
            code = "ENV"
        finish(code, e.detail, fmt)
    except OSError as e:
        finish("ENV", "%s: %s" % (type(e).__name__, e), fmt)
    except ST.sqlite3.Error as e:
        # A file that is not a database, or a corrupt one, raises the base DatabaseError, and setup offers set-aside for it.
        if type(e) is ST.sqlite3.DatabaseError:
            finish("NEEDS_SETUP", "state file %s cannot be read: %s: %s" % (ST.state_path(), type(e).__name__, e), fmt)
        finish("BUSY" if ST.is_busy(e) else "ENV", "%s: %s" % (type(e).__name__, e), fmt)


if __name__ == "__main__":
    main()
