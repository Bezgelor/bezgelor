# A missile's flight before the spell it sets off

Many abilities throw a missile and hurt through a second spell: a Proxy row (Spell4Effects type 0x1A) casts it at the
unit hit. The server cast that spell as the missile left, so the blast and the number came before the missile. Hits of
the thrown spell itself have waited for the missile since [2026-10-21-missile-timing.md](2026-10-21-missile-timing.md).

## Measured

* **The official preview of the Engineer's abilities**, live build, 2014-07-06
  (https://www.youtube.com/watch?v=zNfLVkxBE84): one camera, the target at one place on the screen.

  | Ability | Its missile | Leaves | Number | Flight | Flight x speed |
  |---|---|---|---|---|---|
  | Bio Shell 41341 -> 41343 | 60 m/s | 0:38.94 | 0:39.29 | 0.35 s | 21 m |
  | Mortar Strike 41543 -> 41457 | 30 m/s | 2:47.15 | 2:47.82 | 0.67 s | 20 m |

* **The GOOP Cannon** (36528 -> 69964, 35 m/s), beta, 2014-01-17 (https://www.youtube.com/watch?v=32X1tSERU98,
  https://www.youtube.com/watch?v=RmmguYW-61w): in eight shots the goop is seen flying after the cast bar has ended,
  and the damage comes as it lands, 0.55 to about 1.1 s later.
* **The Psi Point of Telekinetic Strike** (32893 -> 30900, 125 m/s) on the first of these two, 12 gains, frames of
  0.07 s: with the damage number in 7 (1:39.11, 1:47.80, 3:28.90, 3:37.81, 5:16.06, 6:32.03, 7:11.90), one or two
  frames after it in 3 (1:00.96, 4:42.93, 5:54.76), one or two before it in 2 (1:49.20, 3:39.20).
* **Two speeds.** Unsteady Miasma (41484 -> 41491) has Spell4 missileSpeed 120 and speedMps 30. On the official
  preview its first number comes 0.13 s after the missile leaves (5:02.50, 5:02.635), and the missile lands after 0.60
  to 0.63 s. At 20 m the first speed gives 0.17 s, the second 0.67 s. The ability was redesigned in 1.6.3
  (2016-11-15); no later recording is measured.

## In the tables

The client reads flags 0x1 of a Damage or Heal row as "timed by the first client missile" (0x140543460). Of the Proxy
rows of spells with a client missile, 999 have the flag: 51 aim at the caster alone, 3 at the caster and at allies, 945
at other units; 53 have a delay of their own. Of the 940 without the flag that do not have the caster among their
targets, 184 have a delay.

## Concluded

A Proxy row with the flag casts its spell when the missile arrives; where Spell4 missileSpeed is higher than speedMps,
at the end of a flight at that speed, while the client draws the missile at speedMps. The client has no code for it
(it learns of the second spell from the server), so this rests on the recordings and on the flag's meaning in the
other rows.

## What the server does

`HitTiming.proxy_timing/3` gives such a row the client's own flight time (`Missile.impact_ms/3`: clientDelay, birth,
distance over speed; and the animation event a missile waits for), added to the row's delay. One thing differs: the
speed is Spell4 missileSpeed where that is the higher of the two. The unit a shot at the
ground is aimed at (`Spell.FieldUnit`) stays until the shot has landed. Left at the time of the throw:

* **a spell that gives its caster a class resource and nothing else** (Psi Points 30900, 33634). On the recording the
  point comes with the hit; but a finisher queued behind the builder goes off here as the builder ends, and would miss
  the point every time (GitHub #1488). The difference is the flight, at most 0.24 s;
* **rows with the caster among their targets.** They go at the throw. Three of them (Soothe's tier 9) reach an ally too,
  whose heal over time then starts at the throw as well. Not measured;
* **creatures' casts.** Some encounter scripts put such chains in order themselves (GitHub #303);
* **rows that tick**: they keep their aura's ticks.

Spells with Spell4 missileSpeed and no speedMps get no flight, as the client counts none for their own hits: 103 of the
929 rows that do not tick and do not have the caster among their targets, Unstable Anomaly's debuff among them. 36 of
the 103 still wait their clientDelay.

Two class abilities wait for two missiles, one after the other: Ricochet (41429, then the own hit of 41811) and
Pyrokinetic Flame's heal (36822, then 71014). Both flights are measured from the caster, as the client measures a hit.
Not measured: the preview shows Ricochet at one foe.
