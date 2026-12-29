defmodule BezgelorWorld.ChecklistUnitsCountTest do
  @moduledoc """
  A checklist objective needs as many usable units as its count (#960, #3500).

  The Storm's Power (6576), objective 10373 "Disable Primal Storm Emitters", is an
  ActivateTargetGroupChecklist of 13: progress is one bit per emitter (its QuestChecklistIdx,
  `BezgelorWorld.Quest.ChecklistIndex`), and an emitter that respawns has the same bit, so it
  counts once. The designed spawns stood them on rings round the objective's two markers: first
  twelve, then thirteen, and one of the thirteen on the side of a cliff, where no player could
  use it (player report 3878, 10 of 13).

  They stand on the twenty posts of the Stormseeker Commune (props of the client's map) where
  the Jabbithole archive saw the emitters, any thirteen of which are enough.
  """
  use ExUnit.Case, async: true

  # The designed spawns are committed data: no client tables, no database.
  @moduletag :no_client_data

  alias BezgelorWorld.DesignedSpawns

  @emitters [30_817, 30_818, 30_819, 30_820, 30_821]

  # The archive's sightings (Datacube creature 4003): {x, z}, whole metres, the fraction cut off.
  @seen [
    {-3451, -3270},
    {-3343, -3298},
    {-3461, -3212},
    {-3409, -3282},
    {-3678, -3206},
    {-3634, -3214},
    {-3550, -3180},
    {-3501, -3213},
    {-3377, -3313},
    {-3710, -3263},
    {-3554, -3374},
    {-3652, -3313},
    {-3521, -3391},
    {-3613, -3327},
    {-3623, -3271},
    {-3302, -3296},
    {-3578, -3185},
    {-3613, -3175},
    {-3526, -3202},
    {-3598, -3372}
  ]

  defp emitters do
    for s <- DesignedSpawns.for_world(22), s.creature_id in @emitters, do: s
  end

  test "The Storm's Power has one storm emitter in each place players saw one" do
    places = for %{position: [x, _y, z]} <- emitters(), do: {trunc(x), trunc(z)}

    assert Enum.sort(places) == Enum.sort(@seen)
  end

  test "each storm emitter has a map prop of its own and keeps its given height" do
    props = for s <- emitters(), do: s.active_prop_id

    assert length(Enum.uniq(props)) == 20
    assert Enum.all?(emitters(), & &1.keep_height)
  end

  test "each storm emitter is the one the client shows by the quest and the unit's checklist bit" do
    # (30817's prerequisiteIdVisibility is 11521; 30818 to 30821 have none and would storm on.)
    assert Enum.uniq(for s <- emitters(), do: s.creature_id) == [30_817]
  end
end
