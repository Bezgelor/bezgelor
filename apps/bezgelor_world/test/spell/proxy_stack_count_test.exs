defmodule BezgelorWorld.Spell.ProxyStackCountTest do
  @moduledoc """
  A Proxy row's dataBits09 is the number of stacks its spell lands with (GitHub #2911).

  Steadfast (Stalker, Spell4Base 31976) grants stacks of Evasion, and its tooltip has their number (text 451998). At
  every tier one Proxy row casts Evasion (87860, stack group 2444, cap 14) with dataBits09 3; a second, with 1, does so
  under the Furor rune set, which "builds an additional ... stack" (text 708866).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Zone.Instance

  @moduletag :capture_log

  # Steadfast, tiers 0 to 8.
  @tiers [48_117 | Enum.to_list(59_640..59_647)]
  @steadfast 48_117
  @steadfast_t4 59_643
  @evasion 87_860
  @evasion_cap 14
  # "Damage taken reduced" of tier 4: cast by a Proxy row without dataBits09.
  @t4_defense 79_025
  @furor 82_535
  # The Medic's Power Charge: stack group 1450, cap 2.
  @power_charge 42_569
  @deflect_chance 101
  @pos {1000.0, 10.0, 1000.0}
  # Shred's damage, a direct hit (spell group 333, which Evasion's proc row names).
  @direct_hit %{spell4_id: 38_767, root_spell4_id: 38_765}

  describe "Steadfast in a zone" do
    setup do
      packet_log()
      {zone, world} = start_zone()
      {:ok, zone: zone, world: world}
    end

    test "grants 3 stacks of Evasion at every tier, each worth its 7.5% Deflect Chance", ctx do
      for {spell4_id, id} <- Enum.with_index(@tiers, 1) do
        stalker = stalker(ctx, id)
        press(ctx, stalker, spell4_id)
        assert stacks(ctx, stalker, @evasion) == 3, "Steadfast #{spell4_id}"

        assert [%{modifier: %{property: @deflect_chance}, duration: 8_000}] =
                 for(
                   %{spell4_id: @evasion, modifier: %{}} = aura <- auras(ctx, stalker),
                   do: aura
                 )

        assert_in_delta deflect_chance(ctx, stalker), 3 * 0.075, 0.0001
      end
    end

    test "a second press adds 3 more", ctx do
      stalker = stalker(ctx, 1)
      press(ctx, stalker, @steadfast)
      assert stacks(ctx, stalker, @evasion) == 3

      # (its own cooldown: 1 s)
      Process.sleep(1_100)
      cast(ctx.zone, stalker, {:spell4, @steadfast}, stalker, 2)

      eventually(
        fn -> stacks(ctx, stalker, @evasion) == 6 end,
        3_000,
        "no 6 stacks after two presses"
      )
    end

    test "the Furor rune set's row adds its 1 to the 3", ctx do
      stalker = stalker(ctx, 1)
      send(zone_pid(ctx.zone), {:spec_auras, stalker, [], [@furor]})
      eventually(fn -> stacks(ctx, stalker, @furor) == 1 end, 3_000, "the rune set never went on")

      press(ctx, stalker, @steadfast)
      eventually(fn -> stacks(ctx, stalker, @evasion) == 4 end, 3_000, "no 3 + 1 stacks")
    end

    test "Evasion cast by itself, and a Proxy row without the count, land with one stack", ctx do
      [alone, tier4] = for id <- 1..2, do: stalker(ctx, id)

      Instance.cast_spell(ctx.zone, alone, %{
        spell4_id: @evasion,
        target_id: alone,
        user_initiated: false
      })

      eventually(fn -> stacks(ctx, alone, @evasion) > 0 end, 3_000, "no Evasion")
      assert stacks(ctx, alone, @evasion) == 1

      press(ctx, tier4, @steadfast_t4)
      eventually(fn -> stacks(ctx, tier4, @t4_defense) > 0 end, 3_000, "no tier 4 Defense")
      assert stacks(ctx, tier4, @t4_defense) == 1
    end

    # A Deflect that succeeds takes Evasion away (text 766313). Evasion's proc casts 87861, whose
    # SpellForceRemove row (229931) names Evasion with 12 in dataBits03 and dataBits04, more than Steadfast grants.
    test "one deflected attack takes all of its stacks", ctx do
      stalker = stalker(ctx, 1)
      press(ctx, stalker, @steadfast)
      assert stacks(ctx, stalker, @evasion) == 3

      foe = spawn_creature(ctx.world, ahead(@pos, 0.0, 2.0), level: 50)
      :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :auto_attack, false))
      deflect(ctx, foe, stalker)

      # (well before its 8 s are over)
      eventually(fn -> stacks(ctx, stalker, @evasion) != 3 end, 2_000, "the deflect took nothing")
      assert stacks(ctx, stalker, @evasion) == 0
    end
  end

  describe "an aura that lands with several stacks" do
    test "tells its count, adds it to the stacks there, and stops at the group's cap" do
      {auras, events} = Auras.add(%{}, aura(@evasion, 1, 3), 0)
      assert Auras.stack_counts(auras) == %{@evasion => 3}
      assert Enum.any?(events, &match?({:stacks, _, 3}, &1))

      {auras, events} = Auras.add(auras, aura(@evasion, 2, 3), 100)
      assert Auras.stack_counts(auras) == %{@evasion => 6}
      assert Enum.any?(events, &match?({:stacks, _, 6}, &1))

      auras =
        Enum.reduce(3..6, auras, fn cast, auras ->
          auras |> Auras.add(aura(@evasion, cast, 3), 200) |> elem(0)
        end)

      assert Auras.stack_counts(auras) == %{@evasion => @evasion_cap}

      {auras, _} = Auras.add(%{}, aura(@power_charge, 1, 3), 0)
      assert Auras.stack_counts(auras) == %{@power_charge => 2}
    end

    test "has one stack when its spell does not stack" do
      # (stack group 2: no cap)
      {auras, events} = Auras.add(%{}, aura(87_714, 1, 4), 0)
      assert Auras.stack_counts(auras) == %{87_714 => 1}
      assert [{:added, _}] = events
    end
  end

  test "every stacking spell a Proxy row casts with a count has room for it" do
    counts =
      for {spell4_id, _tier} <- Enum.with_index(@tiers),
          %{effectType: 26, dataBits00: @evasion} = row <- Store.get_spell4_effects(spell4_id),
          do: row.dataBits09

    assert Enum.frequencies(counts) == %{3 => 9, 1 => 9}
    assert Auras.rule(@evasion).cap == @evasion_cap

    # The Shredder's stacking debuff and the Astral Shield of Supernova.
    for {spell4_id, proxied} <- [{84_327, 84_321}, {85_642, 85_643}] do
      row = Enum.find(Store.get_spell4_effects(spell4_id), &(Map.get(&1, :dataBits00) == proxied))
      assert row.dataBits09 > 1 and row.dataBits09 <= Auras.rule(proxied).cap
    end
  end

  defp stalker(ctx, id),
    do: enter_player(ctx.zone, id, position: @pos, health: 1_000_000, class: 5, level: 50)

  defp press(ctx, stalker, spell4_id) do
    cast(ctx.zone, stalker, {:spell4, spell4_id}, stalker)

    eventually(
      fn -> stacks(ctx, stalker, @evasion) > 0 end,
      3_000,
      "Steadfast #{spell4_id} gave no Evasion"
    )
  end

  # The creature's direct hit on the player, deflected, fed in as a settled result.
  defp deflect(ctx, attacker, victim) do
    :sys.replace_state(zone_pid(ctx.zone), fn state ->
      hit = {:avoided, victim, attacker, @direct_hit}

      {:noreply, state} =
        Instance.handle_info({:creature_spell_impact, attacker, victim, [hit], nil}, state)

      state
    end)
  end

  defp zone_pid({world_id, instance}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp auras(ctx, guid),
    do: Map.values(Map.get(zone_state(ctx.zone).player_info[guid], :auras) || %{})

  defp stacks(ctx, guid, spell4_id),
    do: ctx |> auras(guid) |> Auras.stack_counts() |> Map.get(spell4_id, 0)

  # What the player's auras add to its Deflect Chance.
  defp deflect_chance(ctx, guid) do
    info = zone_state(ctx.zone).player_info[guid]
    with_auras = BezgelorWorld.Zone.PlayerResources.effective_properties(info)
    without = BezgelorWorld.Zone.PlayerResources.effective_properties(%{info | auras: %{}})
    Map.get(with_auras, @deflect_chance, 0.0) - Map.get(without, @deflect_chance, 0.0)
  end

  defp aura(spell4_id, cast, stacks) do
    %{
      effect_unique_id: cast,
      effect_id: 1,
      spell4_id: spell4_id,
      type: 17,
      cc_state: nil,
      caster_guid: 0x2000_0001,
      cast_id: cast,
      duration: 8_000,
      stacks: stacks
    }
  end
end
