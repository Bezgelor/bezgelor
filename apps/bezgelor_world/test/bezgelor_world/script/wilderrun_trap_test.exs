defmodule BezgelorWorld.Script.WilderrunTrapTest do
  @moduledoc """
  GitHub #1912 (player report 2493): the Wilderrun Trap (Creature2 49808) of Giant's Wall did nothing to a player who
  walked into it. It now casts the client's spell of its name (47818) at a player who comes within 2 m
  (`Zone.Hazards`): held for 10 s (CCState 12, Disable), and about a third of the maximum health in all (ours,
  `spell_effect_overrides.json`). The trap is the captured one the report was made at.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Test.SpellPacketDecode

  @moduletag timeout: 120_000

  @trap 49_808
  @trap_at {1505.544, -784.5911, -2564.724}
  @spell 47_818
  @disabled 12
  @health 1_000

  setup do
    zone = start_zone(world_id: 22, instance_id: 998_000 + System.unique_integer([:positive]))
    conn = connection()
    walker = enter_at(zone, conn, 6.0, 9_101)
    [%{entity: %{guid: trap}}] = creatures_of(zone, @trap, @trap_at, 2.0)
    BezgelorWorld.CreatureViewers.add(trap, conn)
    {:ok, zone: zone, walker: walker}
  end

  defp enter_at(zone, conn, distance, id) do
    enter(zone, conn,
      id: id,
      position: beside(distance),
      character: [faction_id: 166, level: 34],
      health: @health,
      luck: false
    )
  end

  defp beside(distance) do
    {x, y, z} = @trap_at
    {x, y, z + distance}
  end

  defp walk_to(zone, guid, distance),
    do: Instance.player_moved(zone, guid, beside(distance), {0.0, 0.0, 0.0})

  defp health(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity.health
  end

  defp held?({world, instance}, guid) do
    auras = :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid][:auras] || %{}
    Enum.any?(auras, fn {_, aura} -> Map.get(aura, :cc_state) == @disabled end)
  end

  test "the trap holds a player who steps on it for its 10 s and takes about a third of the health, and nobody else's",
       %{zone: zone, walker: walker} do
    other = enter_at(zone, connection(), 4.0, 9_102)

    walk_to(zone, walker, 2.5)
    _ = collect_packets_for(1_000)
    refute held?(zone, walker), "it springs from more than 2 m"

    walk_to(zone, walker, 0.5)
    await_spell_start(@spell, 3_000)
    assert eventually(fn -> held?(zone, walker) end, 1_000), "not held"

    # (the lowest the health gets while it is held: it comes back by itself afterwards)
    lowest =
      lowest_while_held(zone, walker, @health, System.monotonic_time(:millisecond) + 15_000)

    refute held?(zone, walker), "still held after 15 s"
    assert lowest in div(@health * 60, 100)..div(@health * 80, 100), "#{@health} -> #{lowest}"

    refute held?(zone, other)
    assert health(zone, other) == @health
    assert script_errors(zone) == []
  end

  test "who stays on the trap is not caught again, who comes back to it is", ctx do
    %{zone: zone, walker: walker} = ctx
    walk_to(zone, walker, 0.5)
    await_spell_start(@spell, 3_000)

    # (it springs every 20 s)
    assert springs(24_000) == 0
    refute held?(zone, walker)

    walk_to(zone, walker, 4.0)
    assert springs(1_000) == 0
    walk_to(zone, walker, 0.5)
    await_spell_start(@spell, 3_000)
    assert eventually(fn -> held?(zone, walker) end, 1_000), "not held"
    assert script_errors(zone) == []
  end

  # How often the trap springs within `ms`.
  defp springs(ms) do
    Enum.count(collect_packets_for(ms), fn {opcode, data} ->
      opcode == :server_spell_start and SpellPacketDecode.start(data).spell4_id == @spell
    end)
  end

  defp lowest_while_held(zone, guid, lowest, deadline) do
    lowest = min(lowest, health(zone, guid))

    if held?(zone, guid) and System.monotonic_time(:millisecond) < deadline do
      _ = collect_packets_for(100)
      lowest_while_held(zone, guid, lowest, deadline)
    else
      lowest
    end
  end
end
