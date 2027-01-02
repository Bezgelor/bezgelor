defmodule BezgelorWorld.Quest.PhagelabUnitsTest do
  @moduledoc """
  The units of the first two quests of the Phagelab (8155, 8156, Western Grimvault; GitHub #2453): the Caretaker, one
  Exanite Lantern and fourteen enemies.

  The steps of both quests have one marker, WorldLocation2 33429: the way into the lab, a pad in Bio-Mech Facility Alpha.
  The rules stood all sixteen round it, on the pad every player of "Down into the Phagelabs" (8164) steps on. A recording
  of the live game (https://www.youtube.com/watch?v=Lrd1_zXyoVw) has the Caretaker in the Divergence (1:50 to 2:36, on
  WorldLocation2 34780) and the lantern and the enemies in the first hall of the Phagelab (3:16 to 4:18).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{IdleWander, Store}
  alias BezgelorWorld.{DesignedSpawns, HoloCrypt, Teleporters}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  @world 1061
  @into_the_phagelabs 8164
  @protected_light 8155
  @shadows_over_eldan 8156

  @caretaker 41_405
  @lantern 41_696
  # Objective 16088, eight of the corrupted canimids; objective 14753, eight of the lab's own.
  @canimids %{50_457 => 4, 50_458 => 4}
  @keepers %{41_977 => 2, 41_991 => 1, 52_072 => 1, 62_248 => 1, 62_249 => 1}
  @instigator 62_249

  @divergence 2299
  @phagelab 2819
  # WorldLocation2 rows: his place, the landing in the lab, the door of its first hall and the ways on from the hall.
  @his_place 34_780
  @landing 33_464
  @hall_door 35_244
  @ways_on [35_245, 35_246]

  @dominion 166
  @exile 167

  defp units(quests \\ [@protected_light, @shadows_over_eldan]),
    do: Enum.filter(DesignedSpawns.for_world(@world), &(&1.quest_id in quests))

  defp enemies, do: Enum.reject(units(), &(&1.creature_id in [@caretaker, @lantern]))

  defp marker(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance([x, y, z], to), do: distance({x, y, z}, to)

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # Where a unit may walk (`idle_wander.json`), nil for who stands, and the places and bends of all its ways.
  defp walk(s), do: IdleWander.get(@world, s.creature_id, List.to_tuple(s.position))

  defp points(walk, {x, y, z}) do
    for offsets <- [walk.places | Enum.map(walk.legs, &elem(&1, 2))],
        [dx, dy, dz] <- offsets |> Tuple.to_list() |> Enum.chunk_every(3),
        do: {x + dx / 100, y + dy / 100, z + dz / 100}
  end

  defp within?(nil, _zone), do: false
  defp within?(zone, zone), do: true

  defp within?(id, zone) do
    {:ok, row} = Store.get(:zones, id)
    within?(row.parent_zone_id, zone)
  end

  defp spawned(spawn_def) do
    {1, cs} = Creatures.load_spawns(Creatures.new(@world), spawns: [spawn_def])
    [c] = Map.values(cs.creatures)
    c
  end

  defp aggro(c, faction, place) do
    player = %{alive?: true, position: place, hit_radius: 0.5, level: 50, faction: faction}
    CreatureCombat.aggro_target(c, %{1 => player}, c.entity.position)
  end

  describe "where they stand" do
    test "#2453: none of them stands on a pad of the way into the Phagelab" do
      pads = for t <- Teleporters.for_world(@world), @into_the_phagelabs in t.quests, do: t
      assert length(pads) == 4

      # A pad takes who comes within its radius, and lets go of them a margin further out.
      reach = Teleporters.radius() + Teleporters.rearm_margin()

      for t <- pads, s <- units() do
        away = distance(s.position, t.position)

        assert away > reach,
               "creature #{s.creature_id} stands #{Float.round(away, 1)} m from the pad #{t.id}"
      end
    end

    test "#2453: nobody who walks about comes near a pad or where it sets a player down" do
      spots =
        for %{quests: quests} = t <- Teleporters.for_world(@world),
            @into_the_phagelabs in quests,
            spot <- [t.position, t.to_pad, t.to && t.to.position],
            spot != nil,
            do: spot

      assert length(Enum.uniq(spots)) >= 4

      walks = for s <- units(), walk = walk(s), do: {s, walk}
      assert walks != []

      for {s, walk} <- walks, point <- points(walk, List.to_tuple(s.position)), spot <- spots do
        away = distance(point, spot)

        assert away > 40.0,
               "creature #{s.creature_id} walks from #{inspect(s.position)} to #{Float.round(away, 1)} m from #{inspect(spot)}"
      end
    end

    test "#2453: the Caretaker stands at his place in the Divergence, turned as its row is" do
      assert [caretaker] = Enum.filter(units(), &(&1.creature_id == @caretaker))
      assert distance(caretaker.position, marker(@his_place)) < 0.1
      assert caretaker.area_id == @divergence

      {:ok, row} = Store.get_world_location(@his_place)
      [yaw | _] = caretaker.rotation
      assert_in_delta yaw, 2 * :math.atan2(row.facing1, row.facing3), 0.001
    end

    test "#2453: the lantern and the enemies stand in the Phagelab, away from where a player arrives" do
      in_the_lab = Enum.reject(units(), &(&1.creature_id == @caretaker))

      assert Enum.frequencies_by(in_the_lab, & &1.creature_id) ==
               Map.merge(@canimids, @keepers) |> Map.put(@lantern, 1)

      for s <- in_the_lab do
        what = "creature #{s.creature_id} at #{inspect(s.position)}"
        assert within?(s.area_id, @phagelab), "#{what} is in zone #{s.area_id}"
        assert distance(s.position, marker(@landing)) > 40.0, "#{what} waits at the landing"
      end
    end

    test "the Phagelab Instigator, an enemy for a group, stands off the way through the hall" do
      assert [boss] = Enum.filter(units(), &(&1.creature_id == @instigator))

      for id <- [@landing, @hall_door | @ways_on],
          do:
            assert(
              distance(boss.position, marker(id)) > 60.0,
              "it stands at WorldLocation2 #{id}"
            )
    end
  end

  describe "the enemies" do
    test "attack on sight" do
      assert length(enemies()) == 14

      for spawn_def <- enemies(), faction <- [@exile, @dominion] do
        c = spawned(spawn_def)
        {x, y, z} = c.entity.position
        what = "#{spawn_def.creature_id} at #{inspect(c.entity.position)}"

        refute CreatureCombat.holds_fire?(c), "#{what} holds its fire"
        assert aggro(c, faction, {x + 3.0, y, z}) == 1, "#{what} lets a player pass"
      end
    end

    test "#2453: leave alone who arrives by a pad or wakes at the Holo-Crypt" do
      pads = for t <- Teleporters.for_world(@world), t.to.world_id == @world, do: t.to.position

      for spawn_def <- enemies(), faction <- [@exile, @dominion] do
        c = spawned(spawn_def)
        died = %{world_id: @world, position: c.entity.position, faction_id: faction}
        assert {:ok, crypt, _} = HoloCrypt.open_world(died)

        for place <- [crypt.position | pads] do
          assert aggro(c, faction, place) == nil,
                 "#{spawn_def.creature_id} at #{inspect(c.entity.position)} attacks who arrives at #{inspect(place)}"
        end
      end
    end
  end

  describe "the quests" do
    setup do
      id = 76_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      {:ok, id: id}
    end

    defp save(id, quest, state, objectives) do
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })
    end

    defp quest(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest])

    defp start(id, at) do
      zone =
        start_zone(world_id: @world, instance_id: 870_000 + System.unique_integer([:positive]))

      guid =
        enter(zone, connection(),
          id: id,
          position: at,
          character: [level: 50],
          health: 10_000_000
        )

      collect_packets(200)
      {zone, guid}
    end

    test "#2453: the Caretaker in the Divergence takes 8164 in and gives 8155, 8156 and 8157", %{
      id: id
    } do
      save(id, @into_the_phagelabs, 2, [1])
      {zone, guid} = start(id, marker(@his_place))

      Instance.quest_complete(zone, guid, @into_the_phagelabs, 0, false)

      assert eventually(fn -> match?(%{state: 3}, quest(id, @into_the_phagelabs)) end, 5_000),
             "8164 is not handed in to the Caretaker"

      for next <- [@protected_light, @shadows_over_eldan, 8157] do
        Instance.quest_accept(zone, guid, next)

        assert eventually(fn -> match?(%{state: 1}, quest(id, next)) end, 5_000),
               "the Caretaker does not give #{next}"
      end
    end

    test "the lantern does a step of 8155, and the enemies those of 8156", %{id: id} do
      save(id, @into_the_phagelabs, 3, [1])
      save(id, @protected_light, 1, [0])
      save(id, @shadows_over_eldan, 1, [560, 0])
      [lantern] = Enum.filter(units(), &(&1.creature_id == @lantern))
      at = List.to_tuple(lantern.position)
      {zone, guid} = start(id, at)

      # Both steps count in thousandths, and a strong enemy for more than a weak one (`Quest.KillCredit`): the eight canimids do
      # 44% of theirs, and come back after a minute, so the rest is done already; the six of the lab's own do the other.
      for {creatures, index} <- Enum.with_index([@canimids, @keepers]) do
        for {creature, count} <- creatures do
          assert found = creatures_of(zone, creature, at, 120.0)
          assert length(found) == count, "#{length(found)} of creature #{creature}"
          for c <- found, do: damage(zone, c.entity.guid, guid, 100_000_000)
        end

        assert eventually(
                 fn -> Enum.at(quest(id, @shadows_over_eldan).objectives, index) == 1000 end,
                 5_000
               ),
               "step #{index}: #{inspect(quest(id, @shadows_over_eldan).objectives)}"
      end

      assert [unit] = creatures_of(zone, @lantern, at, 5.0)
      Instance.activate_unit(zone, guid, unit.entity.guid)

      assert eventually(fn -> quest(id, @protected_light).objectives == [1] end, 10_000),
             "the lantern counts nothing: #{inspect(quest(id, @protected_light).objectives)}"
    end
  end
end
