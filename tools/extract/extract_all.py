#!/usr/bin/env python3
"""Rebuild every extracted WildStar data file from your own client, in one run.

    python3 -I tools/extract/extract_all.py --db-dir <DB> [--lang-file <en-US.bin>]
        [--out DIR] [--terrain] [--check DIR]
    python3 -I tools/extract/extract_all.py --client-dir <install>/Patch [--out DIR] [--terrain]
        [--keep-unpacked [DIR]]

It runs the producers in order:

  0. the archive unpacker (only with --client-dir), into a temporary directory that is
     removed afterwards; --keep-unpacked keeps the unpacked DB/*.tbl and lang/en-US.bin in
     DIR instead (default $WILDSTAR_DATA, else $XDG_DATA_HOME/bezgelor/client-data, where the
     generators in tools/ read them)
  1. tools/tbl_extractor/language_extractor.py      (texts.json; the table joins need it)
  2. tools/tbl_extractor/extract_game_data.py       (all tables and raw dumps)
  3. tools/tbl_extractor/item_special.py            (ItemSpecial.json, item_specials.json)
  4. tools/tbl_extractor/model_events.py            (ModelEvents.json; only with --client-dir,
                                                     it reads the models in the archive)
  5. tools/terrain/extract_terrain.py               (only with --terrain)

and then writes manifest.json (file, sha256, size, producer and source table of
every file). The default output directory is $XDG_DATA_HOME/bezgelor/data; the
server finds it through the BEZGELOR_DATA_DIR environment variable.

--check DIR compares a fresh output with an existing directory and reports every
file as identical, differs (with a short reason) or missing. It exits 1 when any
file differs or is missing, so it can be used as a gate. (Terrain, written to its
own directory, is listed in the manifest but not compared.)

Python 3 standard library only. Every path is an argument; no path is hard-coded.
Argument order and the manifest format are stable so two runs give the same
bytes.
"""

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent.parent
TOOLS = REPO / "tools"
TBL_EXTRACTOR = TOOLS / "tbl_extractor"
UNPACKER = TOOLS / "archive" / "unpack.py"

sys.path.insert(0, str(TBL_EXTRACTOR))
import extract_game_data  # noqa: E402


def default_out():
    base = os.environ.get("XDG_DATA_HOME") or os.path.join(os.path.expanduser("~"), ".local", "share")
    return os.path.join(base, "bezgelor", "data")


def default_unpacked():
    """Where --keep-unpacked keeps the client's tables: the WILDSTAR_DATA the generators read."""
    env = os.environ.get("WILDSTAR_DATA")
    if env:
        return env
    base = os.environ.get("XDG_DATA_HOME") or os.path.join(os.path.expanduser("~"), ".local", "share")
    return os.path.join(base, "bezgelor", "client-data")


def default_terrain_out():
    """The terrain directory BezgelorData.Terrain.dir/0 reads (BEZGELOR_TERRAIN_DIR)."""
    env = os.environ.get("BEZGELOR_TERRAIN_DIR")
    if env:
        return env
    base = os.environ.get("XDG_DATA_HOME") or os.path.join(os.path.expanduser("~"), ".local", "share")
    return os.path.join(base, "bezgelor", "terrain")


def run(cmd, **kwargs):
    print("+ " + " ".join(str(c) for c in cmd))
    subprocess.run([str(c) for c in cmd], check=True, **kwargs)


def unpack_client(client_dir, work):
    """Extract DB/*.tbl and en-US.bin from the archives into `work`."""
    client_dir = Path(client_dir)
    db_index = client_dir / "ClientData.index"
    en_index = client_dir / "ClientDataEN.index"
    if not db_index.exists():
        raise SystemExit("error: %s not found (--client-dir must be the install's Patch folder)" % db_index)

    db_dir = work / "DB"
    run([sys.executable, "-I", UNPACKER, "extract", db_index, "DB/*.tbl", db_dir, "--flat"])

    lang_file = None
    if en_index.exists():
        lang_dir = work / "lang"
        run([sys.executable, "-I", UNPACKER, "extract", en_index, "en-US.bin", lang_dir, "--flat"])
        lang_file = lang_dir / "en-US.bin"
    else:
        print("warning: %s not found; skipping texts.json (pass --lang-file to add it)" % en_index)
    return db_dir, lang_file


def produced_files():
    """Every output file the table extractor writes, with its source table."""
    files = []
    for tbl_name, config in extract_game_data.TABLE_CONFIG.items():
        source = config.get("source", tbl_name)
        split = config.get("split")
        if split:
            for part in range(1, split + 1):
                files.append((f"{config['output']}_part{part}.json", "ClientDB " + source))
        else:
            files.append((config["output"], "ClientDB " + source))
    return files


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def build_manifest(out_dir, terrain_dir):
    entries = []
    for name, table in produced_files():
        path = out_dir / name
        entries.append({"file": name, "sha256": sha256(path), "size": path.stat().st_size,
                        "producer": "tools/tbl_extractor/extract_game_data.py", "table": table})
    texts = out_dir / "texts.json"
    if texts.exists():
        entries.append({"file": "texts.json", "sha256": sha256(texts), "size": texts.stat().st_size,
                        "producer": "tools/tbl_extractor/language_extractor.py",
                        "table": "lang/en-US.bin"})
    for name, table in (("ItemSpecial.json", "ItemSpecial.tbl"),
                        ("item_specials.json", "Item2.tbl + ItemSpecial.tbl")):
        path = out_dir / name
        entries.append({"file": name, "sha256": sha256(path), "size": path.stat().st_size,
                        "producer": "tools/tbl_extractor/item_special.py",
                        "table": "ClientDB " + table})
    models = out_dir / "ModelEvents.json"
    if models.exists():
        entries.append({"file": "ModelEvents.json", "sha256": sha256(models), "size": models.stat().st_size,
                        "producer": "tools/tbl_extractor/model_events.py",
                        "table": "Art/**/*.m3 + ClientDB Spell4, VisualEffect, ModelSequence"})
    if terrain_dir:
        for path in sorted(Path(terrain_dir).glob("*.bzt")):
            entries.append({"file": "terrain/" + path.name, "sha256": sha256(path),
                            "size": path.stat().st_size,
                            "producer": "tools/terrain/extract_terrain.py",
                            "table": "Map/*.area"})
    return {"generator": "tools/extract/extract_all.py", "files": entries}


def first_json_difference(a, b):
    """A short reason why two JSON files differ (row counts, first differing row)."""
    try:
        da, db = json.loads(a), json.loads(b)
    except (ValueError, UnicodeDecodeError):
        return "not both JSON; bytes differ"
    if not (isinstance(da, dict) and isinstance(db, dict)):
        return "JSON shape differs"
    ka, kb = next(iter(da), None), next(iter(db), None)
    if ka != kb:
        return "top-level key %r vs %r" % (ka, kb)
    ra, rb = da[ka], db[ka]
    if isinstance(ra, list) and isinstance(rb, list):
        if len(ra) != len(rb):
            return "row count %d vs %d" % (len(ra), len(rb))
        for i, (ra_i, rb_i) in enumerate(zip(ra, rb)):
            if ra_i != rb_i:
                keys = sorted(set(ra_i) | set(rb_i)) if isinstance(ra_i, dict) and isinstance(rb_i, dict) else []
                for k in keys:
                    if ra_i.get(k) != rb_i.get(k):
                        return "row %d field %r: %r vs %r" % (i, k, ra_i.get(k), rb_i.get(k))
                return "row %d differs" % i
        return "bytes differ but JSON is equal"
    return "bytes differ"


def check(out_dir, against):
    against = Path(against)
    names = [name for name, _ in produced_files()]
    names += ["texts.json", "ItemSpecial.json", "item_specials.json"]

    identical = differs = missing = 0
    for name in names:
        new = out_dir / name
        old = against / name
        if not old.exists():
            print("missing   %s" % name)
            missing += 1
            continue
        if not new.exists():
            print("missing   %s (not produced)" % name)
            missing += 1
            continue
        if sha256(new) == sha256(old):
            print("identical %s" % name)
            identical += 1
            continue
        with open(old, "rb") as f:
            old_bytes = f.read()
        with open(new, "rb") as f:
            new_bytes = f.read()
        if name.endswith(".json"):
            reason = first_json_difference(old_bytes, new_bytes)
        else:
            reason = "bytes differ"
        print("differs   %s: %s" % (name, reason))
        differs += 1

    print("\n%d identical, %d differ, %d missing" % (identical, differs, missing))
    return 0 if differs == 0 and missing == 0 else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--db-dir", help="directory holding the unpacked .tbl files")
    parser.add_argument("--lang-file", help="the unpacked language file (en-US.bin)")
    parser.add_argument("--client-dir", help="the install's Patch folder: unpack the archives first")
    parser.add_argument("--out", default=None, help="output directory (default: $XDG_DATA_HOME/bezgelor/data)")
    parser.add_argument("--terrain", action="store_true", help="also extract terrain heights (into --terrain-out)")
    parser.add_argument("--terrain-out", default=None,
                        help="terrain directory (default: $BEZGELOR_TERRAIN_DIR, else "
                             "$XDG_DATA_HOME/bezgelor/terrain, the directory the server reads)")
    parser.add_argument("--terrain-areas", help="already extracted map .area files for --terrain")
    parser.add_argument("--check", help="compare the output with this existing data directory and exit")
    parser.add_argument("--keep-unpacked", nargs="?", const="", default=None, metavar="DIR",
                        help="with --client-dir: keep the unpacked DB/*.tbl and lang/en-US.bin in DIR "
                             "(default: $WILDSTAR_DATA, else $XDG_DATA_HOME/bezgelor/client-data); "
                             "without it they go to a temporary directory that is removed")
    args = parser.parse_args()

    if args.keep_unpacked is not None and not args.client_dir:
        parser.error("--keep-unpacked keeps what --client-dir unpacks; with --db-dir nothing is unpacked")
    out_dir = Path(os.path.abspath(args.out or default_out()))
    work = None
    db_dir = args.db_dir
    lang_file = args.lang_file

    try:
        if args.client_dir:
            if args.keep_unpacked is None:
                work = Path(tempfile.mkdtemp(prefix="bezgelor-unpack-"))
                db_dir, unpacked_lang = unpack_client(args.client_dir, work)
            else:
                kept = Path(os.path.abspath(args.keep_unpacked or default_unpacked()))
                db_dir, unpacked_lang = unpack_client(args.client_dir, kept)
                print("== unpacked tables kept in %s" % kept)
            lang_file = lang_file or unpacked_lang
        if not db_dir:
            parser.error("either --db-dir or --client-dir is required")
        if not os.path.isdir(db_dir):
            parser.error("--db-dir is not a directory: %s" % db_dir)

        out_dir.mkdir(parents=True, exist_ok=True)

        # The language file first: extract_game_data's zone-tutorial join reads
        # texts.json, so it must exist before the tables run.
        if lang_file:
            if not os.path.isfile(lang_file):
                parser.error("--lang-file not found: %s" % lang_file)
            print("== language, %s" % lang_file)
            run([sys.executable, "-I", TBL_EXTRACTOR / "language_extractor.py", lang_file, out_dir / "texts.json"])
        elif not (out_dir / "texts.json").exists():
            parser.error("no language file: pass --lang-file <en-US.bin> (the unpacker finds it in "
                         "ClientDataEN) or put texts.json in %s; zone_tutorials.json and texts.json "
                         "cannot be rebuilt without it" % out_dir)
        else:
            print("== language: using the existing %s" % (out_dir / "texts.json"))

        print("== tables, %s -> %s" % (db_dir, out_dir))
        table_cmd = [sys.executable, "-I", TBL_EXTRACTOR / "extract_game_data.py", db_dir, out_dir,
                     "--texts", out_dir / "texts.json"]
        run(table_cmd)

        print("== item specials")
        run([sys.executable, "-I", TBL_EXTRACTOR / "item_special.py", db_dir, "--out", out_dir])

        if args.client_dir:
            print("== model events (the models' Hit times)")
            run([sys.executable, "-I", TBL_EXTRACTOR / "model_events.py", db_dir,
                 "--index", Path(args.client_dir) / "ClientData.index", "--out", out_dir])
        else:
            print("== model events: skipped (needs --client-dir: it reads the models in the archive)")

        if args.terrain:
            print("== terrain")
            terrain_out = os.path.abspath(args.terrain_out or default_terrain_out())
            cmd = [sys.executable, "-I", TOOLS / "terrain" / "extract_terrain.py", "--out", terrain_out]
            if args.terrain_areas:
                cmd += ["--areas", args.terrain_areas]
            elif args.client_dir:
                cmd += ["--patch", os.path.abspath(args.client_dir)]
            # The map of each world comes from the World.json just written.
            run(cmd, env=dict(os.environ, BEZGELOR_DATA_DIR=str(out_dir)))
        else:
            terrain_out = None

        manifest = build_manifest(out_dir, terrain_out)
        with open(out_dir / "manifest.json", "w", encoding="utf-8") as f:
            json.dump(manifest, f, indent=2, ensure_ascii=False)
            f.write("\n")
        print("== manifest: %d files" % len(manifest["files"]))

        if args.check:
            print("\n== check against %s" % args.check)
            return check(out_dir, args.check)
        return 0
    finally:
        if work is not None:
            shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
