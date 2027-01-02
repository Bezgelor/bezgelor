defmodule BezgelorWorld.Ability.LoadoutTest do
  use ExUnit.Case, async: true

  alias BezgelorDb.ActionSets
  alias BezgelorWorld.Ability.Loadout

  # Warrior abilities (Spell4Base ids): Relentless Strikes (9 tiers), Rampage, Kick, Leap
  @relentless 18309
  @rampage 37968
  @kick 38017

  @now ~U[2026-10-11 12:00:00.000000Z]

  defp ctx(overrides \\ %{}) do
    known = BezgelorProtocol.AbilityPackets.abilities(%{class: 1, level: 15})

    Map.merge(
      %{level: 15, class: 1, known: known, alive?: true, in_combat?: false, now: @now},
      overrides
    )
  end

  defp request(overrides) do
    Map.merge(%{spec: 0, actions: [], tiers: [], amps: []}, Map.new(overrides))
  end

  defp state, do: ActionSets.new_state()

  describe "editing a set" do
    test "places known abilities in open slots" do
      assert {:ok, st, changes} =
               Loadout.apply_request(state(), ctx(), request(actions: [@relentless, @rampage, @kick]))

      assert Loadout.set(st, 0).slots == %{0 => @relentless, 1 => @rampage, 2 => @kick}
      assert Enum.sort(changes.placed) == Enum.sort([@relentless, @rampage, @kick])
    end

    test "Gadget and Path slots take only their own available spells" do
      gadget = 52_552
      path = 18_975
      ctx = ctx()

      ctx =
        Map.merge(ctx, %{
          known: ctx.known ++ [path],
          gadget_base: fn -> {:ok, gadget} end,
          path_bases: [path]
        })

      prefix = [@relentless | List.duplicate(0, 7)]

      assert {:ok, st, _} =
               Loadout.apply_request(state(), ctx, request(actions: prefix ++ [gadget, path]))

      assert Loadout.set(st, 0).slots == %{0 => @relentless, 8 => gadget, 9 => path}

      # The path ability's tier is the path level's: a set neither holds nor pays for it.
      assert {:ok, tiered, _} =
               Loadout.apply_request(
                 state(),
                 ctx,
                 request(actions: prefix ++ [gadget, path], tiers: [{path, 2}])
               )

      assert Loadout.set(tiered, 0).tiers == %{}

      # One a set still holds is dropped, and is no change to tell the client of (it would show tier 1).
      held = state()

      held =
        put_in(held.sets[0], %{
          Loadout.set(held, 0)
          | slots: %{0 => @relentless, 9 => path},
            tiers: %{path => 2}
        })

      assert {:ok, dropped, %{tiers: []}} =
               Loadout.apply_request(held, ctx, request(actions: prefix ++ [gadget, path]))

      assert Loadout.set(dropped, 0).tiers == %{}

      # After a change to a path without abilities the client still names the old path's, with its tier.
      changed =
        Map.merge(ctx, %{
          known: ctx.known -- [path],
          path_bases: [],
          inactive_path_base?: &(&1 == path)
        })

      assert {:ok, saved, %{tiers: []}} =
               Loadout.apply_request(
                 state(),
                 changed,
                 request(actions: prefix ++ [0, path], tiers: [{path, 2}])
               )

      assert Loadout.set(saved, 0).slots == %{0 => @relentless}
      assert Loadout.set(saved, 0).tiers == %{}

      # A spell of no path is still refused a tier it isn't placed for.
      assert {:error, :bad_spell_in_action_set} =
               Loadout.apply_request(
                 state(),
                 changed,
                 request(actions: prefix, tiers: [{@kick, 2}])
               )

      for actions <- [prefix ++ [@kick], prefix ++ [0, @kick], prefix ++ [path], [path]] do
        assert {:error, :bad_spell_in_action_set} =
                 Loadout.apply_request(st, ctx, request(actions: actions))
      end

      assert {:error, :bad_spell_in_action_set} =
               Loadout.apply_request(
                 st,
                 %{ctx | path_bases: []},
                 request(actions: prefix ++ [0, path])
               )

      assert {:ok, cleared, _} =
               Loadout.apply_request(st, ctx, request(actions: prefix ++ [0, 0]))

      assert Loadout.set(cleared, 0).slots == %{0 => @relentless}
    end

    test "a gadget changed or taken off while the editor was open does not refuse the save" do
      # "Power" (Spell4Base 34496) was worn when the editor opened; "Wings" (34494) or nothing is now. 36,000 stands
      # for anything else the slot may hold: a gadget's spell is not always of the gadgets' spell type.
      for worn <- [34_494, nil], held <- [34_496, 36_000] do
        ctx = Map.put(ctx(), :gadget_base, fn -> {:ok, worn} end)
        refute held in ctx.known
        actions = [@relentless | List.duplicate(0, 7)] ++ [held]

        assert {:ok, st, _} = Loadout.apply_request(state(), ctx, request(actions: actions))
        assert Loadout.set(st, 0).slots == %{0 => @relentless}

        # So does a build that was saved with it.
        saved = put_in(st.sets[0].slots[8], held)
        assert {:ok, st, _} = Loadout.apply_request(saved, ctx, request(actions: actions))
        assert Loadout.set(st, 0).slots == %{0 => @relentless}
      end
    end

    test "refuses an unknown ability, a duplicate, a locked slot and too many slots" do
      assert {:error, :unknown_spell_id} = Loadout.apply_request(state(), ctx(), request(actions: [999_999]))

      assert {:error, :duplicate_spell} =
               Loadout.apply_request(state(), ctx(), request(actions: [@kick, @kick]))

      # slot 7 opens at level 10, slot 3 at 4
      assert {:error, :slot_unlock_prereq_false} =
               Loadout.apply_request(
                 state(),
                 ctx(%{level: 3, known: ctx().known}),
                 request(actions: [@kick, 0, 0, @rampage])
               )

      assert {:error, :invalid_action_set_size} =
               Loadout.apply_request(state(), ctx(), request(actions: List.duplicate(0, 12) ++ [@kick]))
    end

    test "refuses while dead or in combat, and for a locked or unknown set" do
      assert {:error, :player_is_dead} = Loadout.apply_request(state(), ctx(%{alive?: false}), request([]))
      assert {:error, :in_combat} = Loadout.apply_request(state(), ctx(%{in_combat?: true}), request([]))
      # set 2 only opens by grant
      assert {:error, :slot_unlock_prereq_false} = Loadout.apply_request(state(), ctx(), request(spec: 2))
      assert {:error, :invalid_action_set_table} = Loadout.apply_request(state(), ctx(), request(spec: 5))
    end

    test "set 1 opens at level 10 and not before" do
      assert {:ok, _, _} = Loadout.apply_request(state(), ctx(%{level: 10}), request(spec: 1))
      assert {:error, _} = Loadout.apply_request(state(), ctx(%{level: 9}), request(spec: 1))
    end
  end

  describe "ability tiers" do
    test "raise a placed ability's tier within the points and the level" do
      # level 15 has 6 points and opens tier index 3; tier 3 costs 2
      assert {:ok, st, changes} =
               Loadout.apply_request(
                 state(),
                 ctx(),
                 request(actions: [@relentless], tiers: [{@relentless, 3}])
               )

      assert Loadout.set(st, 0).tiers == %{@relentless => 3}
      assert changes.tiers == [{@relentless, 1, 3}]
      assert Loadout.tier(st, @relentless) == 3
      assert Loadout.available_tier_points(st, 0, 15) == 4
    end

    test "the fourth upgrade (tier index 5) costs five points and needs level 25" do
      req = request(actions: [@relentless], tiers: [{@relentless, 5}])
      assert {:error, :spell_action_set_prereq_false} = Loadout.apply_request(state(), ctx(%{level: 24}), req)
      assert {:ok, st, _} = Loadout.apply_request(state(), ctx(%{level: 25}), req)
      # 16 points at level 25, tiers 2 to 5 take 1 + 1 + 1 + 5
      assert Loadout.available_tier_points(st, 0, 25) == 16 - 8
    end

    test "a tier needs its level (tier index 4 at level 20)" do
      req = request(actions: [@relentless], tiers: [{@relentless, 4}])
      assert {:ok, _, _} = Loadout.apply_request(state(), ctx(%{level: 20}), req)
      assert {:error, :spell_action_set_prereq_false} = Loadout.apply_request(state(), ctx(%{level: 19}), req)
    end

    test "more points than the character has are refused; bonus points count" do
      # level 25: 16 points. Two abilities at tier 5 take 16; a third at tier 3 needs 2 more
      req =
        request(
          actions: [@relentless, @rampage, @kick],
          tiers: [{@relentless, 5}, {@rampage, 5}, {@kick, 3}]
        )

      assert {:error, :spell_action_set_prereq_false} = Loadout.apply_request(state(), ctx(%{level: 25}), req)
      assert {:ok, st, _} = Loadout.apply_request(Loadout.grant_tier_points(state(), 2), ctx(%{level: 25}), req)
      assert Loadout.available_tier_points(st, 0, 25) == 0
    end

    test "a tier past the ability's last tier is refused" do
      assert {:error, :bad_spell_in_action_set} =
               Loadout.apply_request(state(), ctx(), request(actions: [@kick], tiers: [{@kick, 10}]))
    end

    test "for an ability not on the set, the tier 1 reset is accepted and any other tier refused" do
      # #506: the builder resets an ability to tier 1 as it takes it off the bar.
      assert {:ok, st, changes} =
               Loadout.apply_request(state(), ctx(), request(actions: [@kick], tiers: [{@relentless, 1}]))

      assert Loadout.set(st, 0).slots == %{0 => @kick}
      assert Loadout.set(st, 0).tiers == %{}
      assert changes.tiers == []
      assert Loadout.available_tier_points(st, 0, 15) == 6

      # Raising the tier of an ability that is not on the proposed bar is still refused.
      assert {:error, :bad_spell_in_action_set} =
               Loadout.apply_request(state(), ctx(), request(actions: [@kick], tiers: [{@relentless, 2}]))
    end

    test "swapping a tiered ability for another saves at once and gives its points back" do
      # Relentless Strikes at tier 3 (2 points) beside Kick.
      {:ok, st, _} =
        Loadout.apply_request(state(), ctx(), request(actions: [@relentless, @kick], tiers: [{@relentless, 3}]))

      assert Loadout.available_tier_points(st, 0, 15) == 4

      # The builder resets an ability it takes off the bar to tier 1, so the save that swaps
      # Rampage in for Relentless Strikes carries {Relentless Strikes, 1} beside actions without it.
      assert {:ok, st2, changes} =
               Loadout.apply_request(st, ctx(), request(actions: [@rampage, @kick], tiers: [{@relentless, 1}]))

      assert Loadout.set(st2, 0).slots == %{0 => @rampage, 1 => @kick}
      assert Loadout.set(st2, 0).tiers == %{}
      assert changes.removed == [@relentless]
      assert changes.placed == [@rampage]
      assert changes.tiers == [{@relentless, 3, 1}]
      assert Loadout.available_tier_points(st2, 0, 15) == 6

      # The same swap with the newcomer tiered up in one save: the points freed pay for it.
      assert {:ok, st3, _} =
               Loadout.apply_request(
                 st,
                 ctx(),
                 request(actions: [@rampage, @kick], tiers: [{@relentless, 1}, {@rampage, 3}])
               )

      assert Loadout.set(st3, 0).tiers == %{@rampage => 3}
      assert Loadout.available_tier_points(st3, 0, 15) == 4
    end

    # Relentless Strikes at tier 3 (2 points), Kick at tier 2 (1), Rampage at tier 2 (1) on set
    # `spec`: 4 of level 15's 6 points.
    defp three_tiered(st \\ state(), spec \\ 0) do
      {:ok, st, _} =
        Loadout.apply_request(
          st,
          ctx(),
          request(
            spec: spec,
            actions: [@relentless, @kick, @rampage],
            tiers: [{@relentless, 3}, {@kick, 2}, {@rampage, 2}]
          )
        )

      st
    end

    test "Clear All with several tiered abilities empties the set and gives every point back" do
      st = three_tiered()
      assert Loadout.available_tier_points(st, 0, 15) == 2

      # The builder's Clear All removes each slot the way its remove button does: a tier 1 reset
      # per tiered ability, and twelve empty slots.
      assert {:ok, st2, changes} =
               Loadout.apply_request(
                 st,
                 ctx(),
                 request(
                   actions: List.duplicate(0, 12),
                   tiers: [{@relentless, 1}, {@kick, 1}, {@rampage, 1}]
                 )
               )

      assert Loadout.set(st2, 0).slots == %{}
      assert Loadout.set(st2, 0).tiers == %{}
      assert Enum.sort(changes.removed) == Enum.sort([@relentless, @kick, @rampage])
      assert Enum.sort(changes.tiers) == Enum.sort([{@relentless, 3, 1}, {@kick, 2, 1}, {@rampage, 2, 1}])
      assert Loadout.available_tier_points(st2, 0, 15) == 6
    end

    test "editing set 2 leaves set 1 as it was" do
      # Set 1 (index 0) and set 2 (index 1) both hold the three tiered abilities.
      st = state() |> three_tiered(0) |> three_tiered(1)
      set1 = Loadout.set(st, 0)

      # On set 2, Relentless Strikes and Kick are taken off (each with its reset).
      assert {:ok, st2, _} =
               Loadout.apply_request(
                 st,
                 ctx(),
                 request(spec: 1, actions: [0, 0, @rampage], tiers: [{@relentless, 1}, {@kick, 1}])
               )

      assert Loadout.set(st2, 1).slots == %{2 => @rampage}
      assert Loadout.set(st2, 1).tiers == %{@rampage => 2}
      assert Loadout.available_tier_points(st2, 1, 15) == 5
      assert Loadout.set(st2, 0) == set1
      assert Loadout.available_tier_points(st2, 0, 15) == 2
    end

    test "the bar keeps the layout the save asks for: no ability moves into another's slot" do
      st = three_tiered()

      # Relentless Strikes (slot 0) is removed, the others stay where they are.
      assert {:ok, st2, _} =
               Loadout.apply_request(st, ctx(), request(actions: [0, @kick, @rampage], tiers: [{@relentless, 1}]))

      assert Loadout.set(st2, 0).slots == %{1 => @kick, 2 => @rampage}
      assert Loadout.set(st2, 0).tiers == %{@kick => 2, @rampage => 2}

      # Kick moves into slot 0 in the same save: each ability keeps its own tier.
      assert {:ok, st3, _} =
               Loadout.apply_request(st, ctx(), request(actions: [@kick, 0, @rampage], tiers: [{@relentless, 1}]))

      assert Loadout.set(st3, 0).slots == %{0 => @kick, 2 => @rampage}
      assert Loadout.set(st3, 0).tiers == %{@kick => 2, @rampage => 2}
    end

    test "lowering a tier gives the points back; taking the ability off drops its tier" do
      {:ok, st, _} =
        Loadout.apply_request(state(), ctx(), request(actions: [@relentless, @kick], tiers: [{@relentless, 3}]))

      {:ok, st2, c2} =
        Loadout.apply_request(st, ctx(), request(actions: [@relentless, @kick], tiers: [{@relentless, 2}]))

      assert Loadout.tier(st2, @relentless) == 2
      assert c2.tiers == [{@relentless, 3, 2}]

      {:ok, st3, c3} = Loadout.apply_request(st, ctx(), request(actions: [@kick]))
      assert Loadout.set(st3, 0).tiers == %{}
      assert c3.removed == [@relentless]
      assert c3.tiers == [{@relentless, 3, 1}]
      assert Loadout.available_tier_points(st3, 0, 15) == 6
    end

    test "tiers carry over when the ability only moves slot" do
      {:ok, st, _} = Loadout.apply_request(state(), ctx(), request(actions: [@relentless], tiers: [{@relentless, 3}]))
      {:ok, st2, _} = Loadout.apply_request(st, ctx(), request(actions: [@kick, @relentless]))
      assert Loadout.tier(st2, @relentless) == 3
    end

    test "tiers belong to the set: another set starts at tier 1" do
      {:ok, st, _} = Loadout.apply_request(state(), ctx(), request(actions: [@relentless], tiers: [{@relentless, 3}]))
      {:ok, st, _} = Loadout.apply_request(st, ctx(), request(spec: 1, actions: [@relentless]))
      {:ok, st, _} = Loadout.switch_spec(st, ctx(), 1)
      assert Loadout.tier(st, @relentless) == 1
      assert Loadout.available_tier_points(st, 1, 15) == 6
      assert Loadout.available_tier_points(st, 0, 15) == 4
    end
  end

  describe "AMPs through a request" do
    # Warrior Critical Hit I-III: 23, 24, 25 (chain, 1 power each)
    test "new AMPs are added to the set's, subject to the rules" do
      assert {:ok, st, changes} = Loadout.apply_request(state(), ctx(), request(amps: [23, 24]))
      assert Loadout.amps(st) == [23, 24]
      assert changes.amps_added == [23, 24]

      assert {:ok, st, changes} = Loadout.apply_request(st, ctx(), request(amps: [24, 25]))
      assert Loadout.amps(st) == [23, 24, 25]
      assert changes.amps_added == [25]
      assert Loadout.available_power(st, 0, 15) == 12 - 3
    end

    test "an AMP out of order, for another class, or past the power is refused with the client's reason" do
      assert {:error, :invalid_series} = Loadout.apply_request(state(), ctx(), request(amps: [25]))
      assert {:error, :unknown_class} = Loadout.apply_request(state(), ctx(), request(amps: [172]))
      assert {:error, :invalid_id} = Loadout.apply_request(state(), ctx(), request(amps: [999_999]))
      assert {:error, :not_enough_power} = Loadout.apply_request(state(), ctx(%{level: 9}), request(amps: [23]))
    end

    test "a refused request changes nothing at all (abilities and AMPs are one request)" do
      assert {:error, :invalid_series} =
               Loadout.apply_request(state(), ctx(), request(actions: [@kick], amps: [25]))
    end

    test "bonus AMP power from the server counts" do
      st = %{state() | bonus_power: 1}
      ids = [23, 24, 25, 27, 28, 29, 35, 36, 37, 16, 17, 18, 52]
      assert {:error, :not_enough_power} = Loadout.apply_request(state(), ctx(), request(amps: ids))
      assert {:ok, _, _} = Loadout.apply_request(st, ctx(), request(amps: ids))
    end
  end

  describe "committing and respeccing AMPs" do
    setup do
      {:ok, st, _} = Loadout.apply_request(state(), ctx(), request(amps: [23, 24, 25, 27]))
      {:ok, st: st}
    end

    test "a commit with more AMPs adds them for nothing", %{st: st} do
      assert {:ok, st2, %{added: [28], removed: [], price: 0}} = Loadout.commit_amps(st, ctx(), [23, 24, 25, 27, 28])
      assert Loadout.amps(st2) == [23, 24, 25, 27, 28]
    end

    test "an empty commit (the ability vendor's respec) removes everything for the factor times the power", %{st: st} do
      assert {:ok, st2, %{removed: removed, price: price}} = Loadout.commit_amps(st, ctx(), [])
      assert Enum.sort(removed) == [23, 24, 25, 27]
      assert price == 137 * 4
      assert Loadout.amps(st2) == []
    end

    test "full, section and single respecs are priced like the client does", %{st: st} do
      assert {:ok, _, %{removed: removed, price: 548}} = Loadout.respec_amps(st, ctx(), 0, :full)
      assert length(removed) == 4

      # 27 is the category 3 (assault) tier 0 AMP, as are 23-25: a section takes all four
      assert {:ok, _, %{price: 548}} = Loadout.respec_amps(st, ctx(), 0, {:section, 3})

      # 24 takes its dependent 25: 2 power at 137 * 1.1
      assert {:ok, st2, %{removed: removed, price: price}} = Loadout.respec_amps(st, ctx(), 0, {:single, 24})
      assert Enum.sort(removed) == [24, 25]
      assert price == trunc(137 * 1.1 * 2)
      assert Loadout.amps(st2) == [23, 27]
    end

    test "respecs are refused in combat and when they would lock a tier", %{st: st} do
      assert {:error, :in_combat} = Loadout.respec_amps(st, ctx(%{in_combat?: true}), 0, :full)

      # AMP 30 (category 3, tier 2) needs 3 power on the tier 1 AMPs; 23, 24, 25 and 27 give 4
      {:ok, with_tier2, _} = Loadout.apply_request(st, ctx(%{level: 20}), request(amps: [30]))
      # taking 24 (and its dependent 25) leaves 2 power
      assert {:error, :locked_category_tier} = Loadout.respec_amps(with_tier2, ctx(%{level: 20}), 0, {:single, 24})
      assert {:ok, _, %{removed: [25]}} = Loadout.respec_amps(with_tier2, ctx(%{level: 20}), 0, {:single, 25})
    end
  end

  describe "switching the active set" do
    test "to an open set, then straight back (#2184)" do
      assert {:ok, st, %{from: 0, to: 1}} = Loadout.switch_spec(state(), ctx(), 1)
      assert st.active == 1
      assert st.last_switch_at == @now

      # the builder's arrows switch the set on each click; the client has no SpecError for a
      # switch that comes too soon, so a quick second click is not refused as "in combat"
      assert {:ok, %{active: 0}, %{from: 1, to: 0}} =
               Loadout.switch_spec(st, ctx(%{now: DateTime.add(@now, 500, :millisecond)}), 0)
    end

    test "errors the client knows" do
      assert {:error, :invalid_index, _} = Loadout.switch_spec(state(), ctx(), 4)
      assert {:error, :no_change, _} = Loadout.switch_spec(state(), ctx(), 0)
      assert {:error, :index_locked, _} = Loadout.switch_spec(state(), ctx(), 2)
      assert {:error, :index_locked, _} = Loadout.switch_spec(state(), ctx(%{level: 9}), 1)
      assert {:error, :in_combat, :in_combat} = Loadout.switch_spec(state(), ctx(%{in_combat?: true}), 1)
      assert {:error, :invalid_player, _} = Loadout.switch_spec(state(), ctx(%{alive?: false}), 1)
    end

    test "a granted set opens" do
      assert {:ok, st} = Loadout.unlock_spec(state(), 2)
      assert {:ok, %{active: 2}, _} = Loadout.switch_spec(st, ctx(), 2)
      assert Loadout.unlock_spec(st, 2) == :unchanged
      assert Loadout.unlocked_specs(st, 15) == [0, 1, 2]
      assert Loadout.unlocked_specs(state(), 5) == [0]
    end
  end

  describe "stance" do
    test "a Warrior has two stances; the second needs its prerequisite (Class table)" do
      assert Loadout.stance_count(1) == 2
      assert Loadout.stances(1, 3) == [0]
      assert Loadout.stances(1, 15) == [0, 1]
      # Stalker has three, the third from level 11 (prerequisite 39779: level > 10)
      assert Loadout.stance_count(5) == 3
      assert Loadout.stances(5, 15) == [0, 1, 2]
      # Esper, Medic and Spellslinger have one
      assert Loadout.stance_count(3) == 1
    end

    test "choosing a stance" do
      assert {:ok, %{innate: 1}, %{from: 0, to: 1}} = Loadout.set_stance(state(), ctx(), 1)
      assert {:error, :no_change} = Loadout.set_stance(state(), ctx(), 0)
      assert {:error, :invalid_stance} = Loadout.set_stance(state(), ctx(), 2)
      assert {:error, :invalid_stance} = Loadout.set_stance(state(), ctx(), -1)
      assert {:error, :stance_locked} = Loadout.set_stance(state(), ctx(%{level: 3}), 1)
    end
  end

  describe "action bar shortcuts" do
    test "game commands, macros and items go in slots 12 to 47" do
      ctx = ctx()
      assert {:ok, st, _} = Loadout.set_shortcut(state(), ctx, 0, 12, 3, 0x1A)
      assert {:ok, st, _} = Loadout.set_shortcut(st, ctx, 0, 13, 2, 7)
      assert {:ok, st, _} = Loadout.set_shortcut(st, ctx, 0, 47, 1, 1)
      assert Loadout.set(st, 0).shortcuts == %{12 => {3, 0x1A}, 13 => {2, 7}, 47 => {1, 1}}
    end

    test "removing, and the refusals (NexusForever throws on the last)" do
      ctx = ctx()
      {:ok, st, _} = Loadout.set_shortcut(state(), ctx, 0, 12, 3, 0x1A)
      assert {:ok, st, %{removed: 12}} = Loadout.set_shortcut(st, ctx, 0, 12, 0, 0)
      assert Loadout.set(st, 0).shortcuts == %{}

      assert {:error, :invalid_slot} = Loadout.set_shortcut(state(), ctx, 0, 11, 3, 0x1A)
      assert {:error, :invalid_slot} = Loadout.set_shortcut(state(), ctx, 0, 48, 3, 0x1A)
      assert {:error, :invalid_shortcut} = Loadout.set_shortcut(state(), ctx, 0, 12, 4, 18309)
      assert {:error, :invalid_shortcut} = Loadout.set_shortcut(state(), ctx, 0, 12, 9, 1)
      assert {:error, :invalid_shortcut} = Loadout.set_shortcut(state(), ctx, 0, 12, 3, 0x07)

      assert {:error, :invalid_shortcut} =
               Loadout.set_shortcut(state(), ctx, 0, 12, 1, 4_000_000_000)
    end

    test "shortcut edits require the set to be unlocked" do
      assert {:error, :slot_unlock_prereq_false} =
               Loadout.set_shortcut(state(), ctx(%{level: 9}), 1, 12, 2, 7)

      assert {:ok, st, _} = Loadout.set_shortcut(state(), ctx(%{level: 10}), 1, 12, 2, 7)
      assert Loadout.set(st, 1).shortcuts == %{12 => {2, 7}}

      assert {:error, :slot_unlock_prereq_false} = Loadout.set_shortcut(st, ctx(), 2, 12, 2, 7)
      assert {:error, :invalid_action_set_table} = Loadout.set_shortcut(st, ctx(), 4, 12, 2, 7)
      assert {:ok, st} = Loadout.unlock_spec(st, 2)
      assert {:ok, st, _} = Loadout.set_shortcut(st, ctx(), 2, 12, 2, 7)
      assert Loadout.set(st, 2).shortcuts == %{12 => {2, 7}}
    end
  end

  describe "grants" do
    test "inlaid AMPs unlock once, and only real ones" do
      assert {:ok, st} = Loadout.unlock_amp(state(), 20)
      assert st.unlocked_amps == [20]
      assert Loadout.unlock_amp(st, 20) == :unchanged
      assert Loadout.unlock_amp(state(), 999_999) == :unchanged
    end

    test "reset" do
      {:ok, st, _} =
        Loadout.apply_request(state(), ctx(), request(actions: [@relentless], tiers: [{@relentless, 3}], amps: [23]))

      assert Loadout.set(Loadout.reset(st, :amps), 0).amps == []
      assert Loadout.set(Loadout.reset(st, :amps), 0).tiers == %{@relentless => 3}
      assert Loadout.set(Loadout.reset(st, :tiers), 0).tiers == %{}
      assert Loadout.reset(st, :sets).sets == %{}
    end
  end
end
