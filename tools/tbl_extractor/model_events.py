#!/usr/bin/env python3
"""
When a caster's animation reaches its Hit: the model event times the client waits for before it
shows a hit (writes ModelEvents.json).

Usage: python3 -I tools/tbl_extractor/model_events.py <DB dir> --index <Patch/ClientData.index> [--out DIR]

The client (WildStar64.exe 1.7.8.16042) shows a Damage, Heal, DistanceDependentDamage,
DistributedDamage, HealShields or DamageShields result (0x1405d77a0) after a delay. For a
Spell4Effects row without flags 0x1 the delay is the time from the start of the caster's spell
animation to its Hit event (ModelEvent 2), read from the caster's model (0x1402f6fd0, the model's
vtable +0x1b0); a row with flags 0x1 waits for its missile, and a missile with
`modelEventIdDelayedBy` waits for that event of the same animation too (0x140542e70). This
extractor reads those event times out of the models, so the server can land a hit when the client
shows it (docs/research/2026-10-22-hit-timing.md).

* The spell animation (0x140540c10): the Spell4's visual group's `visualEffectIdPrimaryCaster`, a
  VisualEffect whose last non-zero `modelSequenceIdTarget00..02` is the ModelSequence it plays.
  ModelSequenceByWeapon swaps it by the caster's weapon (0x1401db470, index 1-10; the unit's weapon
  kind is 0x1401e0b40 from the weapon's Item2Type).
* The model's sequence (0x1402ea0b0, 0x1402f6c40): the model's own entry for that id, else the one
  for the nearest id up its ModelSequence `FallBackID` chain (the chain stops at 0 and at
  Default_Stand, 150). A model without the sequence, or one with a single sequence, has no delay.
  Consecutive entries of one id are variants the client picks at random by their weight (+0x08);
  the value kept is the weighted mean over the variants (a variant without the event counts 0).
* The event's time (0x1402f6fd0): the first kind-0 event of that id on the model's event timeline
  at or after the entry's start and before its end, minus the start (ms).

M3 layout used (header 0x630 bytes, offsets relative to its end): +0x10/+0x18 the sequences (0x70
bytes: id u16 +0x00, weight u16 +0x08, start u32 +0x0c, end u32 +0x10); +0x280/+0x288 the event
kinds (8 bytes: kind u16, -, id u32); +0x290 the event count, +0x298 their times (u32), +0x2a0
their kinds (u16 index).

Output (one file, six row tables):
  modelhits       ID = model number: `path`, `hits` = [[sequence, event, ms], ...] (ms > 0 only), `plays` =
                  the sequences of those spells the model has an animation for (a rifle's shot, 2HGun_Fire,
                  hits as it starts: 0 ms, so it is not among the hits)
  displaymodels   ID = Creature2DisplayInfo: `model`, `weapon` (ByWeapon index, 0 = none)
  racemodels      ID = Race: `male`, `female` (model numbers)
  spellsequences  ID = Spell4 (rows with a timed effect type): `sequence`
  weaponsequences ID = ModelSequence: `weapons` = its ModelSequenceByWeapon ids for indexes 1-10
  itemweapons     ID = ItemDisplay that is a weapon: `type` (Item2Type), `weapon` (ByWeapon index). A
                  creature's Creature2 `itemIdDisplayItemRight` names one: what it holds
Only models with at least one hit time are listed; a caster whose model is absent has no delay.
"""
import argparse
import json
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "archive"))
from tbl_extractor import TblExtractor  # noqa: E402
import unpack  # noqa: E402

DEFAULT_OUT = os.path.join(HERE, "..", "..", "apps", "bezgelor_data", "priv", "data")

# Effect types the client times by a missile or the caster's animation (0x1405d77a0).
TIMED_TYPES = {0x08, 0x0A, 0x0C, 0x21, 0x76, 0x8A}
HIT = 2
DEFAULT_STAND = 150
HEADER = 0x630
# 0x1401e0b40: a weapon's Item2Type -> ModelSequenceByWeapon index (1 1H, 2 2H, 3 2HL, 4 2HGun,
# 5 Pistols, 6 Claws, 7 ShockPaddles, 8 Esper, 9 Psyblade, 10 Heavygun).
WEAPON_KIND = {44: 3, 50: 3, 52: 3, 78: 3, 45: 5, 46: 9, 47: 1, 59: 1, 48: 6, 348: 6,
               49: 4, 60: 4, 51: 2, 58: 2, 79: 7, 204: 10}
BY_WEAPON = ["modelSequenceId1H", "modelSequenceId2H", "modelSequenceId2HL", "modelSequenceId2HGun",
             "modelSequenceIdPistols", "modelSequenceIdClaws", "modelSequenceIdShockPaddles",
             "modelSequenceIdEsper", "modelSequenceIdPsyblade", "modelSequenceIdHeavygun"]


def table(db_dir, name):
    return TblExtractor(os.path.join(db_dir, name + ".tbl")).extract()


def norm(path):
    return path.replace("\\", "/").lower()


def read_m3(data):
    """(sequences, events) of an M3: [(id, weight, start, end)], [(time, kind, event_id)]."""
    if data[:4] != b"LDOM" or len(data) < HEADER:
        return None
    q = lambda o: struct.unpack_from("<Q", data, o)[0]  # noqa: E731
    count, off = q(0x10), q(0x18)
    seqs = []
    for i in range(count):
        o = HEADER + off + i * 0x70
        sid, = struct.unpack_from("<H", data, o)
        weight, = struct.unpack_from("<H", data, o + 8)
        start, end = struct.unpack_from("<II", data, o + 0x0C)
        seqs.append((sid, weight, start, end))
    kinds = [struct.unpack_from("<HHI", data, HEADER + q(0x288) + i * 8) for i in range(q(0x280))]
    n = q(0x290)
    times = struct.unpack_from("<%dI" % n, data, HEADER + q(0x298)) if n else ()
    index = struct.unpack_from("<%dH" % n, data, HEADER + q(0x2A0)) if n else ()
    events = [(times[i], kinds[index[i]][0], kinds[index[i]][2]) for i in range(n)]
    return seqs, events


def event_ms(seq, events, event_id):
    """0x1402f6fd0: the event's time into the sequence, or -1."""
    _, _, start, end = seq
    lo, hi = 0, len(events)
    while lo < hi:
        mid = (lo + hi) // 2
        if events[mid][0] < start:
            lo = mid + 1
        else:
            hi = mid
    for t, kind, eid in events[lo:]:
        if t >= end:
            return -1
        if kind == 0 and eid == event_id:
            return t - start
    return -1


def resolve(seqs, fallback, sequence):
    """0x1402ea0b0 + 0x1402f6e40: the index of the model's entry the client plays for `sequence`."""
    if len(seqs) <= 1:
        return None
    direct = {}
    default = None
    prev = None
    for i, (sid, _, _, _) in enumerate(seqs):
        if sid != prev:
            prev = sid
            if sid == DEFAULT_STAND:
                default = i if default is None else default
            else:
                direct[sid] = i
    default = 0 if default is None else default
    if sequence == DEFAULT_STAND:
        return default
    found, cur, seen = direct.get(sequence), sequence, set()
    while found is None:
        seen.add(cur)
        cur = fallback.get(cur, 0)
        if cur in (0, DEFAULT_STAND) or cur in seen:
            return None
        found = direct.get(cur)
    return None if found == default else found


def variants(seqs, index):
    sid = seqs[index][0]
    out = []
    for s in seqs[index:index + 32]:
        if s[0] != sid:
            break
        out.append(s)
    return out


def hit_times(seqs, events, fallback, sequences, event_ids):
    hits = []
    for sequence in sorted(sequences):
        index = resolve(seqs, fallback, sequence)
        if index is None:
            continue
        group = variants(seqs, index)
        total = sum(s[1] for s in group)
        for event_id in sorted(event_ids):
            values = [max(event_ms(s, events, event_id), 0) for s in group]
            if total > 0:
                ms = sum(v * s[1] for v, s in zip(values, group)) / total
            else:
                ms = sum(values) / len(values)
            ms = int(round(ms))
            if ms > 0:
                hits.append([sequence, event_id, ms])
    return hits


def played(seqs, fallback, sequences):
    """The sequences the model has an animation for, its own or one up the FallBackID chain."""
    return [s for s in sorted(sequences) if resolve(seqs, fallback, s) is not None]


def main(db_dir, index_path, out_dir):
    spells = table(db_dir, "Spell4")
    effects = table(db_dir, "Spell4Effects")
    groups = {r["ID"]: r for r in table(db_dir, "Spell4VisualGroup")}
    visuals = {r["ID"]: r for r in table(db_dir, "VisualEffect")}
    fallback = {r["ID"]: r["FallBackID"] for r in table(db_dir, "ModelSequence")}
    by_weapon = {r["modelSequenceId"]: [r[c] for c in BY_WEAPON] for r in table(db_dir, "ModelSequenceByWeapon")}
    missiles = table(db_dir, "Spell4ClientMissile")
    displays = table(db_dir, "Creature2DisplayInfo")
    races = table(db_dir, "Race")
    item_displays = {r["ID"]: r["item2TypeId"] for r in table(db_dir, "ItemDisplay")}

    timed = {e["spellId"] for e in effects if e["effectType"] in TIMED_TYPES}
    spell_sequences = {}
    for s in spells:
        if s["ID"] not in timed:
            continue
        group = groups.get(s["spell4VisualGroupId"])
        effect = visuals.get(group["visualEffectIdPrimaryCaster"]) if group else None
        if not effect:
            continue
        sequence = 0
        for i in range(3):
            sequence = effect["modelSequenceIdTarget%02d" % i] or sequence
        if sequence:
            spell_sequences[s["ID"]] = sequence
    base = set(spell_sequences.values())
    weapon_sequences = {b: by_weapon[b] for b in sorted(base) if b in by_weapon}
    sequences = base | {w for ws in weapon_sequences.values() for w in ws if w}
    event_ids = {HIT} | {m["modelEventIdDelayedBy"] for m in missiles if m["modelEventIdDelayedBy"]}

    race_paths = {}
    for r in races:
        race_paths[r["ID"]] = (norm(r["maleAssetPath"]), norm(r["femaleAssetPath"]))

    def display_model(d):
        if d["assetPath"]:
            return norm(d["assetPath"])
        paths = race_paths.get(d["raceId"])
        return paths[1 if d["sex"] == 1 else 0] if paths else None

    def display_weapon(d):
        for i in range(20):
            kind = WEAPON_KIND.get(item_displays.get(d["itemDisplayId%02d" % i]))
            if kind:
                return kind
        return 0

    wanted = {display_model(d) for d in displays} | {p for ps in race_paths.values() for p in ps}
    wanted.discard(None)
    wanted.discard("")

    index = unpack.Index(index_path)
    entries = {e.path.lower(): e for e in index.entries}
    archive = unpack.ArchiveData(unpack.archive_path_for(index_path))
    models = {}
    missing = 0
    try:
        for n, path in enumerate(sorted(wanted)):
            entry = entries.get(path)
            if entry is None:
                missing += 1
                continue
            data = b"".join(unpack.file_data(archive, entry))
            parsed = read_m3(data)
            if parsed is None:
                continue
            hits = hit_times(parsed[0], parsed[1], fallback, sequences, event_ids)
            if hits:
                models[path] = (hits, played(parsed[0], fallback, sequences))
            if n % 500 == 0:
                print("  %d/%d models read" % (n, len(wanted)), file=sys.stderr)
    finally:
        archive.close()

    numbers = {path: i + 1 for i, path in enumerate(sorted(models))}
    out = {
        "modelhits": [{"ID": numbers[p], "path": p, "hits": models[p][0], "plays": models[p][1]}
                      for p in sorted(models)],
        "displaymodels": [
            {"ID": d["ID"], "model": numbers[display_model(d)], "weapon": display_weapon(d)}
            for d in displays
            if display_model(d) in numbers
        ],
        "racemodels": [
            {"ID": rid, "male": numbers.get(m, 0), "female": numbers.get(f, 0)}
            for rid, (m, f) in sorted(race_paths.items())
            if m in numbers or f in numbers
        ],
        "spellsequences": [{"ID": k, "sequence": v} for k, v in sorted(spell_sequences.items())],
        "weaponsequences": [{"ID": k, "weapons": v} for k, v in sorted(weapon_sequences.items())],
        "itemweapons": [{"ID": k, "type": t, "weapon": WEAPON_KIND[t]}
                        for k, t in sorted(item_displays.items()) if t in WEAPON_KIND],
    }
    os.makedirs(out_dir, exist_ok=True)
    with open(os.path.join(out_dir, "ModelEvents.json"), "w", encoding="utf-8") as f:
        json.dump(out, f, separators=(",", ":"))
        f.write("\n")
    print("ModelEvents.json: %d models with hit times (%d paths read, %d not in the archive), "
          "%d displays, %d spells" % (len(models), len(wanted) - missing, missing,
                                      len(out["displaymodels"]), len(out["spellsequences"])))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("db_dir", help="directory holding the .tbl files")
    parser.add_argument("--index", required=True, help="the install's Patch/ClientData.index (the models)")
    parser.add_argument("--out", default=DEFAULT_OUT, help="output directory (default: apps/bezgelor_data/priv/data)")
    args = parser.parse_args()
    main(args.db_dir, args.index, os.path.abspath(args.out))
