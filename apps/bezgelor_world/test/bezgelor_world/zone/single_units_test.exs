defmodule BezgelorWorld.Zone.SingleUnitsTest do
  @moduledoc """
  One rare at a time (`Zone.SingleUnits`): the archive the uncaptured zones come from keeps the places
  where a creature was seen, without a time, so Bugwit stood 22 times over and a quest's boss up to 11
  times. The real data of the real zones.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Names, Paths, Store}
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Quest.{Foes, Info, QuestLog, Relations, TaskHandIn}
  alias BezgelorWorld.{DesignedSpawns, TeleportShortcuts}
  alias BezgelorWorld.Zone.{Creatures, InstanceSupervisor, SingleUnits}

  @crimson_badlands 2_997
  @northern_wastes 1_658
  @farside 1_421
  @bugwit 56_901
  @matron 34_314
  @empress 35_974
  @dreglord 36_155
  @kurg 45_662
  @whitevale 51
  @warmonger 24_282
  # "Buried Shinies" (8778): the mound its step before the kill has players dig up.
  @dirt_mound 45_667
  # QuestObjective type KillCreature.
  @kill_creature 2
  # Quest2 type of a task, which the client offers without a giver.
  @task 11
  # "Welcome Gifts" (7098): the marker of the Rime Hide Matron, WorldLocation2 26716.
  @marker {-28_025.5, -730.1, -29_238.3}

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp at(%{position: [x, y, z]}), do: {x, y, z}
  defp spawn_at(x), do: %{creature_id: 7, position: [x, 0.0, 0.0]}

  defp entry(more \\ %{}),
    do:
      Map.merge(
        %{
          world_id: 1,
          creature_id: 7,
          name: "A",
          near: nil,
          out_of_reach: [],
          respawn_time_ms: nil
        },
        more
      )

  # Every place the spawn data has for a creature.
  defp raw_places(creature_id), do: Enum.map(Store.get_spawns_for_creature(creature_id), &at/1)

  # Every place a unit of the creature can stand at, by the world's spawn list.
  defp unit_places(world_id, creature_id) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world_id)

    for %{creature_id: ^creature_id} = found <- defs,
        place <- Map.get(found, :places, [found]),
        do: at(place)
  end

  defp entries, do: BezgelorData.SingleUnits.all() |> Map.values() |> List.flatten()

  # The kill steps of all quests somebody can take: `{quest id, objective, creature ids}`.
  defp kill_steps do
    for row <- Store.list(:quests),
        {:ok, info} <- [Info.get(Map.get(row, :id) || Map.get(row, :ID))],
        not cut?(info),
        %{type: type} = objective <- info.objectives,
        type in Foes.kill_types(),
        do: {info.id, objective, Foes.targets(objective)}
  end

  # A quest that was cut from the game: no creature gives it or takes it in, no call and no item brings it, the server
  # does not hand it out as a task, and the client has no title for it. Nobody can take one, so its steps say nothing
  # about what must stand in the world.
  defp cut?(info) do
    Relations.givers(info.id) == [] and Relations.receivers(info.id) == [] and
      not QuestLog.call_quest?(info.id) and Info.starter_items(info) == [] and
      not (Info.field(info, :type) == @task and TaskHandIn.offered?(info)) and
      Names.text(Info.field(info, :localizedTextIdTitle)) == nil
  end

  # A map marker of the client: its point and how far around it the client draws it.
  defp marker(id) do
    {:ok, row} = Store.get_world_location(id)
    {{row.position0, row.position1, row.position2}, row.radius}
  end

  # All of one creature in the zone, wherever they stand.
  defp units(zone, creature_id), do: creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0)

  defp open_zone(world_id),
    do: start_zone(world_id: world_id, instance_id: 860_000 + System.unique_integer([:positive]))

  # Its respawn timer, now (the real one takes a minute or more).
  defp come_back({world_id, instance_id}, guid) do
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
    send(pid, {:respawn_creature, guid})
    :sys.get_state(pid)
  end

  defp kill(zone, creature) do
    {x, y, z} = creature.entity.position
    beside = {x + 3.0, y, z}
    id = 86_000 + System.unique_integer([:positive])
    player = enter(zone, connection(), id: id, position: beside, character: [level: 50])
    assert {:ok, :killed, _} = damage(zone, creature.entity.guid, player, 100_000_000)
    beside
  end

  describe "the rule" do
    test "all places of a creature become one spawn, other creatures stay" do
      other = %{creature_id: 8, position: [5.0, 0.0, 0.0]}
      defs = [spawn_at(0.0), other, spawn_at(50.0)]
      assert [^other, unit] = SingleUnits.one_each(defs, 1, [entry()])
      assert unit.places == [spawn_at(0.0), spawn_at(50.0)]
      assert SingleUnits.start(unit).position in [[0.0, 0.0, 0.0], [50.0, 0.0, 0.0]]
    end

    test "a marker picks the closest place, two entries give two units" do
      defs = for x <- [0.0, 50.0, 100.0], do: spawn_at(x)
      one = entry(%{near: [{45.0, 0.0, 0.0}], respawn_time_ms: 60_000})
      two = entry(%{near: [{1.0, 0.0, 0.0}, {99.0, 0.0, 0.0}]})
      assert [fixed, moving] = SingleUnits.one_each(defs, 1, [one, two])
      assert fixed == Map.put(spawn_at(50.0), :respawn_time_ms, 60_000)
      assert SingleUnits.start(fixed) == fixed
      assert moving.places == [spawn_at(0.0), spawn_at(100.0)]
    end

    test "a place no player can get to is left out, but never the last one" do
      defs = for x <- [0.0, 50.0, 100.0], do: spawn_at(x)
      treetop = entry(%{out_of_reach: [{50.2, 0.0, 0.0}]})
      assert [%{places: places}] = SingleUnits.one_each(defs, 1, [treetop])
      assert places == [spawn_at(0.0), spawn_at(100.0)]

      two = entry(%{out_of_reach: [{0.0, 0.0, 0.0}, {50.0, 0.0, 0.0}]})
      assert SingleUnits.one_each(defs, 1, [two]) == [spawn_at(100.0)]
      all = entry(%{out_of_reach: [{0.0, 0.0, 0.0}, {50.0, 0.0, 0.0}, {100.0, 0.0, 0.0}]})
      assert SingleUnits.one_each(defs, 1, [all]) == [spawn_at(0.0)]
    end

    test "it moves on, and not to a player's side while another place is free" do
      places = for x <- [0.0, 50.0, 100.0], do: spawn_at(x)
      unit = Map.put(hd(places), :places, places)
      next = fn players -> hd(SingleUnits.next(unit, players).position) end

      for _ <- 1..20 do
        assert next.([]) in [50.0, 100.0]
        assert next.([{52.0, 0.0, 0.0}]) == 100.0
        # Players at both others: where it was. Players everywhere: it comes back all the same.
        assert next.([{52.0, 0.0, 0.0}, {98.0, 0.0, 0.0}]) == 0.0
        assert next.([{1.0, 0.0, 0.0}, {52.0, 0.0, 0.0}, {98.0, 0.0, 0.0}]) in [50.0, 100.0]
      end

      # It keeps its places from life to life.
      assert SingleUnits.next(unit, []).places == places
    end
  end

  describe "the list" do
    test "each entry is one spawn of its world" do
      units = BezgelorData.SingleUnits.all()
      assert units |> Map.values() |> List.flatten() |> length() == 46

      for {world_id, entries} <- units do
        {:ok, defs, _designed} = Creatures.world_spawn_defs(world_id)
        spawns = Enum.frequencies_by(defs, & &1.creature_id)

        for {creature_id, same} <- Enum.group_by(entries, & &1.creature_id),
            do: assert(Map.get(spawns, creature_id) == length(same), hd(same).name)
      end
    end

    # The places left out were checked against the client's own ground and props.
    test "no unit stands at a place out of reach, and each such place is one of the spawn data" do
      left_out = for entry <- entries(), point <- entry.out_of_reach, do: {entry, point}
      assert left_out != []

      for {%{creature_id: id, name: name} = entry, point} <- left_out do
        assert Enum.any?(raw_places(id), &(distance(&1, point) < 1.0)), name
        refute Enum.any?(unit_places(entry.world_id, id), &(distance(&1, point) < 1.0)), name
      end
    end

    # The quest's own markers, from the client's tables (the file's points are not read here): those of the
    # objective on the map, and where its arrow points (QuestDirection). A marker is a spot or the centre of
    # an area, and no other place of the spawn data is closer to it.
    test "a quest's boss stands at a marker of each quest that wants it by name" do
      steps = kill_steps()

      for {id, [%{name: name, world_id: world_id} | _]} <-
            entries() |> Enum.filter(& &1.near) |> Enum.group_by(& &1.creature_id),
          # (the one without a marker and the one on a patrol: the next tests)
          id not in [@kurg, @warmonger] do
        named =
          for {quest, %{type: @kill_creature, data: ^id, count: 1} = step, _} <- steps,
              do: {quest, step.locations ++ step.direction}

        assert named != [], name
        places = unit_places(world_id, id)

        marked =
          for {quest, locations} <- named, {spot, radius} <- Enum.map(locations, &marker/1) do
            closest = Enum.min_by(raw_places(id), &distance(&1, spot))

            if closest in places and distance(closest, spot) <= max(radius, 15.0),
              do: {quest, closest}
          end

        for {quest, _} <- named,
            do: assert(List.keymember?(marked, quest, 0), "#{name}, #{quest}")

        # And it stands nowhere else.
        for place <- places, do: assert(List.keymember?(marked, place, 1), name)
      end
    end

    test "Keyuri's Kurg, whose quest marks nothing, stands at the mound players dig up before" do
      [mound | _] =
        for {@farside, defs} <- DesignedSpawns.all(),
            %{creature_id: @dirt_mound} = d <- defs,
            do: at(d)

      closest = Enum.min_by(raw_places(@kurg), &distance(&1, mound))
      assert unit_places(@farside, @kurg) == [closest]
    end

    # Issue #5050: the captures have the robot that patrols the Blasted Fields (objective 8603 wants one) on its
    # route, and twice more in a fight beside that route, hurt and without one. Those two stood there in a stack.
    test "one Dominion Warmonger, the one on patrol" do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(@whitevale)
      assert length(raw_places(@warmonger)) == 3
      assert [%{patrol_path_id: 14_721} = unit] = Enum.filter(defs, &(&1.creature_id == @warmonger))
      refute Map.has_key?(unit, :places)
      wanted = for {_, %{data: @warmonger, count: count}, _} <- kill_steps(), do: count
      assert wanted != [] and Enum.all?(wanted, &(&1 == 1))
    end

    # A rare moves and is away for minutes: no step may hang on it alone. The quest boss that moves, the Toxic
    # Empress, is the only target of its step: it is back within a minute, at a spot the quest marks (the test above).
    test "what a quest or a challenge asks for is always to be found: a moving unit is its only target only when it is back at a marker in 60 s" do
      steps = kill_steps()

      for {world_id, entries} <- BezgelorData.SingleUnits.all() do
        {:ok, defs, _designed} = Creatures.world_spawn_defs(world_id)
        single = MapSet.new(entries, & &1.creature_id)

        standing =
          defs
          |> Enum.reject(&MapSet.member?(single, &1.creature_id))
          |> Enum.frequencies_by(& &1.creature_id)

        others = fn targets -> targets |> Enum.map(&Map.get(standing, &1, 0)) |> Enum.sum() end

        for %{creature_id: id, places: [_, _ | _]} = unit <- defs do
          name = Enum.find(entries, &(&1.creature_id == id)).name
          boss? = id == @empress
          if boss?, do: assert(Enum.all?(unit.places, &(&1.respawn_time_ms == 60_000)), name)

          for {quest, objective, targets} <- steps, id in targets do
            assert others.(targets) >= objective.count or (boss? and objective.count == 1),
                   "#{name}, quest #{quest}"
          end

          for group <- Challenge.creature_groups(id) do
            assert others.(Paths.target_group_creatures(group)) >= 10,
                   "#{name}, challenge group #{group}"
          end
        end
      end
    end

    test "the Custodian of Bio-Dome 3 keeps both: one in each faction's matrix (7922, 7997)" do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(@farside)
      assert Enum.count(defs, &(&1.creature_id == 38_116)) == 2
    end
  end

  describe "a rare in its zone" do
    test "one Bugwit in each instance, who comes back at another of his places" do
      zones = [open_zone(@crimson_badlands), open_zone(@crimson_badlands)]
      for zone <- zones, do: assert([_one] = units(zone, @bugwit))

      [zone, other] = zones
      [first] = units(zone, @bugwit)
      [untouched] = units(other, @bugwit)
      beside = kill(zone, first)
      come_back(zone, first.entity.guid)

      assert [second] = units(zone, @bugwit)
      assert second.ai.state != :dead
      assert second.entity.health == second.entity.max_health
      assert second.entity.position != first.entity.position
      assert second.spawn_position == second.entity.position
      # Not beside the player who stands where he fell.
      assert distance(second.entity.position, beside) > 15.0
      # The other instance's is its own.
      assert [%{entity: %{position: same}}] = units(other, @bugwit)
      assert same == untouched.entity.position

      # And again: a second life is worth as much as the first.
      kill(zone, second)
      come_back(zone, second.entity.guid)
      assert [%{ai: %{state: state}, entity: %{position: third}}] = units(zone, @bugwit)
      assert state != :dead
      assert third != second.entity.position
      assert script_errors(zone) == []
    end

    # Nothing about it is kept: a zone that starts again draws a place, as at its first start.
    test "after a restart of the server one stands there, alive, though it lay dead before" do
      {world_id, instance_id} = zone = open_zone(@crimson_badlands)
      [bugwit] = units(zone, @bugwit)
      kill(zone, bugwit)
      assert [%{ai: %{state: :dead}}] = units(zone, @bugwit)

      :ok = InstanceSupervisor.stop_instance(world_id, instance_id)
      ^zone = start_zone(world_id: world_id, instance_id: instance_id)
      assert [%{ai: %{state: state}} = again] = units(zone, @bugwit)
      assert state != :dead
      assert again.entity.health == again.entity.max_health
      assert again.spawn_def.places == bugwit.spawn_def.places
    end
  end

  describe "a quest's boss in its zone" do
    test "one Rime Hide Matron at the quest's marker, back there after 60 s" do
      zone = open_zone(@northern_wastes)
      assert [matron] = units(zone, @matron)
      assert distance(matron.entity.position, @marker) < 5.0
      assert matron.spawn_def.respawn_time_ms == 60_000

      kill(zone, matron)
      come_back(zone, matron.entity.guid)
      assert [%{ai: %{state: state}, entity: %{position: position}}] = units(zone, @matron)
      assert state != :dead
      assert position == matron.entity.position
    end
  end

  describe "a tester's travel (`/c tp npc`, `/c tp next`)" do
    defp session({world_id, instance_id}, position),
      do: %{world_id: world_id, instance_id: instance_id, entity: %{position: position}}

    # Two metres in front of it, by the terrain's height or a little above.
    defp beside?(location, position), do: distance(location.position, position) < 5.0

    test "leads to the one Bugwit that stands, not to the nearest place he was seen at" do
      zone = open_zone(@crimson_badlands)
      [bugwit] = units(zone, @bugwit)

      for place <- raw_places(@bugwit) do
        assert {:go, location, "To Bugwit" <> _, _} =
                 TeleportShortcuts.to_npc(@bugwit, session(zone, place))

        assert beside?(location, bugwit.entity.position)
      end

      kill(zone, bugwit)
      come_back(zone, bugwit.entity.guid)
      [again] = units(zone, @bugwit)

      assert {:go, location, _, _} =
               TeleportShortcuts.to_npc(@bugwit, session(zone, bugwit.entity.position))

      assert beside?(location, again.entity.position)
    end

    test "leads to a boss's fixed place from every place it was seen at" do
      for {world_id, id} <- [{@crimson_badlands, @dreglord}, {@farside, @kurg}] do
        [fixed] = unit_places(world_id, id)

        for place <- raw_places(id) do
          assert {:go, location, _, _} =
                   TeleportShortcuts.to_npc(id, session({world_id, 1}, place))

          assert beside?(location, fixed)
        end
      end
    end

    # "Buried Shinies" (8778) marks no place for the kill, "Infiltrator's Demise" (7438) only by its arrow.
    test "leads to the fixed place for a step without a map marker" do
      for {quest, world_id, id} <- [{8778, @farside, @kurg}, {7438, @crimson_badlands, @dreglord}] do
        {:ok, info} = Info.get(quest)
        index = Enum.find_index(info.objectives, &(id in Foes.targets(&1)))
        [fixed] = unit_places(world_id, id)
        far = Enum.max_by(raw_places(id), &distance(&1, fixed))
        me = %{world_id: world_id, instance_id: 1, position: far}

        assert {:ok, place} = TeleportShortcuts.place_of(quest, {:objective, index}, me)
        assert beside?(place, fixed)
      end
    end
  end
end
