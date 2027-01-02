defmodule BezgelorWorld.Zone.RottedDepthsTest do
  @moduledoc """
  "EXPLORATION: Rotted Depths" (Explorer missions 2210, Dominion, and 2379, Exile; Southern Grimvault): the caves under
  the two Command Centers of the Corrupted Installation. The Putrid Teleport Panel (39084, 40717) that activates the way
  down carried nobody, so neither mission could be finished.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorData.Store
  alias BezgelorWorld.{ObjectiveTeleports, Teleporters}
  alias BezgelorWorld.Path.{Explorer, MemoryStore}
  alias BezgelorWorld.Zone.{Instance, PortalPads}

  @grimvault 1061
  @explorer 3

  # Panel and where it was captured, the mission, the room above and the cave, and the marker of each one's pad.
  @sides %{
    dominion: %{
      faction: 166,
      panel: 39_084,
      at: {2555.068, -831.293, -1135.52},
      mission: 2210,
      room: 4233,
      cave: 4241,
      below: 31_084,
      above: 31_085,
      out: "rotted-depths-dominion:out"
    },
    exile: %{
      faction: 167,
      panel: 40_717,
      at: {1366.263, -820.888, -1302.972},
      mission: 2379,
      room: 4234,
      cave: 4242,
      below: 32_545,
      above: 32_544,
      out: "rotted-depths-exile:out"
    }
  }

  describe "the data" do
    test "each panel leads to the pad of the cave its mission asks for, by a press alone" do
      for {_side, s} <- @sides do
        assert %{pressed: true, to: to} = ObjectiveTeleports.exit_unit(s.panel, nil)
        assert distance(to.position, marker(s.below)) < 0.5
        assert to.world_zone == s.cave
        refute PortalPads.walk_in_door?(s.panel)

        {:ok, mission} = Store.get(:path_missions, s.mission)
        assert Explorer.door_inside?(mission, s.cave)
        refute Explorer.door_inside?(mission, s.room)
      end
    end

    test "the cave's pad leads up into the room" do
      for {_side, s} <- @sides do
        assert %{to: to} = pad = Teleporters.get(s.out)
        assert distance(pad.position, marker(s.below)) < 0.5
        assert distance(to.position, marker(s.above)) < 0.5
        assert to.world_zone == s.room
      end
    end
  end

  describe "an Explorer" do
    setup do
      id = 78_400 + System.unique_integer([:positive])
      for store <- [MemoryStore, BezgelorWorld.Quest.MemoryStore], do: store.reset(id)

      on_exit(fn ->
        for store <- [MemoryStore, BezgelorWorld.Quest.MemoryStore], do: store.reset(id)
      end)

      zone =
        start_zone(
          world_id: @grimvault,
          instance_id: 847_800 + System.unique_integer([:positive]),
          load_timeout: 240_000
        )

      {:ok, id: id, zone: zone}
    end

    for side <- [:dominion, :exile] do
      @side side

      test "#{side}: presses the panel, is in the Rotted Depths, and the mission is done", c do
        s = @sides[@side]
        guid = explorer(c, s, s.at, s.room)
        [panel] = creatures_of(c.zone, s.panel, s.at, 1.0)

        # Standing at the panel does nothing.
        refute_receive {:teleport_to, _}, 800
        refute completed?(c.id, s.mission)

        Instance.activate_unit(c.zone, guid, panel.entity.guid, :cast, 1)
        assert_receive {:teleport_to, %{world_id: @grimvault} = to}, 5_000
        assert distance(to.position, marker(s.below)) < 0.5

        # The client's own report of the zone it is in, and the first step there.
        Instance.path(c.zone, guid, {:zone, s.cave})
        move(c.zone, guid, shift(to.position, 1.0))
        assert eventually(fn -> completed?(c.id, s.mission) end, 3_000)
        assert script_errors(c.zone) == []
      end

      test "#{side}: stays in the cave on arrival, and leaves it by its pad", c do
        s = @sides[@side]
        pad = marker(s.below)
        guid = explorer(c, s, pad, s.cave)
        move(c.zone, guid, shift(pad, 1.0))
        refute_receive {:teleport_to, _}, 800

        move(c.zone, guid, shift(pad, 9.0))
        refute_receive {:teleport_to, _}, 800
        move(c.zone, guid, pad)
        assert_receive {:teleport_to, %{world_id: @grimvault} = to}, 3_000
        assert distance(to.position, marker(s.above)) < 0.5
      end
    end
  end

  defp explorer(c, s, at, zone_id) do
    enter(c.zone, connection(),
      id: c.id,
      position: at,
      health: 10_000_000,
      character: [
        active_path: @explorer,
        level: 47,
        faction_id: s.faction,
        world_zone_id: zone_id
      ]
    )
  end

  defp completed?(id, mission) do
    case MemoryStore.dump(id) do
      %{missions: %{^mission => %{completed: true}}} -> true
      _ -> false
    end
  end

  defp marker(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0, l.position1, l.position2}
  end

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, {0.0, 0.0, 0.0})
    _ = Instance.info(zone)
  end

  defp shift({x, y, z}, d), do: {x, y, z + d}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
