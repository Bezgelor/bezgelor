defmodule BezgelorWorld.Spell.BolsterAbsorbStackingTest do
  @moduledoc """
  Tier 8 Bolster's absorb (Spell4 87531, tooltip 507879: "Grants ... absorb each tick. Stacks up to
  25 times") and Tier 8 Warden's (56072, tooltip 507952: "Grants ... absorb per tick. Stacks up to
  5 times"): each tick adds to the pool. Other absorbs keep the larger of remainder and new grant.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, PlayerProperties}
  alias BezgelorWorld.Zone.{PlayerAuras, PlayerResources}

  @guid 0x2000_0001
  @bolster_absorb 87_531
  @warden_absorb 56_072
  # An absorb of a stack group with a cap above 1 (125, cap 999) whose text promises no adding.
  @old_shield 11_640

  test "the client rows: one absorb, granted every second for 3 s, in a group of 25 stacks" do
    assert [%{effectType: 29, durationTime: 3_000}] = Store.get_spell4_effects(@bolster_absorb)

    assert %{dataBits01: @bolster_absorb, tickTime: 1_000} =
             Enum.find(Store.get_spell4_effects(52_142), &(&1.id == 229_005))

    assert %{cap: 25} = Auras.rule(@bolster_absorb)
    assert %{cap: 5} = Auras.rule(@warden_absorb)
    assert %{cap: 999} = Auras.rule(@old_shield)
  end

  for {name, spell} <- [{"Bolster", @bolster_absorb}, {"Warden", @warden_absorb}] do
    test "#{name}: each tick adds its absorb, and the whole pool lasts as long as the newest" do
      info = info() |> grant(unquote(spell), 1, 100, 0) |> grant(unquote(spell), 2, 120, 1_000)
      assert PlayerResources.absorb_left(info, 1_000) == 220

      info = grant(info, unquote(spell), 3, 90, 2_000)
      assert PlayerResources.absorb_left(info, 2_000) == 310
      assert PlayerResources.absorb_pools(info, 2_000) == [310]
      assert [%{effect_unique_id: 3, stacks: 3}] = Map.values(info.auras)

      assert PlayerResources.absorb_left(info, 4_999) == 310
      assert PlayerResources.absorb_left(info, 5_000) == 0
      {expired, _, _} = PlayerAuras.expire(info, @guid, 5_000)
      assert expired.auras == %{} and expired.absorbs == %{}
    end

    test "#{name}: a full stack grows no further, refills what a hit took, and is still renewed" do
      cap = Auras.rule(unquote(spell)).cap
      full = Enum.reduce(1..cap, info(), &grant(&2, unquote(spell), &1, 100, &1))
      assert PlayerResources.absorb_left(full, cap) == cap * 100

      over = grant(full, unquote(spell), cap + 1, 100, 1_000)
      assert PlayerResources.absorb_left(over, 1_000) == cap * 100
      assert PlayerResources.absorb_left(over, 3_999) == cap * 100
      assert [%{stacks: ^cap}] = Map.values(over.auras)

      hit = PlayerResources.consume_absorb(over, 250, 1_100)
      refilled = grant(hit, unquote(spell), cap + 2, 100, 1_200)
      assert PlayerResources.absorb_left(refilled, 1_200) == cap * 100 - 150

      # A weaker grant takes nothing away from what stronger ones left.
      weak = grant(full, unquote(spell), cap + 1, 10, 1_000)
      assert PlayerResources.absorb_left(weak, 1_000) == cap * 100
    end
  end

  test "a hit's damage is not given back by the next tick" do
    info = info() |> grant(@bolster_absorb, 1, 100, 0) |> grant(@bolster_absorb, 2, 100, 1_000)
    info = PlayerResources.consume_absorb(info, 150, 1_500)
    info = grant(info, @bolster_absorb, 3, 100, 2_000)
    assert PlayerResources.absorb_left(info, 2_000) == 150
  end

  test "a broken or run-out absorb leaves nothing to add to" do
    two = info() |> grant(@bolster_absorb, 1, 100, 0) |> grant(@bolster_absorb, 2, 100, 1_000)

    broken = PlayerResources.consume_absorb(two, 200, 1_500)
    {broken, _, _} = PlayerAuras.remove(broken, @guid, {:effect_unique_id, 2}, :consumed)
    broken = grant(broken, @bolster_absorb, 3, 100, 2_000)
    assert PlayerResources.absorb_left(broken, 2_000) == 100
    assert [%{stacks: 1}] = Map.values(broken.auras)

    # Run out at 4,000, granted again before the zone's sweep.
    late = grant(two, @bolster_absorb, 3, 100, 4_000)
    assert PlayerResources.absorb_left(late, 4_000) == 100
  end

  test "two Espers' absorbs on one player do not add to each other" do
    info =
      info()
      |> grant(@bolster_absorb, 1, 100, 0)
      |> grant(@bolster_absorb, 2, 100, 100)
      |> grant(@bolster_absorb, 3, 150, 200, @guid + 1)

    assert PlayerResources.absorb_pools(info, 200) == [200, 150]
  end

  test "an absorb whose text promises no adding still keeps the larger amount" do
    for spell <- [@old_shield, 32_823] do
      info =
        info()
        |> grant(spell, 1, 100, 0)
        |> grant(spell, 2, 120, 1_000)
        |> grant(spell, 3, 90, 2_000)

      assert PlayerResources.absorb_left(info, 2_000) == 120, "spell #{spell}"
    end
  end

  defp info,
    do: %{
      auras: %{},
      vitals: %{},
      properties: PlayerProperties.base(3, 50),
      character: %{class: 3}
    }

  defp grant(info, spell, id, amount, now, caster \\ @guid) do
    aura = %{
      effect_unique_id: id,
      effect_id: 1,
      spell4_id: spell,
      type: 29,
      cc_state: nil,
      caster_guid: caster,
      cast_id: id,
      duration: 3_000,
      absorb: amount
    }

    {info, _, _} = PlayerAuras.apply(info, @guid, aura, now)
    info
  end
end

defmodule BezgelorWorld.Spell.BolsterAbsorbZoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.PlayerResources

  # Spell4 of Bolster at Tier 4 and Tier 8.
  @tier_four 52_138
  @tier_eight 52_142

  test "Tier 8 Bolster's absorb grows with every tick; Tier 4 grants none" do
    {zone, _} = start_zone()

    [plain, upgraded] =
      for {id, spell} <- [{1, @tier_four}, {2, @tier_eight}], do: bolstered(zone, id, spell)

    zone |> watch(upgraded, 87_531, 3, []) |> assert_adds()

    assert Enum.any?(
             Map.values(zone_state(zone).player_info[plain].auras),
             &(&1.spell4_id == @tier_four)
           )

    assert absorb(zone, plain) == 0
  end

  test "Tier 8 Warden's absorb grows with every tick" do
    {zone, _} = start_zone()
    {:ok, warden} = BezgelorData.Store.get_spell4_for_tier(19_379, 9)
    # The Warden appears at an ally in front, and its circle reaches the Esper too.
    enter_player(zone, 2, level: 50, position: ahead({1000.0, 10.0, 1000.0}, 0.0, 5.0))
    guid = bolstered(zone, 1, warden.id)
    zone |> watch(guid, 56_072, 3, []) |> assert_adds()
  end

  # One tick's amount varies by a few percent.
  defp assert_adds([first | _] = pools) do
    assert first > 0

    for {[before, later], n} <- pools |> Enum.chunk_every(2, 1, :discard) |> Enum.with_index(2) do
      assert_in_delta later - before,
                      first,
                      first * 0.15,
                      "tick #{n} did not add to the pool: #{inspect(pools, charlists: :as_lists)}"
    end
  end

  defp bolstered(zone, id, spell) do
    guid = enter_player(zone, id, class: 3, level: 50)
    cast(zone, guid, {:spell4, spell}, guid)
    guid
  end

  # The pool after each of the first `n` ticks (the absorb aura's stack count tells them apart).
  defp watch(_zone, _guid, _absorb, 0, seen), do: Enum.reverse(seen)

  defp watch(zone, guid, absorb, n, seen) do
    want = length(seen) + 1

    pool =
      eventually(
        fn ->
          info = zone_state(zone).player_info[guid]

          stacks =
            for {_, %{spell4_id: ^absorb, stacks: stacks}} <- info[:auras] || %{}, do: stacks

          if stacks == [want],
            do: PlayerResources.absorb_left(info, System.monotonic_time(:millisecond))
        end,
        3_000,
        "absorb #{absorb} never reached #{want} stacks; pools so far: #{inspect(Enum.reverse(seen))}"
      )

    watch(zone, guid, absorb, n - 1, [pool | seen])
  end

  defp absorb(zone, guid),
    do:
      PlayerResources.absorb_left(
        zone_state(zone).player_info[guid],
        System.monotonic_time(:millisecond)
      )
end
