defmodule BezgelorWorld.Zone.WarplotServices do
  @moduledoc """
  The units of a warparty's own warplot that no plug brings: the way out, the warparty's bank and the warplot vendor,
  in the room players arrive in. Spawned when the warplot loads (`Zone.HousingHooks`).

  The client's tables name them: Creature2 54023 "Return Portal" ("Warplot - Sky Map - Return To Portal"), 45400
  "Warparty Bank" ("Warplot Build Map Warparty Bank") and 56121 "Warplot Vendor" ("Boss Tokens & Repair"). They have no
  spawn in the captured data, so where they stand is designed (docs/design/designed-values.md, "Warplots"): the portal
  behind the arrival point, the other two on its left and right.

  The Return Portal has no spell of its own to be used with. The Exit Teleporter of the houses (6153), invisible, stands
  in it and is what the player uses (`Zone.HousingExit`).

  Logs `[Warplot]`.
  """

  alias BezgelorWorld.Housing.Exit
  alias BezgelorWorld.Zone.{Creatures, HousingExit}

  require Logger

  @bank 45_400
  @vendor 56_121
  @portal 54_023

  # Behind the arrival point (250.9, 335.3), which looks along +x; the bank on its right, the vendor on its left, both
  # facing it. The heights are the arrival room's floor there.
  @exit_position {242.0, -910.4, 335.3}
  @units [
    {@portal, @exit_position, -:math.pi() / 2},
    {@bank, {250.9, -910.45, 345.0}, 0.0},
    {@vendor, {250.9, -910.45, 325.0}, :math.pi()}
  ]

  @doc "The creatures it spawns, `{creature_id, position, yaw}`."
  def units, do: @units

  @doc "Spawn the services into a warplot's zone (`state.housing` set)."
  @spec spawn(map()) :: map()
  def spawn(%{housing: %{}} = state) do
    @units
    |> Enum.reduce(state, &spawn_unit/2)
    |> HousingExit.spawn(exit_spawn_def())
  end

  def spawn(state), do: state

  # The houses' pad with its display, at the portal.
  defp exit_spawn_def do
    {x, y, z} = @exit_position

    spawn_def(Exit.creature_id(), {x, y, z}, 0.0)
    |> Map.merge(%{display_info: Exit.display_info(), housing: %{kind: :exit_teleporter}})
  end

  defp spawn_unit({creature_id, position, yaw}, state) do
    case Creatures.spawn_dynamic(state.zone_creatures, spawn_def(creature_id, position, yaw)) do
      {{:ok, guid}, cs} ->
        # Never aggro or be attacked: the flag the combat code honours.
        cs =
          Creatures.update(cs, guid, fn c ->
            Map.update(c, :script_flags, %{passive: true}, &Map.put(&1, :passive, true))
          end)

        %{state | zone_creatures: cs}

      {{:error, reason}, cs} ->
        Logger.warning("[Warplot] unit #{creature_id} not spawned: #{inspect(reason)}")
        %{state | zone_creatures: cs}
    end
  end

  defp spawn_def(creature_id, {x, y, z}, yaw) do
    %{
      entity_type: 0,
      creature_id: creature_id,
      position: [x, y, z],
      rotation: {yaw, 0.0, 0.0},
      area_id: 0,
      display_info: 0,
      outfit_info: 0,
      faction1: 0,
      faction2: 0,
      respawn_time_ms: 0,
      designed: true,
      housing: %{kind: :warplot_service}
    }
  end
end
