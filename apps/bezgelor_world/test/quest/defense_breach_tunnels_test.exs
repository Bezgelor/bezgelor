defmodule BezgelorWorld.Quest.DefenseBreachTunnelsTest do
  @moduledoc """
  "Defense Breach" (4753, Tempest Refuge in Galeras), GitHub #2583, report 3128: a Chua tunnel kept appearing and
  disappearing. A destroyed Chua Tunnel Entrance (17549) sets its bit in 6596, which starts the Groundswell Drill's
  way out (20414, ModelSequence 1112 under prerequisite 26533); both go once the same bit is set in the hidden 17804
  (26535). Nothing set it, so the drill stayed in that move and the entrance came back a minute later.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerQuestObjectiveUpdate
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}

  @quest 4753
  @entrance 17_549
  @drill 20_414
  # The entrance of the report.
  @at {5069.6, -901.3, -2432.8}

  setup do
    id = 83_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  describe "in Tempest Refuge" do
    setup do
      {:ok,
       zone: start_zone(world_id: 51, instance_id: 876_000 + System.unique_integer([:positive]))}
    end

    test "a destroyed entrance and its drill go for good, the other two stay", %{
      id: id,
      zone: zone
    } do
      save(id, [0, 0, 0])
      guid = join(zone, id)
      pairs = pairs(zone)
      assert pairs |> Map.keys() |> Enum.sort() == [0, 1, 2]
      hidden = Instance.hidden_units(zone, guid)
      for {_bit, units} <- pairs, unit <- units, do: refute(MapSet.member?(hidden, unit))

      bit = bit_at(zone, @at)
      [entrance, drill] = pairs[bit]
      Instance.activate_unit(zone, guid, entrance)

      assert eventually(fn -> saved(id).objectives == [0, 1, 1] end, 8_000)
      assert saved(id).checklist == %{1 => Bitwise.bsl(1, bit), 2 => Bitwise.bsl(1, bit)}

      assert eventually(
               fn ->
                 MapSet.subset?(MapSet.new([entrance, drill]), Instance.hidden_units(zone, guid))
               end,
               5_000
             )

      hidden = Instance.hidden_units(zone, guid)

      for {other, units} <- pairs,
          other != bit,
          unit <- units,
          do: refute(MapSet.member?(hidden, unit))

      # Dropped, the quest's town is as it was.
      Instance.quest_abandon(zone, guid, @quest)

      assert eventually(
               fn ->
                 MapSet.disjoint?(
                   MapSet.new([entrance, drill]),
                   Instance.hidden_units(zone, guid)
                 )
               end,
               5_000
             )
    end

    test "an entrance destroyed more than its minute ago is not there on the way back in", %{
      id: id,
      zone: zone
    } do
      # (As a save from before the tally was kept: the bit in 6596 only, the use no longer live.)
      save(id, [0, 1, 0], %{1 => 0b1})
      guid = join(zone, id)
      pairs = pairs(zone)

      assert eventually(
               fn -> MapSet.subset?(MapSet.new(pairs[0]), Instance.hidden_units(zone, guid)) end,
               5_000
             )

      hidden = Instance.hidden_units(zone, guid)
      for bit <- [1, 2], unit <- pairs[bit], do: refute(MapSet.member?(hidden, unit))
    end
  end

  describe "the log" do
    test "the tally takes the checklist's bits, tells the client and saves" do
      {:ok, info} = Info.get(@quest)
      assert Enum.map(info.objectives, & &1.id) == [6591, 6596, 17_804]
      assert Enum.map(info.objectives, &Info.tally?/1) == [false, false, true]

      log = QuestLog.new([quest([0, 0, 0])])
      refute QuestLog.tally_due?(log)
      match? = fn quest_id, o -> quest_id == @quest and o.id == 6596 end

      {:ok, log, _} =
        QuestLog.objective_update_by_unit(log, match?, 1, {{@entrance, :a}, 60_000}, 2)

      assert QuestLog.tally_due?(log)

      {:ok, log, events} = QuestLog.tally(log)

      assert [
               {:send,
                %ServerQuestObjectiveUpdate{
                  quest_id: @quest,
                  objective_index: 2,
                  completed: 0b100
                }},
               {:save, %{objectives: [0, 1, 1]}}
             ] = events

      refute QuestLog.tally_due?(log)
      assert {:ok, ^log, []} = QuestLog.tally(log)
    end

    test "the tally does not finish the quest: the kills are still to do" do
      log = QuestLog.new([Map.put(quest([5, 3, 0]), :checklist, %{1 => 0b111})])
      assert %{objectives: [5, 3, 3], state: 1} = log.quests[@quest]
    end
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp quest(objectives),
    do: %{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}

  defp save(id, objectives, checklist \\ %{}),
    do: MemoryStore.save_quest(id, Map.put(quest(objectives), :checklist, checklist))

  defp saved(id),
    do: Map.put_new(get_in(MemoryStore.dump(id), [:quests, @quest]), :checklist, %{})

  defp join(zone, id) do
    {x, y, z} = @at

    guid =
      enter(zone, connection(),
        id: id,
        position: {x - 3.0, y, z},
        character: [level: 14, faction_id: 167],
        health: 100_000
      )

    collect_packets(200)
    guid
  end

  # Each checklist bit's `[entrance, drill]`.
  defp pairs(zone) do
    for creature_id <- [@entrance, @drill],
        creature <- creatures_of(zone, creature_id, @at, 300.0) do
      {creature.spawn_def.quest_checklist_idx, creature.entity.guid}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp bit_at(zone, at) do
    [creature] = creatures_of(zone, @entrance, at, 2.0)
    creature.spawn_def.quest_checklist_idx
  end
end
