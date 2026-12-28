#!/usr/bin/env python3
"""Read-only validator for the canonical plan-note contract (plan-guide skill).

Usage: validate-plan.py <path to "plan - <slug>.md">

Exit codes:
  0  valid
  1  contract violation(s) — each printed as "VIOLATION: ..."
  2  usage error, unreadable path, or malformed/unsupported frontmatter

Each "FINDING: ..." line names a Run status block problem and leaves the exit code unchanged.

Never writes. No network, no vault config, no third-party packages.

Parser scope (deliberate, documented): this is NOT a YAML parser. It parses
exactly the frontmatter subset the plan-guide skill and another tool that writes
plan notes produce — top-level "key: value" scalars, bare "key:" (blank), lists
of scalars ("- item"), and lists of flat dicts ("- k: v" with indented "k: v"
continuations, one level deep). Anything else (block scalars, flow style on
structured keys, deeper nesting, tab indentation) is rejected with exit 2
rather than silently misparsed.
"""
import hashlib
import os
import re
import sys

SLUG_RE = re.compile(r"^[a-z0-9][a-z0-9-]*$")
FILENAME_RE = re.compile(r"^plan - (.+)\.md$")
KEY_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_-]*):(.*)$")
ITEM_KEY_RE = re.compile(r"^- (?:([A-Za-z_][A-Za-z0-9_-]*):(.*))?$")

# Contract, from plan-guide SKILL.md (Required plan frontmatter / status lifecycle
# / Required plan sections). All 18 keys must be PRESENT; `modules` and `repos`
# are validly BLANK for single-repo plans ("leave blank", not "leave out").
REQUIRED_KEYS = [
    "type", "date", "created", "updated", "project", "repo", "plan", "status",
    "approved", "tool", "branch", "ticket", "mr", "modules", "repos",
    "sessions", "tags", "related_topics",
]
STATUSES = {"planning", "review", "approved", "in-progress", "completed",
            "blocked", "abandoned"}
REQUIRED_HEADINGS = [
    "Objective", "Current Context", "Assumptions", "Affected Files",
    "Implementation Steps", "Validation Steps", "Risks", "Rollback Notes",
    "Open Questions", "Plan Changes During Execution", "Related Topics",
    "Linked Artifacts",
]
# "Plain Language Summary" (immediately after Objective) joined the contract on
# 2026-08-26. It is checked separately, gated on frontmatter `created`, so plans
# written before the convention existed are not retroactively broken. A plan with
# no parseable `created` (e.g. a same-day skeleton mid-scaffold) is NOT grandfathered.
PLAIN_LANGUAGE_SUMMARY_HEADING = "Plain Language Summary"
PLAIN_LANGUAGE_SUMMARY_SINCE = "2026-08-26"
# The completed-plan Remember: line rule is gated on `created` the same way, from the
# date the remember pass joined the workflow.
REMEMBER_LINE_SINCE = "2026-10-18"
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
# Group 1 is set on a `Remember pass owed:` line, which stays owed until a `Remember:` line follows it.
REMEMBER_LINE_RE = re.compile(r"^[ \t]*(?:- )?Remember( pass owed)?:", re.M)
# Run options (plan-guide SKILL.md § Run options). Optional and not in REQUIRED_KEYS,
# so a skeleton, an older note, and a note from another tool that writes plan notes still validate.
# A blank value reads as absent. A non-blank value is value-checked.
RUN_OPTION_VALUES = {
    "ceiling": {"none", "mr", "merge"},
    "nits": {"fix", "skip"},
    "tests": {"required", "manual"},
    "e2e": {"required", "skip"},
    "tag_merge": {"true", "false"},
    "thread_mode": {"manual", "automatic"},
    "draft_mr": {"true", "false"},
}
MODEL_KEYS = ("worker_model", "verifier_model")
# Mirrors the model value regex in scripts/resolve-models.sh.
MODEL_RE = re.compile(r"^[A-Za-z][A-Za-z0-9.:_-]*(\[1m\])?$")
EFFORTS = {"low", "medium", "high", "xhigh", "max", "inherit"}
SESSION_EFFORTS = {"low", "medium", "high", "xhigh", "max"}
RUN_OPTION_KEYS = list(RUN_OPTION_VALUES) + list(MODEL_KEYS) + ["verifier_effort", "session_model", "session_effort"]
# Keys whose structure the validator actually checks. Anything else is unknown
# metadata (another tool that writes plan notes may add e.g. worklogs, tracking, mockups): its indented
# block is consumed opaquely and tolerated, however it is shaped.
# Per-plan overrides of the repo's `Base branch:`, `MR reviewer:` and `MR review comment:` lines (plan-guide SKILL.md, Repo overrides).
REPO_OVERRIDE_RES = {
    "base_branch": re.compile(r"^[A-Za-z0-9][A-Za-z0-9._/-]*$"),
    "mr_reviewer": re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$"),
    "review_comment": re.compile(r"^[A-Za-z0-9@][A-Za-z0-9 @._/-]{0,199}$"),
}
# A plan-wide key, not a run option, so run-options.py never asks for it.
PLAN_TEXT_VALUES = {"public_text": {"strict"}}
# route, approval and brief keys (orchestration doctrine). Optional, checked only when non-blank.
# The two old route values read as execute.
ROUTES = {"plan", "execute", "direct-chain", "direct-drive"}
APPROVED_BY_RE = re.compile(r"^(user|lead-grant-[0-9]{4}-[0-9]{2}-[0-9]{2})$")
ROUTE_KEYS = ["route", "approved_by", "brief"]
VALIDATED_KEYS = (set(REQUIRED_KEYS) | {"parent"} | set(RUN_OPTION_KEYS) | set(REPO_OVERRIDE_RES)
                  | set(PLAN_TEXT_VALUES) | set(ROUTE_KEYS))


def die(msg):
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(2)


def unquote(v):
    v = v.strip()
    if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
        return v[1:-1]
    return v


def parse_frontmatter(lines):
    """Parse the narrow subset. Returns dict: key -> scalar str | list.
    List entries are str (scalar item) or dict (flat mapping)."""
    data = {}
    i, n = 0, len(lines)
    while i < n:
        raw = lines[i]
        if raw.strip() == "":
            i += 1
            continue
        if raw[0] in " \t":
            die(f"frontmatter line {i + 1}: unexpected indentation outside a list block")
        if "\t" in raw:
            die(f"frontmatter line {i + 1}: tab indentation is not supported")
        m = KEY_RE.match(raw)
        if not m:
            die(f"frontmatter line {i + 1}: not a 'key: value' line: {raw[:60]!r}")
        key, val = m.group(1), m.group(2).strip()
        if key not in VALIDATED_KEYS:
            # Unknown metadata: consume its indented block opaquely, tolerate any shape.
            j = i + 1
            while j < n and (lines[j].strip() == "" or lines[j][0] in " \t"):
                j += 1
            data[key] = unquote(val) if val and not val.startswith(("|", ">")) else "<opaque>"
            i = j
            continue
        if val.startswith(("|", ">")):
            die(f"frontmatter line {i + 1}: block scalars are not supported ('{key}')")
        if val != "":
            data[key] = unquote(val)
            i += 1
            continue
        # bare "key:" — blank scalar, or a following indented list block
        items, j = [], i + 1
        item_indent = None
        while j < n:
            ln = lines[j]
            if ln.strip() == "":
                j += 1
                continue
            indent = len(ln) - len(ln.lstrip(" "))
            if "\t" in ln[:indent + 1]:
                die(f"frontmatter line {j + 1}: tab indentation is not supported")
            if indent == 0:
                break
            stripped = ln.strip()
            if stripped.startswith("- "):
                if item_indent is None:
                    item_indent = indent
                if indent != item_indent:
                    die(f"frontmatter line {j + 1}: nested lists are not supported ('{key}')")
                im = ITEM_KEY_RE.match(stripped)
                if im and im.group(1):
                    v = im.group(2).strip()
                    if v.startswith(("|", ">")):
                        die(f"frontmatter line {j + 1}: block scalars are not supported ('{key}')")
                    items.append({im.group(1): unquote(v)})
                else:
                    items.append(unquote(stripped[2:]))
                j += 1
                continue
            # continuation "k: v" line belonging to the last dict item
            cm = KEY_RE.match(stripped)
            if cm and items and isinstance(items[-1], dict):
                if item_indent is not None and indent <= item_indent:
                    die(f"frontmatter line {j + 1}: unsupported structure under '{key}'")
                v = cm.group(2).strip()
                if v.startswith(("|", ">")):
                    die(f"frontmatter line {j + 1}: block scalars are not supported ('{key}')")
                items[-1][cm.group(1)] = unquote(v)
                j += 1
                continue
            die(f"frontmatter line {j + 1}: unsupported structure under '{key}': {stripped[:60]!r}")
        data[key] = items if items else ""
        i = j
    return data


def fence_mask(lines):
    """True for each line inside a fenced code block or on a fence line, by a small
    stateful scan (not a regex). A fence opens on a line that is only ``` or ~~~ (3+,
    optionally indented, optional info string) and closes on a later line of the SAME
    fence char that is at least as long, with nothing but the fence. An unclosed fence
    covers the rest of the lines. Not a Markdown parser beyond this."""
    mask, fence_char, fence_len = [], None, 0
    for line in lines:
        m = re.match(r"^[ \t]*(`{3,}|~{3,})[ \t]*(\S*)[ \t]*$", line)
        if m:
            ch, ln = m.group(1)[0], len(m.group(1))
            if fence_char is None:
                fence_char, fence_len = ch, ln
            elif ch == fence_char and ln >= fence_len and m.group(2) == "":
                fence_char = None
            mask.append(True)
            continue
        mask.append(fence_char is not None)
    return mask


def strip_fences(body):
    """Drop fenced code blocks, so example headings inside a fence don't satisfy the
    required-section check."""
    lines = body.split("\n")
    return "\n".join(l for l, f in zip(lines, fence_mask(lines)) if not f)


PLACEHOLDER_SUFFIX = ": in progress"


def last_flow_entry(fm):
    """The last sessions entry, skipping each worker- entry whose summary is exactly
    "<name>: in progress", or None."""
    sessions = fm.get("sessions")
    kept = []
    for entry in sessions if isinstance(sessions, list) else []:
        entry = entry if isinstance(entry, dict) else {}
        name, summary = str(entry.get("name") or ""), str(entry.get("summary") or "")
        if name.startswith("worker-") and summary == name + PLACEHOLDER_SUFFIX:
            continue
        kept.append(entry)
    return kept[-1] if kept else None


STATUS_HEADING = "Run status"
STATUS_OPEN = "<!-- toolkit:status-block printed from this machine's state file by note-record.py, a hand edit is replaced on the next print -->"
STATUS_HASH_LINE = "<!-- toolkit:status-block sha256:%s -->"
STATUS_HASH_RE = re.compile(r"^<!-- toolkit:status-block sha256:([0-9a-f]{64}) -->$")
CHANGES_HEADING = "Plan Changes During Execution"
STATUS_HEADING_RE = re.compile(rf"^##\s+{re.escape(STATUS_HEADING)}\s*$")


def status_block_hash(inner_lines) -> str:
    return hashlib.sha256("\n".join(inner_lines).encode("utf-8")).hexdigest()


def check_status_block(body, findings):
    """No heading: an older note, nothing to check. Two headings, a missing marker or a
    hash that differs: one finding each. Reads no fact out of the block."""
    lines = body.split("\n")
    mask = fence_mask(lines)
    heads = [i for i, l in enumerate(lines) if not mask[i] and STATUS_HEADING_RE.match(l)]
    if not heads:
        return
    if len(heads) > 1:
        findings.append(f"a second ## {STATUS_HEADING} heading: the next note-record.py write removes it "
                        "when it holds only a printed block or nothing, and refuses the note when it holds other text")
    end = next((i for i in range(heads[0] + 1, len(lines)) if not mask[i] and re.match(r"^##\s", lines[i])),
               len(lines))
    opens = [i for i in range(heads[0] + 1, end) if not mask[i] and lines[i] == STATUS_OPEN]
    hashes = [i for i in range(opens[0] + 1, end) if not mask[i] and STATUS_HASH_RE.match(lines[i])] if opens else []
    if not hashes:
        findings.append(f"the {STATUS_HEADING} block has no opening or hash marker")
        return
    if status_block_hash(lines[opens[0] + 1:hashes[0]]) != STATUS_HASH_RE.match(lines[hashes[0]]).group(1):
        findings.append(f"the {STATUS_HEADING} block differs from its stored hash, so it was edited by hand: "
                        "the next note-record.py write prints it again")


def section(body, heading):
    """Text of the `## <heading>` section up to the next `## ` heading, or None."""
    m = re.search(rf"^##\s+{re.escape(heading)}\s*$\n(.*?)(?=^##\s|\Z)", body, re.M | re.S)
    return m.group(1) if m else None


KEY_TAIL = r"(?P<key>.+) \[[^\[\],]+, score "
HELD_RE = re.compile(r"^\s*(?:[-*]\s+)?Finding held: " + KEY_TAIL)
CONFIRMED_RE = re.compile(r"^\s*(?:[-*]\s+)?Finding confirmed: " + KEY_TAIL)
SETTLE_RE = re.compile(r"^\s*(?:[-*]\s+)?Finding (?:fixed|intentional|did not matter|for the PR): (?P<rest>.+?)\s*$")


def settle_key(rest, open_keys):
    by_len = sorted(open_keys, key=len, reverse=True)
    for k in by_len:
        if rest.startswith(k + " ["):
            return k
    for k in by_len:
        if rest == k or (rest.startswith(k + " (") and rest.endswith(")")):
            return k
    return None


def change_lines(body):
    return (section(strip_fences(body), CHANGES_HEADING) or "").split("\n")


def open_held(body) -> list:
    # Lines under Plan Changes During Execution, outside fences, in note order. A held line opens its key and a later settle line closes it.
    keys = []
    for line in change_lines(body):
        m = HELD_RE.match(line)
        if m:
            if m.group("key") not in keys:
                keys.append(m.group("key"))
            continue
        m = SETTLE_RE.match(line)
        k = settle_key(m.group("rest"), keys) if m else None
        if k:
            keys.remove(k)
    return keys


def open_confirmed(body) -> list:
    # An important confirmed line opens its key, and a later settle line or a held line for it closes it, since open_held then tracks it.
    keys = []
    for line in change_lines(body):
        m = CONFIRMED_RE.match(line)
        if m:
            if line[m.end("key"):].startswith(" [important, ") and m.group("key") not in keys:
                keys.append(m.group("key"))
            continue
        m = HELD_RE.match(line)
        if m:
            if m.group("key") in keys:
                keys.remove(m.group("key"))
            continue
        m = SETTLE_RE.match(line)
        k = settle_key(m.group("rest"), keys) if m else None
        if k:
            keys.remove(k)
    return keys


# Ship-flow carried lines. On a several-repos note ship-flow section 8 writes `<name>: ` before each line.
NAME = r"(?:(?P<name>[A-Za-z0-9][A-Za-z0-9._/-]*): )?"
LEAD = r"^\s*(?:[-*]\s+)?" + NAME
CARRIED_FIX_RE = re.compile(LEAD + r"Carried fix: (?P<sha>[0-9a-f]{7,40}) for (?P<key>.+)$")
CARRIED_VAL_RE = re.compile(LEAD + r"Carried validation: (?P<sha>[0-9a-f]{7,40}) (?:(?P<passed>passed)\b|failed: (?P<steps>[0-9]+(?:, [0-9]+)*)(?:, not rerun: .*)?$)")
CARRIED_VAL_ANY_RE = re.compile(LEAD + r"Carried validation: (?P<sha>[0-9a-f]{7,40})\b")
ACCEPTED_RE = re.compile(LEAD + r"Validation step accepted: (?P<step>[0-9]+) \(")
FINDING_PR_RE = re.compile(LEAD + r"Finding for the PR: (?P<rest>.+)$")
VALIDATION_FIX_TITLE = "Carried validation failed on "


def same_sha(a, b):
    return a.startswith(b) or b.startswith(a)


def pr_key(rest):
    """`<file>: <title>` of a `Finding for the PR:` line: the text before the last ` [` ahead of the first `]: `."""
    end = rest.find("]: ")
    cut = rest.rfind(" [", 0, end if end >= 0 else len(rest))
    return rest[:cut] if cut > 0 else None


def carried_pending(body, prefixes=None, name=None) -> dict:
    """The carried validation state of one repo of the note. See ship-flow SKILL.md section 8 Record."""
    prefixes = prefixes or {}
    own_pre = "" if name is None else prefixes.get(name)
    findings, fixes, vals, accepted, val_fixes = [], [], [], [], []
    for pos, line in enumerate(change_lines(body)):
        m = FINDING_PR_RE.match(line)
        if m:
            k = pr_key(m.group("rest"))
            if k and k not in findings:
                findings.append(k)
            mine = m.group("name") == name if m.group("name") is not None else own_pre is not None and k and k.startswith(own_pre)
            if mine and k and ": " in k and k.split(": ", 1)[1].startswith(VALIDATION_FIX_TITLE):
                val_fixes.append(pos)
            continue
        m = CARRIED_FIX_RE.match(line)
        if m:
            pre = "" if m.group("name") is None else prefixes.get(m.group("name"))
            if pre is not None and pre + m.group("key") in findings:
                findings.remove(pre + m.group("key"))
            if m.group("name") == name:
                fixes.append((pos, m.group("sha")))
            continue
        m = ACCEPTED_RE.match(line)
        if m:
            accepted.append((pos, m.group("step")))
            continue
        m = CARRIED_VAL_ANY_RE.match(line)
        if m and m.group("name") == name:
            s = CARRIED_VAL_RE.match(line)
            kind = "other" if not s else "passed" if s.group("passed") else "failed"
            vals.append((pos, m.group("sha"), kind, s.group("steps").split(", ") if kind == "failed" else []))
    settles = lambda kind, vpos, steps: kind == "passed" or (kind == "failed" and all(any(p > vpos and a == n for p, a in accepted) for n in steps))
    # The one fix exit is spent only by a failure-fix finding of this repo that no later settled carried validation closed.
    fix_owed = not any(not any(vpos > f and settles(kind, vpos, steps) for vpos, _, kind, steps in vals) for f in val_fixes)
    settled = -1
    if vals and vals[-1][2] != "other":
        vpos, vsha, kind, steps = vals[-1]
        if settles(kind, vpos, steps):
            own = [i for i, (p, s) in enumerate(fixes) if p < vpos and same_sha(s, vsha)]
            settled = own[-1] if own else -1
    open_fixes = fixes[settled + 1:]
    sha = open_fixes[-1][1] if open_fixes else None
    status = "none"
    if sha:
        last = next((v for v in reversed(vals) if same_sha(v[1], sha)), None)
        status = "failed" if last and last[2] == "failed" else "none"
    return {"findings": findings, "sha": sha, "since": open_fixes[0][1] if open_fixes else None, "status": status,
            "fixOwed": fix_owed}


# A Validation Step body line naming the repo paths whose change makes the step rerun. plan-index.py loads this parser.
COVERS_LINE = re.compile(r"^[ \t]*Covers:(.*)$")
COVERS_GLOB = re.compile(r"[*?\[\]{}]")


def parse_covers_line(text) -> tuple:
    """Text after `Covers:` -> (entries, error). Entries are repo-relative files, or directories ending in /."""
    if not text.strip():
        return [], "empty Covers line"
    entries = [e.strip() for e in text.split(",")]
    for e in entries:
        if not e:
            return [], "empty entry"
        if COVERS_GLOB.search(e):
            return [], f"glob character in {e!r}"
        if e.startswith(("/", "~")):
            return [], f"absolute entry {e!r}"
        if any(s in (".", "..") for s in e.split("/")):
            return [], f"'.' or '..' segment in {e!r}"
        if re.search(r"\s", e):
            return [], f"space inside {e!r}"
    dup = next((e for i, e in enumerate(entries) if e in entries[:i]), None)
    if dup:
        return [], f"duplicate entry {dup!r}"
    return entries, None


STEP_START = re.compile(r"^(?:###[ \t]|[0-9]+[.)][ \t])")


def check_covers(body, violations):
    seen = 0
    for line in (section(strip_fences(body), "Validation Steps") or "").split("\n"):
        if STEP_START.match(line):
            seen = 0
        m = COVERS_LINE.match(line)
        error = parse_covers_line(m.group(1))[1] if m else None
        seen += 1 if m else 0
        if m and seen == 2:
            error = "two Covers lines in one step"
        if error:
            violations.append(f"Validation Steps: Covers line {line.strip()!r}: {error}")


def check_run_options(fm, violations):
    """Value-check each run option key that carries a value. An absent or blank key is never a violation."""
    for key in RUN_OPTION_KEYS:
        v = fm.get(key, "")
        if v == "":
            continue
        if not isinstance(v, str):
            violations.append(f"{key}: must be a single value, not a list")
        elif key in RUN_OPTION_VALUES:
            if v not in RUN_OPTION_VALUES[key]:
                violations.append(f"{key}: must be one of {', '.join(sorted(RUN_OPTION_VALUES[key]))}, got {v!r}")
        elif key in MODEL_KEYS:
            if "haiku" in v.lower():
                violations.append(f"{key}: haiku is not allowed on any role, got {v!r}")
            elif not MODEL_RE.match(v):
                violations.append(f"{key}: must be blank, a Claude Code model alias, or a model id, "
                                  f"with an optional [1m] suffix, got {v!r}")
        elif key == "session_model":
            if "haiku" in v.lower() or v == "inherit":
                violations.append(f"session_model: must be opus, sonnet, fable or a model id, never haiku or inherit, got {v!r}")
            elif not MODEL_RE.match(v):
                violations.append(f"session_model: must be opus, sonnet, fable or a model id, with an optional [1m] suffix, got {v!r}")
        elif key == "session_effort":
            if v not in SESSION_EFFORTS:
                violations.append(f"session_effort: must be one of {', '.join(sorted(SESSION_EFFORTS))}, got {v!r}")
        elif v not in EFFORTS:
            violations.append(f"verifier_effort: must be blank or one of {', '.join(sorted(EFFORTS))}, got {v!r}")
    for key, pattern in REPO_OVERRIDE_RES.items():
        v = fm.get(key, "")
        if v == "":
            continue
        if not isinstance(v, str) or not pattern.match(v) or ".." in v:
            violations.append(f"{key}: must match {pattern.pattern} with no '..', got {v!r}")
    for key, allowed in PLAN_TEXT_VALUES.items():
        v = fm.get(key, "")
        if v != "" and (not isinstance(v, str) or v not in allowed):
            violations.append(f"{key}: must be one of {', '.join(sorted(allowed))}, got {v!r}")


def brief_exists(path, name):
    """True when 'brief - <name>.md' sits beside the note or in a sibling directory '*-<name>'."""
    here = os.path.dirname(os.path.abspath(path))
    if os.path.isfile(os.path.join(here, f"brief - {name}.md")):
        return True
    root = os.path.dirname(here)
    return any(os.path.isfile(os.path.join(root, d, f"brief - {name}.md"))
               for d in os.listdir(root) if d.endswith("-" + name))


def check_route_keys(fm, path, violations):
    """Value-check route, approved_by and brief. An absent or blank key is never a violation."""
    for key in ROUTE_KEYS:
        v = fm.get(key, "")
        if v == "":
            continue
        if not isinstance(v, str):
            violations.append(f"{key}: must be a single value, not a list")
        elif key == "route":
            if v not in ROUTES:
                violations.append("route: must be one of execute, plan (direct-chain and direct-drive "
                                  f"read as execute), got {v!r}")
        elif key == "approved_by":
            if not APPROVED_BY_RE.match(v):
                violations.append("approved_by: must be user or lead-grant-<date>")
        elif not SLUG_RE.match(v) or not brief_exists(path, v):
            violations.append("brief: no 'brief - <v>.md' beside the note or in a sibling directory")


def main():
    if len(sys.argv) != 2:
        print("usage: validate-plan.py <path to 'plan - <slug>.md'>", file=sys.stderr)
        sys.exit(2)
    path = sys.argv[1]
    if not os.path.isfile(path):
        die(f"not an existing regular file: {path}")
    if not path.endswith(".md"):
        die(f"not a Markdown file: {path}")
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except OSError as e:
        die(f"cannot read {path}: {e}")

    fm_match = re.match(r"^---\n(.*?)\n---\n", text, re.S)
    if not fm_match:
        die("no frontmatter block found (expected '---' ... '---' at the top)")
    fm = parse_frontmatter(fm_match.group(1).split("\n"))
    body = text[fm_match.end():]

    violations = []
    basename = os.path.basename(path)
    dirname = os.path.basename(os.path.dirname(os.path.abspath(path)))

    # -- file and identity --
    fmatch = FILENAME_RE.match(basename)
    if not fmatch:
        violations.append(f"filename must match 'plan - <slug>.md', got {basename!r}")
        slug = None
    else:
        slug = fmatch.group(1)
        if not SLUG_RE.match(slug):
            violations.append(f"slug {slug!r} must match ^[a-z0-9][a-z0-9-]*$")
        plan_key = fm.get("plan")
        if isinstance(plan_key, str) and plan_key and plan_key != slug:
            violations.append(f"frontmatter plan: {plan_key!r} does not match filename slug {slug!r}")
    if fm.get("type") != "plan":
        violations.append(f"type: must be 'plan', got {fm.get('type')!r}")

    # -- required keys (unknown extras are tolerated by design) --
    for k in REQUIRED_KEYS:
        if k not in fm:
            violations.append(f"missing required frontmatter key: {k}")

    # -- status enum --
    status = fm.get("status")
    if "status" in fm:
        if not isinstance(status, str):
            violations.append("status: must be a single lifecycle value, not a list")
        elif status == "":
            violations.append("status: must not be blank")
        elif status not in STATUSES:
            violations.append(
                f"status {status!r} is not a lifecycle value ({', '.join(sorted(STATUSES))})")

    # -- run options (validated only when they carry a value) --
    check_run_options(fm, violations)
    check_route_keys(fm, path, violations)
    check_covers(body, violations)

    # -- parent/child directory relationship (only when parent: is present) --
    parent = fm.get("parent")
    if isinstance(parent, str) and parent:
        if not (dirname == parent or dirname.endswith("-" + parent)):
            violations.append(
                f"parent: {parent!r} does not match the plan directory suffix ({dirname!r})")
        else:
            parent_note = os.path.join(os.path.dirname(os.path.abspath(path)),
                                       f"plan - {parent}.md")
            if not os.path.isfile(parent_note):
                violations.append(f"parent plan note not found beside this one: plan - {parent}.md")

    # -- sessions --
    sessions = fm.get("sessions")
    if isinstance(sessions, list):
        seen_ids = set()
        for idx, entry in enumerate(sessions, 1):
            if not isinstance(entry, dict):
                violations.append(f"sessions entry {idx} is not a date/summary mapping")
                continue
            if not entry.get("date"):
                violations.append(f"sessions entry {idx}: missing date")
            if not entry.get("summary"):
                violations.append(f"sessions entry {idx}: missing summary")
            sid = entry.get("id", "")
            if sid:  # blank ids are fine and never duplicates
                if sid in seen_ids:
                    violations.append(f"sessions entry {idx}: duplicate session id {sid!r}")
                seen_ids.add(sid)
        last = sessions[-1] if sessions and isinstance(sessions[-1], dict) else {}
        finished = str(last.get("summary") or "").startswith("execute-flow finished:")
        held = open_held(body) if finished else []
        if held:
            violations.append(f"the last summary begins execute-flow finished: while {len(held)} held findings are open: {', '.join(held)}")
        confirmed = open_confirmed(body) if finished else []
        if confirmed:
            violations.append(f"the last summary begins execute-flow finished: while {len(confirmed)} confirmed findings are unsettled: {', '.join(confirmed)}")

    # -- modules / repos (validated only when present) --
    modules = fm.get("modules")
    if isinstance(modules, list):
        for idx, entry in enumerate(modules, 1):
            if not isinstance(entry, dict) or not entry.get("name"):
                violations.append(f"modules entry {idx}: missing name")
    repos = fm.get("repos")
    if isinstance(repos, list):
        for idx, entry in enumerate(repos, 1):
            if not isinstance(entry, dict) or not entry.get("repo"):
                violations.append(f"repos entry {idx}: missing repo")

    # -- required headings (presence only; prose quality is out of scope) --
    # Fenced code blocks are removed first (stateful scan) so example headings inside a
    # fence don't satisfy the real-section check.
    body_nocode = strip_fences(body)
    for h in REQUIRED_HEADINGS:
        if not re.search(rf"^##\s+{re.escape(h)}\s*$", body_nocode, re.M):
            violations.append(f"missing required heading: ## {h}")

    # -- Plain Language Summary (gated on `created`; see PLAIN_LANGUAGE_SUMMARY_SINCE) --
    created = fm.get("created")
    created_date = created if isinstance(created, str) and DATE_RE.match(created) else None
    grandfathered = created_date is not None and created_date < PLAIN_LANGUAGE_SUMMARY_SINCE
    if not grandfathered:
        if not re.search(rf"^##\s+{re.escape(PLAIN_LANGUAGE_SUMMARY_HEADING)}\s*$", body_nocode, re.M):
            violations.append(f"missing required heading: ## {PLAIN_LANGUAGE_SUMMARY_HEADING}")

    # -- completed plans carry the remember pass's record (gated on `created`; see
    # REMEMBER_LINE_SINCE) --
    remember_exempt = created_date is not None and created_date < REMEMBER_LINE_SINCE
    if status == "completed" and not remember_exempt:
        changes = section(body_nocode, CHANGES_HEADING) or ""
        lines = REMEMBER_LINE_RE.findall(changes)
        if not lines or lines[-1]:
            violations.append("status completed requires a Remember: line under "
                              "## Plan Changes During Execution, after any Remember pass owed: line "
                              "(remember pass not recorded)")

    # -- retired artifacts -- (tolerate whitespace; require a link-close/alias/space
    # boundary so a distinct artifact like `mr-description-notes` is not caught).
    if re.search(r"\[\[\s*mr-description(\s|\]|\|)", body):
        violations.append("links the retired mr-description artifact (removed from the contract)")

    findings = []
    check_status_block(body, findings)
    for f in findings:
        print(f"FINDING: {f}")
    if violations:
        for v in violations:
            print(f"VIOLATION: {v}")
        sys.exit(1)
    print(f"OK: {basename}")
    sys.exit(0)


if __name__ == "__main__":
    main()
