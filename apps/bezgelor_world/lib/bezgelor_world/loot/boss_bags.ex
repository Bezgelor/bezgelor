defmodule BezgelorWorld.Loot.BossBags do
  @moduledoc """
  The loot bags of the world bosses. Everybody of the appropriate level who took part in a boss's kill gets the bag of
  that boss (Item2 85082 to 85093, "Open to receive an assortment of loot for defeating ..."), and the bosses drop
  nothing themselves (`Scripts.WorldBoss`), as the patch notes of 2014-05-21, 2015-10-15 and 2015-10-21 say.

  `@bosses`, `@shares` and the chances below are the whole of what a bag gives. No client table names the contents: the
  kinds are those the archived Jabbithole pages of the bosses record, the counts and chances are designed
  (docs/design/designed-values.md, "World boss bags").

  The appropriate level is the event's own `minPlayerLevel`: 50 for Scorchwing, Gargantua, Renhakul and Sulak, 47 for the
  others (that the notes mean this level is our reading). Below it the medal's own reward stays.

  A bag is rolled when it is opened, for the opener: gear of the opener's level that their class can use.
  Sulak the Xenophage has no bag in the client: his contents come straight as the reward.
  """

  alias BezgelorCore.ChallengeBags
  alias BezgelorData.{DecorSources, Loot, Store}
  alias BezgelorWorld.Loot.{DecorFinds, Place}

  # The top level of the gear pool, and of the players.
  @top 50

  # Public event => the boss's bag (nil: none in the client), the creature whose own list its better gear comes from, the
  # one recorded with pieces above the open world's item level (`Loot.Place.recorded/1`) and their share of its Superb
  # ones, and `{chance, items}` it gives besides, one of the items.
  @bosses %{
    169 => %{bag: 85_082},
    150 => %{bag: 85_083},
    177 => %{bag: 85_084},
    # Recipe: Honeywheat-Glazed Buzzbing (recorded), Recipe: Sauteed Buzzbing (patch notes of 2014-07-31)
    372 => %{bag: 85_085, besides: {0.1, [18_776, 18_787]}},
    491 => %{bag: 85_086},
    590 => %{bag: 85_087},
    593 => %{bag: 85_088},
    847 => %{bag: 85_089},
    586 => %{bag: 85_090},
    870 => %{bag: 85_091},
    # Scorchwing's Hatchling; and 39 of the 47 Superb pieces her page records are of item level 68 or 78
    855 => %{bag: 85_092, besides: {0.02, [53_810]}, recorded: {53_918, 0.83}},
    852 => %{bag: 85_093, own_list: 56_829},
    641 => %{bag: nil}
  }

  @bags for {event_id, %{bag: bag}} <- @bosses, bag != nil, into: %{}, do: {bag, event_id}

  # Item quality => its share of the one piece of gear: Good, Excellent, Superb. Gargantua's are those recorded.
  @shares [{3, 0.52}, {4, 0.36}, {5, 0.12}]
  @own_list_shares [{3, 0.21}, {4, 0.57}, {5, 0.22}]

  # 1 or 2 Superb rune fragments and 2 or 3 signs, any of the seven.
  @runes {:runecrafting, 78_101, 1..2, 2..3, 78_089..78_095}

  @decor_chance 0.1

  @type opener :: %{class: integer(), faction_id: integer() | nil, level: pos_integer()}

  @doc "The public events with a bag, or its contents, for everybody who took part."
  @spec events() :: [pos_integer()]
  def events, do: Map.keys(@bosses)

  @doc "The bag of a world boss's public event, or nil."
  @spec bag(non_neg_integer()) :: pos_integer() | nil
  def bag(event_id), do: get_in(@bosses, [event_id, :bag])

  @doc "The public event whose boss's bag `item_id` is, or nil."
  @spec event_of(non_neg_integer()) :: pos_integer() | nil
  def event_of(item_id), do: Map.get(@bags, item_id)

  @doc "The shares of the qualities of the bag's piece of gear, `[{quality, share}]`."
  @spec shares(non_neg_integer()) :: [{pos_integer(), float()}]
  def shares(event_id), do: if(own_list(event_id), do: @own_list_shares, else: @shares)

  @doc """
  What `opener` gets for taking part in the kill of the event's boss, as reward actions (`PlayerQuests.reward/2`): the
  bag, or the contents where the client has none. nil when the event has no bag or the opener is below its level: then
  the medal's own item is paid (`PublicEvent.Rewards.loot/6`).
  """
  @spec reward(non_neg_integer(), opener(), (-> float())) :: [tuple()] | nil
  def reward(event_id, %{level: level} = opener, rand) do
    case Map.get(@bosses, event_id) do
      nil ->
        nil

      %{bag: bag} ->
        cond do
          level < min_level(event_id) -> nil
          bag -> [{:item, bag, 1}]
          true -> for {id, count} <- roll(event_id, opener, rand), do: {:item, id, count}
        end
    end
  end

  @doc "The lowest level the event's bag is given at (PublicEvent `minPlayerLevel`)."
  @spec min_level(non_neg_integer()) :: non_neg_integer()
  def min_level(event_id) do
    case Store.get(:public_events, event_id) do
      {:ok, %{minPlayerLevel: level}} when is_integer(level) -> level
      _ -> @top
    end
  end

  @doc """
  One bag's contents for `opener`, `[{item_id, count}]`: a piece of gear, runes, and by chance a piece of decor and what
  the boss has besides. `rand` returns a float in [0, 1).
  """
  @spec roll(non_neg_integer(), opener(), (-> float())) :: [{pos_integer(), pos_integer()}]
  def roll(event_id, opener, rand) do
    gear = event_id |> shares() |> weighted(rand) |> gear(@bosses[event_id], opener, rand)

    gear ++
      ChallengeBags.roll(@runes, rand) ++
      decor(rand) ++ besides(@bosses[event_id][:besides], rand)
  end

  defp own_list(event_id), do: get_in(@bosses, [event_id, :own_list])

  # A piece of the boss's own list in that quality, by how often each was recorded; else one of those of a higher item
  # level the boss is recorded with, by their share; else one of the open world's, of the opener's level and of the
  # lowest item level that quality has there.
  defp gear(quality, boss, %{level: level} = opener, rand) do
    looter = looter(opener)
    level = min(level, @top)

    own =
      for i <- Loot.boss_items(boss[:own_list]),
          i.q == quality,
          i.rl <= level,
          Loot.usable_by?(i, looter),
          do: {i.id, i.n}

    with [] <- own,
         [] <- recorded(boss[:recorded], quality, level, looter, rand),
         [] <- world(quality, level, looter) do
      []
    else
      pieces -> [{weighted(pieces, rand), 1}]
    end
  end

  defp recorded(nil, _quality, _level, _looter, _rand), do: []

  defp recorded({creature_id, share}, quality, level, looter, rand) do
    pieces =
      for id <- Place.recorded(creature_id),
          %{q: ^quality} = i <- [Loot.gear_item(id)],
          i.rl <= level,
          Loot.usable_by?(i, looter),
          do: {id, 1}

    if pieces != [] and rand.() < share, do: pieces, else: []
  end

  defp world(quality, level, looter) do
    item_level = level + 2 * (quality - 3)

    for i <- Loot.gear(quality, level, level),
        i.pl == item_level,
        Loot.usable_by?(i, looter),
        do: {i.id, 1}
  end

  defp looter(%{class: class, faction_id: faction}) when is_integer(faction), do: {class, faction}
  defp looter(%{class: class}), do: class

  # The open world's decor; `decor` in `Loot.Config` scales it as it does everywhere.
  defp decor(rand) do
    with %{items: [_ | _] = items} <- DecorSources.world(),
         true <- rand.() < @decor_chance * DecorFinds.scale(),
         do: [{weighted(items, rand), 1}],
         else: (_ -> [])
  end

  defp besides(nil, _rand), do: []

  defp besides({chance, items}, rand),
    do: if(rand.() < chance, do: [{weighted(Enum.map(items, &{&1, 1}), rand), 1}], else: [])

  defp weighted(entries, rand) do
    point = rand.() * (entries |> Enum.map(&elem(&1, 1)) |> Enum.sum())

    {found, _} =
      Enum.reduce_while(entries, {nil, point}, fn {what, weight}, {_, left} ->
        if left < weight, do: {:halt, {what, 0}}, else: {:cont, {what, left - weight}}
      end)

    found || entries |> List.last() |> elem(0)
  end
end
