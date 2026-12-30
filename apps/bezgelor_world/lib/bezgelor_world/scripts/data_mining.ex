defmodule BezgelorWorld.Scripts.DataMining do
  @moduledoc """
  The colour game of a quest's panel: "Data Mining" (7027, Celestion, the Darkwhisper Enclave, #1566). Its two steps,
  "Complete one session of Mining Data" (13554) and the hidden "Hit Colors at the right time" (12852, 30), name no unit
  and have a marker at the panel, so being there did them.

  What the game is comes from the client's tables and two recordings:

    * **The panel**, the Datapad Interface (33347), gives the buff "Data Mining" (Spell4 36494): a bar of three buttons,
      yellow, green and red, for as long as the player is within 16 m of it (Prerequisite 13920).
    * **The nodes** (33271 to 33273) rise from the bottom of the display through the File Selector Reticules, each colour
      in its own lane (WorldLocation2 25653 to 25655). A button pressed as a node of its colour is in its reticule
      mines it: the node bursts, which is its death.
    * **The quest**, from its 12th last hit on (https://www.youtube.com/watch?v=0YyiRXI8Rsk): a node every 1.5 s, all at
      one speed. With the last hit the step is done and the bar gone, while the nodes on their way still rise. Its
      clock then says 2:09 of 3:00, which is 30 hits at that pace.
    * **The challenge** of the same panel, "Dancing with Data" (https://www.youtube.com/watch?v=GEmSTyCnO6A&t=19): the
      countdown, its texts, and 30 hits in a row. Its lines stand where the client has its Informational panel.

  Designed (docs/design/designed-values.md, "Data Mining's game"), as no recording shows it: the order of the colours,
  how far off a press still counts, what a missed node, a wrong button and the end of the time do, that a session
  goes on from the hits of the one before, and that each player has nodes of their own.

  A session ends when its bar does: the script looks for it before each node, so distance needs no more. (A death
  leaves the bar, `BezgelorWorld.Spell.Auras.ends_on_death?/1`: `on_unit_death/3` ends the session.)
  `BezgelorWorld.Scripts.DataMining.Buttons` hears the buttons.
  """
  use BezgelorWorld.Script, map: 51, objectives: [13_554, 12_852]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context

  @accepted 1

  # One entry per game. Steps are `{objective, its index}`; a lane's node starts at `from` and is in its reticule at the
  # height `reticule`; `top` is the height it stops at (WorldLocation2 49484, over the middle reticule).
  @games [
    %{
      quest: 7027,
      panel: 33_347,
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
      first_node_ms: 3_600,
      node_every_ms: 1_500,
      # a press counts from so long before a node is in the middle of its reticule until so long after
      window_ms: -450..800,
      # "Use the datapad's action bar buttons to extract Datapoints ...", "Dataset Loading in $c(count).",
      # "Dataset Loaded! Begin Datamining.", "You missed a data node!"
      texts: %{how: 340_820, loading: 339_670, loaded: 339_671, missed: 338_728}
    }
  ]

  @countdown 3
  @count_ms 1_050
  @how_ms 3_500
  @panel_ms 2_000

  @doc "The games: their quest, panel, buttons, places, pace and texts."
  def games, do: @games

  @doc "Is Creature2 `creature_id` a game's panel? It stays usable until the quest's steps are done."
  def panel?(creature_id), do: Enum.any?(@games, &(&1.panel == creature_id))

  # The state: who plays, `%{player => %{game, next, nodes}}`; `nodes` are those on their way, by number:
  # `%{button (nil: mined), middle (when it is in the middle of its reticule, `now/1`), told (its miss was said)}`.
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: panel}, _kind, ctx) do
    s = state(ctx)
    game = Enum.find(@games, &(&1.panel == panel))

    if game != nil and not is_map_key(s, guid) and open?(ctx, guid, game),
      do: {start(guid, game), Map.put(s, guid, %{game: game, next: 1, nodes: %{}})},
      else: :ok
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
    do: playing(ctx, guid, &[say(guid, :informational, &1.game.texts.loaded, @panel_ms)])

  def on_timer({:count, guid}, n, ctx) do
    playing(ctx, guid, fn run ->
      count = [ServerStoryPanelCustomShow.number("count", n)]

      [
        say(guid, :informational, run.game.texts.loading, @count_ms, count),
        {:timer, {:count, guid}, @count_ms, n - 1}
      ]
    end)
  end

  def on_timer({:node, guid}, _data, ctx) do
    playing(ctx, guid, fn run ->
      if Context.has_aura?(ctx, guid, run.game.bar),
        do: node(ctx, guid, run),
        else: stop(ctx, guid)
    end)
  end

  # (it goes also when the session is over)
  def on_timer({:gone, guid, n}, _data, ctx) do
    gone = {:despawn, {:spawned, {guid, n}}}

    case state(ctx) do
      %{^guid => %{nodes: %{^n => node}} = run} = s ->
        missed = if node.button != nil and not node.told, do: [missed(guid, run.game)], else: []
        {[gone | missed], Map.put(s, guid, %{run | nodes: Map.delete(run.nodes, n)})}

      _ ->
        [gone]
    end
  end

  def on_timer({:time_up, guid}, _data, ctx), do: stop(ctx, guid)

  @impl true
  def on_signal(:colour_button, {guid, button}, ctx) do
    playing(ctx, guid, fn run ->
      case Enum.find(run.nodes, fn {_n, node} -> hit?(node, button, now(ctx), run.game) end) do
        {n, _node} -> mined(ctx, guid, run, n)
        nil -> {[missed(guid, run.game)], Map.put(state(ctx), guid, told(run))}
      end
    end)
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @doc "Does a press of `button` at `at` mine the node: its colour, while it is in its reticule?"
  def hit?(node, button, at, game),
    do: node.button == button and (at - node.middle) in game.window_ms

  # Dropped, failed or handed in: nothing of it stays. (A session that did the step has ended before.)
  @impl true
  def on_quest_state_change(%{guid: guid}, quest, new, _old, ctx) when new != @accepted,
    do: playing(ctx, guid, &if(&1.game.quest == quest, do: stop(ctx, guid), else: :ok))

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :player, guid: guid}, _killer, ctx), do: stop(ctx, guid)
  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx), do: stop(ctx, guid)
  def on_remove_from_map(_entity, _ctx), do: :ok

  defp start(guid, game) do
    [
      {:apply_aura, guid, game.bar},
      say(guid, :default, game.texts.how, @how_ms),
      {:timer, {:count, guid}, 0, @countdown},
      {:timer, {:node, guid}, game.first_node_ms},
      {:timer, {:time_up, guid}, game.time_ms}
    ]
  end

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

  # The burst is the node's death. With the last hit the session is over; the nodes on their way still rise.
  defp mined(ctx, guid, %{game: game}, n) do
    burst = [{:kill, {:spawned, {guid, n}}}, {:advance_objective, guid, elem(game.hits, 0), 1}]

    if hits(ctx, guid, game) + 1 >= game.count do
      {burst ++ [{:advance_objective, guid, elem(game.session, 0), 1} | over(guid, game)],
       Map.delete(state(ctx), guid)}
    else
      {burst, put_in(state(ctx), [guid, :nodes, n, :button], nil)}
    end
  end

  # The miss of the next node to leave was said with the press: its leaving does not say it again.
  defp told(run) do
    case run.nodes
         |> Enum.filter(fn {_n, node} -> node.button != nil end)
         |> Enum.min(fn -> nil end) do
      nil -> run
      {n, _node} -> put_in(run, [:nodes, n, :told], true)
    end
  end

  # The session ends before its last hit: its nodes go with it.
  defp stop(ctx, guid) do
    playing(ctx, guid, fn run ->
      nodes =
        for {n, _node} <- run.nodes,
            a <- [{:cancel_timer, {:gone, guid, n}}, {:despawn, {:spawned, {guid, n}}}],
            do: a

      {over(guid, run.game) ++ nodes, Map.delete(state(ctx), guid)}
    end)
  end

  defp over(guid, game),
    do: [
      {:remove_aura, guid, game.bar}
      | for(t <- [:count, :node, :time_up], do: {:cancel_timer, {t, guid}})
    ]

  defp playing(ctx, guid, fun) do
    case state(ctx) do
      %{^guid => run} -> fun.(run)
      _ -> :ok
    end
  end

  defp open?(ctx, guid, game),
    do:
      Context.quest_state(ctx, guid, game.quest) == @accepted and
        progress(ctx, guid, game, elem(game.session, 1)) == 0

  defp hits(ctx, guid, game), do: progress(ctx, guid, game, elem(game.hits, 1))

  defp progress(ctx, guid, game, index),
    do: Enum.at(Context.quest_objectives(ctx, guid, game.quest) || [], index, 0)

  # (in the Informational window it would cover the middle reticule while nodes are in it)
  defp missed(guid, game), do: say(guid, :center, game.texts.missed, @panel_ms)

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
