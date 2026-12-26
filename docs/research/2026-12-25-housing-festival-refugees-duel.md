# The Arborian Festival, the Arcterra Refugee Camp and the Dueling Arena, 2026-12-25

Three sold 1x2 plugs drew their scenery and did nothing (GitHub issue 1020), though the client has units made for each.
This note records what the client says about them and what is our choice. The chosen values are also in
`docs/design/designed-values.md` (Housing). None of it has been tried in a client yet.

No archived page records where a unit of these plugs stood. The places come from what the cells draw and from the client's
own pictures of the plugs (three each, in its housing window), by finding the place and the direction from which each
picture was taken. A place read that way is good to a metre or two.

## Arborian Festival (HousingPlugItem 549, world 3442)

The plug's tooltip (text 741335) promises a festival of the Aurin with food and a place to dance.

| Unit (Creature2) | What the client says | Where, from the plot's centre |
|---|---|---|
| Arborian Gate (72940) | "Enter", within 3 m | The hatch of leaves in the ground, (9.2, 25.8), which the cell draws |
| Arborian Portal (72941) | "Enter", within 3 m | The rock frame in the hollow 337 m under the plot, which the cell draws |
| Arborian Portal Visual (72947) | A disc of green light 10 m across | In that frame, which the cell leaves empty |
| Arborian Vittles Cart (72946) | "Collect", 2 s, "Collecting", within 5 m | The food cart, (-10.5, 4.2), which the cell draws |
| Arborian Revelers (72948, 72949) | Lines on the party | On and about the round floor before the stage: a picture shows some seven Aurin there |
| Drunk ones (72959, 72960) | Text 741565: they want to sleep | Our choice: by the pillows behind the floor |
| Matria Sagebloom (72950) | No lines | Our choice: dancing among the others |
| Veggie sprouts (72954 to 72956) | "Dance!", "Jump!" | Our choice: about the floor |
| Evacuation Notice (72952) | Whether to send the Aurin away (text 741401), yes or no | Our choice: the empty shelf of the platform by the way in |
| Assembly Notice (72953) | Whether to call them for one (text 741403), yes or no | The same shelf |

**The notices are no quest.** Only the residence's owner is shown them, and each asks one question: they send the Aurin away, so
that the plot can be decorated, and call them back. The Pumera Matriarch Den's ward and lure do the same, and the festival
works as they do: one notice at a time, and the residence keeps the answer.

**The gate and the portal** are a room under the plot, as the Protostar Mini-House and two others have one
(`Zone.HousingRooms`).

**The food.** The client names no item. Our choice is one Aurin Sweetbread (its tooltip is text
218134) a minute for each player: the client has two foods with the Aurin's name, both called so, and this is the one
for every level (Item2 14621; 29553 is a crafted meal of level 50).

**Left out.** The sprouts have no dance of their own in their models, so they stand.

## Arcterra Refugee Camp (HousingPlugItem 552, world 3447)

The plug's tooltip (text 742220) speaks of crash survivors in a frozen camp.

The camp's units belong to a quest, "Snowbound Survivors" (Quest2 10484): level 14, for both factions, once a day, in the
housing zone. The client's tables hold all of it:

| What | From the tables |
|---|---|
| Who gives and takes it | Survivor Elby (Creature2 73041) |
| Step 1 | Free 8 Buried Survivors (73042, a frozen hand): "Freeing", 2 s, within 3 m. The client shows them during this step |
| Step 2, after it | Collect 5 Intact Power Cells (73072): 2 s, within 4 m. Shown during this step |
| When the eight are free | Four refugees in winter clothes (73068, 73069) show, and Elby calls the player |
| Who is freed | Refugees 73044 and 73063: their action set, "Q10484 - Snow Explosion", is played as they appear |
| What they say | Twelve lines of thanks (742465 to 742469, 742471 to 742477) |
| Reward | Elby's Decor Bag (Item2 85942) |

The server's general quest rules run it once the units stand. The script adds the freed refugee alone: out of the snow where
the hand was, one line, gone after ten seconds.

**Places.** The client's three pictures of this plug have no unit in them, so every place is our choice: Elby and the four in
winter clothes round the campfire, the buried in the open snow round the wreck, the power cells nearer to it.

**The bag** was refused as one whose contents nobody knows, which would have left the quest without a reward. Its tooltip
promises some random decor from the camp. The six decor items just before it in the client's table (85935 to 85937 and 85939
to 85941: a sandwich, two floor mats, three snowpalms) are models that the camp draws, but for the rolled mat. The bag gives
one of the six.

The notices of the Arborian Festival belong to no quest.

## Dueling Arena (HousingPlugItem 356, world 1985)

The plug's tooltip (text 407137) speaks of a pit of one's own to duel a friend in.

Three recordings of 2014 show it in use: [a walk through the arena](https://www.youtube.com/watch?v=31kQwZHcysA),
[players in the pit](https://www.youtube.com/watch?v=O96UIFvcPFw) and
[a duel from its challenge to its end](https://www.youtube.com/watch?v=kRz-8AjpY0Q).

| What the recordings show | What it is in the client's tables |
|---|---|
| Both gates stand open while nobody fights, are shut in the duel and open again at its end | Dueling Arena Gate (Creature2 42282, 42359); a condition of theirs reads whether the player is in a duel |
| At a gate the client offers something to press | Spell4 1545, "Entering the Ring", within 5 m |
| In the pit the tracker says "Dueling Pit" and to enter it (text 389121), waiting for one more. Outside it says nothing | PublicEvent 379, objective 1456, a count of 2 |
| With two in the pit: to start (text 391627), from 1:00 | Objective 1464, 60 s |
| The challenge is the ordinary duel's, with its question and its five seconds | |
| In the duel: to fight (text 389321), from 5:00 | Objective 1460, 300 s |
| After it: to get ready for another (text 389319), from 1:00 | PublicEvent 375, objective 1459, 60 s |
| At the end of the duel: the achievement "Pit Fighter" and its title | Achievement 4993, text 544037 |

All of this works the same way now. The duel itself is the server's ordinary duel.

**The doorways.** The players of 2014 walk through the open gates, and so they can now: the cell has invisible volumes around the
pit and across each doorway, but they have no collision. A shut gate is solid. The client also offers the use of a gate
to a player who is in no duel, and four unseen units fit it: "Duel Pit - A - Inner" (42313), "- A -
Outside" (42361) and the same for B (42362, 42363). Our choice: a gate's use takes a player to the one on its other side, in or
out, and in the doorway itself the side they came from counts. Their places are our choice, four metres from the gate. Which
gate is A is our choice too.

**No challenge.** The plug has the plug type of those with a challenge, but none of the housing challenges names it. Two of
them (741 and 744) have no text at all and name nothing of the arena.

**Left out.** The effect "PvP - Dueling Tracker" (Spell4 45948, text 433871) has no counterpart in the recordings and is
not cast. What the original did when one of the times ran out is not known: here the time starts again and nothing ends.
