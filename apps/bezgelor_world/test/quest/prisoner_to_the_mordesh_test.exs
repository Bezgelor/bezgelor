defmodule BezgelorWorld.Quest.PrisonerToTheMordeshTest do
  @moduledoc """
  "Prisoner to the Mordesh" (6778, Grimwatch Outpost in Ellevar; GitHub #3929): Professor Cornelius stood on his
  quest's receiver marker, which is outside the bars of the cage the player unlocks for him.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @cornelius 31_234
  @cage 30_898
  @panel 31_288
  # The cage (prp_cage_bandit_000) is a square of 2.3 m: nobody within this of its middle is outside the bars.
  @inside 1.1

  setup_all do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(22)
    {:ok, at: fn id -> for(d <- defs, d.creature_id == id, do: d.position) end}
  end

  defp flat([x, _, z], [a, _, b]), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2)

  test "Professor Cornelius is in the cage, in reach of who used its panel", %{at: at} do
    assert [place] = at.(@cornelius)
    assert [cage] = at.(@cage)
    assert [panel] = at.(@panel)

    assert flat(place, cage) < @inside
    # (the client puts him on the ground there, 0.2 m over the cage's floor)
    assert abs(Enum.at(place, 1) - Enum.at(cage, 1)) < 0.5
    # The player who stands at the panel is beside him.
    assert flat(place, panel) < 6.0
  end
end
