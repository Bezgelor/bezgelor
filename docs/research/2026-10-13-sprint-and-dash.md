# Sprint and dash

Research and implementation, 2026-10-13/14. Reported in the real client (Exile Warrior "Tester", level 14):
"Shift does nothing; double-tapping W, A, S or D says 'Dash not ready'."

## Cause

The client runs both moves itself and checks them against two resources the server never sent:

* **Dash** is Stat 9 (Vital Dash, 16; the client's `Resources7`), capped by property ResourceMax_7 (38).
* **Endurance**, the sprint meter, is Stat 2 (Vital Resource0, 5; `Resources0`), capped by property ResourceMax_0 (9).

The properties went out (NexusForever's seeds, 500 and 200), but the stats stayed 0: the player
entered with an empty sprint meter and no dash. The client checks the dash spell's cost (100 Dash)
before it sends anything and showed "Dash is not ready" (text 277118 and its copies); the sprint
key's spell costs 25 Endurance, so it failed silently. The server also had no handler for
ClientDash or ClientSetSprintState, and read ClientPlayerMovementSpeedUpdate as a float speed.

## Evidence

### What the client shows (UI Lua, `data/ui_addons/UI`)

* `SprintMeter.lua`: the sprint bar is `unit:GetResource(Resources0)` / `GetMaxResource(Resources0)`;
  the two dash pips are the Dash resource split in halves (`nDashMax / 2`, so 200 shows as two
  dashes of 100). Events: `SprintEnergyUpdated`, `DashEnergyUpdated`, `SprintStateUpdated`;
  `OnPlayerMovementSpeedUpdate(eMoveSpeed)` swaps the walk / run / sprint indicator.
* `NonCombatSpellbook.lua`: Sprint and Dash Forward / Backward / Left / Right are
  `GameLib.CodeEnumGameCommandType` entries (bindable commands, not abilities).
* Texts: 410773 "Outside of combat, you'll constantly sprint, without tiring. To control your
  speed, you can toggle between walking, jogging, and sprinting ... When you want to sprint in
  combat, hold down (keybinding 33) while moving."; 687255 "In combat, however, you will stop
  sprinting"; 73013 (Sprint's tooltip) "In combat: Sprinting disables Endurance Regeneration and
  costs 25 Endurance every 0.25s."

### The client's code (WildStar64.exe, the build the oracle runs)

| Address | What it does |
|---|---|
| 0x140429cb0 | On a stat change of the player: Stat 0 fires `UI_HealthChanged`; **Stat 2** fires `SprintEnergyUpdated(value, max)` with the max read at unit+0x60c, which is property **9**'s value (property array at +0x5c0, 8 bytes each, value at +4); **Stat 9** fires `DashEnergyUpdated` with the max at +0x6f4, property **38**; 10 and 11 the level events. |
| 0x14039ef50 | Dash direction to spell: 1 forward -> GameFormula 421, 2 back -> 422, 3 left -> 419, 4 right -> 420 (`dataint0`; `dataint01`, the "Spaceship" dashes, in a vehicle). |
| 0x14039f219.. | The dash: looks the spell up, runs the client's own cast check (0x1403ae8c0), and on failure shows the cast result (0x1403a12a0) and fires `DashCastFail`; on success fires `DashCastSuccess`, starts the local cooldown display (0x14046afc0) and sends **ClientDash** (0x00DE) with the direction. |
| 0x1403980a0 | The sprint key down: in combat (unit+0x2ac) or in two match types (a match-state field 3 or 8) uses GameFormula **415** (`dataint0` 1316); out of combat **only in Run mode** uses GameFormula **1227** (`dataint0` 80529); in Walk or Sprint mode out of combat it does nothing. Then the client cast check, and **ClientSetSprintState(true)** (0x017E). |
| 0x1403982a0 | Picks the sprint spell from 415 / 1227: index 0 on foot, 1 hoverboard, 2 vehicle, 3 mount. |
| 0x1403981c0 | The sprint key up (only after a key-down sent): if the player has the sprint spell, **ClientSpellStopCast**(its cast id, CastResult 6, cancelled); otherwise **ClientSetSprintState(false)**. |
| 0x14053dd00, 0x140561ad0 | A spell added to / removed from the player: `SprintStateUpdated(true/false)` when it's 1316, or 80529 while the mode is Run. |
| 0x14070c639 | `CodeEnumMoveSpeed`: Walk 0, Run 1, Sprint 2. 0x14093de2e: every mode slot defaults to 2 (Sprint). |
| 0x1403b6a2e, 0x1404dafcd | **ClientPlayerMovementSpeedUpdate** (0x063B) carries that mode as a 32-bit integer (sent after ClientCombatOptions, and when it changes). |
| 0x14007ede0 / 0x14007e600 / 0x14007d000 | Size functions: ClientDash 3 bits, ClientSetSprintState 1 bit, ClientPlayerMovementSpeedUpdate 32 bits. |
| 0x1404a2b5a | Prerequisite type 129 (SpellObj): the unit has an active spell in Spell4Group `objectId` (Equal) or none (NotEqual). |

### The client's tables

| Spell4 | What | Cost | Effects (Spell4Effects) |
|---|---|---|---|
| 25295 / 25296 / 25293 / 25294 | Dash Forward / Backward / Left / Right | 100 Dash (innateCostType 16) | SpellCounter (2); cooldown and global cooldown SpellCoolDown 114 = 250 ms (GlobalCooldownEnum 1) |
| 1316 | Sprint (in combat) | 25 Endurance (type 5) | 1921 MoveSpeedMultiplier (100) +0.5 if prerequisite 22421; 125583 +0.65 if 22422; 1922 VitalModifier Resource0 -25 every 250 ms; 1923 ResourceRegenMultiplier_0 (16) with no value; 89378 Proc: Daze 40364 when hit; persistence 38044 (Endurance >= 25); stack group 26 |
| 80529 | Sprint - Tier 2 (out of combat) | none | the same two speed rows, nothing else |
| 52950 | Item Special - Sprinter | | in Spell4Group 539: 22421 / 22422 test that group (+50% without it, +65% with it) |
| 1488, 1490, 39857 | Walatiki carrier spells | | ResourceMax_7 (38) -200 (no dash), ResourceMax_0 (9) -200, SpellImmunity to 1316 |

GameFormula 415 = [1316, 56621 Hoverboard Sprint, 45956 Spaceship Boost, 56476 Mount Sprint];
1227 = [80529, 80531, -, 80530]. UnitProperty2: ResourceMax_0 9, ResourceRegenMultiplier_0 16,
ResourceMax_7 38, ResourceRegenMultiplier_7 39, MoveSpeedMultiplier 100 (default 1.0).

### NexusForever

* `Stat`: Resource0 = 2 ("Endurance"), Dash = 9. `Property`: ResourceMax0 9, ResourceRegenMultiplier0
  16, ResourceMax7 38 ("Dash Energy"), ResourceRegenMultiplier7 39.
* `property_base` seeds: "Player - Base Endurance" 500, "Base Endurance Regen" 0.0225, "Base Dash
  Energy" 200, "Base Dash Energy Regen" 0.045 (we already sent these).
* `Player.Initialise` sets `Stat.Dash` 200 and `Stat.Resource0` 500 ("temp"), so its
  ServerEntityCreate carries them. It has the `ClientDash` model (direction, 3 bits) and the
  opcodes, but no handler, no regeneration and no sprint.

## What the server does now

* **Entry:** Endurance 500 and Dash 200 in the player's own ServerEntityCreate (Stats 2 and 9, float)
  and as ServerEntityStatUpdateFloat from the zone (`Zone.PlayerResources.enter/2`).
* **Regeneration** (`Spell.Vital`), in and out of combat, except Endurance while Sprint 1316 is on; updates go
  to the player only. The zone regenerates every 500 ms (`Zone.Instance`, 2 creature ticks of 250 ms),
  except Endurance, which it adds and sends every 100 ms while it refills (see "The meter's refill steps").
  * **Endurance:** the base rate (the seed's 0.0225) is the share of the maximum regained every 100 ms, 11.25
    of 500, so the zone adds 112.5 a second and the meter is full from empty in about 4.4 s (45 steps
    of 100 ms). Basis: a community member timed the server at about 44 s from empty and old retail
    recordings at about 4.4 s ([PR 447 comment](https://github.com/jrimmer/bezgelor/pull/447#issuecomment-7369133747)).
    No client table or code states the period; the timing is the evidence.
  * Only the base is read per 100 ms (`Vital.regen_base/1`, before aura modifiers). Flat modifiers keep their
    per-second effect: Sprint Regeneration I's +0.07 (Spell4 56942) adds 35 a second (a full meter in about
    3.4 s), where reading it per 100 ms too would give about 460 a second, a full meter in about 1 s, which no
    timing supports and its tooltip (7%) contradicts. Percentage modifiers (x1.05 to x1.5, and the
    reductions) scale the whole rate; Daze's flat -1.0 (40364) takes it below zero, so nothing regenerates.
  * The refill (about 4.4 s) is faster than a held sprint drains a full meter (25 every 250 ms, 5 s). That is
    what the retail recordings show, so it is kept.
  * **Dash:** 0.045 of 200 every half second (18 per second), a pip in about 5.5 s. A community
    contribution's reading; no retail timing of a dash has been found, so it is a guess.
  * Maximums and rates include aura modifiers.
* **Dash** (`ClientDash` -> `Zone.Mobility`): the zone casts the direction's spell for the player
  (not user initiated); the cast checks and spends the 100 Dash (Stat 9 update) and sends
  ServerSpellStart / ServerSpellGo. With less than 100 it answers ServerSpellCastResult
  (CasterVitalCostResource7). The client moves itself.
* **Sprint key** (`ClientSetSprintState`): in combat Sprint 1316 (+50%, -25 Endurance per 250 ms, no
  Endurance regeneration, ends below 25 Endurance); out of combat Sprint - Tier 2 80529 (+50%, free).
  The speed is MoveSpeedMultiplier (property 100), sent as ServerEntityPropertiesUpdate when the aura
  lands and goes. Letting go (ClientSpellStopCast for the sprint cast, or ClientSetSprintState(false))
  removes it.
* **Movement mode** (`ClientPlayerMovementSpeedUpdate`): kept in the session and given to each zone.
  Out of combat in Sprint mode the player has Sprint - Tier 2; entering combat removes it, leaving
  combat in Sprint mode casts it again.
* **Prerequisite 129** (SpellObj) is now evaluated, so Sprint's speed rows apply (+50%; +65% with
  the Sprinter item special).
* **Walatiki Temple carriers:** their spells cut the Dash maximum to 0, so the zone lowers Dash to 0
  (`PlayerResources.clamp/2`) and dashes are refused; they are immune to Sprint 1316.
* The old ClientPlayerMovementSpeedUpdate handler read the mode as a float speed and "validated" it
  against speed limits; it never saw a speed. Nothing else checks movement speed, so sprint speed
  needs no allowance.

Logging: `[Mobility]` (debug per dash / sprint / mode, warning per refusal with its reason);
telemetry `[:bezgelor, :mobility, :dash]` (direction) and `[:bezgelor, :mobility, :sprint]` (in combat).

**Admin portal:** the character page's spell state shows Endurance and Dash by name, the movement mode
and the held sprint spell; the sprint auras are in its aura list. GM: `!character resource 5 <n>` /
`!character resource 16 <n>` change Endurance and Dash.

## The meter out of combat (client test, 2026-10-14)

Reported: out of combat the sprint meter is not visible and does not fill or refill; in combat it
appears, drains and refills. That is the client's rule, not a missing update: `SprintMeter.lua`
shows the bar only while Endurance is below its maximum (`SprintBG:Show(bIsMoveable or not
bAtMaxSprint or bJustFilledSprint)`, hidden again 0.4 s after it fills), and out of combat the
sprint costs nothing (Sprint - Tier 2, 80529; text 410773 "Outside of combat, you'll constantly
sprint, without tiring"), so Endurance stays full. Retail looked the same. Details:
`docs/research/2026-10-14-teleport-arrival-and-welcome.md` section 3.

## The meter's refill steps (2026-12-15)

Reported: the meter refills at the right rate but in visible steps; retail's moved about every 100 ms.
Question: can the client fill it smoothly between sparse updates? No, not from the server's side.

* **The client does not regenerate Endurance.** The unit's Stat 2 value (a float at unit+0x21c) has one
  writer, the stat setter 0x1403d9a60 (a switch over the stat; case 2 stores the value), which also calls
  0x140429cb0 for the player's own unit (`SprintEnergyUpdated(value, max)`). Its one caller is the world
  message handler, for the stat updates. The other code that touches the value reads it (0x1403b3320, the
  cast check's cost comparison, among them). No code was found that reads ResourceRegenMultiplier_0
  (property 16) from the unit to advance the stat.
* **The update carries no rate or time.** ServerEntityStatUpdateFloat is the unit, the stat (5 bits) and the
  value. NexusForever's model is the same, and NexusForever does not regenerate Endurance at all.
* **The meter's Lua slides to each value, at a fixed speed.** The stock addon's `OnSprintEnergyUpdated` calls
  `SprintProgBar:SetProgress(nRunCurr, SprintBG:IsVisible() and nRunMax or 0)`: the second argument of
  `ProgressBar:SetProgress(fProgress, fRate)` is the bar's rate, here one maximum (500) a second while the
  bar is shown. A step of 56.25 every 500 ms slides for about 0.1 s and then stands for 0.4 s; a step of 11.25 every
  100 ms slides for 0.02 s, which reads as a steady fill. The dash pips call `SetProgress(nDashCurr)` with
  no rate: they jump.
* So the only client-side ways are a different rate in that Lua call (an add-on that replaces the stock
  meter, for the players who install it; the bar would then trail the real value by up to a tick) or more
  updates. The server sends more updates: 11.25 every 100 ms, only while a player's Endurance is below its
  maximum and not blocked.

How sure: derived. The client functions were read in a decompile of the same build (the addresses are the
ones in the table above), and the Lua line is this build's `SprintMeter.lua` (`OnSprintEnergyUpdated`, the
261-line file). What `fRate` does is read from its documented name ("sets the progress and the rate") and
from how the bar moves, not from the widget's code. The search for a reader of property 16 covered direct
reads of the unit's property field, not every indirect accessor. Retail's own update interval is not known
from a capture: the 100 ms is the period the base rate is a share of, and a community report of how the
meter looked.

## Hoverboard sprint and trail (2026-12-08)

The server shows the trail only: it casts 82298 itself and
neither sprint, so a board's speed (the permanent Mount Sprint 80530) and Endurance are unchanged.

* The client takes column 1 of GameFormula 415 / 1227 when the ridden UnitVehicle's `vehicleTypeEnum`
  is 4 (0x1403982a0, 0x14047be40; 16 rows). The packet is the same as on foot.
* 56621 Hoverboard Sprint - Tier 1: MountSpeedMultiplier x1.5, 25 Endurance every 250 ms, no
  Endurance regeneration, ends below 25 Endurance. No Daze proc. 80531 Tier 2: x1.5, free.
* The trail is VisualEffect 18533 (`PRP_FX_HoverBoard_Trail_000.m3`) through Spell4VisualGroup 7708,
  on 56621 and on 82298 "Hoverboard Sprint Visual". 80531 casts 82298 by a proc on trigger 11 and
  82299 (which removes it) by one on trigger 214; 82298 lasts while prerequisite 9185 (type 87) holds.
* Type 87: case 0x57 of the client's condition switch (0x1404a2100) reads bit 2 of the unit's dword
  at +0x1070, comparison 1 set and 2 clear; its failure text is "Moving requirement not met".
* Read from names only: triggers 11 and 214 are "started moving" and "stopped moving" (the Snowman
  toy's Stationary / Moving spells swap on them); neither is fired.
* 82298 has one cosmetic effect (Fluff), no cost, and a stack group that leaves 80530 alone.
* Not checked: the trail's colour; that the client draws 82298 cast by itself.

## Designed values

Listed in `docs/design/designed-values.md`, "Movement: sprint and dash": start full, the per-second
reading of the regeneration rates, updates to the player only, the free sprint in Sprint mode out of
combat, stopping it on entering combat, Endurance's base rate per 100 ms (retail timing), refusing while dead or mounted, the sprint spell by combat state
only, casts not user initiated, the no-value regeneration modifier, clamping to a lowered maximum, the
mode kept in the session.

## Not done (open)

* **Daze** (#99): Sprint 1316's proc 89378 (trigger 16, "took damage", which `Spell.Procs` handles;
  spell 40364: 2 s CC 23, -500 Endurance, no Endurance regeneration for 2 s) should now apply when a
  sprinting player is hit; not covered by a test here.
* **Dash out of a knockdown** (#98): Dash (Knockdown) 28770-28773 have CCStateBreak; the client's formula
  doesn't name them, so how the client asks for them is open.
* The two match types in which the client uses the combat sprint out of combat (a match-state field 3
  or 8).
* Mounted, hoverboard and vehicle sprint variants (GameFormula columns 1-3).

## Client test checklist

Issue #363. As Exile Warrior "Tester" (level 14), anywhere in the open world:

1. **Entry:** the sprint meter (vertical bar) and the two dash pips are full. Hover the sprint meter:
   Endurance 500/500.
2. **Dash:** double-tap W: you dash forward and one pip empties. Double-tap A: a second dash; both pips
   empty. Double-tap D at once: "Dash is not ready". Wait: the first pip refills in about 6 s, the
   second in about 12 s; a dash works again once a pip is full.
3. **Out of combat, Sprint mode** (the default; the movement-mode toggle cycles Walk / Run / Sprint):
   you move about 1.5x jog speed without the meter dropping. Toggle to Run: jog speed. Hold Shift in Run
   mode: faster again, the meter doesn't drop; let go: jog speed. Check that Sprint mode is not *much*
   faster than jog-plus-50% (if the client already sped itself up we would see ~2.25x).
4. **In combat** (`!creature attack` or pull a mob): you slow to jog speed. Hold Shift: faster, the
   meter drains (about 5 s from full to empty) and stops refilling while held; at empty you slow down.
   Let go: the meter refills in about 4.4 s from empty (the server adds 11.25 every 100 ms), steadily, a
   little faster than it drained. About 44 s is the old server.
5. **Dash in combat:** two dashes, "not ready", refills as in step 2.
6. Optional: `!character resource 16 -200` empties Dash; `!character resource 5 -500` empties Endurance.
7. Walatiki Temple carrier (if you can get a mask): dash says not ready, Shift does nothing.
