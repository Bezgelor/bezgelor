defmodule BezgelorWorld.Spell.PersonalDefenseUnitAbsorbTest do
  @moduledoc """
  The Engineer's Personal Defense Unit (Spell4Base 28614) in a real zone: "Gain a Defense for
  $(eff=102711.durationMS)s and on expiration gain $(eff=117263.input0pct) Absorb for
  $(eff=117263.durationMS)s ... Removed if Knocked Down or Stunned" (text 419979, and 490219-490226
  for the higher tiers). 102711 is a row of the Defense (44521), 117263 the one row of the Absorb
  (49506), which no live row casts.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.{CombatCase, DefensiveEffectsCase}

  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.{Auras, DesignedLinks}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @player_id 47_429
  @absorb_base 32_714
  # {displayed tier, the press, its Defense, its Absorb}
  @tier_0 {44_471, 44_521, 49_506}
  @tier_8 {55_730, 55_746, 55_754}
  @tier_8_heal_row 133_879
  @provoke_passive 41_504
  @provoke_active 47_881
  @provoke_mitigation 51_513
  # Longer than the zone's 250 ms aura sweep and the cast it starts.
  @settle_ms 800

  setup do
    Persistence.reset(@player_id)
    on_exit(fn -> Persistence.reset(@player_id) end)
    {zone, _} = start_zone()
    %{zone: zone, engineer: enter_player(zone, @player_id, class: 2, level: 50)}
  end

  for {name, spells} <- [{"Tier 0", @tier_0}, {"Tier 8", @tier_8}] do
    test "#{name}: the Defense's end gives the Absorb of its tier, which takes hits and runs out",
         %{
           zone: zone,
           engineer: guid
         } do
      {press, defense, absorb} = unquote(Macro.escape(spells))
      attacker = passive_attacker(zone)
      set_test_shield(zone, guid)
      {health, shield} = fixed_hit(zone, attacker, guid, 1)
      assert health > 0 and shield > 0

      press(zone, guid, press, defense)
      Process.sleep(@settle_ms)
      assert absorbs(zone, guid) == []
      assert absorb_left(zone, guid) == 0

      flush_sent()
      expire_spell_auras(zone, guid, defense)
      eventually(fn -> absorbs(zone, guid) != [] end, 5_000, "no Absorb after the Defense ended")
      assert casts_shown(absorb) == 1

      assert [%{spell4_id: ^absorb, caster_guid: ^guid, duration: 5_000}] = absorbs(zone, guid)
      full = absorb_left(zone, guid)
      assert full > 200

      # The Defense is over: the hit is whole, and the Absorb takes what the shield lets through.
      set_test_shield(zone, guid)
      assert fixed_hit(zone, attacker, guid, 1) == {0, shield}
      assert absorb_left(zone, guid) == full - health

      expire_spell_auras(zone, guid, absorb)
      assert absorb_left(zone, guid) == 0
      set_test_shield(zone, guid)
      assert fixed_hit(zone, attacker, guid, 1) == {health, shield}

      # The Absorb's own end starts nothing.
      Process.sleep(@settle_ms)
      assert absorbs(zone, guid) == []
      assert auras(zone, guid, defense) == []
    end
  end

  test "every tier's Defense leads to the Absorb its tooltip names, once" do
    # {Defense, Absorb} by tier: the spells of the two effect rows each tooltip names.
    for {defense, absorb} <- [{44_521, 49_506} | Enum.zip(55_739..55_746, 55_747..55_754)] do
      links =
        for property <- [159, 160, 161],
            id <- DesignedLinks.on_expire(%{spell4_id: defense, modifier: %{property: property}}),
            do: id

      assert links == [absorb]
      assert DesignedLinks.on_expire(%{spell4_id: absorb, absorb: %{}}) == []
    end
  end

  test "Tier 8's heal over time ending gives no Absorb, only the Defense does",
       %{zone: zone, engineer: guid} do
    {press, defense, absorb} = @tier_8
    press(zone, guid, press, defense)

    eventually(fn ->
      Enum.any?(auras(zone, guid, defense), &(&1.effect_id == @tier_8_heal_row))
    end)

    run_out(zone, guid, &(&1.effect_id == @tier_8_heal_row))
    Process.sleep(@settle_ms)
    assert length(auras(zone, guid, defense)) == 3
    assert absorbs(zone, guid) == []

    expire_spell_auras(zone, guid, defense)
    eventually(fn -> match?([%{spell4_id: ^absorb}], absorbs(zone, guid)) end)
  end

  for {name, cc} <- [{"Stun", 0}, {"Knockdown", 8}] do
    test "a #{name} removes the Defense and gives no Absorb", %{zone: zone, engineer: guid} do
      {press, defense, _absorb} = @tier_0
      press(zone, guid, press, defense)
      crowd_control(zone, guid, unquote(cc))

      eventually(fn -> auras(zone, guid, defense) == [] end)
      Process.sleep(@settle_ms)
      assert absorbs(zone, guid) == []
      assert absorb_left(zone, guid) == 0
    end
  end

  test "a Defense renewed before its end gives no Absorb until the new one ends",
       %{zone: zone, engineer: guid} do
    {press, defense, _absorb} = @tier_0
    first = press(zone, guid, press, defense)

    renew(zone, guid, defense, fn state -> state end)
    eventually(fn -> renewed?(zone, guid, defense, first) end)
    Process.sleep(@settle_ms)
    assert absorbs(zone, guid) == []

    expire_spell_auras(zone, guid, defense)
    eventually(fn -> length(absorbs(zone, guid)) == 1 end)
  end

  test "a Defense that had run out when the next one replaced it still gives its Absorb",
       %{zone: zone, engineer: guid} do
    {press, defense, absorb} = @tier_0
    first = press(zone, guid, press, defense)

    # Tier 4's second charge can be pressed as the first Defense ends, before the zone's sweep.
    renew(zone, guid, defense, &put_expiry(&1, guid, fn a -> a.spell4_id == defense end))
    eventually(fn -> renewed?(zone, guid, defense, first) end)
    eventually(fn -> match?([%{spell4_id: ^absorb}], absorbs(zone, guid)) end)
    assert length(auras(zone, guid, defense)) == 3
  end

  test "a Defense that ends on a dead Engineer gives no Absorb", %{zone: zone, engineer: guid} do
    {press, defense, absorb} = @tier_0
    press(zone, guid, press, defense)
    set_player_health(zone, guid, 0)

    flush_sent()
    expire_spell_auras(zone, guid, defense)
    Process.sleep(@settle_ms)
    assert absorbs(zone, guid) == []
    assert casts_shown(absorb) == 0
  end

  test "another Engineer Defense (Provoke's) ends without an Absorb", %{
    zone: zone,
    engineer: guid
  } do
    Instance.spec_request(zone, guid, {:set_stance, 1})
    eventually(fn -> auras(zone, guid, @provoke_passive) != [] end)
    cast(zone, guid, {:spell4, @provoke_active})
    eventually(fn -> length(modifiers(zone, guid, @provoke_mitigation)) == 3 end)

    expire_spell_auras(zone, guid, @provoke_mitigation)
    Process.sleep(@settle_ms)
    assert absorbs(zone, guid) == []
    assert absorb_left(zone, guid) == 0
  end

  defp press(zone, guid, press, defense) do
    cast(zone, guid, {:spell4, press})
    eventually(fn -> length(modifiers(zone, guid, defense)) == 3 end)
    ids(zone, guid, defense)
  end

  # Land the Defense again in one zone callback, after `prepare`, so no sweep runs between.
  defp renew(zone, guid, defense, prepare) do
    :sys.replace_state(via(zone), fn state ->
      state = prepare.(state)
      cast_id = System.unique_integer([:positive])

      actions =
        for aura <- Map.values(state.player_info[guid].auras), aura.spell4_id == defense do
          fresh =
            aura
            |> Map.drop([:applied_at, :expires_at, :cast_key, :stacks])
            |> Map.merge(%{cast_id: cast_id, effect_unique_id: aura.effect_unique_id + 1_000_000})

          {:apply_aura, guid, fresh}
        end

      {:noreply, state} = Instance.handle_info({:spell_impact, guid, guid, actions, nil}, state)
      state
    end)
  end

  defp renewed?(zone, guid, defense, first) do
    now = ids(zone, guid, defense)
    length(now) == 3 and Enum.all?(now, &(&1 not in first))
  end

  defp crowd_control(zone, guid, cc) do
    :sys.replace_state(via(zone), fn state ->
      aura = %{
        effect_unique_id: 1_000_000,
        spell4_id: 30_436,
        caster_guid: guid,
        duration: 3_000,
        cc_state: cc
      }

      {auras, _} =
        Auras.add(state.player_info[guid].auras, aura, System.monotonic_time(:millisecond))

      put_in(state.player_info[guid].auras, auras)
    end)
  end

  defp run_out(zone, guid, pick),
    do: :sys.replace_state(via(zone), &put_expiry(&1, guid, pick))

  defp put_expiry(state, guid, pick) do
    now = System.monotonic_time(:millisecond)

    update_in(state.player_info[guid].auras, fn auras ->
      Map.new(auras, fn {id, a} -> {id, if(pick.(a), do: %{a | expires_at: now}, else: a)} end)
    end)
  end

  # The casts of `spell` the client has been shown since the last `flush_sent/0`.
  defp casts_shown(spell, count \\ 0) do
    receive do
      {:sent, @player_id, :server_spell_start, bin} ->
        shown = if SpellPacketDecode.start(bin).spell4_id == spell, do: 1, else: 0
        casts_shown(spell, count + shown)
    after
      0 -> count
    end
  end

  defp all_auras(zone, guid), do: Map.values(zone_state(zone).player_info[guid][:auras] || %{})
  defp auras(zone, guid, spell), do: Enum.filter(all_auras(zone, guid), &(&1.spell4_id == spell))
  defp modifiers(zone, guid, spell), do: Enum.filter(auras(zone, guid, spell), & &1[:modifier])
  defp ids(zone, guid, spell), do: Enum.map(auras(zone, guid, spell), & &1.effect_unique_id)

  defp absorbs(zone, guid),
    do: Enum.filter(all_auras(zone, guid), &(Auras.base_spell(&1.spell4_id) == @absorb_base))

  defp absorb_left(zone, guid) do
    PlayerResources.absorb_left(
      zone_state(zone).player_info[guid],
      System.monotonic_time(:millisecond)
    )
  end

  defp via({world, instance}), do: Instance.via_tuple(world, instance)
end
