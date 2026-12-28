defmodule BezgelorWorld.Scripts.AllBrokeUp do
  @moduledoc """
  "All Broke Up" (Quest2 9958, The Defile, Tainted Gardens; GitHub #3491), both factions. After a recording of the live game
  (_4jrOVcqjXU, 0:14 to 3:17).

  The step with the Grapply Hook (QuestObjective 19003, text 678981): the five parts lie on the rocks, out of reach. The hook
  (Spell4 79640, the step's quest ability in `BezgelorWorld.Quest.Abilities`) has a ForcedMove that brings its target to the
  caster (266 ms after the cast, 500 ms long) and a RavelSignal for retail's script. In the recording the step counts as the part
  lands at the player's feet, and the part goes from their view. Here the part is used for the player at that moment
  (`{:use_unit, ...}`: once per part while the use is recorded) and goes back to its rock for everybody else.

  Kaffee (`BezgelorWorld.Scripts.AllBrokeUp.Kaffee`) calls the player over and puts Gizmo together.
  """
  use BezgelorWorld.Script, spell: [79_640]

  alias BezgelorWorld.Script.Context

  @quest 9958
  @accepted 1
  @parts [70_247, 70_248, 70_249]
  # The ForcedMove's 266 ms and 500 ms, and the tenth of a second the recording has between the landing and the step.
  @landed_ms 866

  @doc "How long after the cast the part has landed and counts (ms)."
  def landed_ms, do: @landed_ms

  @impl true
  def on_cast(player, _spell4_id, hit, ctx) do
    for guid <- hit, part?(ctx, guid), do: {:timer, {:landed, player, guid}, @landed_ms}
  end

  @impl true
  def on_timer({:landed, player, guid}, _data, ctx) do
    use =
      if Context.quest_state(ctx, player, @quest) == @accepted,
        do: [{:use_unit, player, guid}, {:spent, player, guid}],
        else: []

    case Context.creature(ctx, guid) do
      %{spawn_position: home} -> use ++ [{:put, guid, home}]
      _ -> use
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp part?(ctx, guid),
    do: match?(%{creature_id: id} when id in @parts, Context.creature(ctx, guid))
end

defmodule BezgelorWorld.Scripts.AllBrokeUp.Kaffee do
  @moduledoc """
  Kaffee (70251) of "All Broke Up" (9958), who only a player with all of Gizmo's parts sees. Two lines no table ties to the unit
  (LocalizedText 679314 and 679005), each with its gesture (`$(self.visual=...)`), as speech bubbles: the first as the player
  comes near, the second as they hand the parts over (`BezgelorWorld.Scripts.AllBrokeUp.Reassembled`).
  """
  use BezgelorWorld.Script, creature: 70_251, range: 15.0

  alias BezgelorWorld.Script.Context

  @quest 9958
  @accepted 1
  # All of the third step, the parts, and none of the fourth.
  @part_count 5
  @over_here 679_314
  # (the client does not play the gesture of such a line by itself)
  @waves 2_856

  @impl true
  def on_enter_range(%{guid: player}, ctx) do
    if bringing?(ctx, player),
      do: [{:say, :self, {:line, @over_here}}, {:visual_effect, :self, @waves, 155.0}],
      else: :ok
  end

  defp bringing?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == @accepted and
      match?([_, _, @part_count, 0 | _], Context.quest_objectives(ctx, player, @quest))
  end
end

defmodule BezgelorWorld.Scripts.AllBrokeUp.Reassembled do
  @moduledoc """
  The step at Kaffee (QuestObjective 19002, text 678983) of "All Broke Up" (9958) is done: Kaffee says so. Gizmo (70252) appears
  beside at that moment by his own visibility prerequisite (`BezgelorWorld.Zone.VisibilityGates`).
  """
  use BezgelorWorld.Script, quest: 9958

  @kaffee 70_251
  # The quest's fourth step.
  @bring_index 3
  @back_together 679_005
  @bends 26_949

  @impl true
  def on_objective_update(_player, _quest, @bring_index, 1, _ctx),
    do: [
      {:say, {:creature_id, @kaffee}, {:line, @back_together}},
      {:visual_effect, {:creature_id, @kaffee}, @bends, 155.0}
    ]

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok
end
