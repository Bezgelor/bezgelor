defmodule BezgelorWorld.Spell.ImpaleKillRefundTest do
  @moduledoc """
  Tier 8 Impale gives 12 Suit Power when it kills a foe (GitHub #2911).

  Client data: text 510648, "Regenerate $(eff=142304.data02rawInt) Suit Power if used to kill a
  foe"; 142304 is the one row of Spell4 59421 (VitalModifier: vital 8, +12, on its caster, after
  100 ms), which no row casts. The Tier 8 rank is Spell4 59362 (tier index 9), and its damage
  spells are 59371 (from the front) and 59380 (from behind or stealth).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase
  import Bitwise

  alias BezgelorWorld.Spell.{EffectCoverage, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Tradeskills
  alias BezgelorWorld.Zone.Instance

  @id 2_911_044
  @opponent_id 2_911_045
  @pos {1000.0, 10.0, 1000.0}
  @suit_power 8

  @tier_7 59_361
  @tier_8 59_362
  @normal 59_371
  @from_behind 59_380
  @refund 59_421
  @shred 38_765
  @iron_node 18_563

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    player = enter_player(zone, @id, class: 5, level: 50, position: @pos, health: 1_000_000)
    {:ok, zone: zone, world_id: world_id, player: player, id: @id}
  end

  test "a kill from the front gives 12 Suit Power", ctx do
    foe = foe(ctx, 1, :math.pi())
    packets = attack(ctx, @tier_8, foe)

    assert dead?(ctx, foe)
    assert count(packets, @normal) == 1
    assert refunds(ctx, packets) == 1
  end

  test "a kill from behind gives it too", ctx do
    foe = foe(ctx, 1, 0.0)
    packets = attack(ctx, @tier_8, foe)

    assert dead?(ctx, foe)
    assert count(packets, @from_behind) == 1
    assert refunds(ctx, packets) == 1
  end

  test "a hit that does not kill gives none", ctx do
    foe = foe(ctx, 50_000_000, :math.pi())
    packets = attack(ctx, @tier_8, foe)

    refute dead?(ctx, foe)
    assert creature(ctx.zone, foe).entity.health < 50_000_000
    assert refunds(ctx, packets) == 0
  end

  test "a kill one tier lower gives none", ctx do
    foe = foe(ctx, 1, :math.pi())
    packets = attack(ctx, @tier_7, foe)

    assert dead?(ctx, foe)
    assert refunds(ctx, packets) == 0
  end

  test "a kill by another ability gives none", ctx do
    foe = foe(ctx, 50_000_000, :math.pi())
    assert refunds(ctx, attack(ctx, @tier_8, foe)) == 0

    # Impale hit it, and Shred finishes it.
    :ok = Instance.update_creature(ctx.zone, foe, &put_in(&1, [:entity, Access.key(:health)], 1))
    packets = attack(ctx, @shred, foe)

    assert dead?(ctx, foe)
    assert refunds(ctx, packets) == 0
  end

  test "one press that kills two foes gives it once, and the next press that kills gives it again",
       ctx do
    foes = [foe(ctx, 1, :math.pi()), foe(ctx, 1, :math.pi(), 3.5)]
    packets = attack(ctx, @tier_8, hd(foes))

    assert Enum.all?(foes, &dead?(ctx, &1))
    assert count(packets, @normal) == 2
    assert refunds(ctx, packets) == 1

    next = foe(ctx, 1, :math.pi())
    packets = attack(ctx, @tier_8, next)

    assert dead?(ctx, next)
    assert refunds(ctx, packets) == 1
  end

  test "killing a player gives it", ctx do
    opponent = opponent(ctx)
    packets = attack(ctx, @tier_8, opponent)

    assert {:ok, %{dead?: true}} = Instance.death_admin(ctx.zone, opponent, :status)
    assert refunds(ctx, packets) == 1
  end

  test "breaking a gathering node, which is no foe, gives none", ctx do
    {_account, character} = account_with_character()
    {:ok, _} = Tradeskills.learn(%{id: character.id, name: character.name}, 13, 0)
    miner = enter_player(ctx.zone, character.id, class: 5, level: 50, position: @pos)
    ctx = %{ctx | player: miner, id: character.id}

    node =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0),
        creature_id: @iron_node,
        entity_type: 5,
        level: 10,
        health: 1
      )

    packets = attack(ctx, @tier_8, node)

    assert count(packets, @normal) + count(packets, @from_behind) == 1
    assert match?(nil, creature(ctx.zone, node)) or dead?(ctx, node)
    assert refunds(ctx, packets) == 0
  end

  test "only the Tier 8 rank leads to the refund" do
    assert @refund in EffectCoverage.closure([@tier_8])
    refute @refund in EffectCoverage.closure([@tier_7])
  end

  defp foe(ctx, health, yaw, distance \\ 3.0) do
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, distance), level: 50, health: health)

    :ok =
      Instance.update_creature(ctx.zone, guid, fn creature ->
        creature
        |> Map.put(:auto_attack, false)
        |> put_in([:entity, Access.key(:rotation)], {yaw, 0.0, 0.0})
      end)

    guid
  end

  defp opponent(ctx) do
    {world, _} = ctx.zone

    guid =
      enter_player(ctx.zone, @opponent_id,
        level: 50,
        position: ahead(@pos, 0.0, 3.0),
        faction: 167
      )

    :ok = Instance.update_entity(ctx.zone, guid, &%{&1 | health: 1, max_health: 1})

    :sys.replace_state(Instance.via_tuple(world, 1), fn state ->
      update_in(
        state.player_info[guid].properties,
        &Map.merge(&1, %{33 => 0.0, 41 => 0.0, 58 => 0.0, 101 => 0.0, 164 => 0.0})
      )
    end)

    Instance.pvp(
      ctx.zone,
      {:setup,
       %{
         match_id: world,
         map_id: 27,
         world_id: world,
         teams: %{@id => 0, @opponent_id => 1},
         names: %{@id => "Stalker", @opponent_id => "Opponent"},
         prep_ms: 1_000,
         match_ms: 60_000,
         wave_ms: 60_000
       }}
    )

    Instance.pvp(ctx.zone, {:state, :in_progress})
    guid
  end

  # One press with 50 Suit Power, so that neither the cost nor the refund meets an end of the bar:
  # the player's packets of the next 1.5 s, which begin with the Suit Power put at 0 and at 50.
  defp attack(ctx, spell4_id, target) do
    zone_state(ctx.zone)
    flush_sent()
    Instance.change_vital(ctx.zone, ctx.player, @suit_power, -1_000)
    Instance.change_vital(ctx.zone, ctx.player, @suit_power, 50)
    zone_state(ctx.zone)
    Instance.set_target(ctx.zone, ctx.player, target)
    cast(ctx.zone, ctx.player, {:spell4, spell4_id}, target)
    collect(1_500, ctx.id)
  end

  defp dead?(ctx, guid), do: creature(ctx.zone, guid).ai.state == :dead

  defp count(packets, spell4_id) do
    Enum.count(packets, fn
      {:server_spell_start, data} -> SpellPacketDecode.start(data).spell4_id == spell4_id
      _ -> false
    end)
  end

  # How often the Suit Power sent to the client went up by exactly 12 (a regeneration step is less);
  # every one must be a cast of the refund spell.
  defp refunds(ctx, packets) do
    stat = Vital.stat(@suit_power)

    values =
      for {:server_entity_stat_update_float, data} <- packets,
          {unit, ^stat, value} <- [stat(data)],
          unit == ctx.player,
          do: value

    steps =
      values
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.drop(1)
      |> Enum.map(fn [a, b] -> b - a end)

    assert Enum.any?(steps, &(&1 < 0)) or count(packets, @shred) == 1,
           "no Suit Power was spent: #{inspect(values)}"

    gained = Enum.count(steps, &(abs(&1 - 12.0) < 0.01))

    assert count(packets, @refund) == gained,
           "casts of the refund and rises of 12 differ: #{inspect(values)}"

    gained
  end

  # ServerEntityStatUpdateFloat: unit 32 bits, stat 5 bits, value float32.
  defp stat(<<unit::little-32, rest::binary>>) do
    bits = :binary.decode_unsigned(rest, :little)
    <<value::float-32>> = <<bits >>> 5 &&& 0xFFFF_FFFF::32>>
    {unit, bits &&& 31, value}
  end
end
