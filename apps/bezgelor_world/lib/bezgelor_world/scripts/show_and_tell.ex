defmodule BezgelorWorld.Scripts.ShowAndTell do
  @moduledoc """
  "Show and Tell" (Quest2 4766, Galeras; issue #925, GitHub #1585, #3966): the steps retail's server script ran,
  in the order and at the times two recordings of the quest on the retail servers show ([Wildstar Show And
  Tell, 2016](https://www.youtube.com/watch?v=4kMmRQpkbQc); [Ghost Ravenstorm, Galeras, 20:20 to
  21:55](https://www.youtube.com/watch?v=YF28O2IInvY&t=1220); docs/design/designed-values.md, Quests).

  The quest's objectives, by index: 0 talk to Mesmer Radu (6637, his personal unit 22274), 1 "Use Radu's
  illusions to learn the Captured Crimson Airman's greatest fear" (6583), 2 "Use the Buzzbing Capture Device
  on a Honeysting buzzbing" (6606: the quest's item 12464 casts 26751 at a buzzbing and counts as using
  it), 3 "Return the Captive Honeysting Buzzbing to Radu" (7525), 4 "Listen to Radu" (7551). Steps 1, 3 and
  4 are this script's (`objectives:`): the general rules (a use of the airman, a walk to Radu or into the
  marker of step 4) do not do them.

    * **The cage**: until the talk the airman sits in it (20984, a captured spawn). The client opens the cage
      (20985) and raises the guards' guns (20400) by one condition of its own, prerequisite 6896: step 0 done and
      the quest neither achieved nor completed; 20984's visibility gate (13335) is its opposite, so the zone takes him from view
      then. This script brings the airman of the interrogation (17621) in his place, one for each player and for
      them alone: he stands in the cage as it opens, walks out between the guards at 2.1 s, and goes
      back in with Radu's last line. As the last step is done he is gone, the cage shuts, and 20984 is in it.
    * **Radu** (step 0 done): the illusions' bar (Spell4 26722 "Project Fears", ActionBarSet 138: the four
      threats 26718-26721) and his two lines (texts 158487 and, 5 s later, 158145).
    * **A threat** near the airman (`Threats`) takes the bar away and puts a glow about his head for 5 s
      (VisualEffect 10754). Five phantoms of the threat's creature (Phantom Jabbit 17645, Girrok 17646, Buzzbing
      17648, Gronyx 17647) come up about him one after the other, half a second apart, and drift away from him
      for 5 s each; 3 s after the cast the airman answers (158161, 158162, 158176, 158177: he laughs at three,
      cries at the buzzbing), and 7 s after it Radu judges (158186, and the bar is back; or for the buzzbing
      158185, which does step 1).
    * **The capture** (`Capture`, 26751): the caught buzzbing goes from the player's view, and the Captive
      Honeysting Buzzbing 18400 takes its place, follows the player (`follow_ms/0`, 3 m behind as a pet
      walks) on the leash beam 26753 ("Controlling Buzzbing (Leash) - Beam Visual Fluff").
    * **The return**: within `return_reach/0` of the airman, step 3 is done; then the airman confesses
      (158431, 3 s, crying again), Radu answers (158432, 8 s, and the captive goes), and sends the player
      to Commander Kriton (177403, 12 s); step 4 is done 14.5 s after the return.

  A player who comes back into the zone between the talk and the last step finds the airman at the place of the
  interrogation; one holding step 3 gets a captive at their side again; one holding step 4 hears the lines
  again. Abandoning the quest or leaving the zone takes the airman, the bar, the captive and the phantoms away
  and gives the buzzbing back.
  """
  use BezgelorWorld.Script, map: 51, objectives: [6583, 7525, 7551]

  alias BezgelorProtocol.Packets.World.{
    ServerSpellVisualEffectRemoveList,
    ServerSpellVisualListAdd
  }

  alias BezgelorWorld.Script.Context

  @quest 4766
  @talk_index 0
  @fear_index 1
  @capture_index 2
  @return_index 3
  @listen_index 4
  @fear 6583
  @return 7525
  @listen 7551

  @radu 22_274
  @airman 17_621
  @captive 18_400
  @project_fears 26_722
  @leash 26_753
  @buzzbing_threat 26_720

  @phantom_of %{26_718 => 17_645, 26_719 => 17_646, 26_720 => 17_648, 26_721 => 17_647}
  @reaction_of %{26_718 => 158_161, 26_719 => 158_162, 26_720 => 158_176, 26_721 => 158_177}

  @greet 158_487
  @ask 158_145
  @wrong 158_186
  @right 158_185
  @confess 158_431
  @fine_work 158_432
  @take_info 177_403

  # Emotes: 29 laugh, 31 cry. Both play once and end with him standing. The recording shows the cry twice, each
  # time with his line (0:38 and 1:03): a hand to his head, his arms spread, down on his knees, up again after 8 s.
  # Cower (239) is another animation and holds its pose until the unit's stand state changes.
  @laugh 29
  @cry 31

  # From the recording (the chat log's lines at a quarter second): Radu's second line 5 s after his first; a
  # threat answered 3 s after the cast and judged 7 s after it, the bar back at 7.5 s; the first phantom 0.35 s
  # after the cast, the others half a second apart, each for 5 s; after the return the airman at 3 s, Radu at 8 s
  # (the captive gone) and 12 s, the last step at 14.5 s.
  @ask_ms 5_000
  @reaction_ms 3_000
  @verdict_ms 7_000
  @phantoms_ms 5_000
  @first_phantom_ms 350
  @next_phantom_ms 500
  @bar_back_ms 7_500
  @confess_ms 3_000
  @fine_work_ms 8_000
  @take_info_ms 12_000
  @listen_ms 14_500

  # The airman's way (both recordings, read at 10 frames a second): seen in the cage 0.6 to 0.9 s after the talk (the
  # client takes half a second to fade him in), off at 2.1 s,
  # 9.8 m in 2.3 s; back 0.2 s before Radu's last line. In the cage he stands where 20984 is captured; the place
  # of the interrogation is the marker of step 1 (WorldLocation2 12972), and he faces as it does.
  @appear_ms 200
  @walk_out_ms 2_100
  @walk_back_ms 11_800
  @airman_speed 4.2
  @in_cage {4543.796, -859.0963, -2253.099}
  @cage_yaw -1.34898
  @interrogation {4553.412, -857.779, -2254.736}
  @interrogation_yaw -1.187423
  # As 20984 is captured: the same man.
  @airman_look [display_info: 26_025, outfit_info: 9_846, level: 14]
  # Nothing hurts him and he starts no fight.
  @inert %{invulnerable: true, passive: true}
  # On a player's return, whose client is sent the creatures around it after the script has run.
  @return_ms 900

  # The glow about his head: the model "Dual_Wave_TRQ" on it for 5 s, turquoise rings and sparks. No spell of the client's
  # names the row; compared with the recordings in the client, beside a dozen others.
  @glow 10_754
  @glow_ms 5_000

  # Designed: how near the airman a threat counts and the bar is given; how near him the return counts (in
  # the recording it counted 6 to 8 m in front of him); where about him the phantoms come up and how far they drift.
  @airman_reach 20.0
  @return_reach 8.0
  @phantoms 5
  @phantom_ring 1.5
  @phantom_drift 2.5
  @phantom_speed 0.5

  # The captive follows as a vanity pet does (`BezgelorWorld.Zone.VanityPets`): every half second, when it
  # is 5 m or more from the player, to 3 m from them.
  @follow_ms 500
  @follow_distance 3.0
  @recalculate_distance 5.0
  @captive_speed 9.0

  @doc false
  def quest, do: @quest
  def project_fears, do: @project_fears
  def airman, do: @airman
  def captive, do: @captive
  def airman_reach, do: @airman_reach
  def return_reach, do: @return_reach
  def follow_ms, do: @follow_ms
  def phantom_of, do: @phantom_of

  def timings,
    do: %{
      ask: @ask_ms,
      reaction: @reaction_ms,
      verdict: @verdict_ms,
      phantoms: @phantoms_ms,
      bar_back: @bar_back_ms,
      appear: @appear_ms,
      walk_out: @walk_out_ms,
      walk_back: @walk_back_ms,
      confess: @confess_ms,
      fine_work: @fine_work_ms,
      take_info: @take_info_ms,
      listen: @listen_ms
    }

  @doc "Is the player's open step of 4766 the one at index `index` (the steps before it done, it not)?"
  def open_step?(ctx, player, index) do
    with 1 <- Context.quest_state(ctx, player, @quest),
         progress when is_list(progress) <- Context.quest_objectives(ctx, player, @quest),
         true <- length(progress) > index do
      Enum.all?(Enum.take(progress, index), &(&1 >= 1)) and Enum.at(progress, index) == 0
    else
      _ -> false
    end
  end

  @impl true
  def on_load(_ctx), do: {[], new_state()}

  # -- Radu ----------------------------------------------------------------------------------------

  @impl true
  def on_objective_update(%{guid: player}, @quest, @talk_index, progress, ctx)
      when progress >= 1 do
    give_bar(ctx, player) ++
      [
        {:say, {:creature_id, @radu}, {:text_id, @greet}},
        {:timer, {:ask, player}, @ask_ms},
        {:timer, {:appear, player}, @appear_ms},
        {:timer, {:walk_out, player}, @walk_out_ms}
      ]
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  # -- the threats, the capture --------------------------------------------------------------------

  @impl true
  def on_signal(:threat, %{player: player, spell: spell}, ctx) do
    state = script_state(ctx)

    with true <- open_step?(ctx, player, @fear_index),
         false <- MapSet.member?(state.threatened, player),
         %{} <- airman_near(ctx, player, @airman_reach) do
      phantoms =
        for i <- 1..@phantoms,
            do:
              {:timer, {:phantom, player, i}, @first_phantom_ms + (i - 1) * @next_phantom_ms,
               spell}

      {[
         {:remove_aura, player, @project_fears},
         {:timer, {:reaction, player}, @reaction_ms, spell},
         {:timer, {:verdict, player}, @verdict_ms, spell},
         {:timer, {:bar_back, player}, @bar_back_ms}
       ] ++ glow(ctx, player) ++ phantoms,
       %{state | threatened: MapSet.put(state.threatened, player)}}
    else
      _ -> :ok
    end
  end

  # The player comes near an airman, or goes: the bar is theirs near their own.
  def on_signal(:near, %{player: player, airman: airman}, ctx) do
    if own_airman?(ctx, player, airman) and open_step?(ctx, player, @fear_index),
      do: give_bar(ctx, player),
      else: :ok
  end

  def on_signal(:far, %{player: player, airman: airman}, ctx),
    do: if(own_airman?(ctx, player, airman), do: [take_bar(player)], else: :ok)

  def on_signal(:captured, %{player: player, targets: targets}, ctx) do
    caught =
      Enum.find(
        targets,
        &match?(%{creature_id: id} when id != @captive, Context.creature(ctx, &1))
      )

    with true <- open_step?(ctx, player, @capture_index) or open_step?(ctx, player, @return_index),
         [] <- Context.spawned(ctx, {:captive, player}),
         %{position: at} <- caught && Context.creature(ctx, caught) do
      state = script_state(ctx)

      {[{:hide_from, player, caught} | captive(player, at)],
       %{state | caught: Map.put(state.caught, player, caught)}}
    else
      _ -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # -- timers --------------------------------------------------------------------------------------

  @impl true
  def on_timer({:ask, _player}, _data, _ctx),
    do: [{:say, {:creature_id, @radu}, {:text_id, @ask}}]

  # In the cage, in the place of the one the zone has just taken from the player's view.
  def on_timer({:appear, player}, _data, ctx),
    do: if(out?(ctx, player), do: airman(ctx, player, @in_cage, @cage_yaw), else: :ok)

  def on_timer({:walk_out, player}, _data, ctx) do
    if Context.spawned(ctx, {:airman, player}) == [],
      do: :ok,
      else: [
        {:move_to, {:spawned, {:airman, player}}, @interrogation, @airman_speed},
        {:timer, {:arrived, player}, walk_ms()}
      ]
  end

  def on_timer({:arrived, player}, _data, ctx) do
    if Context.spawned(ctx, {:airman, player}) == [],
      do: :ok,
      else: [
        {:face, {:spawned, {:airman, player}}, ahead(@interrogation, @interrogation_yaw)}
        # (who ran off at the talk was never near him, so they leave no range of his that would take the bar)
        | if(airman_near(ctx, player, @airman_reach), do: [], else: [take_bar(player)])
      ]
  end

  def on_timer({:walk_back, player}, _data, ctx) do
    if Context.spawned(ctx, {:airman, player}) == [],
      do: :ok,
      else: [{:move_to, {:spawned, {:airman, player}}, @in_cage, @airman_speed}]
  end

  # Back in the world between the talk and the last step.
  def on_timer({:back, player}, _data, ctx),
    do:
      if(out?(ctx, player),
        do: airman(ctx, player, @interrogation, @interrogation_yaw),
        else: :ok
      )

  def on_timer({:phantom, player, i}, spell, _ctx) do
    tag = {:phantom, player, i}
    {from, to, yaw} = drift(i, @interrogation)

    [
      {:spawn, Map.fetch!(@phantom_of, spell), from, only_for: player, tag: tag, yaw: yaw},
      {:move_to, {:spawned, tag}, to, @phantom_speed},
      {:timer, {:phantom_gone, player, i}, @phantoms_ms}
    ]
  end

  def on_timer({:phantom_gone, player, i}, _data, _ctx),
    do: [{:despawn, {:spawned, {:phantom, player, i}}}]

  def on_timer({:glow_over, player}, handle, _ctx),
    do: [{:packet, player, %ServerSpellVisualEffectRemoveList{effect_ids: [handle]}}]

  def on_timer({:bar_back, player}, _data, ctx) do
    state = script_state(ctx)
    state = %{state | threatened: MapSet.delete(state.threatened, player)}

    if open_step?(ctx, player, @fear_index) and airman_near(ctx, player, @airman_reach) != nil,
      do: {give_bar(ctx, player, state), state},
      else: {[], state}
  end

  def on_timer({:reaction, player}, spell, _ctx) do
    emote = if spell == @buzzbing_threat, do: @cry, else: @laugh

    [
      {:say, {:spawned, {:airman, player}}, {:text_id, Map.fetch!(@reaction_of, spell)}},
      {:emote, {:spawned, {:airman, player}}, emote, :silent}
    ]
  end

  def on_timer({:verdict, player}, @buzzbing_threat, ctx) do
    [{:say, {:creature_id, @radu}, {:text_id, @right}}] ++
      if open_step?(ctx, player, @fear_index),
        do: [
          {:advance_objective, player, @fear, 1},
          {:log, :info, "[Script] Show and Tell: #{player} divined the airman's greatest fear"}
        ],
        else: []
  end

  def on_timer({:verdict, _player}, _spell, _ctx),
    do: [{:say, {:creature_id, @radu}, {:text_id, @wrong}}]

  def on_timer({:follow, player}, _data, ctx) do
    with [captive] <- Context.spawned(ctx, {:captive, player}),
         %{position: at} <- Context.creature(ctx, captive),
         %{position: player_at} <- Context.player(ctx, player) do
      moves = follow(player, at, player_at) ++ [{:timer, {:follow, player}, @follow_ms}]

      if open_step?(ctx, player, @return_index) and airman_near(ctx, player, @return_reach) do
        {lines, state} = epilogue(ctx, player)

        {[
           {:advance_objective, player, @return, 1},
           {:log, :info, "[Script] Show and Tell: #{player} returned the buzzbing to Radu"}
         ] ++ lines ++ moves, state}
      else
        moves
      end
    else
      _ -> :ok
    end
  end

  def on_timer({:confess, player}, _data, _ctx),
    do: [
      {:say, {:spawned, {:airman, player}}, {:text_id, @confess}},
      {:emote, {:spawned, {:airman, player}}, @cry, :silent}
    ]

  def on_timer({:fine_work, player}, _data, ctx) do
    {actions, state} = release(ctx, player)
    {[{:say, {:creature_id, @radu}, {:text_id, @fine_work}} | actions], state}
  end

  def on_timer({:take_info, _player}, _data, _ctx),
    do: [{:say, {:creature_id, @radu}, {:text_id, @take_info}}]

  def on_timer({:listen, player}, _data, ctx) do
    state = script_state(ctx)
    state = %{state | epilogue: MapSet.delete(state.epilogue, player)}

    if open_step?(ctx, player, @listen_index),
      do:
        {[
           {:advance_objective, player, @listen, 1},
           {:log, :info, "[Script] Show and Tell: #{player} listened to Radu"}
         ], state},
      else: {[], state}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- coming back, leaving ------------------------------------------------------------------------

  # Entering a zone (a login, and every subzone on the way): on step 3 the captive at the player's side
  # again if it is gone; on step 4 the lines after the return, if they are not under way.
  @impl true
  def on_enter_zone(%{guid: player, position: at}, _world_zone_id, ctx) do
    cond do
      open_step?(ctx, player, @return_index) and Context.spawned(ctx, {:captive, player}) == [] ->
        captive(player, at)

      open_step?(ctx, player, @listen_index) and
          not MapSet.member?(script_state(ctx).epilogue, player) ->
        epilogue(ctx, player)

      true ->
        :ok
    end
  end

  @impl true
  def on_add_to_map(%{type: :player, guid: player}, _ctx),
    do: [{:timer, {:back, player}, @return_ms}]

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    if Context.quest_state(ctx, player, @quest) == 1 or
         Context.spawned(ctx, {:airman, player}) != [] do
      {actions, state} = clear(ctx, player)

      # (nothing is shown to one who goes: they are sent the buzzbing with the creatures around them when they are back)
      {Enum.reject(actions, &match?({:show_to, _player, _unit}, &1)), state}
    else
      :ok
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # The last step done (the zone shows 20984 in the shut cage), or the quest abandoned: the airman, the bar, the
  # captive and the phantoms go, the buzzbing comes back.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) when new != 1,
    do: clear(ctx, player)

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  # Is the airman out of the cage for the player: the talk done, a later step open?
  defp out?(ctx, player), do: Enum.any?(1..@listen_index, &open_step?(ctx, player, &1))

  # The player's airman, unless he is there already.
  defp airman(ctx, player, at, yaw) do
    tag = {:airman, player}

    if Context.spawned(ctx, tag) == [],
      do: [
        {:spawn, @airman, at, [only_for: player, tag: tag, yaw: yaw] ++ @airman_look},
        {:set_flags, {:spawned, tag}, @inert}
      ],
      else: []
  end

  defp own_airman?(ctx, player, unit), do: unit in Context.spawned(ctx, {:airman, player})

  # The player's airman within `reach` of them, or nil.
  defp airman_near(ctx, player, reach) do
    with [unit] <- Context.spawned(ctx, {:airman, player}),
         %{position: at} = airman <- Context.creature(ctx, unit),
         %{position: from} <- Context.player(ctx, player),
         true <- Context.distance(at, from) <= reach do
      airman
    else
      _ -> nil
    end
  end

  # The glow, for the airman's own player: under a handle of its own each time, as the client does not start an effect
  # again that it still has.
  defp glow(ctx, player) do
    for airman <- Context.spawned(ctx, {:airman, player}),
        handle = :erlang.phash2({airman, @glow, ctx.now}, 0x7FFFFFFE) + 1,
        action <- [
          {:packet, player,
           %ServerSpellVisualListAdd{
             effects: [%{effect_id: handle, unit_id: airman, visual_effect_id: @glow}]
           }},
          {:timer, {:glow_over, player}, @glow_ms, handle}
        ],
        do: action
  end

  defp walk_ms, do: round(1000 * Context.distance(@in_cage, @interrogation) / @airman_speed)

  # A point 5 m ahead of who stands at `at` and looks along `yaw`.
  defp ahead({x, y, z}, yaw), do: {x - 5.0 * :math.sin(yaw), y, z - 5.0 * :math.cos(yaw)}

  # The bar, for who has it not and whose threat is not under way.
  defp give_bar(ctx, player, state \\ nil) do
    state = state || script_state(ctx)

    if Context.has_aura?(ctx, player, @project_fears) or MapSet.member?(state.threatened, player),
      do: [],
      else: [{:apply_aura, player, @project_fears}]
  end

  defp take_bar(player), do: {:remove_aura, player, @project_fears}

  # The `i`th phantom comes up beside the airman and drifts away from him.
  defp drift(i, {x, y, z}) do
    # (two fifths of the circle on from the one before: the next is never beside it)
    angle = 4 * :math.pi() * i / @phantoms
    {dx, dz} = {:math.cos(angle), :math.sin(angle)}
    far = @phantom_ring + @phantom_drift

    {{x + @phantom_ring * dx, y, z + @phantom_ring * dz}, {x + far * dx, y, z + far * dz},
     :math.atan2(-dx, -dz)}
  end

  # The captive beside `at`, leashed to the player and following them.
  defp captive(player, at) do
    tag = {:captive, player}

    [
      {:spawn, @captive, at, only_for: player, tag: tag},
      {:cast, {:spawned, tag}, @leash, player},
      {:timer, {:follow, player}, @follow_ms}
    ]
  end

  defp follow(player, {cx, cy, cz} = at, {px, py, pz} = player_at) do
    distance = Context.distance(at, player_at)

    if distance >= @recalculate_distance do
      k = @follow_distance / distance

      [
        {:move_to, {:spawned, {:captive, player}},
         {px + (cx - px) * k, py + (cy - py) * k, pz + (cz - pz) * k}, @captive_speed}
      ]
    else
      []
    end
  end

  # The lines after the return and the last step at their end; the player is marked as hearing them.
  defp epilogue(ctx, player) do
    state = script_state(ctx)

    {[
       {:timer, {:confess, player}, @confess_ms},
       {:timer, {:fine_work, player}, @fine_work_ms},
       {:timer, {:walk_back, player}, @walk_back_ms},
       {:timer, {:take_info, player}, @take_info_ms},
       {:timer, {:listen, player}, @listen_ms}
     ], %{state | epilogue: MapSet.put(state.epilogue, player)}}
  end

  defp script_state(ctx),
    do: Map.merge(new_state(), Context.state(ctx) || %{})

  # `threatened`: whose threat is under way.
  defp new_state,
    do: %{caught: %{}, epilogue: MapSet.new(), threatened: MapSet.new()}

  # Everything of the player's goes.
  defp clear(ctx, player) do
    {actions, state} = release(ctx, player)

    units =
      for tag <- [{:airman, player} | Enum.map(1..@phantoms, &{:phantom, player, &1})],
          Context.spawned(ctx, tag) != [],
          do: {:despawn, {:spawned, tag}}

    timers =
      for name <- [
            :ask,
            :appear,
            :walk_out,
            :arrived,
            :walk_back,
            :back,
            :reaction,
            :verdict,
            :glow_over,
            :bar_back,
            :follow,
            :confess,
            :fine_work,
            :take_info,
            :listen
          ],
          do: {:cancel_timer, {name, player}}

    phantoms =
      for i <- 1..@phantoms,
          name <- [:phantom, :phantom_gone],
          do: {:cancel_timer, {name, player, i}}

    {[{:remove_aura, player, @project_fears} | actions] ++ units ++ timers ++ phantoms,
     %{
       state
       | epilogue: MapSet.delete(state.epilogue, player),
         threatened: MapSet.delete(state.threatened, player)
     }}
  end

  # The captive goes and the caught buzzbing comes back into the player's view.
  defp release(ctx, player) do
    state = script_state(ctx)
    caught = Map.get(state.caught, player)

    actions =
      for(
        tag <- [{:captive, player}],
        Context.spawned(ctx, tag) != [],
        do: {:despawn, {:spawned, tag}}
      ) ++
        for(unit <- [caught], unit != nil, do: {:show_to, player, unit}) ++
        [{:cancel_timer, {:follow, player}}]

    {actions, %{state | caught: Map.delete(state.caught, player)}}
  end

  defmodule Airman do
    @moduledoc """
    The Captured Crimson Airman (17621), a player's own: tells the quest's map script
    (`BezgelorWorld.Scripts.ShowAndTell`) who comes near him and who goes, for the illusions' bar.
    """
    use BezgelorWorld.Script, creature: 17_621, range: 20.0

    @impl true
    def on_enter_range(%{guid: player}, ctx), do: tell(:near, player, ctx)

    # (whatever the quest's state)
    @impl true
    def on_exit_range(%{guid: player}, ctx), do: tell(:far, player, ctx)

    defp tell(what, player, ctx),
      do: [{:signal, :map, what, %{player: player, airman: ctx.owner}}]
  end

  defmodule Threats do
    @moduledoc "The illusions' threats, 26718-26721, told to the quest's map script (`BezgelorWorld.Scripts.ShowAndTell`)."
    use BezgelorWorld.Script, spell: [26_718, 26_719, 26_720, 26_721]

    @impl true
    def on_cast(player, spell4_id, _targets, _ctx),
      do: [{:signal, :map, :threat, %{player: player, spell: spell4_id}}]
  end

  defmodule Capture do
    @moduledoc """
    The Buzzbing Capture Device, 26751, a quest zone ability (`BezgelorWorld.Quest.ZoneAbilities`): its
    script uses the buzzbing the cast found (step 2, 6606, as the ability's own use would) and tells the
    quest's map script (`BezgelorWorld.Scripts.ShowAndTell`), which puts the captive in its place.
    """
    use BezgelorWorld.Script, spell: 26_751

    @impl true
    def on_cast(player, _spell4_id, targets, _ctx),
      do:
        Enum.map(targets, &{:use_unit, player, &1}) ++
          [{:signal, :map, :captured, %{player: player, targets: targets}}]
  end
end
