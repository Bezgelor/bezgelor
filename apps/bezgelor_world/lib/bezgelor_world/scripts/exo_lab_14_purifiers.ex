defmodule BezgelorWorld.Scripts.ExoLab14Purifiers do
  @moduledoc """
  Breaching Security (4828), Exo-Lab 14 in Algoroc: "Eliminate the Purifiers inside Exo-Lab 14" (objective 6883,
  TargetGroup 10963: Purifier Mark I 21009 and Purifier Mark II 21571). In retail the Purifiers come only after the
  Avatar Control Panel (22115) is used (objective 7778): Purifier Mark I steps out of its chamber, walks to the middle
  of the room and turns hostile; once it is dead, Purifier Mark II does the same. A retail recording of the lab and a
  client test show it; Jabbithole's sightings put Mark I's chamber at the south end of the room (5060, -1226, -4257) and
  Mark II's at the north end (5055, -1226, -4176), 3 m above the floor, and both fights in the middle.

  The script starts the event and the Purifiers only when a player on the quest uses the panel, and not while they
  run (a client test: the event started by itself for a player whose panel step was done). While they walk they are
  neutral (faction 219, as the Creature2 rows have it) and cannot be hurt; in the middle they take the faction of the
  lab's other Eldan constructs (763, the captured Eldan Probebots 35216) and attack. When the event ends without
  its last step (nobody within 125 m of the panel for 30 s: the script fails it; the zone resets it once nobody has
  been in it for its idle time, as every public event; or its time runs out) they are removed and the panel step goes back (`reset_objective`), so the next use of the panel
  starts it again; so does the step of a player who comes back to the room with it done and no event running. The walk speed is designed.

  It is the public event "Security Avatar Shutdown" (PublicEvent 245, world 51, 5 minutes; the retail recording shows
  its tracker). None of its objectives starts active (no 0x01 flag) and its kill objectives name no creature, so the
  script drives it: "Listen to the Security Avatar" (4681) while Mark I walks out, "Eliminate the avatar's Purifier"
  (978), "Listen to the Security Avatar" (4682) while Mark II walks out, "Eliminate the avatar's second Purifier" (979),
  then "Deactivate the Caretaker using the Eldan Control Panel" (980: ActivateTargetGroup 4267, which is the panel
  22115; the event credits that use itself, and 980 completes the event). The objectives' markers are the Purifiers'
  chambers (WorldLocation2 15868 and 15869) and the panel (16147).

  The room's Security Avatar (18412), which the panel summons behind it, leads the event on the timeline a community
  tester timed in the retail recording (`@timeline`): its lines (ServerStoryTextUnit, with their visuals) 2, 7 and 12 s
  after the panel's use; at 12 s Mark I appears in its chamber under the avatar's beam
  ("Caretaker_PurifierActivation_Fluff", Spell4 29068, one cast), which plays its stretch out of the chamber; at 20 s
  the avatar's fourth line, and Mark I walks to the middle. From Mark I's death: lines at 5, 10 and 15 s, Mark II out
  under the beam at 18 s, and at 26 s Mark II speaks its own line (315181, NPCSay as the recording shows it) and walks. The texts at each step are those of the recording's screenshots.

  A player who was there when the event was completed starts it again only after `@pause_ms`: the quest can be dropped
  and taken again in the lab, and the event pays each time. A player who was not there, or whose own quest still waits
  for the Purifiers after another player's run, starts it at once.

  The state: `%{phase, run}` while the Purifiers run (with `:empty`, how long nobody has been there); in and between the
  runs `:starter`, the character who started the last one, and `:rested`, `%{character id => when that player may
  start it again}`.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Script.Context

  @quest 4828
  @panel 22_115
  @mark_1 21_009
  @mark_2 21_571
  @level 14
  @neutral 219
  @hostile 763
  # Jabbithole's sightings, height less 0.9 as the lab's other units (designed_spawns.json, CORRECTED_PLACES).
  @chambers %{mark_1: {5060.0, -1226.9, -4257.0}, mark_2: {5055.0, -1226.9, -4176.0}}
  @middle {5058.0, -1229.9, -4216.0}
  @room 60.0
  @walk_speed 3.0

  @event 245
  # The Security Avatar of this room (Creature2 18412, "... - ROOMTHREE"), summoned by the panel ("Access the Avatar
  # Control Panel to summon the Caretaker", 7778): a red head behind the panel, where Jabbithole saw it (5024, -1223,
  # -4219), facing the room; height the sighting's less 0.9, sent at that height.
  @avatar_id 18_412
  @avatar_at {5024.0, -1223.9, -4219.0}
  @avatar {:alive, {:spawned, :avatar}}
  @shutdown_ms 6_000
  # How often the script looks for players whose panel step outlived their event.
  @check_ms 3_000
  # The event's area: its WorldLocation2 16147 (the panel), left beyond 125 m (`Zone.PublicEvents`, radius 100 and
  # its leave margin). A run nobody is in for 30 s ends (designed; the zone's own reset waits 3 minutes).
  @anchor {5036.5, -1229.1, -4218.75}
  @left 125.0
  @abandon_ms 30_000
  # As long as the event rested on its own before the panel started it (`cooldown_ms` of its generated definition).
  @pause_ms 300_000
  # "Caretaker_PurifierActivation_Fluff" (Spell4 29068, base 15546; cast group TargetGroup 2226: the Purifiers, the
  # Security Avatars 18412 and 22038 and 18444): the red beam from the avatar to the Purifier in its chamber.
  @beam 29_068
  # The Security Avatar's lines (localized text ids); the last is Mark II's own.
  @lines %{
    start: 315_114,
    sterile: 315_117,
    activate_1: 315_129,
    direct_control: 315_161,
    cannot_fail: 315_173,
    unlock: 315_174,
    activate_2: 315_179,
    sterilize: 315_181,
    shutdown: 315_191
  }
  # The timeline of each Purifier, from the panel's use (Mark I) or from Mark I's death (Mark II), in ms, as a client
  # tester timed the retail recording: the avatar's lines, its beam at the Purifier as it appears in its chamber, and
  # the Purifier's walk to the middle (it turns hostile on arrival).
  @timeline %{
    mark_1: [
      {2_000, {:line, :start}},
      {7_000, {:line, :sterile}},
      {12_000, {:line, :activate_1}},
      {12_000, :appear},
      {20_000, {:line, :direct_control}},
      {20_000, :walk}
    ],
    mark_2: [
      {5_000, {:line, :cannot_fail}},
      {10_000, {:line, :unlock}},
      {15_000, {:line, :activate_2}},
      {18_000, :appear},
      {26_000, {:purifier_line, :sterilize}},
      {26_000, :walk}
    ]
  }

  def creatures, do: [@mark_1, @mark_2]
  def chambers, do: @chambers
  def middle, do: @middle
  def timeline, do: @timeline

  @impl true
  def on_load(_ctx), do: [{:timer, :check, @check_ms}]

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: @panel}, kind, ctx)
      when kind in [:activate, :plain] do
    # The quest has counted the use already: after the last step (7779, the same panel once the Purifiers are dead) it
    # is achieved (2), no longer accepted (1).
    quest = {Context.quest_state(ctx, guid, @quest), Context.quest_objectives(ctx, guid, @quest)}

    case {running(ctx), quest} do
      {nil, {1, [_, 0 | _]}} ->
        if (left = pause_left(ctx, guid)) > 0,
          do: [{:reset_objective, guid, @quest, 0}, {:packet, guid, rests(left)}],
          else: start(:mark_1, ctx, %{starter: Context.player(ctx, guid).character_id})

      # The last step: the panel shuts the avatar down (the event's objective 980 is credited by the use). Not a later
      # use, when the avatar is gone.
      {nil, {state, [_, done | _]}} when state in [1, 2] and done > 0 ->
        if Context.spawned(ctx, :avatar) == [],
          do: :ok,
          else: [line(:shutdown), {:timer, :avatar_gone, scaled(@shutdown_ms)}]

      _ ->
        :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:avatar_gone, _data, ctx) do
    if is_nil(running(ctx)), do: [{:despawn, @avatar}], else: :ok
  end

  # A step of the timeline, for the run it was set in (a reset and a new start drop the old run's steps).
  def on_timer({:step, phase, step}, run, ctx) do
    if match?(%{phase: ^phase, run: ^run}, Context.state(ctx)),
      do: step(phase, step, ctx),
      else: :ok
  end

  def on_timer({:arrive, phase}, run, ctx) do
    if match?(%{phase: ^phase, run: ^run}, Context.state(ctx)) do
      who = {:alive, {:spawned, phase}}

      attack =
        case Context.players_in_range(ctx, @middle, @room) do
          [] ->
            []

          players ->
            [
              {:fixate, who, Enum.min_by(players, &Context.distance(&1.position, @middle)).guid,
               2_000}
            ]
        end

      {listen, kill} = if phase == :mark_1, do: {4681, 978}, else: {4682, 979}

      [
        {:public_event, :advance, @event, listen, 1},
        {:public_event, :activate, @event, kill},
        {:set_faction, who, @hostile},
        {:set_flags, who,
         %{invulnerable: false, untargetable: false, passive: false, own_abilities: true}},
        {:settle, who}
      ] ++ attack
    else
      :ok
    end
  end

  # A player who logged out mid-event comes back with the panel step done and no event: it goes back too. A run
  # that nobody has been in for 30 s fails, so its units go and the panel step goes back at the same moment
  # (`on_public_event_finish`), and the panel can start it again at once (client test: the step went back while
  # the run waited for the zone's 3-minute reset).
  def on_timer(:check, _data, ctx) do
    tick = {:timer, :check, @check_ms}

    case running(ctx) do
      nil ->
        [tick | undo_panel(ctx, Context.players_in_range(ctx, @middle, @room))]

      state ->
        if Context.players_in_range(ctx, @anchor, @left) == [] do
          empty = Map.get(state, :empty, 0) + @check_ms

          if empty >= scaled(@abandon_ms),
            do:
              {[tick, {:public_event, :complete, @event, :failure}],
               Map.put(state, :empty, empty)},
            else: {[tick], Map.put(state, :empty, empty)}
        else
          {[tick], Map.delete(state, :empty)}
        end
    end
  end

  # The event ended without its last step: the zone reset it (nobody in it for its idle time, as every public event,
  # `Zone.PublicEvents`; a player who ran off or logged out left it at once, its tracker with them), or its time ran
  # out. The Purifiers and the avatar go, and the panel step of every player waiting on the Purifiers goes back, so the
  # panel can be used again to start the event (client test: it could not be clicked).
  @impl true
  def on_public_event_finish(@event, result, ctx) when result != :success,
    do: {clear() ++ undo_panel(ctx, Context.players(ctx)), rested(ctx)}

  # Completed: who was there has been paid, and rests from it, but for a player whose quest still waits for the
  # Purifiers. The one who started the run rests in any case (the quest can be dropped on the way).
  def on_public_event_finish(@event, :success, ctx) do
    until = Context.now(ctx) + scaled(@pause_ms)

    state = Context.state(ctx) || %{}

    paid =
      for p <- Context.players(ctx),
          Context.distance(p.position, @anchor) <= @left,
          p.character_id == state[:starter] or not waiting?(ctx, p.guid),
          into: rested(ctx).rested,
          do: {p.character_id, until}

    {[], Map.put(state, :rested, paid)}
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  @doc "What the end of a run without its last step removes."
  def clear,
    do: [
      {:despawn, {:alive, {:spawned, :mark_1}}},
      {:despawn, {:alive, {:spawned, :mark_2}}},
      {:despawn, @avatar}
    ]

  @impl true
  def on_unit_death(%{type: :creature, guid: guid}, _killer, ctx) do
    case Context.state(ctx) do
      %{phase: :mark_1} ->
        if guid in Context.spawned(ctx, :mark_1) do
          {actions, state} = start(:mark_2, ctx)
          {[{:public_event, :advance, @event, 978, 1} | actions], state}
        else
          :ok
        end

      %{phase: :mark_2} ->
        if guid in Context.spawned(ctx, :mark_2),
          do:
            {[
               {:public_event, :advance, @event, 979, 1},
               {:public_event, :activate, @event, 980}
             ], rested(ctx)},
          else: :ok

      _ ->
        :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # The panel step (objective 0, 7778) back to 0 for each player on the quest who has it done but has not killed the
  # Purifiers yet (objective 1, 6883).
  defp undo_panel(ctx, players) do
    for %{guid: guid} <- players,
        Context.quest_state(ctx, guid, @quest) == 1,
        match?([done, 0 | _] when done > 0, Context.quest_objectives(ctx, guid, @quest)),
        do: {:reset_objective, guid, @quest, 0}
  end

  # The run going on, or nil.
  defp running(ctx) do
    case Context.state(ctx) do
      %{phase: _} = run -> run
      _ -> nil
    end
  end

  defp waiting?(ctx, guid),
    do:
      match?(
        {1, [_, 0 | _]},
        {Context.quest_state(ctx, guid, @quest), Context.quest_objectives(ctx, guid, @quest)}
      )

  # The state between the runs: who started the last one, and who still rests.
  defp rested(ctx) do
    now = Context.now(ctx)
    state = Context.state(ctx) || %{}
    rested = Map.filter(Map.get(state, :rested, %{}), fn {_character, until} -> until > now end)
    state |> Map.take([:starter]) |> Map.put(:rested, rested)
  end

  defp pause_left(ctx, guid) do
    %{character_id: character} = Context.player(ctx, guid)
    Map.get(rested(ctx).rested, character, Context.now(ctx)) - Context.now(ctx)
  end

  defp rests(ms) do
    minutes = max(1, ceil(ms / 60_000))
    unit = if minutes == 1, do: "minute", else: "minutes"

    ServerChat.system(
      "You have just shut the Security Avatar down. You can start it again in #{minutes} #{unit}."
    )
  end

  defp line(key), do: {:yell, @avatar, {:line, Map.fetch!(@lines, key)}}

  defp step(_phase, {:line, key}, _ctx), do: [line(key)]

  defp step(phase, {:purifier_line, key}, _ctx),
    do: [{:say, {:alive, {:spawned, phase}}, {:line, Map.fetch!(@lines, key)}}]

  # The Purifier appears in its chamber, neutral and out of reach, and the avatar beams at it.
  # The Purifier appears in its chamber, neutral and out of reach, under the avatar's beam (its stretch out of the
  # chamber plays with the beam on it, a client test).
  defp step(phase, :appear, _ctx) do
    {x, _y, z} = chamber = Map.fetch!(@chambers, phase)
    {mx, _my, mz} = @middle
    creature = if phase == :mark_1, do: @mark_1, else: @mark_2

    [
      {:spawn, creature, chamber,
       %{tag: phase, level: @level, faction: @neutral, yaw: :math.atan2(-(mx - x), -(mz - z))}},
      {:cast, @avatar, @beam, {:alive, {:spawned, phase}}, [hold_facing: true]},
      {:set_flags, {:spawned, phase}, %{invulnerable: true, untargetable: true, passive: true}}
    ]
  end

  defp step(phase, :walk, ctx) do
    walk_ms = trunc(Context.distance(Map.fetch!(@chambers, phase), @middle) / @walk_speed * 1000)
    %{run: run} = Context.state(ctx)

    [
      {:move_to, {:alive, {:spawned, phase}}, @middle, @walk_speed},
      {:timer, {:arrive, phase}, scaled(walk_ms), run}
    ]
  end

  # The event's first step with Mark I (it starts the event, or finds it running) and the avatar; Mark II's with its
  # Listen step.
  defp event_start(:mark_1),
    do: [
      {:despawn, @avatar},
      {:spawn, @avatar_id, @avatar_at,
       %{tag: :avatar, faction: @neutral, yaw: -:math.pi() / 2, keep_height: true, level: @level}},
      {:public_event, :start, @event},
      {:public_event, :activate, @event, 4681}
    ]

  defp event_start(:mark_2), do: [{:public_event, :activate, @event, 4682}]

  defp start(phase, ctx, more \\ %{}) do
    run = System.unique_integer([:positive])

    timers =
      for {at, step} <- Map.fetch!(@timeline, phase),
          do: {:timer, {:step, phase, step}, scaled(at), run}

    state = ctx |> rested() |> Map.merge(more) |> Map.merge(%{phase: phase, run: run})
    {event_start(phase) ++ timers, state}
  end

  # Tests run the timeline faster (`config :bezgelor_world, exo_lab_14_time_scale: 0.1`).
  defp scaled(ms),
    do: max(1, round(ms * Application.get_env(:bezgelor_world, :exo_lab_14_time_scale, 1.0)))
end
