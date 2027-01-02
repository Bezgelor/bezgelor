defmodule BezgelorWorld.Spell.TargetAcquisitionMultiHitTest do
  @moduledoc """
  Target Acquisition from displayed Tier 4 (54801 to 54805): "Landing a Multi-Hit deals an additional $(eff=218637.input0pct)
  technology damage to the target and $(spell=83008.aoeTC) foes" (text 491671). Its Proxy rows cast 83008 on a target
  that meets Prerequisite 38992, a condition of type 271: this shot landed a Multi-Hit on it.

  Retail combat logs show 83008 once for each foe with a Multi-Hit and never without one
  (docs/design/designed-values.md, "Target Acquisition's extra damage needs a Multi-Hit").
  """
  # Not async: one test changes rows of the shared data tables.
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, Prerequisite}
  alias BezgelorWorld.Test.SpellPacketDecode

  @extra 83_008
  @damage 0x08
  @proxy 0x1A
  @landed_multi_hit 38_992
  @no_multi_hit 39_864
  # The damage of displayed Tiers 0 to 3 and 4 to 8.
  @low_tiers Enum.with_index([38_093, 54_798, 54_799, 54_800])
  @high_tiers Enum.with_index([54_801, 54_802, 54_803, 54_804, 54_805], 4)

  @player_guid 0x2000_0001
  @main 0x4000_0001
  @beside 0x4000_0002

  # Assault Power, and a Multi-Hit chance of 50 % for 30 % of the hit; `world/2` settles the rolls.
  @player %{
    guid: @player_guid,
    type: :player,
    entity_type: 20,
    position: {100.0, 0.0, 100.0},
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 166,
    level: 50,
    class: 2,
    health: 1_000,
    max_health: 1_000,
    alive?: true,
    properties: %{35 => 4_000.0, 154 => 0.5, 112 => 0.3}
  }

  defp foe(guid, z, extra \\ %{}) do
    Map.merge(
      %{
        guid: guid,
        type: :creature,
        entity_type: 0,
        position: {100.0, 0.0, z},
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 171,
        level: 50,
        health: 10_000_000,
        max_health: 10_000_000,
        alive?: true,
        properties: %{}
      },
      extra
    )
  end

  # The foe the shot is aimed at, and one 3 m beside it: in the shot's circle (6 m, 8 m at Tier 8) and in 83008's (4 m).
  defp main(extra \\ %{}), do: foe(@main, 90.0, extra)
  defp beside(z \\ 87.0), do: foe(@beside, z)

  # A world in which the hits, in the order they are rolled, Multi-Hit as `multi_hits` says; those after it do not, and
  # nothing is deflected or critical. The Multi-Hit's roll is the one that follows the hit's spread (95 to 103).
  defp world(units, multi_hits) do
    Process.put(:multi_hits, multi_hits)
    Process.put(:rolls, 0)

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 ->
          Process.put(:next, :multi_hit)
          Process.put(:rolls, Process.get(:rolls) + 1)
          100

        low, high ->
          with :multi_hit <- Process.delete(:next),
               [multi_hit? | rest] <- Process.get(:multi_hits) do
            Process.put(:multi_hits, rest)
            if multi_hit?, do: low, else: high
          else
            _ -> high
          end
      end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  # Every action of one shot at the main target, those that wait for their impact included.
  defp shoot(spell4_id, units, multi_hits, caster_unit \\ @player) do
    world = world(units, multi_hits)

    request = %{
      spell4_id: spell4_id,
      target_id: @main,
      user_initiated: false,
      target_position: {100.0, 0.0, 90.0}
    }

    {caster, actions} = Caster.cast(Caster.new(), request, caster_unit, 0)
    drain(caster, actions, caster_unit, world, 0)
  end

  defp drain(caster, actions, unit, world, now) do
    now_done = Enum.flat_map(actions, &landed/1)

    later =
      for {:schedule, delay, id} <- actions, reduce: {caster, []} do
        {caster, acc} ->
          {caster, next} = Caster.execute(caster, id, unit, now + delay, world)
          {caster, acc ++ drain(caster, next, unit, world, now + delay)}
      end

    now_done ++ elem(later, 1)
  end

  defp landed({:impact, _ms, _guid, actions, _blocked}), do: actions
  defp landed(action), do: [action]

  # The hits of a spell by unit.
  defp hits(actions, spell4_id),
    do:
      for({:damage, guid, _amount, %{spell4_id: ^spell4_id}} <- actions, do: guid)
      |> Enum.frequencies()

  # The main targets of the casts of 83008, as the client is told of them.
  defp extra_casts(actions),
    do:
      for(
        {_, :server_spell_start, bin} <- actions,
        %{spell4_id: @extra} = start <- [SpellPacketDecode.start(bin)],
        do: start.primary_target_id
      )

  # The damage results of a spell the client is sent in its ServerSpellGo: `{unit, damage, its Multi-Hits' damage}`.
  defp shown(actions, spell4_id) do
    casts =
      for {_, :server_spell_start, bin} <- actions,
          %{spell4_id: ^spell4_id} = s <- [SpellPacketDecode.start(bin)],
          do: s.server_unique_id

    for {_, :server_spell_go, bin} <- actions,
        go = SpellPacketDecode.go(bin),
        go.server_unique_id in casts,
        target <- go.targets,
        %{damage: %{} = damage, additional: multi} <- target.effects,
        do: {target.unit_id, damage.adjusted, Enum.map(multi, & &1.adjusted)}
  end

  defp replace(table, key, fun) do
    [{^key, value}] = original = :ets.lookup(table, key)
    :ets.insert(table, {key, fun.(value)})
    on_exit(fn -> :ets.insert(table, original) end)
  end

  test "the data: the condition is on the five Proxy rows of 83008 and on no other row" do
    # The fields of a row that hold a Prerequisite: its own two and, on a Proxy row, dataBits06 and 07.
    asking =
      for {_id, row} <- :ets.tab2list(:bezgelor_data_spell4_effects),
          proxy? = Map.get(row, :effectType) == @proxy,
          keys =
            [:prerequisiteIdCasterApply, :prerequisiteIdTargetApply] ++
              if(proxy?, do: [:dataBits06, :dataBits07], else: []),
          key <- keys,
          Map.get(row, key) in [@landed_multi_hit, @no_multi_hit],
          do: {row.spellId, key, row.dataBits00, row.targetFlags}

    assert Enum.sort(asking) ==
             for({id, _tier} <- @high_tiers, do: {id, :prerequisiteIdTargetApply, @extra, 6})

    # The shot's damage rows run before it, so their hits are there to read.
    for {id, _tier} <- @high_tiers,
        do:
          assert(
            [@damage, @damage, @proxy] == Enum.map(Store.get_spell4_effects(id), & &1.effectType)
          )
  end

  for {spell4_id, tier} <- @high_tiers do
    describe "Tier #{tier} (#{spell4_id})" do
      @spell4_id spell4_id

      test "no Multi-Hit: no extra damage, and the client hears of no cast" do
        actions = shoot(@spell4_id, [main()], [false])
        assert hits(actions, @spell4_id) == %{@main => 1}
        assert {hits(actions, @extra), extra_casts(actions)} == {%{}, []}
      end

      test "a Multi-Hit: the extra damage once" do
        actions = shoot(@spell4_id, [main()], [true])
        assert hits(actions, @spell4_id) == %{@main => 1}
        assert {hits(actions, @extra), extra_casts(actions)} == {%{@main => 1}, [@main]}
      end

      test "two foes: one cast for each with a Multi-Hit, which hits both" do
        both = [main(), beside()]

        results =
          for multi_hits <- [[false, false], [true, false], [false, true], [true, true]] do
            actions = shoot(@spell4_id, both, multi_hits)
            assert hits(actions, @spell4_id) == %{@main => 1, @beside => 1}
            {extra_casts(actions), hits(actions, @extra)}
          end

        assert results == [
                 {[], %{}},
                 {[@main], %{@main => 1, @beside => 1}},
                 {[@beside], %{@main => 1, @beside => 1}},
                 {[@main, @beside], %{@main => 2, @beside => 2}}
               ]
      end
    end
  end

  for {spell4_id, tier} <- @low_tiers do
    test "Tier #{tier} (#{spell4_id}) has no extra damage, Multi-Hit or not" do
      for multi_hits <- [[true, true], [false, false]] do
        actions = shoot(unquote(spell4_id), [main(), beside()], multi_hits)
        assert hits(actions, unquote(spell4_id)) == %{@main => 1, @beside => 1}
        assert {hits(actions, @extra), extra_casts(actions)} == {%{}, []}
      end
    end
  end

  test "the extra damage follows the Multi-Hit the client is shown, and each hit is rolled once" do
    for {multi_hits, extra} <- [{[true, false], [@main]}, {[false, true], [@beside]}] do
      actions = shoot(54_801, [main(), beside()], multi_hits)

      shown = shown(actions, 54_801)
      assert for({guid, _, [_ | _]} <- shown, do: guid) == extra
      assert extra_casts(actions) == extra
      # Two hits of the shot and two of 83008.
      assert Process.get(:rolls) == 4

      # The numbers are what the foes lose.
      for {guid, amount, multi} <- shown do
        assert [amount + Enum.sum(multi)] ==
                 for({:damage, ^guid, lost, %{spell4_id: 54_801}} <- actions, do: lost)
      end
    end
  end

  test "a Multi-Hit of the extra damage sets off no further one" do
    actions = shoot(54_801, [main()], [true, true])
    assert [{@main, _, [_]}] = shown(actions, @extra)
    assert {hits(actions, @extra), extra_casts(actions)} == {%{@main => 1}, [@main]}
  end

  test "a foe beyond 4 m of the one with the Multi-Hit takes none" do
    far = beside(84.9)
    actions = shoot(54_801, [main(), far], [true, false])
    assert hits(actions, 54_801) == %{@main => 1, @beside => 1}
    assert hits(actions, @extra) == %{@main => 1}
  end

  test "a deflected shot, and one at a foe immune to damage, set off none" do
    clumsy = Map.put(@player, :deflected_chance, 100.0)
    actions = shoot(54_801, [main()], [true], clumsy)
    assert {hits(actions, 54_801), extra_casts(actions)} == {%{}, []}

    actions = shoot(54_801, [main(%{effect_immunities: MapSet.new([@damage])})], [true])
    assert {hits(actions, 54_801), extra_casts(actions)} == {%{}, []}
  end

  test "a Multi-Hit an absorb takes whole still counts" do
    actions = shoot(54_801, [main(%{absorb: 1_000_000})], [true])

    assert [{:damage, @main, 0, _}] =
             for({:damage, _, _, %{spell4_id: 54_801}} = hit <- actions, do: hit)

    assert extra_casts(actions) == [@main]
  end

  # The area's row lands on a primary target whose own row does not apply (`Spell.Caster` `takes_own_row/4`), and the
  # Proxy row takes it as the primary target.
  test "a Multi-Hit of the area's row on the main target counts" do
    # Prerequisite 1050: a player.
    replace(
      :bezgelor_data_spell4_effects,
      130_377,
      &Map.put(&1, :prerequisiteIdTargetApply, 1_050)
    )

    actions = shoot(54_801, [main()], [true])
    assert {hits(actions, 54_801), extra_casts(actions)} == {%{@main => 1}, [@main]}
  end

  # Zap (41438) lands with its animation, and a Stalker's result on a creature waits for that moment. The roll
  # is made at launch, and the row after it reads that roll.
  test "a hit still on its way has its Multi-Hit already" do
    victim = main(%{personal_damage_modifiers: []})
    stalker = Map.put(@player, :class, 5)
    {:ok, zap} = Store.get(:spells, 41_438)
    [{_, damage}] = :ets.lookup(:bezgelor_data_spell4_effects, 125_182)
    [{_, proxy}] = :ets.lookup(:bezgelor_data_spell4_effects, 201_918)

    for {multi_hit?, casts} <- [{true, 1}, {false, 0}] do
      world = world([victim], [multi_hit?])
      start = {[%{flags: 4, unit: victim, effects: []}], [], []}

      {_, actions, proxies} =
        Enum.reduce(
          [damage, proxy],
          start,
          &Caster.run_effect(&1, zap, stalker, &2, world, %{announce_cast_id: 1})
        )

      assert [{:resolve_hit, @main, %{roll: roll}}] = Enum.flat_map(actions, &landed/1)
      assert is_map_key(roll, :multi_hit) == multi_hit?
      assert length(proxies) == casts
    end
  end

  describe "the condition (type 271)" do
    test "Equal asks for a Multi-Hit, NotEqual for none, and a check with no hit behind it finds none" do
      hit = Map.put(main(), :multi_hit_landed?, true)
      assert Prerequisite.met?(@landed_multi_hit, hit, @player)
      refute Prerequisite.met?(@landed_multi_hit, main(), @player)
      refute Prerequisite.met?(@no_multi_hit, hit, @player)
      assert Prerequisite.met?(@no_multi_hit, main(), @player)
    end

    test "a condition the server has no rule for still stops nothing" do
      # Type 27, a trigger volume: any prerequisite of that type alone.
      {unknown, _} =
        :ets.tab2list(:bezgelor_data_prerequisites)
        |> Enum.find(fn {id, row} ->
          row[:prerequisiteTypeId0] == 27 and not Prerequisite.handled?(id)
        end)

      replace(
        :bezgelor_data_spell4_effects,
        201_918,
        &Map.put(&1, :prerequisiteIdTargetApply, unknown)
      )

      assert extra_casts(shoot(54_801, [main()], [false])) == [@main]
    end
  end
end
