defmodule BezgelorWorld.Pvp.CombatStateZoneTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CombatCase
  alias BezgelorWorld.Spell.{AuraEffects, DamageCalculator, ThreatControl, Unit, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{CreatureCombat, Duels, PlayerAuras, PlayerResources, PvpHooks}

  defmodule Hit do
    use BezgelorWorld.Script, map: 1

    @impl true
    def on_signal(:hurt, {victim, attacker, amount}, _ctx),
      do: [{:hurt, victim, amount, attacker}]
  end

  @combat_casts [58_586, 33_272]
  @phantasmal_armor 32_823
  @pistol_shot 435
  @ignite 34_756
  # (the spell its cast puts on the target)
  @ignite_dot 34_754
  # Nano Virus' damage over time, put on by the proc of its debuff 39362 (hit result 6)
  @nano_dot 70_744
  @mending_probes_hot 41_334
  # Additional Nature Over Time, a primary-target damage tick without a direct hit.
  @npc_dot 25_206
  @breaching_fluff 54_378
  @mind_burst_base 19_019
  @mind_burst 32_809
  @plasma_blast_base 18_569
  @resource1 6
  @resource1_stat 3
  @resource1_max 10

  test "a second battleground Taunt stops reducing damage at the diminished deadline" do
    zone = start_zone()

    warriors =
      for id <- [1, 3] do
        enter(zone, connection(),
          id: id,
          position: {0.0, 0.0, 1.0},
          character: [class: 1, level: 20, faction_id: 166]
        )
      end

    enemy =
      enter(zone, connection(),
        id: 2,
        luck: false,
        health: 10_000,
        character: [level: 20, faction_id: 167]
      )

    bystander = enter(zone, connection(), id: 4, character: [level: 20, faction_id: 166])
    set_up_match(zone, %{1 => 0, 2 => 1, 3 => 0, 4 => 0})
    Instance.pvp(zone, {:state, :in_progress})

    [first, second] = warriors
    CombatCase.cast(zone, first, @plasma_blast_base, enemy)
    assert eventually(fn -> taunt_aura(zone, enemy, first) != nil end, 2_000)
    first_taunt = taunt_aura(zone, enemy, first)
    assert first_taunt.expires_at - first_taunt.applied_at == 5_000

    # Remove the first aura without resetting the target's application history,
    # so only the second Taunt can affect the checked damage.
    :sys.replace_state(via(zone), fn state ->
      {info, _, _} =
        PlayerAuras.remove(
          state.player_info[enemy],
          enemy,
          {:cast_id, first_taunt.cast_id},
          :dispelled
        )

      put_in(state.player_info[enemy], info)
    end)

    CombatCase.cast(zone, second, @plasma_blast_base, enemy)
    assert eventually(fn -> taunt_aura(zone, enemy, second) != nil end, 2_000)
    second_taunt = taunt_aura(zone, enemy, second)
    assert second_taunt.expires_at - second_taunt.applied_at == 3_750

    state = zone_state(zone)
    controls = ThreatControl.damage_auras(state.player_info[enemy].auras)
    attacker = %{guid: enemy, type: :player, level: 20, health: 1_000, properties: %{}}
    target = %{attacker | guid: bystander}

    effect = %{
      effectType: 8,
      damageType: 1,
      dataBits00: 1_065_353_216,
      parameterType00: 10,
      parameterValue00: 40.0
    }

    random = fn
      95, 103 -> 100
      1, 10_000 -> 9_999
    end

    assert {:hit, %{adjusted_damage: baseline}} =
             DamageCalculator.calculate(attacker, target, effect, random: random)

    assert baseline > 0

    opts = [random: random, threat_control: controls]
    cast_at = second_taunt.applied_at

    assert {:hit, %{adjusted_damage: reduced}} =
             DamageCalculator.calculate(attacker, target, effect, [now: cast_at + 3_749] ++ opts)

    assert reduced == round(baseline * 0.75)

    assert {:hit, %{adjusted_damage: ^baseline}} =
             DamageCalculator.calculate(attacker, target, effect, [now: cast_at + 4_000] ++ opts)
  end

  test "enemy health damage admits Spectral Form and Fixation in battleground combat" do
    zone = start_zone(scripts: [{:map, :all, Hit, nil}])
    esper = enter(zone, connection(), id: 1, character: [class: 3, level: 20, faction_id: 166])
    enemy = enter(zone, connection(), id: 2, character: [faction_id: 167])
    teammate = enter(zone, connection(), id: 3, character: [faction_id: 166])

    set_up_match(zone)

    Instance.pvp(zone, {:state, :preparation})
    hit(zone, esper, enemy)
    assert combatants(zone) == MapSet.new()

    Instance.pvp(zone, {:state, :in_progress})
    hit(zone, esper, teammate)
    hit(zone, esper, enemy, 0)
    assert combatants(zone) == MapSet.new()

    for spell <- @combat_casts do
      assert %{prerequisiteIdCasterCast: 903} = Store.get_spell4_casting(spell)
      cast(zone, esper, spell)
      assert refused_cast() == {spell, 0x97}
    end

    hit(zone, esper, enemy)
    assert combatants(zone) == MapSet.new([esper, enemy])

    for spell <- @combat_casts do
      cast(zone, esper, spell)
      await_spell_start(spell)
    end

    expire_pvp_hits(zone, esper, enemy)
    assert eventually(fn -> combatants(zone) == MapSet.new() end, 2_000)
  end

  for {resource, class} <- [{"Volatility", 2}, {"Psi", 3}],
      combat <- [:creature, :battleground] do
    test "#{resource} decays from the later gain or #{combat} combat exit" do
      zone = start_zone(scripts: [{:map, :all, Hit, nil}])

      player =
        enter(zone, connection(), id: 1, character: [class: unquote(class), faction_id: 166])

      finish_combat = start_builder_combat(zone, player, unquote(combat))
      assert eventually(fn -> MapSet.member?(combatants(zone), player) end, 2_000)

      cap = raise_builder_cap(zone, player)
      initial = cap / 2
      Instance.change_vital(zone, player, @resource1, initial)
      info = zone_state(zone).player_info[player]
      assert info.vitals[@resource1] == initial
      assert is_integer(info.resource_gained_at)
      assert info[:left_combat_at] == nil

      # Separate the two events without waiting in combat. The usual zone tick
      # still has to observe the exit and record its time.
      gain_at = info.resource_gained_at - 2_000
      put_builder_clock(zone, player, :resource_gained_at, gain_at)

      assert zone_state(zone)
             |> builder_tick(player, gain_at, 3_500, 4)
             |> builder_balance(player) == initial

      assert resource_updates(player) == []

      exiting_at = now_ms()
      finish_combat.()
      assert eventually(fn -> combatants(zone) == MapSet.new() end, 2_000)
      state = zone_state(zone)
      info = state.player_info[player]
      assert info.left_combat_at >= exiting_at
      assert info.resource_gained_at == gain_at
      assert_decay_ticks(state, player, info.left_combat_at, initial, cap)

      # This grant goes over the cap, but the part that fits starts a new clock.
      exit_at = info.left_combat_at - 2_000
      put_builder_clock(zone, player, :left_combat_at, exit_at)
      Instance.change_vital(zone, player, @resource1, cap)
      info = zone_state(zone).player_info[player]
      assert info.vitals[@resource1] == cap
      assert info.resource_gained_at > exit_at
      assert info.resource_gained_at > gain_at

      # Give no-op grants their own millisecond, and really refill some Dash.
      gain_at = info.resource_gained_at - 100
      put_builder_clock(zone, player, :resource_gained_at, gain_at)
      Instance.change_vital(zone, player, @resource1, 1)
      assert zone_state(zone).player_info[player].resource_gained_at == gain_at

      Instance.change_vital(zone, player, Vital.dash(), -100)
      dash = zone_state(zone).player_info[player].vitals[Vital.dash()]
      Instance.change_vital(zone, player, Vital.dash(), 50)

      state = zone_state(zone)
      assert state.players_in_combat == MapSet.new()
      assert state.player_info[player].vitals[Vital.dash()] >= dash + 50
      assert state.player_info[player].resource_gained_at == gain_at
      assert state.player_info[player].left_combat_at == exit_at
      assert_decay_ticks(state, player, gain_at, cap, cap)
    end
  end

  for pool <- [:absorb, :shield] do
    test "fully #{pool}-absorbed hits start and refresh PvP combat without health damage" do
      pool = unquote(pool)
      zone = start_zone()

      esper =
        enter(zone, connection(),
          id: 1,
          luck: false,
          position: {3.0, 0.0, 0.0},
          character: [class: 3, level: 20, faction_id: 166]
        )

      enemy = enter(zone, connection(), id: 2, character: [class: 7, faction_id: 167])
      :ok = disable_multi_hit_for_shield(zone, enemy, pool)
      set_up_match(zone)
      establish_pool(zone, esper, pool)
      Instance.pvp(zone, {:state, :in_progress})
      assert combatants(zone) == MapSet.new()

      {:ok, %{health: health}} = Instance.get_entity(zone, esper)

      first_hit_at = fully_absorbed_shot(zone, esper, enemy, pool)
      assert combatants(zone) == MapSet.new([esper, enemy])
      assert last_hit_at(zone, enemy) == first_hit_at

      second_hit_at = fully_absorbed_shot(zone, esper, enemy, pool)
      assert second_hit_at > first_hit_at
      assert last_hit_at(zone, enemy) == second_hit_at

      assert_no_health_damage(zone, esper, health)

      for spell <- @combat_casts do
        cast(zone, esper, spell)
        await_spell_start(spell)
      end
    end
  end

  for pool <- [:absorb, :shield] do
    test "Tier 8 Gamma Rays refunds an Actuator when the #{pool} pool takes all the damage" do
      pool = unquote(pool)
      zone = start_zone()

      defender =
        enter(zone, connection(),
          id: 1,
          luck: false,
          position: CombatCase.ahead({0.0, 0.0, 0.0}, 0.0, 3.0),
          character: [class: 3, level: 50, faction_id: 166]
        )

      medic = enter(zone, connection(), id: 2, character: [class: 4, level: 50, faction_id: 167])
      :ok = disable_multi_hit_for_shield(zone, medic, pool)
      set_up_match(zone)
      establish_pool(zone, defender, pool)
      Instance.pvp(zone, {:state, :in_progress})

      cast(zone, medic, 52_081)

      assert eventually(
               fn ->
                 zone_state(zone).player_info[medic]
                 |> Map.get(:auras, %{})
                 |> Map.values()
                 |> Enum.any?(&(&1.effect_id == 212_574))
               end,
               2_000
             )

      {:ok, %{health: health}} = Instance.get_entity(zone, defender)
      assert builder_balance(zone_state(zone), medic) == 4.0
      before = pool_left(zone, defender, pool)

      cast(zone, medic, 52_427, defender)
      wait_for_pool_spend(zone, defender, pool, before)

      assert_no_health_damage(zone, defender, health)
      assert builder_balance(zone_state(zone), medic) == 3.0
    end
  end

  test "fully absorbed Ignite ticks start and refresh combat without health damage" do
    zone = start_zone()

    esper =
      enter(zone, connection(),
        id: 1,
        luck: false,
        position: {0.0, 0.0, -3.0},
        character: [class: 3, level: 20, faction_id: 166]
      )

    enemy = enter(zone, connection(), id: 2, character: [class: 7, level: 4, faction_id: 167])
    set_up_match(zone)
    establish_pool(zone, esper, :absorb)
    Instance.pvp(zone, {:state, :in_progress})
    assert combatants(zone) == MapSet.new()

    {:ok, %{health: health}} = Instance.get_entity(zone, esper)
    initial_absorb = pool_left(zone, esper, :absorb)
    cast(zone, enemy, @ignite, esper)

    # Ignite's base cast proxies its DoT. Only the ticks do damage here.
    first_tick_at = wait_for_pool_spend(zone, esper, :absorb, initial_absorb)
    assert combatants(zone) == MapSet.new([esper, enemy])
    assert last_hit_at(zone, enemy) == first_tick_at

    remaining = pool_left(zone, esper, :absorb)
    second_tick_at = wait_for_pool_spend(zone, esper, :absorb, remaining)
    assert second_tick_at > first_tick_at
    assert last_hit_at(zone, enemy) == second_tick_at
    assert_no_health_damage(zone, esper, health)

    for spell <- @combat_casts do
      cast(zone, esper, spell)
      await_spell_start(spell)
    end
  end

  test "Ignite spends the absorb seen at tick start even if it expires during the tick" do
    {zone, esper, enemy, ally, strong} = overlapping_absorbs()
    %{effect_unique_id: owner} = absorb_aura(zone, esper, esper)
    %{effect_unique_id: backup} = absorb_aura(zone, esper, ally)

    :ok = Instance.update_entity_position(zone, esper, {0.0, 0.0, -3.0})
    cast(zone, enemy, @ignite, esper)

    ignite_tick? = fn aura -> match?(%{caster_guid: ^enemy, next_tick_at: _}, aura) end

    assert eventually(
             fn ->
               Enum.any?(Map.values(zone_state(zone).player_info[esper].auras), ignite_tick?)
             end,
             2_000
           )

    probe = make_ref()

    # The creature span starts after the zone captures the tick time. Hold this
    # one tick there until the owning pool has expired in monotonic time.
    :ok =
      :telemetry.attach(
        probe,
        [:bezgelor, :zone, :creature_tick, :start],
        fn _, _, _, key ->
          if expiry = Process.delete(key) do
            Process.sleep(max(expiry - System.monotonic_time(:millisecond) + 1, 0))
          end
        end,
        probe
      )

    on_exit(fn -> :telemetry.detach(probe) end)

    state =
      :sys.replace_state(via(zone), fn state ->
        %{effect_unique_id: ignite} =
          Enum.find(Map.values(state.player_info[esper].auras), ignite_tick?)

        now = System.monotonic_time(:millisecond)
        expiry = now + 250

        state =
          state
          |> put_in([:player_info, esper, :auras, ignite, :next_tick_at], now)
          |> put_in([:player_info, esper, :auras, owner, :expires_at], expiry)
          |> put_in([:player_info, esper, :absorbs, owner, :expires_at], expiry)
          |> put_in([:player_info, esper, :absorbs, backup, :amount], 1)

        Process.put(probe, expiry)
        {:noreply, state} = Instance.handle_info({:creature_tick, 1}, state)
        state
      end)

    assert %{^owner => %{amount: remaining}, ^backup => %{amount: 1}} =
             state.player_info[esper].absorbs

    assert remaining < strong
  end

  test "a same-faction duel Ignite tick spends the absorb it reports" do
    zone = start_zone()
    esper = periodic_defender(zone, 167)
    enemy = enter(zone, connection(), id: 2, character: [class: 7, level: 4, faction_id: 167])

    Instance.set_target(zone, enemy, esper)
    Instance.duel(zone, enemy, :initiate)
    await_packet(:server_duel_challenge)
    Instance.duel(zone, esper, :accept)
    await_packet(:server_duel_countdown)

    duel = Duels.duel_of(zone_state(zone).duels, enemy)
    send(GenServer.whereis(via(zone)), {:duel_timer, duel.id, :countdown})
    await_packet(:server_duel_start)

    establish_pool(zone, esper, :absorb)
    initial_absorb = pool_left(zone, esper, :absorb)
    assert {:ok, %{health: health}} = Instance.get_entity(zone, esper)
    cast(zone, enemy, @ignite, esper)

    assert_periodic_absorb_debit(zone, esper, initial_absorb, health)
  end

  test "Fissure refunds the paid cast that ends an active duel" do
    zone = start_zone()

    opponent =
      enter(zone, connection(),
        id: 1,
        luck: false,
        health: 50_000,
        position: CombatCase.ahead({0.0, 0.0, 0.0}, 0.0, 3.0),
        character: [level: 50, faction_id: 167]
      )

    medic = enter(zone, connection(), id: 2, character: [class: 4, level: 50, faction_id: 167])
    Instance.set_target(zone, medic, opponent)
    Instance.duel(zone, medic, :initiate)
    await_packet(:server_duel_challenge)
    Instance.duel(zone, opponent, :accept)
    await_packet(:server_duel_countdown)

    duel = Duels.duel_of(zone_state(zone).duels, medic)
    send(GenServer.whereis(via(zone)), {:duel_timer, duel.id, :countdown})
    await_packet(:server_duel_start)
    assert MapSet.member?(combatants(zone), medic)

    cast(zone, medic, 60_099, opponent)

    assert eventually(
             fn ->
               info = zone_state(zone).player_info[medic]
               info.caster.pending == %{} and
                 Enum.any?(Map.values(info.auras), &(&1.spell4_id == 70_598))
             end,
             4_000
           )

    :ok = Instance.update_entity(zone, opponent, &%{&1 | health: 3})
    assert builder_balance(zone_state(zone), medic) == 4.0

    cast(zone, medic, 29_874, opponent)
    # Require the refund child before the duel result. A regen tick after combat
    # could otherwise change the balance before the test process sees the result.
    await_spell_start(70_602, 4_000)
    await_packet(:server_duel_result, 4_000)
    refute MapSet.member?(combatants(zone), medic)
    # The refund proxy has a 60 ms delay. One resource regen tick grants less
    # than a whole Actuator, so it cannot reach 3.0 alone within this window.
    assert eventually(fn -> builder_balance(zone_state(zone), medic) >= 3.0 end, 500)
  end

  test "an NPC damage-over-time tick spends the absorb it reports outside PvP" do
    zone = start_zone()
    esper = periodic_defender(zone, 167)
    {:ok, enemy} = Instance.spawn_creature(zone, 1, {0.0, 0.0, 0.0})

    :ok =
      Instance.update_creature(zone, enemy, fn creature ->
        creature
        |> Map.put(:spawn_def, %{faction1: 170, faction2: 170, entity_type: 0})
        |> Map.put(:script_flags, %{passive: true})
      end)

    establish_pool(zone, esper, :absorb)
    initial_absorb = pool_left(zone, esper, :absorb)
    assert {:ok, %{health: health}} = Instance.get_entity(zone, esper)

    {:ok, spell4} = Store.get(:spells, @npc_dot)
    [effect] = Store.get_spell4_effects(@npc_dot)
    caster = Unit.from_creature(Instance.get_creature(zone, enemy))

    aura =
      AuraEffects.aura(effect, System.unique_integer([:positive]), spell4, caster, %{
        periodic: %{effect: effect, spell4: spell4, caster: caster, tick_ms: effect.tickTime}
      })

    # Install an already-due tick so this exercises the zone's NPC damage path
    # independently of creature cast admission.
    :sys.replace_state(via(zone), fn state ->
      now = System.monotonic_time(:millisecond)

      {info, _, _} = PlayerAuras.apply(state.player_info[esper], esper, aura, now - effect.tickTime)
      state = put_in(state.player_info[esper], info)
      {:noreply, state} = Instance.handle_info({:creature_tick, 1}, state)
      state
    end)

    assert {0, 0, absorbed} = await_damage_log(enemy, esper, @npc_dot, 3)
    assert absorbed > 0
    assert pool_left(zone, esper, :absorb) == initial_absorb - absorbed
    assert {:ok, %{health: ^health}} = Instance.get_entity(zone, esper)
  end

  test "an existing Ignite tick cannot spend an absorb during a battleground truce" do
    zone = start_zone()
    esper = periodic_defender(zone)
    enemy = enter(zone, connection(), id: 2, character: [class: 7, level: 4, faction_id: 167])

    set_up_match(zone)
    establish_pool(zone, esper, :absorb)
    Instance.pvp(zone, {:state, :in_progress})
    assert {:ok, %{health: health}} = Instance.get_entity(zone, esper)
    cast(zone, enemy, @ignite, esper)

    tick = fn state ->
      Enum.find(Map.values(state.player_info[esper].auras), fn aura ->
        match?(%{caster_guid: ^enemy, next_tick_at: _}, aura)
      end)
    end

    assert eventually(fn -> tick.(zone_state(zone)) != nil end, 2_000)
    test = self()

    state =
      :sys.replace_state(via(zone), fn state ->
        %{effect_unique_id: id} = tick.(state)
        now = System.monotonic_time(:millisecond)

        state =
          state
          |> PvpHooks.set_truce(true)
          |> put_in([:player_info, esper, :auras, id, :next_tick_at], now)

        send(test, {:truce_tick, now, state.player_info[esper].absorbs})
        {:noreply, after_tick} = Instance.handle_info({:creature_tick, 1}, state)
        after_tick
      end)

    assert_received {:truce_tick, now, absorbs}
    assert tick.(state).next_tick_at > now
    assert state.player_info[esper].absorbs == absorbs
    assert state.entities[esper].health == health
  end

  test "a truce stops an existing Ignite tick before it spends shield or reports damage" do
    zone = start_zone()
    esper = periodic_defender(zone)
    enemy = enter(zone, connection(), id: 2, character: [class: 7, level: 4, faction_id: 167])

    :ok = disable_multi_hit_for_shield(zone, enemy, :shield)
    set_up_match(zone)
    establish_pool(zone, esper, :shield)
    Instance.pvp(zone, {:state, :in_progress})
    shield = pool_left(zone, esper, :shield)
    assert {:ok, %{health: health}} = Instance.get_entity(zone, esper)
    cast(zone, enemy, @ignite, esper)

    %{effect_unique_id: id, cast_id: cast_id, periodic: %{tick_ms: tick_ms}} =
      await_periodic_aura(zone, esper, enemy)

    {state, _before, at} = force_periodic_tick(zone, esper, id, true)

    assert state.player_info[esper].auras[id].next_tick_at == at + tick_ms
    assert state.player_info[esper].shield == shield
    assert_no_health_damage(zone, esper, health)
    assert state.players_in_combat == MapSet.new()
    assert state.player_info[esper][:last_pvp_hit_at] == nil
    assert state.player_info[enemy][:last_pvp_hit_at] == nil

    refute_received {:sent, :server_spell_effect_result_announce,
                     <<^cast_id::little-32, _::binary>>, _}

    refute_received {:sent, :server_combat_log, <<_::2, 3::6, _::binary>>, _}

    {state, _before, _at} = force_periodic_tick(zone, esper, id, false)

    assert_receive {:sent, :server_spell_effect_result_announce,
                    <<^cast_id::little-32, _::binary>> = impact, :ok}

    assert %{target_id: ^esper, results: [%{shield_absorb_amount: spent}]} =
             SpellPacketDecode.effect_result_announce(impact)

    assert spent > 0
    assert state.player_info[esper].shield == shield - spent
    assert_no_health_damage(zone, esper, health)
    assert state.players_in_combat == MapSet.new([esper, enemy])
  end

  test "a truce stops an Ignite tick that would otherwise deal damage, heal, and fire a proc" do
    zone = start_zone()
    esper = periodic_defender(zone)
    enemy = enter(zone, connection(), id: 2, character: [class: 7, level: 4, faction_id: 167])
    proc_id = System.unique_integer([:positive])

    :ok = set_multi_hit(zone, enemy, 0.0)

    :ok =
      Instance.update_entity(zone, enemy, fn entity ->
        # Give this DoT enough lifesteal to heal its wounded caster.
        %{entity | health: 500, properties: Map.put(entity.properties, 25, 5_000.0)}
      end)

    set_up_match(zone)
    Instance.pvp(zone, {:state, :in_progress})

    :sys.replace_state(via(zone), fn state ->
      proc = %{trigger: 16, chance: 1.0, spell4_id: @phantasmal_armor, target: 9, fired: 0}
      aura = AuraEffects.aura(%{id: proc_id}, proc_id, %{id: 0}, %{guid: esper}, %{proc: proc})

      now = System.monotonic_time(:millisecond)
      {info, _, _} = PlayerAuras.apply(state.player_info[esper], esper, aura, now)
      put_in(state.player_info[esper], %{info | shield: 0})
    end)

    cast(zone, enemy, @ignite, esper)
    %{effect_unique_id: id} = await_periodic_aura(zone, esper, enemy)
    {state, before, _at} = force_periodic_tick(zone, esper, id, true)

    assert_no_health_damage(zone, esper, before[esper].health)

    assert {state.entities[enemy].health, state.player_info[esper].auras[proc_id].proc.fired} ==
             {health_after_passive_regen(before[enemy]), 0}

    refute_received {:sent, :server_combat_log, <<_::2, 3::6, _::binary>>, _}
    refute_received {:sent, :server_combat_log, <<_::2, 9::6, _::binary>>, _}

    {state, before, _at} = force_periodic_tick(zone, esper, id, false)

    lost = before[esper].health - state.entities[esper].health
    assert lost > 0
    assert state.entities[enemy].health > before[enemy].health
    assert state.player_info[esper].auras[proc_id].proc.fired == 1
    assert_receive {:sent, :server_combat_log, <<_::2, 9::6, _::binary>>, :ok}

    assert %{stats: %{1 => %{damage_received: ^lost}, 2 => %{damage: ^lost}}} =
             Instance.pvp_info(zone)
  end

  test "a damage tick is never deflected and fires no avoidance proc" do
    {zone, defender, attacker} = periodic_proc_players(%{101 => 1.0})
    matched = add_tick_listener(zone, defender, 51, @npc_dot)
    dot = install_proc_damage_tick(zone, defender, attacker, 0.0, 0)

    {state, _before, _at} = force_periodic_tick(zone, defender, dot, false)
    assert {amount, _, _} = await_damage_log(attacker, defender, @npc_dot, 3)
    assert amount > 0
    assert state.player_info[defender].auras[matched].proc.fired == 0
    refute_received {:sent, :server_combat_log, <<_::2, 17::6, _::binary>>, _}
  end

  test "damage over time deflected as it is put on fires its defender's matching avoidance proc" do
    {zone, defender, attacker} = periodic_proc_players(%{101 => 1.0})
    set_up_match(zone)
    Instance.pvp(zone, {:state, :in_progress})
    matched = add_tick_listener(zone, defender, 51, @ignite_dot)
    unrelated = add_tick_listener(zone, defender, 51, @pistol_shot)
    cast(zone, attacker, @ignite, defender)

    assert_receive {:sent, :server_combat_log, <<_::2, 17::6, _::binary>>, :ok}, 5_000
    auras = :sys.get_state(via(zone)).player_info[defender].auras
    assert auras[matched].proc.fired == 1
    assert auras[unrelated].proc.fired == 0
    refute Enum.any?(auras, fn {_id, aura} -> aura.spell4_id == @ignite_dot end)
  end

  test "damage over time that an attacker's own proc put on fires no avoidance proc when it is deflected" do
    {zone, defender, attacker} = periodic_proc_players(%{101 => 1.0})
    matched = add_tick_listener(zone, defender, 51, @nano_dot)
    fired = fn -> :sys.get_state(via(zone)).player_info[defender].auras[matched].proc.fired end

    # (the proc that puts it on, as its debuff holds it)
    id = System.unique_integer([:positive])
    proc = %{trigger: 999, chance: 1.0, spell4_id: @nano_dot, target: 9, times: 10, fired: 0}
    buff = AuraEffects.aura(%{id: id}, id, %{id: 0}, %{guid: attacker}, %{proc: proc})
    install_tick_aura(zone, attacker, buff)

    put_on = fn ->
      Instance.cast_spell(zone, attacker, %{spell4_id: @nano_dot, target_id: defender, client_cast_id: 1, user_initiated: false})
      assert_receive {:sent, :server_combat_log, <<_::2, 17::6, _::binary>> = packet, :ok}, 5_000
      # (both players have this connection, so it is sent twice)
      assert_receive {:sent, :server_combat_log, ^packet, :ok}
      assert {:ok, 17, reader} = PacketReader.read_bits(PacketReader.new(packet), 6)
      assert {:ok, 0, reader} = PacketReader.read_bits(reader, 1)
      assert {:ok, ^attacker, reader} = PacketReader.read_uint32(reader)
      assert {:ok, ^defender, reader} = PacketReader.read_uint32(reader)
      assert {:ok, @nano_dot, _reader} = PacketReader.read_bits(reader, 18)
      auras = :sys.get_state(via(zone)).player_info[defender].auras
      refute Enum.any?(auras, fn {_id, aura} -> aura.spell4_id == @nano_dot end)
    end

    put_on.()
    assert fired.() == 0

    # without that proc it is an attack like any other
    :sys.replace_state(via(zone), fn state ->
      update_in(state.player_info[attacker].auras, &Map.delete(&1, buff.effect_unique_id))
    end)

    put_on.()
    assert fired.() == 1
  end

  test "a critical damage tick lands without firing the caster's direct-critical proc" do
    {zone, defender, attacker} = periodic_proc_players(%{})
    critical = add_tick_listener(zone, attacker, 145, @npc_dot)
    damage = add_tick_listener(zone, attacker, 12, @npc_dot)
    dot = install_proc_damage_tick(zone, defender, attacker, 1.0, 0)

    {state, _before, _at} = force_periodic_tick(zone, defender, dot, false)
    assert {amount, 0, 0} = await_damage_log(attacker, defender, @npc_dot, 3, 1)
    assert amount > 0
    assert state.player_info[attacker].auras[damage].proc.fired == 1
    assert state.player_info[attacker].auras[critical].proc.fired == 0
  end

  test "an allied Mending Probes tick still heals during a battleground truce" do
    zone = start_zone()
    esper = periodic_defender(zone)
    medic = enter(zone, connection(), id: 3, character: [class: 4, level: 20, faction_id: 166])

    set_up_match(zone)
    Instance.pvp(zone, {:state, :in_progress})
    cast(zone, medic, @mending_probes_hot, esper)

    %{effect_unique_id: id, periodic: %{kind: :heal, tick_ms: tick_ms}} =
      await_periodic_aura(zone, esper, medic)

    :ok = Instance.update_entity(zone, esper, &%{&1 | health: 500})

    {state, before, at} = force_periodic_tick(zone, esper, id, true)

    assert state.player_info[esper].auras[id].next_tick_at == at + tick_ms
    assert state.entities[esper].health > health_after_passive_regen(before[esper])
  end

  defp periodic_proc_players(defender_properties) do
    zone = start_zone()
    defender = periodic_defender(zone)
    attacker = enter(zone, connection(), id: 2, character: [class: 7, level: 20, faction_id: 167])

    :ok =
      Instance.update_entity(zone, defender, fn entity ->
        properties =
          Map.merge(%{33 => 0.0, 101 => 0.0, 43 => 0.0, 105 => 0.0}, defender_properties)

        %{
          entity
          | health: entity.max_health,
            properties: Map.merge(entity.properties, properties)
        }
      end)

    set_up_match(zone)
    Instance.pvp(zone, {:state, :in_progress})
    {zone, defender, attacker}
  end

  defp add_tick_listener(zone, player, trigger, source) do
    id = System.unique_integer([:positive])

    proc = %{
      trigger: trigger,
      chance: 1.0,
      spell4_id: @breaching_fluff,
      filter: {1, source},
      target: 9,
      cooldown_ms: 60_000,
      times: 10,
      fired: 0
    }

    aura = AuraEffects.aura(%{id: id}, id, %{id: 0}, %{guid: player}, %{proc: proc})
    install_tick_aura(zone, player, aura)
  end

  defp install_proc_damage_tick(zone, target, attacker, crit, root) do
    id = System.unique_integer([:positive])
    spell4 = %{id: @npc_dot}
    # A bare Damage row with a known positive base and a parked timer.
    effect = %{
      id: id,
      effectType: 8,
      damageType: 1,
      dataBits00: 0x3F80_0000,
      dataBits01: 200,
      durationTime: 60_000,
      tickTime: 30_000
    }

    caster = %{
      guid: attacker,
      type: :player,
      level: 20,
      health: 1_000,
      max_health: 1_000,
      properties: %{32 => 0.0, 104 => 0.0, 34 => 0.0, 102 => crit, 141 => 1.0}
    }

    aura =
      AuraEffects.aura(effect, id, spell4, caster, %{
        periodic: %{
          effect: effect,
          spell4: spell4,
          caster: caster,
          tick_ms: effect.tickTime,
          root_spell4_id: root
        }
      })

    install_tick_aura(zone, target, aura)
  end

  defp install_tick_aura(zone, target, aura) do
    :sys.replace_state(via(zone), fn state ->
      {info, _, _} = PlayerAuras.apply(state.player_info[target], target, aura, now_ms())
      put_in(state.player_info[target], info)
    end)

    aura.effect_unique_id
  end

  defp health_after_passive_regen(%{health: health, max_health: max_health}),
    do: min(health + max(div(max_health, 200), 1), max_health)

  defp await_periodic_aura(zone, target, caster) do
    find = fn ->
      auras = Map.get(zone_state(zone).player_info[target], :auras, %{})

      Enum.find(Map.values(auras), fn aura ->
        match?(%{caster_guid: ^caster, next_tick_at: next} when is_integer(next), aura)
      end)
    end

    assert eventually(fn -> find.() != nil end, 2_000)
    find.()
  end

  defp force_periodic_tick(zone, target, aura_id, truce?) do
    at = System.monotonic_time(:millisecond)
    delivered = make_ref()

    state =
      :sys.replace_state(via(zone), fn state ->
        state =
          state
          |> PvpHooks.set_truce(truce?)
          |> put_in([:player_info, target, :auras, aura_id, :next_tick_at], at)

        {:noreply, after_tick} = Instance.handle_info({:creature_tick, 1}, state)
        # Sent by the zone to the same connection, after any packets from the tick.
        connection = state.player_info[target].connection
        send(connection, {:periodic_tick_done, delivered, state.entities})
        after_tick
      end)

    assert_receive {:connection_message, {:periodic_tick_done, ^delivered, entities}}
    {state, entities, at}
  end

  defp periodic_defender(zone, faction \\ 166) do
    enter(zone, connection(),
      id: 1,
      luck: false,
      position: {0.0, 0.0, -3.0},
      character: [class: 3, level: 20, faction_id: faction]
    )
  end

  defp assert_periodic_absorb_debit(zone, esper, initial_absorb, health) do
    impact = await_packet(:server_spell_effect_result_announce, 5_000)

    assert %{target_id: ^esper, results: [%{adjusted_damage: 0, absorbed_amount: absorbed}]} =
             SpellPacketDecode.effect_result_announce(impact)

    assert absorbed > 0
    assert pool_left(zone, esper, :absorb) == initial_absorb - absorbed
    assert {:ok, %{health: ^health}} = Instance.get_entity(zone, esper)
  end

  test "a Multi-Hit spends the surviving absorb after its primary strike depletes the active one" do
    {zone, esper, enemy, ally, strong} = overlapping_absorbs()
    weak = absorb_aura(zone, esper, ally)
    spend_absorb(zone, esper, strong - 1)
    :ok = set_multi_hit(zone, enemy, 1.0)

    {:ok, %{health: health}} = Instance.get_entity(zone, esper)
    cast(zone, enemy, @pistol_shot, esper)

    impact = await_packet(:server_spell_effect_result_announce)

    assert %{
             target_id: ^esper,
             results: [
               %{
                 adjusted_damage: lost,
                 absorbed_amount: 1,
                 shield_absorb_amount: 0,
                 additional_results: []
               }
             ]
           } = SpellPacketDecode.effect_result_announce(impact)

    assert {0, 0, paid} = await_damage_log(enemy, esper, @pistol_shot, 6)
    assert lost > 0 and paid > 0
    assert absorb_aura(zone, esper, esper) == nil
    assert absorb_aura(zone, esper, ally) != nil
    assert pool_left(zone, esper, :absorb) == weak.absorb - paid
    assert {:ok, %{health: health_after}} = Instance.get_entity(zone, esper)
    assert health_after == health - lost
    assert %{stats: %{1 => %{damage_received: ^lost}, 2 => %{damage: ^lost}}} = Instance.pvp_info(zone)
  end

  test "cancelling a weaker absorb leaves the stronger pool to protect against a hit" do
    {zone, esper, enemy, ally, strong} = overlapping_absorbs()

    Instance.cancel_effect(zone, esper, absorb_aura(zone, esper, ally).cast_id)
    assert absorb_aura(zone, esper, ally) == nil
    assert pool_left(zone, esper, :absorb) == strong

    {:ok, %{health: health}} = Instance.get_entity(zone, esper)
    shield = pool_left(zone, esper, :shield)
    fully_absorbed_shot(zone, esper, enemy, :absorb)
    assert_no_health_damage(zone, esper, health)
    assert pool_left(zone, esper, :shield) == shield
  end

  test "cancelling the stronger absorb leaves the weaker pool to protect against a hit" do
    {zone, esper, enemy, ally, _strong} = overlapping_absorbs()
    weak = absorb_aura(zone, esper, ally)

    Instance.cancel_effect(zone, esper, absorb_aura(zone, esper, esper).cast_id)
    assert absorb_aura(zone, esper, esper) == nil
    assert absorb_aura(zone, esper, ally) != nil
    assert weak.absorb > 0
    assert pool_left(zone, esper, :absorb) == weak.absorb

    {:ok, %{health: health}} = Instance.get_entity(zone, esper)
    shield = pool_left(zone, esper, :shield)
    fully_absorbed_shot(zone, esper, enemy, :absorb)
    assert_no_health_damage(zone, esper, health)
    assert pool_left(zone, esper, :shield) == shield
  end

  test "depleting an absorb removes its owner and activates the surviving absorb" do
    {zone, esper, enemy, ally, strong} = overlapping_absorbs()
    weak = absorb_aura(zone, esper, ally)
    spend_absorb(zone, esper, strong - 1)
    :ok = set_multi_hit(zone, enemy, 0.0)

    cast(zone, enemy, @pistol_shot, esper)
    assert eventually(fn -> absorb_aura(zone, esper, esper) == nil end, 2_000)
    assert absorb_aura(zone, esper, ally) != nil
    assert weak.absorb > 0
    assert pool_left(zone, esper, :absorb) == weak.absorb
  end

  test "Mind Burst announces only the damage settled against the surviving absorb at impact" do
    # Observe Go directly, without waiting for the packet oracle before cancelling in flight.
    {zone, esper, enemy, ally, strong} = overlapping_absorbs(3, CombatCase.connection(:mind_burst))
    weak = absorb_aura(zone, esper, ally)
    owner = absorb_aura(zone, esper, esper)

    :sys.replace_state(via(zone), fn state ->
      put_in(state.player_info[esper].absorbs[weak.effect_unique_id].amount, 1)
    end)

    assert {:ok, %{health: before}} = Instance.get_entity(zone, esper)
    {cast_id, go} = launch_mind_burst(zone, enemy, esper)
    assert %{effects: effects} = Enum.find(go.targets, &(&1.unit_id == esper))

    damage_rows = for %{effectType: 8, id: id} <- Store.get_spell4_effects(@mind_burst), do: id

    assert [%{spell4_effect_id: damage_row, damage: nil}] =
             Enum.filter(effects, &(&1.spell4_effect_id in damage_rows))

    assert pool_left(zone, esper, :absorb) == strong

    Instance.cancel_effect(zone, esper, owner.cast_id)
    assert pool_left(zone, esper, :absorb) == 1

    # The client can only attach the result while the Go's cast still exists.
    assert_receive {:sent, :mind_burst, opcode, <<^cast_id::little-32, _::binary>> = impact}
                   when opcode in [:server_spell_effect_result_announce, :server_spell_finish],
                   3_000

    assert opcode == :server_spell_effect_result_announce

    assert %{
             server_unique_id: ^cast_id,
             spell4_effect_id: ^damage_row,
             target_id: ^esper,
             results: [
               %{
                 adjusted_damage: damage,
                 absorbed_amount: 1,
                 shield_absorb_amount: 0,
                 overkill_amount: 0,
                 additional_results: []
               }
             ]
           } = SpellPacketDecode.effect_result_announce(impact)

    assert damage > 0
    assert {:ok, %{health: health}} = Instance.get_entity(zone, esper)
    assert health == before - damage
    assert pool_left(zone, esper, :absorb) == 0

    assert_receive {:sent, :mind_burst, :server_spell_finish, <<^cast_id::little-32>>}, 2_000

    refute_received {:sent, :mind_burst, :server_spell_effect_result_announce,
                     <<^cast_id::little-32, _::binary>>}

    # The announce already supplies the primary damage log line (type 3, low six bits).
    refute_received {:sent, :mind_burst, :server_combat_log, <<_::2, 3::6, _::binary>>}
  end

  test "Mind Burst uses the defenses present at impact, not a shield broken in flight" do
    {zone, esper, enemy, _ally} = mind_burst_battleground()
    establish_pool(zone, esper, :shield)
    shield = pool_left(zone, esper, :shield)
    assert shield > 0
    assert pool_left(zone, esper, :absorb) == 0
    assert {:ok, %{health: before}} = Instance.get_entity(zone, esper)

    {cast_id, _go} = launch_mind_burst(zone, enemy, esper)
    assert pool_left(zone, esper, :shield) == shield

    :sys.replace_state(via(zone), fn state ->
      update_in(state.player_info[esper], fn info ->
        {info, _out} =
          PlayerResources.consume_shield(info, esper, shield, System.monotonic_time(:millisecond))

        info
      end)
    end)

    establish_pool(zone, esper, :absorb)
    spend_absorb(zone, esper, pool_left(zone, esper, :absorb) - 5)
    assert pool_left(zone, esper, :shield) == 0

    assert_receive {:sent, :mind_burst, :server_spell_effect_result_announce,
                    <<^cast_id::little-32, _::binary>> = impact},
                   3_000

    assert %{
             target_id: ^esper,
             results: [%{adjusted_damage: damage, absorbed_amount: 5, shield_absorb_amount: 0}]
           } =
             SpellPacketDecode.effect_result_announce(impact)

    assert damage > 0
    assert pool_left(zone, esper, :absorb) == 0
    assert {:ok, %{health: health}} = Instance.get_entity(zone, esper)
    assert health == before - damage
  end

  test "a battleground truce stops an in-flight hit before it reports damage or spends fresh defenses" do
    {zone, esper, enemy, _ally} = mind_burst_battleground()
    assert pool_left(zone, esper, :absorb) == 0
    assert {:ok, %{health: health}} = Instance.get_entity(zone, esper)

    {cast_id, _go} = launch_mind_burst(zone, enemy, esper)
    :sys.replace_state(via(zone), &PvpHooks.set_truce(&1, true))
    establish_pool(zone, esper, :absorb)
    fresh = absorb_aura(zone, esper, esper).absorb

    assert_receive {:sent, :mind_burst, :server_spell_finish, <<^cast_id::little-32>>}, 3_000

    refute_received {:sent, :mind_burst, :server_spell_effect_result_announce,
                     <<^cast_id::little-32, _::binary>>}

    refute_received {:sent, :mind_burst, :server_combat_log, <<_::2, 3::6, _::binary>>}
    assert pool_left(zone, esper, :absorb) == fresh
    assert_no_health_damage(zone, esper, health)
  end

  defp mind_burst_battleground do
    {zone, _, _, _} = players = participants(3, CombatCase.connection(:mind_burst))
    set_up_match(zone)
    Instance.pvp(zone, {:state, :in_progress})
    players
  end

  defp launch_mind_burst(zone, enemy, esper) do
    :ok = set_multi_hit(zone, enemy, 0.0)
    :ok = Instance.update_entity_position(zone, esper, {0.0, 0.0, -15.0})
    Instance.change_vital(zone, enemy, 6, 1)
    assert %{vitals: %{6 => psi}} = Instance.spell_state(zone, enemy)
    assert psi >= 1

    Instance.cast_spell(zone, enemy, %{
      spell4_base_id: @mind_burst_base,
      target_id: esper,
      client_cast_id: @mind_burst,
      confirm_cast: true
    })

    assert_receive {:sent, :mind_burst, :server_spell_confirm_cast,
                    <<@mind_burst::little-32, cast_id::little-32, _::binary>>},
                   2_000

    assert_receive {:sent, :mind_burst, :server_spell_go,
                    <<^cast_id::little-32, _::binary>> = go},
                   2_000

    go = SpellPacketDecode.go(go)
    assert esper in go.target_ids
    {cast_id, go}
  end

  defp await_damage_log(caster, target, spell, type, result \\ nil) do
    reader = PacketReader.new(await_packet(:server_combat_log))

    with {:ok, ^type, reader} <- PacketReader.read_bits(reader, 6),
         {:ok, damage, reader} <- PacketReader.read_uint32(reader),
         {:ok, _raw, reader} <- PacketReader.read_uint32(reader),
         {:ok, shield, reader} <- PacketReader.read_uint32(reader),
         {:ok, absorbed, reader} <- PacketReader.read_uint32(reader),
         {:ok, _overkill, reader} <- PacketReader.read_uint32(reader),
         {:ok, _glance, reader} <- PacketReader.read_uint32(reader),
         {:ok, _flags_and_types, reader} <- PacketReader.read_bits(reader, 14),
         {:ok, ^caster, reader} <- PacketReader.read_uint32(reader),
         {:ok, ^target, reader} <- PacketReader.read_uint32(reader),
         {:ok, ^spell, reader} <- PacketReader.read_bits(reader, 18),
         {:ok, combat_result, _reader} <- PacketReader.read_bits(reader, 4),
         true <- is_nil(result) or result == combat_result do
      {damage, shield, absorbed}
    else
      _ -> await_damage_log(caster, target, spell, type, result)
    end
  end

  defp overlapping_absorbs(enemy_class \\ 7, enemy_connection \\ nil) do
    {zone, esper, enemy, ally} = participants(enemy_class, enemy_connection)

    :sys.replace_state(via(zone), fn state ->
      put_in(state.player_info[esper].properties[36], 5_000.0)
    end)

    set_up_match(zone)
    establish_pool(zone, esper, :absorb)
    strong = pool_left(zone, esper, :absorb)

    cast(zone, ally, @phantasmal_armor, esper)
    assert eventually(fn -> absorb_aura(zone, esper, ally) != nil end, 2_000)
    assert pool_left(zone, esper, :absorb) == strong

    Instance.pvp(zone, {:state, :in_progress})
    {zone, esper, enemy, ally, strong}
  end

  defp participants(enemy_class, enemy_connection) do
    zone = start_zone()

    esper =
      enter(zone, connection(),
        id: 1,
        luck: false,
        position: {3.0, 0.0, 0.0},
        character: [class: 3, level: 20, faction_id: 166]
      )

    enemy =
      enter(zone, enemy_connection || connection(),
        id: 2,
        character: [class: enemy_class, faction_id: 167]
      )

    ally = enter(zone, connection(), id: 3, character: [class: 3, level: 20, faction_id: 166])
    {zone, esper, enemy, ally}
  end

  defp absorb_aura(zone, target, caster) do
    zone_state(zone).player_info[target].auras
    |> Map.values()
    |> Enum.find(&(&1.type == 29 and &1.caster_guid == caster))
  end

  defp taunt_aura(zone, target, caster) do
    zone_state(zone).player_info[target]
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.find(&(&1[:cc_state] == 13 and &1.caster_guid == caster))
  end

  defp set_up_match(zone, teams \\ %{1 => 0, 2 => 1, 3 => 0}) do
    Instance.pvp(zone, {
      :setup,
      %{
        match_id: 61,
        map_id: 27,
        world_id: 797,
        teams: teams,
        names: %{1 => "Esper", 2 => "Enemy", 3 => "Teammate"},
        prep_ms: 1_000,
        match_ms: 60_000,
        wave_ms: 30_000
      }
    })
  end

  defp hit(zone, victim, attacker, amount \\ 10),
    do: trigger(zone, "Hit", :on_signal, [:hurt, {victim, attacker, amount}])

  defp start_builder_combat(zone, player, :creature) do
    {:ok, creature} = Instance.spawn_creature(zone, 1, {0.0, 0.0, 0.0})
    :ok = Instance.update_creature(zone, creature, &Map.put(&1, :auto_attack, false))
    :ok = Instance.creature_enter_combat(zone, creature, player)

    fn ->
      assert {:ok, :killed, _} = Instance.damage_creature(zone, creature, player, 1_000_000)
    end
  end

  defp start_builder_combat(zone, player, :battleground) do
    enemy = enter(zone, connection(), id: 2, character: [faction_id: 167])
    set_up_match(zone, %{1 => 0, 2 => 1})
    Instance.pvp(zone, {:state, :in_progress})
    hit(zone, player, enemy)
    assert combatants(zone) == MapSet.new([player, enemy])

    fn -> expire_pvp_hits(zone, player, enemy) end
  end

  defp expire_pvp_hits(zone, player, enemy) do
    expired_at = now_ms() - CreatureCombat.threat_timeout_ms() - 1

    :sys.replace_state(via(zone), fn state ->
      state
      |> put_in([:player_info, player, :last_pvp_hit_at], expired_at)
      |> put_in([:player_info, enemy, :last_pvp_hit_at], expired_at)
    end)
  end

  defp raise_builder_cap(zone, player) do
    id = System.unique_integer([:positive])

    modifier = %{
      property: @resource1_max,
      flat: 10.0,
      percentage: 0.0,
      per_level: 0.0,
      priority: 0
    }

    aura = AuraEffects.aura(%{id: id}, id, %{id: 0}, %{guid: player}, %{modifier: modifier})

    state =
      :sys.replace_state(via(zone), fn state ->
        {info, _, _} = PlayerAuras.apply(state.player_info[player], player, aura, now_ms())
        put_in(state.player_info[player], info)
      end)

    state.player_info[player].properties[@resource1_max] + modifier.flat
  end

  defp put_builder_clock(zone, player, key, at) do
    :sys.replace_state(via(zone), &put_in(&1.player_info[player][key], at))
  end

  defp assert_decay_ticks(state, player, later_at, balance, cap) do
    assert state |> builder_tick(player, later_at, 2_500, 4) |> builder_balance(player) == balance
    assert resource_updates(player) == []

    # The grace period has elapsed, but an odd creature tick is not a resource
    # tick: resources step every second tick (500 ms), in half-size steps.
    between = builder_tick(state, player, later_at, 3_500, 3)
    assert builder_balance(between, player) == balance
    assert resource_updates(player) == []

    first = builder_tick(state, player, later_at, 3_750, 4)
    assert_in_delta builder_balance(first, player), balance - 0.05 * cap, 0.0001
    assert resource_updates(player) == [Vital.as_sent(builder_balance(first, player))]

    # One second later, two more half steps: still a tenth of the cap per second.
    next =
      Enum.reduce([{4_250, 6}, {4_750, 8}], first, fn {elapsed, tick}, state ->
        info = state.player_info[player]
        later_at = max(info.left_combat_at, info.resource_gained_at)
        state = builder_tick(state, player, later_at, elapsed, tick)
        assert resource_updates(player) == [Vital.as_sent(builder_balance(state, player))]
        state
      end)

    assert_in_delta builder_balance(next, player), balance - 0.15 * cap, 0.0001
  end

  # Run the real tick callback on a snapshot, so speeding up the check does not
  # add a second timer chain to the zone. Shift both stamps by the same amount.
  defp builder_tick(state, player, later_at, elapsed, tick) do
    offset = now_ms() - elapsed - later_at

    info =
      Enum.reduce([:resource_gained_at, :left_combat_at], state.player_info[player], fn key,
                                                                                        info ->
        if at = info[key], do: Map.put(info, key, at + offset), else: info
      end)

    state = put_in(state.player_info[player], %{info | connection: self()})
    {:noreply, state} = Instance.handle_info({:creature_tick, tick}, state)
    state
  end

  defp builder_balance(state, player), do: state.player_info[player].vitals[@resource1]

  defp resource_updates(player) do
    receive do
      {:"$gen_cast",
       {:send_packet, :server_entity_stat_update_float, <<^player::little-32, _::binary>> = data}} ->
        {:ok, ^player, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, stat, reader} = PacketReader.read_bits(reader, 5)
        {:ok, value, _} = PacketReader.read_float32(reader)
        rest = resource_updates(player)
        if stat == @resource1_stat, do: [value | rest], else: rest
    after
      0 -> []
    end
  end

  defp now_ms, do: System.monotonic_time(:millisecond)

  defp combatants(zone), do: zone_state(zone).players_in_combat
  defp zone_state(zone), do: :sys.get_state(via(zone))
  defp via({world, instance}), do: Instance.via_tuple(world, instance)

  defp cast(zone, caster, spell, target \\ nil) do
    Instance.cast_spell(zone, caster, %{
      spell4_id: spell,
      target_id: target || caster,
      client_cast_id: spell
    })
  end

  defp fully_absorbed_shot(zone, esper, enemy, pool) do
    before = pool_left(zone, esper, pool)
    cast(zone, enemy, @pistol_shot, esper)
    wait_for_pool_spend(zone, esper, pool, before)
  end

  defp wait_for_pool_spend(zone, esper, pool, before) do
    assert eventually(
             fn ->
               left = pool_left(zone, esper, pool)
               left > 0 and left < before
             end,
             4_000
           )

    last_hit_at(zone, esper)
  end

  defp last_hit_at(zone, guid), do: zone_state(zone).player_info[guid].last_pvp_hit_at

  defp assert_no_health_damage(zone, esper, health) do
    assert {:ok, %{health: ^health}} = Instance.get_entity(zone, esper)
    assert %{stats: %{1 => %{damage_received: 0}, 2 => %{damage: 0}}} = Instance.pvp_info(zone)
    assert zone_state(zone).pvp.damaged_by == %{}
  end

  defp disable_multi_hit_for_shield(zone, enemy, :shield) do
    # Multi-Hit bypasses shields. Zero its rating and base chance for this fixture.
    set_multi_hit(zone, enemy, 0.0)
  end

  defp disable_multi_hit_for_shield(_zone, _enemy, :absorb), do: :ok

  defp set_multi_hit(zone, unit, chance) do
    Instance.update_entity(zone, unit, fn entity ->
      properties =
        Map.merge(Map.get(entity, :properties) || %{}, %{29 => 0.0, 60 => 0.0, 112 => 0.5, 154 => chance})

      Map.put(entity, :properties, properties)
    end)
  end

  defp spend_absorb(zone, player, amount) do
    :sys.replace_state(via(zone), fn state ->
      update_in(state.player_info[player], fn info ->
        PlayerResources.consume_absorb(info, amount, System.monotonic_time(:millisecond))
      end)
    end)
  end

  defp establish_pool(zone, esper, :absorb) do
    cast(zone, esper, @phantasmal_armor)
    assert eventually(fn -> pool_left(zone, esper, :absorb) > 0 end, 2_000)
  end

  defp establish_pool(zone, esper, :shield) do
    # ShieldCapacityMax (41) and ShieldMitigationMax (175), to absorb a whole hit.
    :sys.replace_state(via(zone), fn state ->
      update_in(state.player_info[esper], fn info ->
        %{info | properties: Map.merge(info.properties, %{41 => 5_000, 175 => 1.0})}
        |> Map.put(:shield, 5_000)
      end)
    end)
  end

  defp pool_left(zone, esper, :absorb) do
    PlayerResources.absorb_left(
      zone_state(zone).player_info[esper],
      System.monotonic_time(:millisecond)
    )
  end

  defp pool_left(zone, esper, :shield),
    do: PlayerResources.shield(zone_state(zone).player_info[esper])

  defp refused_cast do
    <<_cast_id::little-32, bits::binary>> = await_packet(:server_spell_cast_result)
    {:ok, spell, reader} = PacketReader.read_bits(PacketReader.new(bits), 18)
    {:ok, result, _reader} = PacketReader.read_bits(reader, 9)
    {spell, result}
  end
end
