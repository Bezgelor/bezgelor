defmodule BezgelorWorld.Scripts.SupplyDrop do
  @moduledoc """
  The laborers of "Supply Drop" (quests 7443 and 7442, Crimson Badlands), who take over the rations a player has saved at
  one of its two drop zones. The wave defence there is `BezgelorData.QuestHoldouts`; the pile and the laborer beside it
  (`designed_scenery.json`) show once it is won, by their client gates (`BezgelorWorld.Zone.VisibilityGates`).

  He kneels at the pile. As the player has collected the rations, the one nearest to them says a line of his own, picked
  at random: the recordings (docs/design/designed-values.md, "Supply Drop") have one each, by the same laborer, in
  one of them 0.4 s after the step. Which lines are whose is read from their numbers, which follow each other for each laborer, and their
  words. What he mutters before that is his gossip set, which the client plays by itself.
  """
  use BezgelorWorld.Script, map: 2997

  alias BezgelorWorld.Script.Context

  # The step "Collect the Daily Rations", by quest: its index.
  @collected %{7442 => 1, 7443 => 1}
  # The laborers of each quest, with their lines.
  @lines %{
    7442 => %{
      56_728 => [536_733, 536_735, 536_764, 536_773],
      56_729 => [536_794, 536_808, 536_820]
    },
    7443 => %{
      56_730 => [536_827, 536_833, 536_850, 536_884],
      56_732 => [536_916, 536_920, 537_220, 537_223]
    }
  }
  @says_ms 400
  # (the drop zones lie 156 m apart)
  @near 40.0
  # The StandState that holds an Emotes row's animation, and the row "Emote_UseKneeling_Loop".
  @emote_state 7
  @kneels 42

  @doc "Each laborer's lines, by quest."
  def lines, do: @lines

  @impl true
  def on_load(_ctx) do
    for {_quest, laborers} <- @lines,
        {creature_id, _lines} <- laborers,
        do: {:stand_state, {:creature_id, creature_id}, @emote_state, @kneels, :held}
  end

  @impl true
  def on_objective_update(%{guid: guid}, quest_id, index, progress, ctx)
      when is_map_key(@collected, quest_id) and progress > 0 do
    with ^index <- @collected[quest_id],
         [{laborer, lines} | _] <- laborers(ctx, guid, quest_id),
         do: [{:timer, {:says, laborer}, @says_ms, Enum.random(lines)}],
         else: (_ -> :ok)
  end

  def on_objective_update(_player, _quest_id, _index, _progress, _ctx), do: :ok

  @impl true
  def on_timer({:says, laborer}, line, _ctx), do: [{:say, laborer, {:line, line}}]
  def on_timer(_name, _data, _ctx), do: :ok

  # Those of the quest near the player, the nearest first.
  defp laborers(ctx, guid, quest_id) do
    case Context.player(ctx, guid) do
      %{position: here} ->
        for(
          {creature_id, lines} <- @lines[quest_id],
          unit <- Context.creatures(ctx, creature_id),
          do: {unit, lines}
        )
        |> Enum.map(fn {unit, lines} ->
          {Context.distance(unit.position, here), unit.guid, lines}
        end)
        |> Enum.filter(&(elem(&1, 0) <= @near))
        |> Enum.sort()
        |> Enum.map(fn {_distance, unit, lines} -> {unit, lines} end)

      nil ->
        []
    end
  end
end
