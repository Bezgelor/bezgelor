defmodule BezgelorWorld.Combat.EvadeAndArmorTest do
  @moduledoc """
  Leash and evade, and interrupt armor, in a real zone instance:

    * a creature dragged past its leash evades: it is immune while it runs
      home (CombatLogImmune, no damage, no threat, no re-aggro from the hit),
      loses the fight's auras, and arrives at full health (retail: "you can't
      keep them on you with damage");
    * interrupt armor stripped by a CC that didn't get through comes back a
      point per recharge interval (retail: "IA regenerates very quickly").
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerCombatLog

  @kick 38017
  @dot 38_441
  @pos {1000.0, 10.0, 1000.0}

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  # The combat log type (first 6 bits) of a ServerCombatLog payload.
  defp log_type(payload) do
    {:ok, type, _} = payload |> PacketReader.new() |> PacketReader.read_bits(6)
    type
  end

  test "an evading creature is immune, isn't pulled back by damage, and comes home at full health", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 1, position: @pos, yaw: yaw, health: 100_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, 4.0), health: 2_000)
    view(creature, player_conn(ctx.zone, player))

    # Hit it: it fights back.
    cast(ctx.zone, player, @kick, creature)
    eventually(fn -> creature(ctx.zone, creature).ai.state == :combat end)
    hurt = eventually(fn -> (c = creature(ctx.zone, creature)) && c.entity.health < 2_000 && c end)

    # Run 60 units away: past the 40-unit leash it gives up and evades.
    far = ahead(@pos, yaw + :math.pi(), 60.0)
    move(ctx.zone, player, far, yaw)
    eventually(fn -> creature(ctx.zone, creature).ai.state == :evade end, 15_000, "never evaded")
    assert Map.get(creature(ctx.zone, creature), :auras, %{}) == %{}

    # Teleport next to it and hit it while it runs home: immune.
    c = creature(ctx.zone, creature)
    here = BezgelorWorld.Zone.CreatureCombat.current_position(c, System.monotonic_time(:millisecond))
    move(ctx.zone, player, ahead(here, yaw, -3.0), yaw)
    flush_sent()
    Process.sleep(1_100)
    health_before = creature(ctx.zone, creature).entity.health
    cast(ctx.zone, player, {:spell4, 26434}, creature, 2)

    logs = for {:server_combat_log, data} <- collect(800, 1), do: log_type(data)

    if creature(ctx.zone, creature).ai.state == :evade do
      # Immune (type 18), never damaged (type 3).
      assert 18 in logs or logs == [], "combat logs #{inspect(logs)}"
      refute 3 in logs
      assert creature(ctx.zone, creature).entity.health == health_before
    end

    # Home at full health, out of combat, nothing on its threat list.
    home = eventually(fn -> (c = creature(ctx.zone, creature)) && c.ai.state in [:idle, :patrol] && c end, 15_000)
    assert home.entity.health == home.entity.max_health
    assert home.ai.threat_table == %{}
    assert hurt.entity.health < home.entity.health
    assert_consistent(ctx.zone)
  end

  test "every hit on an evading creature is immune: no damage, no threat, no aura, no combat", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 3, position: @pos, yaw: yaw, health: 100_000)
    spot = ahead(@pos, yaw, 4.0)
    creature = spawn_creature(ctx.world_id, spot, health: 2_000)
    home = ahead(spot, yaw, 200.0)
    now = System.monotonic_time(:millisecond)

    # Evading, with a long way home.
    :ok =
      BezgelorWorld.Zone.Instance.update_creature(ctx.zone, creature, fn c ->
        %{c | ai: BezgelorCore.AI.start_evade(c.ai)}
        |> Map.put(:leash_position, home)
        |> Map.put(:move, %{from: spot, to: home, started_at: now, arrives_at: now + 60_000})
      end)

    flush_sent()
    cast(ctx.zone, player, @kick, creature)
    logs = for {:server_combat_log, data} <- collect(1_000, 3), do: log_type(data)

    assert 18 in logs, "no CombatLogImmune: #{inspect(logs)}"
    refute 3 in logs
    c = creature(ctx.zone, creature)
    assert c.ai.state == :evade
    assert c.entity.health == 2_000
    assert c.ai.threat_table == %{}
    assert Map.get(c, :auras, %{}) == %{}
  end

  # 38441: damage every second for 10 s.
  test "a creature that gives up at its own spot loses a damage over time, heals, and no later tick pulls it back", ctx do
    player = enter_player(ctx.zone, 4, position: @pos, health: 100_000, luck: false)
    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 10.0), health: 100_000)

    :ok =
      BezgelorWorld.Zone.Instance.update_creature(
        ctx.zone,
        creature,
        &Map.merge(&1, %{auto_attack: false, script_flags: %{stationary: true}})
      )

    BezgelorWorld.Zone.Instance.cast_spell(ctx.zone, player, %{
      spell4_id: @dot,
      target_id: creature,
      client_cast_id: 0,
      user_initiated: false
    })

    ticking? = fn c -> Enum.any?(Map.values(Map.get(c, :auras) || %{}), &(&1.spell4_id == @dot)) end

    eventually(
      fn ->
        c = creature(ctx.zone, creature)
        c.ai.state == :combat and c.entity.health < 100_000 and ticking?.(c)
      end,
      3_000,
      "no damage over time on it, or no fight"
    )

    # The player leaves its view; the damage over time has most of its time left.
    move(ctx.zone, player, ahead(@pos, :math.pi(), 400.0))
    eventually(fn -> creature(ctx.zone, creature).ai.state == :idle end, 2_000, "it did not give up")

    # (its next three ticks and more)
    for _ <- 1..40 do
      c = creature(ctx.zone, creature)
      refute ticking?.(c), "it kept the damage over time"
      assert c.ai.state == :idle, "a tick pulled it back into combat"
      assert c.entity.health == 100_000
      Process.sleep(100)
    end

    assert_consistent(ctx.zone)
  end

  test "the immune entry is a CombatLogImmune the client reads" do
    payload =
      ServerCombatLog.write(
        %ServerCombatLog{entry: {:immune, %{cast_data: %{caster_id: 1, target_id: 2, spell4_id: 3, combat_result: 0}}}},
        PacketWriter.new()
      )
      |> elem(1)
      |> PacketWriter.to_binary()

    assert log_type(payload) == 18
  end

  test "interrupt armor blocks a knockdown, then recharges a point after the recharge interval", ctx do
    yaw = 0.0
    player = enter_player(ctx.zone, 2, position: @pos, yaw: yaw, health: 100_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, 4.0), health: 50_000, interrupt_armor: 2)

    # Kick's knockdown takes a point instead of landing.
    cast(ctx.zone, player, @kick, creature)

    state =
      eventually(fn ->
        s = zone_state(ctx.zone)
        c = s.zone_creatures.creatures[creature]
        if Map.get(c, :interrupt_armor) == 1, do: c
      end)

    assert BezgelorWorld.Zone.CreatureCombat.cc_states(state, System.monotonic_time(:millisecond)) |> MapSet.size() == 0

    # About 5 s later (no RechargeTime of its own: 5000 ms) it is back to 2.
    eventually(fn -> Map.get(creature(ctx.zone, creature), :interrupt_armor) in [nil, 2] end, 8_000, "armor never recharged")
    assert_consistent(ctx.zone)
  end

  defp player_conn(zone, guid), do: zone_state(zone).player_info[guid].connection
end
