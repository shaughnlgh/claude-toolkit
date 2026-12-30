#!/usr/bin/env python3
# toolkit-outcomes
# Reads where a ship resumes, read-only: plan keys from the note, run facts from the state file, roots from the note and git, the host per repo.
# Prints one status line, an outcome code then detail, and one record per repo in ship order. Usage and codes in docs/scripts.md and on --outcomes.
from __future__ import annotations

import argparse
import contextlib
import importlib.util
import io
import json
import os
import re
import shlex
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MIN_PYTHON = (3, 9)
OUTCOMES = {
    "OPENED": 0, "USAGE": 2, "ENV": 3, "NOTE_UNREADABLE": 10, "BAD_VALUE": 11, "WRONG_PLACE": 12, "REFUSED_STATUS": 13,
    "FACT_MISSING": 15, "EXECUTE_OWNS": 17, "ENV_OLD": 18, "NOT_READY": 19,
    "CLOSING_OWED": 20, "HANDOFF_SET_HEAD": 21, "NO_BRANCH": 22, "NO_WORKTREE": 23, "REFUSED_BRANCH": 24, "REFUSED_MODULE": 25,
    "LOCK_UNREADABLE": 26, "ALREADY_MERGED": 27, "NOT_MERGED": 28, "HOST_READ_FAILED": 29, "STATE_UNREADABLE": 30,
    "CALL_REFUSED": 31, "SEAT_DIFFERS": 32, "HELD_OPEN": 33, "SUMMARY_DIFFERS": 34,
}
# Every file the opening, the state command, the validator, the vault file command, section 7b's wait script and section 8's plan-guide load after the worktree is gone, from the plugin root.
COPY_SET = ('scripts/state.py', 'scripts/validate-plan.py', 'scripts/ship-opening.py', 'scripts/lib/observe.py',
            'hooks/lib/vault-config.sh', 'skills/plan-guide/SKILL.md', 'scripts/vault-fs.sh', 'scripts/note-record.py',
            'scripts/ship-wait.py')
FIELDS = ('name', 'result', 'root', 'main', 'worktree', 'branch', 'head', 'host', 'repoHeader', 'remotePath', 'defaultBranch',
          'baseBranch', 'reviewer', 'reviewComment', 'reviewBot', 'reviewStatuses', 'noCiConfig', 'noPostMergeCi', 'ciScripts',
          'template', 'templateText', 'tagTrigger', 'startAt', 'mr', 'mergedSha', 'tagName', 'recordedSha', 'merged', 'stopsAtMr',
          'paths', 'dropped', 'stopsAtMrReasons', 'carriedCheck', 'recordCommits', 'publicText')
ACCEPTED = ('execute-finished', 'execute-finished-seat-fix', 'direct-finished', 'direct-finished-seat-fix', 'seat-finished',
            'ship-stopped-at-commit', 'ship-stopped', 'ship-finished', 'ship-finished-cleanup')
EXECUTE_OWNED = ('execute-started', 'execute-blocked', 'execute-adjudicating', 'seat-started', 'seat-blocked')
EXECUTE_ROUTES = ('execute', 'direct-drive', 'direct-chain')
REF_RE = re.compile(r'[A-Za-z0-9._/][A-Za-z0-9._/-]*')
REVIEWER_RE = re.compile(r'[A-Za-z0-9][A-Za-z0-9._-]*')
BOT_RE = re.compile(r'[A-Za-z0-9][A-Za-z0-9._-]*(\[bot\])?')
STATUS_NAME_RE = re.compile(r'[A-Za-z0-9][A-Za-z0-9 ._:/-]{0,99}')
TAG_RE = re.compile(r'v([0-9]+)[.]([0-9]+)[.]([0-9]+)')
INTERPRETERS = ('bash', 'sh', 'zsh', 'python', 'python3', 'node', 'php', 'ruby', 'perl', 'source', '.')
# Words that run the next word as the command: shell keywords and command wrappers.
WRAPPERS = ('if', 'then', 'else', 'elif', 'do', 'while', 'until', '!', '{', '(', 'sudo', 'env', 'exec', 'time', 'nohup', 'timeout',
            'command', 'xargs')


def load(name: str, rel: str):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, rel))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def one_line(text) -> str:
    return ' '.join(str(text).split())


def finish(code: str, detail: str, fmt: str, extra: dict | None = None):
    strip = OBS.strip_credentials if OBS else (lambda t: t)
    detail = one_line(strip(detail))
    extra = extra or {}
    if fmt == 'json':
        out = {'outcome': code, 'exit': OUTCOMES[code], 'detail': detail}
        out.update(extra)
        print(json.dumps(out, separators=(',', ':')))
    else:
        print(code + (' ' + detail if detail else ''))
        for rec in extra.get('records') or []:
            print('\t'.join(cell(rec[f]) for f in FIELDS))
    sys.exit(OUTCOMES[code])


def cell(v) -> str:
    if v is None:
        return ''
    if isinstance(v, bool):
        return 'true' if v else 'false'
    if isinstance(v, (list, dict)):
        v = json.dumps(v, separators=(',', ':'))
    return str(v).replace('\t', '\\t').replace('\n', '\\n').replace('\r', '\\r')


def q(v: str) -> str:
    return "'" + v.replace("'", "'\"'\"'") + "'"


OBS = None


class Parser(argparse.ArgumentParser):
    fmt = 'text'

    def error(self, message):
        finish('USAGE', message, Parser.fmt)


def build_parser():
    parser = Parser(prog='ship-opening.py', allow_abbrev=False)
    sub = parser.add_subparsers(dest='command', required=True)
    p = sub.add_parser('open', allow_abbrev=False)
    p.add_argument('--note', required=True)
    p.add_argument('--ask', choices=['ship', 'cleanup'], required=True)
    p.add_argument('--paths-file')
    p.add_argument('--format', choices=['text', 'json'], default='text')
    return parser


class Stop(Exception):
    def __init__(self, code: str, detail: str = '', **extra):
        super().__init__(detail)
        self.code = code
        self.detail = detail
        self.extra = extra


def git(cwd: str, *args) -> tuple:
    return OBS.read('git', cwd, args)


def git_ok(cwd: str, *args) -> str | None:
    code, out, _ = git(cwd, *args)
    return out if code == 0 else None


def read_note(path: str):
    try:
        with open(path, encoding='utf-8') as f:
            text = f.read()
    except (OSError, UnicodeDecodeError) as e:
        raise Stop('NOTE_UNREADABLE', '%s: %s' % (path, e))
    m = re.match(r'^---\n(.*?)\n---\n', text, re.S)
    if not m:
        raise Stop('NOTE_UNREADABLE', '%s has no frontmatter block' % path)
    err = io.StringIO()
    try:
        with contextlib.redirect_stderr(err):
            fm = VP.parse_frontmatter(m.group(1).split('\n'))
    except SystemExit:
        raise Stop('NOTE_UNREADABLE', '%s: %s' % (path, err.getvalue().strip())) from None
    return fm, text[m.end():]


def text_key(fm: dict, key: str) -> str:
    v = fm.get(key)
    return v.strip() if isinstance(v, str) else ''


def state_get(args: tuple) -> list:
    code, out, err = OBS.read('state', HERE, args)
    try:
        got = json.loads(out)
    except ValueError:
        raise Stop('STATE_UNREADABLE', 'state get printed no status line: exit %d %s' % (code, err.strip()))
    if got.get('outcome') != 'READ':
        raise Stop('STATE_UNREADABLE', 'state get printed %s: %s' % (got.get('outcome'), got.get('detail', '')))
    return got.get('records') or []


def latest_value(records: list) -> tuple:
    if not records:
        return None, None
    rec = records[-1]
    return json.loads(rec['value']), rec.get('session') or ''


def gate(fm: dict, plan: str) -> str:
    route = text_key(fm, 'route') or 'plan'
    value, _ = latest_value(state_get(('get', '--plan', plan, '--kind', 'flow-outcome', '--format', 'json')))
    code = value.get('code') if value else None
    if route in EXECUTE_ROUTES and code not in ACCEPTED:
        raise Stop('CLOSING_OWED', 'route %s and the latest flow outcome on this machine is %s: when steps are owed, load execution-guide and '
                   'follow its Straight to execute section, then ask again%s' % (route, code or 'none', '' if code else ', and otherwise ' + ST.NO_FACT_CAUSES))
    if value is None:
        raise Stop('FACT_MISSING', 'no flow-outcome fact for %s on this machine: %s' % (plan, ST.NO_FACT_CAUSES))
    entry = VP.last_flow_entry(fm)
    entry_code = ST.flow_outcome_code(str(entry.get('summary') or '')) if entry else None
    if entry_code and entry_code != code:
        raise Stop('SUMMARY_DIFFERS', '%s %s %s' % (entry_code, code, ST.SUMMARY_DIFFERS_DETAIL % (entry_code, code)))
    if code in EXECUTE_OWNED:
        raise Stop('EXECUTE_OWNS', 'the flow outcome %s belongs to the execute flow, finish it there' % code)
    if code not in ACCEPTED:
        raise Stop('NOT_READY', 'the flow outcome %s means the slice is not ready to ship' % code)
    return code


def main_of(cwd: str) -> str:
    code, out, _ = git(cwd, 'rev-parse', '--path-format=absolute', '--git-common-dir')
    common = out.strip() if code == 0 else ''
    if not common:
        raise Stop('WRONG_PLACE', '%s is not inside a git checkout, so the main checkout cannot be resolved' % cwd)
    tree = git_ok(cwd, '--git-dir=' + common, 'config', '--get', 'core.worktree')
    if tree and tree.strip():
        return os.path.realpath(os.path.join(common, tree.strip()))
    if os.path.basename(os.path.realpath(common)) == '.git':
        return os.path.dirname(os.path.realpath(common))
    top = git_ok(cwd, 'rev-parse', '--show-toplevel')
    if not top or not top.strip():
        raise Stop('WRONG_PLACE', '%s has no checkout git can name' % cwd)
    return os.path.realpath(top.strip())


def check_branch(cwd: str, what: str, branch: str):
    if not REF_RE.fullmatch(branch):
        raise Stop('BAD_VALUE', '%s branch %s fails the ref-name rule' % (what, branch))
    code, _, _ = git(cwd, 'check-ref-format', '--branch', branch)
    if code != 0:
        raise Stop('BAD_VALUE', '%s branch %s fails git check-ref-format' % (what, branch))


def repo_set(fm: dict, cwd: str, plan: str) -> tuple:
    note_repo, plan_branch = text_key(fm, 'repo'), text_key(fm, 'branch')
    repos = [e for e in fm.get('repos') or [] if isinstance(e, dict)] if isinstance(fm.get('repos'), list) else []
    modules = [e for e in fm.get('modules') or [] if isinstance(e, dict)] if isinstance(fm.get('modules'), list) else []
    tops = [(str(e.get('repo') or ''), str(e.get('branch') or '') or plan_branch) for e in repos] or [(note_repo, plan_branch)]
    mods = [dict(m, branch=str(m.get('branch') or '') or plan_branch) for m in modules]
    several = len(tops) + len(mods) > 1
    if not several:
        if not OBS.safe_text(cwd):
            raise Stop('WRONG_PLACE', 'the working directory holds a quote, backslash or line break')
        main = main_of(cwd)
        if tops[0][1]:
            check_branch(main, 'the', tops[0][1])
        blocks = [{'name': os.path.basename(main), 'member': tops[0][0], 'main': main, 'branch': tops[0][1], 'kind': 'top'}]
        return blocks, False, cwd
    for name, branch in tops:
        if not OBS.TOP_NAME_RE.fullmatch(name):
            raise Stop('BAD_VALUE', 'repo name %s' % name)
    if mods and note_repo not in [n for n, _ in tops]:
        raise Stop('BAD_VALUE', 'the modules nest under %s, which is not in the repo set' % note_repo)
    if not OBS.safe_text(cwd):
        raise Stop('WRONG_PLACE', 'the projects root holds a quote, backslash or line break')
    code, _, _ = git(cwd, 'rev-parse', '--path-format=absolute', '--git-common-dir')
    if code == 0:
        raise Stop('WRONG_PLACE', '%s sits inside a checkout, ask from the directory that holds every repo' % cwd)
    missing = [n for n, _ in tops if not os.path.isdir(os.path.join(cwd, n, '.git'))]
    if missing:
        raise Stop('WRONG_PLACE', 'no checkout under %s for %s' % (cwd, ', '.join(missing)))
    for name, branch in tops:
        if branch:
            check_branch(cwd, name, branch)
    for m in mods:
        if m['branch'] and REF_RE.fullmatch(m['branch']):
            check_branch(cwd, str(m.get('name') or ''), m['branch'])
    blocks = []
    for name, branch in tops:
        if name == note_repo:
            blocks += [{'kind': 'module', 'module': m, 'name': str(m.get('name') or ''), 'branch': m['branch']} for m in mods]
        blocks.append({'name': name, 'member': name, 'main': os.path.join(cwd, name), 'branch': branch, 'kind': 'top'})
    return blocks, True, cwd


def current_value(rows: list) -> dict:
    cur = None
    # As worktree-fact.py of reads it: a withdrawal counts only from the session that wrote the current fact.
    for r in rows:
        if r.get('withdrawn') != 1:
            cur = r
        elif cur is not None and r.get('session') == cur.get('session'):
            cur = None
    return json.loads(cur['value']) if cur else {}


def seat_fact(ctx: dict, main: str) -> str:
    if main not in ctx['facts']:
        rows = state_get(('get', '--plan', ctx['plan'], '--kind', 'seat-worktree', '--repo', main, '--history', '--format', 'json'))
        ctx['facts'][main] = str(current_value(rows).get('worktree') or '')
    return ctx['facts'][main]


def module_fact_refusal(ctx: dict, m: dict) -> tuple | None:
    """REFUSED_MODULE naming the package unless the fact the lead recorded names the derived root."""
    name, root = m['name'], m['root']
    if m['kind'] == 'external':
        got = seat_fact(ctx, m['main'])
        if got != root:
            return ('REFUSED_MODULE', '%s: the worktree fact of %s names %s, not %s: the lead readies and records it by plan-guide Readying the '
                    'worktree with worktree-fact.py ready --repo' % (name, m['main'], got or 'no worktree', root))
        return None
    key = json.dumps([name], separators=(',', ':'))
    if m['main'] not in ctx['modfacts']:
        ctx['modfacts'][m['main']] = state_get(('get', '--plan', ctx['plan'], '--kind', 'module-checkout', '--repo', m['main'], '--history',
                                                '--format', 'json'))
    got = str(current_value([r for r in ctx['modfacts'][m['main']] if r.get('key') == key]).get('path') or '')
    if got != root:
        return ('REFUSED_MODULE', '%s: the module checkout fact names %s, not %s: the lead records it with worktree-fact.py record --module '
                'after the execute report' % (name, got or 'no checkout', root))
    return None


def top_root(b: dict, ctx: dict):
    main = b['main']
    path = seat_fact(ctx, main)
    if not path:
        return main, False
    if not OBS.seat_path_ok(main, path):
        raise Stop('BAD_VALUE', 'the recorded worktree path %s fails the seat path rule for %s' % (path, main))
    return (path if os.path.isdir(path) else main), True


def make_worktree(several: bool) -> str:
    if several:
        return 'the lead readies and records it by plan-guide Readying the worktree with worktree-fact.py ready --repo'
    return 'the session that readies the worktree records its worktree fact by plan-guide Readying the worktree or execute-flow section 2a'


def worktree_check(b: dict, root: str, several: bool) -> tuple | None:
    main, branch, has_seat = b['main'], b['branch'], b['has_seat']
    where, path = OBS.observe_worktree(main, branch)
    seen = {'none': 'nowhere', 'main': 'at the main checkout %s' % main, 'worktree': 'at %s' % path}[where]
    if where == 'none':
        line = 'the root is %s' % root if has_seat and root != main else ('the recorded worktree is gone' if has_seat else 'no worktree is recorded')
        return ('NO_WORKTREE', '%s and git shows %s %s: %s' % (line, branch, seen, make_worktree(several)))
    at = main if where == 'main' else path
    if not OBS.same_path(at, root):
        return ('SEAT_DIFFERS', 'the root is %s and git shows %s %s' % (root, branch, seen))
    return None


def listing(cwd: str, ref: str, *paths) -> list | None:
    out = git_ok(cwd, 'ls-tree', '-r', '--name-only', ref, '--', *paths)
    return None if out is None else [x for x in out.splitlines() if x]


def has_push(text: str) -> bool:
    lines = text.splitlines()
    for i, line in enumerate(lines):
        m = re.match(r'''^(on|"on"|'on')\s*:\s*(.*)$''', line)
        if not m:
            continue
        rest = m.group(2).split('#', 1)[0].strip()
        if rest:
            if rest[0] in '*&!|>' or (rest[0] in '[{' and rest[0] + rest[-1] not in ('[]', '{}')):
                return True
            return re.search(r'\bpush\b', rest) is not None
        indent = None
        for sub in lines[i + 1:]:
            body = re.sub(r'(^|\s)#.*', '', sub).rstrip()
            if not body.strip():
                continue
            if not body[0].isspace() and body[0] != '-':
                break
            depth = len(body) - len(body.lstrip())
            indent = depth if indent is None else indent
            if depth > indent:
                continue
            key = re.match(r'''^(-\s+)?(\w[\w-]*|"[^"]*"|'[^']*')\s*(:(\s|$)|$)''', body.strip())
            # A child the reader cannot classify counts as push, so the post-merge CI is checked.
            if not key or key.group(2) in ('push', '"push"', "'push'"):
                return True
        return False
    return False


def side_has_push(root: str, ref: str, paths: list) -> bool | None:
    for p in paths:
        if p.startswith('.github/workflows/') and p.endswith(('.yml', '.yaml')):
            out = git_ok(root, 'show', '%s:%s' % (ref, p))
            if out is None:
                return None
            if has_push(out):
                return True
    return False


def step_commands(root: str, files: list) -> list:
    cmds = []
    for rel in files:
        try:
            with open(os.path.join(root, rel), encoding='utf-8', errors='replace') as f:
                lines = f.read().splitlines()
        except OSError:
            continue
        keys = r'run' if rel.startswith('.github/') else r'(?:before_|after_)?script'
        i = 0
        while i < len(lines):
            m = re.match(r'^(\s*)(-\s+)?' + keys + r'\s*:\s*(.*)$', lines[i])
            i += 1
            if not m:
                continue
            indent, val = len(m.group(1)) + len(m.group(2) or ''), m.group(3).strip()
            # A plain key's list may sit at the key's own indent, as GitLab files often write it.
            seq = not m.group(2) and not val
            at = lambda line: len(line) - len(line.lstrip())
            if val[:1] in ('|', '>') or not val:
                while i < len(lines) and (not lines[i].strip() or at(lines[i]) > indent
                                          or (seq and at(lines[i]) == indent and lines[i].lstrip().startswith('- '))):
                    item = lines[i].strip()
                    cmds.append(item[2:] if item.startswith('- ') else item)
                    i += 1
            elif val.startswith('['):
                cmds += [x.strip().strip('\'"') for x in val.strip('[]').split(',')]
            else:
                cmds.append(val.strip('\'"'))
    return cmds


def ci_scripts(root: str, files: list) -> list:
    found = []
    for cmd in step_commands(root, files):
        for part in re.split(r'&&|\|\||;|\|', cmd):
            try:
                words = shlex.split(part)
            except ValueError:
                words = part.split()
            target = run_target(root, words)
            if target and target not in found:
                found.append(target)
    return found


def run_target(root: str, words: list) -> str | None:
    # The repo file a command runs: its first word, or the first file after an interpreter, past wrappers, options and assignments.
    after = False
    for w in words:
        t = w[2:] if w.startswith('./') else w
        if t and not t.startswith(('/', '$', '~', '-')) and '..' not in t.split('/') and os.path.isfile(os.path.join(root, t)):
            return t
        if after or w.startswith('-') or w in WRAPPERS or re.match(r'^[A-Za-z_][A-Za-z0-9_]*=', w) or re.fullmatch(r'[0-9]+[smhd]?', w):
            continue
        if os.path.basename(w) in INTERPRETERS:
            after = True
            continue
        return None
    return None


def claude_line(path: str, prefix: str) -> str | None:
    try:
        with open(os.path.join(path, 'CLAUDE.md'), encoding='utf-8') as f:
            lines = f.read().splitlines()
    except FileNotFoundError:
        return None
    for line in lines:
        if line.startswith(prefix):
            return line[len(prefix):].strip() or None
    return None


def tag_lines(text: str) -> dict:
    direct, peeled = {}, {}
    for line in text.splitlines():
        sha, _, ref = line.partition('\t')
        if not ref.startswith('refs/tags/'):
            continue
        name = ref[len('refs/tags/'):]
        into = peeled if name.endswith('^{}') else direct
        name = name[:-3] if name.endswith('^{}') else name
        if TAG_RE.fullmatch(name):
            into[name] = sha.strip()
    return {n: peeled.get(n, s) for n, s in direct.items()}


def version(tag: str) -> tuple:
    return tuple(int(x) for x in TAG_RE.fullmatch(tag).groups())


def host_pr(rec: dict, cwd: str) -> dict | None:
    branch = rec['branch']
    if rec['host'] == 'github':
        code, out, err = OBS.read('gh', cwd, ('pr', 'view', branch, '--json', 'number,url,state,mergeCommit,headRefOid'))
        if code == 1 and err.strip().startswith('no pull requests found'):
            return None
        if code != 0:
            raise Stop('HOST_READ_FAILED', 'gh pr view %s: %s' % (branch, err.strip()))
        pr = json.loads(out)
        state = {'OPEN': 'open', 'MERGED': 'merged'}.get(pr['state'])
        sha = (pr.get('mergeCommit') or {}).get('oid') or ''
        return {'state': state, 'url': pr['url'], 'number': pr['number'], 'sha': sha, 'head': pr.get('headRefOid') or ''} if state else None
    code, out, err = OBS.read('glab', cwd, ('mr', 'list', '--source-branch', branch, '--all', '-F', 'json'))
    if code != 0:
        raise Stop('HOST_READ_FAILED', 'glab mr list %s: %s' % (branch, err.strip()))
    for mr in json.loads(out) or []:
        state = {'opened': 'open', 'merged': 'merged'}.get(mr.get('state'))
        if state:
            sha = mr.get('merge_commit_sha') or mr.get('squash_commit_sha') or mr.get('sha') or ''
            return {'state': state, 'url': mr['web_url'], 'number': mr['iid'], 'sha': sha, 'head': mr.get('sha') or ''}
    return None


def release_entry(rec: dict, cwd: str, tag: str) -> bool:
    code, _, err = OBS.read('gh' if rec['host'] == 'github' else 'glab', cwd, ('release', 'view', tag))
    if code == 0:
        return True
    if 'not found' in err.lower():
        return False
    raise Stop('HOST_READ_FAILED', 'release view %s: %s' % (tag, err.strip()))


def remote(rec: dict, cwd: str):
    code, out, err = git(cwd, 'remote', 'get-url', 'origin')
    if code != 0:
        raise Stop('HOST_READ_FAILED', 'git remote get-url origin in %s: %s' % (cwd, err.strip()))
    url = OBS.strip_credentials(out.strip())
    m = re.match(r'^[A-Za-z][A-Za-z0-9+.-]*://([^/]*)(/.*)?$', url)
    host = m.group(1) if m else url.split(':', 1)[0]
    rec['host'] = 'github' if host.split(':')[0].lower() == 'github.com' else 'gitlab'
    header = re.sub(r'^[A-Za-z][A-Za-z0-9+.-]*://', '', url) if m else url.replace(':', '/', 1)
    header = header[:-len('.git')] if header.endswith('.git') else header
    rec['repoHeader'] = header
    rec['remotePath'] = header.split('/', 1)[1] if '/' in header else ''


def new_record(b: dict) -> dict:
    rec = dict.fromkeys(FIELDS)
    rec.update({'name': b['name'], 'main': b.get('main'), 'branch': b['branch'], 'worktree': '', 'reviewStatuses': [], 'ciScripts': [],
                'noCiConfig': False, 'noPostMergeCi': False, 'merged': False, 'stopsAtMr': False, 'paths': [], 'dropped': [],
                'recordedSha': '', 'stopsAtMrReasons': [], 'recordCommits': [], 'publicText': None})
    return rec


def reads(ctx: dict, b: dict, rec: dict, cwd: str):
    fm, ask, staged = ctx['fm'], ctx['ask'], rec['paths']
    remote(rec, cwd)
    code, out, _ = git(cwd, 'symbolic-ref', '--short', 'refs/remotes/origin/HEAD')
    if code != 0:
        raise Stop('HANDOFF_SET_HEAD', 'origin/HEAD is not set in %s' % cwd, handoff="! cd %s && git remote set-head origin --auto" % q(cwd))
    default = out.strip()[len('origin/'):] if out.strip().startswith('origin/') else out.strip()
    if not REF_RE.fullmatch(default):
        raise Stop('BAD_VALUE', 'default branch %s fails the ref-name rule' % default)
    rec['defaultBranch'] = default
    home = b['home']
    mine = b['kind'] == 'top' and b['member'] == text_key(fm, 'repo')
    base = (text_key(fm, 'base_branch') if mine else '') or claude_line(home, 'Base branch: ')
    if base and not REF_RE.fullmatch(base):
        raise Stop('BAD_VALUE', 'base branch %s fails the ref-name rule' % base)
    rec['baseBranch'] = base or None
    note_comment = text_key(fm, 'review_comment') if mine else ''
    if note_comment and (not VP.REPO_OVERRIDE_RES['review_comment'].fullmatch(note_comment) or '..' in note_comment):
        rec['dropped'].append('reviewComment %s' % note_comment)
        note_comment = ''
    settings = (('reviewer', (text_key(fm, 'mr_reviewer') if mine else '') or claude_line(home, 'MR reviewer: '), REVIEWER_RE, True),
                ('reviewComment', note_comment or claude_line(home, 'MR review comment: '), VP.REPO_OVERRIDE_RES['review_comment'], False),
                ('reviewBot', claude_line(home, 'MR review bot: '), BOT_RE, False))
    for field, value, pattern, any_host in settings:
        if value is None:
            continue
        if pattern.fullmatch(value) and (any_host or rec['host'] == 'github'):
            rec[field] = value
        else:
            rec['dropped'].append('%s %s' % (field, value))
    target = base or default
    shown = git_ok(cwd, 'show', 'origin/%s:CLAUDE.md' % target)
    if shown is None and git_ok(cwd, 'rev-parse', '--verify', '--quiet', 'origin/%s' % target) is None:
        rec['dropped'].append('reviewStatuses unread, origin/%s is not fetched' % target)
    for line in (shown or '').splitlines():
        if line.startswith('Review statuses: '):
            for name in line[len('Review statuses: '):].strip().split(', '):
                if STATUS_NAME_RE.fullmatch(name):
                    rec['reviewStatuses'].append(name)
                elif name:
                    rec['dropped'].append('reviewStatuses %s' % name)
            break
    ci_path = None
    if rec['host'] == 'gitlab':
        code, out, err = OBS.read('glab', cwd, ('api', 'projects/:id'))
        if code != 0:
            raise Stop('HOST_READ_FAILED', 'glab api projects/:id: %s' % err.strip())
        ci_path = json.loads(out).get('ci_config_path')
    try:
        workflows = sorted('.github/workflows/' + n for n in os.listdir(os.path.join(cwd, '.github', 'workflows'))
                           if n.endswith(('.yml', '.yaml')) and os.path.isfile(os.path.join(cwd, '.github', 'workflows', n)))
        listed_ok = True
    except FileNotFoundError:
        workflows, listed_ok = [], True
    except OSError:
        workflows, listed_ok = [], False
    grep = workflows + (['.gitlab-ci.yml'] if os.path.isfile(os.path.join(cwd, '.gitlab-ci.yml')) else [])
    for rel in grep:
        try:
            with open(os.path.join(cwd, rel), encoding='utf-8', errors='replace') as f:
                hit = next((n for n, line in enumerate(f, 1) if 'tags' in line or 'CI_COMMIT_TAG' in line), None)
        except OSError:
            hit = None
        if hit:
            rec['tagTrigger'] = '%s:%d' % (rel, hit)
            break
    target_ref = 'origin/%s' % base if base else 'refs/remotes/origin/HEAD'
    target_list = listing(cwd, target_ref, *OBS.CI_PATHS)
    exists = any(os.path.exists(os.path.join(cwd, p)) for p in OBS.CI_PATHS[1:])
    rec['noCiConfig'] = bool(listed_ok and not workflows and not exists and target_list == [] and not ci_path)
    branch_ref = 'refs/heads/%s' % rec['branch']
    slice_list = listing(cwd, branch_ref, '.github/workflows', '.gitlab-ci.yml')
    staged_ci = any(p.startswith('.github/workflows/') or p == '.gitlab-ci.yml' for p in staged)
    if target_list is None or slice_list is None or staged_ci:
        rec['noPostMergeCi'] = False
    elif rec['host'] == 'github':
        sides = (side_has_push(cwd, target_ref, target_list), side_has_push(cwd, branch_ref, slice_list))
        rec['noPostMergeCi'] = sides == (False, False)
    else:
        rec['noPostMergeCi'] = '.gitlab-ci.yml' not in target_list + slice_list and not ci_path
    rec['ciScripts'] = ci_scripts(cwd, grep)
    out = git_ok(cwd, 'ls-tree', '--name-only', branch_ref, '--', *OBS.TEMPLATE_DIRS)
    names = (out or '').splitlines()
    wanted = OBS.GITHUB_TEMPLATES if rec['host'] == 'github' else (OBS.GITLAB_TEMPLATE,)
    pick = lambda pool: next((n for w in wanted for n in pool if (n.lower() == w.lower() if rec['host'] == 'github' else n == w)), None)
    rec['template'] = pick(names)
    if rec['template']:
        rec['templateText'] = git_ok(cwd, 'show', '%s:%s' % (branch_ref, rec['template']))
    else:
        rec['template'] = pick(staged)
        if rec['template'] and os.path.isfile(os.path.join(cwd, rec['template'])):
            with open(os.path.join(cwd, rec['template']), encoding='utf-8') as f:
                rec['templateText'] = f.read()
    code, out, err = git(cwd, 'ls-remote', '--tags', 'origin')
    if code != 0:
        raise Stop('HOST_READ_FAILED', 'git ls-remote --tags origin: %s' % err.strip())
    tags = tag_lines(out)
    latest = max(tags, key=version) if tags else None
    rec['tagName'] = 'v%d.%d.%d' % (version(latest)[0], version(latest)[1], version(latest)[2] + 1) if latest else 'v0.1.0'
    rec['_tags'] = tags
    code, out, err = git(cwd, 'ls-remote', 'origin', branch_ref)
    if code != 0:
        raise Stop('HOST_READ_FAILED', 'git ls-remote origin %s: %s' % (branch_ref, err.strip()))
    rec['_remoteSha'] = out.split('\t', 1)[0].strip() if out.strip() else None
    pr = host_pr(rec, cwd)
    rec['_pr'] = pr
    if pr:
        rec['mr'] = {'url': pr['url'], 'number': pr['number']}
        if pr['state'] == 'merged':
            rec['merged'] = True
            rec['mergedSha'] = pr['sha']
    rec['_dirty'] = False
    if ask == 'ship' and staged:
        specs = [OBS.WORKTREE_EXCLUDE] + [OBS.MODULE_EXCLUDE + p + '/' for p in b.get('nested', [])]
        code, out, err = git(cwd, 'status', '--porcelain', '-uall', '-z', '--', *specs)
        if code != 0:
            raise Stop('ENV', 'git status in %s: %s' % (cwd, err.strip()))
        dirty, fields = set(), iter(out.split('\0'))
        for entry in fields:
            if len(entry) > 3:
                dirty.add(entry[3:])
                if 'R' in entry[:2] or 'C' in entry[:2]:
                    dirty.add(next(fields, ''))
        rec['_dirty'] = any(p in dirty for p in staged)


def rule5(ctx: dict, b: dict, rec: dict, cwd: str) -> str | None:
    fm, ask, plan = ctx['fm'], ctx['ask'], ctx['plan']
    ceiling, sha = text_key(fm, 'ceiling'), rec['mergedSha'] or ''
    carried = sorted((t for t, s in rec['_tags'].items() if sha and s == sha), key=version)
    if carried:
        rec['tagName'] = carried[-1]
    if ask == 'cleanup':
        return 'release' if ceiling == 'merge' else None
    if ceiling != 'merge':
        return None
    if text_key(fm, 'tag_merge') == 'true' and (not carried or not release_entry(rec, cwd, carried[-1])):
        return 'release'
    if re.fullmatch(OBS.SLOTS['<sha>'], sha):
        value, _ = latest_value(state_get(('get', '--plan', plan, '--kind', 'ship-post-merge-state', '--key', sha, '--key', rec['name'],
                                           '--repo', b['main'], '--format', 'json')))
        if value and value.get('state') in ('red', 'pending', 'unread'):
            return 'release'
    return None


def start_at(ctx: dict, b: dict, rec: dict, cwd: str) -> str | None:
    pr = rec['_pr']
    if ctx['ask'] == 'cleanup':
        if not pr or pr['state'] != 'merged':
            raise Stop('NOT_MERGED', 'the PR or MR of %s on %s is not merged' % (rec['name'], rec['branch']))
        at = rule5(ctx, b, rec, cwd)
        if not at:
            raise Stop('NOT_MERGED', 'the note ceiling is below merge, so the closing cleanup does not run')
        return at
    if rec['_dirty']:
        return 'commit'
    merged = pr is not None and pr['state'] == 'merged'
    # A remote kept at the PR head reads as gone only while the local branch is absent or sits there too, so a new local commit still pushes.
    kept = bool(pr and pr.get('head')) and rec['_remoteSha'] == pr['head'] and (
        (git_ok(cwd, 'rev-parse', '--verify', '--quiet', 'refs/heads/%s' % rec['branch']) or pr['head']).strip() == pr['head'])
    gone = rec['_remoteSha'] is None or kept
    if not (merged and gone) and rec['_remoteSha'] != rec['head']:
        return 'push'
    if pr is None:
        return 'mr'
    if pr['state'] == 'open':
        return 'merge'
    return rule5(ctx, b, rec, cwd)


def run_block(ctx: dict, b: dict) -> dict:
    rec = new_record(b)
    rec['paths'] = b.get('paths', [])
    soft = None
    try:
        if b['kind'] == 'top':
            rec['root'], b['has_seat'] = top_root(b, ctx)
            rec['worktree'] = rec['root'] if rec['root'] != b['main'] else ''
            b['home'], cwd = b['main'], rec['root']
        else:
            m = b['module']
            rec['main'], rec['root'] = m['main'], m['root']
            rec['worktree'] = m['root'] if m['kind'] == 'external' and m['root'] else ''
            ref = m['refusal']
            if ref and not ref['yields']:
                raise Stop(ref['code'], ref['detail'])
            b['main'] = m['main']
            cwd = m['root']
            if ref:
                soft = (ref['code'], ref['detail'])
                cwd = m['main'] if m['kind'] == 'external' else m['root']
                if not cwd or not os.path.exists(os.path.join(cwd, '.git')):
                    raise Stop(ref['code'], ref['detail'])
            b['home'] = m['main'] if m['kind'] == 'external' else cwd
            if not ref and ctx['ask'] == 'ship':
                soft = module_fact_refusal(ctx, m)
        if not rec['branch']:
            raise Stop('NO_BRANCH', '%s has a blank branch' % rec['name'])
        rec['head'] = (git_ok(cwd, 'rev-parse', 'HEAD') or '').strip()
        rec['recordedSha'] = ((latest_value(state_get(('get', '--plan', ctx['plan'], '--kind', 'ship-commit', '--key', rec['name'],
                                                       '--repo', b['main'], '--format', 'json')))[0] or {}).get('sha') or '')
        hist = state_get(('get', '--plan', ctx['plan'], '--kind', 'ship-commit', '--key', rec['name'],
                          '--repo', b['main'], '--history', '--format', 'json'))
        live = []
        # A withdrawal row cancels the live row just before it, so its sha leaves the list with every earlier row of that sha.
        for f in hist:
            if f.get('withdrawn') == 1:
                gone = live.pop() if live else ''
                live = [s for s in live if s != gone]
            else:
                live.append((json.loads(f['value']) or {}).get('sha') or '')
        # The runner takes at most 50, so the newest 50 go, and an older commit's files then widen no path.
        rec['recordCommits'] = list(dict.fromkeys(s for s in live if re.fullmatch(OBS.SLOTS['<sha>'], s)))[-50:]
        reads(ctx, b, rec, cwd)
        rec['startAt'] = start_at(ctx, b, rec, cwd)
        if rec['startAt'] is None:
            if ctx['several']:
                rec['result'] = 'merged'
                return rec
            raise Stop('ALREADY_MERGED', '%s is already merged at %s' % (rec['name'], rec['mergedSha'] or 'an unknown commit'))
        if ctx['ask'] == 'cleanup':
            rec['result'] = 'opened'
            return rec
        if ctx['status'] == 'completed' and not ctx['several'] and rec['startAt'] != 'release':
            raise Stop('REFUSED_STATUS', 'a completed note goes on only for a release-only run, and %s starts at %s' % (rec['name'], rec['startAt']))
        missing = rec['startAt'] != 'release' and git_ok(cwd, 'rev-parse', '--verify', '--quiet', 'refs/heads/%s' % rec['branch']) is None
        if b['kind'] == 'top':
            # A note with no recorded worktree stops at NO_WORKTREE first, and a missing branch stops before the worktree check.
            if missing and b['has_seat']:
                raise Stop('NO_BRANCH', 'branch %s does not exist in %s' % (rec['branch'], cwd))
            found = worktree_check(b, rec['root'], ctx['several']) if rec['startAt'] != 'release' else None
            if found:
                raise Stop(*found)
            if not b['has_seat']:
                raise Stop('NO_WORKTREE', '%s, so the main checkout gets no ship pass: %s' % (
                    'no worktree fact is recorded for this repo' if ctx['several'] else 'no worktree fact is recorded for this plan',
                    make_worktree(ctx['several'])))
        elif soft and rec['startAt'] != 'release':
            raise Stop(*soft)
        if rec['startAt'] != 'release':
            if missing:
                raise Stop('NO_BRANCH', 'branch %s does not exist in %s' % (rec['branch'], cwd))
            if rec['branch'] in ('main', 'master', rec['defaultBranch'], rec['baseBranch']):
                raise Stop('REFUSED_BRANCH', 'branch %s is main, master, the default branch or the base branch' % rec['branch'])
        rec['result'] = 'opened'
    except Stop as e:
        rec['result'], rec['_detail'], rec['_extra'] = e.code, e.detail, e.extra
    except OBS.Refusal as e:
        rec['result'], rec['_detail'], rec['_extra'] = e.code, e.detail, {}
    return rec


def root_prefixes(roots: list, repo_root: str) -> list:
    prefixes = []
    for root in roots:
        rel = os.path.relpath(os.path.realpath(root), os.path.realpath(repo_root)) if root else None
        prefixes.append(None if rel is None or rel.startswith('..') else ('' if rel == '.' else rel + '/'))
    return prefixes


def split_paths(paths_file: str | None, roots: list, repo_root: str) -> list:
    staged = []
    if paths_file:
        try:
            with open(paths_file, encoding='utf-8') as f:
                staged = [x.strip() for x in f.read().splitlines() if x.strip()]
        except FileNotFoundError:
            raise Stop('USAGE', 'the paths file %s does not exist' % paths_file) from None
    prefixes = root_prefixes(roots, repo_root)
    out = [[] for _ in roots]
    for p in staged:
        best = max((i for i, pre in enumerate(prefixes) if pre is not None and p.startswith(pre)), key=lambda i: len(prefixes[i]), default=None)
        if best is not None:
            out[best].append(p[len(prefixes[best]):])
    return out


def open_ask(args, base: dict) -> tuple:
    fm, body = read_note(args.note)
    plan = text_key(fm, 'plan')
    if not VP.SLUG_RE.match(plan):
        raise Stop('BAD_VALUE', 'plan %s fails the slug rule' % plan)
    base['planName'] = plan
    held = VP.open_held(body)
    if held:
        raise Stop('HELD_OPEN', '%d held findings are open on the note: %s' % (len(held), ', '.join(held)))
    status = text_key(fm, 'status')
    if status not in ('in-progress', 'completed'):
        raise Stop('REFUSED_STATUS', 'the note is status %s' % (status or 'blank'))
    if not isinstance(fm.get('public_text', ''), str):
        raise Stop('BAD_VALUE', 'public_text is not a single text value')
    public_text = text_key(fm, 'public_text')
    if public_text and public_text not in VP.PLAN_TEXT_VALUES['public_text']:
        raise Stop('BAD_VALUE', 'public_text %s is not strict' % public_text)
    base['flowOutcome'] = gate(fm, plan) if args.ask == 'ship' else None
    cwd = os.path.realpath(os.getcwd())
    blocks, several, projects_root = repo_set(fm, cwd, plan)
    base['several'] = several
    ctx = {'fm': fm, 'ask': args.ask, 'plan': plan, 'status': status, 'several': several, 'facts': {}, 'modfacts': {}}
    tops = [b for b in blocks if b['kind'] == 'top']
    project = next((b for b in tops if b['member'] == text_key(fm, 'repo')), tops[0])
    mods = [b for b in blocks if b['kind'] == 'module']
    if mods:
        project['stopsAtMr'] = True
        wt, _ = top_root(project, ctx)
        roots = OBS.module_roots(project['main'], wt if wt != project['main'] else None, projects_root, [b['module'] for b in mods], plan)
        for b, m in zip(mods, roots):
            b['module'] = m
        project['nested'] = [m['path'] for m in roots if m['kind'] == 'nested' and m['refusal'] is None]
    pre_roots = []
    for b in blocks:
        if b['kind'] == 'top':
            try:
                pre_roots.append(top_root(b, ctx)[0])
            except Stop:
                pre_roots.append(None)
        else:
            pre_roots.append(b['module']['root'])
    if not several:
        repo_root = pre_roots[0]
    elif mods and len(tops) == 1 and all(b['module']['kind'] == 'nested' for b in mods):
        repo_root = pre_roots[blocks.index(project)] or projects_root
    else:
        repo_root = projects_root
    for b, paths in zip(blocks, split_paths(args.paths_file, pre_roots, repo_root or projects_root)):
        b['paths'] = paths
    records = [run_block(ctx, b) for b in blocks]
    for rec in records:
        rec['publicText'] = public_text or None
    prefixes = {} if not several else {b['name']: p for b, p in zip(blocks, root_prefixes(pre_roots, repo_root or projects_root))
                                       if p is not None}
    names = [b['name'] for b in blocks] if several else [None]
    pending = {n: VP.carried_pending(body, prefixes, n) for n in names}
    carried_cap = args.ask == 'ship' and any(p['findings'] or p['sha'] for p in pending.values())
    for b, rec in zip(blocks, records):
        mine = pending[b['name'] if several else None]
        rec['stopsAtMrReasons'] = (['modules'] if b.get('stopsAtMr') else []) + (['carried-validation'] if carried_cap else [])
        rec['stopsAtMr'] = bool(rec['stopsAtMrReasons'])
        rec['carriedCheck'] = {k: mine[k] for k in ('sha', 'since', 'status', 'fixOwed')} if args.ask == 'ship' and mine['sha'] else None
    first_top = next(r for b, r in zip(blocks, records) if b['kind'] == 'top')
    base.update({'repoName': first_top['name'], 'repoRoot': records[0]['root'] if not several else repo_root})
    outcome, detail, extra = 'OPENED', '%d repo%s opened' % (len(records), '' if len(records) == 1 else 's'), {}
    refused = next((r for r in records if r['result'] not in ('opened', 'merged')), None)
    if refused:
        outcome, detail, extra = refused['result'], '%s: %s' % (refused['name'], refused['_detail']), refused['_extra']
    elif several and status == 'completed' and any(r['result'] == 'opened' and r['startAt'] != 'release' for r in records):
        outcome, detail = 'REFUSED_STATUS', 'a completed note goes on only when every repo that is not merged starts at release'
    for rec in records:
        for k in [k for k in rec if k.startswith('_')]:
            del rec[k]
    base.update(extra)
    base['records'] = records
    return outcome, detail


def main(argv=None):
    global OBS, VP, ST
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ['--outcomes']:
        if argv[1:] not in ([], ['open']):
            print('USAGE --outcomes takes at most the subcommand open')
            sys.exit(2)
        for code, exit_code in OUTCOMES.items():
            print('open %s %d' % (code, exit_code))
        sys.exit(0)
    fmt = 'json' if '--format=json' in argv or any(a == '--format' and b == 'json' for a, b in zip(argv, argv[1:])) else 'text'
    Parser.fmt = fmt
    if tuple(sys.version_info[:2]) < MIN_PYTHON:
        finish('ENV_OLD', 'python %d.%d below floor %d.%d' % (sys.version_info[0], sys.version_info[1], MIN_PYTHON[0], MIN_PYTHON[1]), fmt)
    try:
        OBS = load('toolkit_observe', os.path.join('lib', 'observe.py'))
        VP = load('toolkit_validate_plan', 'validate-plan.py')
        ST = load('toolkit_state', 'state.py')
    except Exception as e:
        finish('ENV', 'cannot load a file beside ship-opening.py: %s: %s' % (type(e).__name__, e), fmt)
    args = build_parser().parse_args(argv)
    base = {'planName': None, 'several': False, 'repoName': None, 'repoRoot': None, 'flowOutcome': None, 'records': []}
    try:
        seam = os.environ.get('TOOLKIT_OPENING_TEST_CALL', '').split() if ST.test_seams_on() else []
        if seam:
            OBS.read(seam[0], os.path.realpath(os.getcwd()), tuple(seam[1:]))
        outcome, detail = open_ask(args, base)
        finish(outcome, detail, fmt, base)
    except Stop as e:
        finish(e.code, e.detail, fmt, dict(base, **e.extra))
    except OBS.CallRefused as e:
        finish('CALL_REFUSED', 'the read list refuses %s' % e, fmt, base)
    except OBS.Refusal as e:
        finish(e.code, e.detail, fmt, base)
    except Exception as e:
        finish('ENV', '%s: %s' % (type(e).__name__, e), fmt, base)


VP = ST = None

if __name__ == '__main__':
    main()
