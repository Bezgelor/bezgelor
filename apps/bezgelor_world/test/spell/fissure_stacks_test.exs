defmodule BezgelorWorld.Spell.FissureStacksTest do
  @moduledoc """
  GitHub #2588: displayed Tier 8 Fissure ("Deal an additional ... damage to a foe after landing a hit with all
  ticks", text 514918) gave no extra hit.

  Its proxy (Spell4 60111) runs three phases, 250 ms apart. Each deals a hit and puts a 500 ms Fluff stack on
  the foe (row 148311, stack group 1363, cap 3). The third also runs row 145014, the extra hit, on a foe that
  has at least 2 of those stacks from the Medic (Prerequisite 24181: type 60, 60111, 2). The phases are one
  cast, and a cast's auras on a unit were one application of one stack, so the count never passed 1.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, CastMethod}
  alias BezgelorWorld.Test.SpellPacketDecode

  @medic 0x2000_0001
  @other_medic 0x2000_0002
  @foe 0x4000_0001

  @fissure_t8 60_111
  @fissure_t7 60_110
  @stack_row 148_311
  @all_ticks 24_181
  # The Engineer's Mortar Strike: two phases, each with a 500 ms Fluff (stack cap 999) that nothing counts.
  @mortar_strike 55_509
  @mortar_strike_row 178_610

  # The rule is general, but only Fissure's proxy has both a row that asks its target for the spell's own stacks
  # and more than one execution. Any other spell this names would start stacking with its phases.
  test "no other spell of several executions asks its target for its own stacks" do
    own_stacks =
      for prerequisite <- Store.list(:prerequisites),
          i <- 0..2,
          Map.get(prerequisite, :"prerequisiteTypeId#{i}") == 60,
          do: {prerequisite.id, Map.get(prerequisite, :"objectId#{i}")},
          into: MapSet.new()

    spells =
      for {_prerequisite, spell4_id} <- own_stacks,
          {:ok, spell} <- [Store.get(:spells, spell4_id)],
          CastMethod.schedule(spell, 0).kind != :single,
          row <- Store.get_spell4_effects(spell4_id),
          MapSet.member?(own_stacks, {Map.get(row, :prerequisiteIdTargetApply), spell4_id}),
          uniq: true,
          do: spell4_id

    assert spells == [@fissure_t8]
  end

  # The tables behind the rule.
  test "the extra hit asks for two of the cast's own stacks" do
    assert [%{phaseDelay: 0}, %{phaseDelay: 250}, %{phaseDelay: 250}] =
             Store.get_spell_phases(@fissure_t8)

    assert {:ok,
            %{
              prerequisiteTypeId0: 60,
              prerequisiteComparisonId0: 4,
              objectId0: @fissure_t8,
              value0: 2
            }} =
             Store.get_prerequisite(@all_ticks)

    assert %{cap: 3, grouped: true} = Auras.rule(@fissure_t8)
  end

  test "the first rank still deals all three direct hits without a probe" do
    assert hits(41_844, [true, true, true]) == [1, 1, 1]
  end

  describe "Fissure's proxy" do
    test "Tier 8: the third tick deals the extra hit when all three land" do
      assert hits(@fissure_t8, [true, true, true]) == [1, 1, 2]
    end

    test "Tier 8: late ticks still count the ones before them" do
      assert hits(@fissure_t8, [true, true, true], late: 40) == [1, 1, 2]
    end

    test "Tier 8: no extra hit when any tick misses" do
      assert hits(@fissure_t8, [false, true, true]) == [0, 1, 1]
      assert hits(@fissure_t8, [true, false, true]) == [1, 0, 1]
      assert hits(@fissure_t8, [true, true, false]) == [1, 1, 0]
    end

    test "Tier 7 has no extra hit" do
      assert hits(@fissure_t7, [true, true, true]) == [1, 1, 1]
    end
  end

  describe "a row that a later phase of the same cast applies again" do
    test "adds a stack that lasts from the later phase, up to the cap" do
      {auras, _} = Auras.add(%{}, stack(1), 0)
      {auras, events} = Auras.add(auras, stack(2), 250)

      assert count(auras) == 2
      assert auras[2].expires_at == 750
      assert Enum.any?(events, &match?({:stacks, %{effect_unique_id: 2}, 2}, &1))

      # The first phase's copy runs out as the third phase runs; the count stays with the second's.
      {auras, _} = Auras.expire(auras, 500)
      assert count(auras) == 2

      {auras, _} = Auras.add(auras, stack(3), 500)
      assert count(auras) == 3
      {auras, _} = Auras.add(auras, stack(4), 700)
      assert count(auras) == 3
    end

    test "starts again at one stack when the earlier copy has run out, swept or not" do
      {held, _} = Auras.add(%{}, stack(1), 0)
      {swept, _} = Auras.expire(held, 500)

      for auras <- [held, swept] do
        {auras, _} = Auras.add(auras, stack(2), 500)
        assert auras[2].stacks == 1
      end
    end

    test "does not count another row of the cast" do
      {auras, _} = Auras.add(%{}, stack(1), 0)
      {auras, _} = Auras.add(auras, %{stack(2) | effect_id: 1}, 250)
      assert count(auras) == 1
    end

    test "two Medics' ticks on one foe count apart" do
      theirs = &%{stack(&1) | caster_guid: @other_medic, cast_id: 2}

      auras =
        for {aura, at} <- [{stack(1), 0}, {theirs.(2), 100}, {stack(3), 250}, {theirs.(4), 350}],
            reduce: %{} do
          auras -> auras |> Auras.add(aura, at) |> elem(0)
        end

      assert Auras.caster_stacks(auras) == %{
               {@fissure_t8, @medic} => 2,
               {@fissure_t8, @other_medic} => 2
             }
    end

    test "adds no stack for a spell that does not ask for its own" do
      strike = &%{stack(&1) | spell4_id: @mortar_strike, effect_id: @mortar_strike_row}
      assert Auras.rule(@mortar_strike).cap == 999

      {auras, _} = Auras.add(%{}, strike.(1), 0)
      {auras, events} = Auras.add(auras, strike.(2), 250)
      assert Auras.stack_counts(auras) == %{@mortar_strike => 1}
      assert [{:added, _}] = events
    end
  end

  defp stack(id),
    do: %{
      effect_unique_id: id,
      effect_id: @stack_row,
      spell4_id: @fissure_t8,
      type: 17,
      cc_state: nil,
      caster_guid: @medic,
      cast_id: 1,
      duration: 500
    }

  defp count(auras), do: Map.get(Auras.caster_stacks(auras), {@fissure_t8, @medic}, 0)

  # The damage results each phase of `spell4_id` gives the foe, which stands in the telegraph in the phases
  # `lands` says. Each phase after the first runs `late` ms after its time.
  defp hits(spell4_id, lands, opts \\ []) do
    late = Keyword.get(opts, :late, 0)
    ids = :counters.new(1, [])
    request = %{spell4_id: spell4_id, target_id: @foe, user_initiated: false}
    {caster, actions} = Caster.cast(Caster.new(), request, medic(), 0)
    {:schedule, _, cast_id} = Enum.find(actions, &match?({:schedule, _, _}, &1))

    {_caster, _actions, _auras, _now, hits} =
      Enum.reduce(lands, {caster, actions, %{}, 0, []}, fn lands?,
                                                           {caster, actions, auras, now, hits} ->
        {:schedule, delay, ^cast_id} = Enum.find(actions, &match?({:schedule, _, ^cast_id}, &1))
        now = now + delay + if(delay > 0, do: late, else: 0)
        foe = foe(auras, lands?)

        world = %{
          units_near: fn _position, _radius -> [foe] end,
          unit: fn guid -> if guid == @foe, do: foe, else: medic() end,
          random: fn low, _high -> low end,
          effect_id: fn ->
            :counters.add(ids, 1, 1)
            :counters.get(ids, 1)
          end
        }

        {caster, actions} = Caster.execute(caster, cast_id, medic(), now, world)

        auras =
          for {:apply_aura, @foe, aura} <- actions, reduce: auras do
            auras -> auras |> Auras.add(aura, now) |> elem(0)
          end

        {caster, actions, auras, now, hits ++ [landed(actions)]}
      end)

    hits
  end

  defp landed(actions) do
    for {_to, :server_spell_go, bytes} <- actions,
        %{unit_id: @foe, effects: effects} <- SpellPacketDecode.go(bytes).targets,
        %{damage: %{}} <- effects,
        reduce: 0 do
      n -> n + 1
    end
  end

  defp medic,
    do: %{
      guid: @medic,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      class: 4,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }

  defp foe(auras, lands?),
    do: %{
      guid: @foe,
      type: :creature,
      entity_type: 0,
      position: if(lands?, do: {100.0, 0.0, 97.0}, else: {100.0, 0.0, 160.0}),
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 50,
      health: 90_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      vitals: %{},
      auras: auras |> Map.values() |> Enum.map(& &1.spell4_id),
      aura_caster_stacks: Auras.caster_stacks(auras)
    }
end
