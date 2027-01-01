# Housing plugs with a party, a park and a gym, and the decor characters, 2026-12-25

Six sold plugs drew their buildings and had nobody and nothing to use in them, or lacked the people beside a challenge
(GitHub issue 1020). This note records what the client and the archived pages say about each, and what is our choice. The
chosen values are also in `docs/design/designed-values.md` (Housing).

As for [the plugs before them](2026-12-24-housing-scenery-plugs.md), the archived NPC pages of a fan database carry places
in whole metres, and a record minus its plot's centre is a place in the plug's cell.

## Decor characters

24 pieces of decor (HousingDecorInfo 3194, 3195, 3219, 3220, 3248 to 3262, 3298, 3299 and 3494 to 3496) are people and
creatures with an active prop Creature2 that has a GossipSet (2056, 2057, 2086 to 2089, 2099 and 2100; 13 lines or more each).

A unit's gossip needs no message from the server. The client says the lines itself, over the head of a unit it knows as
that Creature2, when a player comes near, the unit is alive and not fighting, and the set's cooldown is over. The zones'
people, the Storage Unit's turret and the guests below speak that way. So what the server has to do for this decor is to
send it as itself: its own Creature2, its own looks, alive and friendly. It does, and a test now holds that for all 24.
Whether they are heard in a client has not been tried.

## Marauder Cove (536, world 3410)

No archived page records a unit of it. The client's tables have a crew of six (71488 to 71490, 71493, 71535, 71536), four of
them with lines, two notices, three drinks, a turret and a journal.

- The Eviction Notice asks "Evict" and the Recruitment Notice "Rally", yes or no. Both are offered to the residence's owner
  alone. Our choice: they send the crew away and call it back, and only the one that can do something is there.
- The Fringebooter Tonic brings flitterflies about its drinker for 30 s (text 699660). The Vial makes its
  drinker sick for 5 s, with a stun of 2 s. Both spells take the bottle away. Our choice: another is there after a minute.
- The Fire Ale has its drinker breathe a blue flame and stays.
- The cell draws three tripod guns, two by the ways in and one among the crates. The turret's spell fires its unit's own gun,
  so a turret is bound to each.
- The journal, "Fringebooter Freelancing", is a datacube: the client shows its pages by itself.
- The places are ours, by the props: the journal on the coffee table, the captain before the counter's sign, the chef behind the
  counter, the corsair at the barbecue, the smuggler at the table, the scoundrel at the coins.

## Lopp Party (344, world 1961, facing 2)

The plug had its challenge (Shiny Vind Chase) and nobody at the party. The archived pages record 29 Glitterseek
Partygoers, two Glitterseek Kurgs, Hariti, Pasang and Chief Sengemi, at the same places on both large plots, so they
stood still. They also record three Celebratory Incenses; the challenge has one, over the hookah, and stays as it is.

Hariti is drawn with hearts and Pasang kneels, both by the client's own rows, and Pasang's lines, a GossipSet, are a
proposal to Hariti: our choice is that the two face each other. The partygoers have a GossipSet too. The chief has none, but
three texts next to the chief's name are the speech of a host (389602, 389603 and
389611). Our choice: the chief says them.

## Autumn Park (565, world 3523)

The client's tables have an Autumn Park Jabbit (75578), an Autumn Park Rowsdower (75581) and an Autumn Park Bench (75583), a
seat. No archived page records them; the cell draws two benches.

Both animals are used with "Feed" (Spell4 87679, 1.5 s), which makes the animal 1.2 times as large, twice at the most. A second
"Feed" (87680) can only be cast at an animal that holds two of the first. It makes it 1.5 times as large, and 0.9 s later the
client plays an explosion with scraps and throws the feeder back. The achievement "It's Only Wafer Thin" (7083 to 7086) counts
the animals that burst by the player's hand (text 764631), for 5, 20, 100 and 1,000 of them.

- The second spell is not one a unit offers, reaches 900 m and has that condition. So we take it that the server cast it for the
  player once two feedings were on the animal: the second feeding goes on into it (our choice).
- Of the two, only the second has the Activate effect, by which a use counts. The achievements' type (68) names a TargetGroup;
  the only other one of that type, "District Cleaner" (2804), names the Ravenous Corpses a player burns, whose spell has the
  Activate effect too. So type 68 counts uses of a group's units, and is now implemented so. District Cleaner can advance with
  it as well.
- A use of a unit whose spell has no Activate effect counts when the spell executes. The first feeding is left out of that rule:
  with it one animal would count for each feeding, and the bursting is the second one's.
- Our choice: three Jabbits and two Rowsdowers on the open ground, and another one 30 s after a burst.

## Boxing Gym (521, world 3093)

The archived pages record a Punching Bag at 3, 27 and a Speed Bag at -2, 27 from the plot's centre, under the gantry beside the ring.
The cell draws a target dummy with a top hat at the first place, and a red balloon that hangs head down at the second.

- The Punching Bag has the target dummy's model and no use. Like the Training Grounds' dummy it is there to be hit.
- The Speed Bag asks its user to keep a beat for 10 s. Who does gets "A-OK Kid" (text 624013): 5% more damage a
  stack for 2:30, three at the most.
- The client also has a Laser Gate (65761) and a Harvest Worm (65164) for the gym. Neither is recorded, the challenge works
  without them, and they are left out.

## Customization Station (522, world 3096)

The plug's tooltip (text 616954) speaks of appearance and runecrafting. No unit is named after it, but the archived
pages record two units on 1x1 plots whose places fit its cell: a Runecrafting Station at -5, 9, where the cell draws that
station, and a Protostar Appearance Modificator at 6, -5, on the stage with the curtain and the shirts. So the station is the capitals'
(49962) and the Modificator is 65465, a stylist ("Dye Costume NPC"), whose use opens the client's appearance window.

## Festival Tier 1 (152, world 1886)

The plug's tooltip (text 379983) speaks of food and drink. The cell lays a picnic table with beer cans and a banana. The client has a Food
Table, "Festival Active Prop" (39909), and the archived page records it at -2, 1, that table. Its use is the general "Activating",
which gives nothing by itself, and no page says what followed. Our choice: its user eats, with the spell of the plain food
that vendors sell. The higher tiers of the festival are not on sale and still have none.

## Not yet seen in a client

All of the above is tested on the server only. What to look at first: whether the decor characters and guests speak, whether the turrets,
benches and the Punching Bag take over the props they are bound to, whether the Speed Bag and the Food Table can be pressed from every
side, and how the Jabbits' growth and burst look.
