# Typing commands

Bezgelor has a few commands of its own: for reporting a bug, getting unstuck, asking why something
does not work, and more. You type them in the chat box, starting with `/c` and a space.

```
/c stuck
/c bug
/c why
```

## How to type one

1. Press `/`. The chat box opens, ready for a command.
2. Type `c`, a space, and the command, for example `c stuck`. The box now reads `/c stuck`.
3. Press Enter.

The answer appears in your chat window. Other players do not see your command or the answer.

If the chat box is already open, type the whole line, `/c stuck`, and press Enter.

## The commands

| Type | What it does |
|---|---|
| `/c bug` | Report a problem ([how](reporting-bugs.md)) |
| `/c idea` | Suggest something: `/c idea` and your words on one line, up to 500 characters; `/c idea list` shows your latest |
| `/c stuck` | Move to a safe place when the scenery traps you ([how](getting-unstuck.md)) |
| `/c where` | Show your exact position, the world, zone and instance, to paste into a report |
| `/c leave` | Leave the dungeon, adventure or expedition you are in ([how](getting-unstuck.md#leaving-a-dungeon-or-expedition)) |
| `/c why` | What the game can see in your way; `/c why quest` explains your quest step by step ([how](asking-why.md)) |
| `/c known` | Problems we already know about in your quests ([how](asking-why.md#problems-we-already-know-about)) |
| `/c progress` | How far along the place you are in is ([how](how-complete-is-it.md)) |
| `/c remember` | Tell us what you remember of the original game ([how](remembering-the-original.md)) |
| `/c news` | What's new: your reports that are fixed and ready to check, and the latest release notes ([Field Kit](field-kit.md)) |
| `/c` | A short list of these commands |

Each one explains itself if you add `help`, for example `/c stuck help`.

## Why `/c`?

`/c` is a command the game already knows. Anything after it goes to Bezgelor. A made-up command
such as `/why` would not: the game answers "Unknown command" and never sends it. (`/stuck` without
the `c` is the game's own window for recalling to your bind point or your house. `/c stuck` is
the one that frees you from the scenery.)

## The older `!` commands

Commands starting with `!`, such as `!stuck`, still work when you type them in the chat box. The
trouble is the first key: `!` is Shift+1, and if the chat box is not open, Shift+1 uses an action
bar slot instead of starting a message. Press Enter first if you want to use them. `/` does not
have this problem, because it opens the chat box.

## For testers: getting to a place fast

These commands are for accounts with the Tester role, which every account has on a test world, and for game
masters. On other accounts they answer "You don't have permission to use this command". Each one acts on your own
character only.

`/c tp` takes you to a character, a quest giver, or your next quest step without typing coordinates. It needs a word
after it: `/c tp` alone does not work for a tester.

| Type | Where it takes you |
|---|---|
| `/c tp next` | To the next step of the quest you are tracking (or your first quest, if you track none), or to whoever takes it back when it is finished. Add a quest's number or words from its title, as in `/c tp next skeech`, to go to that quest's next step instead. |
| `/c tp quest Moodoo Voodoo` | To the character who gives that quest, by the quest's number or words from its title. A quest that starts from an item or a call says so, and takes you to the first place it names. |
| `/c tp npc Laveka` | To a character, by part of the name (or the number of the creature). You land two steps in front of them, facing them. If several characters match, you get a short numbered list; type `/c tp npc 2` to pick the second. |
| `/c tp challenge pilfering pearls` | To the place a challenge marks on the map, by the challenge's number or words from its title. |
| `/c tp coordinates <x> <y> <z>` | To a position in the world you are in; `/c where` shows yours. Add a world number at the end for another world. |
| `/c tp location 19398` | To a numbered place from the game's own list of locations. |

The answer tells you where you went, for example "To Apprentice Laveka (Celestion, Celestial River)".
If the character you name stands in more than one place, you go to the nearest one. You cannot teleport while dead.

## For testers: taking, skipping, and finishing quests

`/c quest` lets you try a quest without playing the ones before it. Name a quest by its number or by words from its
title. If several quests match, you get a short numbered list; type the same command with the number to pick one (for
example `/c quest add 2`).

| Type | What it does |
|---|---|
| `/c quest info 5960` | Shows the quest's level, zone, and giver, and where you stand with it. |
| `/c quest setup 5960 reset level prep go` | Does several of the steps below in one line, in this order: `reset`, `level` (raises you to the level the quest needs, or to a number you add, as in `level 12`), `prep` or `add`, then `go` (to its giver) or `next` (to its next step). Leave out the words you do not need. A step that fails stops the rest. |
| `/c quest add Skeech Incursion` | Gives you the quest now, whatever its earlier quests, level or side. It behaves like a quest you picked up yourself: it appears in your log and tracker. The answer says what it skipped, for example "Skipped: finish 'The Key to Power' first." |
| `/c quest prep Skeech Incursion` | Marks every earlier quest in its chain as done (no rewards). Calls on your communicator that those quests would have brought count as heard, because some givers wait for one first. The quest giver then offers the quest the normal way. The answer lists what it completed and who gives the quest; `/c tp quest 5960` takes you there. |
| `/c quest step 5960 1` | Puts the quest at one step, with the steps before it done, so you can test that step. The first step is 0, so 1 is the second. It gives you the quest if you do not have it. |
| `/c quest complete 5960` | Fills in all the steps of a quest you have, so it is ready to hand in. |
| `/c quest finish 5960` | Hands the quest in and gives its rewards. If it offers a choice of reward, none is picked. |
| `/c quest reset 5960` | Takes the quest out of your log and your history, so you can take it again. If the quest log still shows it as done, log out and in once. |
| `/c quest list` | Your active quests, with their numbers and how far along each one is. |

Everything is saved, so it is all still there after you log out and in.

## For testers: your character, items, and results

Game masters need a higher role for the item, coin, and `/c loot pinata kill` commands. Testers have all of these.

| Type | What it does |
|---|---|
| `/c character level 10` | Raises your level to 10. It never lowers it. |
| `/c character xp 500` | Gives you 500 experience. |
| `/c death revive` | Revives you where you lie, at full health and free. |
| `/c death kill` | Kills your character, to test dying. |
| `/c loot pinata kill` | Kills the creature you target, so it drops its loot. It does not work on players. |
| `/c item add 81889 2` | Puts items in your bags, by the item's number and how many (one if you leave that out). |
| `/c item fill 2` | Fills your bags with junk (Failed Craft) and leaves 2 slots free, to test full bags. Without a number it fills every slot. |
| `/c item clear-filler` | Takes that junk out again. It takes every Failed Craft in your bags and nothing else. |
| `/c store coins` | Adds coins to your account for trying the store. It never works on a live server. |
| `/c test list` | The cases of the current test plan that still need your result. |
| `/c test setup <case> <step> <line>` | Runs one of a case's setup lines for you. |
| `/c test report <case> pass` | Records your result: `pass`, `fail`, or `comment`, with your own words after it. A `fail` also files a bug report with your position and quest state. |

The [Field Kit](field-kit.md#for-testers) runs many of these from a window.
[Testing quests](../community/self-hosting/admin-commands.md#testing-quests) goes through one quest from start to
finish, and that page describes every command in full.
