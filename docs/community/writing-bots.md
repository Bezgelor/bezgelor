# Writing bots

You can write a program that plays a character on a Bezgelor server: it walks, fights, takes quests, loots and
chats. This page says where bots are welcome and which of the two ways to choose. The details are in two
documents in the code repository, linked below.

## Where bots are welcome

* **On your own server: yes, always.** [Running your own server](self-hosting/README.md) explains how to set one up.
* **On somebody else's server:** ask whoever runs it.
* **On bezgelor.com: no bots.** Bot Link is switched off there, and the [terms](https://bezgelor.com/terms) forbid
  automation of every kind.

## Two ways to write one

| | Bot Link | Bot kit |
|---|---|---|
| What it is | The server plays the game client's part; your program decides what to do | Your program is the game client, without the picture |
| Language | Any that can open a WebSocket and read JSON | Python 3.11 or newer, or your own code for the game's protocol |
| Signing in | A token from the website, never a password | An account's email and password, like a player |
| On the server | Switched on by the operator, who also gives you the Bot User role | Nothing to switch on |
| Best for | Most bots, and running several at once | Learning or testing the protocol itself |
| Documentation | [Bot Link reference](../design/bot-link.md) | [Bot kit README](../../tools/botkit/README.md) |
| Programs to start from | [Bot Link samples](../../tools/botlink/README.md) | The sample bot in the same README |

**If you aren't sure, start with Bot Link.** Its smallest sample, `hunter.py`, is one file: bots that hunt, loot and
get up again.

## A first bot on your own server

1. Start the server with `BOTS=on` in its environment. Bot Link is off without it.
2. Give your account the role **Bot User** on the admin site.
3. Sign in to your server's website and make a token under **Settings, Bot Programs**. It is shown once.
4. On the machine the server runs on, from a checkout of the repository, run the smallest sample (Python 3.10 or
   newer, nothing to install):

   ```bash
   export BOTLINK_TOKEN=blt_...
   tools/botlink/hunter.py --bots 2 --minutes 30
   ```

   To run it from another machine, see [From other machines](../design/bot-link.md#running-it).

A person can have 5 bots in the world at once and own 20, unless the operator changes that.

## What to expect

* **No path finding.** The server walks a bot in a straight line; finding a way round a hill is up to your program.
* **The same rules as for players.** A bot gets no shortcuts from the server.
* **A visible name tag.** Everybody sees `[bot]` after the name of a Bot Link bot.
* **Game knowledge comes from your own client.** Bezgelor ships no game data, so names, quests and places that a
  program wants to know in advance are read from your own copy of the game.

Found something that doesn't work as described? Please open an
[issue on GitHub](https://github.com/jrimmer/bezgelor/issues).
