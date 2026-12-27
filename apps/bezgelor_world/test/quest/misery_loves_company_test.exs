defmodule BezgelorWorld.Quest.MiseryLovesCompanyTest do
  @moduledoc """
  "Misery Loves Company" (Quest2 9015): the corrupted Pell stand in every room of the Nursery of Blighthaven a recording of
  the live game shows them in (youtube.com/watch?v=pELeR-F4CAE, 41:42 to 47:30, its minimap).
  """
  use BezgelorWorld.ScriptCase, async: false

  # TargetGroup 7913 without the Corrupted Eyebit (51945), which no source places.
  @pell [51_944, 51_946, 51_960, 51_961]

  # The rooms' middles, how far they reach and how many the recording shows.
  @rooms [
    {"Transfusion Chamber", {2517.0, -1259.0, -7405.0}, 60.0, 8},
    {"Fire, south", {2243.0, -1259.0, -6880.0}, 60.0, 5},
    {"Fire, north", {2243.0, -1259.0, -7145.0}, 60.0, 3},
    {"Air, south", {1930.0, -1259.0, -7170.0}, 40.0, 4},
    {"Air, north", {1950.0, -1259.0, -7430.0}, 40.0, 6},
    {"Logic, south", {2241.0, -1160.0, -7470.0}, 40.0, 4},
    {"Logic, north", {2225.0, -1160.0, -7700.0}, 40.0, 3},
    {"Life, south", {2780.0, -1258.0, -7440.0}, 40.0, 5},
    {"Life, north", {2773.0, -1258.0, -7711.0}, 40.0, 3},
    {"Earth, south", {3008.0, -1259.0, -7170.0}, 40.0, 5},
    {"Earth, north", {3008.0, -1259.0, -7417.0}, 40.0, 3},
    {"Water, north", {2775.0, -1258.0, -7125.0}, 40.0, 6},
    {"Water, south", {2788.0, -1258.0, -6856.0}, 40.0, 4}
  ]

  test "the rooms are full" do
    zone =
      start_zone(
        world_id: 1061,
        instance_id: 890_000 + System.unique_integer([:positive]),
        load_timeout: 60_000,
        scripts: []
      )

    for {room, middle, reach, count} <- @rooms do
      there = Enum.flat_map(@pell, &creatures_of(zone, &1, middle, reach))
      assert length(there) >= count, "#{room}: #{length(there)}"
    end
  end
end
