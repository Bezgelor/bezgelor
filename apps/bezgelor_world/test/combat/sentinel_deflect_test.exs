defmodule BezgelorWorld.Combat.SentinelDeflectTest do
  @moduledoc """
  The Warrior's Sentinel in a real zone instance. From its fifth rank (in game T4) the Guard makes
  its holder "automatically Deflect the next incoming attack" (client text 518317, row 205420), and
  at its ninth (T8) "the amount of attacks Deflected" is 2 (text 518328, row 205424 dataBits01).
  """
  use BezgelorDb.DataCase

  import Bitwise
  import BezgelorWorld.CombatCase

  import BezgelorWorld.DefensiveEffectsCase,
    only: [fixed_hit: 5, fixed_hit: 6, passive_attacker: 1]

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, ForcedAction}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @guard_t0 58_432
  @guard_t4 58_472
  @guard_t8 58_477
  @armor 42
  @physical 1
  # CombatLogDeflect.
  @log_deflect 17

  # A Warrior's Guard of rank `guard` on a party member who has no deflect, glance or crit avoidance of its own.
  defp guarded(guard) do
    packet_log()
    {zone, world_id} = start_zone()
    id = System.unique_integer([:positive])
    warrior = enter_player(zone, id, level: 50, position: @pos, report: false)
    ally_id = System.unique_integer([:positive])

    ally =
      enter_player(zone, ally_id, level: 50, position: ahead(@pos, 0.0, 3.0), health: 1_000_000)

    luckless = %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0}
    :ok = Instance.update_entity(zone, ally, &Map.put(&1, :properties, luckless))

    if guard do
      cast(zone, warrior, {:spell4, guard}, ally)
      eventually(fn -> guard_armor(zone, ally) != [] end, 3_000, "the Guard never came")
    end

    %{zone: zone, world: world_id, ally: ally, ally_id: ally_id}
  end

  defp auras(zone, guid), do: Map.get(zone_state(zone).player_info[guid], :auras, %{})

  defp guard_armor(zone, guid) do
    for {_id, %{modifier: %{property: @armor, percentage: share}}} <- auras(zone, guid),
        do: Float.round(share, 2)
  end

  # What a creature's first `n` swings at the ally came to, in order.
  defp swings(%{zone: zone, world: world_id, ally: ally, ally_id: ally_id}, n) do
    creature = spawn_creature(world_id, ahead(@pos, 0.0, 5.0), health: 5_000_000, level: 50)
    flush_sent()
    view(creature, zone_state(zone).player_info[ally].connection)
    Instance.creature_enter_combat(zone, creature, ally)

    # The Guard hurts whoever hits its holder, for the Warrior: without this the creature would turn on it.
    :ok =
      Instance.update_creature(zone, creature, fn c ->
        %{c | ai: AI.add_threat(c.ai, ally, 1_000_000)}
      end)

    first_outcomes(ally, ally_id, n, [])
  end

  defp first_outcomes(_ally, _ally_id, n, seen) when length(seen) >= n, do: seen

  defp first_outcomes(ally, ally_id, n, seen) do
    receive do
      {:sent, ^ally_id, opcode, data} ->
        first_outcomes(ally, ally_id, n, seen ++ outcomes(opcode, data, ally))
    after
      10_000 -> flunk("no swing for 10 s, after #{inspect(seen)}")
    end
  end

  # A CombatLogDeflect entry: its type (6 bits), the Multi-Hit bit, the caster and the target.
  defp outcomes(:server_combat_log, data, ally) do
    bits = :binary.decode_unsigned(data, :little)
    target = bits >>> 39 &&& 0xFFFF_FFFF
    if (bits &&& 63) == @log_deflect and target == ally, do: [:deflect], else: []
  end

  defp outcomes(:server_spell_go, data, ally) do
    for %{unit_id: ^ally, effects: effects} <- SpellPacketDecode.go(data).targets,
        %{damage: %{}} <- effects,
        do: :hit
  end

  defp outcomes(:server_spell_effect_result_announce, data, ally) do
    case SpellPacketDecode.effect_result_announce(data) do
      %{target_id: ^ally, results: results} -> Enum.map(results, fn _ -> :hit end)
      _ -> []
    end
  end

  defp outcomes(_opcode, _data, _ally), do: []

  describe "a creature's swings at the Guard's holder" do
    test "T4: the first is deflected, the next ones land, and the armor stays" do
      ctx = guarded(@guard_t4)
      assert swings(ctx, 3) == [:deflect, :hit, :hit]
      assert guard_armor(ctx.zone, ctx.ally) == [1.14]
    end

    test "T8: the first two are deflected, the next ones land, and the armor stays" do
      ctx = guarded(@guard_t8)
      assert swings(ctx, 4) == [:deflect, :deflect, :hit, :hit]
      assert guard_armor(ctx.zone, ctx.ally) == [1.18]
    end

    test "T0 has no deflect: every swing lands" do
      ctx = guarded(@guard_t0)
      assert swings(ctx, 2) == [:hit, :hit]
      assert guard_armor(ctx.zone, ctx.ally) == [1.1]
    end
  end

  test "T4 in the Soulrot Mist, an aura its canister always carries: the first tick is deflected, the next ones land" do
    # All ticks of the aura have one cast id (`BezgelorData.StandingAuras.cast_id/1`); each is an attack of its own.
    %{zone: zone, world: world, ally: ally, ally_id: ally_id} = guarded(@guard_t4)
    at = Instance.get_entity(zone, ally) |> elem(1) |> Map.fetch!(:position)
    flush_sent()
    canister = spawn_creature(world, ahead(at, 0.0, 3.0), creature_id: 38_434, faction: 691, entity_type: 10, level: 38)
    view(canister, zone_state(zone).player_info[ally].connection)
    assert first_outcomes(ally, ally_id, 3, []) == [:deflect, :hit, :hit]
  end

  test "T4 takes the blow that follows damage over time, whose roll was made before; the next one lands" do
    # Ignite's closing blow, on a holder who would deflect every roll
    %{zone: zone, world: world, ally: ally, ally_id: ally_id} = guarded(@guard_t4)
    :ok = Instance.update_entity(zone, ally, &put_in(&1.properties[101], 1.0))
    creature = spawn_creature(world, ahead(@pos, 0.0, 5.0), health: 5_000_000, level: 50)
    :ok = Instance.update_creature(zone, creature, &Map.put(&1, :auto_attack, false))
    view(creature, zone_state(zone).player_info[ally].connection)
    flush_sent()
    request = %{spell4_id: 40_841, target_id: ally, user_initiated: false, no_deflect_roll: true}

    for outcome <- [:deflect, :hit] do
      send(GenServer.whereis(Instance.via_tuple(world, 1)), {:creature_delayed_cast, creature, request})
      assert first_outcomes(ally, ally_id, 1, []) == [outcome]
    end
  end

  # Hits already on their way settle one after the other, as the zone's impacts do.
  describe "hits that arrive" do
    test "each spends one deflect, whatever was still there when they were launched" do
      %{zone: zone, ally: ally} = guarded(@guard_t8)
      attacker = passive_attacker(zone)

      assert fixed_hit(zone, attacker, ally, @physical, 5_000, %{attack: :first}) == {0, 0}
      assert fixed_hit(zone, attacker, ally, @physical, 5_000, %{attack: :second}) == {0, 0}
      {health, shield} = fixed_hit(zone, attacker, ally, @physical, 5_000, %{attack: :third})
      assert health + shield > 0
    end

    test "two damage rows of one attack spend one deflect" do
      %{zone: zone, ally: ally} = guarded(@guard_t4)
      attacker = passive_attacker(zone)

      assert fixed_hit(zone, attacker, ally, @physical, 5_000, %{attack: :one}) == {0, 0}
      assert fixed_hit(zone, attacker, ally, @physical, 5_000, %{attack: :one}) == {0, 0}
      {health, shield} = fixed_hit(zone, attacker, ally, @physical, 5_000, %{attack: :two})
      assert health + shield > 0
    end

    test "a new Guard brings its deflect again; a Guard that ran out gives none" do
      %{zone: {world, instance} = zone, ally: ally} = guarded(@guard_t4)
      attacker = passive_attacker(zone)

      :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
        update_in(state.player_info[ally].auras, fn auras ->
          Map.new(auras, fn {id, aura} ->
            {id, %{aura | expires_at: System.monotonic_time(:millisecond)}}
          end)
        end)
      end)

      {health, shield} = fixed_hit(zone, attacker, ally, @physical, 5_000)
      assert health + shield > 0

      # (the zone has cleared the old one away: what comes next is the new Guard's)
      eventually(fn -> guard_armor(zone, ally) == [] end)
      [warrior] = Map.keys(zone_state(zone).player_info) -- [ally]
      cast(zone, warrior, {:spell4, @guard_t4}, ally, 2)
      eventually(fn -> guard_armor(zone, ally) == [1.14] end)
      assert fixed_hit(zone, attacker, ally, @physical, 5_000) == {0, 0}
      {health, shield} = fixed_hit(zone, attacker, ally, @physical, 5_000)
      assert health + shield > 0
    end

    test "without a Guard the hit lands" do
      %{zone: zone, ally: ally} = guarded(nil)
      {health, shield} = fixed_hit(zone, passive_attacker(zone), ally, @physical, 5_000)
      assert health + shield > 0
    end
  end

  test "a tick of a damage over time is no incoming attack: it lands and spends nothing" do
    row = Enum.find(Store.get_spell4_effects(@guard_t4), &(&1.effectType == 24))
    guard = %{1 => %{forced_action: ForcedAction.rule(row), expires_at: nil}}

    victim = %{
      guid: 1,
      type: :player,
      faction: 166,
      level: 50,
      alive?: true,
      health: 10_000,
      max_health: 10_000,
      properties: %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0},
      forced_deflects: ForcedAction.deflects(guard, 0)
    }

    caster = %{guid: 2, type: :creature, faction: 171, level: 50, properties: %{}}
    effect = %{id: 1, effectType: 8, damageType: 1, dataBits00: 1_065_353_216, dataBits01: 500}

    aura = %{
      effect_unique_id: 9,
      caster_guid: 2,
      periodic: %{effect: effect, spell4: %{id: 1}, caster: caster}
    }

    actions = Caster.periodic_tick(aura, victim, now: 0)
    assert [amount] = for({:damage, 1, amount, _source} <- actions, do: amount)
    assert amount > 0
    refute Enum.any?(actions, &(elem(&1, 0) in [:avoided, :spend_deflect]))
  end
end
