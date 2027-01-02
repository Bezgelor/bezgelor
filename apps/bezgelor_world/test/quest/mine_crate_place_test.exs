defmodule BezgelorWorld.Quest.MineCratePlaceTest do
  @moduledoc """
  The Crate of Antitank Mines (18936) gives "This Little Land of Mines" (4762). The capture has it in the Dominion outpost, as a
  unit of a type the server does not create; the designed one stood 93 m away, on the first mine's marker (GitHub #890).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @world 51
  @crate 18_936
  @captured [4809.755, -842.8932, -2629.607]

  test "the crate that gives the quest stands once, where the capture has it" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@world)

    assert [crate] = for(s <- defs, s.creature_id == @crate, do: s)

    for {at, captured} <- Enum.zip(crate.position, @captured), do: assert_in_delta(at, captured, 0.01)
  end
end
