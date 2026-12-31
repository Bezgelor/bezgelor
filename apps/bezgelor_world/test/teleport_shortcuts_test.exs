defmodule BezgelorWorld.TeleportShortcutsTest do
  @moduledoc "`/c tp npc`, `/c tp quest`, `/c tp next` and `/c tp challenge` over the real spawn and quest data (Laveka 30526 and 'Moodoo Voodoo' 6667 in Celestion, world 51)."
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}
  alias BezgelorWorld.TeleportShortcuts, as: Shortcuts

  @laveka_spawn {1621.34, -958.42, -2060.85}
  @moodoo_voodoo 6667

  # A player in Celestion, near Laveka.
  defp session(extra \\ %{}),
    do: Map.merge(%{world_id: 51, entity: %{position: {1600.0, -958.0, -2000.0}}}, extra)

  defp snapshot(quests, position \\ {1600.0, -958.0, -2000.0}),
    do: {:ok, %{log: %QuestLog{quests: quests}, position: position, world_id: 51}}

  defp quest_entry(id, state, flags),
    do: %{id: id, state: state, flags: flags, objectives: [0, 0, 0, 0], reset: nil}

  defp item_started?(id) do
    case Info.get(id) do
      {:ok, info} -> Relations.givers(id) == [] and Info.starter_items(info) != []
      :error -> false
    end
  end

  defp horizontal({ax, _, az}, {bx, _, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(az - bz, 2))

  describe "npc" do
    test "a unique name goes to the spawn, 2 units in front of it and facing it" do
      assert {:go, location, text, session} =
               Shortcuts.run(["npc", "Laveka's", "Campfire"], session())

      assert text == "To Laveka's Campfire (Celestion, Celestial River)"
      assert location.world_id == 51
      refute Map.has_key?(session, :tp_offered)
    end

    test "an exact id; the player stands 2 units in front of the creature and looks at it" do
      assert {:go, location, text, _} = Shortcuts.run(["npc", "30526"], session())
      assert text == "To Apprentice Laveka (Celestion, Celestial River)"
      assert location.world_id == 51
      assert location.zone_id == 1571

      assert_in_delta horizontal(location.position, @laveka_spawn), 2.0, 0.01
      # Same height as the spawn.
      assert elem(location.position, 1) == elem(@laveka_spawn, 1)

      # Forward is (-sin yaw, -cos yaw): from where the player stands, it points at the creature.
      {yaw, _pitch, _roll} = location.rotation
      {px, _, pz} = location.position
      {sx, _, sz} = @laveka_spawn
      assert_in_delta -:math.sin(yaw) * 2.0, sx - px, 0.01
      assert_in_delta -:math.cos(yaw) * 2.0, sz - pz, 0.01
    end

    test "the landing spot is never under the terrain (an object that sits below the ground)" do
      below = fn _world, _x, _z -> elem(@laveka_spawn, 1) + 1.5 end
      assert {:go, location, _, _} = Shortcuts.run(["npc", "30526"], session(), ground: below)
      assert elem(location.position, 1) == elem(@laveka_spawn, 1) + 1.5

      # Terrain below the spawn (a bridge, a floor) or unknown never lowers it.
      lower = fn _world, _x, _z -> elem(@laveka_spawn, 1) - 5.0 end
      assert {:go, location, _, _} = Shortcuts.run(["npc", "30526"], session(), ground: lower)
      assert elem(location.position, 1) == elem(@laveka_spawn, 1)

      # A spawn far below the surface is underground (a cave, an interior): it stays.
      cave = fn _world, _x, _z -> elem(@laveka_spawn, 1) + 40.0 end
      assert {:go, location, _, _} = Shortcuts.run(["npc", "30526"], session(), ground: cave)
      assert elem(location.position, 1) == elem(@laveka_spawn, 1)

      none = fn _world, _x, _z -> nil end
      assert {:go, location, _, _} = Shortcuts.run(["npc", "30526"], session(), ground: none)
      assert elem(location.position, 1) == elem(@laveka_spawn, 1)
    end

    test "it works from another world too, and matches in any case" do
      assert {:go, %{world_id: 51}, "To Laveka's Knife" <> _, _} =
               Shortcuts.run(["npc", "LAVEKA'S KNIFE"], %{world_id: 625})
    end

    test "several names: a numbered list with the place and the distance, nearest first; a number picks one" do
      assert {:say, [header | lines], session} = Shortcuts.run(["npc", "laveka"], session())
      assert header =~ "/c tp npc <number>"

      assert [
               "1. Apprentice Laveka - Celestion, Celestial River, " <> _,
               "2. Laveka's Knife - Celestion, Celestial River, " <> _,
               "3. Laveka's Campfire - Celestion, Celestial River, " <> _
             ] = lines

      assert hd(lines) =~ ~r/, \d+ m away$/

      assert {:go, %{world_id: 51}, "To Laveka's Knife (Celestion, Celestial River)", session} =
               Shortcuts.run(["npc", "2"], session)

      # The pick is used up.
      refute Map.has_key?(session, :tp_offered)
    end

    test "the list is capped at 8" do
      assert {:say, [_header | lines], _} = Shortcuts.run(["npc", "chua"], session())
      numbered = Enum.filter(lines, &Regex.match?(~r/^\d+\. /, &1))
      assert length(numbered) == 8
      assert List.last(lines) =~ ~r/^\(\d+ more; be more specific\)$/
    end

    test "a number is only a pick while a list is fresh and for this form" do
      {:say, _, with_list} = Shortcuts.run(["npc", "laveka"], session(), now: 1_000)

      # Stale (more than five minutes): 2 is searched for as a creature id, and nothing has it.
      assert {:say, [text], _} = Shortcuts.run(["npc", "2"], with_list, now: 1_000 + 300_001)
      assert text =~ "No creature called '2'"

      # Fresh, but the list was for npcs: a quest id is not a pick.
      assert {:go, _, "To Apprentice Laveka" <> _, _} =
               Shortcuts.run(["quest", "6667"], with_list, now: 2_000)

      # A number past the list is an id.
      assert {:say, [text], _} = Shortcuts.run(["npc", "4"], with_list, now: 2_000)
      assert text =~ "No creature called '4'"
    end

    test "an unknown name, and nothing at all" do
      assert {:say, [text], _} = Shortcuts.run(["npc", "zzzqq", "nobody"], session())
      assert text =~ "No creature called 'zzzqq nobody'"

      assert {:say, [text], _} = Shortcuts.run(["npc"], session())
      assert text =~ "Usage: /c tp npc"
    end
  end

  describe "quest" do
    test "by id: the giver" do
      assert [30526] = Relations.givers(@moodoo_voodoo)

      assert {:go, location, text, _} = Shortcuts.run(["quest", "6667"], session())

      assert text ==
               "To Apprentice Laveka (Celestion, Celestial River), who gives 'Moodoo Voodoo'"

      assert location.world_id == 51
      assert_in_delta horizontal(location.position, @laveka_spawn), 2.0, 0.01
    end

    test "by title words" do
      assert {:go, %{world_id: 51}, text, _} =
               Shortcuts.run(["quest", "moodoo", "VOODOO"], session())

      assert text =~ "who gives 'Moodoo Voodoo'"

      assert {:go, _, ^text, _} = Shortcuts.run(["quest", "Moodoo"], session())
    end

    test "several titles: a list, and a number picks one" do
      assert {:say, [header | lines], session} = Shortcuts.run(["quest", "on the run"], session())
      assert header =~ "/c tp quest <number>"
      assert [first, second] = Enum.take(lines, 2)
      assert first =~ ~r/^1\. On the Run \(quest \d+\)$/
      assert second =~ ~r/^2\. /

      assert {:go, _, text, _} = Shortcuts.run(["quest", "1"], session)
      assert text =~ "'On the Run'"
    end

    test "an unknown id and unknown words" do
      assert {:say, ["No quest has the id 999999999."], _} =
               Shortcuts.run(["quest", "999999999"], session())

      assert {:say, [text], _} = Shortcuts.run(["quest", "zzzqq"], session())
      assert text =~ "No quest title has those words"
      assert {:say, [text], _} = Shortcuts.run(["quest"], session())
      assert text =~ "Usage: /c tp quest"
    end

    test "a quest an item starts says so and goes to the first place it names" do
      id =
        BezgelorData.list_quests()
        |> Enum.map(&(Map.get(&1, :id) || Map.get(&1, :ID)))
        |> Enum.find(&item_started?/1)

      assert id, "the data has quests started from an item"

      case Shortcuts.run(["quest", Integer.to_string(id)], session()) do
        {:go, _location, text, _} -> assert text =~ "starts from an item"
        {:say, [text], _} -> assert text =~ "starts from an item"
      end
    end
  end

  describe "next" do
    test "the first unfinished objective of the tracked quest, by its map marker" do
      log = %{@moodoo_voodoo => quest_entry(@moodoo_voodoo, 1, 2)}

      assert {:go, location, text, _} =
               Shortcuts.run(["next"], session(), snapshot: snapshot(log))

      assert text =~ "To Celestion, Darkloam Hollow for 'Moodoo Voodoo': Collect"
      refute text =~ "$(" or text =~ "<text"

      # WorldLocation2 23947.
      assert location.world_id == 51
      assert location.position == {1678.547485, -958.82666, -2186.120361}
    end

    test "a work order names the item it asks for" do
      # Weaponsmith Training (10348); 20277 names the Chargers
      order = Map.put(quest_entry(10_348, 1, 2), :drawn, 20_277)

      assert {:go, _location, text, _} =
               Shortcuts.run(["next"], session(), snapshot: snapshot(%{10_348 => order}))

      assert text =~ "Obtain Apprentice's Training Chargers to be delivered to Thayd"
    end

    test "a marker far under the terrain lands beside the nearest unit in its area, not at the marker" do
      # "Xenophobia" (Exile 8040): objective 14538's marker 30187 (radius 300) is 6 m under the terrain, the
      # Spineridge units stand on it 170 m away.
      marker = {1355.971558, -1064.921387, -1263.292847}
      log = %{8040 => quest_entry(8040, 1, 2)}
      snap = {:ok, %{log: %QuestLog{quests: log}, position: marker, world_id: 1061}}

      under = fn _world, _x, _z -> elem(marker, 1) + 6.0 end

      assert {:go, location, _, _} =
               Shortcuts.run(["next"], session(), snapshot: snap, ground: under)

      assert location.world_id == 1061
      assert horizontal(location.position, marker) > 20.0
      assert horizontal(location.position, marker) <= 300.0
      # on the units' own ground, beside one of them
      assert elem(location.position, 1) > elem(marker, 1) + 30.0

      assert location.zone_id in [2127, 2128]

      # A marker on the ground stays where it is; so does one with no terrain under it.
      level = fn _world, _x, _z -> elem(marker, 1) end

      assert {:go, location, _, _} =
               Shortcuts.run(["next"], session(), snapshot: snap, ground: level)

      assert location.position == marker

      none = fn _world, _x, _z -> nil end

      assert {:go, location, _, _} =
               Shortcuts.run(["next"], session(), snapshot: snap, ground: none)

      assert location.position == marker
    end

    test "a marker a little under the terrain is raised onto it" do
      # Quest 6613: objective 10255's marker 23606 stands 1.35 m under the terrain.
      {:ok, wl} = BezgelorData.Store.get_world_location(23_606)
      marker = {wl.position0, wl.position1, wl.position2}
      log = %{6613 => quest_entry(6613, 1, 2)}
      snap = {:ok, %{log: %QuestLog{quests: log}, position: marker, world_id: wl.worldId}}
      ground = fn _world, _x, _z -> elem(marker, 1) + 1.35 end

      assert {:go, location, _, _} =
               Shortcuts.run(["next"], session(), snapshot: snap, ground: ground)

      assert location.position == {elem(marker, 0), elem(marker, 1) + 1.35, elem(marker, 2)}
    end

    test "the tracked quest comes before an earlier one that is not tracked; without a tracked one, the first" do
      other = 3480
      assert {:ok, _} = Info.get(other)

      log = %{
        other => quest_entry(other, 1, 0),
        @moodoo_voodoo => quest_entry(@moodoo_voodoo, 1, 2)
      }

      assert {:go, _, text, _} = Shortcuts.run(["next"], session(), snapshot: snapshot(log))
      assert text =~ "Moodoo Voodoo"

      log = %{@moodoo_voodoo => quest_entry(@moodoo_voodoo, 1, 0)}
      assert {:go, _, text, _} = Shortcuts.run(["next"], session(), snapshot: snapshot(log))
      assert text =~ "Moodoo Voodoo"
    end

    test "a named quest goes before the tracked one; one the player does not have is said so" do
      other = 3480
      assert {:ok, _} = Info.get(other)

      log = %{
        other => quest_entry(other, 1, 2),
        @moodoo_voodoo => quest_entry(@moodoo_voodoo, 1, 0)
      }

      assert {:go, _, text, _} =
               Shortcuts.run(["next", "#{@moodoo_voodoo}"], session(), snapshot: snapshot(log))

      assert text =~ "Moodoo Voodoo"

      assert {:go, _, text, _} =
               Shortcuts.run(["next", "moodoo", "voodoo"], session(), snapshot: snapshot(log))

      assert text =~ "Moodoo Voodoo"

      log = %{other => quest_entry(other, 1, 2)}

      assert {:say, [line], _} =
               Shortcuts.run(["next", "#{@moodoo_voodoo}"], session(), snapshot: snapshot(log))

      assert line =~ "You do not have 'Moodoo Voodoo' in progress. /c quest add #{@moodoo_voodoo}"
    end

    test "a finished quest goes to its receiver" do
      log = %{@moodoo_voodoo => quest_entry(@moodoo_voodoo, 2, 2)}

      assert {:go, location, text, _} =
               Shortcuts.run(["next"], session(), snapshot: snapshot(log))

      assert text ==
               "To Apprentice Laveka (Celestion, Celestial River), to hand in 'Moodoo Voodoo'"

      assert_in_delta horizontal(location.position, @laveka_spawn), 2.0, 0.01
    end

    test "with no quest it says so; outside the world too" do
      assert {:say, ["You have no quest to follow."], _} =
               Shortcuts.run(["next"], session(), snapshot: snapshot(%{}))

      # Quests that are done or only mentioned are not followed.
      log = %{@moodoo_voodoo => quest_entry(@moodoo_voodoo, 3, 2)}

      assert {:say, ["You have no quest to follow."], _} =
               Shortcuts.run(["next"], session(), snapshot: snapshot(log))

      assert {:say, [text], _} =
               Shortcuts.run(["next"], session(), snapshot: {:error, :not_in_world})

      assert text =~ "only use /c tp next in the world"
    end
  end

  describe "escorts and tours (bez-yvb, the tester replication of 2026-10-22)" do
    alias BezgelorWorld.Escorts

    test "quest: a giver's spawn designed for another quest is the last choice" do
      # "Deciphering the Unknown" (6878) starts with "Escort Calidor", from his captured spawn. The
      # designed Calidors at the hand-ins of 6880 and 6881 are nearer to most of Ellevar: `go` took
      # the tester to the first, 260 m from where the escort starts.
      {:ok, route} = Escorts.route(12_598)

      for from <- [{-5635.4, -982.2, -866.3}, {-3126.0, -943.9, -2420.0}] do
        assert {:go, location, "To Calidor Antevian" <> _, _} =
                 Shortcuts.run(["quest", "6878"], %{world_id: 22, entity: %{position: from}})

        assert horizontal(location.position, hd(route.points)) <= Escorts.start_range()
      end
    end

    test "next: an escort or a watch where its unit's route starts (a watch: ends), a ride at its vehicle" do
      routes = BezgelorData.Store.escort_routes()

      # The 21st is the Caravan Kurg's ride in "On to Sylvan Glade" (quest 7006, objective 16393, vehicle 34531),
      # the 22nd Lukov's Speeder in "The Reaper's Harvest" (6901, 12933, 33812) and the 23rd the "Protect
      # Mr. Wiggles as he digs" escort of "Truffle Sniffer" (5064, 7237). The 24th is the ghost's walk of "An Earnest
      # Request" (9306, 17791), the 25th the Stinger to Skywatch ("Getting Out Alive" 4930, 8156, 18515).
      assert length(routes) == 25

      for %{kind: kind, objective_id: objective_id, quest_id: quest_id, world_id: world_id} <-
            routes do
        {:ok, info} = Info.get(quest_id)
        index = Enum.find_index(info.objectives, &(&1.id == objective_id))

        # Every objective before it done, as when a player reaches it.
        objectives =
          for {o, i} <- Enum.with_index(info.objectives),
              do: if(i < index, do: Info.max_progress(o), else: 0)

        log = %{
          quest_id => %{id: quest_id, state: 1, flags: 2, objectives: objectives, reset: nil}
        }

        far = {5_000.0, -900.0, 5_000.0}
        snap = {:ok, %{log: %QuestLog{quests: log}, position: far, world_id: world_id}}

        assert {:go, location, text, _} =
                 Shortcuts.run(
                   ["next", "#{quest_id}"],
                   %{world_id: world_id, entity: %{position: far}},
                   snapshot: snap
                 ),
               "#{quest_id}"

        assert location.world_id == world_id

        case {kind, Escorts.route(objective_id)} do
          {"ride", :error} ->
            vehicle = Escorts.ride_vehicle(objective_id)
            {:ok, %{at: at}} = BezgelorData.Store.get_vehicle_route(vehicle)

            assert horizontal(location.position, List.to_tuple(at)) <=
                     BezgelorWorld.Zone.VehicleSeats.board_range(vehicle),
                   "#{quest_id}/#{objective_id}: #{text}"

          {"watch", {:ok, route}} ->
            assert horizontal(location.position, List.last(route.points)) <= Escorts.watch_range(),
                   "#{quest_id}/#{objective_id}: #{text}"

          {"escort", {:ok, route}} ->
            assert horizontal(location.position, hd(route.points)) <= Escorts.start_range(),
                   "#{quest_id}/#{objective_id}: #{text}"
        end
      end
    end
  end

  test "anything else is the usage" do
    assert {:say, [usage], _} = Shortcuts.run([], session())
    assert usage == Shortcuts.usage()
    assert usage =~ "/c tp npc" and usage =~ "/c tp quest" and usage =~ "/c tp next"
    assert {:say, [^usage], _} = Shortcuts.run(["name", "x"], session())
  end

  describe "challenge" do
    # Pilfering Pearls (328): its map marker is WorldLocation2 19585, in Levian Bay (world 1387).
    @pearls_marker {-3502.5, -997.0, -5914.4}

    test "an id goes to the challenge's map marker" do
      assert {:go, location, text, _} = Shortcuts.run(["challenge", "328"], session())

      assert location.world_id == 1387
      {x, y, z} = location.position
      {mx, my, mz} = @pearls_marker
      assert_in_delta x, mx, 0.1
      assert_in_delta y, my, 0.1
      assert_in_delta z, mz, 0.1
      assert text =~ "(challenge 328)"
    end

    test "an unknown id and no words say so" do
      assert {:say, ["No challenge has the id 99999999."], _} =
               Shortcuts.run(["challenge", "99999999"], session())

      assert {:say, [usage], _} = Shortcuts.run(["challenge"], session())
      assert usage =~ "/c tp challenge <challenge id or title words>"
    end

    test "title words find it, and several matches give a numbered list that a number picks from" do
      assert {:say, ["No challenge title has those words in it."], _} =
               Shortcuts.run(["challenge", "zzzqq", "nothing"], session())

      assert {:go, %{world_id: 1387}, text, _} =
               Shortcuts.run(["challenge", "pilfering", "pearls"], session())

      assert text =~ "'Pilfering Pearls' (challenge 328)"

      assert {:say, [header | lines], session} = Shortcuts.run(["challenge", "the"], session())
      assert header =~ "Several challenges match. Type /c tp challenge <number>:"
      assert ["1. " <> _ | _] = lines

      assert {:go, _, text, _} = Shortcuts.run(["challenge", "1"], session)
      assert text =~ "(challenge "
    end

    test "the usage line names it" do
      assert Shortcuts.usage() =~ "/c tp challenge <challenge id or title words>"
    end
  end

  describe "built_once/3" do
    # A persistent term put or erased makes the runtime scan every process's heap: the tables are put
    # once per node, however many players ask for them at the same moment.
    test "concurrent first callers build and put the term once" do
      name = :"built_once_test_#{System.unique_integer([:positive])}"
      on_exit(fn -> :persistent_term.erase({Shortcuts, name}) end)
      builds = :counters.new(1, [])

      build = fn ->
        :counters.add(builds, 1, 1)
        Process.sleep(50)
        [1, 2, 3]
      end

      results =
        1..8
        |> Enum.map(fn _ -> Task.async(fn -> Shortcuts.built_once(name, [], build) end) end)
        |> Enum.map(&Task.await/1)

      assert Enum.uniq(results) == [[1, 2, 3]]
      assert :counters.get(builds, 1) == 1
      assert Shortcuts.built_once(name, [], build) == [1, 2, 3]
      assert :counters.get(builds, 1) == 1
    end

    test "an empty build is returned and not kept" do
      name = :"built_once_test_#{System.unique_integer([:positive])}"
      assert Shortcuts.built_once(name, %{}, fn -> %{} end) == %{}
      assert :persistent_term.get({Shortcuts, name}, :none) == :none
    end
  end
end
