defmodule BezgelorWorld.Script.SnapTrapTest do
  @moduledoc """
  GitHub #1527 (player report 1861): the Snap Trap (Creature2 31507) of Cursewood in Celestion held a player who stood
  up to 2 m beside it. It now springs under the player's feet and puts the player onto it (`Zone.Hazards`, `pulls`).
  The trap is the captured one nearest to the report; no foe stands within 40 m of it.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 240_000

  @trap 31_507
  @trap_at {1396.495, -900.6854, -1993.012}
  @spell 46_537
  @stun 0
  @health 1_000

  setup do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 994_000 + System.unique_integer([:positive]),
        load_timeout: 120_000
      )

    conn = connection()
    {walker, walker_full} = enter_at(zone, conn, 6.0, 9_401)
    [%{entity: %{guid: trap}}] = creatures_of(zone, @trap, @trap_at, 2.0)
    BezgelorWorld.CreatureViewers.add(trap, conn)
    {:ok, zone: zone, walker: walker, walker_full: walker_full}
  end

  # The player that enters, and the full bar of its own that the zone set on entry (`Instance.enter` recalculates the
  # maximum from its properties and fills it; `@health` is only what the entry asks for).
  defp enter_at(zone, conn, distance, id) do
    guid =
      enter(zone, conn,
        id: id,
        position: beside(distance),
        character: [faction_id: 167, level: 10],
        health: @health,
        luck: false
      )

    {guid, full_bar(zone, guid)}
  end

  defp full_bar(zone, guid) do
    entity = entity(zone, guid)

    assert entity.health == entity.max_health,
           "entered at #{entity.health} of #{entity.max_health}"

    assert entity.max_health > 0, "entered with no maximum health"
    entity.max_health
  end

  defp beside(distance) do
    {x, y, z} = @trap_at
    {x, y, z + distance}
  end

  defp walk_to(zone, guid, distance),
    do: Instance.player_moved(zone, guid, beside(distance), {0.0, 0.0, 0.0})

  defp entity(zone, guid), do: zone |> Instance.get_entity(guid) |> elem(1)

  defp from_trap(zone, guid) do
    {x, _, z} = entity(zone, guid).position
    {tx, _, tz} = @trap_at
    :math.sqrt((x - tx) ** 2 + (z - tz) ** 2)
  end

  defp held?({world, instance}, guid) do
    auras =
      :sys.get_state(Instance.via_tuple(world, instance), 30_000).player_info[guid][:auras] || %{}

    Enum.any?(auras, fn {_, aura} -> Map.get(aura, :cc_state) == @stun end)
  end

  test "the trap springs under a player's feet, puts them onto it and holds them there; nobody else is touched",
       %{zone: zone, walker: walker, walker_full: walker_full} do
    # (both bars are read as each player enters, before either of them moves)
    {other, other_full} = enter_at(zone, connection(), 4.0, 9_402)

    # Where it used to spring.
    walk_to(zone, walker, 2.2)
    _ = collect_packets_for(1_500)
    refute held?(zone, walker), "it springs from 2.2 m"
    assert_in_delta from_trap(zone, walker), 2.2, 0.01

    # On something 2 m above the trap.
    {x, y, z} = @trap_at
    Instance.player_moved(zone, walker, {x, y + 2.0, z}, {0.0, 0.0, 0.0})
    _ = collect_packets_for(1_500)
    refute held?(zone, walker), "it springs at who stands 2 m above it"
    assert_in_delta elem(entity(zone, walker).position, 1), y + 2.0, 0.01

    walk_to(zone, walker, 1.2)
    await_spell_start(@spell, 3_000)
    assert eventually(fn -> held?(zone, walker) end, 1_000), "not held"
    assert from_trap(zone, walker) < 0.05, "held beside the trap"

    # The player's own client is moved there too (`BezgelorProtocol.Teleport.carried/3`).
    assert_receive {:connection_message, {:server_carried, {x, _, z}, _opts}}, 1_000
    {tx, _, tz} = @trap_at
    assert_in_delta x, tx, 0.05
    assert_in_delta z, tz, 0.05

    # (the lowest the health gets while it is held: it comes back by itself afterwards)
    lowest =
      lowest_while_held(zone, walker, walker_full, System.monotonic_time(:millisecond) + 10_000)

    refute held?(zone, walker), "still held after 10 s"

    assert lowest in div(walker_full * 60, 100)..div(walker_full * 95, 100),
           "#{walker_full} -> #{lowest}"

    refute held?(zone, other)
    assert entity(zone, other).health == other_full
    assert_in_delta from_trap(zone, other), 4.0, 0.01
    assert script_errors(zone) == []
  end

  defp lowest_while_held(zone, guid, lowest, deadline) do
    lowest = min(lowest, entity(zone, guid).health)

    if held?(zone, guid) and System.monotonic_time(:millisecond) < deadline do
      _ = collect_packets_for(100)
      lowest_while_held(zone, guid, lowest, deadline)
    else
      lowest
    end
  end
end
