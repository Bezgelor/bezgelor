defmodule BezgelorWorld.Scripts.AnchorsAway do
  @moduledoc """
  "DEMOLITION: Anchors Away" (PathMission 679, Exile Soldiers, Algoroc; GitHub #1338): "Disable the Dominion transport's
  ground anchors. Then sit back and watch the show." The three anchors (Creature2 13095, 34668 and 34669) counted, and
  the Chua Transport Ship (13094) stayed where it was.

  The client has its way up: Spline2 3264 (world 51, used by nothing else) starts beside the ship at the ship's own
  height and goes 38 m straight up. When a player's last anchor is off, a ship of their own takes the place of the
  captured one in their view and climbs that height, then it is gone. The captured ship stays for everybody else, and
  the player finds it there again on the next visit, as nothing in its Creature2 row makes it go after the mission.

  **Designed** (docs/design/designed-values.md, "Anchors Away's ship"): that only the player sees it go, its speed, and
  that it is gone at the top. What retail's script did there (the path's last node carries an event) is not known.
  """
  use BezgelorWorld.Script, map: [51]

  alias BezgelorWorld.Script.Context

  @mission 679
  @anchors [13_095, 34_668, 34_669]
  @ship 13_094
  # How far from an anchor its ship is, at most (21 m, captured).
  @near 60.0

  # Spline2 3264, from its first node to its last.
  @climb 38.0
  # Metres a second. The nodes' times are the path's length, so they say nothing.
  @speed 4.0
  @climb_ms round(@climb / @speed * 1000)
  # The point the ship looks at, 10 m ahead of it: a little up, which also puts it in the flying movement mode
  # (`{:pose, ...}`), so the client does not hold it to the ground.
  @nose_up 0.5

  @doc "How far up the ship goes (m) and in what time (ms)."
  def climb, do: {@climb, @climb_ms}

  # (the use has counted before this hears of it)
  @impl true
  def on_activate(%{guid: player}, %{creature_id: anchor, position: at}, kind, ctx)
      when anchor in @anchors and kind != :scan do
    with true <- Context.path_mission_completed?(ctx, player, @mission),
         %{guid: ship} = captured <- ship(ctx, at),
         false <- Context.hidden_from?(ctx, player, ship) do
      take_off(player, captured)
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:away, player}, _data, _ctx), do: gone(player)
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, _ctx), do: gone(player)
  def on_remove_from_map(_entity, _ctx), do: :ok

  defp ship(ctx, at) do
    ctx |> Context.creatures_in_range(at, @near) |> Enum.find(&(&1.creature_id == @ship))
  end

  defp take_off(player, %{guid: ship, position: {x, y, z} = at} = captured) do
    {yaw, _, _} = Map.get(captured, :rotation) || {0.0, 0.0, 0.0}
    tag = {:away, player}
    up = {x, y + @climb, z}

    [
      {:spawn, @ship, at, tag: tag, only_for: player, yaw: yaw, keep_height: true},
      {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true, stationary: true}},
      {:hide_from, player, ship},
      {:pose, {:spawned, tag}, [{0, at, ahead(at, yaw)}, {@climb_ms, up, ahead(up, yaw)}],
       :still},
      {:timer, tag, @climb_ms}
    ]
  end

  # Forward is -Z at yaw 0.
  defp ahead({x, y, z}, yaw),
    do: {x - 10.0 * :math.sin(yaw), y + @nose_up, z - 10.0 * :math.cos(yaw)}

  defp gone(player), do: [{:despawn, {:alive, {:spawned, {:away, player}}}}]
end
