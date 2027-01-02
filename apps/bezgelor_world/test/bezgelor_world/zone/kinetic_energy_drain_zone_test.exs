defmodule BezgelorWorld.Zone.KineticEnergyDrainZoneTest do
  @moduledoc """
  A Warrior's Kinetic Energy running down in a real zone instance, by the packets its client gets (GitHub #4163):
  from 1.5 s after the last gain, one step every 250 ms, each sent on its own. A gain at the maximum starts the wait
  again. The steps and times are read from retail combat logs (docs/research/2026-12-29-kinetic-energy-decay.md).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @warrior 1
  @esper 3
  @kinetic 6
  # Stat Resource1 on the wire.
  @stat 3
  @relentless_strikes 18_309
  @overdrive 42_908

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp warrior(ctx, id, opts \\ []) do
    guid =
      enter_player(
        ctx.zone,
        id,
        [class: @warrior, level: 50, position: @pos, health: 1_000_000] ++ opts
      )

    settle(ctx)
    guid
  end

  # A new zone's first ticks can take seconds on a busy machine, and a step is late when the zone is: wait until it
  # answers at once for half a second.
  defp settle(ctx, calm \\ 0, tries \\ 300)
  defp settle(_ctx, 5, _tries), do: :ok
  defp settle(_ctx, _calm, 0), do: flunk("the zone never settled")

  defp settle(ctx, calm, tries) do
    asked = now()
    zone_state(ctx.zone)
    calm = if now() - asked < 60, do: calm + 1, else: 0
    Process.sleep(100)
    settle(ctx, calm, tries - 1)
  end

  defp now, do: System.monotonic_time(:millisecond)
  defp info(ctx, player), do: zone_state(ctx.zone).player_info[player]

  # The next `n` Kinetic Energy values player `id` is sent, with the time each came: `[{ms, value}]`.
  defp values(id, n, timeout \\ 4_000)
  defp values(_id, 0, _timeout), do: []

  defp values(id, n, timeout) do
    guid = BezgelorCore.EntityId.player(id)

    receive do
      {:sent, ^id, :server_entity_stat_update_float, data} ->
        case data do
          <<^guid::little-32, low::3-bits, @stat::5, rest::binary>> ->
            [{now(), float(low, rest)} | values(id, n - 1, timeout)]

          _ ->
            values(id, n, timeout)
        end
    after
      timeout -> flunk("no Kinetic Energy update for #{timeout} ms, #{n} missing")
    end
  end

  # A float32 after a 5-bit field, in the protocol's bit order (low bits first).
  defp float(<<low::3>>, <<rest::binary-size(4), _::binary>>) do
    <<value::float-32>> =
      <<rem(
          Bitwise.bor(low, Bitwise.bsl(:binary.decode_unsigned(rest, :little), 3)),
          0x1_0000_0000
        )::32>>

    value
  end

  defp change(ctx, player, amount), do: Instance.change_vital(ctx.zone, player, @kinetic, amount)

  # Each value came no sooner than its step is due, and well before the next but one.
  defp assert_steps(sent, gain_at, energies) do
    assert Enum.map(sent, &elem(&1, 1)) == energies

    for {{at, energy}, n} <- Enum.with_index(sent) do
      late = at - gain_at - 1_500 - 250 * n
      assert late in -5..240, "#{energy} came #{late} ms after its step was due"
    end
  end

  test "from 1.5 s after the gain, each step is sent when it is due: 40 from 800 up, 30 below",
       ctx do
    player = warrior(ctx, 1)
    flush_sent()
    change(ctx, player, 1_000)
    assert [{_, 1000.0}] = values(1, 1)
    gain_at = info(ctx, player).kinetic_gain_at

    assert_steps(values(1, 9), gain_at, [
      960.0,
      920.0,
      880.0,
      840.0,
      800.0,
      760.0,
      730.0,
      700.0,
      670.0
    ])
  end

  test "a Warrior at the maximum who keeps building does not drain until 1.5 s after the last gain",
       ctx do
    player = warrior(ctx, 2)
    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0), health: 50_000_000, level: 50)
    # Every hit on it is deflected: retail logs show the energy built all the same.
    :ok =
      Instance.update_creature(
        ctx.zone,
        creature,
        &%{&1 | entity: Map.put(&1.entity, :properties, %{101 => 5.0})}
      )

    :ok = Instance.update_creature(ctx.zone, creature, &Map.put(&1, :auto_attack, false))
    Instance.set_target(ctx.zone, player, creature)

    # Once before the clock matters: the first cast of a spell is the slow one. Then its follow-up hits are over.
    cast(ctx.zone, player, @relentless_strikes, creature, 1)
    eventually(fn -> (info(ctx, player).vitals[@kinetic] || 0) > 0 end, 30_000)
    Process.sleep(1_500)
    settle(ctx)

    change(ctx, player, 1_000)

    first =
      eventually(fn ->
        info(ctx, player).vitals[@kinetic] == 1_000.0 and info(ctx, player).kinetic_gain_at
      end)

    flush_sent()
    Process.sleep(50)
    cast(ctx.zone, player, @relentless_strikes, creature, 2)

    gain_at =
      eventually(
        fn ->
          at = info(ctx, player).kinetic_gain_at
          if at > first, do: at
        end,
        1_400,
        "the builder at the maximum did not restart the clock"
      )

    # (the follow-up hits of the same press may move it again)
    [{at, 960.0}, {_, 920.0}] = values(2, 2)
    assert at - gain_at >= 1_495
    assert (at - info(ctx, player).kinetic_gain_at) in 1_495..1_740

    assert creature(ctx.zone, creature).entity.health == 50_000_000,
           "the builder was not deflected"
  end

  test "Overdrive holds it; nobody but a Warrior with energy left has a step armed", ctx do
    player = warrior(ctx, 3)
    esper = enter_player(ctx.zone, 4, class: @esper, level: 50, position: @pos)
    cast(ctx.zone, player, {:spell4, @overdrive}, player, 90)

    eventually(fn ->
      ctx
      |> info(player)
      |> Map.get(:auras, %{})
      |> Map.values()
      |> Enum.any?(&(&1.spell4_id == @overdrive))
    end)

    change(ctx, player, 90)
    change(ctx, esper, 3)
    Process.sleep(2_600)
    assert info(ctx, player).vitals[@kinetic] == 90.0
    assert is_map_key(info(ctx, player), :kinetic_step)
    refute is_map_key(info(ctx, esper), :kinetic_step)

    :sys.replace_state(
      Instance.via_tuple(ctx.world_id, 1),
      &put_in(&1.player_info[player].auras, %{})
    )

    # No new wait: the next step is within 250 ms.
    flush_sent()
    ended = now()
    [{at, 60.0}, {_, 30.0}, {_, +0.0}] = values(3, 3)
    assert at - ended < 490
    refute is_map_key(info(ctx, player), :kinetic_step)
    Process.sleep(700)
    refute is_map_key(info(ctx, player), :kinetic_step)
  end

  test "death empties it, the client is told, and the step that was armed does nothing", ctx do
    player = warrior(ctx, 5)
    change(ctx, player, 1_000)
    eventually(fn -> is_map_key(info(ctx, player), :kinetic_step) end)
    flush_sent()
    assert {:ok, :killed} = Instance.death_admin(ctx.zone, player, :kill)
    assert [{_, +0.0}] = values(5, 1, 500)
    refute is_map_key(info(ctx, player), :kinetic_step)

    # Past the time the armed step was due, and through the revival.
    Process.sleep(1_800)
    Instance.resurrect(ctx.zone, player, 1)
    eventually(fn -> info(ctx, player).ghost == nil end)
    assert info(ctx, player).vitals[@kinetic] == 0.0

    # A gain after it drains as any other.
    change(ctx, player, 100)
    assert [{_, 100.0}] = values(5, 1)
    assert_steps(values(5, 2), info(ctx, player).kinetic_gain_at, [70.0, 40.0])
  end

  test "death leaves another class's resource as it was", ctx do
    esper = enter_player(ctx.zone, 6, class: @esper, level: 50, position: @pos)
    change(ctx, esper, 5)
    eventually(fn -> info(ctx, esper).vitals[@kinetic] == 5.0 end)
    assert {:ok, :killed} = Instance.death_admin(ctx.zone, esper, :kill)
    assert info(ctx, esper).ghost
    assert info(ctx, esper).vitals[@kinetic] == 5.0
  end
end
