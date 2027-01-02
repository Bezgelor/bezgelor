defmodule BezgelorWorld.Spell.SummonsTest do
  @moduledoc """
  SummonCreature (0x15, `BezgelorWorld.Spell.Summons`, `BezgelorWorld.Zone.Summons`) with the real
  rows: what each puts where, for how long, and the creatures' life in a zone's state.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Spell.Summons
  alias BezgelorWorld.Zone.Creatures
  alias BezgelorWorld.Zone.Summons, as: ZoneSummons

  # Fear Fetish Mojo (quest 6667) and the Shadow Master's "Summon Minions In Combat".
  @fear_fetish_mojo 34_610
  @fetish 31_530
  @shadow_master 2230

  defp rows(spell4_id),
    do: for(e <- Store.get_spell4_effects(spell4_id), e.effectType == Summons.type(), do: e)

  test "Fear Fetish Mojo's row puts one Moodie Fear Fetish where the primary target is, for 10 s" do
    [row] = rows(@fear_fetish_mojo)
    caster = %{guid: 7, position: {100.0, 0.0, 100.0}, rotation: {1.0, 0.0, 0.0}}
    field = %{guid: 8, position: {112.0, 0.0, 100.0}}

    targets = [%{unit: caster, flags: 1}, %{unit: field, flags: 2}]

    assert [{:summon_creature, 7, summon}] =
             Summons.actions(row, targets, caster, %{id: @fear_fetish_mojo})

    assert %{
             creature_id: @fetish,
             count: 1,
             position: {112.0, 0.0, 100.0},
             yaw: 1.0,
             min_distance: 0.0,
             max_distance: 0.0,
             duration_ms: 10_000,
             source_spell4_id: @fear_fetish_mojo
           } = summon

    assert Summons.positions(summon) == [{112.0, 0.0, 100.0}]
  end

  test "the Shadow Master's minions: 10-12 m round the caster, each row in its own direction" do
    rows = rows(@shadow_master)
    assert length(rows) == 5

    assert Enum.map(rows, &(Map.get(&1, :dataBits05) || 0)) |> Enum.sort() == [
             0,
             72,
             144,
             216,
             288
           ]

    caster = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}}

    for row <- rows do
      [{:summon_creature, 7, summon}] =
        Summons.actions(row, [%{unit: caster, flags: 1}], caster, %{id: @shadow_master})

      assert {summon.min_distance, summon.max_distance, summon.duration_ms} ==
               {10.0, 12.0, 70_000}

      [{x, _, z}] = Summons.positions(summon, fn -> 0.5 end)
      assert_in_delta :math.sqrt(x * x + z * z), 11.0, 1.0e-9

      # Forward is (-sin yaw, -cos yaw): angle 0 is straight ahead of the caster.
      if (Map.get(row, :dataBits05) || 0) == 0,
        do: assert({Float.round(x, 6), Float.round(z, 6)} == {0.0, -11.0})
    end
  end

  test "Divide and Conquer's Spawnlings come out of its three telegraphs: ahead of the caster and to either side" do
    caster = %{guid: 7, position: {100.0, 5.0, 100.0}, rotation: {0.0, 0.0, 0.0}}

    spots = fn caster ->
      for row <- rows(57_345), [{:summon_creature, 7, summon}] = Summons.actions(row, [%{unit: caster, flags: 1}], caster, %{id: 57_345}) do
        [{x, y, z}] = Summons.positions(summon)
        {Float.round(x, 3), y, Float.round(z, 3)}
      end
    end

    assert Enum.sort(spots.(caster)) == [{94.0, 5.0, 100.0}, {100.0, 5.0, 94.0}, {106.0, 5.0, 100.0}]

    # Turned a quarter round, the three turn with it.
    turned = spots.(%{caster | rotation: {:math.pi() / 2, 0.0, 0.0}})
    assert Enum.sort(turned) == [{94.0, 5.0, 100.0}, {100.0, 5.0, 94.0}, {100.0, 5.0, 106.0}]
  end

  test "a telegraph that lies at the target has its creature there" do
    # Static Shock: the row lands on the caster (targetFlags 1), its telegraph 12 m past the target (targetTypeFlags 2).
    [row] = rows(61_330)
    caster = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}}
    targets = [%{unit: caster, flags: 1}]

    assert [{:summon_creature, 7, %{position: {x, _, z}}}] =
             Summons.actions(row, targets, caster, %{id: 61_330}, {0.0, 0.0, -20.0})

    assert {Float.round(x, 3), Float.round(z, 3)} == {0.0, -32.0}

    # A cast at nobody has it from the caster.
    assert [{:summon_creature, 7, %{position: {_, _, near}}}] = Summons.actions(row, targets, caster, %{id: 61_330})
    assert Float.round(near, 3) == -12.0
  end

  test "a row whose dataBits06 is no telegraph of its own spell stays where it lands" do
    at = {10.0, 0.0, 10.0}
    caster = %{guid: 7, position: at, rotation: {1.0, 0.0, 0.0}}

    # Every row of the client's data with a value there, by whether that telegraph is one of its own spell's.
    named = for e <- Store.list(:spell4_effects), Map.get(e, :effectType) == Summons.type(), (Map.get(e, :dataBits06) || 0) > 0, do: e
    own = fn e -> Enum.any?(Store.get_spell4_telegraphs(e.spellId), &(&1.id == e.dataBits06)) end
    {telegraphs, others} = Enum.split_with(named, own)
    assert {length(telegraphs), length(Enum.uniq_by(telegraphs, & &1.spellId))} == {70, 30}
    assert {length(others), length(Enum.uniq_by(others, & &1.spellId))} == {22, 15}

    for e <- others, do: assert(Summons.summon(e, %{position: at}, caster, %{id: e.spellId}).position == at, "#{e.id}")
  end

  test "a row with no duration lasts the designed time; count and swapped distances are read" do
    s =
      Summons.summon(
        %{dataBits00: 5, dataBits02: 3, dataBits03: 4, dataBits04: 2},
        %{position: {0, 0, 0}},
        %{},
        %{id: 1}
      )

    assert {s.count, s.min_distance, s.max_distance, s.duration_ms} ==
             {3, 2.0, 4.0, Summons.undated_ms()}

    assert length(Summons.positions(s)) == 3
  end

  test "a row aimed at units it doesn't take, or naming no creature, puts nothing" do
    caster = %{guid: 7, position: {0.0, 0.0, 0.0}}

    assert Summons.actions(
             %{targetFlags: 2, dataBits00: 5},
             [%{unit: caster, flags: 1}],
             caster,
             %{id: 1}
           ) == []

    assert Summons.actions(%{targetFlags: 1}, [%{unit: caster, flags: 1}], caster, %{id: 1}) == []
  end

  test "in a zone's state: put on the summoner's faction and level, passive, gone at its time and with its summoner" do
    [row] = rows(@fear_fetish_mojo)

    summon =
      Summons.summon(row, %{position: {112.0, 0.0, 100.0}}, %{rotation: {0.0, 0.0, 0.0}}, %{
        id: @fear_fetish_mojo
      })

    state = %{zone_creatures: Creatures.new(1), summons: %{}}

    {state, [guid]} =
      ZoneSummons.summon(state, 7, summon, now: 0, faction: 167, level: 8, passive: true)

    c = state.zone_creatures.creatures[guid]
    assert %{creature_id: @fetish, summon: 7, faction1: 167} = c.spawn_def
    assert c.entity.position == {112.0, 0.0, 100.0}
    assert c.script_flags.passive

    assert ZoneSummons.tick(state, 9_999).summons |> Map.has_key?(guid)
    gone = ZoneSummons.tick(state, 10_000)
    assert gone.summons == %{}
    refute Map.has_key?(gone.zone_creatures.creatures, guid)

    assert ZoneSummons.left(state, 7).summons == %{}
    assert ZoneSummons.left(state, 8).summons |> Map.has_key?(guid)
  end

  # Report 3577: another player could not use a Settler's Campfire. It stood on the Settler's side, and the other
  # side's client shows such a unit as hostile, with no use of it.
  test "an object players use keeps its own faction: neither side sees it as hostile, whoever put it" do
    # (the Settler's Campfire's three tiers, a Soldier's rations, a Scientist's elixir, a boom-box)
    for creature_id <- [28_142, 28_161, 28_162, 53_915, 54_088, 70_317], side <- [166, 167] do
      assert ZoneSummons.shared_object?(creature_id)

      summon =
        Summons.summon(
          %{dataBits00: creature_id, durationTime: 3_600_000},
          %{position: {0.0, 0.0, 0.0}},
          %{},
          %{id: 1}
        )

      state = %{zone_creatures: Creatures.new(1), summons: %{}}

      {state, [guid]} =
        ZoneSummons.summon(state, 7, summon, now: 0, faction: side, level: 31, passive: true)

      {faction, faction2} =
        ServerEntityCreate.creature_factions(state.zone_creatures.creatures[guid])

      {:ok, %{factionId: own}} = Store.get_creature_full(creature_id)
      assert {faction, faction2} == {own, own}

      for viewer <- [166, 167],
          do:
            refute(
              Faction.client_disposition(viewer, faction) == :hostile,
              "#{creature_id} of #{side} for #{viewer}"
            )
    end
  end

  # The portal to Deradune (53894, "Player" 165) asks only for "not in combat" (prerequisite 390), nothing about a
  # side; the one to Algoroc (53883) has 390 too, and the Exiles only in its animation state's prerequisite (19).
  test "a portal stands on its summoner's side: the other side sees it as hostile" do
    # (Algoroc, Deradune, Illium, Thayd, the Explorer's and the Settler's of each side)
    for creature_id <- [53_883, 53_894, 53_899, 53_902, 54_036, 54_049, 54_075, 54_078] do
      refute ZoneSummons.shared_object?(creature_id), "#{creature_id}"
    end

    summon =
      Summons.summon(
        %{dataBits00: 53_894, durationTime: 60_000},
        %{position: {0.0, 0.0, 0.0}},
        %{},
        %{id: 1}
      )

    state = %{zone_creatures: Creatures.new(1), summons: %{}}

    # Dominion (166) puts it down.
    {state, [guid]} =
      ZoneSummons.summon(state, 7, summon, now: 0, faction: 166, level: 31, passive: true)

    {faction, _} = ServerEntityCreate.creature_factions(state.zone_creatures.creatures[guid])
    refute Faction.client_disposition(166, faction) == :hostile
    # (the row between the two sides is the Dominion's; a client takes one from either side)
    assert Faction.client_disposition(faction, 167) == :hostile
  end

  test "a creature that fights, or that the tables give to one side, stands on its summoner's side" do
    # (the Moodie Fear Fetish; the raid key's Lava Mine, an NPC with an activate spell; the test beacons of each side; the
    # passcode of quest 6931 and a prison's spotlight target, whose own factions are hostile to players)
    for creature_id <- [@fetish, 59_549, 59_565, 59_566, 33_064, 62_450],
        do: refute(ZoneSummons.shared_object?(creature_id))
  end

  test "a creature's adds join its fight and go when that fight ends (it evades, resets or dies); others don't" do
    [row] = rows(@fear_fetish_mojo)

    summon =
      Summons.summon(row, %{position: {0.0, 0.0, 0.0}}, %{rotation: {0.0, 0.0, 0.0}}, %{id: 1})

    state = %{zone_creatures: Creatures.new(1), summons: %{}}

    {state, [in_fight]} =
      ZoneSummons.summon(state, 7, summon, now: 0, faction: 281, level: 10, target: 0x2000_0001)

    {state, [out_of_fight]} =
      ZoneSummons.summon(state, 7, summon, now: 0, faction: 281, level: 10)

    assert state.zone_creatures.creatures[in_fight].ai.state == :combat

    fighting = fn _owner -> true end
    reset = fn _owner -> false end

    assert map_size(ZoneSummons.tick(state, 1_000, fighting).summons) == 2
    after_reset = ZoneSummons.tick(state, 1_000, reset)
    refute Map.has_key?(after_reset.summons, in_fight)
    refute Map.has_key?(after_reset.zone_creatures.creatures, in_fight)
    assert Map.has_key?(after_reset.summons, out_of_fight)
  end

  # The Ruins of Kel Voreth (world 1336): the normal Bloodsucker Flea 33837 casts Bloodburst 63099 as the veteran one
  # does, whose row summons the veteran Bloodspawn 56575 (about 170,000 health at level 25: a community tester's
  # report); the instance data's `skip_summons` keeps it out on normal only. Any other instance skips nothing.
  test "skip_summons: Kel Voreth puts no Bloodspawn on normal, does on veteran; other instances skip none" do
    assert [%{dataBits00: 56_575}] = rows(63_099)
    assert Summons.skipped?(1336, 0, 56_575)
    refute Summons.skipped?(1336, 1, 56_575)
    refute Summons.skipped?(1336, 0, 37_200)
    refute Summons.skipped?(960_001, 0, 56_575)
  end
end
