defmodule BezgelorWorld.EventSpawnGroundTest do
  @moduledoc """
  The units an event spawns in a ring round its anchor stand on the terrain under each point.
  Pikefall Expedition (49) once spawned 25 units at the anchor's height on a 30 to 35 m ring, where the
  ground falls up to 3.4 m: a unit hung in the air until it moved and the chase put it down. The event spawns no
  ring of its own any more; the test gives it that one again.
  """

  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Terrain
  alias BezgelorWorld.PublicEvent.Definitions

  @pikefall 49
  @world 51
  @units [22_287, 21_809]

  # The rings the event had.
  @rings [
    %{creature_id: 22_287, count: 15, radius: 35.0, offset: {2.5, 1.3, 9.3}, aggro: false, if_missing: false},
    %{creature_id: 21_809, count: 10, radius: 30.0, offset: {2.5, 1.3, -0.7}, aggro: false, if_missing: false}
  ]

  @tag :terrain
  test "a ring in Demonclaw Pass (49): its units stand on the terrain, not at the anchor's height" do
    d = @pikefall |> Definitions.get() |> Map.put(:spawns, @rings)
    {ax, ay, az} = d.anchor

    if Terrain.height_at(@world, ax, az) do
      zone = start_zone(world_id: @world, public_events: [d])
      assert :ok = activity(zone, {:start, @pikefall, :gm})

      units =
        eventually(
          fn ->
            found = Enum.flat_map(@units, &creatures_of(zone, &1, d.anchor, 100.0))
            length(found) == 25 and found
          end,
          4_000
        )

      assert length(units) == 25

      for %{entity: %{position: {x, y, z}}} <- units do
        ground = Terrain.height_at(@world, x, z)

        assert_in_delta y,
                        ground,
                        0.1,
                        "a unit at #{x} #{z} stands #{Float.round(y - ground, 1)} m off the ground"
      end

      # (the anchor's own height, to show the ring is not flat there)
      assert Enum.any?(units, &(abs(elem(&1.entity.position, 1) - (ay + 1.3)) > 1.0))
    end
  end
end
