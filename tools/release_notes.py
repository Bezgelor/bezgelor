#!/usr/bin/env python3
"""The release notes as a Markdown page (docs/players/release-notes.md).

    python3 -I tools/release_notes.py            # write docs/players/release-notes.md
    python3 -I tools/release_notes.py --check    # fail when the committed page is stale

The source is apps/bezgelor_world/priv/release_notes.json, the same file the server reads for the
website's release notes page, the Field Kit's News tab and `/c news`
(BezgelorWorld.BugReport.ReleaseNotes). Keep the file current with every release (AGENTS.md,
"Release notes"), then run this script and commit both.

Standard library only. The page is Markdown: one level-2 heading per release, then a level-3 heading
for each section that has items (New Features, Improvements, Fixes, Known Issues), each with its
icon. The Field
Kit's lines say so. A point release (a hotfix to the release, `point_releases` in the file) is a block
quote under the release's heading with a wrench, its version and date, and its lines. The HTML
comment at the top is stripped by the portal's renderer and marks the page as generated.
"""
import argparse
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "apps", "bezgelor_world", "priv", "release_notes.json")
OUTPUT = os.path.join(ROOT, "docs", "players", "release-notes.md")

INTRO = """<!-- Generated from apps/bezgelor_world/priv/release_notes.json by tools/release_notes.py. Do not edit by hand. -->

# Release notes

What changed in Bezgelor and in the Field Kit add-on, release by release, newest first. The Field
Kit's News tab and the `/c news` command in the game show the latest of these. Dates are in UTC.
"""

# The same sections, in the same order, as BezgelorWorld.BugReport.ReleaseNotes.Parser.
SECTIONS = [
    ("new", "✨ New Features"),
    ("improved", "⬆️ Improvements"),
    ("fixed", "\U0001f527 Fixes"),
    ("known_issues", "⚠️ Known Issues"),
]


# What a point release is called (BezgelorWorld.BugReport.ReleaseNotes.Parser.point_release_term/0).
POINT_RELEASE_TERM = "Hotfix"

# The server refuses to build with a longer line (BezgelorWorld.BugReport.ReleaseNotes.Parser).
MAX_TEXT = 240


def line(item):
    if isinstance(item, str):
        return item
    if item.get("credit"):
        return f"{item['text']} ({item['credit']})"
    return item["text"]


def group(item):
    return None if isinstance(item, str) else item.get("group")


def bullets(entry, key):
    """The section's items as `(group or None, line)`, the game's then the Field Kit's."""
    kit = entry.get("field_kit") or {}
    own = [(group(item), line(item)) for item in entry.get(key, [])]
    return own + [(f"Field Kit {kit.get('version')}", line(item)) for item in kit.get(key, [])]


def load(path):
    with open(path, encoding="utf-8") as f:
        entries = json.load(f)
    if not isinstance(entries, list):
        raise SystemExit(f"{path}: the file must hold a JSON array of entries")
    for i, e in enumerate(entries, 1):
        if not isinstance(e, dict) or not e.get("date") or not e.get("title"):
            raise SystemExit(f"{path}: entry {i} needs a date and a title")
        if not any(bullets(e, key) for key, _ in SECTIONS):
            raise SystemExit(f"{path}: entry {i} has no items")
        kit = e.get("field_kit") or {}
        for key, _ in SECTIONS:
            for item in [*e.get(key, []), *kit.get(key, [])]:
                text = item if isinstance(item, str) else item["text"]
                if len(text) > MAX_TEXT:
                    raise SystemExit(f"{path}: entry {i}: text longer than {MAX_TEXT} characters in {key}: {text[:60]}...")
        for release in e.get("point_releases", []):
            if not release.get("version") or not release.get("fixed"):
                raise SystemExit(f"{path}: entry {i}: a point release needs a version and at least one line in fixed")
            for item in release["fixed"]:
                text = item if isinstance(item, str) else item["text"]
                if len(text) > MAX_TEXT:
                    raise SystemExit(f"{path}: entry {i}: text longer than {MAX_TEXT} characters in {release['version']}: {text[:60]}...")
    return entries


def point_release(release):
    """A point release as a block quote: its term, version and date, then its lines as bullets."""
    head = f"> \U0001f527 **{POINT_RELEASE_TERM} {release['version']}** ({release['date']})"
    lines = [f"> - {line(item)}" for item in release.get("fixed", [])]
    return "\n".join([head, ">", *lines]) + "\n"


def render(entries):
    out = [INTRO]
    for e in entries:
        version = f"{e['version']}: " if e.get("version") else ""
        out.append(f"## {e['date']}: {version}{e['title']}\n")
        for release in e.get("point_releases", []):
            out.append(point_release(release))
        for key, label in SECTIONS:
            items = bullets(e, key)
            if items:
                out.append(f"### {label}\n")
                current, block = object(), []
                for grp, text in items:
                    if grp != current:
                        if block:
                            out.append("\n".join(block) + "\n")
                        block = [f"**{grp}**\n"] if grp else []
                        current = grp
                    block.append(f"- {text}")
                out.append("\n".join(block) + "\n")
    return "\n".join(out).rstrip("\n") + "\n"


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--check", action="store_true", help="fail when the page is stale")
    args = parser.parse_args(argv)

    text = render(load(SOURCE))
    if args.check:
        try:
            with open(OUTPUT, encoding="utf-8") as f:
                current = f.read()
        except FileNotFoundError:
            current = ""
        if current != text:
            print(f"{OUTPUT} is stale: run python3 -I tools/release_notes.py", file=sys.stderr)
            return 1
        print(f"{OUTPUT} is current")
        return 0

    with open(OUTPUT, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    print(f"wrote {OUTPUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
