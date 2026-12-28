defmodule BezgelorWorld.Quest.BurnThemOutTest do
  @moduledoc """
  "Burn Them Out" (7162, Malgrave), GitHub #1157: the belongings to burn stood in circles in the open, away from the
  tents.

  The units are invisible prompts, "Flammable Dreg Belongings": 42237 for "dwelling tents" (objective 13224) and 42239
  for "storage tents" (13225). The designed spawns put them on a ring round each step's marker. The client's map shows
  the camp's Dreg tents, house, tarps and awnings, with piles of barrels, bags, crates and jars beside them, and the
  generator's correction (`CORRECTED_PLACES`) stands each unit by one of the five nearest piles of two or more. The
  watchtower's units (42238, objective 13219) keep their ring, because the tower stands in it.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @grimvault 1061

  # Step => its unit, its marker (WorldLocation2) with the radius the map shows, the homes the client's map has there
  # as {x, z}, how far from one the farthest unit may stand, and the lowest and highest floor there.
  @steps %{
    dwelling:
      {42_237, {449.1, 4019.7}, 48.1,
       [{417.6, 4023.4}, {481.9, 4016.2}, {429.0, 4032.0}, {431.8, 4037.5}], 16.0,
       {-970.5, -965.0}},
    storage:
      {42_239, {511.2, 4207.8}, 44.0, [{532.4, 4213.1}, {490.5, 4200.4}, {541.1, 4191.8}], 13.0,
       {-974.5, -974.0}}
  }

  setup_all do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@grimvault)
    {:ok, defs: defs}
  end

  for step <- [:dwelling, :storage] do
    test "the #{step} tents' five units stand by the camp's homes, on the floor", %{defs: defs} do
      {creature, marker, radius, homes, reach, {low, high}} = @steps[unquote(step)]
      units = for d <- defs, d.creature_id == creature, do: d.position
      assert length(units) == 5

      for [x, y, z] = at <- units do
        nearest = homes |> Enum.map(&flat({x, z}, &1)) |> Enum.min()
        assert nearest <= reach, "#{inspect(at)} is #{Float.round(nearest, 1)} m from a tent"
        assert y >= low and y <= high, "#{inspect(at)} is off the floor"
        assert flat({x, z}, marker) <= radius, "#{inspect(at)} is outside the step's circle"
      end

      # One pile each.
      for [ax, _, az] = a <- units, [bx, _, bz] = b <- units, a != b do
        assert flat({ax, az}, {bx, bz}) > 5.0
      end
    end
  end

  test "the watchtower's five units stand round the tower", %{defs: defs} do
    units = for d <- defs, d.creature_id == 42_238, do: d.position
    assert length(units) == 5
    for [x, _, z] <- units, do: assert(flat({x, z}, {613.9, 4150.1}) < 13.0)
  end

  defp flat({ax, az}, {bx, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end
