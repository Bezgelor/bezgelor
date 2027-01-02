defmodule BezgelorWorld.Zone.BoardTrail do
  @moduledoc """
  A hoverboard's flame trail: pure decisions on a rider's info; the instance
  casts and removes the aura. The board's speed is Mount Sprint's
  (`Zone.Mounts`), whatever the trail does.

  The client's board sprints are 56621 (in combat, costs Endurance) and 80531
  (free); the trail model is on 56621 and on Hoverboard Sprint Visual 82298,
  which 80531 casts by a proc. Neither sprint is cast here: both would change
  what the board's speed or Endurance is (they share Mount Sprint's stack
  group). 82298 has a cosmetic effect only, so the server casts it itself:

    * while the rider moves, and the client would be sprinting: Sprint mode out
      of combat, or the sprint key held (the client sends it in Run mode and in
      combat);
    * it lasts while prerequisite 9185 holds (type 87, "is moving").

  Designed: a change of position is moving, `stop_ms/0` without one is stopped.
  Evidence: docs/research/2026-10-13-sprint-and-dash.md.

  An aura with the same condition on a player on foot (Falling Jetpack 44242, which takes the falling damage of the way
  down from a watchtower) lasts by the same rule: `stepped/2` and `on_foot/3`.
  """

  alias BezgelorWorld.Zone.Mobility

  @trail 82_298
  @stop_ms 500
  # Prerequisite 9185: "is moving", and nothing else.
  @is_moving 9185

  @doc "Hoverboard Sprint Visual."
  def trail_spell, do: @trail

  @doc "No movement for this long and the rider has stopped."
  def stop_ms, do: @stop_ms

  @doc "Would the client be sprinting, for a rider in or out of combat?"
  def wanted?(info, in_combat?) do
    case Mobility.mobility(info) do
      %{board_key: _} -> true
      %{mode: mode} -> mode == Mobility.sprint() and not in_combat?
    end
  end

  @doc "Is the trail on?"
  def trailing?(info), do: info |> Map.get(:auras, %{}) |> Map.values() |> Enum.any?(&(&1.spell4_id == @trail))

  @doc "The rider changed position at `now`."
  def moved(info, now), do: Map.merge(info, %{board_moving?: true, board_moved_at: now})

  @doc "The rider's info, marked as stopped if it has not moved for `stop_ms/0`."
  def settle(%{board_moving?: true, board_moved_at: at} = info, now) when now - at >= @stop_ms,
    do: %{info | board_moving?: false}

  def settle(info, _now), do: info

  @doc "A player changed position at `now`, on a board or not."
  def stepped(info, now), do: Map.put(info, :moved_at, now)

  @doc """
  The unit an aura's persistence conditions are asked of, with `:moving?` for a player off a board who has an aura that
  lasts while its holder moves. Nobody else's unit changes: prerequisite 87 stays unread on foot where other spells ask it.
  """
  def on_foot(%{moving?: moving?} = unit, _info, _now) when is_boolean(moving?), do: unit

  def on_foot(unit, info, now) do
    if info |> Map.get(:auras, %{}) |> Map.values() |> Enum.any?(&(@is_moving in Map.get(&1, :persistence, []))),
      do: Map.put(unit, :moving?, now - Map.get(info, :moved_at, now - @stop_ms) < @stop_ms),
      else: unit
  end

  @doc "Off the board: its movement and sprint key are forgotten."
  def clear(info) do
    info = Map.drop(info, [:board_moving?, :board_moved_at])

    case info do
      %{mobility: %{board_key: _} = mobility} -> %{info | mobility: Map.delete(mobility, :board_key)}
      _ -> info
    end
  end
end
