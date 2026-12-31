defmodule BezgelorWorld.Scripts.RavenokRacer do
  @moduledoc """
  "Ravenok Racer" (Challenge 511, Ellevar, Dominion; GitHub #3262), as two recordings of the retail race show it:

    * Drake Montana, https://www.youtube.com/watch?v=6E0y0Kt7RiA&t=230 (two races, and Rio's ride back between them)
    * Rex Smashington, April 2014, https://www.youtube.com/watch?v=Pb88yMDWcoI

  **The start.** Who gets on Runt (33486) beside Dio sits on a ravenok of their own, held where it stands for 6 s (Spell4 36772,
  the client's, which `Zone.Mounts` has on the ravenok too: the client moves that) while a panel counts down. At "GO!" the challenge starts, with its clock of 60 s, and Goldy, Coco and Fluffy
  set off, each along a curve the client has for it (Spline2 9918, 9923 and 9924), from its own place in the camp to the
  finish. A second race within the challenge's cooldown is run the same, without the clock.

  **The race.** Speed Boosts (33553) lie on the way: who rides through one goes twice as fast for 5 s (Spell4 36827), and it is
  gone for them. The units of the course are the rider's alone: the client shows them to nobody who is not on Runt
  (Prerequisite 12310).

  **The rivals' times** are the medals': 40, 50 and 60 s after "GO!", which leaves 20, 10 and 0 s of the clock ("Defeat Goldy, Coco &
  Fluffy"). Goldy is seen to come in 40 s after "GO!", and Coco after the scene, at 50 s.

  docs/design/designed-values.md, "Ravenok Racer (challenge 511)".
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Cinematic.RavenokRaceFinish
  alias BezgelorWorld.Scripts.RavenokRacer.Course
  alias BezgelorWorld.Script.Context

  @challenge 511
  @runt 33_486
  @dio 33_482
  @dios_line 299_054

  # Ch511 - Disable (held for 6 s), Speed Buff, Ravenok Race Music, Ravenok Race Fanfare.
  @held 36_772
  @boosted 36_827
  @music 54_417
  @fanfare 55_538

  # Ms after the player sits on Runt, and the panel's text: "GET READY TO RACE!", 3, 2, 1, "GO!".
  @countdown [
    {0, 298_308},
    {3_000, 298_309},
    {4_000, 298_310},
    {5_000, 298_311},
    {6_000, 298_312}
  ]
  @go_ms 6_000
  @boost_text 298_722
  @panel_ms 5_000

  # {Creature2, its place in the camp, its curve, how long it takes (ms)}
  @rivals [
    {33_549, {-2486.2, -763.9, -2946.2}, 9918, 613.0, 40_000},
    {33_550, {-2487.1, -763.8, -2950.3}, 9923, 609.0, 50_000},
    {33_552, {-2488.0, -763.5, -2954.7}, 9924, 605.0, 60_000}
  ]

  @boost 33_553
  @boost_reach 4.0
  @look_ms 200
  @near_m 80.0
  @near_look_ms 50
  # WorldLocation2 25863, Runt's place, and how far from it the challenge can be started (`BezgelorWorld.Challenge`).
  @start {-2483.8, -764.0, -2941.3}
  @start_m 30.0

  # WorldLocation2 25866, the challenge's own end.
  @finish {-2348.5, -769.8, -3397.4}
  @finish_reach 12.0
  # A rider who has not come in by then has lost: the last rival is there.
  @over_ms 66_000
  # A rival stands at the finish this long and goes.
  @home_ms 1_500
  # The client reports the end of a scene; one that does not is not waited for longer than this.
  @grace_ms 3_000

  # Rio, at the finish: his question (a window), what he says, and his ravenok's way back (`vehicle_routes.json`).
  @rio 34_088
  @question 38_238
  @rios_line 485_343

  @doc "The rivals: `{creature, place in the camp, Spline2, its length (m), the time it takes (ms)}`."
  def rivals, do: @rivals

  @impl true
  def on_load(_ctx), do: {[], %{races: %{}}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @runt, guid: parked}, _kind, ctx) do
    if Context.mounted(ctx, player) == @runt and not racing?(ctx, player),
      do: line_up(ctx, player, parked),
      else: :ok
  end

  def on_activate(%{guid: player}, %{creature_id: @rio, guid: rio}, _kind, ctx) do
    if Context.interaction_open?(ctx, player, @question),
      do: :ok,
      else: [{:say, rio, {:text_id, @rios_line}}, {:player_cast, player, @question, rio}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_interaction_answer(player, @question, :succeeded, _ctx),
    do: [{:ride_from, player, {:creature_id, @rio}}]

  def on_interaction_answer(_player, _spell4_id, _answer, _ctx), do: :ok

  @impl true
  def on_signal(:get_off, player, ctx),
    do: if(Context.mounted(ctx, player) == @runt, do: [{:dismount, player}], else: :ok)

  def on_signal(_name, _data, _ctx), do: :ok

  defp line_up(ctx, player, parked) do
    s = state(ctx)

    course =
      for(
        {{creature, at, _curve, _m, _ms}, n} <- Enum.with_index(@rivals),
        do: own(player, creature, at, {:rival, player, n})
      ) ++
        for(
          {{from, to}, n} <- Enum.with_index(Course.boosts()),
          action <- [
            own(player, @boost, from, {:boost, player, n}),
            {:patrol, {:spawned, {:boost, player, n}}, [from, to],
             speed: Course.boost_speed(), mode: :back_and_forth}
          ],
          do: action
        ) ++
        for {creature, at, yaw} <- Course.scenery(),
            do:
              {:spawn, creature, at, tag: {:course, player}, only_for: player, yaw: yaw, level: 9}

    # (the rivals of a race before may still be on their way)
    {rivals_gone(player) ++
       [
         {:hide_from, player, parked},
         {:apply_aura, player, @held},
         {:apply_aura, player, @music},
         {:say, {:creature_id, @dio}, {:text_id, @dios_line}}
       ] ++
       for(bird <- camp_birds(ctx), do: {:hide_from, player, bird}) ++
       course ++
       for({ms, text} <- @countdown, do: {:timer, {:count, player, text}, ms}) ++
       [{:timer, {:go, player}, @go_ms}],
     %{
       s
       | races:
           Map.put(s.races, player, %{
             phase: :ready,
             boosts: MapSet.new(),
             last: nil,
             parked: parked
           })
     }}
  end

  # Goldy, Coco and Fluffy as they stand in the camp, where the player's own three start from.
  defp camp_birds(ctx) do
    for {creature, {x, _y, z}, _curve, _m, _ms} <- @rivals,
        unit <- Context.placed_at(ctx, creature, {x, z}, 3.0),
        Context.own_player(ctx, unit) == nil,
        do: unit
  end

  defp own(player, creature, at, tag),
    do: {:spawn, creature, at, tag: tag, only_for: player, level: 9}

  @impl true
  def on_timer({:count, player, text}, _data, ctx) do
    cond do
      not racing?(ctx, player) -> :ok
      off_before_go?(ctx, player) -> clear(ctx, player, [])
      true -> [panel(player, text)]
    end
  end

  def on_timer({:go, player}, _data, ctx) do
    if racing?(ctx, player) and not off_before_go?(ctx, player) do
      runs =
        for {{_creature, _at, curve, metres, ms}, n} <- Enum.with_index(@rivals),
            do: {:follow_spline, {:spawned, {:rival, player, n}}, curve, metres / ms * 1000}

      # (one started from the challenge log before begins anew: its clock is the race's)
      anew =
        if Context.challenge(ctx, player, @challenge) != nil and at_start?(ctx, player),
          do: [{:challenge, player, :fail, @challenge}],
          else: []

      # (each comes in, also after the player's race, and goes)
      home =
        for {{_creature, _at, _curve, _m, ms}, n} <- Enum.with_index(@rivals),
            do: {:timer, {:home, player, n}, ms + @home_ms}

      {[{:remove_aura, player, @held}] ++
         runs ++
         home ++
         anew ++
         [
           {:challenge, player, :start, @challenge},
           {:timer, {:look, player}, @look_ms},
           {:timer, {:over, player}, @over_ms}
         ], put_race(ctx, player, &%{&1 | phase: :running})}
    else
      if racing?(ctx, player), do: clear(ctx, player, []), else: :ok
    end
  end

  # Where the rider has come to since the last look: a boost crossed, the finish.
  def on_timer({:look, player}, _data, ctx) do
    with %{phase: :running} = race <- state(ctx).races[player],
         true <- Context.mounted(ctx, player) == @runt,
         %{position: at} <- Context.player(ctx, player) do
      from = race.last || at

      taken =
        for {_way, n} <- Enum.with_index(Course.boosts()),
            n not in race.boosts,
            [unit | _] <- [Context.spawned(ctx, {:boost, player, n})],
            %{position: boost} <- [Context.creature(ctx, unit)],
            crossed?(from, at, boost, @boost_reach),
            do: n

      cond do
        crossed?(from, at, @finish, @finish_reach) ->
          finish(ctx, player)

        true ->
          {boost(player, taken) ++ [{:timer, {:look, player}, look_ms(at)}],
           put_race(ctx, player, &%{&1 | last: at, boosts: Enum.into(taken, &1.boosts)})}
      end
    else
      _ -> give_up(ctx, player)
    end
  end

  def on_timer({:over, player}, _data, ctx),
    do: if(racing?(ctx, player), do: clear(ctx, player, [{:dismount, player}]), else: :ok)

  def on_timer({:home, player, n}, _data, _ctx), do: [{:despawn, {:spawned, {:rival, player, n}}}]
  def on_timer({:done, player}, _data, ctx), do: done(ctx, player)
  def on_timer(_name, _data, _ctx), do: :ok

  defp boost(_player, []), do: []

  defp boost(player, taken) do
    [{:apply_aura, player, @boosted}, panel(player, @boost_text)] ++
      for n <- taken, do: {:despawn, {:spawned, {:boost, player, n}}}
  end

  # The scene has the course in it, which goes as the scene is over (or skipped); the rivals run on to the finish.
  # (the finish is counted here, and with it the time left: the challenge's own look comes once a second and reaches 6 m)
  defp finish(ctx, player) do
    {[
       {:challenge, player, {:advance, 1}, @challenge},
       {:apply_aura, player, @fanfare},
       {:cinematic, player, RavenokRaceFinish},
       {:cancel_timer, {:over, player}},
       {:timer, {:done, player}, RavenokRaceFinish.duration() + @grace_ms}
     ], put_race(ctx, player, &%{&1 | phase: :finished})}
  end

  @impl true
  def on_cinematic_end(player, RavenokRaceFinish, ctx), do: done(ctx, player)
  def on_cinematic_end(_player, _module, _ctx), do: :ok

  defp done(ctx, player) do
    case state(ctx).races[player] do
      %{phase: :finished} -> clear_course(ctx, player, [{:dismount, player}])
      _ -> :ok
    end
  end

  # Got off before the finish.
  defp give_up(ctx, player),
    do:
      if(racing?(ctx, player),
        do: clear(ctx, player, [{:challenge, player, :fail, @challenge}]),
        else: :ok
      )

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx),
    do: if(racing?(ctx, player), do: clear(ctx, player, []), else: :ok)

  def on_remove_from_map(_entity, _ctx), do: :ok

  defp clear(ctx, player, actions), do: clear_course(ctx, player, actions ++ rivals_gone(player))

  defp rivals_gone(player) do
    for {_rival, n} <- Enum.with_index(@rivals),
        action <- [
          {:cancel_timer, {:home, player, n}},
          {:despawn, {:spawned, {:rival, player, n}}}
        ],
        do: action
  end

  defp clear_course(ctx, player, actions) do
    units =
      for({_way, n} <- Enum.with_index(Course.boosts()), do: {:boost, player, n}) ++
        [{:course, player}]

    timers =
      [{:go, player}, {:look, player}, {:over, player}, {:done, player}] ++
        for({_ms, text} <- @countdown, do: {:count, player, text})

    s = state(ctx)

    {actions ++
       [{:remove_aura, player, @music}, {:remove_aura, player, @held}] ++
       for(unit <- [s.races[player].parked | camp_birds(ctx)], do: {:show_to, player, unit}) ++
       for(t <- timers, do: {:cancel_timer, t}) ++ for(u <- units, do: {:despawn, {:spawned, u}}),
     %{s | races: Map.delete(s.races, player)}}
  end

  defp panel(player, text),
    do: {:packet, player, ServerStoryPanelCustomShow.new(:urgent, text, duration_ms: @panel_ms)}

  # Does the way from `a` to `b` pass within `reach` of `p`, on the ground plan?
  defp crossed?({ax, _, az}, {bx, _, bz}, {px, _, pz}, reach) do
    {dx, dz} = {bx - ax, bz - az}
    len = dx * dx + dz * dz
    t = if len == 0, do: 0.0, else: max(0.0, min(1.0, ((px - ax) * dx + (pz - az) * dz) / len))
    (ax + t * dx - px) ** 2 + (az + t * dz - pz) ** 2 <= reach * reach
  end

  # The medals go by the time left, so the finish is looked for more often as it comes near.
  defp look_ms(at),
    do: if(Context.distance(at, @finish) < @near_m, do: @near_look_ms, else: @look_ms)

  defp at_start?(ctx, player) do
    case Context.player(ctx, player) do
      %{position: at} -> Context.distance(at, @start) <= @start_m
      _ -> false
    end
  end

  defp off_before_go?(ctx, player),
    do:
      match?(%{phase: :ready}, state(ctx).races[player]) and Context.mounted(ctx, player) != @runt

  defp racing?(ctx, player), do: is_map_key(state(ctx).races, player)

  defp put_race(ctx, player, fun),
    do: %{state(ctx) | races: Map.update!(state(ctx).races, player, fun)}
end

defmodule BezgelorWorld.Scripts.RavenokRacer.GetOff do
  @moduledoc "Dismount - Ch511 (36826), the button of Runt's bar, told to the race (`BezgelorWorld.Scripts.RavenokRacer`)."
  use BezgelorWorld.Script, spell: 36_826

  @impl true
  def on_cast(player, _spell4_id, _targets, _ctx), do: [{:signal, :map, :get_off, player}]
end
