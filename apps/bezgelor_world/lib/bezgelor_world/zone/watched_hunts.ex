defmodule BezgelorWorld.Zone.WatchedHunts do
  @moduledoc """
  The hunters of Celestion who watch a hunt: a beast killed near one of them raises the player's standing with the
  Protectors of Celestion (faction 533), the work of "The Protectors of Celestion" (quest 8860, GitHub #1189).

  The client has the hunters (Creature2 "Celestion - Tract N - Watcher <name> - Rep Mechanic"), the spell in three tiers
  ("Eyes of the Forest - Celestion Reputation Reward", Spell4 45914 to 45916) and the rule, in the words of Hunter Chiath:
  "The closer an Aurin hunter is to your fight, the better their story will be, and the more your reputation as a skilled
  hunter will grow!" (text 481571). The spell's effect rows name no amount and nothing says how close is close.

  Designed (docs/design/designed-values.md, "A hunt an Aurin hunter watches"): `tier/1` and that a tier is worth one
  kill's reputation more than the one before it (`Progress.Reputation.kill_settings/0`).
  """

  alias BezgelorCore.Entity
  alias BezgelorData.Store
  alias BezgelorWorld.{Faction, Interaction, Progress}
  alias BezgelorWorld.Progress.Reputation
  alias BezgelorWorld.Zone.{Creatures, PlayerChallenges}

  # Faction2 "Protectors of Celestion".
  @protectors 533
  # Faction2 168 "Creature", which every kind of animal stands under (Dawngrazer, Pumera, Ravenok, ...).
  @beasts 168
  # Every Creature2 whose name has "Watcher ... - Rep Mechanic" (TargetGroup 8253 holds most of them).
  @watchers [47_224] ++
              Enum.to_list(47_229..47_233) ++
              Enum.to_list(47_339..47_345) ++
              Enum.to_list(47_423..47_424) ++
              Enum.to_list(47_426..47_429) ++
              Enum.to_list(47_453..47_456) ++ Enum.to_list(47_468..47_472)

  @doc "The Creature2 ids of the hunters who watch."
  @spec watchers() :: [non_neg_integer()]
  def watchers, do: @watchers

  @doc "The tier of a hunt `distance` metres from the nearest hunter (3 the closest), or nil: nobody saw it."
  @spec tier(number()) :: 1..3 | nil
  def tier(distance) when distance <= 10, do: 3
  def tier(distance) when distance <= 20, do: 2
  def tier(distance) when distance <= 30, do: 1
  def tier(_distance), do: nil

  @doc "`creature` died, credited to `guids`: each of them gets the reputation of a hunt that was watched."
  @spec killed(map(), [non_neg_integer()], Entity.t()) :: :ok
  def killed(state, guids, %Entity{creature_id: creature_id, position: {_, _, _} = at} = creature) do
    with tier when is_integer(tier) <- watched(state, at),
         true <- beast?(creature.faction, 0),
         # (a critter is no prey: it weighs nothing for a Combat challenge either)
         weight when is_number(weight) <-
           PlayerChallenges.kill_weight(creature_id, creature.level) do
      {amount, cap} = Reputation.kill_settings()

      for guid <- guids,
          %{character: %{id: id, faction_id: faction}} <- [state.player_info[guid]],
          Faction.disposition(@protectors, faction) != :hostile,
          do:
            Progress.publish(
              id,
              {:reputation_gain, @protectors, amount * tier, {:kill, creature_id}, [cap: cap]}
            )
    end

    :ok
  end

  def killed(_state, _guids, _creature), do: :ok

  defp watched(state, at) do
    distances =
      for id <- @watchers,
          {position, _yaw} <- Creatures.units_of(state.zone_creatures, id),
          do: Interaction.distance(position, at)

    if distances != [], do: distances |> Enum.min() |> tier()
  end

  defp beast?(@beasts, _depth), do: true

  defp beast?(faction, depth) when is_integer(faction) and faction > 0 and depth < 16 do
    case Store.get_faction2(faction) do
      {:ok, row} -> beast?(Map.get(row, :faction2IdParent), depth + 1)
      :error -> false
    end
  end

  defp beast?(_faction, _depth), do: false
end
