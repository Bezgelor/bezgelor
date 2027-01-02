defmodule BezgelorWorld.Zone.PlayerAurasTest do
  @moduledoc """
  A player's auras, shields and resource decay as the zone keeps them
  (Zone.PlayerAuras, Zone.PlayerResources, Spell.Vital), with every packet
  checked by the client's parser.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.Spell.{PlayerProperties, Vital}
  alias BezgelorWorld.Zone.{HouseBar, PlayerAuras, PlayerResources}

  @guid 0x2000_0001

  defp info(class \\ 1, extra \\ %{}) do
    Map.merge(
      %{
        auras: %{},
        vitals: %{},
        properties: PlayerProperties.base(class, 6),
        character: %{class: class}
      },
      extra
    )
  end

  defp aura(spell4_id, id, extra \\ %{}) do
    Map.merge(
      %{
        effect_unique_id: id,
        effect_id: 1,
        spell4_id: spell4_id,
        type: 11,
        cc_state: nil,
        caster_guid: @guid,
        cast_id: id,
        duration: 5_000
      },
      extra
    )
  end

  defp check(outbound) do
    for {:to_all, opcode, bin} <- outbound,
        ClientOracle.available?(),
        do: assert({^opcode, :ok} = {opcode, ClientOracle.accepts?(opcode, bin)})
    outbound
  end

  test "an interrupt armor aura sends its maximum, then Stat 21; a CC hit spends it and sends it again" do
    {info, out, changes} =
      PlayerAuras.apply(
        info(),
        @guid,
        aura(76766, 1, %{interrupt_armor: 1, interrupt_armor_max: 1}),
        0
      )

    assert changes.interrupt_armor == 1

    assert [
             {:to_all, :server_unit_stat_bonus, _},
             {:to_all, :server_entity_stat_update_integer, _}
           ] =
             check(out)

    assert {1.0, 1} = shown_armor(out)
    assert PlayerAuras.interrupt_armor(info) == 1

    {:blocked, info, out} = PlayerAuras.interrupt_armor_hit(info, @guid)
    # The maximum stays while the aura lasts: the client shows broken armor.
    assert [{:to_all, :server_entity_stat_update_integer, _}] = check(out)
    assert PlayerAuras.interrupt_armor(info) == 0
    assert {:applies, _, []} = PlayerAuras.interrupt_armor_hit(info, @guid)

    # The aura ends with its point spent: the value does not change, the maximum does.
    {info, out, changes} = PlayerAuras.expire(info, @guid, 6_000)
    refute is_map_key(changes, :interrupt_armor)
    assert {+0.0, 0} = shown_armor(check(out))
    assert PlayerAuras.armor_shown(info, @guid) == []
  end

  # The client shows a player's interrupt armor out of the maximum of ServerUnitStatBonus (its second
  # float) and clamps Stat 21 to it, so the maximum has to come first (GitHub #2783).
  defp shown_armor(outbound) do
    assert [:server_unit_stat_bonus, :server_entity_stat_update_integer] ==
             for(
               {:to_all, op, _} <- outbound,
               op in [:server_unit_stat_bonus, :server_entity_stat_update_integer],
               do: op
             )

    {:to_all, _, bonus} = List.keyfind(outbound, :server_unit_stat_bonus, 1)
    {:to_all, _, stat} = List.keyfind(outbound, :server_entity_stat_update_integer, 1)
    {@guid, 21, <<max::little-float-32>>} = unit_stat(bonus, 32)
    {@guid, 21, <<value::little-32>>} = unit_stat(stat, 0)
    {max, value}
  end

  # A packet of a unit id, a stat of 5 bits and 32-bit fields: the unit, the stat and the field `skip` bits on.
  defp unit_stat(<<unit::little-32, rest::binary>>, skip) do
    bits = :binary.decode_unsigned(rest, :little)

    {unit, Bitwise.band(bits, 31),
     <<Bitwise.band(Bitwise.bsr(bits, 5 + skip), 0xFFFF_FFFF)::little-32>>}
  end

  test "modifier auras report their properties; stealth reports entered and left" do
    modifier = %{property: 100, priority: 3, percentage: 1.2, flat: 0.0, per_level: 0.0}
    {info, _out, changes} = PlayerAuras.apply(info(), @guid, aura(1, 1, %{modifier: modifier}), 0)
    assert changes.properties == [100]

    {info, out, changes} = PlayerAuras.apply(info, @guid, aura(38784, 2, %{stealth: true, duration: 0}), 0)
    assert changes.stealth == :entered and PlayerAuras.stealthed?(info)
    # The client takes the state from ServerUnitStealth: unit id, then the bit (1: stealthed).
    assert {:to_all, :server_unit_stealth, <<unit::little-32, _::7, 1::1>>} = List.keyfind(out, :server_unit_stealth, 1)
    assert unit == @guid

    {info, out, changes} = PlayerAuras.remove(info, @guid, :stealth, :removed)
    assert changes.stealth == :left and not PlayerAuras.stealthed?(info)

    assert [{:to_all, :server_spell_buff_remove, _}, {:to_all, :server_unit_stealth, <<_::32, _::7, 0::1>>}] =
             check(out)
  end

  test "source buffs refresh the destination rating of an active conversion" do
    conversion = %{property: 60, conversion: {47, 0.5}}
    source = %{property: 47, priority: 0, percentage: 0.0, flat: 50.0, per_level: 0.0}
    buff = aura(1, 2, %{modifier: source})

    {initial, _, changes} = PlayerAuras.apply(info(), @guid, buff, 0)
    assert changes.properties == [47]
    {_, _, changes} = PlayerAuras.remove(initial, @guid, {:spell4, 1}, :removed)
    assert changes.properties == [47]

    {converted, _, changes} =
      PlayerAuras.apply(info(), @guid, aura(58_994, 1, %{type: 145, modifier: conversion}), 0)

    assert changes.properties == [60]
    {boosted, _, changes} = PlayerAuras.apply(converted, @guid, buff, 0)
    assert changes.properties == [47, 60]
    {_, _, changes} = PlayerAuras.remove(boosted, @guid, {:spell4, 1}, :removed)
    assert changes.properties == [47, 60]
  end

  test "an ActionBarSet aura of slot 0 floats its bar above the action bar, as retail showed" do
    # "Project Fears" 26722 (Show and Tell): ActionBarShortcutSet 138, the effect's slot word (dataBits02) 0.
    # The retail recording shows it as a separate bar above the normal one (C-F1 to C-F4), the stock
    # ActionBarShortcut add-on's FloatingSpellBar (7); in the VehicleBar slot (0) the stock ActionBarFrame
    # hides the whole action bar instead.
    {:ok, spell4} = BezgelorData.Store.get(:spells, 26_722)
    [effect] = BezgelorData.Store.get_spell4_effects(26_722)
    t = %{unit: %{guid: @guid}, effects: []}

    {_, [{:apply_aura, @guid, aura}], _} =
      BezgelorWorld.Spell.AuraEffects.apply(effect, 9, t, 0, spell4, %{guid: @guid}, {[t], [], []})

    assert aura.action_bar == %{shortcut_set: 7, set_id: 138}

    {info, out, _} = PlayerAuras.apply(info(), @guid, Map.put(aura, :cast_id, 1), 0)
    assert [shown] = for({:to_player, :server_show_action_bar, bin} <- out, do: bin)
    assert bits(shown) == {7, 138, @guid}
    assert PlayerAuras.shown_bar(info, 7) == 138 and PlayerAuras.shown_bar(info, 0) == nil
  end

  test "every bar with slot word 1 takes the action bar's place, Dicey Deliveries' two among them" do
    # The rows with that word go to the VehicleBar (0), as retail recordings of other suits show (#1020): a
    # challenge's (44469), Snowblower Stoppage's (80397, 83529; the first of the two rows each has) and the
    # Delivery Worker's Uniform's (76240, 76588).
    for {spell, set} <- [
          {76_240, 1_574},
          {76_588, 1_575},
          {44_469, 409},
          {80_397, 1_639},
          {83_529, 1_639}
        ] do
      {:ok, spell4} = BezgelorData.Store.get(:spells, spell)
      effect = Enum.find(BezgelorData.Store.get_spell4_effects(spell), &(&1.effectType == 23))
      t = %{unit: %{guid: @guid}, effects: []}

      {_, [{:apply_aura, @guid, aura}], _} =
        BezgelorWorld.Spell.AuraEffects.apply(
          effect,
          9,
          t,
          0,
          spell4,
          %{guid: @guid},
          {[t], [], []}
        )

      assert aura.action_bar == %{shortcut_set: 0, set_id: set}, "#{spell}"
    end
  end

  test "the delivery bar and another suit's: the last one put on shows, and the other comes back" do
    # A challenge's bar (44469, set 409) and the uniform's (76240, set 1574) share the VehicleBar (0).
    other = %{shortcut_set: 0, set_id: 409}
    uniform = %{shortcut_set: 0, set_id: 1_574}

    for {{first, first_bar}, {second, second_bar}} <- [
          {{44_469, other}, {76_240, uniform}},
          {{76_240, uniform}, {44_469, other}}
        ] do
      {info, out, _} =
        PlayerAuras.apply(info(), @guid, aura(first, 1, %{action_bar: first_bar}), 0)

      assert bars(out) == [{0, first_bar.set_id, @guid}]

      {both, out, _} =
        PlayerAuras.apply(info, @guid, aura(second, 2, %{action_bar: second_bar}), 0)

      assert bars(out) == [{0, second_bar.set_id, @guid}]

      # The one on show ends: the other is sent again. The other ends: the one on show stays.
      {info, out, _} = PlayerAuras.remove(both, @guid, {:spell4, second}, :removed)
      assert bars(out) == [{0, first_bar.set_id, @guid}]
      {_, out, _} = PlayerAuras.remove(both, @guid, {:spell4, first}, :removed)
      assert bars(out) == [{0, second_bar.set_id, @guid}]

      # Both gone: nothing is left in the slot.
      {_, out, _} = PlayerAuras.remove(info, @guid, {:spell4, first}, :removed)
      assert bars(out) == [{0, 0, 0}]
    end
  end

  test "an ActionBarSet aura shows its bar to the holder and hides it when it ends" do
    # "c957 - charge retractor action bar" 44469: ActionBarShortcutSet 409, the effect's slot word 1: the VehicleBar
    # (0), in which the stock ActionBarFrame shows the bar in the action bar's place.
    {:ok, spell4} = BezgelorData.Store.get(:spells, 44_469)
    [effect] = BezgelorData.Store.get_spell4_effects(44_469)
    t = %{unit: %{guid: @guid}, effects: []}
    caster = %{guid: @guid}

    {_, [{:apply_aura, @guid, aura}], _} =
      BezgelorWorld.Spell.AuraEffects.apply(effect, 9, t, 0, spell4, caster, {[t], [], []})

    assert aura.action_bar == %{shortcut_set: 0, set_id: 409}

    {info, out, _} = PlayerAuras.apply(info(), @guid, Map.put(aura, :cast_id, 1), 0)
    assert [shown] = for({:to_player, :server_show_action_bar, bin} <- out, do: bin)

    # The bar's buttons cast through the set it shows (ClientGameCommand, `Zone.Instance.bar_button/3`).
    assert PlayerAuras.shown_bar(info, 0) == 409 and PlayerAuras.shown_bar(info, 1) == nil
    {info, out, _} = PlayerAuras.remove(info, @guid, {:spell4, 44_469}, :removed)
    assert [hidden] = for({:to_player, :server_show_action_bar, bin} <- out, do: bin)
    assert PlayerAuras.shown_bar(info, 0) == nil

    # With a bot out only this bar goes: the bot's, in the pet bar slot (1), stays.
    bot = %{expires_at: nil, passive: false}

    {info, _, _} =
      PlayerAuras.apply(Map.put(info(), :pets, %{1 => bot}), @guid, Map.put(aura, :cast_id, 2), 0)

    {_info, out, _} = PlayerAuras.remove(info, @guid, {:spell4, 44_469}, :removed)
    assert [back] = for({:to_player, :server_show_action_bar, bin} <- out, do: bin)
    assert bits(back) == {0, 0, 0}

    # ShortcutSet (4 bits), ActionBarShortcutSetId (14 bits), the unit (32 bits); set 0 with
    # unit 0 hides it.
    assert bits(shown) == {0, 409, @guid} and bits(hidden) == {0, 0, 0}

    if ClientOracle.available?() do
      assert :ok = ClientOracle.accepts?(:server_show_action_bar, shown)
      assert :ok = ClientOracle.accepts?(:server_show_action_bar, hidden)
    end
  end

  test "a ride's bar stays in the vehicle slot when a suit's aura comes and goes" do
    # The rocket bike (22404) shows set 320 there: how its pilot acts.
    bar = %{action_bar: %{shortcut_set: 0, set_id: 409}}

    for ride <- [:mount, :taxi] do
      riding = Map.put(info(), ride, %{creature_id: 22_404})
      {info, out, _} = PlayerAuras.apply(riding, @guid, aura(44_469, 1, bar), 0)
      assert bars(out) == [{0, 320, @guid}]
      {_, out, _} = PlayerAuras.remove(info, @guid, {:spell4, 44_469}, :removed)
      assert bars(out) == [{0, 320, @guid}]
    end
  end

  test "in a residence the floating slot goes back to the house's bar; elsewhere, and in another slot, it is hidden (#3387)" do
    # The Workbench of the Large Training Grounds (45094): set 419 in the FloatingSpellBar (7), 1658 in the VehicleBar (0).
    bar = fn slot, set -> %{action_bar: %{shortcut_set: slot, set_id: set}} end
    home = HouseBar.entered(info())

    ends = fn info, slot, set ->
      {info, _, _} = PlayerAuras.apply(info, @guid, aura(45_094, 1, bar.(slot, set)), 0)
      {_, out, _} = PlayerAuras.remove(info, @guid, {:spell4, 45_094}, :removed)
      bars(out)
    end

    assert ends.(home, 7, 419) == [{7, 1553, @guid}]
    assert ends.(home, 0, 1658) == [{0, 0, 0}]
    assert ends.(info(), 7, 419) == [{7, 0, 0}]
    # A player on their way out has none to go back to.
    assert ends.(HouseBar.left(home), 7, 419) == [{7, 0, 0}]
  end

  defp bars(outbound),
    do: for({:to_player, :server_show_action_bar, bin} <- outbound, do: bits(bin))

  defp bits(bin) do
    r = BezgelorProtocol.PacketReader.new(bin)
    {:ok, set, r} = BezgelorProtocol.PacketReader.read_bits(r, 4)
    {:ok, id, r} = BezgelorProtocol.PacketReader.read_bits(r, 14)
    {:ok, unit, _} = BezgelorProtocol.PacketReader.read_bits(r, 32)
    {set, id, unit}
  end

  test "weak absorb expiry or dispel leaves the stronger pool in either cast order" do
    strong = aura(32_823, 1, %{absorb: 500})
    weak = aura(32_823, 2, %{absorb: 200, caster_guid: @guid + 1, duration: 1_000})

    for [first, second] <- [[strong, weak], [weak, strong]] do
      {info, _, _} = PlayerAuras.apply(info(), @guid, first, 0)
      {info, _, _} = PlayerAuras.apply(info, @guid, second, 100)
      assert %{1 => _, 2 => _} = info.auras
      assert %{effect_unique_id: 1} = PlayerResources.active_absorb(info, 100)
      assert PlayerResources.absorb_left(info, 100) == 500

      {expired, _, _} = PlayerAuras.expire(info, @guid, 1_100)
      {dispelled, _, _} = PlayerAuras.remove(info, @guid, {:effect_unique_id, 2}, :dispelled)

      for remaining <- [expired, dispelled] do
        assert Map.keys(remaining.auras) == [1]
        assert %{effect_unique_id: 1} = PlayerResources.active_absorb(remaining, 1_100)
        assert PlayerResources.absorb_left(remaining, 1_100) == 500
      end

      {owner_dispelled, _, _} =
        PlayerAuras.remove(info, @guid, {:effect_unique_id, 1}, :dispelled)

      assert Map.keys(owner_dispelled.auras) == [2]

      assert %{effect_unique_id: 2, amount: 200} =
               PlayerResources.active_absorb(owner_dispelled, 100)
    end
  end

  test "a recast rebinds its retained pool or replaces it if stronger" do
    {info, _, _} = PlayerAuras.apply(info(), @guid, aura(32_823, 1, %{absorb: 500}), 0)
    info = PlayerResources.consume_absorb(info, 80, 50)

    weak = aura(32_823, 2, %{absorb: 100, duration: 7_000})
    {weak_recast, _, _} = PlayerAuras.apply(info, @guid, weak, 100)
    assert Map.keys(weak_recast.auras) == [2]
    assert %{effect_unique_id: 2} = PlayerResources.active_absorb(weak_recast, 100)
    assert PlayerResources.absorb_left(weak_recast, 4_999) == 420
    assert PlayerResources.absorb_left(weak_recast, 5_000) == 0

    {dispelled, _, _} = PlayerAuras.remove(weak_recast, @guid, {:effect_unique_id, 2}, :dispelled)
    assert PlayerResources.absorb_left(dispelled, 100) == 0

    strong = aura(32_823, 3, %{absorb: 600, duration: 6_000})
    {strong_recast, _, _} = PlayerAuras.apply(weak_recast, @guid, strong, 200)
    assert Map.keys(strong_recast.auras) == [3]
    assert %{effect_unique_id: 3} = PlayerResources.active_absorb(strong_recast, 200)
    assert PlayerResources.absorb_left(strong_recast, 6_199) == 600

    {expired, _, _} = PlayerAuras.expire(strong_recast, @guid, 6_200)
    assert PlayerResources.active_absorb(expired, 6_200) == nil
    assert expired.auras == %{}
  end

  test "an expired owner yields to the survivor's unspent remainder before aura cleanup" do
    weak = aura(32_823, 1, %{absorb: 500})
    strong = aura(32_823, 2, %{absorb: 600, caster_guid: @guid + 1, duration: 1_000})

    {info, _, _} = PlayerAuras.apply(info(), @guid, weak, 0)
    info = PlayerResources.consume_absorb(info, 100, 50)
    {info, _, _} = PlayerAuras.apply(info, @guid, strong, 100)
    info = PlayerResources.consume_absorb(info, 250, 150)

    assert %{effect_unique_id: 2, amount: 350} = PlayerResources.active_absorb(info, 1_099)
    assert %{effect_unique_id: 1, amount: 400} = PlayerResources.active_absorb(info, 1_100)

    # A hit can arrive before the zone processes the expired aura.
    info = PlayerResources.consume_absorb(info, 100, 1_100)
    {info, _, _} = PlayerAuras.expire(info, @guid, 1_100)
    assert Map.keys(info.auras) == [1]
    assert %{effect_unique_id: 1, amount: 300} = PlayerResources.active_absorb(info, 1_100)
    assert PlayerResources.absorb_left(info, 5_000) == 0
  end

  test "successive strikes only see one absorb per surviving application" do
    grants = [
      aura(32_823, 1, %{absorb: 500}),
      aura(32_823, 2, %{absorb: 400, cast_id: 1, effect_id: 2}),
      aura(32_823, 3, %{absorb: 200, caster_guid: @guid + 1}),
      aura(32_823, 4, %{absorb: 300, caster_guid: @guid + 1, cast_id: 3, effect_id: 2}),
      aura(32_823, 5, %{absorb: 100, caster_guid: @guid + 2})
    ]

    info =
      Enum.reduce(grants, info(), fn grant, info ->
        {info, _, _} = PlayerAuras.apply(info, @guid, grant, 0)
        info
      end)

    info = PlayerResources.consume_absorb(info, 250, 50)
    assert PlayerResources.absorb_pools(info, 50) == [250, 300, 100]

    info = PlayerResources.consume_absorb(info, 250, 100)
    {info, _, _} = PlayerAuras.remove(info, @guid, {:effect_unique_id, 1}, :consumed)
    assert PlayerResources.absorb_pools(info, 100) == [300, 100]
  end

  test "persistence: Spell Surge's buff goes below 25 Spell Power" do
    {info, _, _} = PlayerAuras.apply(info(7), @guid, aura(47439, 1, %{duration: 0, persistence: [36425]}), 0)
    {kept, [], _} = PlayerAuras.check_persistence(info, @guid, %{vitals: %{9 => 80.0}, class: 7})
    assert map_size(kept.auras) == 1
    {gone, out, _} = PlayerAuras.check_persistence(info, @guid, %{vitals: %{9 => 10.0}, class: 7})
    assert gone.auras == %{}
    check(out)
  end

  describe "shields" do
    defp shielded do
      info(1, %{properties: Map.merge(PlayerProperties.base(1, 6), %{41 => 400.0})})
    end

    test "full on entry, hits take from it, it refills after the reboot time" do
      {info, out} = PlayerResources.enter(shielded(), @guid)
      assert PlayerResources.shield(info) == 400
      assert Enum.any?(check(out), &match?({:to_all, :server_entity_stat_update_integer, _}, &1))

      {info, out} = PlayerResources.consume_shield(info, @guid, 150, 1_000)
      check(out)
      assert PlayerResources.shield(info) == 250

      # 2.5 s reboot (ShieldRebootTime), then 25% of the maximum per 500 ms.
      assert {^info, []} = PlayerResources.regen_shield(info, @guid, 3_000, 250)
      {info, [_]} = PlayerResources.regen_shield(info, @guid, 3_500, 250)
      assert PlayerResources.shield(info) == 300
    end

    test "HealShields restores up to the maximum" do
      {info, _} = PlayerResources.enter(shielded(), @guid)
      {info, _} = PlayerResources.consume_shield(info, @guid, 100, 0)
      {info, [_]} = PlayerResources.heal_shield(info, @guid, 500)
      assert PlayerResources.shield(info) == 400
      assert {^info, []} = PlayerResources.heal_shield(info, @guid, 10)
    end
  end

  test "a Medic's Actuators start full and refill out of combat, not in it" do
    {info, out} = PlayerResources.enter(info(4), @guid)
    assert info.vitals[6] == 4.0
    assert Enum.any?(check(out), &match?({:to_all, :server_entity_stat_update_float, _}, &1))

    {info, out} = PlayerResources.modify_vital(info, @guid, 6, -4, 4)
    check(out)
    assert info.vitals[6] == 0.0

    assert {^info, []} = PlayerResources.regen(info, @guid, true, 1_500)
    {info, out} = PlayerResources.regen(info, @guid, false, 1_500)
    assert Enum.any?(check(out), &match?({:to_all, :server_entity_stat_update_float, _}, &1))
    assert info.vitals[6] == 1.0

    # A Warrior's Resource1 (Kinetic Energy) still starts empty and doesn't refill.
    {warrior, _} = PlayerResources.enter(info(1), @guid)
    refute Map.has_key?(warrior.vitals, 6)
    assert {^warrior, []} = PlayerResources.regen(warrior, @guid, false, 1_500)
  end

  test "a Power Charge stack is removed when its caster-persistence gate stops holding" do
    {info, _, _} =
      PlayerAuras.apply(info(4), @guid, aura(42_569, 1, %{duration: 0, persistence: [903]}), 0)

    fighting = %{in_combat?: true, vitals: %{6 => 1.0}, class: 4}
    calm = %{in_combat?: false, vitals: %{6 => 1.0}, class: 4}

    {kept, [], _} = PlayerAuras.check_persistence(info, @guid, fighting)
    assert map_size(kept.auras) == 1

    {gone, out, changes} = PlayerAuras.check_persistence(info, @guid, calm)
    assert gone.auras == %{}
    assert [{:to_all, :server_spell_buff_remove, _}] = check(out)
    assert [{:removed, %{spell4_id: 42_569}, :persistence}] = changes.events
  end

  test "builder resources drain out of combat after 3 s, not for Warriors or Medics" do
    props = PlayerProperties.base(2, 6)
    assert [] = Vital.decay(%{6 => 500.0}, props, 2, 2_000, 1_000)
    [{6, delta}] = Vital.decay(%{6 => 500.0}, props, 2, 3_000, 1_000)
    assert delta < 0
    assert [] = Vital.decay(%{6 => 500.0}, PlayerProperties.base(1, 6), 1, 10_000, 1_000)
    assert [] = Vital.decay(%{6 => 3.0}, PlayerProperties.base(4, 6), 4, 10_000, 1_000)
  end

  for {resource, class, loss} <- [{"Volatility", 2, 10.0}, {"Psi", 3, 0.5}] do
    test "#{resource} starts decaying 3 s after the later real gain or combat exit" do
      {info, _} = PlayerResources.enter(info(unquote(class)), @guid)
      cap = info.properties[10]
      info = %{info | vitals: Map.put(info.vitals, 6, cap)}

      for {events, due} <- [
            {%{entered_at: -20_000, resource_gained_at: -5_000}, -2_000},
            {%{entered_at: -20_000, left_combat_at: -5_000}, -2_000},
            {%{entered_at: -20_000, resource_gained_at: -5_000, left_combat_at: -9_000}, -2_000},
            {%{entered_at: -20_000, resource_gained_at: -9_000, left_combat_at: -5_000}, -2_000},
            {%{entered_at: -5_000}, -2_000},
            {%{entered_at: -20_000, resource_gained_at: 0}, 3_000}
          ] do
        info = Map.merge(info, events)
        assert {^info, []} = PlayerResources.regen(info, @guid, false, 1_000, due - 1)
        assert {^info, []} = PlayerResources.regen(info, @guid, true, 1_000, due)

        assert {%{vitals: %{6 => remaining}}, [{:to_all, :server_entity_stat_update_float, _}]} =
                 PlayerResources.regen(info, @guid, false, 1_000, due)

        assert remaining == cap - unquote(loss)
      end
    end
  end

  # Retail combat logs: docs/research/2026-12-29-kinetic-energy-decay.md.
  describe "Kinetic Energy drain" do
    @kinetic 6

    # The last gain at 0 on the drain's clock.
    defp warrior(energy, extra \\ %{}), do: info(1, Map.merge(%{vitals: %{@kinetic => energy}, kinetic_gain_at: 0}, extra))

    # Every step as the zone runs them, each at the time it is due, up to `until`: `[{time, energy, packets}]`.
    defp steps(info, until, taken \\ []) do
      case PlayerResources.kinetic_due(info, 0) do
        {info, due} when is_integer(due) and due <= until ->
          {info, out} = PlayerResources.drain_kinetic(info, @guid, due)
          steps(info, until, [{due, info.vitals[@kinetic], length(out)} | taken])

        {info, _due} ->
          {info, Enum.reverse(taken)}
      end
    end

    test "from 1.5 s after the last gain, one step every 250 ms, each sent: 40 from 800 up, 30 below, down to 0" do
      {empty, taken} = steps(warrior(1_000.0), 60_000)

      energies =
        [960.0, 920.0, 880.0, 840.0, 800.0, 760.0] ++ Enum.map(730..10//-30, &(&1 / 1)) ++ [0.0]

      assert taken == for({energy, n} <- Enum.with_index(energies), do: {1_500 + 250 * n, energy, 1})
      assert empty.vitals[@kinetic] == 0.0
      assert {_, nil} = PlayerResources.kinetic_due(empty, 60_000)
    end

    test "nothing drains before a step is due, and a late step takes the missed ones with it" do
      info = warrior(500.0)
      assert {^info, []} = PlayerResources.drain_kinetic(info, @guid, 1_499)
      {info, [_]} = PlayerResources.drain_kinetic(info, @guid, 2_010)
      assert info.vitals[@kinetic] == 410.0
      assert {_, 2_250} = PlayerResources.kinetic_due(info, 2_010)
    end

    test "every gain restarts the clock, one at the maximum too; nothing else does" do
      cap = warrior(0.0).properties[10]
      info = warrior(cap, %{kinetic_drain_at: 1_500})
      dash = Vital.dash()
      info = put_in(info.vitals[dash], 0.0)

      before = System.monotonic_time(:millisecond)

      # At the maximum: no packet, a new wait. Vital 4 (Kinetic Cell) is the Warrior's name for the same resource.
      for vital <- [@kinetic, 4] do
        {gained, out} = PlayerResources.modify_vital(info, @guid, vital, 150, 1)
        assert out == []
        assert gained.vitals[@kinetic] == cap
        assert gained.kinetic_gain_at >= before, "a gain at the maximum did not restart the clock"
        refute Map.has_key?(gained, :kinetic_drain_at)
        assert {_, due} = PlayerResources.kinetic_due(gained, before)
        assert due == gained.kinetic_gain_at + 1_500
      end

      # A cost, a gain of nothing, another resource's gain, a lowered maximum, regeneration.
      for changed <- [
            elem(PlayerResources.modify_vital(info, @guid, @kinetic, -250, 1), 0),
            elem(PlayerResources.modify_vital(info, @guid, @kinetic, 0, 1), 0),
            elem(PlayerResources.modify_vital(info, @guid, dash, 50, 1), 0),
            elem(PlayerResources.clamp(put_in(info.properties[10], 500.0), @guid), 0),
            elem(PlayerResources.regen(info, @guid, false, 500), 0)
          ] do
        assert changed.kinetic_gain_at == 0
        assert changed.kinetic_drain_at == 1_500
      end
    end

    test "spending leaves the next step where it was" do
      {info, [{1_500, 960.0, 1}]} = steps(warrior(1_000.0), 1_500)
      {info, _} = PlayerResources.modify_vital(info, @guid, @kinetic, -250, 1)
      assert {_, [{1_750, 680.0, 1}, {2_000, 650.0, 1}]} = steps(info, 2_000)
    end

    test "regeneration does not drain it, and only a Warrior has a step due" do
      info = warrior(500.0)

      for combat? <- [true, false] do
        {regenerated, _} = PlayerResources.regen(info, @guid, combat?, 500, 9_000)
        assert regenerated.vitals[@kinetic] == 500.0
      end

      assert {_, nil} = PlayerResources.kinetic_due(info(3, %{vitals: %{@kinetic => 5.0}}), 0)
    end

    test "not under Overdrive (42908), and on with the next step when it ends" do
      {held, taken} = steps(warrior(500.0, %{auras: %{1 => aura(42_908, 1)}}), 9_600)
      assert Enum.all?(taken, &match?({_, 500.0, 0}, &1))
      assert {_, [{9_750, 470.0, 1}]} = steps(%{held | auras: %{}}, 9_750)
    end

    test "the Energy Decay AMPs' property 117 scales the step" do
      slowed = warrior(840.0)
      slowed = %{slowed | properties: Map.put(slowed.properties, 117, 0.8)}
      assert {_, [{1_500, 808.0, 1}, {1_750, 776.0, 1}, {2_000, 752.0, 1}]} = steps(slowed, 2_000)
    end
  end
end
