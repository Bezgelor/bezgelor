defmodule BezgelorWorld.Quest.SafecrackerChestsTest do
  @moduledoc """
  "Best Safecracker This Side of Nearside" in Farside, 6499 for the Dominion (Warbringer's Break; GitHub #4524) and 6167
  for the Exiles (Stonebreaker's Stand), as a recording of the retail quest shows it (docs/design/designed-values.md, "The
  chests of Best Safecracker This Side of Nearside"): one High Security Eldan Chest at one place, Level D first, and as the
  window is solved it goes and the next one stands there. Each press asks `ClientGate` first: the client offers a chest
  only on the step its row names, whatever the server would count.
  """
  use BezgelorWorld.ScriptCase, async: false

  # World 1421 loads thousands of spawns.
  @moduletag timeout: 300_000

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.ClientGate
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Script.Context

  # The client's window: 3 it is open, 1 solved, 0 a wrong color, 2 closed.
  @open 3
  @solved 1
  @failed 0
  @closed 2

  # The chests from Level D to Level A in the order of the steps, the giver's line for each, the marker of the steps
  # (WorldLocation2 23104 and 22223) and the way the chest faces: the Exiles' as their recording shows it, a quarter
  # turn from the marker, the Dominion's as the marker.
  @dominion %{
    quest: 6499,
    faction: 166,
    chests: [51_395, 29_880, 29_881, 29_882],
    windows: [51_962, 33_574, 33_579, 33_580],
    giver: 28_785,
    lines: [469_309, 256_034, 256_035, 256_036],
    place: {3577.748, -737.508, -5367.076},
    yaw: -0.720
  }
  @exile %{
    quest: 6167,
    faction: 167,
    chests: [51_377, 28_802, 28_821, 28_822],
    windows: [51_897, 33_574, 33_579, 33_580],
    giver: 28_738,
    lines: [469_123, 248_494, 248_509, 248_510],
    place: {3457.852, -739.042, -5523.106},
    yaw: 1.564
  }

  describe "the steps" do
    test "each counts the chest the client opens on it" do
      for camp <- [@dominion, @exile], {chest, index} <- Enum.with_index(camp.chests) do
        {:ok, row} = Store.get_creature_full(chest)
        assert {row.questAnimStateId, row.questAnimObjectiveIndex} == {camp.quest, index}

        assert counted(camp.quest, index) == [chest],
               "step #{index} of #{camp.quest} counts #{inspect(counted(camp.quest, index))}, the client opens #{chest}"
      end
    end

    test "over all quests only the four of 6499 take another step's group" do
      changed =
        for quest <- Store.list(:quests),
            {:ok, info} <- [Info.get(quest.id)],
            objective <- info.objectives,
            {:ok, row} <- [Store.get_quest_objective(objective.id)],
            (Map.get(row, :targetGroupIdRewardPane) || 0) != objective.target_group,
            do: {quest.id, objective.id}

      assert Enum.sort(changed) == [
               {6499, 10_069},
               {6499, 10_070},
               {6499, 10_071},
               {6499, 16_164}
             ]
    end
  end

  describe "in Farside" do
    setup do
      zone =
        start_zone(
          world_id: 1421,
          instance_id: 924_000 + System.unique_integer([:positive]),
          scripts: nil,
          load_timeout: 240_000
        )

      {:ok, zone: zone}
    end

    test "one chest after the other stands at the one place of its camp, and each one solved does its step",
         %{zone: zone} do
      for camp <- [@dominion, @exile] do
        # (A chest stands there for who has not taken the quest. It does not open. They go: they would hear the giver too.)
        passer_by = player(zone, camp, nil)
        assert in_view(passer_by) == [hd(camp.chests)]
        ClientGate.refute_offered(zone, passer_by.guid, chest(passer_by))
        Instance.leave(zone, passer_by.guid)

        c = player(zone, camp, [0, 0, 0, 0])

        for {id, index} <- Enum.with_index(camp.chests) do
          assert in_view(c) == [id],
                 "step #{index} of #{camp.quest} shows #{inspect(in_view(c))}, not #{id}"

          stands_at_the_marker(c)
          solve(c, index, @solved)
          assert_steps(c, List.duplicate(1, index + 1) ++ List.duplicate(0, 3 - index))
          assert said(c) == [{unit(c, camp.giver), Enum.at(camp.lines, index)}]
        end

        # The last one stays, with nothing to open any more.
        assert quest(c).state == 2, inspect(quest(c))
        assert in_view(c) == [List.last(camp.chests)]
        ClientGate.refute_offered(zone, c.guid, chest(c))
      end

      assert script_errors(zone) == []
    end

    test "a wrong color or a closed window counts nothing, and the same chest can be tried again",
         %{zone: zone} do
      c = player(zone, @dominion, [1, 0, 0, 0])

      for answer <- [@failed, @closed] do
        solve(c, 1, answer)
        settle(c)
        assert quest(c).objectives == [1, 0, 0, 0]
        assert said(c) == []
        assert in_view(c) == [29_880]
      end

      solve(c, 1, @solved)
      assert_steps(c, [1, 1, 0, 0])
    end

    test "a quest saved with a count for the last step goes through the first three, and is done",
         %{zone: zone} do
      c = player(zone, @dominion, [0, 0, 0, 1])

      for {id, index} <- @dominion.chests |> Enum.take(3) |> Enum.with_index() do
        assert in_view(c) == [id]
        solve(c, index, @solved)
        assert_steps(c, List.duplicate(1, index + 1) ++ List.duplicate(0, 2 - index) ++ [1])
      end

      assert quest(c).state == 2, inspect(quest(c))
    end

    test "each player has the chest of their own step", %{zone: zone} do
      first = player(zone, @dominion, [0, 0, 0, 0])
      third = player(zone, @dominion, [1, 1, 0, 0])
      assert {in_view(first), in_view(third)} == {[51_395], [29_881]}

      solve(third, 2, @solved)
      assert_steps(third, [1, 1, 1, 0])
      assert quest(first).objectives == [0, 0, 0, 0]
      assert {in_view(first), in_view(third)} == {[51_395], [29_882]}
    end

    test "no chest of the Exiles stands in the camp of the Dominion, nor the other way round", %{
      zone: zone
    } do
      for {camp, other} <- [{@dominion, @exile}, {@exile, @dominion}] do
        assert standing(zone, camp, camp.chests) == Enum.sort(camp.chests)
        assert standing(zone, camp, other.chests) == []
      end
    end
  end

  # -- helpers --------------------------------------------------------------------------------

  # The chests of both camps whose use the step counts.
  defp counted(quest_id, index) do
    {:ok, info} = Info.get(quest_id)
    objective = Enum.at(info.objectives, index)

    for chest <- @dominion.chests ++ @exile.chests,
        groups = BezgelorWorld.Quest.Relations.target_groups(chest),
        BezgelorWorld.Quest.ObjectiveRules.matches?(objective, {:activate, chest}, groups),
        do: chest
  end

  # `objectives` nil: a player without the quest.
  defp player(zone, camp, objectives) do
    id = 92_400 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    if objectives,
      do:
        MemoryStore.save_quest(id, %{
          id: camp.quest,
          state: 1,
          flags: 2,
          objectives: objectives,
          reset: nil
        })

    guid =
      enter(zone, connection(),
        id: id,
        position: beside(camp),
        character: [level: 34, faction_id: camp.faction]
      )

    c = %{zone: zone, id: id, guid: guid, camp: camp}
    packets_so_far(zone, guid)
    c
  end

  defp beside(%{place: {x, y, z}}), do: {x + 2.0, y, z}

  # Presses the chest in view as a player can, and answers its window, which is the one of the step.
  defp solve(c, index, answer) do
    chest = chest(c)
    ClientGate.assert_offered(c.zone, c.guid, chest)
    Instance.activate_unit(c.zone, c.guid, chest.entity.guid, :cast, 1)
    window = Enum.at(c.camp.windows, index)
    assert cast = window(c, window), "no window #{window} to answer"
    Instance.client_side_interaction(c.zone, c.guid, cast, @open)
    Instance.client_side_interaction(c.zone, c.guid, cast, answer)
  end

  # The cast of `spell` the client was told of (ServerSpellStart: cast 32 bits, Spell4 18), or nil.
  defp window(c, spell) do
    for({:server_spell_start, data} <- packets_so_far(c.zone, c.guid), do: data)
    |> Enum.find_value(fn data ->
      {:ok, cast, r} = PacketReader.read_bits(PacketReader.new(data), 32)
      {:ok, started, _} = PacketReader.read_bits(r, 18)
      if started == spell, do: cast
    end)
  end

  defp chests(zone, camp, ids),
    do: for(id <- ids, unit <- creatures_of(zone, id, camp.place, 60.0), do: unit)

  defp standing(zone, camp, ids),
    do: zone |> chests(camp, ids) |> Enum.map(& &1.entity.creature_id) |> Enum.sort()

  defp seen(c) do
    hidden = Instance.hidden_units(c.zone, c.guid)

    Enum.reject(
      chests(c.zone, c.camp, @dominion.chests ++ @exile.chests),
      &MapSet.member?(hidden, &1.entity.guid)
    )
  end

  defp in_view(c), do: c |> seen() |> Enum.map(& &1.entity.creature_id)
  defp chest(c), do: c |> seen() |> hd()

  defp stands_at_the_marker(c) do
    %{entity: %{position: at, rotation: {yaw, _, _}}} = chest(c)
    assert Context.distance(at, c.camp.place) < 0.1, "it stands at #{inspect(at)}"
    assert_in_delta yaw, c.camp.yaw, 0.01
  end

  defp unit(c, creature) do
    assert [unit] = creatures_of(c.zone, creature, c.camp.place, 40.0)
    unit.entity.guid
  end

  # What was said over a head since the last look (ServerStoryTextUnit: the text 32 bits, a random line 32, the actors 8
  # (none), the unit 32): `[{unit, LocalizedText id}]`. Only the giver's: the camps have other people who talk.
  defp said(c) do
    giver = unit(c, c.camp.giver)

    for {:server_story_text_unit, data} <- packets_so_far(c.zone, c.guid),
        {:ok, text_id, r} = PacketReader.read_bits(PacketReader.new(data), 32),
        {:ok, _, r} = PacketReader.read_bits(r, 40),
        {:ok, ^giver, _} <- [PacketReader.read_bits(r, 32)],
        do: {giver, text_id}
  end

  # Time for a use that must not count to count all the same.
  defp settle(c) do
    Process.sleep(700)
    Instance.info(c.zone)
  end

  defp assert_steps(c, objectives) do
    assert eventually(fn -> quest(c).objectives == objectives end, 6_000),
           "#{inspect(objectives)} expected: #{inspect(quest(c))}"
  end

  defp quest(c), do: get_in(MemoryStore.dump(c.id), [:quests, c.camp.quest])
end
