defmodule BezgelorWorld.Zone.ExoLab14SpawnsTest do
  @moduledoc """
  Exo-Lab 14 (Algoroc, world 51): "Breaching Security" (4828) and "Caged Science" (5261). Every objective of both
  quests has the one map marker WorldLocation2 37190, the lab's door on the surface (4872.1, -1063.5, -4229.0), about
  160 m above the lab the players are sent into, whose floor is at y -1222 to -1229 (the captured Security Avatar 23836
  and Eldan Data Terminal 18414).

  The generator's way-in rule (WAY_IN_MARKER_OBJECTIVES) stands the Avatar Control Panel (22115) on WorldLocation2
  16147, where Jabbithole's users saw it (5036, -1229, -4218); its correction (CORRECTED_PLACES in
  tools/designed_spawns/generate.py) turns it along its console and hangs the Cage Panels (35249) in two pairs by the
  Eldan Cages. Purifier Mark I (21009) and Mark II (21571) have no designed spawn: `Scripts.ExoLab14Purifiers` brings them once the panel is used. The four Eldan Cages (23556) and an XAS
  Scientist in each (23437-23439, shown until Caged Science is done) stand where a client test measured them, within
  2 m of Jabbithole's sightings (designed_scenery.json); a client test had found the cages missing. A pad between the lower and
  the upper floor carries a player who stands in it (eldan_teleporters.json, measured in a client test).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @algoroc 51
  @door [4872.068, -1063.542, -4228.964]

  # Jabbithole's sightings (x, z), rounded to the unit as Jabbithole stores them.
  @avatar_panel {22_115, [{5036, -4218}]}
  @cage_panels {35_249, [{5170, -4190}, {5172, -4191}, {5172, -4227}, {5174, -4226}]}

  # Measured in a client test (x, z, yaw in degrees, then turned half a turn and set 2 m back), within 2.5 m of Jabbithole's sightings.
  @measured_panels [
    {5170.35, -4190.28, 57.52},
    {5171.98, -4191.27, -0.22},
    {5172.81, -4227.83, 94.77},
    {5174.49, -4226.5, -179.73}
  ]

  # Measured in a client test (x, z, yaw in degrees); Jabbithole saw the cages within 2 m of each.
  @cages [
    {5165.28, -4185.47, 0.73},
    {5177.69, -4193.42, 40.14},
    {5180.27, -4223.56, 125.39},
    {5168.57, -4233.61, 147.99}
  ]

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  defp yaw([yaw | _]), do: yaw
  defp yaw(rotation) when is_tuple(rotation), do: elem(rotation, 0)

  defp spawns(defs, creature_id), do: for(d <- defs, d.creature_id == creature_id, do: d.position)

  test "the quests' units stand inside the lab where Jabbithole's users saw them, none at the door" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)

    for {creature_id, seen} <- [@avatar_panel, @cage_panels] do
      positions = spawns(defs, creature_id)
      assert length(positions) == length(seen), "creature #{creature_id}: #{inspect(positions)}"

      for [x, y, z] = position <- positions do
        assert y < -1200, "creature #{creature_id} at #{inspect(position)} is not down in the lab"
        assert dist(position, @door) > 150

        assert Enum.any?(seen, fn {sx, sz} -> abs(x - sx) <= 2.5 and abs(z - sz) <= 2.5 end),
               "creature #{creature_id} at #{inspect(position)} is not where Jabbithole saw it"
      end
    end
  end

  test "the Caretaker stands only inside the lab, not also at the door (Confronting the Caretaker 4899)" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)

    # A client test found a second Caretaker on the surface, where 4899's marker is; 4899 is handed in to the
    # one in the main room.
    assert [[_x, y, _z] = position] = spawns(defs, 18_409)
    assert y < -1200 and dist(position, @door) > 100
  end

  test "each Cage Panel hangs on its pillar as the client test measured it, all at one height" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)
    panels = Enum.filter(defs, &(&1.creature_id == 35_249))
    assert length(panels) == 4

    for {px, pz, degrees} <- @measured_panels do
      assert [panel] =
               Enum.filter(panels, fn %{position: [x, _y, z]} ->
                 abs(x - px) < 0.1 and abs(z - pz) < 0.1
               end),
             "no Cage Panel at (#{px}, #{pz})"

      assert [_x, -1224.9, _z] = panel.position
      assert_in_delta yaw(panel.rotation), degrees * :math.pi() / 180, 0.001
      # Sent at its height: the client would lower it onto the floor under it.
      assert Map.get(panel, :keep_height) == true
    end
  end

  test "the Avatar Control Panel faces along its console (turned in two client tests)" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)
    assert [panel] = Enum.filter(defs, &(&1.creature_id == 22_115))
    assert_in_delta yaw(panel.rotation), -:math.pi() / 2, 0.001
  end

  test "the four Eldan Cages stand where the client test measured them, each with an XAS Scientist in it" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)

    for ids <- [[23_556], [23_437, 23_438, 23_439]] do
      units = Enum.filter(defs, &(&1.creature_id in ids))
      assert length(units) == 4

      for {cx, cz, degrees} <- @cages do
        assert [unit] =
                 Enum.filter(units, fn %{position: [x, _y, z]} ->
                   abs(x - cx) < 0.1 and abs(z - cz) < 0.1
                 end),
               "#{inspect(ids)} at (#{cx}, #{cz})"

        [_x, y, _z] = unit.position
        assert y > -1227.5 and y < -1226.0
        assert_in_delta yaw(unit.rotation), degrees * :math.pi() / 180, 0.001
      end
    end
  end

  test "the pad between the floors carries a player who stands in it up and back down" do
    alias BezgelorWorld.Teleporters

    # No Teleport Control Panel stands at the pad: retail moves a player who stands in it (client test).
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)
    assert spawns(defs, 23_545) == [] and spawns(defs, 23_546) == []

    pads = Teleporters.for_world(@algoroc)
    up = Teleporters.get("exo-lab-14-floors:up")
    down = Teleporters.get(up.reverse)
    {_, landing_y, _} = up.to.position
    assert landing_y > -1210 and landing_y < -1205, "the landing is not on the upper floor"
    {_, down_y, _} = down.to.position
    assert down_y < -1225

    # walking onto the lower pad carries the player up
    {nil, state} = Teleporters.step(pads, {5100.0, -1227.4, -4240.0}, nil)
    assert {%{id: "exo-lab-14-floors:up"}, _} = Teleporters.step(pads, up.position, state)

    # arriving on the upper pad does not send the player back until it has stepped off
    {nil, state} = Teleporters.step(pads, up.to.position, nil)
    {nil, state} = Teleporters.step(pads, {5100.0, -1206.1, -4240.0}, state)
    assert {%{id: "exo-lab-14-floors:down"}, _} = Teleporters.step(pads, down.position, state)
  end

  test "the upper floor has its datacube and its journal where Jabbithole saw them" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)

    for {creature_id, {sx, sz}} <- [{21_908, {5087, -4243}}, {37_256, {5103, -4183}}] do
      assert [[x, y, z]] = spawns(defs, creature_id)
      assert y > -1210 and y < -1205, "creature #{creature_id} is not on the upper floor"
      assert round(x) == sx and round(z) == sz
    end
  end

  test "an Eldan Protector walks the cages' corridor and another the upper floor" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)
    beats = BezgelorWorld.Scripts.ExoLab14Protectors.beats()

    # Both walk on the floor of the client's geometry; Mark II's falls 0.4 m on its way south.
    for {creature_id, floors} <- [
          {36_639, [-1226.56, -1226.61, -1226.51]},
          {23_850, [-1207.43, -1207.43, -1207.8, -1207.8]}
        ] do
      [{bx, by, bz} | _] = beat = Map.fetch!(beats, creature_id)
      assert Enum.map(beat, fn {_, y, _} -> y end) == floors

      assert Enum.any?(spawns(defs, creature_id), fn [x, y, z] ->
               x == bx and y == by and z == bz
             end),
             "no Protector #{creature_id} at the start of its beat"
    end
  end

  test "no Purifier stands in the lab before the panel is used" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)
    assert spawns(defs, 21_009) == []
    assert spawns(defs, 21_571) == []
  end

  test "each red Caretaker hologram has a green copy at its place, shown once its step is done" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)
    gate = &BezgelorWorld.Zone.VisibilityGates.gate/1

    # {red, green, red's gate, green's gate}: the main room's Security Avatar (Last One In handed in).
    for {red, green, red_gate, green_gate} <- [
          {23_836, 18_409, 7947, 5528}
        ] do
      assert [red_at] = for(d <- defs, d.creature_id == red, do: d)

      greens =
        for d <- defs, d.creature_id == green, dist(d.position, red_at.position) < 0.01, do: d

      assert [green_at] = greens, "no #{green} at #{red}'s place"
      assert_in_delta yaw(green_at.rotation), yaw(red_at.rotation), 1.0e-5
      assert gate.(red) == red_gate
      assert gate.(green) == green_gate
    end
  end
end
