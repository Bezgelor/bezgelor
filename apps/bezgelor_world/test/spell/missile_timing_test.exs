defmodule BezgelorWorld.Spell.MissileTimingTest do
  @moduledoc """
  Hits the client times by a missile (`BezgelorWorld.Spell.Missile`), with the client's own
  tables: Mind Burst's damage waits for its psychic bird (Spell4ClientMissile 3966: 99 ms, a
  500 ms birth, then 175 m/s), a creature's missile (the Probebot's auto-attack, 66 ms then
  200 m/s) likewise, and an instant melee hit (Kick) lands after its effect delay, its Go going
  out at once. ServerSpellGo goes out at the Go in every case, checked by the client's parser.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.Spell.{Caster, Missile, PlayerProperties, PropertyModifiers}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5

  # Mind Burst (Esper, level 1): Spell4 32809, damage rows flagged 0x1, first missile 3966.
  @mind_burst 19019
  # Kick (Warrior): its damage row has no missile.
  @kick 38017
  # [AUTO-ATTACK] Probebot - Auto-Attack #1: first missile 8474, 66 ms then 200 m/s.
  @probebot_attack 65736

  defp player(class, vitals) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 6,
      health: 300,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 6) |> Map.put(36, 100.0) |> Map.put(35, 100.0),
      alive?: true,
      class: class,
      vitals: vitals,
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, distance)

  defp creature(n, position, attrs \\ %{}) do
    Map.merge(
      %{
        guid: 0x4000_0000 + n,
        type: :creature,
        entity_type: 0,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 171,
        level: 3,
        health: 5_000,
        max_health: 5_000,
        shield: 0,
        max_shield: 0,
        properties: %{35 => 100.0},
        alive?: true,
        vitals: %{}
      },
      attrs
    )
  end

  defp world(units) do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        0, _total -> 0
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  # Cast and run the first execution at its scheduled time: {execution time, actions}.
  defp go(request, unit, units) do
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    [{delay, id}] = for {:schedule, delay, id} <- actions, do: {delay, id}
    {_caster, actions} = Caster.execute(caster, id, unit, delay, world(units))
    {delay, actions}
  end

  defp impacts(actions),
    do: for({:impact, ms, target, landed, _blocked} <- actions, do: {ms, target, landed})

  # The EffectInfo DelayTimes of every effect the casts' ServerSpellGo lists.
  defp go_delays(actions) do
    for {_, :server_spell_go, bin} <- actions,
        target <- Decode.go(bin).targets,
        effect <- target.effects,
        do: effect.delay_time
  end

  defp check_packets(actions) do
    for {_, opcode, payload} <- actions,
        is_binary(payload),
        ClientOracle.available?(),
        do: assert({^opcode, :ok} = {opcode, ClientOracle.accepts?(opcode, payload)})
  end

  # The client's flight time (0x140543460) for Mind Burst's missile: clientDelay 99 + birth 500 +
  # distance / 175 m/s.
  defp mind_burst_ms(distance), do: 99 + 500 + trunc(distance / 175 * 1000)

  describe "Mind Burst" do
    for {change, exposed_at_launch?} <- [{:applied, false}, {:removed, true}] do
      test "battleground damage uses the defender's Expose #{change} in flight" do
        caster = player(3, %{6 => 3.0}) |> Map.merge(%{pvp_team: 0, pvp_active: true})
        caster = %{caster | properties: Map.merge(caster.properties, %{48 => 0, 166 => 0.12})}
        guid = caster.guid + 1

        target =
          player(1, %{})
          |> Map.merge(%{
            guid: guid,
            position: ahead(10.0),
            pvp_team: 1,
            pvp_active: true,
            absorb_pools: [],
            health: 5_000,
            max_health: 5_000,
            properties: %{49 => 0, 167 => 0.0}
          })

        assert [expose] = Enum.filter(Store.get_spell4_effects(60_972), &(&1.id == 148_102))
        modifier = PropertyModifiers.from_effect(expose)
        assert %{property: 167, flat: offset} = modifier
        assert_in_delta offset, -0.065, 1.0e-7

        properties =
          PropertyModifiers.apply(target.properties, [%{modifier: modifier}], target.level)

        exposed = %{target | properties: properties}

        {at_launch, at_impact} =
          if unquote(exposed_at_launch?), do: {exposed, target}, else: {target, exposed}

        {_at, actions} = go(%{spell4_base_id: @mind_burst, target_id: guid}, caster, [at_launch])
        assert [{_, ^guid, landed}] = impacts(actions)

        assert {:resolve_hit, ^guid, %{roll: %{adjusted_damage: roll}} = hit} =
                 List.keyfind(landed, :resolve_hit, 0)

        expected = round(roll * 1.12 / (1 + at_impact.properties[167]))
        actions = Caster.resolve_hit(at_impact, hit)

        assert [{:damage, ^guid, ^expected, _}] =
                 for({:damage, _, _, _} = damage <- actions, do: damage)
      end
    end

    test "its damage lands when the missile arrives; ServerSpellGo goes out at the Go" do
      target = creature(1, ahead(10.0))
      unit = player(3, %{6 => 3.0})

      {at, actions} = go(%{spell4_base_id: @mind_burst, target_id: target.guid}, unit, [target])

      # Instant: no cast bar, no effect delay.
      assert at == 0
      assert Enum.any?(actions, &match?({:to_all, :server_spell_go, _}, &1))
      # Nothing lands at the Go: no damage (and with it no threat), no combat log.
      assert for({:damage, _, _, _} <- actions, do: 1) == []
      refute Enum.any?(actions, &match?({:to_all, :server_combat_log, _}, &1))

      assert [{ms, guid, landed}] = impacts(actions)
      assert guid == target.guid
      assert ms == mind_burst_ms(10.0)
      assert [{:damage, ^guid, amount, _}] = for({:damage, _, _, _} = d <- landed, do: d)
      assert amount > 0
      # The Go's result is the client's log line (it holds the number back itself): none at the hit.
      refute Enum.any?(landed, &match?({:to_all, :server_combat_log, _}, &1))

      # The cast's ServerSpellFinish waits for the hit.
      assert {:schedule_finish, ^ms, _} = List.keyfind(actions, :schedule_finish, 0)

      check_packets(actions)
      check_packets(landed)
    end

    test "farther is later: the flight is distance / speed" do
      near = creature(1, ahead(5.0))
      far = creature(2, ahead(20.0))

      {_at, a1} =
        go(%{spell4_base_id: @mind_burst, target_id: near.guid}, player(3, %{6 => 1.0}), [near])

      {_at, a2} =
        go(%{spell4_base_id: @mind_burst, target_id: far.guid}, player(3, %{6 => 1.0}), [far])

      assert [{near_ms, _, _}] = impacts(a1)
      assert [{far_ms, _, _}] = impacts(a2)
      assert near_ms == mind_burst_ms(5.0)
      assert far_ms == mind_burst_ms(20.0)
      assert far_ms - near_ms == trunc(20.0 / 175 * 1000) - trunc(5.0 / 175 * 1000)
    end
  end

  test "an instant melee hit (Kick): its Go goes out at once, the hit lands after its 166 ms delay" do
    target = creature(1, ahead(3.0))

    {at, actions} =
      go(%{spell4_base_id: @kick, target_id: target.guid}, player(1, %{}), [target])

    # The Go goes out at the press, so the client plays the swing's trail and sound with its
    # animation; the hit waits for Kick's delayTime (166 ms) as it did when the Go waited, and the
    # Go's EffectInfo DelayTime tells the client to hold the number back as long.
    assert at == 0
    assert for({:damage, _, _, _} = d <- actions, do: d) == []
    assert [{166, guid, landed}] = impacts(actions)
    assert guid == target.guid
    assert [{:damage, ^guid, amount, _}] = for({:damage, _, _, _} = d <- landed, do: d)
    assert amount > 0
    assert Enum.max(go_delays(actions)) == 166
    check_packets(actions)
  end

  test "a creature's missile (the Probebot's auto-attack) lands when it arrives" do
    victim = player(1, %{}) |> Map.merge(%{health: 600, faction: 166})
    probebot = creature(9, ahead(10.0), %{faction: 171, level: 6})

    {at, actions} = go(%{spell4_id: @probebot_attack, target_id: victim.guid}, probebot, [victim])

    assert Enum.any?(actions, &match?({:to_all, :server_spell_go, _}, &1))
    assert for({:damage, _, _, _} <- actions, do: 1) == []
    assert [{ms, guid, landed}] = impacts(actions)
    assert guid == victim.guid
    # clientDelay 66, no birth, 10 m at 200 m/s.
    assert ms == 66 + trunc(10.0 / 200 * 1000)
    assert [{:damage, ^guid, _, _}] = for({:damage, _, _, _} = d <- landed, do: d)
    assert at >= 0
    check_packets(landed)
  end

  describe "the client's flight time (0x140543460)" do
    @missile %{castStage: 0, clientDelay: 99, birthDuration: 500.0, speedMps: 175, extra_ms: 0}

    test "a unit on the caster is hit at once" do
      assert Missile.impact_ms(@missile, @pos, @pos) == 0
    end

    test "a missile born before the Go (castStage 1) has no birth; one with no speed only its delay" do
      assert Missile.impact_ms(%{@missile | castStage: 1}, {0.0, 0.0, 0.0}, {0.0, 0.0, 17.5}) ==
               99 + 100

      assert Missile.impact_ms(%{@missile | speedMps: 0}, {0.0, 0.0, 0.0}, {0.0, 0.0, 17.5}) ==
               599
    end

    test "the Spell4's minMissileSpeed adds to the flight, and height counts" do
      assert Missile.impact_ms(%{@missile | extra_ms: 50}, {0.0, 0.0, 0.0}, {0.0, 17.5, 0.0}) ==
               599 + 150
    end

    test "a flight lasts a minute at most; the slowest one waited for keeps its 40 s over the view range" do
      slow = %{@missile | clientDelay: 0, castStage: 1, speedMps: 5}
      assert Missile.impact_ms(slow, {0.0, 0.0, 0.0}, {0.0, 0.0, 200.0}) == 40_000
      assert Missile.impact_ms(slow, {0.0, 0.0, 0.0}, {0.0, 0.0, 400.0}) == 60_000
    end

    test "only rows of the timed types with flags 0x1, not periodic, of a spell with a missile" do
      spell4 = %{id: 32809}
      row = %{effectType: 8, flags: 1}
      assert %{id: 3966, clientDelay: 99, speedMps: 175} = Missile.timing(row, spell4)
      assert Missile.timing(%{row | flags: 0}, spell4) == nil
      assert Missile.timing(%{row | effectType: 26}, spell4) == nil
      assert Missile.timing(Map.put(row, :tickTime, 500), spell4) == nil
      # Kick's Spell4 has no client missile.
      assert Missile.timing(row, %{id: 58591}) == nil
    end
  end
end
