defmodule BezgelorWorld.Scripts.FragmentZero.Eggs do
  @moduledoc """
  They Came from Fragment Zero! (event 680), "Smash Xenobite Eggs inside the Incubation Complex" (objective 4632, 30 of
  the 31 Xenobite Eggs, Creature2 68811 and 68812): a player who walks over an egg smashes it, as one of Coldburrow
  Cavern's is smashed (`BezgelorWorld.Scripts.ColdburrowXenobiteEggs`); GitHub #1458, a player's recollection of retail.

  Only while the objective is open. Before that the client does not show the eggs (Creature2 visibility prerequisite
  36456, the objective active), and one smashed then would count for nothing with one egg to spare.
  Designed (docs/design/designed-values.md).
  """
  use BezgelorWorld.Script, creature: [68_811, 68_812], range: 2.0

  alias BezgelorWorld.Scripts.{AdventureChain, ColdburrowXenobiteEggs}

  @event 680
  @objective 4632

  @impl true
  def on_enter_range(player, ctx) do
    if AdventureChain.status(ctx, @event, @objective) == :active,
      do: ColdburrowXenobiteEggs.on_enter_range(player, ctx),
      else: :ok
  end
end
