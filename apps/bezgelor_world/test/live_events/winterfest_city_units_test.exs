defmodule BezgelorWorld.LiveEvents.WinterfestCityUnitsTest do
  @moduledoc """
  Winterfest's city units from the contributor data of PR #408 (Quantica)
  (`docs/design/live-events.md`, "Winterfest"; `docs/design/designed-values.md`, "Protostar's
  SuperMall-in-the-Sky (Winterfest)"): the Protostar Cheer Coordinator (Creature2 67507, giver and
  receiver of "Commercial Caroling" 10459/10460) in Illium (world 22) and Thayd (world 51).

  Their creature is the one of the contributor's 42 city creature ids our own file did not already
  place: the other 41 are placed from the client's own rows (the 12 dailies' givers, receivers and
  the units their steps use, `winterfest_dailies_test.exs`), so their units are not copied over.
  The two entries carry `provenance: "derived"` and `basis: "contributor data from PR #408
  (Quantica), source unconfirmed"`: the contributor's record of where retail put the unit, which no
  client table or capture we have states.

  Both stand where a player walks: Illium's Parade Grounds at the height of WorldLocation2 51203
  (quest 10459's receiver marker) and Thayd's Shindig Hollow on the terrain under WorldLocation2
  48353 (quest 10460's), where the owner's test saw the unit float at the marker's height (see
  `docs/design/designed-values.md`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.{Creatures, LiveEventHooks, VisibilityGates}

  @illium 22
  @thayd 51

  # The contributor's unit in each capital: creature, position, rotation, area (the client's own
  # map at that point), and the client's marker whose height it stands at.
  @units %{
    @illium => %{
      creature_id: 67_507,
      position: {-3463.77, -884.964, -981.279},
      rotation: {0.1386, 0.0, 0.0},
      area_id: 2196,
      world_location_id: 51_203
    },
    @thayd => %{
      creature_id: 67_507,
      position: {3744.45, -840.656, -1661.4},
      rotation: {2.2813, 0.0, 0.0},
      area_id: 4408,
      world_location_id: 48_353
    }
  }

  @basis "contributor data from PR #408 (Quantica), source unconfirmed"

  # The 12 dailies' units (`winterfest_dailies_test.exs`): no ported unit may share a place with
  # one, and no id of theirs is copied in.
  @dailies_units [
    67_511,
    67_652,
    67_660,
    67_671,
    67_674,
    67_676,
    67_677,
    67_866,
    67_867,
    67_868,
    67_869,
    70_902,
    70_903,
    70_909,
    72_197,
    72_198,
    72_231,
    72_232,
    72_233,
    72_234,
    72_248,
    72_257,
    72_263,
    72_264,
    72_269,
    72_283,
    72_334,
    72_335,
    72_379,
    72_388,
    72_389,
    72_416,
    72_417,
    72_518,
    72_519,
    72_520,
    72_521,
    72_523
  ]

  setup do
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :live_events, [])
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)
    Application.delete_env(:bezgelor_world, :live_event_overrides)

    on_exit(fn ->
      for {key, value} <- before do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    :ok
  end

  # The units a player with no quest to hand in does not see: the event leaves them for the others
  # (`Zone.LiveEventHooks`).
  defp kept_back(state) do
    state
    |> Map.get(:event_hand_ins, %{})
    |> VisibilityGates.hand_in_hidden(QuestLog.new())
  end

  # The event's units a world puts up, for a player with no quest to hand in: the real hook applied to
  # an empty zone of it.
  defp placed(world_id) do
    {state, _added} =
      LiveEventHooks.sync(%{
        zone_id: world_id,
        instance_id: 1,
        zone_creatures: %Creatures{world_id: world_id}
      })

    kept = kept_back(state)

    for {guid, %{spawn_def: %{live_event: _}} = unit} <- state.zone_creatures.creatures,
        not MapSet.member?(kept, guid),
        do: unit
  end

  defp entries(world_id), do: LiveEvents.spawn_defs(world_id)

  # The committed file's own entries (`LiveEvents` reads them through `BezgelorData.DataDir`,
  # which prefers an extraction; the provenance is what the file says).
  defp rows do
    :bezgelor_data
    |> :code.priv_dir()
    |> Path.join("data/designed_live_event_spawns.json")
    |> File.read!()
    |> Jason.decode!()
    |> get_in(["events", "winterfest", "spawns"])
  end

  describe "the contributor's places in the file" do
    # `LiveEvents.spawn_defs/1` gives the units of the events that are on.
    setup do
      LiveEvents.override("winterfest", :on)
      :ok
    end

    test "each is placed, with the contributor as its source, derived and unconfirmed" do
      for {world, unit} <- @units do
        assert entry =
                 Enum.find(
                   entries(world),
                   &(&1.creature_id == unit.creature_id and
                       same_position?(&1.position, unit.position))
                 ),
               "creature #{unit.creature_id} is placed nowhere in world #{world}"

        # A spawn definition carries the entry's `basis` as its label; the file itself is what
        # says `provenance`.
        assert entry.label == @basis
        assert entry.rotation == Tuple.to_list(unit.rotation)
        assert entry.area_id == unit.area_id

        assert row =
                 Enum.find(
                   rows(),
                   &(&1["creature_id"] == unit.creature_id and &1["world_id"] == world)
                 )

        assert row["provenance"] == "derived"
        assert row["basis"] == @basis
        assert row["level"] == 15
      end
    end

    test "the contributor's places are the only ones the file takes from their data" do
      ported =
        for world <- [@illium, @thayd],
            entry <- entries(world),
            entry.label == @basis,
            do: {world, entry.creature_id}

      assert Enum.sort(ported) ==
               Enum.sort(for {world, unit} <- @units, do: {world, unit.creature_id}),
             "the file takes #{inspect(ported)} from the contributor's data"

      refute Enum.any?(ported, fn {_world, id} -> id in @dailies_units end),
             "a unit of the 12 dailies was copied from the contributor's data"
    end

    @tag :terrain
    test "each stands at a height a player reaches: the ground under it, or a client row's" do
      for {world, unit} <- @units do
        {x, y, z} = unit.position

        assert height = BezgelorData.Terrain.height_at(world, x, z)

        # A client row's height counts too, but Thayd's marker rows of the plaza are up to 3.6 m
        # over the ground, where units that stood at them floated (owner's test, 2026-12-20).
        rows =
          for row <- BezgelorData.Store.get_world_locations_for_world(world),
              hull_distance(row, unit.position) <= 30.0,
              do: row.position1

        assert abs(y - height) <= 1.0 or Enum.any?(rows, &(abs(&1 - y) <= 1.0)),
               "creature #{unit.creature_id} in world #{world} stands at #{y}: " <>
                 "#{Float.round(y - height, 2)} m from the terrain at #{Float.round(height, 2)}, " <>
                 "no client row within 30 m at that height"
      end
    end

    @tag :zone_map
    test "each stands in the area of the client's own map" do
      for {world, unit} <- @units do
        assert {:ok, area} = BezgelorData.ZoneMap.zone_at(world, unit.position)
        assert area == unit.area_id
      end
    end

    test "each stands on the client row named beside it, in that row's area" do
      for {world, unit} <- @units do
        assert {:ok, row} = Store.get_world_location(unit.world_location_id)
        assert row.worldId == world
        assert row.worldZoneId == unit.area_id

        # Under a metre from the marker in the x/z plane: the place is the client's own. Only the
        # height of Thayd's differs, by the marker's over the ground (see the terrain test above).
        distance = hull_distance(row, unit.position)

        assert distance < 1.0,
               "creature #{unit.creature_id} in world #{world} stands #{Float.round(distance, 2)} m " <>
                 "from WorldLocation2 #{unit.world_location_id}"
      end
    end

    test "each stands a metre or more from every other unit of the file" do
      for {world, unit} <- @units,
          other <- entries(world),
          not (other.creature_id == unit.creature_id and
                 same_position?(other.position, unit.position)) do
        distance = distance(unit.position, point(other.position))

        assert distance > 0.5,
               "creature #{unit.creature_id} in world #{world} stands #{Float.round(distance, 3)} m from " <>
                 "creature #{other.creature_id} at #{inspect(other.position)}"
      end
    end
  end

  describe "the units while the event is on" do
    test "each city has its unit, and none stands while the event is off" do
      LiveEvents.override("winterfest", :off)

      for {world, unit} <- @units do
        refute unit.creature_id in Enum.map(placed(world), & &1.entity.creature_id),
               "creature #{unit.creature_id} stands in world #{world} with the event off"
      end

      LiveEvents.override("winterfest", :on)

      for {world, unit} <- @units do
        units = Enum.filter(placed(world), &(&1.entity.creature_id == unit.creature_id))

        assert units != [],
               "creature #{unit.creature_id} is placed in world #{world} and the hook spawned none of it"

        assert Enum.any?(units, &same_position?(&1.entity.position, unit.position))
      end
    end

    test "the hook spawns every unit the file places, one for each and no unit twice" do
      LiveEvents.override("winterfest", :on)

      for world <- [@illium, @thayd] do
        {state, added} =
          LiveEventHooks.sync(%{
            zone_id: world,
            instance_id: 1,
            zone_creatures: %Creatures{world_id: world}
          })

        assert map_size(state.zone_creatures.creatures) == length(added)

        # The units of the event, and of the SuperMall, which is shut, those that take in a quest.
        due = length(entries(world)) + length(LiveEventHooks.hand_in_defs(world))

        assert length(added) == due,
               "world #{world}: the file places #{due} units and the hook spawned #{length(added)}"

        # A player with no quest to hand in sees the event's units and no other.
        assert length(placed(world)) == length(entries(world))

        # The contributor's unit is one of them, placed once and once only.
        unit = Map.fetch!(@units, world)
        placed_ids = Enum.map(placed(world), & &1.entity.creature_id)

        assert Enum.count(placed_ids, &(&1 == unit.creature_id)) ==
                 Enum.count(entries(world), &(&1.creature_id == unit.creature_id))
      end
    end
  end

  describe "the creature row" do
    test "the Cheer Coordinator is a real Creature2 row with a name, not a unit of a daily" do
      assert {:ok, creature} = Store.get_creature_full(67_507)
      assert Map.get(creature, :localizedTextIdName, 0) > 0

      # Giver and receiver of "Commercial Caroling" (10459/10460), which is not one of the 12 dailies.
      assert BezgelorWorld.Quest.Relations.givers(10_459) == [67_507]
      assert BezgelorWorld.Quest.Relations.receivers(10_460) == [67_507]
      refute 67_507 in @dailies_units
    end

    test "the client data gives it no idle animation or ambient emote, so the server sends none" do
      assert {:ok, creature} = Store.get_creature_full(67_507)

      priorities =
        for i <- 0..4, do: Map.get(creature, :"modelSequenceIdAnimationPriority0#{i}", 0)

      assert priorities == [0, 0, 0, 0, 0], "Creature2 67507 now names a model sequence to play"

      assert BezgelorData.AmbientEmotes.get(67_507) == nil,
             "Creature2 67507 now has an ambient emote row to play"
    end
  end

  describe "the units in a real zone" do
    @describetag :database

    # The unit ids standing in a zone for a player with no quest to hand in, by creature.
    defp standing({world_id, instance_id}) do
      case BezgelorWorld.ProcessLookup.whereis(
             BezgelorWorld.ZoneRegistry,
             {world_id, instance_id}
           ) do
        nil ->
          %{}

        pid ->
          state = :sys.get_state(pid)
          kept = kept_back(state)

          for {guid, c} <- state.zone_creatures.creatures,
              not MapSet.member?(kept, guid),
              reduce: %{} do
            acc -> Map.update(acc, c.entity.creature_id, 1, &(&1 + 1))
          end
      end
    end

    test "each capital spawns its unit, and it goes while the event is off" do
      LiveEvents.override("winterfest", :on)

      for {world, unit} <- @units do
        id = unit.creature_id
        key = start_zone(world_id: world, instance_id: 1)

        eventually(fn -> Map.get(standing(key), id, 0) > 0 end, 120_000)

        assert Map.get(standing(key), id, 0) > 0,
               "creature #{id} is in world #{world}'s spawn data and the zone spawned none of it"

        LiveEvents.override("winterfest", :off)
        eventually(fn -> Map.get(standing(key), id, 0) == 0 end, 30_000)

        assert Map.get(standing(key), id, 0) == 0, "creature #{id} stands with the event off"

        assert script_errors(key) == []
        LiveEvents.override("winterfest", :on)
        BezgelorWorld.Zone.InstanceSupervisor.stop_instance(world, 1)
      end
    end
  end

  # A spawn definition's position and an entity's are a list and a tuple of three.
  defp same_position?(a, b), do: distance(point(a), point(b)) < 0.01

  # In the x/z plane, the way a WorldLocation2 row's radius is measured.
  defp hull_distance(%{position0: x, position2: z}, {px, _py, pz}),
    do: :math.sqrt((x - px) ** 2 + (z - pz) ** 2)

  defp point({x, y, z}), do: {x, y, z}
  defp point([x, y, z]), do: {x, y, z}

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  describe "Thayd's units stand on the ground" do
    setup do
      LiveEvents.override("winterfest", :on)
      :ok
    end

    # The derived units of Thayd's plaza (givers and receivers at a WorldLocation2 marker, the step
    # units of objective 21153, the contributor's coordinator) and the height of the terrain under
    # each (the client's own heightmap, `BezgelorData.Terrain`). The file had them at the marker's
    # height, 1.8 to 3.6 m over the ground, and the owner's test saw them float.
    @ground %{
      67_507 => -840.656,
      67_511 => -840.5,
      70_902 => -838.257,
      70_909 => -838.598,
      72_264 => -837.448,
      72_417 => -838.267,
      72_518 => -837.929,
      72_523 => -838.483
    }

    test "each stands at the height of the terrain under it, not at its marker's" do
      for {id, ground} <- @ground do
        assert [entry] = Enum.filter(entries(@thayd), &(&1.creature_id == id))
        [_x, y, _z] = entry.position

        assert_in_delta y,
                        ground,
                        0.01,
                        "creature #{id} stands at #{y}, the terrain is at #{ground}"
      end
    end
  end

  @tag :terrain
  test "no derived unit of the file in Thayd or Illium stands more than a metre and a half off the ground" do
    off =
      for row <- rows(),
          row["provenance"] == "derived",
          row["world_id"] in [@illium, @thayd],
          [x, y, z] = row["position"],
          ground = BezgelorData.Terrain.height_at(row["world_id"], x, z),
          abs(y - ground) > 1.5,
          # Illium's Snowblower Power Suit (70902) stands 1.55 m over its ground, as its objective's marker does.
          {row["world_id"], row["creature_id"]} != {@illium, 70_902},
          do: {row["world_id"], row["creature_id"], Float.round(y - ground, 2)}

    assert off == [], "units off the ground: #{inspect(off)}"
  end
end
