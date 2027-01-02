defmodule BezgelorWorld.Quest.UnitsAtSightingsTest do
  @moduledoc """
  Designed quest units that stood 14 to 926 m from where players of the live game saw them (`jabbithole_positions.json`,
  medians of whole metres), because the rules had only a marker or a neighbouring quest to go by, and nothing in the
  client speaks for the old place. Also GitHub #1305 (reports 404, 724, 1892, 2464, 3154, 3224), "Miner Cutoff" (5357):
  its bomb spots, a disc the client makes for a wall, stood upright in the open round each drill, sunk to the middle,
  and one of Chuck's could not be found.

  Places: `tools/designed_spawns/generate.py` (`CORRECTED_PLACES`). The units the archive's own places stand are
  `BezgelorWorld.Quest.UnitsWhereSeenTest`'s.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Terrain
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Creatures, VisibilityGates}

  # Worlds 22, 51 and 1061 load thousands of spawns.
  @moduletag timeout: 240_000

  # {world, creature, quest, what}: one unit each.
  @moved [
    {22, 30_899, 6639, "Crate of Eldan Technology"},
    {51, 46_605, 8813, "Felis Gladedancer"},
    {51, 35_865, 3769, "Mercenary Grimdred"},
    {22, 12_015, 5916, "Scientist Gim"},
    {51, 56_681, 9257, "Farmer Fieldstar"},
    {1061, 60_163, 9149, "Dipswitch's Recycled Torso"},
    {1061, 60_164, 9161, "Override's Recycled Torso"},
    {22, 26_917, 6037, "Abandoned Coins"},
    {1061, 53_538, 9110, "Judge Amberglow"},
    {1061, 53_540, 9110, "Judge Brrko"},
    {1061, 53_445, 9110, "Judge Vew"},
    {1061, 53_541, 9110, "Judge Johnn"},
    {1061, 60_197, 9110, "Emceebot Devin"}
  ]
  # Not on the terrain: the crate lies in a cave, the coins on a table.
  @off_terrain [30_899, 26_917]

  # "Miner Cutoff": bomb spot => {its step, the four places the archive has for it}: whole metres of x and z with the fraction
  # cut off (Datacube creatures 2693, 2705, 2676); two places a metre apart are one.
  @miner_cutoff 5357
  @bombs %{
    45_043 => {0, [{2296, -638}, {2309, -622}, {2314, -653}, {2320, -643}]},
    45_046 => {1, [{2477, -496}, {2468, -496}, {2492, -479}, {2477, -514}]},
    45_047 => {2, [{2531, -360}, {2532, -368}, {2546, -361}, {2520, -362}]}
  }

  setup do
    id = 78_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  for {world, creature, quest, what} <- @moved do
    test "#{what} (#{creature}, quest #{quest}) stands where it was seen" do
      assert [unit] = designed(unquote(world), unquote(creature), unquote(quest))
      seen = seen(unquote(world), unquote(creature), unquote(quest))

      assert distance(unit.position, seen) < 2.0,
             "#{inspect(unit.position)} is #{distance(unit.position, seen)} m from #{inspect(seen)}"
    end
  end

  @tag :terrain
  test "those that stand on the terrain have their feet on it" do
    for {world, creature, quest, what} <- @moved, creature not in @off_terrain do
      [%{position: [x, y, z]}] = designed(world, creature, quest)
      assert_in_delta y, Terrain.height_at(world, x, z), 0.5, what
    end
  end

  test "Felis Gladedancer and her ghost stand in one place, and a player sees one of them" do
    felis = 46_605
    ghost = 46_666

    zone = %{
      creatures: %{0 => %{entity: %{creature_id: felis}}, 1 => %{entity: %{creature_id: ghost}}}
    }

    gates = Map.new([felis, ghost], &{&1, VisibilityGates.gate(&1)})
    assert Enum.all?(Map.values(gates))

    hidden = &VisibilityGates.hidden(zone, gates, &1)

    assert hidden.(QuestLog.new([])) == MapSet.new([1])

    for state <- [:accepted, :achieved, :completed] do
      log =
        QuestLog.new([
          %{id: 8813, state: QuestLog.state(state), flags: 0, objectives: [], reset: nil}
        ])

      assert MapSet.size(hidden.(log)) == 1, "#{state}: #{inspect(hidden.(log))}"
    end
  end

  describe "Miner Cutoff (5357, #1305)" do
    test "each of the twelve hangs where it was seen, off the ground, one for each place" do
      for {bomb, {_step, seen}} <- @bombs do
        spots = designed(51, bomb, @miner_cutoff)
        assert length(spots) == 4

        # Without it the client sets a unit down on what is under it.
        assert Enum.all?(spots, & &1.keep_height)

        for {x, z} <- seen do
          assert [_] =
                   Enum.filter(spots, fn %{position: [a, _, b]} ->
                     # the middle of the square metre
                     abs(a - (x + 0.5)) < 1.6 and abs(b - (z - 0.5)) < 1.6
                   end),
                 "bomb spot #{bomb} at #{inspect({x, z})}"
        end
      end
    end

    @tag :terrain
    test "none is sunk into the ground, and a player reaches each" do
      for {bomb, _} <- @bombs, s <- designed(51, bomb, @miner_cutoff) do
        [x, y, z] = s.position
        turn = hd(s.rotation)

        # (a step out from the wall, where the player stands: the ground rises to the solar generator of Alice's second)
        over = y - Terrain.height_at(51, x - :math.sin(turn), z - :math.cos(turn))
        assert over > 1.0 and over < 3.5, "#{bomb} at #{inspect({x, y, z})} is #{over} m up"
      end
    end

    test "a player on the ground before them uses all twelve, and the quest is achieved", %{
      id: id
    } do
      accept(id, @miner_cutoff, [0, 0, 0])
      zone = zone(51)
      [%{position: [x, y, z]} | _] = designed(51, 45_043, @miner_cutoff)
      guid = enter(zone, connection(), id: id, position: {x, y - 2.0, z}, character: dominion(23))

      # (the drill sites have enemies, and the player stands among them for a minute)
      :ok =
        Instance.update_entity(zone, guid, &%{&1 | health: 50_000_000, max_health: 50_000_000})

      for {bomb, {step, _seen}} <- @bombs do
        spots = for s <- designed(51, bomb, @miner_cutoff), do: {s.position, hd(s.rotation)}

        for {{[x, y, z], turn}, n} <- Enum.with_index(spots, 1) do
          assert [%{entity: %{guid: unit}}] = creatures_of(zone, bomb, {x, y, z}, 1.0)

          # A step out from the wall, on the ground.
          Instance.player_moved(
            zone,
            guid,
            {x - :math.sin(turn), y - 2.0, z - :math.cos(turn)},
            nil
          )

          Instance.activate_unit(zone, guid, unit, :cast)

          assert eventually(fn -> count(id, @miner_cutoff, step) == n end, 8_000),
                 "bomb spot #{n} of #{bomb} did not count"
        end
      end

      assert eventually(
               fn ->
                 MemoryStore.dump(id).quests[@miner_cutoff].state == QuestLog.state(:achieved)
               end,
               8_000
             )
    end
  end

  test "the coins on the table count for Firewalker SOS (6037)", %{id: id} do
    accept(id, 6037, [1, 0])
    use_each(zone(22), id, 6037, 1, [{22, 26_917}], dominion(12))
  end

  test "each torso counts for its quest (9149, 9161)", %{id: id} do
    zone = zone(1061)
    accept(id, 9161, [0, 0, 0, 0, 0])
    use_each(zone, id, 9161, 2, [{1061, 60_164}], exile(50))

    other = id + 1_000_000
    on_exit(fn -> MemoryStore.reset(other) end)
    accept(other, 9149, [0, 0, 0, 0, 0])
    use_each(zone, other, 9149, 2, [{1061, 60_163}], dominion(50))
  end

  test "the four judges and Emceebot Devin count for Cuisine Commando (9110)", %{id: id} do
    accept(id, 9110, [1, 1, 1, 1, 1, 0])
    units = for c <- [53_538, 53_540, 53_445, 53_541, 60_197], do: {1061, c}
    use_each(zone(1061), id, 9110, 5, units, exile(50))
  end

  # -- helpers --------------------------------------------------------------------------------

  # The player stands a metre from each unit in turn and uses it: the step counts one more.
  defp use_each(zone, id, quest, step, units, character) do
    [{world, first} | _] = units
    [%{position: [x, y, z]}] = designed(world, first, quest)
    guid = enter(zone, connection(), id: id, position: {x + 1.0, y, z}, character: character)

    for {{world, creature}, n} <- Enum.with_index(units, 1) do
      [%{position: [x, y, z]}] = designed(world, creature, quest)
      assert [%{entity: %{guid: unit}}] = creatures_of(zone, creature, {x, y, z}, 1.0)
      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
      Instance.activate_unit(zone, guid, unit, :cast)

      assert eventually(fn -> count(id, quest, step) == n end, 8_000),
             "#{creature} did not count for #{quest}"
    end
  end

  defp designed(world, creature, quest),
    do:
      Enum.filter(
        DesignedSpawns.for_world(world),
        &(&1.creature_id == creature and &1.quest_id == quest)
      )

  defp seen(world, creature, quest) do
    rows =
      Path.join(Application.app_dir(:bezgelor_data, "priv/data"), "jabbithole_positions.json")
      |> File.read!()
      |> Jason.decode!()

    assert [%{"position" => seen}] =
             Enum.filter(
               rows["positions"],
               &(&1["world_id"] == world and &1["creature_id"] == creature and
                   &1["quest_id"] == quest)
             )

    seen
  end

  defp exile(level), do: [level: level, faction_id: 167]
  defp dominion(level), do: [level: level, faction_id: 166]

  defp zone(world),
    do: start_zone(world_id: world, instance_id: 880_000 + System.unique_integer([:positive]))

  defp accept(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp count(id, quest, step),
    do: Enum.at(MemoryStore.dump(id).quests[quest].objectives, step)

  defp distance([x1, y1, z1], [x2, y2, z2]),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
