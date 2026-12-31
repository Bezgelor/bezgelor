defmodule BezgelorWorld.Combat.MultiHealDualShockTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.{Caster, PropertyModifiers, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @emission 38_210
  @triage 16_336
  @armor_coating_amp 678
  @armor_coating_listener 141_551
  @armor_coating_buff 60_875
  @mending_probes 25_530
  @potion_heal 34_985
  @dual_shock 47_807
  @readiness 59_037
  @listener 141_665
  @direct_heal_group 248
  @regeneration_amp 860
  @tactical_retreat 23_281
  @regeneration_heal 60_970
  @item_talent_proxy 8_076
  @item_talent_heal 16_085
  @heal_log 12
  @multi_heal_log 13

  setup do
    old_passives = Application.get_env(:bezgelor_world, :innate_passives, false)
    Application.put_env(:bezgelor_world, :innate_passives, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :innate_passives, old_passives) end)
    packet_log()
    {zone, _world} = start_zone()
    {:ok, zone: zone}
  end

  test "Dual Shock requires live readiness from Emission's Multi-Heal and consumes it", %{
    zone: zone
  } do
    character = 815
    medic = medic(zone, character, [@emission, @dual_shock])
    assert {:ok, %{id: dual_shock}} = Store.get_spell4_for_tier(@dual_shock, 1)
    assert {:ok, %{id: emission}} = Store.get_spell4_for_tier(@emission, 1)
    assert @direct_heal_group in Store.get_spell4_groups(emission)

    set_multi_heal_chance(zone, medic, 0.0)
    heal(zone, medic, @emission, 1)
    packets = collect(1_700, character)

    assert Enum.any?(
             SpellPacketDecode.go_hits(packets, {medic, emission}),
             &match?({^medic, ^medic, ^emission, n} when n > 0, &1)
           )

    refute Enum.any?(heal_logs(packets), &match?({@multi_heal_log, _, _, _, _}, &1))
    refute readiness(zone, medic)
    assert_unchanged_on_refusal(zone, character, medic, dual_shock, 2)

    set_multi_heal_chance(zone, medic, 1.0)
    heal(zone, medic, @emission, 3)
    logs = heal_logs(character, 1_700)

    assert Enum.any?(
             logs,
             &match?({@multi_heal_log, ^emission, ^medic, ^medic, n} when n > 0, &1)
           )

    assert %{caster_guid: ^medic, duration: 5_000} = readiness(zone, medic)

    # Dual Shock's delayed heal can roll on its own. Disable further rolls to isolate
    # consumption of the existing readiness aura from a newly granted one.
    set_multi_heal_chance(zone, medic, 0.0)
    assert_unchanged_on_refusal(zone, character, medic, dual_shock, 4, age_aura: true)

    flush_sent()
    cast(zone, medic, @dual_shock, medic, 5)
    assert_receive {:sent, ^character, :server_spell_start, payload}, 1_000
    assert {:ok, _id, reader} = PacketReader.read_uint32(PacketReader.new(payload))
    assert {:ok, ^dual_shock, _reader} = PacketReader.read_bits(reader, 18)

    assert eventually(fn -> is_nil(readiness(zone, medic)) end, 1_000)
    assert Map.has_key?(player_info(zone, medic).caster.cooldowns, dual_shock)
  end

  test "an actual Multi-Heal still does not ready Dual Shock when it is off the bar", %{
    zone: zone
  } do
    character = 816
    medic = medic(zone, character, [@emission])
    set_multi_heal_chance(zone, medic, 1.0)

    heal(zone, medic, @emission, 1)
    logs = heal_logs(character, 1_700)
    assert Enum.any?(logs, &match?({@multi_heal_log, _, ^medic, ^medic, n} when n > 0, &1))
    refute readiness(zone, medic)
  end

  test "Stalker Regeneration ticks do not Multi-Heal even though their child is instant", %{
    zone: {world, instance} = zone
  } do
    character = 818
    stalker = enter_player(zone, character, class: 5, level: 50)
    set_multi_heal_chance(zone, stalker, 1.0)
    injure(zone, stalker)
    flush_sent()

    # The identical instant child can Multi-Heal outside the periodic proxy chain.
    Instance.cast_spell(zone, stalker, %{
      spell4_id: @regeneration_heal,
      target_id: stalker,
      user_initiated: false
    })

    assert Enum.any?(
             heal_logs(character, 1_000),
             &match?({@multi_heal_log, @regeneration_heal, ^stalker, ^stalker, n} when n > 0, &1)
           )

    assert {:ok, %{spell4IdAugment: augment}} = Amps.get(@regeneration_amp)

    # The AMP's tick is a Proxy whose caster prerequisite (8127) is "the caster is stealthed", checked on every tick
    # since PR 2285; Tactical Retreat takes the Stalker into stealth.
    cast(zone, stalker, @tactical_retreat)

    eventually(
      fn -> Enum.any?(Map.values(auras(zone, stalker)), &Map.get(&1, :stealth, false)) end,
      6_000,
      "the Stalker never entered stealth"
    )

    injure(zone, stalker)
    flush_sent()

    send(
      GenServer.whereis(Instance.via_tuple(world, instance)),
      {:spec_auras, stalker, [], [augment]}
    )

    packets = collect(3_000, character)

    assert Enum.any?(
             SpellPacketDecode.go_hits(packets),
             &match?({^stalker, ^stalker, @regeneration_heal, n} when n > 0, &1)
           )

    refute Enum.any?(
             heal_logs(packets),
             &match?({@multi_heal_log, @regeneration_heal, ^stalker, ^stalker, _}, &1)
           )
  end

  test "the periodic origin survives another instant proxy before the heal", %{zone: zone} do
    character = 819
    warrior = enter_player(zone, character, class: 1, level: 50)
    set_multi_heal_chance(zone, warrior, 1.0)
    injure(zone, warrior)
    flush_sent()

    # Use the real Item Talent 6 proxy as the intermediate cast of a fixture tick.
    aura = %{caster_guid: warrior, periodic: %{kind: :proxy, spell4_id: @item_talent_proxy}}
    assert [{:proxy_tick, ^warrior, request}] = Caster.periodic_tick(aura, %{guid: warrior})
    Instance.cast_spell(zone, warrior, request)

    packets = collect(1_000, character)

    assert Enum.any?(
             SpellPacketDecode.go_hits(packets),
             &match?({^warrior, ^warrior, @item_talent_heal, n} when n > 0, &1)
           )

    refute Enum.any?(
             heal_logs(packets),
             &match?({@multi_heal_log, @item_talent_heal, ^warrior, ^warrior, _}, &1)
           )
  end

  test "ordinary healing ticks and Multi-Heals outside the direct-heal group do not ready Dual Shock",
       %{
         zone: zone
       } do
    character = 817
    medic = medic(zone, character, [@mending_probes, @dual_shock])
    set_multi_heal_chance(zone, medic, 1.0)
    Instance.change_vital(zone, medic, Vital.resource1(), 1)

    heal(zone, medic, @mending_probes, 1)
    packets = collect(5_200, character)
    assert Enum.any?(announced_heals(packets, medic), &(&1 > 0)), "no heal tick"
    refute Enum.any?(heal_logs(packets), &match?({@multi_heal_log, _, _, _, _}, &1))
    refute readiness(zone, medic)

    refute @direct_heal_group in Store.get_spell4_groups(@potion_heal)
    injure(zone, medic)
    flush_sent()

    Instance.cast_spell(zone, medic, %{
      spell4_id: @potion_heal,
      target_id: medic,
      user_initiated: false
    })

    # The potion can top off health before the successful Multi-Heal restores anything.
    logs = heal_logs(character, 1_000)

    assert Enum.any?(
             logs,
             &match?({@multi_heal_log, @potion_heal, ^medic, ^medic, _}, &1)
           )

    refute readiness(zone, medic)
  end

  test "Armor Coating grants and rearms the healed ally's Defense only on a qualifying Multi-Heal",
       %{zone: {world, instance} = zone} do
    character = 820
    medic = medic(zone, character, [@triage])
    ally = enter_player(zone, 821, level: 50, position: ahead({1_000.0, 10.0, 1_000.0}, 0.0, 4.0))
    assert {:ok, %{id: triage}} = Store.get_spell4_for_tier(@triage, 1)
    assert @direct_heal_group in Store.get_spell4_groups(triage)
    refute @direct_heal_group in Store.get_spell4_groups(@potion_heal)

    assert {:ok, %{spell4IdAugment: augment}} = Amps.get(@armor_coating_amp)
    zone_pid = GenServer.whereis(Instance.via_tuple(world, instance))
    send(zone_pid, {:spec_auras, medic, [], [augment]})

    listener = fn ->
      Enum.find_value(auras(zone, medic), fn
        {key, %{effect_id: @armor_coating_listener, proc: proc}} -> {key, proc}
        _ -> nil
      end)
    end

    assert {listener_key, %{fired: 0, cooldown_ms: 2_000}} = eventually(listener)

    injured_health = div(player(zone, ally).max_health, 2)

    # Generated copies still land the real heal, without consuming Triage's two charges.
    heal_ally = fn ->
      set_player_health(zone, ally, injured_health)
      flush_sent()

      Instance.cast_spell(zone, medic, %{
        spell4_id: triage,
        target_id: ally,
        user_initiated: false
      })

      heal_logs(character, 900)
    end

    set_multi_heal_chance(zone, medic, 0.0)

    refute Enum.any?(heal_ally.(), &match?({@multi_heal_log, ^triage, ^medic, ^ally, _}, &1))
    assert eventually(fn -> player(zone, ally).health > injured_health end)

    assert {^listener_key, %{fired: 0}} = listener.()
    assert armor_coating(zone, ally) == []

    set_multi_heal_chance(zone, medic, 1.0)
    injure(zone, medic)
    flush_sent()

    Instance.cast_spell(zone, medic, %{
      spell4_id: @potion_heal,
      target_id: medic,
      user_initiated: false
    })

    assert Enum.any?(
             heal_logs(character, 600),
             &match?({@multi_heal_log, @potion_heal, ^medic, ^medic, _}, &1)
           )

    assert {^listener_key, %{fired: 0}} = listener.()
    assert armor_coating(zone, medic) == []

    assert Enum.any?(
             heal_ally.(),
             &match?({@multi_heal_log, ^triage, ^medic, ^ally, n} when n > 0, &1)
           )

    assert {^listener_key, %{fired: 1, window_at: first_window}} = listener.()
    assert armor_coating(zone, medic) == []

    defense = armor_coating(zone, ally)
    assert Enum.sort(Enum.map(defense, & &1.modifier.property)) == [159, 160, 161]
    assert Enum.all?(defense, &(&1.caster_guid == medic and &1.duration == 6_000))

    for {_property, value} <- PropertyModifiers.apply(%{}, defense, 50, fn _ -> 1.0 end),
        do: assert_in_delta(value, 0.9, 0.00001)

    assert Enum.any?(
             heal_ally.(),
             &match?({@multi_heal_log, ^triage, ^medic, ^ally, n} when n > 0, &1)
           )

    assert {^listener_key, %{fired: 1, window_at: ^first_window}} = listener.()

    :sys.replace_state(zone_pid, fn state ->
      expired = System.monotonic_time(:millisecond) - 2_000
      put_in(state.player_info[medic].auras[listener_key].proc.window_at, expired)
    end)

    assert Enum.any?(
             heal_ally.(),
             &match?({@multi_heal_log, ^triage, ^medic, ^ally, n} when n > 0, &1)
           )

    assert {^listener_key, %{fired: 1, window_at: next_window}} = listener.()
    assert next_window > first_window
  end

  defp armor_coating(zone, guid),
    do: Enum.filter(Map.values(auras(zone, guid)), &(&1.spell4_id == @armor_coating_buff))

  defp medic(zone, character, actions) do
    Persistence.reset(character)
    medic = enter_player(zone, character, class: 4, level: 50, health: 1_000_000)

    assert eventually(fn ->
             Enum.any?(Map.values(auras(zone, medic)), &(&1.effect_id == @listener))
           end)

    Instance.spec_request(
      zone,
      medic,
      {:changes,
       %ClientRequestActionSetChanges{
         actions: actions,
         action_set_index: 0,
         action_tiers: [],
         amps: []
       }}
    )

    assert Enum.all?(actions, &(&1 in player_info(zone, medic).spells.action_set))
    medic
  end

  defp set_multi_heal_chance(zone, medic, chance) do
    :ok =
      Instance.update_entity(zone, medic, &Map.put(&1, :properties, %{29 => 0.0, 154 => chance}))
  end

  defp injure(zone, medic),
    do: set_player_health(zone, medic, div(player(zone, medic).max_health, 2))

  defp heal(zone, medic, spell, id) do
    injure(zone, medic)
    flush_sent()
    cast(zone, medic, spell, medic, id)
  end

  defp readiness(zone, medic) do
    Enum.find(Map.values(auras(zone, medic)), &(&1.spell4_id == @readiness))
  end

  defp auras(zone, medic), do: Map.get(player_info(zone, medic), :auras, %{})

  defp player_info(zone, medic), do: zone_state(zone).player_info[medic]

  # The ticks of a heal over time come as announced results (damage type 4: a heal).
  defp announced_heals(packets, target) do
    for {:server_spell_effect_result_announce, packet} <- packets,
        %{target_id: ^target, results: results} <- [SpellPacketDecode.effect_result_announce(packet)],
        %{damage_type: 4, adjusted_damage: amount} <- results,
        do: amount
  end

  defp heal_logs(character, wait), do: heal_logs(collect(wait, character))

  defp heal_logs(packets) do
    # Shield restoration can share the heal log kind. Only health heals count here.
    for {:server_combat_log, packet} <- packets,
        {:ok, type, reader} <- [PacketReader.read_bits(PacketReader.new(packet), 6)],
        type in [@heal_log, @multi_heal_log],
        {:ok, amount, reader} <- [PacketReader.read_uint32(reader)],
        {:ok, _overheal, reader} <- [PacketReader.read_uint32(reader)],
        {:ok, _absorption, reader} <- [PacketReader.read_uint32(reader)],
        {:ok, 10, reader} <- [PacketReader.read_bits(reader, 8)] do
      {:ok, caster, reader} = PacketReader.read_uint32(reader)
      {:ok, target, reader} = PacketReader.read_uint32(reader)
      {:ok, spell, _reader} = PacketReader.read_bits(reader, 18)
      {type, spell, caster, target, amount}
    end
  end

  defp assert_unchanged_on_refusal(
         {world, instance},
         character,
         medic,
         spell,
         cast_id,
         opts \\ []
       ) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      before_press =
        if opts[:age_aura] do
          {key, _aura} =
            Enum.find(state.player_info[medic].auras, fn {_key, aura} ->
              aura.spell4_id == @readiness
            end)

          put_in(
            state.player_info[medic].auras[key].expires_at,
            System.monotonic_time(:millisecond) - 1
          )
        else
          state
        end

      request = %{spell4_base_id: @dual_shock, target_id: medic, client_cast_id: cast_id}
      {:noreply, after_press} = Instance.handle_cast({:cast_spell, medic, request}, before_press)
      assert after_press.player_info[medic].caster == before_press.player_info[medic].caster
      assert after_press.player_info[medic].vitals == before_press.player_info[medic].vitals
      assert after_press.player_info[medic].auras == before_press.player_info[medic].auras
      state
    end)

    assert_receive {:sent, ^character, :server_spell_cast_result, payload}, 1_000
    assert {:ok, ^cast_id, reader} = PacketReader.read_uint32(PacketReader.new(payload))
    assert {:ok, ^spell, reader} = PacketReader.read_bits(reader, 18)
    assert {:ok, 0x97, _reader} = PacketReader.read_bits(reader, 9)
  end
end
