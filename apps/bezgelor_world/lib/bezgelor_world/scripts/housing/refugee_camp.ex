defmodule BezgelorWorld.Scripts.Housing.RefugeeCamp do
  @moduledoc """
  The Arcterra Refugee Camp (HousingPlugItem 552, a 1x2 plot plug; GitHub #1020), a frozen camp of crash survivors (text
  742220). A finished plug stands Survivor Elby and the units of "Snowbound Survivors" (quest 10484, level 14, daily),
  which Elby gives and takes (`BezgelorWorld.Housing.Plugs.prop_units/2`). Research:
  `docs/research/2026-12-25-housing-festival-refugees-duel.md`.

  The quest is the general rules': eight Buried Survivors (Creature2 73042) freed, then five Intact Power Cells (73072)
  collected, each unit once, and the client's visibility prerequisites say who sees which (`Zone.VisibilityGates`): the
  survivors and the cells during their step, the four refugees in winter clothes (73068, 73069) once all eight are freed.

  This script lets who is freed out of the snow: a Refugee (73044 or 73063).

  **From the client tables** (reference): the two Refugees have no place in the quest's texts and an action set of the
  quest's own, "Q10484 - Snow Explosion", which the client plays as one of them appears; and twelve lines of the quest's are
  thanks for being dug out (742465 to 742477).

  **Designed** (docs/design/designed-values.md, "Arcterra Refugee Camp"): that they come out where the hand was, who and
  which line is drawn, how long they stay, and every place in the camp. Logs `[Script] RefugeeCamp`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Script.Context

  @quest 10_484
  # QuestState: accepted, and achieved (the last use is counted before this hears of it).
  @on_quest [1, 2]
  @buried 73_042
  @freed [73_044, 73_063]
  # (742470 is the Refugees' name.)
  @lines Enum.to_list(742_465..742_469) ++ Enum.to_list(742_471..742_477)
  @stays_ms 10_000

  @doc "The quest, and the Creature2 ids of who is buried and who is freed."
  def units, do: %{quest: @quest, buried: @buried, freed: @freed}

  @doc "The text ids of what somebody freed says."
  def lines, do: @lines

  @impl true
  def on_activate(%{guid: player, position: at}, %{creature_id: @buried} = hand, kind, ctx)
      when kind in [:activate, :plain] do
    # (one at a time out of a hand for a player: a use the quest does not count leaves the hand there)
    use = {player, hand.guid}

    if Context.quest_state(ctx, player, @quest) in @on_quest and Context.spawned(ctx, use) == [] do
      freed = {:spawned, use}

      [
        {:spawn, Enum.random(@freed), hand.position,
         tag: use, yaw: Telegraph.angle_to(hand.position, at), keep_height: true, birth: true},
        {:set_flags, freed, %{passive: true, stationary: true, invulnerable: true}},
        {:say, freed, {:text_id, Enum.random(@lines)}},
        {:timer, {:gone, use}, @stays_ms}
      ]
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:gone, use}, _data, _ctx), do: [{:despawn, {:spawned, use}}]
  def on_timer(_name, _data, _ctx), do: :ok
end
