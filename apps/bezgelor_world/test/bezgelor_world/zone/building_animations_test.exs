defmodule BezgelorWorld.Zone.BuildingAnimationsTest do
  @moduledoc """
  The capture holds six building effects (Creature2 23789, model `PRP_BuildAnim_Generic_1x1`) in the open
  world: a building going up that never ends. They are left out (`designed_spawn_moves.json`); the units of the
  same model that belong somewhere stay.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Zone.Creatures

  @building 23_789
  @worlds [22, 51, 1061]

  defp captured(world_id, creature_id) do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(world_id)
    for s <- spawns, s.creature_id == creature_id, do: s.position
  end

  defp standing(world_id, creature_id) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world_id)
    for d <- defs, d.creature_id == creature_id, do: d.position
  end

  for world_id <- @worlds do
    test "world #{world_id}: the two captured building effects are not placed" do
      assert [_, _] = captured(unquote(world_id), @building)
      assert standing(unquote(world_id), @building) == []
    end
  end

  test "the Building Teleporter of Horizon stays" do
    assert [_ | _] = standing(51, 36_601)
  end

  test "the Model Skyplot frame belongs to the architect's demonstration" do
    assert [[1392.0, _, 272.0]] = captured(3460, 73_437)
    assert standing(3460, 73_437) == []
    assert [{2422, {1392.0, 272.0}}] = BezgelorWorld.Scripts.ModelSkyplot.plots()[{1, 1}]
  end
end
