# A spell's life on the client: Finish, ConfirmCast and the target bit (#392, #393, #394)

Three gaps found while tracing Leap's cut-off landing (`2026-10-14-leap-landing-cut.md`): the server
never ended ordinary casts, answered the player's own casts with the packet meant for everyone else's,
and never set the bit the client plays hit reactions for. All three come from NexusForever's flow,
which Bezgelor follows (`Spell.Cast` -> ServerSpellStart, `Execute` -> ServerSpellGo with TargetFlags 1,
`SendSpellFinish()` commented out). This note gives the client's side (WildStar64.exe 1.7.8.16042,
Ghidra; decompiles in `$XDG_DATA_HOME/bezgelor/re/ghidra/decomp/`), what changed and what to check in game.

## #394: target visuals need TargetInfo flag 0x4

**The client.** ServerSpellGo's handler (0x1403ee1c9 -> 0x14053e5a0) adds a target entry to the spell for
every TargetInfo (0x14053d680, whatever its flags), then plays the Go-stage visuals (0x140541130). Each
loop over the targets plays a "target" visual (Spell4Visual targetTypeFlags 2) on a unit only when
`(entry.flags & 4) != 0`; the unpacked entry is unit id, ndx, flags, instance count, combat result
(0x140094aa0). The critical stage (visual stage 4: Default_Wound_Critical) is chosen when the primary
target's entry has CombatResult 1 (Critical); otherwise stage 2 (Default_Wound_U2D and the impacts).

**What 0x4 means on the wire.** NexusForever's `SpellEffectTargetFlags` (Caster 1, Target 2, Telegraph 4)
are the Spell4Effects selection flags; its Go writes 1 for every entry. If the TargetInfo byte were the
selection role, a unit hit as the primary target (flag 2) would never get its hit reaction. The tables
say retail set 0x4 on such units: of the spells whose visual group has Go-stage target visuals,

| Spell has a telegraph | Effect rows aim at (targetFlags OR) | Spells |
|---|---|---|
| no | 2 (primary target only) | 16,218 |
| yes | 5 | 3,105 |
| yes | 4 | 2,554 |
| no | 3 | 2,467 |
| no | 4 | 1,864 |
| no | 1 (the caster only) | 1,559 |

The Yeti auto-attack 33251 (no telegraph, two Damage rows at targetFlags 2) carries the wound visuals
21820 / 21822 in group 11727. Self-only spells (Absorption Shield, Source of Purity's self heal,
Tactical Retreat) carry target visuals meant for the caster; mixed spells (Brawler Rush: ForcedMove on
the caster, Damage on the target) would play the impact on the caster if its entry had 0x4.

**Fix.** `Caster.target_info_flags/3`: a unit other than the caster gets its selection flags | 0x4
(6 for a primary target, 4 for a telegraph hit); the caster's entry gets 0x7 when it is the spell's
target (a self-or-ally spell landing on it, or every effect row aims at the caster) and stays 0x1
otherwise. `target_combat_result/1`: 1 when a hit on the unit was critical. Oracle: the Go with entries
6 and 7 and a critical result is accepted whole and rejected cut short
(`test/client_oracle/spell_packets_test.exs`).

## #393: the player's own cast is confirmed, not started

**The client.** When the player presses an ability, 0x1403988d0 runs the local checks and, on success
or Queued (0x13D), creates a spell object with server id 0 (0x140561780) and keeps it in the pending
list at spell manager +0x7c8. The object's id there (+0x60) is a local counter bumped by every spell
object's constructor (0x14053c500); it's the first field of ClientCastSpell, which a failed
ServerSpellCastResult echoes to drop it (0x1405a5010 matches +0x60).

* ServerSpellConfirmCast (unpack 0x140094e10: client id, server id, a unit id, Position, yaw, initial
  positions, telegraph positions) finds that object by the client id, binds it to the server id
  (0x14055de80, which inserts it in the id map at +0x7a0), sets the positions, stores the unit id as the
  spell's primary target (+0x158) and starts it (0x14053dd00), then updates the action bar. An unknown
  client id is logged and ignored.
* ServerSpellStart (0x1405a51a0) creates a new object (0x140561780 with the server id) and starts it.
  For the player's own cast that is a second object; the one the client made stays in the pending list,
  since only a ConfirmCast, a failed CastResult or a later bind of the same spell clears it.

NexusForever's model of the message says the same ("After a client initialises a spell cast, the
server confirms the cast with this message. Not used when spell casts are initiated by other sources"),
and its ClientCastSpell notes that the client id is "the first value of 0x7FD response". It names the
third field CasterId; the client uses it as the primary target.

**Fix.** A ClientCastSpell with a client id (the handler sets `confirm_cast`) whose cast is the very
spell pressed gets ServerSpellConfirmCast to the caster and ServerSpellStart to everyone else
(`Caster.start_packets/5`). Threshold taps, ChargeRelease stages and Spell Surge alternates (another
spell than the client predicted), ClientCastSpellContinuous (no client id), proxies, procs and every
other cast keep ServerSpellStart. A queued press is confirmed when it is cast (the client made its
object for the Queued result too). Oracle: ConfirmCast accepted whole, rejected cut short,
and the client's struct holds the client id, server id, target, position and yaw at their offsets.

## #392: ServerSpellFinish for ordinary casts

**The client.** A spell object leaves the id map only on ServerSpellFinish (0x1403ee438 ->
0x14053e1b0 reason 8 -> 0x140561ad0), ServerSpellInterrupted (0x1405a5550 ends it), the last target's
ServerSpellBuffRemove for castMethods other than channels, multiphase and auras (0x1405a5aa0), a failed
CastResult or the caster's removal. There is no timeout, so before this change every ordinary cast any
client saw stayed for the session, and a spell with propertyFlags 0x4000000 (2,768 rows, Leap among
them) stayed in the caster's list at unit +0x15f8 that drives a movement-controller flag (0x14053dd00 /
0x14053ff40 -> 0x140466e60): after the first such ability the flag never cleared.

What a Finish does (0x14053e1b0 with reason 8):

* the visual effects are detached, not stopped (0x14053ff40: each list's release call; the stop,
  0x14053fd20, runs only for other reasons). It's the same release ServerSpellGo applies to the start
  visuals when it plays the Go visuals (top of 0x140541130), which doesn't cut a wind-up either;
* telegraphs flagged to end with the spell end (the +0x1c8 list, 0x140624200);
* every target entry is dropped (0x1407177b0), the buffs the Go listed with them, as BuffRemove does
  for one unit;
* the caster's current-cast state is cleared when this was it (0x1404698a0), and for the player's own
  RapidTap / ChargeRelease casts the threshold cooldown display runs.

**Fix.** A single cast (`kind: :single`) gets `{:schedule_finish, ms, cast_id}` at its last execution,
`ms = finish_hold/1`: the longest delayTime + durationTime of its Spell4Effects rows (a ForcedMove counts
its move time, dataBits03; a row that lands as an aura counts only its delay, since the aura is waited
for itself), less the delay the execution already waited, at most 60 s. When the timer
fires the zone (`Zone.SpellFinish`) checks the units the cast put auras on for an aura of that cast
(`cast_key {caster, cast_id}`); with none left the caster sends ServerSpellFinish to everyone, else it
waits for the latest expiry (+100 ms) or re-checks every 30 s for an aura that lasts until removed. A
cast that opened a threshold window (ThresholdStart names its cast id) waits for the window to close,
and a cast waits for the casts its Proxy effects started (at once or delayed) to finish: each child
carries its parent's cast id, and a child's Finish (or its failure, cancellation or interruption)
releases the parent. Channels and multiphase casts keep their Finish at the last pulse or phase.
(Since 2026-12-27 they wait for the hits still on their way after it, whose results the client attaches to the cast.)
(And a multiphase cast waits for the auras its phases put on: the retail logs keep Stagger's debuff for its stun.)
(Since 2026-12-28 a ChanneledField, castMethod 3, waits for its auras too; a Channeled cast, castMethod 1, does not.)

**Which channels can wait** (read in the client, not observed in the game):

* The caster's current cast (unit +0x1600) is set in 0x14053dd00 when 0x1407a1820 allows it: never for castMethod 3,
  for castMethod 1 when it has a cast bar or is its own root. A Start with "use creature overrides" and a cast time sets
  it for any method. Finish clears it (0x1404698a0). While it is set, 0x1403afb10 refuses presses or queues them and
  0x140472f70 feeds the animation its progress, so a late Finish would be seen on a Channeled cast.
* The client counts a channel's ServerSpellGos: (max - initial + pulse) / pulse (0x14053d1f0). At the last one it
  releases the visuals (0x140541130). A channel that stops earlier never gets there and needs its Finish at once.
* A telegraph with no end time blinks out at the channel's max time (0x14054b1b0) unless telegraphDamageFlags has
  0x1000000 or 0x2000000. Where the last pulse comes before the max time, a waiting Finish leaves it drawn until then.
* ServerSpellInterrupted2 (0x07FA: 0x1405a56b0 -> 0x14053df40) clears the current cast and keeps the target entries, so
  it could end a Channeled cast and leave its buffs for a later Finish. It also stops the visuals (0x14053fd20), and no
  capture shows retail using it so. We do not send it.

Waiting for the children is a precaution. The client keeps the objects apart (a child refers to its
parent's Spell4 id, not its cast id), but a Leap press (32128, propertyFlags 0x4000000) sits in the
caster's list at unit +0x15f8 that drives a movement-controller flag until it ends, and ending it
during the jump could change how the client animates the jump. So the whole chain ends together, as
the landing is done: 43046 right after its Go (and its Add Cell follow-up), then 43051 (its own hold:
the jump's 500 ms and the landing Proxy's 700 ms), then 32128, about 730 ms after the press
(`test/spell/leap_landing_test.exs`, `test/spell/spell_lifecycle_test.exs`).

**Creatures** go through the same path (`{:creature_spell_finish, guid, cast_id}`). An interrupted
creature cast still gets the Finish of `Zone.CombatHooks` (Moment of Opportunity) as before.

## Not changed

* Interrupted or cancelled player casts still send ServerSpellInterrupted1 to the caster only
  (NexusForever). Other viewers keep that cast's object until the caster leaves their view.
* The player's ServerSpellStart names the caster as primary target (NexusForever), and ConfirmCast's
  third field does the same; the client's own prediction holds the selected target there. Crit visuals
  on the target (stage 4) need the target there; left for the client test.
* A dead player's or dead creature's pending Finish timers are skipped (the zone drops casts from the
  dead); the client drops the spells with the unit.

## Designed values

Three entries in `docs/design/designed-values.md` (Spells: auras and effects): the Finish timing (#392),
ConfirmCast for the player's own presses (#393) and the TargetInfo flags and critical result (#394).

## Client test checklist (#396)

As Exile Warrior "Tester", level 3, Northern Wilds:

1. **Hit reactions.** Kick or auto-attack a yeti or a skug: the creature should flinch (a wound
   reaction) on each hit, with a bigger one on a critical. Leap onto a group: each creature hit by the
   landing should react. Let a creature hit you: your character should flinch too.
2. **No reaction on yourself for your own hits.** Your character shouldn't flinch when you hit something
   (Relentless Strikes, which also gives you Kinetic Energy).
3. **Own casts feel responsive.** Use each ability on the bar a few times: the animation, cast bar,
   cooldown sweep and global cooldown should look as before (no double animation, no missing one). Hold
   an ability with continuous casting and press abilities during the global cooldown (queued casts).
4. **Thresholds.** Relentless Strikes (three taps): each tap plays, and the cooldown shows when the
   window ends.
5. **No lingering cast visuals.** After a fight, nothing from the fight should stay on you or the
   creatures (no stuck glow, telegraph or cast bar). Buff icons (a self buff, a debuff on a creature)
   should stay for their full time and go when they run out.
6. **Leap** at a creature 15-20 m away: the jump and the landing play to their end as before.
