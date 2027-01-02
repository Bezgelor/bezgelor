defmodule BezgelorWorld.Script.RaidKeepersOfSandsTest do
  @moduledoc """
  What the Keepers of Sands (Limbo Infomatrix, Datascape) cast.
  """
  use BezgelorWorld.ScriptCase, async: false

  test "the Keepers of Sands (Datascape) keep two attacks, and not the area of Desert Swarm without its warning" do
    keeper = Enum.find(BezgelorWorld.Script.Registry.all(), &(&1.type == :creature and &1.id == 48_041))
    assert Enum.map(keeper.args.abilities, & &1.spell4_id) == [66_419, 66_431]
  end
end
