defmodule BezgelorWorld.Spell.KineticRageStackTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerCombatLog, ServerSpellBuffsUpdate}
  alias BezgelorWorld.Spell.{AuraEffects, Auras, Caster, DamageCalculator}
  alias BezgelorWorld.Zone.{Instance, PlayerAuras, PlayerResources}

  @rage 79_757
  @drain 210_337
  @blade 30_896
  @blade_on 79_753
  @decay 82_838
  @guid 1
  @player %{character: %{level: 50}, properties: %{137 => 0.2, 138 => 1.0}}

  # The drain's row has no delay: it ticks as Rage lands, then every 250 ms. A stack that the Blade's own tick adds keeps
  # that cadence.
  test "Rage reports one aggregate count and scales both properties without restarting its drain" do
    {one, _} = rage(@player, 1, 0)
    assert_rage(one, 1)
    assert drain_aura(one).next_tick_at == 0
    {one, [%{effect_id: @drain}]} = PlayerAuras.advance_ticks(one, 0)
    assert drain_aura(one).next_tick_at == 250

    {two, packets} = rage(one, 2, 200)
    assert_rage(two, 2)
    assert buff_counts(packets) == [stack_packet(@guid, 2, 2)]
    assert drain_aura(two).next_tick_at == 250
    refute Enum.any?(Map.values(two.auras), & &1.expires_at)

    {one, packets, changes} =
      PlayerAuras.remove(two, @guid, {:spell4, @rage}, :removed, stacks: 1)

    assert_rage(one, 1)
    assert buff_counts(packets) == [stack_packet(@guid, 2, 1)]
    assert Enum.sort(changes.properties) == [137, 138]
    assert drain_aura(one).next_tick_at == 250

    {capped, _} =
      Enum.reduce(3..101, {two, []}, fn cast, {info, _} -> rage(info, cast, cast * 1_000) end)

    assert_rage(capped, 100)
  end

  test "an actual hit heals and logs less Lifesteal as Rage grows, then recovers as it decays" do
    {one, _} = rage(@player, 1, 0)
    {two, _} = rage(one, 2, 1_000)
    {decayed, _, _} = PlayerAuras.remove(two, @guid, {:spell4, @rage}, :removed, stacks: 1)
    {clear, _, _} = PlayerAuras.remove(decayed, @guid, {:spell4, @rage}, :removed, stacks: 1)

    for {info, share} <- [
          {@player, 0.2},
          {one, 0.185},
          {two, 0.17},
          {decayed, 0.185},
          {clear, 0.2}
        ] do
      actions = lifesteal_hit(info)
      assert [damage] = for({:damage, 2, amount, _} <- actions, do: amount)
      assert damage > 200
      healed = round(damage * share)
      assert [^healed] = for({:heal, @guid, amount} <- actions, do: amount)

      {:ok, writer} =
        ServerCombatLog.write(
          %ServerCombatLog{entry: {:life_steal, %{unit_id: @guid, amount: healed}}},
          PacketWriter.new()
        )

      assert {:to_all, :server_combat_log, PacketWriter.to_binary(writer)} in actions
    end
  end

  test "ten Rage stacks scale the Relentless Strikes hit but not another Physical spell" do
    {raging, _} =
      Enum.reduce(1..10, {@player, []}, fn cast, {info, _} -> rage(info, cast, cast * 1_000) end)

    unit = fn info ->
      properties = info |> PlayerResources.effective_properties() |> Map.put(35, 105.0)
      %{type: :player, level: 10, health: 1_000, max_health: 1_000, properties: properties}
    end

    victim = %{level: 10, health: 1_000, max_health: 1_000, shield: 0, properties: %{}}
    plain = unit.(@player)
    boosted = unit.(raging)
    # Both real rows deal Physical damage, but only the Relentless Strikes child is melee.
    {:ok, relentless} = Store.get(:spell4_effects, 177_056)
    {:ok, quick_draw} = Store.get(:spell4_effects, 99_526)
    assert relentless.damageType == quick_draw.damageType

    random = fn
      95, 103 -> 100
      _low, high -> high - 1
    end

    opts = [random: random]
    assert DamageCalculator.base_value(plain, victim, relentless) ==
             DamageCalculator.base_value(boosted, victim, relentless)

    assert {:hit, %{adjusted_damage: 78}} =
             DamageCalculator.calculate(plain, victim, relentless, opts)

    assert {:hit, %{adjusted_damage: 82}} =
             DamageCalculator.calculate(boosted, victim, relentless, opts)

    assert DamageCalculator.calculate(plain, victim, quick_draw, opts) ==
             DamageCalculator.calculate(boosted, victim, quick_draw, opts)
  end

  test "the drain honors Overdrive and a queued decay tick cannot remove a stack while Blade is on" do
    {one, _} = rage(@player, 1, 0)
    unit = %{guid: @guid, auras: [], aura_caster_stacks: Auras.caster_stacks(one.auras)}

    assert [{:proxy_tick, @guid, %{spell4_id: 79_758}}] =
             Caster.periodic_tick(drain_aura(one), unit)

    assert Caster.periodic_tick(drain_aura(one), %{unit | auras: [42_908]}) == []

    {:ok, spell} = Store.get(:spells, 82_839)
    [effect] = Store.get_spell4_effects(spell.id)
    target = %{unit: unit, effects: []}
    acc = {[target], [], []}

    assert {_, [{:remove_auras, @guid, {:spell4, @rage}, :removed, [stacks: 1]}], []} =
             AuraEffects.apply(effect, 1, target, 0, spell, unit, acc)

    assert AuraEffects.apply(effect, 1, target, 0, spell, %{unit | auras: [@blade_on]}, acc) ==
             acc
  end

  test "Augmented Blade grows Rage's drain and sends a one-stack update on manual toggle off" do
    {zone, _world_id} = start_zone()
    player = enter_player(zone, 9_100 + System.unique_integer([:positive]), class: 1, level: 50)
    Instance.change_vital(zone, player, 6, 1_000)
    flush_sent()
    cast(zone, player, @blade)

    eventually(fn -> stacks(zone, player) >= 4 end, 8_000)

    # Observe real energy changes separately from the buff icon's count updates.
    told =
      for {:server_entity_stat_update_float, data} <- collect(50),
          {:ok, ^player, r} <- [PacketReader.read_uint32(PacketReader.new(data))],
          {:ok, 3, r} <- [PacketReader.read_bits(r, 5)],
          {:ok, value, _} <- [PacketReader.read_float32(r)],
          do: value

    drains =
      for [before, after_drain] <- Enum.chunk_every(told, 2, 1, :discard),
          do: before - after_drain

    assert 10.0 in drains
    assert 15.0 in drains

    cast(zone, player, @blade, 0, 2)
    eventually(fn -> @decay in spells(zone, player) end)
    refute @blade_on in spells(zone, player)
    {cast_id, count} = rage_count(zone, player)
    assert count > 1
    packet = stack_packet(player, cast_id, count - 1)
    eventually(fn -> stacks(zone, player) == count - 1 end)

    assert [{:server_spell_buffs_update, ^packet}] =
             Enum.filter(collect(50), &(&1 == {:server_spell_buffs_update, packet}))

    eventually(fn -> stacks(zone, player) == 0 end, 8_000)
    eventually(fn -> @decay not in spells(zone, player) end)
  end

  defp rage(info, cast, now) do
    {:ok, spell} = Store.get(:spells, @rage)
    unit = %{guid: @guid, type: :player}
    target = %{unit: unit, effects: []}

    Store.get_spell4_effects(@rage)
    |> Enum.reduce({info, []}, fn effect, {info, packets} ->
      assert {_, [{:apply_aura, @guid, aura}], []} =
               AuraEffects.apply(
                 effect,
                 cast * 10 + Map.get(effect, :orderIndex, 0),
                 target,
                 0,
                 spell,
                 unit,
                 {[target], [], []}
               )

      # (cast by the Blade's own tick)
      aura = Map.merge(aura, %{cast_id: cast, periodic_origin: true})
      {info, sent, _} = PlayerAuras.apply(info, @guid, aura, now)
      {info, packets ++ sent}
    end)
  end

  defp assert_rage(info, count) do
    assert %{{@rage, @guid} => ^count} = Auras.caster_stacks(info.auras)
    assert Enum.all?(Map.values(info.auras), &(&1.stacks == count))
    props = PlayerResources.effective_properties(info)
    assert_in_delta props[137], 0.2 - 0.015 * count, 0.00001
    assert_in_delta props[138], 1.0 + 0.005 * count, 0.00001

    assert_in_delta DamageCalculator.lifesteal(%{level: 50, properties: props}),
                    max(0.2 - 0.015 * count, 0.0),
                    0.00001
  end

  defp lifesteal_hit(info) do
    caster = %{
      guid: @guid,
      type: :player,
      level: 50,
      health: 1_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      alive?: true,
      properties: PlayerResources.effective_properties(info)
    }

    victim = %{caster | guid: 2, type: :creature, health: 10_000, properties: %{42 => 0.0}}
    effect = %{id: 1, effectType: 8, damageType: 1, dataBits00: 0x3F80_0000, dataBits01: 1_000}

    aura = %{
      effect_unique_id: 7,
      caster_guid: @guid,
      spell4_id: 100,
      periodic: %{effect: effect, spell4: %{id: 100}, caster: caster, tick_ms: 1_000}
    }

    # The fixed periodic hit exercises the shared landed-hit path without lucky rolls.
    Caster.periodic_tick(aura, victim, random: fn _low, high -> high - 1 end)
  end

  defp drain_aura(info), do: Enum.find(Map.values(info.auras), &(&1.effect_id == @drain))

  defp buff_counts(packets),
    do: for({:to_all, :server_spell_buffs_update, data} <- packets, do: data)

  defp stack_packet(guid, cast_id, count) do
    {:ok, writer} =
      ServerSpellBuffsUpdate.write(
        %ServerSpellBuffsUpdate{
          buffs: [%{server_unique_id: cast_id, target_id: guid, count: count}]
        },
        PacketWriter.new()
      )

    PacketWriter.to_binary(writer)
  end

  defp auras(zone, guid), do: zone_state(zone).player_info[guid][:auras] || %{}
  defp spells(zone, guid), do: Auras.spell_ids(auras(zone, guid))
  defp stacks(zone, guid), do: elem(rage_count(zone, guid), 1)

  defp rage_count(zone, guid) do
    case Enum.find(Map.values(auras(zone, guid)), &(&1.effect_id == @drain)) do
      nil -> {nil, 0}
      aura -> {aura.cast_id, aura.stacks}
    end
  end
end
