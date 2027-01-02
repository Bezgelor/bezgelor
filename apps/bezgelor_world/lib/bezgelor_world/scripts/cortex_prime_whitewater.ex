defmodule BezgelorWorld.Scripts.CortexPrimeWhitewater do
  @moduledoc """
  "Knock Knock" (Quest2 6734, Dominion, Ellevar): Cortex Prime Whitewater (30896) inside Research Station Tideborn, whom
  the quest asks the player to kill (10438). His Creature2 faction is "Ikthian Friendly" (342), so he stood by while the
  player looked for a fight (#4456). He turns on a player with the kill still to do who comes near, as the quest's words
  have it: Corrigan Doon is busy with the fight as he waits for its end (text 265183), and "helped you slay the Ikthian"
  (text 285023).

  Designed (docs/design/designed-values.md, "Research Station Tideborn"): how near, and the moment before it. What he says
  to Lydia Horacos first is in no table that names them. He stays hostile until he dies.
  """
  use BezgelorWorld.Script, creature: 30_896, range: 16.0, turns: [30_896]

  alias BezgelorWorld.Script.Context

  @quest 6734
  @accepted 1
  # The index of "Kill Cortex Prime Whitewater" (10438), after "Enter the Eldan Tower" (10437).
  @kill_step 1
  @attack_ms 2_000

  @impl true
  def on_enter_range(%{guid: player}, ctx) do
    if on_step?(ctx, player), do: [{:timer, :attack, @attack_ms, player}], else: :ok
  end

  @impl true
  def on_timer(:attack, player, ctx),
    do: if(on_step?(ctx, player), do: [{:turn_foes, :self, player}], else: :ok)

  def on_timer(_name, _data, _ctx), do: :ok

  defp on_step?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == @accepted and
      Enum.at(Context.quest_objectives(ctx, player, @quest) || [], @kill_step, 0) == 0
  end
end
