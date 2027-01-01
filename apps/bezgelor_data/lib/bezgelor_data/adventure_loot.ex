defmodule BezgelorData.AdventureLoot do
  @moduledoc """
  The gear of the veteran adventures: which items belong to which adventure, and which public events are the stages that
  give them.

  The items are Item2 rows of item level 68 and 70, in unbroken runs of ids, one or two runs for each adventure. Archived drop
  records name 216 of the 299 in their adventure; the other 83 lie in the same runs. Bosses are not recorded with them: nearly
  all came from an invisible unit of the adventure, one of the "reward points" of the patch notes of 16 July 2014, which we
  take for the end of a stage. In Bay of Betrayal creatures and the rival teams are recorded with them too.

  The Hycrest Insurrection has no such items. Which event is a stage is read from each adventure's own events; Bay of Betrayal
  has one, the adventure itself. War of the Wilds has none: its stages are numbers of control points held. docs/design/designed-values.md ("Loot").
  """

  alias BezgelorData.{Loot, Store}

  @war_of_the_wilds 1393
  @siege 1233
  @crimelords 1323
  @malgrave 1181
  @bay_of_betrayal 3176

  # `main`: the public events that end the adventure. `stages`: those won on the way (a group plays one of each line).
  @adventures %{
    # `held`: its stages are no events, but the first time the group holds so many control points (a recording shows a roll
    # at each of the three).
    @war_of_the_wilds => %{
      items: [60_831..60_900, 80_111..80_136],
      main: [158],
      stages: [],
      held: [3, 7, 11]
    },
    # The rounds, one event for each division that can attack and each side.
    @siege => %{
      items: [60_901..60_940, 80_087..80_110],
      main: [173, 174],
      stages: Enum.to_list(57..76)
    },
    # The six rounds (criminals, then war, vengeance or alliance), and the finale.
    @crimelords => %{
      items: [60_941..60_970, 80_080..80_086],
      main: [146],
      stages:
        [111, 112, 113, 114, 310, 315, 317] ++
          Enum.to_list(281..286) ++
          Enum.to_list(288..296) ++
          [298, 299, 300, 301, 302, 338, 339, 340, 350] ++
          [367, 368, 369]
    },
    # The five destinations.
    @malgrave => %{
      items: [60_971..61_005, 80_072..80_079],
      main: [53],
      stages:
        [48, 101, 102, 103] ++
          [33, 36, 38, 51] ++
          [34, 35, 37, 55] ++
          [50, 77, 82, 104] ++
          [40, 41, 54, 79]
    },
    # `veteran_only`: the client has no normal version of it. `fights`: its fights are recorded with the items; Calidor's are
    # the adventure's end.
    @bay_of_betrayal => %{
      items: [74_142..74_187, 80_059..80_071],
      main: [673],
      stages: [],
      veteran_only: true,
      fights: true,
      last_boss: 67_701
    }
  }

  # Item2FamilyId
  @armour 1
  @weapon 2

  @doc "The worlds of the adventures that have items of their own."
  @spec worlds() :: [pos_integer()]
  def worlds, do: Map.keys(@adventures)

  @doc "The Item2 rows of the adventure in `world_id`, by id; none for any other world."
  @spec items(term()) :: [map()]
  def items(world_id), do: Map.get(lists(), world_id, [])

  @doc """
  Those a character can equip (`BezgelorData.Loot.looter/0`: a class, or a class and a faction). None without a class, and
  none of a kind of weapon or armour whose classes are not known.
  """
  @spec items_for(term(), Loot.looter()) :: [map()]
  def items_for(world_id, looter), do: world_id |> items() |> Enum.filter(&equips?(&1, looter))

  @doc "Is winning the public event `event_id` winning a stage of the adventure in `world_id`?"
  @spec stage?(term(), term()) :: boolean()
  def stage?(world_id, event_id) do
    event_id in stages(world_id)
  end

  @doc "The public events of the adventure's stages; none for War of the Wilds (`held/1`)."
  @spec stages(term()) :: [pos_integer()]
  def stages(world_id) do
    case @adventures[world_id] do
      %{held: _} -> []
      %{stages: [], main: main} -> main
      %{stages: stages} -> stages
      nil -> []
    end
  end

  @doc "The numbers of control points whose holding, the first time, is a stage of the adventure; none for most."
  @spec held(term()) :: [pos_integer()]
  def held(world_id), do: @adventures |> Map.get(world_id, %{}) |> Map.get(:held, [])

  @doc "Is the public event `event_id` the adventure itself, whose end earns the medal?"
  @spec main?(term(), term()) :: boolean()
  def main?(world_id, event_id),
    do: event_id in (@adventures |> Map.get(world_id, %{main: []}) |> Map.fetch!(:main))

  @doc "Is the adventure in `world_id` only played as a veteran one, whatever difficulty the server says?"
  @spec veteran_only?(term()) :: boolean()
  def veteran_only?(world_id),
    do: @adventures |> Map.get(world_id, %{}) |> Map.get(:veteran_only, false)

  @doc "Do the fights of the adventure give its items when `creature_id` dies, instead of none at all?"
  @spec from_fight?(term(), term()) :: boolean()
  def from_fight?(world_id, creature_id) do
    adventure = Map.get(@adventures, world_id, %{})
    Map.get(adventure, :fights, false) and creature_id != adventure.last_boss
  end

  # An Item2 row does not say which classes can use it: its category's proficiency does.
  defp equips?(_item, nil), do: false
  defp equips?(item, {class, _faction}), do: equips?(item, class)
  defp equips?(%{class_required: required}, class) when required not in [0, class], do: false

  defp equips?(%{family_id: family, category_id: category}, class)
       when family in [@armour, @weapon] do
    case Loot.category_proficiency(family, category) do
      nil -> false
      prof -> Loot.usable_by?(%{prof: prof}, class)
    end
  end

  # Shields and accessories are for every class.
  defp equips?(_item, _class), do: true

  # Read once: nothing is kept while it is empty (not loaded yet, or no client tables).
  defp lists do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        lists = Map.new(@adventures, fn {world_id, %{items: runs}} -> {world_id, rows(runs)} end)

        if Enum.any?(lists, fn {_world, items} -> items != [] end),
          do: :persistent_term.put(__MODULE__, lists)

        lists

      lists ->
        lists
    end
  end

  defp rows(runs),
    do: for(run <- runs, id <- run, {:ok, item} <- [Store.get(:items, id)], do: item)
end
