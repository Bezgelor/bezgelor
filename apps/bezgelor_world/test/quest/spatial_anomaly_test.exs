defmodule BezgelorWorld.Quest.SpatialAnomalyTest do
  @moduledoc """
  Spatial Anomaly (5684, Crimson Isle): its only step, 8476 "Follow the Spatial Anomaly and Try to Catch It",
  completes at a marker beside Researcher Zum on a plateau 75 m above the ground. Until the anomaly and its
  residues were there (`BezgelorWorld.Quest.AnomalyChaseTest`) nothing led up, and the step had stand-ins on the
  ground (production reports 26, 114, 126, 182); retail's was done up there, and so is ours.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{DesignedAreas, Info, ObjectiveRules}

  @world 870
  @zum 25_378
  @marker 18_214

  defp objective do
    {:ok, info} = Info.get(5684)
    Enum.find(info.objectives, &(&1.id == 8476))
  end

  test "the step is done on the plateau, not on the ground under it" do
    assert objective().locations == [@marker]
    assert DesignedAreas.get(8476) == nil

    # On it, and in the air some 12 m from the marker, where the recordings show it done.
    assert ObjectiveRules.at_location?(objective(), @world, {-7690.9, -863.6, -596.6})
    assert ObjectiveRules.at_location?(objective(), @world, {-7690.0, -860.0, -584.6})

    # The ground under the marker, the foot of the plateau, and the last residue below it.
    for position <- [
          {-7690.9, -939.0, -596.6},
          {-7715.4, -936.1, -602.4},
          {-7691.8, -875.2, -575.1}
        ] do
      refute ObjectiveRules.at_location?(objective(), @world, position), inspect(position)
    end
  end

  test "Researcher Zum stands on the plateau alone" do
    {:ok, %{creature_spawns: captured}} = Store.get_creature_spawns(@world)
    assert [zum] = Enum.filter(captured, &(&1.creature_id == @zum))
    assert_in_delta Enum.at(zum.position, 1), -864.3, 0.1
    assert Enum.filter(DesignedSpawns.for_world(@world), &(&1.creature_id == @zum)) == []
  end
end
