defmodule BezgelorWorld.Scripts.BestSafecracker do
  @moduledoc """
  The giver of "Best Safecracker This Side of Nearside" (Farside) says over their head which level the player went through, as
  each of the four chests is solved: Meloll Goldglade (28738) of 6167, Scientist Rizz (28785) of 6499.

  A recording of the Exiles' quest has all four of Meloll's lines, each as the window closes
  (https://www.youtube.com/watch?v=H-1zX9YuJsM&t=11, &t=35, &t=69 and &t=124). Rizz's are read from their words, which name
  the levels as well (docs/design/designed-values.md, "The chests of Best Safecracker This Side of Nearside").
  """
  use BezgelorWorld.Script, quest: [6167, 6499]

  # The giver, and the line for each step: Levels D, C, B and A (LocalizedText).
  @says %{
    6167 => {28_738, [469_123, 248_494, 248_509, 248_510]},
    6499 => {28_785, [469_309, 256_034, 256_035, 256_036]}
  }

  @impl true
  def on_objective_update(_player, quest_id, index, progress, _ctx) when progress > 0 do
    {giver, lines} = Map.fetch!(@says, quest_id)
    [{:say, {:creature_id, giver}, {:line, Enum.at(lines, index)}}]
  end

  def on_objective_update(_player, _quest_id, _index, _progress, _ctx), do: :ok
end
