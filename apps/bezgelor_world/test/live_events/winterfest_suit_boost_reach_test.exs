defmodule BezgelorWorld.LiveEvents.WinterfestSuitBoostReachTest do
  @moduledoc """
  How near the Jet Boost of Snowblower Stoppage's power suits brings a player to the Snowblowers that hang over the
  streets (GitHub #322, #3171): 15 captured places in Illium, 10 in Thayd.

  Each entry is `{machine, spot}`: the machine's place and the nearest place on foot inside the boost zone (WorldZone
  2194 or 2554), measured on the client's floors, props and terrain. The flight is worked out from the boost's own row:
  its distance along the facing, and an arc with the row's height in the middle. It takes no notice of scenery overhead,
  and the client's real path has not been measured, so the last test asks the same of an arc half as high.
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorData.Store

  @forced_move 0x03
  @jump_along_facing 11
  # The reach a quest ability has unless its spell is given another one (`BezgelorWorld.Quest.ZoneAbilities`).
  @reach 25.0

  @illium [
    {{-3023.793, -889.515, -826.453}, {-3024.49, -905.25, -827.48}},
    {{-3007.17, -892.75, -911.572}, {-3006.49, -902.86, -911.98}},
    # Hangs in WorldZone 4429, inside Legion's Way; the spot is the nearest in 2194 itself.
    {{-2987.816, -883.991, -526.492}, {-2986.49, -905.25, -513.48}},
    {{-2961.479, -885.523, -805.926}, {-2961.49, -905.25, -805.98}},
    {{-2954.961, -884.24, -886.402}, {-2951.49, -904.71, -886.48}},
    {{-2918.535, -883.948, -492.305}, {-2918.49, -905.25, -492.48}},
    {{-2900.062, -873.029, -708.531}, {-2879.49, -883.0, -708.48}},
    {{-2892.076, -873.029, -772.994}, {-2888.99, -895.81, -769.48}},
    {{-2891.025, -879.145, -629.104}, {-2886.49, -896.25, -629.98}},
    {{-2880.934, -884.24, -854.172}, {-2884.49, -904.23, -855.48}},
    {{-2874.436, -884.24, -902.365}, {-2875.49, -904.23, -899.98}},
    {{-2856.803, -877.78, -597.865}, {-2859.99, -895.81, -597.98}},
    {{-2844.186, -891.114, -479.264}, {-2848.49, -904.46, -479.48}},
    {{-2843.676, -865.885, -733.211}, {-2843.49, -881.0, -732.98}},
    {{-2841.807, -867.919, -662.303}, {-2841.99, -881.0, -662.48}}
  ]
  @thayd [
    {{3861.324, -819.105, -1764.674}, {3861.01, -842.04, -1769.98}},
    {{3865.865, -831.119, -1941.316}, {3866.51, -841.9, -1940.48}},
    {{3872.283, -829.916, -1610.631}, {3872.51, -858.62, -1610.48}},
    {{3876.656, -824.278, -1660.465}, {3876.51, -858.5, -1660.48}},
    {{3890.859, -826.037, -1920.332}, {3898.51, -839.48, -1919.98}},
    {{3920.666, -821.863, -1628.957}, {3948.51, -816.94, -1623.48}},
    {{3920.668, -829.916, -1605.16}, {3926.01, -856.52, -1608.48}},
    {{3949.803, -819.105, -1753.381}, {3951.01, -841.63, -1754.98}},
    {{3950.783, -809.954, -1670.461}, {3956.51, -832.76, -1683.98}},
    {{3958.754, -829.076, -1908.068}, {3968.51, -834.11, -1910.98}}
  ]

  # The boost's jump, `{metres along the facing, height of the arc}`, from its row.
  defp jump(boost) do
    assert [row] =
             for(
               %{effectType: @forced_move, dataBits00: @jump_along_facing} = row <-
                 Store.get_spell4_effects(boost),
               do: row
             )

    {float(row.dataBits01), float(row.dataBits06)}
  end

  defp float(bits) do
    <<f::float-32>> = <<bits &&& 0xFFFFFFFF::32>>
    f
  end

  # The nearest a player comes to `machine` on a jump from `spot` towards it.
  defp nearest({mx, my, mz}, {sx, sy, sz}, {length, height}) do
    flat = :math.sqrt((mx - sx) ** 2 + (mz - sz) ** 2)

    0..100
    |> Enum.map(fn i ->
      t = i / 100
      up = 4 * height * t * (1 - t)
      :math.sqrt((flat - length * t) ** 2 + (my - sy - up) ** 2)
    end)
    |> Enum.min()
  end

  defp out_of_reach(machines, jump) do
    for {machine, spot} <- machines,
        near = nearest(machine, spot, jump),
        near > @reach,
        do: {machine, "#{Float.round(near - @reach, 1)} m too far"}
  end

  for {city, boost, count} <- [{"Illium", 80_396, 15}, {"Thayd", 83_530, 10}] do
    @machines if city == "Illium", do: @illium, else: @thayd

    test "#{city}: one boost from the nearest spot brings every hanging Snowblower within #{@reach} m" do
      machines = unquote(Macro.escape(@machines))
      assert length(machines) == unquote(count)
      assert {20.0, 25.0} = jump = jump(unquote(boost))
      assert out_of_reach(machines, jump) == []
    end

    test "#{city}: so does an arc half as high" do
      {length, height} = jump(unquote(boost))
      assert out_of_reach(unquote(Macro.escape(@machines)), {length, height / 2}) == []
    end
  end

  # Without a boost five of Thayd's stay out of reach, so the first test above holds the boost and not the spots.
  test "on foot five of Thayd's ten are too far" do
    assert length(out_of_reach(@thayd, {0.0, 0.0})) == 5
    assert out_of_reach(@illium |> List.delete_at(2), {0.0, 0.0}) == []
  end
end
