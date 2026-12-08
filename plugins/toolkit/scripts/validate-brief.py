#!/usr/bin/env python3
"""Read-only validator for brief notes (crawl skill, the lead's desk).

Usage:
  validate-brief.py <brief note>         exit 0 valid, 1 with one violation per line
  validate-brief.py --desk <project dir> print each open desk note under the directory
  validate-brief.py --text <brief note>  print the brief text above the lead's notes

Exit 2 is a usage error or an unreadable path. Never writes. No third-party packages.

The checker owns the keys `brief` and `status` and ignores every other key. A note
with no frontmatter, or with frontmatter and no `brief:` key (a legacy brief), is valid
and never on the desk. A note whose frontmatter holds `brief:` is a desk note. A note that
opens a frontmatter block and never closes it is a violation.
"""
import os
import re
import sys

FILENAME_RE = re.compile(r"^brief - (.+)\.md$")
PLACEHOLDER_RE = re.compile(r"^\.brief - .+\.md\.icloud$")  # an iCloud-evicted note
KEY_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_-]*):(.*)$")
LEAD_NOTES = "## Lead's notes"
OLD_LEAD_SECTION = "## The lead's section"
PARTS = ["Items", "Decisions made for the user", "Waiting on the user"]
DIRECTIONS = {"plan", "execute", "wayfinder", "investigate", "-"}
GRANT_RE = re.compile(r'^- Standing grant \d{4}-\d{2}-\d{2}:.*"[^"]+"[^"]*\bfor\s+\S')
STATUSES = {"open", "closed"}


def split_note(text):
    """Return (frontmatter lines or None, body lines)."""
    lines = text.split("\n")
    if lines and lines[0].rstrip() == "---":
        for i in range(1, len(lines)):
            if lines[i].rstrip() == "---":
                return lines[1:i], lines[i + 1:]
    return None, lines


def top_keys(fm):
    keys = {}
    for line in fm:
        m = KEY_RE.match(line)
        if m:
            keys[m.group(1)] = m.group(2).strip().strip("\"'")
    return keys


def unfenced(lines):
    """Yield (index, line) for lines outside fenced code blocks."""
    fence = False
    for i, line in enumerate(lines):
        if line.lstrip().startswith("```"):
            fence = not fence
            continue
        if not fence:
            yield i, line


def brief_text(path):
    with open(path, encoding="utf-8") as f:
        lines = f.read().split("\n")
    for i, line in unfenced(lines):
        if line.rstrip() in (LEAD_NOTES, OLD_LEAD_SECTION):
            return "\n".join(lines[:i])
    return "\n".join(lines)


def check_body(body):
    out = []
    lines = list(unfenced(body))
    starts = [i for i, line in lines if line.rstrip() == LEAD_NOTES]
    if len(starts) > 1:
        out.append("body: more than one '%s' heading" % LEAD_NOTES)
    if not starts:
        return out
    section = []
    for i, line in lines:
        if i <= starts[0]:
            continue
        if line.startswith("## "):
            break
        section.append(line)
    heads = [line[4:].strip() for line in section if line.startswith("### ")]
    if heads != PARTS:
        out.append("body: Lead's notes must hold %s in that order, found %s" % (
            ", ".join("### " + p for p in PARTS), ", ".join(heads) or "no ### heading"))
        return out
    part = None
    for line in section:
        if line.startswith("### "):
            part = line[4:].strip()
        elif part == "Items" and line.startswith("- "):
            fields = [f.strip() for f in line[2:].split(" | ")]
            if len(fields) != 5 or fields[1] not in DIRECTIONS:
                out.append("body: Items bullet must read '- <item> | <direction> | <worker or -> | <plan note link or -> | <state>' with direction one of plan, execute, wayfinder, investigate, -: %s" % line)
        elif part == "Decisions made for the user" and line.startswith("- Standing grant") and not GRANT_RE.match(line):
            out.append("body: standing grant must read '- Standing grant <YYYY-MM-DD>: \"<the user's words>\" for <items>': %s" % line)
    return out


def validate(path):
    with open(path, encoding="utf-8") as f:
        text = f.read()
    fm, body = split_note(text)
    if fm is None:
        return ["frontmatter: no closing '---' line"] if text.startswith("---") else []
    keys = top_keys(fm)
    if "brief" not in keys:
        return []
    out = []
    m = FILENAME_RE.match(os.path.basename(path))
    if not m or keys["brief"] != m.group(1):
        out.append("brief: '%s' must equal the file name's <name>" % keys["brief"])
    if keys.get("status") not in STATUSES:
        out.append("status: must be open or closed, found '%s'" % keys.get("status", ""))
    return out + check_body(body)


def desk(root):
    found = []
    for d, _, files in os.walk(root):
        for name in files:
            if PLACEHOLDER_RE.match(name):
                print("validate-brief.py: not downloaded, so the desk cannot read its status: %s" % os.path.join(d, name), file=sys.stderr)
                continue
            if not FILENAME_RE.match(name):
                continue
            path = os.path.join(d, name)
            with open(path, encoding="utf-8") as f:
                fm, _ = split_note(f.read())
            if fm is None:
                continue
            keys = top_keys(fm)
            if "brief" in keys and keys.get("status") == "open":
                found.append(path)
    return sorted(found)


def main(argv):
    try:
        if len(argv) == 3 and argv[1] == "--desk" and os.path.isdir(argv[2]):
            print("\n".join(desk(argv[2])))
            return 0
        if len(argv) == 3 and argv[1] == "--text":
            print(brief_text(argv[2]), end="")
            return 0
        if len(argv) == 2 and not argv[1].startswith("--"):
            violations = validate(argv[1])
            for v in violations:
                print("VIOLATION: " + v)
            return 1 if violations else 0
    except (OSError, UnicodeDecodeError) as e:
        print("validate-brief.py: cannot read: %s" % e, file=sys.stderr)
        return 2
    print("usage: validate-brief.py <brief note> | --desk <project dir> | --text <brief note>", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
