defmodule BezgelorWorld.Spell.AurasTest do
  @moduledoc """
  The aura container (stacking from Spell4StackGroup, removal selectors,
  expiry, ticks), its packets (checked by the client's parser), procs and
  interrupt armor, with the client's own tables.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.Spell.{AuraEffects, AuraPackets, Auras, Caster, InterruptArmor, Procs}

  @me 0x2000_0001
  @other 0x2000_0002
  @mob 0x4000_0001

  # Medic Power Charge (group 1450: cap 2, type 1), Analyze Weakness' debuff
  # (1290: cap 1, type 1), Phantasmal Armor (387: cap 1, type 0), Spell
  # Surge's buff (group list with spell group 615), "Add 5 Volatility" (group 2).
  @power_charge 42569
  @analyze_debuff 60738
  @phantasmal_armor 32823
  @surge_buff 47439
  @test_dot 42145
  # Fatal Wounds' periodic proxy (Stalker AMP 798, group 707: cap 1, type 1, delayTime 0).
  @fatal_wounds 40935

  defp aura(spell4_id, opts) do
    Map.merge(
      %{
        effect_unique_id: Keyword.get(opts, :id, System.unique_integer([:positive])),
        effect_id: 1,
        spell4_id: spell4_id,
        type: 17,
        cc_state: Keyword.get(opts, :cc),
        caster_guid: Keyword.get(opts, :caster, @me),
        cast_id: Keyword.get(opts, :cast, 1),
        duration: Keyword.get(opts, :duration, 10_000)
      },
      Map.new(Keyword.get(opts, :extra, %{}))
    )
  end

  defp packet(%module{} = packet) do
    {:ok, w} = module.write(packet, BezgelorProtocol.PacketWriter.new())
    {module.opcode(), BezgelorProtocol.PacketWriter.to_binary(w)}
  end

  defp add(auras, a, now \\ 0) do
    {auras, events} = Auras.add(auras, a, now)
    {auras, events}
  end

  describe "stacking (Spell4StackGroup)" do
    test "the same spell from the same caster refreshes (ungrouped group 2)" do
      {auras, _} = add(%{}, aura(@test_dot, id: 1, cast: 1))
      {auras, events} = add(auras, aura(@test_dot, id: 2, cast: 2), 500)

      assert Map.keys(auras) == [2]
      assert [{:removed, %{effect_unique_id: 1}, :replaced}, {:added, %{effect_unique_id: 2}}] = events
      assert auras[2].expires_at == 10_500
    end

    test "different casters' copies of an ungrouped spell stay apart" do
      {auras, _} = add(%{}, aura(@test_dot, id: 1, cast: 1))
      {auras, _} = add(auras, aura(@test_dot, id: 2, cast: 1, caster: @other))
      assert map_size(auras) == 2
    end

    test "a stacking spell that only changes the size keeps every cast (Build Snowlopp)" do
      # The client multiplies the unit's size for each cast that lands and divides it for each that is removed
      # (0x1405d8c60, 0x1405d8a50), so a cast that replaced the one before would undo its growth.
      snowlopp = 30_858

      {auras, events} =
        Enum.reduce(1..3, {%{}, []}, fn n, {auras, events} ->
          {auras, more} = add(auras, aura(snowlopp, id: n, cast: n, duration: 0))
          {auras, events ++ more}
        end)

      assert Enum.sort(Map.keys(auras)) == [1, 2, 3]
      assert Enum.all?(events, &match?({:added, _}, &1))
      assert Auras.stack_counts(auras) == %{snowlopp => 3}

      # Up to the group's cap (284: 5): the sixth takes the place of the oldest, by its time and not by its id.
      auras =
        for {cast, at} <- [{16, 1}, {15, 2}, {14, 3}, {13, 4}, {12, 5}], reduce: %{} do
          auras -> auras |> add(aura(snowlopp, id: cast, cast: cast, duration: 0), at) |> elem(0)
        end

      {auras, events} = add(auras, aura(snowlopp, id: 11, cast: 11, duration: 0), 6)
      assert map_size(auras) == 5

      assert [{:removed, %{effect_unique_id: 16}, :replaced}, {:added, %{effect_unique_id: 11}}] =
               events
    end

    test "Power Charge stacks to its cap of 2 (one application carries the count)" do
      {auras, _} = add(%{}, aura(@power_charge, id: 1, cast: 1, duration: 0))
      {auras, e2} = add(auras, aura(@power_charge, id: 2, cast: 2, duration: 0))
      {auras, e3} = add(auras, aura(@power_charge, id: 3, cast: 3, duration: 0))

      assert Map.keys(auras) == [3]
      assert auras[3].stacks == 2
      assert Enum.any?(e2, &match?({:stacks, %{effect_unique_id: 2}, 2}, &1))
      assert Enum.any?(e3, &match?({:stacks, %{effect_unique_id: 3}, 2}, &1))
    end

    test "a shared (type 1) debuff from another caster replaces the first" do
      # Devastator Probes, group 744.
      {auras, _} = add(%{}, aura(52_310, id: 1, cast: 1))
      {auras, events} = add(auras, aura(52_310, id: 2, cast: 7, caster: @other))
      assert Map.keys(auras) == [2]
      assert [{:removed, _, :replaced}, {:added, _}] = events
    end

    test "each Stalker keeps one Analyze Weakness mark across ranks and refreshes" do
      for spell <- [@analyze_debuff | Enum.to_list(60_741..60_748)] do
        {auras, _} = add(%{}, aura(spell, id: 1, cast: 1))
        {auras, events} = add(auras, aura(spell, id: 2, cast: 1, caster: @other), 500)
        assert [{:added, _}] = events
        assert auras[1].expires_at == 10_000

        {auras, events} = add(auras, aura(spell, id: 3, cast: 2), 800)
        assert [{:removed, %{effect_unique_id: 1}, :replaced}, {:added, _}] = events
        assert auras[2].expires_at == 10_500
        assert auras[3].expires_at == 10_800
      end
    end

    test "a higher rank of a Stalker's own Analyze Weakness takes the mark's place, a lower one does not" do
      {auras, _} = add(%{}, aura(@analyze_debuff, id: 1, cast: 1, caster: @other))
      {auras, _} = add(auras, aura(@analyze_debuff, id: 2, cast: 1))
      {auras, events} = add(auras, aura(60_748, id: 3, cast: 2), 500)
      assert [{:removed, %{effect_unique_id: 2}, :replaced}, {:added, _}] = events

      # (Spell4 stackPriority rises with the rank, `Auras.add/4`)
      assert {^auras, [{:refused, _}]} = add(auras, aura(@analyze_debuff, id: 4, cast: 3), 800)
      assert auras |> Map.keys() |> Enum.sort() == [1, 3]
    end

    test "a per-caster (type 0) buff from two casters stays twice" do
      {auras, _} = add(%{}, aura(@phantasmal_armor, id: 1, cast: 1))
      {auras, _} = add(auras, aura(@phantasmal_armor, id: 2, cast: 7, caster: @other))
      assert map_size(auras) == 2
    end

    # Fatal Wounds (Stalker AMP 798): its proxy 40935 is in group 707 (cap 1, type 1). A WildStar Logs
    # raid report with four Stalkers shows their copies ticking on the boss in the same second.
    test "Fatal Wounds is kept per caster: another Stalker's copy does not replace the first" do
      {auras, _} = add(%{}, aura(@fatal_wounds, id: 1, cast: 1, duration: 8_000))
      {auras, events} = add(auras, aura(@fatal_wounds, id: 2, cast: 7, caster: @other, duration: 8_000))
      assert map_size(auras) == 2
      assert [{:added, _}] = events
    end

    # "Recommended Doses" (8062, 7757): the fire shot takes health as it lands, then every 500 ms (recording).
    test "the fire of Vera and of the Inquisitor hurts as it lands, another burn one tick later" do
      for {spell, first} <- [{69_369, 0}, {69_510, 0}, {@phantasmal_armor, 500}] do
        burn = Map.put(aura(spell, id: 1, cast: 1, duration: 7_000), :periodic, %{tick_ms: 500})
        {auras, _} = Auras.add(%{}, burn, 0)
        assert %{1 => %{next_tick_at: ^first}} = auras
      end

      burn = Map.put(aura(69_369, id: 1, cast: 1, duration: 7_000), :periodic, %{tick_ms: 500})
      {auras, _} = Auras.add(%{}, burn, 0)

      {_, ticks} =
        Enum.reduce(0..8_000//250, {auras, 0}, fn now, {auras, ticks} ->
          {auras, due} = Auras.advance_ticks(auras, now)
          {auras, ticks + length(due)}
        end)

      assert ticks == 15
    end

    test "Fatal Wounds from the same Stalker still refreshes (cap 1)" do
      {auras, _} = add(%{}, aura(@fatal_wounds, id: 1, cast: 1, duration: 8_000))
      {auras, events} = add(auras, aura(@fatal_wounds, id: 2, cast: 2, duration: 8_000), 1_500)
      assert Map.keys(auras) == [2]
      assert [{:removed, _, :replaced}, {:added, _}] = events
    end

    # Annihilation's Tier 8 mark 77045 and the old wave spells' counter 60067 share group 1267 (cap 1, type 1).
    test "Annihilation's mark is kept per caster, and the counter of its group is not" do
      for {spell, kept} <- [{77_045, [1, 2]}, {60_067, [2]}] do
        {auras, _} = add(%{}, aura(spell, id: 1, cast: 1, duration: 1_000))
        {auras, _} = add(auras, aura(spell, id: 2, cast: 7, caster: @other, duration: 1_000))
        assert Enum.sort(Map.keys(auras)) == kept, "#{spell}"
      end

      # The same Medic's next pulse still replaces their mark.
      {auras, _} = add(%{}, aura(77_045, id: 1, cast: 1, duration: 1_000))
      {auras, _} = add(auras, aura(77_045, id: 2, cast: 2, duration: 1_000), 500)
      assert Map.keys(auras) == [2]
    end

    test "effects of one cast are one application" do
      {auras, _} = add(%{}, aura(@power_charge, id: 1, cast: 1))
      {auras, events} = add(auras, aura(@power_charge, id: 2, cast: 1))
      assert map_size(auras) == 2
      assert [{:added, _}] = events
      assert Auras.stack_counts(auras) == %{@power_charge => 1}

      {auras, _} = add(auras, aura(@power_charge, id: 3, cast: 2))
      {auras, _} = add(auras, aura(@power_charge, id: 4, cast: 2))
      assert Auras.stack_counts(auras) == %{@power_charge => 2}
    end
  end

  describe "expiry, ticks, removal" do
    test "a duration of 0 lasts until removed; timed auras expire" do
      {auras, _} = add(%{}, aura(@surge_buff, id: 1, duration: 0))
      {auras, _} = add(auras, aura(@test_dot, id: 2, cast: 2, duration: 1_000))
      assert auras[1].expires_at == nil

      {auras, events} = Auras.expire(auras, 1_000)
      assert Map.keys(auras) == [1]
      assert [{:removed, %{effect_unique_id: 2}, :expired}] = events
    end

    test "periodic auras tick every tickTime while they last" do
      periodic = %{kind: :heal, tick_ms: 2_000}
      {auras, _} = add(%{}, aura(41334, id: 1, duration: 4_000, extra: %{periodic: periodic}))
      assert auras[1].next_tick_at == 2_000
      assert {_, []} = Auras.advance_ticks(auras, 1_999)
      {auras, [_]} = Auras.advance_ticks(auras, 2_000)
      {auras, [_]} = Auras.advance_ticks(auras, 4_000)
      assert {_, []} = Auras.advance_ticks(auras, 6_000)
    end

    # A solo WildStar Logs report: every Fatal Wounds application dealt a tick at once, then one a second.
    test "Fatal Wounds' proxy ticks as it lands, then every second" do
      periodic = %{kind: :proxy, tick_ms: 1_000}
      {auras, _} = add(%{}, aura(@fatal_wounds, id: 1, duration: 8_000, extra: %{periodic: periodic}), 500)
      assert auras[1].next_tick_at == 500
      {auras, [_]} = Auras.advance_ticks(auras, 500)
      assert auras[1].next_tick_at == 1_500

      # A refresh ticks at once as well.
      refresh = aura(@fatal_wounds, id: 2, cast: 2, duration: 8_000, extra: %{periodic: periodic})
      {auras, _} = add(auras, refresh, 1_200)
      assert auras[2].next_tick_at == 1_200
    end

    test "Spectral Form gives a point on landing and every second through expiry" do
      {:ok, spell} = Store.get(:spells, 70_369)
      [row] = Store.get_spell4_effects(spell.id)
      caster = %{guid: @me, type: :player, class: 3, level: 50, alive?: true, properties: %{}}
      entry = %{unit: caster, flags: 1, effects: []}

      assert {_, [{:apply_aura, @me, aura}], []} =
               Caster.run_effect(row, spell, caster, {[entry], [], []}, %{effect_id: fn -> 1 end})

      {auras, _} = add(%{}, aura, 500)
      assert auras[1].expires_at == 5_500

      auras =
        Enum.reduce(0..5, auras, fn second, auras ->
          now = 500 + second * 1_000
          assert {_, []} = Auras.advance_ticks(auras, now - 1)
          assert {next, [tick]} = Auras.advance_ticks(auras, now)
          assert [{:proxy_tick, @me, %{spell4_id: 32_822}}] = Caster.periodic_tick(tick, caster)
          next
        end)

      assert {_, []} = Auras.advance_ticks(auras, 6_500)
    end

    test "other periodic auras still tick one tickTime after they land" do
      periodic = %{kind: :proxy, tick_ms: 1_000}
      {auras, _} = add(%{}, aura(@test_dot, id: 1, duration: 8_000, extra: %{periodic: periodic}), 500)
      assert auras[1].next_tick_at == 1_500
    end

    for {kind, spell_id, tick_row, faction} <- [
          {:heal, 77_076, 200_305, 166},
          {:damage, 79_300, 208_614, 171}
        ] do
      test "renewing Field Probes preserves the waiting #{kind} on a later effect row" do
        kind = unquote(kind)
        spell_id = unquote(spell_id)
        tick_row = unquote(tick_row)
        {:ok, spell} = Store.get(:spells, spell_id)
        effects = Store.get_spell4_effects(spell_id)
        refute hd(effects).id == tick_row

        caster = %{
          guid: @me,
          type: :player,
          faction: 166,
          level: 50,
          properties: %{35 => 400.0, 36 => 400.0}
        }

        target = %{
          guid: @mob,
          type: :creature,
          entity_type: 0,
          faction: unquote(faction),
          alive?: true,
          level: 50,
          health: 500,
          max_health: 10_000,
          shield: 0,
          max_shield: 0,
          properties: %{}
        }

        entry = %{unit: target, flags: 2, effects: []}

        renew = fn auras, cast, now ->
          Enum.reduce(effects, auras, fn row, auras ->
            effect_id = cast * 1_000_000 + row.id
            world = %{effect_id: fn -> effect_id end}

            assert {_, [{:apply_aura, @mob, aura}], []} =
                     Caster.run_effect(row, spell, caster, {[entry], [], []}, world)

            {auras, _} = Auras.add(auras, Map.put(aura, :cast_id, cast), now)
            auras
          end)
        end

        auras = %{} |> renew.(1, 0) |> renew.(2, 495)
        assert Enum.all?(Map.values(auras), &(&1.cast_id == 2 and &1.expires_at == 4_495))
        assert {_, []} = Auras.advance_ticks(auras, 499)

        assert {auras, [%{effect_id: ^tick_row, cast_id: 2} = tick]} =
                 Auras.advance_ticks(auras, 500)

        assert auras[tick.effect_unique_id].next_tick_at == 1_000

        actions = Caster.periodic_tick(tick, target, random: &uncritical_roll/2)

        assert Enum.any?(actions, fn
                 {^kind, @mob, amount} -> amount > 0
                 {^kind, @mob, amount, _} -> amount > 0
                 _ -> false
               end)
      end
    end

    test "recasting Telekinetic Storm with different Psi preserves the old cast's seventh pulse" do
      caster = %{guid: @me, type: :player, faction: 166, level: 10}

      target = %{
        guid: @mob,
        type: :creature,
        entity_type: 0,
        faction: 171,
        alive?: true,
        health: 1_000,
        max_health: 1_000,
        shield: 0,
        max_shield: 0,
        properties: %{},
        level: 10
      }

      first = storm_aura(0, 1, caster, target)
      second = storm_aura(1, 2, caster, target)
      assert first.spell4_id != second.spell4_id
      {auras, _} = Auras.add(%{}, first, 0)

      auras =
        Enum.reduce(1..6, auras, fn pulse_number, auras ->
          {auras, [pulse]} = Auras.advance_ticks(auras, pulse_number * 1_000)
          assert pulse.cast_id == first.cast_id
          auras
        end)

      {_, [final]} = Auras.advance_ticks(auras, 7_100)
      assert final.next_tick_at == final.expires_at and final.expires_at == 7_000
      {reapplied, events} = Auras.add(auras, second, 7_050)
      assert {after_pulse, [^final]} = Auras.advance_ticks(reapplied, 7_100)
      assert AuraPackets.for_events(@mob, events, reapplied) == []
      actions = Caster.periodic_tick(final, target, random: &uncritical_roll/2)
      assert {:damage, @mob, damage, _} = Enum.find(actions, &match?({:damage, _, _, _}, &1))
      assert damage > 0

      {remaining, expired} = Auras.expire(after_pulse, 7_100)

      assert AuraPackets.for_events(@mob, expired, remaining) ==
               [AuraPackets.buff_remove(@mob, final, :expired)]

      assert [%{cast_id: 2, stacks: 1, next_tick_at: 8_050}] = Map.values(remaining)
      assert {^remaining, []} = Auras.advance_ticks(remaining, 7_101)

      # If the final pulse already ran, the recast expires the old row at once.
      {swept, [^final]} = Auras.advance_ticks(auras, 7_000)
      {only_new, events} = Auras.add(swept, second, 7_050)
      assert only_new == remaining

      assert AuraPackets.for_events(@mob, events, only_new) ==
               [AuraPackets.buff_remove(@mob, final, :expired)]
    end

    test "selectors: spell group, spell, base, class, CC mask, stealth" do
      {auras, _} = add(%{}, aura(@surge_buff, id: 1, cast: 1, duration: 0))
      {auras, _} = add(auras, aura(38784, id: 2, cast: 2, extra: %{stealth: true}))
      {auras, _} = add(auras, aura(38017, id: 3, cast: 3, cc: 8))

      assert {%{2 => _, 3 => _}, [{:removed, _, :removed}]} = Auras.remove(auras, {:spell_group, 615}, :removed)
      assert {_, [_]} = Auras.remove(auras, {:spell4, @surge_buff}, :removed)
      assert {_, [_]} = Auras.remove(auras, {:spell4_base, 31370}, :removed)
      assert {%{1 => _, 3 => _}, _} = Auras.remove(auras, :stealth, :removed)
      # CCStateBreak's mask: bit 8 (Knockdown).
      assert {%{1 => _, 2 => _}, _} = Auras.remove(auras, {:cc_mask, Bitwise.bsl(1, 8)}, :removed)
      assert {^auras, []} = Auras.remove(auras, {:cc_mask, 1}, :removed)
    end

    # A SpellForceRemove of the casting spell's own base (`Spell.AuraEffects`): the cast it came with
    # keeps its auras, an older cast loses them.
    test "keep leaves that cast's auras and removes the others" do
      {auras, _} = add(%{}, aura(@surge_buff, id: 1, cast: 1, duration: 0))

      assert {^auras, []} = Auras.remove(auras, {:spell4, @surge_buff}, :removed, keep: [1])

      assert {left, [{:removed, %{effect_unique_id: 1}, :removed}]} =
               Auras.remove(auras, {:spell4, @surge_buff}, :removed, keep: [2])

      assert left == %{}
    end

    # The Settler Experience Booster (25859, stack group 399 with a cap): a second use of its station
    # takes over the first use's stack, and its own-base SpellForceRemove (row 85313) starts it anew.
    test "keep puts the kept cast back at one stack" do
      {auras, _} = add(%{}, aura(25_859, id: 1, cast: 1, duration: 0))
      {auras, _} = add(auras, aura(25_859, id: 2, cast: 2, duration: 0))
      assert %{2 => %{stacks: 2}} = auras

      assert {%{2 => %{stacks: 1}} = left, [{:stacks, %{effect_unique_id: 2}, 1}]} =
               Auras.remove(auras, {:spell4, 25_859}, :removed, keep: [2])

      assert map_size(left) == 1
    end

    # A hit wakes a sleeper (`Caster` `cc_breaks/2`): only the Sleep effect (CCState 1) goes, not the
    # cast's other lasting effects, and a stun (CCState 0) stays.
    test "waking removes only the Sleep effect of an application" do
      {auras, _} = add(%{}, aura(6232, id: 1, cast: 5, cc: 1))
      {auras, _} = add(auras, aura(6232, id: 2, cast: 5, extra: %{effect_id: 2}))
      {auras, _} = add(auras, aura(38017, id: 3, cast: 6, cc: 0))
      sleep = {:cc_mask, Bitwise.bsl(1, 1)}

      assert {%{2 => _, 3 => _} = left, [{:removed, %{effect_unique_id: 1}, :removed}]} =
               Auras.remove(auras, sleep, :removed, whole_application: false)

      assert Auras.cc_states(left) == [0]
      # The default takes the whole application with it.
      assert {%{3 => _}, [_, _]} = Auras.remove(auras, sleep, :removed)
    end

    test "dispel by Spell4Base.spellClass, limited to a count of applications" do
      # Phantasmal Armor's class (BuffDispellable, 36) on two casts.
      class = Auras.spell_class(@phantasmal_armor)
      {auras, _} = add(%{}, aura(@phantasmal_armor, id: 1, cast: 1))
      {auras, _} = add(auras, aura(@phantasmal_armor, id: 2, cast: 2, caster: @other))
      {left, removed} = Auras.remove(auras, {:spell_class, class}, :dispelled, limit: 1)
      assert map_size(left) == 1 and length(removed) == 1
    end
  end

  defp storm_aura(psi, cast, caster, target) do
    # Telekinetic Storm's intermediate proxy has a different field spell per Psi.
    proxy =
      Enum.find(
        Store.get_spell4_effects(43_248),
        &(&1.effectType == 26 and Map.get(&1, :emmValue, 0) == psi)
      )

    {:ok, spell} = Store.get(:spells, proxy.dataBits00)
    damage = Enum.find(Store.get_spell4_effects(spell.id), &(&1.effectType == 8))
    effect = AuraEffects.bounded(damage, spell)
    entry = %{unit: target, flags: 2, effects: []}

    assert {_, [{:apply_aura, @mob, aura}], []} =
             Caster.run_effect(effect, spell, caster, {[entry], [], []}, %{effect_id: fn -> cast end})

    Map.put(aura, :cast_id, cast)
  end

  defp uncritical_roll(95, 103), do: 100
  defp uncritical_roll(_low, high), do: high - 1

  describe "packets" do
    # Making It Snow's Inflate (77847, cap 10): the ball was drawn smaller with each breath of snow.
    test "a stacked size counts one stack before its cast is taken off; another stacked buff doesn't" do
      count = fn cast, n -> packet(%BezgelorProtocol.Packets.World.ServerSpellBuffsUpdate{buffs: [%{server_unique_id: cast, target_id: @mob, count: n}]}) end
      gone = fn cast -> packet(%BezgelorProtocol.Packets.World.ServerSpellBuffRemove{server_unique_id: cast, targets: [@mob]}) end

      stack = fn type, reason ->
        aura = 77_847 |> aura(id: 2, cast: 2, extra: %{type: type}) |> Map.merge(%{stacks: 3, cast_key: {@me, 2}})
        AuraPackets.for_events(@mob, [{:removed, aura, reason}], %{})
      end

      assert stack.(18, :replaced) == [count.(2, 1), gone.(2)]
      assert stack.(18, :removed) == [count.(2, 1), gone.(2)]
      assert stack.(17, :replaced) == [gone.(2)]
    end

    test "a removed application sends CC remove, its combat log entry and buff remove; stacks send BuffsUpdate" do
      {auras, _} = add(%{}, aura(38017, id: 3, cast: 9, cc: 8))
      {auras, events} = Auras.remove(auras, {:cast_id, 9}, :removed)
      packets = AuraPackets.for_events(@mob, events, auras)
      assert [:server_entity_cc_state_remove, :server_combat_log, :server_spell_buff_remove] = Enum.map(packets, &elem(&1, 0))
      for {op, bin} <- packets, ClientOracle.available?(),
          do: assert(:ok = ClientOracle.accepts?(op, bin))

      {auras, _} = add(%{}, aura(@power_charge, id: 1, cast: 1))
      {auras, events} = add(auras, aura(@power_charge, id: 2, cast: 2))
      packets = AuraPackets.for_events(@me, events, auras)
      assert {:server_spell_buffs_update, update} = List.last(packets)
      if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(:server_spell_buffs_update, update))
      # The replaced first cast's buff goes.
      assert Enum.any?(packets, &match?({:server_spell_buff_remove, _}, &1))
    end

    test "an aura that expires while its cast has others left sends no buff remove" do
      {auras, _} = add(%{}, aura(@test_dot, id: 1, cast: 4, duration: 1_000))
      {auras, _} = add(auras, aura(@test_dot, id: 2, cast: 4, duration: 5_000))
      {auras, events} = Auras.expire(auras, 1_000)
      assert AuraPackets.for_events(@mob, events, auras) == []
    end
  end

  describe "procs" do
    defp proc_aura(trigger, opts \\ []) do
      proc = %{
        trigger: trigger,
        spell4_id: Keyword.get(opts, :spell, 72838),
        chance: Keyword.get(opts, :chance, 1.0),
        target: Keyword.get(opts, :target, 9),
        cooldown_ms: Keyword.get(opts, :cooldown, 1_000),
        times: Keyword.get(opts, :times, 1),
        window_at: nil,
        fired: 0,
        target_condition: Keyword.get(opts, :target_condition, 0),
        filter: Keyword.get(opts, :filter),
        holder_condition: Keyword.get(opts, :holder_condition, 0)
      }

      aura(38784, id: 1, duration: 0, extra: %{proc: proc})
    end

    test "Glance keeps other sources eligible and honors the scoped Feedback tier condition" do
      generic = proc_aura(249)
      feedback_tier = proc_aura(249, spell: 77_943, holder_condition: 36_465)
      feedback_tier = Map.merge(feedback_tier, %{spell4_id: 58_450, effect_id: 204_049})
      unverified = %{feedback_tier | effect_id: 1}
      {auras, _} = add(%{}, generic)
      {conditional, _} = add(%{}, feedback_tier)
      {filtered, _} = add(%{}, unverified)

      assert {_, [], [{@me, %{spell4_id: 72_838}}]} = Procs.fire(auras, :glanced, @me, @mob, 0)
      assert {_, [], []} = Procs.fire(filtered, :glanced, @me, @mob, 0)

      refutes = fn 36_465, @me, @mob -> false end
      qualifies = fn 36_465, @me, @mob -> true end
      assert {_, [], []} = Procs.fire(conditional, :glanced, @me, @mob, 0, met?: refutes)

      assert {_, [], [{@me, %{spell4_id: 77_943}}]} =
               Procs.fire(conditional, :glanced, @me, @mob, 0, met?: qualifies)
    end

    test "a proc fires up to dataBits05 times in each dataBits04 window, and is never used up" do
      # Trigger Fingers' row: once every 500 ms (dataBits05 1, the "charge" read before).
      {auras, _} = add(%{}, proc_aura(12, times: 1, cooldown: 500))
      {auras, [], [_]} = Procs.fire(auras, :dealt_damage, @me, @mob, 0)
      assert Map.keys(auras) == [1]
      assert {_, [], []} = Procs.fire(auras, :dealt_damage, @me, @mob, 499)
      {auras, [], [_]} = Procs.fire(auras, :dealt_damage, @me, @mob, 500)
      assert {_, [], [_]} = Procs.fire(auras, :dealt_damage, @me, @mob, 1_000)

      # Victory's "can only occur 3 times every 30 s": the window opens at the first firing.
      {auras, _} = add(%{}, proc_aura(12, times: 3, cooldown: 30_000))

      {auras, counts} =
        Enum.reduce([0, 1_000, 2_000, 3_000, 29_999, 30_000], {auras, []}, fn t, {auras, counts} ->
          {auras, [], casts} = Procs.fire(auras, :dealt_damage, @me, @mob, t)
          {auras, counts ++ [length(casts)]}
        end)

      assert counts == [1, 1, 1, 0, 0, 1]
      assert Map.keys(auras) == [1]
    end

    test "dataBits04 0xFFFFFFFF is no window: every kill" do
      {auras, _} = add(%{}, proc_aura(12, times: 60, cooldown: 0xFFFF_FFFF))

      auras =
        Enum.reduce(1..100, auras, fn i, auras ->
          {auras, [], [_]} = Procs.fire(auras, :dealt_damage, @me, @mob, div(i, 10))
          auras
        end)

      assert [_] = Auras.procs(auras, 12)
    end

    # The holder is named too, even when it is the caster: a cast without a target reaches only the rows
    # aimed at the caster, and Sprint's Daze (40364) is aimed at its target (#2206).
    test "targets 4 and 12 are the event's other unit, others the holder" do
      for {target, expected} <- [{4, @mob}, {12, @mob}, {9, @me}, {1, @me}] do
        {auras, _} = add(%{}, proc_aura(12, target: target, spell: 69138))
        {_, [], [{@me, request}]} = Procs.fire(auras, :dealt_damage, @me, @mob, 0)
        assert Map.get(request, :target_id) == expected, "target #{target}: #{inspect(request)}"
      end
    end

    test "dataBits06 is tested on the proc's target, dataBits09 on the holder" do
      seen = self()

      met? = fn wanted ->
        fn prerequisite, unit, other ->
          send(seen, {:checked, prerequisite, unit, other})
          prerequisite in wanted
        end
      end

      # Bloodlust-like: the foe hit (target 12) must meet 44179.
      {auras, _} = add(%{}, proc_aura(12, target: 12, target_condition: 44_179))
      assert {_, [], [_]} = Procs.fire(auras, :dealt_damage, @me, @mob, 0, met?: met?.([44_179]))
      assert_received {:checked, 44_179, @mob, @me}
      assert {_, [], []} = Procs.fire(auras, :dealt_damage, @me, @mob, 0, met?: met?.([]))

      # Cornered-like: the holder must meet 24618 (target 9, the holder: 06 is on it too).
      {auras, _} = add(%{}, proc_aura(16, target: 9, holder_condition: 24_618))
      assert {_, [], [_]} = Procs.fire(auras, :took_damage, @me, @mob, 0, met?: met?.([24_618]))
      assert_received {:checked, 24_618, @me, @mob}
      assert {_, [], []} = Procs.fire(auras, :took_damage, @me, @mob, 0, met?: met?.([]))
    end

    # Spellslinger: Quick Draw 43468 (Spell4Base 27638), Rapid Fire's first damage spell 35360
    # (group 558, Trigger Fingers' "Quick Draw or Rapid Fire"), Flame Burst 46690 (not in it).
    @quick_draw 43468
    @quick_draw_base 27638
    @rapid_fire_damage 35360
    @flame_burst 46690

    defp hit(spell4_id, root \\ 0), do: [source: %{spell4_id: spell4_id, root_spell4_id: root}]

    test "a shield-only Gamma Rays hit refunds once without triggering Scalpel! Forceps!" do
      medic = %{guid: @me, type: :player, class: 4}
      target = %{unit: medic, flags: 1, effects: []}

      # Both damage procs accept the Tier 8 beam, but only its refund accepts a shield hit.
      auras =
        for {spell_id, row} <- [{52_081, 212_574}, {58_995, 141_610}], reduce: %{} do
          acc ->
            {:ok, spell} = Store.get(:spells, spell_id)
            {:ok, effect} = Store.get(:spell4_effects, row)

            assert {_, [{:apply_aura, @me, aura}], []} =
                     AuraEffects.apply(effect, row, target, 0, spell, medic, {[target], [], []})

            {updated, _} = add(acc, Map.put(aura, :cast_id, row))
            updated
        end

      source = hit(52_427)

      assert {after_shield, [], [{@me, %{spell4_id: 52_449}}]} =
               Procs.fire(auras, :dealt_defense_damage, @me, @other, 0, source)

      assert {_, [], [{@me, %{spell4_id: 60_885}}]} =
               Procs.fire(after_shield, :dealt_damage, @me, @other, 1, source)
    end

    test "a proc that names a spell group fires only for a hit whose spell or root spell is in it" do
      {auras, _} = add(%{}, proc_aura(12, filter: {2, 558}))
      assert {_, [], [_]} = Procs.fire(auras, :dealt_damage, @me, @mob, 0, hit(@rapid_fire_damage))
      assert {_, [], [_]} = Procs.fire(auras, :dealt_damage, @me, @mob, 0, hit(@flame_burst, @rapid_fire_damage))
      assert {_, [], []} = Procs.fire(auras, :dealt_damage, @me, @mob, 0, hit(@flame_burst))
      # An event that names no spell sets it off no more.
      assert {_, [], []} = Procs.fire(auras, :dealt_damage, @me, @mob, 0)
    end

    test "a proc that names a Spell4 or a Spell4Base (dataBits07 1 and 0)" do
      {by_spell, _} = add(%{}, proc_aura(12, filter: {1, @quick_draw}))
      assert {_, [], [_]} = Procs.fire(by_spell, :dealt_damage, @me, @mob, 0, hit(@quick_draw))
      assert {_, [], []} = Procs.fire(by_spell, :dealt_damage, @me, @mob, 0, hit(@rapid_fire_damage))

      {by_base, _} = add(%{}, proc_aura(12, filter: {0, @quick_draw_base}))
      assert {_, [], [_]} = Procs.fire(by_base, :dealt_damage, @me, @mob, 0, hit(@quick_draw))
      assert {_, [], []} = Procs.fire(by_base, :dealt_damage, @me, @mob, 0, hit(@flame_burst))
    end

    test "a proc that names no spells fires for any hit, and a hit cast by a proc is known" do
      {auras, _} = add(%{}, proc_aura(12, spell: 79864))
      assert {_, [], [_]} = Procs.fire(auras, :dealt_damage, @me, @mob, 0, hit(@flame_burst))
      assert {_, [], [_]} = Procs.fire(auras, :dealt_damage, @me, @mob, 0)

      # Entrapment's damage (79864, its proc's spell) and what that proxies (root 79864).
      assert Procs.from_proc?(auras, %{spell4_id: 79864, root_spell4_id: 0})
      assert Procs.from_proc?(auras, %{spell4_id: 1, root_spell4_id: 79864})
      refute Procs.from_proc?(auras, %{spell4_id: @flame_burst, root_spell4_id: @flame_burst})
      refute Procs.from_proc?(auras, nil)
    end

    test "a took-damage proc casts its spell from the aura's caster, with its internal cooldown" do
      {auras, _} = add(%{}, proc_aura(16))
      {auras, [], [{@me, %{spell4_id: 72838, user_initiated: false}}]} = Procs.fire(auras, :took_damage, @me, @mob, 0)
      assert {_, [], []} = Procs.fire(auras, :took_damage, @me, @mob, 500)
      assert {_, [], [_]} = Procs.fire(auras, :took_damage, @me, @mob, 1_000)
      assert {_, [], []} = Procs.fire(auras, :dealt_damage, @me, @mob, 5_000)
    end

    test "chance rolls" do
      {auras, _} = add(%{}, proc_aura(12, chance: 0.25))
      assert {_, [], []} = Procs.fire(auras, :dealt_damage, @me, @mob, 0, random: fn -> 0.5 end)
      assert {_, [], [_]} = Procs.fire(auras, :dealt_damage, @me, @mob, 0, random: fn -> 0.2 end)
    end
  end

  describe "interrupt armor" do
    test "aura armor goes first, then base armor; none left lets the CC through" do
      {auras, _} = add(%{}, aura(76766, id: 1, extra: %{interrupt_armor: 1}))
      assert Auras.interrupt_armor(auras) == 1
      {:blocked, 2, auras} = InterruptArmor.hit(2, auras)
      assert Auras.interrupt_armor(auras) == 0
      assert {:blocked, 1, _} = InterruptArmor.hit(2, auras)
      assert {:applies, 0, _} = InterruptArmor.hit(0, auras)
    end

    # "Interrupt Armor - 5 Seconds" (76766, stack group 1756, cap 999) as `casts` separate casts at `at`.
    defp armor_casts(auras, casts, at, opts \\ []) do
      for n <- casts, reduce: auras do
        auras ->
          opts = [id: n, cast: n, duration: 5_000, extra: %{interrupt_armor: 1}] ++ opts
          auras |> add(aura(Keyword.get(opts, :spell, 76766), opts), at) |> elem(0)
      end
    end

    test "each cast of a stacking interrupt armor spell adds its point, and each point blocks one CC" do
      auras = armor_casts(%{}, [1, 2], 0)
      assert Auras.interrupt_armor(auras) == 2
      assert Auras.interrupt_armor_max(auras) == 2
      assert Auras.stack_counts(auras) == %{76766 => 2}

      assert {:blocked, 0, auras} = InterruptArmor.hit(0, auras)
      assert {:blocked, 0, auras} = InterruptArmor.hit(0, auras)
      assert {:applies, 0, _} = InterruptArmor.hit(0, auras)
    end

    test "a refresh adds to the points that are left and does not give back a spent one" do
      auras = armor_casts(%{}, [1, 2], 0)
      {:blocked, 0, auras} = InterruptArmor.hit(0, auras)

      auras = armor_casts(auras, [3], 2_000)
      assert Auras.interrupt_armor(auras) == 2
      assert Auras.interrupt_armor_max(auras) == 2
      assert [%{expires_at: 7_000}] = Map.values(auras)

      {auras, _} = Auras.expire(auras, 7_000)
      assert Auras.interrupt_armor(auras) == 0
    end

    test "a cast after the armor ran out starts again from its own point" do
      auras = %{} |> armor_casts([1, 2], 0) |> armor_casts([3], 5_000)
      assert Auras.interrupt_armor(auras) == 1
      assert Auras.stack_counts(auras) == %{76766 => 1}
    end

    test "an interrupt armor spell that does not stack is refreshed to its own points" do
      # 43551 is in stack group 70 (cap 1), 60986 in none.
      for spell <- [43_551, 60_986] do
        auras = armor_casts(%{}, [1, 2], 0, spell: spell)
        assert Auras.interrupt_armor(auras) == 1, "spell #{spell}"
      end
    end

    test "which crowd control interrupts" do
      assert InterruptArmor.interrupt?(0) and InterruptArmor.interrupt?(8) and InterruptArmor.interrupt?(22)
      refute InterruptArmor.interrupt?(2) or InterruptArmor.interrupt?(21) or InterruptArmor.interrupt?(13)

      # Armor blocks a Pushback, but one that lands stops no cast.
      assert InterruptArmor.interrupts() -- Enum.filter(0..27, &InterruptArmor.stops_cast?/1) == [17]
    end
  end
end
