defmodule BezgelorWorld.Script.WilderrunTrapTest do
  @moduledoc """
  GitHub #1912 (player report 2493): the Wilderrun Trap (Creature2 49808) of Giant's Wall did nothing to a player who
  walked into it. It now casts the client's spell of its name (47818) at a player who comes within 2.4 m
  (`Zone.Hazards`: its model's 1 m hit radius at modelScale 1.4, plus the player's own): held for 3.5 s (CCState 12,
  Disable) and taking about a third of the maximum health in all (ours, `spell_effect_overrides.json`: the client's row
  holds 10 s and takes 11 % a second). The trap is the captured one the report was made at. It is a plant drawn as an
  attached effect, so the unit has no pose of its own and never sends one.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Test.SpellPacketDecode

  @moduletag timeout: 120_000

  @trap 49_808
  @trap_at {1505.544, -784.5911, -2564.724}
  @spell 47_818
  @disabled 12
  @hold_ms 3_500
  @hold_effects [112_429, 112_430, 161_791, 161_989]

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
      # (a placeholder: `Instance.enter` recomputes a player's full health from its properties)
      health: 1_000,
      luck: false
    )
  end

  defp beside(distance) do
    {x, y, z} = @trap_at
    {x, y, z + distance}
  end

  defp walk_to(zone, guid, distance),
    do: Instance.player_moved(zone, guid, beside(distance), {0.0, 0.0, 0.0})

  defp entity(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity
  end

  defp health(zone, guid), do: entity(zone, guid).health

  defp held?({world, instance}, guid) do
    auras = :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid][:auras] || %{}
    Enum.any?(auras, fn {_, aura} -> Map.get(aura, :cc_state) == @disabled end)
  end

  test "the trap holds a player who steps on it for its 3.5 s and takes about a third of the health, and nobody else's",
       %{zone: zone, walker: walker} do
    other = enter_at(zone, connection(), 4.0, 9_102)

    # (the entry's 1000 is a placeholder: the zone works each player's health out from its properties)
    walker_full = entity(zone, walker)
    other_full = entity(zone, other)
    assert walker_full.health == walker_full.max_health and walker_full.max_health > 0
    assert other_full.health == other_full.max_health and other_full.max_health > 0

    walk_to(zone, walker, 2.5)
    _ = collect_packets_for(1_000)
    refute held?(zone, walker), "it springs from more than 2.4 m"

    walk_to(zone, walker, 0.5)
    await_spell_start(@spell, 3_000)
    assert eventually(fn -> held?(zone, walker) end, 1_000), "not held"

    # (the hold and the lowest the health gets: it comes back by itself afterwards)
    start = System.monotonic_time(:millisecond)
    {samples, released} = sample_hold(zone, walker, start, 6_000)
    lowest = samples |> Enum.map(&elem(&1, 1)) |> Enum.min()
    share = Float.round(lowest * 100 / walker_full.max_health, 1)

    observed =
      "#{walker_full.max_health} -> #{lowest} (#{share} % left), held #{inspect(released)} ms"

    assert [{_, _, true} | _] = samples, "not held"
    assert Enum.any?(samples, fn {ms, _, held?} -> ms >= 3_000 and held? end), "let go before 3 s"
    assert released, "still held after 6 s: #{observed}"
    assert released <= 5_000, "held too long: #{observed}"

    assert lowest in div(walker_full.max_health * 60, 100)..div(walker_full.max_health * 72, 100),
           observed

    IO.puts("Wilderrun Trap: #{observed}")

    # (ours: the client's rows hold 10 s; the hold is Kel Voreth's 3.5 s, `spell_effect_overrides.json`)
    for id <- @hold_effects do
      row = Enum.find(BezgelorData.Store.get_spell4_effects(@spell), &(&1.id == id))
      assert row.durationTime == @hold_ms, "effect #{id} holds for #{row.durationTime} ms"
    end

    # (the client's own 11 % a second, over the shorter hold; our override only changes the time)
    damage_row = Enum.find(BezgelorData.Store.get_spell4_effects(@spell), &(&1.id == 161_791))
    assert_in_delta damage_row.parameterValue00, 0.11, 0.001

    refute held?(zone, other)
    assert health(zone, other) == other_full.health
    assert script_errors(zone) == []
  end

  test "who stays on the trap is not caught again, who comes back to it is", ctx do
    %{zone: zone, walker: walker} = ctx
    walk_to(zone, walker, 0.5)
    await_spell_start(@spell, 3_000)

    # (it is ready again 25 s after it sprang, and it leaves alone whom it caught)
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

  # The hold and the health of `guid`, sampled about every 100 ms from `start` until the trap lets go or `limit_ms`
  # have passed: `{samples, released_ms}`, each sample `{elapsed_ms, health, held?}`, `released_ms` nil if the trap
  # still holds the player at the limit.
  defp sample_hold(zone, guid, start, limit_ms),
    do: sample_hold(zone, guid, start, start + limit_ms, [])

  defp sample_hold(zone, guid, start, deadline, samples) do
    held? = held?(zone, guid)
    elapsed = System.monotonic_time(:millisecond) - start
    samples = [{elapsed, health(zone, guid), held?} | samples]

    cond do
      not held? ->
        {Enum.reverse(samples), elapsed}

      System.monotonic_time(:millisecond) >= deadline ->
        {Enum.reverse(samples), nil}

      true ->
        _ = collect_packets_for(100)
        sample_hold(zone, guid, start, deadline, samples)
    end
  end
end
