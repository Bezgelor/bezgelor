defmodule BezgelorWorld.Zone.HousingVendor do
  @moduledoc """
  The renown vendors of a residence's zone instance (`BezgelorWorld.Housing.RenownVendor`):
  both factions' are spawned when the residence loads, and each is limited to the players of
  its faction (`state.faction_limited`, `BezgelorWorld.Zone.VisibilityGates.faction_hidden/2`).
  The decor vendor (`BezgelorWorld.Housing.DecorVendor`) stands beside them, for everyone.

  Logs `[Housing]`; telemetry `[:bezgelor, :housing, :renown_vendor]` (`action: :spawn`).
  """

  alias BezgelorWorld.Housing.{DecorVendor, RenownVendor}
  alias BezgelorWorld.Zone.Creatures

  require Logger

  @doc "Spawn the platform's vendors into a residence zone (`state.housing` set)."
  @spec spawn(map()) :: map()
  def spawn(%{housing: %{}} = state),
    do: Enum.reduce(RenownVendor.spawn_defs() ++ [{nil, DecorVendor.spawn_def()}], state, &spawn_vendor/2)

  def spawn(state), do: state

  defp spawn_vendor({player_faction, spawn_def}, state) do
    case Creatures.spawn_dynamic(state.zone_creatures, spawn_def) do
      {{:ok, guid}, cs} ->
        # Never aggro or be attacked: the flag the combat code honours.
        cs =
          Creatures.update(cs, guid, fn c ->
            Map.update(c, :script_flags, %{passive: true}, &Map.put(&1, :passive, true))
          end)

        :telemetry.execute([:bezgelor, :housing, :renown_vendor], %{count: 1}, %{
          action: :spawn,
          creature_id: spawn_def.creature_id
        })

        # (nil: every faction sees it)
        limited = Map.get(state, :faction_limited, %{})
        limited = if player_faction, do: Map.put(limited, guid, player_faction), else: limited
        state |> Map.put(:zone_creatures, cs) |> Map.put(:faction_limited, limited)

      {{:error, reason}, cs} ->
        Logger.warning(
          "[Housing] vendor #{spawn_def.creature_id} not spawned: #{inspect(reason)}"
        )

        %{state | zone_creatures: cs}
    end
  end
end
