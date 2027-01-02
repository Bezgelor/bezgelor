defmodule BezgelorWorld.Loot.DecorFinds do
  @moduledoc """
  Rolls the housing decor and the FABkits of `BezgelorData.DecorSources`: from a kill, the end of an adventure, a
  dungeon, a raid or an expedition, a challenge and a battleground or arena. Pure (`rand` is a 0-arity function
  giving [0, 1)).

  **A kill** gives decor in the proportion it was recorded in: `ratio` pieces of decor for each piece of gear. The
  chance is that ratio times the gear a kill of the creature's loot tier gives on average here, so the realm's gear
  multiplier moves both. Every creature has the open world's list; a boss has its own besides. The FABkits of a home's
  plugs are recorded the same way and rolled after the decor, each list with a ratio of its own.

  `decor` in `Loot.Config` (`scale/0`) scales the chance of all of them; at 0 none gives decor. Content, challenges and
  matches do not follow the gear multiplier, as the gear that content pays does not. An expedition's supplies are its
  bag, not loose decor, and follow neither.

  **The end of content** gives one with the end chest's ratio as its chance: the chest held one piece of gear for
  each of the ratio's.

  **A challenge** gives one of the items recorded for it, each as likely. A housing plug's challenge with no recorded
  items gives one of those recorded for a home plot's chest.

  **A match** gives one with a chance of our own, and a FABkit with the same chance times the FABkits recorded for each
  decor of its bags.

  **An expedition** gives the Expedition Supplies of its medal: Basic for none and bronze, Improved for silver,
  Premier for gold. Only the group finder's expeditions do: a housing expedition has a reward bag of its own.

  docs/design/designed-values.md, "Housing decor sources" and "Housing plug and remodel sources".
  """

  alias BezgelorData.{DecorSources, Store}
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Loot.{Config, Profile}
  alias BezgelorWorld.Matching.Data, as: Finder

  @supplies %{0 => 55_396, 1 => 55_396, 2 => 55_397, 3 => 55_398}

  @doc "How much decor there is, times the recorded rates (`decor` in `Loot.Config`; 0: none)."
  @spec scale() :: number()
  def scale, do: scale(Config.get())

  @doc "The same of settings already read."
  @spec scale(map()) :: number()
  def scale(config), do: Map.get(config, :decor, 1.0)

  @doc """
  The decor and the FABkits of a kill, as the roller's drops: `tier` is the loot tier's rates, `multiplier` the
  realm's for gear and `scale` that of these alone.
  """
  @spec kill(Profile.t(), map(), number(), number(), (-> float())) :: [map()]
  def kill(%Profile{} = profile, tier, multiplier, scale, rand) do
    gear = scale * expected_gear(tier, multiplier)

    for {source, %{ratio: ratio, items: items}} <- [
          decor: DecorSources.world(),
          decor: DecorSources.boss(profile.creature_id),
          fabkit: DecorSources.kit_world(),
          fabkit: DecorSources.kit_creature(profile.creature_id)
        ],
        item_id = one(items, ratio * gear, rand),
        item_id != nil,
        do: %{kind: :item, item_id: item_id, count: 1, quality: quality(item_id), source: source}
  end

  @doc "The pieces of gear a kill of a loot tier gives on average, at a realm's multiplier (0: none)."
  @spec expected_gear(map(), number()) :: float()
  def expected_gear(_tier, multiplier) when multiplier <= 0, do: 0.0

  def expected_gear(tier, multiplier) do
    rolled = tier |> Map.get(:gear, []) |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    Map.get(tier, :gear_rolls, 0) * min(rolled * multiplier, 1.0) +
      Map.get(tier, :gear_guaranteed, 0)
  end

  @doc "The reward actions of the end chest of the content public event `event_id` ends."
  @spec event(non_neg_integer(), (-> float()), number()) :: [tuple()]
  def event(event_id, rand, scale \\ scale()) do
    case DecorSources.event(event_id) do
      nil -> []
      %{ratio: ratio, items: items} -> items |> one(ratio * scale, rand) |> action()
    end
  end

  @doc "The reward actions of a finished expedition: its medal's Expedition Supplies."
  @spec expedition(atom() | nil, non_neg_integer(), non_neg_integer()) :: [tuple()]
  def expedition(:expedition, world_id, medal) do
    if Enum.any?(Finder.maps(), &(&1.world_id == world_id)),
      do: action(Map.fetch!(@supplies, min(medal, 3))),
      else: []
  end

  def expedition(_kind, _world_id, _medal), do: []

  @doc "The reward actions of challenge `id` completed with `tiers` tiers."
  @spec challenge(non_neg_integer(), non_neg_integer(), (-> float()), number()) :: [tuple()]
  def challenge(id, tiers, rand, scale \\ scale()) do
    case DecorSources.challenge(id) do
      %{tier: tier, items: items} when tiers >= tier ->
        any(items, scale, rand)

      nil when tiers > 0 ->
        if plug?(id), do: any(DecorSources.home_challenge_items(), scale, rand), else: []

      _ ->
        []
    end
  end

  @doc """
  `challenge/4` for one medal of a run that pays each medal when it is reached: once in the run, with the medal that
  gives it. `first?`: is it the run's first medal?
  """
  @spec challenge_medal(non_neg_integer(), pos_integer(), boolean(), (-> float())) :: [tuple()]
  def challenge_medal(id, tier, first?, rand) do
    if first? or match?(%{tier: ^tier}, DecorSources.challenge(id)),
      do: challenge(id, tier, rand),
      else: []
  end

  @doc "The reward actions of a finished battleground or arena match."
  @spec match((-> float()), number()) :: [tuple()]
  def match(rand \\ &:rand.uniform/0, scale \\ scale()) do
    for %{chance: chance, items: items} <- [DecorSources.matches(), DecorSources.kit_matches()],
        reward <- items |> one(chance * scale, rand) |> action(),
        do: reward
  end

  defp plug?(id), do: match?(%{plug: plug} when is_integer(plug), Challenge.info(id))

  # One item, each as likely: always at the recorded rate (no draw for it), less often below it.
  defp any([], _scale, _rand), do: []

  defp any(items, scale, rand) do
    if scale >= 1 or (scale > 0 and rand.() < scale),
      do: items |> Enum.map(&{&1, 1}) |> weighted(rand) |> action(),
      else: []
  end

  defp action(nil), do: []
  defp action(item_id), do: [{:item, item_id, 1}]

  # One item by weight, with a chance; nil for none.
  defp one([], _chance, _rand), do: nil

  defp one(items, chance, rand),
    do: if(chance > 0 and rand.() < chance, do: weighted(items, rand))

  defp weighted(items, rand) do
    point = rand.() * (items |> Enum.map(&elem(&1, 1)) |> Enum.sum())

    Enum.reduce_while(items, 0, fn {item_id, weight}, passed ->
      if point < passed + weight, do: {:halt, {:item, item_id}}, else: {:cont, passed + weight}
    end)
    |> case do
      {:item, item_id} -> item_id
      _ -> items |> List.last() |> elem(0)
    end
  end

  defp quality(item_id) do
    case Store.get(:items, item_id) do
      {:ok, item} -> item.quality_id
      :error -> 1
    end
  end
end
