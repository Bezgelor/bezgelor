defmodule BezgelorWorld.Scripts.PillarOfKelHavik do
  @moduledoc """
  The Soulfrost Focus (71326) at the Pillar of Kel Havik in Arcterra (world 3335): who uses it starts the public event
  The Pillar of Kel Havik (817). Its spell (Spell4 81765, "PE817 - Activating") asks "Investigate the Pillar of Kel
  Havik?" and its use counts for the quest Priming the Pillar (10413, 10424).

  A won run is followed by event 851, whose one objective here is the client's "The Pillar of Kel Havik in Arcterra has
  been stabilized for now..." of 15 minutes (5019). While it is active the client offers no use of the Focus
  (Prerequisite 38686), and none while the player is in event 817 (38224). A press that was under way when another
  player's was done comes too late: it starts nothing.

  The steps of both events are data (`public_event_definitions.json`).
  """
  use BezgelorWorld.Script, creature: 71_326

  alias BezgelorWorld.Zone.PublicEvents

  @event 817
  @rest 851

  @impl true
  def on_activate(%{guid: guid}, _unit, :activate, ctx) do
    running = PublicEvents.get(ctx.z).events

    if is_map_key(running, @event) or is_map_key(running, @rest),
      do: :ok,
      else: [{:public_event, :start, @event, {:by, guid}}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.PillarOfKelHavik.Event do
  @moduledoc "The Pillar of Kel Havik (817): won, the Pillar is stabilized for a while (event 851)."
  use BezgelorWorld.Script, public_event: 817, name: "PillarOfKelHavik.Event"

  @rest 851

  # (`:stays`: the 15 minutes run on when everybody has left.)
  @impl true
  def on_public_event_status(:success, _ctx), do: [{:public_event, :start, @rest, :stays}]
  def on_public_event_status(_status, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.PillarOfKelHavik.Rest do
  @moduledoc """
  The Pillar of Kel Havik has been stabilized (851): when its time is over the event ends without a result, and the
  Soulfrost Focus can be used again.
  """
  use BezgelorWorld.Script, public_event: 851, name: "PillarOfKelHavik.Rest"

  alias BezgelorWorld.Zone.PublicEvents

  @event 851

  @impl true
  def on_objective_status(objective, _count, ctx) do
    case PublicEvents.get(ctx.z).events[@event] do
      %{objectives: %{^objective => %{status: :succeeded}}} ->
        [{:public_event, :stop, @event, :reset}]

      _ ->
        :ok
    end
  end
end
