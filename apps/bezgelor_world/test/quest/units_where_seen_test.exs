defmodule BezgelorWorld.Quest.UnitsWhereSeenTest do
  @moduledoc """
  The quest units of the table stand where the Jabbithole archive's users saw them
  (`jabbithole_quest_places.json`, `tools/ground_truth/quest_places.py`), not on a ring round the step's marker
  (GitHub #3788: the jars of A Farmer's Secret..., 6198, stood in a circle).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Creatures

  @data Path.expand("../../../bezgelor_data/priv/data", __DIR__)
  @quest 6198
  @jar 27_499

  setup_all do
    read = fn name -> @data |> Path.join(name) |> File.read!() |> Jason.decode!() end

    %{
      table: read.("jabbithole_quest_places.json")["units"],
      spawns: read.("designed_spawns.json")["spawns"]
    }
  end

  test "every unit placed by the archive stands on a place the archive has for it", %{
    table: table,
    spawns: spawns
  } do
    placed = Enum.filter(spawns, &seen?/1)
    assert length(placed) > 250

    for s <- placed do
      assert unit = Enum.find(table, &(key(&1) == key(s))),
             "#{inspect(key(s))} is not in the table"

      nearest = unit["places"] |> Enum.map(&distance(&1, s["position"])) |> Enum.min()

      # beside it when another quest's unit was seen in the same square metre
      reach = if s["basis"] =~ "beside the unit of another quest", do: 1.4, else: 0.01
      assert nearest <= reach, "#{inspect(key(s))} stands #{nearest} from its nearest place"
      assert s["provenance"] == "reference"
    end
  end

  test "no two of them stand in one place, nor on another designed unit", %{spawns: spawns} do
    by_world = Enum.group_by(spawns, & &1["world_id"])

    for s <- spawns, seen?(s) do
      near =
        Enum.count(
          by_world[s["world_id"]],
          &(distance(&1["position"], s["position"]) < 1.0 and not trapped?(&1, s))
        )

      assert near == 1, "#{inspect(key(s))} at #{inspect(s["position"])}"
    end
  end

  test "units that walk are no more than the quest's steps count", %{table: table, spawns: spawns} do
    walkers = for u <- table, not u["stands_still"], into: MapSet.new(), do: key(u)
    placed = Enum.filter(spawns, &(seen?(&1) and key(&1) in walkers))
    assert placed != []

    for {quest, units} <- Enum.group_by(placed, & &1["quest_id"]) do
      {:ok, info} = BezgelorWorld.Quest.Info.get(quest)
      most = info.objectives |> Enum.map(& &1.count) |> Enum.max()

      assert length(units) <= min(most, 12),
             "quest #{quest}: #{length(units)} units, count #{most}"
    end
  end

  test "units that walk stand apart, whatever their creature", %{spawns: spawns} do
    for {quest, apart} <- [{5859, 2.0}, {9001, 20.0}] do
      places = for s <- spawns, s["quest_id"] == quest, seen?(s), do: s["position"]
      assert length(places) > 2

      for a <- places,
          b <- places,
          a != b,
          do: assert(distance(a, b) > apart, "#{quest}: #{inspect({a, b})}")
    end
  end

  test "a marked area the archive has a unit in is not left empty", %{spawns: spawns} do
    # {quest, creature, marker, its x and z, its radius}: the level is the marker's own (5960, 6708)
    for {quest, creature, {x, z}, radius} <- [
          {5960, 26_640, {-1834.3, -6235.2}, 10.0},
          {6708, 30_870, {-1343.0, -212.0}, 29.0}
        ] do
      assert Enum.any?(spawns, fn s ->
               [a, _, c] = s["position"]

               s["quest_id"] == quest and s["creature_id"] == creature and
                 :math.sqrt((a - x) ** 2 + (c - z) ** 2) <= radius
             end),
             "quest #{quest}"
    end
  end

  test "a unit the player uses on a rock or a beam is sent at its own height", %{spawns: spawns} do
    # an Explosive Barrel of 5837 and a Primal Air Anomaly of 4908, 1.2 m over the ground
    for {creature, x, z} <- [{26_429, 2990.5, 750.7}, {18_481, 5465.5, -2985.5}] do
      found =
        Enum.filter(spawns, fn s ->
          s["creature_id"] == creature and abs(hd(s["position"]) - x) < 1.0 and
            abs(List.last(s["position"]) - z) < 1.0
        end)

      assert [%{"keep_height" => true}] = found
    end
  end

  describe "A Farmer's Secret... (6198)" do
    test "the jars stand all over the farm, on what is there", %{spawns: spawns} do
      jars = Enum.filter(spawns, &(&1["creature_id"] == @jar))
      assert length(jars) == 33
      refute Enum.any?(jars, &(&1["basis"] =~ "marker WorldLocation2"))

      {xs, zs} =
        {for(%{"position" => [x, _, _]} <- jars, do: x),
         for(%{"position" => [_, _, z]} <- jars, do: z)}

      assert Enum.max(xs) - Enum.min(xs) > 100.0
      assert Enum.max(zs) - Enum.min(zs) > 150.0

      # The recording's: on the hay bale and on the crates beside it, on the shed's roof over the one on its crate, and on
      # the ledge of the standing rock.
      for {x, y, z} <- [
            {-1711.5, -916.3, -842.5},
            {-1712.5, -918.5, -846.5},
            {-1717.5, -918.0, -895.5},
            {-1716.5, -922.1, -895.5},
            {-1698.5, -919.5, -914.5}
          ] do
        assert jar = Enum.find(jars, &(distance(&1["position"], [x, y, z]) < 0.8)),
               "no jar at #{inspect({x, y, z})}"

        assert jar["keep_height"],
               "the client would lower the jar at #{inspect({x, y, z})} onto the ground"
      end
    end

    test "the world has them, and each one comes back a minute after its use" do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(22)
      jars = Enum.filter(defs, &(&1.creature_id == @jar))
      assert length(jars) >= 28
      assert Enum.all?(jars, &(&1.respawn_time_ms == 60_000))
    end

    test "collecting eight jars completes the step, one for each" do
      id = 78_000 + System.unique_integer([:positive])
      on_exit(fn -> MemoryStore.reset(id) end)
      MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
      zone = start_zone()
      at = {-1711.5, -916.35, -842.5}
      guid = enter(zone, connection(), id: id, position: at, character: [level: 19])

      for n <- 1..8 do
        jar = jar(zone, at, n)
        Instance.activate_unit(zone, guid, jar)
        await_spell_start(1817, 3000)

        assert eventually(fn -> hd(objectives(id)) == n end, 4000),
               "jar #{n}: #{inspect(objectives(id))}"
      end
    end
  end

  # The farm's own zone would start the whole continent: a jar with the client's own activation, beside the player.
  defp jar(zone, {x, y, z}, n) do
    {:ok, unit} = Instance.spawn_creature(zone, 1, {x + rem(n, 3), y, z + div(n, 3)})

    :ok =
      Instance.update_creature(zone, unit, fn creature ->
        %{creature | entity: %{creature.entity | creature_id: @jar}}
        |> Map.put(:spawn_def, %{entity_type: 8, faction1: 219, faction2: 219})
      end)

    unit
  end

  defp objectives(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  # The bomb spots of 5357 were seen there too, but hang on the wall beside it (`BezgelorWorld.Quest.UnitsAtSightingsTest`).
  defp seen?(s),
    do:
      s["basis"] =~ "is the client's surface there" and
        not (s["basis"] =~ "hangs on the wall beside")

  defp key(u), do: {u["world_id"], u["quest_id"], u["creature_id"]}

  # A Lopp of Breaking Free (7002, #4242) sits inside its Bone Trap, on the very place of the trap, as the captured ones do.
  defp trapped?(unit, trap) do
    key(unit) == {51, 7002, 33_141} and key(trap) in [{51, 7002, 33_127}, {51, 7002, 33_255}] and
      unit["position"] == trap["position"]
  end

  defp distance([x, y, z], [a, b, c]), do: :math.sqrt((x - a) ** 2 + (y - b) ** 2 + (z - c) ** 2)
end
