defmodule BezgelorWorld.Quest.StepsWithoutUnitsTest do
  @moduledoc """
  Quest steps nobody could do because the only unit that counts for them stood in no world (GitHub #1618):

    * "Persistent Problems" (7445, Crimson Badlands, Exile): the Central and the Eastern Tower are burned with the
      torch beside them, which the text names and the row does not (`ObjectiveRules.tool_use?/2`).
    * "Technological Advancement" (8438, Murkmire): the four Eldan Data Fragments.
    * "Stinger Recovery" (8437, Murkmire): the Hexcomb Stingers.

  Each is done here in the real world, by a player who uses the unit.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.TimeScale
  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, Relations}
  alias BezgelorWorld.Zone.Creatures

  @exile 167
  @badlands 2997
  @murkmire 51

  @central_torch 36_703
  @eastern_torch 36_705
  @fragment 42_252
  @stinger 42_209
  @corpse 42_208
  @stinger_giver 41_509
  @champion 41_753

  defp objective(quest_id, index) do
    {:ok, info} = Info.get(quest_id)
    Enum.at(info.objectives, index)
  end

  defp used?(quest_id, index, creature_id),
    do:
      ObjectiveRules.matches?(
        objective(quest_id, index),
        {:activate, creature_id},
        Relations.target_groups(creature_id)
      )

  # The places a world's units of `creature_id` stand at.
  defp places(world, creature_id) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world)
    for s <- defs, s.creature_id == creature_id, [x, y, z] = s.position, do: {x, y, z}
  end

  # A new zone of `world` and a player at `position` with no quest.
  defp arrive(world, position, faction, level \\ 50) do
    id = 1_618_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.reset(id)
    zone = start_zone(world_id: world, instance_id: id)
    {id, zone, fn -> enter_at(zone, id, position, faction, level) end}
  end

  defp enter_at(zone, id, {x, y, z}, faction, level) do
    enter(zone, connection(),
      id: id,
      position: {x + 1.0, y, z},
      health: 100_000,
      character: [level: level, faction_id: faction]
    )
  end

  defp has_quest(id, quest_id, progress),
    do:
      MemoryStore.save_quest(id, %{
        id: quest_id,
        state: 1,
        flags: 0,
        objectives: progress,
        reset: nil
      })

  # The player goes to the unit of `creature_id` at `position` and uses it.
  defp use_at(zone, player, creature_id, {x, y, z} = position) do
    Instance.player_moved(zone, player, {x + 1.0, y, z}, nil)
    assert [%{entity: %{guid: unit}} | _] = creatures_of(zone, creature_id, position, 1.0)
    Instance.activate_unit(zone, player, unit, :cast, 1)
  end

  # A player with `quest_id` accepted and `progress` made uses the unit of `creature_id` that stands first.
  # Returns the progress wanted once it has counted, or the last one seen.
  defp use_unit(world, quest_id, progress, creature_id, faction, wanted) do
    assert [place | _] = places(world, creature_id)
    {id, zone, enter} = arrive(world, place, faction)
    has_quest(id, quest_id, progress)
    use_at(zone, enter.(), creature_id, place)
    eventually(fn -> stored(id, quest_id) == wanted end, 10_000)
    assert script_errors(zone) == []
    stored(id, quest_id)
  end

  defp stored(id, quest_id), do: field(id, quest_id, :objectives)
  defp state(id, quest_id), do: field(id, quest_id, :state)

  defp field(id, quest_id, key) do
    Enum.find_value(MemoryStore.load(id), fn
      %{id: ^quest_id} = quest -> Map.get(quest, key)
      _ -> nil
    end)
  end

  describe "Persistent Problems (7445): the tower is burned with its torch" do
    test "the row names a tower nobody can use, the text its torch" do
      for {index, tower, torch} <- [{2, 36_503, @central_torch}, {3, 36_504, @eastern_torch}] do
        assert objective(7445, index).data == tower
        assert ObjectiveRules.tool_use?(objective(7445, index), torch)
        assert used?(7445, index, torch)
      end

      # Each torch burns its own tower only.
      refute used?(7445, 2, @eastern_torch)
      refute used?(7445, 3, @central_torch)
      refute used?(7445, 1, @central_torch)
    end

    test "the Dominion's twin quest (7444) has the torch in the row" do
      assert objective(7444, 2).data == @central_torch
      assert objective(7444, 3).data == @eastern_torch
      refute ObjectiveRules.tool_use?(objective(7444, 2), @central_torch)
      assert used?(7444, 2, @central_torch)
    end

    test "no other step of the client's quests gains a unit by it" do
      found =
        for row <- Store.list(:quest_objectives),
            row.type == 5,
            o = %{
              id: row.id,
              type: 5,
              data: Map.get(row, :data) || 0,
              target_group: Map.get(row, :targetGroupIdRewardPane) || 0
            },
            {:ok, text} when is_binary(text) <- [
              BezgelorData.get_text(Map.get(row, :localizedTextIdFull) || 0)
            ],
            [_, unit] <- Regex.scan(~r/creature=(\d+)/, text),
            unit = String.to_integer(unit),
            ObjectiveRules.tool_use?(o, unit),
            o.target_group not in Relations.target_groups(unit),
            uniq: true,
            do: {row.id, unit}

      assert Enum.sort(found) == [{13_722, @central_torch}, {13_723, @eastern_torch}]
    end

    test "in the Crimson Badlands using the Central Torch burns the Central Tower" do
      assert use_unit(@badlands, 7445, [20, 1, 0, 0], @central_torch, @exile, [20, 1, 1, 0]) ==
               [20, 1, 1, 0]
    end

    test "in the Crimson Badlands using the Eastern Torch burns the Eastern Tower" do
      assert use_unit(@badlands, 7445, [20, 1, 1, 0], @eastern_torch, @exile, [20, 1, 1, 1]) ==
               [20, 1, 1, 1]
    end
  end

  describe "Technological Advancement (8438): the Eldan Data Fragments" do
    test "the client ties the fragment to the step, and the cavern has as many as it counts" do
      assert ObjectiveRules.anim_stand_in?(objective(8438, 2), @fragment)
      assert length(places(@murkmire, @fragment)) >= objective(8438, 2).count
    end

    test "none of them lies among the Champions of the next quest" do
      for {x, y, z} <- places(@murkmire, @fragment), {a, b, c} <- places(@murkmire, @champion) do
        assert :math.sqrt((a - x) ** 2 + (b - y) ** 2 + (c - z) ** 2) > 30.0
      end
    end

    test "in Murkmire using a fragment counts" do
      assert use_unit(@murkmire, 8438, [0, 0, 0], @fragment, @exile, [0, 0, 1]) == [0, 0, 1]
    end
  end

  describe "Stinger Recovery (8437): the Hexcomb Stingers" do
    test "the client ties the stinger to the step, and the hive has as many as it counts, each by a corpse" do
      assert ObjectiveRules.anim_stand_in?(objective(8437, 0), @stinger)
      {:ok, hive} = Store.get_world_location(33_058)
      corpses = places(@murkmire, @corpse)
      stingers = places(@murkmire, @stinger)
      assert length(stingers) >= objective(8437, 0).count

      for {x, _y, z} <- stingers do
        assert :math.sqrt((hive.position0 - x) ** 2 + (hive.position2 - z) ** 2) <= hive.radius

        assert Enum.any?(corpses, fn {a, _b, c} ->
                 :math.sqrt((a - x) ** 2 + (c - z) ** 2) <= 2.0
               end)
      end

      # over the hive, not on one spot
      for {x, _y, z} = one <- stingers, {a, _b, c} = other <- stingers, one != other do
        assert :math.sqrt((a - x) ** 2 + (c - z) ** 2) > 20.0
      end
    end

    @tag timeout: 180_000
    test "a player takes the quest from its giver and achieves it with sixteen stingers" do
      assert [giver] = places(@murkmire, @stinger_giver)
      {id, zone, enter} = arrive(@murkmire, giver, @exile, 34)
      player = enter.()
      Instance.quest_accept(zone, player, 8437)
      assert eventually(fn -> stored(id, 8437) == [0] end, 10_000)
      assert state(id, 8437) == 1

      for {place, n} <- @murkmire |> places(@stinger) |> Enum.take(16) |> Enum.with_index(1) do
        use_at(zone, player, @stinger, place)
        assert eventually(fn -> stored(id, 8437) == [n] end, 10_000), "stinger #{n}"
      end

      # 2: achieved
      assert eventually(fn -> state(id, 8437) == 2 end, 5_000)
      assert script_errors(zone) == []
    end

    test "a used stinger does not count again at once, and does once its time has passed" do
      # The minute a stinger stays used is six seconds here (a test-only scale of respawns).
      TimeScale.put_factor!(10)
      on_exit(fn -> TimeScale.put_factor!(1) end)

      assert [place | _] = places(@murkmire, @stinger)
      {id, zone, enter} = arrive(@murkmire, place, @exile)
      has_quest(id, 8437, [0])
      player = enter.()

      use_at(zone, player, @stinger, place)
      assert eventually(fn -> stored(id, 8437) == [1] end, 10_000)

      # A press takes two seconds: this one ends while the stinger is still used.
      use_at(zone, player, @stinger, place)
      refute eventually(fn -> stored(id, 8437) == [2] end, 2_500)

      # One press after the other until one counts.
      assert eventually(
               fn ->
                 use_at(zone, player, @stinger, place)
                 eventually(fn -> stored(id, 8437) == [2] end, 2_500)
               end,
               20_000
             )

      assert script_errors(zone) == []
    end
  end
end
