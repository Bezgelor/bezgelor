defmodule BezgelorWorld.Quest.IntoThePhagelabsTest do
  @moduledoc """
  "Down into the Phagelabs" (8164, Western Grimvault; GitHub #2453, reports 2928, 3651, 3976, 4317): nobody could get in.

  Its one step, "Enter the Phagelabs" (15231), asks for WorldZone 2819, and "Pass through the Divergence to reach the
  Phagelabs" is its long text. Two pads lead there: from the platform of Bio-Mech Facility Alpha (WorldLocation2 33429, the
  step's own marker) into the Divergence (WorldZone 2299, exit marker 33438), and from the Divergence (33463) to the first
  level of the Phagelab (WorldZone 2336, exit marker 33464). A recording of the live game takes both
  (https://www.youtube.com/watch?v=Lrd1_zXyoVw, 1:46 and 2:36): the step is open in the Divergence and done on the arrival
  in the Phagelab.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.Instance

  @quest 8164
  @world 1061
  @divergence 2299
  @level_one 2336

  # {name, the pad (WorldLocation2), where it leads (WorldLocation2)}
  @pads [
    {"the platform of Bio-Mech Facility Alpha into the Divergence", 33_429, 33_438},
    {"the Divergence into the Phagelab", 33_463, 33_464},
    {"the Phagelab back to the Divergence", 33_464, 33_463},
    {"the Divergence back to Bio-Mech Facility Alpha", 33_438, 33_429}
  ]

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp start(id, at) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    zone = start_zone(world_id: @world, instance_id: 860_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(), id: id, position: at, character: [level: 50], health: 1_000_000)

    collect_packets(200)
    {zone, guid}
  end

  # The player walks onto the pad from 10 m away.
  defp walk_onto({zone, guid}, {x, y, z}) do
    for dx <- [10.0, 6.5, 1.0, 0.0], do: Instance.player_moved(zone, guid, {x + dx, y, z}, nil)
    _ = Instance.info(zone)
  end

  # The client reports the zone it stands in, as it does after each teleport.
  defp in_zone({zone, guid}, world_zone) do
    Instance.zone_entered(zone, guid, world_zone)
    _ = Instance.info(zone)
  end

  defp step(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  for {name, from, to} <- @pads do
    test "#2453: the pad leads from #{name}", %{id: id} do
      {x, y, z} = pad = marker(unquote(from))

      id |> start({x + 10.0, y, z}) |> walk_onto(pad)

      assert_receive {:teleport_to, location},
                     3_000,
                     "nothing happens on WorldLocation2 #{unquote(from)}"

      assert location.world_id == @world
      assert distance(location.position, marker(unquote(to))) < 0.5
    end
  end

  test "#2453: the step is done in the Phagelab, not in the Divergence on the way", %{id: id} do
    {x, y, z} = hall = marker(33_429)
    player = start(id, {x + 10.0, y, z})
    in_zone(player, 4262)
    walk_onto(player, hall)
    assert step(id) == [0], "done in the hall already"

    in_zone(player, @divergence)
    walk_onto(player, marker(33_463))
    assert step(id) == [0], "done in the Divergence already"

    in_zone(player, @level_one)
    assert step(id) == [1]
  end

  test "the directions of 8164 give these two doors and no other" do
    doors =
      for t <- Teleporters.for_world(@world), @quest in t.quests, do: {t.id, t.rule, t.provenance}

    assert Enum.sort(doors) == [
             {"wl33429-wl33438:in", "zone_chain", "derived"},
             {"wl33429-wl33438:out", "zone_chain", "derived"},
             {"wl33463-wl33464:in", "zone_chain", "derived"},
             {"wl33463-wl33464:out", "zone_chain", "derived"}
           ]
  end
end
