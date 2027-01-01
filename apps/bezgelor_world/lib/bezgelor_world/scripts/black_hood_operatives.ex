defmodule BezgelorWorld.Scripts.BlackHoodOperatives do
  @moduledoc """
  "RESCUE OP: Black Hood Operatives" (Soldier path mission 1844, Junction Zeta in Celestion; #4582): a Captured
  Operative (33488, 33489) who is freed gets up and runs off.

  They kneel by the effect they are created with (VisualEffect 16430, the model sequence "State_PrisonerKneeling_Loop_01").
  The spell that frees them (Spell4 36679) takes them away 6 s after its cast (its DespawnUnit effect), so those 6 s are
  for a run. Without one they knelt on and vanished.

  Where they run is not known. Each way (`way/1`) starts at a captured place of an operative and is the walk of at most
  30 m over the floors of the client's map that ends farthest from there. The pace and the half second they take to
  get up are designed, so that the longest way is done before they go (docs/design/designed-values.md, Paths).
  """
  use BezgelorWorld.Script, creature: [33_488, 33_489]

  alias BezgelorWorld.Script.Context

  @up_ms 500
  @run_speed 6.0
  # An operative is at a place of the table when this near to it.
  @at 1.5

  @ways [
    {{3185.85, -985.97, -1883.76}, [{3210.8, -983.2, -1883.8}, {3215.8, -982.4, -1883.8}]},
    {{3186.01, -985.91, -1922.92}, [{3202.0, -984.3, -1922.9}, {3216.0, -981.0, -1922.9}]},
    {{3234.15, -975.83, -1936.04}, [{3234.2, -979.1, -1921.0}, {3234.2, -980.6, -1906.0}]},
    {{3261.06, -975.84, -1913.95},
     [{3252.1, -976.4, -1914.0}, {3244.1, -978.7, -1914.0}, {3231.1, -980.4, -1914.0}]},
    {{3271.67, -960.51, -1801.05}, [{3271.7, -961.1, -1831.0}]},
    {{3295.03, -975.84, -1968.36}, [{3295.0, -975.9, -1938.4}]},
    {{3315.39, -975.84, -1936.46}, [{3306.4, -975.9, -1948.5}, {3296.4, -975.9, -1958.5}]},
    {{3341.6, -957.8, -1870.05}, [{3311.6, -957.6, -1870.0}]},
    {{3409.39, -934.05, -1615.63}, [{3430.4, -934.2, -1636.6}]},
    {{3418.95, -934.16, -1639.42}, [{3418.9, -934.0, -1609.4}]},
    {{3424.58, -934.11, -1643.56}, [{3445.6, -934.3, -1622.6}]},
    {{3452.77, -931.9, -1646.85},
     [{3452.8, -932.2, -1633.8}, {3454.8, -934.2, -1629.8}, {3454.8, -933.8, -1617.8}]},
    {{3468.71, -969.98, -1761.13}, [{3484.7, -969.9, -1774.1}, {3490.7, -967.6, -1780.1}]},
    {{3479.33, -970.13, -1739.87}, [{3479.3, -970.1, -1769.9}]},
    {{3536.11, -970.06, -1711.73}, [{3506.1, -970.0, -1711.7}]},
    {{3579.11, -968.38, -1710.96},
     [
       {3569.1, -968.6, -1711.0},
       {3554.1, -969.3, -1711.0},
       {3551.1, -968.6, -1712.0},
       {3550.1, -968.9, -1713.0}
     ]}
  ]

  @doc "How long they take to get up, and how fast they run."
  def up_ms, do: @up_ms
  def run_speed, do: @run_speed

  @doc "The way of an operative who kneels at `position`; nil where none was captured."
  @spec way({number(), number(), number()}) :: [{float(), float(), float()}] | nil
  def way(position) do
    {from, way} = Enum.min_by(@ways, fn {from, _way} -> Context.distance(from, position) end)
    if Context.distance(from, position) <= @at, do: way
  end

  @impl true
  def on_activate(_player, %{position: {_, _, _} = position}, :activate, _ctx) do
    case way(position) do
      nil -> [{:creation_effects_end, :self}]
      way -> [{:creation_effects_end, :self}, {:timer, :run, @up_ms, way}]
    end
  end

  def on_activate(_player, _operative, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:run, way, _ctx), do: [{:move_path, :self, way, @run_speed}]
end
