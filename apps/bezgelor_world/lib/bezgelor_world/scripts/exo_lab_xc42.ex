defmodule BezgelorWorld.Scripts.ExoLabXc42 do
  @moduledoc """
  "A Race Against Time" (Quest2 7376, Exile) and "No Time to Lose" (7377, Dominion) in Exo-Lab XC42 (world 1833, Malgrave;
  GitHub #2598 and #3865): Artemis Zin in the hall, the scene of the cube, Kevo in the cube room, and the talk after the fight.

  The steps of both, by index: 0 locate Artemis (13896, 13669: the arch, `designed_quest_areas.json`), 1 catch up to her
  (13897, 13898), 2 defeat Kevo (13899, 13670), 3 learn the fate of the Elder Cube (18004, 18005). The last three are done
  here. After two recordings of the Exile's quest, which agree to a second or two:

    * Kirsti, "Let's Play WildStar [Part 122]", https://www.youtube.com/watch?v=nZ_U3bXY6eY&t=394s
    * Ghost Ravenstorm, https://www.youtube.com/watch?v=J6nSoJ-Dwog&t=8213s, from which the times here are taken

  What happens:

    * **The call.** Who takes the quest in the lab hears Artemis at once (CommunicatorMessages 4301).
    * **The hall.** With the first step done she stands at the crossing, says two lines and runs into the cube room's arm.
      Each player has their own Artemis there.
    * **The cube room.** She and Kevo stand before the Elder Cube until the player is in the middle of the room. There the
      screen goes black and the scene begins (`BezgelorWorld.Cinematic.ExoLabElderCube`), and its end, or the player's skipping
      it, does the second step.
    * **The fight.** Kevo comes from the stage, Artemis stays on it. The cube has him: Spell4 70797, "Elder Cube Posession -
      w1833", whose outfit he wears until the hit that would kill him. That one ends it: he goes down on one knee, slides to a
      place before the stage, and his name stays red. No experience.
    * **The talk** begins 14.6 s after that hit. Who is still there when Artemis' people have gone has the last step.

  Who left before the end finds what their own open step needs: the scene, the fight, or the talk alone with Kevo already on
  his knee.

  With more than one player the scene is for everybody in the cube room who has yet to see it, and for whoever comes to the
  middle while it plays. Kevo comes when the last of them is through with it: a client that shows a scene cannot fight
  back. Who comes in the fight joins it without the scene, and who comes in the talk has scene and fight after it. (The
  recordings are of one player each: designed.)

  No recording shows the Dominion's quest. Its lines are the client's own texts; who stands where and when is the Exile's
  (a guess, docs/design/designed-values.md, "Exo-Lab XC42"). Dorian Walker comes for the Exiles alone.
  """
  use BezgelorWorld.Script,
    map: 1833,
    objectives: [13_897, 13_899, 18_004, 13_898, 13_670, 18_005]

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorWorld.Cinematic.ExoLabElderCube
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.OpeningDoors.Lines

  @quests [7376, 7377]
  @accepted 1
  @dominion 166
  # The steps by their index in the quest, and the objectives of both quests.
  @locate 0
  @catch_up 1
  @defeat 2
  @learn 3
  @objectives %{
    @catch_up => [13_897, 13_898],
    @defeat => [13_899, 13_670],
    @learn => [18_004, 18_005]
  }

  @artemis 37_402
  @kevo 36_265
  @dorian 58_719
  @kevo_level 46
  @possession 70_797
  # The ring on the stage. The scene has one of its own, and a client shows the world's units in a scene's picture.
  @ring 36_278
  # Creature2 `factionId` of Artemis: a friend of the Dominion's.
  @hers 170
  # The way out of both pads: "The Flamedancer Mesa", WorldLocation2 29485.
  @exit 37_523
  @mesa 29_485

  # -- places (WorldLocation2 of world 1833 that no table names, unless a comment says otherwise) --

  # The middle of the cube room, where the retail scene began (the recordings: 3 to 5 m from it).
  @middle 32_765
  @middle_reach 5.0
  # The cube room lies north of the arch at its door (WorldLocation2 32704, z 52).
  @room_z 50.0
  @she_waits 44_783
  @he_waits 29_497
  @stage 44_784
  @he_kneels 44_801
  @dorian_stands 44_805
  # Read off the recording, to 2 m: before Kevo. Hers in the hall: to 5 m, a guess.
  @she_stands {17.0, -0.08, -24.5}
  @crossing {17.0, -0.85, 120.0}
  # The floors of the map on her way from the crossing, and from the stage down its ramp.
  @hall_way [
    {16.8, -0.85, 80.0},
    {16.8, -0.73, 70.0},
    {16.8, -0.1, 66.0},
    {16.8, 0.3, 62.0},
    {16.8, 1.03, 60.0},
    {16.7, 1.08, 52.15}
  ]
  @ramp_way [
    {17.3, 4.76, -48.8},
    {17.3, 3.27, -47.0},
    {17.2, 1.38, -44.0},
    {17.1, 0.3, -40.0},
    {17.1, -0.08, -39.0},
    @she_stands
  ]
  # Where the three go, and where Dorian comes from (a guess): the door side of the room.
  @door_side {16.6, -0.08, 33.0}

  # -- paces (m/s), read off the recordings --
  @run 7.0
  @walk 2.8
  @slide 12.0
  @down_the_ramp 5.5
  # The fight is where the player stands, up to 70 m from the stage; the general 40 m would call him back at once.
  @leash 90.0

  # -- the lines (LocalizedText) --
  @hall_lines [%{exile: 553_533, dominion: 553_538}, %{exile: 553_534, dominion: 553_539}]
  @fight_lines [%{exile: 553_543, dominion: 553_548}, %{exile: 553_544, dominion: 553_549}]
  @enough 557_533
  @call 4301
  # (no CommunicatorMessages row has this one)
  @stand_down {:text, 557_528, 42_671}
  # ms after the first line, who says it, the text
  @talk %{
    exile: [
      {0, :kevo, 555_725},
      {3_000, :artemis, 555_727},
      {7_000, :dorian, 555_728},
      {9_000, :artemis, 555_731},
      {13_000, :artemis, 555_732},
      {17_000, :kevo, 555_733},
      {19_000, :artemis, 555_734},
      {23_000, :artemis, 555_735},
      {25_000, :dorian, 555_736},
      {29_000, :artemis, 555_737},
      {36_000, :dorian, 556_770},
      {42_000, :dorian, 556_771}
    ],
    dominion: [
      {0, :kevo, 555_725},
      {3_000, :artemis, 555_738},
      {7_000, :artemis, 555_739},
      {11_000, :artemis, 555_740},
      {15_000, :artemis, 555_741}
    ]
  }
  # When Artemis and Kevo go, by the first line; Dorian; and how long the way takes them.
  @they_go %{exile: 31_400, dominion: 17_000}
  @he_goes 44_400
  @way_off_ms 19_000
  # The last step is done as the last of the player's side is gone.
  @told %{exile: @he_goes + @way_off_ms, dominion: @they_go.dominion + @way_off_ms}

  # -- after the start of the fight, and after the hit that ends it --
  @fight_line_ms [1_300, 6_200]
  @stand_down_ms 3_200
  @slide_ms 3_800
  @she_comes_ms 8_500
  @talk_ms 14_600
  # The talk alone: time for the client to show who stands there.
  @talk_alone_ms 3_000
  @dorian_ahead_ms 2_100
  @hall_line_ms [700, 3_700]
  @hall_ms 9_800
  @over_ms 500

  # How long the screen takes to go black before the scene (the recordings), whose own black goes on from there.
  @black_ms 1_400
  # The step is done, and the two are on the stage, this long before the scene's end: a client shows them after half a second
  # to one, when the screen is black.
  @stage_ms 700
  # A client that never reports the end of the scene is through with it this long after it.
  @grace_ms 5_000

  @look_ms 500
  # An NPC's words reach this far (`Script.Actions`, `:say`).
  @hears 155.0

  # Emotes 20 (kneel) as the StandState Emote, so that who comes later sees it too.
  @emote_state 7
  @kneel 20
  @staged %{passive: true, invulnerable: true, untargetable: true}

  # The state: nil, or what goes on in the cube room, `{:scene, the players who watch it}`, `:fight` or `:talk`.
  @impl true
  def on_load(_ctx), do: {[look()], nil}

  # -- the players ---------------------------------------------------------------------------------

  @impl true
  def on_add_to_map(%{type: :player, guid: guid} = player, ctx) do
    if(side(player) == :dominion, do: [{:hide_from, guid, {:spawned, :dorian}}], else: []) ++
      if step(ctx, guid) != nil, do: [look()], else: []
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: guid}, quest, @accepted, _old, _ctx) when quest in @quests,
    do: [{:talking_head, guid, @call}, look()]

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_objective_update(%{guid: guid} = player, quest, @locate, _done, _ctx)
      when quest in @quests do
    hall = {:hall, guid}

    [
      {:despawn, {:spawned, hall}},
      {:spawn, @artemis, @crossing, %{tag: hall, yaw: 0.0, keep_height: true, only_for: guid}},
      {:set_flags, {:spawned, hall}, @staged},
      {:move_path, {:spawned, hall}, @hall_way, @run},
      {:timer, {:hall_over, guid}, @hall_ms},
      look()
    ] ++
      for {ms, line} <- Enum.zip(@hall_line_ms, @hall_lines),
          do: {:timer, {:hall_line, line[side(player)], guid}, ms}
  end

  def on_objective_update(%{guid: guid}, quest, @catch_up, _done, _ctx) when quest in @quests,
    do: [{:despawn, {:spawned, {:waiting, guid}}}, look(0)]

  def on_objective_update(_player, _quest, _index, _done, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    if List.keydelete(holders(ctx), guid, 0) == [] do
      {let_go(guid) ++ clear(ctx), nil}
    else
      {actions, state} = without(guid, ctx)
      {actions ++ let_go(guid), state}
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # Both pads lead to the mesa over the lab, not to the floor the player came in by.
  @impl true
  def on_exit_portal(player, @exit, _ctx), do: [{:teleport, player, {:world_location, @mesa}}]
  def on_exit_portal(_player, _creature_id, _ctx), do: :ok

  # -- the scene -----------------------------------------------------------------------------------

  @impl true
  def on_cinematic_end(guid, ExoLabElderCube, ctx), do: seen(guid, ctx)
  def on_cinematic_end(_guid, _cinematic, _ctx), do: :ok

  # -- the fight -----------------------------------------------------------------------------------

  @impl true
  def on_unit_yield(%{guid: guid, creature_id: @kevo, credited: players}, _attacker, ctx) do
    if guid in Context.spawned(ctx, :kevo) do
      {[
         kneel(),
         {:set_health, guid, {:pct, 1}},
         {:cancel_timer, {:fight_line, 1}}
       ] ++
         say(ctx, :kevo, %{exile: @enough, dominion: @enough}) ++
         credit(players, @defeat) ++
         [
           {:timer, :stand_down, @stand_down_ms},
           {:timer, :slide, @slide_ms},
           {:timer, :she_comes, @she_comes_ms}
         ] ++ talk(ctx, @talk_ms), :talk}
    else
      :ok
    end
  end

  def on_unit_yield(_unit, _attacker, _ctx), do: :ok

  # -- time ----------------------------------------------------------------------------------------

  @impl true
  def on_timer(:look, _data, ctx) do
    case holders(ctx) do
      [] ->
        {clear(ctx), nil}

      holders ->
        {actions, state} = look(state(ctx), holders, here(holders, ctx), ctx)
        {actions ++ [look()], state}
    end
  end

  def on_timer({:scene, guid}, _data, ctx), do: begin_scene(guid, ctx)
  def on_timer({:stage, guid}, _data, ctx), do: set_the_stage(guid, ctx)
  def on_timer({:seen, guid}, _data, ctx), do: seen(guid, ctx)

  def on_timer({:hall_line, text_id, guid}, _data, ctx),
    do: Lines.say(ctx, guid, {:spawned, {:hall, guid}}, text_id)

  def on_timer({:hall_over, guid}, _data, _ctx), do: [{:despawn, {:spawned, {:hall, guid}}}]

  def on_timer({:fight_line, n}, _data, ctx), do: say(ctx, :artemis, Enum.at(@fight_lines, n))

  def on_timer(:stand_down, _data, ctx),
    do: for(player <- hearers(ctx), do: {:talking_head, player.guid, @stand_down})

  # He turns to where he goes and is carried there on his knee: a walk would stand him up.
  def on_timer(:slide, _data, ctx) do
    for guid <- Context.spawned(ctx, :kevo),
        %{position: {x, y, z} = from} <- [Context.creature(ctx, guid)],
        {a, b, c} = to = marker(@he_kneels),
        ms = round(1000 * AI.distance(from, to) / @slide),
        action <- [
          {:set_health, guid, {:pct, 100}},
          {:pose, guid, [{0, from, {a, y, c}}, {ms, to, {2 * a - x, b, 2 * c - z}}], :still}
        ],
        do: action
  end

  def on_timer(:she_comes, _data, _ctx),
    do: [{:move_path, {:spawned, :artemis}, @ramp_way, @down_the_ramp}]

  def on_timer(:kneel, _data, _ctx), do: [kneel()]

  def on_timer(:dorian_comes, _data, ctx) do
    [
      {:spawn, @dorian, @door_side, %{tag: :dorian, yaw: 0.0, keep_height: true}},
      {:set_flags, {:spawned, :dorian}, @staged},
      {:move_to, {:spawned, :dorian}, marker(@dorian_stands), @run}
    ] ++
      for player <- Context.players(ctx),
          side(player) == :dominion,
          do: {:hide_from, player.guid, {:spawned, :dorian}}
  end

  def on_timer({:line, side, text_id}, who, ctx), do: say(ctx, who, %{side => text_id})

  def on_timer(:they_go, _data, _ctx) do
    [
      {:stand_state, {:spawned, :kevo}, 0, 0, :held},
      {:move_to, {:spawned, :kevo}, @door_side, @walk},
      {:move_to, {:spawned, :artemis}, @door_side, @walk},
      {:timer, :they_are_gone, @way_off_ms}
    ]
  end

  def on_timer(:they_are_gone, _data, _ctx),
    do: [{:despawn, {:spawned, :kevo}}, {:despawn, {:spawned, :artemis}}]

  def on_timer(:he_goes, _data, _ctx),
    do: [{:move_to, {:spawned, :dorian}, @door_side, @walk}]

  def on_timer({:told, side}, _data, ctx) do
    if(side == :exile, do: [{:despawn, {:spawned, :dorian}}], else: []) ++
      credit(
        for(p <- hearers(ctx), side(p) == side, step(ctx, p.guid) == @learn, do: p.guid),
        @learn
      )
  end

  # (all three have gone by themselves by now)
  def on_timer(:over, _data, _ctx), do: {[], nil}
  def on_timer(_name, _data, _ctx), do: :ok

  # -- the cube room -------------------------------------------------------------------------------

  # What there is to do for `holders`, `{guid, open step}`, of whom `here` stand in the middle of the room.
  defp look(nil, holders, here, ctx) do
    steps = for {_guid, step} <- here, do: step

    cond do
      viewers(here, ctx) != [] ->
        holders |> Enum.filter(&in_the_room?(&1, ctx)) |> viewers(ctx) |> show([])

      @defeat in steps ->
        {start_fight(holders, here, ctx), :fight}

      @learn in steps ->
        {start_talk(holders, ctx), :talk}

      true ->
        {Enum.flat_map(holders, &wait(&1, ctx)), nil}
    end
  end

  defp look({:scene, watching}, holders, here, ctx) do
    {actions, {:scene, watching} = scene} = show(viewers(here, ctx) -- watching, watching)
    waiting = for {guid, _step} = holder <- holders, guid not in watching, do: wait(holder, ctx)
    {actions ++ List.flatten(waiting), scene}
  end

  # Kevo is back on the stage when nobody was left to fight, or they ran from him. The cube has him there again (a creature that
  # breaks off a chase loses its auras), and whoever comes to the middle has him on them.
  defp look(:fight, _holders, here, ctx) do
    idle =
      for guid <- Context.spawned(ctx, :kevo),
          match?(%{ai_state: :idle}, Context.creature(ctx, guid)),
          do: guid

    himself = for guid <- idle, Context.stacks(ctx, guid, @possession) == 0, do: guid

    {catch_up(here) ++
       for(guid <- himself, do: {:apply_aura, guid, @possession}) ++
       engage(for {guid, @defeat} <- here, idle != [], do: guid), :fight}
  end

  defp look(:talk, _holders, _here, _ctx), do: {[], :talk}

  # Of these, `{guid, open step}`: who has yet to see the scene, and is in no fight. (Their client would be held in it.)
  defp viewers(players, ctx),
    do: for({guid, @catch_up} <- players, free?(guid, ctx), do: guid)

  defp free?(guid, ctx),
    do: match?(%{alive?: true}, Context.player(ctx, guid)) and not Context.in_combat?(ctx, guid)

  defp show(viewers, watching) do
    actions =
      for guid <- viewers,
          action <- [
            {:fade, guid},
            {:timer, {:scene, guid}, @black_ms},
            {:timer, {:stage, guid}, @black_ms + ExoLabElderCube.duration_ms() - @stage_ms},
            {:timer, {:seen, guid}, @black_ms + ExoLabElderCube.duration_ms() + @grace_ms}
          ],
          do: action

    {actions, {:scene, watching ++ viewers}}
  end

  # The screen of this player is black: the two who waited for them are in the scene now. A fight that found them on the way
  # goes first.
  defp begin_scene(guid, ctx) do
    cond do
      not watching?(guid, ctx) ->
        :ok

      free?(guid, ctx) ->
        clear_the_stage() ++
          [
            {:despawn, {:spawned, {:waiting, guid}}},
            {:hide_from, guid, {:creature_id, @ring}},
            {:cinematic, guid, ExoLabElderCube}
          ]

      true ->
        without(guid, ctx)
    end
  end

  # What this player sees as the world comes back: their step is done, and so the ring is empty (a client draws the cube in it
  # while the step is open). The two are on the stage for the last who watches: until then somebody has the scene's own there.
  defp set_the_stage(guid, ctx) do
    case state(ctx) do
      {:scene, watching} ->
        if(guid in watching, do: caught_up(guid, ctx), else: []) ++
          if(List.last(watching) == guid,
            do: not_waiting(holders(ctx)) ++ on_the_stage(ctx),
            else: []
          )

      _ ->
        :ok
    end
  end

  # The scene is over for this player: seen, skipped, or never reported.
  defp seen(guid, ctx) do
    if watching?(guid, ctx),
      do: {caught_up(guid, ctx) ++ [look(0)], through(state(ctx), guid)},
      else: :ok
  end

  defp caught_up(guid, ctx) do
    catch_up(for {^guid, _} = own <- holders(ctx), do: own) ++
      [{:show_to, guid, {:creature_id, @ring}}]
  end

  defp watching?(guid, ctx) do
    case state(ctx) do
      {:scene, watching} -> guid in watching
      _ -> false
    end
  end

  # The scene goes on, or not, without this player.
  defp without(guid, ctx) do
    state = through(state(ctx), guid)
    left = if state == nil and watching?(guid, ctx), do: clear_the_stage(), else: []
    {screen_back(guid, ctx) ++ left, state}
  end

  # The black of a scene that does not come would stay, also in the next zone, and so would the empty stage.
  defp screen_back(guid, ctx) do
    if watching?(guid, ctx),
      do:
        for(name <- [:scene, :stage, :seen], do: {:cancel_timer, {name, guid}}) ++
          [{:fade_end, guid}, {:show_to, guid, {:creature_id, @ring}}],
      else: []
  end

  defp through({:scene, watching}, guid) do
    case List.delete(watching, guid) do
      [] -> nil
      watching -> {:scene, watching}
    end
  end

  defp through(state, _guid), do: state

  defp start_fight(holders, here, ctx) do
    not_waiting(holders) ++
      on_the_stage(ctx) ++
      [{:clear_flags, {:spawned, :kevo}, Map.keys(@staged)}] ++
      engage(for {guid, @defeat} <- here, do: guid) ++
      for {ms, n} <- Enum.with_index(@fight_line_ms), do: {:timer, {:fight_line, n}, ms}
  end

  # Artemis, and Kevo as the cube's guard. Nobody can touch him before the fight.
  defp on_the_stage(ctx) do
    if Context.spawned(ctx, :kevo) == [],
      do:
        staged(:artemis, @artemis, marker(@stage), :math.pi()) ++
          staged(:kevo, @kevo, marker(@stage), :math.pi(), level: @kevo_level, yields_at: 1) ++
          [
            {:set_leash, {:spawned, :kevo}, @leash},
            {:apply_aura, {:spawned, :kevo}, @possession}
          ],
      else: []
  end

  defp clear_the_stage, do: for(tag <- [:kevo, :artemis], do: {:despawn, {:spawned, tag}})

  defp start_talk(holders, ctx) do
    not_waiting(holders) ++
      clear_the_stage() ++
      staged(:kevo, @kevo, marker(@he_kneels), 0.0) ++
      staged(:artemis, @artemis, @she_stands, :math.pi()) ++
      [{:timer, :kneel, @look_ms}] ++ talk(ctx, @talk_alone_ms)
  end

  # Everything of the talk, whose first line is said `first` ms from now, for the sides of those whose quest it is.
  defp talk(ctx, first) do
    sides = for {guid, _step} <- holders(ctx), uniq: true, do: side(Context.player(ctx, guid))

    lines =
      for side <- sides,
          {ms, who, text_id} <- @talk[side],
          do: {:timer, {:line, side, text_id}, first + ms, who}

    # (both sides at once: each hears its own lines, and she stays as long as the longer talk takes)
    dorian =
      if :exile in sides,
        do: [
          {:timer, :dorian_comes, first - @dorian_ahead_ms},
          {:timer, :he_goes, first + @he_goes}
        ],
        else: []

    lines ++
      dorian ++
      for(side <- sides, do: {:timer, {:told, side}, first + @told[side]}) ++
      [
        {:timer, :they_go, first + latest(sides, @they_go)},
        {:timer, :over, first + latest(sides, @told) + @over_ms}
      ]
  end

  defp latest(sides, times), do: sides |> Enum.map(&times[&1]) |> Enum.max(fn -> 0 end)

  # The two before the cube, for the player who has yet to catch up with them, once she has run by in the hall and while
  # they are not on the stage.
  defp wait({guid, @catch_up}, ctx) do
    tag = {:waiting, guid}

    if Enum.all?([tag, {:hall, guid}, :kevo], &(Context.spawned(ctx, &1) == [])),
      do:
        staged(tag, @artemis, marker(@she_waits), 0.0, only_for: guid) ++
          staged(tag, @kevo, marker(@he_waits), 0.0, only_for: guid, faction: @hers),
      else: []
  end

  defp wait(_holder, _ctx), do: []

  defp not_waiting(holders),
    do: for({guid, _step} <- holders, do: {:despawn, {:spawned, {:waiting, guid}}})

  defp staged(tag, creature_id, at, yaw, opts \\ []) do
    [
      {:spawn, creature_id, at,
       Map.merge(%{tag: tag, yaw: yaw, keep_height: true}, Map.new(opts))},
      {:set_flags, {:spawned, tag}, @staged}
    ]
  end

  defp engage([]), do: []
  defp engage(players), do: [{:engage, {:spawned, :kevo}, players}]

  defp catch_up(here), do: credit(for({guid, @catch_up} <- here, do: guid), @catch_up)

  defp kneel, do: {:stand_state, {:spawned, :kevo}, @emote_state, @kneel, :held}

  # -- helpers -------------------------------------------------------------------------------------

  defp look(ms \\ @look_ms), do: {:timer, :look, ms}

  defp empty_room, do: for(tag <- [:kevo, :artemis, :dorian], do: {:despawn, {:spawned, tag}})

  # Nobody is left who has a step to do in the cube room: they have gone, or given the quest up.
  defp clear(ctx) do
    guids = for player <- Context.players(ctx), do: player.guid

    Enum.flat_map(guids, &screen_back(&1, ctx)) ++
      [{:cancel_timers} | empty_room()] ++ Enum.flat_map(guids, &let_go/1)
  end

  # The units that are there for this player alone.
  defp let_go(guid),
    do: for(tag <- [{:hall, guid}, {:waiting, guid}], do: {:despawn, {:spawned, tag}})

  # Who has a step of the cube room open, as `{guid, step}`.
  defp holders(ctx) do
    for %{guid: guid} <- Context.players(ctx),
        step = step(ctx, guid),
        step >= @catch_up,
        do: {guid, step}
  end

  # The index of the player's open step, or nil without the quest.
  defp step(ctx, guid) do
    Enum.find_value(@quests, fn quest ->
      if Context.quest_state(ctx, guid, quest) == @accepted,
        do: ctx |> Context.quest_objectives(guid, quest) |> Enum.find_index(&(&1 == 0))
    end)
  end

  defp here(holders, ctx) do
    near =
      for player <- Context.players_in_range(ctx, marker(@middle), @middle_reach),
          not player.arriving?,
          do: player.guid

    Enum.filter(holders, fn {guid, _step} -> guid in near end)
  end

  defp in_the_room?({guid, _step}, ctx),
    do:
      match?(
        %{alive?: true, arriving?: false, position: {_, _, z}} when z < @room_z,
        Context.player(ctx, guid)
      )

  defp credit(players, step),
    do: for(player <- players, id <- @objectives[step], do: {:advance_objective, player, id, 1})

  defp say(ctx, who, lines) do
    for player <- hearers(ctx),
        text_id = lines[side(player)],
        action <- Lines.say(ctx, player.guid, {:spawned, who}, text_id),
        do: action
  end

  defp hearers(ctx), do: Context.players_in_range(ctx, marker(@he_kneels), @hears)

  defp side(%{faction: @dominion}), do: :dominion
  defp side(_player), do: :exile

  defp marker(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end
end
