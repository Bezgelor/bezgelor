defmodule BezgelorWorld.LiveEvents.ScriptPlugsTest do
  @moduledoc """
  The plugs a zone's script lays (`{:plug, row}`, `{:unplug, socket_id}`; `BezgelorWorld.Zone.LiveEventPlugs`): who is
  sent them, in an open world and in an instance. The script that uses them is `BezgelorWorld.Scripts.ModelSkyplot`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.LiveEvents.Plugs
  alias BezgelorWorld.Zone.LiveEventPlugs

  @near {16.0, 0.0, 16.0}
  @far {9_000.0, 0.0, 9_000.0}
  @row %{socket_id: 2422, plug_id: 3478, flags: 63, area: {0.0, 0.0, 32.0, 32.0}}

  defp zone(instance, position),
    do: %{
      zone_id: 970_001,
      instance_id: instance,
      player_info: %{7 => %{connection: connection(), character: %{}}},
      entities: %{7 => %{position: position, health: 1}}
    }

  defp at(state, position), do: put_in(state.entities[7].position, position)

  defp sent do
    for {op, data} <- collect_packets(50),
        op in [:server_entity_create, :server_entity_destroy],
        do: {op, data}
  end

  defp up(row), do: Plugs.change([], [row])
  defp down(row), do: Plugs.change([row], [])

  for instance <- [1, 800_001] do
    test "instance #{instance}: only who is near is sent a script's plug, and who holds it is told when it goes" do
      state = zone(unquote(instance), @far) |> LiveEventPlugs.put(@row)
      assert sent() == []

      # Far off nothing goes either.
      LiveEventPlugs.take(state, @row.socket_id)
      assert sent() == []

      state = state |> at(@near) |> LiveEventPlugs.sync()
      assert sent() == up(@row)
      state = LiveEventPlugs.sync(state)
      assert sent() == []

      next = %{@row | plug_id: 3479}
      state = state |> at(@far) |> LiveEventPlugs.put(next)
      assert sent() == down(@row) ++ up(next)

      state = LiveEventPlugs.take(state, @row.socket_id)
      assert sent() == down(next)
      LiveEventPlugs.sync(state)
      assert sent() == []
    end

    test "instance #{instance}: who comes in is sent the plug that lies there then" do
      state = zone(unquote(instance), @near)

      laid =
        Map.put(
          LiveEventPlugs.put(%{state | player_info: %{}}, @row),
          :player_info,
          state.player_info
        )

      assert sent() == []
      state = LiveEventPlugs.entered(laid, 7)
      assert sent() == up(@row)
      LiveEventPlugs.sync(state)
      assert sent() == []
    end
  end
end
