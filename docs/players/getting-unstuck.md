# Getting unstuck

Caught in a fence, a rock or a hole in the world? Type `/c stuck` in chat. After a few seconds of
standing still, the game moves you to a safe place nearby.

## How it works

Type `/c stuck` and press Enter ([typing commands](typing-commands.md)).

```
You:  /c stuck
Game: Hold still for 10 seconds and you will be moved to a safe place.
      Moving or being hit cancels it. /c stuck cancel stops it.
      ... ten seconds later ...
Game: You are being moved to the Holo-Crypt.
```

While you wait:

- **Stand still.** If you move, or something hits you, the wait is cancelled and nothing is
  used up. Type `/c stuck` again when you are ready.
- **A little shuffling is fine.** If the game keeps nudging you back and forth because you are
  wedged in the scenery, that does not count as moving.
- **`/c stuck cancel`** stops the wait if you change your mind.

### Where you end up

- **Out in the world:** a Holo-Crypt or Transmat Terminal your faction can use, the same place
  "Wake at Holo-Crypt" takes you after dying ([dying and Holo-Crypts](dying.md)). If this world has
  none, your bind point. If you have never bound anywhere, the entry of the zone, where new
  characters appear.
- **In a dungeon or raid with an unlocked checkpoint:** you move to the group's current
  checkpoint, even from the entrance. You stay alive. Use `/c leave` to leave.
- **In an instance without a checkpoint:** the start of the instance, so you stay with your group.
  If you are already at the start, `/c stuck` takes you out of the instance, back to where you
  entered it.
- **In The Gauntlet, Rage Logic or Deep Space Exploration, once your group has moved on:** you are
  taken to the group. Use `/c leave` to leave.

## Leaving a dungeon or expedition

Type `/c leave` to leave the dungeon, adventure or expedition you are in at once. You arrive where
you entered it. It works in combat too, but not while dead (wake up first), in a battleground or in
the tutorial.

### When it does not work

| Message | Why |
|---|---|
| "You cannot use /c stuck in combat." | You are fighting. Finish, or run, first. |
| "You cannot use /c stuck while anyone in this instance is fighting." | In an instance the whole group has to be out of combat. It is not a way out of a boss fight. |
| "You cannot use /c stuck in a battleground." | A match is one long fight. |
| "/c stuck is not ready yet. You can use it again in 4 minutes." | You can use it once every 5 minutes. |
| "You cannot use /c stuck while dead." | Wake up first. |

## The Stuck window

The game's own Stuck window (the Stuck button, or `/stuck`) always has a **Resurrect** button. Beside
it you may see two more: **Go Home**, once you own a house (level 14), and a recall button, once you
have bound at a Transmat Terminal. With neither, Resurrect is the only button.

Press **Resurrect** and confirm. After a ten second cast you die where you stand, and the death window opens. After its
short countdown press **Wake at Holo-Crypt**, which takes you out of wherever you were caught. There
is no Wake Here for this death, and nobody can resurrect you where you fell. In a dungeon or other
instance you can also press **Exit Instance** to leave it. If you do not choose for 10 minutes, you
wake at the Holo-Crypt by yourself.

You can use it once every twenty minutes. Until then the window shows **Resurrect** greyed out with the
time left.

Like `/c stuck`, it will not start while you are dead, in combat, in a battleground, or in an instance
while anyone in it is fighting. Being hit while the cast runs cancels it, and the free use is not spent.

## Please tell us where it happened

Every time `/c stuck` moves someone, the game notes where they were and where they went. A place
that traps several players is a hole in the map, and we can fix it. If you can, type `/c bug` right
after you land and say what you were doing ([how to report a bug](reporting-bugs.md)).

Nothing else about you is recorded by `/c stuck`: not your chat, not your e-mail address.

## See also

- [Getting around](getting-around.md) — sprinting, dashing, Transmat Terminals, Recall and
  leaving your house.
