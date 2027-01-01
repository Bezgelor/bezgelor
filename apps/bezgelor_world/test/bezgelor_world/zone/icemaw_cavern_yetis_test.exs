defmodule BezgelorWorld.Zone.IcemawCavernYetisTest do
  @moduledoc """
  The back of Icemaw Cavern was empty (GitHub #1068): the captures have five Icemaw Frostclaws (16632) in its front and no
  Mauler (16631), and "Yeti Extermination" (4536) and the challenge "Cavern Clearing" (44) count both. The client has
  splines for the yetis of the back too, and the archive's users saw them there (docs/design/designed-values.md, "The
  yetis in the back of Icemaw Cavern").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Spline

  @moduletag timeout: 300_000

  @frostclaw 16_632
  @mauler 16_631

  # The ways of the captured Frostclaws, and those of the back.
  @front [4040, 4041, 4052, 4063]
  @back [4042, 4043, 4044, 4045, 4046, 4047, 4053]

  # A point in the middle of the back, and how far its ends are.
  @middle {2660.0, -870.0, -4755.0}
  @reach 140.0

  setup_all do
    {:ok,
     zone: start_zone(world_id: 51, instance_id: 880_000 + System.unique_integer([:positive]))}
  end

  defp way(yeti), do: yeti.ai.patrol_spline && yeti.ai.patrol_spline.spline_id

  test "a Frostclaw goes along each way of the back, there and back", %{zone: zone} do
    yetis = for y <- creatures_of(zone, @frostclaw, @middle), way(y) in @back, do: y
    assert yetis |> Enum.map(&way/1) |> Enum.sort() == @back

    for yeti <- yetis do
      spline = yeti.ai.patrol_spline
      assert spline.mode == 1
      refute Spline.position_at(spline, 0) == Spline.position_at(spline, 5_000)
    end
  end

  test "nine yetis are in the back, where there were none", %{zone: zone} do
    back =
      for id <- [@frostclaw, @mauler], y <- creatures_of(zone, id, @middle, @reach), do: y

    # (the third Mauler stands in the front)
    assert length(back) == 9
  end

  test "a Mauler stands at each of the three places the archive has", %{zone: zone} do
    for place <- [
          {2777.5, -853.95, -4971.5},
          {2559.5, -871.47, -4752.5},
          {2628.5, -851.84, -4799.5}
        ] do
      assert [_one] = creatures_of(zone, @mauler, place, 5.0)
    end
  end

  test "the captured Frostclaws of the front keep their ways", %{zone: zone} do
    ways = for y <- creatures_of(zone, @frostclaw, @middle), way(y) in @front, do: way(y)
    assert Enum.sort(ways) == @front
  end
end
