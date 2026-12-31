defmodule BezgelorWorld.Scripts.TruthComesOut do
  @moduledoc """
  "Interrogate Prisoner Rodaeus" of "The Truth Comes Out" (Quest2 3753, Dominion, Hycrest in Auroria; GitHub #1461).
  One Prisoner Rodaeus (Creature2 25337) lies on the interrogation table, and the count of nine is his alone: he is
  interrogated until it is full, as two recordings of the retail quest show (docs/design/designed-values.md, "The
  prisoner of The Truth Comes Out"):

    * dizzarian, "Let's Play Wildstar ep 12 - Hycrest Plague" (2016), https://www.youtube.com/watch?v=qeV2-fD3NKg&t=768
    * FearedAngel, "Wildstar Walkthrough Ep.12 w/Angel - The Plague!" (2016),
      https://www.youtube.com/watch?v=Z-XjymdF_6k&t=810

  His spell (Spell4 31121) opens the client's metronome. Passed, it counts three; failed, it counts one all the same;
  closed, nothing. The prisoner has a line for the use that brings the tally to three, to six and to nine, and Governor
  Aluviel (25394) one of five for every use. A use is not recorded as one (`objectives:`), so he stays in view, to the
  end and after it, and an old record of one is no matter.
  """
  use BezgelorWorld.Script, creature: 25_337, objectives: [4822]

  alias BezgelorWorld.Script.Context

  @quest 3753
  @accepted 1
  @objective 4822
  @count 9
  @passed 3
  @failed 1
  @governor 25_394

  # LocalizedText. The recordings show the last one in the chat as well, and the others over his head alone.
  @prisoner_lines [{3, {:line, 214_919}}, {6, {:line, 214_945}}, {9, {:text_id, 507_434}}]
  @governor_lines [214_759, 214_760, 214_761, 214_762, 214_764]

  # (`:activate`: his spell came to its end, so the window was passed. A `:plain` use opens none.)
  @impl true
  def on_activate(player, _prisoner, :activate, ctx),
    do: interrogated(player.guid, @passed, ctx)

  def on_activate(_player, _prisoner, _kind, _ctx), do: :ok

  @impl true
  def on_interaction_failed(player, _prisoner, _spell4_id, ctx),
    do: interrogated(player.guid, @failed, ctx)

  defp interrogated(player, amount, ctx) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         [_, brought, tally] when brought >= 1 <-
           Context.quest_objectives(ctx, player, @quest) do
      reached = min(tally + amount, @count)

      lines =
        for {at, line} <- @prisoner_lines, at in (tally + 1)..reached//1, do: {:say, :self, line}

      governor = {:say, {:creature_id, @governor}, {:line, Enum.random(@governor_lines)}}
      [{:advance_objective, player, @objective, reached - tally}, governor | lines]
    else
      _ -> :ok
    end
  end
end
