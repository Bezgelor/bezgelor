<!-- Generated from apps/bezgelor_world/priv/release_notes.json by tools/release_notes.py. Do not edit by hand. -->

# Release notes

What changed in Bezgelor and in the Field Kit add-on, release by release, newest first. The Field
Kit's News tab and the `/c news` command in the game show the latest of these. Dates are in UTC.

## 2027-01-02: 1.2.14: Worth the Fight! World boss rewards for healers, class gear in veteran dungeons and sharper combat warnings

> 🔧 **Hotfix 1.2.14.1** (2027-01-02)
>
> - Fixed a crash that disconnected everyone in a zone when a player answered or cancelled a prompt while a holdout was under way in the same zone. (Reported by players)

### ✨ New Features

**World bosses**

- World boss fighters and their healers earn the gold medal. From level 47, one eligible character per account also gets a bag of class gear and runes. It comes by mail if your bags are full or you are away when the boss falls.
- The bags of Gargantua, Scorchwing, and Renhakul start at level 50. Sulak has no bag and gives the same rewards directly, also from level 50. World bosses no longer drop loot themselves.
- The reward for a world boss goes to one character of each account. The medal belongs to every character who took part.

**Dungeons**

- Each boss of a Veteran dungeon now gives each player who took part in the fight one of that dungeon's own items for their class, at item level 80. (Community contribution)

**Runes**

- You can now choose a rune slot's element, or recover a rune, with service tokens.

**Paths**

- The Explorer ability Translocate Beacon now works. The first use saves the place you stand at, the second takes you back to it, also from another continent. The farther the way, the longer the cooldown.
- The Scientist ability Summon Group now asks group members on the same continent whether they want to teleport to you. Nobody is moved out of a fight. If nobody comes, its cooldown drops to one minute.
- The Settler Expansion window now shows your own Economy, Security, and Quality of Life bars. A build for a bar that is already full says that it adds nothing.
- Settlers in the Grimvault can now build the Pell that lends you Life Drain.
- Settlers in the Grimvault can now build the Bomber Probe Dispenser. Use it, and you can call a probe bomber for three minutes.

**Story**

- The world story "Power by Proxy" can now be played from start to end, by Exiles and by the Dominion. "The Lone Guardian", which follows it, isn't available yet.
- The story of the Phagelabs in the Western Grimvault can now be played to its end. The lanterns, vents, panels, and capsules are there, and pads and lifts lead through all levels. (Reported by players)

**Challenges**

- The challenge "Poppin' Pustules" can be played: Parasitic Pustules grow in the first two levels of the Phagelabs, and a popped one blinds whoever stays beside it. (Reported by players)
- The challenge "Dancing with Data" in Celestion has its game: mine thirty data nodes in a row at the Datapad Interface, not just stand there. It opens once "Data Mining" is done. (Reported by players, community contribution)

**Public events**

- Six public events can now be won from start to end: A Ravenous Rescue, Bloodfire Blood Ritual, Tempest Refuge Invasion, Battle For Sterling Lake, The Iceblood Coven, and Marauders have Landed!

**Server**

- Before a planned restart, everyone online is told how many minutes are left, on screen and in chat, and again as the time runs down. If it is called off, you are told that too. (Reported by players)

**Server requirements**

- Server owners, before starting 1.2.14, extract ItemRandomStat, ResourceConversion and ResourceConversionGroup from your client. These tables supply secondary stats on dropped gear and let players use Convert.

### ⬆️ Improvements

**World bosses**

- Fighting the helpers a world boss calls, or healing someone who does, now counts as taking part in the kill. Scorchwing's bag can also hold the pieces recorded for her in the original game.
- After a lost fight, a world boss walks home and can be fought again at once. Only the fight that defeats it counts for its rewards.

**Groups**

- Kills give you no experience when a group member who fights along is 10 or more levels above you. Mentors and players scaled down to a dungeon's level count at their lowered level. Quest credit and loot are unchanged.
- In a new group, gray and white items now go to the members in turn. An item that is another member's turn shows no loot prompt until it is free.
- In a group, loot goes straight to you when you are the only member near the corpse. Before, a Need or Greed window came up with nobody to roll against. (Reported by players)

**Public events**

- Open-world public events now pay money, experience, and gear for a level at most four above the event's own.

**Difficulty**

- In dungeons, adventures, expeditions, raids and world boss fights, some enemies now have more health or hit harder. (Dungeon and raid damage contributions by Fuzznip)
- Some creatures in the open world never got the harder hits that others of their level have had. Now they do, from level 6 on. (Community contribution)
- Because bosses now have their original health, some fights last longer: Experiment X-89's floor, Avatus' color rooms, the platforms of the Maelstrom Authority, and the waves in the Squirgnasium.

**Dungeons**

- If you die in a dungeon, you now wake at the entrance or at a boss your group has defeated, whichever is nearer.
- The bar at the top of a dungeon now shows your group's medal points as you earn them. (Community contribution)

**Adventures**

- Crimelords of Whitevale is no longer in the group finder until the adventure can be played to its end. The entrance in Wilderrun still works.
- War of the Wilds: using an Ancient Shrine now shows a bar with its two upgrades, so you can pick which soldiers your Skeech get. (Reported by players)

**Challenges**

- A challenge now starts by itself only until you have finished, failed, or abandoned it once. After that, start it from the challenge log or from whoever or whatever offers it.
- A zone's challenge reward track now starts over when you have claimed all its rewards. A track you finished before starts over the next time you enter the world. (Reported by players)
- "Get Off My Ship!" has new goals for its three medals. Stronger enemies count for more, and gold takes about a dozen of them. (Reported by players)

**Quests**

- In the open world and in the Ruins of Kel Voreth, a quest object one of your group has just used no longer makes the rest of the group wait. Each of you can use it for your own quest.
- In "A Rose Forgotten", `/c why` now names the journal your current step asks for and how far away it is.
- "Breaching the Core", "With Great Power", and "Journey into OMNICore-1" are not offered for now. If you have one, you keep it. (Reported by players)
- Following the Elder Voices cannot be finished yet, so it can no longer be taken. If you already have it, you can abandon it. (Reported by players)

**Crafting**

- Crafting now also uses materials and power cores from your bank.
- If materials are gone by the time a craft completes, the chat says so and that nothing was taken.

**Runes**

- You can now put the same plain rune into one item more than once. A set rune still goes in once per item.

**Characters**

- Character names can now have up to 29 letters, not counting the space between the first and last name. (Community contribution)
- New Veteran characters now start with Protostar's Revolutionary Rucksack 1.
- The event history of your character now keeps the medal that was given at the end of an expedition, dungeon, or adventure. Runs from before this update stay as they were.

**Guilds**

- Every member online now reads who joined the guild.

**PvP vendors**

- The PvP quartermasters' shops are now sorted into groups. (Reported by players)

**Combat**

- Multi-kill calls come at 2, 3, 5, 8, 12, 16, and 20 kills in a row, and you have seven seconds for the next kill, not five. After 20, a Godly Kill is called again at most every seven seconds. (Community contribution)
- Most abilities are now refused during a combat sprint. Some movement abilities, such as Leap and Gate, still work. (Reported by players, community contribution)
- Square areas of Medic abilities are half as wide and long, so heals like Flash reach half as far. Lines of all classes are half as wide and hit all they touch. Most enemies' shrink too. (Reported by players, community contribution)
- For now, repeated applications of enemy effects such as Spores and Acid Etched keep the strength of one application.

**Security**

- If you use two-factor authentication, you may need to sign in to the website again after this update.
- Turning on two-factor authentication now asks for your current password as well as a code.
- When you turn on two-factor authentication, every other browser signed in to your account on the website is signed out. The browser you are using stays signed in.
- After a password change, website pages still open in other browsers are signed out at once.
- You can now use a backup code to turn off two-factor authentication.
- Your browser no longer keeps a copy of the website page with your backup codes.
- Closing your account now asks for your current password as well as your email address, and for a code if you use two-factor authentication.
- The server's logs now leave out more private form fields.
- Staff members can change another staff account only if they hold every permission that account holds.

**Guides**

- The Linux guide now says what to do when the login screen and the world are mostly black: start the game with Direct3D 9. (Reported by players)
- The guide to differences from the original game now counts spells and auras under Combat and classes. Target the Firewalker Captain and type /c progress to see that we estimated his position.
- The community reference now lists more quest, raid and spell rules.

**Server**

- The server now ends lost connections more cleanly.
- Reports the game sends after a crash are now received faster, and the server clears out old ones by itself.

**Server owners**

- The server's log now names a missing game table, the player behind a friend, chat, or trade request, a path reward that could not be mailed, and more about why a connection was ended.

### 🔧 Fixes

**Chat and social**

- Links in chat now also work in party chat, and after an emoji in any chat. (Reported by players)
- Items from veteran instances now show their own level when you link them in chat.
- Crafted and runed items linked in chat, and those in a vendor's buyback list, now show their stats and runes. (Reported by players)
- Account friends without a nickname now show the name of their highest-level character instead of "Account" and a number. A new nickname can't be another player's character name. (Reported by players)
- Reporting a player with "ignore this player" ticked now puts them on your ignore list. Before, the chat said so, but nothing happened. (Reported by players)

**Guilds**

- Guild perks that don't work yet can no longer be bought or activated, and no influence is spent. Bank tabs can be bought as before.
- Guild leaders and ranks without a limit can repair from the guild bank and withdraw money from it again. Before, their buttons stayed off.
- Guild members now wear the guild's holomark on back and shoulders. To hide it or choose near or far, open the character window and press Change Titles. (Reported by players)

**Characters**

- Inspecting another player now shows their assault and support power and their other attributes.
- Inspecting a player a second time now shows what has changed since, and the server answers for friendly players only.
- The tooltip of another player now shows the icon of their path. Before, the box was empty. (Reported by players)
- The action bar now shows the gadget you have equipped.
- The Zones tab of your character's page now counts completed challenges toward zone completion. (Reported by players)
- Unstuck now works for characters with an ability or AMP that prevents death, such as Last Stand. (Reported by players, community contribution)

**Achievements**

- The "Quest Finder" achievements now show how many quests you have done.
- The achievements for greeting the famous characters of Thayd and Illium, such as Waving at Walker, now count your emote.
- The achievements for collecting OmniBits and essences now count what your account has.

**Security**

- The limit on failed game logins works more reliably.
- A game login to an account without a password now gets a “wrong password” response.
- On the page that shows your two-factor backup codes, "Copy Codes" now copies the codes and "Download" saves them to a file. Before, neither button did anything. (Community contribution)

**Sign-in**

- Entering the world with a second character of your account now signs the first one out. If your connection drops while the world is loading, you can log back in with the same character right away.
- If the place your character was in doesn't answer, signing in now stops after a while with a message, and you can play your other characters in the meantime.
- Game login now also works where Erlang comes without the RC4 cipher, as on Windows. (Community contribution)

**Linux**

- On Linux, the game's texts show in the client's own font again. Run the installer once more to get the new launcher. (Reported by players)

**Server**

- Fixed a problem that could disconnect everyone in a zone.
- When the server's database does not answer for a moment, looting, recalling, summoning a pet, or using an item no longer disconnects everyone in the zone. The game asks you to try again instead. (Community contribution)
- The game no longer freezes for a moment when you come near the Damaged Skywatch Battlebot southeast of Thermock Hold in Whitevale. (Community contribution)
- The short freeze when a public event begins in a zone is now gone or much shorter.
- While you change maps, the server no longer sends you movements of players and mounts on the map you left.

**Server owners**

- The web API's list of zones no longer fails when a zone ends while the list is made. (Community contribution)
- After an update, or a step back to an older version, the server now always reads the game data of the version that runs. (Community contribution)
- "Skip tutorial" in the admin pages now also gives Protostar's Revolutionary Rucksack 1 to a character who has none.

**Gear**

- Dropped gear now has its secondary stats, such as critical hit, strikethrough, and multi-hit. Gear you already own has them too, and each item keeps the stats it got. (Reported by players)
- Weapons and armor now give the full Assault and Support Rating shown on their tooltip, instead of 1% less. (Community contribution)
- Effects of runes, gear, and potions that grow with each stack now do so. The damage of the Warrior's Brawler runes adds up as well. (Community contribution)

**Runes**

- Adding, rerolling, and recovering rune slots now costs the price the window shows. That's less than before at low levels and much more at high levels.

**Loot**

- An item you win with a roll after you have left the area now comes by mail. Before, nobody got it.
- Expedition loot now goes by every class an item names, and /c why lists all of them when an item isn't for your class.
- The random dungeon queue now pays level 50 characters the daily 1,000 Violet Essence it shows. Missed rewards since December 18 arrive by mail.

**Items**

- The Personal Banking Terminal now puts up a terminal that opens your bank for 3 minutes. Before, using it did nothing.
- The Personal Runecrafting Station now puts up a station that only you can use, for 3 minutes. Before, using it did nothing.
- Neither station goes up during a fight, on a mount, or in a battleground or arena.
- Betsy's Kite now flies for 26 seconds and then goes, as its spell says. Before, it stayed until you dismissed it.
- A recipe, mount, pet, mount customization, or title you already have is no longer used up when you use a second one. (Reported by players)
- Items that unlock something, such as a recipe, mount, or title, now have no effect if they are no longer in your bags when the cast ends.
- When you use a catalyst that gives you a mount and your bags are full, the mount now comes by mail.

**Bank and trade**

- Taking items out of the bank, putting them in, and using them there needs an open bank.
- The auction house filter for usable items now also finds items that several classes can use.
- Mail from the auction house and the commodity exchange now gives amounts in platinum, gold, silver, and copper instead of one long number. (Reported by players)
- The Convert button now works at the characters who trade items for reputation or other items, such as the Town Mineralogist in Tremor Ridge. (Reported by players)

**Crafting**

- Crafting now counts talents that save materials when you start an item, and if an item can't be started, the chat says why.
- A tradeskill talent that saves the last unit of a material now does so.
- A crafted item now shows the ratings and stats of its power core's level.
- Eight schematics for Expedition and Aggressor prototype armor stayed in your bags after you had learned them. They are now used up when you learn them, like all the others.
- A recipe that can't teach you anything now stays in your bags, and the chat says why.
- Cooking meals of a kind now counts in the Cooking tech tree, for example for Meat Chef. Each craft counts once. Meals from before this update don't count. (Reported by players)
- Using a dye and crafting an item are now each saved in one step.

**Gathering**

- The Flask of the Harvest now gives extra materials from about one in ten harvested nodes, and it no longer ends when you die.
- Pressing F on a node now takes your tool's own gathering time, so a better tool is faster.
- Gathering: a right click and the interact key now ask for the same tool. If a node stops working for you, equip a gathering tool of its tier.
- The Harvesting Multi-Tool now breaks a node at the pace of an Expert tool. Before, its pulses counted as ordinary attacks.
- The Beryl Forest on Farside is less crowded. "Budding" plants no longer stand beside the farming nodes there and in the Northern Wastes, Star-Comm Basin, and the Crimson Badlands. (Reported by players, community contribution)

**Travel**

- On Palaver Point, `/c stuck` now takes you to your faction's starting zone. If you die there, you wake beside the transits that lead back.
- From Palaver Point, a transit now takes you back to Deradune or Algoroc. (Reported by players)
- On Farside, the helmet and the low gravity are now right after /stuck or a recall out of a Bio-Dome.
- The Ikthian Transport Controls in Eastern Ellevar now carry you to the Diluvian Depths and back.
- The Windmill Doors in Galeras now take you up to the top of the windmill and back down.
- The teleporters and tunnels into Exo-Lab Z42, Decrepit Exo-Lab Y23, the XT-9 Element Augment Complex, the Arachnotorium, and Cragroach Cavern now carry you in and out, so the quests inside can be reached. (Reported by players)
- In Exo-Lab A37, the teleporter into the Main Augmentation Area now puts you on top of the pad, no longer inside it. (Reported by players)
- In the Outer Core Chamber, a teleporter now takes you out of the pit under Floor 2.
- The bunker of Junction Snowshadow in Whitevale now has a door out at its front, also for players who come back after the story. (Reported by players)
- The teleporters of the Corrupted Installation work again.
- The holes in the Bloodfire Savannah lead into the Lost Caverns, and the exits there lead back up.
- In The Elder Vault, the teleportation panel in the room above the platform now works, so you can no longer be locked in there. (Reported by players)

**Open world**

- Pressing F again while you use an object no longer starts the use over.
- Many characters and objects now stand on the ground and face the right way.
- In the museums of Thayd and Illium, every relic you hand in now takes the place of its empty pedestal at once, and the relics face the right way.
- The guards and people in the camps on Farside now belong to the side that holds the camp. (Reported by players, community contribution)
- Vitara's Blooms, the gas clouds of Everstar Grove, and the Eldan security beams now stay in sight when you hit them. (Community contribution)
- Three people in Algoroc, Levian Bay, and the Grimvault no longer walk into a copy of themselves, and the avalanches at Raging Rapids in Malgrave run down and are gone.
- The walks of idle creatures and the Holo-Crypts in the camps on Farside now fit the creatures that stand there.
- In Ellevar, Algoroc, Celestion, Blighthaven, and the Defile, the effect of a building going up no longer plays without end at six places where nothing is built.
- The Aurin War Council in Everstar Grove stands on the ground.
- Game Hunter Joresh in Deradune is no longer seen twice at the end of his walk. (Reported by players)
- The Witherdust Creepers now stand in packs of four. They stood two or three times in the same spot. (Reported by players)
- The Lowborn Citizens in the quest "Quarantine" and the Captured Operatives in the Soldier mission "RESCUE OP: Black Hood Operatives" no longer stand inside each other. (Reported by players)
- A few characters no longer appear or speak twice, such as Captain Milo and Supervisor Lola before their expeditions.
- A few wandering creatures that start fights now keep farther away from quest givers.
- In Augment Facility X426, one Caretaker now stands at each place where you hand in a quest, not several. In "De-Probing Time", Field Medic Lutton no longer stands inside a construction site.
- The hoverboard ramp at Falkrin Dam now throws you up onto the dam. (Reported by players)
- In the Northern Wilds, the drop pods at the Landing Site no longer leave an unseen obstacle behind when they are gone. An unseen obstacle on Crimson Isle is gone too. (Reported by players)

**Creatures**

- Creatures, people, and ships on patrol now follow the curves and the pace of their original routes. Before, some cut straight across the map.
- Ultraform flyers and the Ikthian Abductor Ships that can't be selected can no longer be attacked.
- Guards and other creatures with very high health no longer look slightly hurt when nobody has touched them. (Reported by players)
- Flying enemies that start high above you now come all the way down to fight, instead of turning back on the way.

**Hazards**

- The dust devils of Malgrave and the Forgotten Arena throw you up when you walk in.
- In Levian Bay, Liquefy now stops burning you once you leave the burning ground.

**Events**

- When you leave an instance or a zone during an event, the event no longer stays on your tracker.
- In the event "Zombie Invasion" in Whitevale, every kind of squirg now counts.
- In the event "The Last Resistance" on Crimson Isle, the eight Megatech Mercs now come in two groups of four instead of all at once.

**World bosses**

- A world boss's group-wide attacks no longer hit players who are far from the fight or flying past on a taxi.
- Zoetic's Raging Storms can now be interrupted by a group while he casts it.

**Paths**

- Path abilities now have the tier your path level gives.
- Rewards of a path level now come by mail when your bags are full.
- Titles of path levels you have reached but never received are now given to you when you enter the world.
- Things that players put up for everyone, such as a Settler's campfire, a Scientist's elixirs, and a Soldier's rations, can now be used by both factions.
- The missions Searching For Scrap, Transistor Tampering, Transistor Tamperin', and Frazzling Chase in Southern Grimvault can now be finished.

**Explorer**

- In the Explorer mission "SURVEILLANCE: Barkblight Nests", Growth Energy now grows leaves up to the lookout. They stay while you climb.
- Explorers can now reach the Rotted Depths under the two Command Centers in Southern Grimvault and finish the missions there.
- Explorers: each Trailblazing flag you run through now adds one step of speed, up to five, as its tooltip says. (Reported by players)
- Explorers: each Cloudblazing marker you run through now adds to your speed and jump height, up to five times, as its tooltip says. (Reported by players)
- Touching a second Skyblazing marker renews the jump buff instead of ending it. (Community contribution)
- The Lopp in the Explorer mission that has you follow it no longer vanishes partway along its route. (Reported by players)

**Scientist**

- The Scientist missions "DATACUBE DECRYPTION" can now be finished in Whitevale, Farside, Blighthaven, and the Southern Grimvault.
- "DATACUBE DECRYPTION" missions now also count the datacubes you read earlier or on another path.
- A Scientist's scan now works on the scanned creature. Before, some scans worked on the Scientist: after scanning a Timber Raven you could no longer fight, and some Eldan constructs cost you your shield. (Reported by players)
- Scientists: units you can scan are now marked while your scanbot is put away, too. (Reported by players)

**Settler**

- Settler projects can now be finished, also by one Settler alone. Their progress bar moves, and spare parts stay with you when the project is already done.
- A Settler's public safety mission now also counts quests you finished before you took it.
- Platforms built by Settlers now carry players.
- Settler projects that need extra resources now place them on walkable ground near the builder.

**Soldier**

- The Soldier mission "ASSASSINATION: The Munchking" stays on the list all the way down to the Munchking in Tanglemore Den, and killing him completes it. (Reported by players, community contribution)
- The Soldier missions "ASSASSINATION: MAU 9000" and "DEMOLITION: Clearing the Air" can be finished now.
- Seven SWAT missions for Soldiers can now be finished with their own tool: both named "Air Superiority", "Lightning Strike", "Chain Lightning", "Field Zapper 2000", "Emberwood Extinguisher", and "Stimulus Pack-Age!". (Reported by players)
- The Soldier mission "SWAT: Eyes and Ears Everywhere" in Illium can be finished: its button throws the WE-75 Mark II, and each Discontented Soldier it marks counts. (Reported by players, community contribution)
- The Spider Scorcher in Auroria and the Flamethrower in Deradune now burn the enemies of their Soldier missions. (Reported by players)

**Instances**

- Clearing Stormtalon's Lair, Skullcano, the Sanctuary of the Swordmaiden, or Protogames Academy in time now gives your group the timer bonus towards its medal. (Community contribution)
- In expeditions and dungeons, a boss you defeat ahead of time now counts once the group reaches that step.
- A boss that grew stronger during a fight, for example by its enrage, has its normal strength again when you try the next time.
- Helpers that a boss calls now follow you as far as the boss does, such as the Gusts of Aethros in Stormtalon's Lair.
- Players whose level an instance raises to 50 now have the full Assault and Support Rating of level 50 gear.

**Raids**

- Initialization Core Y-83 can be finished again after a wipe in which one of the three Operants had already fallen.
- In the Genetic Archives, Experiment X-89's Repugnant Spew no longer hits the player thrown by a Strain Bomb.
- In the Datascape's Volatility Lattice, Obliterate now strikes only players inside its red area. Standing at a Logic Wall or behind Avatus saves you.
- In the Datascape, the Frostbringer Warlock's Exploding Ice is now drawn on the ground for five seconds before it hits.
- In the Datascape, Visceralus' Blinding Light now strikes only players inside its red area.
- In the Datascape, Pyrobane now stays in the fight when he calls his Inferno Wave alongside Visceralus. The wave crosses the room, with a gap in the middle to stand in.
- In the Datascape, a player frozen by Ice is now held by a block of ice that the group can break.
- In the Datascape, Aileron now keeps his place during Supercell. In the Genetic Archives, the Phageborn Colossus no longer vanishes at the start of his fight.
- In the Datascape, Gloomclaw's Blinding Fear now stays where he threw it and ends after five seconds.
- Some attacks in the Datascape that struck without a fair warning or left no way out are gone for now. They come back once they work as they should.

**Redmoon Terror (closed)**

- Bosses, minibosses and their helpers now use health calculated from the game’s creature data. Their damage is no longer scaled down.
- In the fight against Laveka the Dark-Hearted, the Risen Titan's Necrotic Breath no longer hits twice, and Soulfire no longer spreads to nearby players the moment it hits.
- Laveka's Dark Fireball now hits.
- Star-Eater holds his direction until his Flamethrower ends, so stepping out of it works.
- Star-Eater's Chaos Orbs now leave without hurting anyone, and he no longer casts Chaos Nova. Both come back once the orbs can be destroyed.
- The Robomination's new arms now come only when both of the last ones are down.
- The cores of the Redmoon Engineers now heal more slowly, to fit their original health.
- A Redmoon Engineer whose partner fell in an earlier try is supercharged from the start.
- A World Ender in the Starmap fight now flies more slowly, which gives the raid time to defeat it.
- The Navigation Core can now be used, so the Starmap fight can begin.
- Star-Eater and Alpha Cassus now also count when they are defeated before their step is open.

**Dungeons**

- On veteran in Skullcano, the burst of a Colossal Mushroom now hits with its veteran strength.
- Stew-Shaman Tugga in Skullcano no longer disappears in the middle of the fight when it eats a piece of meat. Four other enemies had the same fault. (Reported by players)
- In normal Skullcano, one touch of Mordechai's lasers no longer kills a player at full health.
- In Kel Voreth, an interrupted Volcanic Strike leaves no Fissure, and a Sphere of Primal Fire can be caught.
- In the Sanctuary of the Swordmaiden, Hammerfist Moldjaw's Mighty Leap is now three leaps, not nine.
- In the Sanctuary of the Swordmaiden, a relic you use before its step is open now stays where it is. Before, it vanished without counting.
- In normal Stormtalon's Lair, we changed how wisps target players with Jolt and how Lightning Rod places its ring. We still need to check both changes in play.
- In Protogames Academy, the server skips shield effects that grant no interrupt armor when it looks up a shield’s strength.
- Protogames Academy: on normal difficulty, Super-Invulnotron's first two Botherbots arrive when his health drops to 90%, not 10 seconds into the fight. (Community contribution)
- In the Protogames Academy, a Flame Wave now burns whoever stands still in its way. On veteran, Invulnotron's Disintegrate stays where the marked player stood, and Gromka's Demon's Step leaves a fire until the next one.
- In the Ultimate Protogames, another player can now end Slimy Feast's Loftite Lift by stepping under you.
- On the H.M.S. Phineas, a marauder goes overboard after as much damage as before, although it now has its original health.

**Adventures**

- The entrance of Riot in the Void in Illium now says that this adventure is not available yet.
- The introduction of the Hycrest Insurrection no longer pays a reward of its own. The stages after it pay as before.
- On veteran, 16 enemies in the Siege of Tempest Refuge, the Malgrave Trail and War of the Wilds now also use the attacks they have only there, such as Bomb Threat and Rending Wave. These fights are harder than before. (Reported by players)
- On veteran in the same three adventures, helpers that an enemy calls, such as Vortec's turret and bots, are now level 50 like their master. They were as weak as on normal. (Reported by players)
- Vortec and Dax in the Siege of Tempest Refuge, and Masterson, Sarabella, Mekka and Lectro in War of the Wilds, now have at most two of each kind of helper at a time. (Reported by players)
- On veteran in War of the Wilds, helpers called by the Dominion champions no longer count toward guild influence. Those of the Exile champions never did. (Reported by players)
- War of the Wilds: the first steps now lead through the cave and out of it, the control points stand on the ground where they once were, and both armies walk along the paths of the valley. (Reported by players)
- War of the Wilds: the Giant Moodie Totem, the Samu-Samu Chieftain, and the shrine bosses can no longer be fought before the war begins. (Reported by players)
- In War of the Wilds, a group with members of both factions can now fight the enemy champions together.
- In the Siege of Tempest Refuge, an Esper now has one projection at a time, with the Esper's own health. Before, there were three weak ones.
- In the Malgrave Trail, the hostages at Nelly's Fill-'Em-Up can be freed, and the fire in your camp is put out with the Fire Extinguisher that stands there.
- In the Malgrave Trail, the step "Place Defenses" at Clunk's Scrap-O-Teria now asks for 6 turrets and mines instead of 8.
- In The Malgrave Trail, groups can finish Area 77 and Brokenhorn Valley, the lost caravan member can be found, and Medical Grenades cure the caravan's sick.
- Some things you use in adventures now count: the stolen crates and bot parts in Crimelords of Whitevale, and the turret crates and mines at Clunk's Scrap-O-Teria in the Malgrave Trail. Before, they vanished without counting.
- In the Bay of Betrayal, Technopathy stands beside the objective on the tracker, and the Trial of Cunning can be passed. Players who die or join late in Sublevel Theta, the Elder Vault, or Security Hub Sigma start where that part begins.
- In the Bay of Betrayal, the strips of Sublevel Theta no longer destroy the thumpers. Before, a destroyed thumper left its strips burning for good.
- In the Bay of Betrayal, a rival team you miss no longer makes the whole run fail, and the long moves of the group now show the loading screen.

**Expeditions**

- The daily quests Prime Outpost M-13 and Prime Rage Logic can now be taken, and finishing the expedition on Prime difficulty completes them. (Reported by players)
- In Fragment Zero, the ship and its ladder wait beside your arrival, walking over a Xenobite Egg smashes it, and the veteran version has enough Skeech for its kill count.
- In Fragment Zero, four enemies, such as the K-486 "Striker", now use the attacks of their own level. On veteran, the X-825 "Exploder" now has its own attacks and explodes.
- In Fragment Zero, a group that runs ahead or passes an airlock one by one no longer gets stuck on a step, and Xenobite Eggs smashed early count.
- In the Infestation expedition, the creatures of the Cargo Bay, the Cargo Dock, and the Blue Sparrow's vents now take the stairs when they chase you, instead of running through decks and walls. (Community contribution)
- In the Infestation expedition, the Cyclopean Parasite stays in the fight while it is in the ground. Before, it could come back with full health when a lone player fought its Spawnlings far away.
- In the Infestation, players who join late or come back now also get Administering Medicine for the sick crew.
- In Evil from the Ether and Rage Logic, crew logs, generators, and thrusters now count once for the whole group, and then nobody can use them again.
- In The Gauntlet, The Handler and his pets attack whoever is in the room as their step begins. Before, they stood by until someone attacked them, and a group could walk past and leave the step unfinished.
- In the veteran Gauntlet, defeating the Darkspur Enforcer, Commando, and Heavy who attack the contestants counts, so the gold medal can be reached.
- Golden Skulls in The Gauntlet are collected by jumping into them, and Terramaws in Deep Space Exploration are hit with the Coolant Missile beside the objective.
- In The Gauntlet, the three Door Locks of the electrified room now are in the Generator Room and beside the gate, no longer in the middle of the arena.
- In Deep Space Exploration, the second circle of Water Spout now comes for a player, not for the boss.

**Housing**

- The rested experience buffs of your housing decor (Comfort, Lighting, Aroma, Ambience, and Pride) now work on your whole plot, not only inside the house, and appear as soon as you place the decor. (Community contribution)

**Mounts**

- A side flair for a ground mount can now be worn on both sides as soon as you unlock it. (Reported by players)
- Surviving a fall no longer knocks you off your mount. (Reported by players)

**Vehicles**

- The Thermock Hoverbikes and the hoverbike outside Woodhaven take you on their ride when you say yes. A player who dies during a taxi or vehicle ride is set down at its end for everyone. (Reported by players, community contribution)
- If you log out on a vehicle, you come back where you got on. A vehicle you steer yourself lets you off where you drove it. If something moves you elsewhere during a ride, the ride ends there.
- Vehicles you try out in the world now set you down where you got on. The Snowtron in Illium's Luminous Gardens no longer leaves you in the well. (Reported by players)

**Combat**

- Damage over time now starts the fight when it lands.
- A creature you stun or knock down from behind now keeps its back to you until it is free. Before, it turned around at once.
- A creature whose attack is cut short now goes on fighting. Before, it could stand still without striking or following you.
- Smaller repairs inside the server: creatures at peace no longer start and end a fight when another creature's attack brushes them.
- Creatures that charge or rush now run the distance in the time the ability takes, instead of appearing at the end of it. (Reported by players)
- Extra effects of creatures' abilities that have a chance to happen, such as some snares and bleeds, now happen at that chance instead of every time. (Reported by players)
- A creature that gives up a fight without having moved now loses your debuffs and damage over time, instead of being pulled back into combat by every tick. (Community contribution)
- Abilities and the default attack now share one global cooldown, so using both no longer casts builders too fast. (Community contribution)
- The default attack uses the damage, bonuses, and pace of your chosen tier. It ends stealth, uses Spell Surge and its Spell Power, and no longer fires two Flak Cannon volleys at once. (Community contribution)
- The hit that opens a fight now counts: a Warrior's second Tier 4 Smackdown resets Savage Strike and Tremor, and a Medic keeps the Actuator refund of Tier 4 Fissure and the first Power Charge of Discharge. (Community contribution)
- Heals based on damage, such as Nano Virus, now count hits to shields and absorb. A Multi-Hit’s heal has its own number. The Energy Siphon rune restores your shield instead of your health. (Community contribution)
- Telekinetic Storm, Holy Roller, Locked and Loaded, Antigen Isolation, Indomitable, Fortitude, Recklessness, Overwhelming Presence, Tier 8 Arcane Missiles, Devastator Probes, Mortar Strike and Miasma stack. (Community contribution)
- The dash that gets you up from a knockdown now counts as a CC Break. It sets off the AMPs Bust Out, Quick Dodge, Breakaway, and Bust and Move. (Community contribution)
- Blind now works: attacks by a Blinded player or creature are deflected more often, by the amount the ability's tooltip names, such as 20% for Tier 8 Incapacitate, until the Blind ends. (Community contribution)

**Party and PvP abilities**

- Party abilities now affect only you and your group, or your team in battlegrounds and arenas. These include Protection Probes, Extricate, Reverie, Bloodthirst, Void Pact, Sentinel, and Power Link. (Community contribution)
- Engineer bots, the Esper's Geist, and other class pets now attack your opponent in duels and PvP matches. The Stop command holds the bots off until your next order or until your opponent strikes you. (Community contribution)
- Mirage, Rejuvenator and Safe Fall now recognize party members even after players change worlds.

**Targeting**

- The Esper's Warden and the Spellslinger's Astral Infusion no longer depend on the target you have selected.
- A cone-shaped ability no longer hits or misses a target standing exactly at its starting point depending on which way the caster faces. (Community contribution)
- Explosive Ammo, Crush, Mirage, and other abilities that hit a target and several units near it now reach their full number of nearby units. The target itself no longer takes one of those places. (Community contribution)

**Combat feedback**

- Battle music can now play when you join a fight that is already under way, if the enemy targeting you is at least two levels above you. (Reported by players, community contribution)
- The server now tells the game in the right way when a stun or another hold on you is ended early, so that you can move again at once.
- A shot that misses you because you stepped out of its telegraph no longer makes your character flinch. (Reported by players)
- Interrupt armor that players get from abilities and AMPs, such as Solid State or Phase Shift, is now shown on their unit frames. (Reported by players)
- Bolster, Mending Probes, Rejuvenator, and other heals over time now show a green number for each tick. (Reported by players, community contribution)

**Enemy attacks**

- Cone attacks of enemies no longer hit you beside the red or past its end. Attacks that begin away from the enemy, such as Blade-Wind's Electrostatic Pulse, and those of very large enemies did this most.
- Some enemies now come a little closer to you before they attack, so that you stand inside the cone they strike with. Step out of the red and the attack misses you.
- Some attacks in dungeons, adventures, and raids hit you even when you stood outside everything they had drawn. Now they don't.
- Ice Storm in the Siege of Tempest Refuge, Pound to a Pulp in the Malgrave Trail, and Lacerate in Crimelords of Whitevale now strike everyone in the red every time. Before, some of their strikes missed.
- Creature spells aimed at a player, such as Fire Storm, are drawn and hit where the player stood when the cast began, and stay there for the whole spell. (Community contribution)
- The charge of dawngrazers and similar animals now shows its lane on the ground while they prepare it. (Community contribution)
- When an enemy's attack strikes again after its warning, that second hit now lands inside the circle you see.
- A burning or poisonous field of an enemy now stops hurting you as soon as you step out of it, and it goes when that enemy dies.
- When an enemy's warning circle moves with the player it marks, the hit now comes down where the circle is by then.
- Lateral Slice, used by Blisterbone Raiders, Blisterbone Runts, and Warthide, now hits you once per step. Where two of its squares met, it hit twice.
- Missile Swarm and Exterminate of the Warbots in Rage Logic and the Siege of Tempest Refuge, and Skuttling Barrage in Deep Space Exploration, now show their circles before they hit.
- Jumping now avoids the enemy attacks that are made to be jumped over, such as Seismic Tremor, King Crusher, Pulverize, Pound of Bubbles, Earthquake, Earthshaker, and Superquake.
- When an enemy aims several circles at you, as with Tri-Shot, turning no longer shifts the hits away from the warning circles.
- The warning circles for Derez and Flash Freeze appear where they hit, around the targeted player.
- Some enemy attacks have an extra hit that is meant for certain creatures only. It no longer strikes players.
- Attacks that bosses throw at your place now hit with the boss's own strength and last their full time. Some, such as Rayna's Smoldering and Octog's Ink Bomb, hit nobody before.

**Engineer**

- The bots' stance label now shows the chosen stance while a Scientist's scanbot is out. (Reported by players, community contribution)
- Energy Auger's damage now stays in the lane it was drawn in when you move or turn. (Community contribution)
- Pulse Blast and Mortar Strike hit each foe once, with the strongest part of the area it stands in, instead of once for every part. (Community contribution)
- Bolt Caster at Tier 8: all three bolts get the bonus for 30 to 70 Volatility, or none do, based on your Volatility when you fire. (Community contribution)
- On Assist, Engineer bots attack foes fighting you within 30 meters, your target first. On Stay, they fight only on command. Stop keeps them off current foes until your next order. (Community contribution)
- Target Acquisition and Tier 8 Bio Shell now hit their main target once instead of twice, as in the original game. Both deal noticeably less damage to that target. (Community contribution)
- Target Acquisition's extra damage from Tier 4 now comes only when the shot lands a Multi-Hit, as its tooltip says. It came with every shot, so the ability deals less damage than before. (Community contribution)
- From Tier 4, Diminisherbot now gives you and the bot 5% more maximum health while it is out. (Community contribution)

**Esper**

- Restraint can now be used while your selected target is already held by another Esper's Restraint. (Reported by players)
- Projected Spirit no longer heals allies hidden behind steep rising ground that stops the dash. Allies behind a gentle rise are still healed. (Community contribution)
- Psychic Frenzy grants one Psi Point per blade that hits, however many enemies it strikes. (Community contribution)
- Spectral Form grants its first Psi Point as soon as it is used. (Community contribution)
- Restraint roots its targets once, without letting them go and rooting them again. (Community contribution)
- Mental Overflow gives back one Psi Point per stack, once per finisher. Blade Dance, Reverie, Mending Banner, Telekinetic Storm, and Mental Boon could give more. (Community contribution)
- Concentrated Blade's debuff shows one stack for each blade in flight, and each ends as its blade hits. (Community contribution)
- The Geist now attacks with the strength of its tier, and from Tier 4 the Lifesteal of the Geist and of Spectral Swarm's Phantoms heals you. (Community contribution)
- The Geist now attacks every 2.25 seconds, as its tooltip says. (Community contribution)
- The Esper's Geist now adds threat to its owner at the normal rate for the damage it deals.

**Medic**

- Medic: Field Probes and Nullifier now always lay their field from where you stand, whatever target you have selected, and also without a target. (Community contribution)
- Rejuvenator's healing field now stays where its activator was, turned the way you faced when you placed it, and the activator's circle disappears once it has been used. (Community contribution)
- Annihilation shows its telegraph for the whole channel, and the field and its damage stay where it was cast when the Medic moves. (Community contribution)
- Fissure and Collider now detonate only your own Devastator Probes. (Community contribution)
- Empowering Probes now affects only you and your group, or your team in a battleground or arena. Transfusion and Critical Priority now work with your teammates in battlegrounds and arenas. (Community contribution)
- The closing heal of Tier 8 Rejuvenator on pets and escorts now shows its number once, when it lands, instead of with every pulse. It also counts damage they took after the last pulse. (Community contribution)
- From Tier 4, Field Probes now also damages enemies who are healed by a class ability while affected by the field. (Community contribution)
- Fusion Probe's healing bonus on an ally no longer grows with each of its pulses. (Community contribution)

**Spellslinger**

- Void Slip now takes you out of the world until it ends: creatures, vendors, and quest givers vanish. Creatures can't hit you, and you can't hit them. Players, pets, doors, and objects stay visible. (Reported by players)
- Gate now stuns the enemies in its path when you use it while moving. (Reported by players, community contribution)
- A normal Rapid Fire after a Spell Surged one has its cooldown again, and switching Spell Surge during Rapid Fire or True Shot no longer starts a second chain. (Community contribution)

**Stalker**

- The Stalker's False Retreat now keeps its circle where the leap back will land.
- Follow Up now shows on the Stalker's buff bar while it restores suit power.
- The Stalker's Pounce now leaps to the neutral creature you have selected. (Reported by players)
- Pounce now snares the foe you leap to and foes within 5 m of where you land, and no longer hits neutral bystanders or gathering nodes. (Reported by players, community contribution)
- Analyze Weakness marks from several Stalkers on one target no longer replace each other. (Community contribution)
- Whiplash now hits each foe twice per cast, as its tooltip says, instead of six times. (Community contribution)
- Nano Virus shows its damage and healing numbers on every tick, and the Clone's Precision Strike shows its number. (Community contribution)

**Warrior**

- Generating Kinetic Energy at the maximum now restarts the wait before it drains, and it drains in even steps four times a second. It is lost at death. (Community contribution)
- Leap damages the enemies around the place where you land. With a slower connection it often hit nobody. (Community contribution)

**Challenge rules**

- 37 challenges now start when you use the person or object that offers them.
- The object that starts a challenge, such as the crate of "Supply Run", can now be used again as soon as the cooldown is over. Before, you had to log in again.
- An item from a challenge reward track now keeps its place in your bags when you loot something at the same moment.
- Challenges in caves, such as Tanglemore Terminator and Skug Egg Destroyer, no longer warn that you are leaving the area while you are still in the cave. (Reported by players, community contribution)
- Killing a challenge's creatures while it is on cooldown no longer fills the screen with refusals.
- The challenge "Construct Crusher" in Levian Bay no longer counts the ramps between the rooms of Security Hub Sigma as leaving the area. (Reported by players)
- Knockout Punch and the Reverter now require a target within reach during Breakneck Bouncing and Reverse Engineering.
- In "Last Man Standing" and "Breakneck Bouncing", a Bar Hooligan you beat runs off and returns. "Breakneck Bouncing", "Reverse Engineering", and "Cooling Down" work without their quests. (Reported by players, community contribution)

**Challenges**

- In the challenge "Back to Basic" in Illium, Drill Sergeant Corvia now sends you through the obstacle course one target at a time.
- Skeech Slayer in the Northern Wilds starts and counts when you kill the Skeech of the village outside Coldburrow Cavern. (Reported by players, community contribution)
- Five challenges now have what they count and can be finished: "Roan Tipping", "Splashin' Dash", "Incorruptible", and "Don't Drink the Juice" in both exo-labs.
- The challenges "Holo-Visions" and "Eldan Echoes" now start at the object you use and show their holograms, and "Battlesworn Medallion Collector" now counts the medallions.
- Both factions now have a cannon for "Cannonball" in Blighthaven. Climb in to start the challenge and use Cannon Fire to launch. (Reported by players)
- In the challenge Fruit of the Bloom, the fruit now falls from the trees you shake.
- In the challenge "Egg Smasher" on Crimson Isle, walking over an Arachnid Egg smashes it.
- In the challenge Chompacabra Challenger, the enemies named in the text now count.
- Coming Up Roses in the Growling Forest can be finished: the Roseguard now stands beside the Gleamrose and attacks whoever comes near. (Reported by players)
- In the challenge "Getting into the Flow" in Ellevar, Flow Energy Crystals now hang along the waterfall, and jumping through one counts. (Reported by players)
- The challenge "Bursting Their Bubble" in Thayd's Arborian Gardens now has its vinds. (Reported by players)
- The challenges "Windrunner" and "Windy Climb" now count when you reach the finish. (Reported by players)
- In "Snow's Fall: Snowball Fight", each Lopp child your snowball hits now counts, not each throw. (Reported by players)
- The Arcterra challenges "Skeletal Scourge" and "Brittlebrisk Bruiser" now have their enemies, and the daily quests "Frozen Bones" and "Big Wings, Big Feet" can be taken.
- The Arcterra race "Diabolic Drift Dash" now starts at the Iceblood Soulstone, has its Holorings along the way, and lasts three minutes. The daily quest "Spirited Snowdrift Sprint" can be taken.
- The challenge "Ride the Lightning" in Blighthaven can be finished: the holo-projectors turn you into the Lightning, and Thunder Call counts on the Lightning Rods. (Reported by players)
- In the challenge "Larallen Lake Currents", each current you swim through now counts once and gives a short burst of speed. (Reported by players)
- The challenge "Ride the Updraft" can be finished: use a Mass Inversion Unit, then step into the steam beside it. It lifts you up to the floating embers. (Reported by players)
- In Blackheart Hollow, all five staffs of the challenge "Summoning Lessons" now start it. Before, three of them did nothing.

**Quest log**

- Quests that ask you to finish an adventure now count only once the adventure is won.
- Sharing a quest with a group member who is far away now names that friend, not you. (Reported by players)
- The quest of an item's imbuement, such as "An Earnest Request", leaves your quest log when you take the item off and comes back with its progress when you wear it again. (Reported by players, community contribution)
- If you abandon a quest that comes by a call, such as "Defense Breach", and take it again, its objects are all there again.
- If a quest you already have still shows as a missed call, answering the call now makes the server send you that quest again with its progress.
- A quest that is not offered for now can no longer be shared either, and the chat says so.

**Quest givers**

- M.A.C. ability trainers who take in a quest now appear only to players who can hand it in.
- In "An Unexpected Enemy", the contact now also stands in Thayd and Illium.
- Sergeant Kormak, Judge Kain, and Scientist Sabbatha now stay for the quests only they give. "They're Back!", "DRED Reckoning", "Unwelcome Guests", "Alpha Strike", "High Cliff Research", and one more can always be taken. (Reported by players)
- Quest givers and objects of eight more quests, such as "The Collectors" and "Cuisine Commando", now stand where players of the original game recorded them. (Reported by players)
- "Gathering Support" can now be finished on both sides. The people who take its quests in stand in Thayd and Illium. (Reported by players)
- "A Heart of Stone", "The Core of Stonemore", and "Topple the Colossus" can be started from their item again: Stonefist, Stonemore, Hagus the Colossus, and Traggis the Colossus drop it. (Reported by players)
- The Firewalker Captain who offers Firewalker SOS in Deradune now stands beside the campfire. (Reported by players)

**Quest progress**

- In "A Healing Hand" and "Helping Hand", the wounded recover while you treat them, and the treatment counts only when it is finished. (Reported by players)
- Quest objects you have used now stay in view where the game has a finished look for them, such as the circuits in "Servicing Circuitry". (Reported by players)
- In Blighthaven, the quests "Synthesis" and "Containing the Destruction" can now be finished, and the story goes on after them. (Reported by players)
- "Shades of the Entity" can now be finished: teleporter pads lead through the floors of the Outer Core Chamber to the Inner Core. (Reported by players)
- In "Defense Breach", a Chua tunnel you have destroyed now stays gone, instead of appearing and disappearing. (Reported by players)
- In "Freedom at Snowshadow" in Whitevale, all three prisoners in the cages now have the look and level of the original game. (Community contribution)

**Quest travel**

- In the quest "An Equivar Named Lucy", you now ride Lucy back to Camp Reclamation.
- In "Operations: Lingering Night" in Celestion, the Rusted Vent of the laboratory now lets you out.
- In Truffle Sniffer, Mr. Wiggles now waits for you if you stay behind in the camp, and sets out again if you still need truffles. (Reported by players)
- On the tour of Woodhaven, Rogum now waits for you if you stay behind at the start. The tour counts once you have walked it with him.
- In "Coming Down Hard" in Whitevale, the Experimental Jetpack now carries you to the watchtower, where you get the rocket launcher to use on the rioting inmates. (Reported by players)
- In "Coming Down Hard" in Whitevale, the fall from the watchtower with the jetpack no longer hurts you.
- In "Tear Gas" in Whitevale, the Deadrock Patrol Copter now flies over the prison yard, and you can drop tear gas on the inmates from it. (Reported by players)
- Swapping Troubles: Trader Lukadat's Cargo Lifter carries its eggs, and an egg placed in a Burgaska Nest is there to see and hatches. (Reported by players, community contribution)
- In Priorities (Whitevale), Krag's Hoverbike and Kezzia's Mount set off at once and ride at their original speed, and a vehicle you ride no longer glows as if you could get in. (Reported by players, community contribution)
- In "Unwinding Webs", Myyn Longweed now walks out of the Arachnotorium through the cave. Before, the way out led straight up through the rock.

**Quest encounters**

- Elyona the Mad now heals herself by what her Afflicted Soil takes from you, and her own circles no longer hurt her.
- "Rescuing the Chief Mineralogist" is a fight now: talk to him, hold off five waves of Sandthorne attackers, and he runs to safety. (Reported by players)
- In "Yeti Extermination", the Icemaw Alpha now waits deep inside Icemaw Cavern, not at its entrance. (Reported by players)
- In A Plan For Every Contingency, a rebooted Defiled Protector is now back after 45 seconds.
- In the quest "Last Man Standing", a hooligan another player has punched can now be punched by you too.
- In "Hot on the Icy Trail", the Saboteurs now wait at the third clue.
- In "Not On My Watch", you can no longer hurt the injured you are sent to help.
- In the Combat Training Room, a M.A.C. you have healed now stays healed.
- Primal Extraction: using a Godwood Node now brings the Primal Siphoning Drill and three waves of Torine to defend it against, instead of finishing the defense at once. (Reported by players, community contribution)
- Fights of Passage in Deradune is the whole rite again: sacrifice the warpig on the Bloodfire Altar, then survive Ekor, Galthaz, and Teresh, who come one after the other. (Reported by players, community contribution)
- Flush the Ambush: the Suspicious Bushes move about, a Decloaking Grenade destroys one and stuns the Bonerazer Ambusher inside, and coming too close gets you ambushed. (Reported by players, community contribution)
- In Truffle Sniffer, your combat log now names the Pumera that attack Mr. Wiggles.

**Quest objectives**

- "Every Hellrose Has Its Thorn" and "Seek and Destroy" now count the Hellroses you prune and the supplies you destroy. Standing in the area does not count. (Reported by players)
- In "Rocks Fall, Everyone Dies", destroying a Sandstone now uncovers a crushed Lopp. Recover the body to get the remains. The stone alone does not count. (Reported by players)
- In "Miner Cutoff", look for bomb spots on the drills, fences and machinery at the three drill sites. (Reported by players)
- In "Unstable Accelerite", carrying the crystal now makes you run.
- In "Bomb Threat", a scan that finds nothing now tells you where to look.
- In "Spirits To Tend", using a vessel now lets its spirit out. Most go along with you, some attack. (Reported by players)
- In "Special Delivery" in Whitevale, the supplies now show their name and can be selected. Dominion players pick them up by walking up to them. (Reported by players)
- In "Undermining Operation", the Power Conduits to disable now stand at Station Alpha and Station Beta, and destroying them counts. (Reported by players)
- In "Search and Rescue" in the Southern Grimvault, the first Low-Powered Datachron now lies inside the Ethereal Cavity, where the arrow leads. (Reported by players)
- The Osun Ore Deposits of Exanite Examination and the Kel Ulgar War Drums of Noise Pollution stay in sight while you hit them, and a deposit's ore falls off piece by piece. (Reported by players, community contribution)
- In "Heartbreaker" in Wilderrun, the Heart of Air is collected by jumping into the Primal Air Anomaly at Deepfall Spires, and the anomaly can no longer be attacked. (Reported by players, community contribution)
- In "Edge of Twilight" in Southern Grimvault, a Broken Fuselage lies on each injured soldier; destroy it to free him. The Hungry Cinderskin Slitherer that hunts Zynell Shywalk or Fraric Fruc counts as well. (Community contribution)
- In Elderoot Refuge, the second Elderoot Circuit is there again.

**Quest abilities**

- In "Veggie Launcher" in Ellevar, you now get the launcher, targets to shoot at, and the Prized Kurg Bull, which runs after each veggie until it is back in its pen. Walking past the markers does not count. (Reported by players)
- In Death from Above, you now set off the charges yourself, and the cliff comes down.
- In Augmentation Case Study, Bolt now comes to the cages you call him to.
- In "Abduction Junction", an employee you free now cheers and leaves with the beam. (Reported by players)
- In "Hot Drop Soldiers" and "Hot Drop Troopers" in the Southern Grimvault, each flare on a marked landing zone now calls down a drop pod with a soldier. (Reported by players)
- Anti-Primal Antics in Blighthaven can be finished: the custodial suit is there, and its jetpack takes you to the wasteoids. A costume put on by a quest or an item stays on after a ride. (Reported by players, community contribution)
- The Medical Station (Galeras): a wounded patient needs the Medspray Dispenser's spray, a critical one the Shock Paddles. Without the right tool nothing counts, and a message names it. (Reported by players, community contribution)
- In Heavy Armor, sabotaging an Exile tank now works from as far as the game offers it, counts down from three, and always destroys the tank. (Reported by players, community contribution)
- In Psychic Rescue in Progress, you can free the captives of your own side with the quest's ability, and you can no longer hurt them. (Reported by players, community contribution)
- Captives in Psychic Rescue in Progress now thank you only when they are freed.
- In "Restore Default Settings", a Hijacked Eldan Probe that was reset and came back can now be reset again.

**Quest minigames**

- In "The Intern" in Whitevale, the Game Show Host now asks three questions. Pick an answer from the bar that appears, then talk to him again for the next one. (Reported by players)
- In "Data Mining", the panel now opens again when you still need hits. (Reported by players)
- "Data Mining" in Celestion has its game: press the button of each data node's color as the node passes its ring. The quest no longer completes by standing at the panel. (Reported by players, community contribution)

**Quest scenes**

- In "In Memory" in Celestion, the graves now stay, and flowers lie at them.
- In "The Elder Cube" in Levian Bay, only one Artemis Zin is seen while the scene plays. (Reported by players)
- Added missing NPC dialogue and construction, decor, sky, and music changes to the quest "A Claim to Stake". (Reported by players, community contribution)
- Breaking Free (Celestion): the Bone Traps burst when they are broken, and the freed Lopps stand up, say a line, and run for the way out. The two traps that stood empty hold Lopps now. (Reported by players, community contribution)

## 2026-12-31: 1.2.13: One Small Step: Farside's teleporters and moon ships run, Drusera's story goes on, and townsfolk greet you

### ✨ New Features

**World**

- Friendly people in towns now notice you: they turn to you as you walk up and wave or nod. Vendors and quest givers greet you without turning.
- Fish and other creatures in deep water now swim with moving fins. Before, many hung in one place, and the others glided along stiffly.
- In Woodhaven, Bloodfire Village, and Elderoot Refuge, one villager each now walks the whole street from end to end.

**Quests**

- Straining to be Heard: Drusera now leads you through Exo-Lab X39, its specimen rooms, and its datacubes to the Strain Ravager, and the teleporter you arrived on takes you out again. (Reported by players, community contribution)

**Paths**

- Explorers can chase the Shiny-Fevered Lopp through Lightreach Mission in Ellevar, and the people there have something to say about it. Trivvi sells consumables there. (Reported by players, community contribution)
- Ten more TRACKING missions for Explorers now have their trails, in Auroria, Ellevar, Whitevale, Wilderrun, Malgrave, and Grimvault. (Reported by players, community contribution)
- The Path Hoard-O-Tron 4000 in Thayd and Illium is open again. Each item asks for the path level or achievement it belongs to. The four Front Flairs are on sale to everyone, and you keep everything you already bought.

**Everyone**

- You can withdraw a bug report you no longer need, in the Field Kit, on the website, or with /c bug withdraw and its number. The privacy page now says that a withdrawn bug report is hidden from your list but kept.
- A character with no input for 30 minutes is logged out. A chat line warns you 5 minutes before. Waiting in the dungeon or PvP queue protects you for as long as the queue lasts.
- Killing several creatures in quick succession is a Double Kill, a Triple Kill, and so on, with the floating text and the voice. The multi-kill achievements, for players and guilds, count them. (Reported by players)
- The Holo-Crypt now speaks when you wake there, and so does Transmat Recall when it takes you to another world. You can turn the Holo-Crypt's voice off in the sound options.

**Items**

- The Renown vendors in Thayd and Illium now sell five runecrafting bags, from Lesser to High, for 200 to 1,000 Renown. (Reported by players)
- Runecrafter Darkbrand in Thayd and Runecrafter Alta in Illium now trade rune fragments up: 2 to 12 of one level for one of the next. (Reported by players)
- Supplier Krystof in Thayd and Supplier Exina in Illium now sell the Pure and Divine Runecrafting Bags for 300 and 500 Glory. A Divine bag can hold a Set Focus.

**Field Kit 1.1.15**

- My reports, under Report a bug, has a Delete button for each report that is still open. The first press asks, the second takes the report off your list. Download the Field Kit again to get it.

### ⬆️ Improvements

**World**

- On many of the teleporter pads in the open world you now stay on your mount. (Reported by players, community contribution)
- In Thayd and other places, people who stand there only until a quest is done now talk, nod, and point too, instead of standing frozen.
- Two people who face each other in the open world now take turns: one gestures, and the other answers.
- Creatures now turn around to face you instead of flipping in an instant. (Reported by players)
- The Dreadwatcher in The Defile now returns one hour after it is defeated.
- The Dreadwatcher in The Defile now gives about a tenth of its former experience and guild influence, because it returns every hour.
- The six wards of the Lightspire in The Defile now rest for 30 minutes after they have been defended, instead of 5.

**Quests**

- Rotating daily and weekly quests change at 10:00 UTC without a relog, and weekly quests reset on Wednesday. One Weekly Elder Gem bonus can be taken each week. (Community contribution)
- In "Thawing Out the Wildlife", a thawed animal can now die or attack as well as run, and a line on the screen says which. (Reported by players, community contribution)
- In Exo-Lab XC42 the scene in which the Elder Cube takes hold of Artemis Zin and Kevo now plays before the fight with Kevo, in "A Race Against Time" and "No Time to Lose". (Community contribution)

**Paths**

- Three Soldier holdouts have their own rules back: thieves carry off what you guard in Suspect Security Scheme and Honey Hunters, and the Squirg of Burrowed Menace come out of burrows you can destroy first. (Reported by players, community contribution)

**Everyone**

- Out in the world, you now wake beside the nearest Holo-Crypt of your zone that your faction can use, if the zone has one. (Reported by players, community contribution)

**Instances**

- Finishing a Veteran expedition gives you one of that expedition's own items for your class, at item level 65, whatever your medal. (Reported by players, community contribution)
- Infestation on veteran: cargo you tag can be infested. The game then says so, and a Lashing Terror and a Lashing Horror come out of the container. (Reported by players, community contribution)

**Items**

- The Bag of Infinite Frustration and the Corrupted Primal Pattern are off sale until they can be opened.

### 🔧 Fixes

**World**

- The teleporter pads of Farside now join the bio-domes, the Alpha Complex, and the landings, and ships fly between the landings and the moon, for "Touchdown Site Bravo" and "Sovereign's Landing". (Reported by players, community contribution)
- You can now bind at Farside's Transmat Terminals: Touchdown Site Bravo and Walker's Landing for the Exiles, Sovereign's Landing and Virtue's Landing for the Dominion. (Community contribution)
- The ship that brings you to Everstar Grove can be seen again where it has landed, instead of being an invisible obstacle. It still does not stand there before the arrival cutscene has landed it. (Community contribution)
- The sentry lights on Crimson Isle work again: a Dominion player caught in one is spotted, and an Exile mortar shells the spot a few seconds later. Leave the circle in time, or survive the hit for the achievement "Incoming!". (Reported by players, community contribution)
- Many creatures and characters that hung in the air stand on the ground, among them the Darkspur bullies in Gallow, the Colossal Gronyx near Doontide Village, and the fallen of Elderoot Refuge. (Reported by players, community contribution)
- The Caretaker in Wilderrun's Strange Glade and in the Luminai Hybridization Complex no longer keeps vanishing and coming back. (Reported by players, community contribution)
- In the Kinetic Enhancement Lab of the Northern Wastes, the Augmented stand alone or in pairs instead of in crowds, the robots no longer stand in each other, and there is one Augmentor KEL. (Reported by players, community contribution)
- A creature or boss that gives up a fight and goes home now starts the next fight with all its abilities ready, instead of standing idle until they come back.
- A control panel or other object under water can be used while the current carries the player. Swimming away by hand still stops the use.
- The Yeti Snowstalker at the Landing Site no longer uses a breath that does nothing in fights with players. Its Ice Breath still shows its cone on the ground.
- Some creatures no longer knock players down with an ability that is meant for the creature itself.
- Whitevale: a girrok's Frigid Slam now hits you once if you stand still, and only where it is painted. It could hit you two or three times at once before. (Reported by players)
- Settler resources no longer hang in the air around some depots. (Reported by players)
- In Farside, the Northern Wastes, and the Crimson Badlands, mines, vortexes, eyestalks, and other leftovers of abilities no longer stand around when nobody is fighting. (Reported by players)
- The size a Harehollow mushroom gives you, small or large, ends a few steps outside the cavern, and after a Recall. Before, it stayed until you logged out. (Reported by players)
- Creatures that are already walking when they come into view now keep walking. Before, they could stand still and then jump to another place, for example the Strain in Guardians of the Grove.

**Housing**

- Changing the music, floor, walls, ceiling, trim, or lighting inside your house is no longer refused with "Housing Error" when you stand on a spot the game does not count as part of a room. (Community contribution)

**Quests**

- The teleporter to the Custodian under Farside's Bio-Dome 3 now carries players in and out, for Defeat the Custodian and Face the Custodian. (Reported by players, community contribution)
- The Charge Retractor of The Observation Platform and The Observer's Terrace now works, and both walls in Farside's Bio-Dome 3 can be climbed to the top. (Reported by players, community contribution)
- The teleporter to Derelict Silo E23 in Farside, where six quests lead, carries you into the silo and back out. (Reported by players, community contribution)
- Light the Sky: taking the quest at a Farside Starship puts you in its seat, and you chase Vicious Vlogg over Farside and shoot his ship down with rockets. (Reported by players, community contribution)
- Bringing Back the Bounty in Farside: Vicious Vlogg walks to Spigo and goes on each time you smack him, past the traps and friends he leads you to, and the Darkspur Destroyerbot comes at the end. (Reported by players, community contribution)
- The Black Hoods' raid on Junction Snowshadow: the chopper flies you in for the jump, the Info Column can be used, and the escape has its scene and its flight home. (Reported by players, community contribution)
- Malevolent Marbles: the marbles by the Terrorformers now count when you collect them. Incongruous Implications: an Incongruous Plushie is now taken with its key, no longer by running into it. (Reported by players, community contribution)
- Raving Ravenok: ravenok are led back to Dio on a rope and stay in the camp, and Goldy has to be lured out with bait and beaten until she gives up. (Reported by players, community contribution)
- Ravenok Racer: climb onto Runt beside Dio and race Goldy, Coco, and Fluffy, with speed boosts on the way and a ride back to the camp from Rio. (Community contribution)
- Sylvan Test of Spirit: as a vind you now have the vind's own action bar, a scent trail leads along the road from one digging spot to the next, and a dig that finds nothing says so. (Reported by players, community contribution)
- In Strange Skeech and The Prime Skeech in Farside, the Operating Table works once all five Skeech Remains are shielded. A quest that was stuck there goes on where it stopped. (Reported by players, community contribution)
- The Eldan Teleporter in Exo-Lab 729 (Northern Wastes) works and leads into the Kinetic Enhancement Lab and back, so Timely Observations, Eldan Eradication, They'll Thank You Later, and Extra Investigations can be reached. (Reported by players, community contribution)
- Tents, shacks, and bodies that a quest has you burn now stay in place and burn, in Fire and Brimstone, Fiery Vengeance, Painfully Predictable, and Ashes to Ashes. (Reported by players, community contribution)
- Show and Tell: the captured airman now sits in the cage until you talk to Mesmer Radu, walks out for the interrogation, and is locked up again at its end. (Reported by players, community contribution)
- Deliver the Supplies: the kurg waits until you inspect its load, then walks at its proper pace with two farmhands, and is ambushed three times on the way. (Reported by players, community contribution)
- If It Ain't Broke, Break It (Galeras) can be handed in to Belle Walker once every Primal Air Anomaly is dispersed. A quest that was stuck there is ready to hand in at the next login. (Reported by players, community contribution)
- Bug Zapper in Ellevar: the operation manual shows the order of the stations, and each station says whether it was the right one. A wrong one gives a shock and starts the order again. (Reported by players, community contribution)
- A Sister Signal (Wilderrun) can be finished by both factions: Researcher Babbit and Sera Melfield stand in Wilderrun Chase, and speaking to them counts. (Reported by players, community contribution)
- For "Down into the Phagelabs" in Western Grimvault, the pads of Bio-Mech Facility Alpha and the Divergence now lead into the Phagelab and back, the Caretaker waits there, and the enemies of "Shadows Over Eldan" stand in the lab. (Reported by players, community contribution)
- Eldan Decryption: the A37 Augmentor you activate now goes to the bones, raises a skeleton, and breaks down, and the step no longer asks for a kill. (Reported by players, community contribution)
- The Truth Comes Out: one Prisoner Rodaeus lies on the interrogation table, and he can be interrogated until the step is done. A failed interrogation counts a little too. (Reported by players, community contribution)
- In "Tresayne's Late Arrival", the Eldan Energy Shards hang in the air over the pond of the Strange Glade, where they can be seen, and each one bursts as you jump through it. (Reported by players, community contribution)
- In "Getting Out Alive" (Galeras) the Stinger flies you from Stormwing Fortress to Skywatch, and the step counts when you arrive. (Reported by players, community contribution)
- In Aqua Hysteria in Star-Comm Basin, an Ikthian Vent throws you up past its Aquaplasm Sample and lets out Monstrosities, a Water Elemental, a Lopp Treasure Hunter, or nothing. The Water Elementals no longer stand around the vents. (Community contribution)
- In "Journey to Woodhaven" the Greenbough Guardian now comes when you call it, sets off as you climb on, and shows the quest's scene on the way. You can call another one until you hand the quest in. (Reported by players, community contribution)
- In "If You Can't Beat Them, Blow Them Up" in Whitevale, the munitions you place in the Squirg Cave now lie there, blow up after six seconds, and leave the cave burning. The step is done with the explosion. (Reported by players, community contribution)
- Scientist Lusk of "Indigenous Intelligence" in the Northern Wilds sits in the Skeech's cauldron instead of on top of it. He says his line when you find him and then goes under. (Reported by players, community contribution)
- Freedom at Snowshadow in Whitevale: all three cages in the cave now hold a prisoner and can be hacked. A freed prisoner thanks you and runs for the exit. Before, two cages were empty and did not react. (Reported by players, community contribution)
- In "The Black Hoods" in Whitevale, only the two agents count when you look for them among the bar patrons. Characters that had no step left in the quest can finish it: find the agents in the bar, then meet Agent Lazilo by the docks. (Reported by players, community contribution)
- Calming the Storm (Wilderrun): the Freebot Miners are rescued by walking up to them. The cyclone throws them clear, they thank you and run off, and they can no longer be attacked. (Reported by players, community contribution)
- In "Firefighting" you now put the fires out yourself: the Fire Suppressor sprays water, has its Spray Water and Repair buttons, overheats on the way, and sets you down on the ground. The quest no longer completes as you climb in. (Reported by players, community contribution)
- Moodie Mash: Risen Aurin now stand in the Ghostpyre Plains beside the Risen Granok, and a Risen that falls leaves its freed ghost for a few seconds. (Community contribution)
- Station Optimization, the Scientist's daily in Star-Comm Basin, can be done: the Eldan Maintenance Construct Bays stand in the basin, and scanning one opens its bar and brings an Eldan Support Construct. (Community contribution)
- Boulders to Pebbles in the Crimson Badlands: the Shards of Aggregor now stand in Aggregor's Gulch. The challenge Living Stone counts them too. (Reported by players, community contribution)
- The Settler quest Guarding the Front in the Crimson Badlands: the Stolen Munitions now stand throughout both Dreg camps, and each crate holds two to four of them. (Community contribution)
- The Augmented Aurin stand in the Kinetic Enhancement Lab of the Northern Wastes again and count for Timely Observations. (Reported by players, community contribution)
- The Unstable Ground in Malgrave now leads into Exo-Lab XC42, the place of "A Great Discovery", "A Race Against Time", "No Time to Lose", and "Defenders of the Cube". (Reported by players, community contribution)
- The Secret of Kel can be started and finished. Its eight Ancient Exanite chest pieces drop from enemies around level 19, and its altars and its chest are in place.
- I Shall Call Her...: once the "Big Mama" Blaster is built, its button is on the quest tracker for the last step. Before, the weapon never appeared. (Reported by players)
- I Shall Call Her...: the weapon's handle, barrel, and trigger can now be found in several places. Before, there was one of each, and one was buried under an object. (Reported by players)
- The quest Spurious Logic now gives its CSP Disruptor, so the staff can be questioned for the key, and the challenge Expert Investigator can be completed with it.
- In Ashes to Ashes the dead plague victims now lie on the ground.
- In Nobody Left Behind the fallen crewmen lie on the ground until you revive them.

**Paths**

- Dark Mysteries: the control panel in Exo-Lab A37 brings its lifts and platforms, and the panel on the ledge leads into the secret room. Some Explorer missions behind a door are now completed inside. (Reported by players, community contribution)
- The Soldier mission "Terrible Tremors" in Blighthaven can be won: its waves end when every enemy is dead, and more holdouts have their right attackers and people to defend. (Reported by players, community contribution)
- Service tokens unlock another path and skip the wait between path changes. The path you change away from stays unlocked. (Reported by players, community contribution)
- Five TRACKING missions for Explorers now have their trails, among them The Flow of Primal Air in Deradune: press Start at the mission's place, follow the trail, and catch up with it at the end. (Reported by players, community contribution)
- Eight more Explorer scavenger hunts can be finished, among them "Delaying DRED Disaster!" in Illium. A dig now counts anywhere in the hunt's circle on the map. Before, only its middle counted. (Reported by players)
- Scanning a Hoogle Totem in Celestion no longer makes the whole screen flash. (Reported by players)

**Everyone**

- The timer of a crowd control effect now shows how long it really lasts when it is shortened or lengthened. (Reported by players, community contribution)
- Stacking effects from creatures and bots now show their number of stacks. (Reported by players, community contribution)
- Abilities such as Decimate, Rive, and Analyze Weakness no longer look ready while they are still on cooldown, and using Neutralize twice no longer makes Punish's recharge look shorter than it is. (Reported by players, community contribution)
- The group window shows the shields of group members who are out of sight. (Reported by players, community contribution)
- Level 50 characters no longer build up rested experience while logged out. It had no use at that level, and what had built up is removed at the next login. (Reported by players, community contribution)
- Absorbs, such as the one from the Stalker's Frenzy, now show on your health bar. (Reported by players, community contribution)
- Abilities that heal you for the damage they deal, such as Nano Virus and Nano Dart, now show the right damage number. (Reported by players, community contribution)
- The group window shows the current health of a group member who has traveled to another world or woken at a Holo-Crypt. (Community contribution)
- A Scientist's scanbot now flies to what it scans from 6 to 8 m away too, and its beam is seen there. It used to stay at the Scientist's side. (Reported by players, community contribution)
- The icons of roots, stuns, and other effects from area abilities such as Restraint and Tether Mine now stay until the effect ends. (Reported by players, community contribution)
- Abilities that strike several times, such as the Stalker's Decimate, Concussive Kicks, and Razor Storm, now show their damage numbers as the hits land, including those creatures land on you. (Reported by players, community contribution)
- The debuff of abilities that strike in several phases, such as Stagger, now stays visible for as long as it lasts. (Reported by players, community contribution)
- In the open world, stepping out of a creature's lasting ground field now stops its damage at once, and walking into one starts it. Standing in it the whole time does the same damage as before.
- Running your own server with our Docker file? Its database was open to your network with a public default password. After updating, run "docker compose down", then "docker compose up -d". Your data stays. (Community contribution)

**Instances**

- Captain Onghr, Cap'n Barugh, and Tragg in Crimelords of Whitevale can be fought once the adventure asks for them. In the Malgrave Trail, the raiders, the warmongers, and the chompacabras can be fought as well. (Reported by players, community contribution)
- The doors in the expedition Deep Space Exploration open, on the Galactic Observer in all its positions and on the Steel Serpent, and the Airlock Hatch can be opened from the Starlab. (Reported by players, community contribution)
- Evil from the Ether: the step to enter the Crew Quarters now completes at the door. Defeating the organism from a distance first no longer stops the expedition. (Reported by players)
- Evil from the Ether: Security Chief Kondovich's Security Sweep now hits only players who stand in the circle, including those who walk in late. He stands still during it, and interrupting him ends it. (Reported by players)
- A raid that has to restart after a server error keeps your progress: bosses you have already defeated stay defeated. (Community contribution)
- The group finder no longer sends Dominion characters to The Hycrest Insurrection, which is made for Exiles.
- Protogames Academy: the veteran Bomb-O-Tron burns down slowly and explodes when destroyed, instead of right after it appears, and the challenge Bomb-O-Tron Blitz can be completed.
- Ultimate Protogames: the challenge Redemption Value can be completed. It counts when all three tanks are at half health or less at the same time and none has been destroyed.
- In Ultimate Protogames, Mondo's Crate in the Lost and Found room has far less health, so a group can break it and finish the room.

**Items**

- Multi-Claim items, such as login rewards, stay in your Account Inventory for all your characters, and those you lost return at your next login. Vendors and salvage refuse them, and new pets and mounts show as unlocked on every action set. (Reported by players, community contribution)
- Copies of Multi-Claim items that you claim are now bound to your character. (Reported by players, community contribution)
- Crafted and engraved items keep their stats, runes, rune slots, and imbuement when they are mailed, stored in the guild bank, or sold on the auction house. A listing shows a crafted item's stats and rune slots. (Community contribution)
- Quest rewards, looted money, and the price of Wake Here are saved more safely. (Community contribution)
- An item taken from the account inventory is no longer lost when it can't be delivered at that moment. It stays in the account inventory and can be taken again. (Community contribution)
- Daily login rewards are no longer lost when they can't be delivered at the moment you claim them. The days stay waiting and can be claimed again. (Community contribution)
- Ore, crafted gear, decor, and other ordinary goods that a quest also collects can now be traded between players.
- Claiming several login rewards at once now works when two of them hold the same item.
- When a Provisionary mount license runs out, the next one can be used right away. Before, the game said the mount was already unlocked. (Reported by players)
- Experience flasks from the store no longer end when you die. (Reported by players)
- The Fruit Basket from Guardians of the Grove can now be opened. It holds crafting materials and a Superb Runecrafting Bag.
- The Prestigious Bag of Signs and the Prestigious Bag of Fragments can now be opened.

**Tradeskills**

- Every talent of the Weaponsmith, Armorer, Outfitter, and Tailor talent trees can be picked in its own tier, and a talent picked in several tiers counts each time. (Reported by players, community contribution)

**Warrior**

- The combat log now shows the health To the Pain restores when it saves you. (Reported by players, community contribution)

**Security**

- The server keeps item counts consistent when several changes affect the same stack or supply satchel slot at once.

## 2026-12-29: 1.2.12: Mobs Strike Back! Creatures wander, fight each other, use hundreds more abilities, and hit harder

### ✨ New Features

**World**

- Many animals, monsters, people, guards, and soldiers across the open world now take short walks near a player instead of standing still. Vendors and quest givers stay where they are. (Reported by players)
- Small animals that quests ask you to catch, such as jabbits and Outbreak Squirgs, now move about. The flitterflies of the Flitterfly Chaser challenge fly low enough to catch from the ground. (Reported by players)
- Many creatures that live in the water now swim about near a player instead of floating in one place.
- Many people who stand around in the open world now talk, laugh, nod, point, or wave from time to time.
- Staged fights play out in the world. For example, yetis attack the survivors at the Landing Site in Northern Wilds, and the prison riot in Whitevale is a riot. A fight pauses when you attack one of its fighters. (Reported by players)
- The Assault on Kel Voreth, a public event in Auroria, now starts when you agree to Toric Antevian's offer and leads to the Warherald within 45 minutes.
- In Thayd, the Shade's Eve crowd now comes only for the event, every year from October 19th to November 2nd. A few ordinary citizens stroll there all year. If you still have one of its quests, you see the people you need.

**Everyone**

- Chua Stalkers and Draken Engineers: with the DRED add-on, you can create these two pairs the game never had, with a Novice or Veteran start. Without the add-on, nothing changes.
- Guilds earn influence when members of the same guild gain experience in a group together. (Community contribution)
- With guild taxes on, 5% of the money that members loot goes to the guild bank. The guild leader can turn this off. (Community contribution)
- Killing creatures in a group now pays Renown to each member whose level isn't too high for the kill, if at least two of you hit, heal, or shield. After 5,000 Renown in a day from open-world group kills, further ones pay a quarter. (Reported by players)

**Quests**

- Guardians of the Grove in Blighthaven now begins with a yes at the Tree of Life: plant the seeds, then defend the tree for three rounds. The waves grow with the number of players.
- Arcterra has five more daily quests, among them Dead Snow, Savory Shore, and Pride of the North, and three more challenges, such as Poaching Pumera. Clues in the Ice can be finished.

### ⬆️ Improvements

**World**

- About 850 more kinds of creatures in the open world now use abilities in a fight, not only their basic attack.
- Almost 200 kinds of creatures now also use abilities they had in the original game, such as quick series of hits. (Community contribution)
- About 80 open-world bosses made for groups only used their basic attack and now have abilities. Expect harder fights.
- A creature above level 6 that fights you alone now uses its first ability after 2 to 4 seconds. It used to take 4 to 8 seconds.
- When a creature's attack has several parts, such as a leap and its landing, each part now lands at its own time.
- In the open world, 42 kinds of creatures now also use abilities with a telegraph, such as the Ice Breath of the Yeti Snowstalkers in Northern Wilds. (Reported by players)
- In the open world, creatures above level 6 can now use the same ability again after 8 to 11 seconds instead of 10 to 13. Creatures made for groups keep their pace.
- Enemies that had a shield in the original game now have it. For most of them, the shield takes half of each hit, damage over time included, and comes back when the enemy is left alone for 10 seconds. (Community contribution)
- Mob damage tuning: ordinary creatures in the open world hit harder from level 6 on, with the full change from level 10. Up to level 5 nothing changes. (Reported by players)
- Enemies now have their own interrupt armor from the original game. Many raid and world bosses can no longer be interrupted outside their interrupt windows, and other enemies need fewer or more interrupts. (Community contribution)
- Enemies that have no armor in the original game no longer have any here, so they take more damage than before. (Community contribution)
- Enemies outside adventures now give the experience they have in the original game. Many named quest bosses give less than before, and a few enemies give more. (Community contribution)
- Many creatures, such as Stumpkins, Walatusks, and carrion birds, now strike with their own attack and show its swing. Their hits used to land with nothing to see. (Community contribution)
- The lever in Thayd that leads to the Secret Ops Center sets the player down on its platform, facing the room, instead of at the lever that leads out. (Community contribution)

**Instances**

- The Rage Logic expedition has been rebuilt to play like the original: ride and fire your speeder, fight through the asteroid and the factory in the original order, and watch all three cinematics. (Community contribution)
- Stormtalon's Lair, veteran: Blade-Wind, Aethros, and Stormtalon now use their special attacks at the pace they had in the original game. (Community contribution)
- Veteran Outpost M-13: the mine door opens, and nobody is left behind. On veteran, some hazards hit harder in Fragment Zero and Evil from the Ether, and Infestation's Spawnlings are stronger.

**Housing**

- Many more plugs and remodel options for your home can now be obtained. FABkits now drop and are sold by reputation vendors, and Vendor Deckard and Far-Trader Nanami sell most of the others for Renown. (Community contribution)
- If you own a home, you receive a Boom-Box once a day. It can hold an Elite FABkit. (Community contribution)
- Some housing plugs and houses ask you to use their unlock item once before you can place them. One that already stands in your home counts as unlocked, except the Osun House.
- If you remove or replace an Osun House, placing it again asks for its unlock item and 300,000 Cosmic Reward Points. One that already stands in your home stays.

**Everyone**

- Later hits and heals of your abilities now land at the right moment, for example the heal of Extricate and the hit of Grapple. The amounts are unchanged.
- Large groups of geared players no longer stall the server when they meet, and movement in busy zones and the character list now need less work from the server. (Community contribution)
- You can now use names from 3 to 29 characters long when creating or renaming a character. (Community contribution)

**Quests**

- More quests that cannot be finished yet are no longer offered. If you already have one, you keep it.
- Get Along Little Dawngrazer: a tazed grazer runs home to Rishka's camp, where the herd gathers; now and then the tazer kills one. Nanite Negation: a convert attacks as you use the nanites. Both uses count when the cast ends. (Reported by players, community contribution)
- Before you accept Basic Rune Crafting, you are now warned once if another rune would use up the materials it needs.

**Items**

- Merchant Joka in Thayd and Merchant Zaraak in Illium now ask for one matching imprint for each raid set piece instead of gold, as in the original game, and no longer sell imprints. Raid bosses don't drop imprints yet.
- If you still have imprints or raid set pieces bought with gold, imprints are refunded in full, and each piece is swapped for a matching item level 90 one plus the price difference. It happens while you're offline, and a mail tells you more.

### 🔧 Fixes

**World**

- Hovering creatures keep their height when they walk or chase, and fall to the ground when they die. They used to sink into the ground by up to a meter. (Reported by players)
- Creeping Spawners in Southern Grimvault now send out a Creeping Crawler when you come near, one at a time per spawner, so a single player can destroy the spawner. (Reported by players)
- In Farside, the Northern Wastes, and the Crimson Badlands, creatures that stood slightly above or below the ground are now firmly on it.
- The ships over Thermock Hold, Thayd, Illium, Whitevale, Deradune, and Galeras fly their rounds at full speed and can be seen from afar. They used to crawl along or hang still. (Community contribution)
- Exiles leaving the Mind of the Globellum, and anyone leaving Deadrock Prison, now land on open ground instead of a spot with no way out on foot.
- The banner of a finished or failed challenge now closes after 15 seconds, unless another challenge is still running. (Reported by players)
- Leaving a challenge's area after reaching a medal now completes the challenge with that medal and its reward. (Reported by players)
- The banner of a finished challenge keeps its medal and points after a teleport. (Reported by players)

**Housing**

- The housing achievements count: plugs and houses placed, decor bought, neighbors, and visitors. The plugs, the house, and the neighbors you already have count at your next login. (Community contribution)

**Everyone**

- Cooldown reduction now shortens only Assault, Support, and Utility abilities, as in the original game. Gadgets, potions, innate abilities, and path abilities keep their full cooldown.
- Some abilities that strike a target and the area around it, such as Flash Bang, no longer apply the same effect to the main target twice. Flash Bang now removes one Interrupt Armor, as its tooltip says. (Community contribution)
- Two-factor sign-in now holds its limit of wrong codes more strictly. (Community contribution)
- Charged Shot, Vitality Burst, Sustain, and Soothe fire when you release the key or tap it again, with any casting option. Canceling the charge yourself no longer starts the cooldown; an interrupt by an enemy does. (Reported by players, community contribution)
- With continuous casting on, a tap during the global cooldown no longer leaves a charged ability charging. (Reported by players, community contribution)
- Flasks, store boosts, and most Settler depot buffs now stay with you when you log out, with the time they had left. A rented mount's time now stands still while you are logged out, too. (Reported by players, community contribution)
- Removing an AMP, or switching to an action set without it, now also ends the lasting buff it gave you. When you remove the top rank of an AMP series, the highest rank you still have takes effect again. (Community contribution)
- Other players' movement now reaches you with the right timing, so their leaps and dashes should no longer end at once. (Community contribution)
- The character select screen now shows the chest armor your character has equipped instead of a default chest. (Community contribution)

**Instances**

- Sanctuary of the Swordmaiden: "[Dungeon] Scour the Sanctuary" now counts the step with Spiritmother Selene's Echo when her ritual is done, and its Prime daily quest is offered again.

**Quests**

- Defense of the Lightspire in The Defile: each of the six wards can now be defended and its rift sealed.
- In Whitevale, the animals of Finding Frozen Fuzzies and Thawing Out the Wildlife now stand frozen in ice, and the tool of each quest works on all of them. A freed animal runs off. (Reported by players)
- Everstar Grove: the Portal to Celestion now also takes players who have beaten the Firestorm Tank but don't have the quest The Path to Celestion. (Reported by players)
- The Sunken Temple in Ellevar: you now guide the Maintenance Probe through the circuit room, repair nine pieces within two minutes, and avoid the hazards. If the quest fails, Artemis Zin offers it again. (Reported by players, community contribution)
- Boon of Hydris: the door on the bed of Lake Larallen opens as you swim up to it with the quest, and arriving in the Water Temple completes the step. (Reported by players, community contribution)
- The door on the bed of Lake Larallen is no longer open to everyone: it stays shut unless you have, or have finished, one of the two Dominion quests that lead inside, Boon of Hydris or The Sunken Temple.
- The Sunken Temple: Enter the Transporter now counts on the transporter itself. (Reported by players, community contribution)
- Breaking and Entering: the Data Terminal in the informant's house now brings three waves of ICI saboteurs, and you must defeat them to finish the quest. (Reported by players, community contribution)
- Freedom at Snowshadow is now offered by a call when you enter the Junction Snowshadow Cave, not by Avra Darkos in Thermock Hold. (Reported by players, community contribution)
- Caretaker Showdown plays out in full on Annihilator Silo N22: each player meets one Caretaker, fights off his clones and turrets, watches the end of the Augmentation Avatar, and can take a taxi back. (Reported by players, community contribution)
- Smuggler Shakedown: the skyboat to the smuggler's ship flies bow first, waits at both ends and carries you while you stand; the strongbox tells you what is inside. (Reported by players, community contribution)
- The Zesty Seasoning of A Farmer's Secret... is now spread over the farm instead of standing in a circle, and the objects of some forty more quests stand where they stood in the original game. (Reported by players, community contribution)
- What Goes Up... (Malgrave): Whirlygig now leaps from Scourwind Peak, and leaping after him completes the step and carries you down to Area 77 unharmed. (Reported by players, community contribution)
- The Squirg and I and The Enemy of My Enemy: the squirg follows you, sits on the soldier's head while you fight him, and comes back. In The Squirg and I you now hand the quest in to it where you are. (Reported by players, community contribution)
- In Last-Second Support, a mortar strike hits Daniel Bronson as you reach him. In Anti-Air Support, the cannon you arm fires at the Dominion attackships. (Reported by players, community contribution)
- Side Effects (Wilderrun): a single Researcher Anton stands in the abandoned camp. He gives up when beaten, two Containment Specialists come to take him away, and each journal page shows its text. (Reported by players, community contribution)
- Extra Crispy: a corpse counts when it has burned, and Corporal Maxog tells you about his flamethrower. Some other objects, such as the control points in the War of the Wilds, also count only when you finish using them. (Reported by players, community contribution)
- Firebomb the Forges: you now plant the explosives on the red target signs on the forges' hoods, and each forge blows up three seconds later. The quest is done with the fourth explosion. (Reported by players, community contribution)
- Garbage Collection: a Corrupted Cankertail you kill is now the body to rig, a rigged one blows up and hurts players nearby, and ten more bodies lie on the battlefields. Set Them Free: the captives' chains count, not their slavers' deaths. (Reported by players, community contribution)
- Some Testing Required: the test animals stand beside Alchemist Vikmos instead of in a tree, Avra Darkos comes to watch, and you see what the bait does to each animal. (Reported by players, community contribution)
- Bug Sweep and Spy Hunter in Thermock Hold are played with the Covert-A-Tron: it destroys hidden listening devices, each once, and brings out the cloaked saboteurs, whom only those on the quest can see until then. (Reported by players, community contribution)
- In Small But Effective the retrorockets now work in the air, the cannon counts down before it fires you, and you land on the pond instead of under the grate that leads back to camp. (Reported by players, community contribution)
- Road Kill and Road Rage (Whitevale): you now drive a hoverbike of your own with Turbocharge and an exit, and the squirg zombies you run over count. (Reported by players, community contribution)
- On to Sylvan Glade (Celestion): the Kurg Caravan Dealer now offers you the ride: say yes, and a Kurg of your own carries you to Sylvan Glade, past the cheering villagers. (Reported by players, community contribution)
- The Burned Journal: a singed page is now collected with its button and no longer vanishes as you walk up to it. (Reported by players, community contribution)
- Buried Shinies! Exploding Mines!: a land mine that went off beside a creature no longer stays visible for a few seconds.
- Tasks that nobody takes back, such as Jingle Sells, Limited Time Only, and Many Happy Returns, are no longer given out, and the game says why. If you already have one, you keep it and can abandon it.
- Walking on Eggshells: the Squirg Eggs now break when you step on them. (Reported by players)

**Paths**

- Explorer cartography missions complete when the zone's map is fully revealed, the moment the mission tracker shows 100%. A map you revealed earlier counts the next time you enter the zone. (Community contribution)

**Items**

- Armor and weapons now show their own model and default colors on your character, as in the preview. (Reported by players)
- Opening the sell list of the commodity exchange with many items no longer disconnects you, and every item shows its price.
- The Path Hoard-O-Tron 4000 in Thayd and Illium is temporarily closed. You can still sell, buy back, and repair items there. (Reported by players)

**Engineer**

- Unsteady Miasma now lands on your target and hits the enemies around it instead of those around you, and the Artillerybot's Barrage stays where it was aimed instead of following a target that moves away. (Community contribution)
- A bot on Assist or Stay waits until its owner's target is in the fight. It no longer attacks a creature that is only selected. (Community contribution)
- Changing the tier of a bot's summon while the bot is out dismisses that bot, so its button works again and summons the new tier. (Community contribution)
- The ExoSuit is shown while Mode: Eradicate or Mode: Provoke lasts. (Community contribution)

**Medic**

- Field Probes now gives Wound to enemies who walk into the field, and stops renewing it on enemies who leave. (Community contribution)

**Website**

- The website now tells you when a new password is longer than 16 characters, and accepts a longer saved password whose first 16 characters are right.

**Security**

- The server limits how much work it does on a single line-of-sight check.

## 2026-12-27: 1.2.11: Back to the Furniture: housing comes alive with 700 decorations and mannequins, plus the Fist of Azrion, the Widowmaker, and Elyona the Mad

> 🔧 **Hotfix 1.2.11.2** (2026-12-27)
>
> - The door from Illium to the Enigma Chamber and the elevator behind it now set you down inside the rooms instead of outside them. Dominion players can reach Chancellor Juro and hand in Straining to be Heard. (Reported by players)

> 🔧 **Hotfix 1.2.11.1** (2026-12-27)
>
> - The release notes page fits on a phone: long lines no longer run off the screen.

### ✨ New Features

**Housing**

- You can dress, dye, and pose mannequins in your home. (Community contribution)
- Most housing decorations now have a source: creatures, bosses, dungeons, challenges, battlegrounds, and vendors. Vendor Deckard, on the arrival platform of your home, sells more than 700 of them for renown. (Reported by players, community contribution)
- More of your housing plot works: Biome plugs have portals, three plugs have rooms to enter, mailboxes open your mail, and the piano, outhouse, Pumera den, Bot Workshop, and other plugs can be used. (Reported by players, community contribution)
- More housing plugs have something to do: the Arborian Festival, the Arcterra Refugee Camp with its daily quest, the Dueling Arena, the Marauder Cove, the Autumn Park, and the Boxing Gym. (Reported by players, community contribution)
- More housing plugs do what they show: a laboratory to enter, geysers that throw you up, jabbits in the Hedge Maze, fish in the Zen Pond, the Retris Tower's big jump, and chairs to sit on. House doors can be clicked as well as opened with F. (Reported by players, community contribution)
- The Lopps are back on Lopp Treasure Paradise and Snow Man's Land. Send them away or call them back, see them in gold at the Shiny Leaf Hookah, and throw snowballs at the Lopp Vandals from the snow forts. (Reported by players, community contribution)
- The vending machine beside the Crafting Kiosk's workbench now sells crafting supplies. (Reported by players, community contribution)

**Items**

- You can find equipment with imbuements on enemies in the world and on bosses. (Community contribution)

**Quests**

- You can explore the Fist of Azrion and the Widowmaker in Western Grimvault, complete the quests aboard both ships, and escape in a cryo pod. (Community contribution)
- Alpha Sanctum Expedition: the Mysterious Portals in Thayd and Illium now take you into the Alpha Sanctum, and the last step is done in its last chamber. The sanctum is empty: there are no fights in it yet. (Reported by players)

### ⬆️ Improvements

**Protostar Winterfest**

- Dicey Deliveries now tells you how to deliver: target a package recipient, then press the gift that suits their race on your bar. A gift for the wrong recipient says so. (Reported by players)

**Everyone**

- The server does less work to keep track of walking creatures.

**Items**

- The Elder Gem Voucher, Crafting Vouchers, Renown Certificate, Medal of Glory, and Crafting Material Bag from the daily rewards now open. (Reported by players)
- Salvaging gear can now give you a Rune Fragment that matches the gear's power level. (Reported by players)
- At level 50, gear drops now depend on where you fight: ordinary creatures, expeditions, events, challenges, and most world bosses give up to item level 54, adventure bosses up to 70, and dungeon bosses up to 80. You keep what you have. (Reported by players)
- Raids and Prime levels drop gear as before. Gargantua and 21 rare bosses now have rewards of their own, up to item level 60. (Reported by players)
- World bosses no longer drop legendary gear. (Reported by players)

**Store**

- The In-Game Store no longer sells a slot or an unlock that none of your characters could still take. It refuses the purchase before you are charged.
- The Housewarming Party Bundle can now also be bought for 595 Omnibits. (Community contribution)

**Quests**

- Handing in a quest now also raises your reputation with The Exiles or The Dominion, by 8% of what it gives with your side's local factions. A quest no longer gives reputation with the other side; what you have already earned stays. (Community contribution)
- The Nursery in Blighthaven: the element chambers are full, their essences protect you, lava burns, Life Drain and Dig work, and the holographic recordings play. (Community contribution)
- Elyona the Mad in the Nursery, a quest fight meant for a group of five, now has three phases as on the live servers and an intro scene. She drops the heart that starts Mad Heart, and leaves a portal to the surface. (Community contribution)
- Artificial Mastermind: RIX now haunts the Wreck of the Novus, comments on your work at each terminal, and meets his end, and his reformed self appears in Shinysand Oasis only after the quest. (Reported by players, community contribution)
- Pieces of a quest item that you vacuum together now count in one step instead of one after another. (Community contribution)
- During Basic Rune Crafting, the materials for the Lesser Life Rune: Health can no longer be used up on another rune by mistake. (Reported by players)
- The Emissary: the Black Hoods agent now knocks you out on the way to Avra's Lair, Avra Darkos gives her briefing and sends you back, and the lair has its guards, interrogation, and weapons test. (Reported by players, community contribution)

**World**

- Farside, the Halon Ring, and Palaver Point now have low gravity. Characters wear space helmets in the airless parts of Farside and the Halon Ring. (Reported by players)
- The lava at the Terrorformer of Depravity burns now, too. The elementals for Fragmentation can be pulled out of it. (Community contribution)
- You can find six more rare enemies in Blighthaven and the Defile. (Community contribution)
- Farside, Northern Wastes, Star-Comm Basin, Crimson Badlands: 28 rares and 18 quest bosses stood in several places at once and now stand in one. After a kill, expect to wait 1 to 6 minutes. A rare returns at another of its places.
- Breath now comes back in steps after you surface, and more slowly than before, everywhere. (Community contribution)

**Instances**

- Practice arenas: leaving one no longer closes the queue for you, and one that ends without a fight gives no reward. (Reported by players)

**Website**

- The Roadmap and Features pages show what is built and tested today, and "Played through" marks the instances that players have finished on the live server.
- The privacy page now says which data LunaRoute receives when we sort bug reports and draft answers on Discord.

### 🔧 Fixes

**Everyone**

- The first moments after a server start run more smoothly. When you enter a world that is still loading, you wait on the loading screen until the zone is ready.
- Flasks and store boosts keep their remaining time when you change worlds. Most Settler depot buffs also carry over where they're allowed. (Reported by players, community contribution)
- Logging out during a transfer no longer carries the destination over to the next character you select, and a character who changes worlds is told apart from the one that left. (Community contribution)
- When a zone fails on the server, its players are disconnected and can log in again. Before, they stayed in a world where nothing responded. (Community contribution)
- Vote Kick and Vote Disband in a group finder run now start a vote. A player removed by a vote can queue again when the 15 minute penalty ends. (Community contribution)
- A very full mailbox no longer looks empty. All its mail is listed, and you can take the items and delete the mail. (Reported by players)
- Buying, selling, and buyback need the vendor close by. A shop window left open no longer works from far away. (Community contribution)
- A single click on a vendor's item no longer buys it twice, which happened with a few items such as the Grimgourds of Shade's Eve. (Community contribution)
- Some creatures' attacks no longer hit players with damage meant for something else, for example the Strain Maulers' Gorge in Grimvault. (Reported by players)
- A creature's attack now finishes where it was aimed when its target is gone.
- Abilities such as Bio Shell and Mortar Strike now trigger their blasts when the missile arrives. (Community contribution)
- Cooldown reduction now shortens the time it takes to recover ability charges, matching the recharge bar. (Reported by players, community contribution)
- Decimate, Stim Drone, Ricochet's Tier 8, and the Shock Absorber AMP now give you their Defense, healing, Boost, Armor, and Interrupt Armor. (Community contribution)
- Traps meant for allies now trigger when an eligible ally steps into range. (Community contribution)
- Reaver and Breaching Strikes now use their listed chances to reduce or skip a cooldown. (Community contribution)

**Items**

- You can now complete 16 imbuements that involve collecting items. Wear the gear you want to improve as you collect them. (Community contribution)
- Your character sheet shows imbuement bonuses. Imbued gear grants its special effects while worn and in good repair, except in PvP instances and warplots. (Community contribution)
- If your faction cannot equip an item, your Need roll counts as Greed. (Community contribution)
- All loot now scatters around a corpse instead of always flying north. On maps with floor data, loot from flying creatures killed above a bridge or platform can land on it. (Reported by players, community contribution)
- Dye crates and dye bags that do not name their dyes now give a tradeable dye, and better crates also hold rarer dyes. The four crates sold by vendors cost Renown or Elder Gems. (Reported by players)
- Costume weapon chests, such as the Fringer and Overcharged Weapon Chests, now open and give you that set's weapon for your class.

**Tradeskills**

- Crafted items show the stats you chose, also in the trade window. Items crafted earlier now show the stats they really have. (Reported by players)

**Store**

- Service Tokens, rename tokens, Fortune Coins, and boost tokens from the store are added to your balance at once. Any you bought earlier that never arrived are added when you next log in. (Reported by players)
- The Character Rename Token works. Rename Character on the character screen gives the character its new name and no longer leaves the screen unresponsive. (Reported by players, community contribution)
- Bank slots from the store stay open after a login and take a bag. A single slot belongs to the character that claims it, the pack of three to the whole account. (Reported by players)
- Costume slots from the store now count for every character of the account. (Reported by players)
- Madame Fay's Fortunes no longer locks the screen: you can leave the scene, and a coin you lay down is kept. The card game itself is not in yet. (Reported by players)

**Housing**

- Each room keeps its own interior choices, and you can apply an option you already bought to another room for free. (Community contribution)
- You can buy Winterfest music and the Shade's Eve sky and music in Remodel during those holidays and keep them afterwards. (Community contribution)
- Housing plot challenges start from the challenge log's Start button, your other characters can decorate your house, roommates can no longer destroy your decor, and a plug that runs out of upkeep no longer slows the house down. (Community contribution)
- Inside your house you gain rest again, the buffs of your decor work and are shown, and a garden plug that is removed and placed again has free soil. (Community contribution)
- Landscape, Remodel, Crate, and the other house buttons come back when you close the bar of a plug, remove the plug, or arrive at a house with another bar open. (Reported by players, community contribution)
- The Décor Limit from the store now counts: up to 2,500 pieces inside your home, 2,500 outside, and 5,000 in all. Without it the limit is 500 inside and 500 outside, each counted on its own.
- In Housing of the Future, the exhibit signs show their text and the hologram asks before sending you home. (Reported by players, community contribution)
- A caroling microphone placed at home keeps its size and stays visible to nearby players when you move or resize it.
- Buffs from housing statues, the Warhorn, and the Corrupted Laboratory end when you enter a dungeon, adventure, or raid. (Community contribution)
- House decor that shows "Use" can be used: your character sits on sofas and chairs, and lamps, gates, cages, and screens switch on and off or open and close for everyone in the home. (Community contribution)
- When someone moves usable decor in a home, nearby players no longer have to move to use it at its new place.
- Logging out at home is immediate again. (Community contribution)

**Engineer**

- Bots now attack as often as their tooltips say: the Artillerybot, Bruiserbot, and Diminisherbot every 2 seconds, and the Repairbot every 3 seconds, so the Repairbot restores less shield over time. (Community contribution)
- With a bot out, its button is now the bot's own ability and shows that ability's cooldown. With two bots out, both abilities can be used. (Reported by players)
- The Repairbot's Shield Boost comes back to you even with a foe selected, and restores shield to you and nearby allies every second for 4 seconds. At Tier 8 it grants Defense to allies near the bot. (Community contribution)
- The Diminisherbot moves to its target, and Strobe damages and snares nearby enemies. At Tier 8, Strobe pulls up to five nearby creatures to the bot and interrupts opponents nearby, unless they have interrupt armor. (Community contribution)
- Thresher at Tier 4 now halves the Volatility cost of further Threshers for 5 seconds. (Community contribution)
- Shock Pulse's Tier 8 now increases the absorption effects you apply for each beam that hits, for 4 seconds and up to three stacks. From Tier 4, Thresher and Particle Ejector can shorten its cooldown. (Community contribution)
- Mortar Strike cast after a direct hit with Target Acquisition now also has a 2 second shorter cooldown, from Tier 4. Overcharge is used up by that one Mortar Strike. (Community contribution)
- Pulse Blast grants five extra Volatility from Tier 4 when you have 30 to 70 Volatility, and Empower for six seconds at Tier 8. With 30 to 70 Volatility, half of a Tier 8 Bolt Caster's damage to shields goes straight to health. (Community contribution)
- From Tier 4, Volatile Injection increases your Multi-Hit Chance while you have 30 to 70 Volatility. (Community contribution)
- From Tier 4, Disruptive Module increases Shield Mitigation for six seconds in combat. Obstruct Vision grants Interrupt Armor to you and up to four nearby allies for three seconds. (Community contribution)
- Personal Defense Unit now grants Absorb when its Defense expires. (Community contribution)

**Esper**

- A Tier 8 Geist now draws your enemies to itself when you summon it, and a Geist can now be hurt and killed. Its health is your own maximum health. (Community contribution)
- The Geist's 15% reduction to damage taken now lasts as long as the Geist is alive. (Reported by players, community contribution)
- Meditate now halves the damage you take while it channels, from Tier 4 up. (Community contribution)
- Phantasmal Armor now grants its additional Interrupt Armor from Tier 4, so it blocks two interrupting control effects instead of one. (Community contribution)
- Pyrokinetic Flame is instant while you have 3 or more Psi Points. The repair in 1.2.10 was not complete. (Community contribution)
- Projected Spirit heals the Esper and up to five allies along the dash, once each, and its Tier 4 cooldown reduction counts each of them once. (Reported by players, community contribution)
- Bolster grants a Psi Point in combat when your Support Power exceeds your Assault Power. At Tier 8, each tick of Bolster and Warden adds to the damage their shields can absorb. (Community contribution)
- A full channel of Tier 8 Blade Dance deals one extra tick of damage, and the damage bonus of Tier 8 Illusionary Blades counts each active stack of Illusion. (Community contribution)
- From Tier 4, the first blade of Psychic Frenzy grants a Psi Point, and Reverie heals each target once based on their health before the heal. (Community contribution)
- Tier 8 Incapacitate now applies its Blind when it interrupts a casting foe, to one foe per second. The Blind does not lower Hit Chance yet. (Community contribution)

**Medic**

- Rejuvenator now places its activator 15 m in front of you, where it waits for you or a party member to walk into it, and heals allies in its field. With two Tier 8 Rejuvenators on an ally, the latest one delivers its final heal. (Reported by players, community contribution)
- Crisis Wave's Tier 4 restores 1 Actuator when the wave Multi-Hits, and Triage builds 1 Actuator each time it is cast. (Reported by players, community contribution)
- Running on Empty now works: at 0 Actuators, Shield Surge, Crisis Wave, and Rejuvenator cost no Actuators, and Shield Surge and Crisis Wave have a 5 second cooldown instead. (Community contribution)
- In combat, the Transfusion AMP now heals the party member within 15 m who is missing the most health and is at 80% health or less. It costs the Medic some health and works while the Medic has at least 30% health. (Community contribution)
- The Defense from Invigorating Shields now restores health when the target's shields are depleted. (Community contribution)
- Collider at Tier 4 now grants Residual Energy with each hit, and two stacks build an Actuator. Dematerialize at Tier 4 and above builds 1 Actuator when it purges a buff. (Community contribution)
- Tier 8 Fissure now deals its additional hit to a foe struck by all three of its ticks, and its waves stay where you cast them. (Reported by players, community contribution)
- Restrictor now blinks you backward, and the field it leaves behind snares the enemies inside it. (Community contribution)
- Core Damage now grows with each stack, up to four, and also grants its Empower when Recharge consumes your Actuators. (Community contribution)
- The Health Probes AMP now drops a Health Probe where you stand when a critical hit triggers it. The first injured ally to reach it is healed, and that can be you. (Community contribution)
- Surgical now grants its Empower on every second cast of Gamma Rays and Triage, and both always critically hit while it lasts. (Community contribution)
- Attrition now starts counting when combat begins, so it restores Focus after each 60 seconds of combat. (Community contribution)
- Tier 8 Nerve Induction now increases the damage of Discharge, Collider, Atomize, and Fissure by 50% per stack against enemies hit by the field. Previously it gave no damage bonus. (Community contribution)
- From Tier 4, Nullifier's additional damage is now dealt once, when its last Affliction expires, instead of each time an Affliction is applied. (Community contribution)
- Quantum Cascade at Tier 8 now grants its Empower while you channel it. (Community contribution)
- Annihilation at Tier 8 now makes each hit of Gamma Rays and Quantum Cascade deal additional technology damage to foes affected by your Annihilation. (Community contribution)
- Field Probes now grants its Beacon at every tier, also to allies who walk into the field after it is cast, and stops granting it to allies who leave. (Community contribution)
- Tier 4 Antidote refunds Focus when it removes a debuff from you. With Mending Probes at Tier 4 or higher, Flash also detonates the probes you placed on yourself. (Community contribution)

**Spellslinger**

- The Enhanced Shields AMP grants Defense to the ally whose absorb ends, including when a hit uses it up. (Community contribution)
- Flash Freeze at Tier 8 now snares foes for 3 seconds when its Root ends. (Community contribution)
- Gate now grants its Tier 4 Swiftness when cast. From Tier 4, Void Pact halves the remaining cooldowns of your Assault and Support abilities. (Community contribution)
- Tier 8 Healing Salve now increases Maximum Health by 100% of the caster's Support Power while it lasts. (Community contribution)
- The damage bonus of Deadly Chain now grows with each stack, up to three. (Community contribution)
- From Tier 4, each Quick Draw shot that lands grants Swiftness once, even if it hits several enemies. At Tier 8, finishing the channel also grants Empower. (Community contribution)
- Regenerative Pulse heals each target once. From Tier 4 you can cast it a second time within five seconds, and at Tier 8 each cast also restores six Spell Power. (Community contribution)
- From Tier 4, landing a magic attack can reduce Flame Burst's cooldown by half a second, up to once every quarter of a second for eight seconds. (Community contribution)
- A direct heal on either player linked by Affinity heals the other player and shortens their active cooldowns. Each player spends one stack of that link. (Community contribution)
- Savior now starts healing an ally when their health falls low while the effect is active, and Readiness starts again when Spell Surge ends while you are still in combat. (Community contribution)
- Spatial Shift now swaps your position with a foe's. Interrupt armor blocks the swap and loses one point. (Community contribution)
- Charged Shot now pierces the target's shield from Tier 4 on, at all three charge levels. (Community contribution)

**Warrior**

- Allies who enter Defense Grid after you cast it now gain Defense. They lose that protection when they leave. (Community contribution)
- Tether Bolt now holds its target to a Tether Anchor. Opponents can break the anchor to get free. From Tier 4 it has more health. (Community contribution)
- Atomic Spear's Tier 4 bonus now counts your first Glance as well. (Community contribution)
- From Tier 4, Jolt grants its Threaten: for 3 seconds the Warrior generates more threat. (Community contribution)
- At Tier 8, every third use of Relentless Strikes in combat now grants Kinetic Boost, which builds 10 Kinetic Energy every quarter of a second for 3 seconds. Kinetic Drive builds Kinetic Energy while you sprint in combat. (Community contribution)
- Tier 8 Rive now deals no more than 70% of its total damage to any one target. When Menacing Strike resets Rive, your next Rive within five seconds deals critical hits. (Community contribution)
- Whirlwind now grants its Swiftness while you channel it. (Community contribution)
- Reserve Power now converts 20% of the healing you receive into shield healing. Any part your shield has no room for restores health instead. (Community contribution)
- The limit in the Cheap Shot AMP's description, once every 6 seconds on each target, is now applied. At Tier 8, Ripsaw damages an enemy who heals a Wounded foe, up to once every three seconds per Wounded foe. (Community contribution)
- Tier 8 Expulsion hits again for a cleanse and again for a purge. Tier 8 Shield Burst restores shield when used within three seconds of Bolstering Strike or Emergency Reserves. (Community contribution)
- Sentinel's Guard deflects the next attack at Tier 4 and the next two attacks at Tier 8. Chain Lightning from Tier 8 Electrocute now bounces between foes. (Community contribution)
- Grapple now pulls enemies before rooting them. Tier 8 Bum Rush snares enemies along the original path of the rush. (Community contribution)

**Stalker**

- Tier 8 Frenzy now increases your Deflect Chance when it hits a foe, for as long as you keep channeling. (Community contribution)
- Stim Drone's Boost now raises your maximum health for its 10 seconds. (Community contribution)
- False Retreat at Tier 4 and higher has a 10 second cooldown when the marker expires unused. At Tier 8, interrupting a cast with its knockdown has a chance to shorten its cooldown. (Community contribution)
- Tier 8 Impale now gives 12 Suit Power when it kills a foe. From Tier 4, Impale pierces armor from the front as well, and the second press of Shred pierces armor from behind or in stealth. (Community contribution)
- Tier 8 Whiplash's Invigorate now restores 1 Suit Power per second for each stack, so two stacks restore 2. (Community contribution)
- Killing a target marked by Tier 4 Analyze Weakness now reboots your shield, so it starts recharging at once. Some other abilities and items that restore your shield now do the same. (Community contribution)
- Steadfast now grants three stacks of Evasion instead of one. (Community contribution)
- Collapse now pulls enemies toward you. From Tier 4, it roots them after the pull. (Community contribution)

**Paths**

- Scientists find all their scan targets: the Hoogle Stones of Thayd, the Sparking Wires of Galeras, the clues aboard the Widowmaker and the Fist of Azrion, and those of nine more missions. (Reported by players, community contribution)
- Specimen Surveys and Field Studies mark the right target on your checklist with each scan, and each of the four Eldan Buttons in Galeras counts. (Reported by players, community contribution)
- In Power of the Primal Elements, scanning a Greater Primal gives you its element and an orb to throw. In Power of the Resonator, the generator controllers and the Power Infuser keypad can be used. (Reported by players, community contribution)

**Quests**

- Recommended Doses: your gun, Vera or the Inquisitor, comes up before it fires, its fire hurts as it lands, and every shot counts, also at the same creature. (Reported by players, community contribution)
- Sylvan Test of Spirit: the vind form and its bar now end when you leave Sylvan Glade and return when you come back, instead of following you everywhere. (Reported by players)
- Soulrot Survivor: each Soulrot Canister now stands in a red circle of mist that kills within seconds. Throw the grenade from outside. Kiyai and Andro hide in boxes. (Reported by players, community contribution)
- The shots of many other quest abilities now fly to their target instead of to you. (Reported by players, community contribution)
- After waking up from death, mines and mists spare you for five seconds. (Reported by players, community contribution)
- Bots Can't Swim: the air tanks in Coldwater Gulch give air inside their green circle, and started minebots leave the lake. (Reported by players, community contribution)
- Moodoo Voodoo: the fetish's window no longer starts over by itself after you stop pressing the ability, and bone piles hold one to three bones. Many objects you collect for a quest now fly to you as a gold orb. (Reported by players, community contribution)
- Blood for Brew and Revenge on the Rocks: the Secret Rock now reveals the hidden pathway to Merciless Mek's lab. Mek walks about there, talks, and uses his spells. (Reported by players, community contribution)
- Blood for Brew: Marcel Vinos stays in Fort Dominus after the quest. (Community contribution)
- 32 more quest steps show their tool, such as a tracking chip for an animal that isn't fighting (Conservation Efforts). In nearly all only the tool counts, not a kill. Each group member uses it themselves; some targets vanish after a use. (Reported by players)
- Frozen Assets, Freebot Refuel, Due Process, Rocket Rescue, Researcher Rescue, Overgrowth, Taming The Forest, Last Man Standing, and Survival of the Fittest: the quest ability is now on the tracker, and using it on a target counts. (Reported by players)
- Garbage Collection: a Corrupted Cankertail you kill now leaves a body to rig with explosives, and only rigging counts. In a group, every member with the quest gets a body. (Reported by players)
- Opening Doors: if you had read the lab's datacubes on an earlier run, the teleporter to the Genesis Chamber stayed dark. They now count as soon as you reach their room. (Reported by players)
- The ways into and out of Drybore Hollow, the Keyuri Catacomb, the Dustrunner, Grimbone Tomb, and Lightreach's cellar now work, so the quests inside can be done. (Reported by players)
- The Emissary: one of the three secret agents is enough to meet Avra Darkos, and Special Agent Boyd at her lair's entrance takes you back out. In Escape from Junction Snowshadow, Boyd at Thermock Hold now takes you to Avra. (Reported by players)
- The Sunken Temple: the Eldan Terminal now takes you to the circuit controllers, and powering the generator brings you back. You have two minutes; use the terminal again if you run out of time. (Reported by players)
- Rusty and Bolt are outside Exo-Lab 14 again for Power Struggle and Closing the Circuit, and quest givers and other people of a quest who are killed come back after a minute. (Reported by players, community contribution)
- Supply Drop in the Crimson Badlands: lighting a Rations Flare now brings in the cargo ship, and you defend its crates. At the western flare, some of the Dregs try to carry the crates off. Afterward you collect the rations. (Community contribution)
- Opening Doors: the entrance no longer throws you out, Drusera stays after a skipped scene, the lab's characters speak, and a fall or death in the Genesis Chamber returns you to its teleporter. (Reported by players, community contribution)
- Opening Doors: the two transfers go in either order, and the Dominion quest is handed in to Chancellor Juro in the Enigma Chamber, no longer beside the portal. (Reported by players, community contribution)
- Leave No Man Behind: a hacked panel opens its pen, the four captives run out, and all four count. Kendra Fellrock leaves her cage and thanks you. A failed hack sets off an alarm and brings a sentry. (Reported by players, community contribution)
- A Rose Forgotten in The Defile no longer moves on by reading one journal again: four journals, a tracking device that shows the way, a wave defense, and Doctor Rose herself lead through the quest. (Reported by players, community contribution)
- HOLDOUT: Stop the Scouts in the Crimson Badlands: investigating the Perimeter Alarm brings the enemy scouts in five waves, led by an officer in the last. Being near the alarm no longer finishes the quest. (Community contribution)
- Electrical Disturbance: the World Destroyer Control Panel brings its four waves of Scarhide, and the Surge Beacons come down as you place them. Both overlooks are reached on foot or mounted, up the rock beside them. (Reported by players, community contribution)
- The Never-Ending Corruption: the Crumbling Floor above the Nursery in Blighthaven breaks under you, the teleporters inside lead from room to room, and the Surface Portal leads back out. (Community contribution)
- Xenophobia takes samples only from the Spineridge Agents and their minions, one from each kill. Purging the Truth(bound) counts the Truthbound cultists. (Reported by players, community contribution)
- After you hand in The Deathbringer's Sword, the wild Torine of Wilderrun leave you alone, also if you did so before, and Deathbringer Kala now gives you the sword herself. (Reported by players, community contribution)
- Unlikely Heroes: only one Kit Brinny stands in Thayd now. (Reported by players)
- All Broke Up: the quest direction leads to Gizmo's parts, which lie on the rocks again, and the Grapply Hook on the quest tracker pulls them down. (Reported by players, community contribution)
- Frozen Dinners in the Northern Wastes: the Stolen Supplies can be collected again, and the Signal Flare now starts the defense of the crates against four waves of Skeech, for both factions. (Reported by players, community contribution)
- Pell Interrogation: the captive Pell is back in the cage at the XAS Forward Camp in Galeras, rants at passers-by, and gives the quest, and only one Lead Scientist Armin stands in the camp. (Reported by players, community contribution)
- Experiment Extermination: inspecting the Animal Carcass now brings Lucy Lazarin's escaped experiments in three waves, and the Failed Experiment grows as you wound it. (Reported by players, community contribution)
- The Storm's Power can be finished again: the Primal Storm Emitters stand on the twenty posts of the Stormseeker Commune, and any thirteen of them are enough. (Reported by players, community contribution)
- Welcoming Committee in Western Grimvault is a fight now: activate the Platform Control Panel and hold out against waves of wired beasts while constructs leave the pod. (Reported by players, community contribution)
- Perfect Blemishes and Components for Life in Blighthaven work as they did on the live servers: deploy Terrain Tremors in the holes at the quest markers, and Grimwort comes up for both factions. (Reported by players, community contribution)
- Farside's Bounty Boards now stand in the camps of the faction whose jobs they offer. Four of them stood beside Big Graw before.
- Power Denied and Cut Off the Source on Farside can be finished: one broken primal crystal completes its whole step and is seen to shatter. (Reported by players, community contribution)
- Buried Shinies! Exploding Mines! in Malgrave: the mines now explode and throw you into the air, and digging up a dirt pile uncovers a treasure to take or a Venomtip Lootback that attacks. (Reported by players, community contribution)
- A Purer Form and Upstairs Management: the Pure Loftite Crystals of Shardspire Canyon can be taken by touch. They break, launch you into high jumps for 30 seconds, and count for the quest. (Reported by players, community contribution)
- On Record in Malgrave: the Protostar Formbot now asks its four quiz questions and comments on every answer, where a click on it used to be enough. (Reported by players, community contribution)
- In Symptoms May Include and Reckless Research in Wilderrun, Researcher Anton now stands in the forcefield, and the test plays out with its effects, its voices, and what it leaves behind. (Reported by players, community contribution)
- You can pilot the drone and use its action bar to reach the targets in Rocket Surgery. (Reported by players, community contribution)
- In Gates of Fire, you can fight from the Flank Tank and call another if yours is destroyed. (Reported by players, community contribution)
- Both factions can pick up the fallen soldier's jetpack and use its abilities to climb and escape in Mutually Assured Destruction. (Reported by players, community contribution)
- Both potions in Crafty Critter now transform you, and the ICI agents stand by their explosives. (Reported by players, community contribution)
- In GOOPed!, constructs stay in the fight after a cannon hit. The shot's circle stays where you aimed it. (Reported by players, community contribution)
- In Little Barrels of Death, the barrel that gives you the quest counts toward your goal. Standing in a spill poisons you. (Reported by players, community contribution)
- In Wigwalli Treasure, the dig button appears when the meter reaches the halfway mark. (Community contribution)
- In Western Grimvault, the Eldan Circuits in Power Corrupts and the Cage Override Consoles in Big Game Hunters lower their containment fields. (Reported by players, community contribution)
- The Lopp Groomsmen play their scenes and give credit when you speak to them, even if your count was stuck. (Reported by players, community contribution)
- Quest marks now appear beside the names of targets in Neurotoxin Samples, Toxin Feeders, Yeti Extermination, Xenophobia, and Purging the Truth(bound). (Reported by players, community contribution)
- Airshrooms in Wilderrun launch you and give credit for Gotta Bounce. (Reported by players, community contribution)
- You get credit in Bringing in the Harvest when you touch a bingberry, so passing above or below it no longer counts. (Reported by players, community contribution)
- You can rescue Scout Furlo from the fourth Stonetusk mammodin you defeat. In the two ooze rescue quests, the person you are looking for appears when you defeat the fifteenth ooze. (Reported by players, community contribution)
- In Light at the End, you get credit for entering the hidden alcove in the Ethereal Cavity. Defeating the corrupted target once is enough in Viral Antibodies and Contamination. (Reported by players, community contribution)
- In Kill the Double Agent, Agent Zero and Agent Lazilo speak and then attack. In Double Trouble and Strange Brew, you get credit when you defeat the last member of the group. (Reported by players, community contribution)
- More quest objects appear where several stand close together, including Derelict Silo Eggs and Tanglevine Cage Doors. (Community contribution)
- You can pilot the projectionbot to make copies in Dominion Reserves and send detonators to the wall in Detonator Duplicates. (Reported by players, community contribution)

**Instances**

- Random dungeons from the Content Finder pay the bonus it shows, in all six dungeons. Below level 50 that is less than before, as it grows with your level. (Reported by players)
- Normal adventures and prime runs for which the Content Finder shows no bonus no longer pay one. A dungeon closes five minutes after its last goal, and leaving it is final. (Reported by players)
- Creatures that a boss summons again and again in an instance no longer give experience.
- The Gauntlet: the shuttle's airlock door and the gates between the arenas now stand open. There, in Rage Logic, and in Deep Space Exploration, a player who dies, reconnects, or joins late is taken to the group once it has moved on. (Reported by players)
- Walking into the portals of the Ruins of Kel Voreth and the Sanctuary of the Swordmaiden now opens the entrance window. (Reported by players)
- Infestation: the vents of the Blue Sparrow now appear as soon as a player moves on from the start, whichever way they walk, so the airlock to the cargo ship can be opened. (Reported by players)
- They Came from Fragment Zero!: the search for Captain Hugo now counts anywhere in the Life-Overseer's Creche once the whole group is inside, so he can be freed after the Life-Overseer's defeat. (Reported by players)
- The boss order in Ultimate Protogames is now fixed. Slimy Feast comes first, Bev-O-Rage second, and Hut-Hut last. (Community contribution)
- In Fragment Zero, Captain Hugo leaves the door when he runs for the ship. In Crimelords of Whitevale, freed hostages no longer appear twice. (Reported by players)
- In Skullcano, defeating a Jailor frees the prisoners even if the Jailor's body falls to a lower floor. In Redmoon Terror, the Shredder's stacking debuff now lands with five stacks instead of one. (Community contribution)
- The force fields in the Slaughterdome and the gates of Walatiki Temple open for both teams when the fight begins. (Reported by players)

**World**

- Turret Short Circuit, Cooking with Fire, Burn the Bodies, Tar and Feather, and both Disarming Fingers challenges now start when you use the object that belongs to them, instead of appearing in the log when you enter the area. (Reported by players, community contribution)
- Collecting hearts for Elemental Grab Bag and feathers for Feather in Your Cap now counts toward the correct challenge. (Community contribution)
- The Air Vent in the wreck at Wilderrun's Ancient Crash Site now takes you outside. (Reported by players)
- The Primal Air Vortices of the Bloodtalon Perch in Deradune throw a player who steps into one high into the air, and the landing is safe. (Reported by players)
- The mines of Demolitions Disposal in Whitevale go off when you step up to them, Snap Traps in Celestion hold you inside the trap, and the crate of Citizen Concerns goes off on delivery and knocks you down. (Reported by players)
- The traps in Wilderrun spring: step on one and it closes around you, holds you for three and a half seconds, and hurts you. (Reported by players)
- The Garden Gate in Thayd opens. (Reported by players)
- The jump platforms at Exanite Resonance Tower and the Angled Trampoline in Star-Comm Basin launch you. (Reported by players, community contribution)
- A player on a platform that disappears is no longer moved to the edge of the world for a moment. (Community contribution)
- When you leave your mount in the middle of a fall, with the mount key or at the border of a zone without mounts, you now keep falling instead of stopping in the air first. (Community contribution)
- More quest characters and objects face the direction shown by their placement markers, and creatures face their original direction when they respawn. (Community contribution)
- Creatures of a seasonal event work as they should when the event begins while the server is running.

## 2026-12-24: 1.2.10: The Contributors release: about a hundred class AMPs, 18 quest battles, the whole Hycrest Insurrection and story cinematics

> 🔧 **Hotfix 1.2.10.2** (2026-12-25)
>
> - Correcting a mistake on the sign-up page no longer uses up your sign-up attempts, and more people can sign up from a shared connection.
> - Entering a house with a lot of decor no longer disconnects you or leaves you stuck on a loading screen.

> 🔧 **Hotfix 1.2.10.1** (2026-12-24)
>
> - Soldiers can start holdouts again. Since 1.2.10, a holdout stopped the moment a Soldier began it. One that got stuck this way starts afresh the next time a Soldier uses it.

### ✨ New Features

**Engineer**

- With the Self-Destruct AMP, a bot that is killed now explodes and hits up to five foes around it. (Community contribution)

**Everyone**

- Nine more housing plugs work: the Firework Launcher, Large Training Grounds, Exile and Dominion Holograms, Tiki Lounge, Hobo Train, Rocket Platform, Ferris Wheel and Containment Unit. (Reported by players, community contribution)
- The Corrupted Laboratory plug works too, and its quest Batteries Not Included can be completed. (Reported by players, community contribution)
- The Cute and Cuddly Pack can be bought with Omnibits, for 1,350. (Community contribution)
- Add-ons can show how many players are waiting in the group finder for each dungeon, adventure and expedition. For dungeons and adventures they can also show the missing roles. Only numbers are shared, never names. (Community contribution)
- On a Mac, now in testing, an installer script sets up the game and makes an application to start it from. (Community contribution)

**Instances**

- Outpost M-13 plays its arrival cinematic when you land on the asteroid and its departure cinematic when you leave by the shuttle's ladder. (Community contribution)
- Infestation plays its arrival cinematic when the mission begins, ending with your group aboard the ship, and its departure cinematic when you leave after finishing it. (Community contribution)

**World**

- Crimson Isle plays its story cinematics: the shield generator, the Dominion invasion and the escape before you land in Deradune. The arrival cinematic shows the drill landing instead of an empty scene. (Reported by players, community contribution)
- Levian Bay plays its story cinematics: the activation of Star-Comm Station, Artemis Zin unlocking the Elder Cube, and the escape before you land in Ellevar. (Reported by players, community contribution)

### ⬆️ Improvements

**Protostar Winterfest**

- Protostar's SuperMall stays closed this Winterfest; we're saving it for next year's. This Winterfest, the teleporter in Illium's Parade Grounds is decoration. Papa Phineas still offers its quest, but it can't be taken yet. (Reported by players)

**Everyone**

- The sprint meter refills smoothly instead of in jumps. (Community contribution)
- More conditions of quests, abilities and items are checked as in the original game, such as path mission progress, achievement steps and a certain creature being nearby. (Community contribution)

**Quests**

- In We Built This Sentry, Brawn and Brains and Hazard Pay, the attackers now go for those you protect. The Turret Control Board of We Built This Sentry shows the turret come in and fire. (Reported by players, community contribution)
- In A Vigilant Defense the defenders arrive hurt, and some dagun open with special attacks. (Reported by players, community contribution)
- Handing in a quest tells you in the chat how much money you received, after the Quest Completed line. About a quarter of the quests pay one copper more, as their amount is now rounded. (Community contribution)

**Instances**

- The Hycrest Insurrection can be played to its end: every stage can be reached and finished. (Community contribution)
- The Hycrest Insurrection starts as in retail: aboard the flying drop ship, with the Caretaker and Vice-Marshal Dawson, and a rocket pack jump down to the barn. (Community contribution)
- In the Hycrest Insurrection, Vesna, Ayita and Lysion wait at the rally points and argue for their missions while you vote, and the characters speak during the missions and after the finale. (Community contribution)
- In the Hycrest Insurrection, Dominion patrols, guards and citizens stand on the fields and in the town between the stages. (Community contribution)
- Normal expeditions now bring players above the expedition's level down to it, stats and gear included, as dungeons and adventures from the Group Finder do. Kill experience still goes by your real level, so it is little or none there. (Community contribution)
- In the Ruins of Kel Voreth, Grond the Corpsemaker on normal difficulty follows his retail rotation for the whole fight: Bellow, Scratch Itch and Thrash every 30 seconds, with Mutilate below 40% health. (Community contribution)

### 🔧 Fixes

**Protostar Winterfest**

- Snowtron Smash in Thayd and Illium can now be won, also alone: while a run is on, everyone in the ring has a Toss Snowball button on the event tracker. Its music plays only for those taking part, no longer as far away as Auroria. (Reported by players)
- Commercial Caroling can now be completed: during Winterfest, every home open to visitors has a caroling microphone by its entrance for those with the quest. Any six homes of other players will do; if one has none for you, the chat says so.
- Snowblower Stoppage: the Snowblowers hanging over Thayd and Illium can now be jumpstarted, and enough of them can be reached from the ground. The power suit's Jet Boost throws you up and forward in Legion's Way and Fortune's Ground. (Reported by players)
- Snowblower Stoppage: the Power Suit comes off when the last jumpstart is done or when you leave Illium or Thayd. Its stand stays in view until the work is done, so you can put the suit on again and go on where you were. (Reported by players)
- A Frosty Request can be completed: the snow mound grows into a snowlopp as you build it, and the finished snowlopp stands beside Avanti. (Reported by players, community contribution)
- A Winterfest quest you finished in time can still be handed in after Winterfest ends. The character who takes it in stays for you until you have handed it in.
- When Winterfest ends, players who are standing on the snow or the decorations in Thayd and Illium, or who logged out there, are placed on the city floor.

**Everyone**

- Aurin men's ears match their hair color. A character saved with an option the creation screen does not offer gets the first offered one instead of missing body parts, and the stylist no longer refuses some looks without a word. (Reported by players, community contribution)
- At home, people, animals and other usable decor now stand where you placed them. (Reported by players, community contribution)
- At home, Holo-Target dummies can be attacked, the Vending Machine sells food and medicine, the Storage Unit opens your bank, and the Training Grounds have a target dummy to practice on. (Reported by players, community contribution)
- The Wishing Well on a housing plot can be used: one wish a day for love, riches or fame, each bringing a pet, a letter, a visitor or a little money. (Reported by players, community contribution)
- Super Brawl!, Climbing the Pyre, Ice-Shaper's Prize and Squirg Run can be played on their housing plots, and a plot whose plug is replaced no longer keeps units of the old one. (Reported by players, community contribution)
- Tower Defender at the Osun Foundry, Making It Snow at the Protostar Snowfield, Blasted Landscape Onslaught! and Trench Battlefield can be played on their housing plots. (Reported by players, community contribution)
- Forms, vehicles and carried items show their own abilities in place of the action bar. (Reported by players, community contribution)
- This Ain't No Bathtub Hooch! on the Moonshiner Cabin tells you to use the spigot once you have stomped the grapes, where its count seemed to be stuck. (Reported by players, community contribution)
- The arrival platform of every housing plot has its renown vendor again, and the Housing Model hologram in Thayd and Illium takes you to your plot. (Reported by players, community contribution)
- The Stuck window no longer offers a way to your housing plot before level 14. Decor you use before then stays in your bags. (Reported by players, community contribution)
- The Communities tab of the visit window now opens; it lists no communities yet. (Community contribution)
- Mount flair now shows on your mount or hoverboard, also when you change it while riding, and riders sit correctly on the Grinder and other bikes, hoverbikes and spider mounts. (Reported by players, community contribution)
- Nameplates of other players show the right maximum health after a rally or while mentoring, and their shields are shown. (Reported by players, community contribution)
- Rejuvenating Rain, From the Grave, Urgency, Meltdown, Final Salvo and My Turn now affect the allies or enemies around you. (Community contribution)
- A creature keeps its target when two players have equal threat, and effects that answer a Taunt or Intimidate, such as the Fearless rune, now work. (Reported by players, community contribution)
- Jumping toys such as Sky High lift the player who uses them, and the gas vents of Star-Comm Basin throw up the player who opens one. Both land you safely.
- A character whose connection is lost in mid-air returns to where it last stood, also when riding.
- A rare disconnect while the game was barely drawing is fixed.

**Engineer**

- The Bruiserbot's Blitz works: the bot leaps to the target, interrupts and hits the foes around it, and taunts them into attacking the bot for 4 seconds. (Community contribution)
- Bots have as much health as you do and take little damage from area attacks. Enemies can hurt them, and a bot that dies can be summoned again. (Community contribution)
- The Artillerybot's Barrage works: the bot fires on your target and the enemies around it for 3 seconds. (Community contribution)
- Engineers can summon their bots during PvP matches, and the bots fight on their owner's side.
- Artillerybot, Bruiserbot and Repairbot now give you and the bot their Tier 4 bonus while the bot is out. (Community contribution)
- Code Red pulls creatures to you and takes threat from the two nearest allied players, also when bots are nearby. Hyper Wave raises your threat. (Reported by players, community contribution)
- Bio Shell and Ricochet at Tier 5 are instant between 30 and 70 Volatility. Mortar Strike at Tier 5 is free after a Target Acquisition hit, and Target Acquisition at Tier 9 hits extra foes. (Community contribution)
- Unstable Volatility bursts reliably on every third direct hit, including when several hits land at the same moment. (Community contribution)
- These AMPs now work: Keep on Truckin', Bust and Move, Hardened Resolve, Defense Protocol, Helpin' Hand, Survival Instincts, Blast Back, Shrapnel Rounds, Turn the Tables, Keep it Moving and No Pain, No Pain. (Community contribution)
- These AMPs now work as well: Deft Restoration, Can't Touch This, Reckless Dash, Keep up the Pace, Exploit Weakness, Boosted Armor, Reflexive Actions and the stance AMPs. (Community contribution)
- Cruisin' for a Bruisin', Extra Hurtin', Razor's Edge and Volatility Rising now work while your Volatility is between 30 and 70. (Community contribution)

**Esper**

- Telekinetic Strike and Mind Over Body give their Tier 4 bonus when you stand still for the full cast, and Pyrokinetic Flame is instant at 3 Psi Points. (Community contribution)
- The Inspirational Charge AMP grants its Empower, which shortens Telekinetic Strike and Mind Over Body. (Reported by players, community contribution)
- The Companion summoned by the Companion AMP heals the most injured ally near it, including you, also in mixed-faction groups, battlegrounds and arenas. (Community contribution)
- The Figment summoned by the Figment AMP uses its own magic attack once per second, as its tooltip says. Before, it used a generic creature attack every two and a half seconds. (Community contribution)
- At Tier 8, Spectral Swarm's Phantoms that have bitten a foe explode when their life runs out, damaging nearby foes. (Community contribution)
- These AMPs now work: Defensive Maneuvers, Superiority, Stand Strong, Bounce Back, Refund, Duelist, Build Up, Focus Mastery, Iron Reflexes, Molasses, Spectral Shield, Payback and Feedback. (Reported by players, community contribution)

**Medic**

- Acerbic Injection now Roots the Medic for 2 seconds while it heals, as its tooltip says. (Community contribution)
- Emergency now protects allies as they come within 15 m of you, and stops when they leave. (Community contribution)
- Critical Priority works: when you or a member of your group lands a Multi-Hit on a foe you have marked, whoever landed it gains increased critical hit chance for 8 seconds. (Community contribution)
- These AMPs now work: Surgical, In Flux, Victory Spark, Quick Dodge, Stay With Me, Energy Pulse, Regenerator, Attrition, Health Probes, Defense Mechanism and Weakness into Strength. (Reported by players, community contribution)
- These AMPs now work as well: Invigorating Shields, Reboot, Hypercharge, Concerted Effort, Amorphous Barrier, Core Damage and Antigen Isolation. (Reported by players, community contribution)

**Spellslinger**

- These AMPs now work: Surge Damage, Piercing Shots, The One, Healing Aura, Urgency, Clarity, Holy Roller, Speed of the Void, Killer, Flame Armor, Frost Armor, Locked and Loaded, Readiness, Danger Danger and Spell Armor. (Community contribution)
- These AMPs now work as well: Evasive Maneuvers, Reorient, Burst Power, Hyper Shield, Shock and Awe, Deadly Chain, Headhunter, Fury, Desperation and Void Stone. Void Touch lasts longer, as its bonus says. (Community contribution)

**Stalker**

- Taking damage now breaks Stealth, also the stealth a Settler's Cloaking Technology station gives. With the Assassin AMP, a Stalker's Stealth holds through damage after its first 3 seconds. (Community contribution)
- Neutralize now raises its Suit Power cost with each use, the Stalker's Suit Power cost AMPs now reduce Suit Power costs, and the Spellslinger's Path cooldown AMP now shortens the Path action's cooldown. (Community contribution)
- Attacks from stealth give their stealth bonuses: Frenzy's absorb, Nano Field's Guard, the Blood Rush buff, and the stronger hits of Neutralize, Impale and higher-tier Shred. (Reported by players, community contribution)
- The Unfair Advantage AMP lowers the Suit Power cost of attacks used from stealth. (Reported by players, community contribution)
- Preparation gives its critical hit and deflect buff when its channel ends, even if you end it early by dashing or casting something else, and no longer breaks stealth below Tier 4. (Reported by players, community contribution)
- Fatal Wounds deals its first tick as soon as it is applied, and each Stalker keeps their own Fatal Wounds on a target instead of replacing another Stalker's. (Community contribution)
- The Stalker's Clone slashes three times every 1.25 seconds, uses Precision Strike every 5 seconds, and pounces on and snares a target that is out of its reach. (Community contribution)
- Amplification Spike restores health equal to the maximum health it adds. With Make It Rain, you can pick up your Suit Power Sparks, and each restores 20 Suit Power. (Community contribution)
- These AMPs now work: Dash for Heals!, Can't Stop This, Left in the Dust, Boost, Brutality Mastery, That's All You Got?, Riposte, Iron Man, Strong-Legged, Devastate and Keep Up. (Community contribution)

**Warrior**

- The Fury AMP now grants Empower when you take damage, up to five stacks. (Community contribution)
- Tier 8 Whirlwind now deals its opening damage to up to five of the farthest enemies and pulls them to you. The pull does not move enemy players. (Community contribution)
- At Atomic Spear's Tier 5, each Glance adds to the next Atomic Spear's damage. The damage Empowers of Electro-Drill and Atomic Slash now apply. (Community contribution)
- These AMPs now work: Speed Burst, Kinetic Fury, Kinetic Buffer, Full Defense, Radiate, Killing Spree, Bust Out, Fortify, Energy Banks, Overwhelming Presence, Anti-Magic Armor and Kinetic Amplifier. (Community contribution)
- The Combat Tactics and Can't Stop, Won't Stop AMPs now change the abilities they name. (Community contribution)

**Paths**

- Settler builds put up their vendors, banks, mailboxes, guards and stations. Station buffs stay on, stations are used by clicking them, and the Friend or Foe field hurts foes. (Reported by players, community contribution)
- Vendors that Settlers build, such as the Tech-Totem vendor, and some other vendors and reputation quartermasters sell their own goods instead of a generic list. (Community contribution)
- A settler resource node can give two parts at once, with a lower chance, and a gathered part that is a tradeskill material goes straight to the supply satchel instead of the bags. (Community contribution)
- All eight Lopp Burrows are in Crushstone Cavern for Buried Treasure Seekers. A rescued Lopp emerges from each one. Four more path missions have all their units, and Soldiers see their own faction's beacons. (Reported by players, community contribution)

**Quests**

- In Deep-Fry Everything and other collection quests, creatures drop quest items, often several at once, and picking them up advances the quest. Loot that would fall out of reach from an upper floor stays on that floor. (Reported by players, community contribution)
- So, Ye Wanna Be a Pirate can be completed by both factions: the Pugilists, the Drunkards and Ish'amel's Leaky Blimp are in place, and each piece you steal improves your disguise. (Reported by players, community contribution)
- Fallen Stars, the daily in The Defile, can be completed by both factions: all members of the band can be found, a new lead can be chosen, and the show plays at the end, followed by a concert in the camp. (Reported by players, community contribution)
- Breaching Security in Exo-Lab 14 works again: the Avatar Control Panel stands in the lab, the Purifiers come out when it is used, and Security Avatar Shutdown can be completed. (Reported by players, community contribution)
- Calling the Arkship: the Secret Door on Mount Tempest takes you down to Tempest Refuge and back up, Technician Nanci tries her radio before the first step is done, and Sergeant Kara brings her troopers. (Reported by players, community contribution)
- Disguises turn your character into the creature they name, such as the Veggie Disguise in Celestion. (Community contribution)
- Striking Morale ends in a 90-second defense that starts when you replace the Crimson Legion Battle Flag. Blue Exile standards take the places of the red banners you swap. (Reported by players, community contribution)
- Rowsdower at Stake: only wild Rowsdowers can be rounded up, and they follow you to the Hitching Post. Securing them there starts a fight with Tanglemore Munchkins and a Chomper, and winning it removes Rowsdower Rounded Up. (Reported by players, community contribution)
- Darkspur Karaoke: the microphone makes you sing on the Speakeasy's stage, and the bar brawl that follows sends four waves of Darkspur at you instead of completing by itself. (Reported by players, community contribution)
- Heresy Cubed in Malgrave: investigating the idol starts the attack it warns about, four waves of probes. Standing beside it no longer completes the quest. (Reported by players, community contribution)
- The Underground Evil in Malgrave: using the Thumper draws out waves of Rockshells and their boss, Vile Mineral. Walking up to the Thumper no longer completes the quest. (Reported by players, community contribution)
- Terminated! in Deradune has its fight: the Eldan Power Controller starts a two-minute defense against waves of terminites, and the Eldan Fail-Safe burns the Terminite Queen behind the glass. (Reported by players, community contribution)
- Gruesome Secrets: investigating the corpse beside Agent Marcus brings four waves of assassins, and the objective is done once they are beaten, not on arrival. (Reported by players, community contribution)
- In Adventures in Archaeology in The Defile, your scientist travels with you, works and talks at each stop, and is attacked at two of them. Before, visiting the places was enough. (Reported by players, community contribution)
- In Treacherous Territory, examining the poisoned spirit-walker starts the Stormseekers' attack: a cutscene, four waves to beat, and the High Priest's parting words before you hand the quest in. (Reported by players, community contribution)
- Trial of Strength in Wilderrun is a real trial now: grasp the ceremonial sword and beat four waves of Vigilant challengers, who yield instead of dying. (Reported by players, community contribution)
- In Yatish's Ultimatum, planting the Lopp banner brings five waves of attackers, and walking up to the spot no longer completes the step. (Reported by players, community contribution)
- Players without the quest can see a quest defense's window by hitting one of its attackers. (Community contribution)
- Artemis Pinned and Walking into a Trap: the lost datachron is no longer collected on accepting the quest. Using it starts a defense against four waves, and the objective is done once they are beaten. (Reported by players, community contribution)
- Recognition of Faith in Ellevar: collecting the Provisions brings the wildlife you defend them against, in three waves. (Reported by players, community contribution)
- Sanctuary Enshrined: using a stone starts its defense, with two waves of attackers and Tender Kaiya binding the stone, and the step is done when they are beaten. (Reported by players, community contribution)
- Dark Moodie Magic in Deradune: using the Altar Focus calls a Ghostly Witchdoctor who raises Ancient Skeletons in three waves, as in retail. (Reported by players, community contribution)
- In Too Deep: unlocking the cryo pod in Southern Grimvault starts a defense of three waves, for Exiles and Dominion. The girl in the pod speaks and runs off afterwards. (Reported by players, community contribution)
- Blademother's Refuge: using the Torine Trialstone starts the trial, three waves with a clock as in retail, and handing the quest in plays Tresayne Toria's cutscene. (Reported by players, community contribution)
- The Calmwater Ritual has its ritual: stay in the circle for its full length and avoid the lightning, while the chanters call the storm and the gongs are played. (Reported by players, community contribution)
- Nature's Nightlight: fireflies are collected by jumping through the swarms, not by reaching the area. The challenge Chasing Fireflies counts them too. (Reported by players, community contribution)
- Not On My Watch: wounded soldiers you talk to follow you, one at a time, and count when they reach the medical station. Standing there alone no longer completes the quest. (Reported by players, community contribution)
- Spatial Anomaly on Crimson Isle and in the Northern Wilds: the anomaly flies up the rock and leaves residues that let you jump after it, and the quest is done at the top. (Reported by players, community contribution)
- An Eight-Legged Heel-Turn: Kit Brinny (Exile) or Corrigan Doon (Dominion) appears when you free them from the web and takes the quest in. The Sticky Ball of Spider Silk swings you up to the Queen's Den. (Reported by players, community contribution)
- WANTED: Bashing the Beastlord completes when Beastlord Renkel dies, not when one of his pets does. (Reported by players, community contribution)
- Burn Them Out in Malgrave: the belongings to set on fire now lie beside the Dreg tents and the storage house, instead of in circles in the open. (Reported by players)
- Into the Undertow: jumping into the crystallized water around Silverscale Station now gives a sample, so you no longer need to take them all from Ikthians. (Reported by players)
- The Gatekeeper in Wilderrun: once the access nodes are repaired, the teleport pad in the Strange Glade takes you down into the Luminai Hybridization Complex, and the pad inside takes you back. (Reported by players)
- Enemy at the Gates in Wilderrun: the Banner of Trials now calls Deathbringer Kala to the fight, also right after another player has defeated her. A Kala it calls counts for the quest and gives no experience or loot. (Reported by players)
- Torine Battlecall is no longer offered, as nobody takes it in. If you have it, walk up to the Torine Pumera Relic in Giant's Wall and it completes. If you were stuck on speaking to Dorian, it completes at your next login. (Reported by players)
- Quests of a live event such as Shade's Eve are offered only while the event is on. One you already have stays, but once abandoned it is gone until the event returns.
- Using something nearby while a quest's defense is running no longer breaks the zone for everyone in it. (Community contribution)

**Tradeskills**

- Weaponsmiths, Armorers, Outfitters and Tailors can take the daily work orders for Training, Prototype and Capstone gear. Bring six of the item an order names in your bags; the hand-in takes them. Each order can be done in one town a day. (Reported by players)

**Instances**

- The Hycrest Insurrection: its missions no longer get stuck, All Aboard has its train, Raid Warning, Breach of Protocol and Priority Target play as they did in retail, and the adventure awards its achievements. (Community contribution)
- In Ultimate Protogames, /c stuck and resurrection bring you back to the room your group is in instead of the lobby. (Reported by players, community contribution)
- In Ultimate Protogames, a room begins when a player steps out of the starter ring, as in retail, not a few seconds after arrival. Bev-O-Rage and Slimy Feast can come in either order; Hut-Hut is still last. (Reported by players, community contribution)
- In the Ruins of Kel Voreth, Grond's cages now kill the fleas they catch, and his flea waves follow a recording from retail. (Reported by players, community contribution)
- In Skullcano, Bosun Octog now throws Monkey Mines only on veteran difficulty. On normal difficulty you can earn gold without Bury the Bosun. (Community contribution)
- In Protogames Academy, Invulnotron no longer auto-attacks on normal difficulty; his casts are all he does. (Community contribution)

**World**

- The Eldan Teleporter at the north end of the Elder Vault now takes you up to Surfskitter Cave as often as you need, so you can always get back to Greyshore. (Reported by players)
- Kills now raise only the reputation of the zone they happen in, and some areas, such as capital cities, give none. Reputation gains now stop at 32,000 (Beloved). Reputation you already have is unchanged. (Reported by players)
- The challenges Veggie Delight, Speeder Beater, Shifting Priorities, Here Comes the Boom, Defusing the Situation and Waterlogged now count what you gather, disable, defuse or rescue. Veggie Delight takes 12. (Reported by players)
- Creatures that respawn no longer keep ability cooldowns from before they died. (Community contribution)

## 2026-12-23: 1.2.9: Creatures fight with their own weapons, even more Winterfest in Illium, plus ten more housing challenges and 71 quest, class, instance and world fixes

### ✨ New Features

**Protostar Winterfest**

- Thayd and Illium have their Winterfest sky while Winterfest is on.
- Three districts of Illium, its arrival plaza among them, and one of Thayd now show their Winterfest decoration, and shoppers stroll around Papa Phineas in both capitals. The rest of Thayd and Illium follows in a later release.

### ⬆️ Improvements

**Quests**

- The two defenses of Last One In, Shut the Door show the holdout window with its clock and the ring on the floor, the security units appear in front of the doors, and the consoles and the Caretaker react to the fight. (Reported by players, community contribution)
- More probes stand in the Diluvian Depths for Restore Default Settings. (Reported by players)

**World**

- The first version of the Genesis Key, once sold by the Elder Gem vendors, becomes the newer key that quests give, for characters of level 50. It stays where it is: worn, in your bags or in your bank.

### 🔧 Fixes

**Everyone**

- Taking off an equipped bag no longer loses an item, for bags in the inventory and in the bank. Taking a bag off now takes one free slot for the bag itself. (Reported by players)
- Repairing a broken weapon or armor piece you are wearing restores its stats right away, without re-equipping it. (Reported by players, community contribution)
- Grenades and other throws you aim at the ground now hit around the point you aim at, no longer around yourself.
- Meditate and Recharge now restore Focus, and the Warrior's To the Pain now heals you for half your maximum health when it saves you, then drains 2.5% of it per second for 10 seconds. (Reported by players, community contribution)
- The Unyielding (Warrior) and Balanced (Stalker) AMPs now prevent Daze, as does the Steadfast rune's buff while it lasts. (Community contribution)
- Switching action sets with the arrows in the Action Set Builder no longer says you are in combat when you click quickly. (Reported by players, community contribution)
- With two extra action bars from effects active at once, such as two suits, the buttons now cast what the visible bar shows. Engineers: dismiss your bot before you put on a suit with its own bar. (Reported by players)
- Dungeon and adventure groups formed by the group finder now show each member's Tank, Healer or DPS role in the group frame. (Reported by players, community contribution)
- The path Upgrade Kits (path levels 15 and 30) and the daily login's Assorted Runecrafting Bag now open: your path's upgrade with a FABkit or a bag, and rune materials for your level. Expedition Merits also pay their bit of money. (Reported by players, community contribution)
- A Crafting Kiosk built on a housing plot now works as a crafting station, and a BBQ Pit as a cooking station. (Reported by players, community contribution)
- Medic! on the Medical Station, Intercept the Ikthians on the Flying Saucer, Dump Diving on the Garbage Dump and Evasive Maneuvers on the Protostar Hazard Training Course can now be played. (Reported by players, community contribution)
- Heart and Souls on the Spooky Graveyard, Steamglider Flurry on the Anti-Air Defense Tower and Eggbeater on the Webbed Wood can now be played. (Reported by players, community contribution)
- Top of the World in Shardspire Canyon, Stomping Grounds on the Magma Flow and Give 'Em the Boot at the Strain Maw can now be played. (Reported by players, community contribution)

**Engineer**

- The Repair Bot's attacks restore its owner's shield again. (Reported by players, community contribution)
- The Artillerybot's Barrage, the Bruiserbot's Blitz and the Diminisherbot's Strobe now make the bot attack. (Reported by players, community contribution)

**Esper**

- Mental Boon now heals you and nearby hurt allies and grants Nimble. Its Tier 4 Focus gain and Tier 8 healing bonus now work as well. (Reported by players, community contribution)

**Medic**

- Emission's fourth tier now costs no Focus while you have fewer than 2 Actuators, and its eighth tier gives its extra heal. Discharge's fourth tier now deals its extra hit after all ticks land. (Reported by players, community contribution)
- Collider's eighth tier: Gamma Rays, Quantum Cascade and the Medic's other attacks now detonate the Ionized stacks on their target for extra damage. (Reported by players, community contribution)
- Atomize's fourth tier: Multi-Hits now shorten its cooldown. Annihilation's fourth tier: each cast of Discharge, Collider or Atomize now takes a second off its cooldown. (Reported by players, community contribution)
- Restrictor's eighth tier now grants its Deflect Chance bonus, and Triage's eighth tier its Efficiency buff. (Reported by players, community contribution)
- Mending Probes' eighth tier now detonates the probes when they save you from death. Empowering Probes' eighth tier now restores extra health when your direct heals Multi-Hit. (Reported by players, community contribution)
- Extricate now pulls the members of your group it reaches to you. (Reported by players, community contribution)

**Spellslinger**

- Arcane Missiles now gives its Tier 4 and Tier 8 bonuses, and Rapid Fire and True Shot now give their Tier 4 bonuses. (Community contribution)
- Sigil of Recovery now heals allies who attack the marked target, and its Tier 4 healing bonus now applies. (Community contribution)

**Stalker**

- Changing your Nano Skin in combat now empties your Suit Power, as the game's own data has it. (Community contribution)
- The Battle Mastery AMP now grants its damage Empower when Suit Power drops below 30%, and the Suit Power regeneration AMP now triggers below 25%. (Reported by players, community contribution)

**Warrior**

- Menacing Strike now has its 30% chance to reset Rive's cooldown. (Community contribution)

**Paths**

- The teleport pad to Exo-Lab K58 in Whitevale works. Six more Explorer doors in Galeras, Whitevale and Auroria lead in and back out, among them the Reinforced Chua Tunnels. (Reported by players)
- The Scientist's Create Portal - Capital City now opens a portal that takes you to your capital. (Reported by players, community contribution)
- The Scientist scanbot now plays its scanning animation when it is close enough to what it scans. (Reported by players, community contribution)
- The Scientist scanbot now scans only when the Scan key or button is used, not as soon as something is targeted. (Community contribution)

**Quests**

- Defend the Gate and Ravenous Dusk now send their three waves of attackers, and the quest step is done when the last wave is defeated, not by walking up to the place. (Reported by players, community contribution)
- Gallow's Departed is a real defense now: talk to Chronicler Holt, then defeat the three waves of Throg's thugs who attack the memorial service. (Reported by players, community contribution)
- The Lifeblood Pool: talking to Alchemist Polovic starts the defense of the root, and the objective is done once its four waves are beaten, not on arrival. (Reported by players, community contribution)
- Illium: the door and the elevator to the Enigma Chamber work now, both ways.
- Drusera now waits in the Secret Ops Center in Thayd and the Enigma Chamber in Illium, so you can receive your Genesis Key. She can replace a lost one once a day.
- Dicey Deliveries: every class now sees the gift buttons, and the right gift counts. If you still wear the uniform from an earlier attempt, press "Remove the Outfit" and put it on again. (Reported by players)
- Taking a dungeon's quest right after loading in can no longer send you to the login screen when the last boss dies. (Reported by players)
- Finishing Evil from the Ether or Rage Logic now counts for its expedition quest, and an adventure on Veteran for its daily if that is already in your log. If a quest still shows 0/1, finish that run once more, then hand it in.
- Into the Flames can be handed in again: Toric waits just inside the Ruins of Kel Voreth, behind you as you arrive. Talk to him before the last boss falls. The one outside, who couldn't take the quest, is gone. (Reported by players)
- Five quests can be completed again: in The Black Hoods and Trial of Devotion walking up to the person counts; for the Squirg Cave munitions, Rallying the Troops and Bomb Threat use the ability shown on the quest tracker. (Reported by players)
- The missing explorers of Rescue Party in the Northern Wastes can be rescued. Missing quest givers and quest objects in the Northern Wastes, the Crimson Badlands, Farside and Star-Comm Basin are in place. (Reported by players)
- Inspecting Skullcano Island can be handed in at the Bounty Board where you land in Skullcano, and Expedition: Into Deep Space aboard the Galactic Observer. (Reported by players)
- Platforms now carry you up to the Corrupted Generators of Cutting the Power in Southern Grimvault. (Reported by players)
- In Running for Research the speed rings stand along the race to the Defile, and winning completes the step. Quests that ask for completed challenges, such as Five by Five and Challenge Accepted, make progress. (Reported by players)
- The Game's Afoot and Endgame in The Defile can be finished: reaching the Exanite Resonance Tower takes you to the traitor. (Reported by players)
- The Caretaker in The Defile now asks the security questions of Logical Security, so the quest can be completed. (Reported by players)
- The power drills of Wield the Lightning in Farside can be reached and used. Many quest objects in Farside, the Northern Wastes, Star-Comm Basin and the Crimson Badlands are no longer drawn twice. (Reported by players)
- The Alchemist's Notes in Ellevar and the Mask of Life in Wilderrun can be collected and start their quests. (Reported by players)
- Exanite Examination: using an Osun Ore Deposit now counts for the quest. (Reported by players)
- In Blinding Light in Ellevar, the cutscene of Calidor in the recombination machine now plays when you use the Exit Teleporter Panel. Step onto the teleporter beside the panel to leave the chamber. (Reported by players)
- Release the Hounds: a Deadstar Dagun Cage you open stays open, and the freed dagun goes along with you and attacks what fights you. (Reported by players, community contribution)
- Electrical Disturbance: the second Surge Beacon Placement now stands on its overlook, so the second beacon can be placed. (Reported by players, community contribution)
- Freedom at Snowshadow: the energy cages you free the prisoners from can be used where they stand in the compound. (Reported by players, community contribution)
- Over Easy: the Lopp Egg Cooker now appears as a quest ability, and using it roasts the Falkrin Eggs around you. (Reported by players, community contribution)
- Overnight Delivery: the signal flare now appears as a quest ability, and setting it off at the landing site completes the step. (Reported by players, community contribution)
- Gates of Fire: walking up to a Flank Point now secures it. (Reported by players, community contribution)

**Instances**

- In Protogames Academy, the gate of Wrathbone's arena opens once he is defeated, so everyone can reach the exit portal. (Reported by players, community contribution)
- Prime Evil from the Ether and Prime Outpost M-13 now spawn level 50 enemies instead of their normal-difficulty levels. (Reported by players, community contribution)
- If an instance is reset or closes while you are still loading into it, you are now sent back to where you came from instead of being left in an empty world or disconnected.

**World**

- Most armed creatures fight with the weapon they carry: swords, hammers and claws are swung instead of disappearing for a punch, and most with a rifle, pistols or a staff shoot from a distance instead of running up to punch. (Reported by players, community contribution)
- Swimming at the surface no longer uses up your breath. The breath meter goes down only while you are under water. (Reported by players)
- A creature that walks a patrol or wanders now stops when it is stunned, held or knocked down, and goes on from where it stood when the effect ends.
- Grapple and other pulls and knockbacks no longer move trees, ore nodes and other gathering nodes. (Reported by players, community contribution)
- Panels and switches now open the doors beside them in Wilderrun (the crashed ship in Torine Hunting Grounds and the Ancient Cave Door), Ellevar, Celestion, Galeras, Malgrave and Grimvault. (Reported by players, community contribution)
- The Air Vent at the Ancient Crash Site in Wilderrun lets you leave the wreck. (Reported by players)
- The runes on the floating islands of Surf's Way Up launch you. (Reported by players)
- At Bloodstone Landing in the Crimson Badlands, the scanbots are Exile ones again and no longer attack Exile players, and the Exile camps of the Crimson Badlands and the Northern Wastes have the Exile Tactical Uplink. (Reported by players, community contribution)
- In Exo-Lab 14, the small holograms of the Caretaker no longer sink into their bases. (Community contribution)
- One kill of a wanted creature such as the Crazed Zubblehead no longer completes the same bounty twice. (Reported by players)
- Opening a dye box or dye collection now tells you in chat which dye you learned. (Reported by players)

## 2026-12-22: 1.2.8: Ruins of Kel Voreth at full strength, world bosses that keep their schedule, DRED sign-in, and 26 quest, instance, housing and world fixes

### ✨ New Features

**Website**

- Bezgelor can now act as an OpenID Connect (OIDC) provider for another site, such as DRED, the addon management site.

### ⬆️ Improvements

**Everyone**

- Ruins of Kel Voreth plays as on retail normal: retail places, all four boss fights and the full damage of the game data, so bosses hit much harder. Creature heals now land in every zone: interrupt the healers. (Community contribution)

**Paths**

- Skipping a tier at a Settler depot now costs what the window shows, which is more than before: the tier you pick and the lower ones that are not standing. (Reported by players)

**World**

- World bosses keep their schedule through a server restart: a boss that's due still arrives on time, and one that's up comes back.
- Twenty-five crafting materials (herbs, woods, omni-plasms and Eldan parts) now cost much more at vendors, and most match the prices of the original game. They can all still be gathered.
- Forty vendors no longer sell twelve trade goods. We had guessed that they sold them, and found no evidence that they did in the original game.

### 🔧 Fixes

**Everyone**

- Housing plot challenges now unlock only on the plot of their plug, and Gold Grab on the Prospector Plot and This Ain't No Bathtub Hooch! on the Moonshiner Cabin can now be played. (Community contribution)
- Rider on the Storm on the Whirlwind and Grounding the Storm on the Weather Control Station can now be played. (Community contribution)
- When Cubigs Fly on the Cubig Feeder and Ice Anomalies on the Ice Pond can now be played. (Community contribution)
- Cracking the Code on the Eldan Excavation, Shiny Vind Chase on the Lopp Party and That's the Spirit! on the Bone Pit can now be played. (Community contribution)

**Paths**

- Settlers: a mailbox built at a depot now puts up a mailbox you can use.
- Settler buildings that offer a choice show it only to the player who uses the building, and no longer replace the action bar of everyone nearby. Two Settler stations in Grimvault that never appeared now stand when built. (Reported by players)

**Quests**

- Storm the Gates: the Murgh huts that stand around Mudraker Roost now count for the rocket objective, as well as the four at the quest marker. (Reported by players)
- The Harmonious Portal in Grimvault now takes you to the Keeper's Sanctuary when you walk into it during "Occasionally, Power Uncorrupts". (Reported by players)
- Clean Room counts following the Golden Jabbit. The fifth Holographic Recording of From Genesis to Revelations is in the Nursery. Wrong units no longer stand at The Canimid Problem, Due Process and The Reaper's Harvest.
- Drusera now also stands in the Dominion camp at Hope's Dare in The Defile. (Reported by players)
- The target for the Veggie Cannon prototypes now stands at Glitterfur Caravan in Ellevar (No Refunds). (Reported by players)
- In "Storm the Gates", the rocket bike's rockets now only harm the Murgh. Before, they killed any enemy with one shot. (Reported by players)
- In Fade from Black, entering either augmentation wing now counts, not only the western one. (Reported by players)
- A quest offered by a communicator call can be taken from the quest log after you dismissed the call. When a quest cannot be taken, the message names the real reason more often.
- In Grimvault, a Golden Jabbit for Science Without Bounds and a recording panel for From Genesis to Revelations no longer stand in the air or inside scenery.
- Scorched Wings: the door in the Nursery Tower opens now, and the teleporter behind it takes you to Scorchwing's Landing and back. (Reported by players)
- Attuning the Key: equipping the Genesis Key you were given now completes the step.

**Instances**

- In the Datascape, the Abstract Augmentation Algorithm no longer casts Amplification on itself.
- In Evil from the Ether, interrupting Security Chief Kondovich now ends his Security Sweep. (Reported by players)
- In Evil from the Ether, Katja Zarkhov is tied to the portal behind her while she hangs over the bridge, and no longer stays there when she comes down to fight.
- In the Genetic Archives, the Genetic Symbiotes, the Conquering Phageborn and the Phageborn Deathdealer no longer cast a healing spell every few seconds.

**World**

- When the housing crate is full, a decor item you try to put in it stays usable in your bags.
- The lower-priced Hoverboard (Flux) is no longer sold. Both capitals still sell the Hoverboard (Flux) at its normal price, and players who already own the other one keep it. (Reported by players)
- Four pets (Vind, Barkbiter Terminite, Celery Sproutling and Augmented Skeech) and fourteen mount flairs cost what they did in the original game, instead of a few copper or silver.
- A player who logs out during an expedition or dungeon and logs back in within ten minutes now finds the event still running, with its progress. The leave button in the group finder window frees your place in the match right away.
- World bosses: defeating one that has been standing there for a while now counts for the event and gives its reward. A boss nobody defeats leaves after a week.

## 2026-12-21: 1.2.7: Protostar Winterfest in Thayd and Illium, healing and shield fixes, quests and expeditions that can be finished, and larger circles

### ✨ New Features

**Protostar Winterfest**

- Winterfest runs in Thayd and Illium from 16 December through 1 January (Pacific time). Both capitals are decorated, and Papa Phineas is in each.
- Each day brings three Winterfest dailies for each faction. Each pays 10 ColdCash, and the set changes at 02:00 Pacific. The daily Commercial Caroling pays 25.
- The Holiday Merchandise Salesbot beside Papa Phineas sells Winterfest goods for ColdCash, among them the Winterfest Cider, the Proto-Present Turret and the Orbitron ground mount.
- The Winterfest Promotional Pack and the Winterfest Bonus Bag now open.

### ⬆️ Improvements

- Circles can have up to 500 members. (Reported by players)
- Zones respond faster after a kill that counts for a quest, and pause less after a server restart.
- Daily quests that can't be completed here yet are no longer handed out, and the game says so.
- The Contract Board now says that contracts aren't available yet. (Reported by players)
- Public event objectives that count collected items, deposits and drops now count.
- The privacy page now says how long chat is kept.

### 🔧 Fixes

**Classes and combat**

- Healing spells that should include you now do, alone or with allies: Triage, Mending Banner, Runic Healing, Regenerative Pulse, Dual Fire and others. (Reported by players)
- Warden now appears when no ally is in front of you. (Reported by players)
- Shields no longer recharge while you are still taking damage. (Reported by players)
- Buffs that replace an older copy of themselves no longer vanish at once, among them Life Mote, Hot Feet, Winning Streak and Triumph's Bounty.
- The sky changes while a Spellslinger is in the Void. (Reported by players)

**Quests and instances**

- Evil from the Ether can be finished, and players who die or join late return to their group. (Reported by players)
- The Ascendant Champion, Breaking and Entering, and Here They Come in Whitevale can be finished. (Reported by players)
- The Starchaser's transport ships stand in Farside for both factions.
- Quests that ask for any expedition, dungeon or veteran adventure count when you finish one. (Reported by players)
- The Weekly Elder Gem Questing Bonus counts the level 50 quests you hand in. (Reported by players)
- The Hot Rod to Hycrest counts on arrival, not on boarding.
- Rotating daily quests change each day.
- An ability no longer throws you off the tutorial hoverboard.
- Unhiding a quest puts it back in the state it had before you hid it.
- Evil from the Ether: the teleporter to the upper deck now takes you when you stand on its pad. (Reported by players)

**Settler**

- Station buffs last their full time, and improvement effects end when you leave the station's area.
- Savage Coast on Crimson Isle can be completed.

**Everything else**

- Vanity pets follow you. (Reported by players)
- Housing decor chests, the Plump Purse and the Nexus Survival Kit open. (Reported by players, community contribution)
- The Potion of the Adventurer and the Potion of the Dungeoner can be used.
- You can cancel an auction that ends in the next month.
- Your game no longer gets movement for things it can't see, which could cause short stalls.
- Your guild's finished achievements are no longer announced as new each time you log in.

### ⚠️ Known Issues

- The SuperMall is not open yet: its teleporters and its quest To the Lofty Outlet are unavailable until it opens.
- The Sky Remodel is not on sale yet.

## 2026-12-19: 1.2.6: Ore wurms and Wurm Tunnels, housing remodels and plug nodes, doors and teleporters, and 20 combat, quest, world and housing fixes

### ✨ New Features

**World**

- Gathered relic nodes now and then wake up as active nodes that may send out a security probe; destroying it opens a teleporter to a timed Omni-Plasm Laboratory full of relic nodes. (Community contribution)
- Mining can now dig up an ore wurm that fights back and drops chunks; killing it opens a Wurm Tunnel, a two-minute solo cave full of ore nodes with Escape Ropes out. (Community contribution)

### ⬆️ Improvements

**Quests**

- Challenge reward bags now open to give crafting materials, runecrafting supplies, or a rune that matches the reward's tier. (Community contribution)

**World**

- Area abilities and other multi-target spells find their targets faster. (Community contribution)
- Working out where moving creatures are now takes less of the server's time. (Community contribution)

**Website**

- The release notes page shows hotfixes in a small box under the release they fix.

### 🔧 Fixes

**Everyone**

- Fixed a cause of sudden disconnects and short freezes in busy areas such as Thayd.
- Housing remodel options are kept once bought: switching back to one is free, owned skies, music, grounds and wallpapers show no price, and the house door can be used after changing it. (Community contribution)
- Interior wallpaper now costs its own price: "Chua Gears", for example, costs 1,250 renown instead of the 22,500 credits of an unrelated roof. (Community contribution)
- A house bought as the Granok House no longer holds you on the loading screen: it is now the Cozy Granok House, and the plug vendor no longer sells the broken one. (Community contribution)
- The mineral, relic and thicket nodes of housing plots, and grown garden plants, now stand up and can be gathered with the matching gathering tool. (Community contribution)
- Placing a plug paid for with a FABkit no longer says in chat that you destroyed the FABkit. (Community contribution)
- Offline friends and guild members now show the correct last-seen time. Saved friends no longer appear as temporary. (Community contribution)
- An account whisper to an account friend arrives instead of failing with a message that the player may be offline.
- A learned Illium or Thayd teleport now shows in the Recall menu on every action set, not only the first.

**World**

- Ore wurms, wurm tunnels, active relic nodes and security probes no longer stand around Farside, the Northern Wastes, Star-Comm Basin and the Crimson Badlands at all times. (Community contribution)
- Several doors and teleporters work again, among them the Hull Door of Fortune's Fool, the Transport to the Positron, the Necrohive Entrance, the Eldan platforms of Grimvault and the XAS Warp Pipe in Rockridge Hollow. (Reported by players)

**Combat**

- A Stalker who enters stealth in a fight stays engaged: the enemy no longer resets, and the innate stealth keeps its cooldown in combat. Tactical Retreat and the Vanish gadget now really drop you from combat.

**Quests**

- Outing the Mole can be finished: scan the communications specialists to expose them, then defeat them.
- Show and Tell: the captured airman reacts to the buzzbing with the same animation as in the original game, and stands up again afterwards. (Community contribution)
- Truffle Sniffer: Mr. Wiggles now walks out to dig up truffles while Frost-striped Hunter Pumera attack, and the truffles no longer lie on the ground before the escort starts.
- A Loftite Crystal gives one Pure Loftite Fragment, however often the player crosses it.
- In Tresayne's Late Arrival, jumping through the Eldan Energy Shards charges the Primal Capacitors, and the quest can be finished.
- In Housing of the Future, the Protostar Trams carry you to the exhibit again.

**Instances**

- In a dungeon, a party member who is dead or far from the boss when it falls still gets the quest credit for the kill, such as Academy Award in Protogames Academy.
- The bridge door in the Outpost M-13 expedition opens.
- In Fragment Zero, Prototype Alpha and Delta stand on the floor of the Incubation Complex again instead of under it or inside a wall.

### ⚠️ Known Issues

- In the Wurm Tunnels, the Escape Rope where you land is mostly sunk into the ground, and at some landing points you cannot see it at all. If you cannot use it, type /c leave to go back to where you came in.
- In the Omni-Plasm Laboratories, the Standard Relic Bot and the beam hazard are missing, because it is not yet known where they stood.
- The Wurm Tunnel in Arcterra has no ore nodes yet.

## 2026-12-18: 1.2.5: Infestation fully playable, mining and relic nodes, slower gear wear, Discord account linking, and 39 quest, class and world fixes

> 🔧 **Hotfix 1.2.5.1** (2026-12-18)
>
> - Starting or ending an Ability challenge such as Hear Ye, Hear Ye no longer brings up add-on errors in the map, minimap, path tracker and floating text. For now these challenges do not show their ability on the challenge tracker. (Reported by players)

### ✨ New Features

**Website**

- Link your Discord account in account settings so staff can confirm that a request you make on Discord, such as a character rename, comes from you. You can unlink it at any time and choose whether the Linked role shows on the Discord server.

### ⬆️ Improvements

**Everyone**

- Gear wears down more slowly: 5% per death instead of 10%, and much more slowly in combat, so repair bills are about half.

**Instances**

- The Infestation expedition now plays as on retail, with hull breaches, medical supplies, a contamination meter and the Cyclopean Parasite. (Community contribution)
- Protogames Academy: Wrathbone has been reworked and now plays close to the live fight, with his transitions, Magma Rock, Elemental Swarm and Inevitable Destruction. (Community contribution)

**World**

- The tours of Thayd and Illium now describe each stop as you ride past. (Reported by players)
- Ore and relic nodes sit in the ground as stones, shrink as you mine them, drop chunks as they go by their size, rarely dig out and run as a crab, and gathering tools now crit and Multi-Hit. (Community contribution)
- Shoveljaws in Algoroc now lie dug into the ground and get up now and then to walk a few steps, and Whimthorns in Galeras stay hidden as plants until they attack. (Community contribution)

### 🔧 Fixes

**Everyone**

- The Achievements window no longer shows an error when an achievement with several tiers makes progress. (Reported by players)
- The rest experience flask and the Primal Elixir now fill your rest experience, and the experience bar shows it. (Reported by players)
- Entering your house no longer drops you through a missing floor, and if you do fall below a house you are returned to its door. (Reported by players)
- Multi-Hit extra hits no longer show as "Shielded" in the combat log. (Community contribution)
- Players no longer disconnect in large zones such as Wilderrun when many creatures come into view, when a bug report is sent from the Field Kit, or after using /c why or /c guess.
- Crash reports sent by the game client are received again, so crashes reach the team even when an upload is cut short.

**Paths**

- Scientists can now power up the Progenitor Archive Terminal and the Holo Projector in The Defile by scanning the Eldan Pylons and Power Conduits with their scanbot. (Reported by players)
- Explorer scavenger hunts now count the objects you collect and the creatures you defeat, and a hunt you have started stays started after you log out. A hunt already in progress must be started once more at its start creature. (Reported by players)
- The Shield of the Hoogle Guardian goes on the scanned totem, not on the Scientist.

**Quests**

- Raving Ravenok: throw Splorg Bait to catch Escaped Ravenok and lead them back to Dio. Killing them no longer counts. (Reported by players)
- Terror in the Sky, Assemble Your Crew and Tourist Trap can now be completed: the Will o' Whims and the soldiers appear, and visiting each tourist stop counts. (Reported by players)
- Convoy to Wigwalli: Far-Trader Jo's caravan kurg now carries you to Wigwalli Village. (Reported by players)
- The Fail-Safe datacube in Fragments of the Past, and the targets of A Narrow Escape, An Eerie Eldan Glow and Striking at the Snake, now stand where the quest sends you. (Reported by players)
- Sim Core: Marvelous Mimicry and Sim Core: A Remarkable Discovery: the enemies of the last step now appear inside the Sim Core once the boot sequence has run. (Reported by players)
- Spawned Out now has an Augmentor at each marked site. (Reported by players)
- Creative Marketing: a single Protostar B.L.I.M.P. now waits in Prosperity Junction. Board it to fly over Augment Facility X426 and drop plushies on the Ascendancy with the Plushie Cannon. (Reported by players)
- In Reclaiming the Lower Levels, the two transfer pods in the Abandoned XAS Research Cave now carry you to each other, so you can reach the power controls. (Reported by players)
- In Flying South for the War the Dominion Escort Ship now flies you to Gildgrass Airfield, and the loaned hoverbike and mount in the Priorities quests carry you to their destinations. (Reported by players)
- In The Squirg and I and The Enemy of My Enemy, you can now send the Odd Squirg at as many targets as the quest needs, instead of only once. (Reported by players)
- In An Eerie Eldan Glow, the Recombinated Canimid now waits in the Prototype Recombination Wing, so the quest can be finished. (Reported by players)
- In Breaching Security, the Avatar Control Panel can be used while the Security Avatar Shutdown event runs; the event no longer places a second panel on top of it. (Reported by players)
- In Blademother's Refuge, the final trial is now fought against three waves of Tresayne's Torine warriors instead of completing at the arena crystal. (Reported by players)
- Outing the Mole: the communications specialists no longer turn hostile as soon as you take the quest. (Reported by players)
- Hold the Line: Stormwing Strikers now attack in three waves after you talk to Trooper Vog, and the quest no longer completes on the talk alone. (Reported by players)
- Sylvan Test of Heart: the Primal Life Energy stays visible after the first pickup, until all ten are delivered. (Reported by players)
- Where Have All the Groomsmen Gone?: the four groomsmen now wait at their own places around Softsnow Meadows instead of standing together in one spot. (Reported by players)
- The Sunken Temple: the quest step that sends you into the Water Temple now counts when you go in through its portal.

**Instances**

- Leaving Infestation, Outpost M-13, Fragment Zero, the Combat Training Room or the Protostar Supermall without a saved return point now takes you to your own faction's entrance.
- Protogames Academy: a player hit by Wrathbone's falling Magma Rock no longer keeps taking Magma Shard damage for the rest of the fight. (Community contribution)
- Protogames Academy: the bosses are immune to crowd control, so a Grapple used as an interrupt no longer pulls them.

**World**

- Most Combat challenges count each enemy by its rank, as in the original game: a strong enemy fills more of the challenge, and a weak one less. (Community contribution)
- Dig Site Security, Green Thumb, Hot Hand, Lowland Lavender Eggs, Capital Trash and Hot Feet now count each object you use. (Reported by players)
- The jump pads up to the View of Thayd vista, the Airbooms of Explosive Ascent and the Jumpshrooms in Celestion now launch you into the air. (Reported by players)
- Ability challenges such as Hear Ye, Hear Ye now give the challenge's ability on the challenge tracker, so it can be used and counted. (Reported by players)

**Tradeskills**

- Salvaging weapons, armor and other gear can now give power cores, with a better chance from higher-quality items. (Reported by players)
- The U-Craft vendbots now also sell the crafting reagents of tiers 3 to 5, such as Silver Wiring, so Journeyman and higher crafting has a source. (Reported by players)
- Humanoid enemies now drop cloth for tailoring: Canvas at low levels, then Silk, Whimfiber, Rowsdowool and Denimite. (Reported by players)

**Stalker**

- Nano Skin: Agile now gives its movement speed when a Stalker leaves stealth in combat; stealthing in combat no longer drops you out of combat at once. (Reported by players)
- A Stalker's Suit Power regenerates 7 a second, as on retail, twice the previous rate.

## 2026-12-16: 1.2.4: Swimming breath, cross-faction guilds and whispers, garden plots, Protogames Academy at retail strength, and 117 quest, class and world fixes

### ✨ New Features

**Everyone**

- Garden plugs now give plantable ground: sow a seed and it grows through sprouting and adolescent stages before it can be harvested. (Community contribution)
- Guilds can now include players of both factions. A guild's faction achievements follow its leader's faction. (Community contribution)
- Swimming now uses up your breath. A breath bar appears as it runs down, you take damage once it is empty, and it refills when you come up for air. Water-breathing effects and the Explorer's Enduring Breath work as their descriptions say. (Reported by players)
- You can now whisper characters of the other faction, and they can whisper you back. If someone's whispers bother you, you can add them to your ignore list even when they are on the other faction.

**Website**

- The website can now serve the in-game store banners, and the game client's crash reports now reach the staff as bug reports. (Community contribution)

### ⬆️ Improvements

**Everyone**

- Class resources such as a Stalker's Suit Power now refill smoothly, twice a second, at the same rate as before. (Reported by players, community contribution)

**Quests**

- Kill quests that show their progress as a percentage now count tougher enemies for more, as on retail: in Choppin' Down Stumpkins a Pinewrath Barktooth gives 22% and a Pinewrath Trunksplitter 37%. (Reported by players, community contribution)
- Farside: the quest givers, hand-ins and objects its quests need now stand where the quests send players. (Community contribution)
- Catch and Release: releasing a critter now shows a rescued critter beside you for a short time. (Reported by players)
- Explorers can now break open the cracked floors of the Lost Caverns in Deradune. Other Explorer holes and tornadoes are not fixed yet: report them with your zone and position (/c loc). (Reported by players)

**Instances**

- Invulnotron, Gromka the Flamewitch and Iruki Boldbeard in Protogames Academy now follow the game's own timings for their abilities. A failed interrupt against Invulnotron now makes every later cast of his deadly. (Reported by players, community contribution)
- Protogames Academy now hits at retail strength instead of its reduced damage, and units a boss spawns hit with that boss's strength. A failed Shield and Destroy takes half your maximum health on normal. (Community contribution)

**World**

- Testers can now check bot walks against terrain, buildings and objects across maps and see where a route may be blocked. (Community contribution)
- The Hycrest Insurrection: the third mission now always follows from the first two choices, as it did originally, instead of being picked at random for some combinations. (Community contribution)
- Star-Comm Basin: creatures, objects and gathering nodes now stand where players saw them in the original game. (Community contribution)
- The ships from Illium and Thayd to Farside now take you there, and a ship home waits near each landing. (Community contribution)
- The Northern Wastes and the Crimson Badlands now have their creatures, objects and quest givers. (Community contribution)

### 🔧 Fixes

**Everyone**

- Many more conditions the game checks now work as in the original: path episodes and missions, challenges, reputation, health and resource thresholds, and the items, flairs and costumes you own. (Community contribution)
- Action-set and progression changes now save together with their costs, and vendor transactions and repairs keep currency, inventory and character progress consistent when saves overlap or fail. (Community contribution)
- Each action set now uses its own AMPs and eligible abilities, and learned, Path and Gadget slots stay consistent when you change builds, maps or Paths. (Community contribution)
- Abilities now check their casting requirements, including a hit of yours landing in the last 5 seconds, Engineers can replace a bot with another rank of the same summon, and shielded enemy hits put players in combat in battlegrounds. (Community contribution)
- Administrator level changes now keep your saved build choices while using the abilities and ranks your current level allows, with eligible choices returning as you regain levels. (Community contribution)
- The Path vendor now checks the required Path level, and your wallet can hold more than 140 Elder Gems. (Community contribution)
- Cooldowns and spent charges now carry across ability changes and travel, and held abilities keep their selected cast until released or interrupted. (Community contribution)
- Engineer Volatility and Esper Psi now decay at the intended time, revival restores Focus, and temporary shield-capacity changes update how much shield you can gain and keep. (Community contribution)
- Overlapping absorbs keep their own protection, and delayed damage and its healing use the defenses active when the hit lands and stop when the target is no longer an opponent. (Community contribution)
- Class abilities now respond to the correct critical hits and glances, healing and Focus use current modifiers, and threat and protective effects apply to the intended targets. (Community contribution)
- Battleground attacks now respect PvP stats and truces, while movement restrictions, class readiness, and bonuses from stacked combat effects apply correctly. (Community contribution)
- Direct heals can now Multi-Heal, timed Stuns show a direction to break free, and Tier 8 Assassinate refills its charges when credited with a killing blow. (Community contribution)
- Class AMP and tier effects now trigger from the intended attacks, heals and defenses, with damage marks checked when hits land and periodic effects keeping their due ticks when renewed. (Community contribution)
- The replay button in the Level Up Unlocks window now plays that level's level-up effect again.
- Soulcore Vindicators and other creatures whose charges advance in steps no longer hit twice at once with each step. (Reported by players, community contribution)
- Dye collections, such as the Protostar Promotional Collection, now unlock one dye of the collection's quality instead of staying closed. (Reported by players)
- Protogames Academy: the shards of Wrathbone's Magma Rock fly outward again for players to dodge. (Reported by players, community contribution)
- Taking damage while sprinting now Dazes you again, and a hit while sprinting no longer gives an Esper Psi Points. (Reported by players)
- Your achievement points no longer climb each time you change zones or enter an instance, and Recent Updates no longer lists the same achievement over and over. (Reported by players)
- The three Daily Reward OmniBits bags (Packet, Satchel and Bag) now open into OmniBits.
- /who now finds players anywhere in a zone, not only those in your own part of it, and a search by zone name lists everyone in that zone. (Reported by players)
- Challenges that give no challenge reward, such as Imbuement: Eager Egg Hunt, no longer appear in the challenge log, where selecting one caused an addon error and stopped challenge rewards from being claimed. (Reported by players)
- The Holo-Wardrobe no longer refuses to save a costume because of a dye left on gear you have since changed or taken off. (Reported by players)
- The world map you have explored now comes back, and keeps filling in, when you log in again soon after closing the game. (Reported by players)
- Waking where you fell after a fight no longer leaves you moving slower than normal. (Reported by players, community contribution)

**Engineer**

- Engineer bot abilities now change to Barrage and Blitz while the bot is out, instead of summoning the bot again. (Reported by players)

**Medic**

- Tier 8 Gamma Rays now refunds one Actuator for a landed beam, and Tier 4 and higher Fissure refunds one on your next ability that spends Actuators in combat. (Community contribution)
- Abilities drawn as two overlapping shapes, such as Paralytic Surge, no longer hit a target standing in the overlap twice, and Paralytic Surge removes the Interrupt Armor its tooltip states. (Reported by players)

**Spellslinger**

- Void Slip now takes you out of combat: creatures forget you and leave you alone while you are in the Void. (Reported by players, community contribution)

**Stalker**

- Tactical Retreat: the Stalker stays in stealth after the short buff ends. (Reported by players)

**Warrior**

- Augmented Blade turns itself off when Kinetic Energy runs low, and its stacks and visual now fade when it ends. (Reported by players, community contribution)

**Paths**

- The Settler's Campfire now appears where it is placed. (Reported by players)
- The Scientist experimentation puzzle now shows four real choices and can be solved. (Reported by players)
- Settlers can now repair broken banners, broken science bots and other broken or unbuilt Settler objects; the repaired object stands for ten minutes. (Reported by players)
- Settler resources such as Salvaged Machine Parts, Pulsating Power Crystals and Structural Carbon Rods can be collected again. (Reported by players)
- Defend holdouts such as Chua Augmentation Gone Wrong no longer place attackers under the ground, where they could not be seen or killed. (Reported by players)
- Blow up the Bugs in Auroria and nine other Soldier missions now have enough targets to be finished. (Reported by players)

**Quests**

- More quest steps that ask you to collect something now count when you kill or use what gives it, among them Lucido's Last Nap, Refrigerator Raiders and Scrolls of Flamedancer Lore. (Community contribution, with thanks to Jabbithole)
- Horizon: assembling the materials raises the construction in their place, and about five seconds later the teleporter stands there, without your having to move. (Reported by players, community contribution)
- Opening Doors now guides you through the Genesis Chamber and awards credit at Drusera’s rescue before returning you to your starting portal. (Reported by players, community contribution)
- In Our Sights: the targeting flare can now mark the Stormwing Catapults. (Reported by players, community contribution)
- The Calmwater Ritual: the three Calmwater Lightningchanters now stand in Calmwater Commune and accept the ritual scales. (Reported by players)
- Caged Science: the Cage Panels hang on their pillars inside Exo-Lab 14, and each one opens its cage and frees the scientist inside. (Reported by players, community contribution)
- In Watcher's Warning, use the Horn of Heralding from the quest tracker to wake nearby hypnotized dawngrazers and jabbits. (Reported by players, community contribution)
- Dominion players can now restock both medical stations at Inception's Stand in Whitevale to complete Critical Condition. (Reported by players, community contribution)
- Encroaching Corruption: the Cleansing Fireball can now be used on the corrupted growths. (Reported by players, community contribution)
- Splorg Sniffles: watching Mitsy feed Wiggles now completes when you stand by Wiggles after talking to Mitsy. (Reported by players, community contribution)
- Side Effects can now be completed once the field journal pages are collected. (Reported by players, community contribution)
- Northern Wilds and Coldburrow Cavern: the Buried Survivor leaves after Body in the Snow, Xenobite Eggs break underfoot, the missing prisoners and datacube are there, and the Skeech stay neutral after the Xenobreeder dies. (Community contribution)
- The Squirg Cave in Whitevale can be entered again through the pit in Outbreak Fen, so Walking on Eggshells and If You Can't Beat Them, Blow Them Up can be finished. (Reported by players, community contribution)
- Krazog's Gutpunch Brew: fresh water can be collected in Frostdawn Bay with the quest's ability. (Reported by players, community contribution)
- Redmoon's Ruin: the fuses in the Redmoon Dockyard stand where they did in the original game and can all be reached. (Reported by players, community contribution)
- I Shall Call Her...: the Big Bored Barrel at the Radiant Beta Down stands where it did in the original game, clear of the creatures there. (Community contribution)
- Better, Faster, Stronger: walking up to the Webwood Queen now completes Find the Webwood Queen, so you no longer have to defeat her to finish the quest. (Reported by players)
- Fragment Zero on veteran: Skeech you kill now count toward Eliminate Skeech. (Reported by players)
- Sylvan Test of Spirit: speaking to Consort Yaenna now turns you into a vind with its Tracking Sense and Dig abilities, and the scent trail runs toward the place to dig. (Reported by players)
- Wigwalli Treasure now shows a proximity meter that fills as you near a buried Wigwalli Shiny, and a Dig for Treasure button close by to dig it up. (Reported by players)
- Toxin Feeders and Neurotoxin Samples in Whitevale now progress only from the Toxic Fraz and Toxic Frizlets at the cave, not from the Blackfrost units elsewhere. (Reported by players)
- Where Have All the Groomsmen Gone?: "Find the wedding party caravan" now completes when you arrive at the caravan.
- Hacking the Grid: the Platform Control Panel in The Elder Vault raises its platform and opens the way to the vista. (Reported by players)
- An All-Consuming Passion can be completed by the Dominion, and the Loving Mutation no longer waits beside the quest giver before her step. (Reported by players)
- Dead Men Tell No Tales: the Exo-Lab 22 door on Crimson Isle now opens when the code is entered on its panel. (Reported by players)
- Firebomb the Forges: the timed explosives can be planted at the Kel Ulgar Forges instead of floating out of reach. (Reported by players)
- A Great Discovery: the cracked floor at the Flamedancer Enclave can be broken, and doing so completes the step. (Reported by players)
- The Aurin Frost Melter is offered in Thawing Out the Wildlife, and the Shock Collar in A Shocking Solution, so both steps can be completed. (Reported by players)
- The Cartel attackers at Kain's Camp in Algoroc are visible. (Reported by players)
- Evacuate Tempest Refuge: the quest tracker now offers a Shout Evacuation Orders button for warning the citizens. (Reported by players)
- Ghost Intel and other quests that can be taken either at their level or after their lead-in quest can now be accepted when the game offers them. (Reported by players)
- A Frosty Request: Avanti's Snow Mound can now be selected, so the Snowlopp can be built. (Reported by players)
- Training the XAS: near the XAS Researchers you now get the weapon demonstrations bar, and demonstrating to a researcher counts toward the quest. (Reported by players)
- They Came from Fragment Zero!: the Life-Overseer can now be defeated before the search of his creche is done, and the kill still counts. (Reported by players)
- Exanite Examination: the Osun Ore Deposits in Battleblood Trench can now be seen, attacked and destroyed. (Reported by players)
- Bringing in the Harvest: jumping into the bingberries now collects them, and using a Gravitic Destabilizer no longer counts as a berry. (Reported by players)
- Sweep and Clear: detonating a Marauder Mine now shows its warning circle and explosion; step out of the circle to avoid the blast. (Reported by players)
- Knock Knock: the tower door at Research Station Tideborn now stands open, and the teleporter behind it takes you inside the tower to find Lydia. (Reported by players)
- Flush the Ambush: throwing a Decloaking Grenade at a Suspicious Bush now brings out a Bonerazer Ambusher to fight. (Reported by players)
- Urgent Rescue: the captive XAS Researchers can no longer be attacked; killing the Thundercall Pell rescues them. (Reported by players, community contribution)
- Enemy at the Gates: defeating Deathbringer Kala now also completes listening to her, so the quest can be finished. (Reported by players, community contribution)
- Strange Idol: Stormwing Falkrin now ambush you at the idol, and the quest completes once you defeat them. (Reported by players, community contribution)
- The Reaper's Harvest: using Lukov's Speeder now carries you out of the blast to the quarantine camp, and the ride completes Escape the Blast. (Reported by players)
- Eldan Enigma in Levian Bay now has all six Eldan Signal Relays to scan in Security Hub Sigma, so the mission can be completed. (Reported by players)
- A Fiery Escape: destroyed Fallen Trees now disappear at once and no longer block the way into the Embertrees. (Reported by players)
- Advanced Science: the Eldan and Ikthian Data Centers and Cortex Breachscale are now in the Diluvian Depths, where the quest sends you. (Reported by players)
- Escorted characters, such as Sera Melfield in The Focus of Air, no longer stop and leave when you run ahead. An escort also sets off when you wait at the destination, and walks in to you from where it starts. (Reported by players)
- Lightreach Mission: Artemis Zin now waits in Lightreach Mission, where the quest marker points. (Reported by players)
- If It Ain't Broke, Break It: moving through an Eldan Power Converter in the Skywind Ruins in Galeras now gives the jump boost and completes that step. (Reported by players)
- Restoring the Balance: the Shrines of Protection in the Embertrees can be communed with from inside the caves under the trees, even without passing the entrance first. (Reported by players)
- Purging the Truth(bound): killing the Truthbound cultists in the Truthbound Encampment now counts toward the quest. (Reported by players)
- Firewalker Jarrok can no longer be attacked while caged in Jagged Rock Mine; once freed, he attacks, and defeating him advances Maintaining One's Honor. In Sim Core: Marvelous Mimicry, the prisoners now wait until the simulation boots. (Reported by players)
- Tresayne's Late Arrival: the Eldan Energy Shards now appear in the Strange Glade and count when you jump through them. (Reported by players)
- Buzzbing Onslaught: Honeyhive Ransackers now attack the honey after you take it from the barrel, and the quest completes once you defeat them. (Reported by players, community contribution)
- The Emissary: saying yes to Special Agent Boyd now takes you to Avra's Lair. (Reported by players, community contribution)
- Skywatch Must Hold: the Stormwing attackers no longer stand in Skywatch for everyone; they come when your quest reaches the attack. (Reported by players, community contribution)
- Abduction Junction: Protostar employees are now saved by moving through their abduction beams, and can no longer be attacked. (Reported by players)
- Icemaw Cavern: the Pure Loftite Veins for Protostar Pure Loftite Survey now stand inside the cavern instead of blocking its entrance, and killing yetis advances the Cavern Clearing challenge. (Reported by players)
- Soulrot Survivor: Adventurer Kiyai now waits on the Ulgar Skybridge in Kel Ulgar, where the quest sends you to hand it in. (Reported by players)
- Burn the Vermin Out: the four turret locations now stand in front of the buildings of Sunderstone Hold, where they can be found and used. (Reported by players)

**Instances**

- Exo-Lab Prime now has a walk-in exit pad that returns you to where you entered. (Reported by players)
- Blade-Wind the Invoker no longer stalls after each Lightning Strike in Stormtalon's Lair. (Reported by players)
- In Ruins of Kel Voreth, the way out of the Blood Pit opens after Grond is defeated. (Reported by players)
- Doors in Evil from the Ether, Infestation and Rage Logic now open, and in Evil from the Ether the group is taken into the Medical Bay when the second phase starts. (Reported by players)

**World**

- Faction merchants such as Merchant Holdster in Algoroc, Fenan Sunstrider in Whitevale and Melri Gladewalker in Celestion now open their shop. Until their retail stock is added they sell a provisional list. (Community contribution)
- They Came from Fragment Zero! is closer to the original: Bone Traps at the ambush, security beams, a visible space helmet, objective rings, and creatures, eggs and Captain Hugo's escape where players saw them. (Community contribution)
- Celestial Lilies in Celestion can be gathered and award Celestial Tender. (Reported by players, community contribution)
- The rock doors of Witchrock Passage and Bloodtalon Perch in Deradune open with their switches. (Reported by players, community contribution)
- Challenges start and run the way they did in the original game: most start with the first creature you defeat or object you use for them, those tied to a place start when you get there, and each has its own time limit instead of 5 minutes. (Reported by players, community contribution)
- The Strainpods at Vitara's Refuge in Wilderrun now explode when you step onto them. (Reported by players, community contribution)
- The Strain Mines of the Boiling Cauldron in Grimvault go off when a player comes near. (Reported by players, community contribution)
- Armed guards and soldiers, such as the SatCom Tech at Fool's Hope in Wilderrun, now attack players of the other faction who come close. Townspeople, vendors and quest givers stay peaceful. (Reported by players)
- Bloodfire Blood Ritual: killing Deadwind and Shadeleaf humanoids in Deradune can now drop a Humanoid Skull, so the Bloodfeast Head Pikes can be used. (Reported by players)
- Five places no longer show an NPC twice: the Mystwing Shredder in Greenleaf Glade, the Caretaker in Exo-Lab A37, Explorer Vectra in Howling Hills, Levian Expedition Soldiers in Surfskitter Cave and the Lost Mammodin in Owanee Basin. (Reported by players, community contribution)
- The smaller waterspouts in Celestion's Pools of Vitara and Vibrant Ascent now lift players high enough to reach the terrace above, for Auger Enhancements and Godwood Ascension. (Reported by players)
- The underwater door to the Sunken Temple in Lake Larallen now opens, and its portal takes you into the Water Temple; the drain inside brings you back out. (Reported by players)
- The Grim Slave Pens in Grim Valley now hold their captured slaves. (Reported by players, community contribution)
- Exile turrets in Levian Bay now fire at Dominion players, and other turrets with a known attack fire too. (Reported by players)
- On the tutorial hoverboard in the Nexus Virtuality, using an ability no longer knocks you off the board; abilities are unavailable while you ride it, as intended. (Reported by players)

**Tradeskills**

- Having Cooking now completes the Cooking entry in the Cooking tech tree, and other tradeskill tier entries complete for characters who were given the tradeskill. (Reported by players)

## 2026-12-13: 1.2.3: Group Finder scaling, Challenge reports, Chat Moderation shadow mutes, and 101 quest, combat and world fixes

### ✨ New Features

**Everyone**

- Dungeons and adventures: Rally to Group Level, and every normal run from the Group Finder, now scale higher-level players down to the instance level, and Mentor scales you down to a lower group member. (Community contribution)
- You can now report Challenges in the Field Kit or chat. Pick a Challenge from the list or describe one that never started. (Community contribution)
- Chat Moderation has a new shadow mode for mutes.

**Field Kit 1.1.14**

- Testers on the Arboria test world have a Testing tab: the cases that still need their result, most important first, a Set up button for each step, and Pass or Fail with a note.

### ⬆️ Improvements

**Everyone**

- A suspended account now says so when you log in, and the website signs it out and tells you where to ask about it.
- falling from a height while mounted now causes fall damage, as it does on foot.
- Guilds can now have up to 500 members. (Community contribution)

**Quests**

- `/c why` on a creature now says which emote to type when a quest step is done with an emote, such as /shout at the Tempest Refuge citizens.
- Quest items collected from objects in the world now fly to your character with a sound, as they did in retail.

**World**

- Farside: creatures, objects and gathering nodes now stand where players saw them in the original game. (Community contribution)

### 🔧 Fixes

**Everyone**

- Auction house: the listing fee for a stack of low-priced items now matches the fee the window shows. (Community contribution)
- Bio Shell, Mortar Strike, Unstable Anomaly, Unsteady Miasma, Pyrokinetic Flame and Telekinetic Storm now detonate at the end of their range when they hit no foe. (Community contribution)
- Account-bound items, such as AMPs and tier gear, can now be mailed to your other characters. They stay bound, and other accounts still can't receive them. (Community contribution)
- Challenger's Gear Bags and Gear Crates now give gear for your class, and a message tells you when a bag cannot be opened and stays in your inventory. (Community contribution)
- The Soldier holdout timer no longer restarts with each wave and reaches zero when the holdout ends. (Reported by players, community contribution)
- Experience and reputation boosts such as the Flask of Experience are no longer lost when you die. (Reported by players, community contribution)
- Other players now see your weapons come out and go away when you draw or sheathe them.
- A creature's ground-targeted attack no longer hits a player who stepped out of its marked area before it landed.
- Tradeskill vendors sell the power cores that crafting recipes accept, so vendor-bought cores can be used at a crafting station.
- Stormtalon's Lair: Lightning Strike breaks a Channeler's shield where its circle is dropped, and Eye of the Storm disorients on veteran.
- the Skeech Slayer challenge no longer starts and fails over and over while you stand near its start. (Reported by players)
- the whirlwind in Bride Vultura's nest now carries you back down beside Bloodtalon Tower. (Reported by players)
- the Eldan Teleporter into Exo-Lab 83 in Galeras now lands inside the lab instead of below the map, and its pad inside takes you back out. (Reported by players)
- patrolling creatures you come across mid-route are now shown where they really are, so you can target and hit them. (Reported by players)
- holding the Flak Cannon key no longer fires two channels at once. (Reported by players)
- Lieutenant Jareus and other bodies the game shows lying dead no longer attack players while lying dead. (Reported by players)
- kneeling before the hidden cheese shrine in Thayd now awards The Big Cheese. (Reported by players)
- a neutral creature you attack now shows as hostile while it fights you, and as neutral again once it gives up or respawns. (Reported by players)
- cactoids in Deradune and The Defile now poison and snare players who walk into them. (Reported by players)
- closing a ship vent in the Infestation expedition now releases a few parasites to fight. (Reported by players)
- other players riding a hoverboard are now shown on their board, not floating, when you come across them. (Reported by players)
- in Fragment Zero, Crewmate Syrus's corpse can always be searched once the group reaches the Biomatics Chamber. (Reported by players)
- using Atomize no longer cancels a running Discharge. (Reported by players)
- Punish is ready as soon as its recharge bar fills, also after Impale shortens the recharge. (Reported by players)
- 42 datacubes that were missing, including Manual Override in Levian Bay, now appear in the world. (Reported by players)
- in Xenophobia, killing Spineridge Agents and their minions now collects bio-phage samples. (Reported by players)
- the Osun Door in Kel Ulgar opens when used. (Reported by players)
- in Cutting the Power, the timed explosives can be placed at each Corrupted Generator. (Reported by players)
- Whiplash and other abilities that strike several foes now hit every target in their area, not only the closest. (Reported by players)
- Search and Rescue can be handed in to Micah Ferrystone in the core of the Ethereal Hollow. (Reported by players)
- in A Loyal Subject, the forcefield around Scientist Bizi drops for Dominion players when its controls are deactivated. (Reported by players)
- the Spider Burrow in Sylvan Glade takes players into Shadow Queen's Den and back. (Reported by players)
- Admin pop-ups (ban, teleport, rename, level, currency, item) open again.
- Interrupting a creature's multi-phase cast now gives a Moment of Opportunity and ends its cast bar. (Reported by players)
- Medic AMP Danger Zone now gives its Empower near a foe, and the Warrior AMPs Fortitude, No Escape and Recklessness now give their bonuses. (Reported by players)
- Charged Shot and other charge-and-release abilities now fire the moment the key is released, without a short delay. (Reported by players)
- A craft the server cannot finish, such as a rune craft without its materials, now ends with a failure instead of leaving the crafting window stuck, so you can craft again.
- Tech tree entries that need other entries finished, such as Elemental Logic Theory, now complete, and characters who already finished them are credited at their next login.
- Tradeskills you are given with a level, such as Cooking and Runecrafting, now complete their first entry in the tech tree, and characters who already have them are credited at their next login.
- Waking at a Holo-Crypt or using unstuck in Galeras now places the player at a Holo-Crypt or Transmat Terminal in Galeras, not one in Algoroc. (Reported by players)
- A guild leader can now rename their own rank. (Reported by players)
- Visiting another player's house from inside your own house now takes you to their house. (Reported by players)
- The friends list no longer shows an addon error when a friend logs in or changes zone. (Reported by players)
- Store packs that contain several of an item, such as key and flask packs, now deliver every item in the pack. (Reported by players)
- The Deradune Watch reputation vendor Mika can now be interacted with and sells items. (Reported by players)

**Spellslinger**

- Rapid Fire draws its telegraph on its target, plays its gunfire, and still fires ahead when no foe is in range. (Community contribution)
- Chill no longer leaves a permanent "Chill" debuff on the creatures it hits, or a second one on the creature it slows. (Reported by players)
- Void Slip now drops the Spellslinger from creatures' threat lists and out of combat, as its tooltip says. (Reported by players)

**Warrior**

- Warrior Grapple pulls its target to the Warrior, and knockback, pushback and pull abilities move enemies. (Reported by players)
- Warrior Grapple's Root now holds the pulled target for 1.2 seconds after the pull lands.

**Quests**

- Walking up to the wedding caravan in Whitevale now grants discovery credit for Where Have All the Groomsmen Gone? (Reported by players, community contribution)
- Northern Wilds no longer gives Ability Training 101, a quest retired before launch; if you already have it, you can still hand it in at the M.A.C. in Settler's Reach. (Reported by players, community contribution)
- The Storm's Power can be finished: all 13 storm emitters now stand where players can reach them. (Reported by players)
- The Strange Lever at the Explorer Door in First Strike Mine now stays in view after use, so the door can be opened again during The Final Showdown. (Reported by players)
- Motherly Love: the Ravenok Eggs now show and can be collected. Accepting the quest uses up the starting egg, and abandoning it gives the egg back. (Reported by players)
- Scientific Recovery: the Abandoned Scanbots at the Galeras excavation site now stand on the ground, so they can be seen and activated. (Reported by players)
- An Eerie Eldan Glow: entering the Prototype Recombination Wing in Bio-Mech Complex AH47 Level Two now completes the step to find it. (Reported by players)
- Show and Tell: returning the captive buzzbing to Mesmer Radu now counts when you stop to talk to him, not only when you walk right up to him. (Reported by players)
- The Celestion waterspouts launch players into the air again, and the Big Waterspout takes you up to the floating islands for Surf's Way Up. (Reported by players)
- Show and Tell: Mesmer Radu's illusions now appear on your action bar near the Captured Crimson Airman, and threatening him with the buzzbing counts toward learning his greatest fear. (Reported by players)
- Walking away while a quest object finishes its animation no longer cancels the interaction, so the Mender Bender menders count on the first try. (Reported by players)
- Storm the Gates: the rocket bike's barrage now hits the Murgh and the huts where it is aimed. (Community contribution)
- Artemis Zin now waits at each photograph spot in Everpool Escapade, so the quest can be completed. (Reported by players)
- In The Emissary, meeting Avra Darkos in the Black Hoods Secret Hideout now counts when you reach her.
- In Walking on Eggshells, squashing the Squirg Eggs in the Squirg Cave now counts toward the quest.
- In Too Important to Die, Master Scribe Ernust no longer stands inside the wrecked tank, so he can be rescued. (Reported by players)
- Storm the Gates: the rocket bike no longer disappears when an enemy hits you.
- System Sweep now gives you the deletion grenade the quest asks you to use.
- Breaching Security: the Avatar Control Panel and the Purifiers now stand inside the lab instead of on the surface above it. (Reported by players)
- The door to Equalizer Zyrio in The Dominion Did It now opens from its control panels. (Reported by players)
- No Refunds no longer completes after talking to Watti; each prototype veggie cannon is used from the quest tracker. (Reported by players, community contribution)
- Groundswell Drills now appear at the Chua tunnel entrances in Tempest Refuge during Defense Breach. (Reported by players, community contribution)
- After you take a repeatable quest such as Mining Opportunity again, you can still turn it in after logging back in or changing zones. (Reported by players, community contribution)
- In Trial of Purity, lighting the Flames of the Righteous while standing in them now counts without having to move or use them again. (Reported by players, community contribution)
- In Survey Says, the search objective now stays visible after you log back in with surveyors left to find. Fallen surveyors disappear for you after you search them. (Reported by players, community contribution)
- Vital Harvest quest help now explains how to use Bingberry Toss on the quest tracker within 5 m of an unfed Famished Farmer. (Reported by players, community contribution)
- In Power Surge, the power centers now complete only when you jump through their energy cores, not when you walk up to them. (Reported by players)
- The "Expedition: Prime" quests, such as They Came from Fragment Zero!, now complete when you succeed in the Prime version of their expedition. (Reported by players)
- Sylvan Test of Courage: Spirit Guardian Bohumir now appears after the Stone of Courage is used, so the stone can no longer be lost by killing him first. (Reported by players)
- Into the Flames can now be handed in inside Ruins of Kel Voreth. (Reported by players, community contribution)
- Side Effects, and eight other quests with a hidden notes step, can be completed once their visible steps are done.
- finishing a quest step that uses a quest ability no longer raises an error in the quest log. (Reported by players)
- Locating the Crash Site: Corrigan Doon now waits at the crash site instead of standing twice in the Lightreach Mission bar. (Reported by players, community contribution)
- Bug Zapper now asks for the EDP stations in the order its objective gives, instead of completing after the first one. (Reported by players)
- In Too Deep, Field Study, Heresy Cubed, the Overlord quests and other open-world quests no longer wait for a dungeon or adventure run: their defend and survive steps are done at the place the quest marks. (Reported by players, community contribution)
- the Big Bored Barrel in Southern Grimvault, and five other quest objects that floated out of reach, now stand on the ground. (Reported by players)
- vendors no longer sell retired items that no recipe or quest can use, such as the old Iron Chunk. (Reported by players)

**World**

- Record Time counts the Data Beacons you collect, and Everything's Coming Up Radishes counts every radish you pull, not only the first. (Reported by players, community contribution)
- The two return teleporters in Exo-Lab A37's Augmentation Chamber now take you back to the main floor. (Reported by players)
- Boss Xagg no longer stands in Camp Dustdevil, and Captain Thokov no longer stands in Tremor Ridge; Thokov now waits where the Skull's Eye is boarded. (Reported by players, community contribution)
- Birds and other creatures no longer get stuck repeating a noisy animation.
- Walking into the Pikefall Expedition area in Algoroc no longer crashes the game. The event stays switched off until it has been checked in the game.
- The elevators at Exo-Site N22 in Celestion and on the excavation cliff in Algoroc are back and carry players up and down. (Reported by players, community contribution)
- Lifts now have one car at each end, instead of a second car that never moved.
- Everything's Coming Up Radishes: pulling a Wiggleroot Radish now counts toward the challenge.
- Challenges now announce the rank you finished on instead of the next one up. (Reported by players)
- An NPC at Exo-Site N22 in Celestion, and the fleeing settlers in an Everstar quest, no longer vanish a moment after appearing. (Reported by players)
- Scientist scanbots now recognise scan targets that come into view after the bot is summoned. (Reported by players)
- A Scientist's scanbot is now cleared when the player dies, so the next press summons a new one. (Reported by players)
- Players are no longer left attached to an invisible vehicle when it is destroyed or despawns while they ride it. (Reported by players)
- Activating a vehicle, such as the Corpse Rider hoverbike in Road Kill, now boards it, and the rider is set down again after five seconds.

### ⚠️ Known Issues

- Honeyhive Harvester corpses stay in the air in their standing pose until they fade.
- The Corpse Rider hoverbike in Road Kill shows no exit control and keeps flashing while it is ridden. The rider is set down after five seconds.
- A creature next to the Big Bored Barrel in Southern Grimvault stands inside the ground.
- Fighting the Reprogrammed Augmentor in the Augment Facility X426 in Whitevale can drop a player through the floor.

## 2026-12-12: 1.2.2: Stylists open, Soldier SWAT missions finish, and 49 quest and combat fixes

### ✨ New Features

**Everyone**

- Stylists are open: visit a Protostar Appearance Modificator to change your character's look. (Community contribution)

### ⬆️ Improvements

**World**

- Abilities used near lots of players respond faster: the server now checks who an ability's area actually covers before working out each player's full details. (Community contribution)

### 🔧 Fixes

**Everyone**

- Runecrafting: gear that comes with two empty rune sockets now starts with two rune slots, not four.
- Communicator calls no longer ring while the world is still loading after you log in.
- Taking one attachment from a mail no longer blocks the others until you log in again. (Reported by players)
- Reaching level 14 now gives you your housing plot at once, so the teleport home works without logging out and in again.
- Lasting cooldown reductions, such as AMPs like Well Equipped and timed global cooldown reductions, now shorten the cooldowns they name for as long as they last.
- The Thayd and Illium teleports taught by Transmat Coordinates now work when clicked. (Reported by players)
- Harvest nodes no longer show a vendor prompt. (Reported by players)

**Esper**

- Crush now hits the enemies around its target as well as the target. (Reported by players)
- The Tactician buff now drops when you move and returns once you stand still. (Reported by players)

**Quests**

- Trooper Renzo's wife now appears only in Thayd for A Widow's Closure, with his journal still available by his body in Northern Wilds for Final Farewell. (Reported by players, community contribution)
- Nine quest items are available again through the tracker while their objectives are open, and the Loftite Railgun and Targeting Laser grant credit only once per target. (Reported by players, community contribution)
- Fashion Designer Alexxa, Reaper Serge and Field Medic Lutton once again offer their daily quests in Larallen Lowlands, Woodhaven and the De-Probing Center, respectively. (Community contribution)
- Retrying a Botched quest from the quest log now clears the failed attempt's progress and saves a fresh attempt that stays active even if you select Retry again. (Community contribution)
- All four Exile Express deliveries now use furniture already in the area, including a container for the Merchant delivery and a weapons crate for the Military delivery. (Reported by players, community contribution)
- Trapped Scanbots are renamed when freed, and the units of the quest are shown only to players who need them. (Reported by players, community contribution)
- In You Can Run..., speak to Ric Longshanks to get Gambler's Glue in the quest tracker, then use it on him from within 32 metres to complete the step. (Reported by players, community contribution)
- In Fiery Vengeance, an Incendiary Grenade now triggers a two-second flame effect on the shack it hits before the shack disappears from your view. (Reported by players, community contribution)
- In Hunter and Gatherer, a successful Frozen Plant pull now counts as one Tundra Tuber toward the quest, once per plant. (Reported by players, community contribution)
- In Chemical Warfare, closing a Poison Gas Canister now stops its spray for you, and the spray stays hidden when you return to the area. (Reported by players, community contribution)
- Indigenous Mapping now requires casting Release Mapjabbit at each of its four marked sites, so entering a marker or using the Savage Coast Radar Dish no longer grants credit. (Reported by players, community contribution)
- Dominion players can now collect all ten Whitevale supplies for Special Delivery by walking up to them at ground level, and each collected supply disappears for that player. (Reported by players, community contribution)
- The Point Firestorm Fuel Tank now explodes once per spawn, damages anyone within seven metres of the tank and awards mission credit to the first Soldier who arms it. (Reported by players, community contribution)
- At Thayd's Blue Horizon Museum, the Loftite Crystal Skull and Eldan Prismatic Lens now appear on their pedestals as soon as you complete the matching objectives and remain on display when you return. (Reported by players, community contribution)
- In Wigwalli Playgrounds, the Pristine Snow that was trapped under a snowy tree now sits on clear ground so you can collect it for A Frosty Request. (Reported by players, community contribution)
- The Exile quest Vouchers: What Are They Good For? now requires buying a Resource Wrangler 1000 from Brigade Researcher Seagarden in Thayd, where the quest marker still leads you. (Reported by players, community contribution)
- In Dropped and Gone, recover the Stolen Data at Meadow Point after locating the XAS leader to complete the quest objective. (Reported by players, community contribution)
- In Redmoon's Reekage, Redmoon Buccaneers stay visible after Migisi's Stinkbomb hits, so its impact and follow-up effects can play. (Reported by players, community contribution)
- The three Black Hoods cages at Poxbrew Enclave now contain Enclave Prisoners, and the cages are still the cure targets for The New Plague. (Reported by players, community contribution)
- In Dominion Reserves, Create Projection now places a holographic copy beside the target for three seconds while your character keeps their normal appearance. (Reported by players, community contribution)
- Soldier: Fire in the Hole can now be finished. Burrow Buster Grenades close the burrow they are thrown at. (Reported by players)
- During This Little Land of Mines, nearby players now see a single Crimson Siege Tank during the minefield watch, both while it moves and after it parks. (Reported by players, community contribution)
- In Tremor Ridge Kidnappings, opening either Marauder Cage variant frees its captive for your character and counts only once per cage. (Reported by players, community contribution)
- In Fiery Distraction, each Skeech hut you light shows flames immediately even when you stand still, and only you can see the flames until you turn in the quest. (Reported by players, community contribution)
- During Decontamination in Celestion, the five Quarantine Cages each show an Infected Mordesh until you treat that cage, with visibility following each player's quest progress. (Reported by players, community contribution)
- The Carrying Rakon's Crate effect now clears when you successfully turn in Citizen Concerns. (Reported by players, community contribution)
- After completing Girrok Ate My Status Report, you can read and reread the Exile Status Report in Greyshore. (Reported by players, community contribution)
- In The Big Bang, each Fuel Control Panel now counts only once per player, so sabotaging another panel is required to advance the quest. (Reported by players, community contribution)
- In Hostile Negotiations, sounding the horn starts two Falkrin waves at Bloodtalon Perch, with credit after the final kill for nearby players on the fight step and a retry if the encounter resets. (Reported by players, community contribution)
- In Dark Moodie Magic, approaching the Witchrock Catacombs marker starts a fight with two Ancient Skeletons that grants credit after the second kill and can be retried if the encounter resets. (Reported by players, community contribution)
- In Composing a Toxoid, Draken injected with Bloodbane Toxoid now stay visible until the poison kills them. (Reported by players, community contribution)
- While the security waves are missing, using each Exo-Lab console in quest order in Last One In, Shut the Door completes its defense step even if you stand still. (Reported by players, community contribution)
- Both Exile Patrolships in Deradune follow their original flight routes again, keeping a target within reach during Surface-to-Air and maintaining their recorded pace through repeated stops. (Reported by players, community contribution)
- Jumping through Loftite Crystals now gives the jump boost and collection credit in Algoroc, and counts toward Empowered Tower outside Exo-Lab 729 in the Northern Wilds. (Reported by players, community contribution)
- In A Meeting in Darkness, one successful Bonebound Totem activation now advances Apprentice Laveka's demonstration even if you stay in place. (Reported by players, community contribution)
- In Small Modifications, the Aggression Enhancer stays available through the kill step and turns a living Unmodified Pumera into an aggressive Enhanced Pumera that counts toward the quest when defeated. (Reported by players, community contribution)

**World**

- In normal and veteran Fragment Zero, Project Matron appears when her defeat objective opens and can still be defeated before you search Crewmate Syrus's body. (Reported by players, community contribution)
- Cone attacks from creatures now hit the right side when the creature has turned more than a half turn.
- Careful Descent in Deradune now checks how you land at the Canopy Tree, so a fall that costs health fails the challenge and a safe descent completes it. (Reported by players, community contribution)
- A Discovery Stash is now shown only to the player who uncovered it. (Reported by players, community contribution)

## 2026-12-10: 1.2.1: Protogames Academy rebuilt: Super-Invulnotron and Seek-N-Slaughter reworked, Everstar Grove brought to life, a Discovery Stash, and 110 fixes

### ✨ New Features

**Quests**

- Northern Wilds: once Wreckage Refuge is done, drinking Nooks' Warm Brew by the wreckage fire now gives Feeling Warm, a small run speed bonus. (Community contribution)
- Settler: an improvement built at a depot now appears beside it while it lasts, such as a health station, the bank box, a mortar team or the Aurin War Council. (Community contribution)
- Explorer: in the Northern Wilds, the Unusual Rock and the Hidden Path switches now reveal a way of stones up to the vistas of Direct Survivors to Camp and Sniper Support. (Community contribution)
- Everstar Grove: waking Elderoot at the Espernetic Interface and speaking with him now play the cinematics: the tree waking, and the Dominion attack that burns it. (Community contribution)
- Everstar Grove: after Elderoot burns, the refuge shows the attack: fires in the camp and on his crown, fallen and fleeing settlers, and Dominion ships over the grove. (Community contribution)
- Northern Wilds: once Contact with Thayd is done, the burning wreck of the rescue ship lies by the landing zone of Settler's Reach. (Community contribution)

**World**

- Discoveries: uncovering one now leaves a Discovery Stash. Open it to get the loot; it disappears once opened or after two minutes. Before, the loot dropped at once and the chest beside it could not be opened. (Community contribution)
- Everstar Grove: the Radioactive Pools round the Dawngrazer Rampage vista are dangerous again. Standing in them fills a radiation meter, and the higher it climbs the harder the radiation poisons you. (Community contribution)
- Northern Wilds: avalanches now slide down the slope to the Ancient Tower path, as Snow Smash does.
- Dungeons and adventures offer the challenge of guiding a rookie through them when the group has a player who has never finished them. (Community contribution)
- Settler hubs: every resource node a hub can have now spawns, each in its own slot, and can be used from the game. (Community contribution)
- Gathering: a harvest node now shows an F prompt. Pressing F starts a two second gathering cast and the node's loot comes to you; the tool, tier and tradeskill the node asks for apply to the press. Farming nodes are gathered at once. (Community contribution)

### ⬆️ Improvements

**Everyone**

- Boxes that state an amount (a Bag of Renown, a Pouch of Prestige, a Crate of Krogg Kash) now open into that amount when you right-click them.
- A dye box (Common Dye Bag, the Premium Dye Crates) now opens into one random dye, rarer dyes less often. The dye may be one you already know; the game then tells you which one it was.
- An attack its target deflects entirely now shows as a miss on that target, for the attacker and the target.
- When the server ends your session (a kick by a game master, a suspended account), the game now tells you why instead of reporting a lost connection.
- Addons that talk to your group over a group channel, such as cooldown and interrupt trackers, now hear each other's messages. (Community contribution)
- Sharing a quest now tells you who was offered it, who already has it or has finished it, and whether they accepted or declined.
- Map pings now reach your group: members in the same world see where you pinged on the map.
- Supply bags, scrap boxes and carcasses open into crafting materials again, as in 1.2.0. PvP and tradeskill kits, dye collections, rune sacks and lockboxes stay shut and are kept. (Reported by players)
- Your position is now saved and checked correctly even when the game sends rarer kinds of movement.

**World**

- The first pet summon after a restart no longer stalls the zone for up to 3 seconds.
- The server prepares its lookup tables when it starts, so the first zone entry or quest accept after a restart is not slow.
- A zone starts its clock once it has finished loading, so a restart no longer shows every zone as seconds late before anyone has entered it.
- While the zones warm up after a restart the server's health report says starting, not degraded, and lists the warm-up alerts apart; a real fault still shows as one.
- A Settler entering a zone no longer makes the zone stutter while its hubs' depots are placed.
- Scripted creatures cost the zone less server time while nobody is near them.
- Other players now appear when they come within 200 metres of you and leave your view beyond 220 metres, so busy zones send far less traffic and lag less.
- Zones with many creatures lag less: the server works out which creatures you can see from where they stand, instead of checking every creature in the zone.
- The server encrypts and decrypts game traffic faster, and keeps the zone maps that say which part of a zone you are in loaded in memory instead of reading them from disk.
- Creatures that are not chasing you now walk at their model's walking speed, not one fixed speed. (Community contribution)
- A creature ability whose damage the game data leaves empty now hits for 1.5 times the creature's own attack, so such abilities no longer hit for 0. (Community contribution)
- Path holdouts: each wave sends three or four creatures, the easier versions first and the harder ones in later waves, and every kind of creature in the holdout comes. (Community contribution)
- Protogames Academy: Seek-N-Slaughter has been reworked. He waits to be pulled, also after a wipe. (Community contribution)
- Protogames Academy: Seek-N-Slaughter's Homing Missile comes 10 seconds into the fight and every 25 seconds after, and can pick anyone in the group within his room. (Community contribution)
- Protogames Academy: Seek-N-Slaughter's Barrage comes 15 seconds into the fight, then 25 seconds after each one ends or is interrupted. (Community contribution)
- Protogames Academy: Seek-N-Slaughter sends out a Bomb-O-Tron in the middle of the room at 75, 50 and 25 percent health. Taking him past more than one of these at once sends out only one bomb. (Community contribution)
- Protogames Academy: A Bomb-O-Tron shows its cast bar but no circle on the ground, and disappears at once when killed. (Community contribution)
- Protogames Academy: A warning appears in the middle of the screen each time Seek-N-Slaughter sends out a Bomb-O-Tron. (Community contribution)
- Protogames Academy: Icebox Mk. 2 waits to be pulled, and his Frost Machine stands in the middle of the arena from the start. (Community contribution)
- Protogames Academy: the Frost Machine freezes three quarters of the room and leaves one quarter safe, a different one each time. The frost hurts every second you stand in it. (Community contribution)
- Protogames Academy: a warning appears in the middle of the screen each time the Frost Machine activates, and the chat log says when Melee Mechs join the fight. (Community contribution)
- Protogames Academy: Melee Mechs come in threes from the Frost Machine's second cast. A new wave waits while mechs of an earlier one are still alive. (Community contribution)
- Protogames Academy: Icebox Mk. 2 hits his target with melee attacks and Blast, and none of his attacks can be interrupted. (Community contribution)
- Protogames Academy: Phineas comments on the Frost Machine during the Icebox Mk. 2 fight. (Community contribution)
- Protogames Academy: Super-Invulnotron waits in his room until the group pulls him, faces his ready circle, and runs faster than a player, so he can no longer be outwalked. (Community contribution)
- Protogames Academy: at 75%, 50% and 25% Super-Invulnotron shields himself and a gold beam links him to an Energized Generator. Bring him into its field to break the shield. (Community contribution)
- Protogames Academy: Super-Invulnotron's first two generators stand at the edges of the room, never twice in the same place, and the last one in the middle. (Community contribution)
- Protogames Academy: damage him past more than one shield at once and each skipped generator appears too. Any of them breaks his shield, and the others stay until the fight ends. (Community contribution)
- Protogames Academy: Botherbots arrive 10 seconds into the Super-Invulnotron fight, one at first and two more each time his shield breaks. They come in from the walls and bounce across the room much faster than before. (Community contribution)
- Protogames Academy: a warning appears in the middle of the screen as each wave of Botherbots arrives. (Community contribution)
- Protogames Academy: the Energized Generators cannot be destroyed; only Super-Invulnotron sets them off. (Community contribution)
- Protogames Academy: on normal difficulty Super-Invulnotron no longer uses Smash and Pound, Blast or Kinetic Lance. (Community contribution)
- Protogames Academy: a generator explodes once when Super-Invulnotron reaches it, not three times, and Phineas speaks when the first Botherbots arrive. (Community contribution)
- Looting and quest steps no longer wait on the database for your bags, so one slow save no longer holds up everyone in the zone.

**Website**

- Changing your password on the website now signs out your other website sessions and your game login. A website sign-in now lasts at most 30 days.
- The activity export on the website now downloads in pieces, holds up to 100,000 events and can be downloaded three times an hour.

### 🔧 Fixes

**Everyone**

- Opening a box that holds more than crafting materials (a PvP kit, a rune sack, a lockbox) no longer destroys it for a few ore. A box whose contents the game does not know yet now stays in your bags. (Reported by players)
- Logging out during a flight, or while the zone is busy, now saves where you are instead of where you last stood still.
- Rapid Transport takes its fare only when you travel. If the trip cannot be made, you keep your credits.
- A failure while saving looted credits no longer interrupts the zone for everyone in it.
- Each hit and heal now makes one line in the combat log, not two.
- Saving your position no longer disconnects you when the game sends an unexpected position.
- Abilities that raise or lower the damage and healing between a marked target and you now work: Analyze Weakness, Nano Spike, Cheap Shot, Nerve Induction, Fusion Probe and Unsteady Miasma. (Community contribution)
- Abilities that shorten another unit's cooldowns now do so, such as the Spellslinger's Affinity heal and the Engineer's bots resetting their commands. (Community contribution)
- Abilities that change how a weapon or item looks while they last now show the change. (Community contribution)
- /resetinstances no longer raises an interface error when the instance settings window has not been opened. (Community contribution)
- Moving decor from your bags into the housing crate no longer disconnects you.
- Teleporting from a lift or another moving platform now puts you at the destination, not far away; a teleport from the Arboretum lift used to put you over Whitevale. (Community contribution)
- A database failure while paying for an AMP respec no longer interrupts the zone for everyone in it; the respec is refused and your credits are kept.
- Listing an item on the auction house now takes the fee the window shows; it took about six times as much.
- Using an Illium or Thayd Transmat Coordinates item now adds that city's teleport to the Recall list, and it stays after you log out. (Reported by players)
- Trampolines, launch pads and bounce mushrooms now launch the player who lands on them. A creature's knock-up that deals damage still does not. (Reported by players)
- A character who logs out right after a taxi lands keeps the taxi's destination instead of returning to an earlier spot. (Reported by players)
- The Account Depositron, bankers, auctioneers and other service NPCs no longer open a vendor window with a made-up list of goods. (Reported by players)
- A challenge no longer starts when you log in or change zones inside its start place; it starts when you walk into that place. (Reported by players)
- A hoverboard stays visible while you ride it, even after you change gear or costume. (Reported by players)
- Holding the sprint key through a fight now sprints again when the fight ends, without pressing it again. (Reported by players)
- A gathering tool such as the Laser Pickaxe is shown in the character's hands. (Reported by players)
- Sprint mode sprints again when a ride ends, without switching the movement mode. (Reported by players)
- A challenge that ends before any tier is reached can be started again straight away from its Retry button, instead of after 30 minutes. (Reported by players)
- The Complete button on a finished challenge shows the points it earned. (Reported by players)
- On a ground mount, the run setting now rides at normal speed and sprints only while you hold sprint; the sprint setting still sprints. (Reported by players)
- The Explosive Energy datacube in the Larallen Highlands of Ellevar stands on the ground beside its geyser, where it can be picked up, instead of hanging out of reach in the air. (Reported by players)
- Being teleported to another zone or into an instance while casting ends the cast, instead of leaving its animation playing. (Reported by players)
- With the bank open, right-clicking an item moves it between your bags and the bank. (Reported by players)
- The game's login and world servers now limit repeated password attempts and the number of connections from one place, and close connections that send malformed data, so they stay up for everyone under attack.

**Engineer**

- An Engineer bot that falls far behind while you run or sprint is brought back to your side. (Reported by players)

**Spellslinger**

- Gate's stun and interrupt now hit what lies along your dash, from where you started, and not beyond where you land. (Community contribution)
- Spell-surged abilities show their cooldown on the action bar. (Reported by players)

**Stalker**

- Nano Dart and Nano Virus hits show their number and their combat log line.
- Pounce now leaps forward when no enemy is in reach, instead of spending its cooldown without moving. (Reported by players)

**Quests**

- Loftite Pike: you can take Mining Opportunity again. (Reported by players)
- Germinating Concern: the portal of the first step now stands at its marker. (Reported by players)
- Indigenous Intelligence: the Skeech of Coldburrow Cavern now stand at the kill marker. (Reported by players)
- Tempest Refuge: the Groundswell fighters of the kill step now stand in the town, at the kill markers. (Reported by players)
- A Meeting in Darkness: standing at the totem now completes Survive Apprentice Laveka's demonstration. (Reported by players)
- Northern Wilds: the Skeech Frostlord now waits in Coldburrow Cavern for Slay Frosty, and the Xenobreeder's head earns Xeno Evil. Other achievements for obtaining an item count too. (Community contribution)
- Cosmoling Chaser, Cosmotail on the Rocks and Call Out the Code can be completed: their freezing and inspiring abilities now show on the quest tracker and count the creature they are used on. (Community contribution)
- Secure Landing, Mutually Assured Destruction and Forging Ahead can be completed: their last step, a scene to wait for or watch, now completes with the step before it. (Community contribution)
- Redmoon Terror: Ish'amel, the Redmoon Engineers, Mordechai, Star-Eater and Laveka now speak over the communicator as each of their fights opens. (Community contribution)
- Ability Training 101: the missed call in the Northern Wilds now starts the quest, and the M.A.C. takes the hand-in. (Reported by players)
- Horizon: the wait for the teleporter now ends once you stand where the construction crew works, so the quest moves on. (Reported by players)
- Power Uncorrupts: the Harmonious Portal now appears at the Terrace and takes you on to the Keeper's Sanctuary. (Reported by players)
- The Warhammer of Ugreth Foe-Breaker, the Stormseeker Tech-Tome and the Megadroid Positronic Chip now have their display stands in the New Imperial Museum of Illium, so the donation quests can be finished. (Reported by players)
- Into the Wild: scouting Wildwood Grove now completes the quest, so you can turn it in. (Reported by players)
- Toxin Feeders and Neurotoxin Samples: killing the Toxic Fraz and Toxic Frizlets in the cave now counts. (Reported by players)
- The Caretaker in the Elder Vault calls with Automated Repairs as soon as Seizing Control is finished, without leaving and re-entering the zone. (Reported by players)
- The Storm's Power's storm emitters and Burn the Vermin Out's Alpha and Bravo turrets stand on the ground, where they can be reached. (Reported by players)
- Defeating Wrathbone in veteran Protogames Academy counts for the Academy Award quest. (Reported by players)
- Mixing Mayhem: the Festive Mystery Drink is now in Shindig Hollow, so the taste test can be done. (Reported by players)
- Mixing Mayhem: the people and props of Shindig Hollow stand on the ground, and the Dominion version has its giver, ingredients and drink in Auroria. (Reported by players)
- Journey to Woodhaven: the second Greenbough Guardian no longer stands at Woodhaven before the ride. (Reported by players)
- Explorer: the Trailblazing flags in the Everstar Grove give their speed bonus once per flag instead of again each time you run back through one, and every stack of the bonus now adds its run speed. (Reported by players)
- Breaking Eggs and When the Gooing Gets Tough: a Trapped Scanbot you have freed is no longer offered to you again, and other quest objects you have finished with leave your view the same way. (Reported by players)
- Disturbing Data: the holographic Chua beside the Chua Datacenters can no longer be attacked or looted, and other quest scenery drawn the same way no longer fights. (Reported by players)
- Rockridge Recovery: each Dead Explorer can be used and counts toward the mission, instead of all four showing as done after the first; other Explorer and Soldier missions with several objects to use mark each one done the same way. (Reported by players)
- Leveling the Field: after you remove the Carrying Shield Parts buff you can pick up another Shield Part. (Reported by players)
- Indigenous Mapping: each step now needs you to release a mapjabbit in its place; arriving there no longer completes it. (Reported by players)
- Show and Tell: coming back to Mesmer Radu with the captive buzzbing now returns it, so the quest can be finished. If you were already standing beside him, step away and walk back. (Reported by players)
- Something Old, New, Eldan, and Blue: getting the map from Treasure Hunter Ram now moves the quest on. If you were stuck after the map step, talk to him again. (Reported by players)
- Meeting with Metal Maw Prime: taking the elevator to Deepfreeze Containment completes the step; players already there complete it by moving. (Reported by players)
- The relic displays in the Blue Horizon Museum and the New Imperial Museum of Illium appear on their pedestals once the relic is handed in. (Reported by players)
- Cracking the Code: hacking the Exile communications relay now also plays the communique, so the quest can be finished. (Reported by players)
- An All-Consuming Passion: Play Recording near the Dazed Mutation now lures it back, the reunion follows, and the quest can be finished. (Reported by players)
- Survey Says: the objective now stays on screen until all five fallen surveyors in the Howling Hills have been searched. (Reported by players)
- Skywatch Must Hold: the foes near the Skywatch Transmat Terminal in Galeras now stand on the ground instead of attacking from beneath it. (Reported by players)

**World**

- Creatures chasing a player who jumps now stay on the ground instead of rising and sinking with the jump. (Community contribution)
- Discoveries: an indicator you have uncovered now fades out for you and cannot be pressed again for path experience, even after a logout. (Community contribution)
- Kraggar: the earthquakes can no longer be interrupted, and their pulses stop when the cast bar ends. (Community contribution)
- The Gauntlet: the tracker now asks you to speak to Pilot Taboro first, then gather in the shuttle's airlock, which takes the group on to the Proving Ground. (Community contribution)
- Datascape: the Oculus's three Optimized Memory Probes are now P2-Z, TX-67 and ED-1, each with its own name and its own objective. (Community contribution)
- Datascape: Gloomclaw now comes up at the corridor sections the client places, one in each section, instead of at points spaced evenly along the corridor. (Community contribution)
- Walatiki Temple: the tracker now shows Prepare for Battle during the countdown, as the Slaughterdome does. (Community contribution)
- Walatiki Temple and Crimelords of Whitevale: players now start at the client's own starting points. (Community contribution)
- Sanctuary of the Swordmaiden: the Totems of Flame challenge and the Kill Enemies objective now count towards the medal. (Community contribution)
- Ultimate Protogames: H.M.S. Phineas's Accelerated Eradication optional now counts, and fails when a marauder lives 25 seconds after its wave arrives. (Community contribution)
- Kel Voreth: Trogun's opening is no longer skipped by the hit that pulls him.
- Kel Voreth: Drokk's Bombshell stage now lasts 26 seconds.
- Creature abilities that sweep along a line, such as Strafing Run and Earthen Wave, now land point by point along it. (Community contribution)
- Immunities to particular abilities now work: bosses immune to knockbacks, stuns or interrupts, and protections against one hazard, shrug those abilities off. (Community contribution)
- Creatures whose attack lunges or blinks to their target, such as many bites and strikes, now reach it instead of attacking from where they stood. (Community contribution)
- They Came from Fragment Zero!: killing a prototype before its step opens no longer locks the expedition; the kill counts when the step opens. (Reported by players)
- Challenges: Egg Smasher, Target Practice, Ride the Updraft, Holo-Visions and the Blasted Landscape defence now count the creatures they name, and the eggs of Egg Smasher can be attacked. (Reported by players)
- Challenges: unfinished test challenges with no name no longer appear in the challenge log.
- Loftite Collector: jumping through a Loftite Crystal now counts for the challenge. (Reported by players)
- Path holdouts: a Soldier who leaves the zone during a holdout (released, teleported, logged out) now has it end, instead of keeping it open on their screen; pressing the beacon again after joining gives the status again. (Community contribution)
- Map ground heights that carry the data's flag no longer read as 4,096 metres too high, which blocked line of sight and put corpse falls and Settler resource nodes on the wrong ground. (Community contribution)
- Gathering: a node you break by damage now counts once for quests, paths and activities, as an F press does.
- Explorer doors that show a prompt, such as the Necrohive Entrance in Auroria and the Chua tunnel exits in Deradune, now take you through. (Reported by players)
- Help Wanted: using the wine glasses and bottles now counts toward the challenge. (Reported by players)
- Six mailboxes that could not be used now work, including those at Tempest Chronicle House, XAS Forward Camp and Skywatch in Galeras. (Reported by players)
- Fragment Zero now has a way out: a transport ship appears on the surface when the expedition ends. (Reported by players)
- The Eldan Teleporter into Exo-Lab 83 in Galeras puts the player on the lab floor instead of below the map. (Reported by players)
- Only one Artemis Zin stands in the Exo-Lab after The Elder Cube is taken. (Reported by players)
- They Came from Fragment Zero!: Captain Hugo now waits at each stop until the Skeech who ambush him there are defeated, for up to 90 seconds, instead of running on alone. (Reported by players)
- They Came from Fragment Zero!: defeating Project Matron before the expedition reaches her step no longer locks it; the defeat counts when her step opens. (Reported by players)
- Protogames Academy: Phineas's line about managing threat plays when the Icebox Mk. 2 fight begins, not at Seek-N-Slaughter. (Community contribution)
- Protogames Academy: Phineas introduces Super-Invulnotron after Icebox Mk. 2 falls. (Community contribution)
- A communicator line that opens a dungeon objective no longer plays again each time the objective makes progress.

**Website**

- Notices on the website now close by themselves after a few seconds.
- The website now limits repeated password attempts. After too many, wait 15 minutes or reset your password by email.
- The Windows launcher now sets the game's Patch file times back before it starts, so a client copied through an archive no longer opens the old patcher. (Community contribution)
- A banned or suspended account is now signed out of the website and can no longer return to the game with a login made before the ban.
- The game now refuses an account whose email address has not been verified, as the website does.
- To protect accounts from attackers, the sign-in and sign-up pages no longer reveal to strangers which email addresses have an account. If you sign up with an address that already has one, that address gets an email saying so.
- To stop mass sign-ups by bots, the website now caps how many new accounts can be made across the whole site each hour. The cap is far above normal sign-up numbers.

## 2026-12-09: 1.2.0: OmniBits from kills, Esper fixes, /c idea, less server work in busy places, Forgot password, and many quest fixes

### ✨ New Features

- Send a suggestion with /c idea followed by your words. /c idea list and your website dashboard show the ones you sent.
- OmniBits: creature kills that give experience now drop OmniBits, 3 per drop, up to 360 a week, at most one drop a minute. None drop at level 50 yet. (Community contribution)
- Website: the dashboard links to every bug report you have sent, 50 a page, where you can read all you wrote and see where each one stands.
- Commodities Exchange: you can sell crafting materials straight from your supply satchel.
- Forgot your password? The sign-in page can now email you a link to choose a new one. It works on the website and in the game.
- Hoverboards leave a trail behind them while you ride.
- For the test world, which is not open to players yet: an account with no characters there is given ready-made level 3 ones.

### ⬆️ Improvements

- The server does less work when players move, see creatures, loot, open vendors and log in, and spells in big zones find targets faster.
- Walking in the open world, your place is saved every few seconds, so after a server crash you come back near where you were. It is not saved while you are mounted, riding or inside an instance.
- Engineer bots and other class pets no longer attack crates, terminals, mailboxes and other objects you click to use. (Reported by players)
- Protogames Academy: Gromka the Flamewitch and Iruki Boldbeard have been reworked, and the standing exit portals are gone. Leave by the Exit Panel, /c leave, or at the end of the run. (Community contribution)
- Creatures stand at their attack's reach and are no longer pushed back when you walk into them. Ranged attacks are used from where the creature stands. (Community contribution)

**Field Kit 1.1.13**

- The Field Kit's entries in the quest tracker's right-click menu are now placed above the game's own.

### 🔧 Fixes

- Logging out after a teleport and a walk back now saves the place where you are standing.
- Closing the game in the middle of a fall no longer saves that spot in mid-air: you come back where your place was last saved on the ground.
- Creatures that are snared, for example by a Spellslinger's Chill, now chase you more slowly.
- Creatures chasing you over a hill now follow the ground instead of running through it.
- Deradune hoverboard course: riding over a jump ramp now launches you.
- Protogames Academy: Super-Invulnotron's shield breaks when you bring him into his Energized Generator's field, which now pulses whether the generator is fighting or not. Do not attack the generator: it is on your side. (Reported by players)
- Protogames Academy: Super-Invulnotron's shield no longer stays up for good if his generator disappears. The 1.1.5 note that the generator could be destroyed was wrong.
- Townspeople, quest characters and other units with no attack no longer run after a player of the other faction who hits them. (Reported by players)
- The entrance pads of Sim Cores A-01, H-01, M-24, G-33 and W-28 now carry you into the Sim Core and back out. (Reported by players)
- The teleporter to the New Imperial Museum at Spaceport Alpha takes you there and back, and Artemis Zin waits in the museum to take the relic quests. (Reported by players)
- Paths: the rank titles and uniform pieces for your faction are now given when you reach their path rank. (Reported by players)
- False Retreat: the marker stays where you dropped it, and the second press leaps you back to it and knocks down nearby foes. (Reported by players)
- Road Kill: the hoverbike now waits at Inception's Hold for Dominion players. (Reported by players)
- Last One In, Shut the Door: both "Defeat Exo-Lab security measures" steps now complete beside their consoles, as well as at the lab's entrance. (Reported by players)
- Quarantine: the module generator now gives you the scanning program, so the lowborn citizens can be scanned. If you already used it, use it again. (Reported by players)
- Hazmat Training Course: the suit stand now puts the hazmat suit on, so it can be recharged. If you already used it, use it again. (Reported by players)
- Data Loss: Brinlanya Moonstone no longer stands over the stolen data before you recover it; she shows up after, for the fight. (Reported by players)
- Burn the Vermin Out: the turret locations no longer vanish when you walk past them. If you are stuck, abandon and retake the quest. (Reported by players)
- Dying while sitting in a vehicle now frees its seat, so the next player can get on. (Reported by players)
- Morek Throg's Lair: the way out takes you when you walk through its swirl, not only through its exact middle. (Reported by players)
- Spellslinger: Flame Burst becomes usable for a few seconds after you land a critical hit. (Reported by players)
- Challenges: Grim Cargo, Scrap Yard and Roan Skulls now count the items you collect. (Reported by players)
- Fragment Zero: the search inside the Incubation Complex completes once you are inside, so the prototypes' kills count and Crewmate Jo's corpse can be searched without walking back out. (Reported by players)
- Fragment Zero: finishing the expedition now completes "Expedition: They Came from Fragment Zero!"; walking past the transport in Deradune no longer does. If yours is at 0, finish one more run. (Reported by players)
- Calling the Arkship: Technician Nanci now stands where retail had her, behind the Chronicle House. (Reported by players)
- Portside of Starboard: Young Migisi now waits on the wooden stake inside the Fortune's Fool, not outside at the hull door. (Reported by players)
- Deciphering the Unknown: Calidor Antevian now stands inside the Recombination Complex, where the hand-in marker points. (Reported by players)
- Caged Science: each of the four cage panels now counts on its own, so the quest can be finished. (Reported by players)
- Changing your email address now keeps your password working, and the confirmation page asks for it. If an earlier change left you unable to sign in, use "Forgot your password?".
- Confirmation links for an email change that were sent before this release no longer work: ask for the change again.
- A password reset or a change of address now signs out open website pages and game connections, including at character select.
- Nullifier now damages about every second while its field stands. (Reported by players)
- Engineer: Feedback becomes usable after you glance an attack. (Reported by players)
- A creature whose cast you interrupt now goes back to fighting instead of standing still. (Reported by players)
- Esper: the tier 8 Psi Charge gives its Psi Point at three stacks. (Reported by players)
- Esper: Illusionary Blades adds its extra hit to Psychic Frenzy and Blade Dance, and Illusion stacks last while you keep casting it, then fade one at a time. (Reported by players)
- Esper: the AMPs B-I-N-G-O, Quick Response, Follow Through and True Sight now do something. (Reported by players)
- Travel to Sylvan Glade now counts when you get there on your own, not only on the caravan ride. (Reported by players)
- The mount quests: Crankshaft and Throttle now also wait where the course ends, so you can hand in there. (Reported by players)
- A Sticky Situation: the tank is also located when you are where its honey is. (Reported by players)
- In a dungeon, adventure, expedition or raid you can no longer wake at the Holo-Crypt while someone in your group is still fighting there. Exit Instance is unchanged. (Community contribution)
- Creatures that die keep the way they were facing. (Community contribution)
- Shielded bosses no longer show a damage number for hits they cannot take. Interrupts still land. (Community contribution)
- Fair Trade: you can no longer hurt the Arcanist you are escorting. (Reported by players)
- Yeti Extermination: killing the Icemaw yetis now counts. (Reported by players)
- The Burned Journal: the Singed Pages can now be collected, by running into them. (Reported by players)
- Facing a creature no longer disconnects you when the game saves your place.

### ⚠️ Known Issues

- Tresayne's Late Arrival: the energy orbs to jump through are not in the world yet, so that step cannot be done.
- Last One In, Shut the Door: no security measures appear; each defence step completes by standing beside its console.
- Road Kill: running the zombies over is not built; kill them by any means.
- Hazmat Training Course: the suit stays on you until you log out after the quest.
- Burn the Vermin Out: the four turret locations stand together at the town centre, not in front of the buildings.
- Paths: with full bags, a uniform piece given for a rank is lost, so keep a slot free.
- Outpost M-13: the door off the Steady Traveler's bridge still does not open.
- Expedition: Infestation can still complete at its start beside Tolben.
- Fragment Zero: prototypes killed before their step opens do not count or come back, and the Life-Overseer's hologram at the airlock may not appear.
- Datascape, Genetic Archives, Initialization Core Y-83, Redmoon Terror and Crimelords of Whitevale have no exit portal at the start.
- Mining and other gathering nodes do not open a target frame or show a health bar.
- Two lifts in the Northern Wastes sit offset from their landings; this comes from the game data.
- Protogames Academy and Stormtalon's Lair: boss mechanics keep improving; some abilities, effects and phases are not in yet.
- Esper: the tier 8 Illusionary Blades damage bonus per stack is not applied.

## 2026-12-08: 1.1.5: Fall damage, Protogames Academy and Stormtalon's Lair bosses, Crafting Voucher turn-ins, lighter busy zones, and community fixes

### ✨ New Features

- Fall damage: long falls now hurt, and a drop of about 60 metres kills a character at full health. The Explorer's Safe Fall reduces it and fall immunity buffs prevent it; mounts, taxis and lifts are exempt. (Reported by players)

### ⬆️ Improvements

- Busy zones such as Alizar run lighter: creatures near players no longer re-check themselves from scratch every second, so lag in crowded areas drops.
- Protogames Academy: a ready circle stands before every boss, and the fight starts once the whole group stands in it. The Launcher throws you across the first room, and teleporters take you on after each boss. (Community contribution)
- Protogames Academy: Super-Invulnotron now throws, tethers and disarms, Phineas greets you with his welcome scene, and an interrupted boss's interrupt armor no longer comes back. Its boss mechanics keep improving. (Community contribution)
- Stormtalon's Lair: Blade-Wind's Channelers now show their Sonic Barrier, and one opened by a Lightning Strike shows its Vulnerability with a timer. His Static Field Shock weakens as each Channeler falls. (Community contribution)
- Stormtalon's Lair: Electrostatic Pulse in Blade-Wind's last phase comes about every 25 seconds, as in retail logs. (Community contribution)
- Stormtalon's Lair: Aethros's second Air Shift starts at about 35% health, and Thunderbolt comes after each Gust round, then about every 32 seconds, as in retail logs. (Community contribution)
- Stormtalon's Lair: Stormtalon calls Thunder on a timer, about every 35 seconds: Static Wave before the Eye of the Storm, the Eye's own Thunder Call and a Lightning Rod inside it. Its boss mechanics keep improving. (Community contribution)
- Combat: dungeon, adventure and raid enemies, and the quest enemies the server places, now have the interrupt armor the game gives them, so breaking their casts takes as many interrupts as on retail. (Community contribution)
- Spells: nine more spell effects work, among them items a spell gives (the Soldier's Weapon Lockers), creature counterspells, the Riding Licenses, Experience Stations, reputation buffs and faction disguises. (Community contribution)
- Creatures that are stunned, asleep, knocked down or casting with a cast bar no longer keep turning to face you. (Reported by players)
- On the website, the home page's release box now shows the headline of the current release, linked to its release notes, in place of the fixed text.

### 🔧 Fixes

- Quests that pay Crafting Vouchers, among them the work orders, can be handed in again; so can quests that pay Renown or Elder Gems. The hand-in used to do nothing and the quest stayed unfinished. (Reported by players)
- Crafting: the Preview window no longer pops up beside the Crafting Result. Your materials are now taken when you press Start Craft. (Reported by players)
- Algoroc: Wrathbone, the last boss of Protogames Academy, no longer stands beside the Protogames Recruiter in Gallow; he is fought in the dungeon only. (Reported by players)
- Protogames Academy: Super-Invulnotron's Energized Generator no longer vanishes when someone stands beside it. (Corrected: this note also said it could be destroyed from range. It cannot, and on 1.1.5 his shield could stay up.) (Reported by players)
- Stationary enemies no longer heal to full when attacked from range. (Reported by players)
- Protogames Academy: Wrathbone's Flamelings no longer drop boss loot.
- Floating creatures now play their death instead of standing over their loot. (Reported by players)
- Fragment Zero: the Life-Overseer's hologram no longer stacks into several copies after the ambush, and it goes away when the event ends. (Reported by players)
- Shoveljaw Boulderbacks' Loftite Lob now ties you to a Loftite Tether object on the ground, which you can destroy to break free, instead of to the Boulderback, which could drag you underground when it dug in. (Reported by players)
- The Black Hoods Sewer Exit in the Poxbrew Enclave's cave now takes you out, to the Wishing Well, instead of doing nothing. (Reported by players)
- The teleporter pads inside the Bio-Mech AH47 Complex (Ellevar) now take you between Level One, Level Two and the Recombination Chamber, and the Eldan Teleporter in Scarhide Camp takes you into Exo-Lab 22 and back. (Reported by players)
- Vital Harvest: after collecting the bingberries, a bingberry toss button appears on the quest tracker; use it next to a famished farmer to feed them. (Reported by players)
- Rock 'Em Shock 'Em: the Game Facilitator now stands in Fortune's Ground, Thayd, so the quest can be handed in. (Reported by players)
- Quests: a few collect steps that name their source only in their text, such as Batteries Not Included's Tech-Cache Guardian, now count when you use or defeat that creature. (Community contribution)
- Changing path no longer crashes the client, and a GM path change no longer raises an addon error. (Community contribution)
- Repairing a single item at a vendor works again; before, only Repair All did. (Community contribution)
- Accepting a quest a group member shares with you now adds it to your quest log. (Community contribution)
- Inspecting another player now shows their item level instead of 0. (Community contribution)
- Timed effects that also carry an instant part (a Kick's Knockdown, for example) now show their remaining time on the target's frame. (Community contribution)

### ⚠️ Known Issues

- Mining and other gathering nodes do not open a target frame or show a health bar.
- Protogames Academy does not yet show some of its effects, such as the tornado lift and the saucer, and Iruki Boldbeard does not explode when defeated.
- In Fragment Zero, the Life-Overseer's hologram at the airlock may still not appear.
- Two lifts in the Northern Wastes sit offset from their landings; this comes from the game data.
- Protogames Academy and Stormtalon's Lair: boss mechanics keep improving; some abilities and phases are not in yet.

## 2026-12-07: 1.1.4: Gathering and crafting, Engineer bots, Stormtalon's Lair and Protogames Academy, ships, taxis and lifts, and crash fixes

### ✨ New Features

- Gathering: ore, wood, relic and plant nodes can be gathered. Break one with any attack for its materials and skill experience. Nodes used to pay coin and junk instead. (Reported by players)
- Crafting: gear, runes and dishes can be made. Set a power core and pick the item's properties on the circuit board, or buy additives on the cooking grid to steer a dish towards new recipes. (Reported by players)
- Crafting and gathering are just getting started in Bezgelor: this release is the first step of a longer journey, and many more improvements are on the way.
- Engineers: your bots have their command bar (attack, stop, Go To), Dismiss in each bot's right-click menu, and a working stance menu. (Community contribution)
- Abilities that give you a vehicle or pet bar now show it, and its buttons work. (Community contribution)
- Item imbuements that ask for a kill now work: wear the item, follow the new imbuement quest, and the item keeps its bonus. The item tooltip does not yet show it as done. (Reported by players)
- Northern Wilds: Scientists can now scan the Eldan Statue, as often as they like, and it gives off its Eldan Power. (Community contribution)
- Winterfest: the foundation for Protostar's SuperMall-in-the-Sky is in place and still being worked on. It is switched off for now.

### ⬆️ Improvements

- Gathering tools break their nodes as quickly as their tier should: better tools take fewer pulses.
- Tradeskills now open at level 10 and Farming arrives then; Runecrafting arrives at level 15. Characters keep the tradeskills they already have.
- Stormtalon's Lair: the enemies on the way stand where players remember them, and more of them are back past Blade-Wind. Its boss mechanics are only getting started too, and will keep improving in coming updates.
- Pressing another ability now ends the channel you are running, so Electrocute and similar no longer keep going beside it. (Reported by players)
- Lasers, snap traps, falling rock, lightning, bee swarms and Elderoot tendrils now hurt you when you walk into them. (Reported by players)
- Scientists: more scan missions accept the creatures they counted on the live servers, such as the Coldburrow Xenobreeder for Skeech Physiology. (Community contribution)
- 178 more vendors now sell their retail stock instead of a list guessed from their type. (Community contribution)
- Your latency to the server is now measured, instead of always reading 0.
- The privacy policy is rewritten in plain language: what is recorded and why, how long it is kept, who sees it, and what you can ask for.
- Questions about privacy or the terms now go to help@bezgelor.com.
- The sign-up page writes less to the server log.

### 🔧 Fixes

- Weaponsmith, Armorer, Outfitter and Tailor: crafting no longer stops at 100 % with nothing made. The properties you pick in the circuit are the ones the item gets. (Reported by players)
- Runes can be crafted at the Runecrafting Station again: the bar no longer stops at 100 % with nothing made. (Reported by players)
- The U-Craft vendbots now sell wiring, framework, composite, thread and catalysts, so gear crafting and Technologist recipes can be made more than once.
- Cooking, Technologist and Architect: additives work again. Clicking one buys it for the price shown and moves the marker, and you can use more than one. You pay when the craft completes. (Reported by players)
- Missions that ask you to collect ore, wood or relic parts now count what is in your supply satchel, and take it from there when you hand them in.
- Work orders that could never progress are no longer given out; ones you already hold can be abandoned. We are still looking for the items they asked for.
- Gathering tools now damage only the kind of node they are made for, and plants take only a scratch from them.
- Many hostile creatures that stood idle or followed you without attacking now fight back. "Dead" scouts, eggs and target dummies stay still. (Reported by players)
- Stormtalon's Lair: the entrance in Galeras now takes you in from where you stand at its doorway, not only from a spot high above it. (Reported by players)
- Stormtalon's Lair: the Out portal by the start now stands where you see it and takes you back out.
- Stormtalon's Lair: the intro hall's two characters stand on the floor, and the rush of zealots attacks you as it should.
- Stormtalon's Lair: the stone walls open when Blade-Wind, Aethros and Stormtalon fall, and the ramp up to Stormtalon is open, so you can reach him and leave at the end.
- Protogames Academy: after each assessment the whole group is now taken to the next room. Its boss mechanics are only getting started too, and will keep improving in coming updates. (Reported by players)
- Protogames Academy: after Wrathbone, the exit portal in the Review Zone now takes you out.
- The Final Showdown: the Strange Lever in First Strike Mine opens the Explorer Door, and portals lead into Morek Throg's lair and back. (Reported by players)
- Levian Bay: the pad in The Elder Vault takes you back up to Star-Comm Station instead of out to Surfskitter Cave. (Community contribution)
- Celestion: the controller at the Nanite Repository now opens its door. (Reported by players)
- Boarding a taxi while mounted no longer leaves you behind: the taxi used to fly off without you and drop you back where you started.
- The ship consoles between the starting zones, Levian Bay's ship to Ellevar after A Daring Escape, and the Escape Tunnel out of First Strike Mine now take you where they say, also after you have done their quest step. (Reported by players)
- The Ship Controls in Tremor Ridge and the Transportation Console in Bloodfire Village take you back to the Northern Wilds and to Crimson Isle. (Reported by players)
- The ships from Illium and Thayd to Northern Wastes, Crimson Badlands and Arcterra now take you there, and each has a ship back to where you boarded, seen only by your own faction. So does Thayd's ship to Whitevale.
- The portal beside the Celestion arrival takes you back to Everstar Grove again. (Reported by players)
- Lifts and moving platforms now run, among them the Walker's Bluff elevator and the Protostar Tram. Lifts no longer wiggle or turn. (Reported by players)
- Spatial Anomaly (Northern Wilds): following the anomaly now gives you a jump boost and a slow fall where its path climbs. (Reported by players)
- Spatial Anomaly (Crimson Isle): the quest step now completes on the ground below its map marker. (Reported by players)
- Automated Demolition: the Demolition Bot now comes to the nearest Loftite Formation in First Strike Mine and destroys it, so the quest can be finished. (Reported by players)
- Tremor Ridge Kidnappings: the cage step's progress bar now goes up with each cage and reaches 100 %, instead of stopping at 33 %. (Reported by players)
- Learning to Shop: if your character already has the Smart Shopper title, in your bags or learned, the quest's step is done when you take the quest. (Reported by players)
- Communicator: the red X on a call in Recent Calls now ignores it. The call stops coming back, and you can unignore it from the quest log. (Reported by players)
- Chairs and benches can be sat on again: click one or press F next to it. (Reported by players)
- Celestion: Sylvan Test of Spirit can be finished. Dig now appears on the quest tracker for the three dig steps; use it within 5 metres of each dig spot.
- Daily Rewards: claimed rewards now go straight into the bags of the character who clicked Claim. Milestone rewards, and anything that does not fit your bags, still wait in the Account Inventory.
- Soldier holdouts in Galeras and Whitevale that started with no enemies now send waves you can fight.
- Survivors you protect in Soldier holdouts can no longer be hit by your own attacks or turn on you.
- Seventeen Soldier missions and two holdouts in Whitevale, Wilderrun and Grimvault now have their beacon and can be started. (Community contribution)
- Sixteen missing quest characters and objects now appear, among them Overseer Tongo and Director Kalea. (Community contribution)
- Eight challenges now have their objects and creatures, such as the beer cans of Don't Drink and Fly and the Grublings of Grubling Gluttony. (Community contribution)
- Thirteen challenges, such as Frantic Field Medicine, now count what you use instead of ending at their marker. (Community contribution)
- Items you have bound now still count as soulbound after you log back in, so equipping them no longer asks you to bind them again. (Community contribution)
- Engineers: two bots out together now stand, follow and go to a Go To point side by side instead of on top of each other.
- A death or interrupt in the middle of a ground-targeted cast no longer takes the whole zone down.
- Very long creature patrol paths (for example in Thermock Hold, near the Whitevale landing) no longer disconnect you.
- A teleport while creatures nearby are moving no longer disconnects you on arrival.
- Learning a dye from your bags no longer disconnects you, and neither does the housing action that removed an item from your bags.
- Closing your account now works as described: a closed account can no longer sign in on the website or in the game.
- Website: forms used while a page is still loading now behave correctly.
- Linux installer: it no longer deletes your WildStar client when the client sits in the Wine prefix you give it. A leftover copy is renamed instead of deleted, and uninstall keeps any prefix that holds a client. (Reported by players)
- Thank you to voxan-dev for reporting a security issue responsibly.

### ⚠️ Known Issues

- Mining and other gathering nodes do not open a target frame or show a health bar.
- Crafting: a Preview window pops up beside the Crafting Result when a craft finishes; it is the crafting grid resetting for your next craft and you can close it.
- Protogames Academy does not yet show some of its effects, such as the tornado lift, the start circle and the saucer, and Iruki Boldbeard does not explode when defeated.
- In Fragment Zero, the Life-Overseer's holograms after the ambush can still show wrongly or not at all.
- Two lifts in the Northern Wastes sit offset from their landings; this comes from the game data.
- There is no fall damage yet.

## 2026-12-06: Protogames Academy: the way on after each boss

### 🔧 Fixes

- Protogames Academy: after a boss falls you now reach the next one. A launcher appears in the middle of the first room; step into it and it throws you across to Gromka the Flamewitch, and back for Iruki Boldbeard. (Reported by players)
- Protogames Academy: each platform of the first room now has a Holo-Crypt, and if you die you wake at the nearest one, so a group that wipes on Gromka the Flamewitch comes back on her side of the room.
- Scripted moves inside an instance, such as the room changes of Ultimate Protogames, now move you on your own screen as well as for the players around you.
- Algoroc: Wrathbone, the last boss of Protogames Academy, no longer stands in the open world, where he dropped the dungeon's loot. He is fought inside the dungeon only.
- Protogames Academy: after Iruki Boldbeard and after Super-Invulnotron a teleporter appears where you gathered for the fight. Walk into it to go on to the next area. The group is no longer moved there after a wait.
- Protogames Academy: you arrive in the Mandatory Review Zone further back, at its entrance, and the exit portal there appears only when Wrathbone falls, above the spot where you gathered for the fight.
- Protogames Academy: a player who steps into a teleporter dissolves at once and the screen then fades to black, before the next area loads.
- Protogames Academy: you arrive in the Intermediate Survival Seminar at its entrance, and its ready circle stands on the floor.
- Protogames Academy: the gate of the last arena stands open when the group arrives, shuts when the fight begins and stays shut.
- Protogames Academy: in the Intermediate Survival Seminar the ready circle for the next assessment opens the moment the boss before it falls.
- Protogames Academy: a Holo-Crypt stands in the Intermediate Survival Seminar and one in the Mandatory Review Zone, so a defeated group wakes in the area it was fighting in.
- Protogames Academy: abilities cannot be used while the Launcher throws you across the first room, until you have landed.
- Protogames Academy: the TANK, HEALER and DPS Specialist holograms stand on their bases in the Intermediate Survival Seminar and explain their role when used.

## 2026-12-05: 1.1.3: Creature abilities, cross-faction groups, the retail store, triggered AMPs, damage over time that ticks, ships from the capitals, and quest fixes

### ✨ New Features

- Northern Wilds: handing in Empowered Tower now plays the cinematic of the Ancient Tower powering up. (Community contribution)
- Exiles and Dominion can now group together and use the group finder together for PvE content; retail added this late, in 2016. It is on by default; a server can turn it off. Whispers, trades and duels between the factions are still refused. (Community contribution)
- Many creatures now use their own abilities in a fight, not only their basic attack. Abilities that would hit as their warning appears, leaving no time to step out, are held back for now. (Community contribution)
- The group finder's Bonus Rewards tab now lists the rotating rewards and pays each one once per rotation when you finish the content. (Community contribution)
- /played now tells you your time played: this session, in total and at your current level. (Community contribution)

### ⬆️ Improvements

- The store now shows the retail catalog: the categories, offers and prices the game sold at the end, with their discounts. (Community contribution)
- The Action Set Builder now lists the abilities AMPs unlock, shown locked, until the AMP is saved with Use Set. (Reported by players)
- Damage over time now shows a damage number over the target on every tick, not only on the first hit. (Community contribution)
- CC resilience and CC duration effects now change how long crowd control lasts on you. (Community contribution)
- Humanoid enemies such as Granok Mercenaries and Crash Survivors now show their attack swings. (Community contribution)
- Creatures now notice you at about 12 m, the distance measured in the original game, instead of about 17 m. Flying creatures measure it along the ground. (Community contribution)
- Some creatures now come back after their own respawn time, measured in the original game. (Community contribution)
- Many creatures now show their glows and other lasting effects, and play their idle emotes. (Community contribution)
- Exile Mines: a disarmed mine now shows its red circle before it explodes, and knocks down anyone who stays inside. (Community contribution)
- The Speed Boost figures in Northern Wilds, Levian Bay and Blighthaven now speed up whoever touches them, and Explorer trail markers give Explorers their speed buff. (Community contribution)
- Explorers: only Explorers now see the red Trailblazing flags, and the speed boost from running through them stacks up to five times. (Community contribution)
- Levelling up now fills your health and endurance. (Community contribution)
- Logging out now counts down 30 seconds, as the game shows. It is instant in Thayd, Illium and your house. (Community contribution)
- A spent dash now comes back twice as fast, in about five and a half seconds. (Community contribution)
- While knocked down, double-tap a direction to dive out of it. The dive uses one dash. (Community contribution)
- An ability that cannot be used while you are stunned, silenced, disarmed or otherwise held back now tells you why instead of casting. (Community contribution)
- Abilities and AMPs that save you from a fatal hit, such as Last Stand and Unbreakable, now work. Effects that act on your death, such as Cheat Death, go off, and then you die. (Community contribution)
- Effects that raise or lower the damage a unit takes now work, for players and creatures alike. (Community contribution)
- Effects that give or take a share of your health, endurance or class resource now work. (Community contribution)
- Code Red and similar abilities now move part of an ally's threat to you, from their damage and from their healing. (Community contribution)
- Spell effects that stop a target's cast under way now work. (Community contribution)
- Defense Grid now stays where you place it when you move away. (Community contribution)
- A Warrior's Kinetic Energy now drains in combat too, shortly after you stop building it. Overdrive stops the drain. (Community contribution)
- Rune sets now give their stat bonuses. Some of the special effects they grant do not work yet. (Community contribution)
- Bound loot picked up in a group can be traded for two hours to the group members who were there. (Community contribution)
- Northern Wilds: Scientists can scan the Ancient Tower's consoles, enter Exo-Lab 729, solve its puzzle and scan its Eldan Information Construct for the Stratospire's report. (Community contribution)
- Everstar Grove: Scientists can scan the Eldan Information Construct in Exo-Lab 71 for the lab's report and two achievements. (Community contribution)
- Everstar Grove: herds of dawngrazers now stampede through the grove. Being run over knocks you down and awards Hoofing It. (Community contribution)
- Whitevale: the avalanche now leaves at the foot of its slope and comes down again later, instead of staying there. (Community contribution)
- Linux: the game starts instead of the old NCSOFT patcher when the client was copied through a zip. (Community contribution)

### 🔧 Fixes

- The Stuck window's Resurrect button now works: after a 10 second cast you die, and the death window offers only Wake at Holo-Crypt, which takes you away. It cannot be used in combat, and it is greyed for 20 minutes after use. (Community contribution)
- Gaining a level while dead no longer leaves you unable to be revived.
- Telekinetic Storm, Pyrokinetic Flame, Unsteady Miasma and other field abilities now deal their damage every second for their full duration instead of hitting once. (Reported by players)
- The Esper's Spectral Swarm now summons all three Phantoms its tooltip describes, instead of one. (Reported by players)
- Spectral Swarm's Phantoms now attack and deal damage, and class pets' damage now grows with their owner's Assault Power. (Reported by players)
- Spectral Swarm's Phantoms now face what they attack and swing one after another, instead of all together.
- Esper: moving while casting Telekinetic Strike no longer leaves a second cone where the cast began. (Reported by players)
- Rive, Maelstrom and other abilities that split their damage between targets now deal damage. (Community contribution)
- AMPs that act on your hits or when you are hit, such as Trigger Fingers and The Humanity, no longer stop after their first time. They act as often as their tooltips say, and only when their conditions hold, such as a foe below 30% health. (Reported by players)
- AMPs that name their abilities now act only on those: Trigger Fingers on Quick Draw and Rapid Fire, The Humanity on Finishers, Scalpel! Forceps! on direct hits rather than damage over time. (Reported by players)
- Healers' AMPs that act on a heal now work, among them Scalpel! Forceps!, Savior, Companion and Hard to Hit. (Reported by players)
- Other AMPs still do not act, among them Reckless Dash, Volatility Rising, Extra Hurtin', Shrapnel Rounds, True Sight, Quick Response, Mental Overflow, Follow Through and In Flux.
- Abilities that depend on the target being snared, rooted, crowd-controlled, a player or at a given distance now check it, so creature attacks meant for players no longer hurt the creatures around them.
- Multi-Hit works: some of your hits now strike a second time, shown as its own line in the combat log, and a Medic's Atomize becomes usable after one. (Community contribution)
- Lifesteal now heals you for its share of the damage you deal, damage over time included. (Community contribution)
- Nano Virus heals you again. (Community contribution)
- An ability charge that comes back while you are dead is no longer lost. (Community contribution)
- Abilities that gain charges at a higher tier, such as Tremor, now show those charges, and the charges can be used. (Community contribution)
- Other abilities can no longer be used while Charged Shot is charging. (Community contribution)
- Medic: abilities that cost Actuators no longer fail now and then with Not enough Actuators while the cubes show enough. (Community contribution)
- Max Health buffs now let you heal to the full new maximum. (Community contribution)
- The hit that starts a fight now counts in full toward threat, so the player who pulls a creature keeps it. (Community contribution)
- Bosses that change their interrupt armor during a fight, such as Invulnotron and Kraggar, now show it on the target frame instead of always showing the grey impervious shield. (Community contribution)
- A creature's attack that follows its warning, such as a Girrok's thrown boulder, now lands where the warning was drawn, so stepping out of it works.
- Interrupting or knocking down a creature now removes its warning area at once.
- The other faction's quest givers and Captain Thokov no longer attack players who pass by; they still fight back when attacked. (Reported by players)
- The ships in Illium and Thayd now take you to Wilderrun, Malgrave, Grimvault, Blighthaven and the Defile, and the ships there take you back. The ships to Farside, the Northern Wastes, Arcterra and the Crimson Badlands do not go yet. (Community contribution)
- The Ship to Whitevale terminals in Illium and Thayd now land you at Palerock Post (Dominion) and Thermock Hold (Exile) instead of Prosperity Junction. (Community contribution)
- Opening Doors, Straining to be Heard and Darkness Revealed: the Mysterious Portals now appear and let you in. The places beyond are still empty; type /c leave to come back. (Reported by players)
- Learning to Shop: an account that never had an OmniBit now gets one, so the Smart Shopper title can be bought and the quest finished. (Reported by players)
- The Root of Treachery: killing Mercenary Arkos in Wildvine Sanctum now counts, as do other quest steps that ask you to defeat one named enemy.
- They Came from Fragment Zero: Freight Supervisor Lola now waits beside the arrival to take Lost in the Ring and start the mission, and the doors of the three wings open. (Reported by players)
- Infestation: closing one of the Blue Sparrow's vents no longer makes the other vents unusable, so all three can be closed. (Reported by players)
- Against All Odds: Toric Antevian now waits in the Larallen Highlands where the map marks him, so he can be confronted there. (Reported by players)
- A Healing Hand: the Injured Radiant Guards are now wounded, so the medkit heals them and the step counts. (Reported by players)
- On to Sylvan Glade: the Caravan Kurg in Hijunga Village can now be ridden, and carries you to Sylvan Glade. The borrowed speeder in Honey Troubles now drives you to the Protostar Honeyworks. (Reported by players)
- Follow the Data: the Identity Module now stands in the Identity Core Chamber, so the step to reload it can be done. (Reported by players)
- So, Ye Wanna Be a Pirate: the Deadstar Clothesline and the Footlocker now drop the Marauder Pantaloons and Boots for you to loot, so those steps count. (Community contribution)
- Walk Like a Pirate Day: the Transit to Palaver Point now takes you to Palaver Point, and the step counts. (Community contribution)
- Northern Wilds: the Coldburrow Xenobreeder now waits at the back of Coldburrow Cavern, so Off with Her Head! can be started. (Community contribution)
- Everstar Grove: the Scientist puzzle of the Blighted Tunnel now works, and its door opens. (Community contribution)
- Everstar Grove: Flitterfly Chaser now works. Run into the flitterflies to catch them; six complete the challenge. (Community contribution)
- Loot bags from Daily Rewards, such as the Nexus Survival Kit, no longer turn into crafting materials when salvaged; they stay in your bags, though they cannot be opened yet. Sacks of Service Tokens now give Service Tokens. (Reported by players)
- The server's web and network packages have a security update.

## 2026-12-04: 1.1.2: A way out of instances, Daily Rewards, more doors and teleporters, and quest fixes

### ✨ New Features

- The /c leave chat command takes you out of the dungeon, adventure or expedition you are in, back to where you entered it. (Reported by players)
- Features pages on the website are rebuilt, one each for races, classes, combat, housing, paths and dungeons, with a picture for every race, class, path and instance and a label on every part that says honestly how far it has been tested.

### ⬆️ Improvements

- Many quests of levels 31 to 50 in Wilderrun, Murkmire, Malgrave and Grimvault now have the characters and objects they need where the marker points. Some inside caves and buildings cannot be reached yet. (Reported by players)
- A Healing Hand: the Injured Radiant Guards, and other quest characters set around a marker, now stand on the ground instead of floating above it or sinking into it, so you can click them. (Reported by players)
- Northern Wilds: the Granok mercenaries now arrive in drop pods at the Landing Site and run to the camp. The pods' fall is not shown yet. (Community contribution)
- The combat log now shows crowd control: when a stun or knockdown lands, when it ends, and when interrupt armor, stacking or too many recent Taunts or Pacifies stop it. (Community contribution)
- /c why on a character or object the game offers you no use of now says so and gives the reason.
- /c why on a creature your quest ability works on, such as a Rowsdower in Rowsdower at Stake, now first tells you to target it and press the button beside the quest step.
- The website has a new look: the top of every page shows whether the server is online, how many players are on and the current release, and the home page has a new layout that opens on a different picture of Nexus each time.

### 🔧 Fixes

- No one stays locked inside They Came from Fragment Zero or another instance: at the start of an instance, /c stuck and the Stuck window now take you out of it. (Reported by players)
- Daily Rewards: the Claim button now works; every day you have logged in so far can be claimed, and the rewards go to your Account Inventory. (Reported by players)
- Levian Bay: the Navigation Controls aboard the transport ship now take you to Ellevar. (Reported by players)
- Levian Bay: Automated Repairs is offered again when you arrive in Security Hub Sigma. If you finished Seizing Control without it, take the teleporter into Security Hub Sigma again. (Reported by players)
- A Daring Escape: the gate to the Exile ship now opens once the Warbot is destroyed, so you can reach the Navigation Controls and leave Levian Bay. (Reported by players)
- Lost in the Fog: the Eldan Teleporter in the Elder Vault now takes you to the cave that leads up to the surface, instead of back to Star-Comm Station. (Reported by players)
- Making Contact: the pad at Camp Viridian now takes you into the Augmentation Chamber and back. (Reported by players)
- Making Contact: the N22 Extractors now attack in the Augmentation Chamber once you have met the Augmentation Avatar, so you can finish the step and go on with the story. (Reported by players)
- The doors and ladders of The New Plague, The Truth Comes Out, The Ground Beneath Your Feet, Put Him Down and Underground now take you inside and back out. (Reported by players)
- Underground: the trap door into the Deadrock hideout stays there after you go through it, so you can get back in if you climb out or die before defeating McManus. (Reported by players)
- The Slave Den door in the Toiling Fields takes you inside and back out.
- The Spider Burrow in the Verdant Vale takes you into Shadow Queen's Den and back.
- The vending machine in the Abandoned Lodge takes you into Viscera Enclave and back.
- The geyser in Whitevale's Blasted Fields takes you down into Flurry's Pass and back up.
- The lever on Pilgrim's Promenade takes you to the Exile War Room and back.
- The Ikthian Expressway teleporter returns you to Nightwatch Enclave or Mimicry Junction.
- The Psionic Portal of Psychic Rescue in Progress takes you into the Mind of the Globellum and back to your own side.
- The transport ship in the Lugwrench Loading Bay takes you to Lady Lugwrench and back.
- The Water Temple's transporter in The Sunken Temple carries you to the Augmented Bohemoth and back, from anywhere on its pad.
- The Fortune's Fool hull door and the Snow Sprout Farm door into Flurry's Pass take you in and back out.
- The Megadroids: the cave portal under the Battlemound now takes you into Primal Kinesis Lab 9 and back out. (Reported by players)
- Exo-Lab A37: the door from Leviathan's Rest now puts you on the pad inside, not in the wall. (Reported by players)
- Deciphering the Unknown: the Ellevar Teleporter at Calidor's excavation now takes you into the Bio-Mech Complex. (Reported by players)
- Last Resistance: the Ship Controls on the Megatech Station dock can now be used, so you can leave Crimson Isle for Deradune. If you already destroyed the Megatech Warbot, they work once you next enter another area of the island. (Reported by players)
- Crimson Isle: the Megatech Warbot that returns during The Last Resistance is level 6 again, like the first one, instead of a random level as high as 50. (Reported by players)
- Invisible units, such as the Falling Rock in Crimson Isle, no longer attack players. (Reported by players)
- Challenges such as Arachnicide and Egg Smasher on Crimson Isle and Pilfering Pearls in Levian Bay now start by themselves when you walk into their area, unless they are on cooldown. (Reported by players)
- Firestorm Fighter and other challenges that ask you to defeat a faction's forces now count your kills. (Reported by players)
- Provisionary mount licences keep working for their full time after you log out or change zones. (Reported by players)
- Getting off your mount no longer leaves your character invisible on your own screen until you move.
- Learning Your Trades, the tradeskill introduction in Deradune, Ellevar, Celestion and Algoroc, is offered again to characters of level 10 and above who have not yet learned a tradeskill. (Reported by players)
- Store purchases now tell you in chat that the item is waiting in your Account Inventory and how to claim it, which is what completes Learning to Shop. (Reported by players)
- Flush the Ambush: a Suspicious Bush counts once for the Decloaking Grenade and disappears after it is searched. (Reported by players)
- Vigilance: walking up to the two brawling cadets in The Emperor's Blessing now breaks up the fight. (Reported by players)
- The Amenities of Lightreach: the mailbox, taxi kiosk and Transmat Terminal steps now count, and two creatures that did not belong there are gone. (Reported by players)
- Getting a Head: Analyst Spector now waits at every place the quest marker can point to, including inside the Elder Vault. (Reported by players)
- Rowsdower at Stake: the Rowsdowers you round up are now in Tanglewood Grove. (Reported by players)
- Algoroc: jumping through a Loftite Crystal on the Loftite Cliffs now lets you jump much higher for ten seconds, so you can scale the cliffs for Troublesome Tremors. (Reported by players)
- Celestion: landing on a Jumpshroom, on any part of its cap, now makes you lighter and faster for a few seconds, so you can bounce high into the air. (Reported by players)
- Delayed effects set off by your abilities and passives happen when they should again, not at once.
- The game no longer crashes at character select when it runs in French and the server shows a login notice there. (Community contribution)
- Opening a vendor no longer disconnects you when you sold items more than 30 minutes earlier and went back to character select in between. Each character now starts with an empty buyback list when it enters the world from character select. (Community contribution)
- Your new guild shows in the Guild window straight away. (Community contribution)
- Registering a guild updates your money at once. (Community contribution)
- Guild leaders can add ranks again. (Community contribution)
- Abilities that depend on where you stand, such as the Stalker's Impale from behind, and effects that count your own stacks on a target now follow those rules. (Community contribution)
- Impale and other abilities used from behind now work from behind a creature that has wandered or patrolled away from where it started. (Reported by players)
- Fissure only sets off your own Devastator Probes. (Community contribution)
- Corpses lying in the world, such as the Fallen Soldiers and the Dead Crash Victims, no longer attack you. (Community contribution)
- Corpses such as the Dead Crash Victim at the Landing Site lie on the ground again instead of floating above it. (Reported by players)
- The avalanche sound that never stopped in Northern Wilds and Whitevale is gone. (Community contribution)
- Gear that binds when equipped now binds the first time you put it on, and the game no longer asks again every time. (Community contribution)
- Your sprint meter now refills in about 4 seconds, as in the original game, instead of 44. (Community contribution)
- Holding down an ability key now casts the ability again as soon as it is ready, and steps through multi-tap abilities such as Relentless Strikes, until you let go of the key. (Community contribution)
- The mount key binding now summons your mount, and pressing it again while mounted dismounts you. Before, the key only dismounted, and the mount had to be summoned by clicking its button. (Community contribution)
- Abilities that are off the global cooldown no longer hold up your next ability by up to a second and a half. This covers every class's innate ability, such as Stance: Onslaught, and abilities such as Kick, Grapple, Crush and Urgency. (Community contribution)
- Abilities the game calls Mobile, such as Discharge, Electrocute, Flak Cannon and Quantum Cascade, keep going while you move instead of stopping at your first step. (Community contribution)
- Casts the game calls Stationary, such as Gather Focus, Meditate, mount summons and many quest actions, stop when you walk away during them, as their tooltips say. Started on the run, they still go off if you stop within a second. (Community contribution)
- Warriors: Breaching Strikes can be used. A critical hit makes it available for a few seconds, as its tooltip says; before, it could never be cast. (Community contribution)
- A creature or player put to sleep now wakes up as soon as it takes damage, from a hit or from damage over time, as the ability's tooltip says. A hit that a shield absorbs completely does not wake it. (Community contribution)
- Effects that keep creatures off you, such as the Holoring speed boosts and the quests' No Aggro effects, now stop idle creatures from starting a fight with you while they last. A fight already under way goes on. (Community contribution)
- Abilities that fire in several phases, such as the Engineer's Bolt Caster and a surged Wild Barrage, now pay their cost once per cast instead of once per phase. (Reported by players)
- Engineer: the first Pulse Blast at an enemy now builds Volatility, like the ones after it, and a Medic's first Discharge at an enemy builds Power Charge.
- AMP Power Upgrade items now give the extra AMP power they promise.
- Taking an item from your Account Inventory into full bags now tells you your bags are full, and the item stays in your Account Inventory.
- For a few seconds after you enter a zone or teleport, while your loading screen is up, creatures no longer start a fight with you and public events no longer start.
- Revealing the Source and other quest steps that move you when you walk into an area now move you also when you arrive in that area by teleport.
- Quest steps up to level 15 that ask you to listen to someone or look at something, such as Listen to Elderoot and Investigate the Ancient Tower, now count when you come up to them or reach the marked place. (Reported by players)
- Quests that a call on your communicator offers, such as Yeti Extermination, The Watcher's Way, Protostar SOS and Research, Interrupted, are offered again: the call comes when you are in the quest's zone.
- Communicator calls no longer arrive all at once when you enter a zone, where only the last could be heard: one rings, and the others ring as you go on into the zone's other areas.
- A Narrow Escape: using the Ikthian Transport Controls now counts your escape from the Diluvian Depths, so you can go on to Illium.
- Capture the Mercenary: the hidden step now completes when you win the fight, so the quest can be handed in and the next one taken. (Reported by players)
- Touring Woodhaven and Bloodfire Village Amenities: the Transmat Terminal step now counts when you were bound there already. If you hold the quest with that step undone, it counts at your next login. (Reported by players)
- They Came from Fragment Zero: the Cargo Crates can be collected, so the expedition's optional objective counts toward silver and gold. (Reported by players)
- They Came from Fragment Zero: a Cargo Crate counts once and then disappears, instead of staying and counting again. Other objects used for a public event or a challenge, such as the Seaspine Mollusks of Pilfering Pearls, do the same.
- They Came from Fragment Zero: the friendly Skeech now walks ahead of the group to the ambush, so following it there counts toward the step. Before, it stayed where it spawned. (Reported by players)
- Arriving in an expedition now counts for the quest that sends you there, such as Expedition: Lost in the Ring for Fragment Zero. (Reported by players)
- Characters no longer come out of character creation with a missing face, skin or ears when an appearance option their race cannot wear was chosen. Characters made before are repaired at character select. (Reported by players)
- Bankers, auctioneers and commodity brokers now open the bank, auction house and commodities exchange instead of an empty vendor window. (Reported by players)
- The contract board opens the Contracts window without an error. (Reported by players)
- Indigenous Mapping: the ability to release a mapjabbit now appears in your quest tracker, so the quest can be finished. (Reported by players)
- Group members are no longer shown as being in another phase. (Reported by players)
- You can now inspect another player and see their gear. (Reported by players)
- Rapid Transport now charges the fare the taxi map shows. (Reported by players)
- Rowsdower at Stake: Exiles can round up the rowsdowers with the quest ability. (Reported by players)
- The Field Kit's News tab loads again. When the news is long, the oldest release notes are left out and the tab says how many more are on the website.
- The game no longer crashes when you arrive by teleport or portal in a zone where your path has progress.
- Grave Robbery: entering Darkloam Hole now counts when you are in the cave. A recall or other teleport into a zone now puts you in that zone for its quests and calls, such as Helping Hamhorn in Celestion.
- Changing gear or gaining a level no longer slows you to running speed while you sprint, or slows your mount. Before, the sprint only came back after you switched the movement mode or mounted again. (Community contribution)
- Risky Riches: each of the three dig areas the map marks now has a Loose Rock, the middle one too. Quest objects the server adds to a step are now spread over every area the step marks. (Reported by players)
- Hearts To Grow: the Kick the Ball! ability now appears in your quest tracker, so you can kick the ball and finish the quest. (Reported by players)
- A Visit to the Doctor: the Exile Hoverbike outside Woodhaven now takes you to Grimveil Enclave. (Reported by players)
- Beginner Tailor Materials, Beginner Weaponsmith Materials and the other beginner materials quests of the tradeskill trainers are no longer refused once you have learned the tradeskill, so you get the materials. (Reported by players)
- Holding down the key of a toggle ability, such as Augmented Blade, Power Link, Spell Surge or Stealth, now turns it on once and leaves it on, instead of switching it off and on again while the key is down.
- Undermining Operation: the Abandoned Protostar Tunnel in Ellevar now takes you into Prosperity Caverns, and the Tunnel inside takes you back out. (Reported by players)
- The Ship to Whitevale terminals in Thayd and Illium now take you to Prosperity Junction instead of saying they are unable to transfer your character. (Reported by players)
- Taking an ability with tier points off your action set, or swapping it for another, now saves at once, instead of the old bar coming back unless you first set the ability to tier 1. (Reported by players)
- Abilities an AMP gives you, such as Spectral Swarm, can be cast again after you switch action sets and back, without logging out. (Reported by players)
- An ability an AMP gives you stays on the action set that has the AMP, with its tier points, while you switch to another set and back, and when you log in. (Reported by players)
- Earning Credits past 50 gold no longer shows the warning that you cannot earn any more. (Reported by players)

## 2026-12-01: 1.1.1: Dice rolls, the Arboretum lift, the Camp Icefury fence door, and class and quest fixes

### ✨ New Features

- The /roll chat command works: /roll gives a number from 1 to 100, /roll 6 from 1 to 6 and /roll 5 10 from 5 to 10, and you and everyone in your group see the result, wherever they are. (Community contribution)

### ⬆️ Improvements

- Threat meter add-ons now receive the threat list of the creature you target. The game's own interface does not show it. (Community contribution)
- Which runes fit which slots, and which plant a farming node gives, no longer depend on the language of the server's game text. Nothing changes on a server that uses English text. (Community contribution)

### 🔧 Fixes

- Camp Icefury: the Barrier Control Panel now opens the fence door in front of the Dominion ships. The door stays open for ten minutes after each use. (Reported by players)
- The pit under the Arboretum lab now has the lift the original game had, so you can get out: stand on the platform on the pit floor, or at the lift's landing, and it carries you between the pit and the lab. (Reported by players)
- A Fiery Escape: the trapped Aurin in the Embertrees can now be spoken to, so they can be rescued. The same fix applies to other quests that ask you to talk to a named character. (Reported by players)
- Quests that end with a call on your communicator (Contact with Thayd, Tactical Demolitions, Scientific Method and others) can now be handed in from that call instead of being refused. (Reported by players)
- Stitched Together, Seeing is Believing, Out For Lunch and Rescue Exile Prisoners can be finished. Binding at a Transmat Terminal counts for quests that ask for it, and captives you are sent to free can no longer be hurt. (Reported by players)
- Elderoot in Everstar Grove now appears once, as his own tree, and talking to him completes Everything You Ever Wanted to Know. (Reported by players)
- Preceptor Alpha now waits at Mozyk Henge to take Positive Probability once Golthox is destroyed. (Reported by players)
- The cage doors of the Moodie pen in Grimveil Enclave now open when used, so Information Extraction can be done. (Reported by players)
- The Eldan teleporter at Star-Comm Station in Levian Bay now takes you into the Elder Vault every time you step on it, also after Enter the Station is done or when you come back later. (Reported by players)
- When you win a Need or Greed roll, your own roll now shows in the loot log, and a pass no longer shows as a roll of 0. (Reported by players)
- Creatures no longer drop retired items such as the old Sign of Air and Sign of Logic, or old leather, pelts and bones that no recipe uses; the current runecrafting signs drop at every level. (Reported by players)
- Crafted food now gives its buff after you finish eating. (Reported by players)
- The Stuck window's option to die and respawn now works like the /c stuck command: hold still for 10 seconds and you are moved to a safe place without dying. It can be used once every 5 minutes. (Reported by players)
- Accepting a resurrection from another player, such as a Medic's or an Esper's, works again.
- Scientists: the Scan button and key now make the scanbot scan your target. Before, they sent the scanbot away. (Reported by players)
- Stalkers: the game now knows when you are in stealth, so Analyze Weakness can be cast from stealth. (Reported by players)
- Espers and Engineers: clicking the basic attack quickly no longer makes it attack faster than its normal pace. (Reported by players)
- Sending money by mail without an item attached works again. Stand at a mailbox, as before. (Reported by players)
- Gear that binds when you pick it up can no longer be mailed, put up at the auction house or put in the guild bank, as in the retail game.
- A player's weapon trail and swing sound now play with the attack instead of a moment after it. (Community contribution)

## 2026-11-30: 1.1.0: Holotable, ways out that work, runes, salvage and shops

### ✨ New Features

- Holotable, a signed-in website page with maps of the game's instances, where you can move, add and remove creatures and propose your change on GitHub. (Suggested by players)

### ⬆️ Improvements

- You can buy rune slots up to the game's own limit. After placing a rune or buying a slot, close and reopen the Runecrafting window to see it.
- Settlers can light fire pits and their resource nodes stand on the ground, though some cannot be collected yet. Discoveries give loot, and Explorers path experience.
- Vendors now sell from the shop lists seen in the retail game.

### 🔧 Fixes

- Leaving the Northern Wilds: the ship controls at Camp Icefury now stand on the ground and take you on to Algoroc. The camp's fence door still does not open. (Reported by players)
- Teleports that did nothing now move you: the Levian Bay pad, the Portal to Celestion, the Exo-Lab doors, the Falkrin whirlwind, and travel steps in Lost in the Fog and The Last Resistance. (Reported by players)
- Quests that got stuck now work: Waking Elderoot can be handed in, The Serum is the Life can be accepted, and Spatial Anomaly can be finished. (Reported by players)
- Characters you need for a quest now stand where your map points, so you can find them and turn the quest in. (Reported by players)
- Quests that ask you to salvage an item (break it down for parts) now give the parts they ask for, and the game tells you when your bags are too full. (Reported by players)
- In The Last Resistance your kills count, enemies stay within reach, a Warbot destroyed too early is replaced, and the ship controls can be used. (Reported by players)
- Challenges (optional timed goals) now count the objects you use, show your progress as you play, and show the points you earned. (Reported by players)
- The Salvage button works, the free Protostar's Rucksack every new character gets now opens, and a vendor's Sell Junk button sells your junk. (Reported by players)
- The Smart Shopper title now costs 1 OmniBit and can be bought, so Learning to Shop can be finished. (Reported by players)
- Runes (upgrades you slot into gear): adding a rune slot no longer crashes the game, built-in slots list their runes, and you no longer need an engraving station. (Reported by players)
- Your key settings are saved, health updates as soon as you change gear, level ups show their effect, cancelled spells stop for onlookers, and Gamma Rays hits once per beam. (Reported by players)
- Sign-in details are handled more carefully, password length limits apply everywhere, and bug reports keep fewer private details.

## 2026-11-29: Solitude of Secrets circuits and the Dominion docking bay

### ⬆️ Improvements

- The Windows launcher now downloads from bezgelor.com, so you no longer have to go to GitHub for it.
- The Linux launcher command is now called bezgelor-launcher, and its menu entry Bezgelor. Running the installer again replaces an earlier bezgelor-wildstar install with it.
- In the Exile arkship docking bay, reading the Northern Wilds or Everstar Grove description now shows a short description of that destination in your chat window.
- The account dashboard now starts with how to play: what you need, where to download the launcher, and how to sign in to the game.
- A new account must verify its email address, with the link in the email sent at sign-up, before it can sign in on the website or in the game. The sign-in page can send that email again. Accounts made before this change are not affected.

### 🔧 Fixes

- In the Solitude of Secrets, the Eldan circuits of Servicing Circuitry are no longer drawn as loose pieces you walk through.
- The screens of the Dominion arkship docking bay now show pictures instead of staying blank.
- In Deradune, the lit teleporter to the Combat Training Room for Support Training: Tanking now replaces the pad that stands there instead of being drawn beside it.
- In the Everstar Grove arrival cutscene, your ship no longer lands on top of a ship already standing there.

## 2026-11-28: Character slots on a Signature account

### 🔧 Fixes

- A Signature account now has all 14 character slots at character select, so the offer to unlock more slots no longer appears, also on an account that was given an extra character slot.
- A Signature account can now create its thirteenth and fourteenth characters. An account that has used all its slots is told that the account is full.
- A Dominion character who finishes the hoverboard course now sees Artemis Zin a few steps ahead of the arrival in Warfare Woods, so The Face of the Enemy can be started. Before, she stood too far away to be seen.
- In the Exile combat simulation of the New Player Experience, the Bigger Explosive Sim-Mine can now be detonated. Walking up to it no longer marks its step done and leaves it unusable.
- In the arkship docking bay at the end of the New Player Experience, the wall screens and the Northern Wilds and Everstar Grove destination screens now show their displays instead of staying blank.
- A creature that starts a telegraphed attack now turns to face it and holds that facing until it fires, so the telegraph is drawn where the attack lands, such as the Sim-Turrets' line in the new player combat simulation.
- A creature that dies while its telegraph is filling now clears the telegraph at once.
- In the Dominion combat simulation of the New Player Experience, the Virtual Defense Dagun now stand on the ground. Before, some of them started up to five metres underground and attacked from below until they moved.
- The wall screens of that docking bay now keep their displays instead of going dark after a moment.
- The Sim-Turrets in the Exile lane of the new player combat simulation now draw their line toward the player they fire at, not away from them.
- A creature no longer turns its telegraph back onto a player who stepped out of it as the attack fires; it keeps its aim until the attack is over.

## 2026-11-11: AMPs that change your other abilities

### ✨ New Features

- The Cooldown Reduction AMPs now shorten the cooldown of the abilities you cast, five percent per rank.
- The AMPs that lower Focus costs now take their share off what your abilities cost in Focus, two percent per rank.
- The AMPs that raise the healing you give or receive now change what your heals restore.

### 🔧 Fixes

- In Evil from the Ether, the "don't get hit" bonus is lost when Katja Zarkhov's exploding portals burst on a player once the bridge has begun, not only when a player dies.

## 2026-11-10: Boss fights in Stormtalon's Lair and the Ruins of Kel Voreth

### 🔧 Fixes

- A boss's area attacks no longer hit the creatures on its own side, such as Blade-Wind's Electrostatic Pulse striking his Static Wisps and the Thundercall Sentinels in Stormtalon's Lair.
- Slavemaster Drokk in the Ruins of Kel Voreth now marks a player when he reorients below 40% health, and his chasers go after that player, as the fight intends.

## 2026-11-05: Quest kills and casts count for more creatures

### 🔧 Fixes

- A cast of Migisi's stinkbombs on a Redmoon Marauder now counts toward "Use Migisi's stinkbombs on Redmoon Marauders" in Redmoon's Reekage, so the quest can be finished.
- The same holds for the other spell objective that names its targets by faction, so its casts on those creatures count too.
- A creature that a quest lists among the foes to kill, such as the Holdout and Truthbound cultists of "Purging the Truth(bound)", can be attacked and hit back, even when it is friendly to all factions.

## 2026-11-04: Dungeon runs from the group finder end properly

### 🔧 Fixes

- A group that enters the Ruins of Kel Voreth or Stormtalon's Lair through the group finder is now told when the run is over and can use the Leave button, as in the expeditions.
- The Ruins of Kel Voreth awards its 40-minute bonus when Forgemaster Trogun falls last, so a quick full clear now earns the silver medal instead of bronze.

## 2026-10-31: Abilities follow the augments your character has taken

### 🔧 Fixes

- An ability that an augment grants, such as Tremor for a Warrior, is added to your ability list as soon as you take that augment, and taken off it as soon as you remove the augment, without logging in again.
- The Exile quest "Boss Xagg's Due" in Galeras can now be finished: the Dust Stalker's access panel takes your character into Boss Xagg's ship, and the exit control panel takes it back out.

## 2026-10-27: Chambers below the terrain count for their quest steps

### 🔧 Fixes

- A quest step that sends your character into a chamber beneath the terrain, such as the Augmentation Chamber of "Making Contact", now counts when your character walks in, so the quest can go on.

## 2026-10-26: Chat commands stand out on the website

### ✨ New Features

- The community section of the website has a new Engineering notes page with short, dated results from the project's engineering and testing work.

### ⬆️ Improvements

- On the website, commands you type in the game's chat, such as /c bug or /fk, now show with a chat icon and a dotted underline, so they are not mistaken for web addresses.

### 🔧 Fixes

- The tester commands /c quest prep and /c quest setup with prep now complete only earlier quests your character's race, class and faction could have done, so a Cassian is no longer given a quest only Mechari can take.
- A cone attack, such as a Stalker's Shred, now hits an enemy that stands against your character, as it hits one a step away.
- Clicking the transport portals of the Fragment Zero and Steady Traveler expeditions now takes your character through, so their quests can be completed.
- "Loftite" Pike in Algoroc's Demonclaw Pass now gives Mining Opportunity while the Pikefall Expedition runs: standing beside him no longer makes your character part of the event.

## 2026-10-25: Store offers, a new server name, and the Linux client

### ✨ New Features

- On the testing server the store has a Play to Win section of novelty offers at nominal prices, and testers can give themselves coins with /c store coins.
- The WildStar client runs on Linux through Proton. An installer script sets it up and a doctor command checks the setup. Linux is in testing: it has been tested on Arch Linux with Intel graphics.
- The community section has a Testing status page: what has and has not been tested for release 1.0, the state of each platform, and how to help test.
- The game now tells you why a quest cannot be accepted or handed in, and what is still left to do.

### ⬆️ Improvements

- The Field Kit download page shows the add-on's checksum, and the server limits floods of requests and error reports from the add-on.
- The testing server is now called Arboria in the server list.
- The download page has install steps for Windows, Linux, Steam Deck and Mac, each labelled Supported, In testing or Untested.
- The Steam Deck and Mac guides open with numbered setup steps, followed by troubleshooting and a checklist for test reports.
- A bag can be swapped for one with fewer slots in its bag slot as long as the items in the bags still fit in the remaining slots.

### 🔧 Fixes

- The in-game store lists its offers again, including the Featured Items page: they were sent in one message too big for the game client, so every category showed empty.
- In the Combat Training Room the Holo-Assailant dummies can be hit and taunted by players of both factions, so the Support Training tanking objectives can be finished from either side.
- After the confrontation in The Face of Justice, Pyrius Octavian stays in view of Dominion players, so they can fight him and finish the quest.

## 2026-10-24: Three quests you could not finish

### ⬆️ Improvements

- In By Leaps and Bounds, Shoveljaw Boulderbacks and Crushers drop Pure Loftite Fragments too, as well as the loftite crystals you jump through.

**Field Kit 1.1.12**

- The News tab shows only the release notes. The fixes you helped with are checked in My reports, under Report a bug.

### 🔧 Fixes

- They're Back! is ready to hand in as soon as you take it, and Finish Him! follows. If you already have it, it finishes with your next quest step.
- In The New Plague, curing the last prisoner completes the quest, and Taking Ehlsa Alive follows.
- In Learning to Shop, taking the Smart Shopper title from your account inventory to your character completes the quest.
- In the Tradeskill Hub's first gathering missions, equipping your new pickaxe, chainsaw or relic blaster now completes the Equip step, even if you equipped it before taking the mission, so the mission can be handed in.
- A quest you took with full bags and never got its quest item for, such as the grenades of Fiery Vengeance or the railgun of Up, Up, and Away, now gives you that item as soon as you make room in your bags or move to another zone.
- Health comes back out of combat again near creatures that cannot reach you: a creature that is stuck and cannot reach you lets go after 10 seconds and goes home. One that is chasing you keeps chasing.

**Field Kit 1.1.12**

- Report rows show what you wrote in full, wrapped at word breaks, instead of cut into lines of the wrong length.
- News release notes and the report rows no longer fail with a Config.lua error when they draw.

## 2026-10-23: Field Kit connects, release notes on the News tab

### ✨ New Features

- /c news shows the release notes and the fixes you helped with, for everyone.
- On the testing server every player has the tester tools for their own character: quest setup, teleport to a quest, level, revive and killing the creature they target.

**Field Kit 1.1.9**

- The Field Kit connects to the server in the game.
- Settings has a Welcome window choice: always, only when a daily reward is waiting, or never.

### ⬆️ Improvements

- The realm list and /c help say which server you are on, for example Bezgelor - Testing, and mail about your bug report names the server you reported it on.

**Field Kit 1.1.9**

- Release notes are cards: the date and title, then what the server changed and what the Field Kit changed, each as a list. A card grows to fit its words.
- The News tab opens first, with the release notes above the fixes you helped with.
- A request shows a loading line while it waits. A long wait for the game's send budget says how long.
- Report rows say what you wrote, the target or category, the date filed, and the report number in the tooltip.

### 🔧 Fixes

- Walk-in portal pads go off when you reach their centre, not when you touch their edge.
- A ban disconnects a banned player from every instance they are on.
- Switching realms stores your session key correctly, and character select checks that you are on the realm you chose.
- A melee flyer comes down to its target, and a swing needs level ground.
- An emote aimed at a unit credits the quest objectives that name that unit.
- Accepting a quest is refused, with a reason, when the items it would give you do not fit in your bags.
- Quest items leave you when you abandon the quest, and starter items drop only for a character who can take that quest.
- In The Face of Justice, Pyrius Octavian turns on you once you confront him, so you can bring him to justice.
- In Blinding Light, leaving the Recombination Chamber completes its step.

**Field Kit 1.1.9**

- The Welcome window choices are one group, and the one you pick is kept.

## 2026-10-22: Escorts and tours, combat fixes, and the Field Kit

### ✨ New Features

- /c why quest explains a quest step by step, with its units and where they are; /c known lists the known issues.

**Field Kit 1.0.1**

- The Field Kit, our add-on for testing and bug reports, is on the download page with its guides.
- Why, known issues and fixes to check appear in the add-on and in the quest tracker.
- Right-click a quest on the Quests page for the tracker's menu entries.

### ⬆️ Improvements

- A targeted hit misses when terrain covers the line to its target as the hit lands.

**Field Kit 1.0.1**

- One status line at the top, every tab explained, and the Tester tab waits until the server answers.

### 🔧 Fixes

- A creature attacks only a player whose game shows it and whom it can see, so nothing strikes you from beyond the view.
- A hit lands when the caster's swing connects.
- Escort and tour objectives work: an escort walks its route, and boarding a quest vehicle counts for the objective its route belongs to.
- Area spells take their target limit from the game data, so Mending Probes heal yourself and up to four allies.
- Friendly To All creatures that no quest asks you to kill stay at peace.
- Heals over time heal friendly creatures, and a square area reaches the units on its corner lines.

**Field Kit 1.0.1**

- The Field Kit joins its channel to the server even when the game's windows load late, and reports its own errors to the server as bug reports.
- Tooltips appear at the cursor, not over the chat window.

## 2026-10-21: Portals, death, loot and spells

### ⬆️ Improvements

- A dead player lies as a corpse where they fell, and a player who arrives later sees the corpse lying down.
- Loot, credits, experience and quest progress reach you first and are saved behind, so a slow disk no longer delays your loot.

### 🔧 Fixes

- Walk into the training teleporters and other portals the game shows no click for; they take you in.
- A quest vehicle with a route flies it as a taxi flight, and no longer waits at the landing.
- A quest turn-in that your bags cannot hold is refused, and the reward is not mailed to you.
- A missile hits when it arrives, and a ground-targeted spell goes off where you placed it.
- A cast-time spell pressed while you are still moving goes off instead of being cancelled.
- Creatures whose spells deal no damage strike with a weapon attack, so they hit back.
