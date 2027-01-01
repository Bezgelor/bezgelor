defmodule BezgelorWorld.Quest.SisterSignalTest do
  @moduledoc """
  "A Sister Signal", the Exiles' 9270 and the Dominion's 9277 (level 50, Wilderrun; GitHub #2448, player reports 2923,
  3232, 4154 and 4335): the researcher the second step sends the player to stood nowhere, so the quest stopped there.

  Their Quest2 zone, 4162, has no WorldZone row, so to `tools/designed_spawns/generate.py` they were quests of no
  levelling zone and nothing of theirs was placed. Sera Melfield (56782) and Researcher Babbit (58309) now stand on
  their steps' markers (`EXTRA_QUESTS`), where Jabbithole's users saw them.

  Speaking to them did not count either: the quests are of the category of the item imbuements, and the server counted a
  step of any quest of it only while an item that asks for the quest is worn. No item asks for these two
  (`BezgelorWorld.Imbuements.quest?/1`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{AmbientEmotes, Store}
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, Relations}

  @world 22
  # The hall of Tresayne Toria, who takes both quests in, and the spot in front of her throne.
  @tresayne 40_958
  @throne {2188.7, -706.9, -3437.0}
  @sanctum 1443

  # `seen`: the square metre of the archive's sighting (datacube.nexus, creatures 20081 and 19737; whole metres, the
  # fraction cut off). `zone`: the WorldZone the last step asks to enter, `there`: a place in it.
  @exile %{
    quest: 9270,
    faction: 167,
    talk: 17_732,
    researcher: 56_782,
    marker: 43_951,
    seen: {1455, -2994},
    enter: 17_757,
    zone: 2555,
    there: {1258.0, -753.63, -3152.0}
  }
  @dominion %{
    quest: 9277,
    faction: 166,
    talk: 17_743,
    researcher: 58_309,
    marker: 44_829,
    seen: {1433, -2955},
    enter: 17_991,
    zone: @sanctum,
    there: {2190.0, -724.96, -3348.3}
  }

  for {side, q} <- [exile: @exile, dominion: @dominion] do
    @q q
    test "#{side}: the steps are travel, talk, enter, and Tresayne Toria takes the quest in" do
      {:ok, info} = Info.get(@q.quest)
      assert [%{type: 17, data: 1402}, talk, enter] = info.objectives
      assert %{type: 3} = talk
      assert {talk.id, talk.data, talk.locations} == {@q.talk, @q.researcher, [@q.marker]}
      assert enter.id == @q.enter and ObjectiveRules.destination_zone(enter) == @q.zone
      assert Relations.receivers(@q.quest) |> Enum.to_list() == [@tresayne]
    end

    test "#{side}: one researcher stands where the step's marker is and players saw them" do
      assert [s] =
               Enum.filter(DesignedSpawns.for_world(@world), &(&1.creature_id == @q.researcher))

      assert s.quest_id == @q.quest
      assert s.label =~ "WorldLocation2 #{@q.marker}"

      [x, _y, z] = s.position
      {seen_x, seen_z} = @q.seen

      assert abs(x - (seen_x + 0.5)) <= 1.5 and abs(z - (seen_z - 0.5)) <= 1.5,
             "stands at #{inspect(s.position)}, seen at #{inspect(@q.seen)}"
    end

    test "#{side}: the researcher gestures while it stands, as the other people we placed do" do
      assert %{within: 80} = AmbientEmotes.get(@q.researcher)
    end
  end

  describe "in Wilderrun" do
    setup do
      id = 72_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      zone = start_zone(world_id: @world, instance_id: 890_000 + id, load_timeout: 60_000)
      {:ok, id: id, zone: zone}
    end

    for {side, q} <- [exile: @exile, dominion: @dominion] do
      @q q
      @tag timeout: 180_000
      test "#{side}: from the researcher to the hand-in, one step after the other", %{
        id: id,
        zone: zone
      } do
        MemoryStore.save_quest(id, %{
          id: @q.quest,
          state: 1,
          flags: 2,
          objectives: [0, 0, 0],
          reset: nil
        })

        {:ok, w} = Store.get_world_location(@q.marker)
        marker = {w.position0, w.position1, w.position2}

        assert [%{entity: %{guid: researcher}}] = creatures_of(zone, @q.researcher, marker, 5.0)

        guid =
          enter(zone, connection(),
            id: id,
            position: marker,
            character: [level: 50, faction_id: @q.faction]
          )

        Instance.zone_entered(zone, guid, 1408)
        assert progress(id, @q.quest, [1, 0, 0]), "entering Wilderrun did not do the travel step"

        # The place of the last step does nothing before the talk.
        Instance.zone_entered(zone, guid, @q.zone)
        refute progress(id, @q.quest, [1, 0, 1], 300)
        Instance.zone_entered(zone, guid, 1408)

        Instance.entity_interact(zone, guid, researcher)
        assert progress(id, @q.quest, [1, 1, 0]), "speaking to the researcher did not count"

        Instance.player_moved(zone, guid, @q.there, nil)
        Instance.zone_entered(zone, guid, @q.zone)
        assert progress(id, @q.quest, [1, 1, 1]), "arriving did not do the last step"
        assert state(id, @q.quest) == 2

        Instance.player_moved(zone, guid, @throne, nil)
        Instance.zone_entered(zone, guid, @sanctum)
        Instance.quest_complete(zone, guid, @q.quest, 0, false)

        assert eventually(fn -> state(id, @q.quest) == 3 end, 5_000),
               "Tresayne Toria did not take the quest in"
      end
    end
  end

  defp progress(id, quest, objectives, timeout \\ 5_000),
    do:
      eventually(
        fn -> get_in(MemoryStore.dump(id), [:quests, quest, :objectives]) == objectives end,
        timeout
      )

  defp state(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :state])
end
