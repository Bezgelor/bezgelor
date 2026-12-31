defmodule BezgelorWorld.Spell.SpellDamageTest do
  @moduledoc """
  Cast execution against units: telegraph target selection, the Damage and
  Proxy effects, combat logs and ServerSpellGo target results.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ServerCombatLog, ServerSpellGo}
  alias BezgelorWorld.Spell.{Caster, DamageCalculator}
  alias BezgelorWorld.Test.SpellPacketDecode

  # Warrior Kick (Spell4Base 38017 -> Spell4 58591): telegraph 168 (7-unit cone),
  # effects 140382 (CCStateSet, unhandled) and 140383 (Damage, physical).
  @kick 38017
  # Relentless Strikes (18309 -> 32078): Proxy (caster) -> 70033, which damages
  # units in telegraph 2554.
  @relentless_strikes 18309
  @smackdown 37_482
  @smackdown_children [29_541, 49_981, 69_572, 69_573, 69_574, 69_575, 69_576, 69_577, 69_578]

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5
  @player %{
    guid: 0x2000_0001,
    type: :player,
    entity_type: 20,
    position: @pos,
    rotation: {@yaw, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 166,
    level: 3,
    health: 300,
    max_health: 300,
    properties: %{35 => 1_000.0}
  }

  # The caster is Dominion (166): 171 (Exile NPC) is hostile to it, 170 (Dominion
  # NPC) friendly (166 -> 170 Beloved). (219 "Friendly To All" is neutral from a
  # player's side, as the client sees it: Faction.client_level/3.)
  @hostile 171
  @friendly 170

  defp ahead(distance, degrees_left \\ 0),
    do:
      Telegraph.point_for_telegraph(
        @pos,
        @yaw + :math.pi() / 2 + degrees_left * :math.pi() / 180,
        distance
      )

  defp creature(n, position, attrs \\ %{}) do
    Map.merge(
      %{
        guid: 0x4000_0000 + n,
        type: :creature,
        entity_type: 0,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: @hostile,
        level: 3,
        health: 250,
        max_health: 250,
        shield: 0,
        max_shield: 0,
        properties: %{},
        alive?: true
      },
      attrs
    )
  end

  # Variance 100%, every chance roll fails (no deflect/crit/glance) unless `roll` says so.
  defp world(units, roll \\ 9_999) do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> roll
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  defp execute(base_id, units, roll \\ 9_999) do
    {caster, [_, {:schedule, _delay, id} | _threshold]} =
      Caster.cast(Caster.new(), %{spell4_base_id: base_id}, @player, 0)

    Caster.execute(caster, id, @player, 0, world(units, roll))
  end

  defp encode(%module{} = packet) do
    {:ok, w} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(w)
  end

  # What the cast did, with the hits a player's early Go holds for the spell's effect delay
  # (`{:impact, ms, unit, landed, blocked}`, Spell.Caster `go_shift`) taken where they land: these
  # tests are about what the hits do, not when (missile_timing_test.exs and
  # hit_timing_test.exs have the timing).
  defp landed(actions) do
    Enum.flat_map(actions, fn
      {:impact, _ms, _unit, landed, _blocked} -> landed
      action -> [action]
    end)
  end

  defp damage_actions(actions),
    do: for({:damage, guid, amount, _} <- landed(actions), do: {guid, amount})

  defp payload(actions, opcode), do: for({_, ^opcode, bin} <- landed(actions), do: bin)

  # Kick's damage for @player (AssaultRating 1000, level 3):
  # round(1000 x 0.25 x 0.0656) + 3 x 4.16 = 16 + 12.48 -> 28 (the client rounds the
  # stat part half away from zero: DamageCalculator.base_value/3)
  @kick_damage 28

  test "Kick damages a hostile creature in front and reports it in SpellGo" do
    mob = creature(1, ahead(4.0))
    {_caster, actions} = execute(@kick, [mob])

    assert damage_actions(actions) == [{mob.guid, @kick_damage}]

    damage = %{
      damage_type: 1,
      combat_result: 2,
      raw_damage: @kick_damage,
      raw_scaled_damage: @kick_damage,
      adjusted_damage: @kick_damage,
      shield_absorb_amount: 0,
      absorbed_amount: 0,
      glance_amount: 0,
      overkill_amount: 0,
      killed_target: false
    }

    # The cast id is server-wide (Caster.next_cast_id/0): take it from the packet.
    [<<cast_id::little-32, _::binary>>] = payload(actions, :server_spell_go)

    # Effect ids: 1 = CCStateSet (Knockdown, 3 s, shown as a debuff), 2 = Damage. The Go goes out
    # at the press; the Damage's DelayTime (Kick's 166 ms delayTime) has the client hold its number
    # until the hit lands (Spell.Caster `go_shift`).
    expected_go =
      encode(%ServerSpellGo{
        server_unique_id: cast_id,
        primary_destination: @pos,
        target_infos: [
          %{
            unit_id: mob.guid,
            # A telegraph hit: the target bit the client plays hit reactions for (#394).
            target_flags: 4,
            instance_count: 1,
            combat_result: 2,
            effects: [
              %{spell4_effect_id: 140_382, effect_unique_id: 1, time_remaining: 3000},
              %{
                spell4_effect_id: 140_383,
                effect_unique_id: 2,
                delay_time: 166,
                # An instant hit carries its target's longest time, the Knockdown's
                # (Spell.Caster `time_remaining/2`).
                time_remaining: 3000,
                damage: damage
              }
            ]
          }
        ],
        initial_positions: [%{unit_id: @player.guid, position: @pos, yaw: @yaw}],
        telegraph_positions: [
          %{telegraph_id: 168, attached_unit_id: @player.guid, position: @pos, yaw: @yaw}
        ]
      })

    assert payload(actions, :server_spell_go) == [expected_go]

    # The client logs the hit from the Go's result (CombatLogDamage with Kick's spell); a combat log
    # entry for it too made a second, spell-less CombatLogDamage (seen in the client, 2026-12-07).
    assert payload(actions, :server_combat_log) == []

    # Each thing once and in this order: SpellGo, then the Knockdown aura it lists, then the damage (health, threat)
    # held for Kick's 166 ms delay, then the cast's quest SpellSuccess report. The zone sends a player's packets before
    # it applies what the cast did, so the client has always had the Go before the Knockdown; the zone takes a
    # creature's actions in the order of this list (`go_before_auras/2`).
    order =
      Enum.map(actions, fn
        {:to_all, opcode, _} -> {:to_all, opcode}
        action -> elem(action, 0)
      end)

    assert order == [
             :to_caster,
             {:to_all, :server_spell_go},
             :apply_aura,
             :impact,
             :spell_success,
             # once a cast, for the procs that count casts
             :cast_executed,
             # the player's spell went off on a target (prerequisite 92's kind 8)
             :recent_event,
             # ServerSpellFinish once the Knockdown is gone (#392)
             :schedule_finish
           ]

    assert [{:impact, 166, _, [{:damage, _, _, _} | _], _}] =
             for({:impact, _, _, _, _} = impact <- actions, do: impact)

    assert {:apply_aura, _, %{cc_state: 8, duration: 3000, cast_id: ^cast_id}} =
             List.keyfind(actions, :apply_aura, 0)

    assert {:spell_success, 58591, [mob.guid]} == List.keyfind(actions, :spell_success, 0)
  end

  test "Kick misses creatures behind the caster or out of range" do
    behind = creature(1, ahead(4.0, 180))
    far = creature(2, ahead(12.0))
    {_caster, actions} = execute(@kick, [behind, far])

    assert damage_actions(actions) == []
    assert payload(actions, :server_combat_log) == []
  end

  test "an AoE hits every hostile creature inside the telegraph" do
    mobs = [creature(1, ahead(3.0)), creature(2, ahead(5.0, 30)), creature(3, ahead(5.0, -30))]
    {_caster, actions} = execute(@kick, mobs)

    assert damage_actions(actions) == Enum.map(mobs, &{&1.guid, @kick_damage})
  end

  test "friendly NPCs, objects and dead units aren't damaged" do
    units = [
      creature(1, ahead(3.0), %{faction: @friendly}),
      creature(2, ahead(4.0), %{entity_type: 10}),
      creature(3, ahead(5.0), %{health: 0, alive?: false}),
      # A neutral town quest giver: 13646 Senior Security Specialist, Protostar (255).
      creature(4, ahead(3.5, 20), %{faction: 255, creature_id: 13_646})
    ]

    {_caster, actions} = execute(@kick, units)
    assert damage_actions(actions) == []
  end

  test "a killing blow deals the remaining health and reports overkill" do
    mob = creature(1, ahead(4.0), %{health: 10})
    {_caster, actions} = execute(@kick, [mob])

    assert damage_actions(actions) == [{mob.guid, 10}]
    # The Go's result says it (the client logs the hit from there): the overkill and the kill.
    assert payload(actions, :server_combat_log) == []
    [go] = payload(actions, :server_spell_go)
    [%{effects: [_knockdown, %{damage: d}]}] = SpellPacketDecode.go(go).targets
    assert %{adjusted: @kick_damage, killed: true} = d
    assert d.overkill == @kick_damage - 10
  end

  test "a deflect deals no damage, logs a deflect and leaves the target out of SpellGo" do
    mob = creature(1, ahead(4.0), %{properties: %{101 => 1.0}})
    # Smackdown's hit (29541): Kick cannot be deflected (DamageCalculator.hit_rules/1).
    {_caster, actions} = execute(15_997, [mob], 1)

    assert damage_actions(actions) == []

    assert payload(actions, :server_combat_log) == [
             encode(%ServerCombatLog{
               entry:
                 {:deflect,
                  %{
                    multi_hit: false,
                    cast_data: %{
                      caster_id: @player.guid,
                      target_id: mob.guid,
                      spell4_id: 29_541,
                      combat_result: 0
                    }
                  }}
             })
           ]
  end

  test "Relentless Strikes proxies to the spell that does the damage" do
    {caster, actions} = execute(@relentless_strikes, [])

    # 32078's Go goes out at once; the caster casts 70033 (not user-initiated) after 32078's
    # 266 ms effect delay, when it did when the Go waited for the delay, and 70033 executes like
    # any cast.
    assert [
             {:to_all, :server_spell_go, _},
             {:spell_success, 32078, []},
             {:cast_executed, 32078},
             {:recent_event, _player, 8},
             {:delayed_cast, 266, %{spell4_id: 70033} = request},
             # its ServerSpellFinish waits for the threshold window and for 70033 (#392)
             {:schedule_finish, _hold, _}
           ] = actions

    {caster, actions} = Caster.cast(caster, request, @player, 266)
    [id] = for {:schedule, _delay, id} <- actions, do: id

    mob = creature(1, ahead(2.0))
    {_caster, actions} = Caster.execute(caster, id, @player, 266, world([mob]))
    assert [{guid, amount}] = damage_actions(actions)
    assert guid == mob.guid
    # 70033: round(1000 x 0.25 x 0.2285 = 57.125) + 3 x 7.24 = 57 + 21.72 -> 78
    assert amount == 78
  end

  test "ranked Relentless Strikes grants energy once on a hit, deflect, or killing blow" do
    player = Map.put(@player, :class, 1)
    mob = creature(1, ahead(4.0))
    caster_guid = player.guid
    target_guid = mob.guid

    outcomes = [
      {:hit, mob, 9_999},
      {:deflect, %{mob | properties: %{101 => 1.0}}, 1},
      {:kill, %{mob | health: 1}, 9_999}
    ]

    # These damage spells all have two event slots linking the same energy grant.
    for spell4_id <- Enum.concat([70_037..70_040, 70_049..70_052, 70_058..70_061]),
        {outcome, target, roll} <- outcomes do
      world = world([target], roll)
      request = %{spell4_id: spell4_id, user_initiated: false}
      {caster, actions} = Caster.cast(Caster.new(), request, player, 0)
      assert [{at, id}] = for({:schedule, at, id} <- actions, do: {at, id})
      {caster, strike} = Caster.execute(caster, id, player, at, world)

      case outcome do
        :hit ->
          assert [{^target_guid, amount}] = damage_actions(strike)
          assert amount > 0 and amount < target.health

        :deflect ->
          assert damage_actions(strike) == []

          assert [{:avoided, ^target_guid, ^caster_guid, %{spell4_id: ^spell4_id}}] =
                   Enum.filter(landed(strike), &match?({:avoided, _, _, _}, &1))

        :kill ->
          assert damage_actions(strike) == [{target_guid, target.health}]
      end

      assert [{wait, child}] = for({:schedule, wait, id} <- strike, do: {wait, id})
      assert %{spell4: %{id: 79_652}} = caster.pending[child]

      # The target has become a corpse by the time the energy proxy executes.
      proxy_world =
        if outcome == :kill, do: world([%{target | health: 0, alive?: false}]), else: world

      {_caster, grant} = Caster.execute(caster, child, player, at + wait, proxy_world)

      refute Enum.any?(strike ++ grant, &match?({:delayed_cast, _, _}, &1))
      refute Enum.any?(grant, &match?({:schedule, _, _}, &1))

      gains = for {:modify_vital, guid, 6, amount} <- landed(strike ++ grant), do: {guid, amount}

      assert gains == [{caster_guid, 150}],
             "unexpected energy grant for #{spell4_id} on #{outcome}"
    end
  end

  test "Smackdown's main damage proxy inherits its melee category at every rank" do
    player = %{@player | level: 10, properties: %{35 => 105.0}}
    raging = %{player | properties: Map.put(player.properties, 138, 1.05)}
    mob = creature(1, ahead(2.0), %{level: 10, health: 1_000, max_health: 1_000})
    world = world([mob])

    for {child, tier} <- Enum.with_index(@smackdown_children, 1) do
      {:ok, %{id: rank}} = Store.get_spell4_for_tier(@smackdown, tier)
      effect = Enum.find(Store.get_spell4_effects(child), &(&1.effectType == 8))
      base = DamageCalculator.base_value(player, mob, effect)
      plain = proxy_damage(rank, child, player, mob.guid, world)
      boosted = proxy_damage(rank, child, raging, mob.guid, world)

      assert plain == trunc(base)
      assert boosted == trunc(base * 1.05)

      if tier == 1, do: assert({plain, boosted} == {74, 78})
    end

    # The same row is not globally melee and another melee root cannot opt it in.
    {:ok, effect} = Store.get(:spell4_effects, 177_365)

    for root <- [0, 32_078] do
      assert {:hit, %{adjusted_damage: 74}} =
               DamageCalculator.calculate(raging, mob, effect,
                 random: world.random,
                 root_spell4_id: root
               )
    end
  end

  defp proxy_damage(root, child, player, target, world) do
    {caster, actions} =
      Caster.cast(Caster.new(), %{spell4_id: root, target_id: target}, player, 0)

    [{at, cast_id}] = for {:schedule, at, id} <- actions, do: {at, id}
    {caster, actions} = Caster.execute(caster, cast_id, player, at, world)

    assert [{:delayed_cast, delay, %{root_spell4_id: ^root} = request}] =
             for({:delayed_cast, _, %{spell4_id: ^child}} = action <- actions, do: action)

    {caster, actions} = Caster.cast(caster, request, player, at + delay)
    [{wait, id}] = for {:schedule, wait, id} <- actions, do: {wait, id}
    {_caster, actions} = Caster.execute(caster, id, player, at + delay + wait, world)

    assert [{:damage, ^target, amount, %{spell4_id: ^child, root_spell4_id: ^root}}] =
             Enum.filter(landed(actions), &match?({:damage, _, _, _}, &1))

    amount
  end
end
