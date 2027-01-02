defmodule BezgelorWorld.Scripts.NaturesUprising do
  @moduledoc """
  "Nature's Uprising" (Quest2 6296, Exile, Greenleaf Glade in the Everstar Grove; GitHub #4974): what breaking a Bramble
  Trap (27768) does, as two recordings of the retail quest show it ([June
  2014](https://www.youtube.com/watch?v=Z11XAxB9Iks&t=110), 1:58 to 4:36; [September
  2016](https://www.youtube.com/watch?v=3JPwfmU23Bk&t=90), 1:38 to 3:45; docs/design/designed-values.md, Quests). The
  count of a use is the general rules'.

    * **The trap** bursts: brambles fly in a cloud of smoke, which is how the client draws its death.
    * **The Exile** in it (28111, 28112 or 29070) stands up, cries no longer and says a line of their people's. Three
      seconds after the trap broke they run off, and are gone four seconds later.
    * **The hidden step** (16132) is done as the fourth of them is gone. The client then shows no Exile in any trap
      (Creature2 visibility prerequisite 22004), whether the quest's other step is done or not.

  All of it is the player's alone, as the use of the trap is: for everybody else the trap stands with its Exile in it.
  For the player both come back together, when the use's own time is over, or as the quest is dropped.
  """
  use BezgelorWorld.Script, map: 990, objectives: [16_132]

  alias BezgelorWorld.Script.Context

  @quest 6296
  # QuestState: accepted, achieved and completed.
  @accepted 1
  @achieved 2
  @completed 3
  @rescued 1
  @count 4
  @safe_step 16_132

  @trap 27_768
  @mordesh 28_112
  @exiles [28_111, @mordesh, 29_070]
  # LocalizedText: the lines heard in the recordings, by who says them.
  @aurin_lines [249_732, 243_379, 249_747]
  @mordesh_lines [249_735, 243_380]
  # An Exile lies on the very place of their trap, up to 0.9 m above or under it.
  @in_trap 1.5

  # Read from the recordings, from the moment the trap breaks: the run starts after 2.9 to 3.1 s, and an Exile is still
  # seen running after 6.3 s. When they vanish, and when the hidden step is done, is our choice.
  @run_ms 3_000
  @gone_ms 7_000
  @safe_ms 7_000
  # The client shows a unit about 0.6 s after it is sent and fades what is taken away over 0.6 s.
  @swap_ms 400
  # Creature2 `runLand`.
  @run_speed 10.0
  # The trap is back this long after its use has run out (`Zone.Instance`, `refresh_hidden/2`).
  @back_ms 100

  # 40 m from each trap (x, z) towards Lucy Lazarin (45639), to whom the quest is handed in, over the ground of the
  # client's map and round what stands on it, with 0.5 m of room on both sides.
  @ways %{
    {-737.0, -2420.7} => [
      {-731.8, -932.9, -2430.4},
      {-724.8, -934.3, -2439.4},
      {-716.8, -934.2, -2447.4},
      {-713.8, -934.6, -2452.4}
    ],
    {-734.8, -2321.7} => [
      {-729.6, -915.5, -2331.4},
      {-723.1, -918.3, -2339.9},
      {-718.1, -920.0, -2349.9},
      {-715.1, -921.2, -2355.9}
    ],
    {-780.7, -2439.6} => [
      {-769.4, -932.9, -2440.8},
      {-765.4, -933.8, -2443.8},
      {-757.4, -936.2, -2451.8},
      {-748.9, -939.3, -2458.8},
      {-747.9, -939.4, -2459.3}
    ],
    {-759.0, -2482.5} => [
      {-750.8, -939.8, -2490.3},
      {-742.3, -940.9, -2497.8},
      {-734.3, -942.0, -2505.8},
      {-729.3, -943.0, -2508.8}
    ],
    {-639.7, -2548.5} => [
      {-636.0, -960.3, -2558.3},
      {-632.5, -961.2, -2562.8},
      {-624.5, -963.3, -2570.8},
      {-616.5, -965.7, -2578.8},
      {-616.0, -965.8, -2579.3}
    ],
    {-693.3, -2506.5} => [
      {-685.1, -949.4, -2514.2},
      {-676.6, -951.9, -2521.7},
      {-668.6, -953.5, -2529.7},
      {-663.6, -955.0, -2532.7}
    ],
    {-674.8, -2567.4} => [
      {-664.6, -957.4, -2572.2},
      {-655.6, -960.2, -2579.2},
      {-646.6, -962.6, -2584.2},
      {-641.1, -964.1, -2588.2}
    ],
    {-627.2, -2598.7} => [
      {-619.0, -971.2, -2606.5},
      {-610.5, -973.5, -2614.0},
      {-602.5, -975.1, -2622.0},
      {-597.5, -975.8, -2625.0}
    ],
    {-537.8, -2676.4} => [
      {-527.5, -986.2, -2681.2},
      {-518.5, -987.2, -2688.2},
      {-509.0, -988.7, -2694.7},
      {-504.0, -990.1, -2697.2}
    ],
    {-512.7, -2895.7} => [
      {-512.4, -984.3, -2884.0},
      {-512.4, -986.3, -2872.5},
      {-512.4, -989.0, -2861.0},
      {-510.4, -990.0, -2856.0}
    ],
    {-553.6, -2871.9} => [
      {-548.4, -988.9, -2861.7},
      {-542.9, -990.3, -2851.2},
      {-537.9, -990.4, -2841.2},
      {-535.4, -990.1, -2836.2}
    ],
    {-518.5, -2733.2} => [
      {-506.8, -992.1, -2731.0},
      {-496.8, -992.4, -2726.0},
      {-486.8, -992.1, -2721.0},
      {-481.8, -990.7, -2718.5}
    ],
    {-537.4, -2796.2} => [
      {-529.1, -994.7, -2787.9},
      {-521.6, -993.9, -2779.4},
      {-513.6, -993.3, -2771.4},
      {-510.6, -993.1, -2766.4}
    ],
    {-467.3, -2775.7} => [
      {-467.1, -990.8, -2763.9},
      {-467.1, -990.4, -2752.4},
      {-467.1, -989.6, -2740.9},
      {-469.1, -989.8, -2735.9}
    ],
    {-413.4, -2648.8} => [
      {-421.6, -979.5, -2656.6},
      {-429.1, -983.6, -2664.6},
      {-437.1, -984.1, -2672.6},
      {-440.6, -984.9, -2677.1}
    ],
    {-466.1, -2920.3} => [
      {-466.8, -978.8, -2908.6},
      {-468.3, -981.3, -2897.1},
      {-468.3, -983.4, -2885.6},
      {-469.8, -984.0, -2881.1}
    ],
    {-402.8, -2848.1} => [
      {-407.6, -982.6, -2837.8},
      {-413.1, -983.8, -2827.3},
      {-418.1, -985.6, -2817.3},
      {-420.6, -986.7, -2812.3}
    ],
    {-356.1, -2926.5} => [
      {-360.8, -962.3, -2916.2},
      {-367.8, -963.9, -2907.2},
      {-373.8, -967.1, -2898.8},
      {-376.8, -970.3, -2892.8}
    ],
    {-289.7, -2981.2} => [
      {-294.4, -947.3, -2971.0},
      {-301.4, -948.0, -2962.0},
      {-307.9, -949.9, -2952.5},
      {-310.4, -951.4, -2947.5}
    ],
    {-450.0, -2968.4} => [
      {-449.7, -968.6, -2956.7},
      {-449.7, -971.1, -2945.2},
      {-446.2, -971.2, -2936.2},
      {-445.7, -971.8, -2929.2}
    ]
  }

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @trap, guid: trap} = unit, :activate, ctx) do
    with state when state in [@accepted, @achieved] <- Context.quest_state(ctx, player, @quest),
         left when is_integer(left) <- Context.use_expires_in(ctx, player, trap),
         %{} = exile <- exile_in(ctx, unit),
         false <- freed?(ctx, player, trap, exile) do
      burst(player, trap) ++
        free(player, trap, exile) ++
        [
          {:timer, {:swap, player, trap}, @swap_ms},
          {:timer, {:run, player, trap}, @run_ms},
          {:timer, {:gone, player, trap}, @gone_ms},
          {:timer, {:back, player, trap}, left + @back_ms}
        ]
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_objective_update(%{guid: player}, @quest, @rescued, progress, _ctx)
      when progress >= @count,
      do: [{:timer, {:safe, player}, @safe_ms}]

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_timer({:swap, player, trap}, _data, ctx) do
    if there?(ctx, player, trap),
      do: [{:creation_effects_end, copy(player, trap)} | hide(ctx, player, trap)],
      else: :ok
  end

  def on_timer({:run, player, trap}, _data, ctx) do
    with true <- there?(ctx, player, trap),
         %{position: at} <- Context.creature(ctx, trap),
         [_ | _] = way <- way(at) do
      [{:move_path, copy(player, trap), way, @run_speed}]
    else
      _ -> :ok
    end
  end

  def on_timer({:gone, player, trap}, _data, ctx), do: take_away(ctx, player, trap)

  # Used again meanwhile, or not over yet: the Exile waits for the trap.
  def on_timer({:back, player, trap}, _data, ctx) do
    case Context.use_expires_in(ctx, player, trap) do
      nil -> show(ctx, player, trap)
      left -> [{:timer, {:back, player, trap}, left + @back_ms}]
    end
  end

  def on_timer({:safe, player}, _data, ctx) do
    if waiting?(ctx, player), do: [{:advance_objective, player, @safe_step, 1}], else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Dropped: the traps are whole again, with their Exiles in them. (Achieved or handed in, they come back in their time.)
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx)
      when new not in [@accepted, @achieved, @completed] do
    for %{guid: trap} <- Context.living(ctx, @trap),
        action <-
          for(name <- [:swap, :run, :gone, :back], do: {:cancel_timer, {name, player, trap}}) ++
            take_away(ctx, player, trap) ++ show(ctx, player, trap),
        do: action
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # Who comes back finds the traps they broke gone still (the zone would show a used unit again on entry, and this one
  # without its Exile), and the wait begun again.
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    broken =
      for %{guid: trap} <- Context.living(ctx, @trap),
          left = Context.use_expires_in(ctx, player, trap),
          action <- [
            {:hide_from, player, trap},
            {:timer, {:back, player, trap}, left + @back_ms}
            | hide(ctx, player, trap)
          ],
          do: action

    if waiting?(ctx, player),
      do: [{:timer, {:safe, player}, @safe_ms} | broken],
      else: broken
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @doc "The way an Exile runs from the trap at `{x, y, z}`, or nil for a place without a trap."
  def way({x, _, z}) do
    Enum.find_value(@ways, fn {{tx, tz}, way} ->
      if abs(tx - x) < 1.0 and abs(tz - z) < 1.0, do: way
    end)
  end

  # -- helpers -------------------------------------------------------------------------------------

  # Four are out of their traps and the hidden step is open, whatever the kills.
  defp waiting?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == @accepted and
      match?([_, @count, 0], Context.quest_objectives(ctx, player, @quest))
  end

  # Everybody's Exile in the trap.
  defp exile_in(ctx, trap) when is_integer(trap),
    do: with(%{} = unit <- Context.creature(ctx, trap), do: exile_in(ctx, unit))

  defp exile_in(ctx, %{position: at}) do
    ctx
    |> Context.creatures_in_range(at, @in_trap)
    |> Enum.find(&(&1.creature_id in @exiles and Context.own_player(ctx, &1.guid) == nil))
  end

  defp freed?(ctx, player, trap, exile),
    do: there?(ctx, player, trap) or Context.hidden_from?(ctx, player, exile.guid)

  # The trap dies of its use, for the player alone: the client's own death of it is the burst of the recordings.
  defp burst(player, trap), do: [{:keep_used, player, trap}, {:spent, player, trap, :dies}]

  # A copy of the player's own takes the Exile's place, looks as they do and speaks.
  defp free(player, trap, exile) do
    [
      {:spawn, exile.creature_id, exile.position,
       %{
         tag: {:exile, player, trap},
         only_for: player,
         yaw: elem(exile.rotation, 0),
         display_info: exile.display_info,
         outfit_info: exile.outfit_info,
         faction: exile.faction,
         level: exile.level,
         keep_height: true
       }},
      {:set_flags, copy(player, trap), %{passive: true}},
      {:say, copy(player, trap), {:text_id, Enum.random(lines(exile.creature_id))}}
    ]
  end

  defp lines(@mordesh), do: @mordesh_lines
  defp lines(_aurin), do: @aurin_lines

  defp copy(player, trap), do: {:spawned, {:exile, player, trap}}
  defp there?(ctx, player, trap), do: Context.spawned(ctx, {:exile, player, trap}) != []

  # The Exile freed from the trap goes, and with them what is left of it in the client: it is sent anew, whole, later.
  defp take_away(ctx, player, trap) do
    if there?(ctx, player, trap),
      do: [{:hide_from, player, trap}, {:despawn, copy(player, trap)}],
      else: []
  end

  defp hide(ctx, player, trap),
    do: for(%{guid: exile} <- [exile_in(ctx, trap)], do: {:hide_from, player, exile})

  # The trap as well: once burst, and for who came back meanwhile, it is this script's to show.
  defp show(ctx, player, trap) do
    exiles = for %{guid: exile} <- [exile_in(ctx, trap)], do: {:show_to, player, exile}
    [{:show_to, player, trap} | exiles]
  end
end
