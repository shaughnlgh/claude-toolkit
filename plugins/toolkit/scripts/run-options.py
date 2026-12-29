#!/usr/bin/env python3
# toolkit-outcomes
# Works out which run option questions a plan owes and writes the answers it is given to the session cache and the plan note.
# Prints one status line, an outcome code then detail, then any item lines. Usage and codes in docs/scripts.md and on --outcomes.
from __future__ import annotations

import argparse
import importlib.util
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MIN_PYTHON = (3, 9)
OUTCOMES = {"OWED": 0, "NOTHING_OWED": 0, "WRITTEN": 0, "SIDE_FIX": 0, "USAGE": 2, "ENV": 3, "NOTE_UNREADABLE": 10, "REFUSED_VALUE": 11,
            "REFUSED_SCRATCHPAD": 12, "NOT_OWED": 13, "STILL_OWED": 14, "PLAN_CACHE": 15, "NOTE_CHANGED": 16, "ENV_OLD": 18}
EVERY = ("ENV_OLD", "USAGE", "ENV")
SUBCOMMANDS = {"owed": ("OWED", "NOTHING_OWED", "NOTE_UNREADABLE", "REFUSED_VALUE", "REFUSED_SCRATCHPAD"),
               "write": ("WRITTEN", "NOTE_UNREADABLE", "REFUSED_VALUE", "REFUSED_SCRATCHPAD", "NOT_OWED", "STILL_OWED", "NOTE_CHANGED"),
               "blank": ("WRITTEN", "SIDE_FIX", "REFUSED_VALUE", "REFUSED_SCRATCHPAD", "PLAN_CACHE")}
KEYS = ("ceiling", "worker_model", "verifier_model", "verifier_effort", "session_model", "session_effort",
        "nits", "tests", "e2e", "tag_merge", "thread_mode", "draft_mr")
BLANK_OK = ("worker_model", "verifier_model", "verifier_effort")
BLANK_FORM_KEYS = ("tests", "ticket", "ticket_work", "session_model", "session_effort")
# id -> option id -> key writes. plan-guide's Question set table holds the same ids and verify.sh holds the two equal.
QUESTIONS = {
    "stop": {"none": {"ceiling": "none", "tag_merge": "false"}, "mr": {"ceiling": "mr", "tag_merge": "false"},
             "merge": {"ceiling": "merge", "tag_merge": "false"}, "merge-tag": {"ceiling": "merge", "tag_merge": "true"}},
    "testing": {"unit": {"tests": "required", "e2e": "skip"}, "unit-e2e": {"tests": "required", "e2e": "required"},
                "manual": {"tests": "manual", "e2e": "skip"}},
    "tests": {"unit": {"tests": "required"}, "manual": {"tests": "manual"}},
    "e2e": {"skip": {"e2e": "skip"}, "e2e": {"e2e": "required"}},
    "nits": {"fix": {"nits": "fix"}, "skip": {"nits": "skip"}},
    "worker": {"default": {"worker_model": ""}, "opus": {"worker_model": "opus"}, "sonnet": {"worker_model": "sonnet"},
               "fable": {"worker_model": "fable"}},
    "verifier": {"default": {"verifier_model": "", "verifier_effort": ""}, "opus-xhigh": {"verifier_model": "opus", "verifier_effort": "xhigh"},
                 "opus-high": {"verifier_model": "opus", "verifier_effort": "high"}, "sonnet-high": {"verifier_model": "sonnet", "verifier_effort": "high"}},
    "session": {"opus-high": {"session_model": "opus", "session_effort": "high"}, "opus-xhigh": {"session_model": "opus", "session_effort": "xhigh"},
                "sonnet-high": {"session_model": "sonnet", "session_effort": "high"}, "fable-high": {"session_model": "fable", "session_effort": "high"}},
    "threads": {"ready-manual": {"thread_mode": "manual", "draft_mr": "false"}, "draft-manual": {"thread_mode": "manual", "draft_mr": "true"},
                "ready-auto": {"thread_mode": "automatic", "draft_mr": "false"}, "draft-auto": {"thread_mode": "automatic", "draft_mr": "true"}},
    "thread-mode": {"manual": {"thread_mode": "manual"}, "automatic": {"thread_mode": "automatic"}},
    "draft-mr": {"ready": {"draft_mr": "false"}, "draft": {"draft_mr": "true"}},
}
CALL_ONE = ("stop", "testing", "tests", "e2e", "nits", "worker")
CALL_TWO = ("verifier", "session", "threads", "thread-mode", "draft-mr")
CACHE_LINE_RE = re.compile(r"([a-z0-9_]+):(.*)\Z")
TICKET_RE = re.compile(r"(?:[A-Za-z][A-Za-z0-9]*-[0-9]+|issue-[0-9]+|none)\Z")
TICKET_WORK_RE = re.compile(r"[a-z0-9][a-z0-9-]*\Z")
SIDE_FIX_FILE = "side-fix-ticket"
ST = VP = NR = None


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


def finish(code, detail="", items=()):
    detail = " ".join(str(detail).split())
    print(code + (" " + detail if detail else ""))
    for line in items:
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


class Once(argparse.Action):
    """Stores a value and refuses the flag a second time."""

    def __call__(self, parser, ns, values, option_string=None):
        seen = ns.__dict__.setdefault("_seen", set())
        if self.dest in seen:
            raise argparse.ArgumentError(self, "given twice")
        seen.add(self.dest)
        setattr(ns, self.dest, values)


class Parser(argparse.ArgumentParser):
    def error(self, message):
        finish("USAGE", message)


def build_parser():
    parser = Parser(prog="run-options.py", allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("owed", allow_abbrev=False)
    for flag in ("--plan", "--note", "--scratchpad"):
        p.add_argument(flag, action=Once)
    p.add_argument("--session", action="store_true")
    p = sub.add_parser("write", allow_abbrev=False)
    for flag in ("--note", "--plan", "--scratchpad"):
        p.add_argument(flag, action=Once, required=True)
    for flag in ("--cache-only", "--partial", "--session"):
        p.add_argument(flag, action="store_true")
    p.add_argument("--answer", action="append", default=[])
    p.add_argument("--set", action="append", default=[], dest="sets")
    p = sub.add_parser("blank", allow_abbrev=False)
    p.add_argument("--scratchpad", action=Once, required=True)
    p.add_argument("--set", action="append", required=True, dest="sets")
    return parser


def own_scratchpad(path) -> str:
    pad = path.rstrip("/") or path
    sid = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    for p in (os.path.abspath(pad), os.path.realpath(pad)):
        if os.path.basename(p) != "scratchpad" or not ST.UUID_RE.match(sid) or os.path.basename(os.path.dirname(p)) != sid:
            raise Stop("REFUSED_SCRATCHPAD", "--scratchpad must be a folder named scratchpad inside a folder named for this session's full id, "
                       "also once its links are resolved")
    return os.path.abspath(pad)


def check_plan(plan):
    if not VP.SLUG_RE.match(plan) or "\n" in plan:
        raise Stop("REFUSED_VALUE", "--plan %s is not a plan slug" % plan)


def cache_name() -> str:
    path = os.path.join(os.path.dirname(HERE), "hooks", "lib", "session-scratchpad.sh")
    try:
        with open(path, encoding="utf-8") as f:
            m = re.search(r"^RUN_OPTIONS_FILE=([A-Za-z0-9._-]+)$", f.read(), re.M)
    except (OSError, UnicodeDecodeError) as e:
        raise Stop("ENV", "cannot read %s: %s" % (path, e)) from None
    if not m:
        raise Stop("ENV", "%s holds no RUN_OPTIONS_FILE line" % path)
    return m.group(1)


def keys_of(fm) -> dict:
    return {k: fm[k] for k in KEYS if k in fm}


def note_record(path, plan) -> dict:
    try:
        return NR.read_note(path, plan)
    except NR.Stop as e:
        raise Stop(e.code if e.code in OUTCOMES else "REFUSED_VALUE", e.detail) from None


def read_cache(pad):
    path = os.path.join(pad, cache_name())
    if not os.path.lexists(path):
        return path, None
    try:
        with open(path, encoding="utf-8") as f:
            return path, f.read().split("\n")
    except (OSError, UnicodeDecodeError) as e:
        raise Stop("ENV", "cannot read %s: %s" % (path, e)) from None


def cache_keys(pad, plan) -> dict:
    _, lines = read_cache(pad)
    if not lines or lines[0] != "plan: %s" % plan:
        return {}
    out = {}
    for line in lines[1:]:
        m = CACHE_LINE_RE.match(line)
        if m and m.group(1) in KEYS:
            out[m.group(1)] = m.group(2).strip()
    return out


def held(note, cache) -> dict:
    # A bare key reads as absent, except the three whose blank means the models file decides.
    h = {k: v for k, v in note.items() if v != "" or k in BLANK_OK}
    for k, v in cache.items():
        if k not in h and (v != "" or k in BLANK_OK):
            h[k] = v
    violations = []
    VP.check_run_options(h, violations)
    if violations:
        raise Stop("REFUSED_VALUE", "a held run option is outside the plan-guide vocabulary: %s" % violations[0])
    return h


def owed(h, session=False) -> dict:
    """Question id -> option id -> the writes of the keys still missing, by plan-guide's Reading rule."""
    ids = []
    if "ceiling" not in h or "tag_merge" not in h:
        ids.append("stop")
    if "tests" not in h and "e2e" not in h:
        ids.append("testing")
    elif "tests" not in h or "e2e" not in h:
        ids.append("tests" if "tests" not in h else "e2e")
    if "nits" not in h:
        ids.append("nits")
    enum_owed = bool(ids)
    if ("session_model" not in h or "session_effort" not in h) and (enum_owed or session):
        ids.append("session")
    if enum_owed:
        if "worker_model" not in h:
            ids.append("worker")
        if "verifier_model" not in h or "verifier_effort" not in h:
            ids.append("verifier")
        if "thread_mode" not in h and "draft_mr" not in h:
            ids.append("threads")
        elif "thread_mode" not in h or "draft_mr" not in h:
            ids.append("thread-mode" if "thread_mode" not in h else "draft-mr")
    # A held key keeps its value, so an option writes only the keys still missing, as stop does under a held ceiling.
    return {q: {o: {k: v for k, v in w.items() if k not in h} for o, w in QUESTIONS[q].items()} for q in ids}


def place(ids) -> list:
    one = [q for q in CALL_ONE if q in ids]
    two = []
    for q in CALL_TWO:
        if q in ids:
            (one if len(one) < 4 else two).append(q)
    return [(1, q) for q in one] + [(2, q) for q in two]


def writes_for(qid, oid, owed_map, h) -> dict:
    options = owed_map[qid] if qid in owed_map else QUESTIONS.get(qid)
    if options is None:
        raise Stop("REFUSED_VALUE", "--answer %s=%s names no question, the questions are %s" % (qid, oid, ", ".join(QUESTIONS)))
    if oid not in options:
        raise Stop("REFUSED_VALUE", "--answer %s=%s names no option of %s, the options are %s" % (qid, oid, qid, ", ".join(options)))
    return dict(options[oid])


def pair(text, flag):
    name, sep, value = text.partition("=")
    if not sep or "\n" in text or "\r" in text:
        raise Stop("REFUSED_VALUE", "%s %s is not one line of the form <name>=<value>" % (flag, text))
    return name, value


def cmd_owed(args):
    if (args.plan is None) != (args.note is None):
        raise Stop("USAGE", "--plan and --note come together or not at all")
    pad = own_scratchpad(args.scratchpad) if args.scratchpad is not None else None
    filled, owed_map = [], owed({}, args.session)
    if args.plan is not None:
        check_plan(args.plan)
        note = keys_of(note_record(args.note, args.plan)["fm"])
        cache = cache_keys(pad, args.plan) if pad else {}
        h = held(note, cache)
        filled = [k for k in KEYS if k in h and h[k] != note.get(k)]
        owed_map = owed(h, args.session)
    tail = "the cache filled %s" % (", ".join(filled) if filled else "no key")
    if not owed_map:
        return "NOTHING_OWED", tail, []
    placed = place(owed_map)
    calls = len({c for c, _ in placed})
    items = ["%d %s %s" % (c, q, " ".join(owed_map[q])) for c, q in placed]
    return "OWED", "%d in %d calls, %s" % (len(placed), calls, tail), items


def answer_writes(args, owed_map, h):
    writes, answered = {}, set()
    for text in args.answer:
        qid, oid = pair(text, "--answer")
        if qid in answered:
            raise Stop("REFUSED_VALUE", "--answer %s is given twice" % qid)
        answered.add(qid)
        if not args.partial and qid not in owed_map:
            raise Stop("NOT_OWED", "the question %s is not owed for this plan" % qid)
        writes.update(writes_for(qid, oid, owed_map, h))
    for text in args.sets:
        key, value = pair(text, "--set")
        if key not in KEYS:
            raise Stop("REFUSED_VALUE", "--set %s is not a run option key, the keys are %s" % (key, ", ".join(KEYS)))
        if value == "" and key not in BLANK_OK:
            raise Stop("REFUSED_VALUE", "--set %s= names no value, only %s may be blank" % (key, ", ".join(BLANK_OK)))
        violations = []
        VP.check_run_options({key: value}, violations)
        if violations:
            raise Stop("REFUSED_VALUE", "--set %s" % violations[0])
        if key in writes:
            raise Stop("NOT_OWED", "--set %s writes a key that another --answer or --set already writes" % key)
        if not args.partial:
            owners = [q for q in owed_map if any(key in w for w in owed_map[q].values())]
            if not owners:
                raise Stop("NOT_OWED", "no owed question writes %s" % key)
        writes[key] = value
    # A question answered through --set needs a --set for each key of it that is still missing.
    answered.update(q for q, opts in owed_map.items() if all(k in writes for w in opts.values() for k in w))
    return writes, answered


def set_lines(fm_lines, writes) -> list:
    lines = list(fm_lines)
    for key in KEYS:
        if key not in writes:
            continue
        line = "%s: %s" % (key, writes[key]) if writes[key] != "" else "%s:" % key
        bare = [i for i, s in enumerate(lines) if re.match(r"%s:\s*\Z" % key, s)]
        if bare:
            lines[bare[0]] = line
            continue
        present = [i for i, s in enumerate(lines) if re.match(r"([a-z0-9_]+):", s) and re.match(r"([a-z0-9_]+):", s).group(1) in KEYS]
        tags = [i for i, s in enumerate(lines) if re.match(r"tags:", s)]
        at = present[-1] + 1 if present else tags[0] if tags else len(lines)
        lines.insert(at, line)
    return lines


def cmd_write(args):
    if args.cache_only and args.partial:
        raise Stop("USAGE", "--cache-only and --partial do not go together")
    pad = own_scratchpad(args.scratchpad)
    check_plan(args.plan)
    if not args.cache_only:
        try:
            NR.lock_note(args.note)
        except NR.Stop as e:
            raise Stop(e.code, e.detail) from None
    note_rec = note_record(args.note, args.plan)
    note = keys_of(note_rec["fm"])
    cache = cache_keys(pad, args.plan)
    h = held(note, cache)
    owed_map = owed(h, args.session)
    writes, answered = answer_writes(args, owed_map, h)
    touched = sorted(k for k in writes if k in h)
    if touched:
        raise Stop("NOT_OWED", "the note or this plan's cache already holds %s" % ", ".join(touched))
    if not args.partial:
        missing = [q for q in owed_map if q not in answered]
        if missing:
            raise Stop("STILL_OWED", "no answer for %s" % ", ".join(missing))
        fills = {k: v for k, v in h.items() if v != note.get(k)}
        writes = dict(fills, **writes)
    note_writes = {k: v for k, v in writes.items() if note.get(k, "") == "" and note.get(k) != v}
    n = 0
    if not args.cache_only and note_writes:
        fm_lines = set_lines(note_rec["fm_lines"], note_writes)
        if fm_lines != note_rec["fm_lines"]:
            try:
                NR.write_note(note_rec, NR.compose(fm_lines, note_rec["body"]))
            except NR.Stop as e:
                raise Stop(e.code if e.code in OUTCOMES else "ENV", e.detail) from None
            n = len(note_writes)
    names = ", ".join(k for k in KEYS if k in note_writes and n) or "no key"
    if args.partial:
        return "WRITTEN", "%d note keys, cache untouched: %s" % (n, names), []
    final = dict(h, **writes)
    lines = ["plan: %s" % args.plan] + [("%s: %s" % (k, final[k])) if final[k] != "" else "%s:" % k for k in KEYS if k in final]
    path = write_cache(pad, lines)
    return "WRITTEN", "%d note keys, cache %s: %s" % (n, path, names), lines


def write_cache(pad, lines, name=None) -> str:
    path = os.path.join(pad, name or cache_name())
    tmp = path + ".tmp"
    try:
        if os.path.lexists(tmp):
            os.unlink(tmp)
        with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600), "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        os.replace(tmp, path)
    except OSError as e:
        raise Stop("ENV", "cannot write %s: %s" % (path, e)) from None
    return path


def blank_value(key, value):
    if value == "":
        return False
    if key == "ticket":
        return bool(TICKET_RE.match(value))
    if key == "ticket_work":
        return bool(TICKET_WORK_RE.match(value))
    violations = []
    VP.check_run_options({key: value}, violations)
    return not violations


def cmd_blank(args):
    pad = own_scratchpad(args.scratchpad)
    given = {}
    for text in args.sets:
        key, value = pair(text, "--set")
        if key not in BLANK_FORM_KEYS:
            raise Stop("REFUSED_VALUE", "--set %s is not a key of the blank cache, the keys are %s" % (key, ", ".join(BLANK_FORM_KEYS)))
        if key in given:
            raise Stop("REFUSED_VALUE", "--set %s is given twice" % key)
        if not blank_value(key, value):
            raise Stop("REFUSED_VALUE", "--set %s=%s is outside the plan-guide vocabulary" % (key, value))
        given[key] = value
    path, lines = read_cache(pad)
    if lines is None or lines == [""]:
        lines = ["plan:"]
    elif lines[-1] == "":
        lines = lines[:-1]
    if lines[0].rstrip() != "plan:":
        if sorted(given) == ["ticket", "ticket_work"] and re.match(r"plan: *\S", lines[0]):
            return "SIDE_FIX", write_cache(pad, ["ticket: %s" % given["ticket"], "ticket_work: %s" % given["ticket_work"]], SIDE_FIX_FILE), []
        raise Stop("PLAN_CACHE", "%s opens with %s, so it stays as it is" % (path, lines[0] or "an empty line"))
    out = list(lines)
    for key in BLANK_FORM_KEYS:
        if key not in given:
            continue
        at = [i for i, s in enumerate(out) if i and CACHE_LINE_RE.match(s) and CACHE_LINE_RE.match(s).group(1) == key]
        line = "%s: %s" % (key, given[key])
        if at:
            out[at[0]] = line
        else:
            out.append(line)
    write_cache(pad, out)
    return "WRITTEN", "cache %s: %s" % (path, ", ".join(k for k in BLANK_FORM_KEYS if k in given)), []


def main(argv=None):
    global ST, VP, NR
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ["--outcomes"]:
        print_outcomes(argv[1:])
    if tuple(sys.version_info[:2]) < MIN_PYTHON:
        finish("ENV_OLD", "python %d.%d below floor %d.%d" % (sys.version_info[0], sys.version_info[1], MIN_PYTHON[0], MIN_PYTHON[1]))
    try:
        ST = load("toolkit_state", "state.py")
        VP = load("toolkit_validate_plan", "validate-plan.py")
        NR = load("toolkit_note_record", "note-record.py")
        NR.VP = VP
        NR.ST = ST
    except Exception as e:
        finish("ENV", "cannot load a file beside run-options.py: %s: %s" % (type(e).__name__, e))
    if sorted(KEYS) != sorted(VP.RUN_OPTION_KEYS):
        finish("ENV", "run-options.py KEYS differs from validate-plan.py RUN_OPTION_KEYS")
    args = build_parser().parse_args(argv)
    try:
        finish(*{"owed": cmd_owed, "write": cmd_write, "blank": cmd_blank}[args.command](args))
    except Stop as e:
        finish(e.code, e.detail)
    except Exception as e:
        finish("ENV", "%s: %s" % (type(e).__name__, e))


if __name__ == "__main__":
    main()
