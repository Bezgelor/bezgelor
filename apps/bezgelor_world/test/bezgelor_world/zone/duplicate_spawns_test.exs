defmodule BezgelorWorld.Zone.DuplicateSpawnsTest do
  @moduledoc """
  Issue #1300, "Creatures or NPCs are spawned more than once in the same spot": the reports and
  what drew each unit twice.

    * 57, Everstar Grove: Mystwing Shredder (27876) captured twice, spawns 140 and 165, 0.63 m
      apart; 165 is retired (`designed_spawn_moves.json`).
    * 1614, Deradune's Exo-Lab A37: The Caretaker A (26203, captured) and B (26204, designed 3 m
      beside her). B now stands on A's spot and the zone shows one of them by quest state
      (`Zone.VisibilityGates`).
    * 1727, Auroria: Explorer Vectra 26779, the face of communicator call 2643 that offers
      "Vectra's Distress" (6005), was placed 1 m from the captured Vectra 26654
      (`tools/designed_spawns/generate.py`, `drop_call_faces`).
    * 2003, Levian Bay's Surfskitter Cave: "Levian Expedition Soldier" Human 47165 and Mechari
      47167, captured on the same three points with the same patrol paths: one spawn point each,
      seen with both of the creatures it picks from (`Zone.SpawnOverlap`, `Creatures.variant_key/1`).
    * 2320, Deradune's Owanee Basin: Subject A43K (26211) of "Lost Mammodin" (5911) stood 0.9 m from
      the map's own corpse prop of its model, which blocked the use; the unit is bound to the prop
      and moved onto it (`prop_bindings.json`).
    * Witherdust Creeper (35312), the Witherdust Plains: eight packs of four recorded two or three times; the repeats are
      retired (`designed_spawn_moves.json`).
    * 3523 (#3027), Auroria's Bingberry Orchard: the Lowborn Citizens of "Quarantine" (5646), male
      24501 and female 24503, captured on one spot four times: both are shown by prerequisite 23051,
      scanned with spell 1817 and counted by TargetGroup 2641, so they are copies of one NPC too.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.{Creatures, SpawnOverlap, VisibilityGates}

  defp defs(world_id) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world_id)
    defs
  end

  # The world's spawn definitions after the zone's load-time overlap check, as it spawns them.
  defp loaded(world_id) do
    defs = defs(world_id)
    {kept, _dropped} = SpawnOverlap.reject_overlapping(defs, Creatures.variant_lookup(defs))
    kept
  end

  defp near(defs, creature_id, {x, y, z}, radius) do
    Enum.filter(defs, fn d ->
      [a, b, c] = d.position

      d.creature_id == creature_id and
        :math.sqrt((a - x) ** 2 + (b - y) ** 2 + (c - z) ** 2) <= radius
    end)
  end

  test "report 57: one Mystwing Shredder where the capture has it twice" do
    assert [_one] = near(defs(990), 27_876, {-714.0, -902.5, -2267.9}, 1.0)
  end

  # The capture numbers the packs of this kind through the map; a pack recorded two or three times has its numbers again.
  test "the Witherdust Creepers stand in packs of four, each number once" do
    creepers = Enum.filter(defs(1061), &(&1.creature_id == 35_312))
    assert length(creepers) == 43
    numbers = for %{quest_checklist_idx: n} <- creepers, n != 255, do: n
    assert numbers == Enum.uniq(numbers)

    for c <- creepers do
      [x, y, z] = c.position
      assert length(near(creepers, 35_312, {x, y, z}, 19.0)) in 3..4
    end
  end

  describe "report 1614: The Caretaker of Exo-Lab A37" do
    @a 26_203
    @b 26_204
    @security_sync 5992
    @fragmented_memory 5993

    test "B stands on A's spot, facing as she does" do
      world = defs(22)
      assert [a] = Enum.filter(world, &(&1.creature_id == @a))
      assert [b] = Enum.filter(world, &(&1.creature_id == @b))
      assert b.position == a.position
      assert b.rotation == a.rotation
    end

    test "A until both her quests are handed in, then B" do
      zone = %{
        creatures: %{0 => %{entity: %{creature_id: @a}}, 1 => %{entity: %{creature_id: @b}}}
      }

      gates = %{@a => VisibilityGates.gate(@a), @b => VisibilityGates.gate(@b)}

      one_done = log([{@security_sync, :completed}, {@fragmented_memory, :accepted}])
      assert VisibilityGates.hidden(zone, gates, one_done) == MapSet.new([1])

      both_done = log([{@security_sync, :completed}, {@fragmented_memory, :completed}])
      assert VisibilityGates.hidden(zone, gates, both_done) == MapSet.new([0])

      assert VisibilityGates.hidden(zone, gates, QuestLog.new([])) == MapSet.new([1])
    end
  end

  test "report 1727: one Explorer Vectra, the captured one" do
    world = defs(22)
    assert [] = Enum.filter(world, &(&1.creature_id == 26_779))
    assert [_vectra] = near(world, 26_654, {-1841.9, -866.2, -2260.5}, 5.0)
  end

  describe "report 2003: the soldiers of Surfskitter Cave" do
    @human 47_165
    @mechari 47_167

    test "the two are copies of one NPC" do
      key = Creatures.variant_key(@human)
      assert is_binary(key)
      assert Creatures.variant_key(@mechari) == key
    end

    test "each of the three spawn points holds one soldier" do
      soldiers = Enum.filter(loaded(1387), &(&1.creature_id in [@human, @mechari]))

      for point <- [
            {-2224.08, -978.605, -5182.646},
            {-2225.892, -980.9394, -5180.783},
            {-2227.4, -978.82, -5185.28}
          ] do
        here = near(soldiers, @human, point, 0.05) ++ near(soldiers, @mechari, point, 0.05)

        assert length(here) == 1,
               "#{inspect(point)}: #{inspect(Enum.map(here, & &1.creature_id))}"
      end
    end

    test "copies of an NPC with a role, or a gate, are never merged" do
      # Caretaker A gives quests; Caretaker B has a server gate.
      assert Creatures.variant_key(26_203) == nil
      assert Creatures.variant_key(26_204) == nil
    end
  end

  describe "#3027: the Lowborn Citizens of Quarantine" do
    @citizens [24_501, 24_503]
    # objective 8369 "Use the Scanning AI to scan lowborn citizens"
    @scans 4

    test "each of the four doubled spots holds one citizen, and the quest has more than it asks for" do
      citizens = Enum.filter(loaded(22), &(&1.creature_id in @citizens))

      for spot <- [
            {-2559.047, -908.7187, -1711.886},
            {-2539.69, -907.879, -1722.833},
            {-2288.245, -867.839, -2028.239},
            {-2253.691, -872.3356, -2011.476}
          ] do
        here = Enum.flat_map(@citizens, &near(citizens, &1, spot, 0.05))
        assert length(here) == 1, "#{inspect(spot)}: #{inspect(Enum.map(here, & &1.creature_id))}"
      end

      # 17 captured, four of them copies
      assert length(citizens) == 13
      assert length(citizens) >= @scans
    end
  end

  test "the Captured Operatives of Soldier mission 1844 keep the numbered one of each pair" do
    operatives = Enum.filter(loaded(51), &(&1.creature_id in [33_488, 33_489]))

    for {spot, number} <- [
          {{3418.95, -934.1577, -1639.424}, 13},
          {{3452.769, -931.9023, -1646.845}, 14},
          {{3536.11, -970.0594, -1711.734}, 10},
          {{3409.392, -934.0537, -1615.626}, 11},
          {{3424.582, -934.1058, -1643.556}, 12}
        ] do
      here = Enum.flat_map([33_488, 33_489], &near(operatives, &1, spot, 0.05))
      assert Enum.map(here, & &1.quest_checklist_idx) == [number], inspect(spot)
    end

    # The mission counts by number: none of the captured numbers is lost.
    captured = for d <- defs(51), d.creature_id in [33_488, 33_489], do: d.quest_checklist_idx
    kept = for d <- operatives, do: d.quest_checklist_idx
    assert Enum.sort(Enum.uniq(captured) -- [255]) == Enum.sort(Enum.uniq(kept) -- [255])
  end

  test "the Final Light Guards of a patrol stay, each with its own place in the formation" do
    world = loaded(1061)

    for point <- [{4111.695, -937.9661, -4435.058}, {4262.819, -945.7504, -4368.243}] do
      units = Enum.flat_map([65_541, 65_542], &near(world, &1, point, 0.05))
      assert length(units) == 2, inspect(point)

      places = for u <- units, do: {u.spline_config.fx, u.spline_config.fz}
      assert length(Enum.uniq(places)) == 2
    end
  end

  # Nothing walks at its place in a formation yet (#2541): a second one would walk inside the first.
  test "a patrol whose units have no part of their own shows one for each captured point" do
    for {world, ids, point} <- [
          # FCON Troopers
          {1061, [65_549, 65_550, 65_552], {4001.1, -938.2, -4503.1}},
          # Sylvan Glade Guards
          {51, [34_274, 36_925], {2626.7, -935.4, -2574.0}}
        ] do
      defs = loaded(world)
      units = Enum.flat_map(ids, &near(defs, &1, point, 0.5))
      assert length(units) == 1, "#{inspect(ids)} at #{inspect(point)}"
    end
  end

  test "both circuits of Elderoot Refuge stand, two numbered parts of one machine" do
    circuits = Enum.filter(loaded(990), &(&1.creature_id in [34_412, 34_413]))
    here = Enum.flat_map([34_412, 34_413], &near(circuits, &1, {-294.3, -911.7, -3174.2}, 0.5))
    assert here |> Enum.map(& &1.quest_checklist_idx) |> Enum.sort() == [2, 3]
  end

  test "units of one name with another part each stay: tiers, quest states, factions, helpers" do
    # Discoveries of tier 1 and 4: one spell, other loot
    assert Creatures.variant_key(11_254) == nil
    assert Creatures.variant_key(11_257) == nil

    for {a, b} <- [
          # Timed Explosive: the marker and the bomb placed on it (7898)
          {39_841, 39_904},
          # Eldan Test Subject: one for each faction
          {34_147, 34_178},
          # Medbay Door Control: broken and repaired
          {71_283, 71_323},
          # Sylvan Bulb: the bulb and its invisible helper (7022)
          {33_207, 37_815}
        ] do
      assert Creatures.variant_key(a) != Creatures.variant_key(b), "#{a} and #{b}"
    end
  end

  test "report 2320: Subject A43K stands on the map's corpse prop, bound to it" do
    assert [a43k] = Enum.filter(defs(22), &(&1.creature_id == 26_211))
    assert a43k.active_prop_id == 1_593_676
    assert a43k.position == [-4815.31, -959.38, -376.31]
  end

  describe "SpawnOverlap with copies of one NPC" do
    defp spawn_def(creature_id, position, extra \\ %{}) do
      Map.merge(%{creature_id: creature_id, position: position, entity_type: 0}, extra)
    end

    # Creatures 1 to 3 are copies of one NPC; 4 has no key (a role or a gate).
    defp variant_of(creature_id) when creature_id in 1..3, do: "Soldier"
    defp variant_of(_creature_id), do: nil

    test "two copies at one captured point keep the first" do
      a = spawn_def(1, [0.0, 0.0, 0.0])
      b = spawn_def(2, [0.0, 0.0, 0.01])
      assert {[^a], [{^a, ^b, _}]} = SpawnOverlap.reject_overlapping([a, b], &variant_of/1)
    end

    test "three copies at one point keep one" do
      ds = [
        spawn_def(1, [5.0, 0.0, 0.0]),
        spawn_def(2, [5.0, 0.0, 0.0]),
        spawn_def(3, [5.0, 0.0, 0.0])
      ]

      assert {[_one], [_, _]} = SpawnOverlap.reject_overlapping(ds, &variant_of/1)
    end

    test "the copy with a checklist number stays when the other has none" do
      plain = spawn_def(1, [0.0, 0.0, 0.0], %{quest_checklist_idx: 255})
      numbered = spawn_def(2, [0.0, 0.0, 0.0], %{quest_checklist_idx: 11})

      assert {[^numbered], [{^numbered, ^plain, _}]} =
               SpawnOverlap.reject_overlapping([plain, numbered], &variant_of/1)
    end

    # Units with a part of their own (a gate, a spell) have more in their key than the name.
    defp gated(creature_id) when creature_id in 1..3, do: {"Guard", 23_051, [], [], []}

    test "two that the capture tells apart stay: another place in the formation, another number" do
      walks = fn id, fx, number ->
        spawn_def(id, [0.0, 0.0, 0.0], %{
          quest_checklist_idx: number,
          spline_config: %{spline_id: 9, mode: 2, speed: 3.0, fx: fx, fy: 0.0, fz: 0.0}
        })
      end

      abreast = [walks.(1, 0.0, 0), walks.(2, 2.0, 0)]
      assert {^abreast, []} = SpawnOverlap.reject_overlapping(abreast, &gated/1)
      # (with the name alone, not until the places are applied: #2541)
      assert {[_], [_]} = SpawnOverlap.reject_overlapping(abreast, &variant_of/1)

      # One place on one path: they would walk inside each other, whatever their numbers.
      [a, _] = same_place = [walks.(1, 2.0, 4), walks.(2, 2.0, 5)]
      assert {[^a], [_]} = SpawnOverlap.reject_overlapping(same_place, &gated/1)

      numbered = for n <- 1..2, do: spawn_def(n, [0.0, 0.0, 0.0], %{quest_checklist_idx: n})
      assert {^numbered, []} = SpawnOverlap.reject_overlapping(numbered, &variant_of/1)

      alike = for n <- 1..2, do: spawn_def(n, [0.0, 0.0, 0.0], %{quest_checklist_idx: 0})
      assert {[_], [_]} = SpawnOverlap.reject_overlapping(alike, &variant_of/1)
    end

    test "copies 10 cm apart, a creature with no key, a designed spawn, or no lookup: all stay" do
      apart = [spawn_def(1, [0.0, 0.0, 0.0]), spawn_def(2, [0.1, 0.0, 0.0])]
      assert {^apart, []} = SpawnOverlap.reject_overlapping(apart, &variant_of/1)

      keyless = [spawn_def(1, [0.0, 0.0, 0.0]), spawn_def(4, [0.0, 0.0, 0.0])]
      assert {^keyless, []} = SpawnOverlap.reject_overlapping(keyless, &variant_of/1)

      designed = [spawn_def(1, [0.0, 0.0, 0.0]), spawn_def(2, [0.0, 0.0, 0.0], %{designed: true})]
      assert {^designed, []} = SpawnOverlap.reject_overlapping(designed, &variant_of/1)

      same_spot = [spawn_def(1, [0.0, 0.0, 0.0]), spawn_def(2, [0.0, 0.0, 0.0])]
      assert {^same_spot, []} = SpawnOverlap.reject_overlapping(same_spot)
    end
  end

  defp log(states) do
    QuestLog.new(
      for {quest_id, state} <- states do
        %{id: quest_id, state: QuestLog.state(state), flags: 0, objectives: [], reset: nil}
      end
    )
  end
end
