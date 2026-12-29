#!/usr/bin/env python3
# toolkit-outcomes
"""Builds the plan flow's args file, creates a plan note, fills a plan note from a plan-builder result and gates its status. Usage and codes in docs/scripts.md and on --outcomes."""
from __future__ import annotations

import argparse
import contextlib
import datetime
import glob
import hashlib
import importlib.util
import io
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MIN_PYTHON = (3, 9)
OUTCOMES = {"WRITTEN": 0, "CREATED": 0, "FILLED": 0, "GATE_APPROVE": 0, "GATE_REVIEW": 0, "USAGE": 2, "ENV": 3, "ARGS_MISSING": 10,
            "NOTE_UNREADABLE": 11, "MODELS_FAILED": 12, "REFUSED_VALUE": 13, "REFUSED_SCRATCHPAD": 14, "REFUSED_PATH": 15, "TAKEN": 16,
            "NOTE_EXISTS": 17, "ENV_OLD": 18, "PARENT_UNREADABLE": 19, "VAULT_UNREADABLE": 20, "SUMMARY_REFUSED": 21, "RESULT_UNREADABLE": 22,
            "PLAN_MISMATCH": 23, "TICKET_DIFFERS": 24, "REFUSED_STATUS": 25, "REFUSED_NOTE": 26, "RENDER_INVALID": 27, "NOTE_CHANGED": 28,
            "SUMMARY_MISSING": 29, "SUMMARY_SHAPE": 30, "SUMMARY_STALE": 31}
EVERY = ("ENV_OLD", "USAGE", "ENV")
RESULT_CODES = ("SUMMARY_MISSING", "SUMMARY_SHAPE", "SUMMARY_STALE", "SUMMARY_REFUSED", "RESULT_UNREADABLE", "PLAN_MISMATCH")
SUBCOMMANDS = {"args": ("WRITTEN", "ARGS_MISSING", "NOTE_UNREADABLE", "MODELS_FAILED", "REFUSED_VALUE", "REFUSED_SCRATCHPAD", "REFUSED_PATH"),
               "new": ("CREATED", "TAKEN", "NOTE_EXISTS", "PARENT_UNREADABLE", "REFUSED_VALUE", "VAULT_UNREADABLE", "REFUSED_PATH",
                       "REFUSED_SCRATCHPAD", "NOTE_UNREADABLE"),
               "fill": ("FILLED",) + RESULT_CODES + ("TICKET_DIFFERS", "REFUSED_VALUE", "REFUSED_STATUS", "REFUSED_NOTE", "RENDER_INVALID",
                                                     "REFUSED_PATH", "REFUSED_SCRATCHPAD", "NOTE_UNREADABLE", "NOTE_CHANGED"),
               "gate": ("GATE_APPROVE", "GATE_REVIEW") + RESULT_CODES + ("REFUSED_VALUE", "REFUSED_STATUS", "REFUSED_PATH", "REFUSED_SCRATCHPAD",
                                                                         "NOTE_UNREADABLE", "NOTE_CHANGED")}
# plan-builder.js holds the same table, and verify.sh holds the two equal.
SECTIONS = (("objective", "Objective"), ("plainLanguageSummary", "Plain Language Summary"),
            ("currentContext", "Current Context"), ("assumptions", "Assumptions"),
            ("affectedFiles", "Affected Files"), ("implementationSteps", "Implementation Steps"),
            ("validationSteps", "Validation Steps"), ("risks", "Risks"),
            ("rollbackNotes", "Rollback Notes"), ("openQuestions", "Open Questions"),
            ("relatedTopics", "Related Topics"))
GRILL_LINE = "Agreed in the grill:"
GRILL_CHECK_LINE = "Agreed in the grill check:"
GRILL_TAIL = ("Where a grill answer changes the brief or the known evidence above, the answer holds.",
              "The plan's Current Context repeats this block under the same line, and its Implementation Steps write the block's glossary terms "
              "and decisions as glossary and ADR files on the plan branch, at the locations doctrine/repo-artifacts.md defines.",
              "Name each new decision record by its kebab title with NNNN in place of its number. The step that writes the file takes the number "
              "as max-plus-one over docs/decisions/ on the plan branch, and one Validation Step finds the file by its title and fails on a number "
              "two files share or on a number not above the highest number on the default branch.")
CRAWL_LINE = "Crawl checked the brief against the repo. Where these sections correct the brief, the correction holds."
PARENT_LINE = "The parent plan's grill check settled these points before the work was split. They are settled."
WORK_LINE = "The expedition's stage 3 grill settled these points. They are settled."
E2E_LINE = ("End-to-end tests are required: mark each Validation Step that needs the running local stack with [e2e] directly after its "
            "number.")
FIRST_CHILD_LINE = ("The parent note's Current Context holds the grill check block. This plan's Implementation Steps write that block's glossary "
                    "terms and decisions as glossary and ADR files on this plan's branch, each decision record named by its kebab title and "
                    "numbered when the file is written.")
CRAWL_SECTIONS = ("Current Context", "Assumptions", "Open Questions")
STALE = "Written against an earlier draft, re-check against the final plan."
ORIGIN_NOTICE = "origin unreachable, branch kept without ticket"
NEW_BUSY = "another call holds this plan name or its note, nothing was written, run the same call again"
RUN_ID_RE = re.compile(r"^wf_[A-Za-z0-9-]+$")
SUMMARY_MAX = 16 * 1024 * 1024
RESULT_MAX = 16 * 1024 * 1024
H2_RE = re.compile(r"^##\s")  # the line validate-plan.py section() ends a section on
OPEN_STATUSES = ("planning", "review")  # the only statuses fill and gate write to
YAML_INDICATORS = "-?:,[]{}#&*!|>'\"%@`"
# The fence line validate-plan.py fence_mask() reads.
FENCE_RE = re.compile(r"^[ \t]*(`{3,}|~{3,})[ \t]*(\S*)[ \t]*$")
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
NOTE_NAME_RE = re.compile(r"^plan - ([a-z0-9][a-z0-9-]*)\.md$")
BUILDER = ""  # run-files.py RUNNERS["plan-flow"], set in main()
PLACEHOLDER_RE = re.compile(r"^\s*(?:[-*]|[0-9]+\.)?\s*(?:TBD|TODO|\.\.\.)?\s*$", re.I)  # a template line that holds no step
ARGS_KEYS: tuple = ()
ST = VP = VB = NR = RF = RO = RC = PN = OBS = SO = WF = None


class Stop(Exception):
    def __init__(self, code, detail="", notes=()):
        super().__init__(detail)
        self.code, self.detail, self.notes = code, detail, list(notes)


def load(name, rel):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, rel))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def one_line(text) -> str:
    return " ".join(str(text).split())


def finish(code, detail="", notes=(), lines=(), command=None):
    if command is not None and code not in SUBCOMMANDS[command] and code not in EVERY:
        code, detail, notes, lines = "ENV", "%s is not a code of %s: %s" % (code, command, detail), (), ()
    print(code + (" " + one_line(detail) if detail else ""))
    for note in notes:
        print("note: %s" % one_line(note))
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
    parser = Parser(prog="plan-note.py", allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True, parser_class=Parser)
    p = sub.add_parser("args", allow_abbrev=False)
    for flag in ("--scratchpad", "--plan"):
        p.add_argument(flag, required=True)
    for flag in ("--repo-root", "--repo-name", "--brief-note", "--brief-file", "--recall-file", "--evidence-file", "--note", "--ticket", "--type",
                 "--no-ticket-token", "--approve-if", "--worker-model", "--verifier-model", "--verifier-effort", "--grill-file"):
        p.add_argument(flag)
    p.add_argument("--max-rounds", type=int)
    for flag in ("--crawl-sections", "--e2e-required", "--skip-discovery", "--add-grill"):
        p.add_argument(flag, action="store_true")
    p = sub.add_parser("new", allow_abbrev=False)
    for flag in ("--repo", "--plan"):
        p.add_argument(flag, required=True)
    for flag in ("--date", "--ticket", "--parent-note", "--scratchpad", "--objective-file", "--context-file", "--assumptions-file"):
        p.add_argument(flag)
    p.add_argument("--first-child", action="store_true")
    for name in ("fill", "gate"):
        p = sub.add_parser(name, allow_abbrev=False)
        for flag in ("--note", "--scratchpad", "--args"):
            p.add_argument(flag, required=True)
        source = p.add_mutually_exclusive_group(required=True)
        source.add_argument("--run")
        source.add_argument("--result")
        if name == "fill":
            p.add_argument("--repo-root", required=True)
            p.add_argument("--ticket")
            p.add_argument("--no-ticket-token")
    return parser


def under(path, folder) -> bool:
    real, top = os.path.realpath(path), os.path.realpath(folder)
    return real == top or real.startswith(top.rstrip(os.sep) + os.sep)


def notes_root() -> str:
    try:
        root = NR.notes_root()
    except NR.Stop as e:
        raise Stop("VAULT_UNREADABLE", e.detail) from None
    if not os.path.isdir(root):
        raise Stop("VAULT_UNREADABLE", "the notes root %s is not a folder" % root)
    return root


def plans_folder() -> str:
    return os.path.join(notes_root(), ST.PLAN_FOLDER)


def scratchpad(path) -> str:
    try:
        return RF.own_scratchpad(path)
    except RF.Stop as e:
        raise Stop(e.code, e.detail) from None


def check_paths(notes, files, pad):
    """REFUSED_PATH for a note path outside the notes root's Projects folder or a file path outside the scratchpad."""
    if any(v is not None for _, v in notes):
        top = plans_folder()
        for flag, v in notes:
            if v is not None and not under(v, top):
                raise Stop("REFUSED_PATH", "%s %s is not under the notes root's %s folder" % (flag, v, ST.PLAN_FOLDER))
    for flag, v in files:
        if v is not None and (pad is None or not under(v, pad)):
            raise Stop("REFUSED_PATH", "%s %s is not inside the --scratchpad folder" % (flag, v))


def value_ok(v) -> bool:
    return (isinstance(v, str) and v != "" and OBS.safe_text(v) and not any(ord(c) < 0x20 or c == "\x7f" for c in v)
            and v[0] not in YAML_INDICATORS and ": " not in v and " #" not in v and not v.endswith(":"))


def check_value(key, v):
    if not value_ok(v):
        raise Stop("REFUSED_VALUE", "the %s value is not plain one-line text, or it starts with a YAML indicator or holds a YAML separator" % key)


def read_file(path, code, limit=None) -> str:
    try:
        if not os.path.isfile(path):
            raise Stop(code, "%s is not a regular file" % path)
        if limit is not None and os.path.getsize(path) > limit:
            raise Stop(code, "%s is larger than %d bytes" % (path, limit))
        with open(path, encoding="utf-8") as f:
            return f.read().replace("\r\n", "\n")
    except (OSError, UnicodeDecodeError) as e:
        raise Stop(code, "%s: %s" % (path, e)) from None


def read_json(path, code, limit=None) -> dict:
    try:
        obj = json.loads(read_file(path, code, limit))
    except ValueError as e:
        raise Stop(code, "%s is not JSON: %s" % (path, e)) from None
    if not isinstance(obj, dict):
        raise Stop(code, "%s holds no JSON object" % path)
    return obj


def note_plan(path) -> str:
    m = NOTE_NAME_RE.match(os.path.basename(path))
    if not m:
        raise Stop("NOTE_UNREADABLE", "%s is not a file named plan - <plan>.md" % path)
    return m.group(1)


def read_note(path, plan=None, code="NOTE_UNREADABLE", refused=None) -> dict:
    try:
        return NR.read_note(path, plan or note_plan(path))
    except NR.Stop as e:
        raise Stop(refused if refused and e.code == "REFUSED_NOTE" else code, e.detail) from None
    except Stop as e:
        raise Stop(code, e.detail) from None


def body_of(text) -> list:
    m = re.match(r"---\n.*?\n---\n", text, re.S)
    return (text[m.end():] if m else text).split("\n")


def spans(lines) -> tuple:
    """Heading title -> (heading line, end line) of each unfenced ## section, and the titles that appear twice."""
    mask = VP.fence_mask(lines)
    heads = [i for i, l in enumerate(lines) if not mask[i] and H2_RE.match(l)]
    found, twice = {}, []
    for n, i in enumerate(heads):
        title = lines[i][2:].strip()
        if title in found:
            twice.append(title)
            continue
        found[title] = (i, heads[n + 1] if n + 1 < len(heads) else len(lines))
    return found, twice


def section_text(lines, title):
    found, _ = spans(lines)
    if title not in found:
        return None
    i, end = found[title]
    return "\n".join(lines[i + 1:end]).strip("\n")


def block_after(lines, marker):
    """The block from the first unfenced line that starts with marker to the next heading, or None."""
    mask = VP.fence_mask(lines)
    start = next((i for i, l in enumerate(lines) if not mask[i] and l.strip().startswith(marker)), None)
    if start is None:
        return None
    end = next((j for j in range(start + 1, len(lines)) if not mask[j] and re.match(r"#{1,6}\s", lines[j])), len(lines))
    return "\n".join(lines[start:end]).rstrip()


def open_fence(lines):
    """The closing line an unclosed fence at the end of lines needs, or None, by fence_mask()'s rule."""
    fence = None
    for line in lines:
        m = FENCE_RE.match(line)
        if not m:
            continue
        ch, n = m.group(1)[0], len(m.group(1))
        if fence is None:
            fence = (ch, n)
        elif ch == fence[0] and n >= fence[1] and m.group(2) == "":
            fence = None
    return fence[0] * fence[1] if fence else None


def render(text, notices) -> list:
    """Section text with unfenced ## lines demoted and an unclosed fence closed."""
    lines = text.replace("\r\n", "\n").split("\n")
    while lines and not lines[0].strip():
        lines.pop(0)
    while lines and not lines[-1].strip():
        lines.pop()
    mask = VP.fence_mask(lines)
    out = []
    for line, fenced in zip(lines, mask):
        if not fenced and H2_RE.match(line):
            line = "#" + line
            add(notices, "heading demoted")
        out.append(line)
    closer = open_fence(out)
    if closer:
        out.append(closer)
        add(notices, "fence closed")
    if out and VP.fence_mask(out + ["x"])[-1]:
        raise Stop("RENDER_INVALID", "a section still ends inside a fence")
    return out


def add(notices, notice):
    if notice not in notices:
        notices.append(notice)


def item(text) -> str:
    return re.sub(r"\s*[\r\n]+\s*", " ", str(text)).strip()


def today() -> str:
    return datetime.date.today().isoformat()


def key_at(fm_lines, key):
    return next((i for i, l in enumerate(fm_lines) if re.match(r"%s:(\s|$)" % re.escape(key), l)), None)


def set_key(fm_lines, key, value) -> list:
    at = key_at(fm_lines, key)
    if at is None:
        raise Stop("RENDER_INVALID", "the frontmatter has no %s key" % key)
    return fm_lines[:at] + ["%s: %s" % (key, value) if value != "" else "%s:" % key] + fm_lines[at + 1:]


def set_list(fm_lines, key, values) -> list:
    at = key_at(fm_lines, key)
    if at is None:
        raise Stop("RENDER_INVALID", "the frontmatter has no %s key" % key)
    end = at + 1
    while end < len(fm_lines) and fm_lines[end][:1] in (" ", "\t"):
        end += 1
    return fm_lines[:at] + ["%s:" % key] + ["  - %s" % v for v in values] + fm_lines[end:]


def blank(v) -> bool:
    return v in ("", "[]", []) or v is None


def models(worker, verifier, effort) -> tuple:
    argv = ["bash", os.path.join(HERE, "resolve-models.sh")]
    for flag, v in (("--worker-model", worker), ("--verifier-model", verifier), ("--verifier-effort", effort)):
        if v:
            argv += [flag, v]
    try:
        done = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True, timeout=60)
    except (OSError, subprocess.SubprocessError) as e:
        raise Stop("MODELS_FAILED", "%s: %s" % (type(e).__name__, e)) from None
    if done.returncode != 0:
        raise Stop("MODELS_FAILED", "resolve-models.sh exit %d: %s" % (done.returncode, done.stderr.strip()))
    try:
        agents = json.loads(done.stdout).get("agents")
    except (ValueError, AttributeError):
        agents = None
    if not isinstance(agents, dict) or not agents:
        raise Stop("MODELS_FAILED", "resolve-models.sh printed no agents object")
    return agents, [l for l in done.stderr.splitlines() if l.strip()]


def launch(repo_root) -> str:
    own = os.path.join(repo_root, "plugins", "toolkit", "workflows", BUILDER)
    if os.path.isfile(own):
        return "script %s" % own
    return "name toolkit:%s fallback %s" % (BUILDER[:-len(".js")], os.path.join(os.path.dirname(HERE), "workflows", BUILDER))


def write_args(path, obj) -> str:
    data = json.dumps({k: obj[k] for k in ARGS_KEYS if k in obj}, ensure_ascii=False, indent=2).encode("utf-8")
    try:
        RF.check_args(data)
    except RF.Stop as e:
        raise Stop("REFUSED_VALUE", e.detail) from None
    tmp = path + ".tmp"
    if os.path.lexists(tmp):
        os.unlink(tmp)
    with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600), "wb") as f:
        f.write(data)
    os.replace(tmp, path)
    return hashlib.sha256(data).hexdigest()


def evidence(args) -> str:
    parts = [read_file(args.evidence_file, "NOTE_UNREADABLE").strip()] if args.evidence_file else []
    if args.note is None:
        return "\n\n".join(p for p in parts if p)
    note = read_note(args.note, args.plan)
    if args.crawl_sections:
        parts.append(CRAWL_LINE)
        for title in CRAWL_SECTIONS:
            text = section_text(note["body"], title)
            parts.append("### %s" % title + ("\n\n" + text if text else ""))
    here = os.path.dirname(os.path.realpath(args.note))
    parent = note["fm"].get("parent")
    if isinstance(parent, str) and parent:
        lines = body_of(read_file(os.path.join(here, "plan - %s.md" % parent), "NOTE_UNREADABLE"))
        block = block_after((section_text(lines, "Current Context") or "").split("\n"), GRILL_CHECK_LINE)
        if block:
            parts += [PARENT_LINE, block]
    works = sorted(n for n in os.listdir(here) if n.startswith("work - ") and n.endswith(".md"))
    if len(works) > 1:
        raise Stop("NOTE_UNREADABLE", "two or more work notes sit beside the note: %s" % ", ".join(works))
    if works:
        block = block_after(body_of(read_file(os.path.join(here, works[0]), "NOTE_UNREADABLE")), GRILL_CHECK_LINE)
        if block:
            parts += [WORK_LINE, block]
    return "\n\n".join(p for p in parts if p)


def cmd_args(args):
    if not VP.SLUG_RE.match(args.plan) or "\n" in args.plan:
        raise Stop("REFUSED_VALUE", "--plan %s is not a plan slug" % args.plan)
    pad = scratchpad(args.scratchpad)
    path = RF.file_path("plan-flow", "args", args.plan, pad)
    if args.add_grill:
        extra = [f for f in ("repo_root", "repo_name", "brief_note", "brief_file", "recall_file", "evidence_file", "note", "ticket", "type",
                             "no_ticket_token", "approve_if", "max_rounds", "worker_model", "verifier_model", "verifier_effort")
                 if getattr(args, f) is not None] + [f for f in ("crawl_sections", "e2e_required", "skip_discovery") if getattr(args, f)]
        if extra:
            raise Stop("USAGE", "--add-grill takes only --scratchpad, --plan and --grill-file, not --%s" % extra[0].replace("_", "-"))
        if args.grill_file is None:
            raise Stop("ARGS_MISSING", "--add-grill needs --grill-file")
        check_paths((), (("--grill-file", args.grill_file),), pad)
        if not os.path.lexists(path):
            raise Stop("ARGS_MISSING", "no args file at %s, run plan-note.py args first" % path)
        obj = read_json(path, "NOTE_UNREADABLE")
        block = read_file(args.grill_file, "NOTE_UNREADABLE").strip("\n")
        if not block.split("\n")[0].strip() == GRILL_LINE:
            raise Stop("REFUSED_VALUE", "--grill-file must open with the line %s" % GRILL_LINE)
        obj["grill"] = block + "\n" + "\n".join(GRILL_TAIL)
        root = obj.get("repoRoot") if isinstance(obj.get("repoRoot"), str) else ""
        return "WRITTEN", "%s sha256 %s launch %s" % (path, write_args(path, obj), launch(root)), []
    lacking = [f for f in ("repo_root", "repo_name", "recall_file", "ticket", "type", "worker_model", "verifier_model", "verifier_effort")
               if getattr(args, f) is None]
    if args.brief_note is None and args.brief_file is None:
        lacking.append("brief_note or brief_file")
    if lacking:
        raise Stop("ARGS_MISSING", "args needs --%s" % ", --".join(n.replace("_", "-") for n in lacking))
    if args.brief_note is not None and args.brief_file is not None:
        raise Stop("USAGE", "--brief-note and --brief-file do not go together")
    if args.crawl_sections and args.note is None:
        raise Stop("USAGE", "--crawl-sections needs --note")
    if args.grill_file is not None:
        raise Stop("USAGE", "--grill-file goes only with --add-grill")
    if not OBS.abs_ok(args.repo_root) or not os.path.isdir(args.repo_root):
        raise Stop("REFUSED_VALUE", "--repo-root must be an absolute path to a folder")
    if not OBS.DIR_RE.fullmatch(args.repo_name):
        raise Stop("REFUSED_VALUE", "--repo-name must match %s" % OBS.DIR_RE.pattern)
    if not PN.TYPE_RE.match(args.type):
        raise Stop("REFUSED_VALUE", "--type must be lowercase letters")
    if args.no_ticket_token is not None and not PN.TOKEN_RE.match(args.no_ticket_token):
        raise Stop("REFUSED_VALUE", "--no-ticket-token must be letters and digits joined by single hyphens")
    if args.approve_if is not None and (not args.approve_if.strip() or "\n" in args.approve_if or "\r" in args.approve_if):
        raise Stop("REFUSED_VALUE", "--approve-if must be one non-empty line")
    if args.max_rounds is not None and args.max_rounds < 0:
        raise Stop("REFUSED_VALUE", "--max-rounds must be 0 or more")
    check_paths((("--note", args.note), ("--brief-note", args.brief_note)),
                (("--brief-file", args.brief_file), ("--recall-file", args.recall_file), ("--evidence-file", args.evidence_file)), pad)
    ticket = normalise(args.ticket)
    if args.brief_note is not None:
        try:
            brief = VB.brief_text(args.brief_note)
        except (OSError, UnicodeDecodeError) as e:
            raise Stop("NOTE_UNREADABLE", "%s: %s" % (args.brief_note, e)) from None
    else:
        brief = read_file(args.brief_file, "NOTE_UNREADABLE")
    _, branch, _ = PN.branch_rule(args.plan, args.type, ticket, args.no_ticket_token, None, False, None)
    lines = ["Ticket: %s. The branch is %s." % (ticket, branch) if ticket != "none" else "No ticket. The branch is %s." % branch]
    if args.e2e_required:
        lines.append(E2E_LINE)
    known = evidence(args)
    if args.skip_discovery and not known:
        raise Stop("REFUSED_VALUE", "--skip-discovery needs non-blank known evidence")
    agents, warnings = models(args.worker_model, args.verifier_model, args.verifier_effort)
    obj = {"brief": brief.rstrip("\n") + "\n\n" + "\n".join(lines), "repoRoot": os.path.abspath(args.repo_root), "repoName": args.repo_name,
           "planName": args.plan, "recallHits": read_file(args.recall_file, "NOTE_UNREADABLE").strip("\n") or "none", "models": agents}
    if known:
        obj["knownEvidence"] = known
    if args.approve_if is not None:
        obj["approveIf"] = args.approve_if.strip()
    if args.max_rounds is not None:
        obj["maxRounds"] = args.max_rounds
    if args.skip_discovery:
        obj["skipDiscovery"] = True
    return "WRITTEN", "%s sha256 %s launch %s" % (path, write_args(path, obj), launch(obj["repoRoot"])), ["note: resolver: " + w for w in warnings]


def normalise(value) -> str:
    try:
        return PN.normalise_ticket(value)
    except PN.Stop as e:
        raise Stop(e.code, e.detail) from None


def cmd_new(args):
    if not VP.SLUG_RE.match(args.plan) or "\n" in args.plan:
        raise Stop("REFUSED_VALUE", "--plan %s is not a plan slug" % args.plan)
    if not OBS.DIR_RE.fullmatch(args.repo):
        raise Stop("REFUSED_VALUE", "--repo must match %s" % OBS.DIR_RE.pattern)
    date = args.date if args.date is not None else today()
    try:
        if not DATE_RE.match(date):
            raise ValueError(date)
        datetime.date.fromisoformat(date)
    except ValueError:
        raise Stop("REFUSED_VALUE", "--date must be a YYYY-MM-DD date") from None
    if args.first_child and args.parent_note is None:
        raise Stop("USAGE", "--first-child needs --parent-note")
    files = (("--objective-file", args.objective_file), ("--context-file", args.context_file), ("--assumptions-file", args.assumptions_file))
    if any(v is not None for _, v in files) and args.scratchpad is None:
        raise Stop("USAGE", "--scratchpad is required with --objective-file, --context-file or --assumptions-file")
    pad = scratchpad(args.scratchpad) if args.scratchpad is not None else None
    ticket = normalise(args.ticket) if args.ticket is not None else ""
    check_paths((("--parent-note", args.parent_note),), files, pad)
    root = notes_root()
    fm = [("type", "plan"), ("date", date), ("created", date), ("updated", date), ("project", args.repo), ("repo", args.repo), ("plan", args.plan)]
    copied, first = {}, False
    if args.parent_note is not None:
        parent = read_note(args.parent_note, code="PARENT_UNREADABLE")
        pfm = parent["fm"]
        if ticket and ticket == pfm.get("ticket"):
            raise Stop("REFUSED_VALUE", "a child never inherits the parent's ticket")
        fm.append(("parent", pfm["plan"]))
        copied = {k: pfm[k] for k in RO.KEYS if isinstance(pfm.get(k), str) and pfm[k] != ""}
        cc = (section_text(parent["body"], "Current Context") or "").split("\n")
        first = args.first_child and block_after(cc, GRILL_CHECK_LINE) is not None
        folder = os.path.dirname(os.path.realpath(args.parent_note))
    else:
        try:
            cfg = ST.vault_config()
        except ST.Outcome as e:
            raise Stop("VAULT_UNREADABLE", e.detail) from None
        template = cfg.get("plan_folder_template") if cfg else None
        if not isinstance(template, str) or not template:
            raise Stop("VAULT_UNREADABLE", "the vault config holds no plan_folder_template string")
        filled = template.replace("{repo_name}", args.repo).replace("{date}", date).replace("{plan_name}", args.plan)
        folder = os.path.join(cfg["vault_path"].rstrip("/"), filled)
    fm += [("status", "planning"), ("approved", ""), ("tool", "Claude Code"), ("branch", ""), ("ticket", ticket)]
    fm += [(k, "") for k in VP.REQUIRED_KEYS if k not in dict(fm)]
    for key, v in list(fm) + list(copied.items()):
        if v != "":
            check_value(key, v)
    lock(NR.lock_plan_name, args.plan, new=True)
    hit = PN.taken(args.plan, "plan")
    if hit:
        raise Stop("TAKEN", "%s %s" % (args.plan, os.path.join(PN.notes_root(), hit)))
    dest = os.path.join(folder, "plan - %s.md" % args.plan)
    check_paths((("the note path", dest),), (), None)
    order = {k: n for n, k in enumerate(VP.REQUIRED_KEYS)}
    order["parent"] = order["plan"] + 0.5
    fm_lines = ["%s: %s" % (k, v) if v != "" else "%s:" % k for k, v in sorted(fm, key=lambda kv: order[kv[0]])]
    fm_lines = RO.set_lines(fm_lines, copied) if copied else fm_lines
    texts = {"Objective": args.objective_file, "Current Context": args.context_file, "Assumptions": args.assumptions_file}
    heads = ["Objective", VP.PLAIN_LANGUAGE_SUMMARY_HEADING] + [h for h in VP.REQUIRED_HEADINGS if h != "Objective"]
    body, notices = ["# Plan: %s" % args.plan, ""], []
    for h in heads:
        lines = render(read_file(texts[h], "NOTE_UNREADABLE"), notices) if texts.get(h) else []
        if h == "Current Context" and first:
            lines = [FIRST_CHILD_LINE] + ([""] + lines if lines else [])
        body += ["## " + h, ""] + (lines + [""] if lines else [])
    os.makedirs(folder, exist_ok=True)
    lock(NR.lock_note, dest, new=True)
    rel = os.path.relpath(os.path.join(os.path.realpath(folder), os.path.basename(dest)), root)
    write({"rel": rel, "sha": None, "root": root}, NR.compose(fm_lines, body))
    return "CREATED", os.path.join(root, rel), ["note: " + n for n in notices]


def lock(take, target, new=False):
    """Takes a note-record.py lock, so a lock wait on new, which has no NOTE_CHANGED, stops with ENV and NEW_BUSY."""
    try:
        take(target)
    except NR.Stop as e:
        raise Stop("ENV" if new else e.code, NEW_BUSY if new and e.code == "NOTE_CHANGED" else e.detail) from None


def write(note, text):
    try:
        NR.write_note(note, text)
    except NR.Stop as e:
        raise Stop(e.code if e.code in OUTCOMES else "ENV", e.detail) from None


def need(cond, field):
    if not cond:
        raise Stop("SHAPE", field)


def strings(v) -> bool:
    return isinstance(v, list) and all(isinstance(x, str) for x in v)


def objects(v, keys) -> bool:
    return isinstance(v, list) and all(isinstance(x, dict) and all(isinstance(x.get(k), str) for k in keys) for x in v)


def shape(result, kind):
    """Stop SHAPE naming the first field the subcommand reads that is missing or of the wrong type."""
    if kind == "fill":
        plan = result.get("plan")
        need(isinstance(plan, dict), "plan")
        for key, _ in SECTIONS:
            need(isinstance(plan.get(key), str), "plan.%s" % key)
        need(isinstance(result.get("branch"), str), "branch")
        for key in ("relatedTopics", "tripwires", "walkAway"):
            need(strings(result.get(key)), key)
        need(objects(result.get("openObjections"), ("section", "claim", "fix")), "openObjections")
        cold = result.get("coldObjections")
        need(cold is None or (objects(cold, ("section", "claim")) and all(isinstance(x.get("material"), bool) for x in cold)), "coldObjections")
        need(isinstance(result.get("critiqueStale"), bool), "critiqueStale")
        return
    judged = result.get("approveIf", 0)
    need(judged is None or (isinstance(judged, dict) and isinstance(judged.get("meets"), bool) and strings(judged.get("reasons"))
                            and strings(judged.get("unmetGoals"))), "approveIf")
    for key in ("blocked", "incomplete"):
        need(strings(result.get(key)), key)
    disc = result.get("discovery")
    need(isinstance(disc, dict) and strings(disc.get("areas")) and strings(disc.get("uncovered")), "discovery")
    need(isinstance(result.get("finalVerdict"), str), "finalVerdict")
    need(result.get("coldVerdict", 0) is None or isinstance(result.get("coldVerdict"), str), "coldVerdict")


def args_sha(obj) -> str:
    cut = {k: obj[k] for k in ARGS_KEYS if k in obj}
    return hashlib.sha256(json.dumps(cut, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode("utf-8")).hexdigest()


def latest_launch(plan, run_id):
    try:
        code, detail, records = RF.cmd_show(argparse.Namespace(plan=plan, family="plan-flow"))
    except RF.Stop as e:
        raise Stop("REFUSED_VALUE", e.detail) from None
    except (ST.Outcome, ST.sqlite3.Error, OSError, ValueError, KeyError) as e:
        raise Stop("ENV", "the workflow-run fact cannot be read: %s: %s" % (type(e).__name__, getattr(e, "detail", "") or e)) from None
    if code == "NO_RUN":
        raise Stop("SUMMARY_MISSING", "no plan-flow launch is recorded for %s, so no summary can be read as current" % plan)
    if code not in ("RUN", "STALE_SCRIPT") or not records or records[0].get("run_id") != run_id:
        raise Stop("REFUSED_VALUE", "--run %s is not the latest plan-flow run recorded for %s: %s %s" % (run_id, plan, code, one_line(detail)[:200]))
    return datetime.datetime.strptime(records[0]["at"], ST.TS_FORM).replace(tzinfo=datetime.timezone.utc).timestamp()


def from_summary(run_id, args_obj, plan, kind) -> dict:
    if not RUN_ID_RE.match(run_id):
        raise Stop("REFUSED_VALUE", "--run %s is not a workflow run id" % run_id)
    at = latest_launch(plan, run_id)
    top = os.path.realpath(ST.projects_dir())
    matches = sorted(glob.glob(os.path.join(glob.escape(ST.projects_dir()), "*", "*", "workflows", run_id + ".json")))
    if not matches:
        raise Stop("SUMMARY_MISSING", "no run summary for %s under the projects root" % run_id)
    if len(matches) > 1:
        raise Stop("SUMMARY_REFUSED", "ambiguous, %d run summaries carry the id %s" % (len(matches), run_id))
    real = os.path.realpath(matches[0])
    parts = os.path.relpath(real, top).split(os.sep)
    if len(parts) != 4 or parts[2:] != ["workflows", run_id + ".json"] or any(p in ("", ".", "..") for p in parts):
        raise Stop("SUMMARY_REFUSED", "the run summary %s is not <slug>/<session>/workflows/%s.json under the projects root" % (matches[0], run_id))
    if not os.path.isfile(real) or os.path.getsize(real) > SUMMARY_MAX:
        raise Stop("SUMMARY_REFUSED", "the run summary %s is not a regular file of at most %d bytes" % (matches[0], SUMMARY_MAX))
    try:
        summary = read_json(real, "SUMMARY_SHAPE")
    except Stop as e:
        raise Stop("SUMMARY_SHAPE", e.detail) from None
    script = summary.get("scriptPath")
    if not isinstance(script, str):
        raise Stop("SUMMARY_SHAPE", "the run summary lacks scriptPath")
    if os.path.basename(script) != BUILDER:
        raise Stop("SUMMARY_REFUSED", "the run summary names the script %s, not %s" % (os.path.basename(script), BUILDER))
    recorded = RC.recorded_args(summary)
    if not isinstance(recorded, dict):
        raise Stop("SUMMARY_SHAPE", "the run summary lacks args")
    ended = RC.ended_at(summary)
    if ended is None:
        raise Stop("SUMMARY_SHAPE", "the run summary lacks timestamp")
    if recorded.get("discoveryOnly") is True:
        raise Stop("SUMMARY_STALE", "discovery run")
    if ended <= at:
        raise Stop("SUMMARY_STALE", "older than this launch")
    if args_sha(recorded) != args_sha(args_obj):
        raise Stop("SUMMARY_STALE", "other args")
    if summary.get("status") != "completed":
        raise Stop("SUMMARY_REFUSED", "the run summary's status is %s, not completed" % one_line(summary.get("status"))[:40])
    result = summary.get("result")
    if not isinstance(result, dict):
        raise Stop("SUMMARY_SHAPE", "the run summary lacks result")
    try:
        shape(result, kind)
    except Stop as e:
        raise Stop("SUMMARY_SHAPE", "the run summary's result lacks %s" % e.detail) from None
    return result


def load_result(run_id, result_file, args_file, kind, plan) -> tuple:
    args_obj = read_json(args_file, "RESULT_UNREADABLE")
    if args_obj.get("planName") != plan:
        raise Stop("PLAN_MISMATCH", "the args file names the plan %s, not %s" % (one_line(args_obj.get("planName"))[:80], plan))
    if run_id is not None:
        return from_summary(run_id, args_obj, plan, kind), args_obj
    obj = read_json(result_file, "RESULT_UNREADABLE", RESULT_MAX)
    if not (isinstance(obj.get("planName"), str) and isinstance(obj.get("result"), dict)):
        raise Stop("RESULT_UNREADABLE", "the result file must hold a string planName and an object result")
    if obj["planName"] != plan:
        raise Stop("PLAN_MISMATCH", "the result file names the plan %s, not %s" % (one_line(obj["planName"])[:80], plan))
    try:
        shape(obj["result"], kind)
    except Stop as e:
        raise Stop("RESULT_UNREADABLE", "the result lacks %s" % e.detail) from None
    return obj["result"], args_obj


def open_note(args, kind) -> tuple:
    pad = scratchpad(args.scratchpad)
    files = (("--args", args.args), ("--result", args.result))
    check_paths((("--note", args.note),), files, pad)
    lock(NR.lock_note, args.note)
    note = read_note(args.note, refused="REFUSED_NOTE" if kind == "fill" else None)
    status = note["fm"].get("status")
    if status not in OPEN_STATUSES:
        raise Stop("REFUSED_STATUS", "the note is %s" % one_line(status)[:40])
    return note


def grill_block(args_obj):
    lines = args_obj.get("grill").split("\n") if isinstance(args_obj.get("grill"), str) else []
    while lines and lines[-1] in GRILL_TAIL:
        lines.pop()
    return "\n".join(lines).strip("\n") or None


def has_line(lines, text) -> bool:
    mask = VP.fence_mask(lines)
    return any(not m and l.strip() == text for l, m in zip(lines, mask))


def branch_for(note, result, ticket, token, repo_root, notices) -> str:
    plan, given = note["fm"]["plan"], note["fm"].get("branch")
    keep = isinstance(given, str) and given != ""
    try:
        code, branch, notes = PN.branch_rule(plan, "feat", ticket, token, given if keep else result["branch"], keep, repo_root if keep else None)
    except PN.Stop as e:
        raise Stop("ENV", "%s %s" % (e.code, e.detail)) from None
    except OSError as e:
        raise Stop("ENV", "git in %s: %s" % (repo_root, e)) from None
    if code == "ORIGIN_UNREACHABLE":
        add(notices, ORIGIN_NOTICE)
        return given
    if code == "BRANCH_REPLACED":
        add(notices, "branch replaced")
    for n in notes:
        if n in ("ticket inserted", "ticket case fixed"):
            add(notices, n)
    return branch


def topics(values, notices) -> list:
    out = []
    for raw in values:
        t = raw.replace("[[", "").replace("]]", "").split("/")[-1].strip()
        if t != raw:
            add(notices, "topics cleaned")
        if not value_ok(t):
            add(notices, "topic dropped")
            continue
        if t not in out:
            out.append(t)
    return out


def render_check(fm_lines, body, plan):
    """The first violation of validate-plan.py's text checks on the rendered note, or None."""
    err = io.StringIO()
    try:
        with contextlib.redirect_stderr(err):
            fm = VP.parse_frontmatter(fm_lines)
    except SystemExit:
        return err.getvalue().strip() or "the frontmatter does not parse"
    if sum(1 for l in fm_lines if l.startswith("status:")) != 1:
        return "the frontmatter holds more than one status line"
    if fm.get("type") != "plan" or fm.get("plan") != plan:
        return "the type or plan key is not plan and %s" % plan
    missing = [k for k in VP.REQUIRED_KEYS if k not in fm]
    if missing:
        return "missing required frontmatter key: %s" % missing[0]
    if fm.get("status") not in VP.STATUSES:
        return "status is not a lifecycle value"
    violations = []
    text = "\n".join(body)
    VP.check_run_options(fm, violations)
    VP.check_covers(text, violations)
    plain = VP.strip_fences(text)
    for h in VP.REQUIRED_HEADINGS + [VP.PLAIN_LANGUAGE_SUMMARY_HEADING]:
        n = len(re.findall(r"^##\s+%s\s*$" % re.escape(h), plain, re.M))
        if n != 1:
            violations.append("the heading ## %s appears %d times" % (h, n))
    return violations[0] if violations else None


def cmd_fill(args):
    note = open_note(args, "fill")
    plan, fm = note["fm"]["plan"], note["fm"]
    found, twice = spans(note["body"])
    if twice:
        raise Stop("REFUSED_NOTE", "the heading ## %s appears twice" % twice[0])
    missing = [h for h in VP.REQUIRED_HEADINGS + [VP.PLAIN_LANGUAGE_SUMMARY_HEADING] if h not in found]
    if missing:
        raise Stop("REFUSED_NOTE", "the note has no ## %s heading" % missing[0])
    steps = re.sub(r"<!--.*?-->", "", section_text(note["body"], "Implementation Steps") or "", flags=re.S)
    if not all(PLACEHOLDER_RE.match(l) for l in steps.split("\n")):
        raise Stop("REFUSED_NOTE", "Implementation Steps already holds text, so plan-guide owns this note")
    result, args_obj = load_result(args.run, args.result, args.args, "fill", plan)
    if args.no_ticket_token is not None and not PN.TOKEN_RE.match(args.no_ticket_token):
        raise Stop("REFUSED_VALUE", "--no-ticket-token must be letters and digits joined by single hyphens")
    given = normalise(args.ticket) if args.ticket is not None else None
    held = fm.get("ticket") if isinstance(fm.get("ticket"), str) else ""
    if held and given is not None and normalise(held) != given:
        raise Stop("TICKET_DIFFERS", "the note holds ticket %s" % held)
    root = PN.repo_root(args.repo_root)
    notices = []
    fm_lines = set_key(set_key(note["fm_lines"], "status", "planning"), "updated", today())
    ticket = held
    if not held and given is not None:
        check_value("ticket", given)
        fm_lines, ticket = set_key(fm_lines, "ticket", given), given
        add(notices, "ticket written")
    branch = branch_for(note, result, normalise(ticket) if ticket else "none", args.no_ticket_token, root, notices)
    check_value("branch", branch)
    fm_lines = set_key(fm_lines, "branch", branch)
    if blank(fm.get("related_topics")):
        fm_lines = set_list(fm_lines, "related_topics", topics(result["relatedTopics"], notices))
    stale = (" " + STALE) if result["critiqueStale"] else ""
    extra = {"Validation Steps": ["- %s%s" % (item(t), stale) for t in result["tripwires"]],
             "Risks": ["- Walk-away check: %s%s" % (item(w), stale) for w in result["walkAway"]]
             + ["- Open objection (%s): %s Fix: %s" % (item(o["section"]), item(o["claim"]), item(o["fix"])) for o in result["openObjections"]]
             + ["- Cold objection, not material (%s): %s" % (item(o["section"]), item(o["claim"]))
                for o in result["coldObjections"] or [] if o["material"] is False]}
    body = list(note["body"])
    grill = grill_block(args_obj)
    for key, title in sorted(SECTIONS, key=lambda kv: found[kv[1]][0], reverse=True):
        text = result["plan"][key]
        if title == "Current Context" and grill and not has_line(text.split("\n"), GRILL_LINE):
            text = text.rstrip("\n") + "\n\n" + grill
            add(notices, "grill block appended")
        lines = render(text, notices)
        if extra.get(title):
            lines += ([""] if lines else []) + extra[title]
        i, end = found[title]
        body[i + 1:end] = [""] + (lines + [""] if lines else [])
    bad = render_check(fm_lines, body, plan)
    if bad:
        raise Stop("RENDER_INVALID", bad)
    write(note, NR.compose(fm_lines, body))
    return "FILLED", "%s branch %s notices %s" % (os.path.join(note["root"], note["rel"]), branch, ", ".join(notices) or "none"), []


def cmd_gate(args):
    note = open_note(args, "gate")
    result, _ = load_result(args.run, args.result, args.args, "gate", note["fm"]["plan"])
    judged, disc = result["approveIf"], result["discovery"]
    failed = (["approveIf null"] if judged is None else ["approveIf not met"] if not judged["meets"] else []) + \
        [name for name, v in (("blocked", result["blocked"]), ("incomplete", result["incomplete"]), ("discovery uncovered", disc["uncovered"])) if v]
    report = ["finalVerdict: %s" % one_line(result["finalVerdict"]), "coldVerdict: %s" % one_line(result["coldVerdict"] or "none")]
    for name, values in (("blocked", result["blocked"]), ("incomplete", result["incomplete"]), ("uncovered", disc["uncovered"])):
        report += ["%s: %s" % (name, one_line(v)) for v in values] or ["%s: none" % name]
    if not disc["areas"]:
        report.append("discovery areas: none (crawl evidence)")
    if isinstance(judged, dict) and not judged["meets"]:
        report += ["reasons: %s" % one_line(v) for v in judged["reasons"]] or ["reasons: none"]
        report += ["unmetGoals: %s" % one_line(v) for v in judged["unmetGoals"]] or ["unmetGoals: none"]
    if not failed:
        return "GATE_APPROVE", "", report
    if note["fm"].get("status") == "planning":
        write(note, NR.compose(set_key(set_key(note["fm_lines"], "status", "review"), "updated", today()), note["body"]))
        report.insert(0, "note: the note is now at status review")
    else:
        report.insert(0, "note: the note was already at status review")
    return "GATE_REVIEW", ", ".join(failed), report


def main(argv=None):
    global ST, VP, VB, NR, RF, RO, RC, PN, OBS, SO, WF, ARGS_KEYS, BUILDER
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ["--outcomes"]:
        print_outcomes(argv[1:])
    if tuple(sys.version_info[:2]) < MIN_PYTHON:
        finish("ENV_OLD", "python %d.%d below floor %d.%d" % (sys.version_info[0], sys.version_info[1], MIN_PYTHON[0], MIN_PYTHON[1]))
    try:
        ST = load("toolkit_state", "state.py")
        VP = load("toolkit_validate_plan", "validate-plan.py")
        VB = load("toolkit_validate_brief", "validate-brief.py")
        OBS = load("toolkit_observe", os.path.join("lib", "observe.py"))
        SO = load("toolkit_ship_opening", "ship-opening.py")
        WF = load("toolkit_worktree_fact", "worktree-fact.py")
        NR = load("toolkit_note_record", "note-record.py")
        RF = load("toolkit_run_files", "run-files.py")
        RO = load("toolkit_run_options", "run-options.py")
        RC = load("toolkit_run_checkpoint", "run-checkpoint.py")
        PN = load("toolkit_plan_naming", "plan-naming.py")
        WF.SO, WF.OBS, SO.OBS = SO, OBS, OBS
        NR.ST, NR.VP = ST, VP
        RF.ST, RF.WF = ST, WF
        RO.ST, RO.VP, RO.NR = ST, VP, NR
        PN.ST, PN.VP, PN.OBS, PN.SO, PN.WF = ST, VP, OBS, SO, WF
        ARGS_KEYS = tuple(RF.ARGS_REQUIRED) + tuple(RF.ARGS_OPTIONAL)
        BUILDER = RF.RUNNERS["plan-flow"]
    except Exception as e:
        finish("ENV", "cannot load a file beside plan-note.py: %s: %s" % (type(e).__name__, e))
    args = build_parser().parse_args(argv)
    try:
        ST.gate()
        code, detail, lines = {"args": cmd_args, "new": cmd_new, "fill": cmd_fill, "gate": cmd_gate}[args.command](args)
        finish(code, detail, lines=lines, command=args.command)
    except Stop as e:
        finish(e.code, e.detail, e.notes, command=args.command)
    except PN.Stop as e:
        finish(e.code, e.detail, e.notes, command=args.command)
    except ST.Outcome as o:
        finish(o.code if o.code in ("ENV", "ENV_OLD") else "ENV", o.detail)
    except (OBS.Refusal, OBS.CallRefused) as e:
        finish("ENV", "%s: %s" % (type(e).__name__, e))
    except (OSError, subprocess.SubprocessError) as e:
        finish("ENV", "%s: %s" % (type(e).__name__, e))


if __name__ == "__main__":
    main()
