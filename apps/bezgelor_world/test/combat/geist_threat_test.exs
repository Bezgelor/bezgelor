defmodule BezgelorWorld.Combat.GeistThreatTest do
  @moduledoc """
  The displayed Tier 8 of the Esper's Geist against its text (508581): "On summon, Geist takes
  $(eff=85699.data01pct) of your current Threat". Row 85699 (ThreatTransfer, mode 1, 0.75) is the one row of
  "Esper - Pet - Geist - Enrage" (36737), which no client row casts (`Spell.DesignedLinks.pet_opener/1`).
  Displayed Tier N is Spell4 tier index N + 1.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, DesignedLinks}
  alias BezgelorWorld.Zone.{Creatures, Instance, Pets}

  @moduletag :capture_log

  @pos {1000.0, 10.0, 1000.0}
  @esper 3
  @warrior 1
  @geist_t7 55_894
  @geist_t8 55_895
  @enrage 36_737
  @threat 1_000

  setup do
    {zone, world_id} = start_zone()
    esper = enter(zone, 1, @esper, @pos)
    npc = foe(zone, world_id, ahead(@pos, 0.0, 6.0), esper)
    {:ok, zone: zone, world_id: world_id, esper: esper, npc: npc}
  end

  test "the client's rows: Enrage takes 75% from its primary target, yourself or an ally" do
    assert {:ok, %{base_spell_id: 21_743, tier_index: 9}} = Store.get(:spells, @geist_t8)
    assert {:ok, %{base_spell_id: enrage_base}} = Store.get(:spells, @enrage)
    assert {:ok, %{spell4TargetMechanicId: 4}} = Store.get_spell4_base(enrage_base)

    assert [%{effectType: 47, targetFlags: 2, dataBits00: 1, dataBits01: bits} = row] =
             Store.get_spell4_effects(@enrage)

    assert <<0.75::float-32>> == <<bits::unsigned-32>>
    assert AuraEffects.handles?(row)

    # Only this row: 98157 (99%, the one row of its kind on 42995) has the same mode, and nothing casts it.
    assert %{effectType: 47, dataBits00: 1} =
             other = Enum.find(Store.get_spell4_effects(42_995), &(&1.id == 98_157))

    refute AuraEffects.handles?(other)
    refute AuraEffects.handles?(%{row | dataBits00: 3})

    assert DesignedLinks.pet_opener(@geist_t8) == @enrage
    assert DesignedLinks.pet_opener(@geist_t7) == nil
  end

  test "Tier 8: the Geist is on the Esper's foes' lists with 75% of the threat, the Esper keeps the rest",
       ctx do
    %{zone: zone, world_id: world_id, esper: esper, npc: npc} = ctx
    ally = enter(zone, 2, @warrior, ahead(@pos, 0.0, 9.0))
    {:ok, :damaged, _} = Instance.damage_creature(zone, npc, ally, 400)
    second = foe(zone, world_id, ahead(@pos, 0.0, -6.0), esper)
    allys = foe(zone, world_id, ahead(@pos, 0.0, 16.0), ally)
    assert threat(zone, npc) == %{esper => @threat, ally => 400}

    geist = summon(zone, esper, @geist_t8)
    eventually(fn -> threat(zone, npc)[geist] end, 3_000, "the Geist took no threat")

    assert threat(zone, npc) == %{esper => 250, geist => 750, ally => 400}
    assert threat(zone, second) == %{esper => 250, geist => 750}

    assert threat(zone, allys) == %{ally => @threat},
           "a creature with no threat on the Esper is left alone"

    # It stays there over the creature's ticks, and the creature turns to it: its highest threat.
    eventually(
      fn -> target(zone, npc) == geist end,
      3_000,
      "the creature does not turn to the Geist"
    )

    Process.sleep(700)
    assert %{^geist => 750, ^ally => 400} = threat(zone, npc)
    assert target(zone, npc) == geist
    refute geist in creature(zone, npc).ai.combat_participants
  end

  test "when the Geist goes, the creature forgets it and turns back to the Esper", ctx do
    %{zone: {world, instance} = zone, esper: esper, npc: npc} = ctx
    geist = summon(zone, esper, @geist_t8)

    eventually(
      fn -> target(zone, npc) == geist end,
      3_000,
      "the creature does not turn to the Geist"
    )

    :sys.replace_state(Instance.via_tuple(world, instance), &Pets.dismiss_all(&1, esper))

    eventually(
      fn -> target(zone, npc) == esper end,
      3_000,
      "the creature does not go back to the Esper"
    )

    refute Map.has_key?(threat(zone, npc), geist)
  end

  test "a taunt that matches the highest threat matches the Geist's", ctx do
    %{zone: zone, esper: esper, npc: npc} = ctx

    warrior =
      enter_player(zone, 2,
        class: @warrior,
        position: ahead(@pos, 0.0, 10.0),
        yaw: :math.pi(),
        level: 50,
        health: 100_000_000,
        report: false
      )

    # (far more than Atomic Surge does itself)
    {:ok, :damaged, _} = Instance.damage_creature(zone, npc, esper, 40_000_000)
    geist = summon(zone, esper, @geist_t8)

    eventually(
      fn -> target(zone, npc) == geist end,
      3_000,
      "the creature does not turn to the Geist"
    )

    # Atomic Surge
    cast(zone, warrior, 18_578, npc)

    eventually(
      fn -> (threat(zone, npc)[warrior] || 0) >= 30_000_000 end,
      3_000,
      "the Warrior has #{threat(zone, npc)[warrior]}, the Geist #{threat(zone, npc)[geist]}"
    )
  end

  test "Tier 7 takes no threat", ctx do
    %{zone: zone, esper: esper, npc: npc} = ctx
    geist = summon(zone, esper, @geist_t7)
    Process.sleep(700)
    assert creature(zone, geist)
    refute Map.has_key?(threat(zone, npc), geist)
    assert threat(zone, npc)[esper] >= @threat
    assert target(zone, npc) == esper
  end

  test "the owner keeps at least 1, and a creature that does not fight is left alone", ctx do
    %{zone: zone, esper: esper, npc: npc} = ctx
    cs = zone_state(zone).zone_creatures
    pet = 77
    take = fn cs -> cs |> Creatures.take_threat(pet, esper, 0.75, 0) |> list_of(npc) end

    for {had, kept, taken} <- [{1_000, 250, 750}, {3, 1, 2}, {2, 1, 1}] do
      assert take.(with_threat(cs, npc, %{esper => had})) == %{esper => kept, pet => taken}
    end

    assert take.(with_threat(cs, npc, %{esper => 1})) == %{esper => 1}

    idle =
      cs
      |> with_threat(npc, %{esper => 1_000})
      |> Creatures.update(npc, &put_in(&1.ai.state, :idle))

    assert take.(idle) == %{esper => 1_000}
  end

  defp enter(zone, id, class, at),
    do:
      enter_player(zone, id,
        class: class,
        position: at,
        level: 50,
        health: 100_000_000,
        report: false
      )

  # A creature that fights `holder`, who has @threat on it.
  defp foe(zone, world_id, at, holder) do
    npc = spawn_creature(world_id, at, level: 50, health: 1_000_000_000)
    {:ok, :damaged, _} = Instance.damage_creature(zone, npc, holder, @threat)
    npc
  end

  defp summon(zone, esper, spell) do
    cast(zone, esper, {:spell4, spell})

    eventually(
      fn ->
        zone_state(zone).player_info[esper] |> Map.get(:pets, %{}) |> Map.keys() |> List.first()
      end,
      3_000,
      "no Geist"
    )
  end

  defp with_threat(cs, guid, list),
    do: Creatures.update(cs, guid, &put_in(&1.ai.threat_table, list))

  defp list_of(cs, guid), do: cs.creatures[guid].ai.threat_table

  defp threat(zone, guid), do: creature(zone, guid).ai.threat_table
  defp target(zone, guid), do: creature(zone, guid).ai.target_guid
end
