defmodule BezgelorWorld.LevelKit do
  @moduledoc """
  What a character needs to play at a level it was given instead of reached by play (a bot's assigned level,
  `BezgelorBots.Roster`): a plain set of gear, abilities with their tiers and AMPs, and a place to start.

    * `gear/2`: for each slot the best piece of quality Average or Good (2, 3) the class can use, with a required
      level at most 3 below the level (6 when there is none). Armour and the weapon are of the open world's gear
      pool (`BezgelorData.Loot.gear/3`), the shield and the three support pieces of the client's items with an
      item source, which that pool leaves out.
    * `build/3`: the abilities the class learns first, one for each open slot of the action bar; the level's tier
      points spread over them from the first slot on, a tier at a time; the level's AMP power, Assault first, then
      Assault/Support, Utility and Support. `BezgelorWorld.Ability.Loadout` checks it as it checks a player's.
    * `place/3`: a transmat point (TaxiNode type 2) of the character's side whose recommended levels include the
      level. At level 50 the start the game gives a new level 50 character, its capital.

  The tables are the client's; which of their rows are taken is our choice (docs/design/designed-values.md, "A bot
  given a level").
  """

  alias BezgelorCore.Zone
  alias BezgelorData.{Abilities, Amps, Loot, Store}
  alias BezgelorDb.{ActionSets, Inventory}
  alias BezgelorProtocol.{AbilityPackets, EquippedSlot, Teleport}
  alias BezgelorWorld.Ability.{Loadout, Persistence}
  alias BezgelorWorld.{Imbuements, TeleportShortcuts}

  require Logger

  @qualities [2, 3]
  # Required levels looked at below the level: the first window that has a piece.
  @windows [3, 6]
  # Item2Type: shield, weapon attachment, support system, implant.
  @support_types [53, 298, 299, 301]

  # Abilities go on slots 0 to 7; 8 is the gadget's, 9 the path's.
  @ability_slots 0..7
  # EldanAugmentationCategory: Assault, Assault/Support, Utility, Support. Not the two for PvP.
  @amp_categories [3, 4, 1, 2]

  # TaxiNode: type 2 is a transmat point; taxiNodeFactionEnum 0 is for both sides; the points in the capitals have
  # content tier 1.
  @transmat 2
  @both_sides 0
  @side %{167 => 1, 166 => 2}
  @capital_tier 1
  @max_level 50
  # CharacterCreationStart of a new character of level 50.
  @level50_start 5

  @type piece :: %{
          item_id: pos_integer(),
          slot: non_neg_integer(),
          power_level: non_neg_integer(),
          required_level: pos_integer()
        }

  @doc "The gear of a class at a level, by EquippedItem slot."
  @spec gear(pos_integer(), pos_integer()) :: [piece()]
  def gear(class, level) do
    for {_slot, pieces} <- Enum.sort(Enum.group_by(candidates(class, level), & &1.slot)),
        piece = best(pieces, level),
        piece != nil,
        do: Map.take(piece, [:item_id, :slot, :power_level, :required_level])
  end

  defp candidates(class, level) do
    lowest = level - Enum.max(@windows)

    pool =
      for quality <- @qualities,
          item <- Loot.gear(quality, max(lowest, 1), level),
          Loot.usable_by?(item, class),
          slot = slot(item.id),
          slot != nil,
          do: %{
            item_id: item.id,
            slot: slot,
            quality: quality,
            power_level: item.pl,
            required_level: item.rl
          }

    support = Enum.filter(support_pieces(), &(&1.required_level in max(lowest, 1)..level//1))

    # (A piece with an imbuement would bring that quest with it.)
    Enum.filter(pool ++ support, &(Imbuements.steps(&1.item_id) == []))
  end

  # The highest item level of the first window that has any, then the better quality, then the lowest id.
  defp best(pieces, level) do
    Enum.find_value(@windows, fn window ->
      pieces
      |> Enum.filter(&(&1.required_level >= level - window))
      |> Enum.max_by(&{&1.power_level, &1.quality, -&1.item_id}, fn -> nil end)
    end)
  end

  defp support_pieces, do: TeleportShortcuts.built_once(:level_kit_support, [], &build_support/0)

  defp build_support do
    for item <- Store.list(:items),
        item.type_id in @support_types,
        item.quality_id in @qualities,
        (item.required_level || 0) > 0,
        (Map.get(item, :item_source_id) || 0) > 0,
        item.class_required == 0 and item.race_required == 0 and item.faction_required == 0,
        slot = slot(item.id),
        slot != nil,
        do: %{
          item_id: item.id,
          slot: slot,
          quality: item.quality_id,
          power_level: item.power_level || 0,
          required_level: item.required_level
        }
  end

  defp slot(item_id) do
    case EquippedSlot.from_item_slot(Store.get_item_slot(item_id) || 0) do
      {:ok, slot} -> slot
      :error -> nil
    end
  end

  @doc """
  The ability state `saved` (`BezgelorDb.ActionSets`) with the first action set made for a class at a level. What it
  was given beside the level (AMP power, tier points) is kept and spent too.
  """
  @spec build(ActionSets.state(), pos_integer(), pos_integer()) ::
          {:ok, ActionSets.state()} | {:error, atom()}
  def build(saved, class, level) do
    known = AbilityPackets.class_abilities(%{class: class, level: level}, [])
    bar = bar(class, level, known)

    ctx = %{
      level: level,
      class: class,
      known: known,
      alive?: true,
      in_combat?: false,
      now: DateTime.utc_now()
    }

    request = %{
      spec: 0,
      actions: bar,
      tiers:
        bar
        |> tiers(level, Abilities.tier_points(level) + saved.bonus_tier_points)
        |> Map.to_list(),
      amps: amps(class, Abilities.amp_power(level, saved.bonus_power))
    }

    with {:ok, state, _changes} <-
           Loadout.apply_request(%{saved | active: 0, sets: %{}}, ctx, request),
         do: {:ok, state}
  end

  # The class's own abilities in the order it learns them (Store.get_class_spell_levels/1), without those an AMP gives.
  defp bar(class, level, known) do
    open = Enum.count(@ability_slots, &Abilities.slot_unlocked?(&1, level))

    learned =
      for row <- Store.get_class_spell_levels(class),
          row.characterLevel <= level,
          base = AbilityPackets.spell4_base(row.spell4Id),
          base in known,
          do: base

    learned |> Enum.uniq() |> Enum.take(open)
  end

  # A tier for each ability in turn, from the first, for as long as the points last.
  defp tiers(bar, level, points), do: spread(bar, level, points, %{})

  defp spread(bar, level, points, tiers) do
    {left, raised} =
      Enum.reduce(bar, {points, tiers}, fn base, {left, tiers} ->
        next = Map.get(tiers, base, 1) + 1
        cost = Abilities.tier_cost(base, next)

        if next <= Abilities.max_tier(base) and Abilities.tier_level(next) <= level and
             cost <= left,
           do: {left - cost, Map.put(tiers, base, next)},
           else: {left, tiers}
      end)

    if raised == tiers, do: tiers, else: spread(bar, level, left, raised)
  end

  # The class's own AMPs that need no unlock item, a category at a time and its outermost open ring first.
  defp amps(class, power) do
    class
    |> Amps.catalog()
    |> Enum.filter(
      &(&1.classId == class and &1.item2IdUnlock == 0 and &1.powerCost > 0 and
          &1.eldanAugmentationCategoryId in @amp_categories)
    )
    |> Enum.sort_by(
      &{Enum.find_index(@amp_categories, fn c -> c == &1.eldanAugmentationCategoryId end),
       -&1.categoryTier, &1.id}
    )
    |> take_amps(power, [])
  end

  # The first that can be taken now, until none can: each may open the next (its series, its category's tier).
  defp take_amps(catalog, power, taken) do
    case Enum.find(catalog, &amp_open?(&1, power, taken)) do
      nil ->
        Enum.reverse(taken)

      amp ->
        catalog |> List.delete(amp) |> take_amps(power - amp.powerCost, [amp.id | taken])
    end
  end

  defp amp_open?(amp, power, taken) do
    amp.powerCost <= power and
      (amp.eldanAugmentationIdRequired == 0 or amp.eldanAugmentationIdRequired in taken) and
      (amp.categoryTier == 0 or
         Amps.highest_tier_unlocked(taken, amp.eldanAugmentationCategoryId) > amp.categoryTier)
  end

  @doc """
  Where a character of a side and level starts: one of `places/2` at random, so that many made at once do not all
  stand at one point; its capital at level 50; nil when no place is meant for the level (it stays where it is).
  """
  @spec place(non_neg_integer(), non_neg_integer(), pos_integer()) :: Teleport.location() | nil
  def place(faction, race, level) when level >= @max_level,
    do: Zone.starting_location(@level50_start, faction, race)

  def place(faction, _race, level) do
    case places(faction, level) do
      [] -> nil
      places -> Enum.random(places)
    end
  end

  @doc "The transmat points of a side for a level; those in its capital only when no zone has one."
  @spec places(non_neg_integer(), pos_integer()) :: [Teleport.location()]
  def places(faction, level) do
    nodes =
      for node <- Store.list(:taxi_nodes),
          node.taxiNodeTypeEnum == @transmat,
          node.taxiNodeFactionEnum in [@both_sides, @side[faction]],
          level in node.recommendedMinLevel..node.recommendedMaxLevel//1,
          do: node

    nodes =
      case Enum.reject(nodes, &(&1.contentTier == @capital_tier)) do
        [] -> nodes
        in_zones -> in_zones
      end

    for node <- nodes, {:ok, place} <- [Teleport.world_location(node.worldLocation2Id)], do: place
  end

  @doc """
  Dress an offline character for `level` and set up its first action set. A worn piece of the same or a higher item
  level stays; a lower one is replaced and gone.
  """
  @spec give(map(), pos_integer()) :: :ok | {:error, term()}
  def give(%{id: id, class: class} = character, level) do
    with {:ok, _pieces} <- dress(id, gear(class, level)),
         {:ok, saved} <- Persistence.fetch(%{character | level: level}),
         {:ok, state} <- build(saved, class, level),
         :ok <- Persistence.save(id, state) do
      Logger.info("[LevelKit] character #{id}: gear and abilities for level #{level}")
      :ok
    else
      {:error, reason} ->
        Logger.warning(
          "[LevelKit] character #{character.id} not ready for level #{level}: #{inspect(reason)}"
        )

        {:error, reason}
    end
  end

  defp dress(character_id, kit) do
    worn =
      Map.new(Inventory.get_items(character_id, :equipped), &{&1.slot, item_level(&1)})

    better = Enum.filter(kit, &(Map.get(worn, &1.slot, -1) < &1.power_level))
    Inventory.replace_worn(character_id, Enum.map(better, &{&1.slot, &1.item_id}))
  end

  defp item_level(%{item_level: level}) when is_integer(level), do: level

  defp item_level(%{item_id: item_id}) do
    case Store.get(:items, item_id) do
      {:ok, item} -> Map.get(item, :power_level) || 0
      :error -> 0
    end
  end
end
