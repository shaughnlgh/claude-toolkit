# The read lists every read-only caller holds its git and host calls to, and the worktree and module derivations they share.
from __future__ import annotations

import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
STATE_PY = os.path.join(os.path.dirname(HERE), "state.py")

# Placeholder slots, each checked by its pattern before a call names the value. No slot admits a leading '-'.
SLOTS = {'<branch>': r'[A-Za-z0-9._/][A-Za-z0-9._/-]*', '<ref>': r'[A-Za-z0-9._/][A-Za-z0-9._/:-]*', '<tag>': r'v[0-9]+[.][0-9]+[.][0-9]+',
         '<slug>': r'[a-z0-9][a-z0-9-]*', '<sha>': r'[0-9a-f]{7,40}',
         '<sha-range>': r'(?:[0-9a-f]{40}|[0-9a-f]{64})[.][.](?:[0-9a-f]{40}|[0-9a-f]{64})',
         '<name>': r'[A-Za-z0-9][A-Za-z0-9._-]*(/[a-z0-9][a-z0-9_.-]*)?', '<rev-path>': None, '<abs>': None, '<git-dir-opt>': None}
# <rev-path>: a <ref>, a ':', then a path with no quote, backslash or line break. <abs>: os.path.isabs with no quote or line break. <git-dir-opt>: '--git-dir=' and an <abs>.
WORKTREES_DIR = '.claude/worktrees'
GITHUB_TEMPLATES = ('.github/pull_request_template.md', 'pull_request_template.md', 'docs/pull_request_template.md')
GITLAB_TEMPLATE = '.gitlab/merge_request_templates/Default.md'
TEMPLATE_DIRS = tuple(dict.fromkeys((os.path.dirname(t) or '.') + '/' for t in GITHUB_TEMPLATES + (GITLAB_TEMPLATE,)))
READS = {
    'git': (('remote', 'get-url', 'origin'), ('symbolic-ref', '--short', 'refs/remotes/origin/HEAD'),
            ('branch', '--show-current'), ('rev-parse', 'HEAD'), ('rev-parse', '--verify', '--quiet', '<ref>'),
            ('rev-parse', '--path-format=absolute', '--git-common-dir'), ('rev-parse', '--show-toplevel'),
            ('<git-dir-opt>', 'config', '--get', 'core.worktree'), ('config', '--get-all', 'remote.origin.fetch'),
            ('check-ref-format', '--branch', '<branch>'),
            ('ls-remote', 'origin', '<ref>'), ('ls-remote', '--tags', 'origin'), ('worktree', 'list', '--porcelain'),
            ('status', '--porcelain', '-uall', '-z', '--', '<pathspecs>'), ('ls-tree', '-r', '--name-only', '<ref>', '--', '<paths>'),
            ('ls-tree', '--name-only', '<ref>', '--') + TEMPLATE_DIRS,
            ('show', '<rev-path>'), ('show-ref', '--verify', '--hash', '<ref>'), ('for-each-ref', '--format=%(objectname) %(refname)', '<ref>'),
            ('--no-replace-objects', 'log', '-z', '--max-count=50', '--no-decorate', '--no-show-signature', '--format=%H %s', '<sha-range>', '--'),
            ('--no-replace-objects', 'rev-list', '--count', '<sha-range>', '--'),
            ('for-each-ref', '--sort=-committerdate', '--sort=-symref', '--count=2',
             '--format=%(refname:lstrip=3) %(symref:lstrip=3) %(objectname) %(committerdate:relative)', 'refs/remotes/origin')),
    'gh': (('pr', 'view', '<branch>', '--json', 'number,url,state,mergeCommit,headRefOid'), ('release', 'view', '<tag>')),
    'glab': (('mr', 'list', '--source-branch', '<branch>', '--all', '-F', 'json'), ('api', 'projects/:id'), ('release', 'view', '<tag>')),
    'state': (('get', '--plan', '<slug>', '--kind', 'flow-outcome', '--format', 'json'),
              ('get', '--plan', '<slug>', '--kind', 'ship-commit', '--key', '<name>', '--repo', '<abs>', '--format', 'json'),
              ('get', '--plan', '<slug>', '--kind', 'ship-commit', '--key', '<name>', '--repo', '<abs>', '--history', '--format', 'json'),
              ('get', '--plan', '<slug>', '--kind', 'ship-post-merge-state', '--key', '<sha>', '--key', '<name>', '--repo', '<abs>', '--format', 'json'),
              ('get', '--plan', '<slug>', '--kind', 'seat-worktree', '--repo', '<abs>', '--history', '--format', 'json'),
              ('get', '--plan', '<slug>', '--kind', 'module-checkout', '--repo', '<abs>', '--history', '--format', 'json')),
}
# The git calls state.py makes on its own to resolve --repo. A suite case holds the state child's git calls to this list.
STATE_GIT_READS = (('-C', '<abs>', 'rev-parse', '--path-format=absolute', '--git-common-dir'),
                   ('<git-dir-opt>', 'config', '--get', 'core.worktree'),
                   ('-C', '<abs>', 'rev-parse', '--show-toplevel'))
GIT_OPTS = ('--no-pager', '-c', 'core.quotePath=false', '-c', 'core.fsmonitor=false', '-c', 'diff.external=')
READ_ENV = {'GIT_OPTIONAL_LOCKS': '0', 'GIT_TERMINAL_PROMPT': '0', 'GH_PROMPT_DISABLED': '1', 'NO_COLOR': '1', 'PAGER': 'cat', 'LC_ALL': 'C'}
# Inherited variables that point git at another repository or index. Transport and sign-in variables such as GIT_SSH_COMMAND stay.
LOCATION_VARS = ('GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_OBJECT_DIRECTORY', 'GIT_ALTERNATE_OBJECT_DIRECTORIES', 'GIT_COMMON_DIR',
                 'GIT_NAMESPACE', 'GIT_PREFIX')
CALLER_VAR = 'TOOLKIT_READ_CALLER'
CI_PATHS = ('.github/workflows', '.gitlab-ci.yml', '.gitlab', '.circleci', 'Jenkinsfile', '.travis.yml', 'azure-pipelines.yml',
            'appveyor.yml', '.appveyor.yml', '.buildkite', '.drone.yml', 'bitbucket-pipelines.yml')
WORKTREE_EXCLUDE = ':(exclude,top)%s/' % WORKTREES_DIR
MODULE_EXCLUDE = ':(exclude,top)'
TIMEOUT = 60

DIR_RE = re.compile(r'[A-Za-z0-9][A-Za-z0-9._-]*')
TOP_NAME_RE = re.compile(r'[A-Za-z0-9][A-Za-z0-9._-]*')
MODULE_NAME_RE = re.compile(r'[a-z0-9][a-z0-9_.-]*/[a-z0-9][a-z0-9_.-]*')
UNSAFE = ("'", '"', '\\', '\n', '\r')
TEMPLATE_PREFIX = 'Module checkout path: '
SCHEME_CRED_RE = re.compile(r'([A-Za-z][A-Za-z0-9+.-]*://)[^/\s]*@')
SCP_CRED_RE = re.compile(r'(^|[\s\'"(<=,])[^\s/@\'"(<=,]+@(?=[A-Za-z0-9.-]+:)')


class Refusal(Exception):
    def __init__(self, code: str, detail: str = ''):
        super().__init__(detail)
        self.code = code
        self.detail = detail


class CallRefused(Exception):
    def __init__(self, tool: str, args: tuple):
        self.tool = tool
        self.args_shape = ' '.join(args)
        super().__init__('%s %s' % (tool, self.args_shape))


def safe_text(text: str, unsafe: tuple = UNSAFE) -> bool:
    return not any(c in text for c in unsafe)


def abs_ok(text: str) -> bool:
    return os.path.isabs(text) and safe_text(text, ("'", '"', '\n', '\r'))


def module_path_ok(path: str) -> bool:
    parts = path.split('/')
    return (bool(path) and not path.startswith('/') and not path.startswith('.claude/') and '..' not in parts
            and '' not in parts and 'vendor' in parts[:-1] and safe_text(path))


def slot_ok(slot: str, value: str) -> bool:
    if slot == '<abs>':
        return abs_ok(value)
    if slot == '<git-dir-opt>':
        return value.startswith('--git-dir=') and abs_ok(value[len('--git-dir='):])
    if slot == '<rev-path>':
        ref, sep, path = value.partition(':')
        return bool(sep and path) and re.fullmatch(SLOTS['<ref>'], ref) is not None and safe_text(path)
    if slot == '<paths>':
        return value in CI_PATHS
    if slot == '<pathspecs>':
        if value == WORKTREE_EXCLUDE:
            return True
        return value.startswith(MODULE_EXCLUDE) and value.endswith('/') and module_path_ok(value[len(MODULE_EXCLUDE):-1])
    return re.fullmatch(SLOTS[slot], value) is not None


def allowed(tool: str, args: tuple, table: tuple | None = None) -> bool:
    for shape in (READS.get(tool, ()) if table is None else table):
        if shape and shape[-1] in ('<paths>', '<pathspecs>'):
            fixed, rest = shape[:-1], tuple(args[len(shape) - 1:])
            if len(args) < len(fixed) or not all(slot_ok(shape[-1], a) for a in rest):
                continue
        elif len(args) != len(shape):
            continue
        else:
            fixed = shape
        if all(a == s if s not in SLOTS else slot_ok(s, a) for s, a in zip(fixed, args)):
            return True
    return False


def strip_credentials(text: str) -> str:
    return SCP_CRED_RE.sub(r'\1', SCHEME_CRED_RE.sub(r'\1', text))


def read(tool: str, cwd: str, args: tuple, timeout: int = TIMEOUT) -> tuple[int, str, str]:
    args = tuple(args)
    if tool not in READS or not allowed(tool, args) or not abs_ok(cwd):
        raise CallRefused(tool, args)
    env = {k: v for k, v in os.environ.items() if k not in LOCATION_VARS}
    env.update(READ_ENV)
    if tool == 'state':
        env.pop(CALLER_VAR, None)
        argv = [sys.executable, '-I', STATE_PY] + list(args)
    else:
        env[CALLER_VAR] = 'opening'
        argv = ['git', '-C', cwd] + list(GIT_OPTS) + list(args) if tool == 'git' else [tool] + list(args)
    try:
        done = subprocess.run(argv, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              encoding='utf-8', errors='replace', timeout=timeout)
    except subprocess.TimeoutExpired:
        raise Refusal('HOST_READ_FAILED', '%s %s timed out after %d seconds' % (tool, args[0], timeout)) from None
    return done.returncode, done.stdout, strip_credentials(done.stderr)


def seat_path_ok(main: str, path: str) -> bool:
    if not abs_ok(path) or os.path.normpath(path) != path or not DIR_RE.fullmatch(os.path.basename(path)):
        return False
    # realpath on both sides, because git prints resolved paths where a note may hold a symlinked one such as /tmp.
    return os.path.realpath(os.path.dirname(path)) == os.path.realpath(os.path.join(main, WORKTREES_DIR))


def same_path(a: str, b: str) -> bool:
    return os.path.realpath(a) == os.path.realpath(b)


def observe_worktree(main: str, branch: str) -> tuple[str, str | None]:
    code, out, err = read('git', main, ('worktree', 'list', '--porcelain'))
    if code != 0:
        raise Refusal('ENV', 'git worktree list failed in %s: %s' % (main, err.strip()))
    found = []
    for block in out.strip().split('\n\n'):
        lines = block.splitlines()
        if not lines or not lines[0].startswith('worktree '):
            continue
        if 'branch refs/heads/%s' % branch in lines and not any(x == 'prunable' or x.startswith('prunable ') for x in lines):
            found.append(lines[0][len('worktree '):])
    if len(found) > 1:
        raise Refusal('BAD_VALUE', 'git shows branch %s in more than one worktree: %s' % (branch, ', '.join(found)))
    if not found:
        return ('none', None)
    if same_path(found[0], main):
        return ('main', None)
    return ('worktree', found[0])


def module_template(project_main: str) -> str | None:
    try:
        with open(os.path.join(project_main, 'CLAUDE.md'), encoding='utf-8') as f:
            lines = f.read().splitlines()
    except FileNotFoundError:
        return None
    for line in lines:
        if line.startswith(TEMPLATE_PREFIX):
            template = line[len(TEMPLATE_PREFIX):].strip()
            if not template or template.startswith('/') or '<repo>' not in template or '..' in template.split('/') or not safe_text(template):
                raise Refusal('BAD_VALUE', 'module checkout path template %s' % template)
            return template
    return None


def lock_url(project_main: str, cr: str, name: str) -> str:
    lock = os.path.join(project_main, cr, 'composer.lock')
    try:
        with open(lock, encoding='utf-8') as f:
            data = json.load(f)
    except (OSError, ValueError) as e:
        raise Refusal('LOCK_UNREADABLE', '%s: %s' % (lock, e)) from None
    entries = []
    if isinstance(data, dict):
        for group in ('packages', 'packages-dev'):
            if isinstance(data.get(group), list):
                entries += [p for p in data[group] if isinstance(p, dict)]
    match = [p for p in entries if p.get('name') == name]
    source = match[0].get('source') if match else None
    url = source.get('url') if isinstance(source, dict) else None
    if not isinstance(url, str) or not url:
        raise Refusal('LOCK_UNREADABLE', '%s holds no source url for %s' % (lock, name))
    return url


def nested_root(project_wt: str | None, path: str, name: str, branch: str) -> tuple[str | None, tuple | None]:
    if not project_wt:
        return None, ('REFUSED_MODULE', 'no checkout of %s: the project worktree is gone' % name)
    m = os.path.join(project_wt, path)
    if not os.path.realpath(m).startswith(os.path.realpath(project_wt) + os.sep):
        raise Refusal('REFUSED_MODULE', '%s at %s leaves the project worktree %s' % (name, m, project_wt))
    if not os.path.isdir(os.path.join(m, '.git')):
        return m, ('REFUSED_MODULE', 'no checkout of %s at %s' % (name, m))
    code, out, _ = read('git', m, ('branch', '--show-current'))
    if code != 0 or out.strip() != branch:
        return m, ('REFUSED_MODULE', '%s at %s is on %s, not %s' % (name, m, out.strip() or 'no branch', branch))
    return m, None


def external_root(project_main: str, projects_root: str, template: str, cr: str, name: str, branch: str, plan: str) -> tuple[str, str | None, tuple | None]:
    url = lock_url(project_main, cr, name)
    shown = strip_credentials(url)
    repo = re.split(r'[/:]', url)[-1]
    repo = repo[:-len('.git')] if repo.endswith('.git') else repo
    if not TOP_NAME_RE.fullmatch(repo):
        raise Refusal('BAD_VALUE', 'repo name %s derived from %s' % (repo, shown))
    c = os.path.join(projects_root, template.replace('<repo>', repo))
    if not os.path.isdir(os.path.join(c, '.git')):
        raise Refusal('REFUSED_MODULE', 'no checkout of %s at %s for %s, the flow never clones a module' % (name, c, shown))
    code, out, _ = read('git', c, ('remote', 'get-url', 'origin'))
    if code != 0 or out.strip() != url:
        raise Refusal('REFUSED_MODULE', 'origin of %s is %s, not the lock url %s' % (c, strip_credentials(out.strip()) or 'unset', shown))
    where, path = observe_worktree(c, branch)
    mw = os.path.join(c, WORKTREES_DIR, plan)
    if where != 'worktree':
        return c, None, ('REFUSED_MODULE', 'no worktree of %s on %s' % (c, branch))
    if not same_path(path, mw):
        return c, None, ('REFUSED_MODULE', 'git shows %s at %s, not %s' % (branch, path, mw))
    return c, path, None


def module_roots(project_main: str, project_wt: str | None, projects_root: str, modules: list, plan: str) -> list[dict]:
    # Execute-flow section 2b's derivation. A refusal that yields gives way to a merged block, the rest come first for their block.
    records = []
    template = None
    try:
        template = module_template(project_main)
    except Refusal as e:
        template_error = e
    else:
        template_error = None
    for mod in modules:
        mod = mod if isinstance(mod, dict) else {}
        name, path, branch = str(mod.get('name') or ''), str(mod.get('path') or ''), str(mod.get('branch') or '')
        rec = {'name': name, 'path': path, 'cr': '', 'branch': branch, 'kind': 'external' if template else 'nested',
               'main': project_main if not template else None, 'root': None, 'refusal': None}
        records.append(rec)
        try:
            if template_error:
                raise template_error
            if not MODULE_NAME_RE.fullmatch(name):
                raise Refusal('BAD_VALUE', 'module name %s' % name)
            suffix = 'vendor/' + name
            if not module_path_ok(path) or not (path == suffix or path.endswith('/' + suffix)):
                raise Refusal('BAD_VALUE', 'module path %s' % path)
            if not re.fullmatch(SLOTS['<branch>'], branch):
                raise Refusal('BAD_VALUE', 'module branch %s' % branch)
            rec['cr'] = path[:len(path) - len(suffix)]
            if template:
                rec['main'], rec['root'], soft = external_root(project_main, projects_root, template, rec['cr'], name, branch, plan)
            else:
                rec['root'], soft = nested_root(project_wt, path, name, branch)
            if soft:
                rec['refusal'] = {'code': soft[0], 'detail': soft[1], 'yields': True}
        except Refusal as e:
            rec['refusal'] = {'code': e.code, 'detail': e.detail, 'yields': False}
    return records
