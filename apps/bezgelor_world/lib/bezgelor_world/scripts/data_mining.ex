defmodule BezgelorWorld.Scripts.DataMining do
  @moduledoc """
  The colour game of a quest's panel: "Data Mining" (7027, Celestion, the Darkwhisper Enclave, #1566). Its two steps,
  "Complete one session of Mining Data" (13554) and the hidden "Hit Colors at the right time" (12852, 30), name no unit
  and have a marker at the panel, so being there did them. The same panel has the challenge "Dancing with Data" (536,
  #4054): the same thirty nodes, faster, in one row. Being in its circle of 76 m did that one.

  What the game is comes from the client's tables and the recordings:

    * **The panel**, the Datapad Interface (33347), gives the buff "Data Mining" (Spell4 36494): a bar of three buttons,
      yellow, green and red, for as long as the player is within 16 m of it (Prerequisite 13920).
    * **The nodes** (33271 to 33273) rise from the bottom of the display through the File Selector Reticules, each colour
      in its own lane (WorldLocation2 25653 to 25655). A button pressed as a node of its colour is in its reticule
      mines it: the node bursts, which is its death.
    * **A whole session** (https://www.youtube.com/watch?v=ZhqN0-Uq1g4&t=722): the instruction for 10 s, a big 3, 2, 1
      over the display, the first node 7 s after the bar, one more every 1.5 s, all at one speed, and 30 hits in a row.
    * **Its end** (there and https://www.youtube.com/watch?v=0YyiRXI8Rsk): with the last hit the step is done and the
      bar gone, while the nodes on their way still rise.
    * **The challenge** (https://www.youtube.com/watch?v=ZhqN0-Uq1g4&t=794 and
      https://www.youtube.com/watch?v=GEmSTyCnO6A&t=19): the panel gives and starts it once the quest is done, and so
      does Start in the challenge log. The countdown has its texts, the first node leaves 8.9 s after the bar and one
      more every 1.03 s, the medals are at 10, 20 and 30 in a row, and with the thirtieth all is gone at once.

  Designed (docs/design/designed-values.md, "Data Mining's game"), as no recording shows it: the order of the colours,
  how far off a press still counts, what a missed node, a wrong button and the end of the time do, that a session
  goes on from the hits of the one before, and that each player has nodes of their own. For the challenge: that a miss
  begins the row again at 0 while the clock and the medals won stay, and what a miss is.

  A session ends when its bar does: the script looks for it before each node, so distance needs no more. (A death
  leaves the bar, `BezgelorWorld.Spell.Auras.ends_on_death?/1`: `on_unit_death/3` ends the session.) The challenge's
  ends with its run too, for which the script looks once a second. A player has one session: while the challenge runs it
  is the challenge's, and a hit then counts for the quest as well.
  `BezgelorWorld.Scripts.DataMining.Buttons` hears the buttons.
  """
  use BezgelorWorld.Script, map: 51, objectives: [13_554, 12_852]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.{Context, CountdownNumber}

  @accepted 1
  @completed 3

  # One entry per game. Steps are `{objective, its index}`; a lane's node starts at `from` and is in its reticule at the
  # height `reticule`; `top` is the height it stops at (WorldLocation2 49484, over the middle reticule). The numbers of
  # the countdown hang there too, with their middle at `numbers_at`, as high as the recording has it. The panel is used,
  # and the challenge's session begins, within `reach_m` of `at` (WorldLocation2 28272, Prerequisite 13920). `challenge`
  # holds what is its own in the challenge.
  @games [
    %{
      quest: 7027,
      panel: 33_347,
      at: {2415.8083, -919.7285, -2486.7266},
      reach_m: 16.0,
      panel_step: 0,
      session: {13_554, 1},
      hits: {12_852, 2},
      count: 30,
      time_ms: 180_000,
      bar: 36_494,
      lanes: [
        %{
          button: 36_481,
          node: 33_271,
          from: {2421.6125, -918.5005, -2479.0171},
          reticule: -914.0654
        },
        %{
          button: 36_482,
          node: 33_272,
          from: {2417.5842, -918.4976, -2478.0718},
          reticule: -914.0659
        },
        %{
          button: 36_483,
          node: 33_273,
          from: {2413.6602, -918.4227, -2476.8015},
          reticule: -914.0795
        }
      ],
      top: -913.3782,
      speed: 1.53,
      countdown: %{from: 3, first_ms: 1_500, every_ms: 1_500},
      numbers_at: {2417.4561, -915.35, -2478.7844},
      first_node_ms: 7_000,
      node_every_ms: 1_500,
      # a press counts from so long before a node is in the middle of its reticule until so long after
      window_ms: -450..800,
      # "Use the datapad's action bar buttons to extract Datapoints ...", "You missed a data node!"
      texts: %{how: 340_820, missed: 338_728},
      how_ms: 10_000,
      challenge: %{
        id: 536,
        countdown: %{from: 3, first_ms: 4_200, every_ms: 1_500},
        first_node_ms: 8_900,
        node_every_ms: 1_030,
        # "Extract Datapoints as they reach the center ...", "Dataset loading in $c(count)....",
        # "Dataset Loaded! Begin Datamining."
        texts: %{how: 340_821, loading: 339_679, loaded: 339_671, missed: 338_728},
        how_ms: 4_000
      }
    }
  ]

  @missed_ms 2_000
  @loading_ms 1_450
  @loaded_ms 5_000
  @watch_ms 1_000
  # A second press of the same button so soon after its hit is the finger's, not a miss.
  @double_press_ms 300

  @doc "The games: their quest, panel, buttons, places, pace and texts."
  def games, do: @games

  @doc "Is Creature2 `creature_id` a game's panel? It stays usable until the quest's steps are done."
  def panel?(creature_id), do: Enum.any?(@games, &(&1.panel == creature_id))

  # The state: who plays, `%{player => %{game, challenge, next, nodes, hit}}`; `challenge` is its id in the challenge's
  # session, else nil; `hit` is the last one, `{button, now/1}`; `nodes` are those on their way, by number:
  # `%{button (nil: mined), middle (when it is in the middle of its reticule, `now/1`), told (its miss was said)}`.
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: panel}, _kind, ctx) do
    game = Enum.find(@games, &(&1.panel == panel))

    cond do
      game == nil or is_map_key(state(ctx), guid) ->
        :ok

      runs?(ctx, guid, game.challenge.id) ->
        begin(ctx, guid, game, game.challenge)

      open?(ctx, guid, game) ->
        begin(ctx, guid, game, nil)

      # The quest is done: the panel has its challenge for who does not know it yet (the client offers it to nobody else).
      Context.quest_state(ctx, guid, game.quest) == @completed ->
        id = game.challenge.id

        [
          {:challenge, guid, :give, id},
          {:signal, :self, :challenge_started, %{player: guid, challenge: id}}
        ]

      true ->
        :ok
    end
  end

  # The hits that being at the panel gave before the game was there do not count: they go as the panel is first used.
  @impl true
  def on_objective_update(%{guid: guid}, quest, index, 1, ctx) do
    game = Enum.find(@games, &(&1.quest == quest and &1.panel_step == index))

    if game != nil and hits(ctx, guid, game) > 0,
      do: [{:reset_objective, guid, quest, elem(game.hits, 1)}],
      else: :ok
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_timer({:count, guid}, 0, ctx),
    do: playing(ctx, guid, &[say(guid, :informational, &1.game.texts.loaded, @loaded_ms)])

  def on_timer({:count, guid}, n, ctx) do
    playing(ctx, guid, fn %{game: %{countdown: count, texts: texts} = game} ->
      loading =
        for {:loading, text} <- texts,
            do:
              say(guid, :informational, text, @loading_ms, [
                ServerStoryPanelCustomShow.number("count", n)
              ])

      next =
        if n > 1 or is_map_key(texts, :loaded),
          do: [{:timer, {:count, guid}, count.every_ms, n - 1}],
          else: []

      [{:packet, guid, CountdownNumber.show(n, game.numbers_at)}] ++ loading ++ next
    end)
  end

  def on_timer({:node, guid}, _data, ctx),
    do:
      playing(
        ctx,
        guid,
        &if(goes_on?(ctx, guid, &1), do: node(ctx, guid, &1), else: stop(ctx, guid))
      )

  def on_timer({:watch, guid}, _data, ctx) do
    playing(
      ctx,
      guid,
      &if(goes_on?(ctx, guid, &1),
        do: [{:timer, {:watch, guid}, @watch_ms}],
        else: stop(ctx, guid)
      )
    )
  end

  # (it goes also when the session is over)
  def on_timer({:gone, guid, n}, _data, ctx) do
    gone = {:despawn, {:spawned, {guid, n}}}

    case state(ctx) do
      %{^guid => %{nodes: %{^n => node}} = run} = s ->
        missed = if node.button != nil and not node.told, do: missed(guid, run), else: []
        {[gone | missed], Map.put(s, guid, %{run | nodes: Map.delete(run.nodes, n)})}

      _ ->
        [gone]
    end
  end

  def on_timer({:time_up, guid}, _data, ctx), do: stop(ctx, guid)

  @impl true
  def on_signal(:colour_button, {guid, button}, ctx) do
    playing(ctx, guid, fn run ->
      at = now(ctx)
      hit = Enum.find(run.nodes, fn {_n, node} -> hit?(node, button, at, run.game) end)

      cond do
        run.challenge != nil and not runs?(ctx, guid, run.challenge) -> stop(ctx, guid)
        hit != nil -> mined(ctx, guid, %{run | hit: {button, at}}, elem(hit, 0))
        double_press?(run.hit, button, at) -> :ok
        true -> {missed(guid, run), Map.put(state(ctx), guid, told(run))}
      end
    end)
  end

  # The challenge began to run: with the panel's use above, or from the client's log or a group's offer, which the zone
  # tells (`Zone.PlayerChallenges.choice/4`). Farther from the panel only its clock runs, until the panel is used.
  def on_signal(:challenge_started, %{player: guid, challenge: id}, ctx) do
    game = Enum.find(@games, &(&1.challenge.id == id))

    if game != nil and runs?(ctx, guid, id) and at_panel?(ctx, guid, game),
      do: begin(ctx, guid, game, game.challenge),
      else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @doc "Does a press of `button` at `at` mine the node: its colour, while it is in its reticule?"
  def hit?(node, button, at, game),
    do: node.button == button and (at - node.middle) in game.window_ms

  defp double_press?({button, hit_at}, button, at), do: at - hit_at <= @double_press_ms
  defp double_press?(_hit, _button, _at), do: false

  # Dropped, failed or handed in: nothing of it stays. (A session that did the step has ended before. The challenge's
  # goes on.)
  @impl true
  def on_quest_state_change(%{guid: guid}, quest, new, _old, ctx) when new != @accepted,
    do:
      playing(
        ctx,
        guid,
        &if(&1.challenge == nil and &1.game.quest == quest, do: stop(ctx, guid), else: :ok)
      )

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :player, guid: guid}, _killer, ctx), do: stop(ctx, guid)
  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx), do: stop(ctx, guid)
  def on_remove_from_map(_entity, _ctx), do: :ok

  # The session of the quest (`challenge` nil) or of the challenge, whose own values stand in place of the quest's. One
  # that runs gives way.
  defp begin(ctx, guid, game, challenge) do
    before = with %{^guid => run} <- state(ctx), do: over(guid, run), else: (_ -> [])
    game = Map.merge(game, challenge || %{})
    run = %{game: game, challenge: challenge && challenge.id, next: 1, nodes: %{}, hit: nil}
    {before ++ start(guid, run), Map.put(state(ctx), guid, run)}
  end

  defp start(guid, %{game: game} = run) do
    [
      {:apply_aura, guid, game.bar},
      say(guid, :default, game.texts.how, game.how_ms),
      {:timer, {:count, guid}, game.countdown.first_ms, game.countdown.from},
      {:timer, {:node, guid}, game.first_node_ms},
      # (the challenge has a clock of its own)
      if(run.challenge,
        do: {:timer, {:watch, guid}, @watch_ms},
        else: {:timer, {:time_up, guid}, game.time_ms}
      )
    ]
  end

  defp goes_on?(ctx, guid, run),
    do:
      Context.has_aura?(ctx, guid, run.game.bar) and
        (run.challenge == nil or runs?(ctx, guid, run.challenge))

  # A node of a colour drawn here, and the next one's timer.
  defp node(ctx, guid, %{game: game, next: n} = run) do
    lane = Enum.random(game.lanes)
    {x, y, z} = lane.from
    middle = round((lane.reticule - y) / game.speed * 1000)
    rise = round((game.top - y) / game.speed * 1000)
    who = {:spawned, {guid, n}}
    path = [{0, lane.from, {x, y, z - 1}}, {rise, {x, game.top, z}, {x, game.top, z - 1}}]

    {[
       {:spawn, lane.node, lane.from,
        only_for: guid, tag: {guid, n}, keep_height: true, credit: false},
       {:set_flags, who, %{passive: true, never_fights: true, untargetable: true}},
       {:pose, who, path, :still},
       {:timer, {:gone, guid, n}, max(rise, middle + game.window_ms.last)},
       {:timer, {:node, guid}, game.node_every_ms}
     ],
     Map.put(state(ctx), guid, %{
       run
       | next: n + 1,
         nodes:
           Map.put(run.nodes, n, %{button: lane.button, middle: now(ctx) + middle, told: false})
     })}
  end

  # The burst is the node's death. With the last hit the session is over: the quest's nodes on their way still rise, the
  # challenge's are gone at once.
  defp mined(ctx, guid, run, n) do
    burst = [{:kill, {:spawned, {guid, n}}} | credit(ctx, guid, run)]

    cond do
      not last?(ctx, guid, run) ->
        {burst, Map.put(state(ctx), guid, put_in(run, [:nodes, n, :button], nil))}

      run.challenge != nil ->
        {burst ++ over(guid, %{run | nodes: Map.delete(run.nodes, n)}),
         Map.delete(state(ctx), guid)}

      true ->
        {burst ++ over(guid, %{run | nodes: %{}}), Map.delete(state(ctx), guid)}
    end
  end

  # What a hit counts for: the challenge in its session, and the quest in either while its step is open. (Not before the
  # panel's step: hits from before it go with it, `on_objective_update/5`.)
  defp credit(ctx, guid, %{game: game} = run) do
    challenge = if run.challenge, do: [{:challenge, guid, {:advance, 1}, run.challenge}], else: []

    quest =
      cond do
        not open?(ctx, guid, game) or progress(ctx, guid, game, game.panel_step) == 0 -> []
        hits(ctx, guid, game) + 1 >= game.count -> [game.hits, game.session]
        true -> [game.hits]
      end

    challenge ++ for({objective, _index} <- quest, do: {:advance_objective, guid, objective, 1})
  end

  defp last?(ctx, guid, %{challenge: nil, game: game}),
    do: hits(ctx, guid, game) + 1 >= game.count

  defp last?(ctx, guid, %{challenge: id, game: game}),
    do: Context.challenge(ctx, guid, id).count + 1 >= game.count

  # The miss of the next node to leave was said with the press: its leaving does not say it again.
  defp told(run) do
    case run.nodes
         |> Enum.filter(fn {_n, node} -> node.button != nil end)
         |> Enum.min(fn -> nil end) do
      nil -> run
      {n, _node} -> put_in(run, [:nodes, n, :told], true)
    end
  end

  # The session ends before its last hit, and with it the challenge's row.
  defp stop(ctx, guid),
    do: playing(ctx, guid, &{over(guid, &1) ++ new_row(guid, &1), Map.delete(state(ctx), guid)})

  # The bar and the timers go, and the nodes.
  defp over(guid, run) do
    nodes =
      for {n, _node} <- run.nodes,
          a <- [{:cancel_timer, {:gone, guid, n}}, {:despawn, {:spawned, {guid, n}}}],
          do: a

    [
      {:remove_aura, guid, run.game.bar}
      | for(t <- [:count, :node, :time_up, :watch], do: {:cancel_timer, {t, guid}})
    ] ++ nodes
  end

  # (nothing when the challenge runs no more)
  defp new_row(_guid, %{challenge: nil}), do: []
  defp new_row(guid, %{challenge: id}), do: [{:challenge, guid, :restart, id}]

  defp playing(ctx, guid, fun) do
    case state(ctx) do
      %{^guid => run} -> fun.(run)
      _ -> :ok
    end
  end

  defp open?(ctx, guid, game),
    do:
      Context.quest_state(ctx, guid, game.quest) == @accepted and
        (progress(ctx, guid, game, elem(game.session, 1)) == 0 or hits(ctx, guid, game) < game.count)

  defp runs?(ctx, guid, challenge), do: Context.challenge(ctx, guid, challenge) != nil

  defp at_panel?(ctx, guid, game) do
    case Context.player(ctx, guid) do
      %{position: position} -> Context.distance(position, game.at) <= game.reach_m
      _ -> false
    end
  end

  defp hits(ctx, guid, game), do: progress(ctx, guid, game, elem(game.hits, 1))

  defp progress(ctx, guid, game, index),
    do: Enum.at(Context.quest_objectives(ctx, guid, game.quest) || [], index, 0)

  # A miss says so, and begins the challenge's row again. (In the Informational window the line would cover the middle
  # reticule while nodes are in it.)
  defp missed(guid, run),
    do: [say(guid, :center, run.game.texts.missed, @missed_ms) | new_row(guid, run)]

  defp say(guid, type, text_id, ms, actors \\ []),
    do:
      {:packet, guid,
       ServerStoryPanelCustomShow.new(type, text_id, duration_ms: ms, actors: actors)}
end

defmodule BezgelorWorld.Scripts.DataMining.Buttons do
  @moduledoc "The buttons of `BezgelorWorld.Scripts.DataMining`: Transfer, Copy and Deprecate (Spell4 36481 to 36483)."
  use BezgelorWorld.Script,
    spell:
      for(game <- BezgelorWorld.Scripts.DataMining.games(), lane <- game.lanes, do: lane.button)

  @impl true
  def on_cast(player, button, _hit, _ctx), do: [{:signal, :map, :colour_button, {player, button}}]
end
