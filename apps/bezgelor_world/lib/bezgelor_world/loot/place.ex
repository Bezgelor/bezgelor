defmodule BezgelorWorld.Loot.Place do
  @moduledoc """
  Where a piece of world gear comes from, for the highest item level it may have (`item_level_caps` in
  `BezgelorWorld.Loot.Config`; docs/design/designed-values.md, "Loot"):

    * `:adventure_boss`, `:dungeon_boss`: a boss the instance names;
    * `:uncapped`: a raid, and an instance entered at a Prime level;
    * `:world`: everything else, in the open world and in instances alike, and what events, challenges and
      discoveries pay.
  """

  alias BezgelorData.Instances
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Loot.Profile

  @type t :: :world | :adventure_boss | :dungeon_boss | :uncapped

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
