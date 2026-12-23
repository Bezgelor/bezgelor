defmodule BezgelorWorld.Scripts.WeaverWard do
  @moduledoc """
  The Ward of the Weaver (public event 702, The Defile): six Coherence Fragments are carried to the Dimensional Rift.

  The client's own data tells the round. A fragment (Creature2 68282) is offered while "Return Coherence Fragments to
  the Dimensional Rift" (objective 4533) runs and the player carries none (prerequisite 36101); using it takes it out of
  the world and puts "Logic Buff" (Spell4 77359, two minutes) on the player: "You are infused with coherent essence.
  Touch the weaver rift to stabilize it." The rift is the one quest 9792 seals (68283), which the client offers no use of
  before the ward is defended (prerequisite 36240), so a touch is not a press.

  Designed (docs/design/designed-values.md, "The Ward of the Weaver"): the touch is coming within `touch_range/0` of the
  rift with the buff on. It takes the buff and counts one. Nothing in the tables links the rift to the objective.
  """
  use BezgelorWorld.Script, creature: [68_283], range: 5.0

  alias BezgelorWorld.Script.Context

  @event 702
  @returned 4533
  @essence 77_359

  @doc "How close to the rift a player brings a fragment (m)."
  def touch_range, do: 5.0

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    if Map.get(p, :alive?, true) and Context.has_aura?(ctx, player, @essence),
      do: [
        {:remove_aura, player, @essence},
        {:public_event, :advance, @event, {@returned, 1, player}}
      ],
      else: :ok
  end
end
