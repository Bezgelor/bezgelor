defmodule BezgelorWorld.Scripts.ObserveTheTest do
  @moduledoc """
  "Observe the Test" of "Symptoms May Include" (Quest2 7754, Dominion, Rotwood Collective; GitHub #3344) and of its Exile
  twin "Reckless Research" (8077, Research Camp Echo), both in Wilderrun: what retail's server script ran, after a
  recording of each from the live servers (docs/design/designed-values.md, "Observe the Test"):

    * 7754: FlamingGnats, "Playthrough 38" (2018), https://www.youtube.com/watch?v=MjqQkQkxHg0&t=2319
    * 8077: Kirsti, "Let's Play WildStar [Part 100]" (2015), https://www.youtube.com/watch?v=y8lFgsju0HY&t=966

  The objectives of both, by index: 0 talk to the researcher (14405, 14593), 1 start the Molecular Reconstructor (14406,
  14594), 2 "Observe the Test" (18060, 18008), 3 power the Mutagenic Deconstructor (14407, 14595).

    * **Who is in the forcefield** is the client's data (Creature2 `prerequisiteIdVisibility`): Researcher Anton until step
      2 is done, four Strain Spawns from then on. They stand there for good (`designed_scenery.json`). Anton's convulsions
      during step 2 are his animation priority (Prerequisites 28931 and 28634), and the green light over the spawns
      once the quest is achieved belongs to the visual attached to them (Prerequisite 28993).
    * **The test**: with step 1 Anton screams and the Strain Cure (58797) appears where he stands. Its attached visuals are the
      lightning at once and the burst 3 s later, with which step 2 is done. Hence step 2 is this script's (`objectives:`).
    * **The researchers** have two lines after step 0 and two after step 1.

  Nobody can fight Anton or the spawns (our choice: a stray area spell of another player would take them from the quest).
  """
  use BezgelorWorld.Script, map: 22, objectives: [18_060, 18_008]

  alias BezgelorWorld.Script.Context

  @under_way [1, 2]
  @start 1
  @observe 2

  @cure 58_797
  # The burst among the Strain Cure's visuals: VisualEffect 34125 and 34128, startDelay 3000, over after 2.5 s more.
  @burst_ms 3_000
  @cure_ms 5_500

  # Lines by the step that was done: {ms after it, who, LocalizedText}.
  @tests %{
    7754 => %{
      objective: 18_060,
      anton: 59_068,
      spawn: 59_079,
      # WorldLocation2 45035
      at: {2607.71, -776.08, -4284.32},
      scream: 561_563,
      lines: %{
        0 => [{0, 39_374, 372_510}, {5_000, 59_076, 561_863}],
        1 => [{4_600, 59_076, 561_864}, {10_600, 39_374, 561_562}]
      }
    },
    8077 => %{
      objective: 18_008,
      anton: 58_789,
      spawn: 58_810,
      # WorldLocation2 44888
      at: {2385.42, -788.95, -3994.86},
      scream: 560_396,
      lines: %{
        0 => [{0, 58_942, 559_733}, {5_000, 58_940, 560_438}],
        1 => [{4_600, 58_940, 560_710}, {10_600, 58_942, 560_716}]
      }
    }
  }

  @impl true
  def on_load(ctx) do
    for {_quest, test} <- @tests,
        creature_id <- [test.anton, test.spawn],
        %{guid: guid} <- in_the_field(ctx, creature_id, test.at) do
      {:set_flags, guid,
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}}
    end
  end

  @impl true
  def on_objective_update(%{guid: player}, quest, index, progress, ctx)
      when is_map_key(@tests, quest) and index in [0, @start] and progress >= 1 do
    lines(player, quest, index) ++
      if(index == @start, do: hurried(player, quest) ++ run_test(player, quest, ctx), else: [])
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  # Back in the world with the test still to be observed (logged out in its three seconds, or the server was restarted).
  @impl true
  def on_enter_zone(%{guid: player}, _world_zone_id, ctx) do
    for {quest, _test} <- @tests,
        observing?(ctx, player, quest),
        not running?(ctx, player, quest),
        action <- run_test(player, quest, ctx),
        do: action
  end

  # Dropped or failed.
  @impl true
  def on_quest_state_change(%{guid: player}, quest, new, _old, ctx)
      when is_map_key(@tests, quest) and new not in [3 | @under_way] do
    for(
      {_index, lines} <- @tests[quest].lines,
      {ms, _, text} <- lines,
      ms > 0,
      do: unsaid(player, text)
    ) ++
      [{:cancel_timer, {:observed, player, quest}} | over(player, quest, ctx)]
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_timer({:line, _player, _text}, {who, text}, _ctx),
    do: [{:say, {:creature_id, who}, {:text_id, text}}]

  def on_timer({:observed, player, quest}, _data, ctx) do
    if observing?(ctx, player, quest),
      do: [{:advance_objective, player, @tests[quest].objective, 1}],
      # (They are away: the test ends here, so that it can start again when they are back.)
      else: over(player, quest, ctx)
  end

  def on_timer({:over, player, quest}, _data, ctx), do: over(player, quest, ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  defp run_test(player, quest, ctx) do
    %{anton: anton, at: at, scream: scream} = @tests[quest]

    for(%{guid: guid} <- in_the_field(ctx, anton, at), do: {:say, guid, {:text_id, scream}}) ++
      over(player, quest, ctx) ++
      [
        {:spawn, @cure, at, only_for: player, tag: {:cure, player, quest}, keep_height: true},
        {:timer, {:observed, player, quest}, @burst_ms},
        {:timer, {:over, player, quest}, @cure_ms}
      ]
  end

  defp lines(player, quest, index) do
    for {ms, who, text} <- @tests[quest].lines[index] do
      if ms == 0,
        do: {:say, {:creature_id, who}, {:text_id, text}},
        else: {:timer, {:line, player, text}, ms, {who, text}}
    end
  end

  # Who starts the test at once is not told to hurry any more.
  defp hurried(player, quest),
    do: for({ms, _, text} <- @tests[quest].lines[0], ms > 0, do: unsaid(player, text))

  defp unsaid(player, text), do: {:cancel_timer, {:line, player, text}}

  defp over(player, quest, ctx),
    do:
      if(running?(ctx, player, quest),
        do: [{:despawn, {:spawned, {:cure, player, quest}}}],
        else: []
      )

  defp running?(ctx, player, quest), do: Context.spawned(ctx, {:cure, player, quest}) != []

  defp observing?(ctx, player, quest) do
    with 1 <- Context.quest_state(ctx, player, quest),
         [_, _, _ | _] = steps <- Context.quest_objectives(ctx, player, quest) do
      Enum.all?(Enum.take(steps, @observe), &(&1 >= 1)) and Enum.at(steps, @observe) == 0
    else
      _ -> false
    end
  end

  # (Researcher Anton 58789 stands in the wilds as well, for "Side Effects".)
  defp in_the_field(ctx, creature_id, at),
    do:
      ctx
      |> Context.creatures(creature_id)
      |> Enum.filter(&(Context.distance(&1.position, at) < 5.0))
end
