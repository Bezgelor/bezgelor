defmodule BezgelorData.SettlerPlacesTest do
  @moduledoc "The places of Settler resources as a file (`settler_resource_places.json`)."
  use ExUnit.Case, async: true

  alias BezgelorData.SettlerPlaces

  @moduletag :no_client_data

  test "a row is read into its depot, its slots and their places" do
    row = %{
      "world_id" => 22,
      "creature_id" => 7,
      "depot" => [1, 2.5, 3],
      "places" => %{"0" => [[4, 5, 6.5]], "2" => []}
    }

    assert SettlerPlaces.parse(%{"depots" => [row]}) ==
             %{7 => [{{1.0, 2.5, 3.0}, %{0 => [{4.0, 5.0, 6.5}], 2 => []}}]}
  end

  test "a depot is known by its creature and its place" do
    assert [{creature, [{{x, y, z}, slots} | _]} | _] = Enum.to_list(SettlerPlaces.depots())
    [{slot, places} | _] = Enum.to_list(slots)

    assert SettlerPlaces.places(creature, {x, y, z}, slot) == places
    assert SettlerPlaces.places(creature, {x + 0.4, y, z}, slot) == places
    assert SettlerPlaces.places(creature, {x + 400.0, y, z}, slot) == nil
    assert SettlerPlaces.places(0, {x, y, z}, slot) == nil
  end
end
