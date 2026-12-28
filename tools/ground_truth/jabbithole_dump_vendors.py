#!/usr/bin/env python3
"""
Vendor stock from Jabbithole's database (writes apps/bezgelor_data/priv/data/ground_truth/jabbithole_database_vendors.json).

Usage:
    python3 -I tools/ground_truth/jabbithole_dump_vendors.py JABBITHOLE_SQL

JABBITHOLE_SQL is the PostgreSQL dump of Jabbithole's database (the "data reloaded" users' copy,
jabbithole-data-reloaded-users-free.sql, about 650 MB). Only its creatures and vendor_items tables are
read. The client tables (creature names) come from BEZGELOR_DATA_DIR, as for the other generators.

Jabbithole's vendor pages are what `tools/vendor_inventory_generator.py` already uses where the Wayback
Machine archived them (`jabbithole_vendors.json`). The database holds the same lists for every vendor its
contributors saw, archived page or not: for the 227 vendors with a page, it gives the page's items, in the
page's order (vendor_items by id), with the page's prices (main_price where the currency is 1, credits), on
226 of them; the other has five more items than its page. Its vendor_items rows carry the Item2 id
(game_id_item); its creatures carry no Creature2 id, only a name and a world.

So a vendor of npc_vendors.json gets the list of the Jabbithole vendor that has its name (English
LocalizedText) and:

  * `world`: is the one vendor of that name in a world where the captures spawn the creature; or
  * `name`: the creature has no captured spawn, its name is no other vendor's in npc_vendors.json, and one
    Jabbithole vendor has that name; or
  * `stock`: neither rule picks one, but every Jabbithole vendor of that name sells the same items. The
    Settler improvements' vendors are the case: the server puts them up beside a depot, so they have no
    captured spawn, and one name stands for several creatures (six "Settler Tech-Totem Vendor" rows in
    npc_vendors.json, ten Jabbithole vendors of that name, all selling the same three Tech-Totems). The list
    is that of the lowest Jabbithole id, in its order; the generator gives it provenance `derived` (another
    creature's list, the same everywhere the name was seen), or `guess` where the name has one Jabbithole vendor
    only (`vendors` 1: nothing agrees with it).

A vendor that matches none, or several with different stock, keeps what it had. The file is not committed (like
jabbithole_vendors.json): the generator keeps the records it made from it when it is absent.
"""
import collections
import glob
import json
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "apps/bezgelor_data/priv/data"
OUT = DATA / "ground_truth" / "jabbithole_database_vendors.json"
TABLES = ("creatures", "vendor_items")


def read_dump(path):
    """The rows of TABLES from a pg_dump's COPY blocks: {table: [dict]}."""
    tables = {t: [] for t in TABLES}
    table, cols = None, None
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            if table is None:
                m = re.match(r"COPY (\w+) \((.*)\) FROM stdin;", line)
                if m and m.group(1) in tables:
                    table, cols = m.group(1), [c.strip() for c in m.group(2).split(",")]
                continue
            if line.startswith("\\."):
                table = None
                continue
            tables[table].append(dict(zip(cols, line.rstrip("\n").split("\t"))))
    return tables


def pick(candidates, spawn_worlds, name_count, stock):
    """The Jabbithole vendor whose list a vendor of ours gets, and how it was matched: `(creature, match)`, or None.

    `candidates` are the Jabbithole vendors with its name, `spawn_worlds` the worlds where the captures spawn
    it, `name_count` how many vendors of npc_vendors.json have that name, `stock` the vendor_items rows by
    Jabbithole creature id (see the module doc for the three rules).
    """
    here = [c for c in candidates if c["worldid"].isdigit() and int(c["worldid"]) in spawn_worlds]
    if len(here) == 1:
        return here[0], "world"
    if not spawn_worlds and name_count == 1 and len(candidates) == 1:
        return candidates[0], "name"
    if candidates and same_stock(candidates, stock):
        return min(candidates, key=lambda c: int(c["id"])), "stock"
    return None


def same_stock(candidates, stock):
    """Whether every Jabbithole vendor in `candidates` sells the same items (Item2 ids, order and price aside)."""
    lists = {frozenset(r["game_id_item"] for r in stock[c["id"]]) for c in candidates}
    return len(lists) == 1


def data_dir():
    return os.environ.get("BEZGELOR_DATA_DIR", os.path.expanduser("~/.local/share/bezgelor/data"))


def creature_names():
    texts = json.load(open(os.path.join(data_dir(), "texts.json")))
    texts = texts.get("texts", texts)
    names = {}
    for f in sorted(glob.glob(os.path.join(data_dir(), "creatures_part*.json"))):
        d = json.load(open(f))
        rows = d if isinstance(d, list) else next(v for v in d.values() if isinstance(v, list))
        for r in rows:
            names[r["ID"]] = texts.get(str(r.get("localizedTextIdName") or 0), "").strip()
    return names


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    dump = read_dump(sys.argv[1])
    names = creature_names()

    worlds = collections.defaultdict(set)
    for zone in json.load(open(DATA / "creature_spawns.json"))["zone_spawns"]:
        for s in zone["creature_spawns"]:
            worlds[s["creature_id"]].add(zone["world_id"])
    vendors = json.load(open(DATA / "npc_vendors.json"))["npc_vendors"]
    vendor_names = collections.Counter(names.get(v["creature_id"], "").lower() for v in vendors)

    stock = collections.defaultdict(list)
    for r in dump["vendor_items"]:
        if r["enabled"] == "t" and r["game_id_item"].isdigit():
            stock[r["creature_id"]].append(r)
    jabbithole = collections.defaultdict(list)
    for c in dump["creatures"]:
        if c["id"] in stock:
            jabbithole[c["name"].strip().lower()].append(c)

    out, unmatched = {}, collections.Counter()
    for v in vendors:
        cid = v["creature_id"]
        name = names.get(cid, "")
        candidates = jabbithole.get(name.lower(), [])
        picked = pick(candidates, worlds[cid], vendor_names[name.lower()], stock)
        if picked is None:
            unmatched["several" if len(candidates) > 1 else "none"] += 1
            continue
        c, match = picked
        items = []
        for r in sorted(stock[c["id"]], key=lambda r: int(r["id"])):
            price = int(r["main_price"]) if r["main_currency_id"] == "1" and r["main_price"].isdigit() else None
            items.append([int(r["game_id_item"]), price])
        out[str(cid)] = {
            "name": name,
            "jabbithole_id": int(c["id"]),
            "jabbithole_slug": c["slug"],
            "world": int(c["worldid"]) if c["worldid"].isdigit() else None,
            "match": match,
            "vendors": len(candidates),
            "last_seen_in": c.get("last_seen_in"),
            "items": items,
        }

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps({
        "_comment": "Vendor stock from Jabbithole's database dump (vendor_items), by Creature2 id; written by "
                    "tools/ground_truth/jabbithole_dump_vendors.py, read by tools/vendor_inventory_generator.py. "
                    "Not committed.",
        "creatures": out,
    }, indent=1, ensure_ascii=False) + "\n")
    print(f"wrote {OUT}: {len(out)} vendors ({collections.Counter(r['match'] for r in out.values())}); "
          f"unmatched: {dict(unmatched)}")


if __name__ == "__main__":
    main()
