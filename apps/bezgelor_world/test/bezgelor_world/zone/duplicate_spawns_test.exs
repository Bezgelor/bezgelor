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
    * 5124 (issue #4943), Galeras' Stormwing Fortress: Sergeant Kara 18743, the face of the calls that offer "Getting Out
      Alive" (4930), stood 1 m from the Kara who takes in "Secure Landing" (17063).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Communicator, QuestLog}
  alias BezgelorWorld.Zone.{Creatures, SpawnOverlap, VisibilityGates}

  defp defs(world_id) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world_id)
    defs
  end

  # The world's spawn definitions after the zone's load-time overlap check, as it spawns them.
  defp loaded(world_id) do
    {kept, _dropped} = SpawnOverlap.reject_overlapping(defs(world_id), &Creatures.variant_key/1)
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

  describe "report 5124: the face of a call beside a designed copy of its NPC" do
    for {name, face, quest, npc, at} <- [
          {"Sergeant Kara", 18_743, 4930, 17_063, {6525.0, -786.4, -2615.7}},
          {"Miner Ganther", 37_212, 3792, 13_657, {3212.1, -985.6, -4191.6}}
        ] do
      test "one #{name} stands there, and a call still offers #{quest}" do
        world = defs(51)
        assert Enum.filter(world, &(&1.creature_id == unquote(face))) == []
        assert [_one] = near(world, unquote(npc), unquote(Macro.escape(at)), 5.0)

        assert Enum.any?(
                 Communicator.delivering(unquote(quest)),
                 &(&1.creatureId == unquote(face))
               )
      end
    end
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
