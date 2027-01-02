defmodule BezgelorWorld.Path.DatacubePlacesTest do
  @moduledoc """
  Every datacube a "DATACUBE DECRYPTION" mission asks for stands somewhere, and those it leaves out
  (`Scientist.datacubes_without_place/0`) stand nowhere.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.{Lore, Store}
  alias BezgelorData.Paths, as: PathData
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Lore.DatacubeSpawns
  alias BezgelorWorld.Path.Scientist

  # Datacube 52, "Decelerated Gestation": its script stands it (`Scripts.ColdburrowDatacube`).
  @by_script [52]

  defp placed do
    captured =
      for world <- Store.list(:creature_spawns),
          key <- [:creature_spawns, :object_spawns],
          spawn <- Map.get(world, key) || [],
          do: spawn.creature_id

    ours =
      for spawns <- [DesignedSpawns.all(), DatacubeSpawns.all()],
          {_world, defs} <- spawns,
          d <- defs,
          do: d.creature_id

    units = MapSet.new(captured ++ ours)

    for {creature, cube} <- PathData.datacube_creatures(),
        creature in units,
        into: MapSet.new(@by_script),
        do: cube
  end

  test "the datacubes of the missions have a place, and the ones left out have none" do
    placed = placed()

    for %{id: id, worldZoneId: zone} <- PathData.rows(:datacube_discovery),
        cube <- Scientist.zone_datacubes(id),
        do: assert(cube in placed, "datacube #{cube} of zone #{zone} stands nowhere")

    for cube <- Scientist.datacubes_without_place() do
      assert %{} = Lore.datacube(cube)

      refute cube in placed,
             "datacube #{cube} has a place now: take it out of Scientist's list, so that its mission asks for it"
    end
  end
end
