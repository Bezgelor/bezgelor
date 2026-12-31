defmodule BezgelorWorld.Scripts.FreedomAtSnowshadow do
  @moduledoc """
  "Freedom at Snowshadow" (Quest2 5315, Exile, Junction Snowshadow Cave in Whitevale; GitHub #3996): what the hack of a
  Snowshadow Energy Cage (20427) does, as two recordings of the retail quest show it ([ADark Gamer,
  2015](https://www.youtube.com/watch?v=cEjp957jYxA&t=840), 14:00 to 15:40; [WildStarESP, closed beta
  2014](https://www.youtube.com/watch?v=KzGTODD0MiY), 0:00 to 0:25; docs/design/designed-values.md, Quests). The credit is
  the general rules'.

    * **The cage** stays in its place with its field out. The client draws it so by itself (Creature2 20427's first
      animation priority reads the cage's bit of the step), as long as it has the unit
      (`Zone.PlayerQuests.kept_when_used?/1`). It answers the player no more, however long ago they opened it.
    * **The prisoner** (20426) is gone from the cage and stands beside it, turned to the player, says one of the five lines
      the client has for him, and runs off three seconds later, down the platform's steps and out of the camp.
    * **The third prisoner** is heard and not seen: the Creature2 visibility prerequisite of 20426 (7265) is that the step is
      open, and the third hack closes it.

  All of it is the player's alone: for everybody else the prisoners are in their cages. A dropped quest puts them back.

  Of the way out the recording shows the steps and the direction. The rest is designed: over the open floor to the slope at
  the cave's entrance, where the runners vanish.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.OpeningDoors.Lines

  @quest 5315
  # QuestState: accepted, achieved (the third hack is counted before this hears of it) and completed.
  @accepted 1
  @achieved 2
  @completed 3
  @cage 20_427
  @prisoner 20_426
  # LocalizedText: the five lines in a row, named by no table. The recordings have the first two.
  @lines [177_514, 177_515, 177_516, 177_517, 177_518]

  # Read from the recording: he starts 3.0 to 3.25 s after he is seen, and the client shows a unit about 0.6 s after it is
  # sent. His pace is 7 to 8 m/s there.
  @run_ms 3_600
  @run_speed 8.0

  @way_out [
    {5858.5, -953.9, -142.3},
    {5845.0, -953.9, -128.8},
    {5836.0, -951.8, -119.8},
    {5827.0, -946.6, -111.5}
  ]

  # The three cages (x and z), where each prisoner stands once out (on the platform, 2.7 m from the cage's middle and to the
  # left of its steps as one comes up them) and his way down the steps.
  @cages [
    %{
      cage: {5886.02, -163.305},
      out: {5883.41, -953.1, -164.0},
      way: [{5881.67, -953.2, -162.14}, {5878.78, -954.1, -161.36}, {5872.0, -954.1, -153.5}]
    },
    %{
      cage: {5899.805, -144.358},
      out: {5900.5, -952.71, -146.97},
      way: [
        {5898.64, -952.73, -148.7},
        {5897.73, -954.1, -152.08},
        {5890.0, -954.1, -152.0},
        {5876.5, -954.1, -149.0}
      ]
    },
    %{
      cage: {5950.71, -175.349},
      out: {5948.37, -950.95, -176.7},
      way: [
        {5946.2, -951.0, -175.35},
        {5942.7, -952.45, -175.35},
        {5936.5, -954.1, -173.75},
        {5932.0, -954.1, -169.25},
        {5909.5, -954.0, -167.75},
        {5900.5, -954.3, -165.5},
        {5887.0, -954.2, -157.25},
        {5873.5, -954.1, -155.75}
      ]
    }
  ]

  # The state is the cages each player has opened, a set of `{player, cage}`.
  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @doc "Is a press refused before its cast? A cage the player has opened answers them no more."
  def refuses_unit?(player, unit, open), do: MapSet.member?(open, {player, unit})

  @impl true
  def on_activate(%{guid: player} = who, %{creature_id: @cage, guid: guid} = cage, kind, ctx)
      when kind in [:activate, :plain] do
    key = {player, guid}

    with state when state in [@accepted, @achieved] <- Context.quest_state(ctx, player, @quest),
         false <- MapSet.member?(state(ctx), key),
         %{} = caged <- caged(ctx, cage) do
      {free(ctx, state, who, cage, caged), MapSet.put(state(ctx), key)}
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:run, tag}, way, _ctx),
    do: [{:move_path, {:spawned, tag}, way, @run_speed}, {:timer, {:gone, tag}, run_ms(way)}]

  def on_timer({:gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer(_name, _data, _ctx), do: :ok

  # Dropped, and so back at the call that gives it (Mentioned, 5): the prisoners are in their cages again.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx)
      when new not in [@accepted, @achieved, @completed] do
    actions =
      for {^player, guid} <- state(ctx),
          tag = {:freed, player, guid},
          action <-
            [
              {:cancel_timer, {:run, tag}},
              {:cancel_timer, {:gone, tag}},
              {:despawn, {:spawned, tag}}
            ] ++ for(%{guid: caged} <- [caged(ctx, guid)], do: {:show_to, player, caged}),
          do: action

    {actions, forget(state(ctx), player)}
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # Who comes with some of the cages opened finds them so.
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    opened = for cage <- Context.creatures(ctx, @cage), opened?(ctx, player, cage), do: cage

    {for(cage <- opened, %{guid: caged} <- [caged(ctx, cage)], do: {:hide_from, player, caged}),
     Enum.reduce(opened, forget(state(ctx), player), &MapSet.put(&2, {player, &1.guid}))}
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx),
    do: {[], forget(state(ctx), player)}

  def on_remove_from_map(_entity, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  defp forget(open, player), do: MapSet.reject(open, &(elem(&1, 0) == player))

  defp opened?(ctx, player, cage) do
    with %{quests: %{@quest => %{state: state} = quest}} when state in [@accepted, @achieved] <-
           Context.quest_log(ctx, player),
         {:ok, %{objectives: [step | _]}} <- Info.get(@quest) do
      QuestLog.checklist_bit?(quest, step, 0, cage.checklist_idx)
    else
      _ -> false
    end
  end

  # The step is done: the client shows no prisoner any more, and the line is all the player has of this one.
  defp free(ctx, @achieved, %{guid: player}, _cage, caged),
    do: Lines.say(ctx, player, caged.guid, Enum.random(@lines))

  defp free(_ctx, @accepted, %{guid: player} = who, cage, caged) do
    tag = {:freed, player, cage.guid}
    %{out: out, way: way} = place(cage)

    [
      {:hide_from, player, caged.guid},
      {:spawn, @prisoner, out,
       %{
         tag: tag,
         only_for: player,
         yaw: facing(out, who.position),
         display_info: caged.display_info,
         faction: caged.faction,
         level: caged.level
       }},
      {:set_flags, {:spawned, tag}, %{passive: true}},
      {:say, {:spawned, tag}, for(id <- @lines, do: {:text_id, id})},
      {:timer, {:run, tag}, @run_ms, way ++ @way_out}
    ]
  end

  defp place(%{position: {x, _, z}}),
    do: Enum.find(@cages, fn %{cage: {cx, cz}} -> abs(cx - x) < 1.0 and abs(cz - z) < 1.0 end)

  # The prisoner in the cage, 0.9 m from its middle: not one who stands beside it for some player.
  defp caged(ctx, guid) when is_integer(guid),
    do: with(%{} = cage <- Context.creature(ctx, guid), do: caged(ctx, cage))

  defp caged(ctx, %{position: position}),
    do:
      ctx
      |> Context.creatures_in_range(position, 1.5)
      |> Enum.find(&(&1.creature_id == @prisoner))

  defp facing({x, _, z}, {tx, _, tz}), do: :math.atan2(x - tx, z - tz)

  defp run_ms([first | rest]) do
    {length, _} =
      Enum.reduce(rest, {0.0, first}, fn p, {sum, from} ->
        {sum + Context.distance(from, p), p}
      end)

    # (and the 3 m to the steps)
    round(1_000 * (length + 3.0) / @run_speed)
  end
end
