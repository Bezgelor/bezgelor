defmodule BezgelorWorld.SnowfadeTeslaWiresTest do
  @moduledoc """
  The two coils of Snowfade Grounds (GitHub #2465): lightning goes over every 6 s while a player is near, as in a recording of
  the live game (`BezgelorWorld.Scripts.SnowfadeTeslaWires`).
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.SnowfadeTeslaWires
  alias BezgelorWorld.Zone.Instance

  @wire 21_049
  # The unit that is drawn as the lightning.
  @arc 48_231
  @near {5241.0, -970.84, -112.0}
  @second_wire {5241.504, -967.0518, -120.3321}
  @away {4900.0, -960.0, -300.0}

  test "the lightning goes while somebody is near, for all of them at one rhythm, and stops with the last" do
    assert Registry.lookup(:creature, @wire) == [{SnowfadeTeslaWires, nil}]

    zone =
      start_zone(
        world_id: 51,
        instance_id: 870_000 + System.unique_integer([:positive]),
        scripts: [{:creature, [@wire], SnowfadeTeslaWires, nil}],
        load_timeout: 240_000
      )

    assert arcs(zone) == []

    [first, second] =
      for id <- [76_001, 76_002], do: enter(zone, connection(), id: id, position: @near)

    assert eventually(fn -> length(arcs(zone)) == 1 end, 3_000)
    hold_timers(zone, script(zone, "SnowfadeTeslaWires").id, 0)

    # From the second wire, the size of the way to the first, and nothing a player could take as a target.
    assert [%{spawn_def: %{scale: 0.43, display_info: 29_351}, entity: %{position: at}}] =
             arcs(zone)

    assert at == @second_wire

    # It goes out, and comes again as long as one of them is there. (`trigger/4` stands for the seconds.)
    timer(zone, :out)
    assert arcs(zone) == []

    move(zone, first, @away)
    timer(zone, :strike)
    assert length(arcs(zone)) == 1
    timer(zone, :out)

    move(zone, second, @away)
    timer(zone, :strike)
    assert arcs(zone) == []

    move(zone, first, @near)
    assert eventually(fn -> length(arcs(zone)) == 1 end, 3_000)
    assert script_errors(zone) == []
  end

  # (The range is looked at with the creature tick.)
  defp move(zone, guid, at) do
    Instance.player_moved(zone, guid, at, nil)
    assert eventually(fn -> guid in in_range(zone) == (at == @near) end, 3_000)
  end

  defp in_range(zone) do
    [in_range] =
      for {{:creature, _, SnowfadeTeslaWires}, i} <- state(zone).scripts.instances, do: i.in_range

    in_range
  end

  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

  defp timer(zone, name), do: trigger(zone, "SnowfadeTeslaWires", :on_timer, [name, nil])

  defp arcs(zone), do: creatures_of(zone, @arc, @second_wire, 10.0)
end
