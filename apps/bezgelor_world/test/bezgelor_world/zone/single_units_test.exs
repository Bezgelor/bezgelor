defmodule BezgelorWorld.Zone.SingleUnitsTest do
  @moduledoc """
  One rare at a time (`Zone.SingleUnits`): the archive the uncaptured zones come from keeps the places
  where a creature was seen, without a time, so Bugwit stood 22 times over and a quest's boss up to 11
  times. The real data of the real zones.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Paths, Store}
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Quest.{Foes, Info}
  alias BezgelorWorld.Zone.{Creatures, InstanceSupervisor, SingleUnits}

  @crimson_badlands 2_997
  @northern_wastes 1_658
  @farside 1_421
  @bugwit 56_901
  @matron 34_314
  # "Welcome Gifts" (7098): the marker of the Rime Hide Matron, WorldLocation2 26716.
  @marker {-28_025.5, -730.1, -29_238.3}

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp at(%{position: [x, y, z]}), do: {x, y, z}
  defp spawn_at(x), do: %{creature_id: 7, position: [x, 0.0, 0.0]}

  defp entry(more \\ %{}),
    do:
      Map.merge(
        %{world_id: 1, creature_id: 7, name: "A", near: nil, respawn_time_ms: nil},
        more
      )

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
    test "each entry is one spawn of its world, a quest's boss at the quest's place" do
      units = BezgelorData.SingleUnits.all()
      assert units |> Map.values() |> List.flatten() |> length() == 47

      for {world_id, entries} <- units do
        {:ok, defs, _designed} = Creatures.world_spawn_defs(world_id)
        spawns = Enum.group_by(defs, & &1.creature_id)

        for {creature_id, same} <- Enum.group_by(entries, & &1.creature_id) do
          found = Map.get(spawns, creature_id, [])
          assert length(found) == length(same), "#{hd(same).name}: #{length(found)}"

          for %{near: [_ | _] = points} = entry <- same, point <- points do
            places = Enum.flat_map(found, &Map.get(&1, :places, [&1]))
            # (a marker is a spot of a few metres or the centre of an area of up to 80 m)
            assert Enum.any?(places, &(distance(at(&1), point) < 40.0)), entry.name
          end
        end
      end
    end

    # A rare moves and is away for minutes: no step may hang on it alone. A quest that wants one unit by
    # name has it at the quest's marker (the test above).
    test "what a quest or a challenge asks for is always to be found: a moving rare is never its only target" do
      kills =
        for row <- Store.list(:quests),
            {:ok, info} <- [Info.get(Map.get(row, :id) || Map.get(row, :ID))],
            %{type: type} = objective <- info.objectives,
            type in Foes.kill_types(),
            do: {info.id, objective.count, Foes.targets(objective)}

      for {world_id, entries} <- BezgelorData.SingleUnits.all() do
        {:ok, defs, _designed} = Creatures.world_spawn_defs(world_id)
        single = MapSet.new(entries, & &1.creature_id)

        standing =
          defs
          |> Enum.reject(&MapSet.member?(single, &1.creature_id))
          |> Enum.frequencies_by(& &1.creature_id)

        others = fn targets -> targets |> Enum.map(&Map.get(standing, &1, 0)) |> Enum.sum() end

        for %{near: nil, creature_id: id, name: name} <- entries do
          for {quest, count, targets} <- kills, id in targets do
            assert others.(targets) >= count, "#{name}, quest #{quest}"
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
end
