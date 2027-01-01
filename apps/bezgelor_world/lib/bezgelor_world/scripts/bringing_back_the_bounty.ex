defmodule BezgelorWorld.Scripts.BringingBackTheBounty do
  @moduledoc """
  "Bringing Back the Bounty" (Farside; Exile Quest2 6182, Dominion 6472; GitHub #3907): the player brings the bandit
  Vicious Vlogg to Spigo, "smacking him around when needed", past the traps and friends he leads them to.

  From the client tables:

    * **The Smack**: Spell4 32744 "Smack - Q6182 Q6472" (a 1 s cast, 2 m, a 5 s cooldown), whose one effect is a
      RavelSignal 1.5 s after the cast. It is the only button of ActionBarShortcutSet 263, which the step shows
      (`BezgelorWorld.Zone.StepBars`).
    * **The ways**: Spline2 7817 (Exile) and 8062 (Dominion), whose nodes carry the events 1 to 8.
    * **The units** at those nodes, named after the quest or its neighbour 6178: the Battlebot Flamethrowers 28494 (Spell4
      32914), the Multi Explosive Traps 28309 (32915), the Darkspur 28119 and 28120, the Destroyerbot 28483 and its
      traps 28493 (32913), and the lines Vlogg has for each of them (LocalizedText).

  A recording of the Exile quest on the retail servers (https://www.youtube.com/watch?v=BLIwDKDgPAk&t=266) shows what
  happens at each event, which this script does: Vlogg walks to the first by himself, kneels at each, and a Smack sends
  him to the next, 1.5 s after its cast. Event 2: two pairs of Flamethrowers across the way; 3: three Darkspur who
  have been waiting there; 4: three who come; 5: four traps, one after the other under the player's feet; 6 and 7:
  nothing. The seventh Smack does the first step where he kneels and brings the Destroyerbot; once it is dead, the last
  one has him run past event 8 to Spigo.

  Each player has a Vlogg of their own, whom nobody else sees and nobody can hurt. A player who comes back finds him
  where the quest's steps say: at the start, or at event 7. Designed: docs/design/designed-values.md, "Escorts and tours".
  """
  use BezgelorWorld.Script, map: 1421, objectives: [9828, 9833, 9999, 10_001]

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context

  @vlogg 28_108
  @swindler 28_120
  @doubledealer 28_119
  @flamethrower 28_494
  @flames 32_914
  @trap 28_309
  @trap_blast 32_915
  @destroyerbot 28_483
  @bot_trap 28_493
  @bot_trap_blast 32_913

  # Each quest's way, its steps (the escort, the Destroyerbot, the hand-over) and who takes Vlogg.
  @quests [
    %{quest: 6182, steps: [9828, 9831, 9833], spline: 7817, spigo: 27_647},
    %{quest: 6472, steps: [9999, 10_000, 10_001], spline: 8062, spigo: 29_360}
  ]
  @quest_ids Enum.map(@quests, & &1.quest)

  # The stops are the ways' events 1 to 7, the start (0) and the end (8).
  @bot_stop 7
  @end_stop 8

  # Spigo's call as the quest is taken, the box at the first stop and the one at the end.
  @call 243_371
  @smack_box 243_372
  @delivered_box 243_374
  # What Vlogg says as he leaves a stop, and as he gets to one.
  @leaves %{
    1 => 246_936,
    2 => 246_937,
    3 => 247_552,
    4 => 254_408,
    5 => 254_373,
    6 => 254_358,
    7 => 247_568
  }
  @arrives %{2 => 243_373, 3 => 247_551, 4 => 254_400, 5 => 254_368, 7 => 247_564}
  @on_the_way 246_023

  # The StandState that holds an Emotes row's animation, and the row "kneel".
  @emote_state 7
  @kneel 20

  # Timed in the recording.
  @set_off_ms 2_000
  @on_the_way_ms 5_500
  @walk_speed 4.6
  @run_speed 10.0
  @rise_ms 500
  @smack_ms 1_500
  @flames_ms 6_500
  @first_trap_ms 1_000
  @trap_every_ms 2_500
  @traps 4
  @bot_ms 3_000

  # Designed.
  @tick_ms 500
  @start_range 40.0
  @rejoin_range 60.0
  @lost_range 100.0
  @lost_ms 180_000
  @stays_ms 20_000
  @bot_again_ms 10_000
  @bot_trap_range 4.0

  @inert %{passive: true, stationary: true, invulnerable: true, untargetable: true}

  @impl true
  def on_load(_ctx),
    do: {[{:timer, :tick, @tick_ms}], %{ways: Enum.flat_map(@quests, &way/1), runs: %{}, n: 0, met: MapSet.new()}}

  # -- the player's side ----------------------------------------------------------------------------------------------

  @impl true
  def on_quest_state_change(%{guid: guid}, quest, new, old, ctx) when quest in @quest_ids do
    accepted = QuestLog.state(:accepted)

    cond do
      new == accepted ->
        {started, s} = start(state(ctx), ctx, guid)
        {if(old == accepted, do: [], else: call(s, guid, quest)) ++ started, s}

      new == QuestLog.state(:achieved) ->
        :ok

      new == QuestLog.state(:completed) ->
        with %{n: n} <- state(ctx).runs[{guid, quest}],
             do: [{:timer, {:leave, {guid, quest}, n}, @stays_ms}],
             else: (_ -> :ok)

      true ->
        stop(state(ctx), &(&1.key == {guid, quest}))
    end
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx),
    do: stop(state(ctx), &(&1.guid == guid))

  def on_remove_from_map(_entity, _ctx), do: :ok

  # A Smack landed: it counts for the player's own Vlogg, while he kneels.
  @impl true
  def on_signal(:smacked, %{player: guid, targets: targets}, ctx) do
    s = state(ctx)

    smacked =
      Enum.find(Map.values(s.runs), fn run ->
        run.guid == guid and run.stage == :kneels and
          Enum.any?(Context.spawned(ctx, tag(run, :vlogg)), &(&1 in targets))
      end)

    case smacked do
      nil ->
        :ok

      %{stop: @bot_stop, bot: :to_come} = run ->
        {[timer(run, :escorted, @smack_ms), timer(run, :bot, @bot_ms)],
         put_run(s, %{run | stage: :fights, bot: :called})}

      run ->
        {[timer(run, :rise, @rise_ms), timer(run, :run, @smack_ms)],
         put_run(s, %{run | stage: :runs})}
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # -- the run's timers -----------------------------------------------------------------------------------------------

  @impl true
  def on_timer(:tick, _data, ctx) do
    {started, s} =
      ctx
      |> Context.players_on_quests(@quest_ids)
      |> Enum.reduce({[], state(ctx)}, fn guid, {actions, s} ->
        {more, s} = start(s, ctx, guid)
        {actions ++ more, s}
      end)

    {looked, s} =
      s.runs
      |> Map.values()
      |> Enum.reduce({[], s}, fn run, {actions, s} ->
        {more, run} = look(run, ctx)
        {actions ++ more, put_run(s, run)}
      end)

    {ended, s} = stop(s, &lost?(&1, ctx))
    {started ++ looked ++ ended ++ [{:timer, :tick, @tick_ms}], s}
  end

  def on_timer({what, key, n}, _data, ctx) do
    s = state(ctx)

    case s.runs[key] do
      %{n: ^n} = run ->
        {actions, run} = step(what, run, ctx)
        if run == :over, do: stop(s, &(&1.key == key)), else: {actions, put_run(s, run)}

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp step(:on_the_way, run, _ctx), do: {[say(run, @on_the_way)], run}
  defp step(:rise, run, _ctx), do: {[{:stand_state, vlogg(run), 0, 0, :held}], run}
  defp step(:run, run, _ctx), do: leg(run, @run_speed)
  defp step(:walk, run, _ctx), do: leg(run, @walk_speed)

  defp step(:arrive, run, ctx) do
    {there, run} = at_stop(run.stop, %{run | stage: :kneels}, ctx)

    {[{:stand_state, vlogg(run), @emote_state, @kneel, :held}] ++
       say(run, @arrives, run.stop) ++ there, run}
  end

  defp step(:flames_out, run, _ctx), do: {[{:despawn, {:spawned, tag(run, :flamethrowers)}}], run}

  # A trap where the player stands.
  defp step(:trap, run, ctx) do
    run = %{run | traps: run.traps + 1}
    trap = tag(run, {:trap, run.traps})
    more = if run.traps < @traps, do: [timer(run, :trap, @trap_every_ms)], else: []

    case Context.player(ctx, run.guid) do
      %{alive?: true, position: at} ->
        {[
           {:spawn, @trap, at, %{tag: trap}},
           {:set_flags, {:spawned, trap}, @inert},
           {:cast, {:spawned, trap}, @trap_blast, nil} | more
         ], run}

      _ ->
        {more, run}
    end
  end

  defp step(:escorted, run, _ctx),
    do: {[{:advance_objective, run.guid, hd(run.way.steps), 1}], run}

  # The Destroyerbot, on the way ahead, and its traps round the stop.
  defp step(:bot, %{stage: :fights} = run, ctx) do
    bot = tag(run, :bot)
    traps = tag(run, :bot_traps)

    ring =
      if Context.spawned(ctx, traps) == [],
        do:
          for(
            k <- 0..5,
            angle = (k + 0.5) * :math.pi() / 3,
            at = spot(run.way, @bot_stop, 12.0 * :math.cos(angle), 12.0 * :math.sin(angle)),
            do: {:spawn, @bot_trap, at, %{tag: traps, ground: true}}
          ) ++
            [{:set_flags, {:spawned, traps}, @inert}],
        else: []

    {[
       {:spawn, @destroyerbot, spot(run.way, @bot_stop, 18.0, 0.0),
        %{tag: bot, ground: true, yaw: back(run.way, @bot_stop)}},
       {:engage, {:spawned, bot}, run.guid}
       | again(run, bot) ++ ring
     ], %{run | bot: :here}}
  end

  defp step(:bot, run, _ctx), do: {[], run}
  defp step(:leave, _run, _ctx), do: {[], :over}

  # One that comes again is there for the step alone; it fights as the first did.
  defp again(%{again?: true}, bot),
    do: [{:set_flags, {:spawned, bot}, %{no_loot: true, no_experience: true, own_abilities: true}}]

  defp again(_run, _bot), do: []

  # Off to the next stop.
  defp leg(run, speed) do
    run = %{run | stop: run.stop + 1, stage: :runs}
    points = run.way.legs[run.stop]
    ms = round(way_length([run.way.stops[run.stop - 1] | points]) / speed * 1000)

    {say(run, @leaves, run.stop - 1) ++
       [{:move_path, vlogg(run), points, speed}, timer(run, :arrive, ms)], run}
  end

  # -- what waits at the stops ----------------------------------------------------------------------------------------

  defp at_stop(1, run, _ctx), do: {[panel(run, :urgent, @smack_box)], run}

  # Two pairs, one at Vlogg and one behind him, each on both sides of the way, whose flames meet across it.
  defp at_stop(2, run, _ctx) do
    pairs =
      for ahead <- [0.0, -5.0], across <- [-6.0, 6.0] do
        at = spot(run.way, 2, ahead, across)

        {:spawn, @flamethrower, at,
         %{
           tag: tag(run, :flamethrowers),
           ground: true,
           yaw: yaw(at, spot(run.way, 2, ahead, 0.0))
         }}
      end

    them = {:spawned, tag(run, :flamethrowers)}

    {pairs ++
       [
         {:set_flags, them, @inert},
         {:cast, them, @flames, nil, instant: true},
         timer(run, :flames_out, @flames_ms)
       ], run}
  end

  defp at_stop(3, run, _ctx) do
    them = {:spawned, tag(run, {:darkspur, 3})}
    {[{:clear_flags, them, [:passive]}, {:engage, them, run.guid}], run}
  end

  defp at_stop(4, run, _ctx),
    do: {darkspur(run, 4) ++ [{:engage, {:spawned, tag(run, {:darkspur, 4})}, run.guid}], run}

  defp at_stop(5, run, _ctx), do: {[timer(run, :trap, @first_trap_ms)], run}

  defp at_stop(@end_stop, run, _ctx),
    do:
      {[
         panel(run, :informational, @delivered_box),
         {:advance_objective, run.guid, List.last(run.way.steps), 1}
       ], %{run | stage: :delivered}}

  defp at_stop(_stop, run, _ctx), do: {[], run}

  # Two Swindlers and a Doubledealer on the way ahead of a stop.
  defp darkspur(run, stop) do
    for {creature, across} <- [{@swindler, -5.0}, {@doubledealer, 0.0}, {@swindler, 5.0}] do
      {:spawn, creature, spot(run.way, stop, 12.0, across),
       %{tag: tag(run, {:darkspur, stop}), ground: true, yaw: back(run.way, stop)}}
    end
  end

  # -- each look at a run ---------------------------------------------------------------------------------------------

  # At the Destroyerbot: dead, it is over, and Vlogg can be sent on; dead by the hand of others, another comes.
  defp look(%{stage: :fights} = run, ctx) do
    cond do
      done?(ctx, run, 1) ->
        # (in a group one kill counts for all: whose own still stands need not fight it)
        {[{:despawn, {:spawned, tag(run, :bot_traps)}} | for(bot <- standing(run, ctx), do: {:despawn, bot})],
         %{run | stage: :kneels, bot: :dead}}

      run.bot == :here and standing(run, ctx) == [] ->
        {[timer(run, :bot, @bot_again_ms)], %{run | again?: true, bot: :called}}

      true ->
        spring(note_distance(run, ctx), ctx)
    end
  end

  defp look(run, ctx), do: {[], note_distance(run, ctx)}

  # The Destroyerbot of this run, alive.
  defp standing(run, ctx) do
    for bot <- Context.spawned(ctx, tag(run, :bot)), match?(%{alive?: true}, Context.creature(ctx, bot)), do: bot
  end

  # A trap of the Destroyerbot's goes off once a player comes near it.
  defp spring(run, ctx) do
    sprung =
      for trap <- Context.spawned(ctx, tag(run, :bot_traps)),
          trap not in run.sprung,
          %{position: at} <- [Context.creature(ctx, trap)],
          Context.players_in_range(ctx, at, @bot_trap_range) != [],
          do: trap

    {for(trap <- sprung, do: {:cast, trap, @bot_trap_blast, nil}),
     %{run | sprung: sprung ++ run.sprung}}
  end

  defp note_distance(run, ctx) do
    with %{position: position} <- Context.player(ctx, run.guid),
         true <- Context.distance(position, run.way.stops[run.stop]) <= @lost_range do
      %{run | far_since: nil}
    else
      _ -> %{run | far_since: run.far_since || Context.now(ctx)}
    end
  end

  defp lost?(run, ctx), do: run.far_since != nil and Context.now(ctx) - run.far_since >= @lost_ms

  # -- starting and ending --------------------------------------------------------------------------------------------

  # The player's quest has a step to do with Vlogg, they have none, and they are where he is: he is there.
  defp start(s, ctx, guid) do
    with %{alive?: true, arriving?: false, position: position, character_id: character_id} <-
           Context.player(ctx, guid),
         %{} = way <-
           Enum.find(
             s.ways,
             &(Context.quest_state(ctx, guid, &1.quest) == QuestLog.state(:accepted))
           ),
         key = {guid, way.quest},
         false <- is_map_key(s.runs, key),
         {stop, bot} <- place(ctx, guid, way, position) do
      run = %{
        key: key,
        n: s.n + 1,
        guid: guid,
        way: way,
        stop: stop,
        # :runs, :kneels, :fights (at the Destroyerbot's stop, until it is dead) and :delivered
        stage: if(stop == 0, do: :runs, else: if(bot == :dead, do: :kneels, else: :fights)),
        bot: bot,
        # (a player's guid changes with the world, the character's id does not)
        character_id: character_id,
        # their Destroyerbot has fallen once already, in this run or in one before
        again?: MapSet.member?(s.met, {character_id, way.quest}),
        traps: 0,
        sprung: [],
        far_since: nil
      }

      him = [
        {:spawn, @vlogg, way.stops[stop],
         %{tag: tag(run, :vlogg), only_for: guid, yaw: ahead(way, stop)}},
        {:set_flags, vlogg(run), %{passive: true, stationary: true, invulnerable: true}}
      ]

      {him ++ first(run), put_run(%{s | n: run.n}, run)}
    else
      _ -> {[], s}
    end
  end

  defp first(%{stop: 0} = run) do
    waiting = {:spawned, tag(run, {:darkspur, 3})}

    [timer(run, :walk, @set_off_ms), timer(run, :on_the_way, @on_the_way_ms)] ++
      darkspur(run, 3) ++ [{:set_flags, waiting, %{passive: true}}]
  end

  defp first(run) do
    bot = if run.bot == :called, do: [timer(run, :bot, @bot_ms)], else: []
    [{:stand_state, vlogg(run), @emote_state, @kneel, :held} | bot]
  end

  # The stop he is at for the steps done, and how it stands with the Destroyerbot; nil when the player is not near.
  defp place(ctx, guid, way, position) do
    near? = fn stop, range -> Context.distance(position, way.stops[stop]) <= range end
    there? = near?.(@bot_stop, @rejoin_range) or near?.(@end_stop, @rejoin_range)

    case Enum.map(0..2, &done?(ctx, guid, way.quest, &1)) do
      [false | _] -> if near?.(0, @start_range), do: {0, :to_come}
      [true, false, _] -> if there?, do: {@bot_stop, :called}
      [true, true, false] -> if there?, do: {@bot_stop, :dead}
      _ -> nil
    end
  end

  defp stop(s, stop?) do
    {stopped, kept} = Enum.split_with(s.runs, fn {_key, run} -> stop?.(run) end)

    units =
      [:vlogg, :flamethrowers, {:darkspur, 3}, {:darkspur, 4}, :bot, :bot_traps] ++
        for(k <- 1..@traps, do: {:trap, k})

    {for({_key, run} <- stopped, unit <- units, do: {:despawn, {:spawned, tag(run, unit)}}),
     %{s | runs: Map.new(kept)}}
  end

  # Spigo's call.
  defp call(s, guid, quest) do
    for %{quest: ^quest, spigo: spigo} <- s.ways,
        do: {:talking_head, guid, {:text, @call, spigo, %{duration_ms: 10_000}}}
  end

  # -- the ways -------------------------------------------------------------------------------------------------------

  # A quest with its way's points: the start, and the leg to each stop. The first and the last node of a spline only
  # shape its curve. None without the client's tables.
  defp way(%{spline: spline} = quest) do
    with {:ok, %{nodes: nodes}} <- Store.get_spline(spline),
         [start | rest] <-
           nodes
           |> Enum.slice(1..-2//1)
           |> Enum.map(&{&1.event_id, {&1.position0, &1.position1, &1.position2}}),
         legs = Enum.chunk_while(rest, [], &leg_points/2, &{:cont, Enum.reverse(&1), []}),
         @end_stop <- length(legs) do
      legs = legs |> Enum.with_index(1) |> Map.new(fn {points, stop} -> {stop, points} end)

      stops =
        legs
        |> Map.new(fn {stop, points} -> {stop, List.last(points)} end)
        |> Map.put(0, elem(start, 1))

      [Map.merge(quest, %{legs: legs, stops: stops})]
    else
      _ -> []
    end
  end

  defp leg_points({event, at}, leg) when event in 1..@bot_stop,
    do: {:cont, Enum.reverse([at | leg]), []}

  defp leg_points({_event, at}, leg), do: {:cont, [at | leg]}

  defp way_length(points),
    do:
      points
      |> Enum.zip(tl(points))
      |> Enum.map(fn {a, b} -> Context.distance(a, b) end)
      |> Enum.sum()

  # The facing (yaw) from a stop along the way, and back to it.
  defp ahead(way, stop), do: yaw(way.stops[stop], hd(way.legs[min(stop + 1, @end_stop)]))
  defp back(way, stop), do: ahead(way, stop) + :math.pi()

  # The point so far ahead of a stop along the way, and so far across it.
  defp spot(way, stop, ahead, across) do
    {x, y, z} = way.stops[stop]
    yaw = ahead(way, stop)

    {x - ahead * :math.sin(yaw) + across * :math.cos(yaw), y,
     z - ahead * :math.cos(yaw) - across * :math.sin(yaw)}
  end

  # (the client's yaw: atan2(-dx, -dz))
  defp yaw({ax, _, az}, {bx, _, bz}), do: :math.atan2(-(bx - ax), -(bz - az))

  # -- small ones -----------------------------------------------------------------------------------------------------

  defp put_run(s, run) do
    s = %{s | runs: Map.put(s.runs, run.key, run)}

    if run.again? or run.bot == :dead,
      do: %{s | met: MapSet.put(s.met, {run.character_id, run.way.quest})},
      else: s
  end

  defp tag(run, unit), do: {unit, run.key, run.n}
  defp vlogg(run), do: {:spawned, tag(run, :vlogg)}
  defp timer(run, what, ms), do: {:timer, {what, run.key, run.n}, ms}
  defp say(run, text_id), do: {:say, vlogg(run), {:text_id, text_id}}
  defp say(run, lines, stop), do: if(id = lines[stop], do: [say(run, id)], else: [])

  defp panel(run, type, text_id),
    do: {:packet, run.guid, ServerStoryPanelCustomShow.new(type, text_id, duration_ms: 5_000)}

  defp done?(ctx, %{guid: guid, way: way}, index), do: done?(ctx, guid, way.quest, index)

  defp done?(ctx, guid, quest, index),
    do: QuestLog.objective_complete?(Context.quest_log(ctx, guid) || QuestLog.new(), quest, index)

  defmodule Smack do
    @moduledoc "Smack, 32744, told to the quest's map script (`BezgelorWorld.Scripts.BringingBackTheBounty`)."
    use BezgelorWorld.Script, spell: 32_744

    @impl true
    def on_cast(player, _spell4_id, targets, _ctx),
      do: [{:signal, :map, :smacked, %{player: player, targets: targets}}]
  end
end
