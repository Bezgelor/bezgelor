defmodule BezgelorWorld.Combat.ThresherCostTest do
  @moduledoc """
  Thresher's Tier 4 in a real zone instance (GitHub #2911, #990). Text 491714: "Applies a buff that decreases
  Thresher's Volatility cost by `$(spell=70549.lasData00pct)` for `$(eff=179296.durationMS)`s".

  The buff is "Engineer - Thresher - T4 Cost Mod" (Spell4 70549), one ModifySpell row (179296) on its caster for
  5 s: Spell4Modification 433 halves the first innate cost of spell group 495, Thresher's ranks. No client row
  casts 70549 (`Spell.DesignedLinks.on_finish/1`). A Spell4's tier index is one more than the displayed tier: 5 is
  Tier 4, 9 is Tier 8.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorDb.ActionSets
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.{DesignedLinks, Vital}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @id 88_549
  @pos {1000.0, 10.0, 1000.0}
  @engineer 2
  @volatility 6

  @thresher 34_347
  @mortar 25_739
  @buff 70_549
  @buff_row 179_296

  setup do
    {zone, world_id} = start_zone()
    foe = spawn_creature(world_id, ahead(@pos, 0.0, 5.0), health: 50_000_000, level: 50)
    on_exit(fn -> Persistence.reset(@id) end)
    {:ok, zone: zone, foe: foe}
  end

  test "the client's rows: 5 s on the caster, half the first innate cost of Thresher's group" do
    assert [%{id: @buff_row} = row] = Store.get_spell4_effects(@buff)
    assert {row.effectType, row.targetFlags, row.durationTime} == {55, 1, 5_000}
    assert {Map.get(row, :dataBits00, 0), row.dataBits01} == {0, 495}

    assert [modification] = Store.get_spell4_modifications(@buff_row)
    assert %{modificationParameterEnum: 8, modificationTypeEnum: 1, data00: 0.5} = modification

    for tier <- 1..9, do: assert(495 in Store.get_spell4_groups(rank(@thresher, tier).id))
  end

  for {name, tier} <- [{"Tier 4", 5}, {"Tier 8", 9}] do
    test "#{name}: the first Thresher costs 50, and those within 5 s of the last cost 25", ctx do
      ctx = engineer(ctx, unquote(tier))
      assert_in_delta thresher(ctx, 1), 50, 3
      eventually(fn -> buffs(ctx) == 1 end, 2_000, "Thresher gave no cost buff")
      assert_in_delta thresher(ctx, 2), 25, 3
      assert_in_delta thresher(ctx, 3), 25, 3
      assert buffs(ctx) == 1
    end
  end

  test "the buff runs out after 5 s, and Thresher costs 50 again", ctx do
    ctx = engineer(ctx, 5)
    thresher(ctx, 1)
    pressed = System.monotonic_time(:millisecond)
    eventually(fn -> buffs(ctx) == 1 end, 2_000, "Thresher gave no cost buff")
    eventually(fn -> buffs(ctx) == 0 end, 8_000, "the cost buff never ran out")
    assert_in_delta System.monotonic_time(:millisecond) - pressed, 5_000, 700
    assert_in_delta thresher(ctx, 2), 50, 3
  end

  test "a Thresher that hits nothing gives the buff too", ctx do
    # 35 m short of the foe; Thresher reaches 15 m.
    ctx = engineer(ctx, 5, ahead(@pos, 0.0, -30.0))
    assert_in_delta thresher(ctx, 1), 50, 3
    eventually(fn -> buffs(ctx) == 1 end, 2_000, "Thresher gave no cost buff")
    assert creature(ctx.zone, ctx.foe).entity.health == 50_000_000
  end

  test "Tier 3 gives no buff, and every Thresher costs 50", ctx do
    ctx = engineer(ctx, 4)
    assert_in_delta thresher(ctx, 1), 50, 3
    Process.sleep(200)
    assert buffs(ctx) == 0
    assert_in_delta thresher(ctx, 2), 50, 3
  end

  test "the modifier halves Thresher's cost at every rank and leaves Mortar Strike's" do
    for tier <- 1..9 do
      assert cost(rank(@thresher, tier), []) == 50
      assert cost(rank(@thresher, tier), [{@buff_row, 1}]) == 25, "tier index #{tier}"
      mortar = rank(@mortar, tier)
      assert cost(mortar, []) > 0
      assert cost(mortar, [{@buff_row, 1}]) == cost(mortar, [])
    end
  end

  test "the buff is linked from Tier 4 up, to Thresher alone" do
    for tier <- 1..9 do
      expected = if tier >= 5, do: [@buff], else: []
      assert DesignedLinks.on_finish(rank(@thresher, tier)) == expected, "tier index #{tier}"
      refute @buff in DesignedLinks.reachable(rank(@mortar, tier))
    end

    # Its damage spells and the buff itself are not Thresher's press.
    for id <- [52_230, 54_869, 54_873, @buff] do
      {:ok, spell4} = Store.get(:spells, id)
      assert DesignedLinks.on_finish(spell4) == []
    end
  end

  # -- the player ------------------------------------------------------------------------------

  defp engineer(ctx, tier, pos \\ @pos) do
    set = %{ActionSets.empty_set() | slots: %{0 => @thresher}, tiers: %{@thresher => tier}}
    :ok = Persistence.save(@id, %{ActionSets.new_state() | sets: %{0 => set, 1 => set}})

    player =
      enter_player(ctx.zone, @id, class: @engineer, level: 50, position: pos, health: 1_000_000)

    ctx = Map.put(ctx, :player, player)
    loaded = eventually(fn -> info(ctx)[:spec] end).sets[0]
    assert loaded.tiers[@thresher] == tier
    ctx
  end

  # The Volatility one Thresher takes from 90, once the global cooldown is over.
  defp thresher(ctx, n) do
    eventually(
      fn ->
        now = System.monotonic_time(:millisecond)
        Enum.all?(Map.values(info(ctx).caster.global_cooldowns), &(&1 <= now))
      end,
      5_000,
      "the global cooldown never ended"
    )

    {world_id, instance} = ctx.zone

    :sys.replace_state(
      Instance.via_tuple(world_id, instance),
      &put_in(&1.player_info[ctx.player].vitals[@volatility], 90.0)
    )

    cast(ctx.zone, ctx.player, @thresher, ctx.foe, n)

    left =
      eventually(
        fn ->
          left = info(ctx).vitals[@volatility]
          if left < 80, do: left
        end,
        2_000,
        "Thresher #{n} did not go off"
      )

    90 - left
  end

  defp buffs(ctx) do
    auras = Map.values(Map.get(info(ctx), :auras) || %{})
    Enum.count(auras, &(&1.spell4_id == @buff))
  end

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]

  defp rank(base, tier) do
    {:ok, spell4} = Store.get_spell4_for_tier(base, tier)
    spell4
  end

  defp cost(spell4, mods) do
    unit = %{class: @engineer, properties: %{}, auras: [], vitals: %{}, spell_mods: mods}
    [%{vital: @volatility, amount: amount}] = Vital.costs(spell4, unit)
    amount
  end
end
