# An instant cooldown change beside a buff: sent with a time of 0

Some spells leave a buff and also change a cooldown once: a deflect gives the Stalker a 5 s buff (70635) and resets
Decimate. The row that changes the cooldown (ModifySpellCooldown, type 73) has no duration. ServerSpellGo gave it the
buff's time, as it does every instant row. The client then also changed the cooldowns that started during the buff,
which the server does not, so the bar showed an ability ready while the server refused it.

## What the client does with the entry's time (WildStar64.exe 1.7.8.16042)

* An entry's time is its TimeRemaining, or the delay plus the row's own duration when that is 0 (0x1405d6a67).
* The row is applied at once, whatever its time (0x1405d6aa9 -> 0x1405d9930 -> 0x14046b7f0). Only with a time that is not
  0, or with flag 0x2 in the table, does it go on the unit's list of lasting cooldown changes (0x14046b812).
* **Running cooldowns** are changed by the row that lands, listed or not (0x14046b920).
* **Cooldowns that start** read the list (0x14046a3d0, 0x14046a890): personal, shared and group selectors alike.
* **A running ability recharge** is changed by the row alone when its time is 0, else by every matching row on the list
  (0x1405a7548). A recharge that starts does not read the list.
* **The buff** takes the longest time of the spell's entries on the unit (0x140718395, 0x1407180c0). When an entry's own
  timer ends, the client takes that entry off its lists and ends that effect (0x1405d6b30). It does not look at the buff.
  The buff's record goes with ServerSpellBuffRemove, the end of the cast, or the unit: its destructor (0x1407177b0) has six
  callers and none is an entry's timer.

## Run in an emulator

The client's own routines were run on entries as the server sends them (record and entries 0x140717990, stacks
0x1407188d0, removal 0x1407177b0, cooldown start 0x14046a3d0, recharge 0x1405a7380). Memory, timers and lookups were
supplied, and the visuals of other effects were left out. A cooldown of 10 s, once running when the buff lands and once
started 0.2 s after it:

| Buff | Time | Running | Started during the buff |
|---|---|---|---|
| Decimate, Rive, Regenerative Pulse (shared 217), Bolstering Strike (to 0) | the buff's | 0 | **0** |
| the same | 0 | 0 | 10 s |
| Disabler (group 33) | the buff's | 4 s | **4 s** |
| the same | 0 | 4 s | 10 s |
| Well of Power (group 679), Bolstering Strike (-1 s) | the buff's | 9 s | **9 s** |
| the same | 0 | 9 s | 10 s |
| Frost Snap (group 365), Atomize | the buff's | 9.5 s | **9.5 s** |
| the same | 0 | 9.5 s | 10 s |
| Analyze Weakness (60 s) | the buff's | 0 | **0** |
| the same | 0 | 0 | 60 s |

In every case the buff was the same with both times: one BuffAdded, the same time and stacks, still counting down
0.1 s before its end, and gone with ServerSpellBuffRemove.

Neutralize on a running recharge of Punish, a second one 3 s later while the first lasts:

| Time of the cut | Order of the second cast | First | Second |
|---|---|---|---|
| 8 s | Go, then removal (as sent) | -2 s | **-4 s** |
| 8 s | removal, then Go | -2 s | -2 s |
| 0 | Go, then removal (as sent) | -2 s | -2 s |

With 0 the icon stays through the refresh (one BuffAdded, then updates of its stacks), so no change of the packets'
order is needed. A stack update does not repeat the cut.

## Lightning Rod

[The note on buff times](2026-12-06-buff-time.md) took from the client that an entry of 0 removes Lightning Rod's buff.
That reading was wrong:

* **The Rod's base spell, 39793, never makes a buff** (read in the client's code and tables). Its uiFlags are 0x4. The
  client's loader turns that bit into bit 0x1 of the flags at +0x10c (0x140568d03), and the routine that makes a buff
  leaves without one when it is set (0x140717b53). No entry's time changes that.
* **No flag hides its time** (read in the same places). The flag that makes `fTimeRemaining` 0 (0x140453f52) is uiFlags
  0x10. None of the spells named Lightning Rod has it: 39793 and 75872 have 0x4, 63801 has 0x6, 39796 and 63110 have none.
* **What was seen on 2026-12-06 likely came from the proxies 39796 and 63110** (derived). They are also named Lightning
  Rod, and no flag stops their buff. Their rows are instant hits. Sent with -1, as a hit alone was before and after the
  attempt with 0, such a spell makes a buff without a time; sent with 0 it makes none
  ([A hit alone](2026-12-06-buff-time.md)). That fits both sightings, but the packets of that day were not kept. The
  proxies' rows are also aimed at the units in the ring around the marked player, not at that player, which this does not
  explain. **Why the buff vanished that day is not proven.**

The rule for other instant rows (a hit, a RavelSignal) is left as it is, and only cooldown rows get 0.
Fixation (55239 to 55243) already sent its cut with 0, because none of its other entries has a time. So did Onslaught
(46867) without the AMP Impenetrable; with it, a row of 8 s (210834) gave the cut that time.

## What the server does

`Spell.Caster` `time_remaining/2`: an instant ModifySpellCooldown entry has 0. Its other entries give the buff its time.
A cooldown row with a duration or flag 0x2 keeps its time, since the client must list it.

## Certainty

The client's rules: read in its code and run in an emulator (high). The entries sent: decoded from the packets in
`test/spell/instant_cut_beside_buff_test.exs`. That an instant row is meant to act once, and not for the buff's time, is
what the table says (no duration) and what the server did; no retail recording of a cooldown started during one of these
buffs was found. Not yet looked at in the running client.
