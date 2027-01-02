defmodule BezgelorWorld.Zone.CorruptedInstallationPadsTest do
  @moduledoc """
  Issues 3170 and 2124: the teleporter at Spineridge Nest (Southern Grimvault) that ends "Straight to the Heart" (7708
  Dominion, 8034 Exile) and the ones to the two Command Centers of the Corrupted Installation ("Command Override" 7899
  and 8043, "Big Badda Boom" 7710 and 8036) did nothing, and nobody could go on with the zone's story.

  The Command Centers: the quests' directions list the room (WorldZone 4233, 4234) and then the marker outside it, and
  the client's map has a teleport pad there and at the room's exit marker (`tools/teleporters/generate.py`, rule
  `map_pads`). The nest: one pad, and each faction's part of the installation has a second pad with a teleport sign.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.Instance

  @grimvault 1061
  @installation 2127
  @nest {1916.128, -891.279, -2055.565}

  @sides %{
    dominion: %{
      faction: 166,
      nest: "wl30458-wl30433",
      hall: {2431.517, -1012.628, -1235.656},
      center: "wl30434-wl30451",
      door: {2719.73, -1012.61, -947.394},
      inside: {2593.558, -828.938, -1148.226},
      room: 4233,
      quests: {[7708], [7710, 7899]}
    },
    exile: %{
      faction: 167,
      nest: "wl30458-wl32193",
      hall: {1558.223, -1002.672, -1275.421},
      center: "wl32194-wl32195",
      door: {1152.016, -1002.672, -1239.866},
      inside: {1405.605, -818.533, -1289.531},
      room: 4234,
      quests: {[8034], [8036, 8043]}
    }
  }

  describe "the data" do
    test "each side has its way from the nest and its Command Center, and a way back from both" do
      for {_side, s} <- @sides do
        {nest_quests, center_quests} = s.quests

        for {door, from, to, zone, quests} <- [
              {s.nest, @nest, s.hall, @installation, nest_quests},
              {s.center, s.door, s.inside, s.room, center_quests}
            ] do
          into = Teleporters.get(door <> ":in")
          out = Teleporters.get(door <> ":out")
          assert {into.position, into.to.position} == {from, to}
          assert {out.position, out.to.position} == {to, from}
          assert into.to.world_zone == zone
          assert into.quests == quests and out.quests == quests
          assert out.closed_by == nil
        end
      end
    end

    test "only the pad at the nest asks for the faction" do
      closed =
        for t <- Teleporters.list(),
            t.world_id == @grimvault,
            t.closed_by,
            do: {t.id, t.closed_by}

      assert Enum.sort(closed) == [{"wl30458-wl30433:in", 19}, {"wl30458-wl32193:in", 18}]
    end
  end

  # Which doors the two rules find that read the map by hand, and which pads are closed to a faction, in every world.
  test "no other door comes from the map, and no other pad is closed to anyone" do
    all = Teleporters.list()
    from_map = for t <- all, t.rule == "map_pads", do: t.id

    # (a pad outside that is a captured unit of its own has the way out only)
    doors = [
      {"wl21036-wl21001", [":in", ":out"]},
      {"wl30434-wl30451", [":in", ":out"]},
      {"wl32194-wl32195", [":in", ":out"]},
      {"wl29846-wl29847", [":out"]},
      {"wl38138-wl38139", [":in", ":out"]},
      {"wl41291-wl41292", [":out"]},
      {"wl41294-wl41301", [":in", ":out"]},
      {"wl42410-wl42413", [":out"]},
      {"wl42416-wl42421", [":in", ":out"]}
    ]

    assert Enum.sort(from_map) ==
             Enum.sort(for {door, ways} <- doors, way <- ways, do: door <> way)

    # (Farside's two Security Matrix rooms, `SecurityMatrixPadsTest`)
    farside = for t <- all, t[:closed_by], t.world_id == 1421, do: t.id
    assert length(farside) == 2
    closed = for t <- all, t[:closed_by], do: t.id
    assert Enum.sort(closed) == Enum.sort(farside ++ ["wl30458-wl30433:in", "wl30458-wl32193:in"])
  end

  test "of two pads on one spot the one that carries the player is tried first" do
    pads = [%{id: "a", closed_by: 1}, %{id: "b", closed_by: 2}, %{id: "c", closed_by: nil}]
    assert ["b", "c", "a"] = pads |> Teleporters.for_player(&(&1.id == "b")) |> Enum.map(& &1.id)
  end

  describe "a player on the pads" do
    setup do
      zone =
        start_zone(
          world_id: @grimvault,
          instance_id: 800_000 + System.unique_integer([:positive]),
          load_timeout: 240_000
        )

      {:ok, zone: zone}
    end

    for side <- [:dominion, :exile] do
      @side side

      test "#{side}: from the nest to their own part of the installation, and back", %{zone: zone} do
        s = @sides[@side]
        assert_carried(zone, s.faction, @nest, s.hall)
        assert_stays_then_leaves(zone, s.faction, s.hall, @nest)
      end

      test "#{side}: into the Command Center and out again", %{zone: zone} do
        s = @sides[@side]
        assert_carried(zone, s.faction, s.door, s.inside)
        assert_stays_then_leaves(zone, s.faction, s.inside, s.door)
      end

      test "#{side}: who comes back to the nest is not sent off again before they leave its pad",
           %{
             zone: zone
           } do
        assert_stays_then_leaves(zone, @sides[@side].faction, @nest, @sides[@side].hall)
      end
    end
  end

  defp assert_carried(zone, faction, pad, to) do
    guid = arrive(zone, beside(pad), faction)
    refute_receive {:teleport_to, _}, 800
    move(zone, guid, pad)
    assert_receive {:teleport_to, %{world_id: @grimvault, position: ^to}}, 3_000
    refute_receive {:teleport_to, _}, 800
  end

  # Enters on the pad (as an arrival and a login do), walks off it and back on.
  defp assert_stays_then_leaves(zone, faction, pad, to) do
    guid = arrive(zone, pad, faction)
    refute_receive {:teleport_to, _}, 800
    move(zone, guid, beside(pad))
    refute_receive {:teleport_to, _}, 800
    move(zone, guid, pad)
    assert_receive {:teleport_to, %{world_id: @grimvault, position: ^to}}, 3_000
  end

  defp arrive(zone, position, faction) do
    guid =
      enter(zone, connection(),
        id: 70_000 + System.unique_integer([:positive]),
        position: position,
        character: [level: 47, faction_id: faction],
        health: 10_000_000
      )

    # (A pad never fires at a player's first step in the zone: a player walks before they reach one.)
    move(zone, guid, shift(position, 1.0))
    guid
  end

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
  end

  defp beside({x, y, z}), do: {x, y, z + 9.0}
  defp shift({x, y, z}, d), do: {x + d, y, z}
end
