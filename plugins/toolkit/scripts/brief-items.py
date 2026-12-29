#!/usr/bin/env python3
# toolkit-outcomes
"""Writes or replaces one Items line of a brief note atomically, the worker field read from worker records. Usage and codes in docs/scripts.md and on --outcomes."""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
import re
import stat
import subprocess
import sys
from pathlib import Path

HERE = os.path.dirname(os.path.realpath(__file__))
ROOT = os.path.dirname(HERE)
MIN_PYTHON = (3, 9)
STATUS_TIMEOUT_S = 60
ITEM_MAX = 300
STATE_MAX = 8000
SEP = " | "
OUTCOMES = {"WROTE": 0, "SAME": 0, "USAGE": 2, "ENV": 3, "NO_VAULT": 10, "BAD_PATH": 11, "NO_NOTE": 12, "EVICTED": 13, "NOT_DESK": 14,
            "DUPLICATE_ITEM": 15, "RECORDS_UNREAD": 16, "NOTE_CHANGED": 17, "ENV_OLD": 18}
SHORT_RE = re.compile(r"[0-9a-f]{8}\Z")
CONTROL_RE = re.compile(r"[\x00-\x1f\x7f]")


class Refusal(Exception):
    def __init__(self, code: str, detail: str):
        super().__init__(detail)
        self.code, self.detail = code, detail


class Parser(argparse.ArgumentParser):
    def error(self, message):
        raise Refusal("USAGE", message)


def one_line(text) -> str:
    return " ".join(str(text).split())


def load_sibling(name: str, file: str):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, file))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def vault_root() -> Path | None:
    """The vault root by vault-fs.sh's rule, vault_path joined with root_folder, or None when no config exists."""
    lib = os.path.join(ROOT, "hooks", "lib", "vault-config.sh")
    found = subprocess.run(["bash", "-c", '. "$1" || exit 2; vault_config_file', "bash", lib], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
    path = found.stdout.strip()
    if found.returncode not in (0, 1):
        raise Refusal("ENV", "cannot read the vault config through %s: exit %d" % (lib, found.returncode))
    if found.returncode != 0 or not path:
        return None
    try:
        with open(path, encoding="utf-8") as f:
            cfg = json.load(f)
    except (OSError, ValueError) as e:
        raise Refusal("ENV", "cannot parse vault config %s: %s" % (path, e))
    if not isinstance(cfg, dict) or not isinstance(cfg.get("vault_path"), str) or not cfg["vault_path"]:
        raise Refusal("ENV", "vault config %s has no vault_path string" % path)
    if not isinstance(cfg.get("root_folder"), str):
        raise Refusal("ENV", "vault config %s has no root_folder string" % path)
    root = os.path.realpath(os.path.join(cfg["vault_path"].rstrip("/"), cfg["root_folder"]))
    if not os.path.isdir(root):
        raise Refusal("ENV", "vault root %s is not a folder" % root)
    return Path(root)


def check_fields(args, brief) -> None:
    args.item, args.state = args.item.strip(), args.state.strip()
    for flag, value, most in (("--item", args.item, ITEM_MAX), ("--state", args.state, STATE_MAX)):
        if not value or CONTROL_RE.search(value) or SEP in value:
            raise Refusal("USAGE", "%s must be non-empty with no ' | ' and no control character" % flag)
        if len(value) > most:
            raise Refusal("USAGE", "%s holds %d characters, at most %d" % (flag, len(value), most))
    if args.direction not in brief.DIRECTIONS:
        raise Refusal("USAGE", "--direction must be one of %s" % ", ".join(sorted(brief.DIRECTIONS)))
    if args.plan != "-" and ("\n" in args.plan or not load_sibling("toolkit_state", "state.py").slug_re().match(args.plan)):
        raise Refusal("USAGE", "--plan must be - or a plan slug")
    if args.worker is not None:
        if args.plan != "-":
            raise Refusal("USAGE", "--worker is for --plan - only")
        if not SHORT_RE.match(args.worker):
            raise Refusal("USAGE", "--worker must be 8 lowercase hex characters")
    if args.scratchpad is None and (args.plan != "-" or args.worker is not None):
        raise Refusal("USAGE", "--scratchpad is required with a plan or --worker")


def under(root: str, path: str) -> bool:
    return path != root and os.path.commonpath([root, path]) == root


def note_path(root: Path, rel: str, brief) -> Path:
    parts, top = rel.split("/"), load_sibling("toolkit_state", "state.py").PLAN_FOLDER
    if (rel.startswith("/") or CONTROL_RE.search(rel) or parts[0] != top or any(p in ("", ".", "..") for p in parts)
            or not brief.FILENAME_RE.match(parts[-1])):
        raise Refusal("BAD_PATH", "--note must read %s/<repo>/.../brief - <name>.md with no empty, . or .. part" % top)
    note = os.path.join(str(root), *parts)
    folder = os.path.dirname(note)
    if not under(str(root), os.path.realpath(folder)):
        raise Refusal("BAD_PATH", "the note's folder resolves outside the vault root")
    if not os.path.lexists(note):
        if os.path.lexists(os.path.join(folder, "." + parts[-1] + ".icloud")):
            raise Refusal("EVICTED", "%s is not downloaded, open it in the note app first" % rel)
        raise Refusal("NO_NOTE", "%s does not exist" % rel)
    if os.path.islink(note) or not under(str(root), os.path.realpath(note)) or not os.path.isfile(note):
        raise Refusal("BAD_PATH", "%s is a symlink, not a regular file or outside the vault root" % rel)
    return Path(note)


def check_desk(path: Path, data: bytes, brief) -> str:
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as e:
        raise Refusal("NOT_DESK", "not UTF-8: %s" % e)
    violations = brief.validate(str(path))
    if violations:
        raise Refusal("NOT_DESK", violations[0])
    fm, body = brief.split_note(text.replace("\r\n", "\n"))
    if fm is None or "brief" not in brief.top_keys(fm):
        raise Refusal("NOT_DESK", "the frontmatter holds no brief: key")
    if sum(1 for _, line in brief.unfenced(body) if line.rstrip() == brief.LEAD_NOTES) != 1:
        raise Refusal("NOT_DESK", "the body holds no '%s' heading" % brief.LEAD_NOTES)
    return text


def worker_field(args) -> str:
    if args.plan == "-" and args.worker is None:
        return "-"
    cmd = ["python3", "-I", os.path.join(HERE, "worker-records.py"), "status", "--scratchpad", args.scratchpad]
    if args.plan != "-":
        cmd += ["--plan", args.plan]
    try:
        done = subprocess.run(cmd + ["--format", "json"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              timeout=STATUS_TIMEOUT_S)
    except subprocess.TimeoutExpired:
        raise Refusal("RECORDS_UNREAD", "worker-records.py status gave no answer in %d s, nothing written" % STATUS_TIMEOUT_S)
    except OSError as e:
        raise Refusal("RECORDS_UNREAD", "worker-records.py status did not run: %s, nothing written" % e)
    text = done.stdout.decode("utf-8", "replace").strip()
    try:
        out = json.loads(text.splitlines()[-1] if text else "")
    except ValueError:
        out = None
    if not isinstance(out, dict):
        raise Refusal("RECORDS_UNREAD", "worker-records.py status exit %d with no JSON line, nothing written" % done.returncode)
    if out.get("outcome") not in ("STATUS", "PARTIAL"):
        raise Refusal("RECORDS_UNREAD", "worker-records.py status %s %s, nothing written" % (out.get("outcome"), one_line(out.get("detail") or "")[:200]))
    recs = out.get("records") if isinstance(out.get("records"), list) else []
    rows = [r for r in recs if isinstance(r, dict) and r.get("row") == "worker"]
    if args.worker is not None:
        rows = [r for r in rows if r.get("short") == args.worker]
        if not rows:
            raise Refusal("RECORDS_UNREAD", "worker-records.py status lists no live worker %s, nothing written, run again once status lists it, "
                          "or without --worker once the lead removed that worker" % args.worker)
    if not rows:
        return "-"
    name = rows[-1].get("name")
    if not isinstance(name, str) or not name or SEP in name or "\n" in name or "\r" in name:
        raise Refusal("RECORDS_UNREAD", "worker-records.py status gave a worker name that cannot sit in an Items line, nothing written")
    return name


def splice(text: str, line: str, item: str, brief) -> tuple[str, str]:
    """The note text with the Items line added or replaced, and added, replaced or same."""
    eol = "\r" if "\r\n" in text else ""
    lines = text.split("\n")
    start = 0
    if lines and lines[0].rstrip() == "---":
        start = next((i + 1 for i in range(1, len(lines)) if lines[i].rstrip() == "---"), 0)
    body = lines[start:]
    kept = list(brief.unfenced(body))
    notes = next(i for i, b in kept if b.rstrip() == brief.LEAD_NOTES)
    head = end = None
    for i, b in kept:
        if i <= notes:
            continue
        if b.startswith("## ") or (head is not None and b.startswith("### ")):
            end = i
            break
        if head is None and b.startswith("### ") and b[4:].strip() == "Items":
            head = i
    bullets = [i for i, b in kept if head is not None and head < i < end and b.startswith("- ")]
    same = [i for i in bullets if body[i][2:].split(SEP)[0].strip() == item]
    if len(same) > 1:
        raise Refusal("DUPLICATE_ITEM", "%d Items lines name %s, fix the note by hand" % (len(same), item[:80]))
    if same:
        if body[same[0]].rstrip("\r") == line:
            return text, "same"
        body[same[0]], how = line + eol, "replaced"
    elif bullets:
        body.insert(bullets[-1] + 1, line + eol)
        how = "added"
    else:
        tail = [] if body[head + 1].strip() == "" else [eol]
        body[head + 1:head + 1] = [eol, line + eol] + tail
        how = "added"
    out = "\n".join(lines[:start] + body)
    bad = brief.check_body(brief.split_note(out)[1])
    if bad:
        raise Refusal("USAGE", "the new Items line breaks the note: %s" % bad[0])
    return out, how


def write_atomic(path: Path, data: bytes, sha_before: str) -> None:
    tmp = os.path.join(os.path.dirname(str(path)), ".%s.%d.brief-items.tmp" % (path.name, os.getpid()))
    made = False
    try:
        mode = stat.S_IMODE(os.lstat(str(path)).st_mode)
        fd = os.open(tmp, os.O_CREAT | os.O_EXCL | os.O_WRONLY, mode)
        made = True
        with os.fdopen(fd, "wb") as f:
            os.fchmod(f.fileno(), mode)
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        with open(str(path), "rb") as f:
            now = hashlib.sha256(f.read()).hexdigest()
        if now != sha_before:
            raise Refusal("NOTE_CHANGED", "%s changed while this call ran, nothing written, run again" % path.name)
        os.replace(tmp, str(path))
        made = False
    except OSError as e:
        raise Refusal("ENV", "%s: %s" % (type(e).__name__, e))
    finally:
        if made:
            try:
                os.unlink(tmp)
            except OSError:
                pass


def build_parser() -> Parser:
    parser = Parser(prog="brief-items.py", add_help=False)
    sub = parser.add_subparsers(dest="sub", parser_class=Parser)
    p = sub.add_parser("write", add_help=False)
    p.add_argument("--note", required=True)
    p.add_argument("--item", required=True)
    p.add_argument("--direction", required=True)
    p.add_argument("--plan", required=True)
    p.add_argument("--state", required=True)
    p.add_argument("--scratchpad")
    p.add_argument("--worker")
    return parser


def run(argv: list[str]) -> None:
    if argv[:1] == ["--outcomes"]:
        if argv[1:] not in ([], ["write"]):
            raise Refusal("USAGE", "--outcomes takes at most one subcommand: write")
        for code, n in OUTCOMES.items():
            print("write %s %d" % (code, n))
        return
    if sys.version_info[:2] < MIN_PYTHON:
        raise Refusal("ENV_OLD", "brief-items.py needs Python %s and this machine has Python %s"
                      % (".".join(map(str, MIN_PYTHON)), ".".join(map(str, sys.version_info[:3]))))
    args = build_parser().parse_args(argv)
    if args.sub != "write":
        raise Refusal("USAGE", "the one subcommand is write")
    brief = load_sibling("toolkit_validate_brief", "validate-brief.py")
    check_fields(args, brief)
    root = vault_root()
    if root is None:
        raise Refusal("NO_VAULT", "no vault config, run /toolkit:setup")
    path = note_path(root, args.note, brief)
    try:
        with open(str(path), "rb") as f:
            data = f.read()
    except OSError as e:
        raise Refusal("ENV", "%s: %s" % (type(e).__name__, e))
    sha = hashlib.sha256(data).hexdigest()
    text = check_desk(path, data, brief)
    worker = worker_field(args)
    link = "[[plan - %s]]" % args.plan if args.plan != "-" else "-"
    line = "- " + SEP.join((args.item, args.direction, worker, link, args.state))
    new, how = splice(text, line, args.item, brief)
    if how == "same":
        print("SAME %s" % args.item)
    else:
        write_atomic(path, new.encode("utf-8"), sha)
        print("WROTE %s %s" % (how, args.item[:80]))
    print("line: %s" % line[:300])


def main(argv=None) -> None:
    try:
        run(sys.argv[1:] if argv is None else argv)
    except Refusal as r:
        print(r.code + (" " + one_line(r.detail) if r.detail else ""))
        sys.exit(OUTCOMES[r.code])
    sys.exit(0)


if __name__ == "__main__":
    main()
