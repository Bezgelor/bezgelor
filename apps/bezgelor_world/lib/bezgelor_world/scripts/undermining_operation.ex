defmodule BezgelorWorld.Scripts.UnderminingOperation do
  @moduledoc """
  "Undermining Operation" (Quest2 8785, Dominion, Prosperity Caverns in Ellevar; #4197): the patterns of the two Station
  Control Panels. The client heads that window "Shut Down Power Conduits" (LocalizedText 421197), and each panel's spell
  ends in a server script of its own (Spell4Effects 103179 and 129267), which no table holds. So the pattern shuts down
  the three conduits of its station and does the step. A conduit can be destroyed too: the steps are kills.

  Designed (docs/design/designed-values.md, "Undermining Operation").
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Script.Context

  @quest 8785
  @accepted 1
  # Panel => the conduits of its station, their step and its count.
  @stations %{45_732 => {52_373, 15_744, 3}, 45_733 => {52_384, 15_761, 3}}
  @shut_down 1_000_000

  @impl true
  def on_activate(%{guid: player}, %{creature_id: panel}, :activate, ctx)
      when is_map_key(@stations, panel) do
    if Context.quest_state(ctx, player, @quest) == @accepted do
      {conduit, objective, count} = Map.fetch!(@stations, panel)

      # (The step is also done when another player has just shut them down.)
      for(%{guid: guid} <- Context.living(ctx, conduit), do: {:hurt, guid, @shut_down, player}) ++
        [{:advance_objective, player, objective, count}]
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
