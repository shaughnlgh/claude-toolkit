#!/usr/bin/env python3
# toolkit-outcomes
# Writes and reads run facts in the one state file per machine. Usage and outcome codes in docs/scripts.md and on --outcomes.
# Prints one status line, an outcome code then detail. Exit 0 on success, 2 on USAGE, 3 on ENV, 10 and up on the codes OUTCOMES lists.
from __future__ import annotations

import argparse
import datetime
import errno
import fcntl
import functools
import importlib.util
import json
import os
import re
import subprocess
import sys
import time
import uuid
from pathlib import Path

try:
    import sqlite3
    SQLITE_IMPORT_ERROR = ""
except ImportError as e:
    sqlite3 = None
    SQLITE_IMPORT_ERROR = str(e)

MIN_PYTHON = (3, 9)
MIN_SQLITE = (3, 35, 0)  # ALTER TABLE ... DROP COLUMN, which a down step needs, arrived in 3.35.0
SCHEMA_VERSION = 2
BUSY_MS = 10000
WAL_RETRY_S = 0.05
STATE_FILE = "state.db"
LOCK_FILE = "state.lock"
TS_FORM = "%Y-%m-%dT%H:%M:%SZ"
STAMP_FORM = "%Y%m%dT%H%M%SZ"
HERE = Path(__file__).resolve().parent
PLUGIN = HERE.parent
RECORD_FIELDS = ("id", "at", "plan", "repo", "run", "kind", "kind_version", "key", "value", "writer", "session", "withdrawn", "txn")
TOKEN_RE = re.compile(r"[A-Za-z0-9._:-]+\Z")
SHA40_RE = re.compile(r"[0-9a-fA-F]{40}\Z")
WORKER_RE = re.compile(r"worker-(investigate|plan|execute|ship|build)-[a-z0-9][a-z0-9-]{0,62}\Z")
UUID_RE = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\Z")
# Takes a numbered name such as <base>-2 on a 63-character base, which WORKER_RE refuses.
WORKER_SESSION_RE = re.compile(r"worker-(investigate|plan|execute|ship|build)-[a-z0-9][a-z0-9-]{0,62}(-[2-9])?\Z")
TIMED_FIELDS = {"run_id": {"type": "token"}, "started_at": {"type": "timestamp"}, "ended_at": {"type": "timestamp"}}

OUTCOMES = {
    "WROTE": 0, "READ": 0, "KINDS": 0, "AT": 0, "ENV_OK": 0, "BACKED_UP": 0, "PRUNED": 0, "DOWNGRADED": 0, "UPGRADED": 0, "SET_ASIDE": 0,
    "REFUSED_KIND": 10, "REFUSED_VALUE": 11, "REFUSED_WRITER": 12, "BUSY": 13, "SCHEMA_NEWER": 14, "REFUSED_LOCATION": 15,
    "REFUSED_TARGET": 16, "REFUSED_OPEN": 17, "ENV_OLD": 18, "NEEDS_SETUP": 19, "READ_FAILED": 20, "USAGE": 2, "ENV": 3,
}
EVERY = ("ENV_OLD", "USAGE", "ENV")
WRITE_CODES = ("WROTE", "REFUSED_KIND", "REFUSED_VALUE", "REFUSED_WRITER", "BUSY", "SCHEMA_NEWER", "REFUSED_LOCATION", "NEEDS_SETUP", "READ_FAILED")
SUBCOMMANDS = {
    "put": WRITE_CODES,
    "withdraw": WRITE_CODES,
    "get": ("READ", "REFUSED_KIND", "REFUSED_VALUE", "BUSY", "REFUSED_LOCATION", "NEEDS_SETUP", "READ_FAILED"),
    "kinds": ("KINDS", "REFUSED_KIND"),
    "where": ("AT", "BUSY", "REFUSED_LOCATION", "NEEDS_SETUP"),
    "check-env": ("ENV_OK",),
    "backup": ("BACKED_UP", "BUSY", "REFUSED_LOCATION", "REFUSED_TARGET", "NEEDS_SETUP"),
    "prune": ("PRUNED", "REFUSED_VALUE", "BUSY", "SCHEMA_NEWER", "REFUSED_LOCATION", "REFUSED_OPEN", "NEEDS_SETUP"),
    "downgrade": ("DOWNGRADED", "REFUSED_VALUE", "BUSY", "SCHEMA_NEWER", "REFUSED_LOCATION", "REFUSED_TARGET", "NEEDS_SETUP"),
    "upgrade": ("UPGRADED", "BUSY", "SCHEMA_NEWER", "REFUSED_LOCATION", "NEEDS_SETUP"),
    "set-aside": ("SET_ASIDE", "REFUSED_VALUE", "BUSY", "REFUSED_LOCATION", "REFUSED_TARGET"),
}
LOCATION_CHECKED = ("put", "withdraw", "get", "where", "backup", "prune", "downgrade", "upgrade", "set-aside")

NO_DELETE_TRIGGER = "CREATE TRIGGER facts_no_delete BEFORE DELETE ON facts BEGIN SELECT RAISE(ABORT, 'facts are append-only'); END"

# Layout steps, each a pair of up and down lists of single SQL statements. Step n sets user_version n.
MIGRATIONS: list = [
    ([
        "CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)",
        "CREATE TABLE facts ("
        " id INTEGER PRIMARY KEY AUTOINCREMENT,"
        " at TEXT NOT NULL,"
        " plan TEXT NOT NULL DEFAULT '',"
        " repo TEXT NOT NULL DEFAULT '',"
        " run TEXT NOT NULL DEFAULT '',"
        " kind TEXT NOT NULL,"
        " kind_version INTEGER NOT NULL DEFAULT 1,"
        " key TEXT NOT NULL DEFAULT '[]',"
        " value TEXT NOT NULL,"
        " writer TEXT NOT NULL CHECK (writer IN ('script','hook','person')),"
        " session TEXT NOT NULL DEFAULT '',"
        " withdrawn INTEGER NOT NULL DEFAULT 0 CHECK (withdrawn IN (0,1)),"
        " txn TEXT NOT NULL)",
        "CREATE TRIGGER facts_no_update BEFORE UPDATE ON facts BEGIN SELECT RAISE(ABORT, 'facts are append-only'); END",
        NO_DELETE_TRIGGER,
        "CREATE VIEW latest AS SELECT f.* FROM facts f WHERE f.withdrawn = 0 AND NOT EXISTS (SELECT 1 FROM facts g"
        " WHERE g.plan = f.plan AND g.repo = f.repo AND g.kind = f.kind AND g.key = f.key AND g.id > f.id)",
        "INSERT INTO meta (key, value) VALUES ('created_by_schema', '%d')" % SCHEMA_VERSION,
    ], [
        "DROP VIEW latest",
        "DROP TRIGGER facts_no_delete",
        "DROP TRIGGER facts_no_update",
        "DROP TABLE facts",
        "DROP TABLE meta",
    ]),
    ([
        "CREATE INDEX facts_plan_kind_key_repo ON facts(plan, kind, key, repo)",
        "CREATE INDEX facts_session ON facts(session)",
        "CREATE INDEX facts_run ON facts(run)",
    ], [
        "DROP INDEX facts_run",
        "DROP INDEX facts_session",
        "DROP INDEX facts_plan_kind_key_repo",
    ]),
]

COMMIT_SHA_RE = re.compile(r"[0-9a-f]{7,40}")
# The one table from session summary prefix to flow outcome code. plan-guide holds the same table and verify.sh holds the two equal. Flows route on the fact, never on the summary.
FLOW_OUTCOMES = (
    ("execute-flow run started", "execute-started"),
    ("execute-flow finished: seat fix", "execute-finished-seat-fix"),
    ("execute-flow finished:", "execute-finished"),
    ("execute-flow blocked:", "execute-blocked"),
    ("execute-flow adjudicating:", "execute-adjudicating"),
    ("execute-flow stopped:", "execute-stopped"),
    ("seat-run started", "seat-started"),
    ("seat-run finished:", "seat-finished"),
    ("seat-run blocked:", "seat-blocked"),
    ("direct-route finished: seat fix", "direct-finished-seat-fix"),
    ("direct-route finished:", "direct-finished"),
    ("ship-flow stopped: at commit", "ship-stopped-at-commit"),
    ("ship-flow stopped:", "ship-stopped"),
    ("ship-flow finished: closing cleanup", "ship-finished-cleanup"),
    ("ship-flow finished:", "ship-finished"),
)
NO_FACT_CAUSES = ("a run recorded by an older toolkit version continues on that version, a run recorded on another machine continues on that "
                  "machine, a session on this version that wrote its summary without note-record.py record left no fact, and a plan where no "
                  "flow recorded an outcome on this machine has none to route on: when a session skipped the record, on the lead's or the "
                  "user's typed words a session runs note-record.py record with the summary the step meant to write")
SUMMARY_DIFFERS_DETAIL = ("the last sessions entry reads %s and the latest flow-outcome fact on this machine is %s, so the summary was written "
                          "without note-record.py record or the fact was recorded after a hand edit of the summary: on the lead's or the user's "
                          "typed words, the session that owns the step runs note-record.py record with the summary that states the true outcome, "
                          "which writes the fact and the summary together, and nothing writes a fact by hand")
POST_MERGE_STATES = ("green", "red", "pending", "unread", "none", "skipped")
WORKER_EVENTS = ("spawned", "woken", "adopted", "removed", "superseded")
DIRECT_STEPS = ("build", "tests", "red team", "check", "docs", "remember")
DIRECT_STATES = ("done", "skipped", "later", "deferred", "reopened")


def flow_outcome_code(summary: str) -> str | None:
    hits = [(len(p), c) for p, c in FLOW_OUTCOMES if summary.startswith(p)]
    return max(hits)[1] if hits else None


U = {"type": "uuid"}
T = {"type": "timestamp", "optional": True}


# The one checked list of fact kinds: name -> writers, plan, repo, key, timed, version, session, requires, forms. A recorded permission is never a grant.
# label and history serve only the note-record.py status block, which prints no flow-outcome, merge-permission-recorded or workflow-run label.
KINDS: dict = {
    "reviewed-by-user": {"label": "Commits the user reviewed", "history": "union", "writers": ["person"], "plan": "required", "repo": "optional", "key": [], "timed": False, "version": 1,
                         "forms": {1: {"shas": {"type": "sha40 list"}}}},
    "validation-step-accepted": {"label": "Accepted validation step", "writers": ["person"], "plan": "required", "repo": "empty", "key": ["step"], "timed": False, "version": 1,
                                 "forms": {1: {"step": {"type": "text"}, "reason": {"type": "text"}}}},
    "execute-cap-raised": {"label": "Raised execute cap", "writers": ["person"], "plan": "required", "repo": "empty", "key": [], "timed": False, "version": 1,
                           "forms": {1: {"reason": {"type": "text"}}}},
    "resume-from-journal": {"label": "Journal resume asked", "writers": ["person"], "plan": "required", "repo": "empty", "key": ["run_id"], "timed": False, "version": 1,
                            "forms": {1: {"run_id": {"type": "token"}, "from_stage": {"type": "token", "optional": True}}}},
    "merge-permission-recorded": {"label": "Merge permission on record", "writers": ["script"], "plan": "required", "repo": "empty", "key": ["worker"], "timed": False, "version": 1,
                                  "session": "required", "forms": {1: {"worker": {"type": "worker name"}, "ceiling": {"type": "text"}}}},
    "plan-closed": {"label": "Plan closed", "writers": ["script"], "plan": "required", "repo": "empty", "key": [], "timed": False, "version": 1,
                    "forms": {1: {}}},
    "flow-outcome": {"label": "Flow outcome", "writers": ["script"], "plan": "required", "repo": "empty", "key": [], "timed": False, "version": 1,
                     "forms": {1: {"code": {"type": "one of", "values": [c for _, c in FLOW_OUTCOMES]}, "run_id": {"type": "token", "optional": True}}}},
    "ship-commit": {"label": "Shipped commit", "writers": ["script"], "plan": "required", "repo": "required", "key": ["name"], "timed": False, "version": 1,
                    "forms": {1: {"name": {"type": "text"}, "sha": {"type": "commit sha"}}}},
    "ship-post-merge-state": {"label": "Pipeline after merge", "writers": ["script"], "plan": "required", "repo": "required", "key": ["sha", "name"], "timed": False, "version": 1,
                              "forms": {1: {"sha": {"type": "commit sha"}, "name": {"type": "text"},
                                            "state": {"type": "one of", "values": list(POST_MERGE_STATES)}}}},
    # Worker kinds: no guard reads them. The ship spawn reads the lead's chain and the worker entries only to narrow which seat-worktree facts it accepts. writers is a label the caller declares, and worker-entry's person
    # writer is for the user's own adopt, which worker-records.py holds to event adopted.
    "worker-entry": {"writers": ["script", "person"], "plan": "empty", "repo": "empty", "key": ["worker_session"], "timed": False, "version": 1,
                     "session": "uuid", "withdraw": "never", "forms": {1: {"worker_session": U, "name": {"type": "worker session name"},
                                                      "type": {"type": "one of", "values": ["investigate", "plan", "execute", "ship", "build"]},
                                                      "plan": {"type": "plan name or -"}, "lead_session": U, "spawned_by": U,
                                                      "event": {"type": "one of", "values": list(WORKER_EVENTS)}, "cwd": {"type": "text"},
                                                      "from_session": {"type": "uuid", "optional": True}}}},
    "lead-succession": {"writers": ["hook", "script"], "plan": "empty", "repo": "empty", "key": ["session"], "timed": False, "version": 1,
                        "session": "uuid", "withdraw": "never", "forms": {1: {"session": U, "previous": U}}},
    "message-sent": {"writers": ["hook", "script"], "plan": "empty", "repo": "empty", "key": ["worker_session", "message_id"], "timed": False,
                     "version": 1, "session": "uuid", "withdraw": "never",
                     "forms": {1: {"worker_session": U, "message_id": U, "lead_session": U, "sent_at": {"type": "timestamp"},
                                   "result": {"type": "one of", "values": ["sent", "failed"]},
                                   "via": {"type": "one of", "values": ["send", "resume", "observed"]}}}},
    "message-receipt": {"writers": ["script"], "plan": "empty", "repo": "empty", "key": ["worker_session", "message_id"], "timed": False,
                        "version": 1, "session": "uuid", "withdraw": "never",
                        "forms": {1: {"worker_session": U, "message_id": U, "received_at": {"type": "timestamp"},
                                      "shape": {"type": "one of", "values": ["user-origin", "queued-attachment", "resume-user"]}}}},
    # A worker-watch-state fact is written only when one of its fields changes on a watch event, and it holds no transcript read position.
    "worker-watch-state": {"writers": ["script"], "plan": "empty", "repo": "empty", "key": ["lead_session", "worker_session"], "timed": False,
                           "version": 1, "session": "uuid", "withdraw": "never",
                           "forms": {1: {"lead_session": U, "worker_session": U, "sig": {"type": "text"}, "since": {"type": "timestamp"},
                                         "pushed_at": T, "reset": {"type": "token", "optional": True}, "unread_through": T, "shape_at": T}}},
    "lead-watch-state": {"writers": ["hook", "script"], "plan": "empty", "repo": "empty", "key": ["lead_session"], "timed": False, "version": 1,
                         "session": "uuid", "withdraw": "never", "forms": {1: {"lead_session": U, "unowned": {"type": "uuid list", "optional": True},
                                                          "self_reset": {"type": "token", "optional": True}, "succession_checked": T}}},
    # A ruling settles one held finding for execute-flow section 8 and is never a permission. finding is the runner's <file>: <title> key.
    # Under run_id ship-thread, finding is thread:<repo name>:<id>, one review thread the ship runner may fix on the ruling's direction.
    "run-ruling": {"label": "Ruling on a held finding", "writers": ["script", "person"], "plan": "required", "repo": "empty", "key": ["run_id", "finding"],
                   "timed": False, "version": 1, "session": "env",
                   "requires": {"outcome": {"for-the-pr": ["direction"]}},
                   "forms": {1: {"run_id": {"type": "token"}, "finding": {"type": "text"},
                                 "outcome": {"type": "one of", "values": ["did-not-matter", "intentional", "for-the-pr"]},
                                 "reason": {"type": "text"}, "direction": {"type": "text", "optional": True}}}},
    # repo holds the main checkout of the worktree's repo, so the latest view keeps one fact per plan and main checkout.
    "seat-worktree": {"label": "Plan worktree", "writers": ["script"], "plan": "required", "repo": "required", "key": [], "timed": False, "version": 1,
                      "session": "env", "forms": {1: {"worktree": {"type": "text"}}}},
    # A module checkout nested in a plan worktree: repo is the project's main checkout, within the top-level worktree that holds path.
    "module-checkout": {"label": "Plan module checkout", "writers": ["script"], "plan": "required", "repo": "required", "key": ["package"],
                        "timed": False, "version": 1, "session": "env",
                        "forms": {1: {"package": {"type": "text"}, "path": {"type": "text"}, "branch": {"type": "text"}, "within": {"type": "text"}}}},
    # The latest workflow run of one family for a plan. Only run-files.py record writes it, and a fresh launch withdraws it first.
    "workflow-run": {"writers": ["script"], "plan": "required", "repo": "empty", "key": ["family"], "timed": False, "version": 1,
                     "session": "env", "label": "Workflow run",
                     "forms": {1: {"family": {"type": "one of", "values": ["execute", "seat", "plan-flow"]},
                                   "run_id": {"type": "token"}, "script": {"type": "text"},
                                   "note_sha": {"type": "token", "optional": True}, "script_sha": {"type": "token", "optional": True}}}},
    # A skipped step's text holds the user's words or e2e: skip, and a reopened step carries no text.
    "direct-step": {"label": "Straight to execute step", "writers": ["script"], "plan": "required", "repo": "empty", "key": ["step"],
                    "timed": False, "version": 1, "session": "env", "withdraw": "never",
                    "requires": {"state": {"done": ["text"], "skipped": ["text"], "later": ["text"]}},
                    "forms": {1: {"step": {"type": "one of", "values": list(DIRECT_STEPS)},
                                  "state": {"type": "one of", "values": list(DIRECT_STATES)},
                                  "text": {"type": "text", "optional": True}}}},
    "direct-changed-path": {"label": "Straight to execute changed file", "writers": ["script"], "plan": "required", "repo": "empty", "key": ["path"],
                            "timed": False, "version": 1, "session": "env", "withdraw": "never",
                            "forms": {1: {"path": {"type": "text"}}}},
}


class Outcome(Exception):
    def __init__(self, code, detail=""):
        super().__init__(detail)
        self.code = code
        self.detail = detail


class Refused(Outcome):
    pass


class Busy(Outcome):
    def __init__(self, detail=""):
        super().__init__("BUSY", detail)


class NeedsSetup(Outcome):
    def __init__(self, detail=""):
        super().__init__("NEEDS_SETUP", detail)


def is_busy(e):
    msg = str(e).lower()
    return isinstance(e, sqlite3.OperationalError) and ("locked" in msg or "busy" in msg)


def version_tuple(text):
    if not re.match(r"[0-9]+(\.[0-9]+)*\Z", text):
        raise Outcome("USAGE", "version %s is not dotted numbers" % text)
    return tuple(int(x) for x in text.split("."))


def dotted(v):
    return ".".join(str(x) for x in v)


def gate(versions=None):
    if versions is None:
        if sqlite3 is None:
            raise Outcome("ENV", "python has no sqlite3 module: " + SQLITE_IMPORT_ERROR)
        py, sq = tuple(sys.version_info[:3]), tuple(sqlite3.sqlite_version_info)
    else:
        py, sq = version_tuple(versions[0]), version_tuple(versions[1])
    if py < MIN_PYTHON:
        raise Outcome("ENV_OLD", "python %s below floor %s" % (dotted(py), dotted(MIN_PYTHON)))
    if sq < MIN_SQLITE:
        raise Outcome("ENV_OLD", "sqlite %s below floor %s, install a Python linked against a newer SQLite" % (dotted(sq), dotted(MIN_SQLITE)))
    return "python %s sqlite %s" % (dotted(py), dotted(sq))


def now_ts():
    return datetime.datetime.now(datetime.timezone.utc).strftime(TS_FORM)


def test_seams_on():
    return bool(os.environ.get("TOOLKIT_STATE_DIR"))


def config_dir() -> Path:
    return Path(os.path.abspath(os.path.expanduser(os.environ.get("CLAUDE_CONFIG_DIR") or "~/.claude")))


def projects_dir() -> str:
    return os.environ.get("TOOLKIT_PROJECTS_DIR") or str(config_dir() / "projects")


def state_dir() -> Path:
    if os.environ.get("TOOLKIT_STATE_DIR"):
        return Path(os.path.abspath(os.path.expanduser(os.environ["TOOLKIT_STATE_DIR"])))
    return config_dir() / "toolkit"


def state_path() -> Path:
    return state_dir() / STATE_FILE


PLAN_FOLDER = "Projects"  # the plan folders sit under <notes root>/Projects


def vault_config() -> dict | None:
    # The parsed vault config that hooks/lib/vault-config.sh finds, or None when no config file exists. ENV on a parse failure.
    lib = str(PLUGIN / "hooks" / "lib" / "vault-config.sh")
    found = subprocess.run(["bash", "-c", '. "$1" || exit 2; vault_config_file', "bash", lib], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
    path = found.stdout.strip()
    if found.returncode not in (0, 1):
        raise Outcome("ENV", "cannot read the vault config through %s: exit %d" % (lib, found.returncode))
    if found.returncode != 0 or not path:
        return None
    try:
        with open(path, encoding="utf-8") as f:
            cfg = json.load(f)
    except (OSError, ValueError) as e:
        raise Outcome("ENV", "cannot parse vault config %s: %s" % (path, e))
    if not isinstance(cfg, dict):
        raise Outcome("ENV", "cannot parse vault config %s: not a JSON object" % path)
    cfg["_path"] = path
    return cfg


def vault_root() -> Path | None:
    cfg = vault_config()
    if cfg is None:
        return None
    vault = cfg.get("vault_path")
    if not isinstance(vault, str) or not vault:
        raise Outcome("ENV", "vault config %s has no vault_path string" % cfg["_path"])
    return Path(os.path.expanduser(vault))


def slug_re():
    spec = importlib.util.spec_from_file_location("toolkit_validate_plan", str(HERE / "validate-plan.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.SLUG_RE


def load_kinds() -> dict:
    kinds = dict(KINDS)
    extra = os.environ.get("TOOLKIT_STATE_TEST_KINDS")
    if not extra or not test_seams_on():
        return kinds
    try:
        with open(extra, encoding="utf-8") as f:
            loaded = json.load(f)
        for name, spec in loaded.items():
            if not name.startswith("test-"):
                raise Refused("REFUSED_KIND", "%s in TOOLKIT_STATE_TEST_KINDS does not start with test-" % name)
            spec = dict(spec)
            spec["forms"] = {int(v): form for v, form in spec["forms"].items()}
            kinds[name] = spec
    except (OSError, ValueError, AttributeError, KeyError, TypeError) as e:
        raise Outcome("ENV", "cannot load TOOLKIT_STATE_TEST_KINDS %s: %s" % (extra, e))
    return kinds


def key_fields(spec):
    return (["run_id"] if spec.get("timed") else []) + list(spec.get("key", []))


def make_key(spec, values):
    return json.dumps([values[f] for f in key_fields(spec)], separators=(",", ":"))


def user_version(conn):
    return conn.execute("PRAGMA user_version").fetchone()[0]


def rollback(conn):
    if conn.in_transaction:
        conn.execute("ROLLBACK")


def take_lock(busy_ms, exclusive=False):
    """An fd holding a shared or exclusive flock on the lock file beside the state file, or None when a read-only folder holds none."""
    p = state_dir() / LOCK_FILE
    try:
        fd = os.open(str(p), os.O_RDWR | os.O_CREAT, 0o600)
    except OSError as e:
        if exclusive or not isinstance(e, PermissionError) and e.errno != errno.EROFS:
            raise
        try:
            fd = os.open(str(p), os.O_RDONLY)
        except OSError:
            return None
    op = (fcntl.LOCK_EX if exclusive else fcntl.LOCK_SH) | fcntl.LOCK_NB
    deadline = time.monotonic() + busy_ms / 1000
    while True:
        try:
            fcntl.flock(fd, op)
            return fd
        except BlockingIOError:
            if time.monotonic() >= deadline:
                os.close(fd)
                raise Busy("another state command holds %s" % p)
            time.sleep(WAL_RETRY_S)


if sqlite3 is not None:
    class LockedConnection(sqlite3.Connection):
        lock_fd = None

        def close(self):
            try:
                super().close()
            finally:
                if self.lock_fd is not None:
                    os.close(self.lock_fd)
                    self.lock_fd = None


def connect(path, busy_ms, lock=True, create=False):
    """A connection to the state file, or None when create is off and no file is there once the lock is held."""
    fd = take_lock(busy_ms) if lock else None
    if not create and not path.is_file():
        if fd is not None:
            os.close(fd)
        return None
    try:
        target, uri = (str(path), False) if create else (path.as_uri() + "?mode=rw", True)
        conn = sqlite3.connect(target, timeout=busy_ms / 1000, isolation_level=None, factory=LockedConnection, uri=uri)
    except BaseException:
        if fd is not None:
            os.close(fd)
        raise
    conn.lock_fd = fd
    try:
        conn.execute("PRAGMA busy_timeout=%d" % int(busy_ms))
    except BaseException:
        conn.close()
        raise
    return conn


def open_db(write, busy_ms):
    path = state_path()
    if not write:
        return connect(path, busy_ms) if path.is_file() else None
    os.makedirs(str(path.parent), mode=0o700, exist_ok=True)
    os.close(os.open(str(path), os.O_CREAT | os.O_RDWR, 0o600))
    conn = connect(path, busy_ms, create=True)
    set_wal(conn, busy_ms)
    migrate(conn)
    return conn


def set_wal(conn, busy_ms):
    # SQLite skips its busy handler when a new file's switch to WAL could deadlock, so the switch retries on its own clock.
    deadline = time.monotonic() + busy_ms / 1000
    while True:
        try:
            mode = conn.execute("PRAGMA journal_mode=WAL").fetchone()[0]
            break
        except sqlite3.OperationalError as e:
            if not is_busy(e):
                raise Outcome("ENV", "journal mode switch: %s: %s" % (type(e).__name__, e))
            if time.monotonic() >= deadline:
                raise Busy("journal mode switch: %s" % e)
            time.sleep(WAL_RETRY_S)
    if str(mode).lower() != "wal":
        raise Outcome("ENV", "journal mode is %s, not wal" % mode)


def check_pages(conn, path):
    # The header alone reads on a file whose later pages are corrupt, so the check reads every page as a write would.
    checked = conn.execute("PRAGMA quick_check(1)").fetchone()[0]
    if checked != "ok":
        raise NeedsSetup("state file %s cannot be read: %s" % (path, checked))


def upgrade_backup(conn, from_v):
    folder = state_dir()
    final = folder / ("state-before-v%d.db" % SCHEMA_VERSION)
    tmp = folder / ("state-before-v%d.db.%d.tmp" % (SCHEMA_VERSION, os.getpid()))
    try:
        os.close(os.open(str(tmp), os.O_CREAT | os.O_RDWR | os.O_TRUNC, 0o600))
        src = sqlite3.connect("file:%s?mode=ro" % state_path().as_uri()[len("file://"):], uri=True)
        try:
            dst = sqlite3.connect(str(tmp), isolation_level=None)
            try:
                src.backup(dst)
                dst.execute("PRAGMA journal_mode=DELETE")
            finally:
                dst.close()
        finally:
            src.close()
        try:
            os.link(str(tmp), str(final))
        except FileExistsError:
            pass
    except (sqlite3.Error, OSError) as e:
        if isinstance(e, sqlite3.Error) and is_busy(e):
            raise Busy("backup before v%d: %s" % (SCHEMA_VERSION, e))
        raise NeedsSetup("backup of layout %d before v%d: %s: %s" % (from_v, SCHEMA_VERSION, type(e).__name__, e))
    finally:
        if tmp.exists():
            tmp.unlink()


def migrate(conn):
    if user_version(conn) == SCHEMA_VERSION:
        return
    step = 0
    conn.execute("BEGIN IMMEDIATE")
    try:
        have = user_version(conn)
        if have > SCHEMA_VERSION:
            raise Outcome("SCHEMA_NEWER", "file %d this copy %d" % (have, SCHEMA_VERSION))
        if 0 < have < SCHEMA_VERSION:
            check_pages(conn, state_path())
            upgrade_backup(conn, have)
        for step in range(have + 1, SCHEMA_VERSION + 1):
            for statement in MIGRATIONS[step - 1][0]:
                conn.execute(statement)
            conn.execute("PRAGMA user_version=%d" % step)
        conn.execute("COMMIT")
    except sqlite3.Error as e:
        rollback(conn)
        if is_busy(e):
            raise Busy("upgrade step %d: %s" % (step, e))
        raise NeedsSetup("upgrade step %d: %s: %s" % (step, type(e).__name__, e))
    except BaseException:
        rollback(conn)
        raise


def downgrade(conn, target):
    step = 0
    conn.execute("BEGIN IMMEDIATE")
    try:
        have = user_version(conn)
        if have > SCHEMA_VERSION:
            raise Outcome("SCHEMA_NEWER", "file %d this copy %d" % (have, SCHEMA_VERSION))
        if target >= have:
            raise Refused("REFUSED_TARGET", "downgrade target %d is not below layout %d" % (target, have))
        for step in range(have, target, -1):
            for statement in MIGRATIONS[step - 1][1]:
                conn.execute(statement)
            conn.execute("PRAGMA user_version=%d" % (step - 1))
        conn.execute("COMMIT")
    except sqlite3.Error as e:
        rollback(conn)
        if is_busy(e):
            raise Busy("downgrade step %d: %s" % (step, e))
        raise NeedsSetup("downgrade step %d: %s: %s" % (step, type(e).__name__, e))
    except BaseException:
        rollback(conn)
        raise
    return have


def type_ok(kind_type, v, values=()):
    if kind_type == "commit sha":
        return isinstance(v, str) and bool(COMMIT_SHA_RE.fullmatch(v))
    if kind_type == "one of":
        return isinstance(v, str) and v in values
    if kind_type == "token":
        return isinstance(v, str) and bool(TOKEN_RE.match(v))
    if kind_type == "text":
        return isinstance(v, str) and v.strip() != "" and "\n" not in v and "\r" not in v
    if kind_type == "timestamp":
        if not isinstance(v, str):
            return False
        try:
            return datetime.datetime.strptime(v, TS_FORM).strftime(TS_FORM) == v
        except ValueError:
            return False
    if kind_type == "sha40 list":
        return isinstance(v, list) and len(v) > 0 and all(isinstance(s, str) and SHA40_RE.match(s) for s in v)
    if kind_type == "worker name":
        return isinstance(v, str) and bool(WORKER_RE.match(v))
    if kind_type == "uuid":
        return isinstance(v, str) and bool(UUID_RE.match(v))
    if kind_type == "uuid list":
        return isinstance(v, list) and len(v) > 0 and len(set(map(str, v))) == len(v) and all(type_ok("uuid", u) for u in v)
    if kind_type == "plan name or -":
        return isinstance(v, str) and (v == "-" or bool(slug_re().match(v)))
    if kind_type == "worker session name":
        return isinstance(v, str) and bool(WORKER_SESSION_RE.match(v))
    return False


def kind_form(spec):
    form = dict(TIMED_FIELDS) if spec.get("timed") else {}
    form.update(spec["forms"][spec["version"]])
    return form


def expected(kind, spec):
    form = kind_form(spec)
    shown = ", ".join('"%s": "<%s>"%s' % (f, "one of: " + "|".join(d["values"]) if d["type"] == "one of" else d["type"],
                                          " optional" if d.get("optional") else "") for f, d in form.items())
    needs = "".join(" %s %s requires %s" % (f, v, ", ".join(n)) for f, by in spec.get("requires", {}).items() for v, n in by.items())
    return '%s expects {%s}%s plan %s repo %s' % (kind, shown, needs, spec["plan"], spec["repo"])


def check_scope(kind, plan, repo):
    spec = load_kinds().get(kind)
    if spec is None:
        raise Refused("REFUSED_KIND", "%s is not a known kind" % kind)
    refuse = Refused("REFUSED_VALUE", expected(kind, spec))
    if not isinstance(plan, str) or (spec["plan"] == "required") != bool(plan) or (plan and not slug_re().match(plan)):
        raise refuse
    if (spec["repo"] == "required" and not repo) or (spec["repo"] == "empty" and repo):
        raise refuse
    return spec


def check_fact(kind, plan, repo, value):
    spec = check_scope(kind, plan, repo)
    refuse = Refused("REFUSED_VALUE", expected(kind, spec))
    if not isinstance(value, dict):
        raise refuse
    form = kind_form(spec)
    if any(f not in form for f in value):
        raise refuse
    for f, d in form.items():
        if f not in value:
            if not d.get("optional"):
                raise refuse
            continue
        if spec.get("timed") and f == "ended_at" and value[f] is None:
            continue
        if not type_ok(d["type"], value[f], d.get("values", ())):
            raise refuse
    if spec.get("timed") and value["ended_at"] is not None and value["ended_at"] < value["started_at"]:
        raise refuse
    for f, by in spec.get("requires", {}).items():
        if isinstance(value.get(f), str) and any(n not in value for n in by.get(value[f], [])):
            raise refuse
    return spec


# A RECORD_ONLY kind has one in-process writer and refuses a command-line put. Only a kind a guard reads also needs that writer to prompt.
RECORD_ONLY = {"seat-worktree": ("worktree-fact.py record", "which asks the user"),
               "module-checkout": ("worktree-fact.py record --module", "which asks the user"),
               "workflow-run": ("run-files.py record", "which a flow runs at each workflow launch"),
               "direct-step": ("direct-steps.py put", "which a straight to execute session runs for each step and changed file"),
               "direct-changed-path": ("direct-steps.py put", "which a straight to execute session runs for each step and changed file")}


def put(facts, writer, session, busy_ms, cli=False):
    rows = []
    for fact in facts:
        repo = fact.get("repo") or ""
        spec = check_fact(fact["kind"], fact["plan"], repo, fact["value"])
        if writer not in spec["writers"]:
            raise Refused("REFUSED_WRITER", "%s takes writer %s" % (fact["kind"], " or ".join(spec["writers"])))
        fact_session = fact.get("session", session) or ""
        if spec.get("session") == "env":
            fact_session = env_session(fact["kind"], fact_session)
        if spec.get("session") == "required" and not fact_session:
            raise Refused("REFUSED_VALUE", "%s expects --session with the writing session id" % fact["kind"])
        if spec.get("session") == "uuid" and not type_ok("uuid", fact_session):
            raise Refused("REFUSED_VALUE", "%s expects --session with the writing session's full id" % fact["kind"])
        check_session(fact_session)
        if cli and fact["kind"] in RECORD_ONLY:
            raise Refused("REFUSED_WRITER", "%s is written only by %s, %s" % ((fact["kind"],) + RECORD_ONLY[fact["kind"]]))
        rows.append((fact["plan"], repo, fact["value"]["run_id"] if spec.get("timed") else "", fact["kind"], spec["version"],
                     make_key(spec, fact["value"]), json.dumps(fact["value"], separators=(",", ":")), writer, fact_session, 0))
    return insert(rows, busy_ms)


def withdraw(plan, kind, keys, repo, reason, writer, session, busy_ms):
    spec = check_scope(kind, plan, repo)
    if spec.get("withdraw") == "never":
        raise Refused("REFUSED_WRITER", "%s is never withdrawn, a new fact records each change" % kind)
    if writer not in spec["writers"]:
        raise Refused("REFUSED_WRITER", "%s takes writer %s" % (kind, " or ".join(spec["writers"])))
    fields = key_fields(spec)
    if len(keys) != len(fields):
        raise Refused("REFUSED_VALUE", "%s takes one --key per key field: %s" % (kind, ", ".join(fields) or "none"))
    if not type_ok("text", reason):
        raise Refused("REFUSED_VALUE", "--reason must be one non-empty line")
    if spec.get("session") == "env":
        session = env_session(kind, session)
    if spec.get("session") == "required" and not session:
        raise Refused("REFUSED_VALUE", "%s expects --session with the writing session id" % kind)
    if spec.get("session") == "uuid" and not type_ok("uuid", session):
        raise Refused("REFUSED_VALUE", "%s expects --session with the writing session's full id" % kind)
    check_session(session)
    if spec.get("timed") and not type_ok("token", keys[0]):
        raise Refused("REFUSED_VALUE", "%s takes a run id token as its first --key" % kind)
    key = json.dumps(list(keys), separators=(",", ":"))
    no_fact = Refused("REFUSED_VALUE", "%s %s has no latest fact to withdraw" % (kind, key))

    def check_live(conn):
        args = (plan, repo, kind, key)
        stored = conn.execute("SELECT MAX(kind_version) FROM facts WHERE plan = ? AND repo = ? AND kind = ? AND key = ?", args).fetchone()[0] or 0
        if stored > spec["version"]:
            raise Refused("REFUSED_KIND", "%s %s holds kind version %d, this copy knows %d" % (kind, key, stored, spec["version"]))
        if conn.execute("SELECT 1 FROM latest WHERE plan = ? AND repo = ? AND kind = ? AND key = ? LIMIT 1", args).fetchone() is None:
            raise no_fact

    conn = open_db(False, busy_ms)
    if conn is None:
        raise no_fact
    try:
        have = user_version(conn)
        # A refusal on an older layout comes before the upgrade the write would run, and the write checks again under its lock.
        if have == 0:
            raise no_fact
        if have < SCHEMA_VERSION:
            check_live(conn)
    finally:
        conn.close()
    return insert([(plan, repo, keys[0] if spec.get("timed") else "", kind, spec["version"], key,
                    json.dumps({"reason": reason}, separators=(",", ":")), writer, session, 1)], busy_ms, check_live)


def env_session(kind, given):
    sid = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    if not sid:
        raise Refused("REFUSED_WRITER", "%s needs CLAUDE_CODE_SESSION_ID" % kind)
    if given and given != sid:
        raise Refused("REFUSED_WRITER", "%s session %s differs from CLAUDE_CODE_SESSION_ID" % (kind, given))
    return sid


def check_session(session):
    if session and not type_ok("token", session):
        raise Refused("REFUSED_VALUE", "the session id must be a token")


def scratchpad_path(pad) -> str:
    """Returns the absolute path of the calling session's scratchpad, or raises ValueError naming why pad is not it."""
    path = os.path.abspath(pad.rstrip("/") or pad)
    sid = os.path.basename(os.path.dirname(path))
    if os.path.basename(path) != "scratchpad" or not UUID_RE.match(sid) or os.path.islink(path):
        raise ValueError("--scratchpad must be a folder named scratchpad, not a link, inside a folder named for a full session id")
    env_sid = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    if env_sid and env_sid != sid:
        raise ValueError("--scratchpad is not the calling session's own scratchpad")
    return path


def insert(rows, busy_ms, check=None):
    conn = open_db(True, busy_ms)
    try:
        txn, at = uuid.uuid4().hex, now_ts()
        conn.execute("BEGIN IMMEDIATE")
        try:
            if check is not None:
                check(conn)
            for r in rows:
                conn.execute("INSERT INTO facts (at, plan, repo, run, kind, kind_version, key, value, writer, session, withdrawn, txn) "
                             "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", (at,) + r + (txn,))
            conn.execute("COMMIT")
        except BaseException:
            rollback(conn)
            raise
    finally:
        conn.close()
    return len(rows)


def get(filters, history):
    kinds = load_kinds()
    kind = filters.get("kind")
    if kind is not None and kind not in kinds:
        raise Refused("REFUSED_KIND", "%s is not a known kind" % kind)
    conn = open_db(False, BUSY_MS)
    if conn is None:
        return [], 0
    try:
        if user_version(conn) == 0:
            return [], 0
        where, args = [], []
        for column in ("plan", "kind", "repo", "session", "run"):
            if filters.get(column) is not None:
                where.append("%s = ?" % column)
                args.append(filters[column])
        if filters.get("key") is not None:
            where.append("key = ?")
            args.append(json.dumps(list(filters["key"]), separators=(",", ":")))
        sql = "SELECT %s FROM %s" % (", ".join(RECORD_FIELDS), "facts" if history else "latest")
        if where:
            sql += " WHERE " + " AND ".join(where)
        sql += " ORDER BY id"
        rows = conn.execute(sql, args).fetchall()
        if history and filters.get("run") is not None:
            cut = {tuple(r[:4]): r[4] for r in conn.execute("SELECT plan, repo, kind, key, MAX(id) FROM facts WHERE run = ? AND withdrawn = 1"
                                                           " GROUP BY plan, repo, kind, key", (filters["run"],))}
            rows = [r for r in rows if r[0] > cut.get((r[2], r[3], r[5], r[7]), 0)]
    finally:
        conn.close()
    records, skipped = [], 0
    for row in rows:
        rec = dict(zip(RECORD_FIELDS, row))
        spec = kinds.get(rec["kind"])
        accept = filters.get("accept") or ([spec["version"]] if spec else [])
        if spec is None or rec["kind_version"] > spec["version"] or rec["kind_version"] not in accept:
            skipped += 1
            continue
        records.append(rec)
    if filters.get("run") is not None:
        for rec in records:
            rec["duration"] = duration(rec["value"])
        records.sort(key=lambda r: (started_at(r["value"]), r["id"]))
    if history and filters.get("limit") is not None:
        records = records[-filters["limit"]:]
    return records, skipped


def started_at(value):
    v = json.loads(value)
    return v.get("started_at") or ""


def duration(value):
    v = json.loads(value)
    if not v.get("started_at") or not v.get("ended_at"):
        return None
    span = datetime.datetime.strptime(v["ended_at"], TS_FORM) - datetime.datetime.strptime(v["started_at"], TS_FORM)
    return int(span.total_seconds())


def one_line(text):
    return " ".join(str(text).split())


def finish(code, detail, fmt, records=None):
    detail = one_line(detail)
    if fmt == "json":
        out = {"outcome": code, "exit": OUTCOMES[code], "detail": detail}
        if records is not None:
            out["records"] = records
        print(json.dumps(out, separators=(",", ":")))
    else:
        print(code + (" " + detail if detail else ""))
        for rec in records or []:
            print("\t".join("" if rec[f] is None else str(rec[f]).replace("\t", "\\t").replace("\n", "\\n").replace("\r", "\\r") for f in rec))
    sys.exit(OUTCOMES[code])


def file_stamp() -> str:
    if test_seams_on() and os.environ.get("TOOLKIT_STATE_TEST_STAMP"):
        return os.environ["TOOLKIT_STATE_TEST_STAMP"]
    return datetime.datetime.now(datetime.timezone.utc).strftime(STAMP_FORM)


def set_aside(busy_ms):
    path = state_path()
    if not path.is_file():
        return "no state file"
    fd = take_lock(busy_ms, exclusive=True)
    try:
        if not path.is_file():
            return "no state file"
        conn = connect(path, busy_ms, lock=False, create=True)
        try:
            conn.execute("BEGIN IMMEDIATE")
            conn.execute("ROLLBACK")
        except sqlite3.DatabaseError as e:
            if is_busy(e):
                raise Busy("set-aside: %s" % e)
            if type(e) is not sqlite3.DatabaseError or not any(m in str(e) for m in ("file is not a database", "malformed")):
                raise
        finally:
            conn.close()
        kept = path.parent / ("state-broken-%s.db" % file_stamp())
        pairs = [(path, kept)] + [(Path(str(path) + s), Path(str(kept) + s)) for s in ("-wal", "-shm") if Path(str(path) + s).exists()]
        for _, dst in pairs:
            if dst.exists():
                raise Refused("REFUSED_TARGET", "%s already exists" % dst)
        for src, dst in pairs:
            os.rename(str(src), str(dst))
        return str(kept)
    finally:
        os.close(fd)


def inside(path, folder):
    return path == folder or path.startswith(folder.rstrip(os.sep) + os.sep)


def check_location():
    vault = vault_root()
    if vault is not None and inside(os.path.realpath(str(state_dir())), os.path.realpath(str(vault))):
        raise Refused("REFUSED_LOCATION", "state folder %s is inside the vault %s" % (state_dir(), vault))


GIT_READ_SECONDS = 20  # every state.py git read, so a hung git never blocks a caller


def git_out(*args):
    seam = os.environ.get("TOOLKIT_STATE_GIT_SECONDS", "") if test_seams_on() else ""
    secs = int(seam) if re.fullmatch(r"[0-9]{1,6}", seam) and int(seam) > 0 else GIT_READ_SECONDS
    try:
        found = subprocess.run(["git"] + list(args), stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, universal_newlines=True, timeout=secs)
    except subprocess.TimeoutExpired:
        raise Refused("READ_FAILED", "git %s passed its %d second bound" % (" ".join(args), secs))
    return found.stdout.strip() if found.returncode == 0 else ""


# A submodule names its checkout in core.worktree, and a git dir not called .git sits apart from the checkout git reports as the top.
@functools.lru_cache(maxsize=None)
def main_checkout(path):
    path = os.path.expanduser(path)
    common = git_out("-C", path, "rev-parse", "--path-format=absolute", "--git-common-dir")
    if not common:
        raise Refused("REFUSED_VALUE", "--repo %s is not inside a git checkout" % path)
    tree = git_out("--git-dir=" + common, "config", "--get", "core.worktree")
    if tree:
        return os.path.realpath(os.path.join(common, tree))
    if os.path.basename(os.path.realpath(common)) == ".git":
        return os.path.dirname(os.path.realpath(common))
    top = git_out("-C", path, "rev-parse", "--show-toplevel")
    if not top:
        raise Refused("REFUSED_VALUE", "--repo %s has no checkout git can name" % path)
    return os.path.realpath(top)


def plan_arg(plan):
    return "" if plan == "-" else plan


def repo_arg(repo):
    return main_checkout(repo) if repo else ""


def parse_value(text):
    try:
        return json.loads(text)
    except ValueError:
        return None


def writer_of(args):
    if not args.by_user:
        return args.writer, args.session or ""
    sid = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    if not sid:
        raise Refused("REFUSED_WRITER", "--by-user needs CLAUDE_CODE_SESSION_ID")
    if args.session and args.session != sid:
        raise Refused("REFUSED_WRITER", "--session %s differs from the stamped session" % args.session)
    return "person", sid


def stdin_facts(writer, session, text):
    facts = []
    for n, line in enumerate(text.splitlines(), 1):
        if not line.strip():
            continue
        fact = parse_value(line)
        shape = Refused("REFUSED_VALUE", "stdin line %d expects {plan, kind, value, repo?, session?} with string plan, kind, repo and session" % n)
        if not isinstance(fact, dict) or not {"plan", "kind", "value"} <= set(fact) or not set(fact) <= {"plan", "kind", "value", "repo", "session"}:
            raise shape
        if not isinstance(fact["kind"], str) or not isinstance(fact.get("repo") or "", str) or not isinstance(fact.get("session", ""), str):
            raise shape
        if writer == "person" and fact.get("session", session) != session:
            raise Refused("REFUSED_WRITER", "stdin line %d session differs from the stamped session" % n)
        fact["plan"] = plan_arg(fact["plan"])
        fact["repo"] = repo_arg(fact.get("repo"))
        facts.append(fact)
    if not facts:
        raise Refused("REFUSED_VALUE", "stdin holds no facts")
    return facts


def key_filter(kind, keys):
    spec = load_kinds().get(kind)
    if spec is None:
        raise Refused("REFUSED_KIND", "%s is not a known kind" % kind)
    fields = key_fields(spec)
    if len(keys) != len(fields):
        raise Refused("REFUSED_VALUE", "%s takes one --key per key field: %s" % (kind, ", ".join(fields) or "none"))
    return keys


def where():
    path = state_path()
    if not path.is_file():
        return "%s layout none" % path
    conn = connect(path, BUSY_MS)
    if conn is None:
        return "%s layout none" % path
    try:
        have = user_version(conn)
        check_pages(conn, path)
    finally:
        conn.close()
    return "%s layout %d%s" % (path, have, " upgrade pending" if have < SCHEMA_VERSION else " newer than this copy" if have > SCHEMA_VERSION else "")


def backup(to):
    target = Path(os.path.expanduser(to))
    if inside(os.path.realpath(str(target)), os.path.realpath(str(state_dir()))):
        raise Refused("REFUSED_TARGET", "%s is inside the state folder" % target)
    if not target.is_dir():
        raise Refused("REFUSED_TARGET", "%s is not a folder" % target)
    if not state_path().is_file():
        return "no state file"
    dest = target / ("state-%s.db" % file_stamp())
    src = connect(state_path(), BUSY_MS)
    if src is None:
        return "no state file"
    try:
        check_pages(src, state_path())
        try:
            os.close(os.open(str(dest), os.O_CREAT | os.O_EXCL | os.O_RDWR, 0o600))
        except FileExistsError:
            raise Refused("REFUSED_TARGET", "%s already exists" % dest)
        try:
            dst = sqlite3.connect(str(dest), isolation_level=None)
            try:
                src.backup(dst)
                dst.execute("PRAGMA journal_mode=DELETE")
            finally:
                dst.close()
        except BaseException:
            dest.unlink()
            raise
    finally:
        src.close()
    return str(dest)


def prune(plan, busy_ms):
    if not slug_re().match(plan):
        raise Refused("REFUSED_VALUE", "--plan %s is not a plan slug" % plan)
    if not state_path().is_file():
        return "no state file"
    conn = open_db(True, busy_ms)
    try:
        conn.execute("BEGIN IMMEDIATE")
        try:
            if conn.execute("SELECT 1 FROM latest WHERE plan = ? AND kind = 'plan-closed' LIMIT 1", (plan,)).fetchone() is None:
                raise Refused("REFUSED_OPEN", "%s has no latest plan-closed fact" % plan)
            conn.execute("DROP TRIGGER facts_no_delete")
            deleted = conn.execute("DELETE FROM facts WHERE plan = ?", (plan,)).rowcount
            conn.execute(NO_DELETE_TRIGGER)
            conn.execute("COMMIT")
        except BaseException:
            rollback(conn)
            raise
        try:
            conn.execute("VACUUM")
        except sqlite3.Error as e:
            return "deleted %d vacuum skipped: %s: %s" % (deleted, type(e).__name__, e)
        return "deleted %d" % deleted
    finally:
        conn.close()


def downgrade_file(target):
    if not state_path().is_file():
        return "no state file"
    conn = connect(state_path(), BUSY_MS)
    if conn is None:
        return "no state file"
    try:
        have = downgrade(conn, target)
    finally:
        conn.close()
    return "layout %d to %d" % (have, target)


def upgrade():
    path = state_path()
    if not path.is_file():
        return "none"
    conn = connect(path, BUSY_MS)
    if conn is None:
        return "none"
    try:
        check_pages(conn, path)
        have = user_version(conn)
        set_wal(conn, BUSY_MS)
        migrate(conn)
    finally:
        conn.close()
    return "current" if have == SCHEMA_VERSION else "layout %d to %d" % (have, SCHEMA_VERSION)


def kind_records():
    return [{"kind": name, "version": spec["version"], "writers": ",".join(spec["writers"]), "plan": spec["plan"], "repo": spec["repo"],
             "key": ",".join(key_fields(spec)), "timed": 1 if spec.get("timed") else 0, "expects": expected(name, spec)}
            for name, spec in load_kinds().items()]


def run(args):
    c = args.command
    if c == "check-env":
        return "ENV_OK", gate(args.versions), None
    gate()
    if c in LOCATION_CHECKED:
        check_location()
    if c == "put":
        writer, session = writer_of(args)
        if args.stdin:
            if any(v is not None for v in (args.plan, args.kind, args.value, args.repo)):
                raise Outcome("USAGE", "put --stdin takes no --plan, --kind, --value or --repo")
            facts = stdin_facts(writer, session, args.stdin_text)
        else:
            if args.plan is None or args.kind is None or args.value is None:
                raise Outcome("USAGE", "put needs --plan, --kind and --value, or --stdin")
            facts = [{"plan": plan_arg(args.plan), "kind": args.kind, "value": parse_value(args.value), "repo": repo_arg(args.repo)}]
        return "WROTE", "%d" % put(facts, writer, session, args.busy_ms, cli=True), None
    if c == "withdraw":
        writer, session = writer_of(args)
        return "WROTE", "%d" % withdraw(plan_arg(args.plan), args.kind, args.key or [], repo_arg(args.repo), args.reason, writer, session, args.busy_ms), None
    if c == "get":
        if args.limit is not None and not args.history:
            raise Outcome("USAGE", "--limit needs --history")
        if args.key and args.kind is None:
            raise Outcome("USAGE", "--key needs --kind")
        plan = plan_arg(args.plan) if args.plan is not None else None
        if plan and not slug_re().match(plan):
            raise Refused("REFUSED_VALUE", "--plan %s is not a plan slug" % plan)
        filters = {"plan": plan, "kind": args.kind, "repo": repo_arg(args.repo) if args.repo else None, "session": args.session, "run": args.run,
                   "key": key_filter(args.kind, args.key) if args.key else None, "accept": args.accept, "limit": args.limit}
        records, skipped = get(filters, args.history)
        return "READ", "%d skipped-version %d" % (len(records), skipped), records
    if c == "kinds":
        records = kind_records()
        return "KINDS", "%d" % len(records), records
    if c == "where":
        return "AT", where(), None
    if c == "backup":
        return "BACKED_UP", backup(args.to), None
    if c == "prune":
        return "PRUNED", prune(args.plan, BUSY_MS), None
    if c == "downgrade":
        return "DOWNGRADED", downgrade_file(args.to), None
    if c == "upgrade":
        return "UPGRADED", upgrade(), None
    return "SET_ASIDE", set_aside(args.busy_ms), None


RULE_TAIL_RE = re.compile(r"/scripts/[A-Za-z0-9._-]+[.](py|sh)( |$)")


# Subcommands that no setup allow rule covers, so their permission prompt stays. verify.sh reads this list to check setup.md.
UNCOVERED = ("prune", "downgrade", "set-aside")


def uncovered(args):
    """True for a call that no setup allow rule covers, so its permission prompt must stay."""
    return args.command in UNCOVERED or (args.command in ("put", "withdraw") and args.by_user)


def refuse_script_path(args, words):
    if uncovered(args) and any(RULE_TAIL_RE.search(w) for w in words):
        raise Refused("REFUSED_VALUE", "an argument holds a toolkit script path, pass the text without it")


def positive(text):
    if not re.match(r"[0-9]+\Z", text) or int(text) < 1:
        raise argparse.ArgumentTypeError("%s is not a whole number of 1 or more" % text)
    return int(text)


def version_list(text):
    return [positive(v) for v in text.split(",")]


class Parser(argparse.ArgumentParser):
    fmt = "text"

    def error(self, message):
        finish("USAGE", message, Parser.fmt)


def build_parser():
    parser = Parser(prog="state.py", allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True)

    def add(name, writes=False, busy=False, fmt=False):
        p = sub.add_parser(name, allow_abbrev=False)
        if writes:
            g = p.add_mutually_exclusive_group(required=True)
            g.add_argument("--writer", choices=["script", "hook"])
            g.add_argument("--by-user", action="store_true")
            p.add_argument("--session")
        if busy:
            p.add_argument("--busy-ms", type=positive, default=BUSY_MS)
        if fmt:
            p.add_argument("--format", choices=["text", "json"], default="text")
        return p

    p = add("put", writes=True, busy=True, fmt=True)
    p.add_argument("--stdin", action="store_true")
    p.add_argument("--plan")
    p.add_argument("--kind")
    p.add_argument("--value")
    p.add_argument("--repo")
    p = add("withdraw", writes=True, busy=True, fmt=True)
    p.add_argument("--plan", required=True)
    p.add_argument("--kind", required=True)
    p.add_argument("--key", action="append")
    p.add_argument("--repo")
    p.add_argument("--reason", required=True)
    p = add("get", fmt=True)
    p.add_argument("--plan")
    p.add_argument("--kind")
    p.add_argument("--key", action="append")
    p.add_argument("--repo")
    p.add_argument("--session")
    p.add_argument("--run")
    p.add_argument("--accept", type=version_list)
    p.add_argument("--history", action="store_true")
    p.add_argument("--limit", type=positive)
    add("kinds", fmt=True)
    add("where")
    add("check-env").add_argument("--versions", nargs=2, metavar=("PYTHON", "SQLITE"))
    add("backup").add_argument("--to", required=True)
    add("prune").add_argument("--plan", required=True)
    add("downgrade").add_argument("--to", type=positive, required=True)
    add("upgrade")
    add("set-aside", busy=True)
    return parser


def print_outcomes(names):
    if len(names) > 1 or (names and names[0] not in SUBCOMMANDS):
        finish("USAGE", "--outcomes takes at most one subcommand: %s" % ", ".join(SUBCOMMANDS), "text")
    for name in names or SUBCOMMANDS:
        for code in OUTCOMES:
            if code in SUBCOMMANDS[name] or code in EVERY:
                print("%s %s %d" % (name, code, OUTCOMES[code]))
    sys.exit(0)


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ["--outcomes"]:
        print_outcomes(argv[1:])
    fmt = "json" if "--format=json" in argv or any(a == "--format" and b == "json" for a, b in zip(argv, argv[1:])) else "text"
    Parser.fmt = fmt
    args = build_parser().parse_args(argv)
    try:
        args.stdin_text = sys.stdin.read() if getattr(args, "stdin", False) else ""
        refuse_script_path(args, argv[argv.index(args.command) + 1:] + args.stdin_text.splitlines())
        code, detail, records = run(args)
        finish(code, detail, fmt, records)
    except Outcome as o:
        finish(o.code, o.detail, fmt)
    except OSError as e:
        finish("ENV", "%s: %s" % (type(e).__name__, e), fmt)
    except Exception as e:
        if sqlite3 is not None and isinstance(e, sqlite3.Error):
            # A file that is not a database, or a corrupt one, raises the base DatabaseError, and setup offers set-aside for it.
            if type(e) is sqlite3.DatabaseError and "NEEDS_SETUP" in SUBCOMMANDS[args.command]:
                finish("NEEDS_SETUP", "state file %s cannot be read: %s: %s" % (state_path(), type(e).__name__, e), fmt)
            finish("BUSY" if is_busy(e) else "ENV", "%s: %s" % (type(e).__name__, e), fmt)
        raise


if __name__ == "__main__":
    main()
