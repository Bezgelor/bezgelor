defmodule BezgelorWorld.Scripts.HycrestInsurrection do
  @moduledoc """
  The Hycrest Insurrection (world 1149, an Exile adventure at level 15): a choose-your-own-story run of five stages
  played as public events. Runs once per instance. Research and the label of every value:
  `docs/research/2026-10-13-hycrest-insurrection.md`, `docs/dungeons/hycrest-insurrection.md`, the instance data
  `hycrest-insurrection.json` (`routes`) and `public_event_dungeons.json` (events 418-434 and 445).

  ## The run

    1. **Intro** (event 418): the group arrives in the hold of the drop ship (Creature2 17722, a Platform unit parked
       100 m above the barn, `Zone.Platforms`), talks to Vice-Marshal Dawson on board and hears his briefing (20 s),
       then jumps out and lands at the abandoned barn (the ship forgives the fall, `Zone.FallDamage`) to meet Vesna
       Taranoft. The group may vote to bypass it (vote 54, "Skip Ahead" / "Stay Put").
    2. **Main event 419** (type 8) starts and holds the votes; its medal carriers decide the medal.
    3. **Stage 1** is voted (vote 45: The Farmer's Daughter, The Science of Revenge, Leveling the Field), **stage 2**
       is voted (vote 46: The Great Escape, The Keymaster, Jailbreak), **stage 3** follows from the two choices (Breach
       of Protocol, The Thresher Initiative or Midnight Counterstrike), **stage 4** is voted from the stage 3 you got
       (vote 47, 48 or 49: Clearance, Raid Warning, The Underground) and **stage 5**, the finale, follows from stage 4
       (Raid Warning: Priority Target; The Underground: Coup de Grace; Clearance: All Aboard).
    4. After each stage the group **regroups** (event 445) at a rally point; the stage's reward is the event's.
    5. The finale's end completes the adventure (`instance.completed`, the achievements, the group finder's match, an exit
       portal where the finale ended).

  Between the stages Vesna, Ayita and Lysion stand at the rally point and talk (`...Council`).

  ## What this module does

  The branch table, the votes, the regroups, the medal clocks (a carrier objective of event 419 per medal that is
  failed when the time or a wipe takes it), deaths, the retry of a stage whose event failed, and the **stage triggers**
  of `Scripts.HycrestInsurrection.Stage` (spawns, objectives, timers, walkers, hazards: everything a sub-event does
  that the event engine does not do by itself from its objective rows). The bosses and mechanics with their own
  creature scripts are `...Mine`, `...Sigil`, `...Crowd`, `...SuppressionBot` and the data-driven `Script.Encounter`.

  Logging `[Adventure]`; events `encounter.mechanic` (`stage <id> started / done / failed`, `vote <id>`, `regroup`),
  `instance.completed`.
  """
  use BezgelorWorld.Script, map: 1149

  require Logger

  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.HycrestInsurrection.{Council, Stage}

  @world 1149
  @intro 418
  @main 419
  @regroup 445
  @bypass_vote 54
  @level 15
  @max_depth 6
  @retry_ms 8_000
  @hazard_caster 56_572
  @hazard_faction 691
  # The start in the drop ship's hold (WorldLocation2 13390) and how a player who fell through it on arrival is put back
  # (the client may not have loaded the ship when it places the player: on a first visit the player falls).
  @hold 13_390
  @hold_y -825.94
  @fell_m 15.0
  # How far above or below the hold an arriving player still counts as arriving in it.
  @hold_reach_y 10.0
  # The middle of the drop ship's loop over the barn (the nodes of Spline2 4643 are up to 66 m from it) and how far from
  # it a player still counts as arriving in the ship (the hold's start is 10 m from the ship's own place).
  @loop_centre {-2512.0, -1203.0}
  @loop_reach 90.0
  @aboard_check_ms 2_000
  @aboard_checks 10
  # Once the ship's door is open a player may jump: one who arrives then is looked after for these last checks only (6 s),
  # so that its jump is not taken for a fall.
  @door {418, "door"}
  @aboard_checks_open 3
  # How often one player is put back into the hold: a client that never loads the ship must land in the end, or the
  # intro, which waits for everybody at the barn, would never be over.
  @put_backs 5
  # The drop ship (a parked platform that sets off in the intro: a player put back into its hold is put on it, wherever it is).
  @drop_ship 17_722
  @set_down_ms 300
  # Where a group that skips the intro (vote 54) is put, facing (a client test against retail), and the green of the
  # Caretaker's welcome (Transimulator Synchronization) it no longer has.
  @skip_to {-2521.49, -929.28, -1225.30}
  @skip_yaw 166.92 * :math.pi() / 180
  @synchronized 57_750
  # The drop ship's rocket pack (its leave spell): a group put down by skipping has no fall to slow.
  @rocket_pack 47_734
  # The intro's briefing objectives, done for a group that skips: it goes on to "Meet with Vesna Taranoft" (189), which
  # waits for every member at the barn as it does for a group that jumped.
  @skipped_objectives [2113, 2155]
  @set_down_hold_ms 2_000

  @doc "The main event."
  def public_event, do: @main

  @doc "The branch data of the instance (`routes.branches`)."
  def branches, do: Stage.routes()["branches"] || %{}

  # -- the branches (pure) -----------------------------------------------------------------------------------------

  @doc "The options of a vote, as sub-event ids, in the client's option order."
  def vote_options(vote_id), do: Stage.routes()["votes"][to_string(vote_id)]["options"]

  @doc """
  The stage 3 event for the stage 1 and stage 2 events. The pairs the guides document map to one event
  (`branches.third.table`); the others are drawn from the three (`Application` env `:hycrest_third` fixes it).
  """
  def third(first, second) do
    third = branches()["third"]

    case Application.get_env(:bezgelor_world, :hycrest_third) do
      id when is_integer(id) -> id
      _ -> third["table"]["#{first},#{second}"] || Enum.random(third["pool"])
    end
  end

  @doc "The vote that follows stage 3 event `third` (fourth stage), and the finale for each stage 4 event."
  def fourth_vote(third), do: branches()["fourth"][to_string(third)]
  def finale(fourth), do: branches()["finale"][to_string(fourth)]

  @doc "The regroup objective after a stage."
  def rally(event), do: get_in(Stage.routes(), ["stages", to_string(event), "rally"])

  # -- load ----------------------------------------------------------------------------------------------------------

  @impl true
  def on_load(ctx) do
    instance = Context.instance(ctx)
    difficulty = (instance && instance[:difficulty]) || 0

    state = %{
      difficulty: difficulty,
      started_at: now(ctx),
      main_at: nil,
      live: MapSet.new([@intro]),
      event: nil,
      rally: nil,
      stage_no: 0,
      path: [],
      choices: %{},
      fired: MapSet.new(),
      counters: %{},
      windows: %{},
      carrying: MapSet.new(),
      carry_auras: %{},
      walkers: %{},
      leaving: MapSet.new(),
      scans: %{},
      hazards: MapSet.new(),
      deaths: 0,
      wipes: 0,
      lost: MapSet.new(),
      retries: 0,
      bypass_asked: false,
      skipped: false,
      watched: MapSet.new(),
      put_back: %{},
      scene_auras: MapSet.new(),
      hidden: %{},
      unseen: false,
      complete: false
    }

    Logger.info("[Adventure] Hycrest Insurrection started (#{inspect(instance && instance.owner)})", zone_id: @world)
    {actions, state} = start_event(state, @intro, ctx)
    {actions, state}
  end

  # The first player to arrive is asked whether to skip the intro (a vote needs members).
  @impl true
  # During the intro each arriving player is watched for a while: one who fell through the drop ship is put back in its hold.
  def on_add_to_map(%{type: :player} = player, ctx) do
    s = state(ctx)
    # (once per arrival: a player who leaves, or whose client loads the world again, is forgotten, `on_remove_from_map/2`)
    # (only a player who arrives in the hold, the instance's start: not one put elsewhere in the instance, a GM's
    # teleport to a stage)
    in_hold? =
      case Map.get(player, :position) do
        {_, y, _} -> abs(y - @hold_y) < @hold_reach_y
        _ -> true
      end

    watch? = @intro in s.live and in_hold? and not s.skipped and not MapSet.member?(s.watched, player.guid)
    # (and held in the server's hands in the hold, wherever the ship is, for a few seconds from a moment after it arrives:
    # the client places the player before it has loaded the ship, and the player fell through it, also after a loading
    # screen; a unit the server moves does not fall)
    aboard =
      if watch?,
        do: [{:timer, {:aboard, player.guid, first_check(s)}, @aboard_check_ms}, {:timer, {:set_down, player.guid}, @set_down_ms}],
        else: []

    s = if watch?, do: %{s | watched: MapSet.put(s.watched, player.guid)}, else: s
    # (a player added again - the teleport back into the hold is a world change - comes without its auras: the scene's
    # auras on "players" that are still on are put back on it, while the intro runs)
    scene = if @intro in s.live, do: Map.get(s, :scene_auras, MapSet.new()), else: []
    aboard = aboard ++ for spell <- scene, do: {:apply_aura, player.guid, spell}
    # (a player who comes after the group skipped the intro enters in the drop ship, whose scene is over: a moment after
    # it arrived, it is put down by the barn too, where the intro waits for it at Vesna. So is one who comes, or comes
    # back, after the intro: nothing holds it in the flying ship any more, and it could fall 100 m. Each time: the barn
    # is not in the hold, so being put down there does not count as another arrival. The ship flies on while a client
    # loads, so any place on its way counts, but not Jailbreak's blimp, which hangs as high up)
    late? = in_hold? and on_the_loop?(player) and (s.skipped or @intro not in s.live)
    aboard = if late?, do: aboard ++ [{:timer, {:skip_down, player.guid}, @set_down_ms}], else: aboard

    if s.bypass_asked or @intro not in s.live do
      {aboard, s}
    else
      # (the first arrival also starts the intro: the Caretaker's welcome, the ship's flight, then Dawson; "signal:arrived")
      {talk, s} = fire(%{s | bypass_asked: true}, @intro, ["signal:arrived"], ctx, nil) |> normalize(s)
      {[{:public_event, :vote, @intro, {@bypass_vote, 1}}] ++ aboard ++ talk, s}
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  # A player who is gone is forgotten: it has the same unit id when it comes back (a relog, or out of the instance and in
  # again), and is then held in the ship as at its first arrival. The ship has flown on by then, and nothing else would
  # keep the player in the air.
  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    s = state(ctx)

    if MapSet.member?(s.watched, guid) do
      checks = for n <- 1..@aboard_checks, do: {:cancel_timer, {:aboard, guid, n}}
      {[{:cancel_timer, {:set_down, guid}} | checks], %{s | watched: MapSet.delete(s.watched, guid)}}
    else
      :ok
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  defp first_check(s), do: if(MapSet.member?(s.fired, @door), do: @aboard_checks - @aboard_checks_open + 1, else: 1)

  # Is the player over the drop ship's loop (Spline2 4643)?
  defp on_the_loop?(player) do
    {cx, cz} = @loop_centre

    case Map.get(player, :position) do
      {x, _, z} -> :math.sqrt((x - cx) ** 2 + (z - cz) ** 2) < @loop_reach
      _ -> false
    end
  end

  # -- the event engine's reports ------------------------------------------------------------------------------------

  @impl true
  def on_public_event_objective(event, objective, status, count, ctx) do
    s = state(ctx)

    if MapSet.member?(s.live, event) do
      conds =
        case status do
          :active when count == 0 -> ["active:#{objective}"]
          :active -> ["count:#{objective}:#{count}"]
          :succeeded -> ["done:#{objective}"]
          :failed -> ["failed:#{objective}"]
          :retry -> ["retry:#{objective}"]
          _ -> []
        end

      fire(s, event, conds, ctx, nil)
    else
      :ok
    end
  end

  @impl true
  def on_public_event_vote(@intro, @bypass_vote, winner, ctx) do
    s = state(ctx)
    Logger.info("[Adventure] Hycrest Insurrection: the group #{if winner == 0, do: "skips", else: "plays"} the intro", zone_id: @world)
    mechanic("vote 54", if(winner == 0, do: "skip", else: "play"))
    # (skipping: the group is taken off the drop ship down by the barn, is no longer green, and the intro goes on to
    # meeting Vesna there, which completes it once everyone has come; the ship's scene stops)
    if winner == 0 and @intro in s.live,
      do:
        {for(o <- @skipped_objectives, do: {:public_event, :advance, @intro, o, 1}) ++
           [
             {:push, :players, @skip_to, [loading_screen: true, yaw: @skip_yaw, off_platform: true]},
             {:remove_aura, :players, @synchronized},
             {:remove_aura, :players, @rocket_pack},
             {:despawn, {:spawned, Stage.tag("i_caretaker")}}
           ], %{s | skipped: true, scene_auras: MapSet.new()}},
      else: :ok
  end

  def on_public_event_vote(@main, vote_id, winner, ctx) do
    s = state(ctx)
    options = vote_options(vote_id)
    event = Enum.at(options, winner) || hd(options)
    Logger.info("[Adventure] Hycrest Insurrection: vote #{vote_id} chose option #{winner}, stage #{event}", zone_id: @world)
    mechanic("vote #{vote_id}", "option #{winner}")
    s = %{s | choices: Map.put(s.choices, vote_id, event)}
    {a1, s} = carrier_progress(s)
    {a2, s} = start_stage(s, event, ctx)
    # (a little later: a stage that starts with the speaker has just spawned them)
    {a1 ++ Council.hush(vote_id) ++ a2 ++ later(Council.sent(event), 1_500), s}
  end

  def on_public_event_vote(_event, _vote, _winner, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@intro, result, ctx) do
    s = state(ctx)
    s = %{s | live: MapSet.delete(s.live, @intro)}

    if result == :success and not s.complete and s.main_at == nil do
      begin_main(s, ctx)
    else
      {[], s}
    end
  end

  def on_public_event_finish(@regroup, result, ctx) do
    s = state(ctx)
    s = %{s | live: MapSet.delete(s.live, @regroup)}

    if result == :success and s.event != nil and not s.complete do
      next_stage(s, ctx)
    else
      {[], s}
    end
  end

  def on_public_event_finish(@main, result, ctx), do: finished_main(result, ctx)

  def on_public_event_finish(event, result, ctx) do
    s = state(ctx)

    if event == s.event and MapSet.member?(s.live, event) do
      stage_finished(s, event, result, ctx)
    else
      :ok
    end
  end

  # -- the run ------------------------------------------------------------------------------------------------------------

  defp begin_main(s, ctx) do
    Logger.info("[Adventure] Hycrest Insurrection: the intro is over, the adventure begins", zone_id: @world)
    rally = Stage.routes()["council"]["first_rally"]
    s = %{s | main_at: now(ctx), live: MapSet.put(s.live, @main), rally: rally}
    medals = Stage.routes()["medals"]

    actions =
      [{:public_event, :start, @main}] ++
        [
          {:timer, :silver_clock, medals["silver_ms"]},
          {:timer, :gold_clock, medals["gold_ms"]},
          {:timer, {:first_vote}, 4_000}
        ] ++ [{:despawn, {:spawned, Stage.tag("i_vesna")}}] ++ Council.gather(rally, s.path)

    {actions, s}
  end

  @impl true
  def on_timer({:first_vote}, _data, ctx), do: ask(state(ctx), 1, ctx)
  def on_timer({:ask, n}, _data, ctx), do: ask(state(ctx), n, ctx)
  def on_timer({:retry, event}, _data, ctx), do: retry(state(ctx), event, ctx)
  def on_timer(:silver_clock, _data, ctx), do: lose(state(ctx), :silver_obj, "the 30 minutes are over")
  def on_timer(:gold_clock, _data, ctx), do: lose(state(ctx), :gold_obj, "the 25 minutes are over")
  def on_timer({:stage, event, name}, _data, ctx), do: from_timer(state(ctx), event, name, ctx)
  def on_timer({:walk, id}, _data, ctx), do: walk_step(state(ctx), id, ctx)
  def on_timer({:in_file, id, leg, move}, _data, ctx), do: in_file(state(ctx), id, leg, move)
  def on_timer({:reach, event}, _data, ctx), do: reached(state(ctx), event, ctx)
  def on_timer({:returned, event, creature_id, position}, _data, ctx), do: returned(state(ctx), event, creature_id, position, ctx)
  def on_timer({:hazard, event, id}, _data, ctx), do: hazard_fall(state(ctx), event, id, ctx)
  def on_timer({:council, vote, i}, _data, ctx), do: Council.speak(Council.line(vote, i), ctx)
  def on_timer({:council_leaves}, _data, _ctx), do: Council.dismiss()
  def on_timer({:line, line}, _data, ctx), do: Council.speak(line, ctx)
  def on_timer({:line, event, line}, _data, ctx), do: if(MapSet.member?(state(ctx).live, event), do: Council.speak(line, ctx), else: :ok)
  def on_timer({:gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer({:aboard, guid, n}, _data, ctx), do: aboard(state(ctx), guid, n, ctx)

  def on_timer({:set_down, guid}, _data, ctx) do
    s = state(ctx)

    if @intro in s.live and not s.skipped and Context.player(ctx, guid),
      do: [{:push, guid, {:on_platform, {:creature_id, @drop_ship}, @hold, @set_down_hold_ms}, [flight: %{ms: @set_down_hold_ms, height: 0.0, hold: true}]}],
      else: :ok
  end

  def on_timer({:skip_down, guid}, _data, ctx) do
    if Context.player(ctx, guid),
      do: [{:push, guid, @skip_to, [loading_screen: true, yaw: @skip_yaw, off_platform: true]}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Stage 1 and 2 are voted; stage 3 follows; stage 4 is voted; stage 5 follows.
  defp ask(s, 1, _ctx), do: {open_vote(45), %{s | stage_no: 0}}
  defp ask(s, 2, _ctx), do: {open_vote(46), s}

  defp ask(s, 3, ctx) do
    event = third(s.choices[45], s.choices[46])
    Logger.info("[Adventure] Hycrest Insurrection: stage 3 is #{event} (after #{s.choices[45]} and #{s.choices[46]})", zone_id: @world)
    start_stage(s, event, ctx)
  end

  defp ask(s, 4, _ctx) do
    {open_vote(fourth_vote(s.path |> hd())), s}
  end

  defp ask(s, 5, ctx) do
    start_stage(s, finale(s.path |> hd()), ctx)
  end

  # The vote, and the council's talk while it is open.
  defp open_vote(vote), do: [{:public_event, :vote, @main, {vote, 0}}] ++ Council.talk(vote)

  # A line of the council after `ms` (it may outlive its stage), or nothing.
  defp later(nil, _ms), do: []
  defp later(line, ms), do: [{:timer, {:line, line}, ms}]

  # The medal carriers of event 419 that are earned by finishing: one stage done is one of the three "stage" objectives.
  defp carrier_progress(s), do: {[], s}

  # A player who arrived in the hold and is now far below it, while the intro runs, fell through the ship (it was not
  # loaded yet): back into the hold, `@put_backs` times at most. The checks stop after `@aboard_checks`; the earliest jump
  # the intro asks for comes after Dawson's 20 s briefing.
  defp aboard(s, guid, n, ctx) do
    next = if n < @aboard_checks, do: [{:timer, {:aboard, guid, n + 1}, @aboard_check_ms}], else: []

    intro? = MapSet.member?(s.live, @intro) and not s.skipped
    put_back = Map.get(s, :put_back, %{})
    times = Map.get(put_back, guid, 0)

    case Context.player(ctx, guid) do
      _ when not intro? ->
        :ok

      %{position: {_, y, _}, alive?: true} when y < @hold_y - @fell_m and times < @put_backs ->
        Logger.info("[Adventure] Hycrest Insurrection: player #{guid} fell through the drop ship, back into the hold",
          zone_id: @world
        )

        mechanic("intro", "back into the hold")
        # (onto the ship wherever it has flown: the hold's place on its deck)
        {[{:teleport, guid, {:on_platform, {:creature_id, @drop_ship}, @hold}}] ++ next,
         Map.put(s, :put_back, Map.put(put_back, guid, times + 1))}

      %{} when next != [] ->
        next

      _ ->
        :ok
    end
  end

  defp start_stage(s, event, ctx) do
    stage_no = s.stage_no + 1
    Logger.info("[Adventure] Hycrest Insurrection: stage #{stage_no} is #{Stage.stage(event)["name"]} (#{event})", zone_id: @world)
    mechanic("stage #{event}", "started")

    s = %{s | event: event, stage_no: stage_no, live: MapSet.put(s.live, event)}
    {actions, s} = start_event(s, event, ctx)

    Bezgelor.Events.emit(:expedition_phase, %{event_id: event, phase: stage_no, world_id: @world, instance_id: instance_id(ctx)})
    {Council.make_way(event, s.rally) ++ actions ++ [{:timer, {:council_leaves}, Council.leave_ms()}], s}
  end

  defp instance_id(ctx), do: elem(Context.zone(ctx), 1)

  # `{:public_event, :start}` and the event's start triggers.
  defp start_event(s, event, ctx) do
    {actions, s} = fire(s, event, ["start"], ctx, nil) |> normalize(s)
    {[{:public_event, :start, event}] ++ reach_timer(event) ++ actions, s}
  end

  defp normalize({actions, s}, _old), do: {actions, s}
  defp normalize(actions, s) when is_list(actions), do: {actions, s}
  defp normalize(_other, s), do: {[], s}

  defp stage_finished(s, event, :success, ctx) do
    Logger.info("[Adventure] Hycrest Insurrection: #{Stage.stage(event)["name"]} (#{event}) done after #{div(now(ctx) - (s.main_at || s.started_at), 1000)} s", zone_id: @world)
    mechanic("stage #{event}", "done")
    s = %{s | live: MapSet.delete(s.live, event), path: [event | s.path]}
    cleanup = cleanup(event, s, Stage.staying_groups(event))

    if s.stage_no >= 5 do
      {more, s} = finish(s, ctx)
      {cleanup ++ more, s}
    else
      {a, s} = regroup(s, event)
      {cleanup ++ a ++ later(Council.done(event), 1_500), s}
    end
  end

  defp stage_finished(s, event, _failure, _ctx) do
    Logger.warning("[Adventure] Hycrest Insurrection: #{Stage.stage(event)["name"]} (#{event}) failed; it starts again in #{div(@retry_ms, 1000)} s", zone_id: @world)
    mechanic("stage #{event}", "failed")
    s = %{s | live: MapSet.delete(s.live, event), retries: s.retries + 1}
    {cleanup(event, s) ++ [{:timer, {:retry, event}, @retry_ms}], reset_stage(s, event)}
  end

  # A stage that failed (the explosives were not planted in time) starts again from its beginning.
  defp retry(s, event, ctx) do
    if s.event == event and not s.complete do
      Logger.info("[Adventure] Hycrest Insurrection: #{Stage.stage(event)["name"]} (#{event}) again", zone_id: @world)
      s = %{s | live: MapSet.put(s.live, event)}
      start_event(s, event, ctx)
    else
      {[], s}
    end
  end

  defp reset_stage(s, event) do
    keep = fn {{ev, _}, _} -> ev != event end
    fired = s.fired |> Enum.reject(fn {ev, _} -> ev == event end) |> MapSet.new()
    leaving = s.leaving |> Enum.reject(fn {ev, _} -> ev == event end) |> MapSet.new()
    %{s | fired: fired, leaving: leaving, counters: s.counters |> Enum.filter(keep) |> Map.new(), windows: s.windows |> Enum.filter(keep) |> Map.new()}
  end

  # Everything a finished (or failed) stage spawned goes, but for the groups `kept` and those on their way out
  # (`leave`), the hazards stop.
  defp cleanup(event, s, kept \\ []) do
    despawns = for g <- Stage.groups(event), g not in kept, not MapSet.member?(s.leaving, {event, g}), do: {:despawn, {:spawned, Stage.tag(g)}}
    cancels = for {ev, id} <- s.hazards, ev == event, do: {:cancel_timer, {:hazard, ev, id}}
    walkers = for {id, w} <- s.walkers, w.event == event, do: {:cancel_timer, {:walk, id}}
    despawns ++ cancels ++ walkers
  end

  # The group regroups at the stage's rally point (event 445) before the next stage.
  defp regroup(s, event) do
    rally = rally(event)
    mechanic("regroup", "stage #{event}")
    s = %{s | live: MapSet.put(s.live, @regroup), rally: rally}
    council = [{:cancel_timer, {:council_leaves}}] ++ Council.gather(rally, s.path)
    {[{:public_event, :start, @regroup}, {:public_event, :activate, @regroup, rally}] ++ council, s}
  end

  defp next_stage(s, _ctx) do
    case s.stage_no do
      1 -> {[{:timer, {:ask, 2}, 3_000}], s}
      2 -> {[{:timer, {:ask, 3}, 3_000}], s}
      3 -> {[{:timer, {:ask, 4}, 3_000}], s}
      4 -> {[{:timer, {:ask, 5}, 3_000}], s}
      _ -> {[], s}
    end
  end

  # -- the end ------------------------------------------------------------------------------------------------------------

  defp finish(s, ctx) do
    elapsed = now(ctx) - (s.main_at || s.started_at)
    Logger.info("[Adventure] Hycrest Insurrection cleared in #{div(elapsed, 1000)} s (#{s.deaths} deaths, #{s.wipes} wipes)", zone_id: @world)
    routes = Stage.routes()
    exit = routes["exit"]
    {x, y, z} = Stage.position(exit["by_finale"][to_string(hd(s.path))])

    actions = [
      {:public_event, :advance, @main, routes["medals"]["main_obj"], 1},
      {:public_event, :complete, @main, :success},
      {:spawn, exit["creature_id"], {x, y, z}, tag: :exit, entity_type: exit["entity_type"], display_info: exit["display_info"], faction: 219},
      {:cancel_timers}
    ]

    {actions, %{s | complete: true}}
  end

  defp finished_main(result, ctx) do
    s = state(ctx)
    {world, _} = Context.zone(ctx)
    event = BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@main]
    points = if event, do: PublicEvent.medal_points(event), else: 0
    medal = if event && result == :success, do: PublicEvent.medal_tier(event, 0), else: 0
    elapsed_s = div(now(ctx) - (s.main_at || s.started_at), 1000)

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: world,
        difficulty: 0,
        duration_s: elapsed_s,
        medal: medal,
        medal_points: points,
        deaths: s.deaths,
        challenges: 0,
        outcome: to_string(result)
      })
    end

    Logger.info("[Adventure] Hycrest Insurrection finished: #{result}, medal #{medal} (#{points} points) in #{elapsed_s} s, #{s.deaths} deaths", zone_id: world)
    awards = if result == :success, do: for(id <- achievements(s, medal, elapsed_s), do: {:award, :players, id}), else: []
    match = {:match, :finish, if(result == :success, do: :success, else: :failure)}

    closing =
      if result == :success,
        do: Council.dismiss() ++ Council.ending(List.first(s.path)) ++ Enum.flat_map(Council.closing(s.path, medal), &later(&1, &1["ms"])),
        else: []

    {awards ++ [match, {:cancel_timers}] ++ closing, %{s | complete: true}}
  end

  @doc """
  The achievements of a finished run: the medal and those below it, the finale played, under 25 minutes, no deaths, both.
  `run` has `path` (the stages done, the last first) and `deaths`.
  """
  def achievements(run, medal, elapsed_s) do
    a = Stage.routes()["achievements"]
    medals = for tier <- 1..3, tier <= medal, do: a["medals"][to_string(tier)]
    finale = a["finales"][to_string(List.first(run.path))]
    fast? = elapsed_s * 1000 < Stage.routes()["medals"]["gold_ms"]
    deathless? = run.deaths == 0

    medals ++
      List.wrap(finale) ++
      if(fast?, do: [a["speedster"]], else: []) ++
      if(deathless?, do: [a["survivalist"]], else: []) ++
      if(fast? and deathless?, do: [a["master"]], else: [])
  end

  # -- medals -----------------------------------------------------------------------------------------------------------

  defp lose(s, which, why) do
    obj = Stage.routes()["medals"][to_string(which)]

    if s.complete or MapSet.member?(s.lost, obj) do
      :ok
    else
      Logger.info("[Adventure] Hycrest Insurrection: medal objective #{obj} lost: #{why}", zone_id: @world)
      {[{:public_event, :fail, @main, obj}], %{s | lost: MapSet.put(s.lost, obj)}}
    end
  end

  @impl true
  def on_unit_death(%{type: :player, guid: guid}, _killer, ctx) do
    s = %{state(ctx) | deaths: state(ctx).deaths + 1}
    others = Enum.filter(Context.players(ctx), &(&1.guid != guid and &1.alive?))
    wipe? = others == []
    s = if wipe?, do: %{s | wipes: s.wipes + 1}, else: s

    {a1, s} = (lose(s, :deathless_obj, "a player died") |> normalize(s))
    {a2, s} = if wipe?, do: lose(s, :gold_obj, "the group wiped") |> normalize(s), else: {[], s}
    if wipe?, do: Logger.warning("[Adventure] Hycrest Insurrection: the group wiped (#{s.wipes})", zone_id: @world)
    {a1 ++ a2, s}
  end

  def on_unit_death(%{type: :creature, creature_id: cid, guid: guid}, _killer, ctx) do
    s = state(ctx)

    Enum.reduce(MapSet.to_list(s.live), {[], s}, fn event, {acc, s} ->
      kills = if cid in Stage.kill_ids(event), do: ["killed:#{cid}"], else: []
      groups = Stage.groups(event)
      fell = for g <- groups, guid in Context.spawned(ctx, Stage.tag(g)), do: "fell:#{g}"
      cleared = for g <- groups, cleared?(ctx, g, guid), do: "cleared:#{g}"
      {more, s} = fire(s, event, kills ++ fell ++ cleared, ctx, nil) |> normalize(s)
      {acc ++ more, s}
    end)
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # The group is down when the dying creature was in it and no other is alive.
  defp cleared?(ctx, group, dying) do
    guids = Context.spawned(ctx, Stage.tag(group))

    dying in guids and
      Enum.all?(guids, fn g ->
        g == dying or
          case Context.creature(ctx, g) do
            %{alive?: true} -> false
            _ -> true
          end
      end)
  end

  # -- activations --------------------------------------------------------------------------------------------------------

  @impl true
  def on_activate(player, %{creature_id: cid} = unit, _kind, ctx) when is_integer(cid) do
    s = state(ctx)
    live = for event <- s.live, t <- Stage.matching(event, "activated:#{cid}"), do: {event, t}
    # (a way out outlives its stage: `after_stage`)
    after_stage = for event <- s.path, event not in s.live, t <- Stage.matching(event, "activated:#{cid}"), t["after_stage"] == true, do: {event, t}

    Enum.reduce(live ++ after_stage, {[], s}, fn {event, t}, {acc, s} ->
      {more, s} = activation(t, {[], s}, event, player, unit, ctx)
      {acc ++ more, s}
    end)
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp activation(t, {acc, s}, event, player, unit, ctx) do
    key = {event, t["id"]}
    guid = player.guid

    cond do
      t["repeat"] != true and MapSet.member?(s.fired, key) ->
        {acc, s}

      t["after"] != nil and Enum.any?(Context.spawned(ctx, Stage.tag(t["after"])), &match?(%{alive?: true}, Context.creature(ctx, &1))) ->
        {acc, s}

      t["needs"] == "carrying" and not carrying?(s, guid, ctx) ->
        {acc, s}

      t["needs"] == "not_carrying" and carrying?(s, guid, ctx) ->
        {acc, s}

      true ->
        {ready?, s} = window(t, s, key, unit, ctx)

        if ready? do
          s =
            case {t["sets"], t["clears"]} do
              {"carrying", _} ->
                %{
                  s
                  | carrying: MapSet.put(s.carrying, guid),
                    carry_auras: put_carry_aura(s.carry_auras, guid, t, ctx)
                }

              {_, "carrying"} ->
                %{
                  s
                  | carrying: MapSet.delete(s.carrying, guid),
                    carry_auras: Map.delete(s.carry_auras, guid)
                }

              _ ->
                s
            end

          unit_actions = if t["despawn"], do: [{:despawn, unit.guid}] ++ return_timer(t, event, unit), else: []
          {more, s} = run_trigger(t, s, event, ctx, guid)
          {acc ++ unit_actions ++ more, s}
        else
          {acc, s}
        end
    end
  end

  # `reach`: units the client offers no press for (no activate spell, no `prerequisiteIdAnimState`: the Rebel Farmers
  # of "Leveling the Field", the fathers, the Fleeing Farmers, the citizens) never send an activation, so a live
  # player who has come within that many metres of one counts as having used it. Looked at again and again rather
  # than on arrival, because what the trigger `needs` can come later (a part taken beside the farmer).
  @reach_ms 500

  defp reach_timer(event), do: if(Stage.reach_triggers(event) == [], do: [], else: [{:timer, {:reach, event}, @reach_ms}])

  defp reached(s, event, ctx) do
    if MapSet.member?(s.live, event) do
      # (the stage's own units only: the same citizens stand about the map in every stage)
      own = for group <- Stage.groups(event), guid <- Context.spawned(ctx, Stage.tag(group)), into: MapSet.new(), do: guid

      met =
        for {creature_id, t} <- Stage.reach_triggers(event),
            t["repeat"] == true or not MapSet.member?(s.fired, {event, t["id"]}),
            unit <- Context.creatures(ctx, creature_id),
            unit.guid in own,
            player <- Context.players_in_range(ctx, unit.position, t["reach"]),
            do: {t, unit, player}

      # (one use per unit and look: two players at a farmer who then leaves scan them once)
      met = Enum.uniq_by(met, fn {t, unit, player} -> if t["despawn"], do: unit.guid, else: {t["id"], unit.guid, player.guid} end)

      Enum.reduce(met, {reach_timer(event), s}, fn {t, unit, player}, {acc, s} ->
        {more, s} = activation(t, {[], s}, event, player, unit, ctx)
        {acc ++ more, s}
      end)
    else
      :ok
    end
  end

  # `returns_ms`: a unit that was taken is back at its place after a while. A stage that needs ten of
  # thirteen parts could otherwise never be finished once four were lost with the players who carried them.
  defp return_timer(%{"returns_ms" => ms}, event, %{creature_id: cid, position: {_, _, _} = position}),
    do: [{:timer, {:returned, event, cid, position}, ms}]

  defp return_timer(_t, _event, _unit), do: []

  defp returned(s, event, creature_id, position, ctx) do
    verb = MapSet.member?(s.live, event) && Stage.respawn(event, creature_id, position)
    if verb, do: verb(verb, s, event, ctx, nil, 0), else: :ok
  end

  # A player carries a part while the buff the pick-up gave them (the trigger's `aura` verb for the actor)
  # is on them. The buff is the carry as the client shows it (a unit's visibility reads it, Prerequisite
  # 22044) and the player can right-click it away: the part is dropped, and `carrying` alone would keep the
  # next part from being taken ("Leveling the Field", report 2101). A pick-up with no such buff is
  # carried until handed in. The buff lands a moment after the pick-up (the cast runs after the script),
  # so a pick-up younger than `@carry_aura_grace_ms` counts without it.
  @carry_aura_grace_ms 1_000

  defp carrying?(s, guid, ctx) do
    MapSet.member?(s.carrying, guid) and
      case Map.get(s.carry_auras, guid) do
        nil -> true
        {spell, at} -> now(ctx) - at < @carry_aura_grace_ms or Context.has_aura?(ctx, guid, spell)
      end
  end

  defp put_carry_aura(auras, guid, t, ctx) do
    spell =
      Enum.find_value(List.wrap(t["do"]), fn
        %{"aura" => "actor", "spell" => spell} -> spell
        _ -> nil
      end)

    if is_integer(spell), do: Map.put(auras, guid, {spell, now(ctx)}), else: Map.delete(auras, guid)
  end

  # `window`: need `n` different units within `ms` (the four balance stabilizers within eleven seconds).
  defp window(%{"window" => %{"need" => need, "ms" => ms}}, s, key, unit, ctx) do
    t = now(ctx)
    seen = [{t, unit.guid} | Map.get(s.windows, key, [])] |> Enum.filter(fn {at, _} -> t - at <= ms end) |> Enum.uniq_by(&elem(&1, 1))

    if length(seen) >= need do
      {true, %{s | windows: Map.delete(s.windows, key)}}
    else
      {false, %{s | windows: Map.put(s.windows, key, seen)}}
    end
  end

  defp window(_t, s, _key, _unit, _ctx), do: {true, s}

  # -- triggers -------------------------------------------------------------------------------------------------------------

  # The triggers of `event` that `conds` fire.
  defp fire(s, event, conds, ctx, actor, depth \\ 0) do
    if depth > @max_depth do
      {[], s}
    else
      Enum.reduce(conds, {[], s}, fn cond, {acc, s} ->
        {more, s} =
          Enum.reduce(Stage.matching(event, cond), {[], s}, fn t, {a, s} ->
            {b, s} = run_trigger(t, s, event, ctx, actor, depth)
            {a ++ b, s}
          end)

        {acc ++ more, s}
      end)
    end
  end

  defp run_trigger(t, s, event, ctx, actor, depth \\ 0) do
    key = {event, t["id"]}

    cond do
      t["repeat"] != true and MapSet.member?(s.fired, key) ->
        {[], s}

      is_integer(t["times"]) and Map.get(s.counters, key, 0) + 1 < t["times"] ->
        {[], %{s | counters: Map.update(s.counters, key, 1, &(&1 + 1))}}

      true ->
        s = %{s | fired: MapSet.put(s.fired, key), counters: Map.delete(s.counters, key)}
        run_verbs(t["do"] || [], s, event, ctx, actor, depth)
    end
  end

  defp run_verbs(verbs, s, event, ctx, actor, depth) do
    Enum.reduce(verbs, {[], s}, fn verb, {acc, s} ->
      {more, s} = verb(verb, s, event, ctx, actor, depth)
      {acc ++ more, s}
    end)
  end

  # -- the verbs --------------------------------------------------------------------------------------------------------------

  defp verb(%{"spawn" => _} = v, s, event, _ctx, _actor, _depth) do
    ids = Stage.ids(v)
    positions = Stage.positions(v)
    per = max(length(positions) |> div(length(ids)), 1)
    tag = v["group"] && Stage.tag(v["group"])

    spawns =
      positions
      |> Enum.with_index()
      |> Enum.map(fn {pos, i} ->
        id = Enum.at(ids, rem(div(i, per), length(ids)))
        opts = [level: v["level"] || @level] ++ turn(v) ++ if(tag, do: [tag: tag], else: []) ++ if(v["aggro"], do: [aggro: true], else: []) ++ if(v["faction"], do: [faction: v["faction"]], else: []) ++ if(is_integer(v["ride"]), do: [ride: v["ride"]], else: []) ++ sent_as(v)
        {:spawn, id, pos, Map.new(opts)}
      end)

    ref = tag && {:spawned, tag}

    flags =
      for {key, flag} <- [{"passive", :passive}, {"stationary", :stationary}, {"invulnerable", :invulnerable}], v[key], into: %{}, do: {flag, true}

    extra =
      if ref do
        (if flags == %{}, do: [], else: [{:set_flags, ref, flags}]) ++
          (if v["hp"], do: [{:set_max_health, ref, v["hp"]}], else: []) ++
          (if v["scale"], do: [{:set_damage_scale, ref, v["scale"] / 1}], else: []) ++
          (if v["no_attack"], do: [{:auto_attack, ref, false}], else: []) ++
          (if way = v["patrol"], do: [{:patrol, ref, Enum.map(way, &Stage.position/1), mode: :back_and_forth}], else: [])
      else
        []
      end

    {spawns ++ extra, log(s, event, "spawn #{inspect(ids)}")}
  end

  defp verb(%{"despawn" => group}, s, _event, _ctx, _actor, _depth), do: {[{:despawn, {:spawned, Stage.tag(group)}}], s}
  # (creatures another script spawned, such as the adds of a boss, are named by their Creature2 id)
  # They go a moment later, the end of the stage or not (its last captive still says her thanks).
  defp verb(%{"leave" => group, "ms" => ms}, s, event, _ctx, _actor, _depth) do
    {[{:timer, {:gone, Stage.tag(group)}, ms}], %{s | leaving: MapSet.put(s.leaving, {event, group})}}
  end

  defp verb(%{"despawn_creature" => cid}, s, _event, _ctx, _actor, _depth), do: {[{:despawn, {:creature_id, cid}}], s}
  defp verb(%{"kill_creature" => cid}, s, _event, _ctx, _actor, _depth), do: {[{:kill, {:creature_id, cid}}], s}
  defp verb(%{"kill" => group}, s, _event, _ctx, _actor, _depth), do: {[{:kill, {:spawned, Stage.tag(group)}}], s}

  defp verb(%{"flags" => group, "set" => flags}, s, _event, _ctx, _actor, _depth),
    do: {[{:set_flags, {:spawned, Stage.tag(group)}, Map.new(flags, fn {k, v} -> {String.to_atom(k), v} end)}], s}

  defp verb(%{"engage" => group}, s, _event, _ctx, _actor, _depth) do
    ref = {:spawned, Stage.tag(group)}
    {[{:set_flags, ref, %{passive: false, stationary: false, invulnerable: false}}, {:settle, ref}], s}
  end

  defp verb(%{"faction" => group, "to" => faction} = v, s, _event, _ctx, _actor, _depth) do
    ref = {:spawned, Stage.tag(group)}
    {[{:set_faction, ref, faction}] ++ if(v["aggro"], do: [{:evade, ref}], else: []), s}
  end

  defp verb(%{"advance" => objective} = v, s, event, _ctx, _actor, _depth),
    do: {[{:public_event, :advance, v["event"] || event, objective, v["n"] || 1}], s}

  defp verb(%{"activate" => objective} = v, s, event, _ctx, _actor, _depth),
    do: {[{:public_event, :activate, v["event"] || event, objective}], s}

  defp verb(%{"fail" => objective} = v, s, event, _ctx, _actor, _depth),
    do: {[{:public_event, :fail, v["event"] || event, objective}], s}

  defp verb(%{"finish" => result}, s, event, _ctx, _actor, _depth),
    do: {[{:public_event, :complete, event, if(result == "failure", do: :failure, else: :success)}], s}

  defp verb(%{"timer" => name, "ms" => ms}, s, event, _ctx, _actor, _depth), do: {[{:timer, {:stage, event, name}, ms}], s}
  defp verb(%{"cancel" => name}, s, event, _ctx, _actor, _depth), do: {[{:cancel_timer, {:stage, event, name}}], s}

  defp verb(%{"say" => text} = v, s, _event, _ctx, _actor, _depth),
    do: {[{:say, {:creature_id, v["by"]}, talk(text)}] ++ voice(text, v["by"]), s}
  defp verb(%{"yell" => text} = v, s, _event, _ctx, _actor, _depth), do: {[{:yell, {:creature_id, v["by"]}, talk(text)}], s}

  # A communicator line (talking head) of the client's texts to every player: `"by"` the creature whose portrait shows,
  # `"ms"` how long it stays.
  defp verb(%{"talking_head" => text_id, "by" => creature_id} = v, s, _event, _ctx, _actor, _depth) do
    opts = if is_integer(v["ms"]), do: %{duration_ms: v["ms"]}, else: %{}
    {[{:talking_head, :players, {:text, text_id, creature_id, opts}}], s}
  end

  defp verb(%{"line" => _, "ms" => ms, "after_stage" => true} = v, s, _event, _ctx, _actor, _depth), do: {[{:timer, {:line, v}, ms}], s}
  defp verb(%{"line" => _, "ms" => ms} = v, s, event, _ctx, _actor, _depth), do: {[{:timer, {:line, event, v}, ms}], s}
  defp verb(%{"line" => _} = v, s, _event, ctx, _actor, _depth), do: {Council.speak(v, ctx), s}

  # `in_turn`: which signal it is goes by how often that turn came before in the stage ("name_1", then "name_2").
  defp verb(%{"in_turn" => turn, "signal" => name}, s, event, ctx, actor, depth) do
    key = {event, "turn:" <> turn}
    n = Map.get(s.counters, key, 0) + 1
    fire(%{s | counters: Map.put(s.counters, key, n)}, event, ["signal:#{name}_#{n}"], ctx, actor, depth + 1)
  end

  defp verb(%{"signal" => [_ | _] = names}, s, event, ctx, actor, depth), do: verb(%{"signal" => Enum.random(names)}, s, event, ctx, actor, depth)
  defp verb(%{"signal" => name}, s, event, ctx, actor, depth), do: fire(s, event, ["signal:#{name}"], ctx, actor, depth + 1)

  defp verb(%{"cast" => group, "spell" => spell} = v, s, _event, _ctx, _actor, _depth) do
    ref = if group == "players", do: :players, else: {:spawned, Stage.tag(group)}
    target = case v["target"] do "self" -> :self; _ -> :target end
    {[{:cast, ref, spell, target}], s}
  end

  defp verb(%{"hurt" => "players", "amount" => amount}, s, _event, _ctx, _actor, _depth), do: {[{:hurt, :players, amount, nil}], s}

  defp verb(%{"push" => who, "wl" => wl} = v, s, _event, _ctx, actor, _depth) do
    {x, y, z} = Stage.position(%{"wl" => wl, "dx" => v["dx"] || 0, "dy" => v["dy"] || 0, "dz" => v["dz"] || 0})
    target = if who == "actor" and is_integer(actor), do: actor, else: :players
    {[{:push, target, {x, y, z}}], s}
  end

  defp verb(%{"aura" => who, "spell" => spell}, s, _event, _ctx, actor, _depth) do
    case {who, actor} do
      {"actor", guid} when is_integer(guid) -> {[{:apply_aura, guid, spell}], s}
      _ -> {[{:apply_aura, :players, spell}], Map.update(s, :scene_auras, MapSet.new([spell]), &MapSet.put(&1, spell))}
    end
  end

  defp verb(%{"dismount" => vehicle}, s, _event, ctx, _actor, _depth),
    do: {for(%{guid: guid} <- Context.players(ctx), Context.mounted(ctx, guid) == vehicle, do: {:dismount, guid}), s}

  defp verb(%{"unaura" => who, "spell" => spell}, s, _event, _ctx, actor, _depth) do
    case {who, actor} do
      {"actor", guid} when is_integer(guid) -> {[{:remove_aura, guid, spell}], s}
      _ -> {[{:remove_aura, :players, spell}], Map.update(s, :scene_auras, MapSet.new(), &MapSet.delete(&1, spell))}
    end
  end

  defp verb(%{"hazard" => id, "on" => true}, s, event, _ctx, _actor, _depth) do
    h = Stage.hazards(event)[id]
    s = %{s | hazards: MapSet.put(s.hazards, {event, id})}
    {[{:timer, {:hazard, event, id}, h["first_ms"] || h["every_ms"]}], log(s, event, "hazard #{id} on")}
  end

  defp verb(%{"hazard" => id, "on" => false}, s, event, _ctx, _actor, _depth),
    do: {[{:cancel_timer, {:hazard, event, id}}], %{s | hazards: MapSet.delete(s.hazards, {event, id})}}

  defp verb(%{"walk" => group, "path" => path} = v, s, event, ctx, _actor, _depth) do
    id = v["id"] || group
    walker = %{event: event, group: group, path: Enum.map(path, &Stage.stretch/1), speed: (v["speed"] || 4.0) / 1, wait: v["wait"], leg: 0}
    s = %{s | walkers: Map.put(s.walkers, id, walker)}
    walk_leg(s, id, ctx)
  end

  defp verb(%{"signal_creature" => cid, "name" => name}, s, _event, _ctx, _actor, _depth),
    do: {[{:signal, {:creature_id, cid}, name, %{}}], s}

  # A hit of a share of a creature's maximum health (the rebels' fire on Major Rhadman, an orbital strike).
  defp verb(%{"hurt_pct" => cid, "pct" => pct}, s, _event, ctx, _actor, _depth) do
    hits =
      for c <- Context.creatures(ctx, cid), c.alive?, is_integer(c.max_health), do: {:hurt, c.guid, max(trunc(c.max_health * pct / 100), 1), nil}

    {hits, s}
  end

  # A platform spawned with `rail` stops where it is.
  defp verb(%{"halt" => group}, s, _event, _ctx, _actor, _depth), do: {[{:halt_platform, {:spawned, Stage.tag(group)}}], s}
  defp verb(%{"visual" => group, "effect" => id}, s, _event, _ctx, _actor, _depth), do: {[{:visual_effect, {:spawned, Stage.tag(group)}, id}], s}

  defp verb(%{"stand_state" => cid, "state" => state}, s, _event, _ctx, _actor, _depth) when is_integer(cid),
    do: {[{:stand_state, {:creature_id, cid}, state}], s}

  defp verb(%{"launch" => cid}, s, _event, _ctx, _actor, _depth) when is_integer(cid),
    do: {[{:launch_platform, {:creature_id, cid}}], s}

  defp verb(%{"log" => text}, s, event, _ctx, _actor, _depth), do: {[{:log, :info, "[Adventure] #{event}: #{text}"}], s}

  defp verb(other, s, event, _ctx, _actor, _depth) do
    Logger.warning("[Adventure] Hycrest Insurrection: stage #{event} has a verb nothing runs: #{inspect(other)}", zone_id: @world)
    {[], s}
  end

  # A spawn's turn, in degrees in the data. `pitch` tips the unit: a door that leans with the wall it is set into.
  defp turn(v), do: for({key, opt} <- [{"yaw", :yaw}, {"pitch", :pitch}], do: {opt, (v[key] || 0) * :math.pi() / 180})

  # A unit that is not set down on the ground (`keep_height`), one of another entity type (11: a platform one can stand on)
  # and one that stands for a prop of the client's own map (`prop`).
  defp sent_as(v) do
    for({key, opt} <- [{"keep_height", :keep_height}, {"type", :entity_type}, {"prop", :active_prop_id}], v[key], do: {opt, v[key]}) ++ on_rails(v)
  end

  # A platform that runs a spline of the client's, and what stands on such a one (its positions are relative to it).
  defp on_rails(%{"rail" => spline}), do: [rail: spline]
  defp on_rails(%{"aboard" => group}), do: [aboard: {:spawned, Stage.tag(group)}]
  defp on_rails(_v), do: []

  defp log(s, event, what) do
    Logger.debug("[Adventure] #{event}: #{what}")
    s
  end

  # A timer a stage set.
  defp from_timer(s, event, name, ctx) do
    # (a skipped intro's scene on the ship stops: no more lines, no Dawson, no door)
    skipped? = event == @intro and s.skipped
    if MapSet.member?(s.live, event) and not skipped?, do: fire(s, event, ["timer:#{name}"], ctx, nil), else: :ok
  end

  # A signal from a boss or a creature script: fires `signal:` triggers of the live stages.
  @impl true
  def on_signal("crowd_hide", %{guid: guid, on: on, crowd: crowd}, ctx) do
    s = state(ctx)
    crowds = Map.get(s.hidden, guid, MapSet.new())
    crowds = if on, do: MapSet.put(crowds, crowd), else: MapSet.delete(crowds, crowd)
    s = %{s | hidden: if(MapSet.size(crowds) == 0, do: Map.delete(s.hidden, guid), else: Map.put(s.hidden, guid, crowds))}
    alive = for p <- Context.players(ctx), p.alive?, do: p.guid
    all_hidden? = alive != [] and Enum.all?(alive, &Map.has_key?(s.hidden, &1))

    if all_hidden? != s.unseen do
      Logger.info("[Adventure] Hycrest Insurrection: the group is #{if all_hidden?, do: "hidden in a crowd", else: "seen again"}", zone_id: @world)
      guards = Stage.routes()["crowd"]["guards"]
      {for(id <- guards, do: {:set_flags, {:creature_id, id}, %{passive: all_hidden?}}), %{s | unseen: all_hidden?}}
    else
      {[], s}
    end
  end

  # GM and tests: start a stage (`/c script signal` with `"stage"` and `%{event: 421}`), out of order.
  def on_signal("stage", %{event: event} = data, ctx) when is_integer(event) do
    s = state(ctx)
    s = if s.main_at == nil, do: %{s | main_at: now(ctx), live: MapSet.put(s.live, @main)}, else: s
    s = if n = data[:stage_no], do: %{s | stage_no: n - 1}, else: s
    start_stage(s, event, ctx)
  end

  # The Securitybot's scan (`HycrestInsurrection.SecurityClearance`). The spell runs in phases at 0, 1, 2 and 2.45 s and
  # reports each. Its cone and its row for the farmers share one phase, the second: whom that one finds counts when the
  # 2 s bar is full, the third. A scan broken off before counts nobody.
  @scan_ms 1_900
  @scan_over_ms 3_000

  def on_signal("scanned", %{guid: player, units: units}, ctx) do
    s = state(ctx)
    now = now(ctx)

    case s.scans[player] do
      {began, _} when now - began >= @scan_over_ms -> {[], begin_scan(s, player, now)}
      nil -> {[], begin_scan(s, player, now)}
      {_began, :done} -> {[], s}
      {began, seen} when now - began >= @scan_ms -> found(put_in(s.scans[player], {began, :done}), player, seen, ctx)
      {began, _} -> {[], put_in(s.scans[player], {began, units})}
    end
  end

  def on_signal(name, _data, ctx) when is_binary(name) or is_atom(name) do
    s = state(ctx)

    Enum.reduce(MapSet.to_list(s.live), {[], s}, fn event, {acc, s} ->
      {more, s} = fire(s, event, ["signal:#{name}"], ctx, nil) |> normalize(s)
      {acc ++ more, s}
    end)
  end

  defp begin_scan(s, player, now), do: put_in(s.scans[player], {now, []})

  defp found(s, player, units, ctx) do
    found =
      for guid <- units,
          %{creature_id: id} = unit <- [Context.creature(ctx, guid)],
          event <- s.live,
          t <- Stage.matching(event, "scanned:#{id}"),
          do: {event, t, unit}

    Enum.reduce(found, {[], s}, fn {event, t, unit}, acc -> activation(t, acc, event, %{guid: player}, unit, ctx) end)
  end

  # -- walkers: the escorted and the following ---------------------------------------------------------------------------

  # Move the group along the next stretch of its path; check back when it should be at the end of it. They go in
  # single file, `@file_gap` m apart, behind the first of them: on one line at one speed they would walk inside
  # each other. So each stops that much short of the one before, and sets out late if it stands too near to it.
  @file_gap 1.4

  defp walk_leg(s, id, ctx) do
    w = s.walkers[id]
    points = Enum.at(w.path, w.leg)
    walking = for guid <- Context.spawned(ctx, Stage.tag(w.group)), %{position: p} <- [Context.creature(ctx, guid)], do: {guid, p}
    first = hd(points)

    from =
      case walking do
        [{_, p} | _] -> p
        [] -> first
      end

    moves =
      for {{guid, p}, n} <- Enum.with_index(walking) do
        move = {:move_path, guid, Stage.short_of([from | points], n * @file_gap), w.speed}
        late = n * @file_gap - (Context.distance(p, first) - Context.distance(from, first))
        if late > 0.1, do: {:timer, {:in_file, id, w.leg, move}, trunc(late / w.speed * 1000)}, else: move
      end

    {moves ++ [{:timer, {:walk, id}, Stage.walk_ms(Stage.way_length([from | points]), w.speed)}], s}
  end

  # One who waited for the one before to be ahead sets out, unless the stage is over.
  defp in_file(s, id, leg, move) do
    case s.walkers[id] do
      %{leg: ^leg} -> [move]
      _ -> :ok
    end
  end

  defp walk_step(s, id, ctx) do
    case s.walkers[id] do
      nil ->
        :ok

      w ->
        near? =
          w.wait == nil or
            case Context.spawned(ctx, Stage.tag(w.group)) |> List.first() |> then(&(&1 && Context.creature(ctx, &1))) do
              %{position: p} -> Context.players_in_range(ctx, p, w.wait) != []
              _ -> false
            end

        cond do
          not near? ->
            {[{:timer, {:walk, id}, 1_500}], s}

          w.leg + 1 >= length(w.path) ->
            {actions, s} = fire(s, w.event, ["walked:#{id}"], ctx, nil) |> normalize(s)
            {actions, %{s | walkers: Map.delete(s.walkers, id)}}

          true ->
            s = %{s | walkers: Map.put(s.walkers, id, %{w | leg: w.leg + 1})}
            walk_leg(s, id, ctx)
        end
    end
  end

  # -- hazards: ground telegraphs that fall on random players -----------------------------------------------------------------

  defp hazard_fall(s, event, id, ctx) do
    h = Stage.hazards(event)[id]

    if MapSet.member?(s.hazards, {event, id}) and h do
      centre = Stage.position(h["wl"])
      range = h["radius"] || 60.0
      targets = Context.players_in_range(ctx, centre, range)
      count = min(h["count"] || 1, length(targets))
      every = h["every_ms"] + if(h["jitter_ms"], do: :rand.uniform(h["jitter_ms"]), else: 0)

      falls =
        for p <- Enum.take_random(targets, count), n = :erlang.unique_integer([:positive]) do
          tag = String.to_atom("hy_hz_#{n}")

          [
            {:spawn, h["caster"] || @hazard_caster, p.position, Map.merge(%{tag: tag, level: @level, faction: @hazard_faction}, hazard_turn(h))},
            {:cast, {:spawned, tag}, h["spell"], :self},
            {:timer, {:gone, tag}, h["linger_ms"] || 3_000}
          ]
        end

      {List.flatten(falls) ++ [{:timer, {:hazard, event, id}, every}], s}
    else
      :ok
    end
  end

  # A telegraph with a direction (`turned`: a line that runs on from its caster) comes from anywhere.
  defp hazard_turn(%{"turned" => true}), do: %{yaw: 2 * :math.pi() * :rand.uniform()}
  defp hazard_turn(_hazard), do: %{}

  # -- helpers ----------------------------------------------------------------------------------------------------------------

  defp mechanic(name, outcome),
    do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Hycrest Insurrection", mechanic: name, outcome: outcome})

  @doc false
  def difficulty(ctx), do: Encounter.difficulty(ctx)

  # What a "say" or "yell" verb says: a number is a line of the client's texts (the client shows it in its own language,
  # with its voice-over), anything else is the text itself.
  defp talk(line) when is_integer(line), do: {:line, line}
  defp talk(text), do: text

  # A client line that opens with `$(self.visual=N)` (the Caretaker's: a VisualEffect that is its voice-over, type 7
  # with a sound event): the visual is played on the speaker too, since a client test heard none from the line alone.
  defp voice(line, by) when is_integer(line) and is_integer(by) do
    with {:ok, text} <- BezgelorData.get_text(line),
         [_, n] <- Regex.run(~r/^\$\(self\.visual=(\d+)\)/, text) do
      [{:visual_effect, {:creature_id, by}, String.to_integer(n)}]
    else
      _ -> []
    end
  end

  defp voice(_line, _by), do: []
end
