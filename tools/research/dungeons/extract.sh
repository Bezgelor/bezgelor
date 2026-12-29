#!/bin/bash
# Extract the client tables the dungeon research joins (into $DUNGEON_SCRATCH/tbl).
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
DATA="${WILDSTAR_DATA:-${XDG_DATA_HOME:-$HOME/.local/share}/bezgelor/client-data}"
OUT="${DUNGEON_SCRATCH:-$HOME/.cache/bezgelor-dungeon-research}/tbl"
mkdir -p "$OUT"
for t in World WorldZone InstancePortal WorldLocation2 Creature2 Creature2Difficulty Creature2ArcheType \
         Spell4 Spell4Base Spell4Effects Spell4Telegraph TelegraphDamage PublicEvent PublicEventObjective \
         PublicEventVote TargetGroup Quest2 QuestObjective QuestDirectionEntry Datacube GenericMapNode Challenge \
         PathMission MatchingGameMap MatchingGameType Prerequisite PrerequisiteType; do
  python3 "$ROOT/tools/tbl_extractor/tbl_extractor.py" "$DATA/DB/$t.tbl" "$OUT/$t.json" >/dev/null && echo "ok $t"
done
