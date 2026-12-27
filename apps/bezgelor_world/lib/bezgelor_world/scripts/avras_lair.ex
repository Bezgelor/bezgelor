defmodule BezgelorWorld.Scripts.AvrasLair do
  @moduledoc """
  The way into Avra's Lair and out of it (Whitevale, Exile; WorldZone 1117, under Thermock Hold on the same map): "The
  Emissary" (5263; GitHub #3576, #2473, #2558, #2880) and the hand-in of "Escape from Junction Snowshadow" (5112).

  Recording of the live game: https://www.youtube.com/watch?v=hVUE_kVAb2I (0:00 to 6:20), from the agent in Thermock Hold.

    * **In.** A Yes to a Special Agent Boyd's "Would you like to go to Avra's Lair?" (Spell4 40565): he strikes the player
      down ("This may hurt a little..."), who sways for some 6 s; the screen goes black, and the player comes to at the
      lair's entrance (WorldLocation2 15903), where another Boyd stands. One agent is enough: whichever the player spoke
      with does the agent's step that is open.
    * **Avra Darkos** is the player's own ("Personal Phase", 21678). She speaks as the player comes up to her and walks about.
      The player is struck down again before her last line, which does "Meet with Avra Darkos" (7655), and comes to at the place
      of the agent they came by, which does "Leave Black Hoods Secret Hideout" (15610).
    * **Out**, for anyone: the Boyd at the entrance, and from 5112's hand-in on the Exit Guide (`ObjectiveTeleports`), and the
      three pads behind Avra by their own spells once 7655 is done.

  Avra's speeches for a player from Locus Dawn (texts 186698 to 186702) and from Snowfade Grounds (186718 to 186721 and
  186725 to 186727) are the client's; their times are those of Thermock Hold's. Designed, with what else the recording does
  not show: docs/design/designed-values.md, Quests, "Avra's Lair".
  """
  use BezgelorWorld.Script, map: 51, objectives: [7655]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context

  @emissary 5263
  @accepted 1
  @completed 3
  @agent_steps [{7652, 0}, {7653, 1}, {7654, 2}]
  @meet {7655, 3}
  @leave {15_610, 5}

  # The agents, and the hub (WorldLocation2) the player comes to in again.
  @thermock 15_882
  @locus 15_881
  @snowfade 15_883
  @agents %{21_688 => @thermock, 27_100 => @locus, 27_101 => @snowfade, 21_969 => @thermock}
  # The quest that opens The Emissary in each hub.
  @openers [{5260, @thermock}, {5162, @locus}, {5054, @snowfade}]
  # Special Agent Boyd at the entrance.
  @inside_boyd 21_971

  # Where their entries of objective_teleports.json lead.
  @entrance 15_903
  @avra 21_678
  @home {4401.075, -1066.733, -1183.6}
  @home_yaw -1.570796

  # Spell4 28992 "Q5263 - Blackjacked - Avra's Lair": 30 s, ended sooner (`Spell.AuraEffects`, the scene spells).
  @blackjacked 28_992
  @carried_in 185_446
  @carried_out 185_552
  # The client's rows of the two texts, StoryPanel 1700 and 1701, are of the same window type (4, FullScreen: the recording's
  # plain black); they last 7 s, the recording's 5 s.
  @black_ms 5_000

  # ms after the Yes. The blow: Spell4 35622 "Human_M Unarmed - Auto-Attack #1 - NO COMBAT".
  @blow 35_622
  @strike_line 185_447
  @strike_ms 300
  @daze_ms 900
  @in_black_ms 7_100
  @in_move_ms 8_600
  # ms after coming to: the zone takes a player as arriving for 5 s after a move, or until they walk (`Zone.Arrival`), about
  # the length of the loading screen in the recording.
  @boyd_line 186_823
  @boyd_line_ms 3_000
  @wake_in_ms 9_000
  @wake_out_ms 2_500
  # The arrival is heard of as the player's zone changes. A move between places the client gives one zone (the lair's corridor
  # and Thermock Hold) changes none, and a refused one arrives nowhere: this long after the move the place is looked at.
  @look_ms %{in: 12_000, out: 4_000}
  @loading_check_ms 250

  # What Avra says and when, in ms after her first line, and when the player is struck down (the recording, read at half a
  # second). The step is done with the last line; the black screen comes `@out_black_ms` after it, the move `@out_move_ms`.
  @beats [0, 5_500, 12_000, 18_750, 25_500, 31_000, 36_500]
  @farewell [186_693, 186_694]
  @speeches %{
    @thermock => Enum.zip(@beats, [186_680, 186_682, 186_687, 186_690, 186_691 | @farewell]),
    @locus => Enum.zip(@beats, [186_698, 186_699, 186_700, 186_701, 186_702 | @farewell]),
    @snowfade => Enum.zip(@beats, [186_719, 186_720, 186_721, 186_725, 186_726, 186_718, 186_727])
  }
  @struck_before_last_ms 4_500
  @out_black_ms 7_200
  @out_move_ms 9_500

  # Her walk: while she tells of the attacks the round of the client's own path for her (Spline2 6138, in the middle of her
  # hall and named by no table), then to the player's side and back. `:south`: she looks that way; `:player`: at the player.
  @round_pace 3.4
  @round [
    {5_500, {4400.175, -1066.732, -1183.58}},
    {5_800, {4399.248, -1066.733, -1180.046}},
    {6_900, {4396.275, -1066.733, -1180.086}},
    {7_800, {4394.913, -1066.733, -1183.607}},
    {8_900, {4396.25, -1066.733, -1187.026}},
    {10_000, {4399.252, -1066.733, -1187.402}},
    {10_900, {4400.185, -1066.732, -1183.612}},
    {12_050, {4401.048, -1066.733, -1182.756}}
  ]
  @pace 2.4
  @walk [
    {23_000, {4402.6, -1066.733, -1186.3}},
    {24_500, :south},
    {30_700, @home},
    {32_200, :player}
  ]

  @doc "The lair, by position: the client reports Thermock Hold for some of its rooms."
  @spec inside?({number(), number(), number()}) :: boolean()
  def inside?({x, y, z}), do: y < -1040 and x > 4340 and x < 4600 and z > -1300 and z < -1090

  @doc "Is `creature_id` one of the agents? His entry of `ObjectiveTeleports` waits for his blow: this script makes the move."
  @spec agent?(non_neg_integer()) :: boolean()
  def agent?(creature_id), do: is_map_key(@agents, creature_id)

  # guid => %{scene: :in | :talk | :out | nil, hub: WorldLocation2}
  @impl true
  def on_load(_ctx), do: {[], %{}}

  # -- in and out -----------------------------------------------------------------------------------

  @impl true
  def on_activate(
        %{guid: guid} = player,
        %{creature_id: agent, guid: boyd} = unit,
        :activate,
        ctx
      )
      when is_map_key(@agents, agent) do
    if scene(ctx, guid) do
      :ok
    else
      steps =
        for {id, _} = step <- @agent_steps,
            open?(ctx, guid, step),
            do: {:advance_objective, guid, id, 1}

      # (at his own height: `CreatureCombat.script_face/4` tilts a unit to a point higher or lower)
      {x, _, z} = player.position
      {_, height, _} = unit.position

      {steps ++
         [
           {:face, boyd, {x, height, z}},
           {:timer, {:strike, guid}, @strike_ms, boyd},
           {:timer, {:daze, guid}, @daze_ms},
           {:timer, {:black, guid}, @in_black_ms, @carried_in},
           {:timer, {:move, guid}, @in_move_ms, @entrance}
         ], put(ctx, guid, %{scene: :in, hub: @agents[agent]})}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_enter_zone(%{guid: guid, position: at}, _world_zone_id, ctx) do
    case {inside?(at), scene(ctx, guid)} do
      {true, :in} -> arrived(ctx, guid, :in)
      {true, nil} -> avra(ctx, guid)
      {false, :out} -> arrived(ctx, guid, :out)
      # Out by a pad or some other way.
      {false, nil} -> {out(ctx, guid), Map.delete(state(ctx), guid)}
      # Gone in the middle of her speech (a recall): it ends without its listener.
      {false, :talk} -> gone(ctx, guid)
      _ -> :ok
    end
  end

  defp gone(ctx, guid),
    do: {ended(guid) ++ out(ctx, guid), Map.delete(state(ctx), guid)}

  # Every word of hers is for a listener: one who left without a change of zone (a recall to Thermock Hold from the lair's
  # corridor, which the client gives the same zone) ends it here.
  defp heard(ctx, guid, actions) do
    case Context.player(ctx, guid) do
      %{position: at} -> if inside?(at), do: actions, else: gone(ctx, guid)
      _ -> :ok
    end
  end

  defp arrived(ctx, guid, :in),
    do:
      {[{:cancel_timer, {:look, guid}}, come_to(guid, :in)] ++ avra(ctx, guid),
       put(ctx, guid, %{scene: nil, hub: hub(ctx, guid)})}

  defp arrived(ctx, guid, :out),
    do:
      {[{:cancel_timer, {:look, guid}}] ++ out(ctx, guid) ++ [come_to(guid, :out)],
       Map.delete(state(ctx), guid)}

  # The player is there for the server while their client still loads: what follows waits for that.
  defp come_to(guid, move), do: {:timer, {:come_to, guid}, @loading_check_ms, move}

  # Avra waits for the player who still has to meet her.
  defp avra(ctx, guid) do
    if open?(ctx, guid, @meet) and Context.spawned(ctx, tag(guid)) == [] do
      [
        {:spawn, @avra, @home,
         %{tag: tag(guid), only_for: guid, yaw: @home_yaw, keep_height: true}},
        {:set_flags, {:spawned, tag(guid)}, %{invulnerable: true, passive: true}}
      ]
    else
      []
    end
  end

  defp out(ctx, guid) do
    leave =
      if done?(ctx, guid, @meet) and open?(ctx, guid, @leave),
        do: [{:advance_objective, guid, elem(@leave, 0), 1}],
        else: []

    leave ++ [{:despawn, {:spawned, tag(guid)}}]
  end

  # -- Avra -----------------------------------------------------------------------------------------

  @impl true
  def on_signal(:near_avra, {guid, unit}, ctx) do
    if scene(ctx, guid) == nil and unit in Context.spawned(ctx, tag(guid)) and
         open?(ctx, guid, @meet),
       do: talk(ctx, guid),
       else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp talk(ctx, guid) do
    hub = hub(ctx, guid)
    speech = @speeches[hub]
    {last, _} = List.last(speech)

    lines = for {ms, text} <- speech, do: {:timer, {:line, guid, ms}, ms, text}

    walk =
      for({ms, to} <- @round, do: {:timer, {:walk, guid, ms}, ms, {to, @round_pace}}) ++
        for({ms, to} <- @walk, do: {:timer, {:walk, guid, ms}, ms, to})

    {lines ++
       walk ++
       [
         {:timer, {:daze, guid}, last - @struck_before_last_ms},
         {:timer, {:met, guid}, last},
         {:timer, {:black, guid}, last + @out_black_ms, @carried_out},
         {:timer, {:move, guid}, last + @out_move_ms, hub}
       ], put(ctx, guid, %{scene: :talk, hub: hub})}
  end

  # -- the steps of the scenes ----------------------------------------------------------------------

  @impl true
  def on_timer({:strike, guid}, boyd, _ctx),
    do: [{:cast, boyd, @blow, guid}, {:say, boyd, {:text_id, @strike_line}}]

  def on_timer({:daze, guid}, _data, _ctx), do: [{:apply_aura, guid, @blackjacked}]

  def on_timer({:come_to, guid}, move, ctx) do
    case {Context.player(ctx, guid), move} do
      {%{arriving?: true}, _} -> [come_to(guid, move)]
      {_, :in} -> [{:timer, {:boyd, guid}, @boyd_line_ms}, {:timer, {:wake, guid}, @wake_in_ms}]
      {_, :out} -> [{:timer, {:wake, guid}, @wake_out_ms}]
    end
  end

  def on_timer({:wake, guid}, _data, _ctx), do: [{:remove_aura, guid, @blackjacked}]
  def on_timer({:black, guid}, text_id, _ctx), do: [black(guid, text_id)]

  def on_timer({:move, guid}, location, ctx) do
    scene = if location == @entrance, do: :in, else: :out

    {[
       {:teleport, guid, {:world_location, location}},
       {:timer, {:look, guid}, @look_ms[scene], scene}
     ], put(ctx, guid, %{scene: scene, hub: hub(ctx, guid)})}
  end

  # The scene of this move is still set: no change of zone told of the arrival.
  def on_timer({:look, guid}, move, ctx) do
    with ^move <- scene(ctx, guid), %{position: at} <- Context.player(ctx, guid) do
      if inside?(at) == (move == :in),
        do: arrived(ctx, guid, move),
        else:
          {[{:remove_aura, guid, @blackjacked}],
           put(ctx, guid, %{scene: nil, hub: hub(ctx, guid)})}
    else
      _ -> :ok
    end
  end

  def on_timer({:boyd, _guid}, _data, _ctx),
    do: [
      {:say, {:creature_id, @inside_boyd}, line(@boyd_line)},
      {:visual_effect, {:creature_id, @inside_boyd}, 131, 155.0}
    ]

  def on_timer({:line, guid, _ms}, text_id, ctx),
    do: heard(ctx, guid, [{:say, {:spawned, tag(guid)}, {:text_id, text_id}}])

  def on_timer({:walk, guid, _ms}, :south, _ctx) do
    {x, y, z} = @home
    [{:face, {:spawned, tag(guid)}, {x, y, z + 50.0}, 400}]
  end

  def on_timer({:walk, guid, _ms}, :player, ctx) do
    case Context.player(ctx, guid) do
      %{position: {x, _, z}} -> [{:face, {:spawned, tag(guid)}, {x, elem(@home, 1), z}, 400}]
      _ -> :ok
    end
  end

  def on_timer({:walk, guid, _ms}, {{_, _, _} = to, pace}, _ctx),
    do: [{:move_to, {:spawned, tag(guid)}, to, pace}]

  def on_timer({:walk, guid, _ms}, to, _ctx), do: [{:move_to, {:spawned, tag(guid)}, to, @pace}]

  # A player who logged out in the lair with one agent's step still open hears her too: one agent is enough, so that step is
  # done with hers, which waits for it. One who met no agent has none done by her.
  def on_timer({:met, guid}, _data, ctx) do
    agents =
      if Enum.any?(@agent_steps, &done?(ctx, guid, &1)),
        do: Enum.filter(@agent_steps, &open?(ctx, guid, &1)),
        else: []

    heard(ctx, guid, for({id, _} <- agents ++ [@meet], do: {:advance_objective, guid, id, 1}))
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The quest dropped, or taken back by a command: her part ends. The player walks out by Boyd.
  @impl true
  def on_quest_state_change(%{guid: guid}, @emissary, new, @accepted, ctx)
      when new not in [2, 3] do
    if scene(ctx, guid) == :talk,
      do: {ended(guid), put(ctx, guid, %{scene: nil, hub: hub(ctx, guid)})},
      else: [{:despawn, {:spawned, tag(guid)}}]
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{guid: guid}, ctx) do
    if is_map_key(state(ctx), guid) or Context.spawned(ctx, tag(guid)) != [],
      do: {cancel(guid) ++ [{:despawn, {:spawned, tag(guid)}}], Map.delete(state(ctx), guid)},
      else: :ok
  end

  # ---------------------------------------------------------------------------------------------------

  defp ended(guid),
    do:
      cancel(guid) ++
        [{:remove_aura, guid, @blackjacked}, {:despawn, {:spawned, tag(guid)}}]

  defp cancel(guid) do
    single =
      for name <- [:strike, :daze, :black, :move, :look, :come_to, :boyd, :wake, :met],
          do: {:cancel_timer, {name, guid}}

    lines = for ms <- @beats, do: {:cancel_timer, {:line, guid, ms}}
    walk = for {ms, _to} <- @round ++ @walk, do: {:cancel_timer, {:walk, guid, ms}}
    single ++ lines ++ walk
  end

  defp black(guid, text_id),
    do:
      {:packet, guid,
       ServerStoryPanelCustomShow.new(:full_screen, text_id, duration_ms: @black_ms)}

  @doc "A line of the client's without the token that names its gesture (`$(self.visual=131)`): a chat line would print it."
  @spec line(non_neg_integer()) :: String.t()
  def line(text_id) do
    {:ok, text} = BezgelorData.get_text(text_id)
    text |> String.replace(~r/\$\([^)]*\)/, "") |> String.trim()
  end

  # Where the player came in from: the agent's hub, or (after a new login) that of the quest that opened The Emissary.
  defp hub(ctx, guid) do
    case state(ctx) do
      %{^guid => %{hub: hub}} ->
        hub

      _ ->
        if Context.quest_state(ctx, guid, @emissary) == @accepted do
          Enum.find_value(@openers, @thermock, fn {quest, hub} ->
            if Context.quest_state(ctx, guid, quest) == @completed, do: hub
          end)
        else
          @thermock
        end
    end
  end

  defp scene(ctx, guid) do
    case state(ctx) do
      %{^guid => %{scene: scene}} -> scene
      _ -> nil
    end
  end

  defp put(ctx, guid, entry), do: Map.put(state(ctx), guid, entry)

  defp open?(ctx, guid, step), do: progress(ctx, guid, step) == 0
  defp done?(ctx, guid, step), do: (progress(ctx, guid, step) || 0) >= 1

  # nil when The Emissary is not Accepted.
  defp progress(ctx, guid, {_id, index}) do
    if Context.quest_state(ctx, guid, @emissary) == @accepted,
      do: Enum.at(Context.quest_objectives(ctx, guid, @emissary) || [], index)
  end

  defp tag(guid), do: {:avra, guid}
end

defmodule BezgelorWorld.Scripts.AvrasLair.Avra do
  @moduledoc "A player's own Avra Darkos (21678): she begins as the player comes up to her (`BezgelorWorld.Scripts.AvrasLair`)."
  use BezgelorWorld.Script, creature: 21_678, range: 8.0

  @impl true
  def on_enter_range(%{guid: guid}, ctx), do: [{:signal, :map, :near_avra, {guid, ctx.owner}}]
end
