#!/usr/bin/env python3
# toolkit-outcomes
# Records a flow outcome on a plan note, prints the note's Run status block from the state file, and adds or removes a worker spawn's placeholder entry. Usage and codes in docs/scripts.md and on --outcomes.
from __future__ import annotations

import argparse
import contextlib
import datetime
import fcntl
import hashlib
import importlib.util
import io
import json
import os
import re
import shlex
import stat
import subprocess
import sys
import time
import unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
MIN_PYTHON = (3, 9)
OUTCOMES = {"RECORDED": 0, "PRINTED": 0, "NO_FACTS": 0, "OUTCOME": 0, "START_WORK": 0, "NONE": 0, "PLACED": 0, "UNCHANGED": 0, "USAGE": 2, "ENV": 3,
            "NOTE_UNREADABLE": 10, "REFUSED_VALUE": 11, "REFUSED_NOTE": 12, "STATE_UNREADABLE": 13, "STATE_REFUSED": 14,
            "NOTE_CHANGED": 15, "SUMMARY_DIFFERS": 16, "ENV_OLD": 18}
SUBCOMMANDS = {"record": ("RECORDED", "NOTE_UNREADABLE", "REFUSED_VALUE", "REFUSED_NOTE", "STATE_UNREADABLE", "STATE_REFUSED", "NOTE_CHANGED"),
               "print": ("PRINTED", "NO_FACTS", "NOTE_UNREADABLE", "REFUSED_VALUE", "REFUSED_NOTE", "STATE_UNREADABLE", "NOTE_CHANGED"),
               "outcome": ("OUTCOME", "START_WORK", "NONE", "SUMMARY_DIFFERS", "NOTE_UNREADABLE", "REFUSED_VALUE", "STATE_UNREADABLE"),
               "placeholder": ("PLACED", "UNCHANGED", "NOTE_UNREADABLE", "REFUSED_VALUE", "REFUSED_NOTE", "NOTE_CHANGED")}
EVERY = ("USAGE", "ENV", "ENV_OLD")
SAFE_TEXT_RE = re.compile(r"[^\"'\\\x00-\x1f\x7f]+\Z")  # no double quote, single quote, backslash or control character
START_WORK = "start-work:"
OUTCOME_WORDS = {"execute-started": "An execute run started", "execute-finished-seat-fix": "The execute flow finished a seat fix",
    "execute-finished": "The execute run finished", "execute-blocked": "The execute run is blocked",
    "execute-adjudicating": "The execute run waits on its findings", "execute-stopped": "The execute run stopped",
    "seat-started": "A seat run started", "seat-finished": "The seat run finished", "seat-blocked": "The seat run is blocked",
    "direct-finished-seat-fix": "The straight to execute route finished a seat fix", "direct-finished": "The straight to execute route finished",
    "ship-stopped-at-commit": "The ship flow stopped at the commit for the seat run", "ship-stopped": "The ship flow stopped",
    "ship-finished-cleanup": "The ship flow finished the closing cleanup", "ship-finished": "The ship flow finished"}
NO_OUTCOME_WORDS = "No flow outcome is recorded for this plan on this machine."
BLOCK_LINE_STARTS = ("- ", "  - ") + tuple(OUTCOME_WORDS.values()) + (NO_OUTCOME_WORDS,)
# A printed permission line could read as a grant to a person or a model, and a workflow run's script path can hold a session uuid.
LEFT_OUT = ("flow-outcome", "merge-permission-recorded", "workflow-run")
AFTER_PUT = "the flow-outcome fact is written and the note is not, run the same call again"
NOTE_EXISTS = "a note already sits at this path, nothing was written"
LOCK_BUSY = "another writer holds the note, nothing was written, run the same call again"
STATE_IN_VAULT = "the toolkit state folder sits inside the vault, nothing was written"
# A spawn prints these in a warning, so they never ask for the same call again, which would start the worker twice.
PLACEHOLDER_BUSY = "another writer held the note past the lock wait, no entry was written"
PLACEHOLDER_CHANGED = "the note changed while the entry was being written, no entry was written"
LOCK_WAIT_MS = 10000
LOCK_POLL_S = 0.05
HEADING_RE = re.compile(r"##\s")
ST = VP = UUID_ANY = MARKER = None
STATE_ERRORS: tuple = ()
HELD = {}  # lock file name -> fd, held until the process exits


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


def one_line(text) -> str:
    return " ".join(str(text).split())


def finish(code, detail=""):
    detail = one_line(detail)
    print(code + (" " + detail if detail else ""))
    sys.exit(OUTCOMES[code])


class Parser(argparse.ArgumentParser):
    def error(self, message):
        finish("USAGE", message)


def build_parser():
    parser = Parser(prog="note-record.py", allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True)
    for name in SUBCOMMANDS:
        p = sub.add_parser(name, allow_abbrev=False)
        p.add_argument("--note", required=True)
        p.add_argument("--plan", required=True)
        if name == "record":
            p.add_argument("--summary", required=True)
            for flag in ("--lines-file", "--session", "--name", "--scratchpad"):
                p.add_argument(flag)
        if name == "placeholder":
            p.add_argument("--op", required=True, choices=("add", "remove"))
            p.add_argument("--name", required=True)
            p.add_argument("--date", required=True)
    return parser


def notes_root() -> str:
    cfg = ST.vault_config()
    if cfg is None:
        raise Stop("ENV", "no vault config, so the notes root is unknown")
    vault, folder = cfg.get("vault_path"), cfg.get("root_folder")
    if not (isinstance(vault, str) and vault and isinstance(folder, str) and folder):
        raise Stop("ENV", "vault config %s needs non-empty vault_path and root_folder strings" % cfg["_path"])
    return os.path.realpath(os.path.join(vault.rstrip("/"), folder))


def note_bytes(path, plan, before_read=None):
    """The notes root, the note's real path, its bytes and its UTF-8 text, with before_read(real) run after the path check and before the read."""
    root = notes_root()
    real = os.path.realpath(path)
    folder = os.path.dirname(real)
    if os.path.basename(real) != "plan - %s.md" % plan or not (folder == root or folder.startswith(root + os.sep)):
        raise Stop("REFUSED_VALUE", "%s is not a file named plan - %s.md under the notes root %s" % (path, plan, root))
    if before_read is not None:
        before_read(real)
    if not os.path.lexists(real):
        raise Stop("NOTE_UNREADABLE", "%s does not exist" % path)
    if not os.path.isfile(real):
        raise Stop("REFUSED_VALUE", "%s is not a regular file" % path)
    try:
        with open(real, "rb") as f:
            raw = f.read()
        return root, real, raw, raw.decode("utf-8")
    except (OSError, UnicodeDecodeError) as e:
        raise Stop("NOTE_UNREADABLE", "%s: %s" % (path, e))


def read_note(path, plan) -> dict:
    root, real, raw, text = note_bytes(path, plan)
    crlf = "\r\n" in text
    text = text.replace("\r\n", "\n")
    m = re.match(r"---\n(.*?)\n---\n", text, re.S)
    if not m:
        raise Stop("NOTE_UNREADABLE", "%s has no frontmatter block" % path)
    fm_lines = m.group(1).split("\n")
    err = io.StringIO()
    try:
        with contextlib.redirect_stderr(err):
            fm = VP.parse_frontmatter(fm_lines)
    except SystemExit:
        raise Stop("NOTE_UNREADABLE", "%s: %s" % (path, err.getvalue().strip())) from None
    if fm.get("plan") != plan:
        raise Stop("REFUSED_NOTE", "the note's plan key reads %s, not %s" % (fm.get("plan"), plan))
    return {"text": text, "sha": hashlib.sha256(raw).hexdigest(), "rel": os.path.relpath(real, root), "root": root, "crlf": crlf,
            "fm": fm, "fm_lines": fm_lines, "body": text[m.end():].split("\n"), "offset": m.group(0).count("\n")}


def set_entry(fm_lines, sid, name, summary, today) -> list:
    lines = list(fm_lines)
    at = next((i for i, l in enumerate(lines) if l.startswith("sessions:")), None)
    if at is None:
        raise Stop("REFUSED_NOTE", "the frontmatter has no sessions key")
    if lines[at][len("sessions:"):].strip() not in ("", "[]"):
        raise Stop("REFUSED_NOTE", "the sessions key holds a flow-style list or a value, not a block list")
    lines[at] = "sessions:"
    end = at + 1
    while end < len(lines) and (not lines[end].strip() or lines[end][0] in " \t"):
        end += 1
    while end > at + 1 and not lines[end - 1].strip():
        end -= 1
    entries = []
    for i in range(at + 1, end):
        s = lines[i].strip()
        if s.startswith("- "):
            entries.append({"start": i, "last": i, "keys": {}})
            s = s[2:]
        if not entries:
            continue
        entries[-1]["last"] = i
        m = VP.KEY_RE.match(s)
        if m:
            entries[-1]["keys"][m.group(1)] = (i, VP.unquote(m.group(2)))

    def val(e, key):
        return e["keys"].get(key, (None, ""))[1]

    hits = [e for e in entries if val(e, "id") == sid]
    if len(hits) > 1:
        raise Stop("REFUSED_NOTE", "two sessions entries carry the id %s" % sid)
    if not hits and name:
        hits = [e for e in entries if val(e, "id") == "" and val(e, "name") == name]
        if len(hits) > 1:
            raise Stop("REFUSED_NOTE", "two sessions entries with a blank id carry the name %s" % name)
    if not hits:
        ind = " " * (len(lines[entries[0]["start"]]) - len(lines[entries[0]["start"]].lstrip(" "))) if entries else "  "
        lines[end:end] = [ind + "- date: " + today, ind + '  summary: "%s"' % summary, ind + "  id: " + sid] + (
            [ind + '  name: "%s"' % name] if name else [])
        return lines
    e = hits[0]
    wanted = [("id", sid), ("summary", '"%s"' % summary)] + ([("name", '"%s"' % name)] if name and val(e, "name") != name else [])
    ind = " " * (len(lines[e["start"]]) - len(lines[e["start"]].lstrip(" ")) + 2)
    added = []
    for key, text in wanted:
        if key in e["keys"]:
            i = e["keys"][key][0]
            lines[i] = re.match(r"[ \t]*(- )?", lines[i]).group(0) + "%s: %s" % (key, text)
        else:
            added.append(ind + "%s: %s" % (key, text))
    lines[e["last"] + 1:e["last"] + 1] = added
    return lines


def set_updated(fm_lines, today) -> list:
    for i, l in enumerate(fm_lines):
        if l.startswith("updated:"):
            return fm_lines[:i] + ["updated: " + today] + fm_lines[i + 1:]
    raise Stop("REFUSED_NOTE", "the frontmatter has no updated key")


def facts(plan):
    try:
        latest, _ = ST.get({"plan": plan}, False)
        history = {k: ST.get({"plan": plan, "kind": k}, True)[0]
                   for k, spec in ST.load_kinds().items() if spec.get("history") == "union"}
    except STATE_ERRORS as e:
        raise Stop("STATE_UNREADABLE", "%s: %s" % (type(e).__name__, getattr(e, "detail", "") or e))
    return latest, history


def parsed(value_text):
    try:
        value = json.loads(value_text)
    except ValueError:
        return None
    return value if isinstance(value, dict) else None


def show(v, ftype) -> str:
    items = v if isinstance(v, list) else [v]
    if ftype in ("commit sha", "sha40 list"):
        items = [str(x)[:12] for x in items]
    return UUID_ANY.sub("(a uuid)", one_line(", ".join(str(x) for x in items))).replace("<", "&lt;")


def fact_line(label, value, form) -> str:
    parts = ["%s %s" % (f, show(value[f], d["type"])) for f, d in form.items()
             if f in value and d["type"] not in ("uuid", "uuid list") and f != "session" and not f.endswith("_session")]
    return "- " + show(label, "text") + (": " + ", ".join(parts) if parts else "")


def local_day(at):
    return datetime.datetime.strptime(at, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc).astimezone().date()


def render(records, history, fm) -> list:
    rows = [(r, parsed(r["value"])) for r in records]
    rows = [(r, v) for r, v in rows if v is not None]
    outcome = [(r, v) for r, v in rows if r["kind"] == "flow-outcome"]
    code = outcome[-1][1].get("code") if outcome else None
    inner = ["%s on %s." % (OUTCOME_WORDS[code], local_day(outcome[-1][0]["at"])) if code in OUTCOME_WORDS else NO_OUTCOME_WORDS]
    lines = []
    for kind, spec in ST.load_kinds().items():
        if kind in LEFT_OUT:
            continue
        label, form = spec.get("label") or kind, ST.kind_form(spec)
        if kind not in history:
            lines += [(r["repo"] or "", fact_line(label, v, form)) for r, v in rows if r["kind"] == kind]
            continue
        union = {}
        for r in history[kind]:
            repo = r["repo"] or ""
            if r["withdrawn"]:
                union.pop(repo, None)
                continue
            value = parsed(r["value"])
            if value is None:
                continue
            cur = union.setdefault(repo, {})
            for f, v in value.items():
                cur[f] = cur[f] + [x for x in v if x not in cur[f]] if isinstance(v, list) and isinstance(cur.get(f), list) else v
        lines += [(repo, fact_line(label, v, form)) for repo, v in union.items() if v]
    repos = []
    for repo, _ in lines:
        if repo and repo not in repos:
            repos.append(repo)
    entries = sum(len(fm[k]) for k in ("repos", "modules") if isinstance(fm.get(k), list))
    if entries > 1 or len(repos) > 1:
        inner += [line for repo, line in lines if not repo]
        names = [os.path.basename(r.rstrip("/")) for r in repos]
        for repo, name in zip(repos, names):
            if names.count(name) > 1:
                name = "%s (%s)" % (name, os.path.basename(os.path.dirname(repo.rstrip("/"))))
            inner.append("- %s:" % show(name, "text"))
            inner += ["  " + line for r, line in lines if r == repo]
    else:
        inner += [line for _, line in lines]
    for n, line in enumerate(inner, 1):
        if not line.startswith(BLOCK_LINE_STARTS) or UUID_ANY.search(line):
            raise Stop("ENV", "line %d of the printed block breaks the block's line shape, nothing was written" % n)
    return inner


def heading_at(body, mask, title):
    pat = re.compile(r"##\s+%s\s*\Z" % re.escape(title))
    return next((i for i, l in enumerate(body) if not mask[i] and pat.match(l)), None)


def section_end(body, mask, start) -> int:
    return next((j for j in range(start + 1, len(body)) if not mask[j] and HEADING_RE.match(body[j])), len(body))


def place(body, inner, offset):
    mask = VP.fence_mask(body)
    heads = [i for i, l in enumerate(body) if not mask[i] and VP.STATUS_HEADING_RE.match(l)]
    block = ["## " + VP.STATUS_HEADING, "", VP.STATUS_OPEN] + inner + [VP.STATUS_HASH_LINE % VP.status_block_hash(inner), ""]
    out, removed = list(body), []
    for h in reversed(heads):
        end = section_end(body, mask, h)
        part = body[h + 1:end]
        opens = [k for k, l in enumerate(part) if l == VP.STATUS_OPEN]
        hashes = [k for k, l in enumerate(part) if opens and k > opens[0] and VP.STATUS_HASH_RE.match(l)]
        if any(l.strip() and not (hashes and opens[0] <= k <= hashes[0]) for k, l in enumerate(part)):
            raise Stop("REFUSED_NOTE", "the %s section at line %d holds text of its own, move that text out of the section and run the same "
                       "call again" % (VP.STATUS_HEADING, offset + h + 1))
        if h == heads[0]:
            continue
        out[h:end] = [""] if end == len(body) and body[-1] == "" else []
        removed.insert(0, offset + h + 1)
    if heads:
        out[heads[0]:section_end(body, mask, heads[0])] = block
    else:
        at = heading_at(body, mask, VP.CHANGES_HEADING)
        if at is None:
            raise Stop("REFUSED_NOTE", "the note has no ## %s heading" % VP.CHANGES_HEADING)
        out[at:at] = ([""] if at and body[at - 1].strip() else []) + block
    return out, removed


def append_lines(body, lines) -> list:
    mask = VP.fence_mask(body)
    at = heading_at(body, mask, VP.CHANGES_HEADING)
    if at is None:
        raise Stop("REFUSED_NOTE", "the note has no ## %s heading" % VP.CHANGES_HEADING)
    if not lines:
        return body
    last = section_end(body, mask, at)
    while last > at + 1 and not body[last - 1].strip():
        last -= 1
    if last - len(lines) > at and body[last - len(lines):last] == lines:
        return body
    return body[:last] + ([""] if last == at + 1 else []) + lines + body[last:]


def removed_detail(removed) -> str:
    return "".join(", removed a copied %s section at line %d" % (VP.STATUS_HEADING, n) for n in removed)


def compose(fm_lines, body) -> str:
    return "---\n" + "\n".join(fm_lines) + "\n---\n" + "\n".join(body)


def note_lock_name(path):
    """The lock file name every spelling of the note at path shares, or None when the note's folder does not exist."""
    real = os.path.realpath(path)
    try:
        st = os.stat(os.path.dirname(real))
    except OSError:
        return None
    key = "%d:%d:%s" % (st.st_dev, st.st_ino, unicodedata.normalize("NFC", os.path.basename(real)).casefold())
    return "note-%s.lock" % hashlib.sha256(key.encode("utf-8")).hexdigest()


def take_lock(name, refused="ENV"):
    """Holds an exclusive flock on <state dir>/note-locks/<name> until the process exits, a state folder inside the vault stopping with refused."""
    if name in HELD:
        return
    folder = os.path.join(str(ST.state_dir()), "note-locks")
    try:
        ST.check_location()
    except ST.Outcome as e:
        if refused == "STATE_REFUSED" and e.code == "REFUSED_LOCATION":
            raise Stop("STATE_REFUSED", "%s %s" % (e.code, e.detail)) from None
        raise Stop("ENV", STATE_IN_VAULT if e.code == "REFUSED_LOCATION" else "%s, nothing was written" % e.detail) from None
    try:
        os.makedirs(os.path.dirname(folder), mode=0o700, exist_ok=True)
        with contextlib.suppress(FileExistsError):
            os.mkdir(folder, 0o700)
        dfd = os.open(folder, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            st = os.fstat(dfd)
            if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.geteuid():
                raise Stop("ENV", "%s is not a folder this user owns, nothing was written" % folder)
            fd = os.open(name, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600, dir_fd=dfd)
        finally:
            os.close(dfd)
    except OSError as e:
        raise Stop("ENV", "the note lock under %s cannot be opened, nothing was written: %s" % (folder, e)) from None
    deadline = None
    while True:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            break
        except BlockingIOError:
            if deadline is None:
                seam = os.environ.get("TOOLKIT_NOTE_RECORD_TEST_HELD", "") if ST.test_seams_on() else ""
                if seam:
                    subprocess.run(shlex.split(seam), stdout=subprocess.DEVNULL)
                deadline = time.monotonic() + lock_wait_ms() / 1000
            elif time.monotonic() >= deadline:
                os.close(fd)
                raise Stop("NOTE_CHANGED", LOCK_BUSY) from None
            time.sleep(LOCK_POLL_S)
    HELD[name] = fd


def lock_wait_ms():
    """LOCK_WAIT_MS, or under the test seams a positive whole number of milliseconds from TOOLKIT_NOTE_RECORD_TEST_WAIT."""
    raw = os.environ.get("TOOLKIT_NOTE_RECORD_TEST_WAIT", "") if ST.test_seams_on() else ""
    return int(raw) if re.fullmatch(r"[0-9]+", raw) and int(raw) > 0 else LOCK_WAIT_MS


def lock_note(path, refused="ENV"):
    name = note_lock_name(path)
    if name is not None:
        take_lock(name, refused)


def lock_plan_name(slug):
    take_lock("plan-name-%s.lock" % hashlib.sha256(slug.encode("utf-8")).hexdigest())


def write_note(note, text):
    """Replaces the note read as note, or creates note["rel"] under the notes root when note["sha"] is None."""
    rel, root = note["rel"], note.get("root") or notes_root()
    dest = os.path.join(root, rel)
    if note_lock_name(dest) not in HELD:
        raise Stop("ENV", "this process holds no lock on the note %s, nothing was written" % rel)
    if note["sha"] is None and os.path.lexists(dest):
        raise Stop("NOTE_EXISTS", NOTE_EXISTS)
    tmp = os.path.join(os.path.dirname(rel), os.path.basename(rel)[:-len(".md")] + ".record.tmp.md")
    tmp_abs = os.path.join(root, tmp)
    if os.path.lexists(tmp_abs):
        os.remove(tmp_abs)
    with open(tmp_abs, "xb") as f:
        f.write((text.replace("\n", "\r\n") if note.get("crlf") else text).encode("utf-8"))
    try:
        seam = os.environ.get("TOOLKIT_NOTE_RECORD_TEST_BETWEEN", "") if ST.test_seams_on() else ""
        if seam:
            subprocess.run(shlex.split(seam), stdout=subprocess.DEVNULL)
        if note["sha"] is None:
            if os.path.lexists(dest):
                raise Stop("NOTE_EXISTS", NOTE_EXISTS)
        else:
            with open(dest, "rb") as f:
                if hashlib.sha256(f.read()).hexdigest() != note["sha"]:
                    raise Stop("NOTE_CHANGED", "the note changed between this call's read and its write, nothing was written to it, run the "
                               "same call again")
        moved = subprocess.run(["bash", os.path.join(HERE, "vault-fs.sh"), "mv", tmp, rel], stdout=subprocess.DEVNULL,
                               stderr=subprocess.PIPE, universal_newlines=True)
        if moved.returncode != 0:
            raise Stop("ENV", "vault-fs.sh mv refused the note write: %s" % moved.stderr.strip())
    finally:
        with contextlib.suppress(OSError):
            os.remove(tmp_abs)


def read_lines(path, scratchpad, plan) -> list:
    if not scratchpad or os.path.realpath(path) != os.path.join(os.path.realpath(scratchpad), "record-lines-%s.md" % plan):
        raise Stop("REFUSED_VALUE", "--lines-file %s is not record-lines-%s.md in the --scratchpad folder" % (path, plan))
    if not os.path.isfile(path) or os.path.islink(path):
        raise Stop("REFUSED_VALUE", "--lines-file %s is not a regular file" % path)
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.read().replace("\r\n", "\n").split("\n")
    except (OSError, UnicodeDecodeError) as e:
        raise Stop("REFUSED_VALUE", "--lines-file %s cannot be read as UTF-8 text: %s" % (path, e))
    while lines and lines[-1] == "":
        lines.pop()
    for n, line in enumerate(lines, 1):
        if re.match(r"#+(\s|\Z)", line) or re.match(r"[ \t]*(`{3,}|~{3,})", line) or line.rstrip() == "---" or MARKER in line:
            raise Stop("REFUSED_VALUE", "--lines-file line %d is a heading, a fence, a --- line or a status block marker" % n)
    return lines


def run_id(code, plan) -> str:
    """The family's latest workflow run id, unless a finished outcome of that family was recorded after the run's fact."""
    family = code.split("-")[0]
    if family not in ("execute", "seat"):
        return ""
    finished = tuple(c for c in OUTCOME_WORDS if c.startswith(family + "-finished"))
    try:
        runs, _ = ST.get({"plan": plan, "kind": "workflow-run", "key": [family]}, False)
        outs, _ = ST.get({"plan": plan, "kind": "flow-outcome"}, True)
    except STATE_ERRORS as e:
        raise Stop("STATE_UNREADABLE", "%s: %s" % (type(e).__name__, getattr(e, "detail", "") or e))
    run = (runs[-1], parsed(runs[-1]["value"])) if runs else (None, None)
    done = [r["id"] for r in outs if (parsed(r["value"]) or {}).get("code") in finished]
    if run[1] is None or (done and run[0]["id"] < done[-1]):
        return ""
    return str(run[1].get("run_id") or "")


def put(sid, plan, value):
    done = subprocess.run([sys.executable or "python3", "-I", os.path.join(HERE, "state.py"), "put", "--writer", "script", "--session", sid,
                           "--plan", plan, "--kind", "flow-outcome", "--value", json.dumps(value, separators=(",", ":")), "--format", "json"],
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
    try:
        got = json.loads(done.stdout)
    except ValueError:
        raise Stop("STATE_REFUSED", "ENV state put printed no status line: exit %d %s" % (done.returncode, done.stderr.strip())) from None
    if not isinstance(got, dict) or got.get("outcome") != "WROTE":
        got = got if isinstance(got, dict) else {}
        raise Stop("STATE_REFUSED", "%s %s" % (got.get("outcome"), got.get("detail", "")))


def cmd_record(args):
    env_sid = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    sid = args.session or env_sid
    if not sid:
        raise Stop("USAGE", "record needs --session or CLAUDE_CODE_SESSION_ID")
    if args.session and env_sid and args.session != env_sid:
        raise Stop("REFUSED_VALUE", "--session %s differs from CLAUDE_CODE_SESSION_ID" % args.session)
    if not ST.TOKEN_RE.match(sid):
        raise Stop("REFUSED_VALUE", "the session id must be a token")
    for flag, v in (("--summary", args.summary), ("--name", args.name)):
        if v is not None and not SAFE_TEXT_RE.match(v):
            raise Stop("REFUSED_VALUE", "%s must be non-empty text with no double quote, single quote, backslash or control character" % flag)
    lines = read_lines(args.lines_file, args.scratchpad, args.plan) if args.lines_file is not None else []
    code = ST.flow_outcome_code(args.summary)
    if code is None:
        raise Stop("REFUSED_VALUE", "the summary begins with no flow outcome prefix, write it by plan-guide Record the session on the plan")
    lock_note(args.note, "STATE_REFUSED")
    note = read_note(args.note, args.plan)
    today = datetime.date.today().isoformat()
    fm_lines = set_updated(set_entry(note["fm_lines"], sid, args.name, args.summary, today), today)
    value = {"code": code}
    rid = run_id(code, args.plan)
    if rid:
        value["run_id"] = rid
    latest, history = facts(args.plan)
    ahead = {"kind": "flow-outcome", "value": json.dumps(value), "at": ST.now_ts(), "repo": None}
    append_lines(place(note["body"], render(latest + [ahead], history, note["fm"]), note["offset"])[0], lines)
    put(sid, args.plan, value)
    try:
        latest, history = facts(args.plan)
        body, removed = place(note["body"], render(latest, history, note["fm"]), note["offset"])
        text = compose(fm_lines, append_lines(body, lines))
        if text != note["text"]:
            write_note(note, text)
    except Stop as e:
        raise Stop(e.code, "%s: %s" % (AFTER_PUT, e.detail)) from None
    except OSError as e:
        raise Stop("ENV", "%s: %s: %s" % (AFTER_PUT, type(e).__name__, e)) from None
    return "RECORDED", "%s block printed%s" % (code, removed_detail(removed))


def cmd_print(args):
    lock_note(args.note)
    note = read_note(args.note, args.plan)
    latest, history = facts(args.plan)
    if not latest and not any(history.values()):
        return "NO_FACTS", "the state file on this machine holds no fact for %s, the note is untouched" % args.plan
    body, removed = place(note["body"], render(latest, history, note["fm"]), note["offset"])
    text = compose(note["fm_lines"], body)
    if text != note["text"]:
        write_note(note, text)
    return "PRINTED", "%d%s" % (len(latest), removed_detail(removed))


def cmd_outcome(args):
    try:
        note = read_note(args.note, args.plan)
    except Stop as e:
        raise Stop("REFUSED_VALUE" if e.code == "REFUSED_NOTE" else e.code, e.detail) from None
    try:
        records, _ = ST.get({"plan": args.plan, "kind": "flow-outcome"}, False)
        rec = records[-1] if records else None
        code = json.loads(rec["value"]).get("code") if rec else None
        fact_day = local_day(rec["at"]) if rec else None
    except STATE_ERRORS + (AttributeError,) as e:
        raise Stop("STATE_UNREADABLE", "%s: %s" % (type(e).__name__, getattr(e, "detail", "") or e))
    entry = VP.last_flow_entry(note["fm"]) or {}
    summary = str(entry.get("summary") or "")
    if summary.startswith(START_WORK):
        date = str(entry.get("date") or "")
        day = datetime.datetime.strptime(date, "%Y-%m-%d").date() if VP.DATE_RE.match(date) else None
        if rec is None or (day is not None and fact_day < day):
            return "START_WORK", date if day is not None else "-"
    if rec is not None:
        s_code = ST.flow_outcome_code(summary)
        if s_code is not None and s_code != code:
            return "SUMMARY_DIFFERS", "%s %s %s" % (s_code, code, ST.SUMMARY_DIFFERS_DETAIL % (s_code, code))
        return "OUTCOME", "%s %s %s" % (code, rec["at"], rec["session"] or "-")
    return "NONE", "no flow-outcome fact for %s on this machine and no %s entry: %s" % (args.plan, START_WORK, ST.NO_FACT_CAUSES)


def unq(v):
    v = re.sub(r"[ \t]+\Z", "", re.sub(r"^[ \t]+", "", v))
    if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
        v = v[1:-1]
    return v


def placeholder_add(a, d, nm):
    """The note lines with the placeholder of nm added, and 3 when the frontmatter has no block-list sessions key, 4 when a blank-id entry of nm is there."""
    out, buf = [], []
    fm, cr, rc, dup, done, ins = 0, "", 0, False, False, False

    def flush():
        nonlocal dup, done, ins
        ind, st, cid, cn = "  ", False, "", ""
        for l in buf:
            l = l[:-1] if l.endswith("\r") else l
            if re.match(r"[ \t]*- ", l):
                if st:
                    dup = dup or (cid == "" and cn == nm)
                else:
                    ind = re.sub(r"-.*", "", l, count=1)
                st, cid, cn = True, "", ""
            k = re.sub(r"^[ \t]*(- )?", "", l, count=1)
            if k.startswith("id:"):
                cid = unq(k[3:])
            if k.startswith("name:"):
                cn = unq(k[5:])
        if st:
            dup = dup or (cid == "" and cn == nm)
        n = len(buf)
        while n > 0 and re.fullmatch(r"[ \t\r]*", buf[n - 1]):
            n -= 1
        out.extend(buf[:n])
        if not dup:
            out.extend([ind + "- date: " + d + cr, ind + '  summary: "' + nm + VP.PLACEHOLDER_SUFFIX + '"' + cr, ind + "  id:" + cr,
                        ind + '  name: "' + nm + '"' + cr])
        out.extend(buf[n:])
        ins, done = False, True

    for row, line in enumerate(a, 1):
        fence = re.fullmatch(r"---\r?", line) is not None
        if row == 1 and fence:
            fm, cr = 1, "\r" if line.endswith("\r") else ""
            out.append(line)
            continue
        if fm == 1 and fence:
            if ins:
                flush()
            fm = 2
            out.append(line)
            continue
        if fm == 1 and ins and re.match(r"[A-Za-z_]", line):
            flush()
        if fm == 1 and ins:
            buf.append(line)
            continue
        if fm == 1 and line.startswith("sessions:"):
            if not re.fullmatch(r"sessions:[ \t]*(\[\])?[ \t]*\r?", line):
                rc = 3
                break
            out.append("sessions:" + cr)
            ins = True
            continue
        out.append(line)
    if not done:
        rc = 3
    elif dup:
        rc = 4
    return out, rc


def placeholder_remove(a, d, nm):
    """The note lines without the last four-line placeholder of nm dated d inside the frontmatter, and whether one was dropped."""
    def bare(l):
        return re.sub(r"^[ \t]*", "", l[:-1] if l.endswith("\r") else l, count=1)
    a = [None] + a
    n, fm, drop = len(a) - 1, 0, 0
    for i in range(2, n + 1):
        if re.fullmatch(r"---\r?", a[i]):
            fm = i
            break
    for i in range(fm - 4, 1, -1):
        if (bare(a[i]) == "- date: " + d and bare(a[i + 1]) == 'summary: "' + nm + VP.PLACEHOLDER_SUFFIX + '"' and bare(a[i + 2]) == "id:"
                and bare(a[i + 3]) == 'name: "' + nm + '"'):
            drop = i
            break
    return [a[i] for i in range(1, n + 1) if not drop or i < drop or i > drop + 3], drop > 0


def cmd_placeholder(args):
    if not ST.WORKER_SESSION_RE.match(args.name):
        raise Stop("REFUSED_VALUE", "--name must be worker-<type>-<key> as worker-spawn.sh builds it")
    try:
        if not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", args.date):
            raise ValueError
        datetime.datetime.strptime(args.date, "%Y-%m-%d")
    except ValueError:
        raise Stop("REFUSED_VALUE", "--date must be a calendar date written YYYY-MM-DD") from None

    def locked(real):
        try:
            lock_note(real)
        except Stop as e:
            raise Stop(e.code, PLACEHOLDER_BUSY if e.code == "NOTE_CHANGED" else e.detail) from None
    root, real, raw, text = note_bytes(args.note, args.plan, locked)
    lines = text.split("\n")
    if lines[-1] == "":
        lines.pop()
    found = True
    if args.op == "add":
        out, rc = placeholder_add(lines, args.date, args.name)
        if rc == 4:
            return "UNCHANGED", "the blank-id entry of %s is on the note" % args.name
        if rc:
            raise Stop("REFUSED_NOTE", "the note has no block-list sessions key in its frontmatter")
    else:
        out, found = placeholder_remove(lines, args.date, args.name)
    new = "".join(l + "\n" for l in out)
    if new.encode("utf-8") == raw:
        return "UNCHANGED", "the note is as it was"
    try:
        write_note({"rel": os.path.relpath(real, root), "root": root, "sha": hashlib.sha256(raw).hexdigest(), "crlf": False}, new)
    except Stop as e:
        raise Stop(e.code, PLACEHOLDER_CHANGED if e.code == "NOTE_CHANGED" else e.detail) from None
    if not found:
        return "PLACED", "the note was rewritten with its final newline and no entry of %s was there" % args.name
    return "PLACED", "%s the entry of %s" % ("added" if args.op == "add" else "removed", args.name)


def main(argv=None):
    global ST, VP, STATE_ERRORS, UUID_ANY, MARKER
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ["--outcomes"]:
        names = argv[1:] or list(SUBCOMMANDS)
        if any(n not in SUBCOMMANDS for n in names):
            finish("USAGE", "--outcomes takes subcommands from: %s" % ", ".join(SUBCOMMANDS))
        for name in names:
            for code, exit_code in OUTCOMES.items():
                if code in SUBCOMMANDS[name] or code in EVERY:
                    print("%s %s %d" % (name, code, exit_code))
        sys.exit(0)
    if tuple(sys.version_info[:2]) < MIN_PYTHON:
        finish("ENV_OLD", "python %d.%d below floor %d.%d" % (sys.version_info[0], sys.version_info[1], MIN_PYTHON[0], MIN_PYTHON[1]))
    try:
        ST = load("toolkit_state", "state.py")
        VP = load("toolkit_validate_plan", "validate-plan.py")
    except Exception as e:
        finish("ENV", "cannot load a file beside note-record.py: %s: %s" % (type(e).__name__, e))
    args = build_parser().parse_args(argv)
    try:
        ST.gate()
        STATE_ERRORS = (ST.Outcome, ST.sqlite3.Error, OSError, ValueError)
        UUID_ANY = re.compile(ST.UUID_RE.pattern.replace("\\Z", ""), re.I)
        MARKER = VP.STATUS_HASH_LINE.split(" ")[1]
        if not VP.SLUG_RE.match(args.plan):
            raise Stop("REFUSED_VALUE", "--plan %s is not a plan slug" % args.plan)
        finish(*{"record": cmd_record, "print": cmd_print, "outcome": cmd_outcome, "placeholder": cmd_placeholder}[args.command](args))
    except Stop as e:
        finish(e.code, e.detail)
    except ST.Outcome as o:
        finish(o.code if o.code in ("ENV", "ENV_OLD") else "ENV", o.detail)
    except Exception as e:
        finish("ENV", "%s: %s" % (type(e).__name__, e))


if __name__ == "__main__":
    main()
