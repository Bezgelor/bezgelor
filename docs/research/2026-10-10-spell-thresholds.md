# Spell thresholds (multi-tap abilities): client findings

Status: the proposed flow below is implemented for castMethod 6 (`Spell.Caster`,
2026-10-10) and awaits a client check. NexusForever has the four packet models
(`ServerSpellThreshold{Start,Update,Clear,Cancel}`) but no logic using them, so
the flow is inferred from the client. Choices made where the client is
ambiguous: Update is sent with the new stage index (1 after the first tap);
after the last row the server sends Update then Clear; taps go through the
normal global cooldown (and queue); threshold spells start their cooldown on
Clear.

In-client evidence (2026-10-10): without threshold packets, Relentless Strikes
and Rampage showed dimmed with red keybinds, and holding the key animated only
the first cast although the server kept casting it.

## Why it matters

The Warrior's slot-1 filler, Relentless Strikes (Spell4Base 18309, Spell4 32078),
is a threshold spell: `castMethod` 6, `thresholdTime` 4000 ms. Spell4Thresholds
chains it:

| orderIndex | spell4IdToCast | iconReplacement |
|---|---|---|
| (first press) | 32078 itself (its Proxy effect casts 70033, the damage) | |
| 0 | 32079 | Icon_SkillPhysical_UI_wr_lng |
| 1 | 32080 | Icon_SkillPhysical_UI_wr_lng |

Today every press casts 32078, so it works but never chains.

## Client handlers (WildStar64.exe, Ghidra)

Dispatch: `handler_switch.csv` 0x0814–0x0817 jump to `FUN_1403bee40` (Clear),
`FUN_1403bed60` (Cancel), `FUN_1403be940` (Start) and `FUN_1403bea90` (Update).
Each first removes the spell from a pending set at `player+0x15a0`, then:

- **Start** (`Spell4Id`, `RootSpell4Id`, `ParentSpell4Id`, `ServerUniqueId`):
  `FUN_1403be620`. If the spell has no open threshold (map at `player+0x1580`),
  the client opens one. It stores root, parent and cast id, and starts a timer
  of the spell's `thresholdTime` (Spell4 +0x184); expiry calls `FUN_1403bf2c0`.
  It fires the Lua event `StartSpellThreshold(spell, count, castMethod)`, where
  count is the number of Spell4Thresholds rows + 1 (just the row count for
  castMethod 7). castMethods 2 and 7 also start a second timer, from a
  per-castMethod lookup (`FUN_140564f40`).
- **Update** (`Spell4Id`, `CurrentThreshold` int8): sets the threshold index and
  fires `UpdateSpellThreshold(spell, index + 1)`. If index < count, castMethod 7
  restarts its timer and re-fires `StartSpellThreshold`. If index ≥ count, the
  threshold is complete: it's marked done, and castMethod 6 (Relentless Strikes)
  calls `FUN_14046b1e0` on the root spell. That function also runs on Clear with
  ProcessCooldown, so it's most likely "show the cooldown".
- **Clear** (`Spell4Id`, `ProcessCooldown` bit): `FUN_1403bf4e0` stops both
  timers and refreshes the action bar. With ProcessCooldown, it calls
  `FUN_14046b1e0` on the root spell (or the spell itself when there's no root).
  Then it frees the threshold entry.
- **Cancel** (`SpellId`): `FUN_1403bef30(spell, 0)`. Per NexusForever's comment
  it's for PressHold and RapidTap spells only, not ChargeRelease.

## Proposed server flow (to verify)

1. The first press of a threshold spell (`thresholdTime` > 0 with Spell4Thresholds
   rows): cast it as now, then send ThresholdStart(spell, root, parent, cast id)
   and open a server-side window of `thresholdTime`.
2. A press of the same ability inside the window: cast the `spell4IdToCast` for
   the current index (not user-initiated; parent and root set), then send
   ThresholdUpdate(spell, index).
3. After the last row, or when the window expires: send ThresholdClear(spell,
   ProcessCooldown = true), and start the root spell's cooldown, if it has one.

Open questions:
- Presses 2 and 3: with continuous casting on, the client sends
  ClientCastSpellContinuous for the same bag index (pressed/released pairs
  ~100 ms apart while held), as for the first press. Single taps are presumably
  ClientCastSpell; not yet confirmed for an open threshold.
  Corrected 2026-12-03: the client sends ClientCastSpellContinuous once when the
  key goes down and once when it comes up, and no press while it is held (its
  press function returns early for a key already in its held list); a server log
  of 2026-12-02 agrees. The pairs ~100 ms apart were taps. The server repeats a
  held key itself (`zone/instance.ex`, `:held_cast`).
- Is Update's index 0-based before or after the cast? The UI shows index + 1.
- What are castMethods 2, 6 and 7 called? 6 is Relentless Strikes' multi-tap; 7
  restarts its timer per tap (RapidTap?); 2 has the second timer (PressHold?).

## A tap during the cast (2027-01-01)

The client has no exception for a tap of an ability whose shot is still being cast:

- With the hold option off a tap goes 0x1403bd6d0 -> 0x1403bdea0 -> 0x1403be120 (castMethods 2, 6 and 7), which
  takes the window's next spell (0x1403c0190) and runs the whole cast check (0x14039a040 -> 0x1403ae8c0 ->
  0x1403afb10) before ClientCastSpell is sent. Any result but 0 and Queued (0x13D) ends the press there.
- 0x1403afb10 takes the caster's current cast (unit +0x1600). With more time left than the queue length it answers
  SpellAlreadyCasting, else Queued. Only flags exempt a press: 0x40 on the running spell, 0x10 or 0x1 on the pressed one.
- Which casts are the current one: 0x1407a1820, by castMethod. Methods 4, 5 and 6 are when they have a cast time. A
  ServerSpellStart sets it as a confirmed press does (0x14053dd00), so the second and later shots count too.
- With the hold option on a tap is a ClientCastSpellContinuous and is sent without that check (0x1403bd3d0).

So the server lets the next shot start when the bar of the one before has run (`Caster.check_own_bar/4`). The rows
agree: True Shot's window is 4000 ms (Tier 8: 6000), and its shots one after another take 2000 + 1000 + 500 (+ 250) ms.

Decompiled files are in `$XDG_DATA_HOME/bezgelor/re/ghidra/decomp/` (`0x1403be620`,
`0x1403be940`, `0x1403bea90`, `0x1403bed60`, `0x1403bee40`, `0x1403bf4e0`).
