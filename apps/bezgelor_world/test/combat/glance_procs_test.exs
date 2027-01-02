defmodule BezgelorWorld.Combat.GlanceProcsTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.{Auras, Caster, DamageCalculator, Unit}
  alias BezgelorWorld.Zone.Instance

  @position {1000.0, 10.0, 1000.0}
  @yeti_swing 3_941
  @yeti_damage_effect 42_521

  setup do
    Application.put_env(:bezgelor_world, :innate_passives, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :innate_passives, false) end)
    {zone, world} = start_zone()
    {:ok, zone: zone, world: world}
  end

  for {name, character, class, listener_id, base, readiness} <- [
        {"Atomic Spear", 1_919, 1, 119_202, 18_360, 50_150},
        {"Feedback", 2_919, 2, 178_862, 26_059, 70_459}
      ] do
    test "a Glance lets the defender cast slotted #{name} only while ready", %{
      zone: {world, instance} = zone
    } do
      character = unquote(character)
      class = unquote(class)
      listener_id = unquote(listener_id)
      base = unquote(base)
      readiness = unquote(readiness)
      assert {:ok, %{id: spell}} = Store.get_spell4_for_tier(base, 1)

      Persistence.reset(character)
      defender = enter_player(zone, character, class: class, level: 50)
      attacker = spawn_creature(world, ahead(@position, 0.0, 2.0), level: 50)
      :ok = Instance.update_creature(zone, attacker, &Map.put(&1, :auto_attack, false))

      listener = fn -> find_aura(zone, defender, &(&1.effect_id == listener_id)) end
      assert %{proc: %{fired: 0}} = eventually(listener)

      set_bar(zone, defender, [])
      refute base in zone_state(zone).player_info[defender].spells.action_set
      land_hit(zone, attacker, defender, 1.0)
      assert %{proc: %{fired: 0}} = listener.()

      set_bar(zone, defender, [base])
      assert base in zone_state(zone).player_info[defender].spells.action_set
      land_hit(zone, attacker, defender, 0.0)
      assert %{proc: %{fired: 0}} = listener.()

      cast(zone, defender, base, attacker, 1)
      assert_refused(character, 1, spell)

      land_hit(zone, attacker, defender, 1.0)
      assert %{proc: %{fired: 1}} = listener.()

      assert %{caster_guid: ^defender, duration: 5_000} =
               eventually(fn -> find_aura(zone, defender, &(&1.spell4_id == readiness)) end)

      refute Enum.any?(
               Map.values(Map.get(creature(zone, attacker), :auras, %{})),
               &(&1.spell4_id == readiness)
             )

      # Age the aura in a copy of the zone state so cleanup cannot run before this press.
      :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
        {key, _aura} =
          Enum.find(state.player_info[defender].auras, fn {_key, aura} ->
            aura.spell4_id == readiness
          end)

        expired = System.monotonic_time(:millisecond) - 1
        aged = put_in(state.player_info[defender].auras[key].expires_at, expired)
        request = %{spell4_base_id: base, target_id: attacker, client_cast_id: 2}
        {:noreply, after_press} = Instance.handle_cast({:cast_spell, defender, request}, aged)
        assert %{spell4_id: ^readiness} = after_press.player_info[defender].auras[key]
        assert after_press.player_info[defender].caster == state.player_info[defender].caster
        state
      end)

      assert_refused(character, 2, spell)

      flush_sent()
      cast(zone, defender, base, attacker, 3)
      assert_receive {:sent, ^character, :server_spell_start, payload}, 1_000
      assert {:ok, _cast_id, reader} = PacketReader.read_uint32(PacketReader.new(payload))
      assert {:ok, ^spell, _reader} = PacketReader.read_bits(reader, 18)

      # The use takes the readiness off: Atomic Spear by its own row, Feedback by its linked remover.
      eventually(
        fn -> is_nil(find_aura(zone, defender, &(&1.spell4_id == readiness))) end,
        1_000,
        "#{unquote(name)} left its readiness on"
      )
    end
  end

  # Text 517878: "Each Glance increases damage dealt by the next Atomic Spear ... Stacks 5 times" (GitHub #2911:
  # the first Glance gave none, so five stacks took six).
  test "Atomic Spear Tier 4 gains a stack from each Glance, the first included, up to 5", %{
    zone: {world_id, instance} = zone,
    world: world
  } do
    character = 5_919
    spear = 18_360
    readiness = 50_150
    counter = 58_556

    Persistence.reset(character)
    defender = enter_player(zone, character, class: 1, level: 50)
    attacker = spawn_creature(world, ahead(@position, 0.0, 2.0), level: 50, health: 100_000)
    :ok = Instance.update_creature(zone, attacker, &Map.put(&1, :auto_attack, false))
    set_bar(zone, defender, [spear])

    set_rank = fn rank ->
      :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
        spec = state.player_info[defender].spec
        put_in(state.player_info[defender].spec.sets[spec.active].tiers[spear], rank)
      end)
    end

    stacks = fn ->
      case find_aura(zone, defender, &(&1.spell4_id == counter)) do
        nil -> 0
        aura -> aura.stacks
      end
    end

    assert eventually(fn -> find_aura(zone, defender, &(&1.effect_id == 119_202)) end)

    # Rank 4 is Tier 3: the Glance readies the ability and counts nothing.
    set_rank.(4)
    land_hit(zone, attacker, defender, 1.0)
    assert eventually(fn -> find_aura(zone, defender, &(&1.spell4_id == readiness)) end)
    Process.sleep(100)
    assert stacks.() == 0

    # Take the readiness off, so the next Glance is a first one.
    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[defender].auras, fn auras ->
        Map.reject(auras, fn {_key, aura} -> aura.spell4_id == readiness end)
      end)
    end)

    set_rank.(5)

    # The counter is cast asynchronously: wait up to 1 s for the count, then take what is there.
    counts =
      for want <- [1, 2, 3, 4, 5, 5, 5] do
        land_hit(zone, attacker, defender, 1.0)
        Enum.find(1..20, fn _ -> stacks.() == want or Process.sleep(50) != :ok end)
        stacks.()
      end

    assert counts == [1, 2, 3, 4, 5, 5, 5]

    # The last two Glances add nothing later either.
    Process.sleep(100)
    assert stacks.() == 5
  end

  test "Feedback Tier 4 shortens only a running Feedback cooldown and rearms", %{
    zone: zone,
    world: world
  } do
    character = 4_919
    feedback = 26_059
    feedback_rank_five = 56_105
    unrelated_spell = 41_429

    Persistence.reset(character)
    defender = enter_player(zone, character, class: 2, level: 50)
    attacker = spawn_creature(world, ahead(@position, 0.0, 2.0), level: 50, health: 100_000)
    :ok = Instance.update_creature(zone, attacker, &Map.put(&1, :auto_attack, false))

    {world_id, instance} = zone
    pid = Instance.via_tuple(world_id, instance)

    set_rank = fn rank ->
      :sys.replace_state(pid, fn state ->
        spec = state.player_info[defender].spec
        put_in(state.player_info[defender].spec.sets[spec.active].tiers[feedback], rank)
      end)
    end

    cooldowns = fn -> zone_state(zone).player_info[defender].caster.cooldowns end
    modifier? = &(&1.effect_id == 204_049)
    listener = fn -> find_aura(zone, defender, modifier?) end

    set_bar(zone, defender, [feedback])
    set_rank.(5)

    assert %{proc: %{fired: 0, spell4_id: 77_943, holder_condition: 36_465}} =
             eventually(listener)

    # Idle Glance grants ordinary readiness without using the modifier's window.
    land_hit(zone, attacker, defender, 1.0)

    assert %{caster_guid: ^defender} =
             eventually(fn -> find_aura(zone, defender, &(&1.spell4_id == 70_459)) end)

    assert %{proc: %{fired: 0, window_at: nil}} = listener.()

    cast(zone, defender, feedback, attacker, 1)
    deadline = eventually(fn -> cooldowns.()[feedback_rank_five] end)
    unrelated_deadline = System.monotonic_time(:millisecond) + 8_000

    :sys.replace_state(pid, fn state ->
      put_in(state.player_info[defender].caster.cooldowns[unrelated_spell], unrelated_deadline)
    end)

    set_bar(zone, defender, [])
    land_hit(zone, attacker, defender, 1.0)
    assert cooldowns.()[feedback_rank_five] == deadline

    set_bar(zone, defender, [feedback])
    set_rank.(4)
    land_hit(zone, attacker, defender, 1.0)
    assert cooldowns.()[feedback_rank_five] == deadline

    set_rank.(5)
    land_hit(zone, attacker, defender, 0.0)
    assert cooldowns.()[feedback_rank_five] == deadline
    assert %{proc: %{fired: 0, window_at: nil}} = listener.()

    land_hit(zone, attacker, defender, 1.0)
    assert %{proc: %{fired: 1, window_at: first_window}} = listener.()
    # The generated cast executes asynchronously even when its cast time is zero.
    assert eventually(fn -> cooldowns.()[feedback_rank_five] == deadline - 500 end)
    assert cooldowns.()[unrelated_spell] == unrelated_deadline

    land_hit(zone, attacker, defender, 1.0)
    assert %{proc: %{fired: 1, window_at: ^first_window}} = listener.()
    assert cooldowns.()[feedback_rank_five] == deadline - 500

    # A higher selected rank still owns the Tier 4 benefit. The cooldown
    # from the prior rank is still the same ability and may be shortened.
    set_rank.(9)

    :sys.replace_state(pid, fn state ->
      {key, _aura} =
        Enum.find(state.player_info[defender].auras, fn {_key, aura} -> modifier?.(aura) end)

      put_in(
        state.player_info[defender].auras[key].proc.window_at,
        System.monotonic_time(:millisecond) - 1_000
      )
    end)

    land_hit(zone, attacker, defender, 1.0)
    assert %{proc: %{fired: 1, window_at: second_window}} = listener.()
    assert second_window >= first_window
    assert eventually(fn -> cooldowns.()[feedback_rank_five] == deadline - 1_000 end)
    assert cooldowns.()[unrelated_spell] == unrelated_deadline
  end

  test "Plasma Wall retaliates against the attacker only after a Glance", %{
    zone: zone,
    world: world
  } do
    character = 3_919
    plasma_wall = 23_169
    Persistence.reset(character)
    defender = enter_player(zone, character, class: 1, level: 50)
    attacker = spawn_creature(world, ahead(@position, 0.0, 2.0), level: 50, health: 5_000)
    bystander = spawn_creature(world, ahead(@position, 0.0, 3.0), level: 50, health: 5_000)

    for creature <- [attacker, bystander] do
      :ok = Instance.update_creature(zone, creature, &Map.put(&1, :auto_attack, false))
    end

    # The Warrior's stance (Juggernaut, 44926) lands a moment after entering and empties Kinetic
    # Energy (row 108420), so the energy for Plasma Wall goes in after it.
    eventually(fn -> find_aura(zone, defender, &(&1.effect_id == 174_527)) end)
    set_bar(zone, defender, [plasma_wall])
    {world_id, instance} = zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      put_in(state.player_info[defender].vitals[6], 1_000)
    end)

    cast(zone, defender, plasma_wall)
    listener = fn -> find_aura(zone, defender, &(&1.effect_id == 228_474)) end
    assert %{proc: %{fired: 0, spell4_id: 57_852}} = eventually(listener)

    land_hit(zone, attacker, defender, 0.0)
    assert %{proc: %{fired: 0}} = listener.()
    assert creature(zone, attacker).entity.health == 5_000

    land_hit(zone, attacker, defender, 1.0, :periodic)
    assert %{proc: %{fired: 0}} = listener.()
    assert creature(zone, attacker).entity.health == 5_000

    land_hit(zone, attacker, defender, 1.0, :proc)
    assert %{proc: %{fired: 0}} = listener.()
    assert creature(zone, attacker).entity.health == 5_000

    land_hit(zone, attacker, defender, 1.0)
    assert %{proc: %{fired: 1}} = listener.()
    assert eventually(fn -> creature(zone, attacker).entity.health < 5_000 end)
    assert creature(zone, bystander).entity.health == 5_000
  end

  defp assert_refused(character, cast_id, spell) do
    assert_receive {:sent, ^character, :server_spell_cast_result, payload}, 1_000
    assert {:ok, ^cast_id, reader} = PacketReader.read_uint32(PacketReader.new(payload))
    assert {:ok, ^spell, reader} = PacketReader.read_bits(reader, 18)
    assert {:ok, 0x97, _reader} = PacketReader.read_bits(reader, 9)
  end

  defp find_aura(zone, player, match?) do
    auras = zone_state(zone).player_info[player][:auras] || %{}
    Enum.find(Map.values(auras), match?)
  end

  defp set_bar({world, instance}, player, actions) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      put_in(state.player_info[player].spells.action_set, actions)
    end)
  end

  defp land_hit({world, instance} = zone, attacker, defender, glance_chance, origin \\ :direct) do
    caster = Unit.from_creature(creature(zone, attacker))
    effect = Enum.find(Store.get_spell4_effects(@yeti_swing), &(&1.id == @yeti_damage_effect))

    # Use the real roll and impact path without waiting on an NPC swing, variance or regeneration.
    victim = %{
      guid: defender,
      type: :player,
      level: 50,
      alive?: true,
      health: player(zone, defender).health,
      properties: %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => glance_chance, 61 => 0.0, 195 => 0.3}
    }

    random = fn
      95, 103 -> 100
      _min, max -> max
    end

    assert {:hit, roll} =
             DamageCalculator.calculate(caster, victim, effect,
               random: random,
               defer_hit: true,
               defer_shield: true
             )

    assert roll.glance_amount > 0 == glance_chance > 0

    hit = %{
      roll: roll,
      caster: caster,
      effect: effect,
      spell4: %{id: @yeti_swing},
      source: %{spell4_id: @yeti_swing, root_spell4_id: 0},
      announce_cast_id: nil
    }

    landed =
      if origin == :periodic do
        # Run the same damage roll as a tick, whose Glance must not become a proc event.
        tick = %{
          effect_unique_id: 1,
          periodic: %{caster: caster, effect: effect, spell4: hit.spell4}
        }

        actions = Caster.periodic_tick(tick, victim, random: random)
        refute Enum.any?(actions, &match?({:glanced, _, _, _}, &1))
        actions
      else
        [{:resolve_hit, defender, hit}]
      end

    path = [
      Access.key(:zone_creatures),
      Access.key(:creatures),
      Access.key(attacker),
      Access.key(:auras, %{})
    ]

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      original_auras = if origin == :proc, do: get_in(state, path)

      prepared =
        if original_auras,
          do: put_in(state, path, attack_proc(original_auras, attacker)),
          else: state

      {:noreply, after_hit} =
        Instance.handle_info({:creature_spell_impact, attacker, defender, landed, nil}, prepared)

      assert after_hit.entities[defender].health < state.entities[defender].health
      if original_auras, do: put_in(after_hit, path, original_auras), else: after_hit
    end)
  end

  # Treat the deterministic incoming attack as a proc's child for the chain guard.
  defp attack_proc(auras, attacker) do
    aura = %{
      effect_unique_id: 1,
      effect_id: 1,
      spell4_id: @yeti_swing,
      caster_guid: attacker,
      duration: 0,
      proc: %{trigger: -1, spell4_id: @yeti_swing}
    }

    {auras, _} = Auras.add(auras, aura, System.monotonic_time(:millisecond))
    auras
  end
end
