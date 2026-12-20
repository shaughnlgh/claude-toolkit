#!/usr/bin/env python3
# Captures the uncommitted diff of one or several repo roots into one file and prints it as JSON. Usage: slice-capture.py --scratch <dir> --base <HEAD|sha> --root <dir> [--repo <dir>]... [--repo-base '<dir>=<sha>']... [--since <earlier output file>]
# Exit 2: a bad argument or a failed git call, with one "slice-capture: <reason>" line on stderr.
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile

BASE = re.compile(r"(HEAD|[0-9a-f]{7,40})\Z")
# Claude Code creates linked worktrees here, and git lists each as one untracked directory that git diff --no-index cannot read.
OWN_WORKTREES = ":(exclude,top).claude/worktrees/"
NUL = bytes(1)


def fail(reason):
    print("slice-capture: " + reason, file=sys.stderr)
    sys.exit(2)


def parse(argv):
    opts = {"--scratch": None, "--base": None, "--root": None}
    since = None
    repos = []
    repo_bases = []
    i = 0
    while i < len(argv):
        flag = argv[i]
        if flag not in opts and flag not in ("--repo", "--repo-base", "--since"):
            fail("unknown argument " + repr(flag))
        if i + 1 >= len(argv):
            fail(flag + " needs a value")
        value = argv[i + 1]
        if flag == "--repo":
            repos.append(value)
        elif flag == "--repo-base":
            repo_bases.append(value)
        elif flag == "--since":
            if since is not None:
                fail("--since given twice")
            since = value
        elif opts[flag] is not None:
            fail(flag + " given twice")
        else:
            opts[flag] = value
        i += 2
    for flag, value in opts.items():
        if value is None:
            fail(flag + " is required")
    if not BASE.match(opts["--base"]):
        fail("--base must be HEAD or a 7 to 40 character lowercase hex sha, got " + repr(opts["--base"]))
    if not os.path.isabs(opts["--scratch"]):
        fail("--scratch must be an absolute path, got " + repr(opts["--scratch"]))
    for flag, value in [("--root", opts["--root"])] + [("--repo", r) for r in repos]:
        if not os.path.isabs(value) or not os.path.isdir(value):
            fail(flag + " must be an absolute existing directory, got " + repr(value))
    root = os.path.normpath(opts["--root"])
    repos = [os.path.normpath(r) for r in repos]
    for r in repos:
        if os.path.commonpath([root, r]) != root:
            fail("--repo " + repr(r) + " is not --root or under it")
        if repos.count(r) > 1:
            fail("--repo " + repr(r) + " is given twice")
    bases = {}
    for spec in repo_bases:
        d, eq, sha = spec.rpartition("=")
        d = os.path.normpath(d) if d else d
        if not eq or d not in repos:
            fail("--repo-base " + repr(spec) + " must be '<dir>=<sha>' with <dir> equal to a --repo")
        if not BASE.match(sha):
            fail("--repo-base sha must be HEAD or a 7 to 40 character lowercase hex sha, got " + repr(sha))
        if d in bases:
            fail("--repo-base " + repr(d) + " is given twice")
        bases[d] = sha
    return opts["--scratch"], opts["--base"], root, repos, bases, None if since is None else read_since(since)


def read_since(path):
    try:
        with open(path, "rb") as fh:
            entries = json.loads(fh.read().decode("utf-8", "surrogateescape"))["pathHashes"]
        if not isinstance(entries, list) or not all(isinstance(e, dict) and isinstance(e.get("path"), str) and isinstance(e.get("hash12"), str) for e in entries):
            raise ValueError("pathHashes is not a list of {path, hash12} strings")
    except (OSError, ValueError, KeyError, TypeError) as e:
        fail("--since " + repr(path) + " is not a readable slice-capture output with pathHashes: " + str(e))
    return {e["path"]: e["hash12"] for e in entries}


def content_hash(repo, rel):
    p = os.path.join(repo, rel)
    try:
        if os.path.islink(p):
            return "link-" + hashlib.sha256(os.readlink(p).encode("utf-8", "surrogateescape")).hexdigest()[:12]
        if not os.path.isfile(p):
            return "absent"
        with open(p, "rb") as fh:
            return hashlib.sha256(fh.read()).hexdigest()[:12]
    except OSError as e:
        fail("could not hash " + repr(p) + ": " + str(e))


def git(repo, *args, ok=(0,)):
    try:
        done = subprocess.run(["git", *args], cwd=repo, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except OSError as e:
        fail("git could not start in " + repo + ": " + str(e))
    if done.returncode not in ok:
        lines = done.stderr.decode("utf-8", "replace").strip().splitlines()
        fail("git " + " ".join(a if isinstance(a, str) else a.decode("utf-8", "replace") for a in args) + " exited " + str(done.returncode) + " in " + repo + (": " + lines[0] if lines else ""))
    return done.stdout


def listed(out, prefix):
    names = []
    for line in out.decode("utf-8", "surrogateescape").split("\n"):
        if line:
            names.append('"' + prefix + line[1:] if line.startswith('"') else prefix + line)
    return names


def raw_names(out):
    return [f.decode("utf-8", "surrogateescape") for f in out.split(NUL) if f]


def main():
    scratch, base, root, given, bases, since = parse(sys.argv[1:])
    multi = bool(given)
    repos = []
    for repo in given or [root]:
        rel = os.path.relpath(repo, root)
        prefix = "" if rel == "." else rel + "/"
        nested = [os.path.relpath(o, repo) for o in given if o != repo and os.path.commonpath([repo, o]) == repo]
        repos.append((repo, prefix, nested, bases.get(repo, base)))
    os.makedirs(scratch, exist_ok=True)
    out = bytearray()
    paths = []
    path_hashes = []
    untracked_shown = []
    parts = []
    for repo, prefix, nested, base in repos:
        flags = ["--src-prefix=a/" + prefix, "--dst-prefix=b/" + prefix] if multi else []
        spec = [OWN_WORKTREES] + [":(exclude,top)" + n + "/" for n in nested]
        tracked = ["--", "."] + spec[1:] if multi else []
        seg = git(repo, "diff", *flags, base, *tracked)
        untracked = git(repo, "ls-files", "--others", "--exclude-standard", "-z", "--", *spec)
        for f in untracked.split(NUL):
            if f:
                seg += git(repo, "diff", "--no-index", *flags, "--", "/dev/null", f, ok=(0, 1))
        out += seg
        shown = listed(git(repo, "-c", "core.quotePath=false", "diff", base, "--name-only", *tracked), prefix)
        new = listed(git(repo, "-c", "core.quotePath=false", "ls-files", "--others", "--exclude-standard", "--", *spec), prefix)
        shown += new
        untracked_shown += new
        # The quoted names in shown cannot be opened, so the hashes read the same two lists in their -z form, which git prints in the same order.
        raw = raw_names(git(repo, "diff", base, "--name-only", "-z", *tracked)) + raw_names(untracked)
        if len(raw) != len(shown):
            fail("git listed " + str(len(shown)) + " paths and " + str(len(raw)) + " NUL-separated names in " + repo)
        paths += shown
        path_hashes += [{"path": p, "hash12": content_hash(repo, r)} for p, r in zip(shown, raw)]
        parts.append({"root": repo, "hash12": hashlib.sha256(seg).hexdigest()[:12], "empty": not seg})
    hash12 = hashlib.sha256(out).hexdigest()[:12]
    try:
        fd, tmp = tempfile.mkstemp(prefix="slice.", suffix=".tmp", dir=scratch)
        with os.fdopen(fd, "wb") as fh:
            fh.write(out)
        diff_path = os.path.join(scratch, "slice-" + hash12 + ".diff")
        os.replace(tmp, diff_path)
    except OSError as e:
        fail("could not write the diff under " + scratch + ": " + str(e))
    result = {"diffPath": diff_path, "hash12": hash12, "empty": not out, "paths": paths, "untracked": untracked_shown, "pathHashes": path_hashes}
    if since is not None:
        now = {e["path"]: e["hash12"] for e in path_hashes}
        result["changedSince"] = sorted(p for p in set(since) | set(now) if since.get(p) != now.get(p))
    if multi:
        result["parts"] = parts
    sys.stdout.buffer.write(json.dumps(result, ensure_ascii=False).encode("utf-8", "surrogateescape") + b"\n")


if __name__ == "__main__":
    main()
