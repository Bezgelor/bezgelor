defmodule BezgelorWorld.Quest.WhereHaveAllTheGroomsmenGoneTest do
  @moduledoc """
  Where Have All the Groomsmen Gone? (5539, Whitevale, Softsnow Meadows): GitHub #2370, report 2836 ("only the first
  groomsman is present and works"; the other three belong by the haystacks near the kurg pens, near a snow lopp, and
  with two fallen Granok women).

  Each groomsman is the data of his own hidden step, "Find Lopp Groomsman" (8239-8242), whose marker (WorldLocation2
  17756-17759, 1 m wide) is his place, 150 to 330 m from the others. `BezgelorWorld.Scripts.LoppGroomsmen` stands them
  there, one for each player on the quest; no copy of them stands there for everyone.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Scripts.LoppGroomsmen

  # Groomsman => the marker of the hidden step that names him.
  @places %{24_119 => 17_756, 24_120 => 17_757, 24_121 => 17_758, 24_122 => 17_759}

  test "each groomsman stands at the marker of his own hidden step, facing as it does" do
    for {unit, location} <- @places do
      {:ok, m} = Store.get_world_location(location)
      {_index, {x, _y, z}, yaw} = LoppGroomsmen.groomsmen()[unit]
      off = :math.sqrt((m.position0 - x) ** 2 + (m.position2 - z) ** 2)

      assert off <= 0.1,
             "groomsman #{unit} stands #{Float.round(off, 1)} m from WorldLocation2 #{location}"

      assert_in_delta yaw, 2 * :math.atan2(m.facing1, m.facing3), 0.01
    end
  end

  test "none of them stands there for everyone as well" do
    units = [24_218, 25_644 | Map.keys(@places)]
    assert for(s <- DesignedSpawns.for_world(51), s.creature_id in units, do: s.creature_id) == []
  end
end
