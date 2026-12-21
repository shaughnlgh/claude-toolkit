#!/usr/bin/env python3
# Prints one JSON index of a plan note for execute-runner.js. Usage: plan-index.py <path> [--changed <file> [--prefix <root prefix>]].
import hashlib
import importlib.util
import json
import os
import re
import sys

_spec = importlib.util.spec_from_file_location("validate_plan", os.path.join(os.path.dirname(os.path.abspath(__file__)), "validate-plan.py"))
VP = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(VP)

# JavaScript's \s and String.prototype.trim whitespace set, not Python's, because the execute-runner harness cases pin splits on this set.
WS = "\t\n\x0b\x0c\r \xa0\u1680" + "".join(map(chr, range(0x2000, 0x200b))) + "\u2028\u2029\u202f\u205f\u3000\ufeff"
S = "[" + WS + "]"
FENCE = re.compile(r"[ \t]*(`{3,}|~{3,})[ \t]*([^" + WS + r"]*)[ \t]*\Z")
SECTION_HEADING = re.compile("##" + S)
SUBHEADING = re.compile("###" + S)
STEP_HEADING = re.compile("###" + S + "+[0-9]+[.)]")
NUMBERED = re.compile("[0-9]+[.)]" + S)
# [e2e] after the step number on a Validation Step's own heading line marks it end-to-end.
E2E_MARK = re.compile("(?:[0-9]+[.)]" + S + r"+)?\[e2e\]")
# [shots] directly after [e2e] marks an end-to-end step whose screenshots go to the evidence note.
SHOTS_MARK = re.compile("(?:[0-9]+[.)]" + S + r"+)?\[e2e\]" + S + r"*\[shots\]")
# [once] after the step number, or after [e2e] and [shots], marks a paid or slow step that runs only in the last validation pass.
ONCE_MARK = re.compile("(?:[0-9]+[.)]" + S + r"+)?(?:\[e2e\]" + S + r"*(?:\[shots\]" + S + r"*)?)?\[once\]")
STEP_SECTIONS = (("Implementation Steps", "implementationSteps"), ("Validation Steps", "validationSteps"))
HEADING_MAX = 120


def trim(s):
    return s.strip(WS)


def blank(line):
    return not trim(line)


# Same fence rule as validate-plan.py strip_fences: 3+ backticks or tildes, closed only by the same char at least as long with no info string.
def outside_fence(lines):
    out, opened = [], None
    for line in lines:
        m = FENCE.match(line)
        if not m:
            out.append(opened is None)
            continue
        if opened is None:
            opened = m.group(1)
        elif m.group(1)[0] == opened[0] and len(m.group(1)) >= len(opened) and not m.group(2):
            opened = None
        out.append(False)
    return out


def number_of(line):
    return int(re.match("[0-9]+", line).group())


# The step rule docs/workflows.md states, on a trimmed section's lines -> [(heading, marker line)], 0-based, the first line when no marker splits it.
def items(lines):
    outside = outside_fence(lines)
    at = lambda rx: [i for i, line in enumerate(lines) if outside[i] and rx.match(line)]
    heads, nums = at(SUBHEADING), at(NUMBERED)
    before = lambda i: sum(1 for h in heads if h < i)
    one_list = bool(nums) and all(number_of(lines[i]) == k + 1 for k, i in enumerate(nums))
    crosses = one_list and before(nums[0]) != before(nums[-1])
    by_heading = len(heads) > 1 and all(i > heads[0] for i in nums) and not crosses
    rising = [i for k, i in enumerate(nums) if all(number_of(lines[j]) < number_of(lines[i]) for j in nums[:k])]
    starts = at(STEP_HEADING) or (heads if by_heading else rising)
    if not starts:
        return [(re.sub(r"\.\Z", "", trim(lines[0])), 0)]
    return [(re.sub("^###" + S + "+", "", trim(lines[s]), count=1), s) for s in starts]


# execute-runner.js keeps a copy of this rule, because workflow scripts share no module.
def reaches(covers, changed):
    return not covers or any(p == e or (e.endswith("/") and p.startswith(e)) for p in changed for e in covers)


def usage(msg):
    print(f"plan-index: {msg}", file=sys.stderr)
    sys.exit(2)


# --changed <file> [--prefix <root prefix>] -> the changed paths with the prefix prepended, or None without --changed.
def changed_paths(args):
    if not args:
        return None
    if len(args) not in (2, 4) or args[0] != "--changed" or (len(args) == 4 and args[2] != "--prefix"):
        usage("usage: plan-index.py <plan note path> [--changed <file> [--prefix <root prefix>]]")
    prefix = args[3] if len(args) == 4 else ""
    if len(args) == 4 and (not prefix or not prefix.endswith("/") or ".." in prefix):
        usage(f"--prefix must be non-empty, end in / and hold no '..', got {prefix!r}")
    try:
        with open(args[1], encoding="utf-8") as f:
            # NUL separates the paths that git diff --name-only -z prints, unquoted.
            lines = f.read().replace("\0", "\n").splitlines()
    except (OSError, UnicodeDecodeError) as e:
        usage(f"cannot read --changed file {args[1]}: {e}")
    paths = []
    for line in lines:
        if not line:
            continue
        if line.startswith('"'):
            usage(f"--changed line is C-quoted, so list the paths with git diff -z, got {line!r}")
        if line.startswith("/") or ".." in line.split("/"):
            usage(f"--changed line must be repo-relative with no '..' segment, got {line!r}")
        if prefix + line not in paths:
            paths.append(prefix + line)
    return paths


# Covers lines outside fences in lines[start:end] -> (entries, error).
def covers_of(lines, outside, start, end):
    found = [VP.COVERS_LINE.match(lines[i]) for i in range(start, end) if outside[i]]
    found = [m.group(1) for m in found if m]
    if not found:
        return [], None
    if len(found) > 1:
        return [], "two Covers lines"
    return VP.parse_covers_line(found[0])


def main():
    if len(sys.argv) < 2:
        usage("usage: plan-index.py <plan note path> [--changed <file> [--prefix <root prefix>]]")
    changed = changed_paths(sys.argv[2:])
    raw = open(sys.argv[1], "rb").read()
    try:
        lines = raw.decode("utf-8").split("\n")
    except UnicodeDecodeError as e:
        sys.exit(f"plan-index: {sys.argv[1]} is not UTF-8: {e.reason} at byte {e.start}")
    outside = outside_fence(lines)
    # Every unfenced ## heading, so the runner ends each section at the next one.
    heads = [(i, trim(line[2:])) for i, line in enumerate(lines) if outside[i] and SECTION_HEADING.match(line)]
    index = {"sha256": hashlib.sha256(raw).hexdigest(), "sections": [{"name": name, "line": i + 1} for i, name in heads],
             "implementationSteps": [], "validationSteps": []}
    for name, key in STEP_SECTIONS:
        k = next((k for k, (_, n) in enumerate(heads) if n == name), None)
        if k is None:
            continue
        end = heads[k + 1][0] if k + 1 < len(heads) else len(lines)
        body = [i for i in range(heads[k][0] + 1, end) if not blank(lines[i])]
        if not body:
            continue
        steps = items(trim("\n".join(lines[body[0]:body[-1] + 1])).split("\n"))
        for k, (heading, at) in enumerate(steps):
            step = {"heading": heading[:HEADING_MAX], "line": body[0] + at + 1}
            if key == "validationSteps":
                step["e2e"] = bool(E2E_MARK.match(heading))
                step["shots"] = bool(SHOTS_MARK.match(heading))
                step["once"] = bool(ONCE_MARK.match(heading))
                stop = body[0] + steps[k + 1][1] if k + 1 < len(steps) else body[-1] + 1
                step["covers"], error = covers_of(lines, outside, body[0] + at, stop)
                if error:
                    step["coversError"] = error
                if changed is not None:
                    step["reached"] = reaches(step["covers"], changed)
            index[key].append(step)
    print(json.dumps(index, ensure_ascii=False))


if __name__ == "__main__":
    main()
