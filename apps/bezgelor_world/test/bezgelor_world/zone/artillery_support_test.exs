defmodule BezgelorWorld.Zone.ArtillerySupportTest do
  @moduledoc """
  "VISTA: Artillery Support" (Levian Bay, the Dominion Explorer's mission 1364, GitHub #1935): the cannon the player has
  a place found for, and its crew, stand at the vista once the mission is complete, as their visibility prerequisite
  19755 says. No capture has them, so nothing stood there.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Path.MemoryStore

  @world 1387
  @levian_bay 1304
  @dominion 166
  @explorer 3
  @mission 1364

  # The Dominion Cannon, the two Levian Mortar Soldiers and the Levian Mortar Captain.
  @artillery [26_751, 48_425, 48_426, 48_427]
  # WorldLocation2 20145, the vista.
  @vista {-2563.1, -966.9, -5134.0}

  setup do
    {:ok,
     zone: start_zone(world_id: @world, instance_id: 861_000 + System.unique_integer([:positive]))}
  end

  test "the four ask for one thing: that mission 1364 is complete" do
    for id <- @artillery do
      assert {:ok, %{prerequisiteIdVisibility: 19_755}} = Store.get_creature_full(id)
    end

    assert {:ok,
            %{prerequisiteTypeId0: 155, objectId0: @mission, value0: 4, prerequisiteTypeId1: 0}} =
             Store.get_prerequisite(19_755)
  end

  test "the artillery is there for the Explorer whose mission is complete, not before", %{
    zone: zone
  } do
    artillery =
      for id <- @artillery do
        assert [%{entity: %{guid: unit}}] = creatures_of(zone, id, @vista, 15.0)
        unit
      end

    {id, explorer} = come(zone)
    {_id, other} = come(zone)
    for unit <- artillery, do: assert(MapSet.member?(Instance.hidden_units(zone, explorer), unit))

    # The Explorer goes to the vista, and the client reports the place.
    Instance.player_moved(zone, explorer, @vista, nil)
    Instance.path_mission(zone, explorer, {:progress_report, @mission, 0})

    assert eventually(
             fn ->
               MapSet.disjoint?(Instance.hidden_units(zone, explorer), MapSet.new(artillery))
             end,
             8_000
           )

    assert %{completed: true} = MemoryStore.dump(id).missions[@mission]
    assert MapSet.subset?(MapSet.new(artillery), Instance.hidden_units(zone, other))
  end

  defp come(zone) do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    guid =
      enter(zone, connection(),
        id: id,
        position: {-2467.5, -978.94, -5181.0},
        health: 100_000,
        character: [
          active_path: @explorer,
          faction_id: @dominion,
          world_zone_id: @levian_bay,
          level: 6
        ]
      )

    {id, guid}
  end
end
