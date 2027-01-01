defmodule BezgelorWorld.Zone.AbductorShipsTest do
  @moduledoc """
  Sterling Shore, Ellevar (#1366, report 213, "an overabundance of Ikthian Abductor ships"): the soldier mission
  "RESCUE OP: Alien Abduction!" (1731) has a ship 15 m over a villager held in its beam. The capture holds each kind
  at the places it was seen at different moments: 106 ships (31216), 55 beams (31192), 56 villagers at 40 places. A ship
  or a beam with no captured villager at its point is retired (`designed_spawn_moves.json`); the one ship with a
  captured path flies over the pasture and stays.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @ship 31_216
  @beam 31_192
  # TargetGroup 3603: the farmers and the roan the mission asks for.
  @villagers [31_193, 31_197, 31_211]

  setup_all do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(22)

    # A ship with a captured path is under way: it hangs over nobody.
    {flying, standing} = Enum.split_with(defs, &(&1.creature_id == @ship and &1[:patrol_path_id]))

    {:ok,
     flying: flying,
     ships: at(standing, [@ship]),
     beams: at(defs, [@beam]),
     villagers: at(defs, @villagers)}
  end

  defp at(defs, ids), do: for(d <- defs, d.creature_id in ids, do: d.position)

  defp over?([x, _, z], places),
    do: Enum.any?(places, fn [a, _, c] -> abs(a - x) <= 0.05 and abs(c - z) <= 0.05 end)

  test "the ship that flies over the pasture stays", %{flying: flying} do
    assert [%{patrol_path_id: 16_274, patrol_speed: 9.0}] = flying
  end

  test "each standing ship hangs over a villager, 14 to 15 m up", %{
    ships: ships,
    villagers: villagers
  } do
    assert length(ships) == 36

    for [x, y, z] = ship <- ships do
      assert over?(ship, villagers)

      assert Enum.any?(villagers, fn [a, b, c] ->
               abs(a - x) <= 0.05 and abs(c - z) <= 0.05 and y - b > 13.9 and y - b < 15.1
             end)
    end
  end

  test "each beam holds a villager under a ship", ctx do
    assert length(ctx.beams) == 32
    for beam <- ctx.beams, do: assert(over?(beam, ctx.villagers) and over?(beam, ctx.ships))
  end

  test "the mission keeps every captured villager", %{villagers: villagers} do
    assert length(villagers) == 56
  end
end
