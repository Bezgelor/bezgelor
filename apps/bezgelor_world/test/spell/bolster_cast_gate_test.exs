defmodule BezgelorWorld.Spell.BolsterCastGateTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellCastResult
  alias BezgelorWorld.Spell.{AuraPackets, Auras, Caster, PlayerProperties}

  # The client labels the paid Tier 8 upgrade as rank 9 in Spell4.
  @bolster 52_142
  @tier_four 52_138
  @request %{spell4_base_id: 19_031, tier: 9, client_cast_id: 1, target_id: 0x2000_0002}

  test "each Bolster tier announces its tooltip heal once on a tick while the caster is present" do
    caster = player(1, {0.0, 0.0, 0.0})
    caster = %{caster | properties: %{36 => 5_000.0}, max_health: 50_000}
    power = BezgelorWorld.Spell.DamageCalculator.support_power(caster)
    coefficients = [0.1977, 0.209, 0.2203, 0.2316, 0.2429, 0.2542, 0.2655, 0.2768, 0.2881]

    for {id, coefficient} <- Enum.zip([32_821 | Enum.to_list(52_135..52_142)], coefficients) do
      {:ok, spell} = BezgelorData.get_spell(id)
      row = Enum.find(Store.get_spell4_effects(id), &(&1.effectType == 10))
      assert %{tickTime: 1_000, durationTime: 8_000} = row
      targets = [%{unit: caster, flags: 3, effects: []}]
      {_, [{:apply_aura, 1, aura}], _} = Caster.run_effect(row, spell, caster, {targets, [], []})
      aura = Map.merge(aura, %{cast_id: 42, single_cast: true})
      opts = [random: fn _, _ -> 100 end, crit: false]
      actions = Caster.periodic_tick(aura, caster, [caster_present: true] ++ opts)
      expected = trunc(round(power * coefficient) + 10.54 * caster.level)
      assert {:heal, 1, expected} in actions
      assert [{:to_all, :server_spell_effect_result_announce, packet}] =
               Enum.filter(actions, &match?({:to_all, _, _}, &1))

      result = BezgelorWorld.Test.SpellPacketDecode.effect_result_announce(packet)
      assert result.spell4_effect_id == row.id
      assert %{server_unique_id: 42, target_id: 1, results: [%{adjusted_damage: ^expected}]} = result
      assert [{:to_all, :server_combat_log, _} | _] = Caster.periodic_tick(aura, caster, opts)
    end
  end

  test "a tick of any heal over time is announced, at full health with its overheal; a channel's keeps its entry" do
    caster = player(1, {0.0, 0.0, 0.0})
    # The Medic's Mending Probes heal, every 2 s for 12 s.
    {:ok, spell} = BezgelorData.get_spell(41_334)
    row = Enum.find(Store.get_spell4_effects(41_334), &(&1.effectType == 10))
    targets = [%{unit: caster, flags: 3, effects: []}]
    {_, [{:apply_aura, 1, aura}], _} = Caster.run_effect(row, spell, caster, {targets, [], []})
    opts = [caster_present: true, random: fn _, _ -> 100 end, crit: false]
    full = %{caster | health: caster.max_health}

    told = fn aura ->
      for {:to_all, kind, packet} <- Caster.periodic_tick(aura, full, opts), do: {kind, packet}
    end

    assert [{:server_spell_effect_result_announce, packet}] = told.(Map.merge(aura, %{cast_id: 42, single_cast: true}))
    assert %{results: [result]} = BezgelorWorld.Test.SpellPacketDecode.effect_result_announce(packet)
    assert result.adjusted_damage == 0 and result.overkill_amount > 0

    # The client drops a result for a cast it no longer has, so such a tick keeps its combat log entry.
    assert [{:server_combat_log, _}] = told.(Map.merge(aura, %{cast_id: 42, single_cast: false}))
  end

  test "Tier 8 Bolster admits two applications per caster, not one cast with two effects" do
    assert %{prerequisiteIdTargetCast: 43_878} = Store.get_spell4_casting(@bolster)

    esper = player(0x2000_0001, {0.0, 0.0, 0.0})
    ally = player(@request.target_id, {2.0, 0.0, 0.0})

    {caster, auras, landed} = apply_bolster(Caster.new(), esper, ally, %{}, 1_000)
    assert map_size(auras) == 2
    assert Auras.caster_stacks(auras) == %{{@bolster, esper.guid} => 1}
    first_application = auras

    {caster, auras, landed} = apply_bolster(caster, esper, ally, auras, landed + 1_001)
    assert Auras.caster_stacks(auras) == %{{@bolster, esper.guid} => 2}
    assert Auras.stack_counts(auras) == %{@bolster => 2}
    assert map_size(auras) == 4
    assert Map.take(auras, Map.keys(first_application)) == first_application

    assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
             Caster.cast(caster, @request, esper, landed + 1_001, world(ally, auras))

    assert payload == rejection()
  end

  test "Tier 4 Bolster frees one slot when the older application expires" do
    esper = player(0x2000_0001, {0.0, 0.0, 0.0})
    ally = player(@request.target_id, {2.0, 0.0, 0.0})
    request = %{@request | tier: 5}
    assert %{prerequisiteIdTargetCast: 43_874} = Store.get_spell4_casting(@tier_four)

    {caster, auras, 0} = apply_bolster(Caster.new(), esper, ally, %{}, 0, request)
    {caster, auras, 3_000} = apply_bolster(caster, esper, ally, auras, 3_000, request)

    assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
             Caster.cast(caster, request, esper, 7_999, world(ally, auras))

    assert payload == rejection(@tier_four)

    {remaining, expired} = Auras.expire(auras, 9_000)
    {_caster, reapplied, 9_000} = apply_bolster(caster, esper, ally, remaining, 9_000, request)
    assert [{:removed, %{expires_at: 8_000}, :expired}] = expired
    assert [%{expires_at: 11_000, next_tick_at: 4_000}] = Map.values(remaining)
    assert Auras.caster_stacks(reapplied) == %{{@tier_four, esper.guid} => 2}
  end

  for {label, rank, spell} <- [{4, 5, @tier_four}, {8, 9, @bolster}] do
    test "Tier #{label} Bolster still lands its eighth heal when reapplied before the sweep" do
      spell = unquote(spell)
      request = %{@request | tier: unquote(rank)}
      esper = player(0x2000_0001, {0.0, 0.0, 0.0})
      ally = player(@request.target_id, {2.0, 0.0, 0.0})
      ally_guid = ally.guid

      {caster, auras, 0} = apply_bolster(Caster.new(), esper, ally, %{}, 0, request)
      {caster, auras, 3_100} = apply_bolster(caster, esper, ally, auras, 3_100, request)

      {auras, earlier_ticks} =
        Enum.reduce(1_000..7_900//100, {auras, []}, fn sweep, {auras, ticks} ->
          {auras, due} = Auras.advance_ticks(auras, sweep)
          {auras, due ++ ticks}
        end)

      # The reapplication and the normal sweep arrive after the deadline.
      # Without another cast, the existing sweep still lands the final heal.
      {_control, due_without_refresh} = Auras.advance_ticks(auras, 8_050)
      assert [final] = Enum.filter(due_without_refresh, &(&1.periodic.kind == :heal))
      assert final.next_tick_at == 8_000
      assert Enum.count(earlier_ticks, &(&1.effect_unique_id == final.effect_unique_id)) == 7
      heal = Enum.find(Caster.periodic_tick(final, ally, crit: false), &match?({:heal, ^ally_guid, _}, &1))
      assert {:heal, ^ally_guid, amount} = heal
      assert amount > 0

      {_caster, reapplied, 8_010} = apply_bolster(caster, esper, ally, auras, 8_010, request)
      active = Map.reject(reapplied, fn {_, aura} -> Auras.expired?(aura, 8_010) end)
      assert Auras.caster_stacks(active) == %{{spell, esper.guid} => 2}

      {after_tick, due_after_refresh} = Auras.advance_ticks(reapplied, 8_050)
      assert Enum.sort_by(due_after_refresh, & &1.effect_unique_id) ==
               Enum.sort_by(due_without_refresh, & &1.effect_unique_id)

      if unquote(rank) == 9 do
        assert [absorb_proxy] = Enum.filter(due_after_refresh, &(&1.periodic.kind == :proxy))
        assert [{:proxy_tick, _, %{spell4_id: 87_531, target_id: ^ally_guid}}] =
                 Caster.periodic_tick(absorb_proxy, ally)
      end

      assert {^after_tick, []} = Auras.advance_ticks(after_tick, 8_051)

      {remaining, events} = Auras.expire(after_tick, 8_050)
      assert [AuraPackets.buff_remove(ally.guid, final, :expired)] ==
               AuraPackets.for_events(ally.guid, events, remaining)

      assert Auras.caster_stacks(remaining) == %{{spell, esper.guid} => 2}
      assert Auras.stack_counts(remaining) == %{spell => 2}
    end
  end

  test "two Espers each get their own two Bolster applications on the same ally" do
    first = player(0x2000_0001, {0.0, 0.0, 0.0})
    second = %{first | guid: 0x2000_0003}
    ally = player(@request.target_id, {2.0, 0.0, 0.0})
    first_key = {@bolster, first.guid}
    second_key = {@bolster, second.guid}

    {first_caster, auras, landed} = apply_bolster(Caster.new(), first, ally, %{}, 1_000)
    first_application = auras

    {second_caster, auras, landed} =
      apply_bolster(Caster.new(), second, ally, auras, landed + 50)

    assert Auras.caster_stacks(auras) == %{first_key => 1, second_key => 1}

    {second_caster, auras, landed} =
      apply_bolster(second_caster, second, ally, auras, landed + 1_001)

    assert Auras.caster_stacks(auras) == %{first_key => 1, second_key => 2}
    assert Map.take(auras, Map.keys(first_application)) == first_application

    {first_caster, auras, landed} = apply_bolster(first_caster, first, ally, auras, landed + 1)
    assert Auras.caster_stacks(auras) == %{first_key => 2, second_key => 2}
    assert Auras.stack_counts(auras) == %{@bolster => 4}

    world = world(ally, auras)

    for {caster, esper} <- [{first_caster, first}, {second_caster, second}] do
      assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
               Caster.cast(caster, @request, esper, landed + 1_001, world)

      assert payload == rejection()
    end
  end

  test "the selected foe or no explicit target checks the caster's Bolster applications" do
    esper = player(0x2000_0001, {0.0, 0.0, 0.0})
    foe = %{player(0x4000_0001, {2.0, 0.0, 0.0}) | type: :creature, entity_type: 0, faction: 166}
    ally = player(@request.target_id, {2.0, 0.0, 0.0})
    self_request = %{@request | target_id: esper.guid}

    {caster, auras, landed} = apply_bolster(Caster.new(), esper, esper, %{}, 1_000, self_request)
    esper = with_auras(esper, auras)

    {caster, auras, landed} =
      apply_bolster(caster, esper, esper, auras, landed + 1_001, self_request)

    esper = with_auras(esper, auras)
    assert esper.aura_caster_stacks == %{{@bolster, esper.guid} => 2}
    now = landed + 1_001

    for target_id <- [foe.guid, 0, esper.guid] do
      request = %{@request | target_id: target_id}

      assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
               Caster.cast(caster, request, esper, now, world(foe, %{}))

      assert payload == rejection()
    end

    # A valid ally still receives Bolster even when the caster itself is capped.
    assert {_, [{:to_all, :server_spell_start, _} | _]} =
             Caster.cast(caster, @request, esper, now, world(ally, %{}))
  end

  defp apply_bolster(caster, esper, ally, auras, now, request \\ @request) do
    # Player spell units exclude expired effects from admission before the zone sweeps them.
    active = Map.reject(auras, fn {_, aura} -> Auras.expired?(aura, now) end)
    world = world(ally, active)
    {caster, actions} = Caster.cast(caster, request, esper, now, world)
    assert [{delay, id}] = for({:schedule, delay, id} <- actions, do: {delay, id})

    landed = now + delay
    {caster, actions} = Caster.execute(caster, id, esper, landed, world)
    effects = for {:apply_aura, guid, aura} <- actions, guid == ally.guid, do: aura

    expected =
      case request.tier do
        5 -> [{123_114, 8_000}]
        9 -> [{123_122, 8_000}, {229_005, 8_000}]
      end

    assert Enum.sort(Enum.map(effects, &{&1.effect_id, &1.duration})) == expected

    auras =
      Enum.reduce(effects, auras, fn aura, acc ->
        {acc, _events} = Auras.add(acc, aura, landed)
        acc
      end)

    {caster, auras, landed}
  end

  defp with_auras(unit, auras), do: Map.put(unit, :aura_caster_stacks, Auras.caster_stacks(auras))

  defp world(ally, auras) do
    unit = with_auras(ally, auras)
    %{unit: fn guid -> if guid == ally.guid, do: unit end}
  end

  defp player(guid, position) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      faction: 167,
      level: 50,
      class: 3,
      health: 300,
      max_health: 1_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(3, 50),
      alive?: true,
      vitals: %{15 => 500},
      auras: []
    }
  end

  defp rejection(spell \\ @bolster) do
    {:ok, writer} =
      ServerSpellCastResult.write(
        %ServerSpellCastResult{
          client_spell_cast_unique_id: @request.client_cast_id,
          spell4_id: spell,
          cast_result: 0x119
        },
        PacketWriter.new()
      )

    PacketWriter.to_binary(writer)
  end
end

defmodule BezgelorWorld.Spell.BolsterExpiryZoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Zone.Instance

  test "Tier 4 Bolster admits a new cast when a stack expires before the sweep" do
    {{world, instance} = zone, _} = start_zone()
    guid = enter_player(zone, 1, class: 3, level: 50)
    request = %{spell4_id: 52_138, target_id: guid, client_cast_id: 1}
    flush_sent()

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      now = System.monotonic_time(:millisecond)

      auras =
        Enum.reduce(1..2, %{}, fn id, auras ->
          aura = %{
            effect_unique_id: id,
            cast_id: id,
            spell4_id: request.spell4_id,
            caster_guid: guid,
            duration: 8_000
          }

          {auras, _} = Auras.add(auras, aura, now)
          auras
        end)

      state = put_in(state.player_info[guid][:auras], auras)
      {:noreply, refused} = Instance.handle_cast({:cast_spell, guid, request}, state)
      assert refused.player_info[guid].caster == state.player_info[guid].caster

      unswept = put_in(refused.player_info[guid].auras[1].expires_at, System.monotonic_time(:millisecond))
      {:noreply, accepted} = Instance.handle_cast({:cast_spell, guid, %{request | client_cast_id: 2}}, unswept)
      accepted
    end)

    assert_receive {:sent, 1, :server_spell_cast_result, _}
    assert_receive {:sent, 1, :server_spell_start, _}
  end
end
