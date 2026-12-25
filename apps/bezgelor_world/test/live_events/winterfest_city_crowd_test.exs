defmodule BezgelorWorld.LiveEvents.WinterfestCityCrowdTest do
  @moduledoc """
  Winterfest's city crowd: the Winterfest Shoppers (Creature2 72661 to 72689), the Snow-Frolickers
  (72690 to 72714), and the Snowman (72265) with its pet (72266). Their places are guesses
  (`docs/design/designed-values.md`, "Winterfest city crowd (1.2.8, 2026-12-21)"); they are checked here
  only for what the data can settle:

    * the capital each flavour creature belongs to is the one its Creature2 description names
      ("Thayd Flavor" in Thayd, world 51, the Exile capital; "Illium Flavor" in Illium, world 22, the
      Dominion capital). The Snowman and its pet name no capital, so each capital gets one of each;
    * each creature stands once, in its capital and nowhere else, while Winterfest is on, and nowhere
      while it is off; the one whose place a plug takes (`@gone`) stands nowhere;
    * no unit of the crowd stands within 1.5 m of another unit of its world (captured, designed,
      client-object and live-event units alike);
    * a killed shopper or frolicker comes back where it stood, 30 s later (our value);
    * each stands in its capital's map area and on the ground under it (the terrain test and the zone
      map need client data).

  Props and walls are read by `tools/placement_check`, which needs the client's own files. This test
  checks the ground: a unit sunk into a solid below the terrain fails the ground test.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Zone.{Creatures, LiveEventHooks}

  @illium 22
  @thayd 51

  @shoppers Enum.to_list(72_661..72_689)
  @frolickers Enum.to_list(72_690..72_714)
  @neutral [72_265, 72_266]
  @crowd @shoppers ++ @frolickers ++ @neutral

  # Off while Illium's plaza plug is up: its quest teleporter stands on the spot
  # (`units` of socket 2293 in designed_live_event_plugs.json).
  @gone %{@illium => [72_687], @thayd => []}

  @min_gap 1.5
  @respawn_ms 30_000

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

  # The capital a Creature2 description names, from the client's own row.
  defp capital(creature_id) do
    assert {:ok, row} = Store.get(:creatures, creature_id)

    cond do
      String.contains?(row.description, "Thayd") -> [@thayd]
      String.contains?(row.description, "Illium") -> [@illium]
      true -> [@illium, @thayd]
    end
  end

  # The crowd's units of `world_id` as the event puts them up (`LiveEvents.spawn_defs/1`).
  defp crowd_defs(world_id) do
    for def <- LiveEvents.spawn_defs(world_id), def.creature_id in @crowd, do: def
  end

  # The units a zone of `world_id` puts up while Winterfest is on: the real hook on an empty zone.
  defp zone_units(world_id) do
    {state, _added} =
      LiveEventHooks.sync(%{
        zone_id: world_id,
        instance_id: 1,
        zone_creatures: %Creatures{world_id: world_id}
      })

    for {_guid, %{entity: entity}} <- state.zone_creatures.creatures,
        entity.creature_id in @crowd,
        do: entity.creature_id
  end

  describe "the flavour split, from the client's Creature2 descriptions" do
    test "each shopper and frolicker names one capital; the Snowman and its pet name none" do
      for id <- @shoppers ++ @frolickers do
        assert [_] = capital(id), "creature #{id} names no capital or both"
      end

      for id <- @neutral do
        assert capital(id) == [@illium, @thayd], "creature #{id} names a capital"
      end
    end

    test "while Winterfest is on, each creature stands once in each capital its description names" do
      LiveEvents.override("winterfest", :on)

      for id <- @crowd do
        expected = capital(id)

        for world <- [@illium, @thayd] do
          count = Enum.count(crowd_defs(world), &(&1.creature_id == id))
          want = if world in expected and id not in @gone[world], do: 1, else: 0

          assert count == want,
                 "creature #{id} stands #{count} time(s) in world #{world}, want #{want}"
        end
      end
    end

    test "the Exile capital (Thayd) gets no Dominion flavour and Illium no Exile flavour" do
      LiveEvents.override("winterfest", :on)

      for def <- crowd_defs(@thayd) do
        assert @thayd in capital(def.creature_id),
               "creature #{def.creature_id} is in Thayd but its description names Illium"
      end

      for def <- crowd_defs(@illium) do
        assert @illium in capital(def.creature_id),
               "creature #{def.creature_id} is in Illium but its description names Thayd"
      end
    end
  end

  describe "the switch" do
    test "while Winterfest is on, a zone of each capital puts up its own crowd" do
      LiveEvents.override("winterfest", :on)

      for world <- [@illium, @thayd] do
        expected = for id <- @crowd, world in capital(id), id not in @gone[world], do: id

        up = Enum.sort(zone_units(world))

        assert up == Enum.sort(expected),
               "world #{world} puts up #{inspect(up)}, want #{inspect(Enum.sort(expected))}"
      end
    end

    # Turned by hand after a look in the client. A unit at yaw `y` looks along (-sin y, -cos y).
    test "in Illium two shoppers and the Holiday Return Manager look at what they stand beside" do
      Application.put_env(:bezgelor_world, :live_events, ["winterfest"])
      defs = LiveEvents.spawn_defs(@illium)

      for {creature, {dx, dz}} <- [
            # Papa Phineas (68648), 7.5 m to the west
            {72_684, {-1.0, 0.0}},
            # the snowman (72266), 3 m to the west
            {72_685, {-1.0, 0.0}},
            # the plaza, to the east, as Papa Phineas looks
            {72_334, {1.0, 0.0}}
          ] do
        assert [%{rotation: [yaw | _]}] = Enum.filter(defs, &(&1.creature_id == creature))

        assert_in_delta -:math.sin(yaw), dx, 0.01, "#{creature} looks another way (yaw #{yaw})"
        assert_in_delta -:math.cos(yaw), dz, 0.01, "#{creature} looks another way (yaw #{yaw})"
      end
    end

    test "while Winterfest is off, neither capital puts up any of the crowd" do
      LiveEvents.override("winterfest", :off)

      for world <- [@illium, @thayd] do
        assert crowd_defs(world) == []
        assert zone_units(world) == []
      end
    end

    test "with no override and no schedule, Winterfest is off and so is its crowd" do
      refute LiveEvents.active?("winterfest")

      for world <- [@illium, @thayd] do
        assert crowd_defs(world) == []
      end
    end
  end

  describe "a killed unit" do
    test "each shopper and frolicker has a respawn time of 30 s" do
      LiveEvents.override("winterfest", :on)
      defs = for w <- [@illium, @thayd], d <- crowd_defs(w), d.creature_id in (@shoppers ++ @frolickers), do: d
      assert length(defs) == length(@shoppers) + length(@frolickers) - length(@gone[@illium] ++ @gone[@thayd])

      for def <- defs do
        assert def.respawn_time_ms == @respawn_ms,
               "creature #{def.creature_id} in world #{def.world_id}: respawn #{def.respawn_time_ms} ms, want #{@respawn_ms}"
      end
    end

    # Real time: the kill, then the 30 s until the units stand again.
    @tag timeout: 120_000
    test "a shopper and a frolicker that a player kills stand again in their places after 30 s" do
      LiveEvents.override("winterfest", :on)
      zone = start_zone()
      player = enter(zone, connection(), character: [level: 50])

      units =
        for id <- [72_661, 72_690] do
          def = Enum.find(crowd_defs(@illium), &(&1.creature_id == id))
          {id, put_unit(zone, def), point(def.position)}
        end

      for {id, guid, _place} <- units do
        assert alive?(zone, guid), "creature #{id} does not stand before the kill"
        damage(zone, guid, player, 50_000_000)
        refute alive?(zone, guid), "creature #{id} outlived the kill"
      end

      killed = System.monotonic_time(:millisecond)

      for {id, guid, place} <- units do
        assert eventually(fn -> alive?(zone, guid) end, @respawn_ms + 10_000),
               "creature #{id} is still gone #{System.monotonic_time(:millisecond) - killed} ms after it was killed"

        assert System.monotonic_time(:millisecond) - killed >= @respawn_ms - 1_000, "creature #{id} came back too soon"
        unit = creatures(zone)[guid]
        assert unit.entity.health == unit.entity.max_health
        assert distance(point(unit.entity.position), place) < 0.01
      end
    end
  end

  describe "the places" do
    setup do
      LiveEvents.override("winterfest", :on)
      LiveEvents.override("supermall", :on)
      :ok
    end

    test "each crowd unit stands 1.5 m or more from every other unit of its world" do
      for world <- [@illium, @thayd] do
        # Captured, designed and client-object units of the zone, then every live-event unit that is on
        # (both events are on here, so every unit they could put up is in the list).
        {:ok, zone_defs, _designed} = Creatures.world_spawn_defs(world)
        everything = Enum.with_index(zone_defs ++ LiveEvents.spawn_defs(world))

        for def <- crowd_defs(world) do
          for {other, index} <- everything,
              not (other.creature_id == def.creature_id and same?(other.position, def.position)) do
            gap = distance(point(def.position), point(other.position))

            assert gap >= @min_gap,
                   "creature #{def.creature_id} in world #{world} at #{inspect(def.position)} " <>
                     "is #{Float.round(gap, 2)} m from unit #{index} (creature " <>
                     "#{other.creature_id} at #{inspect(other.position)})"
          end
        end
      end
    end

    test "no two crowd units share a place" do
      for world <- [@illium, @thayd] do
        defs = crowd_defs(world)

        for {a, i} <- Enum.with_index(defs), {b, j} <- Enum.with_index(defs), i < j do
          assert distance(point(a.position), point(b.position)) >= @min_gap,
                 "creatures #{a.creature_id} and #{b.creature_id} share a place in #{world}"
        end
      end
    end

    @tag :zone_map
    test "each unit stands in its capital's map area" do
      for world <- [@illium, @thayd], def <- crowd_defs(world) do
        assert {:ok, area} = BezgelorData.ZoneMap.zone_at(world, point(def.position))

        assert area == def.area_id,
               "creature #{def.creature_id} in world #{world} stands in area #{area}, " <>
                 "its file says #{def.area_id}"
      end
    end

    @tag :terrain
    test "each unit stands on the ground under it, not floating or sunk" do
      for world <- [@illium, @thayd], def <- crowd_defs(world) do
        {x, y, z} = point(def.position)
        assert height = BezgelorData.Terrain.height_at(world, x, z)

        assert y - height <= 1.0 and height - y <= 0.4,
               "creature #{def.creature_id} in world #{world} stands #{Float.round(y - height, 2)} m " <>
                 "over the ground at #{Float.round(height, 2)}"
      end
    end
  end

  describe "the data file" do
    test "each crowd entry is a guess with its basis, one per creature and capital" do
      rows =
        :bezgelor_data
        |> :code.priv_dir()
        |> Path.join("data/designed_live_event_spawns.json")
        |> File.read!()
        |> Jason.decode!()
        |> get_in(["events", "winterfest", "spawns"])

      crowd_rows = Enum.filter(rows, &(&1["creature_id"] in @crowd))

      for row <- crowd_rows do
        assert row["provenance"] == "guess"
        assert is_binary(row["basis"]) and row["basis"] =~ "guess"
        assert row["world_id"] in capital(row["creature_id"])
      end

      keys = for row <- crowd_rows, do: {row["world_id"], row["creature_id"]}
      assert keys == Enum.uniq(keys), "a crowd creature is placed twice in one capital"
      assert length(crowd_rows) == length(@shoppers) + length(@frolickers) + length(@neutral) * 2
    end
  end

  # Puts a live-event unit up in a running zone, as `LiveEventHooks.sync/1` does.
  defp put_unit({world_id, instance_id}, spawn_def) do
    test = self()

    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      {{:ok, guid}, creatures} = Creatures.spawn_dynamic(state.zone_creatures, spawn_def)
      send(test, {:unit_up, guid})
      %{state | zone_creatures: creatures}
    end)

    assert_receive {:unit_up, guid}, 5_000
    guid
  end

  defp creatures({world_id, instance_id}),
    do: :sys.get_state(Instance.via_tuple(world_id, instance_id)).zone_creatures.creatures

  defp alive?(zone, guid) do
    case creatures(zone)[guid] do
      %{ai: %{state: state}, entity: %{health: health}} -> state != :dead and health > 0
      nil -> false
    end
  end

  defp same?(a, b), do: distance(point(a), point(b)) < 0.01

  defp point({x, y, z}), do: {x, y, z}
  defp point([x, y, z]), do: {x, y, z}

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
