#!/usr/bin/env python3
# toolkit-outcomes
"""Resolves the ticket tracker, normalises a ticket value, derives a plan name and applies the one branch rule. Writes nothing. Usage and codes in docs/scripts.md and on --outcomes."""
from __future__ import annotations

import argparse
import importlib.util
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MIN_PYTHON = (3, 9)
OUTCOMES = {"TRACKER": 0, "TICKET": 0, "NAME": 0, "BRANCH": 0, "BRANCH_KEPT": 0, "BRANCH_REPLACED": 0, "USAGE": 2, "ENV": 3,
            "ORIGIN_UNREACHABLE": 10, "GIT_FAILED": 11, "REFUSED_VALUE": 12, "TAKEN": 13, "VAULT_UNREADABLE": 14, "ENV_OLD": 18}
EVERY = ("ENV_OLD", "USAGE", "ENV")
SUBCOMMANDS = {"tracker": ("TRACKER", "GIT_FAILED"),
               "ticket": ("TICKET", "REFUSED_VALUE"),
               "name": ("NAME", "TAKEN", "REFUSED_VALUE", "VAULT_UNREADABLE"),
               "branch": ("BRANCH", "BRANCH_KEPT", "BRANCH_REPLACED", "ORIGIN_UNREACHABLE", "REFUSED_VALUE", "GIT_FAILED")}
JIRA_KEY_RE = re.compile(r"^[A-Z][A-Z0-9]*-[0-9]+$")
ISSUE_RE = re.compile(r"^issue-[0-9]+$")
TYPE_RE = re.compile(r"^[a-z]+\Z")
GH_HOST_RE = re.compile(r"^[A-Za-z0-9.-]+$")
GH_PATH_RE = re.compile(r"^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$")
TOKEN_RE = re.compile(r"^[A-Za-z0-9]+(-[A-Za-z0-9]+)*\Z")
ISSUE_FORMS_RE = re.compile(r"^(?:#|issue[ -])?([0-9]+)$", re.I)
ISSUE_URL_RE = re.compile(r"^https?://[A-Za-z0-9.-]+(?::[0-9]+)?/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/issues/([0-9]+)/?$")
BROWSE_URL_RE = re.compile(r"^https?://[A-Za-z0-9.-]+(?::[0-9]+)?(?:/[A-Za-z0-9._-]+)*/browse/([A-Z][A-Z0-9]*-[0-9]+)/?$")
SCHEME_RE = re.compile(r"^[A-Za-z][A-Za-z0-9+.-]*://")
OPTIONS = {"jira": ("create", "existing", "none"),
           "github": ("none", "existing", "create"),
           "none": ("none", "existing")}
KIND_PATTERNS = {"plan": ("plan - %s.md",), "brief": ("plan - %s.md", "brief - %s.md")}
TRACKERS_FILE = os.path.join("~", ".claude", "toolkit-trackers.json")
JIRA_CONFIG_DEFAULT = os.path.join("~", ".config", ".jira", ".config.yml")
REMOTE_TIMEOUT = 20
ST = VP = OBS = SO = WF = None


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


def finish(code, detail="", notes=()):
    print(code + (" " + one_line(detail) if detail else ""))
    for note in notes:
        print("note: %s" % one_line(note))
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
    parser = Parser(prog="plan-naming.py", allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True, parser_class=Parser)
    p = sub.add_parser("tracker", allow_abbrev=False)
    p.add_argument("--repo-root", required=True)
    p.add_argument("--rules-name-prefixes", action="store_true")
    p = sub.add_parser("ticket", allow_abbrev=False)
    p.add_argument("--value", required=True)
    p = sub.add_parser("name", allow_abbrev=False)
    p.add_argument("--words", required=True)
    p.add_argument("--ticket")
    p.add_argument("--check-vault", action="store_true")
    p.add_argument("--kind", choices=sorted(KIND_PATTERNS))
    p = sub.add_parser("branch", allow_abbrev=False)
    p.add_argument("--plan", required=True)
    p.add_argument("--type", required=True)
    p.add_argument("--ticket")
    p.add_argument("--no-ticket-token")
    p.add_argument("--given")
    p.add_argument("--keep-existing", action="store_true")
    p.add_argument("--repo-root")
    return parser


def parse_origin(url):
    """(host, path) from an origin URL, or None when it names no host, such as a local path."""
    text = OBS.strip_credentials(url.strip())
    schemed = SCHEME_RE.match(text) is not None
    text = SCHEME_RE.sub("", text)
    if text.endswith(".git"):
        text = text[:-len(".git")]
    m = re.match(r"([^:/]*)([:/])(.*)\Z", text, re.S)
    if not m or not m.group(1):
        return None
    host, sep, path = m.groups()
    if schemed and sep == ":":
        port = re.match(r"[0-9]+/", path)
        if port:
            path = path[port.end():]
    return (host, path.strip("/")) if path.strip("/") else None


def resolve_tracker(parsed, trackers, prefixes, jira_config) -> str:
    if parsed is None:
        return "none"
    host, path = parsed
    table = trackers if isinstance(trackers, dict) else {}
    chosen = next((table[k] for k in ("%s/%s" % (host, path), host) if isinstance(table.get(k), str) and table[k] in OPTIONS), None)
    if chosen is None:
        chosen = "github" if host == "github.com" else "jira" if prefixes and jira_config else "none"
    if chosen == "github" and not (GH_HOST_RE.match(host) and GH_PATH_RE.match(path)):
        return "none"
    return chosen


def option_order(tracker, prefixes) -> tuple:
    if tracker == "jira" and not prefixes:
        return ("none", "existing", "create")
    return OPTIONS[tracker]


def normalise_ticket(raw) -> str:
    value = raw.strip()
    if value == "none" or JIRA_KEY_RE.match(value):
        return value
    m = ISSUE_FORMS_RE.match(value) or ISSUE_URL_RE.match(value)
    if m:
        return "issue-%d" % int(m.group(1))
    m = BROWSE_URL_RE.match(value)
    if m:
        return m.group(1)
    raise Stop("REFUSED_VALUE", "%s is not none, a Jira key, an issue number or a ticket URL" % one_line(raw)[:80])


def plan_name(words, ticket) -> str:
    slug = re.sub(r"[_ /]", "-", words.lower())
    slug = re.sub(r"-+", "-", re.sub(r"[^a-z0-9-]", "", slug)).strip("-")
    tag = ticket.lower()
    if ticket != "none" and slug != tag and not slug.startswith(tag + "-"):
        slug = (tag + "-" + slug).strip("-")
    if not VP.SLUG_RE.match(slug):
        raise Stop("REFUSED_VALUE", "%s gives no plan name that matches %s" % (one_line(words)[:80], VP.SLUG_RE.pattern))
    return slug


def notes_root() -> str:
    try:
        cfg = ST.vault_config()
    except ST.Outcome as e:
        raise Stop("VAULT_UNREADABLE", e.detail)
    if cfg is None:
        raise Stop("VAULT_UNREADABLE", "no vault config, run /toolkit:setup")
    vault, folder = cfg.get("vault_path"), cfg.get("root_folder")
    if not (isinstance(vault, str) and vault and isinstance(folder, str) and folder):
        raise Stop("VAULT_UNREADABLE", "vault config %s needs non-empty vault_path and root_folder strings" % cfg["_path"])
    root = os.path.realpath(os.path.join(os.path.expanduser(vault).rstrip("/"), folder))
    if not os.path.isdir(root):
        raise Stop("VAULT_UNREADABLE", "the notes root %s is not a folder" % root)
    return root


def taken(slug, kind):
    """The notes-root-relative path of the first note named for slug under kind, an evicted copy included, else None."""
    root = notes_root()
    names = set()
    for pattern in KIND_PATTERNS[kind]:
        name = pattern % slug
        names.update((name, "." + name + ".icloud"))
    errors = []
    for folder, dirs, files in os.walk(root, onerror=errors.append):
        dirs.sort()
        hit = next((f for f in sorted(files) if f in names), None)
        if hit:
            return os.path.relpath(os.path.join(folder, hit), root)
    if errors:
        raise Stop("VAULT_UNREADABLE", "the notes root walk failed: %s" % errors[0])
    return None


def ref_ok(branch) -> bool:
    return WF.ref_ok(branch)


def local_exists(root, branch) -> bool:
    code, _, err = OBS.read("git", root, ("rev-parse", "--verify", "--quiet", "refs/heads/" + branch))
    if code not in (0, 1):
        raise Stop("GIT_FAILED", "git rev-parse in %s exit %d: %s" % (root, code, err.strip()[:200]))
    return code == 0


def remote_exists(root, branch) -> tuple:
    """(True or False, "") from origin, (False, "") with no origin remote, or (None, git's reason) when origin did not answer or refused the read."""
    code, url, err = OBS.read("git", root, ("remote", "get-url", "origin"))
    if code == 2:
        return False, ""
    url = url.strip()
    if code != 0 or not url or url.startswith("-") or not OBS.safe_text(url):
        return None, one_line(err or "origin has no usable URL")[:200]
    if not SCHEME_RE.match(url) and ":" not in url.split("/")[0]:
        url = os.path.join(root, url)
    env ={k: v for k, v in os.environ.items() if k not in OBS.LOCATION_VARS}
    env.update(OBS.READ_ENV)
    # Runs outside the repo, so the repo's own git config, such as core.sshCommand or a credential helper, runs no command.
    try:
        done = subprocess.run(["git"] + list(OBS.GIT_OPTS) + ["ls-remote", url, "refs/heads/" + branch], cwd=os.sep, env=env,
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, encoding="utf-8", errors="replace",
                              timeout=REMOTE_TIMEOUT)
    except subprocess.TimeoutExpired:
        return None, "no answer within %d seconds" % REMOTE_TIMEOUT
    if done.returncode != 0:
        return None, one_line(OBS.strip_credentials(done.stderr) or "git ls-remote exit %d" % done.returncode)[:200]
    return bool(done.stdout.strip()), ""


def shape_ok(branch, token) -> bool:
    prefix, sep, rest = branch.partition("/")
    if not sep or not TYPE_RE.match(prefix):
        return False
    tags = [JIRA_KEY_RE.pattern[1:-1], ISSUE_RE.pattern[1:-1]] + ([re.escape(token)] if token else [])
    return re.match(r"(?:(?:%s)-)?[a-z0-9]+(?:-[a-z0-9]+)*\Z" % "|".join(tags), rest) is not None


def insert_ticket(branch, tag):
    prefix, sep, rest = branch.partition("/")
    head, rest = (prefix + sep, rest) if sep else ("", branch)
    if rest.startswith(tag + "-"):
        return branch, None
    if rest.lower().startswith(tag.lower() + "-"):
        return head + tag + rest[len(tag):], "ticket case fixed"
    return head + tag + "-" + rest, "ticket inserted"


def replace(plan, tag, why) -> tuple:
    branch, note = insert_ticket("feat/" + plan, tag) if tag else ("feat/" + plan, None)
    return "BRANCH_REPLACED", branch, [why] + ([note] if note else [])


def branch_rule(plan, type_, ticket, token, given, keep_existing, root):
    tag = token if ticket == "none" else ticket
    if given is None:
        lead = ticket.lower() + "-"
        slug = plan[len(lead):] if ticket != "none" and plan.startswith(lead) else plan
        code, branch, notes = "BRANCH", "%s/%s-%s" % (type_, tag, slug) if tag else "%s/%s" % (type_, slug), []
    elif not ref_ok(given):
        code, branch, notes = replace(plan, tag, "the given branch fails the ref rule")
    else:
        code, branch, notes = None, given, []
        if keep_existing:
            if local_exists(root, given):
                code, notes = "BRANCH_KEPT", ["the branch exists locally"]
            else:
                found, why = remote_exists(root, given)
                if found:
                    code, notes = "BRANCH_KEPT", ["the branch exists on origin"]
                elif found is None:
                    code, notes = "ORIGIN_UNREACHABLE", ["origin did not answer (%s), so the branch is kept as given with no ticket inserted" % why]
        elif not shape_ok(given, token):
            code, branch, notes = replace(plan, tag, "the given branch fails the branch shape")
        if code is None:
            code = "BRANCH"
            if tag:
                branch, note = insert_ticket(given, tag)
                notes = [note] if note else []
    if not ref_ok(branch):
        code, branch, notes = replace(plan, tag, "the derived branch fails the ref rule")
    if not ref_ok(branch):
        raise Stop("REFUSED_VALUE", "no branch from --plan, --type and the ticket passes the ref rule")
    return code, branch, notes


def repo_root(text) -> str:
    root = os.path.abspath(text)
    if not OBS.abs_ok(root):
        raise Stop("USAGE", "--repo-root holds a quote or a line break")
    return root


def tracker(args):
    root = repo_root(args.repo_root)
    try:
        code, out, err = OBS.read("git", root, ("remote", "get-url", "origin"))
    except OSError as e:
        raise Stop("GIT_FAILED", "git remote get-url in %s: %s" % (root, e))
    if code == 2:
        return "TRACKER", "none - options %s" % ",".join(option_order("none", args.rules_name_prefixes))
    if code != 0:
        raise Stop("GIT_FAILED", "git remote get-url in %s exit %d: %s" % (root, code, err.strip()[:200]))
    try:
        with open(os.path.expanduser(TRACKERS_FILE), encoding="utf-8") as f:
            trackers = json.load(f)
    except (OSError, ValueError):
        trackers = None
    jira_config = os.path.isfile(os.environ.get("JIRA_CONFIG_FILE") or os.path.expanduser(JIRA_CONFIG_DEFAULT))
    parsed = parse_origin(out)
    found = resolve_tracker(parsed, trackers, args.rules_name_prefixes, jira_config)
    where = "%s/%s" % parsed if found == "github" else "-"
    return "TRACKER", "%s %s options %s" % (found, where, ",".join(option_order(found, args.rules_name_prefixes)))


def name(args):
    if args.check_vault != (args.kind is not None):
        raise Stop("USAGE", "--check-vault and --kind go together")
    slug = plan_name(args.words, normalise_ticket(args.ticket) if args.ticket is not None else "none")
    if args.check_vault:
        hit = taken(slug, args.kind)
        if hit:
            raise Stop("TAKEN", "%s %s" % (slug, hit))
    return "NAME", slug


def branch(args):
    if not VP.SLUG_RE.fullmatch(args.plan):
        raise Stop("REFUSED_VALUE", "--plan must match %s" % VP.SLUG_RE.pattern)
    if not TYPE_RE.match(args.type):
        raise Stop("REFUSED_VALUE", "--type must be lowercase letters")
    if args.no_ticket_token is not None and not TOKEN_RE.match(args.no_ticket_token):
        raise Stop("REFUSED_VALUE", "--no-ticket-token must be letters and digits joined by single hyphens")
    if args.keep_existing != (args.repo_root is not None) or (args.keep_existing and args.given is None):
        raise Stop("USAGE", "--keep-existing and --repo-root go together, and only with --given")
    ticket = normalise_ticket(args.ticket) if args.ticket is not None else "none"
    root = repo_root(args.repo_root) if args.keep_existing else None
    try:
        code, out, notes = branch_rule(args.plan, args.type, ticket, args.no_ticket_token, args.given, args.keep_existing, root)
    except OSError as e:
        raise Stop("GIT_FAILED", "git in %s: %s" % (root, e))
    raise Stop(code, out, notes)


def main(argv=None):
    global ST, VP, OBS, SO, WF
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ["--outcomes"]:
        print_outcomes(argv[1:])
    if tuple(sys.version_info[:2]) < MIN_PYTHON:
        finish("ENV_OLD", "python %d.%d below floor %d.%d" % (sys.version_info[0], sys.version_info[1], MIN_PYTHON[0], MIN_PYTHON[1]))
    try:
        VP = load("toolkit_validate_plan", "validate-plan.py")
        ST = load("toolkit_state", "state.py")
        OBS = load("toolkit_observe", os.path.join("lib", "observe.py"))
        SO = load("toolkit_ship_opening", "ship-opening.py")
        WF = load("toolkit_worktree_fact", "worktree-fact.py")
        WF.SO, WF.OBS, SO.OBS = SO, OBS, OBS
    except Exception as e:
        finish("ENV", "cannot load a file beside plan-naming.py: %s: %s" % (type(e).__name__, e))
    args = build_parser().parse_args(argv)
    try:
        if args.command == "ticket":
            finish("TICKET", normalise_ticket(args.value))
        code, detail = {"tracker": tracker, "name": name, "branch": branch}[args.command](args)
        finish(code, detail)
    except Stop as e:
        finish(e.code, e.detail, e.notes)
    except OBS.Refusal as e:
        finish("GIT_FAILED", e.detail)
    except OBS.CallRefused as e:
        finish("USAGE", "the read list refuses %s" % e)
    except (OSError, subprocess.SubprocessError) as e:
        finish("ENV", "%s: %s" % (type(e).__name__, e))


if __name__ == "__main__":
    main()
