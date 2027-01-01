defmodule BezgelorWorld.Housing.LoppSnowTest do
  @moduledoc """
  The Lopp Treasure Paradise (HousingPlugItem 535) and Snow Man's Land (547), pure (#1020): the units each plug stands
  and brings, and the client data its script names. The same plugs in a residence are in `LoppSnowFlowTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.{AchievementTypes, Store}
  alias BezgelorData.Housing, as: Data
  alias BezgelorWorld.Housing.Plugs
  alias BezgelorWorld.Scripts.Housing.{LoppTreasureParadise, SnowBallBarrage, SnowMansLand}
  alias BezgelorWorld.Spell.{AuraEffects, DiminishingReturns}

  @paradise 535
  @snow 547

  # A plug's units about {0, 0, 0}.
  defp units(plug, facing \\ 2), do: Plugs.prop_unit_spawns(7, 1, plug, facing, {0.0, 0.0, 0.0})

  defp row(creature_id) do
    {:ok, creature} = Store.get_creature_full(creature_id)
    creature
  end

  defp effects(spell4_id), do: Store.get_spell4_effects(spell4_id)

  test "each plug stands its units at every facing, inside its plot, each of the type its row has" do
    for {plug, name, count} <- [
          {@paradise, "Lopp Treasure Paradise", 2},
          {@snow, "Snow Man's Land", 1}
        ] do
      assert Data.name(Data.plug(plug)) == name
      for facing <- 0..3, do: assert(length(units(plug, facing)) == count, "#{name} at #{facing}")

      for %{creature_id: id, position: [x, _, z]} = unit <- units(plug) do
        assert abs(x) < 16 and abs(z) < 32, "#{id} of #{name} is off its plot"
        assert unit.entity_type == row(id)."CreationTypeEnum", "#{id} of #{name}"
        assert unit.keep_height, "#{id} of #{name}"
      end
    end
  end

  test "who comes and goes is the client's for that plug, all of it, inside the plot" do
    for {script, ids, name} <- [
          {LoppTreasureParadise,
           [71_392, 71_393, 71_410, 71_411, 71_425, 71_426, 71_427, 71_432, 71_433],
           "Treasure Paradise"},
          {SnowMansLand, [73_127, 73_128, 73_132], "Snowman's Land"}
        ] do
      %{plug: plug, anchor: anchor, kind: kind, places: places} = script.crew()
      ours = Enum.map(units(plug), & &1.creature_id) ++ for {_, {id, _, _, _}} <- places, do: id
      assert ours |> Enum.uniq() |> Enum.sort() == ids
      for id <- ids, do: assert(row(id).description =~ name, "#{id}: #{row(id).description}")

      for {who, {_, {x, _, z}, _, _}} <- places,
          do: assert(abs(x) < 16 and abs(z) < 32, inspect(who))

      # The unit the others are placed from is one of the plug's own.
      assert [_] =
               for(%{kind: ^kind, creature_id: ^anchor} = u <- Plugs.prop_units(plug, 2), do: u)

      # The Plushie is so near to it that an answer there is for this plug and not for another one of the residence.
      {_, {px, _, pz}, _, _} = places.plushie
      [{ax, _, az}] = for %{kind: ^kind, offset: at} <- Plugs.prop_units(plug, 2), do: at
      assert :math.sqrt((px - ax) ** 2 + (pz - az) ** 2) < 5
    end
  end

  test "the two units of a plug ask what its script hears, yes or no" do
    %{evacuate: evacuate, summon: summon} = LoppTreasureParadise.spells()
    %{evict: evict, summon: call} = SnowMansLand.spells()

    for {id, spell} <- [{71_410, evacuate}, {71_411, summon}, {73_127, evict}, {73_128, call}] do
      assert row(id).spell4IdActivate00 == spell, "#{id}"
    end
  end

  describe "the Lopp Treasure Paradise" do
    test "the Wheelbarrow and the Hookah are bound to those the cell draws" do
      assert %{71_410 => 7_030_118, 71_425 => 7_030_055} ==
               Map.new(units(@paradise), &{&1.creature_id, &1.active_prop_id})
    end

    test "nine Lopps and a kurg, or the Plushie; for a dreamer each of them again in gold, on the same spot" do
      plain = LoppTreasureParadise.members(false, false)
      assert length(plain) == 10
      assert LoppTreasureParadise.members(true, false) == [:plushie]
      assert LoppTreasureParadise.members(true, true) == [:plushie]

      %{places: places} = LoppTreasureParadise.crew()
      golden = LoppTreasureParadise.members(false, true) -- plain
      assert length(golden) == 10

      for {:golden, who} <- golden do
        {gold, at, yaw, pose} = places[{:golden, who}]
        assert {id, ^at, ^yaw, ^pose} = places[{:plain, who}]
        assert {:plain, who} in plain

        # The same unit (model and lines), with the look of gold on the one of the two.
        for key <- [:creature2DisplayGroupId, :raceId, :unitRaceId, :gossipSetId],
            do: assert(Map.get(row(gold), key) == Map.get(row(id), key), "#{who}: #{key}")

        assert row(gold).spell4VisualGroupIdAttached != row(id).spell4VisualGroupIdAttached
      end
    end

    test "the achievements count a use of the Wheelbarrow and of the Hookah" do
      for {achievement, unit} <- [{6_212, 71_410}, {6_213, 71_425}] do
        {:ok, %{achievementTypeId: type}} = Store.get_achievement(achievement)
        assert %{kind: :interact} = AchievementTypes.info(type)
        assert [%{objectId: ^unit}] = Store.get_achievement_checklists(achievement)
      end
    end
  end

  describe "Snow Man's Land" do
    test "the bar has one button, the barrage, and it knocks down" do
      %{bar: bar} = SnowMansLand.spells()
      assert [%{effectType: 23, dataBits00: set}] = effects(bar)
      assert Store.action_bar_shortcut(set, 0) == {6, 84_032}
      assert Store.action_bar_shortcut(set, 1) in [nil, {0, 0}]
      # CCStateSet, Knockdown (8), 3 s.
      assert [%{effectType: 4, dataBits00: 8, durationTime: 3_000}] = effects(84_032)
    end

    test "the barrage lands on Vandals and on players who have the bar too, friends as well, and on nobody else" do
      caster = %{
        guid: 1,
        type: :player,
        entity_type: 20,
        faction: 166,
        level: 50,
        health: 100,
        alive?: true,
        auras: []
      }

      vandal = %{
        guid: 2,
        type: :creature,
        entity_type: 0,
        auras: [],
        creature_id: 73_132,
        faction: 219,
        level: 1,
        health: 100
      }

      [row] = effects(84_032)

      down = fn unit, id ->
        t = %{flags: 4, unit: Map.put_new(unit, :alive?, true), effects: []}
        {_, actions, _} = AuraEffects.apply(row, row.id, t, 0, %{id: id}, caster, {[t], [], []})
        for {:apply_aura, 2, %{cc_state: 8, duration: 3_000}} <- actions, do: :down
      end

      friend = %{caster | guid: 2, auras: [SnowMansLand.spells().bar]}
      assert down.(vandal, 84_032) == [:down]
      assert down.(friend, 84_032) == [:down]
      assert down.(%{friend | faction: 167}, 84_032) == [:down]
      # Without the bar (beyond the forts, or a bystander who took it off), and a bot or a pet of the player's side.
      assert down.(%{friend | auras: []}, 84_032) == []
      assert down.(%{vandal | creature_id: 71_392, faction: 166}, 84_032) == []
      # Somebody a snowball knocked down a moment ago.
      assert down.(Map.put(friend, :cc_rests, [84_032]), 84_032) == []
      assert down.(%{vandal | creature_id: 71_392}, 84_032) == []
      assert down.(Map.merge(vandal, %{alive?: false, health: 0}), 84_032) == []
      # A spell that names no group needs a hostile target, as before.
      assert down.(vandal, 41_214) == []
    end

    test "a player a snowball knocked down is left alone by the next ones for 10 s, whoever throws; no other spell counts" do
      snowball = %{spell4_id: 84_032, cc_state: 8, duration: 3_000, caster_guid: 1}
      assert {:ok, ^snowball, history} = DiminishingReturns.apply_to_player(%{}, snowball, 1_000)
      assert DiminishingReturns.resting(history, 10_999) == [84_032]
      assert {:immune, ^history} = DiminishingReturns.apply_to_player(history, %{snowball | caster_guid: 3}, 10_999)

      assert DiminishingReturns.resting(history, 11_000) == []
      assert {:ok, ^snowball, _} = DiminishingReturns.apply_to_player(history, snowball, 11_000)

      other = %{snowball | spell4_id: 41_214}
      assert {:ok, ^other, ^history} = DiminishingReturns.apply_to_player(history, other, 1_001)

      # A Vandal has no rest (`Zone.Creatures` asks `apply_aura/3`): the next snowball knocks it down as well.
      assert DiminishingReturns.apply_aura(%{}, snowball, 1_000) == {:ok, snowball, %{}}
      assert DiminishingReturns.apply_aura(history, snowball, 6_000) == {:ok, snowball, history}
    end

    test "the three Vandals of a fort stand in one barrage's lane" do
      assert {6_902, 3} = SnowBallBarrage.achievement()
      {:ok, %{achievementTypeId: 12, value: 1}} = Store.get_achievement(6_902)
      %{places: places} = SnowMansLand.crew()
      [lane | _] = Store.get_spell4_telegraphs(84_032)

      for fort <- ["dominion", "exile"] do
        spots =
          for {who, {73_132, at, _, _}} <- places, "#{who}" =~ fort, do: at

        assert length(spots) == 3
        # From 3 m behind either end of the line, along it.
        [{x1, y, z1}, _, {x2, _, z2}] = Enum.sort(spots)
        length = :math.sqrt((x2 - x1) ** 2 + (z2 - z1) ** 2)
        {ux, uz} = {(x2 - x1) / length, (z2 - z1) / length}
        from = {x1 - 3 * ux, y, z1 - 3 * uz}
        shot = Telegraph.new(lane, from, :math.atan2(-ux, -uz))
        for at <- spots, do: assert(Telegraph.inside?(shot, at, 0.0), "#{fort} #{inspect(at)}")
      end
    end

    test "who is among the forts, and who has left them" do
      middle = {100.0, 10.0, 200.0}
      assert SnowMansLand.among?({112.0, 10.0, 228.0}, middle, false)
      assert SnowMansLand.among?({108.0, 24.0, 175.0}, middle, false)
      # Between the two bounds: no bar for who comes, no loss of it for who goes.
      refute SnowMansLand.among?({114.5, 10.0, 200.0}, middle, false)
      assert SnowMansLand.among?({114.5, 10.0, 200.0}, middle, true)
      refute SnowMansLand.among?({117.0, 10.0, 200.0}, middle, true)
      refute SnowMansLand.among?({100.0, 10.0, 233.0}, middle, true)
      # In a room under the plot.
      refute SnowMansLand.among?({100.0, -320.0, 200.0}, middle, true)
    end
  end
end
