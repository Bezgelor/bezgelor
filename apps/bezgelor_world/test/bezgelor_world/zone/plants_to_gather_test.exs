defmodule BezgelorWorld.Zone.PlantsToGatherTest do
  @moduledoc """
  A plant that stands in Farside's Crystalline Waste gives something (GitHub #4490). Budding plants stood beside the
  nodes: they are no nodes by the client's table, and a player who brought one down got nothing.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Store, Tradeskills}
  alias BezgelorWorld.Harvest.Yields

  @farside 1421
  # Creature2 factionId "Farming Node".
  @plants 994

  test "every plant at the gathering place is a node with a yield" do
    zone =
      start_zone(
        world_id: @farside,
        instance_id: 885_000 + System.unique_integer([:positive]),
        scripts: nil,
        load_timeout: 60_000
      )

    place = {4299.0, -902.5, -1378.0}
    here = fn -> zone |> Instance.creatures_in_range(place, 10.0, true) |> Enum.map(& &1.entity.creature_id) end
    assert eventually(fn -> 23_294 in here.() end, 10_000), "no Logicleaf at #{inspect(place)}"

    for id <- Enum.uniq(here.()), match?({:ok, %{factionId: @plants}}, Store.get_creature_full(id)) do
      assert id |> Tradeskills.harvest_node() |> Yields.table(), "the plant #{id} gives nothing"
    end
  end
end
