defmodule BezgelorPortalWeb.News do
  @moduledoc """
  The news posts shown on `/news` and, newest three, on the home page.

  One list, so the two pages cannot disagree. Add a post at the top (newest
  first); a paragraph is a list of text parts, with `{:code, text}` for
  inline code and `{:link, path, text}` for a link.
  """

  @posts [
    %{
      id: "worth-the-fight",
      date: ~D[2027-01-02],
      category: "Update",
      tone: :cyan,
      title: "Bezgelor 1.2.14 • Worth the Fight!",
      paragraphs: [
        [
          "Nexus is back online! If you spent the whole world boss fight keeping everyone else alive, that gold medal is yours too. 💚"
        ],
        [
          "🎁 Veteran dungeons — Every boss you help defeat gives you a piece of item level 80 gear for your class, straight from that dungeon’s loot table."
        ],
        [
          "🔍 Check your gear — Dropped items now have their secondary stats, including pieces already in your bags or on your character."
        ],
        [
          "🎯 Watch the red — Some enemies hit harder, but their warnings are clearer. Dodge a dawngrazer’s charge by stepping out of the lane it shows before it runs you over."
        ],
        [
          "🌎 Back to Grimvault — Exiles and Dominion can now play Power by Proxy from start to finish."
        ],
        [
          "Leveling with friends? If a group member fighting alongside you is 10 or more levels above you, you won’t earn XP for that kill. Mentoring and dungeon scaling use the lower level. Loot and quest credit are unchanged."
        ],
        [
          "Winterfest has wrapped up. Thanks for spending the holidays on Nexus with us, and for all the reports and contributions that went into this update. 💙"
        ]
      ],
      link: {"/community/release-notes#release-2027-01-02", "Read all 442 changes →"}
    },
    %{
      id: "mobs-strike-back",
      date: ~D[2026-12-29],
      category: "Update",
      tone: :magenta,
      title: "Mobs Strike Back!",
      paragraphs: [
        [
          "Release 1.2.12 brings more life to the open world. Many animals, monsters, people, guards, and soldiers now take short walks near you. People talk, wave, and laugh from time to time, and staged fights play out, such as the prison riot in Whitevale. Vendors and quest givers stay where they are."
        ],
        [
          "Fights are harder. About 850 more kinds of creatures use abilities, many enemies have the shields and interrupt armor they had in the original game, and creatures in the open world hit harder from level 6 on. Up to level 5 their damage has not changed."
        ],
        [
          "The Assault on Kel Voreth in Auroria and Guardians of the Grove in Blighthaven are new, the Rage Logic expedition has been rebuilt, and many more housing plugs can be obtained. Much of this came from players' reports and from contributors' code. Thank you."
        ]
      ],
      link: {"/community/release-notes", "Read the release notes →"}
    },
    %{
      id: "since-1-0",
      date: ~D[2026-12-27],
      category: "Update",
      tone: :cyan,
      title: "What has changed since 1.0",
      paragraphs: [
        [
          "Release 1.2.11 is out. Much of what has changed since 1.0 came from players' reports and from contributors' code. Thank you."
        ],
        [
          "Housing has grown: most decorations now have a source, mannequins can be dressed and posed, and more plugs have challenges, rooms, and stations that work. Community plots are not built yet."
        ],
        [
          "About a hundred AMPs and many Tier 8 abilities now do what they say. You can gather and craft, your breath runs down under water, and players of both factions can group, whisper, and share a guild. Protogames Academy hits at the original game's strength, the Infestation expedition has been reworked, and Winterfest runs in Thayd and Illium through 1 January (Pacific time)."
        ],
        [
          "What we have tested from end to end is still levels 1 to 15. Our test characters have also reached every level up to 30, in runs of five levels each. The levels above that are open and get repairs, but no test character has leveled through them. The ",
          {:link, "/community/docs/roadmap", "Roadmap"},
          " says what is tested, and the ",
          {:link, "/community/release-notes", "release notes"},
          " list every change."
        ]
      ],
      link: {"/community/release-notes", "Read the release notes →"}
    },
    %{
      id: "bezgelor-1-0",
      date: ~D[2026-11-28],
      category: "Announcement",
      tone: :cyan,
      title: "Bezgelor 1.0 is out",
      paragraphs: [
        [
          "WildStar was shut down on 28 November 2018. Eight years later, to the day, Bezgelor 1.0 is out: an open-source community server for the game."
        ],
        [
          "Bezgelor 1.0 is a playable game: both factions, all six classes and every path, from the Exile and Dominion starting experiences on the arkship to the dungeons, with every level and instance open to you. The levels we have tested end to end are 1 to 15: test characters have levelled every class on both factions to level 15, and the maintainers have played both starts through on a real client."
        ],
        [
          "To play you need your own copy of the WildStar client, build 16042. Nothing here includes it. ",
          {:link, "/register", "Create an account"},
          ", download the launcher for Windows or the installer for Linux from the ",
          {:link, "/download", "Download page"},
          ", and add the Field Kit addon to report bugs from inside the game."
        ],
        [
          "The code is public at ",
          {:link, "https://github.com/Bezgelor/bezgelor", "github.com/Bezgelor/bezgelor"},
          " under the AGPL-3.0 licence. It is built on the work of the NexusForever project, and we are grateful to its authors. What we know and what we guessed are written down in the ",
          {:link, "/community/docs/fidelity-map", "Fidelity Map"},
          "."
        ],
        [
          "We are also proud of the community resources on our ",
          {:link, "/community", "community pages"},
          ", because they are for everyone who loves this game, not only for Bezgelor. A few highlights from the ",
          {:link, "/community/docs", "community documents"},
          ": a bit-exact reference for all 1,132 messages the client sends and receives, each checked against the client's own code; a reference for every function and event of the client's Lua UI API; and a client oracle that lets any server test its packet encoders against the client's own parser. None of it contains client code or data files, and all of it can make any WildStar server better."
        ],
        [
          "We are excited to level and run dungeons with everyone. The ",
          {:link, "/community/docs/roadmap", "Roadmap"},
          " has up-to-date status on what is available and what is tested, and the future is bright: we see no obstacles to creating an awesome MMORPG. Tell us what you find with ",
          {:code, "/c bug"},
          " in the game or on GitHub, and find support and the community on our ",
          {:discord, "Discord server"},
          "."
        ],
        [
          "It is also just cool to hear ",
          {:link, "https://www.jeffkurtenacker.com/", "Jeff Kurtenacker"},
          "'s music again! We hope to see you on Nexus!"
        ]
      ],
      link: {"/download", "Get started on the Download page →"}
    },
    %{
      id: "a-smoother-first-hour",
      date: ~D[2026-11-28],
      category: "Fixes",
      tone: :magenta,
      title: "A smoother first hour on both factions",
      paragraphs: [
        [
          "We played both starting experiences through on a real client and fixed what we found. The Exile arrival now puts you on the landing pad with Dorian in view, and Artemis Zin now stands where a Dominion character can see her."
        ],
        [
          "In the combat simulation, the middle Sim-Mine can now be used like the other two. A creature that starts a telegraphed attack now turns to face it and keeps that aim until the attack fires, and its telegraph clears at once if it dies. The Exile Sim-Turrets now draw their line at you, and a player who steps out of a line is no longer hit. The Dominion beasts no longer attack from under the ground."
        ],
        [
          "On the arkship, the wall screens and the destination monitors now show pictures and keep them, in both docking bays. Reading the Northern Wilds or Everstar Grove description now tells you about the place. In the Solitude of Secrets, the Eldan circuits are solid floor, not loose pieces you walk through."
        ]
      ],
      link: {"/community/docs/testing-status", "Read the Testing status page →"}
    },
    %{
      id: "accounts-downloads-and-abilities",
      date: ~D[2026-11-28],
      category: "Fixes",
      tone: :magenta,
      title: "Character slots, downloads and abilities",
      paragraphs: [
        [
          "A Signature account now has all 14 character slots, so the offer to unlock more slots no longer appears, and it can create its thirteenth and fourteenth characters. Creating a Medic works."
        ],
        [
          "The Windows launcher and the Field Kit now download from this site, and the Linux installer already did, so nobody has to go to GitHub for them. The Linux launcher command is now ",
          {:code, "bezgelor-launcher"},
          "; running the installer again replaces an earlier install."
        ],
        [
          "AMPs now change the abilities they name: cooldown reductions, lower Focus costs and stronger healing apply when you cast. The AMPs that rewrite another spell's numbers are not applied yet."
        ]
      ],
      link: {"/download", "Go to the Download page →"}
    },
    %{
      id: "levels-16-to-30",
      date: ~D[2026-11-10],
      category: "Development",
      tone: :orange,
      title: "Levels 16 to 30 now play end to end",
      paragraphs: [
        [
          "Automated test characters have now levelled from 15 to 30 for all six classes in both factions: twelve of twelve lanes reached levels 20, 25 and 30. They take the quests a player would and fight in the gear the game gives them."
        ],
        [
          "The class abilities and AMPs for levels 16 to 30 are built and tested, and seven instances play through with a group of five characters over the wire, with their level gates tested: Stormtalon's Lair, Infestation, Ruins of Kel Voreth, War of the Wilds, Evil from the Ether, Rage Logic and the Siege of Tempest Refuge."
        ],
        [
          "The Instance testing page lists what each instance's tests cover and what is left."
        ]
      ],
      link: {"/community/docs/instance-testing", "Read the Instance testing page →"}
    },
    %{
      id: "every-route-reaches-level-15",
      date: ~D[2026-10-27],
      category: "Development",
      tone: :orange,
      title: "Every class and faction now reaches level 15",
      paragraphs: [
        [
          "Automated test characters have now played all six classes through both the Exile and the Dominion starting routes to level 15: twelve routes, and a confirming run for each. They take the quests a player would, fight with the gear the game gives them, and are held to the same rules, so a pass means the route can be played, not that it is easy."
        ],
        [
          "Release 1.0 is not called yet. The Testing status page lists what has and has not been tested, platform by platform, and what is left."
        ]
      ],
      link: {"/community/docs/testing-status", "Read the Testing status page →"}
    },
    %{
      id: "quests-you-could-not-finish",
      date: ~D[2026-10-27],
      category: "Fixes",
      tone: :magenta,
      title: "Quests you could not finish, and combat fixes",
      paragraphs: [
        [
          "These now work: They're Back! and The New Plague, Learning to Shop, Unlikely Heroes (the Roll Call Sheet now counts each recruit), the Augmentation Chamber step of Making Contact, the fight with Pyrius Octavian in The Face of Justice for Dominion players, and the transport portals of the Fragment Zero and Steady Traveler expeditions."
        ],
        [
          "In combat, a cone attack such as a Stalker's Shred now hits an enemy standing against you, creatures strike only players who can be seen, and ground-targeted spells and missiles land where and when they should. The game also tells you why a quest cannot be accepted or handed in, and ",
          {:code, "/c why quest"},
          " explains a quest step by step."
        ]
      ],
      link: {"/community/docs/engineering-notes", "Engineering notes, with dated results →"}
    },
    %{
      id: "fixes-without-restarts",
      date: ~D[2026-10-27],
      category: "Announcement",
      tone: :cyan,
      title: "Fixes without kicking you out of the game",
      paragraphs: [
        [
          "Most fixes now reach a running server while everyone stays connected: the server loads the changed code in place, and players keep their characters, zones and creatures exactly as they were. A change that touches game data, the database, settings or the structure of the running server still needs a short restart, and we say which is which."
        ]
      ],
      link: {"/community/docs/why-elixir", "How it works, in Why Elixir & OTP →"}
    },
    %{
      id: "four-adventures-and-world-bosses",
      date: ~D[2026-10-13],
      category: "Content",
      tone: :magenta,
      title: "Four adventures and nine world bosses",
      paragraphs: [
        [
          "Crimelords of Whitevale, the Hycrest Insurrection, the Malgrave Trail and the Siege of Tempest Refuge are now playable, with their votes, branches, bosses and medals. Eight world bosses (Metal Maw, Metal Maw Prime, Scorchwing, Dreamspore, Gargantua, Grendelus, King Honeygrave and Mechathorn) have their documented mechanics, alongside Kraggar."
        ],
        [
          "Where no source survives, timings and numbers are our best estimate and are labelled as such. If you remember how a fight went, we would love to hear from you."
        ]
      ],
      link:
        {"/community/docs/instance-testing", "Every instance and boss, and how complete it is →"}
    },
    %{
      id: "the-workshop",
      date: ~D[2026-10-13],
      category: "Announcement",
      tone: :cyan,
      title: "The Workshop: how Bezgelor is built and tested",
      paragraphs: [
        [
          "The new Workshop section shows what we know, what we guessed, and how we check it. The fidelity map rates every system and zone on one scale, from playable to checked against retail evidence, and says what each needs next. The WildStar delta lists every place we differ from the original game, and the test reports are published in full."
        ]
      ],
      link: {"/community/docs/fidelity-map", "Read the fidelity map →"}
    },
    %{
      id: "where-things-stand",
      date: ~D[2026-10-13],
      category: "Development",
      tone: :orange,
      title: "Where things stand",
      paragraphs: [
        [
          "Automated test characters of all six classes play the Exile route through Algoroc and Celestion towards level 15, and that is the part of the game we have tested most. Dungeons from Stormtalon's Lair to Ultimate Protogames, the Genetic Archives and Datascape raids, expeditions, battlegrounds and the Slaughterdome arena are built to the levels shown in the Workshop."
        ],
        [
          "Not yet tested: the Dominion starting areas, zones beyond level 15, and class abilities from level 16 to 50. Vendor stock and drop tables are still largely our own design. Found something wrong in game? Type ",
          {:code, "/c bug"},
          " in chat to report it (",
          {:link, "/help/reporting-bugs", "how it works"},
          ")."
        ]
      ],
      link: {"/community/docs", "Visit the Workshop →"}
    },
    %{
      id: "welcome",
      date: ~D[2025-12-12],
      category: "Announcement",
      tone: :cyan,
      title: "Welcome to Bezgelor!",
      paragraphs: [
        [
          "The Bezgelor website and portal are live. Bezgelor is a community server that grows out of WildStar's surviving data and players' memories: as close to the original as the evidence allows, labelled where it differs, and built to be played together."
        ]
      ],
      link: nil
    }
  ]

  @doc "Every post, newest first."
  def all, do: Enum.sort_by(@posts, & &1.date, {:desc, Date})

  @doc "The newest `n` posts."
  def latest(n), do: Enum.take(all(), n)

  @doc "A date as the pages show it, for example `October 13, 2026`."
  def date_label(%Date{} = date), do: Calendar.strftime(date, "%B %-d, %Y")
end
