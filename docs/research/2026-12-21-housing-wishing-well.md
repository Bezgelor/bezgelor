# The Wishing Well, the housing plug that paid coins (#1020)

A player remembered that some housing plots had small games that gave a few coins. This note records which plug
that was, what the client's data, recordings and archived pages say about it, and what the server does now. The
values chosen are also in `docs/design/designed-values.md` (Housing).

## Which plug

Only one plug has evidence of a money reward: the **Wishing Well** (HousingPlugItem 213, 1x1, sold, world 1787
at every facing). Its FABkit (item 31385, "A component required to build a Wishing Well on your land.") needs
level 30 and is sold by Merchant Setsya (Exile) and Merchant Weeboo (Dominion); the plug's text is "This Wishing
Well is guaranteed to grant wishes!".

Plugs that were considered and left out:

| Plug or unit | Why not |
|---|---|
| Underground Casino (561) | Its FABkit text calls it decorative; no unit or spell of a game in its cell |
| Darkspur Casino (346) | Internal (never sold) |
| Slot machine units (65577 and others) | Temporary buffs, not money; no plug places them |

## The client's data

The plug world's cell (World 1787, a 32 m cell of `Map\HousingPlugs00`) draws the fountain
PRP_Well_WishingWell_000 (prop 2342389, 0.26 m and 0.05 m from the cell's centre, yaw -3.142), plants and water
effects. The model's collision is a basin about 17 m across (its rim 8.3 m from the middle, up to about 2 m high)
around a column up to 15 m tall. The cell places no unit.

| Row | What |
|---|---|
| Creature2 39042 "The Wishing Well" ("Housing - 1x1 Wishing Well - The Wishing Well - JAP") | Activate 116, 2 s, "Using the Wishing Well", `activateSpellMaxRange` 10; CreationTypeEnum 0 (NonPlayer); its display is a smaller well model, PRP_Well_ImperiumWater_brownblue_000 |
| Spell4 41219 "Housing - 1x1 Wishing Well - Action bar" | ActionBarSet of ActionBarShortcutSet 369, no duration (it lasts until it is removed) |
| ActionBarShortcutSet 369 | 41210, 41214, 41215, 71488 |
| Spell4 41210, 41214, 41215 "Coin Toss - Love / Riches / Fame" | "Wish for Love", "Wish for Riches", "Wish for Fame" ("What I want more than anything is to find my true love." and so on); 10 m, a 10 s cooldown, no cost; a client missile (the coin thrown into the fountain), Fluff and a RavelSignal (13233, 13234, 13235) |
| Spell4 71488 "Cancel Selection - Wishing Well - Housing Action Bars" | A RavelSignal (22231) |

A RavelSignal is a signal to retail's server script, so what a wish brought was decided by the server. The units
and texts that script used are in the client, all described "Housing - 1x1 Wishing Well":

| Unit | Creature2 | Notes |
|---|---|---|
| Friendly Skug | 39043 | Faction 219, model scale 0.6 |
| Secret Admirer, Old Flame, Protostar Credit Associate, Anonymous Fan | 39104, 39105, 39106, 39107 | Invisible man (display group 24113): mail senders |
| Groupie 1, Groupie 2 | 39117, 39118 | Faction 219; lines 359705-359708, 359716, 359719, 359720, 359723-359725 ("Will you please sign my hand? I promise I'll never wash it again!") |
| Psychotic Stalker | 39120 | Faction 218 (hostile), levels 1-50; "If I can't have you, no one will!" (359736), four dying lines (359737-359740: "I was your... biggest... fan..."), "Now I'm the famous one!" (359741) |
| Gold Pile 0, Gold Pile 1, Chest | 48464, 48465, 48470 | CreationTypeEnum 20 (simple collidable), no activation; later rows (described "BEAX") |

The letters' texts are not named by any table: Secret Admirer "To my Dearest Beloved" (359633/359634, again as
414915/414916), Old Flame "Hey there" (359635/359636, 414918/414919), Protostar Credit Bureau "Dear Sir, Madame,
or Undesignated Creature" ("...your account has received a significant increase from its prior standing of 0...",
359629/359630, 414928/414929), Fan "You are the BEST" (359615/359619, 414931/414932). The second copies are later
rows with small corrections ("It's possible" for "It's possibly").

## Recordings and archived pages

* Jabbithole, "The Wishing Well" (NPC page, archived 2014-06-26): a player's comment says "You get 3 Different
  selections when you click on it, 1. Wish For Love - Summons a Friendly Skug pet to follow you around while at
  your house. 2. Wish For Riches - Gave 75 Copper 3. Wish for Fame - Got a Message from "Fan" in the mail, who says
  they have been following your exploits in Nexus Weekly."
* ZaFrostPet, "Wishing Well FABkit WildStar" (https://www.youtube.com/watch?v=AxkQBEdxJjY): the player stands at
  the fountain's rim with the four-button bar shown; after a wish a Secret Admirer's letter ("To my Dearest
  Beloved") arrives.
* Jabbithole's FABkit item page (archived): price, level, vendors; no comments.

Not known: the chances of each outcome, any amount but the 75 copper, whether there was a daily limit, how long
the Groupie and the Stalker stayed, and whether the piles and the chest were looted or paid at once.

## What the server does

* A finished Wishing Well stands Creature2 39042 at eight places around its fountain's centre, 5.5 m out and 1 m
  up, inside the rim and over the water, with the other units plugs stand on their props
  (`Housing.Plugs.prop_units/2`, `Zone.HousingPlugs`). Each is drawn as the invisible man (Creature2DisplayInfo
  21780). Wherever the player stands at the rim (6.2 m from the centre at its narrowest, 8.3 m at its widest), one
  is a few metres away, within the use's 5 m (Spell4 116), with nothing between them. Its own model, a smaller
  well, would stand in the fountain's column.
* Using it shows the wish bar (Spell4 41219). A wish (`Scripts.Housing.WishingWell.Coins`) takes the character's
  wish of the day (`Housing.Wishes`), puts the bar away and tells the residence's script
  (`Scripts.Housing.WishingWell`), which rolls one of the wish's three outcomes: the first two 40% each, the last
  20%. Cancel puts the bar away. A character who has wished that day is told so by the well and gets no bar.
* Love: the Skug follows the player while they stay in the residence, the Secret Admirer's letter, or the Old
  Flame's (20%). Fame: the Fan's letter, a Groupie who follows for three minutes and says a line every 20 s, or
  the Stalker (20%), who comes from 8 m away at the player's level and attacks them for two minutes. Riches: the
  Credit Bureau's letter with 75 copper, a gold pile (1 silver, or 2 silver 50 copper) or the chest (5 silver,
  20%), which stands by the player for a minute while the money is paid at once.
* Two script actions are new: `{:give_credits, player, amount}` (paid as a public event's reward) and `{:mail,
  player, opts}` (a system mail from a creature, with client text ids).
* The admin command `/c house wish` (permission `housing.manage`) gives a character the day's wish back, to try the
  outcomes again.

## Client test

On a test server, with the Wishing Well built on a 1x1 plot, the F prompt came at the rim, the wish bar showed,
and a wish for Love brought the Friendly Skug, which followed the player. The other outcomes were not tried in the
client.

## Open questions

* Where retail placed the well. A recording of retail shows the use cursor over the middle of the fountain's
  column, so retail's unit was one, there. Ours stands at eight places inside the rim because a single unit in the
  middle did not work in the client: with a hit radius of 4 m (Creature2DisplayInfo 23478) the F prompt came from
  part of the rim only and the use cursor only over the column's foot; with 8 m (29604) neither came at all.
* Whether retail's gold piles and chest were picked up; the client gives them no activation.
* The chances and the amounts; a recording of several wishes would settle them.
