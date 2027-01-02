defmodule BezgelorData.AchievementTypes do
  @moduledoc """
  What each `Achievement.achievementTypeId` counts.

  The client has no table for this: the server decides what advances an
  achievement. NexusForever names five types (1 KillCreatureEntry,
  2 KillCreatureGroup, 3 QuestComplete, 53 MapComplete, 80 ItemConsume); the
  rest are read from the data: each type's descriptions ("You killed ...",
  "You reached level 10"), its `objectId` / `objectIdAlt` / `value` columns, and
  whether the objectIds in its AchievementChecklist rows resolve to quests,
  creatures, zones, taxi nodes and so on. See `docs/research/2026-10-11-progression.md`
  for the survey of all 83 types.

  A type is either **implemented** (`info/1` returns a map) or **unreachable**
  (`status/1` says why: the system it counts does not exist yet, or it is
  driven by a server script whose ids no table explains).

  An implemented type has

    * `kind` - the event it listens for (see `BezgelorWorld.Progress`)
    * `style` -
        * `:count`: `Data0` counts events, completing at `value`
          (NexusForever `Data0 += count`);
        * `:checklist`: each AchievementChecklist row is a bit of `Data0` /
          `Data1`, set when an event matches the row's `objectId`;
        * `:reach`: `Data0` follows a level the event reports (level, path
          level, titles owned) and completes when it reaches `value`
        * `:checklist_count`: a counter (`Data0 += count`, completing at
          `value`) over a set of objects: only events about an object in the
          achievement's checklist rows count (crafting counts, salvage counts)
    * `object` - `:objective_prerequisite` when the object an event is matched
      against is the achievement's `prerequisiteIdObjective` (a Prerequisite
      about an item), not its `objectId`
    * `zero` - what `objectId == 0` means: `:any` (every event of the kind),
      `:exact` (the id 0 itself: path 0 is Soldier) or `:skip` (nothing to
      match: the achievement is script-driven)
    * `alt` - how `objectIdAlt` is matched: `:equal`, or `:at_least` (the event
      must report at least that level: reputation)
  """

  @implemented %{
    # objectId = Creature2 id
    1 => %{kind: :kill_creature, style: :count, zero: :skip, alt: :equal},
    # objectId = TargetGroup id
    2 => %{kind: :kill_group, style: :count, zero: :skip, alt: :equal},
    # objectId = TargetGroup id, of units used: "It's Only Wafer Thin" (7083-7086, the Autumn Park's Jabbits and
    # Rowsdowers, whose last feeding is their Activate effect), "District Cleaner" (2804, the Ravenous Corpses burned)
    68 => %{kind: :use_group, style: :count, zero: :skip, alt: :equal},
    # boss kills: checklist rows hold Creature2 ids (dungeons and adventures)
    5 => %{kind: :kill_creature, style: :checklist, zero: :skip, alt: :equal},
    # chains and episodes / "find and complete N quests in a zone": checklist rows hold Quest2 ids
    6 => %{kind: :quest, style: :checklist, zero: :skip, alt: :equal},
    45 => %{kind: :quest, style: :checklist, zero: :skip, alt: :equal},
    # "discover" / "enter" a zone: checklist rows hold WorldZone ids
    8 => %{kind: :zone, style: :checklist, zero: :skip, alt: :equal},
    # "You reached level N" (value = N)
    54 => %{kind: :level, style: :reach, zero: :any, alt: :equal},
    # "You earned N titles"
    56 => %{kind: :title_count, style: :reach, zero: :any, alt: :equal},
    # "You performed N Double Kills": objectId = CombatReward id
    61 => %{kind: :combat_reward, style: :count, zero: :skip, alt: :equal},
    # objectId = Faction2 id, objectIdAlt = FactionLevel (10 = Beloved)
    42 => %{kind: :reputation, style: :count, zero: :skip, alt: :at_least},
    # "completed N <path> missions" (the path comes from the prerequisite)
    62 => %{kind: :path_mission, style: :count, zero: :any, alt: :equal},
    # "You completed N holdout / assassination / Surveillance or Vista ...
    # missions": objectId = PathMissionType (0 = Holdout, so exact)
    63 => %{kind: :path_mission_type, style: :count, zero: :exact, alt: :equal},
    # "reached path level N as a ..." (objectId = path, 0 = Soldier)
    64 => %{kind: :path_level, style: :reach, zero: :exact, alt: :equal},
    # objectId = CurrencyType id ("earned N platinum", "collected N OmniBits")
    75 => %{kind: :currency, style: :count, zero: :skip, alt: :equal},
    137 => %{kind: :currency, style: :count, zero: :skip, alt: :equal},
    # "unlocked all major taxi kiosks": checklist rows hold TaxiNode ids
    101 => %{kind: :taxi, style: :checklist, zero: :skip, alt: :equal},
    # Tradeskills (BezgelorWorld.Tradeskills, Crafting): "You learned how to make
    # X by crafting 3 Y": objectId = the Item2 crafted, value = how many
    35 => %{kind: :craft_item, style: :count, zero: :skip, alt: :equal},
    # "You became a Weaponsmith" / "You reached Journeyman Armorer": objectId =
    # the TradeskillTier reached (value 1)
    37 => %{kind: :tradeskill_tier, style: :count, zero: :skip, alt: :equal},
    # "You crafted N of ...": a count over the checklist items (value = N)
    76 => %{kind: :craft_item, style: :checklist_count, zero: :skip, alt: :equal},
    # "You crafted every piece of the set": checklist rows hold the Item2 crafted
    40 => %{kind: :craft_item, style: :checklist, zero: :skip, alt: :equal},
    # "You completed all Application achievements in the Novice tech tree" (Elemental Logic
    # Theory), "You collected all world schematics and completed all Weaponsmith quests":
    # checklist rows hold Achievement ids (type 40 / 44 / 6 / 5 ... achievements). Of the 233
    # type 7 achievements 230 have only rows that are Achievement ids; the other 3 have a row
    # of 0 or an id that is no achievement and stay unreachable, as before.
    7 => %{kind: :achievement, style: :checklist, zero: :skip, alt: :equal},
    # "You consumed a Basic Medishot: Instant Healing" (NexusForever ItemConsume): checklist
    # rows hold the Item2 ids; a row is set when the item is used (BezgelorWorld.ItemUse)
    80 => %{kind: :item_consume, style: :checklist, zero: :skip, alt: :equal},
    # "You learned every schematic of ...": checklist rows hold TradeskillSchematic2 ids
    44 => %{kind: :schematic_learned, style: :checklist, zero: :skip, alt: :equal},
    # "You salvaged N of ...": a count over the checklist items
    77 => %{kind: :salvage, style: :checklist_count, zero: :skip, alt: :equal},
    # "You salvaged N <weapons above level 10>": the items counted are those that meet
    # the achievement's prerequisiteIdObjective (item family 133, category 134, level 137)
    33 => %{kind: :salvage_match, style: :count, zero: :skip, alt: :equal, object: :objective_prerequisite},
    # "You joined a group"
    107 => %{kind: :group_joined, style: :count, zero: :any, alt: :equal},
    # "You joined a guild" (objectId 1) / "a circle" (objectId 2): the guild type
    106 => %{kind: :guild_joined, style: :count, zero: :skip, alt: :equal},
    # "found X and flexed at him": checklist rows hold Creature2 id + emote id (alt)
    104 => %{kind: :emote, style: :checklist, zero: :skip, alt: :equal},
    # public event medals: objectId = PublicEvent id, objectIdAlt = reward tier
    # (0 completion, 1 bronze, 2 silver, 3 gold)
    57 => %{kind: :public_event, style: :count, zero: :skip, alt: :at_least},
    # "earned Bronze or better on challenges in <zone>": checklist rows hold Challenge ids
    121 => %{kind: :challenge, style: :checklist, zero: :skip, alt: :equal},
    # "earned Gold on N challenges" (first gold of each challenge)
    86 => %{kind: :challenge_gold, style: :count, zero: :any, alt: :equal},
    # "You completed N challenges": every one completed, a repeat too
    72 => %{kind: :challenge, style: :count, zero: :any, alt: :equal},
    # Interacting with a world object: objectId = the object's Creature2 id (a
    # lockbox, a datacube a quest asks for, a Secret Stash); the lore journals
    # (16) are a checklist of the datacube / journal creatures of a zone.
    # Every activation of a creature feeds these (BezgelorWorld.Lore).
    15 => %{kind: :interact, style: :count, zero: :skip, alt: :equal},
    16 => %{kind: :interact, style: :checklist, zero: :skip, alt: :equal},
    82 => %{kind: :interact, style: :count, zero: :skip, alt: :equal},
    # "Map Maker": the whole zone map revealed; objectId = MapZone id
    53 => %{kind: :map_complete, style: :count, zero: :skip, alt: :equal},
    # Items obtained: 86 of the 88 type 9 achievements have checklist rows that are all Item2
    # ids ("Xeno Evil: You retrieved the Coldburrow Xenobreeder's head" = Xenobreeder's Head
    # 6954; "Necessary Roughness", the Research Projects, the FABkit unlocks, the costume and
    # mount owners). A row is set when its item enters the character's inventory, from any
    # source.
    9 => %{kind: :item_acquired, style: :checklist, zero: :skip, alt: :equal},
    # A spell cast N times: objectId = Spell4 id. All five rows of the type name a spell: "Water Dancer" (6214) the
    # Geyser Gully's leap 82015, and 5294 to 5297 "[SK] e321 Tugga Eat Meat", 36024: Tugga's Flesh of the Fallen in
    # Skullcano (texts 565152 to 565218), not an ordinary meal.
    26 => %{kind: :spell_cast, style: :count, zero: :skip, alt: :equal},
    # Housing (docs/design/designed-values.md, "Housing achievements"). A neighbour set (text 537611)
    109 => %{kind: :housing_neighbour, style: :count, zero: :any, alt: :equal},
    # Plugs placed (texts 544381, 544384, 544387): how many different ones the owner has placed, over time (the last row
    # asks for 8, a residence has 7 plots; the row this type began with, 4802, asks for unique ones)
    111 => %{kind: :housing_plugs, style: :reach, zero: :any, alt: :equal},
    # Players in the house at the same time (text 527234)
    112 => %{kind: :housing_visitors, style: :reach, zero: :any, alt: :equal},
    # Decor purchased for one's own house (text 544432)
    113 => %{kind: :housing_decor_bought, style: :count, zero: :any, alt: :equal},
    # A cozy and a spacious house (texts 527256, 543771): objectId = the house's HousingPlotType (43, 44)
    114 => %{kind: :house_type, style: :count, zero: :skip, alt: :equal},
    # The premium FABkits collected (text 730632): checklist rows hold HousingPlugItem ids; a row is set when the plug's
    # kit (the item of its HousingContributionInfo) enters the inventory
    140 => %{kind: :plug_kit, style: :checklist, zero: :skip, alt: :equal}
  }

  # Rows of an implemented type that retail had withdrawn before launch, which nothing advances.
  @retired %{
    4802 => "Home Sweet Home: no longer valid, since 4996 to 4998 cover plug placements (patch notes of 2014-03-12)"
  }

  # Why each other type cannot advance yet. Counts are in the research doc.
  @unreachable %{
    # Script-driven: objectId is a server-script id (or 0) that no client table explains.
    12 => {:script, "scripted counters and events (842 achievements): objectId is a script id"},
    13 => {:script, "scripted collections: checklist rows have no resolvable ids"},
    14 => {:script, "used an item during an event"},
    22 => {:script, "lit lanterns at night"},
    65 => {:script, "found a hidden spot / jumped a waterfall (trigger volumes)"},
    66 => {:script, "Soldier disguise gun"},
    79 => {:script, "no description; objectId is a script id"},
    38 => {:script, "pre-order and edition unlocks (entitlements)"},
    # Tradeskills: crafted items (35, 76, 40), tiers (37), schematics (44), salvage (33, 77)
    # and the achievements made of achievements (7) are implemented.
    46 => {:items, "items collected and turned in to a quest giver (objectId = item)"},
    # PvP, duels, arenas, battlegrounds
    55 => {:pvp, "rated arena seasons"},
    87 => {:pvp, "player kills"},
    88 => {:pvp, "control point kills"},
    94 => {:pvp, "personal arena rating"},
    96 => {:pvp, "battleground match statistics"},
    97 => {:pvp, "duels fought (`duel.finished` does not feed the counter yet)"},
    98 => {:pvp, "duels won"},
    102 => {:pvp, "team arena rating"},
    # Instances, public events, challenges
    85 => {:challenges, "challenges in a zone (needs the zone of the challenge on the counter)"},
    116 => {:instances, "realm firsts (dungeon and raid kills)"},
    143 => {:instances, "boss kills in later content"},
    157 => {:instances, "unlock tiers"},
    # Guild, circles, friends
    3 => {:guild, "guild quest completions (guild achievements are a separate tree)"},
    67 => {:guild, "guild reputations"},
    89 => {:guild, "guild influence"},
    92 => {:guild, "guild path levels"},
    103 => {:guild, "guild class levels"},
    105 => {:guild, "guild critical hits"},
    108 => {:social, "added a friend (friends are not on main yet)"},
    # Zone map, contracts, reward tracks, misc
    73 => {:misc, "access to a raid"},
    83 => {:misc, "settler structures"},
    118 => {:misc, "two-step verification"},
    129 => {:contracts, "reward tracks"},
    130 => {:contracts, "contracts by level"},
    131 => {:contracts, "contracts by kind"},
    133 => {:contracts, "contracts"},
    141 => {:items, "costume sets owned"},
    152 => {:misc, "primal essences collected"},
    156 => {:misc, "primal matrix spending"}
  }

  # Guild achievements (Achievement.tbl flag 4) that members' actions advance, by
  # type. The counters belong to the guild: every member's kill, quest or medal
  # counts. A type that names no object (`objectId` 0) counts every event of its
  # kind. Why the other guild types do not count is in `@guild_unreachable`.
  @guild_implemented %{
    # objectId = Creature2 id / TargetGroup id: kills by any member. The one row of
    # type 1 names no creature: "Your guild has slain 100,000 creatures on Nexus"
    1 => %{kind: :kill_creature, style: :count, zero: :any, alt: :equal},
    2 => %{kind: :kill_group, style: :count, zero: :skip, alt: :equal},
    # boss kills (checklist rows hold Creature2 ids)
    5 => %{kind: :kill_creature, style: :checklist, zero: :skip, alt: :equal},
    # quests completed by members ("The Quest for Greatness")
    3 => %{kind: :quest_any, style: :count, zero: :any, alt: :equal},
    # "Your guild salvaged 10,000 items": any item, as no row has an objective prerequisite
    33 => %{kind: :salvage, style: :count, zero: :any, alt: :equal},
    # "Your guild crafted 5,000 items": any item
    35 => %{kind: :craft_item, style: :count, zero: :any, alt: :equal},
    # "Your guild completed 2,500 challenges"
    72 => %{kind: :challenge, style: :count, zero: :any, alt: :equal},
    # public event medals, as for players
    57 => %{kind: :public_event, style: :count, zero: :skip, alt: :at_least},
    # objectId = CombatReward id: members' multi-kills
    61 => %{kind: :combat_reward, style: :count, zero: :skip, alt: :equal},
    # objectId = CurrencyType id: credits and renown earned by members
    75 => %{kind: :currency, style: :count, zero: :skip, alt: :equal},
    # influence the guild earned in all (objectId 1)
    89 => %{kind: :influence, style: :count, zero: :skip, alt: :equal}
  }

  # Why no member's deed advances the other guild types yet.
  @guild_unreachable %{
    7 => {:instances, "raids completed: each lists parts of type 12 or 143"},
    12 => {:script, "instance goals and medals: the rows name no object"},
    67 => {:guild, "Beloved reputations of all members (needs every member's reputations)"},
    87 => {:pvp, "player kills"},
    92 => {:guild, "members at the highest path level (needs every member's path levels)"},
    103 => {:guild, "level 50 members of a class (needs a count over the roster)"},
    105 => {:guild, "critical deathblows (the kill does not say if its last hit was one)"},
    143 => {:instances, "boss kills in Redmoon Terror: objectId is not the boss's Creature2 id"}
  }

  @doc "The implementation of a guild achievement type (members' events advance it), or nil."
  @spec guild_info(integer()) :: map() | nil
  def guild_info(type_id), do: Map.get(@guild_implemented, type_id)

  @doc "The guild achievement types with an implementation."
  @spec guild_implemented() :: [integer()]
  def guild_implemented, do: @guild_implemented |> Map.keys() |> Enum.sort()

  @doc "`status/1` for a guild achievement type."
  @spec guild_status(integer()) :: :implemented | {atom(), String.t()} | :unknown
  def guild_status(type_id) do
    if guild_info(type_id), do: :implemented, else: Map.get(@guild_unreachable, type_id, :unknown)
  end

  @doc "The implementation of a type, or nil when it is unreachable."
  @spec info(integer()) :: map() | nil
  def info(type_id), do: Map.get(@implemented, type_id)

  @doc "Is the type implemented?"
  @spec implemented?(integer()) :: boolean()
  def implemented?(type_id), do: Map.has_key?(@implemented, type_id)

  @doc "Was the achievement withdrawn (`@retired`)? Nothing advances it, though its type is implemented."
  @spec retired?(integer()) :: boolean()
  def retired?(achievement_id), do: Map.has_key?(@retired, achievement_id)

  @doc "`:implemented` or `{category, why}` for a type; `:unknown` for one the data has not shown."
  @spec status(integer()) :: :implemented | {atom(), String.t()} | :unknown
  def status(type_id) do
    cond do
      implemented?(type_id) -> :implemented
      match?({_, _}, Map.get(@unreachable, type_id)) -> Map.fetch!(@unreachable, type_id)
      true -> :unknown
    end
  end

  @doc "All implemented type ids."
  @spec implemented() :: [integer()]
  def implemented, do: @implemented |> Map.keys() |> Enum.sort()

  @doc "The event kinds that implemented types listen for."
  @spec kinds() :: [atom()]
  def kinds, do: @implemented |> Map.values() |> Enum.map(& &1.kind) |> Enum.uniq() |> Enum.sort()

  @doc """
  Achievement points for `achievementPointEnum` (NexusForever
  `BaseAchievementManager.GetAchievementPoints`).
  """
  @spec points_for_enum(non_neg_integer()) :: non_neg_integer()
  def points_for_enum(1), do: 10
  def points_for_enum(2), do: 25
  def points_for_enum(3), do: 50
  def points_for_enum(_), do: 0

  @doc "Achievement flag: a guild achievement (NexusForever `AchievementFlags.Guild`)."
  @spec guild_flag() :: 4
  def guild_flag, do: 4

  @doc """
  Survey of the type ids in `achievements` (Achievement rows): a list of
  `%{type_id, count, status}` sorted by type id.
  """
  @spec survey([map()]) :: [map()]
  def survey(achievements) do
    achievements
    |> Enum.frequencies_by(& &1.achievementTypeId)
    |> Enum.map(fn {type_id, count} ->
      %{type_id: type_id, count: count, status: status(type_id)}
    end)
    |> Enum.sort_by(& &1.type_id)
  end
end
