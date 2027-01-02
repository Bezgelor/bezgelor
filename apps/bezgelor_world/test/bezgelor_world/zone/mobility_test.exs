defmodule BezgelorWorld.Zone.MobilityTest do
  @moduledoc """
  Sprint and dash decisions (`BezgelorWorld.Zone.Mobility`), the resources
  behind them (`Spell.Vital`, `Zone.PlayerResources`) and prerequisite type 129
  (SpellObj), which Sprint's speed rows test. Evidence:
  docs/research/2026-10-13-sprint-and-dash.md.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{PlayerProperties, Prerequisite, PropertyModifiers, Vital}
  alias BezgelorWorld.Zone.{Mobility, PlayerResources}

  @out %{in_combat?: false, mounted?: false, dead?: false}
  @fight %{in_combat?: true, mounted?: false, dead?: false}

  defp info(auras \\ []) do
    %{
      guid: 7,
      auras: Map.new(Enum.with_index(auras, 1), fn {a, i} -> {i, Map.put_new(a, :cast_id, i)} end)
    }
  end

  defp aura(spell4_id, extra \\ %{}), do: Map.merge(%{spell4_id: spell4_id}, extra)

  # Run mode, Shift held out of combat, then a fight starts under the held key: the
  # player's state with the key still down and the free sprint stopped.
  defp fought_with_key_held do
    {ran, []} = Mobility.request(info(), @out, {:move_speed, 1})
    {pressed, [{:cast, 80_529}]} = Mobility.request(ran, @out, {:sprint, true})
    with_aura = Map.put(pressed, :auras, info([aura(80_529)]).auras)
    {fighting, [{:remove, [80_529]}]} = Mobility.request(with_aura, @fight, {:combat, true})
    fighting
  end

  describe "knockdown break" do
    test "a knocked-down player who presses a direction dives that way" do
      down = info([aura(1, %{cc_state: 8, applied_at: 0})])
      ctx = Map.put(@fight, :now, 1000)

      for {direction, spell} <- [{1, 28_772}, {2, 28_773}, {3, 28_770}, {4, 28_771}] do
        assert {_, [{:cast, ^spell}]} = Mobility.request(down, ctx, {:knockdown_break, direction})
      end
    end

    test "standing, dead, too early, or an unknown direction does nothing" do
      down = info([aura(1, %{cc_state: 8, applied_at: 0})])
      ctx = Map.put(@fight, :now, 1000)

      assert {_, []} = Mobility.request(info(), ctx, {:knockdown_break, 1})
      assert {_, []} = Mobility.request(down, %{ctx | dead?: true}, {:knockdown_break, 1})
      assert {_, []} = Mobility.request(down, %{ctx | now: 500}, {:knockdown_break, 1})
      assert {_, []} = Mobility.request(down, ctx, {:knockdown_break, 9})
    end

    test "knockdown can be broken before expiry but not while an expired aura awaits cleanup" do
      down = info([aura(1, %{cc_state: 8, applied_at: 0, expires_at: 1_000})])

      assert {_, [{:cast, 28_772}]} =
               Mobility.request(down, Map.put(@fight, :now, 999), {:knockdown_break, 1})

      assert {_, []} = Mobility.request(down, Map.put(@fight, :now, 1_000), {:knockdown_break, 1})
    end

    test "each dive costs a dash and its break removes Knockdown, not Disarm" do
      for spell <- 28_770..28_773 do
        assert [%{vital: 16, amount: 100}] = Vital.costs(spell)
        breaks = spell |> BezgelorData.Store.get_spell4_effects() |> Enum.filter(&(&1.effectType == 27))
        assert [%{dataBits00: 0x100}] = breaks
      end
    end
  end

  describe "the client's spells" do
    test "dash: GameFormula 419-422 by direction" do
      assert {:ok, 25_295} = Mobility.dash_spell(1)
      assert {:ok, 25_296} = Mobility.dash_spell(2)
      assert {:ok, 25_293} = Mobility.dash_spell(3)
      assert {:ok, 25_294} = Mobility.dash_spell(4)
      assert :error = Mobility.dash_spell(0)
      assert :error = Mobility.dash_spell(5)
    end

    test "sprint: GameFormula 415 in combat, 1227 out of combat" do
      assert Mobility.combat_sprint_spell() == 1316
      assert Mobility.free_sprint_spell() == 80_529
      assert Enum.sort(Mobility.sprint_spells()) == [1316, 80_529]
    end

    test "each dash costs 100 Dash; combat sprint 25 Endurance; the free sprint nothing" do
      for spell <- 25_293..25_296, do: assert([%{vital: 16, amount: 100}] = Vital.costs(spell))
      assert [%{vital: 5, amount: 25}] = Vital.costs(1316)
      assert [] = Vital.costs(80_529)
    end
  end

  describe "requests" do
    test "a dash casts the direction's spell; refused when dead, mounted or an unknown direction" do
      assert {_info, [{:cast, 25_293}]} = Mobility.request(info(), @out, {:dash, 3})
      assert {_info, []} = Mobility.request(info(), %{@out | dead?: true}, {:dash, 3})
      assert {_info, []} = Mobility.request(info(), %{@out | mounted?: true}, {:dash, 3})
      assert {_info, []} = Mobility.request(info(), @out, {:dash, 7})
    end

    test "the sprint key: Sprint in combat, Sprint - Tier 2 out of combat; letting go removes it" do
      {held, [{:cast, 1316}]} = Mobility.request(info(), @fight, {:sprint, true})
      assert Mobility.mobility(held).held == 1316

      {_info, [{:cast, 80_529}]} = Mobility.request(info(), @out, {:sprint, true})

      sprinting = Map.put(info([aura(1316)]), :mobility, %{mode: 1, held: 1316})
      assert {let_go, [{:remove, removed}]} = Mobility.request(sprinting, @fight, {:sprint, false})
      assert Enum.sort(removed) == [1316, 80_529]
      assert Mobility.mobility(let_go).held == nil
    end

    test "cancelling the sprint cast lets go; other casts are left to the caster" do
      sprinting = Map.put(info([aura(1316, %{cast_id: 41})]), :mobility, %{mode: 1, held: 1316})
      assert {_info, [{:remove, _}]} = Mobility.request(sprinting, @fight, {:stop_cast, 41})
      assert {_info, []} = Mobility.request(sprinting, @fight, {:stop_cast, 42})
    end

    test "Sprint mode keeps the free sprint on out of combat, Walk and Run take it off" do
      assert {state, [{:cast, 80_529}]} = Mobility.request(info(), @out, {:move_speed, 2})
      assert Mobility.mobility(state).mode == 2
      # Already sprinting: nothing more.
      assert {_info, []} = Mobility.request(info([aura(80_529)]), @out, {:move_speed, 2})
      # In combat, Sprint mode doesn't sprint.
      assert {_info, []} = Mobility.request(info(), @fight, {:move_speed, 2})
      assert {_info, [{:remove, [80_529]}]} = Mobility.request(info([aura(80_529)]), @out, {:move_speed, 1})
      assert {_info, [{:remove, [80_529]}]} = Mobility.request(info([aura(80_529)]), @out, {:move_speed, 0})
      assert {_info, []} = Mobility.request(info(), @out, {:move_speed, 9})
    end

    test "leaving a mount in Sprint mode sprints again, out of combat only" do
      sprint_mode = Map.put(info(), :mobility, %{mode: 2, held: nil})
      assert {_info, [{:cast, 80_529}]} = Mobility.request(sprint_mode, @out, {:mount, false})

      # Already sprinting: nothing more. Run mode and a fight: nothing.
      on = Map.put(info([aura(80_529)]), :mobility, %{mode: 2, held: nil})
      assert {_info, []} = Mobility.request(on, @out, {:mount, false})
      run_mode = Map.put(info(), :mobility, %{mode: 1, held: nil})
      assert {_info, []} = Mobility.request(run_mode, @out, {:mount, false})
      assert {_info, []} = Mobility.request(sprint_mode, @fight, {:mount, false})
    end

    test "dismounting takes off a mount sprint still on: the key's Mount Sprint 56476 in a fight (#1560)" do
      riding = Map.put(info([aura(56_476)]), :mobility, %{mode: 1, held: 56_476, key: true})
      assert {after_ride, [{:remove, spells}]} = Mobility.request(riding, @fight, {:mount, false})
      assert 56_476 in spells and 80_530 in spells
      assert after_ride.mobility.held == nil
    end

    test "letting go in Sprint mode out of combat keeps the free sprint" do
      held = Map.put(info([aura(80_529)]), :mobility, %{mode: 2, held: 80_529})
      assert {_info, []} = Mobility.request(held, @out, {:sprint, false})
    end

    test "entering combat stops the free sprint; leaving it in Sprint mode starts it again" do
      sprinting = Map.put(info([aura(80_529)]), :mobility, %{mode: 2, held: nil})
      assert {_info, [{:remove, [80_529]}]} = Mobility.request(sprinting, @fight, {:combat, true})
      # A held combat sprint carries on.
      combat = Map.put(info([aura(1316)]), :mobility, %{mode: 2, held: 1316})
      assert {kept, []} = Mobility.request(combat, @fight, {:combat, true})
      assert Mobility.mobility(kept).held == 1316

      calm = Map.put(info(), :mobility, %{mode: 2, held: nil})
      assert {_info, [{:cast, 80_529}]} = Mobility.request(calm, @out, {:combat, false})
      assert {_info, []} = Mobility.request(Map.put(info(), :mobility, %{mode: 1, held: nil}), @out, {:combat, false})
    end

    test "a sprint key still held when combat ends sprints again (the client sends nothing new)" do
      fighting = fought_with_key_held()
      ended = Map.put(fighting, :auras, %{})
      assert {_info, [{:cast, 80_529}]} = Mobility.request(ended, @out, {:combat, false})
    end

    test "a sprint key released in combat does not sprint when combat ends" do
      calm = Map.put(fought_with_key_held(), :auras, %{})
      {released, []} = Mobility.request(calm, @fight, {:sprint, false})
      assert {_info, []} = Mobility.request(released, @out, {:combat, false})
    end

    test "a sprint key held through a fight does not resume in Walk mode" do
      held = Map.put(info(), :mobility, %{mode: 0, held: nil, key: true})
      assert {_info, []} = Mobility.request(held, @out, {:combat, false})
    end

    test "a stale sprint stop cast clears the held key, so combat's end does not resume it" do
      held = Map.put(info(), :mobility, %{mode: 1, held: 1316, key: true})
      {stale, []} = Mobility.request(held, @fight, {:stop_cast, 41})
      assert Mobility.mobility(stale).key == false
      assert {_info, []} = Mobility.request(Map.put(stale, :auras, %{}), @out, {:combat, false})
    end
  end

  describe "resources" do
    test "Endurance (500) and Dash (200) start full for every class" do
      for class <- [1, 2, 3, 4, 5, 7] do
        assert %{5 => 500.0, 16 => 200.0} = Vital.initial(PlayerProperties.base(class, 14))
      end
    end

    test "regeneration: Dash 4.5% of the maximum every half second; full resources and a held sprint regain nothing" do
      props = PlayerProperties.base(1, 14)
      deltas = Map.new(Vital.regen(%{5 => 0.0, 16 => 0.0}, Vital.regen_base(props), true, 1_000))
      assert_in_delta deltas[16], 18.0, 0.001
      assert Vital.regen(%{5 => 500.0, 16 => 200.0}, props, false, 1_000) == []
      # Blocked (sprinting): no Endurance.
      assert [{16, _}] = Vital.regen(%{5 => 0.0, 16 => 0.0}, props, true, 1_000, [5])
    end

    # A Warrior with an empty sprint meter regenerating on the zone's 1 s resource tick
    # (`Zone.Instance`, @idle_ticks x @creature_tick_ms): {ticks until full, Endurance after one tick}.
    defp refill(modifiers \\ []) do
      character = %BezgelorDb.Schema.Character{class: 1, level: 14}

      auras =
        Map.new(Enum.with_index(modifiers, 1), fn {m, i} -> {i, %{spell4_id: 0, modifier: m}} end)

      info = %{
        guid: 7,
        properties: PlayerProperties.base(1, 14),
        character: character,
        auras: auras
      }

      {info, _} = PlayerResources.enter(info, 7)
      {info, _} = PlayerResources.modify_vital(info, 7, Vital.endurance(), -500, 1)
      assert info.vitals[5] == 0.0

      meter =
        info
        |> Stream.iterate(&elem(PlayerResources.regen(&1, 7, true, 1_000), 0))
        |> Enum.take(61)
        |> Enum.map(& &1.vitals[5])

      {Enum.find_index(meter, &(&1 >= 500.0)), Enum.at(meter, 1)}
    end

    defp rate_modifier(priority, percentage, flat),
      do: %{property: 16, priority: priority, percentage: percentage, flat: flat, per_level: 0.0}

    test "Endurance refills from empty in about 4.4 s, as retail (0.0225 of 500 every 100 ms)" do
      {ticks, per_second} = refill()
      assert_in_delta 500 / per_second, 4.44, 0.01
      # On the 1 s tick: 450 after four ticks, full on the fifth.
      assert ticks == 5

      # Faster than a held sprint drains a full meter (25 every 250 ms: 5 s), as in the recordings.
      assert 500 / per_second < 500 / (25 * 4)
    end

    # The same meter on the zone's 100 ms Endurance step: {steps until full, Endurance after ten steps}.
    defp refill_in_steps(modifiers \\ []) do
      auras =
        Map.new(Enum.with_index(modifiers, 1), fn {m, i} -> {i, %{spell4_id: 0, modifier: m}} end)

      info = %{
        guid: 7,
        properties: PlayerProperties.base(1, 14),
        character: %BezgelorDb.Schema.Character{class: 1, level: 14},
        auras: auras
      }

      {info, _} = PlayerResources.enter(info, 7)
      {info, _} = PlayerResources.modify_vital(info, 7, Vital.endurance(), -500, 1)

      meter =
        info
        |> Stream.iterate(&elem(PlayerResources.regen_endurance(&1, 7, 100), 0))
        |> Enum.take(101)
        |> Enum.map(& &1.vitals[5])

      {Enum.find_index(meter, &(&1 >= 500.0)), Enum.at(meter, 10)}
    end

    test "the 100 ms Endurance step adds a tenth of the second's amount, with every modifier" do
      # 11.25 a step: ten steps are the 112.5 of one second, and the meter is full on the 45th.
      assert {45, 112.5} = refill_in_steps()

      for modifiers <- [
            [],
            [rate_modifier(3, 1.0, 0.07)],
            [rate_modifier(1, 1.25, 0.0)],
            [rate_modifier(3, 0.0, -1.0)]
          ] do
        {_ticks, per_second} = refill(modifiers)
        {_steps, ten_steps} = refill_in_steps(modifiers)
        assert_in_delta ten_steps, per_second, 0.001
      end
    end

    test "the Endurance step sends one update to the player, and nothing when full, blocked or left out" do
      character = %BezgelorDb.Schema.Character{class: 1, level: 14}

      {info, _} =
        PlayerResources.enter(
          %{guid: 7, properties: PlayerProperties.base(1, 14), character: character, auras: %{}},
          7
        )

      # Full: nothing to regain.
      refute PlayerResources.endurance_regenerating?(info)
      assert {^info, []} = PlayerResources.regen_endurance(info, 7, 100)

      {low, _} = PlayerResources.modify_vital(info, 7, Vital.endurance(), -100, 1)
      assert PlayerResources.endurance_regenerating?(low)

      assert {%{vitals: %{5 => 411.25}}, [{:to_player, :server_entity_stat_update_float, _}]} =
               PlayerResources.regen_endurance(low, 7, 100)

      # The zone's 500 ms pass leaves Endurance to the step when told to.
      assert {^low, []} = PlayerResources.regen(low, 7, true, 500, System.monotonic_time(:millisecond), [Vital.endurance()])

      # A held sprint (Sprint 1316's no-value modifier on property 16) blocks the step too.
      sprint =
        for e <- BezgelorData.Store.get_spell4_effects(1316),
            e.effectType == 11,
            do: PropertyModifiers.from_effect(e)

      sprinting = %{
        low
        | auras:
            Map.new(Enum.with_index(sprint), fn {m, i} -> {i, %{spell4_id: 1316, modifier: m}} end)
      }

      refute PlayerResources.endurance_regenerating?(sprinting)
      assert {^sprinting, []} = PlayerResources.regen_endurance(sprinting, 7, 100)
    end

    test "a flat rate modifier keeps its per-second effect; percentages scale; Daze stops the refill" do
      # Engineer - Utility - Sprint Regeneration I (Spell4 56942): flat +0.07, 35 a second on top
      # of 112.5 (a full meter in about 3.4 s), not 350 (about 460 a second, full in about 1 s).
      {4, per_second} = refill([rate_modifier(3, 1.0, 0.07)])
      assert_in_delta per_second, 147.5, 0.001
      # A percentage row (Spell4 1205, x1.25) scales the whole rate.
      {4, per_second} = refill([rate_modifier(1, 1.25, 0.0)])
      assert_in_delta per_second, 140.625, 0.001
      # Daze (Spell4 40364): flat -1.0, no Endurance at all.
      assert {nil, dazed} = refill([rate_modifier(3, 0.0, -1.0)])
      assert dazed == 0.0
    end

    test "Sprint's no-value modifier on ResourceRegenMultiplier_0 blocks Endurance regeneration" do
      sprint = for e <- BezgelorData.Store.get_spell4_effects(1316), e.effectType == 11, do: PropertyModifiers.from_effect(e)
      assert Enum.any?(sprint, &(&1.property == 16))
      auras = for m <- sprint, do: %{spell4_id: 1316, modifier: m}
      assert Mobility.regen_blocked(info(auras)) == [5]
      assert Mobility.regen_blocked(info([aura(80_529)])) == []
    end

    test "Endurance and Dash updates go to the player only; a lower maximum clamps them" do
      # The zone keeps the character as a schema struct (no Access behaviour).
      character = %BezgelorDb.Schema.Character{class: 1, level: 14}
      base = %{guid: 7, properties: PlayerProperties.base(1, 14), character: character, auras: %{}}
      {info, out} = PlayerResources.enter(base, 7)
      own = for {:to_player, :server_entity_stat_update_float, _} = o <- out, do: o
      assert length(own) == 2

      {info, [{:to_player, :server_entity_stat_update_float, _}]} = PlayerResources.modify_vital(info, 7, 16, -100, 1)
      assert info.vitals[16] == 100.0

      # A Walatiki carrier: Dash maximum -200 (Spell4Effects 82342).
      carrier = %{spell4_id: 1488, modifier: %{property: 38, priority: 2, percentage: 0.0, flat: -200.0, per_level: 0.0}}
      info = %{info | auras: %{1 => carrier}}
      {info, [_]} = PlayerResources.clamp(info, 7)
      assert info.vitals[16] == 0.0
      assert {^info, []} = PlayerResources.regen(info, 7, false, 1_000)
    end
  end

  describe "combat_sprinting?/1" do
    defp holding(info, spell), do: Map.put(info, :mobility, %{mode: 2, held: spell, key: true})

    test "the held combat sprint counts" do
      assert Mobility.combat_sprinting?(holding(info([aura(1316)]), 1316))
    end

    test "the free sprint does not, from Sprint mode or the held key" do
      refute Mobility.combat_sprinting?(holding(info([aura(80_529)]), nil))
      refute Mobility.combat_sprinting?(holding(info([aura(80_529)]), 80_529))
    end

    test "nor does a player who only runs, one whose sprint ran out, or a rider" do
      refute Mobility.combat_sprinting?(info())
      refute Mobility.combat_sprinting?(holding(info(), 1316))
      refute Mobility.combat_sprinting?(holding(info([aura(1316)]), 1316) |> Map.put(:mount, %{guid: 9}))
    end

    test "nor does a sprint aura left over after the key was let go" do
      {pressed, [{:cast, 1316}]} = Mobility.request(info(), @fight, {:sprint, true})
      {let_go, _} = Mobility.request(pressed, @fight, {:sprint, false})
      # The aura of the quick tap lands only now.
      late = Map.put(let_go, :auras, info([aura(1316)]).auras)
      refute Mobility.combat_sprinting?(late)
    end

    test "cancelling another cast leaves the held sprint a sprint" do
      sprinting = holding(info([aura(1316)]), 1316)
      {after_cancel, []} = Mobility.request(sprinting, @fight, {:stop_cast, 999})
      assert Mobility.combat_sprinting?(after_cancel)
    end
  end

  describe "prerequisite 129 (SpellObj)" do
    test "Sprint's speed rows: +50% without the Sprinter item special, +65% with it" do
      plain = %{auras: []}
      sprinter = %{auras: [52_950]}
      assert Prerequisite.met?(22_421, plain)
      refute Prerequisite.met?(22_422, plain)
      refute Prerequisite.met?(22_421, sprinter)
      assert Prerequisite.met?(22_422, sprinter)
    end
  end
end
