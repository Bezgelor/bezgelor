defmodule BezgelorWorld.Loot.Place do
  @moduledoc """
  Where a piece of world gear comes from, for the highest item level it may have (`item_level_caps` in
  `BezgelorWorld.Loot.Config`; docs/design/designed-values.md, "Loot"):

    * `:adventure_boss`, `:dungeon_boss`: a boss the instance names, or another fight it names (`fights/1`);
    * `:uncapped`: a raid, and an instance entered at a Prime level;
    * `:world`: everything else, in the open world and in instances alike, and what events, challenges and
      discoveries pay.

  Three kinds of ordinary creatures of The Defile and Blighthaven, Scorchwing, and creatures of veteran instances are
  recorded with single pieces above that (`recorded/1`).
  """

  alias BezgelorData.{AdventureLoot, Instances, Loot}
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Loot.Profile

  @type t :: :world | :adventure_boss | :dungeon_boss | :uncapped

  # Creature2 id -> the pieces of item level 68 and 78 (each carries an imbuement) that Jabbithole's archived page of the
  # creature records among its drops. The Defile: Collegium Researcher, Collegium Analyst. Blighthaven: Nursery Defender.
  # (The Defile's Apprentice Researcher has three such records too, all purple; a Minion's tier never rolls purple.)
  # Scorchwing (53918) is a world boss without a list of its own.
  @recorded for {creatures, items} <- [
                  {[54_842, 54_843, 63_530], [41_082, 41_201, 41_205]},
                  {[54_844, 54_845], [41_080, 41_086, 41_201, 41_205, 41_207]},
                  {[51_950, 52_257], [41_069]},
                  {[53_918],
                   [41_072, 41_085, 41_097, 41_099, 41_105, 41_107, 41_112, 41_198, 41_200, 41_205, 41_206, 41_207]}
                ],
                creature <- creatures,
                into: %{},
                do: {creature, items}

  @doc "The pieces of the gear pool a creature gives whatever their item level, because it is recorded with them."
  @spec recorded(non_neg_integer() | nil) :: [non_neg_integer()]
  def recorded(creature_id), do: Map.get(@recorded, creature_id) || Loot.veteran_pieces(creature_id)

  @doc "The place of a kill in `world_id`, whose `instance` (`zone_data.instance`, or nil) knows its Prime level."
  @spec of_kill(non_neg_integer() | nil, map() | nil, Profile.t()) :: t()
  def of_kill(world_id, instance, %Profile{} = profile) do
    with :world <- of_reward(world_id, instance),
         doc when is_map(doc) <- Instances.for_world(world_id),
         true <- fight?(doc, profile) do
      boss_of(Rules.kind(world_id))
    else
      :uncapped -> :uncapped
      _ -> :world
    end
  end

  @doc """
  The veteran adventure in `world_id` that has items of its own (`BezgelorData.AdventureLoot`), as its world; nil on normal
  difficulty and everywhere else.
  """
  @spec veteran_adventure(term(), map() | nil) :: pos_integer() | nil
  def veteran_adventure(world_id, instance) do
    veteran? = Rules.difficulty_name(Map.get(instance || %{}, :difficulty)) == :veteran
    if (veteran? or AdventureLoot.veteran_only?(world_id)) and AdventureLoot.items(world_id) != [], do: world_id
  end

  @doc "`veteran_adventure/2` for a creature that is one of its bosses or other fights; nil for its ordinary creatures."
  @spec adventure_fight(term(), map() | nil, Profile.t()) :: pos_integer() | nil
  def adventure_fight(world_id, instance, %Profile{} = profile) do
    with world when world != nil <- veteran_adventure(world_id, instance),
         doc when is_map(doc) <- Instances.for_world(world_id),
         true <- fight?(doc, profile) do
      world
    else
      _ -> nil
    end
  end

  @doc "The place of what an event or a challenge pays in `world_id`."
  @spec of_reward(non_neg_integer() | nil, map() | nil) :: :world | :uncapped
  def of_reward(world_id, instance) do
    if Rules.kind(world_id) == :raid or (Map.get(instance || %{}, :prime_level) || 0) > 0, do: :uncapped, else: :world
  end

  @doc """
  The place of a creature known by its id alone (the portal's drop tables): that of the instance that names it as a
  boss, and `:uncapped` for everything a raid's document lists.
  """
  @spec of_creature(Profile.t()) :: t()
  def of_creature(%Profile{creature_id: id} = profile) do
    Enum.find_value(Instances.all(), :world, fn doc ->
      case Instances.kind(doc) do
        :raid -> if MapSet.member?(listed(doc), id), do: :uncapped
        kind -> if MapSet.member?(fights(doc), id) and fight?(doc, profile), do: boss_of(kind)
      end
    end)
  end

  @doc "The Creature2 ids an instance names as bosses: its encounters', and its spawns with the role."
  @spec bosses(map()) :: MapSet.t(non_neg_integer())
  def bosses(doc) do
    doc
    |> Instances.encounter_creatures()
    |> Map.keys()
    |> Enum.concat(ids(doc["spawns"], ["boss", "miniboss"]))
    |> MapSet.new()
  end

  # The bosses, and the fights the document names besides its placed spawns (Bay of Betrayal: the two rival teams and the
  # minibosses its script brings out). For the item level only: the tier of their loot stays `bosses/1`'s.
  defp fights(doc),
    do: doc |> bosses() |> MapSet.union(MapSet.new(ids(doc["units"], ["rival"]) ++ ids(doc["trash"], ["miniboss"])))

  # A creature for one player is no boss, even where an encounter ends with its kill (Ultimate Protogames' Grimvoid
  # Brawler, 61822, three in each of thirty waves). An instance that names no boss: its group Primes, as for the loot tier.
  defp fight?(_doc, %Profile{group: :solo}), do: false

  defp fight?(doc, profile) do
    fights = fights(doc)
    if fights == MapSet.new(), do: profile.tier == :group_boss, else: MapSet.member?(fights, profile.creature_id)
  end

  defp listed(doc) do
    every = for key <- ~w(spawns units trash), id <- ids(doc[key], :any), do: id
    MapSet.union(bosses(doc), MapSet.new(every))
  end

  # The Creature2 ids (both difficulties) of a document's list, of the entries with one of `roles`.
  defp ids(entries, roles) do
    for %{"creature_id" => c} = entry <- entries || [],
        roles == :any or entry["role"] in roles,
        id <- if(is_map(c), do: Map.values(c), else: [c]),
        is_integer(id),
        do: id
  end

  defp boss_of(:adventure), do: :adventure_boss
  defp boss_of(:dungeon), do: :dungeon_boss
  defp boss_of(_kind), do: :world
end
