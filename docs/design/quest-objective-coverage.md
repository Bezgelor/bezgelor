# Quest objective coverage: ActivateEntity objectives that name nothing to use

The day-one round of 2026-10-23 (bot6) stopped on two ActivateEntity (type 5) objectives the server could not
complete: "Look to the sky" (They're Back! 3766, objective 4855) and "Leave the Recombination Chamber" (Blinding
Light 6882, objective 12845, `data` 3989). Both belong to a family: type 5 rows that give the server no unit to use.
This page audits every such row in the quests of level 1 to 15 (bez-33ji) and says, class by class, what completes
it.

An ActivateEntity objective normally names its unit: `data` a Creature2, or `targetGroupIdRewardPane` a TargetGroup,
or a map marker (`worldLocationsIdIndicator00-03`) the player goes to (`ObjectiveRules.matches?/3` and
`location_objective?/1`). The rows audited here have none of these, or a `data` that is no Creature2:

* **no `data`, no TargetGroup, no marker** (213 rows in 190 quests);
* **a `data` that is no Creature2 and no TargetGroup** (25 rows in 24 quests). What such a `data` is depends on the
  row: a TargetGroup id read as `data` (30 rows of the whole table, "Into the Wild" 8565), or, like EnterArea's
  `data`, a trigger volume (TriggerVolume2, a server table the client does not have). 12845's 3989 is a TargetGroup
  of type 3 (a faction group, the Ravenous Mordesh) with no unit in it.

## What completes them

Each row falls in the first class of the table whose test it passes. The verdicts:

* **server**: an event the server already handles completes it (a spell effect, an activation, a place);
* **another step**: the quest completes without it, or it completes with the quest's other objectives (hidden
  objectives nothing drives, `Info.undriven?/1`, and optional ones);
* **no rule**: the event exists in the server but no rule links it to the objective, because the row names it only
  in its text;
* **needs retail evidence**: nothing in the client data or in our research says what completed it; retail's
  server script did. These stay open until a recording, a guide or a capture says;
* **stand-in**: a row of the classes above that players met and could not finish, completed by a rule we designed.
  It is our design choice, not retail evidence, and each names the tracker issue that re-evaluates it when evidence
  turns up (below, and docs/design/designed-values.md, Quests).

The table's summary folds "no rule" and "needs retail evidence" into **open**: no completing event in the data.

The 80 untitled rows and the 31 developer or capture quests ("/c sig 19274", "Capture Script", "IMBUEMENT TEST") are
not player content: no giver hands them out.

## The fix in this round

**A type 5 objective whose `data` names no unit, with no marker, is placed by its QuestDirection and done there**
(`ObjectiveRules.volume_data?/1`, `Quest.Info.put_direction/2`). The data-less ActivateEntity objectives without a
marker were already placed at the first entry of their QuestDirection (the client's direction arrow); a `data` that
is a trigger volume now reads the same way, as EnterArea's does. "Leave the Recombination Chamber" (12845, sequential
after activating the Recombination Chamber) is placed at QuestDirection 133's first entry, WorldLocation2 25605 in
the Bio-Mech AH47 Complex, and completes when the player is there. Of the 23 type 5 rows of the whole table with such
a `data`, 12845 is the only one placed: the others have a marker of their own (which may be the unit a script used:
the New Player Experience's mine 21315, credited by the instance's script) or neither marker nor direction. Designed
(docs/design/designed-values.md, Quests).

## Equip steps and content types (2026-10-24)

**An ActivateEntity objective with nothing to use whose text starts `Equip the $(item=N)` is done when Item2 N is
equipped** (`ObjectiveRules.equip_item/1`, `PlayerQuests.equipped/2`). The family is the second step of the Tradeskill
Hub's missions: "Talk to <hub NPC> to get your Novice's Laser Pickaxe", "Equip the $(item=12631)", "Collect 5 iron
chunks" (Celestion Mining Expedition 9031 and its siblings; docs/research/2026-10-12-gathering-tools.md), whose steps
are not sequential, so the quest could never be turned in. 14 rows of the table have that text: the 10 of the audit
(level 10), two with a map marker of their own (16311, 16379, which the marker keeps completing too) and "Equip the
Genesis Key" of Attuning the Key (10500, 10501, level 50). The server checks the equipment after every inventory
operation (the zone's `items_changed`) and when such a quest is accepted, so a player who equipped the Novice tool
before taking the mission (the tool is granted when the tradeskill is learned, `Harvest.StarterTools`) gets the step
at once. The item is named only by the link in the objective's own text; the rule reads it for the whole family, not a
list (docs/design/designed-values.md, Quests).

**Six rows the audit counted as `unit_group` are content types** (class `content_type`): "Complete Expeditions anywhere
across Nexus" (Lend a Hand 10504, 10537), "Complete Dungeons anywhere across Nexus" (Dungeon Master 10506, 10539) and
"Complete an Expedition" (Architectural Data 10632, 10633) carry flag 0x400 and `data` 3 or 2, like "Complete PVP
Matches anywhere across Nexus" with 1 and "Complete a Prime Expedition" with 3 at level 50. TargetGroup 3 holds only
Creature2 1 ("Generic Creature - Test Unit") and TargetGroup 2 only 23023, which is no Creature2: no unit completes
them. The success of the instance's own public event does them (`Quest.ContentSteps`, docs/design/designed-values.md,
Quests), as it does the level 50 steps of the same kind ("Use the Content Finder to complete a Prime Expedition").
The PvP match rows have no such rule yet.

**No family completes with the quest's other steps.** The visible rows with nothing to use that follow another step
are the Winterfest SuperMall (9829, 9830: after the teleporter), Frontal Siege (3132, no giver) and Combat Training
(9879, whose giver M.A.C. 69322 has no spawn). The data shows no rule that covers them; each is listed in the open table.

The counts (levels 1 to 15, 238 objectives): before this round the server completed 14 of them, another step 38, a
stand-in 3, 72 had no completing event and 111 are no player content; now the server completes 18 (the 10 equip steps
added, the 6 content types taken out), 68 have no completing event. In the levelling scope only the two deferred rows
stay open (A Narrow Escape 6641, bez-tnhn; An Ancient Test 9442, bez-ugtw); `--check` fails on any new one.

## Designed stand-ins (2026-10-23)

Three levelling quests stopped players on a step nothing completes. Each now has a stand-in, keyed on its audit
class. **They are our design choice, not retail evidence**: nothing in the client data says what retail's script did,
and each stays open in the tracker until a recording, a guide or a capture says.

* **`sole_step`, They're Back! (3766), bez-8fzv**: "Look to the sky" is the quest's only objective (flags 0x10), with
  no `data`, marker, direction or spell. The receiver's text ("That's Thokov's ship, the Skull's Eye") says a ship
  arrived; nothing says what completed the step. Stand-in: it is done when the quest is accepted, as a hidden
  objective nothing drives (`ObjectiveRules.sole_step_stand_in?/1`, read by `Info.undriven?/1`), so the chain goes on
  to 3770 Finish Him!. **Limited to the audited row**: of the class's 14 rows in levels 1 to 15 the other 13 are a
  puzzle ("Solve the puzzle to unlock the Eldan device", 3156), a taxi ride ("Board a taxi", 7543), holiday gift
  components (9793, 9820 to 9827) and a five-player watch party ("Gather 4 others around ...", 10638, 10639), which
  accepting the quest must not complete. At every level the shape holds 190 rows (most of them untitled, developer
  rows, instance results or level 50 dailies). A player who already holds the quest gets it at their next quest update.
* **`follow_up`, The New Plague (5618), bez-83i0**: "The cure worked!" follows "Use I.V. units to cure prisoners"
  (sequential); it reads as the result of the step before. Stand-in: it completes together with the step before it
  (`ObjectiveRules.follow_up_stand_in?/1`, `QuestLog`, the same mechanism as a CompleteEvent with no event), and the
  quest's hidden optional step follows, so the chain goes on to 5620 Taking Ehlsa Alive. **Limited to the audited
  row**: the class's other rows in levels 1 to 15 wait for steps nothing completes either (Frontal Siege 3132, Combat
  Training 9879) or are holiday content (To the Lofty Outlet 9829, 9830); at every level the shape holds 129 rows,
  among them "Use the Content Finder to complete a Prime Expedition", which the step before must not complete.
* **`store`, Learning to Shop (10510), bez-5n9o**: the objective asks the player to purchase "Title: Smart Shopper"
  with their OmniBit from the Beginner Basics section of the In-Game Store and redeem it to the character inventory.
  The store and the account inventory exist (`BezgelorWorld.Storefront`, `Account.Items`), but nothing linked the
  item to the objective. Stand-in: taking the item the text quotes (Item2 86245, AccountItem 875) from the account inventory into the character completes it
  (`Account.Items.take/2` reports the item, `Zone.PlayerQuests.redeemed/2`, `ObjectiveRules.redeem_matches?/2`). The
  rule reads the text, so it is the whole class, not a list; the two other rows with that text (the optional 21371
  and 21375 of Lots in Store!) have a map marker and are done there. Nothing follows 10510.

## Open

* **A Narrow Escape (6641), bez-tnhn**: "Escape the Diluvian Depths" has `data` 3834, which as a TargetGroup is "Q6957 -
  Willife Samples", units of another quest; it is probably a trigger volume. Needs retail evidence of the place.
* **An Ancient Test (9442), bez-ugtw**: "Complete the By Eldan Design quest" names the quest only by its title (level 50
  content filed at level 1).
* Every other row with no completing event, with what the owner could decide, is in the table's open section below.
  None of them is in the levelling scope.

## Collect objectives: every item needs a source (2026-10-24)

The static coverage audit (`BezgelorWorld.Sweep.Audit`, docs/community/test-reports/coverage-audit-*) used to
pass a CollectItem objective as soon as a member of its TargetGroup had a spawn, without asking whether anything
gave the player its item (bez-i6m5). Now every collect objective (CollectItem 4, VirtualCollect 32) of the
levelling scope needs a **source**, one of the server's ways to hand the item out (`Audit.collect_sources/2`):

* a spawned member of its TargetGroup that a player of the quest's factions can kill (`Faction.units_hostile?/2`),
  use (an activate spell or prompt) or pass through (`ObjectiveRules.pass_through_unit?/1`): the CollectItem drop
  of `PlayerQuests.quest_drops/2`, the VirtualCollect kill and activation rules;
* a spawned creature of the designed collect drops (`designed_collect_drops.json`, docs/design/designed-values.md,
  "Collect item drops");
* the item pushed on accept, a spawned vendor that sells it (for VirtualCollect, the twin a vendor of the
  TargetGroup sells), or another quest's item reward (Quest2Reward type 1).

A spell effect that gives an item (GiveItemToPlayer 0x2B) is no source: the server does not run it. An objective
with none is `collect_no_source` (blocked) unless the audit's gap list (`Audit.collect_gaps/0`) names it with the
reason; `BezgelorWorld.Sweep.CollectSourcesTest` fails on any other, and on a listed one that has gained a source.

The result on 2026-10-24 (coverage-audit-2026-10-24.md, "Collect objectives"): 130 collect objectives in 110
quests; 123 have a TargetGroup source, 1 a vendor (Sobering Up 6612), 3 are route-less rows the audit already
reports as `no_rule` (3179 and 6893, optional; 3645, `data` 0), and **3 have no source**: the untitled 3626
(objectives 4652 to 4654), which needs quest 3647 first, and nothing gives 3647 (no giver, no call, no starter
item, no title text): cut content no player can take; its Equipment Crates (11898 to 11900, "Q3626 - Quest
Object") have no spawn anywhere. They are the gap list.

"By Leaps and Bounds" (3777, bez-0pdf) was never short of a source: passing through a Loftite Crystal (13120,
TargetGroup 7534) drops a Pure Loftite Fragment (`activated/4`); the coverage sweep of 2026-10-17 and every
Exile day-one run of 2026-10-23 and 2026-10-24 completed it. The archived Jabbithole pages add the Shoveljaw Boulderback (2409, 5674 of 11551 recorded drops) and the
Shoveljaw Crusher (61554), which now drop it too (designed collect drops). Outside the scope, the level 1 to 15
collect objectives are in quests no player can take (untitled rows, no giver, a giver with no spawn) or in the
tradeskill quests the scope leaves out: the mining, survivalist and relic hunting expeditions (their items come
from harvest nodes, `Harvest.Yields`; each also waits on an `equip` step, above) and "Breaking it Down" (9035,
9044, 9048, 9049), whose Dusty Power Core and Experimental Component come "by salvaging" the pushed prototype
32895, and salvage has no client path yet (`/c tradeskill salvage` only).

## The table

Regenerate with `python3 -I tools/research/type5_objectives.py` (`--check` fails when it is stale, `--list` prints
every row with its class).

<!-- type5-audit:start (generated by tools/research/type5_objectives.py; do not edit by hand) -->

238 objectives in 212 quests of level 1 to 15: 213 with no `data`, no TargetGroup and no marker, 25 whose `data` is no Creature2 (and no TargetGroup). Levelling scope: the quests of `docs/community/test-reports/coverage-audit-2026-10-24.json`.

| Verdict | Meaning | Objectives | Quests | Levelling-scope objectives |
|---|---|---:|---:|---:|
| server | the server completes it by an event of its own | 25 | 24 | 8 |
| another step | another step completes it, or the quest completes without it | 37 | 34 | 32 |
| stand-in | a designed stand-in completes it (our design choice, not retail evidence) | 3 | 3 | 3 |
| open | no completing event in the data | 62 | 58 | 2 |
| not player content | untitled, developer or capture rows no giver hands out | 111 | 97 | 1 |

| Class | What the row looks like | Verdict | Objectives | Quests | Levelling-scope quests |
|---|---|---|---:|---:|---|
| `untitled` | The quest has no title (an internal, cut or test row) | not player content: no giver hands it out | 80 | 68 | 5417 |
| `internal` | A developer or capture quest ("/c sig", "Capture Script", "IMBUEMENT TEST", "zTrack", FX rows) | not player content | 31 | 29 | - |
| `spell` | A QuestAdvanceObjective spell effect names the objective | server: done when that spell hits (`Spell` effect 0x2A) | 1 | 1 | 4955 |
| `own_script` | Hidden (flag 0x08), done by a script of the server (its `objectives:`) | server: the quest's own script (`Script.Registry.owned_objective?/1`) | 1 | 1 | 4761 |
| `hidden` | Hidden (flag 0x08), nothing to drive it | another step: done with the quest's other objectives (`Info.undriven?/1`) | 33 | 30 | 3160, 3170, 3673, 4947, 4955, 4967, 5573, 5575, 5604, 5627, 5630, 5633, 5868, 5917, 5918, 6296, 6302, 6641, 6671, 6778, 6900, 6986, 7002, 7031, 7357, 9170 |
| `optional` | Optional (flag 0x20) | another step: the quest completes without it (`QuestLog`) | 4 | 4 | 5714, 10540, 10541 |
| `content_type` | `data` 1, 2 or 3 with flag 0x400: a content type, not a TargetGroup ("Complete Expeditions anywhere across Nexus": 1 a PvP match, 2 a dungeon, 3 an expedition; TargetGroups 2 and 3 hold only a test unit and a missing creature) | server: done when the public event of an instance of that kind succeeds (`Quest.ContentSteps`) | 6 | 6 | - |
| `unit_group` | `data` is a TargetGroup of units | server: activating, killing or talking to a member (`ObjectiveRules.matches?/3`) | 3 | 2 | 5633, 7025 |
| `other_quest_group` | `data` reads as a TargetGroup labelled for another quest | needs retail evidence: `data` is probably a trigger volume; the group's units may not stand there | 1 | 1 | 6641 |
| `direction` | No `data`, no marker, a QuestDirection | server: done at the direction's first entry (`Quest.Info` places it, `ObjectiveRules.location_objective?/1`); an adventure's quest by the adventure's success (`Quest.ContentSteps.sim_core_steps/0`) | 2 | 2 | 9150, 9151 |
| `volume_direction` | `data` is no unit (a trigger volume), no marker, a QuestDirection | server: done at the direction's first entry (`ObjectiveRules.volume_data?/1`, new) | 1 | 1 | 6882 |
| `scripted` | `data` is no unit; an instance definition credits the objective | server: the instance's script (the New Player Experience) | 1 | 1 | - |
| `equip` | The text asks to equip an item ("Equip the $(item=...)") | server: done when the item the text names is equipped (`ObjectiveRules.equip_item/1`, `PlayerQuests.equipped/2`, new) | 10 | 10 | - |
| `complete_quest` | The text asks to complete another quest by name | no rule: the server has quest completion; the objective names the quest only in its text | 2 | 2 | 9442 |
| `instance_result` | The text asks for an adventure, dungeon, expedition, battleground, warplot or challenge result | no rule: which result counts is in the text only (needs retail evidence of the counting) | 37 | 37 | - |
| `store` | The text asks for an In-Game Store action | stand-in (our design choice, not retail evidence): done when the item the text quotes is taken from the account inventory into the character (`ObjectiveRules.redeem_matches?/2`, bez-5n9o) | 1 | 1 | 10510 |
| `reputation` | The text asks for a reputation standing | no rule: no faction in the row | 1 | 1 | - |
| `follow_up` | A visible sequential step after another required one, no data ("The cure worked!") | stand-in for 13062 only (our design choice, not retail evidence): done with the step before it (`ObjectiveRules.follow_up_stand_in?/1`, bez-83i0); the others need retail evidence | 6 | 5 | 5618 |
| `sole_step` | The quest's only required objective, visible, no data ("Look to the sky") | stand-in for 4855 only (our design choice, not retail evidence): done when the quest is accepted (`ObjectiveRules.sole_step_stand_in?/1`, bez-8fzv); the others need retail evidence | 14 | 14 | 3766 |
| `other` | Anything else | needs retail evidence | 3 | 2 | - |

Objectives completed by a designed stand-in (our design choice, not retail evidence; the tracker issue re-evaluates it):

| Quest | Level | Objective | Class | Stand-in | Issue | Text |
|---|---:|---:|---|---|---|---|
| 3766 They're Back! | 8 | 4855 | `sole_step` | done when the quest is accepted | bez-8fzv | Look to the sky |
| 5618 The New Plague | 15 | 13062 | `follow_up` | done with the step before it | bez-83i0 | The cure worked! |
| 10510 Learning to Shop | 3 | 21267 | `store` | done when the quoted item is redeemed to the character | bez-5n9o | Purchase "Title: Smart Shopper" with your OmniBit from the Beginner Basics section of the  |

The objectives with no completing event (62 in 58 quests of level 1 to 15, all of them, not only the levelling scope), with what the owner could decide. "How it is had" is the first of: a creature that gives it, an item that starts it, a communicator call; "none" means no player can get the quest.

**`other_quest_group`** (1 objective). Proposal: Deferred (bez-tnhn): needs retail evidence of the exit place.

| Quest | Level | Zone | How it is had | Objective | Text |
|---|---:|---|---|---:|---|
| 6641 A Narrow Escape | 13 | Eastern Ellevar | creature 30567 | 11557 | Escape the <text Link="Location:23448">Diluvian Depths</text> |

**`complete_quest`** (2 objectives). Proposal: A rule "Complete the <title> quest" = completing the quest of that title would serve both; 9442 is deferred (bez-ugtw), 9299 is level 50 imbuement content.

| Quest | Level | Zone | How it is had | Objective | Text |
|---|---:|---|---|---:|---|
| 9299 Beyond the Reach of Memory | 1 | - | creature 58486 | 17781 | Complete the Certification quest by earning a Gold Medal in Prime Dungeons. |
| 9442 An Ancient Test | 1 | - | creature 58486 | 18048 | Complete the By Eldan Design quest in the <text Link="Location:45097">Forgotten  |

**`instance_result`** (37 objectives). Proposal: Level 50 adventure, dungeon, battleground, warplot and holiday-challenge results filed at level 1: leave until those results are served, then credit from the result the text names.

| Quest | Level | Zone | How it is had | Objective | Text |
|---|---:|---|---|---:|---|
| 9327 Rebel Yell | 1 | - | none | 17809 | Earn a Silver or Gold medal in the <text Link="Location:41211">Hycrest Insurrect |
| 9328 Defiant We Stand | 1 | - | none | 17810 | Complete the Hycrest Adventure with a Silver or Gold medal on Veteran mode |
| 9330 Metal Health | 1 | - | none | 17812 | Complete the Riot in the Void adventure with a Gold or Silver medal on Veteran d |
| 9331 All-Star Defender | 1 | - | none | 17813 | Earn a Silver or Gold medal in the <text Link="Location:41445">War of the Wilds  |
| 9332 League Legend | 1 | - | none | 17814 | Complete the <text Link="Location:41445">War of the Wilds adventure</text> on Ve |
| 9333 Hell Is Empty | 1 | - | none | 17815 | Earn a Silver or Gold medal in the <text Link="Location:38355">Siege of Tempest  |
| 9334 The Devils Are Here | 1 | - | none | 17816 | Complete the <text Link="Location:40952">Siege of Tempest Refuge adventure</text |
| 9335 Head of the Family | 1 | - | none | 17817 | Earn a Silver or Gold medal in the <text Link="Location:41156">Crimelords of Whi |
| 9336 Don't Stop Believing | 1 | - | none | 17818 | Complete the <text Link="Location:41156">Crimelords of Whitevale adventure</text |
| 9337 I Am a Pioneer | 1 | - | none | 17819 | Earn a Silver or Gold medal in the <text Link="Location:41719">Malgrave Trail ad |
| 9338 Brave Stars | 1 | - | none | 17820 | Complete the <text Link="Location:41719">Malgrave Trail adventure</text> on Vete |
| 9339 Not Osun Around | 1 | - | none | 17821 | Earn a Silver or Gold medal in the <text Link="Location:24997">Ruins of Kel Vore |
| 9341 Heart of the Storm | 1 | - | none | 17823 | Earn a Silver or Gold medal in the <text Link="Location:12676">Stormtalon's Lair |
| 9343 You Versus the Skullcano | 1 | - | none | 17825 | Earn a Silver or Gold medal in the <text Link="Location:25038">Skullcano Island< |
| 9355 All in the Family | 1 | - | none | 17845 | Gain complete loyalty from at least one of the minor gangs in the <text Link="Lo |
| 9356 Keeping Friends Close | 1 | - | none | 17846 | Gain complete loyalty of at least one of the minor gangs in the <text Link="Loca |
| 9357 Necessary Supplies | 1 | - | none | 17847 | Gather sufficient resources during the <text Link="Location:41719">Malgrave Trai |
| 9358 Dangerously Well-Prepared | 1 | - | none | 17848 | Gather sufficient resources during the <text Link="Location:41719">Malgrave Trai |
| 9380 Lamentations of the Losers | 1 | - | none | 17883 | Win a match in the Halls of the Bloodsworn battleground |
| 9381 Hall Monitor | 1 | - | none | 17884 | Perform or assist secondary control point captures in the Halls of the Bloodswor |
| 9382 Point Protector | 1 | - | none | 17887 | Help kill enemy players on top of primary control points in the Halls of the Blo |
| 9383 And I Helped | 1 | - | none | 17888 | Capture primary control points in the Halls of the Bloodsworn battleground |
| 9384 Tiki Warrior | 1 | - | none | 17889 | Help kill enemy players in the Walatiki Temple battleground |
| 9385 Tiki Triumphant | 1 | - | none | 17890 | Win a match in the Walatiki Temple battleground |
| 9386 No Respect for Tradition | 1 | - | none | 17891 | Steal Moodie Masks from the enemy team's totem in the Walatiki Temple battlegrou |
| 9388 It Belongs in a Museum! | 1 | - | none | 17892 | Perform or assist Moodie Mask captures in the Walatiki Temple battleground |
| 9389 All You Can Carry | 1 | - | none | 17893 | Help kill Moodie Mask carriers in the Walatiki Temple battleground |
| 9401 Breaking Ground (And Heads) | 1 | - | none | 17914 | Win a Warplot PvP match |
| 9402 Block Party | 1 | - | none | 17915 | Win Warplot PvP matches |
| 9403 Manifest Destiny | 1 | - | none | 17916 | Win Warplot PvP matches |
| 9516 Bobbing for Bob | 1 | - | creature 60237 | 18174 | Complete the Gourd Bobbing Challenge |
| 9622 Heading Them Off | 1 | - | none | 18426 | Win a match in the Daggerstone Pass battleground |
| 9624 It's the Bomb | 1 | - | none | 18428 | Bomb the enemy reactor in the Daggerstone Pass battleground |
| 9625 Dropping a Bombshell | 1 | - | none | 18429 | Bomb the enemy reactor 6 times in the Daggerstone Pass battleground |
| 9626 Smart Bomber | 1 | - | none | 18430 | Bomb the enemy reactor 10 times in the Daggerstone Pass battleground |
| 10636 B-Roll Footage | 3 | Housing | creature 75957 | 21525 | Complete Challenges on housing plots |
| 10637 B-Roll Footage | 3 | Housing | creature 75957 | 21526 | Complete Challenges on housing plots |

**`reputation`** (1 objective). Proposal: Read the faction from the text ("the Bloodied") into the reputation objective rule; level 50 imbuement content.

| Quest | Level | Zone | How it is had | Objective | Text |
|---|---:|---|---|---:|---|
| 10597 Best of the Bloodied | 1 | - | none | 21473 | Become Beloved with the Bloodied reputation |

**`follow_up`** (5 objectives). Proposal: Holiday rows (the Winterfest SuperMall) or steps after ones nothing completes (Frontal Siege, Combat Training): leave, or a per-quest stand-in if the owner wants the holiday served.

| Quest | Level | Zone | How it is had | Objective | Text |
|---|---:|---|---|---:|---|
| 3132 Frontal Siege | 13 | - | none | 4100 | Rally all squads to your position |
| 3132 Frontal Siege | 13 | - | none | 4101 | Use the Stasis Field ability |
| 9829 To the Lofty Outlet | 10 | - | creature 68648 | 18799 | See all there is to see at Protostar's SuperMall-in-the-Sky for Protostar's Gala |
| 9830 To the Lofty Outlet | 10 | - | creature 68652 | 18801 | See all there is to see at Protostar's SuperMall-in-the-Sky for Protostar's Gala |
| 9879 Combat Training | 6 | - | creature 69322 | 18870 | Complete Combat Training |

**`sole_step`** (13 objectives). Proposal: No giver (3156, 7543), holiday gift components started by an item, or a five-player housing watch party: leave.

| Quest | Level | Zone | How it is had | Objective | Text |
|---|---:|---|---|---:|---|
| 3156 Unlocking Eldan Secrets | 8 | - | none | 4105 | Solve the puzzle to unlock the Eldan device |
| 7543 Delayed Phase Change | 1 | - | none | 13671 | Board a taxi |
| 9793 Need Batteries | 1 | - | item | 18769 | Get some batteries for your Robot! |
| 9820 Need Remote Control | 1 | - | item | 18790 | Get a remote control for your speeder! |
| 9821 Need Cell Phone Plan | 1 | - | item | 18791 | Get a phone plan for your cell phone! |
| 9822 Need Component D | 1 | - | item | 18792 | Get Component D for your Gift D! |
| 9823 Need Component E | 1 | - | item | 18793 | Get Component E for your Gift E! |
| 9824 Need Component F | 1 | - | item | 18794 | Get Component F for your Gift F! |
| 9825 Need Component F | 1 | - | item | 18795 | Get Component G for your Gift G! |
| 9826 Need Component H | 1 | - | item | 18796 | Get Component H for your Gift H! |
| 9827 Need Component I | 1 | - | item | 18797 | Get Component I for your Gift I! |
| 10638 Watch Party | 3 | - | creature 75959 | 21527 | Gather 4 others around the $(creature=75915) and tune in. |
| 10639 Watch Party | 3 | - | creature 75959 | 21528 | Gather 4 others around the $(creature=75915) and tune in. |

**`other`** (3 objectives). Proposal: Script-driven steps: squad orders in Frontal Siege (no giver); Combat Training, whose giver M.A.C. 69322 ("CTR6") has no spawn. Needs retail evidence; nobody can take either quest now.

| Quest | Level | Zone | How it is had | Objective | Text |
|---|---:|---|---|---:|---|
| 3132 Frontal Siege | 13 | - | none | 4102 | Wait for the squads to arrive |
| 3132 Frontal Siege | 13 | - | none | 4099 | Order the Blue Squad to move |
| 9879 Combat Training | 6 | - | creature 69322 | 18872 | Head to the combat training room |

Levelling-scope objectives with no completing event, one by one:

| Quest | Level | Objective | Class | Text |
|---|---:|---:|---|---|
| 5417  | 6 | 7952 | `untitled` | (no text) |
| 6641 A Narrow Escape | 13 | 11557 | `other_quest_group` | Escape the <text Link="Location:23448">Diluvian Depths</text> |
| 9442 An Ancient Test | 1 | 18048 | `complete_quest` | Complete the By Eldan Design quest in the <text Link="Location:45097">Forgotten Arena</tex |

<!-- type5-audit:end -->
