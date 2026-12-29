defmodule BezgelorWorld.SnowblowerSpots do
  @moduledoc """
  Where a player on foot can stand and use each of Snowblower Stoppage's Snowblowers (Creature2 70903), for
  the tests of the two quests (10034 Illium, 10035 Thayd).

  Most of the machines hang 10 to 34 m above the street, and Static Charge counts for the nearest one within
  its reach of the player (`BezgelorWorld.Quest.ZoneAbilities.radius/1`, a distance in three dimensions). So a
  machine only helps a player without the suit's Jet Boost when there is a spot on the ground near enough.

  Each entry is `{unit, spot}`: the machine's place and the nearest spot on foot. The spots were measured on the
  client's own floors, props and terrain (with the plug scenery that is shown): a walking grid of 0.5 m with steps
  of 0.6 m at most, only spots connected to the rest of the city, and only spots in the WorldZone Static Charge
  asks for (2194 in Illium, 2554 in Thayd). They are recorded here because the measurement needs the client's files.
  """

  @illium 22
  @thayd 51

  @on_the_ground %{
    @illium => [
      {{-2943.93, -905.25, -876.538}, {-2943.99, -905.25, -876.48}},
      {{-2873.31, -896.625, -755.652}, {-2873.49, -896.62, -755.48}},
      {{-2895.2, -896.594, -639.652}, {-2894.99, -896.62, -639.48}},
      {{-2910.08, -905.125, -547.508}, {-2909.99, -905.12, -547.48}}
    ],
    @thayd => [
      {{3903.64, -858.625, -1634.15}, {3903.51, -858.62, -1633.98}},
      {{3912.52, -842.875, -1807.96}, {3912.01, -842.88, -1807.98}}
    ]
  }

  @hanging %{
    @illium => [
      {{-3023.793, -889.515, -826.453}, {-3024.49, -905.25, -827.48}},
      {{-3007.17, -892.75, -911.572}, {-3006.49, -902.86, -911.98}},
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
    ],
    @thayd => [
      {{3861.324, -819.105, -1764.674}, {3861.01, -842.04, -1769.98}},
      {{3865.865, -831.119, -1941.316}, {3866.51, -841.9, -1940.48}},
      {{3890.859, -826.037, -1920.332}, {3898.51, -839.48, -1919.98}},
      {{3949.803, -819.105, -1753.381}, {3951.01, -841.63, -1754.98}},
      {{3958.754, -829.076, -1908.068}, {3968.51, -834.11, -1910.98}},
      # Beyond 25 m of every spot on foot: 27 to 34 m.
      {{3872.283, -829.916, -1610.631}, {3872.51, -858.62, -1610.48}},
      {{3876.656, -824.278, -1660.465}, {3876.51, -858.5, -1660.48}},
      {{3920.666, -821.863, -1628.957}, {3948.51, -816.94, -1623.48}},
      {{3920.668, -829.916, -1605.16}, {3926.01, -856.52, -1608.48}},
      {{3950.783, -809.954, -1670.461}, {3956.51, -832.76, -1683.98}}
    ]
  }

  # Illium's machine that hangs in WorldZone 4429, where the client does not let Static Charge be pressed: the
  # nearest spot in 2194 is 25.0 m away. It is placed like the others and left out of every count.
  @other_zone {{-2987.816, -883.991, -526.492}, {-2986.49, -905.25, -513.48}}

  @doc "The machines that stand on the ground, `[{unit, spot}]`."
  def on_the_ground(world_id), do: Map.fetch!(@on_the_ground, world_id)

  @doc "The machines that hang in the air, `[{unit, spot}]`, without the one of `other_zone/0`."
  def hanging(world_id), do: Map.fetch!(@hanging, world_id)

  @doc "Every machine but the one of `other_zone/0`, those on the ground first."
  def all(world_id), do: on_the_ground(world_id) ++ hanging(world_id)

  @doc "Illium's machine outside the WorldZone of Static Charge."
  def other_zone, do: @other_zone

  @doc "The distance between two places, in metres."
  def distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
