defmodule BezgelorData.DungeonLoot do
  @moduledoc """
  The items that belong to each veteran dungeon, by its world, and which of its bosses gives which.

  **The dungeon.** Weapons and armour share one item source for each dungeon (Item2.itemSourceId), as those of
  `BezgelorData.ExpeditionLoot`; shields and accessories (`add`) come from the same players' spreadsheet. The two
  Protogames dungeons have one source between them: there an item belongs to the dungeon whose words are in its name.

  **The boss.** No table names it, so it is read from the item's English name (the client's texts are always extracted in
  English): "Invoker's Goggles" is Blade-Wind the Invoker's. An item whose name has none of the words is the `rest`
  boss's, and a boss whose name fits no item (`any`) gives the whole dungeon's. Recordings of the original game bear out
  the names wherever they show a boss's items; which those are, and what is our choice: docs/design/designed-values.md,
  "Loot".

  A boss is a creature **and** a world: the veteran creatures are others than the normal ones, except in Ultimate
  Protogames, which is only played as a veteran dungeon and whose creatures the server stores as normal ones. So the
  difficulty is not asked for.
  """

  alias BezgelorData.{ExpeditionLoot, Loot, ScaledItems, Store}

  @dungeons %{
    # Stormtalon's Lair
    382 => %{
      source: 90,
      # Stormtalon AMP Power Upgrade
      gold: 49_974,
      add:
        [91_745, 91_754, 91_762, 91_780, 91_781, 91_784, 91_786, 91_787] ++
          [91_793, 91_795, 91_802, 91_826],
      shares: [
        # Blade-Wind the Invoker, Aethros, Overseer Drift-Catcher, Breeze-Binder
        {[33_405], ["Invoker"]},
        {[32_703], ["Windblown"]},
        {[33_362], ["of the Overseer"]},
        {[34_711], ["Breeze-Bound"]}
      ],
      # Stormtalon
      rest: [33_406]
    },
    # Ruins of Kel Voreth
    1336 => %{
      source: 91,
      # Kel Voreth AMP Power Upgrade
      gold: 49_975,
      add:
        [91_743, 91_744, 91_748, 91_755, 91_758, 91_770, 91_789, 91_792] ++
          [91_796, 91_804, 91_818, 91_825, 91_966],
      shares: [
        # Grond the Corpsemaker, Darkwitch Gurka, Slavemaster Drokk
        {[32_535], ["Corpsemaker", "Grond"]},
        {[33_050], ["Darkwitch", "Gurka", "Rotdriver"]},
        {[32_539], ["Slavemaster", "Drokk", "Prisoner", "Captive", "of the Bound"]}
      ],
      # Forgemaster Trogun
      rest: [32_533]
    },
    # Skullcano
    1263 => %{
      source: 92,
      # Skullcano Ability Tier Point Unlock
      gold: 49_976,
      add:
        [91_741, 91_765, 91_768, 91_772, 91_776, 91_800, 91_814, 91_815] ++
          [91_817, 91_821, 91_822],
      shares: [
        # Thunderfoot, Bosun Octog, Quartermaster Gruh'ar, Mordechai Redmoon
        {[24_893], ["Thundering"]},
        {[24_894], ["Scabbo"]},
        {[24_896], ["Quartermaster"]},
        {[24_895], ["Redmoon"]}
      ],
      # Stew-Shaman Tugga: his name and everything of a kitchen
      rest: [24_898]
    },
    # Sanctuary of the Swordmaiden
    1271 => %{
      source: 93,
      # Swordmaiden Ability Tier Point Unlock
      gold: 49_977,
      add:
        [91_740, 91_746, 91_756, 91_757, 91_766, 91_769, 91_771, 91_774] ++
          [91_778, 91_783, 91_794, 91_801, 91_808, 91_809, 91_816, 91_824] ++
          [91_827, 91_937, 91_939, 91_940, 91_942, 91_945, 91_947, 91_965],
      shares: [
        # Deadringer Shallaos, Edgesmith Torian, Lifecaller Khalee, Deathbringer Dareia, Hammerfist Moldjaw
        {[28_599], ["Deadringer"]},
        {[28_986], ["Edgesmith"]},
        {[28_993], ["Life-Caller"]},
        {[28_996], ["Deathbringer"]},
        {[41_220], ["Hammerfist"]},
        # the Lifeweaver Guardian, the Flame-Crazed Demon, the Moldwood Ravager
        {[28_775], ["Life-Weaver"]},
        {[29_255], ["Flaming", "Flame-", "Immolation"]},
        {[29_199], ["Moldwood"]},
        # Ondu Lifeweaver, Moldwood Overlord Skash, Rayna Darkspeaker
        {[28_720], ["Contaminated"]},
        {[28_728], ["Overlord"]},
        {[28_732], ["Darkspeaker"]}
      ],
      # Spiritmother Selene
      rest: [28_736]
    },
    # Protogames Academy
    3173 => %{
      source: 94,
      add: [91_742, 91_763, 91_799, 91_805, 91_810, 91_811, 91_813, 91_820],
      shares: [
        {[71_538], ["Boldbeard"]},
        # Invulnotron and Super-Invulnotron, two fights
        {[71_082, 71_209], ["Invulnotronic"]},
        # Wrathbone: his name and everything somebody has had in the mouth
        {[71_226],
         ["Wrathbone", "Eaten", "Digested", "Blood-Stained", "Gnawed", "Chewed"] ++
           ["Inedible", "Mangled", "Saliva", "Ingested", "Macerated", "Regurgitated"]}
      ],
      # Gromka the Flamewitch, Seek-N-Slaughter, Icebox Mk. 2
      any: [71_319, 71_203, 71_205]
    },
    # Ultimate Protogames
    2980 => %{
      # The server also enters it as "normal".
      veteran_only: true,
      source: 94,
      add: [91_767, 91_788, 91_938, 91_949, 91_951, 91_954],
      shares: [
        # Bev-O-Rage: drinks
        {[61_463],
         ["Quenching", "Sweetened", "Refreshing", "Caffeinated", "Cola", "Carbonated"] ++
           ["Soda", "Original"]},
        # Slimy Feast: slime
        {[61_468],
         ["Sticky", "Gluey", "Phlegmy", "Slimy", "Oozing", "Snotty", "Seeping", "Gooey"] ++
           ["Nauseating", "Viscous", "Muculent"]},
        # Hut-Hut: Protostar and its staff
        {[61_417],
         ["Protostar", "Supervisor", "Manager", "Controller", "Executive", "Accountant"] ++
           ["Tank Implant"]}
      ],
      # The bosses of the event rooms: Elemental Master, the Gatekeeper, the Warden, Mondo's Monstrosity, Bubbles, Ruffles.
      # Not the Incinerator (62902), which drops nothing so far, nor the Grimvoid Brawlers (61822), who come by the dozen.
      any: [63_319, 62_428, 62_324, 62_575, 62_010, 65_794],
      # An event room moves the group on 6 s after its win.
      at_once: [63_319, 62_428, 62_324, 62_575, 62_010, 65_794]
    },
    # Coldblood Citadel. The server does not have this dungeon yet: its creature ids are the client's, never tried.
    3522 => %{
      source: 130,
      # The Hailstone Cuirass and the Obliterator Autocannon have an expedition's source, whose Re-Executioner Autorifle
      # has this one's (`BezgelorData.ExpeditionLoot`).
      add:
        [91_605, 91_737, 91_751, 91_941, 91_944, 91_948, 91_950, 91_952] ++
          [91_953],
      leave_out: [91_935],
      shares: [
        # Darksisters Golag, Katla and Ulfrid
        {[75_472, 75_473, 75_474], ["Golag", "Katla", "Ulfrid", "Iceblood"]},
        # Hailstone Gatecrasher, Kherax the Soulrotten
        {[75_508], ["Hailstone", "Bioradiator", "Arterial"]},
        {[75_509], ["Soulrot"]}
      ],
      # Harizog Coldblood
      rest: [75_459],
      # The sisters are fought together.
      one_fight: [75_472, 75_473, 75_474]
    }
  }

  @bosses for {world, dungeon} <- @dungeons,
              creature <-
                Enum.flat_map(dungeon.shares, &elem(&1, 0)) ++
                  Map.get(dungeon, :rest, []) ++ Map.get(dungeon, :any, []),
              into: %{},
              do: {creature, world}

  @doc "The worlds of the dungeons that have items of their own."
  @spec worlds() :: [pos_integer()]
  def worlds, do: Map.keys(@dungeons)

  @doc "The Creature2 ids of the bosses and minibosses of `world_id` that give its items."
  @spec bosses(term()) :: [pos_integer()]
  def bosses(world_id), do: for({creature, ^world_id} <- @bosses, do: creature)

  @doc "Does `creature_id`, killed in `world_id`, give items of the dungeon's own?"
  @spec boss?(term(), term()) :: boolean()
  def boss?(world_id, creature_id), do: world_id != nil and world_of(creature_id) == world_id

  @doc "The world of the dungeon whose boss `creature_id` is, or nil."
  @spec world_of(term()) :: pos_integer() | nil
  def world_of(creature_id), do: Map.get(@bosses, creature_id)

  @doc "The bosses that are fought together with this one and pay once between them, itself included."
  @spec fight(term(), term()) :: [term()]
  def fight(world_id, creature_id) do
    together = @dungeons |> Map.get(world_id, %{}) |> Map.get(:one_fight, [])
    if creature_id in together, do: together, else: [creature_id]
  end

  @doc "Is the group moved away too soon after this boss's death to pick its items up?"
  @spec at_once?(term(), term()) :: boolean()
  def at_once?(world_id, creature_id),
    do: creature_id in (@dungeons |> Map.get(world_id, %{}) |> Map.get(:at_once, []))

  @doc "The Item2 rows of the dungeon in `world_id`, by id; none for any other world."
  @spec items(term()) :: [map()]
  def items(world_id), do: Map.get(lists(), world_id, %{items: []}).items

  @doc "Those that are `creature_id`'s; none for a creature that is no boss of that dungeon."
  @spec share(term(), term()) :: [map()]
  def share(world_id, creature_id),
    do:
      lists()
      |> Map.get(world_id, %{shares: %{}})
      |> Map.fetch!(:shares)
      |> Map.get(creature_id, [])

  @doc """
  What `creature_id` can give a character (`BezgelorData.Loot.looter/0`): the items of its share they can equip, or when
  there are none those of the whole dungeon. None without a class.
  """
  @spec items_for(term(), term(), Loot.looter()) :: [map()]
  def items_for(world_id, creature_id, looter) do
    if boss?(world_id, creature_id) do
      case usable(share(world_id, creature_id), looter) do
        [] -> usable(items(world_id), looter)
        items -> items
      end
    else
      []
    end
  end

  @doc "The items of the whole dungeon in `world_id` that a character can equip, whichever boss's they are."
  @spec whole_for(term(), Loot.looter()) :: [map()]
  def whole_for(world_id, looter), do: usable(items(world_id), looter)

  @doc "The item a gold medal gives beside the gear: the dungeon's AMP power or ability tier point, or nil."
  @spec gold(term()) :: pos_integer() | nil
  def gold(world_id), do: @dungeons |> Map.get(world_id, %{}) |> Map.get(:gold)

  @doc "Is the dungeon in `world_id` only played as a veteran one, whatever difficulty the server says?"
  @spec veteran_only?(term()) :: boolean()
  def veteran_only?(world_id),
    do: @dungeons |> Map.get(world_id, %{}) |> Map.get(:veteran_only, false)

  defp usable(items, looter), do: Enum.filter(items, &ExpeditionLoot.equips?(&1, looter))

  @doc "Build the lists, which read the whole item table, before a boss dies."
  @spec warm() :: non_neg_integer()
  def warm, do: map_size(lists())

  # Read once, as `BezgelorData.ExpeditionLoot` does.
  defp lists do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        lists = build()

        if Enum.any?(lists, fn {_world, %{items: items}} -> items != [] end),
          do: :persistent_term.put(__MODULE__, lists)

        lists

      lists ->
        lists
    end
  end

  defp build do
    by_source =
      :items |> Store.list_referencing(:item_source_id) |> Enum.group_by(& &1.item_source_id)

    Map.new(@dungeons, fn {world_id, %{source: source, add: add} = dungeon} ->
      added = for id <- add, {:ok, item} <- [Store.get(:items, id)], do: item

      items =
        (Map.get(by_source, source, []) ++ added)
        |> Enum.reject(&(&1.id in Map.get(dungeon, :leave_out, [])))
        |> Enum.filter(&ScaledItems.scalable?/1)
        |> Enum.sort_by(& &1.id)

      # (an item without a boss is the other Protogames dungeon's)
      owned = for item <- items, bosses = owners(dungeon, item), bosses != [], do: {item, bosses}
      all = Enum.map(owned, &elem(&1, 0))
      whole = Map.new(Map.get(dungeon, :any, []), &{&1, all})

      shares =
        for {item, bosses} <- owned, boss <- bosses, reduce: %{} do
          shares -> Map.update(shares, boss, [item], &(&1 ++ [item]))
        end

      {world_id, %{items: all, shares: Map.merge(whole, shares)}}
    end)
  end

  defp owners(%{shares: shares} = dungeon, item) do
    name = name(item)

    Enum.find_value(shares, Map.get(dungeon, :rest, []), fn {bosses, words} ->
      if String.contains?(name, words), do: bosses
    end)
  end

  defp name(item) do
    case BezgelorData.get_text(Map.get(item, :name_text_id) || 0) do
      {:ok, name} -> name
      _ -> ""
    end
  end
end
