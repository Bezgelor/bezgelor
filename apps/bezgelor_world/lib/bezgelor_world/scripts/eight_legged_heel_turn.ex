defmodule BezgelorWorld.Scripts.EightLeggedHeelTurn do
  @moduledoc """
  "An Eight-Legged Heel-Turn" (Quest2 9188 and its Dominion twin 9191, The Defile; GitHub #3060): the way up into the
  Queen's Den, and who the player frees from the cocoon there, Kit Brinny or Corrigan Doon. They take the quest in, and
  stand in no world until then. Modelled on a recording of the Dominion's quest
  ([Mirta, Part 36, 2018](https://www.youtube.com/watch?v=s-BcN7FxYtI&t=4576)); what is read off it, what is derived and
  what is a guess is in docs/design/designed-values.md, Quests. In this script:

    * the Sticky Ball of Spider Silk below the den swings whoever uses it up to its mouth, from ball to ball;
    * who is freed appears where the cocoon was as the last step is done, for that player alone;
    * at the hand-in the client's second creature of them, the "runner", takes their place, says their line, and runs out
      of the den 3.3 s later.

  A player who comes back into the world with the quest still to hand in finds them there; dropping the quest or leaving
  the world takes them away. `Syra` speaks the two lines of the spider the quest has the player kill.
  """
  use BezgelorWorld.Script, map: [1061]

  alias BezgelorWorld.Script.Context

  # QuestState: every step done, and handed in.
  @achieved 2
  @completed 3

  # The way in: the Sticky Ball of Spider Silk (56171), whose spell counts the use, signals the server's
  # script (RavelSignal) and moves nobody. The player casts Web Slinging at the four balls above it (54984, its spell's
  # own target group 8438) one after another, from the lowest to the one in the den's mouth: a thread for half a second,
  # then the 2 s of the spell's ForcedMove row. The next thread is thrown before the flight ends: 2 s from one to the
  # next in a recording.
  @ball 56_171
  @upper_ball 54_984
  @web_slinging 61_382
  @sling_ms 2_000

  # On a player's return, whose client is sent the creatures around it after the script has run.
  @return_ms 900
  @run_ms 3_300
  @speed 6.0

  # No spell damages them and they start no fight: a player of the other faction, to whom they are hostile, is not sent
  # them.
  @inert %{untargetable: true, passive: true}

  # From the inner hall to the den's mouth through its eastern passage. Every leg, from either cocoon, is clear in the
  # client's collision geometry for a body of 0.5 m (tools/traversal/world_trace.py).
  @way_out [
    {5086.0, -831.93, -3842.0},
    {5092.0, -831.53, -3852.0},
    {5095.0, -831.93, -3859.0},
    {5099.0, -831.25, -3867.0},
    {5099.0, -830.7, -3873.0},
    {5098.0, -830.4, -3880.0},
    {5092.0, -830.8, -3884.0},
    {5086.0, -830.85, -3888.0},
    {5073.0, -830.15, -3901.0},
    {5066.0, -831.41, -3906.0},
    {5063.0, -831.83, -3906.0},
    {5053.0, -831.77, -3917.0},
    {5042.0, -830.15, -3927.0}
  ]

  # `at` and `yaw`: the cocoon's own (WorldLocation2 43573 and 43394).
  @freed %{
    9188 => %{
      creature_id: 56_244,
      runner_id: 56_737,
      at: {5077.648, -831.273, -3796.351},
      yaw: -1.468559,
      line: 536_689,
      path: [{5080.0, -831.93, -3808.0}, {5080.0, -831.93, -3835.0} | @way_out]
    },
    9191 => %{
      creature_id: 56_098,
      runner_id: 56_736,
      at: {5104.974, -831.926, -3803.157},
      yaw: 1.67086,
      line: 536_683,
      path: [
        {5091.0, -831.93, -3818.0},
        {5083.0, -831.93, -3829.0},
        {5082.0, -831.93, -3836.0}
        | @way_out
      ]
    }
  }

  @impl true
  def on_quest_state_change(%{guid: player}, quest, new, _old, ctx)
      when is_map_key(@freed, quest) do
    cond do
      new == @achieved and not there?(ctx, player, quest) ->
        stand({:freed, player, quest}, @freed[quest].creature_id)

      new == @achieved ->
        :ok

      new == @completed and there?(ctx, player, quest) ->
        gone(player, quest) ++ run(player, quest)

      true ->
        gone(player, quest)
    end
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    for {quest, _freed} <- @freed,
        Context.quest_state(ctx, player, quest) == @achieved,
        action <- appear_soon(player, quest),
        do: action
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, _ctx) do
    for {quest, _freed} <- @freed, action <- gone(player, quest), do: action
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @ball}, kind, ctx)
      when kind in [:activate, :plain],
      do: sling(ctx, player, 0)

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @doc """
  Is `creature_id` the Sticky Ball below the den? Its use counts a quest step, but it is the way in: the zone never
  hides it as a spent unit (`Zone.Instance`), or a player who died to Syra found no way back up.
  """
  def ball?(creature_id), do: creature_id == @ball

  @impl true
  def on_timer({:sling, player}, n, ctx), do: sling(ctx, player, n)

  def on_timer({:appear, player, quest}, _data, ctx) do
    if Context.quest_state(ctx, player, quest) == @achieved and not there?(ctx, player, quest),
      do: stand({:freed, player, quest}, @freed[quest].creature_id),
      else: []
  end

  # One leg of the way out after another; the runner is gone at its end.
  def on_timer({:run, player, quest}, {_from, []}, _ctx),
    do: [{:despawn, {:spawned, {:runner, player, quest}}}]

  def on_timer({:run, player, quest} = timer, {from, [to | path]}, _ctx) do
    ms = round(1000 * Context.distance(from, to) / @speed)

    [
      {:move_to, {:spawned, {:runner, player, quest}}, to, @speed},
      {:timer, timer, ms, {to, path}}
    ]
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  # The throw at the `n`th ball of the way up, and the time of the next.
  defp sling(ctx, player, n) do
    balls = ctx |> Context.creatures(@upper_ball) |> Enum.sort_by(&elem(&1.position, 1))

    case {Context.player(ctx, player), Enum.at(balls, n)} do
      {%{alive?: true}, %{guid: ball}} ->
        [
          {:player_cast, player, @web_slinging, ball},
          {:timer, {:sling, player}, @sling_ms, n + 1}
        ]

      _ ->
        []
    end
  end

  defp there?(ctx, player, quest), do: Context.spawned(ctx, {:freed, player, quest}) != []
  defp appear_soon(player, quest), do: [{:timer, {:appear, player, quest}, @return_ms}]

  defp stand({_who, player, quest} = tag, creature_id) do
    freed = @freed[quest]

    [
      {:spawn, creature_id, freed.at, only_for: player, tag: tag, yaw: freed.yaw},
      {:set_flags, {:spawned, tag}, @inert}
    ]
  end

  defp run(player, quest) do
    freed = @freed[quest]
    tag = {:runner, player, quest}

    stand(tag, freed.runner_id) ++
      [
        {:say, {:spawned, tag}, {:line, freed.line}},
        {:timer, {:run, player, quest}, @run_ms, {freed.at, freed.path}}
      ]
  end

  defp gone(player, quest) do
    [
      {:cancel_timer, {:appear, player, quest}},
      {:cancel_timer, {:run, player, quest}},
      {:despawn, {:spawned, {:freed, player, quest}}},
      {:despawn, {:spawned, {:runner, player, quest}}}
    ]
  end
end

defmodule BezgelorWorld.Scripts.EightLeggedHeelTurn.Syra do
  @moduledoc """
  Syra, Queen of the Direweb (54977), whom "An Eight-Legged Heel-Turn" has the player kill: the lines the recording
  shows as the fight starts and as she dies (LocalizedText 615344 and 615349).
  """
  use BezgelorWorld.Script, creature: [54_977]

  @fight 615_344
  @dies 615_349

  @impl true
  def on_enter_combat(_target, _ctx), do: [{:say, :self, {:line, @fight}}]

  @impl true
  def on_death(_killer, _ctx), do: [{:say, :self, {:line, @dies}}]
end
