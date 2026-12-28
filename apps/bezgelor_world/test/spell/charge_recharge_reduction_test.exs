defmodule BezgelorWorld.Spell.ChargeRechargeReductionTest do
  @moduledoc """
  CooldownReductionModifier (UnitProperty2 136) shortens an ability charge's recharge, as it does the
  client's recharge bar.

  The client (WildStar64.exe 1.7.8.16042) multiplies abilityRechargeTime by the player's float at
  +0xa04 whenever it starts that bar: on ServerSpellAbilityCharges (0x1405a6e32) and for each further
  charge (0x1405a7160). `Unit:GetCooldownReductionModifier` (0x14064f4d0) reads the same float. The
  bar gives no charge itself, so a server that ignores the property leaves a full bar and no charge.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorDb.ActionSets
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.Instance

  @character_id 77_391
  @position {1000.0, 10.0, 1000.0}
  @stalker 5
  @property 136

  @punish 32_336
  @concussive_kicks 23_984
  # Concussive Kicks has charges at its last tier only (tier index 9, T8 in game).
  @abilities [{@punish, 1}, {@concussive_kicks, 9}]

  # The Stalker's Cooldown Reduction AMPs and their augment spells: -0.05 each on a default of 1.0.
  @amps [946, 947, 948]
  @amp_spells [57_379, 57_380, 57_381]
  @three_ranks 0.85

  # Warrior, Engineer, Esper, Medic, Stalker, Spellslinger.
  @classes [1, 2, 3, 4, 5, 7]

  # The zone puts the AMPs' augment spells on an entering player only with this set.
  setup do
    previous = Application.get_env(:bezgelor_world, :innate_passives, false)
    Application.put_env(:bezgelor_world, :innate_passives, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :innate_passives, previous) end)
  end

  describe "the recharge a cast starts" do
    test "is the table's without cooldown reduction" do
      for {base, tier} <- @abilities do
        assert started_recharge(base, tier, %{}) == table_ms(base, tier)
        assert started_recharge(base, tier, %{@property => 1.0}) == table_ms(base, tier)
      end
    end

    test "is shortened by cooldown reduction" do
      for {base, tier} <- @abilities do
        assert started_recharge(base, tier, %{@property => @three_ranks}) ==
                 round(table_ms(base, tier) * @three_ranks)
      end
    end

    test "is shortened for every class ability with charges, at each tier that has them" do
      for class <- @classes do
        abilities = charge_abilities(class)
        assert abilities != [], "class #{class} has no ability with charges"

        for {base, tier} <- abilities do
          assert {base, tier, started_recharge(base, tier, %{@property => @three_ranks}, class)} ==
                   {base, tier, round(table_ms(base, tier) * @three_ranks)}
        end
      end
    end

    test "never goes under a second, whatever the property" do
      assert started_recharge(@punish, 1, %{@property => 0.0}) == 1_000
    end
  end

  test "two quick Concussive Kicks come back together, one shortened recharge after the first" do
    interval = round(table_ms(@concussive_kicks, 9) * @three_ranks)
    unit = stalker(%{@property => @three_ranks})
    request = %{spell4_base_id: @concussive_kicks, tier: 9}
    tiers = %{@concussive_kicks => 9}
    {:ok, spell4} = Store.get_spell4_for_tier(@concussive_kicks, 9)

    {caster, _} = Caster.cast(Caster.new(), request, unit, 0)
    {caster, _} = Caster.cast(caster, request, unit, 1_000)
    assert Caster.charges_left(caster, spell4) == 0
    assert caster.charges[@concussive_kicks].due_at == interval

    {early, []} = Caster.recharge(caster, @concussive_kicks, interval - 1, tiers, unit)
    assert Caster.charges_left(early, spell4) == 0

    {both, actions} = Caster.recharge(caster, @concussive_kicks, interval, tiers, unit)
    assert Caster.charges_left(both, spell4) == spell4.ability_charge_count
    refute List.keymember?(actions, :schedule_recharge, 0)
  end

  test "recharges that end during a map change keep the reduction they started with" do
    interval = round(table_ms(@punish, 1) * @three_ranks)
    unit = stalker(%{@property => @three_ranks})
    {caster, _} = Caster.cast(Caster.new(), %{spell4_base_id: @punish, tier: 1}, unit, 0)
    {caster, _} = Caster.cast(caster, %{spell4_base_id: @punish, tier: 1}, unit, 2_000)
    assert left(caster) == 0

    # The player's AMPs are not back on it yet when its charges are restored.
    tiers = %{@punish => 1}
    {one, actions} = Caster.resume_charges(Caster.new(), caster.charges, tiers, interval)
    assert left(one) == 1
    assert [{:schedule_recharge, ^interval, @punish, _}] = actions

    {both, []} = Caster.resume_charges(Caster.new(), caster.charges, tiers, 2 * interval)
    assert left(both) == 2
  end

  test "with the three AMPs in the zone, the first and the next recharge are shortened" do
    {zone, guid} = enter_with(@amps)

    eventually(fn ->
      worn = for {_, aura} <- player_info(zone, guid)[:auras] || %{}, do: aura.spell4_id
      @amp_spells -- worn == []
    end)

    assert_recharges(zone, guid, round(table_ms(@punish, 1) * @three_ranks))
  end

  test "without the AMPs in the zone, both recharges are the table's" do
    {zone, guid} = enter_with([])
    assert_recharges(zone, guid, table_ms(@punish, 1))
  end

  # Spend both charges, then let the running recharge end: the one after it starts.
  defp assert_recharges(zone, guid, interval) do
    before = now()
    cast(zone, guid, @punish)
    first = eventually(fn -> pool(zone, guid) end)
    assert first.due_at in (before + interval)..(now() + interval)

    :sys.replace_state(via(zone), fn state ->
      update_in(state.player_info[guid].caster.charges[@punish], &%{&1 | spent: 2, due_at: now()})
    end)

    before = now()
    visit = player_info(zone, guid).monitor

    send(
      GenServer.whereis(via(zone)),
      {:spell_recharge, guid, @punish, visit, first.recharge_ref}
    )

    next = pool(zone, guid)
    assert next.spent == 1
    assert next.due_at in (before + interval)..(now() + interval)
  end

  defp enter_with(amps) do
    {zone, _} = start_zone()
    set = %{ActionSets.empty_set() | slots: %{0 => @punish}, tiers: %{@punish => 1}, amps: amps}
    :ok = Persistence.save(@character_id, %{ActionSets.new_state() | sets: %{0 => set}})
    on_exit(fn -> Persistence.reset(@character_id) end)
    {zone, enter_player(zone, @character_id, class: @stalker, level: 50, position: @position)}
  end

  defp started_recharge(base, tier, properties, class \\ @stalker) do
    request = %{spell4_base_id: base, tier: tier}
    unit = %{stalker(properties) | class: class}
    {_caster, actions} = Caster.cast(Caster.new(), request, unit, 0)

    assert {:schedule_recharge, delay, ^base, _ref} =
             List.keyfind(actions, :schedule_recharge, 0),
           "ability #{base} at tier #{tier} started no recharge: #{inspect(actions, limit: 8)}"

    delay
  end

  # The abilities a class learns (SpellLevel) and their tiers that have charges (Spell4).
  defp charge_abilities(class) do
    for %{spell4Id: id} <- Store.get_class_spell_levels(class),
        {:ok, %{base_spell_id: base}} <- [Store.get(:spells, id)],
        tier <- 1..9,
        {:ok, spell4} <- [Store.get_spell4_for_tier(base, tier)],
        spell4.tier_index == tier and spell4.ability_charge_count > 0,
        uniq: true,
        do: {base, tier}
  end

  defp stalker(properties) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      class: @stalker,
      level: 50,
      faction: 167,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100,
      alive?: true,
      # Every class resource, so that no ability is refused for its cost.
      vitals: Map.new(1..20, &{&1, 1_000.0}),
      properties: properties
    }
  end

  defp table_ms(base, tier) do
    {:ok, spell4} = Store.get_spell4_for_tier(base, tier)
    spell4.ability_recharge_time
  end

  defp left(caster) do
    {:ok, spell4} = Store.get_spell4_for_tier(@punish, 1)
    Caster.charges_left(caster, spell4)
  end

  defp pool(zone, guid), do: player_info(zone, guid).caster.charges[@punish]
  defp player_info(zone, guid), do: zone_state(zone).player_info[guid]
  defp via({world, instance}), do: Instance.via_tuple(world, instance)
  defp now, do: System.monotonic_time(:millisecond)
end
