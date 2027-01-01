# Scientist scans: targets are a name-match guess (design note, server gap)

Status: the target lists changed for the archived missions (see item 1); the rest is unchanged. The day-one bot plays Scan (2), ScanChecklist (14), FieldStudy (20) and SpecimenSurvey (23)
missions (`DayOne.ScientistPlan`) and reports the ones the data cannot satisfy as `path_mission_unsupported` with
"server gap" in the detail. Evidence: the first Scientist path-interleave run (Exile and Dominion Medic, levels
15 to 22, episodes 50, 121 and 35, 16), where all 39 + 34 offered missions came back `unsupported` because the bot
had no driver; 17 to 18 per lane were Scan missions.

## What the server does

* `Zone.PathHooks` summons the scanbot on `ClientPathScientistRequestScanbot`. With it out, the Scan
  key or button scans the player's current target when it is a target of an open scan mission and within the profile's
  `maxSeekDistance`; the scan takes `scanTimeMS`, then the scanbot cools down. A unit is scanned once per player and session.
* A Scan mission gains 20 percent a scan (five scans); a ScanChecklist and a FieldStudy set one bit per scanned unit,
  a SpecimenSurvey one per objective, and, where the mission's episode has the units, they need
  `Missions.needed_for/1` of them. Measured over the wire by the bot: missions 710 (five sprouts) and 709 (four Eldan
  Buttons) complete.

## What is a guess

1. **Which creatures are targets.** No table links a creature to a scan mission. Where no creature is tagged with
   the mission and Jabbithole's archive records its creatures, with enough of them near the mission place, the
   archived list is the mission's list, exactly (113 of 245 scan missions; designed-values "Scan targets"). The
   untagged rest of `path_mission_targets.json` names them by the creature name matching the mission title's first
   capitalised word ("guess (name holds 'Pollen')"). Of the 67 scan-type missions the run saw (types 2, 14, 20, 23), 60 are `guess`, 7 `derived`
   (the report notes the basis per mission: "targets: guess (name holds 'X')"). A wrong guess is invisible to the bot:
   it scans what the server says and is credited, or is not.
2. **Mission 778** (Exile, Whitevale 121): no creature is derived at all. Reported as a gap.
3. **Checklists longer than the world.** Since 2026-12-25 many scan targets the capture lacks stand where players saw
   them (designed-values "Scan targets the capture lacks"). Mission 3122 counts four console panels, and its episode
   has one: the server completes it with what stands there (designed-values "Scan markers and bits"). A mission is
   only called a gap when the live units in the world are fewer than the scans it still needs.

## Not verified over the wire

SpecimenSurvey (1958) and FieldStudy (1686) share the driver, but their derived targets (Squirgs; Calmwater and
Doomtide creatures) are hostile packs and the test character, with the starting kit, died on the way in; no
cluster of eight non-hostile units exists for the field study. They are covered by plan tests only.

## What would close it

A decision from the client data (the scan targets are in the client's creature flags or its Lua, not in the tables
we extract), or the live behaviour of a few missions to check the name-match against.
