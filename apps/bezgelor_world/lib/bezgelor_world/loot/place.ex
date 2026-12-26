defmodule BezgelorWorld.Loot.Place do
  @moduledoc """
  Where a piece of world gear comes from, for the highest item level it may have (`item_level_caps` in
  `BezgelorWorld.Loot.Config`; docs/design/designed-values.md, "Loot"):

    * `:adventure_boss`, `:dungeon_boss`: a boss the instance names;
    * `:uncapped`: a raid, and an instance entered at a Prime level;
    * `:world`: everything else, in the open world and in instances alike, and what events, challenges and
      discoveries pay.

  Four kinds of ordinary creatures of The Defile and Blighthaven are recorded with single pieces above that (`recorded/1`).
  """

  alias BezgelorData.Instances
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Loot.Profile

  @type t :: :world | :adventure_boss | :dungeon_boss | :uncapped

  # Creature2 id -> the pieces of item level 68 and 78 (each carries an imbuement) that Jabbithole's archived page of the
  # creature records among its drops. The Defile: Apprentice Researcher, Collegium Researcher, Collegium Analyst.
  # Blighthaven: Nursery Defender.
  @recorded for {creatures, items} <- [
                  {[54_840, 54_841], [41_078, 41_207, 50_490]},
                  {[54_842, 54_843, 63_530], [41_082, 41_201, 41_205]},
                  {[54_844, 54_845], [41_080, 41_086, 41_201, 41_205, 41_207]},
                  {[51_950, 52_257], [41_069]}
                ],
                creature <- creatures,
                into: %{},
                do: {creature, items}

  @doc "The pieces of the gear pool a creature gives whatever their item level, because it is recorded with them."
  @spec recorded(non_neg_integer() | nil) :: [non_neg_integer()]
  def recorded(creature_id), do: Map.get(@recorded, creature_id, [])

  @doc "The place of a kill in `world_id`, whose `instance` (`zone_data.instance`, or nil) knows its Prime level."
  @spec of_kill(non_neg_integer() | nil, map() | nil, Profile.t()) :: t()
  def of_kill(world_id, instance, %Profile{} = profile) do
    with :world <- of_reward(world_id, instance),
         doc when is_map(doc) <- Instances.for_world(world_id),
         true <- boss?(doc, profile) do
      boss_of(Rules.kind(world_id))
    else
      :uncapped -> :uncapped
      _ -> :world
    end
  end

  @doc "The place of what an event or a challenge pays in `world_id`."
  @spec of_reward(non_neg_integer() | nil, map() | nil) :: :world | :uncapped
  def of_reward(world_id, instance) do
    if Rules.kind(world_id) == :raid or (Map.get(instance || %{}, :prime_level) || 0) > 0, do: :uncapped, else: :world
  end

  @doc "The place of a creature known by its id alone (the portal's drop tables): that of the instance that names it as a boss."
  @spec of_creature(Profile.t()) :: t()
  def of_creature(%Profile{creature_id: id}) do
    Enum.find_value(Instances.all(), :world, fn doc ->
      if MapSet.member?(bosses(doc), id) do
        case Instances.kind(doc) do
          :raid -> :uncapped
          kind -> boss_of(kind)
        end
      end
    end)
  end

  @doc "The Creature2 ids an instance names as bosses: its encounters', and its spawns with the role."
  @spec bosses(map()) :: MapSet.t(non_neg_integer())
  def bosses(doc) do
    named =
      for %{"role" => role, "creature_id" => c} <- doc["spawns"] || [],
          role in ["boss", "miniboss"],
          id <- if(is_map(c), do: Map.values(c), else: [c]),
          is_integer(id),
          do: id

    doc |> Instances.encounter_creatures() |> Map.keys() |> Enum.concat(named) |> MapSet.new()
  end

  # (an instance that names none: its group Primes, as for the loot tier)
  defp boss?(doc, profile) do
    bosses = bosses(doc)
    if bosses == MapSet.new(), do: profile.tier == :group_boss, else: MapSet.member?(bosses, profile.creature_id)
  end

  defp boss_of(:adventure), do: :adventure_boss
  defp boss_of(:dungeon), do: :dungeon_boss
  defp boss_of(_kind), do: :world
end
