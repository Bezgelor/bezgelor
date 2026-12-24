#!/usr/bin/env python3
"""
Where the vendors, banks, mailboxes, taxis and guards of Settler improvements stood (writes
apps/bezgelor_data/priv/data/settler_structure_sightings.json).

Usage:
    python3 -I tools/ground_truth/jabbithole_settler_structures.py JABBITHOLE_SQL [--data-dir DIR] [--out FILE]
    python3 -I tools/ground_truth/jabbithole_settler_structures.py JABBITHOLE_SQL --check

JABBITHOLE_SQL is the PostgreSQL dump of Jabbithole's database (the "data reloaded" users' copy,
jabbithole-data-reloaded-users-free.sql, about 650 MB), or extracts of it holding the same COPY blocks;
only its creatures and coordinates tables are read. --data-dir is the extracted client tables
(BEZGELOR_DATA_DIR: creatures_part*.json, texts.json, PathSettlerImprovementGroup.json,
PathSettlerImprovement.json); the captured spawns come from apps/bezgelor_data/priv/data/creature_spawns.json.

A Settler improvement's structure is derived from the client where it can be
(`BezgelorWorld.Path.SettlerStructures`: the creature whose activation spell is the tier's display spell).
For a third of the tiers it cannot: the display spells of the vendor, bank, mailbox, taxi and guard
improvements ("Merchant - Settler Improvemnt - JGP - Tier 1", 40746, and its kin) have no effects and no
creature names them, so nothing went up when they were built (GitHub #2580). The retail server spawned
those units itself; Jabbithole's users saw them beside the depots (Quartermaster Dorne 10 units from the
Pikefall Expedition depot in Algoroc, Merchant Gideon beside Jeric's Claim's).

For each tier the client names no structure for (and `settler_structures.json` does not), at each
captured spawn of the group's depot:

  * the Jabbithole creatures of the depot's world seen within RADIUS units of it are the candidates;
  * a candidate's name (English LocalizedText) gives its Creature2 rows; only rows whose description
    says Settler, and is not a resource node, a depot, a campfire or generic "minfrastructure", count;
  * a candidate is the group's when it is of the group's kind (FAMILIES: a discount sign, a vendbot, a
    bank, a mailbox, a taxi, guards, a vendor ...; the group's kind is read from its name and the
    improvement's display spell description, the creature's from its name and description), when one
    name holds the other ("Combat Healing Field" and "Combat Healing Field Generator"), or when the
    creature is of some kind and they share a telling word that is not the depot's place ("Consumables"). A candidate two groups of the depot could take goes to the one whose
    name shares most words with it, then the lower group id;
  * of a name's Creature2 rows, the one whose description names the tier ("Tier 2" for the second),
    then the one sharing most words with the depot's description (its zone and tract), then the lowest id;
  * a unit whose row names another tier is dropped when units for this tier remain ("Basic", "Standard"
    and "Enhanced Eldan Tech Vendor" were all seen beside one depot);
  * it stands at the median of its sightings near the depot (Jabbithole rounds to the unit).

A display spell whose sighted tiers (AGREE or more) all put up the same one unit is listed under
"display_spells" with that unit: every sighted "Bank Box - Settler Improvement - JGP - Tier 1" (40755)
was the Settler Digital Bank Box 18838, so a bank no one saw beside its depot gets that box too.

A sighting is where the user stood or pointed, rounded: a few are above or below the client's floor or in a
rock. `corrections` in settler_structures.json names those with a better point and why; the unit then stands
there, and the recorded point stays beside it as "sighted_at".

What no candidate matches is listed under "unmatched" (the group, the tier, the depot), so the
gaps are known; the server puts nothing up for those unless "display_spells" names their spell.
"""
import argparse
import collections
import glob
import json
import math
import os
import re
import statistics
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "apps/bezgelor_data/priv/data"
OUT = DATA / "settler_structure_sightings.json"
TABLES = ("creatures", "coordinates")
RADIUS = 40.0
# A display spell stands for one unit everywhere once this many tiers of it were all seen as that unit.
AGREE = 3
MAX_UNITS = 6

# The kinds of structure, each a pattern read from both sides (group and creature). A group is of the
# first kind its name and display spell match (the order puts the narrow kinds first: a "Small Vendor
# Discount" is a discount sign, not a vendor).
FAMILIES = {
    "discount": r"discount",
    "market": r"farmer'?s market",
    "auction": r"auction",
    "totem": r"totem",
    "vendbot": r"vend ?bot|vendorbot|vending|buy-o-matic",
    "bank": r"\bbank",
    "mail": r"mail ?box|\bmail\b",
    "taxi": r"taxi|speeder|transport|bikes|stables|shuttle|teleport",
    "jobs": r"bounty|jobs|job board|hazardous",
    "sprinkler": r"sprinkler|hydro-grow",
    "crafting": r"crafting|tradeskill station",
    "tavern": r"tavern|bartender",
    "bots": r"battle ?bots?|warbots?",
    "guard": r"guard|troop|soldier|rifle|garrison|militia|mercenar|centurion|elites?\b|forces|turret|security",
    "vendor": r"merchant|vendor|quartermaster|trader|goods|recycl|clerk|purveyor|chef|brokers?\b",
}
# Words too common to tie a creature to a group by themselves.
COMMON = {"vendor", "merchant", "station", "field", "booster", "service", "machine", "boost", "basic",
          "standard", "enhanced", "exile", "dominion", "settlement", "outpost", "camp", "depot"}
# Creature2 descriptions that are no improvement's structure.
NOT_STRUCTURE = re.compile(r"settler resource|minfrastructure|settler depot|campfire|path contact|payoff", re.I)
WORD = re.compile(r"[a-z0-9']+")
STOP = {"settler", "the", "of", "and", "a", "to", "jgp", "klw", "dmarsh", "tier", "imp", "improvement",
        "improvemnt", "t1", "t2", "t3", "t4", "1", "2", "3", "4"}


def read_dump(paths):
    """The rows of TABLES from pg_dump COPY blocks (one dump or several extracts): {table: [dict]}."""
    tables = {t: [] for t in TABLES}
    for path in paths:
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
                row = dict(zip(cols, line.rstrip("\n").split("\t")))
                if table != "coordinates" or row.get("location_type") == "Creature":
                    tables[table].append(row)
    return tables


def rows_of(path):
    d = json.load(open(path))
    return d if isinstance(d, list) else next(v for v in d.values() if isinstance(v, list))


def name_of(text):
    """A creature's name without its plural form ("Settler Mailbox{p:Settler Mailboxes}")."""
    return re.sub(r"\{.*?\}", "", text or "").strip()


def client(data_dir):
    texts = json.load(open(os.path.join(data_dir, "texts.json")))
    texts = texts.get("texts", texts)
    creatures = {}
    for f in sorted(glob.glob(os.path.join(data_dir, "creatures_part*.json"))):
        for r in rows_of(f):
            creatures[r["ID"]] = r
    groups = {r["ID"]: r for r in rows_of(os.path.join(data_dir, "PathSettlerImprovementGroup.json"))}
    improvements = {r["ID"]: r for r in rows_of(os.path.join(data_dir, "PathSettlerImprovement.json"))}
    spells = {}
    spells_path = os.path.join(data_dir, "Spell4.json")
    if os.path.exists(spells_path):
        spells = {r["ID"]: r.get("description", "") for r in rows_of(spells_path)}
    else:
        for r in rows_of(os.path.join(data_dir, "spells.json")):
            spells[r.get("id", r.get("ID"))] = r.get("description", "")
    return texts, creatures, groups, improvements, spells


def families(text):
    found = {f for f, p in FAMILIES.items() if re.search(p, text, re.I)}
    # A vendbot is not a vendor in person ("Buy-O-Matic Bot Vendor" is a vendbot).
    return found - {"vendor"} if "vendbot" in found else found


def kind(text):
    """A group's kind: the first of FAMILIES its text matches, or None."""
    return next((f for f, p in FAMILIES.items() if re.search(p, text, re.I)), None)


def words(text):
    return {w for w in WORD.findall(text.lower()) if w not in STOP}


def structure_creature(row):
    d = row.get("description") or ""
    return re.search(r"settler", d, re.I) and not NOT_STRUCTURE.search(d)


def derived_spells(creatures):
    """Display spells the server derives a structure for (`SettlerStructures`' rule)."""
    out = set()
    for c in creatures.values():
        d = c.get("description") or ""
        if d.startswith("Settler Template - Improvement") or d.startswith("Settler Improvement"):
            for k in ("spell4IdActivate00", "spell4IdActivate01"):
                if c.get(k):
                    out.add(c[k])
    return out


def tier_rank(description, tier):
    d = description.lower()
    # "Tier 2" names an improvement tier; "Algoroc T1" is a tract (a zone part), not a tier.
    tiers = {int(n) for n in re.findall(r"tier ?(\d)", d)}
    if tier + 1 in tiers:
        return 0
    return 1 if not tiers or tier == 0 and tiers <= {1} else 2


def pick_row(ids, creatures, tier, depot_description):
    depot_words = words(depot_description)
    return min(ids, key=lambda cid: (tier_rank(creatures[cid].get("description") or "", tier),
                                     -len(words(creatures[cid].get("description") or "") & depot_words), cid))


def build(dump, data_dir, hand_groups):
    texts, creatures, groups, improvements, spells = client(data_dir)
    text = lambda i: texts.get(str(i or 0), "")
    derived = derived_spells(creatures)

    by_name = collections.defaultdict(set)
    for c in creatures.values():
        if structure_creature(c):
            n = name_of(text(c.get("localizedTextIdName"))).lower()
            if n:
                by_name[n].add(c["ID"])

    depots = collections.defaultdict(list)
    for zone in json.load(open(DATA / "creature_spawns.json"))["zone_spawns"]:
        for s in zone["creature_spawns"] + zone.get("object_spawns", []):
            depots[s["creature_id"]].append((zone["world_id"], tuple(s["position"])))

    seen = collections.defaultdict(list)
    for r in dump["coordinates"]:
        seen[r["location_id"]].append((float(r["x"]), float(r["y"]), float(r["z"])))
    by_world = collections.defaultdict(list)
    for c in dump["creatures"]:
        if c.get("worldid", "").isdigit() and c["id"] in seen and name_of(c["name"]).lower() in by_name:
            by_world[int(c["worldid"])].append(c)

    # depot creature -> [(group, tier, display spell description)] the client names no structure for
    lacking = collections.defaultdict(list)
    display = {}
    for g in sorted(groups.values(), key=lambda g: g["ID"]):
        if not g.get("pathSettlerHubId") or g["ID"] in hand_groups:
            continue
        for tier in range(4):
            imp = improvements.get(g.get(f"pathSettlerImprovementIdTier0{tier}") or 0)
            if imp and imp.get("spell4IdDisplay", 0) not in derived:
                lacking[g["creature2IdDepot"]].append((g, tier, spells.get(imp.get("spell4IdDisplay", 0), "")))
                display[(g["ID"], tier)] = imp.get("spell4IdDisplay", 0)

    found, unmatched = [], []
    for depot in sorted(lacking):
        tiers = lacking[depot]
        depot_description = creatures.get(depot, {}).get("description") or ""
        placed = depots.get(depot, [])
        if not placed:
            unmatched += [{"group_id": g["ID"], "tier": t, "depot": depot, "why": "depot not spawned"}
                          for g, t, _ in tiers]
            continue
        for world, (dx, dy, dz) in placed:
            # Jabbithole creature -> its sightings near this depot
            near = {}
            for c in by_world.get(world, []):
                pts = [p for p in seen[c["id"]] if math.hypot(p[0] - dx, p[2] - dz) <= RADIUS]
                if pts:
                    near[c["id"]] = (c, pts)
            owner = {}
            for jid, (c, _) in near.items():
                cname = name_of(c["name"])
                rows = by_name[cname.lower()]
                ctext = " ".join([cname] + [creatures[i].get("description") or "" for i in rows])
                best = None
                for g, _t, spell in {(g["ID"], 0): (g, 0, s) for g, _x, s in tiers}.values():
                    gname = text(g.get("localizedTextIdName"))
                    same_kind = kind(gname + " " + spell) in families(ctext)
                    holds = gname and (gname.lower() in cname.lower() or cname.lower() in gname.lower())
                    shared = families(ctext) and {w for w in words(gname) & words(ctext) - words(depot_description)
                                                  if len(w) >= 5 and w not in COMMON}
                    if same_kind or holds or shared:
                        score = (-len(words(gname) & words(ctext)), g["ID"])
                        best = min(best, score) if best else score
                if best:
                    owner[jid] = best[1]
            for g, tier, _spell in tiers:
                units = []
                for jid, gid in sorted(owner.items(), key=lambda kv: int(kv[0])):
                    if gid != g["ID"]:
                        continue
                    c, pts = near[jid]
                    cid = pick_row(by_name[name_of(c["name"]).lower()], creatures, tier, depot_description)
                    at = [round(statistics.median(p[i] for p in pts), 1) for i in range(3)]
                    if any(u["creature_id"] == cid for u in units):
                        continue
                    units.append({"creature_id": cid, "position": at, "sightings": len(pts),
                                  "jabbithole": name_of(c["name"])})
                # A tiered unit ("Eldan Tech Vendor Merchant Tier2") stands only for its own tier.
                own = [u for u in units if tier_rank(creatures[u["creature_id"]].get("description") or "", tier) < 2]
                units = own or units
                if units:
                    found.append({"group_id": g["ID"], "tier": tier, "world_id": world,
                                  "depot": [round(v, 1) for v in (dx, dy, dz)],
                                  "name": text(g.get("localizedTextIdName")), "units": units[:MAX_UNITS]})
                else:
                    unmatched.append({"group_id": g["ID"], "tier": tier, "depot": depot,
                                      "name": text(g.get("localizedTextIdName")), "why": "no sighting matched"})
    return {
        "_comment": ("The units Settler improvements put up where the client names none: Jabbithole's users' "
                     "sightings beside each depot, matched to the improvement by kind and name; written by "
                     "tools/ground_truth/jabbithole_settler_structures.py, do not edit. Read by "
                     "BezgelorWorld.Path.SettlerStructures after settler_structures.json."),
        "provenance": "reference",
        "radius": RADIUS,
        "groups": found,
        "display_spells": agreed(found, display, spells),
        "unmatched": unmatched,
    }


def correct(found, corrections):
    """Put the units `corrections` names at their corrected point, the recorded one kept as "sighted_at".
    A correction holds for the recorded point it was made for: with another one it is an error."""
    for c in corrections:
        hits = 0
        for f in found:
            if f["group_id"] in c["group_ids"] and f["world_id"] == c["world_id"]:
                for u in f["units"]:
                    if u["creature_id"] in c["creature_ids"] and u.get("sighted_at", u["position"]) == c["sighted_at"]:
                        u["position"], u["sighted_at"] = c["position"], c["sighted_at"]
                        hits += 1
        if hits != len(c["creature_ids"]):
            raise ValueError(f"{c['name']}: {hits} units recorded at {c['sighted_at']}, not {len(c['creature_ids'])}")
    return found


def agreed(found, display, spells):
    """The display spells every sighted tier of which (AGREE or more) put up the same one unit: that unit is
    the spell's structure beside a depot where no one saw it (the Settler Digital Bank Box 18838 of all 41
    sighted tiers of "Bank Box - Settler Improvement - JGP - Tier 1", 40755)."""
    seen = collections.defaultdict(list)
    for f in found:
        seen[display[(f["group_id"], f["tier"])]].append(tuple(sorted({u["creature_id"] for u in f["units"]})))
    return [{"display_spell": spell, "description": spells.get(spell, ""), "creature_id": units[0][0],
             "tiers": len(units)}
            for spell, units in sorted(seen.items())
            if len(units) >= AGREE and len(set(units)) == 1 and len(units[0]) == 1]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dump", nargs="+")
    ap.add_argument("--data-dir", default=os.environ.get("BEZGELOR_DATA_DIR",
                    os.path.expanduser("~/.local/share/bezgelor/data")))
    ap.add_argument("--out", default=str(OUT))
    ap.add_argument("--check", action="store_true", help="fail when the committed file is stale")
    a = ap.parse_args()
    by_hand = json.load(open(DATA / "settler_structures.json"))
    result = build(read_dump(a.dump), a.data_dir, {g["group_id"] for g in by_hand["groups"]})
    correct(result["groups"], by_hand["corrections"])
    text = json.dumps(result, indent=1, ensure_ascii=False) + "\n"
    if a.check:
        if not os.path.exists(a.out) or open(a.out).read() != text:
            sys.exit(f"{a.out} is stale: run tools/ground_truth/jabbithole_settler_structures.py")
        print(f"{a.out} is current")
        return
    open(a.out, "w").write(text)
    print(f"wrote {a.out}: {len(result['groups'])} tiers with units, {len(result['unmatched'])} unmatched")


if __name__ == "__main__":
    main()
