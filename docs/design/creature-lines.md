# Lines creatures say when they fight, die and kill

**The client says them itself. The server only has to tell it what happens, which it does.** Read from the client's
code (WildStar64.exe, build 16042) and its tables; not yet looked at in a running client for this page.

## The table

`Creature2ActionText` names its own columns: up to four texts each `OnEnterCombat`, `OnDeath` and `OnKill`, each with a
`chanceToSay...` in percent. A creature points at its row with `creature2ActionTextId`. 2,759 creatures have one, and
6,758 of the 67,684 units placed in our world.

## What the client does

| Moment | What makes the client speak | Function |
|---|---|---|
| Pull | ServerUnitEnteredCombat (0x089A), out of combat to in combat | 0x14045c500 |
| Death | ServerEntityDeathState (0x088C), alive to dead | 0x14046cdc0, 0x14047cf40 |
| Kill | a hit result with its "killed" bit, in ServerSpellGo or ServerSpellEffectResultAnnounce (0x07F8), for the caster | 0x1405d79f0 |

Each time it rolls 0 to 100 against the chance, picks one of the texts that are filled in, skips an empty one, shows it
as a speech bubble (seen up to 50 m) and plays its voice-over. It writes nothing into the chat. A unit that is dead says
no pull or kill line. Each client rolls for itself, so two players may read different lines, or one of them none. The
player can turn the bubbles off (`unit.npcTextBubbleEnabled`, on by default).

A retail recording agrees: in "The Lifeblood Pool" (quest 6956) Demetra (33061) says 306326, the pull line of her row 237,
as a bubble only, and 306327, its death line, as she falls
([recording](https://www.youtube.com/watch?v=mVREA8U1Deo&t=130)).
The quest's holdout record gave her the first of the two as well, so she said it twice; it no longer does.
Ensign Bardlet (22686, Infestation) had a death line of his row 377 said by the script 1.5 s before he died; gone too.
Two more recordings of the released game show such lines as a bubble that is not in the chat: those of Megawatt and
Gigawatt ([2017](https://www.youtube.com/watch?v=Bfzosh-Ny0w&t=1053)), and that of Novak (57049) as his fight starts
([2018](https://www.youtube.com/watch?v=s-BcN7FxYtI&t=359)). Scripts and records gave their rows' lines to these three, to
the clones of "Big Game Hunters", Trilius Pates, Furlo Gre, Lucy Lazarin, Merciless Mek, Syra, Rona (56309) and Arsenax
Severus (48373) as well. They no longer do.

## What the server must do

* Send each of the three messages once. `Zone.Creatures` and `Spell.Caster` do; `zone/creature_lines_test.exs` holds it.
* Never say one of these lines itself: the creature would speak twice. Script lines that are in no row of the speaker
  (`"The air becomes charged with exanite!"`, Trogun) stay with the script.

There is no server-side chance, choice or rest between lines, and no place for one: holding a line back would mean
holding back the message that a creature fights or died.
