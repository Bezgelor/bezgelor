# Soldier path missions: how the server credits them, why the day-one bot got stuck, what is left (design note)

Evidence: the Soldier path-interleave round 20261105T010550 (build 29b3e7d6), Exile and Dominion Medic lanes, levels 16 to
21, `DAY_ONE_PATH_INTERLEAVE=turnin`, 300 s slice. Exile: 20 offered, 20 tried, 2 completed, 18 stuck (Holdout 2 of 8,
SWAT 0 of 5, Assassinate 0 of 4, Demolition 0 of 2, Rescue 0 of 1). Dominion: 20 tried, 4 completed (all holdouts), 16 stuck.

## Per type: credit, cause, fix

| Type | Server credit | Why the bot was stuck | Fixed |
|---|---|---|---|
| 0 Holdout | `Scripts.PathHoldout`: beacon starts it, Success (9) completes | see below: three server gaps, combat deaths, an unexplained retry failure | empty waves, friendly attackers (server) |
| 4 Assassinate | a kill of the target creature adds one (`PlayerPaths.creature_killed`) | never used the beacon, so `Missions.awaits_beacon?` counted nothing | bot: beacon step; session test 669 |
| 5 Demolition | an activation of a target unit sets a checklist bit per distinct unit | no beacon; used-unit bookkeeping broken (below) | bot; session test 665 |
| 6 Rescue | as Demolition | no beacon; the bot pressed the nearest unit again and again (a `MapSet` handed to a function that reads a map, so no unit was ever "used"): one bit of six | bot; session test 664 |
| 7 SWAT | a hit of the mission's tool on a creature of the target group adds one, each unit once; so does a kill; in 2424 a target its tool takes hold of does (`PlayerPaths.tool_landed`), and a kill does not; 3256 counts the uses of its tool | no beacon; then 4 to 10 kills do not fit 300 s | bot: beacon + Soldier slice extension; session test 667 |

Every Assassinate, Demolition, Rescue and SWAT mission has a beacon (`Creature2.pathMissionIdSoldier`, spawned in the
episode's world for all 24 such missions of the two lanes). The client's "F - Activate Beacon" starts the mission; the server
counts nothing before (`Missions.awaits_beacon?/2`, designed on purpose so a kill before the press cannot take the beacon's
prompt away). The bot now walks to the beacon, uses it and checks the started flag (`Bot.path_beacon/2`, blocker
`path_beacon_unused` if the press did not start it).

## Bot changes

* `path_beacon/2`: beacon first for types 4, 5, 6, 7 (not for the Explorer checklist, type 17).
* `path_activate_loop` keeps used units as the map `usable_target/6` reads. This also affects Explorer doors and activate checklists,
  which share the loop. (`hunt_use` still hands a `MapSet` to `usable_target`; same latent bug, Explorer, not touched here.)
* Soldier slice extension (`PathInterleave.continue?/4`): a started Assassinate/Demolition/Rescue/SWAT mission whose progress
  changed since its time was armed gets another objective budget, up to 600 s past the slice (`:path_soldier_grace_s`). Other
  paths and a Soldier mission outside an interleave are unchanged. A holdout already ran to its own end.

## Server changes (holdouts)

The waves of all but three holdouts are guessed from the client tables (`field_provenance.wave_composition: guess`). Two data-supported gaps:

* **No attacker at all.** 11 of 97 holdouts have no creature tagged for any wave (230, 231, 232, 430, 432, 435, 663, 666, 806,
  1274, 2513); 7 are not timed. Nothing could clear a wave, so they ended FailTimeOut (1) after `maxEventTime`: Exile 430, 432, 666
  in the round. A last wave that spawns nothing with nothing alive now wins.
* **Attackers the player may not attack.** The tag picks the faction's own people for some missions: 662's only attacker 18960
  ("Tempest Refuge Militia", faction 171, Exile NPC) is Beloved to an Exile; the hit is refused (cast result 0x33) and the bot logged
  30 "fight futile" at hp 3019/3019. Wave creatures no participant may fight (`Faction.units_hostile?/2`, the combat rule) are no
  longer spawned.

## Remaining gaps (not fixed)

1. **SWAT 1091 needs 90 units hit or killed** (Dominion); its flamethrower hits several at once. Even with the extension the 600 s grace bounds it; it will stay stuck. Counts of 8 to 10
   (1306, 1521, 1742, 3181) are within reach but slow.
2. **Checklist missions that need more distinct units than the world has spawns**: Demolition 1093 (5 needed, 3 spawns of 24701) and
   1734 (6 needed, 2 spawns). A unit counts again only after its respawn period, which is longer than the grace. The bot does not wait.
3. **Holdout retry ends FailLeaveArea (5) after one wave, with no death.** Seen on the second attempt after a FailDeath in every
   case: Dominion 1606, 1623, 1736 and Exile 675. The third attempt fails by death again. Cause not found from the notes (the bot walks
   to a vendor 300 to 350 m away and back between the attempts; whether it is back within 80 units of the beacon, or the script
   loses the player, is unverified). Needs a reproduction: die in a holdout, wake, retry.
4. **Combat strength.** Holdout deaths (FailDeath 6: 675, 683, 1606, 1623, 1736, 432 first attempt) and the Assassinate bosses
   (680: "Valtross Stormwing" L22, 3000 hp short after 60 s against a level 17 Medic) are the levelling bot's fights, not path rules.
   The extension gives more time, not more damage.
5. **Whether live spawned the militia/researcher units as friendly defenders of a Defend event** is not in the data; they are
   dropped, so those holdouts are won with their defend units only.

## What could not be verified

No full interleave round was run with these changes (a round takes hours and `round.sh` was out of scope). The types were played
by the bot once each in a session test (Exile, level 20 Warrior, Galeras); the Dominion episode, the longer missions (1093, 1734,
1091) and the retry failure were not played.
