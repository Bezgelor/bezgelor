defmodule BezgelorWorld.Scripts.PathHoldout do
  @moduledoc """
  A Soldier holdout run (PathMission type 0) as a zone script, loaded on demand
  by `BezgelorWorld.Zone.PathHooks` when a Soldier activates the holdout's
  beacon (or by `/c path holdout <mission>`), under the key
  `{:path_holdout, mission_id}`, owned by the beacon unit. The rules are in
  `BezgelorWorld.Path.Holdout`; this module runs them on the scripting layer:
  waves are `:spawn` actions (tag `:wave`), the clock is script timers, the
  holdout window is ServerPathSoldierHoldoutStatus / NextWave / Death / End
  `:packet`s to the participants, and a win completes the mission for each
  participant (`{:path_mission, guid, mission_id, :complete}`).

  Args: `%{mission_id, plan, participants: [guid], position, beacon}`.
  Signals: `{:join, guid}` (a Soldier activated the beacon: another joins, one in it gets the status again),
  `:cancel` (GM / portal).

  What a Soldier's plan can have beside its waves (`BezgelorData.Paths.holdout/1`): the `items` its thieves carry off
  (`BezgelorWorld.Scripts.PathHoldout.Thieves`), the `burrows` its attackers come out of
  (`BezgelorWorld.Scripts.PathHoldout.Burrows`), units that only stand there (`stands`), a text for who begins it (`panel`),
  the time after which its dead are gone (`body_ms`), a beacon that goes with the victory (`beacon_goes?`).

  A quest step that is a holdout runs here too, started by `BezgelorWorld.Scripts.QuestHoldouts` under
  `{:quest_holdout, objective_id}`: `plan` is a `BezgelorData.QuestHoldouts` one, with no `mission_id`. In both kinds the
  attackers can be sent at the nearest player who takes part and can be attacked, and again when they have nobody left to
  fight; they can come from points of their own, some of them later than the others; and thieves among them can carry off what
  the players guard (`BezgelorWorld.Scripts.PathHoldout.Thieves`). What differs:

    * the participants are the players on the step: the area check takes in those who come near and lets go those who
      dropped the quest, a hit on an attacker can take in one who is farther off, and a win does the
      step for each;
    * a player who is not on the step can get its window by hitting one of its attackers (a helper), until the end or
      until they are more than 80 m away or out of the zone: no credit for the step, no part in who it is lost with,
      and nobody is sent at them;
    * its ring is the one its plan names, and its plan's lines are said while it runs (a `talking_head` line comes to its
      players as a communicator pop-up);
    * a whole wave of it can come from one of several points, drawn as it comes (`Holdout.entrance/5`), and a while after it
      is announced;
    * a timed one brings its next wave on a clear and runs its rows again until its time is up (`Holdout.repeats?/1`);
    * its attackers can shout as they come, as they die and when they kill one of its players, in bubbles (when that was
      the last one alive, the living attackers are removed at once);
    * the people its plan names go to their places and take their poses (they cower, weep) while it runs;
    * the creatures its plan hides are out of its players' view while it runs;
    * who is there from its start can cast a spell at each attacker as it comes in (`casts` of its `leavers`);
    * the unit that started it is shown as in use to its players (the client offers it no more while it runs), and has
      the look its plan gives it meanwhile;
    * its attackers chase up to 80 m from where their fight began, and farther by the distance
      from its place to the farthest point its attackers come from;
    * its plan can name other steps of the quest that the victory does too (`also_does`);
    * its plan can name a spell that an attacker casts on itself as it comes (`arrival`);
    * its plan can name spells an attacker casts on itself as its health falls (`at_health`);
    * the death of a boss its plan names in the last wave wins it (not a timed one), with other attackers alive or still to come: those
      alive are removed (`won_by_boss?/2`);
    * its attackers can give up instead of dying (`yields` of the plan): one that does kneels, says so, turns friendly
      with its health back, walks off and is gone, and counts as beaten 10 s after it gave up (`@yield_steps`);
    * the bodies a leaver's `body` names go `appear_ms` after a victory (the other dead attackers stay as corpses when it
      ends);
    * who its players protect (its plan's `defend`) stand at places of their own, turned to the unit that started it (or
      its place), those for a player's followers walking there from where the followers stood (the arg `defenders`); they
      can cast a spell at the unit that started it meanwhile, and go when it ends, won or lost, at once, after they ran
      off or after they stood where they are for a while; they can run in from points of their own as it starts;
    * where its plan says so (`defend_attacked`), its attackers go for them, not for the players, until a player hurts
      them. A creature's own AI fights players only, so this script walks them there, has them swing, and takes the
      health the swings cost (`attack_defenders/2`). One can open with a spell of its own, whose telegraph the players see;
      the one attacked can be the unit it was started with; and those attacked can be whole again after each wave;
    * where its plan says so (`vigor?`), who takes part has "Vigor" (Spell4 33794, "[Holdout Buff]", 50 health every
      2 s) from its start to its end;
    * the map's scripts are told of the start (`{:quest_holdout_started, objective_id}`, with its players) and of the
      end (`{:quest_holdout_ended, objective_id}`): its reason and its players.
  """
  use BezgelorWorld.Script, name: "PathHoldout"

  require Logger

  alias BezgelorProtocol.Packets.World.{
    ServerEntityStandState,
    ServerPathSoldierHoldoutDeath,
    ServerPathSoldierHoldoutEnd,
    ServerPathSoldierHoldOutNextWave,
    ServerPathSoldierHoldoutStatus,
    ServerStoryPanelCustomShow,
    ServerUnitInUse
  }

  alias BezgelorData.Terrain
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PathHoldout.{Attacker, Burrows, Thieves}
  alias BezgelorWorld.Scripts.QuestHoldouts
  alias BezgelorWorld.Spell.CastMethod
  alias BezgelorWorld.Zone.CreatureCombat

  @area_check_ms 2_000
  # How fast who comes from a follower's place walks to where it is defended (designed).
  @defender_speed 7.0
  # How fast attackers run to the doorway of `through`.
  @enter_speed 9.0

  # What an attacker that gives up does, ms after the hit (the recording of "Trial of Strength", read at 4 frames a
  # second), and when it counts as beaten: the last one's victory came 10.1 s after its hit, the next wave 19.0 to
  # 19.5 s after (the plan's `clear_pause_ms` is the rest).
  @yield_steps [says: 250, friendly: 750, healed: 1_500, walks: 2_750, gone: 8_000, beaten: 10_000]
  # They walk (m/s): `walkLand` of the model of the attackers seen so (Creature2ModelInfo 4412).
  @walk 3.0
  # An NPC's words carry this far (`{:say, ...}`), and its gesture with them.
  @say_range 155.0

  @doc "Does the player take part in the holdout of a quest step, while it runs?"
  @spec takes_part?(Context.t(), non_neg_integer(), pos_integer()) :: boolean()
  def takes_part?(ctx, guid, objective_id) do
    case Context.run_state(ctx, {:quest_holdout, objective_id}) do
      %{participants: participants, done: false} -> MapSet.member?(participants, guid)
      _ -> false
    end
  end

  # "[Holdout Buff] Vigor - Heal over time": it lasts until it is taken off.
  @vigor 33_794
  # From when the first attackers set out until the defenders are in the fight too (ms).
  @alarm_ms 1_000
  # How often the attackers who go for the defenders are looked at.
  @hunt_ms 250
  # How soon one that has its defender in reach as it appears attacks (ms).
  @first_swing_ms 750
  # Where one stands to swing at a defender, and how near it must be to swing (m).
  @swing_from 2.0
  @swing_reach 3.5
  # How far apart those at one defender stand (m; measured on a recording, docs/design/designed-values.md).
  @abreast 1.5
  # The run-off of the defenders: a leg of it over uneven ground, and how far the terrain can be from the line (m).
  @leg 8.0
  @hollow 10.0
  # Spells of a range up to this are cast from where one swings (Spell4 maxRange of the melee spells, m).
  @melee_range 5.0
  # A cast's last execution comes as its caster stops standing for it: looked at this much before (ms).
  @blow_early 20
  # The StandState that holds an Emotes row's animation.
  @emote_state 7
  # Upright.
  @stand_state 3
  # The looks of the Soldiers' beacon (`PRP_PlayerPaths_Soldier_BattleStandard...`), each seen in the client: the tall
  # standard of a holdout that runs (its State0), and the box that waits for its use (State1).
  @unfolded 3
  @box 4
  # "Soldier Holdout Ring - Global Soldier Holdout Unit": the ring on the ground of every Soldier's holdout.
  @soldiers_ring 16_585
  # The ground that opens under a player ("Terrible Tremors"): this long after a wave has come, and again as often while
  # one of its attackers lives (ms; designed, no recording of the mission is known).
  @ground_opens_ms 5_000
  @ground_again_ms 15_000
  # One on its way has come at least this much nearer since the last look (m).
  @nearer 0.5

  @impl true
  def on_load(ctx) do
    %{plan: plan, participants: participants, position: position} = args(ctx)
    now = now(ctx)

    state = %{
      mission: args(ctx)[:mission_id],
      plan: plan,
      position: position,
      participants: MapSet.new(participants),
      helpers: MapSet.new(),
      wave: 0,
      killed: MapSet.new(),
      # (the attackers on their way to the doorway they come in by, `through`)
      entering: MapSet.new(),
      # (the attackers who had their turn to shout as they came)
      cried: [],
      defend_dead: MapSet.new(),
      started_at: now,
      wave_at: now,
      next_wave_at: now + Holdout.initial_delay_ms(plan),
      # (how many groups of attackers, or closed burrows, of the waves announced are still to come)
      coming: 0,
      # (who gave up and does not count as beaten yet; how many of the wave did)
      yielding: MapSet.new(),
      yields: 0,
      starter: starter(plan, position, ctx),
      # (each defender's place in the plan, and what each attacker who goes for one is about)
      posts: %{},
      hunts: %{},
      # (the wave each of those attackers came in, and who has cast the spell it opens with)
      waves_of: %{},
      opened: MapSet.new(),
      # (how many of a wave have opened with a spell, `{wave, creature}`)
      openings: %{},
      # (what each thief is about; who is in each burrow that is still closed)
      thefts: Thieves.new(),
      burrows: %{},
      mode: :initial_delay,
      done: false
    }

    Logger.info("[PathHoldout] #{label(state)} started with #{length(participants)} player(s)")

    :telemetry.execute([:bezgelor, :path, :holdout, :started], %{count: 1}, telemetry(state))

    from = args(ctx)[:defenders] || []

    defend =
      if Holdout.defend?(plan) or Map.get(plan, :defend_starter, false),
        do: defenders(plan, position, look_at(state.starter, position, ctx), from),
        else: []

    limit =
      case Holdout.max_time_ms(plan) do
        nil -> []
        ms -> [{:timer, :time_up, ms}]
      end

    actions =
      defend ++
        Thieves.set_up(plan) ++
        stands(plan) ++
        scene(plan, position) ++
        [{:timer, :wave, Holdout.initial_delay_ms(plan)}, {:timer, :area, @area_check_ms}] ++
        limit ++
        status(state, ctx) ++
        vigor(state, state.participants, ctx) ++
        starter_in_use(state, state.participants, true) ++
        hidden(state, state.participants, :hide_from) ++
        starter_looks(plan) ++ started(plan, participants) ++ begun(state, participants, ctx)

    {actions, state}
  end

  # A Soldier's mission begins for who takes part, as the other kinds do at their beacons (`PlayerPaths.start_mission/3`):
  # it is started. The beacon unfolds, as in the recordings of 33, 156, 1053, 1623 and 1743. It says no orders there: it
  # speaks with the first wave, a line the client picks.
  defp begun(%{mission: nil}, _guids, _ctx), do: []

  defp begun(s, guids, ctx),
    do:
      for(guid <- guids, do: {:path_mission, guid, s.mission, :start}) ++
        beacon_looks(s, guids, @unfolded, ctx) ++ told(s.plan, guids)

  # What a Soldier's holdout tells who begins it, in a story panel ("Suspect Security Scheme").
  defp told(%{panel: %{text_id: text, ms: ms}}, guids),
    do: [{:packet, guids, ServerStoryPanelCustomShow.new(:default, text, duration_ms: ms)}]

  defp told(_plan, _guids), do: []

  # Who only stands there while a Soldier's holdout runs.
  defp stands(%{stands: [_ | _] = stands}) do
    for %{creature_id: creature, at: at, yaw: yaw} <- stands,
        action <- [
          {:spawn, creature, at, own_level(%{tag: :stand, yaw: yaw, floor: elem(at, 1)}, creature)},
          {:set_flags, {:spawned, :stand}, %{passive: true, invulnerable: true}}
        ],
        do: action
  end

  defp stands(_plan), do: []

  # The beacon of each player: the one of their faction.
  defp beacons(s, guids, ctx) do
    for guid <- guids,
        unit = Context.holdout_beacon(ctx, guid, args(ctx)[:beacon], s.plan[:beacons] || []),
        # (none when it was begun by a command)
        unit > 0,
        do: {guid, unit}
  end

  # Theirs alone. A victory does not fold it; any other end does, for it can be used again then.
  defp beacon_looks(%{mission: nil}, _guids, _state, _ctx), do: []

  defp beacon_looks(s, guids, stand_state, ctx) do
    for {guid, unit} <- beacons(s, guids, ctx),
        do: {:packet, guid, %ServerEntityStandState{unit_id: unit, stand_state: stand_state}}
  end

  # Who the players protect: a Soldier's beside the beacon; a quest's at their places, turned to the unit it starts with
  # (where its plan has a cast, the cast turns them to it) or to its place, or as its plan says (`defend_yaws`), in the window, and at work on that unit
  # where its plan says so. One for a follower (`from`, where the quest's followers stood) starts there, and
  # `:to_places` sends it to its place.
  defp defenders(%{defend_at: [_ | _] = places} = plan, _position, look, from) do
    # (those who run in look where they run)
    stand =
      case plan.defend_arrive do
        %{from: points} -> Enum.zip(points, places)
        nil -> for {place, i} <- Enum.with_index(places), do: {Enum.at(from, i) || place, look}
      end

    spawns =
      for {{c, {at, look}}, i} <- Enum.with_index(Enum.zip(plan.defend, stand)),
          yaw = if(yaws = plan.defend_yaws, do: Enum.at(yaws, i), else: facing(at, look)),
          do: {:spawn, c, at, own_level(%{tag: :defend, yaw: yaw}, c)}

    to_places = if from == [], do: [], else: [{:timer, :to_places, 1}]

    cast =
      case plan.defend_cast do
        %{after_ms: ms} -> [{:timer, :defenders_cast, Holdout.scale(ms)}]
        nil -> []
      end

    # (the status sent as it starts is made before they are there: the window lists them from the next one)
    spawns ++ to_places ++ [{:timer, :status, 1}, {:timer, :defenders_come, 1} | cast]
  end

  defp defenders(%{defend_starter: true}, _position, _look, _from), do: [{:timer, :defenders_come, 1}]

  # (a Soldier's at the client's places for them, where the data has them)
  defp defenders(%{defend_places: [_ | _] = places} = plan, _position, _look, _from),
    do: for({c, at} <- Enum.zip(plan.defend, places), do: {:spawn, c, at, own_level(%{tag: :defend, ground: true}, c)})

  defp defenders(plan, position, _look, _from),
    do:
      for(c <- plan.defend, do: {:spawn, c, offset(position, 4.0), own_level(%{tag: :defend}, c)})

  # The defenders are there: which place is whose, and those who appear elsewhere run to theirs. The attackers' swings
  # must not put them in a fight (a creature's fight with a creature ends at once, and it runs home): what the swings
  # cost is taken from their health instead. Nor do they start one with a player their faction is hostile to.
  defp defenders_come(%{plan: %{defend_at: at} = plan} = s, ctx) do
    starts = if plan.defend_arrive, do: plan.defend_arrive.from, else: at

    posts =
      for unit <- protected(s, ctx),
          %{position: here} <- [Context.creature(ctx, unit)],
          into: %{},
          do: {unit, nearest_index(starts, here)}

    s = %{s | posts: posts}

    unhurt =
      if plan.defend_attacked,
        do: for({unit, _} <- posts, do: {:set_flags, unit, %{invulnerable: true, passive: true}}),
        else: []

    hurt = if plan.defend_health, do: made_whole(s, ctx), else: []

    work =
      case plan.defend_works do
        %{after_ms: ms} ->
          for({unit, _} <- posts, do: {:timer, {:work, unit}, Holdout.scale(max(ms, 1))})

        nil ->
          []
      end

    {unhurt ++ hurt ++ work ++ defenders_run(plan, posts, ctx), s}
  end

  # Whom the attackers go for: the plan's defenders, or the unit it was started with.
  defp protected(%{plan: %{defend_starter: true}, starter: starter}, _ctx),
    do: Enum.take(starter, 1)

  defp protected(_s, ctx), do: Context.spawned(ctx, :defend)

  # Each one alive has the health it came with. (`:mend`: only one who has less, not one a player healed beyond it.)
  defp made_whole(s, ctx, how \\ :come) do
    for unit <- protected(s, ctx),
        %{alive?: true, health: health, max_health: max} <- [Context.creature(ctx, unit)],
        whole = max(round(max * came_with(s, unit)), 1),
        how == :come or health < whole,
        do: {:set_health, unit, whole}
  end

  defp came_with(%{plan: %{defend_health: [_ | _] = shares}, posts: posts}, unit),
    do: Enum.at(shares, Map.get(posts, unit, 0))

  defp came_with(_s, _unit), do: 1.0

  # The unit it was started with is as it was before.
  defp starter_let_go(%{plan: %{defend_starter: true}} = s, ctx) do
    for unit <- protected(s, ctx),
        action <- [
          {:set_flags, unit, %{invulnerable: false, passive: false}},
          {:set_health, unit, {:pct, 100}}
        ],
        do: action
  end

  defp starter_let_go(_s, _ctx), do: []

  # A wave is dead, and another comes: those attacked are whole again a while later, where the plan says so.
  defp mend(%{plan: %{defend_mends_ms: ms}}) when is_integer(ms),
    do: [{:timer, :mend, Holdout.scale(ms)}]

  defp mend(_s), do: []

  defp nearest_index([], _here), do: 0

  defp nearest_index(points, here) do
    {_, i} =
      points
      |> Enum.with_index()
      |> Enum.min_by(fn {point, _} -> Context.distance(point, here) end)

    i
  end

  defp defenders_run(%{defend_arrive: %{splines: [_ | _] = splines, speed: speed}}, posts, _ctx) do
    for {unit, i} <- posts,
        spline = Enum.at(splines, i),
        action <- [
          {:follow_spline, unit, spline, speed},
          {:timer, {:defender_there, unit}, QuestHoldouts.spline_ms(spline, speed), i}
        ],
        do: action
  end

  defp defenders_run(%{defend_arrive: %{speed: speed}} = plan, posts, ctx) do
    for {unit, i} <- posts,
        to = Enum.at(plan.defend_at, i),
        action <- [
          {:move_to, unit, to, speed},
          {:timer, {:defender_there, unit}, run_ms(ctx, unit, to, speed), i}
        ],
        do: action
  end

  defp defenders_run(_plan, _posts, _ctx), do: []

  # At its place it turns to its look and takes its pose.
  defp defender_there(%{look: look, pose: pose}, unit, i) do
    turn = if look, do: [{:face, unit, Enum.at(look, i)}], else: []
    kneel = if pose, do: [{:apply_aura, unit, pose}], else: []
    turn ++ kneel
  end

  # The pose they took is over when the run is.
  defp defenders_rise(%{plan: %{defend_arrive: %{pose: pose}}}) when is_integer(pose),
    do: [{:remove_aura, {:alive, {:spawned, :defend}}, pose, :any}]

  defp defenders_rise(_s), do: []

  # The attackers nobody fights go for the defenders: each picks one, comes within reach of it and attacks it.
  # One a player hurts turns on the player by its own AI (it is `passive`: it starts no fight itself), and goes for a
  # defender again when that fight is over. Several at one defender stand round it,
  # not in one another. One that crowd control incapacitates does nothing meanwhile; a rooted one is not sent, but swings
  # at a defender in reach.
  defp attack_defenders(s, ctx) do
    living =
      for unit <- protected(s, ctx),
          %{alive?: true} = view <- [Context.creature(ctx, unit)],
          into: %{},
          do: {unit, view}

    idle =
      for unit <- Context.spawned(ctx, :wave),
          %{alive?: true, ai_state: :idle} = view <- [Context.creature(ctx, unit)],
          do:
            view
            |> Map.put(:held, Context.held(ctx, unit))
            |> Map.put(:casting?, Context.casting?(ctx, unit))

    seen = s.waves_of
    s = %{s | waves_of: Enum.reduce(idle, s.waves_of, &Map.put_new(&2, &1.guid, s.wave))}
    hunts = Map.take(s.hunts, for(a <- idle, do: a.guid))

    {actions, s, hunts, _living} =
      Enum.reduce(idle, {[], s, hunts, living}, fn attacker, {actions, s, hunts, living} ->
        case prey(s, hunts, attacker, living) do
          nil ->
            {actions, s, hunts, living}

          hunt ->
            hunt =
              if is_map_key(seen, attacker.guid),
                do: hunt,
                else: %{hunt | swing_at: now(ctx) + @first_swing_ms}

            # (its cry as it sets out, where it has one, is its client's: Creature2ActionText's OnEnterCombat)
            cry =
              case hunts[attacker.guid] do
                nil -> [{:show_fight, attacker.guid, true}]
                _after_one -> []
              end

            {more, new, living} = hunt(s, attacker, hunt, living, now(ctx))
            s = if new.opened? and not hunt.opened?, do: opened(s, attacker), else: s
            {actions ++ cry ++ more, s, Map.put(hunts, attacker.guid, new), living}
        end
      end)

    # (looked at again while one of them lives; the next wave starts it anew, `set_out/1`)
    again =
      if Enum.any?(
           Context.spawned(ctx, :wave),
           &match?(%{alive?: true}, Context.creature(ctx, &1))
         ),
         do: [{:timer, :attack_defenders, @hunt_ms}],
         else: []

    # (the first of them)
    alarm =
      if seen == %{} and idle != [] and alarmed?(s.plan),
        do: [{:timer, :alarm, Holdout.scale(@alarm_ms)}],
        else: []

    {actions ++ alarm ++ again, %{s | hunts: hunts}}
  end

  # Are the defenders in the fight too, all of them, from soon after the first attackers set out? Not those who hold a
  # pose or work, nor the unit it was started with, nor a thing: in a fight the client drops the look a unit has in
  # peace, and with it the frost of the crates of "Frozen Dinners", which they keep in the recordings.
  defp alarmed?(plan) do
    posed? =
      match?(%{pose: pose} when pose != nil, plan.defend_arrive) or plan.defend_works != nil

    not (plan.defend_starter or posed? or Enum.all?(plan.defend, &thing?/1))
  end

  # (Creature2 archetype 29: an object)
  @object_archetype 29

  defp thing?(creature_id) do
    case BezgelorData.Store.get_creature_full(creature_id) do
      {:ok, %{creature2ArcheTypeId: @object_archetype}} -> true
      _ -> false
    end
  end

  defp opened(s, %{guid: guid} = attacker) do
    key = {s.waves_of[guid], attacker.creature_id}
    %{s | opened: MapSet.put(s.opened, guid), openings: Map.update(s.openings, key, 1, &(&1 + 1))}
  end

  # Whom an attacker goes for: the one it is after while that one lives, else the one the plan says while that one lives,
  # else one picked at random, first of those nobody else is after.
  defp prey(s, hunts, %{guid: guid} = attacker, living) do
    case hunts do
      %{^guid => %{target: target} = hunt} when is_map_key(living, target) ->
        hunt

      _ ->
        others = for {other, hunt} <- hunts, other != guid, do: hunt
        first = Map.get(s.plan.defend_attacked, :target)
        named = for {unit, place} <- s.posts, place == first, is_map_key(living, unit), do: unit

        case {named, Map.keys(living) -- for(o <- others, do: o.target), Map.keys(living)} do
          {[target], _, _} -> new_hunt(attacker, target, others, living)
          {_, _, []} -> nil
          {_, [], all} -> new_hunt(attacker, Enum.random(all), others, living)
          {_, free, _} -> new_hunt(attacker, Enum.random(free), others, living)
        end
    end
  end

  # (`from`: the bearing from its target it stands at. One in reach stays where it is; any other takes the nearest to the
  # one it comes from that is `@abreast` or more from each of the others at this target, or where they leave no such
  # place, the one farthest from its neighbour.)
  defp new_hunt(%{position: {x, _, z} = here} = attacker, target, others, living) do
    {tx, _, tz} = there = living[target].position
    from = :math.atan2(x - tx, z - tz)
    reach = swing_reach(CreatureCombat.auto_attacks(attacker.creature_id, attacker.display_info))
    step = @abreast / stand_off(reach)
    taken = for %{target: ^target, from: bearing} <- others, do: bearing

    # (how near the nearest of the others is, as the cosine of the angle between them: the higher the nearer)
    near = fn bearing ->
      taken |> Enum.map(&:math.cos(bearing - &1)) |> Enum.max(fn -> -1.0 end)
    end

    places =
      for i <- 0..ceil(4 * :math.pi() / step), side <- [1, -1], do: from + side * i * step / 4

    place =
      if Context.distance(here, there) <= reach,
        do: from,
        else:
          Enum.find(places, &(near.(&1) <= :math.cos(step) + 1.0e-6)) || Enum.min_by(places, near)

    %{
      target: target,
      from: place,
      away: nil,
      sent_at: nil,
      swings: 0,
      swing_at: nil,
      opened?: false
    }
  end

  defp hunt(s, attacker, hunt, living, now) do
    target = living[hunt.target]
    away = Context.distance(attacker.position, target.position)
    opener = opener(s, attacker)
    attacks = CreatureCombat.auto_attacks(attacker.creature_id, attacker.display_info)
    reach = swing_reach(attacks)

    cond do
      attacker.held == :incapacitated ->
        {[], %{hunt | away: nil}, living}

      attacker.casting? and MapSet.member?(s.opened, attacker.guid) ->
        {[], hunt, living}

      opener != nil and away <= opener_reach(opener) ->
        {ms, blows} = opening(opener, attacker.guid, hunt.target)
        cast = {:cast, attacker.guid, opener.spell, hunt.target, stand: :phases}

        hunt = %{
          hunt
          | away: nil,
            sent_at: nil,
            opened?: true,
            swings: hunt.swings + 1,
            swing_at: now + ms
        }

        {[{:stop, attacker.guid}, cast | blows], hunt, living}

      away > reach ->
        # (one that comes nearer, and whose defender has moved less than 1 m since its last order, keeps its way; any
        # other is sent again, unless it is rooted)
        nearer? = hunt.away != nil and away < hunt.away - @nearer
        stands? = hunt.sent_at != nil and Context.distance(hunt.sent_at, target.position) < 1.0
        hunt = %{hunt | away: away}

        if (nearer? and stands?) or attacker.held == :rooted,
          do: {[], hunt, living},
          else:
            {[
               {:move_to, attacker.guid,
                short_of(target.position, attacker.position, hunt, away, reach)}
             ], %{hunt | sent_at: target.position}, living}

      hunt.swing_at == nil or now >= hunt.swing_at ->
        %{share: share, shares: shares, every_ms: every} = s.plan.defend_attacked
        health = left(s, target, Map.get(shares, attacker.creature_id, share))
        hit = swing(attacker, hunt, attacks) ++ cry(s, hunt) ++ hurt(s, hunt.target, health)

        living =
          if health == 0,
            do: Map.delete(living, hunt.target),
            else: put_in(living[hunt.target].health, health)

        {hit, %{hunt | away: nil, sent_at: nil, swings: hunt.swings + 1, swing_at: now + every},
         living}

      true ->
        {[], hunt, living}
    end
  end

  # A defender's health after a hit that costs `share` of all it can have (the unit it was started with never dies of it).
  defp left(s, target, share) do
    least = if s.plan.defend_starter, do: 1, else: 0
    max(target.health - max(round(target.max_health * share), 1), least)
  end

  # The spell this attacker opens with, unless it has cast it.
  defp opener(s, %{guid: guid, creature_id: creature}) do
    if not MapSet.member?(s.opened, guid) do
      wave = s.waves_of[guid]

      Enum.find(s.plan.defend_attacked.spells, fn spell ->
        spell.creature_id == creature and (spell.waves == nil or wave in spell.waves) and
          (spell.of_wave == nil or Map.get(s.openings, {wave, creature}, 0) < spell.of_wave)
      end)
    end
  end

  # One that reaches no farther than a swing is cast from where one swings.
  defp opener_reach(%{spell: spell}) do
    case BezgelorData.get_spell(spell) do
      {:ok, %{max_range: range}} when is_number(range) and range > @melee_range -> range
      _ -> @swing_reach
    end
  end

  # How long it stands for the spell, and what each execution that hurts costs its defender, when it comes
  # (`CastMethod.schedule/2`, the cast's own times).
  defp opening(%{spell: spell, shares: shares}, attacker, target) do
    case BezgelorData.get_spell(spell) do
      {:ok, spell4} ->
        steps = CastMethod.schedule(spell4, Map.get(spell4, :cast_time) || 0).steps

        hurting =
          for {%{at: at}, i} <- Enum.with_index(steps),
              share = Enum.at(shares, i, 0.0),
              share > 0,
              do: {at, i, share}

        last = hurting |> List.last({0, nil, 0}) |> elem(1)

        blows =
          for {at, i, share} <- hurting,
              blow = %{attacker: attacker, target: target, share: share, last?: i == last},
              do: {:timer, {:blow, attacker, i}, max(at - @blow_early, 1), blow}

        {max(List.last(steps).at, CastMethod.stand_ms(spell4)), blows}

      _ ->
        {0, []}
    end
  end

  # An execution of an opening spell: it hurts unless the cast was stopped or its caster is dead. One a player fights
  # meanwhile finishes it.
  defp blow(s, %{attacker: attacker, target: target, share: share, last?: last?}, ctx) do
    with true <- Context.casting?(ctx, attacker),
         %{alive?: true} <- Context.creature(ctx, attacker),
         %{alive?: true} = view <- Context.creature(ctx, target) do
      if(last?, do: say_hurt(s, target), else: []) ++ hurt(s, target, left(s, view, share))
    else
      _ -> []
    end
  end

  # Where it stands to swing, or to shoot.
  defp short_of({tx, ty, tz}, {_, y, _}, %{from: bearing}, away, reach) do
    off = stand_off(reach)
    {tx + :math.sin(bearing) * off, ty + (y - ty) * off / away, tz + :math.cos(bearing) * off}
  end

  defp stand_off(reach), do: if(reach > @swing_reach, do: reach - 1.0, else: @swing_from)

  # One whose attack reaches farther than a swing (a rifle) attacks from there.
  defp swing_reach([spell | _]) do
    case BezgelorData.get_spell(spell) do
      {:ok, %{max_range: range}} when is_number(range) and range > @melee_range -> range
      _ -> @swing_reach
    end
  end

  defp swing_reach([]), do: @swing_reach

  # (the auto-attacks of its model with what it holds, in turn, as in a fight)
  defp swing(_attacker, _hunt, []), do: []

  defp swing(attacker, hunt, attacks),
    do: [{:cast, attacker.guid, Enum.at(attacks, rem(hunt.swings, length(attacks))), hunt.target}]

  # The one attacked cries out at the first swing; where the record names spells, at the last blow of one.
  defp cry(%{plan: %{defend_attacked: %{spells: []}}} = s, %{swings: 0, target: target}),
    do: say_hurt(s, target)

  defp cry(_s, _hunt), do: []

  defp say_hurt(%{plan: %{defend_attacked: %{text_ids: [_ | _] = texts}}, posts: posts}, target) do
    case Enum.at(texts, Map.get(posts, target, 0)) do
      [_ | _] = own -> [{:say, target, {:text_id, Enum.random(own)}}]
      _ -> []
    end
  end

  defp say_hurt(_s, _target), do: []

  # (it can be hurt again for the hit that kills it)
  defp hurt(_s, target, 0),
    do: [{:set_flags, target, %{invulnerable: false}}, {:set_health, target, 0}]

  # One at work stands up for it, weapon in hand; the timer of its last hit puts it to work again.
  defp hurt(%{plan: %{defend_works: %{back_ms: ms}}}, target, health),
    do: [
      {:set_health, target, health},
      {:show_fight, target, true},
      {:timer, {:work, target}, Holdout.scale(ms)}
    ]

  defp hurt(_s, target, health), do: [{:set_health, target, health}]

  # (held: who comes into view later sees them at work too)
  defp work(%{plan: %{defend_works: %{emote: emote}}}, unit, ctx) do
    case Context.creature(ctx, unit) do
      %{alive?: true} ->
        [{:show_fight, unit, false}, {:stand_state, unit, @emote_state, emote, :held}]

      _ ->
        []
    end
  end

  # Where a quest's defenders look: the unit it starts with, else its place.
  defp look_at(starter, position, ctx) do
    case for(
           unit <- Enum.take(starter, 1),
           %{position: at} <- [Context.creature(ctx, unit)],
           do: at
         ) do
      [at] -> at
      [] -> position
    end
  end

  # The yaw that faces a point, as `CreatureCombat.script_face/4` turns a unit to it.
  defp facing({x, _, z}, {lx, _, lz}), do: :math.atan2(-(lx - x), -(lz - z))

  # Each living defender casts the plan's spell at the unit that started it, and again as the cast ends.
  defp defenders_cast(%{done: true}), do: :ok

  defp defenders_cast(%{plan: %{defend_cast: %{spell: spell}}} = s) do
    casts =
      for unit <- Enum.take(s.starter, 1),
          do: {:cast, {:alive, {:spawned, :defend}}, spell, unit}

    [{:timer, :defenders_cast, cast_ms(spell)} | casts]
  end

  defp cast_ms(spell) do
    case BezgelorData.get_spell(spell) do
      {:ok, %{cast_time: ms}} when is_integer(ms) and ms > 0 -> ms
      _ -> 1_000
    end
  end

  # Told to the zone's scripts: the quest's companion cries out (`BezgelorWorld.Scripts.QuestCompanions`).
  defp started(%{objective_id: objective}, participants),
    do: [{:signal, :map, {:quest_holdout_started, objective}, participants}]

  defp started(_plan, _participants), do: []

  # The units at its place a quest's holdout can be started with.
  defp starter(%{start: {how, creature_id}}, position, ctx) when how in [:use, :talk] do
    for unit <- Context.creatures(ctx, creature_id),
        Context.distance(unit.position, position) <= Holdout.join_range(),
        do: unit.guid
  end

  defp starter(_plan, _position, _ctx), do: []

  # Those of `players` who are alive and have no Vigor get it, in a holdout that gives it.
  defp vigor(s, players, ctx) do
    for guid <- players,
        vigor?(s),
        match?(%{alive?: true}, Context.player(ctx, guid)),
        not Context.has_aura?(ctx, guid, @vigor),
        do: {:apply_aura, guid, @vigor}
  end

  defp no_vigor(s, players),
    do: if(vigor?(s), do: for(guid <- players, do: {:remove_aura, guid, @vigor}), else: [])

  # (only a quest's record names it)
  defp vigor?(s), do: Map.get(s.plan, :vigor?, false)

  # Shown as in use to `players`, or free again: the client draws no marker over a unit in use and offers no use of it.
  # The recording of "Gallow's Departed" shows Chronicler Holt so while it runs.
  defp starter_in_use(s, players, in_use?) do
    for unit <- Map.get(s, :starter, []),
        player <- players,
        do: {:packet, player, %ServerUnitInUse{unit_id: unit, in_use: in_use?}}
  end

  # What a quest's record takes out of its players' view while it runs, and gives back (`:show_to`) when they are out of it.
  defp hidden(s, players, action) do
    for creature <- Map.get(s.plan, :hidden, []), player <- players, do: {action, player, {:creature_id, creature}}
  end

  # The unit it started with, out of the view of who used it: its last step is done (after `reward/2`).
  defp starter_goes(%{plan: %{starter_goes?: true}} = s, :success),
    do: for(unit <- s.starter, player <- s.participants, do: {:spent, player, unit})

  defp starter_goes(_s, _reason), do: []

  # As it starts: its running look, until the end or as long as that look lasts.
  defp starter_looks(%{look: %{ms: ms}} = plan) when is_integer(ms),
    do: starter_look(plan, :running) ++ [{:timer, :look_over, Holdout.scale(ms)}]

  defp starter_looks(plan), do: starter_look(plan, :running)

  defp starter_look(%{look: %{} = look, start: {_how, creature_id}}, now),
    do: [{:keep_stand_state, {:creature_id, creature_id}, Map.fetch!(look, now)}]

  defp starter_look(_plan, _now), do: []

  # A pose is a spell's, not an emote: the client plays a Creature2 row's own animation over an emote, and four of the
  # five mourners of "Gallow's Departed" have one.
  defp poses(%{plan: %{poses: poses}, wave: 0}), do: for(%{at_ms: nil} = pose <- poses, do: take_pose(pose))
  defp poses(_s), do: []

  defp take_pose(pose), do: {:apply_aura, {:creature_id, pose.creature_id}, pose.spell}

  # Who goes to a place of their own, and who takes a pose at a time of their own, from its start on.
  defp moves(plan) do
    walks = for walk <- plan.walks, do: {:timer, {:walk, walk.creature_id}, Holdout.scale(walk.at_ms), walk}

    poses =
      for %{at_ms: ms} = pose when is_integer(ms) <- plan.poses,
          do: {:timer, {:pose, pose.creature_id}, Holdout.scale(ms), pose}

    walks ++ poses
  end

  # What is under a cutscene at the start comes as that ends (`shown_after_ms`).
  defp scene(%{shown_after_ms: ms} = plan, position) when ms > 0,
    do: [{:timer, :scene, Holdout.scale(ms), {%{plan | shown_after_ms: 0}, position}}]

  # A quest holdout's ring on the ground and the lines said from its start on.
  defp scene(%{ring: ring} = plan, position) do
    # (entity type 10, Simple: its Creature2 CreationTypeEnum)
    opts = own_level(%{tag: :ring, entity_type: 10}, ring)
    ring = if ring, do: [{:spawn, ring, position, opts}], else: []
    ring ++ lines(plan, :start) ++ moves(plan)
  end

  defp scene(_plan, position),
    do: [{:spawn, @soldiers_ring, position, own_level(%{tag: :ring, entity_type: 10}, @soldiers_ring)}]

  # The lines of a quest's holdout that go with `on` (`BezgelorData.QuestHoldouts`), each at its time and on a timer of
  # its own: two lines of one text (or by one speaker) in the same wave are both said.
  defp lines(%{lines: lines}, on),
    do:
      for(
        {%{on: ^on} = line, i} <- Enum.with_index(lines),
        do: {:timer, {:line, i}, Holdout.scale(line.at_ms), line}
      )

  defp lines(_plan, _on), do: []

  # The Datachron calls of its start (a CommunicatorMessages row, or a text with its speaker's portrait), for who joins the
  # run later: a recording of "A Rose Forgotten" has "Holdout starting!" and the call as its player walks up to a run
  # somebody else had begun. (One that is still to come reaches them with the others.)
  defp start_calls(%{plan: %{lines: lines}} = s, guids, ctx) do
    for %{on: :start, at_ms: at_ms} = line <- lines,
        is_integer(line[:message]) or line[:talking_head] == true,
        now(ctx) - s.started_at >= Holdout.scale(at_ms),
        guid <- guids,
        do: line |> Map.put(:to, [guid]) |> QuestHoldouts.say()
  end

  defp start_calls(_s, _guids, _ctx), do: []

  # What is said as a wave's last attacker dies.
  defp cleared_lines(%{plan: %{lines: lines}, wave: wave} = s, ctx) do
    cleared = {:cleared, wave - 1}
    for %{on: ^cleared} = line <- lines, do: say(line, s, ctx)
  end

  defp cleared_lines(_s, _ctx), do: []

  # A line said, or a Datachron call (`message`) or story panel (`panel`) to those who take part now.
  defp say(line, s, ctx) do
    line |> Map.put(:to, MapSet.to_list(s.participants)) |> QuestHoldouts.by_onlooker(s.plan, ctx) |> QuestHoldouts.say()
  end

  # Who took the quest can stand well away from where its attackers come in (Kit Brinny, 33 m): they follow 80 m from
  # there, not the default 40 m, and farther by the distance from the place to the farthest point they come from
  # ("Gallow's Departed": 39 m), so that they reach a player at the run's edge on the far side.
  defp leash(plan) do
    if Holdout.quest?(plan) do
      leash = [{:set_leash, {:spawned, :wave}, Holdout.leave_range() + farthest_point(plan)}, {:timer, :listen, 1}]
      # (those who go for the defenders start no fight with a player)
      if hunted?(plan),
        do: [{:set_flags, {:spawned, :wave}, %{passive: true}} | leash],
        else: leash
    else
      # (a Soldier's come in up to 60 m from the beacon, 3224's, and a player may be on its far side)
      [{:set_leash, {:spawned, :wave}, Holdout.leave_range() + Holdout.spawn_range()}]
    end
  end

  # Do its attackers go for the defenders?
  defp hunted?(plan), do: Map.get(plan, :defend_attacked) != nil

  # How far the farthest point a quest's attackers come from lies from its place, on the ground (0 when they all come
  # in at the place).
  defp farthest_point(%{position: {px, _, pz}, waves: waves}) do
    for(
      %{from: from} = wave <- waves,
      point <- from ++ Map.get(wave, :one_of, []),
      point != nil,
      {x, z} <- on_ground(point),
      do: :math.sqrt((x - px) ** 2 + (z - pz) ** 2)
    )
    |> Enum.max(fn -> 0.0 end)
  end

  # Where on the ground a wave's point (`QuestHoldouts`, a wave's `from`) is.
  defp on_ground({:any, points}), do: Enum.flat_map(points, &on_ground/1)
  defp on_ground({x, z}), do: [{x, z}]
  defp on_ground({x, _y, z}), do: [{x, z}]

  # A wave comes: kept near, sent at the players, and with the spell each of them appears with (a moment later, when
  # they are there to cast it).
  defp come(s, spawns, ctx) do
    spawns ++
      leash(s.plan) ++
      enter(s, ctx) ++ set_out(s) ++ Thieves.set_out(s.plan) ++ arrive(s.plan, ctx) ++ shout(s.plan) ++ cast_at_attackers(s, ctx)
  end

  # Straight at the players, or through the doorway of the record first (only a quest's names one).
  defp enter(%{plan: %{through: {_, _, _}}}, ctx), do: [{:timer, :enter, 0, Context.spawned(ctx, :wave)}]
  defp enter(s, ctx), do: engage(s, ctx)

  defp arrive(%{arrival: arrival}, ctx) when map_size(arrival) > 0,
    do: [{:timer, :arrival, 0, Context.spawned(ctx, :wave)}]

  defp arrive(_plan, _ctx), do: []

  # (and what they say as they come: `on_timer(:cries, ...)`)
  defp shout(%{cries: [_ | _]}), do: [{:timer, :cries, 1}]
  defp shout(_plan), do: []

  # An attacker has no unit id before the zone has spawned it: the casts at a wave come right after.
  defp cast_at_attackers(s, ctx),
    do: if(casters(s.plan) == [], do: [], else: [{:timer, :cast_at_attackers, 1, Context.spawned(ctx, :wave)}])

  # Who of a quest's scene casts at the attackers, and which spell.
  defp casters(%{leavers: leavers}),
    do: for(%{on: :start, casts: %{attackers: spell}} = l when spell != nil <- leavers, do: {l.creature_id, spell})

  defp casters(_plan), do: []

  # The attackers, unless they go for the defenders, are sent at those who take part, not at whoever is nearest
  # to where they come in (the town's bank is nearer to the north point of "Gallow's Departed" than the coffin). One
  # with nobody left to fight (dead, out of the zone or out of reach) goes back there and can be sent again by the area
  # check: that point can be too far from the marker for it to notice a player there.
  # (thieves go for the items: those beside them are sent once they are there, `:thieves`)
  defp engage(s, ctx) do
    players = MapSet.to_list(s.participants)

    cond do
      Holdout.thieves?(s.plan) -> for guid <- Thieves.fighters(s, ctx), do: {:engage, guid, players}

      Holdout.quest?(s.plan) and not hunted?(s.plan) and MapSet.size(s.entering) > 0 ->
        for guid <- Context.spawned(ctx, :wave), guid not in s.entering, do: {:engage, guid, players}

      Holdout.quest?(s.plan) and not hunted?(s.plan) -> [{:engage, {:spawned, :wave}, players}]
      # (a quest's that go for its defenders)
      Holdout.quest?(s.plan) -> []
      # (a Soldier's)
      true -> [{:engage, {:spawned, :wave}, players}]
    end
  end

  # Those who go for the defenders do so as they appear, not at the next look (the timer of one name is one timer).
  defp set_out(s), do: if(hunted?(s.plan), do: [{:timer, :attack_defenders, 1}], else: [])

  @impl true
  def on_timer({:line, _index}, line, ctx), do: [say(line, state(ctx), ctx)]

  def on_timer({:pose, _creature_id}, pose, _ctx), do: [take_pose(pose)]

  # (who was spawned on its point stays)
  def on_timer(:to_places, _data, ctx) do
    s = state(ctx)

    for {unit, to} <- Enum.zip(Context.spawned(ctx, :defend), s.plan.defend_at),
        %{position: at} <- [Context.creature(ctx, unit)],
        Context.distance(at, to) > 1.0,
        do: {:move_to, unit, to, @defender_speed}
  end

  def on_timer({:walk, creature_id}, walk, ctx) do
    who = {:creature_id, creature_id}

    turn =
      for %{look: {_, _, _} = look} <- [walk],
          ms <- [QuestHoldouts.walk_ms(ctx, creature_id, walk.to, walk.speed)],
          do: {:timer, {:turned, creature_id}, ms, look}

    [{:move_to, who, walk.to, walk.speed} | turn]
  end

  def on_timer({:turned, creature_id}, look, _ctx), do: [{:face, {:creature_id, creature_id}, look}]

  def on_timer(:wave, _data, ctx), do: release_wave(state(ctx), ctx)

  def on_timer(:flare_out, _data, _ctx), do: Burrows.flare_out()

  # Who was in the burrows nobody has destroyed comes out.
  def on_timer({:hatch, wave}, _data, ctx) do
    s = state(ctx)

    if s.done do
      :ok
    else
      {gone, out, s} = Burrows.hatch(s, wave, ctx)
      spawns = for {creature, at} <- out, do: spawn_attacker(s, creature, at, at)
      {gone ++ if(spawns == [], do: [], else: come(s, spawns, ctx)), s}
    end
  end

  def on_timer(:look_over, _data, ctx), do: starter_look(state(ctx).plan, :idle)

  def on_timer(:defenders_cast, _data, ctx), do: defenders_cast(state(ctx))

  def on_timer(:status, _data, ctx) do
    s = state(ctx)
    if s.done, do: :ok, else: status(s, ctx)
  end

  def on_timer(:defenders_come, _data, ctx), do: defenders_come(state(ctx), ctx)

  def on_timer({:defender_there, unit}, i, ctx),
    do: defender_there(state(ctx).plan.defend_arrive, unit, i)

  def on_timer(:attack_defenders, _data, ctx) do
    s = state(ctx)
    if s.done, do: :ok, else: attack_defenders(s, ctx)
  end

  # Those who got away with an item are beaten too; with the last item gone it is lost.
  def on_timer(:thieves, _data, ctx) do
    s = state(ctx)

    if s.done do
      :ok
    else
      {actions, s, away} = Thieves.look(s, ctx)
      sent = engage(s, ctx)

      if away != [] and Thieves.all_lost?(s, ctx) do
        {ending, s} = finish(s, :fail_defence_death, ctx)
        {actions ++ sent ++ ending, s}
      else
        Enum.reduce(away, {actions ++ sent, s}, fn guid, {actions, s} ->
          case beaten(guid, [], s, ctx) do
            {more, s} -> {actions ++ more, s}
            :ok -> {actions, s}
          end
        end)
      end
    end
  end

  # The ground opens under one of the players while a wave lives: first the spell that says so on them, then, where they
  # stand when it runs out, the unit that casts the circle (`BezgelorWorld.Scripts.PathHoldout.LivingGrounds`).
  def on_timer(:ground_opens, _data, ctx) do
    s = state(ctx)
    lives? = Enum.any?(Context.spawned(ctx, :wave), &match?(%{alive?: true}, Context.creature(ctx, &1)))
    players = for guid <- s.participants, match?(%{alive?: true}, Context.player(ctx, guid)), do: guid

    if s.done or not lives? or players == [] do
      :ok
    else
      %{mark: mark, mark_ms: ms} = s.plan.grounds
      player = Enum.random(players)

      [
        {:visual, player, mark, as_target: ms},
        {:timer, {:ground, player}, ms},
        {:timer, :ground_opens, Holdout.scale(@ground_again_ms)}
      ]
    end
  end

  def on_timer({:ground, player}, _data, ctx) do
    s = state(ctx)

    case Context.player(ctx, player) do
      %{alive?: true, position: at} when not s.done ->
        if MapSet.member?(s.participants, player),
          do: [{:spawn, s.plan.grounds.unit, at, %{tag: :ground, ground: true}}],
          else: :ok

      _ ->
        :ok
    end
  end

  def on_timer(:dropped, _data, ctx) do
    s = state(ctx)
    if s.done, do: :ok, else: Thieves.dropped(s, ctx)
  end

  def on_timer({:blow, _attacker, _execution}, blow, ctx) do
    s = state(ctx)
    if s.done, do: :ok, else: blow(s, blow, ctx)
  end

  def on_timer({:work, unit}, _data, ctx) do
    s = state(ctx)
    if s.done, do: :ok, else: work(s, unit, ctx)
  end

  def on_timer(:mend, _data, ctx) do
    s = state(ctx)
    if s.done, do: :ok, else: made_whole(s, ctx, :mend)
  end

  def on_timer(:alarm, _data, ctx) do
    s = state(ctx)

    for unit <- protected(s, ctx),
        not s.done,
        match?(%{alive?: true}, Context.creature(ctx, unit)),
        do: {:show_fight, unit, true}
  end

  def on_timer({:defender_off, unit}, to, ctx) do
    %{world: world, defend_works: works, defend_leave: %{speed: speed}} = state(ctx).plan
    rise = if works, do: [{:stand_state, unit, @stand_state, 0, :held}], else: []

    case Context.creature(ctx, unit) do
      %{position: from} ->
        [first | more] = legs(world, from, to)
        # (each leg as the one before ends)
        {later, _} =
          Enum.map_reduce(Enum.with_index(more, 1), {first, leg_ms(from, first, speed)}, fn {leg,
                                                                                             i},
                                                                                            {last,
                                                                                             ms} ->
            {{:timer, {:defender_leg, unit, i}, ms, leg}, {leg, ms + leg_ms(last, leg, speed)}}
          end)

        rise ++ [{:move_to, unit, first, speed} | later]

      _ ->
        []
    end
  end

  def on_timer({:defender_leg, unit, _i}, to, ctx),
    do: [{:move_to, unit, to, state(ctx).plan.defend_leave.speed}]

  # The way off of the defenders, or their stand, is over: so is the run, and they go with it (`on_unload/1`).
  def on_timer(:defenders_gone, _data, _ctx), do: [{:finish}]

  def on_timer({:attackers, _wave, _ms}, spawns, ctx) do
    s = state(ctx)
    {come(s, spawns, ctx), %{s | coming: s.coming - 1}}
  end

  # The attackers who have come in since `before` was read run to the doorway side by side, and at the
  # players from there. One who is hit on the way fights at once; none notices a player before the doorway (12 m, walls
  # not counted: they would turn at somebody in the middle of the house through its wall).
  def on_timer(:enter, before, ctx) do
    %{plan: %{through: door}} = s = state(ctx)
    new = Context.spawned(ctx, :wave) -- before

    way =
      for {guid, i} <- Enum.with_index(new), %{position: at} <- [Context.creature(ctx, guid)] do
        to = Holdout.in_doorway(door, at, i, length(new))
        ms = round(Context.distance(at, to) / @enter_speed * 1000)
        [{:set_flags, guid, %{passive: true}}, {:move_to, guid, to, @enter_speed}, {:timer, {:entered, guid}, ms}]
      end

    {List.flatten(way), %{s | entering: MapSet.union(s.entering, MapSet.new(new))}}
  end

  def on_timer({:entered, guid}, _data, ctx) do
    s = state(ctx)

    {[{:clear_flags, guid, [:passive]}, {:engage, guid, MapSet.to_list(s.participants)}],
     %{s | entering: MapSet.delete(s.entering, guid)}}
  end

  # The attackers who have come in since `before` was read are cast at, each once.
  def on_timer(:cast_at_attackers, before, ctx) do
    for {creature_id, spell} <- casters(state(ctx).plan),
        unit <- Context.spawned(ctx, :wave) -- before,
        do: {:cast, {:creature_id, creature_id}, spell, unit}
  end

  # The wave's own attackers, not who is left of the one before it.
  def on_timer(:arrival, before, ctx) do
    %{plan: %{arrival: arrival}} = state(ctx)

    for guid <- Context.spawned(ctx, :wave) -- before,
        %{creature_id: creature_id} <- [Context.creature(ctx, guid)],
        spell = arrival[creature_id],
        do: {:apply_aura, guid, spell}
  end

  # The wave's attackers are there: each that has something to say when it comes says it. (A wave can come while an
  # earlier one still lives: those have had their turn.)
  def on_timer(:cries, _data, ctx) do
    s = state(ctx)
    new = Context.spawned(ctx, :wave) -- s.cried

    cries =
      for guid <- new, %{alive?: true} = c <- [Context.creature(ctx, guid)], reduce: [] do
        said -> said ++ cry(s, :fight, c, for({:say, _, {:line, text}} <- said, do: text))
      end

    {cries, %{s | cried: new ++ s.cried}}
  end

  # A quest's attackers are there: who hits them from near enough is told to the run (one of an earlier wave is listened
  # to already).
  def on_timer(:listen, _data, ctx) do
    s = state(ctx)
    args = %{objective_id: s.plan.objective_id, position: s.position}

    for guid <- Context.spawned(ctx, :wave),
        %{alive?: true, creature_id: creature} <- [Context.creature(ctx, guid)],
        key = {:creature, guid, Attacker},
        not Context.running?(ctx, key),
        do: {:start_script, key, Attacker, Map.put(args, :at_health, Map.get(s.plan.at_health, creature, []))}
  end

  def on_timer(:time_up, _data, ctx) do
    s = state(ctx)
    if Holdout.timed?(s.plan), do: finish(s, :success, ctx), else: finish(s, :fail_timeout, ctx)
  end

  def on_timer({:yield, :beaten, guid}, _line, ctx), do: beaten(guid, [], state(ctx), ctx)
  def on_timer({:yield, step, guid}, line, ctx), do: yield_step(step, guid, line, state(ctx).plan)

  def on_timer(:scene, {plan, position}, _ctx), do: scene(plan, position)

  def on_timer(:area, _data, ctx) do
    s = state(ctx)

    {stay, left} =
      Enum.split_with(s.participants, fn guid ->
        case Context.player(ctx, guid) do
          %{position: p} -> Context.distance(p, s.position) <= Holdout.leave_range() and taking_part?(s, ctx, guid)
          nil -> false
        end
      end)

    left = Enum.filter(left, &(Context.player(ctx, &1) != nil))

    leave_packets =
      for(guid <- left, do: {:packet, guid, ending(s, :fail_leave_area)}) ++ beacon_looks(s, left, @box, ctx) ++
        starter_in_use(s, left, false) ++ hidden(s, left, :show_to) ++ no_vigor(s, left)

    come = for guid <- arrivals(s, ctx), guid not in stay, do: guid
    # (a helper who comes onto the step has the window)
    new = Enum.reject(come, &MapSet.member?(s.helpers, &1))
    s = %{s | participants: MapSet.new(stay ++ come), helpers: MapSet.difference(s.helpers, MapSet.new(come))}
    {gone, s} = helpers_gone(s, ctx)
    leave_packets = leave_packets ++ gone ++ forget(left, ctx)

    cond do
      MapSet.size(s.participants) == 0 ->
        {actions, s} = finish(s, :fail_leave_area, ctx, notify: false)
        {leave_packets ++ actions, s}

      not anybody_alive?(s, ctx) ->
        {actions, s} = finish(s, :fail_death, ctx)
        {leave_packets ++ actions, s}

      true ->
        joined =
          for(guid <- new, do: {:packet, guid, status_packet(s, ctx, guid)}) ++
            starter_in_use(s, come, true) ++ hidden(s, come, :hide_from) ++ start_calls(s, come, ctx)

        {leave_packets ++ joined ++ vigor(s, s.participants, ctx) ++ engage(s, ctx) ++ [{:timer, :area, @area_check_ms}], s}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The words go to the chat and over its head. The text names the kneeling (`$(self.visual=33461)`, a VisualEffect row of
  # about 2.5 s); the client does not play it when it is told to look the line up (`{:line, id}`, seen in the client),
  # so the effect goes out by itself.
  defp yield_step(:says, guid, text_id, _plan) do
    {:ok, text} = BezgelorData.get_text(text_id)
    visuals = for [_, id] <- Regex.scan(~r/\$\(self\.visual=(\d+)\)/, text), do: String.to_integer(id)
    words = text |> String.replace(~r/\$\([^)]*\)/, "") |> String.trim()
    for(id <- visuals, do: {:visual_effect, guid, id, @say_range}) ++ [{:say, guid, words}]
  end

  defp yield_step(:friendly, guid, _line, %{friendly_faction: faction}) when is_integer(faction), do: [{:set_faction, guid, faction}]
  defp yield_step(:friendly, _guid, _line, _plan), do: []
  defp yield_step(:healed, guid, _line, _plan), do: [{:set_health, guid, {:pct, 100}}]
  defp yield_step(:walks, guid, _line, %{exit: {_, _, _} = exit}), do: [{:move_to, guid, exit, @walk}]
  defp yield_step(:walks, _guid, _line, _plan), do: []
  defp yield_step(:gone, guid, _line, _plan), do: [{:despawn, guid}]

  # The helpers too far off: their window closes, as a participant's does.
  defp helpers_gone(s, ctx) do
    {near, far} =
      Enum.split_with(s.helpers, fn guid ->
        case Context.player(ctx, guid) do
          %{position: p} -> Context.distance(p, s.position) <= Holdout.leave_range()
          nil -> false
        end
      end)

    ends = for guid <- far, Context.player(ctx, guid) != nil, do: {:packet, guid, ending(s, :fail_leave_area)}
    {ends ++ forget(far, ctx), %{s | helpers: MapSet.new(near)}}
  end

  # Players who are out of the run: their next hit on an attacker, from near enough, is told again.
  defp forget([], _ctx), do: []

  defp forget(players, ctx),
    do: for(guid <- Context.spawned(ctx, :wave), do: {:signal, {:creature, guid}, :forget, players})

  # Who has the holdout's window.
  defp watchers(s), do: MapSet.union(s.participants, s.helpers)

  # A quest holdout is its step's players'; a Soldier joins at the beacon.
  defp arrivals(s, ctx),
    do: if(Holdout.quest?(s.plan), do: QuestHoldouts.players(ctx, s.plan, Holdout.join_range()), else: [])

  defp taking_part?(s, ctx, guid), do: not Holdout.quest?(s.plan) or QuestHoldouts.on_step?(ctx, guid, s.plan)

  @impl true
  def on_signal({:join, guid}, _data, ctx) do
    s = state(ctx)

    cond do
      s.done ->
        :ok

      # Already in it (the beacon pressed again, say after a reload): the status again, or nothing answers
      # (Algoroc 256: the second press of beacon 14050 got no ServerPathSoldierHoldoutStatus).
      MapSet.member?(s.participants, guid) ->
        [{:packet, guid, status_packet(s, ctx, guid)}]

      true ->
        s = %{s | participants: MapSet.put(s.participants, guid)}
        {[{:packet, guid, status_packet(s, ctx, guid)} | begun(s, [guid], ctx)], s}
    end
  end

  # Somebody hit an attacker (`PathHoldout.Attacker`). In the recording of "Yatish's Ultimatum" a player whose quest is
  # done stands 15 m from another's fight for 6 s with no window, and has it in the frame of her first hit.
  def on_signal({:quest_holdout_hit, objective_id}, guid, ctx) do
    s = state(ctx)

    window = if MapSet.member?(s.helpers, guid), do: [], else: [{:packet, guid, status_packet(s, ctx, guid)}]

    cond do
      s.done or s.plan[:objective_id] != objective_id or MapSet.member?(s.participants, guid) ->
        :ok

      # (the step is theirs, and they stand farther off than the area check looks, or it has not looked yet)
      match?(%{alive?: true}, Context.player(ctx, guid)) and taking_part?(s, ctx, guid) ->
        s = %{s | participants: MapSet.put(s.participants, guid), helpers: MapSet.delete(s.helpers, guid)}
        {window ++ vigor(s, [guid], ctx) ++ starter_in_use(s, [guid], true) ++ hidden(s, [guid], :hide_from) ++ start_calls(s, [guid], ctx),
         s}

      window == [] or Context.player(ctx, guid) == nil ->
        :ok

      true ->
        {window, %{s | helpers: MapSet.put(s.helpers, guid)}}
    end
  end

  def on_signal(:cancel, _data, ctx), do: finish(state(ctx), :script_cancel, ctx)
  def on_signal(_name, _data, _ctx), do: :ok

  # The scripts were reloaded (`ScriptHooks.reloaded/2` unloads a run, which is no map binding): it ends here, or its
  # units would stay and a quest's next run would start beside them. A run that is over is not ended again.
  # Its defenders go with it: at its end, after their run-off, or at once on a reload whatever its plan says (the timers
  # of a run-off go with the script).
  @impl true
  def on_unload(ctx) do
    case state(ctx) do
      %{done: true} ->
        [{:despawn, {:spawned, :defend}}]

      s ->
        {actions, s} = finish(s, :script_cancel, ctx)
        {actions ++ [{:despawn, {:spawned, :defend}}], s}
    end
  end

  # A Soldier who leaves the zone (released to a Holo-Crypt, teleported, logged out) leaves the holdout now,
  # while the zone can still reach their client: the area check would only find them gone, and say nothing,
  # so their client kept the holdout open. The others go on; with nobody left it ends (FailLeaveArea), and with only the
  # dead left it is lost (FailDeath).
  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    s = state(ctx)

    left = {:packet, guid, ending(s, :fail_leave_area)}

    cond do
      s.done ->
        :ok

      MapSet.member?(s.helpers, guid) ->
        {[left | forget([guid], ctx)], %{s | helpers: MapSet.delete(s.helpers, guid)}}

      MapSet.member?(s.participants, guid) ->
        s = %{s | participants: MapSet.delete(s.participants, guid)}
        leaving = [left | no_vigor(s, [guid])]

        cond do
          MapSet.size(s.participants) == 0 ->
            {actions, s} = finish(s, :fail_leave_area, ctx, notify: false)
            {leaving ++ actions, s}

          not anybody_alive?(s, ctx) ->
            {actions, s} = finish(s, :fail_death, ctx)
            {leaving ++ actions, s}

          true ->
            {leaving ++ forget([guid], ctx), s}
        end

      true ->
        :ok
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # The dead do not hold it: with the last of the living gone it is lost, as when that one dies (a timed holdout's limit
  # is its victory, and the dead would win it).
  defp anybody_alive?(s, ctx), do: Enum.any?(s.participants, &match?(%{alive?: true}, Context.player(ctx, &1)))

  # One gives up: its scene, and it is beaten at the end of it.
  @impl true
  def on_unit_yield(%{guid: guid, creature_id: creature_id}, _attacker, ctx) do
    s = state(ctx)

    if not s.done and guid in Context.spawned(ctx, :wave) do
      line = yield_line(s.plan.yields[creature_id].lines, s.yields)
      steps = for {step, ms} <- @yield_steps, do: {:timer, {:yield, step, guid}, Holdout.scale(ms), line}
      s = %{s | yielding: MapSet.put(s.yielding, guid), yields: s.yields + 1}
      {steps ++ stop_limit(s, ctx), s}
    else
      :ok
    end
  end

  # Nobody is left to fight and none will come: the limit does not take the victory from who won in its last seconds.
  defp stop_limit(s, ctx) do
    over? =
      s.wave >= Holdout.wave_count(s.plan) and s.coming == 0 and not Holdout.timed?(s.plan) and
        Enum.all?(Context.spawned(ctx, :wave), &(&1 in s.killed or &1 in s.yielding))

    if over?, do: [{:cancel_timer, :time_up}], else: []
  end

  # The first of a wave to give up says the first line (all four waves of the recording), the others another.
  defp yield_line([first | _], 0), do: first
  defp yield_line([only], _nth), do: only
  defp yield_line([_first | others], _nth), do: Enum.random(others)

  @impl true
  def on_unit_death(%{type: :player, guid: guid}, killer, ctx) do
    s = state(ctx)

    if MapSet.member?(s.participants, guid) and not s.done do
      death =
        for p <- watchers(s),
            do: {:packet, p, %ServerPathSoldierHoldoutDeath{path_soldier_event_id: s.plan.event}}

      death = death ++ killers_cry(s, killer, ctx)

      alive =
        Enum.any?(s.participants, fn p ->
          match?(%{alive?: true}, Context.player(ctx, p)) and p != guid
        end)

      if alive do
        death
      else
        {actions, s} = finish(s, :fail_death, ctx)
        {death ++ actions, s}
      end
    else
      :ok
    end
  end

  def on_unit_death(%{guid: guid} = unit, _killer, ctx) do
    s = state(ctx)

    cond do
      s.done ->
        :ok

      guid in Context.spawned(ctx, :defend) ->
        s = %{s | defend_dead: MapSet.put(s.defend_dead, guid)}

        # (not by their number: a body that is gone is not among the spawned any more)
        if Enum.all?(Context.spawned(ctx, :defend), &MapSet.member?(s.defend_dead, &1)),
          do: finish(s, :fail_defence_death, ctx),
          else: {[], s}

      guid in Context.spawned(ctx, :wave) ->
        {left, s} = Thieves.fallen(s, unit, ctx)
        beaten(guid, left ++ cry(s, :death, unit), s, ctx)

      closed = Burrows.closed(s, guid, ctx) ->
        beaten(guid, [], closed, ctx)

      true ->
        :ok
    end
  end

  # What an attacker shouts at a moment of its record's (`QuestHoldouts`, `cries`), as a bubble over it. `said` is what
  # those who came with it have shouted.
  defp cry(s, on, unit, said \\ [])

  defp cry(%{plan: %{cries: cries}}, on, %{guid: guid, creature_id: creature}, said) do
    for %{on: ^on} = c <- cries,
        creature in c.creature_ids,
        :rand.uniform(100) <= c.chance,
        do: {:say, guid, {:line, Enum.random(texts(c, said))}}
  end

  defp cry(_s, _on, _creature, _said), do: []

  defp texts(%{distinct: true, text_ids: texts}, said), do: if(texts -- said == [], do: texts, else: texts -- said)
  defp texts(%{text_ids: texts}, _said), do: texts

  defp killers_cry(s, killer, ctx) do
    with true <- killer in Context.spawned(ctx, :wave), %{} = c <- Context.creature(ctx, killer) do
      cry(s, :kill, c)
    else
      _ -> []
    end
  end

  # -- running -----------------------------------------------------------------------

  defp release_wave(%{done: true}, _ctx), do: :ok

  defp release_wave(s, ctx) do
    count = Holdout.wave_count(s.plan)

    if s.wave >= count and not Holdout.repeats?(s.plan) do
      # A Soldier's timed kind keeps the last wave's pressure until the time is up (a quest's runs its rows again).
      :ok
    else
      now = now(ctx)
      row = Holdout.row(s.plan, s.wave)

      dug? = Burrows.dug?(s.plan)

      {attackers, late} =
        Enum.zip(Holdout.attackers(s.plan, row), Holdout.late_ms(s.plan, row))
        |> Enum.filter(fn {{creature, _point}, _late} -> attackable?(creature, s, ctx) end)
        |> Enum.unzip()

      {burrows, s} =
        if dug?,
          do: Burrows.open(s, Burrows.inside(s.plan, row, MapSet.size(s.participants)), args(ctx)[:beacon], ctx),
          else: {[], s}

      # Those who come together, by how long after the announcement (none beside burrows).
      groups = if dug?, do: %{}, else: groups(s, row, attackers, late)

      come =
        Enum.flat_map(groups, fn
          {0, spawns} -> come(s, experience(spawns, s.plan), ctx)
          {ms, spawns} -> [{:timer, {:attackers, s.wave, ms}, ms, experience(spawns, s.plan)}]
        end)

      coming = s.coming + Enum.count(groups, fn {ms, _} -> ms > 0 end)

      boss = Holdout.boss_wave?(s.plan, row)
      scene = poses(s) ++ lines(s.plan, {:wave, s.wave})
      s = %{s | wave: s.wave + 1, yields: 0, mode: :active, wave_at: now, coming: coming}
      more? = s.wave < count or Holdout.repeats?(s.plan)
      between = Holdout.between_waves_ms(s.plan)
      s = %{s | next_wave_at: if(more?, do: now + between, else: 0)}

      Logger.debug(
        "[PathHoldout] #{label(s)} wave #{s.wave}/#{count} (#{length(attackers)} creatures)"
      )

      next =
        for p <- watchers(s),
            do:
              {:packet, p,
               %ServerPathSoldierHoldOutNextWave{
                 path_soldier_event_id: s.plan.event,
                 wave_index: wave_index(s),
                 is_boss: if(boss, do: 1, else: 0)
               }}

      timer = if more?, do: [{:timer, :wave, between}], else: []

      # The wave last: the window writes "Holdout starting!" for a status and "Incoming!" for a wave
      # (PathSoldierMissions.lua), and the recording of "Defend the Gate" shows "Incoming!" at every wave.
      released = come ++ burrows ++ status(s, ctx) ++ next ++ scene ++ ground_opens(s.plan) ++ timer

      # The last wave has no attacker (the data tags none for 7 of 97 holdouts) and no earlier one is
      # alive: nothing is left to kill, so no death will ever clear it. The holdout is won now, instead
      # of failing at maxEventTime with nothing to fight.
      if attackers == [] and not more? and not Holdout.timed?(s.plan) and wave_cleared?(s, ctx) do
        {ending, s} = finish(s, :success, ctx)
        {released ++ ending, s}
      else
        {released, s}
      end
    end
  end

  # A wave's attackers at their places, by how long after its announcement they come.
  defp groups(s, row, attackers, late) do
    attackers = Holdout.draw_points(attackers)
    entrance = Holdout.entrance(s.plan, row, s.position, length(attackers), ground(s.plan))
    ring = Holdout.positions(entrance, s.wave, max(length(attackers), 1), Holdout.spawn_radius())
    delay = Holdout.wave_delay_ms(s.plan, row)

    Enum.zip([Holdout.abreast(attackers, s.position), ring, late])
    |> Enum.group_by(
      fn {_attacker, _place, late} -> delay + late end,
      fn {{creature, point}, place, _late} -> spawn_attacker(s, creature, point, place) end
    )
  end

  defp ground_opens(%{grounds: %{}}), do: [{:timer, :ground_opens, Holdout.scale(@ground_opens_ms)}]
  defp ground_opens(_plan), do: []

  # The height of the ground at a place of the holdout's world.
  defp ground(%{location: %{world: world}}), do: fn x, z -> Terrain.height_at(world, x, z) end
  defp ground(_plan), do: fn _x, _z -> nil end

  # From its record's point.
  defp spawn_attacker(s, creature, {_x, _y, _z} = point, _place) do
    opts = Map.put(floor_there(s, point), :tag, :wave)
    {:spawn, creature, point, opts |> attacker_level(creature, s.plan) |> loot(s.plan) |> gives_up(s, creature)}
  end

  # (on the ground there, at the holdout's height where the terrain is not near it)
  defp spawn_attacker(s, creature, {x, z}, _place) do
    {_, y, _} = s.position
    {:spawn, creature, {x, y, z}, %{tag: :wave, ground: true} |> attacker_level(creature, s.plan) |> loot(s.plan) |> gives_up(s, creature)}
  end

  # (a quest's come in beside its place, or the point drawn for the wave, at its height: the terrain can lie under the
  # floor of a building)
  defp spawn_attacker(s, creature, nil, place) do
    soldier? = not Holdout.quest?(s.plan)
    opts = if soldier?, do: %{ground: true}, else: floor_there(s, place)
    opts = Map.put(opts, :tag, :wave)
    {:spawn, creature, place, opts |> attacker_level(creature, s.plan) |> loot(s.plan) |> gives_up(s, creature)}
  end

  # The floor of a building, where a dead flyer comes to rest: the point's height, unless the terrain is there.
  defp floor_there(s, {x, y, z}) do
    world = Map.get(s.plan, :world) || (Map.get(s.plan, :location) || %{})[:world]

    case world && Terrain.height_at(world, x, z) do
      ground when is_number(ground) and abs(ground - y) <= 2.0 -> %{}
      _ -> %{floor: y}
    end
  end

  # In the levels a quest's record gives its attackers, else in those of their rows.
  defp attacker_level(opts, _creature, %{levels: {lowest, highest}}),
    do: Map.put(opts, :level, Enum.random(lowest..highest))

  defp attacker_level(opts, creature, plan), do: opts |> own_level(creature) |> as_on_live(creature, plan)

  # What a Soldier's plan says of the unit: another faction than its row's, which it had on the live servers, and how long
  # its body lies there (the simulated attackers of "Suspect Security Scheme" are soon gone).
  defp as_on_live(opts, creature, plan) do
    faction = Map.get(plan, :factions, %{})[creature]
    opts = if faction, do: Map.put(opts, :faction, faction), else: opts
    if ms = Map.get(plan, :body_ms), do: Map.put(opts, :corpse_ms, ms), else: opts
  end

  # Attackers of a quest's record whose deaths leave nothing (`loot`).
  defp loot(opts, %{loot?: false}), do: Map.put(opts, :loot, false)
  defp loot(opts, _plan), do: opts

  # Attackers of a quest's record whose deaths give no experience: all but those it names (`experience`).
  defp experience(spawns, %{experience: payers}) when is_list(payers) do
    for {:spawn, creature, point, opts} <- spawns,
        do: {:spawn, creature, point, if(creature in payers, do: opts, else: Map.put(opts, :experience, false))}
  end

  defp experience(spawns, _plan), do: spawns

  defp gives_up(opts, %{plan: %{yields: yields}}, creature) when is_map_key(yields, creature),
    do: Map.put(opts, :yields_at, yields[creature].below_pct)

  defp gives_up(opts, _s, _creature), do: opts

  # Can a participant attack the creature? The data tags a wave's creatures by the mission's description, and
  # some are the faction's own people (mission 662's only attacker, "Tempest Refuge Militia", is an Exile NPC
  # for an Exile mission). The server refuses a player's hit on a unit its faction is friendly to
  # (`Faction.units_hostile?/2`, the rule combat uses; a holdout's waves are `kill_target?` so a neutral one
  # can be fought), so a wave of them could never be cleared and the holdout ended FailTimeOut. They are left out.
  defp attackable?(creature, s, ctx) do
    case Map.get(s.plan, :factions, %{})[creature] || CreatureProperties.faction(creature) do
      nil ->
        true

      faction ->
        unit = %{type: :creature, faction: faction, creature_id: creature}

        factions = for g <- s.participants, p = Context.player(ctx, g), is_integer(p.faction), do: p.faction

        factions == [] or
          Enum.any?(factions, &BezgelorWorld.Faction.units_hostile?(%{type: :player, faction: &1, reputation: %{}}, unit))
    end
  end

  # An attacker is beaten, by its death (`last_words`: what it shouts then) or by giving up: the last of its wave ends
  # the wave.
  defp beaten(_guid, _last_words, %{done: true}, _ctx), do: :ok

  defp beaten(guid, last_words, s, ctx) do
    s = %{s | killed: MapSet.put(s.killed, guid), yielding: MapSet.delete(s.yielding, guid)}
    cleared? = wave_cleared?(s, ctx)
    last? = s.wave >= Holdout.wave_count(s.plan) and not Holdout.repeats?(s.plan)

    cond do
      last? and not cleared? and not Holdout.timed?(s.plan) and won_by_boss?(s, ctx) ->
        {ending, s} = finish(s, :success, ctx)
        {last_words ++ ending, s}

      # (a timed holdout is won by its time; a quest's brings its next wave on a clear, `Holdout.repeats?/1`)
      not cleared? or (Holdout.timed?(s.plan) and not Holdout.repeats?(s.plan)) ->
        {last_words, s}

      last? ->
        # (before the step is done: the client can hide who says it then)
        {ending, s} = finish(s, :success, ctx)
        {last_words ++ cleared_lines(s, ctx) ++ ending, s}

      true ->
        # (never later than the window's clock says)
        now = now(ctx)
        pause = min(Holdout.clear_pause_ms(s.plan), max(s.next_wave_at - now, 0))
        next = mend(s) ++ [{:timer, :wave, pause}]
        {last_words ++ cleared_lines(s, ctx) ++ next, %{s | next_wave_at: now + pause}}
    end
  end

  # Is the boss of the wave that runs dead (each one of them that has come, where it has several)?
  defp won_by_boss?(s, ctx) do
    case Holdout.boss_creature(s.plan, Holdout.row(s.plan, s.wave - 1)) do
      nil ->
        false

      creature ->
        bosses = for g <- Context.spawned(ctx, :wave), match?(%{creature_id: ^creature}, Context.creature(ctx, g)), do: g
        bosses != [] and Enum.all?(bosses, &MapSet.member?(s.killed, &1))
    end
  end

  # Is every creature spawned so far for the waves beaten (none spawned counts), with none still to come? (One that gave
  # up is gone before it counts.)
  defp wave_cleared?(s, ctx),
    do:
      Map.get(s, :coming, 0) == 0 and MapSet.size(s.yielding) == 0 and
        Enum.all?(Context.spawned(ctx, :wave), &MapSet.member?(s.killed, &1))

  defp finish(s, reason, ctx, opts \\ [])

  defp finish(%{done: true}, _reason, _ctx, _opts), do: :ok

  defp finish(s, reason, ctx, opts) do
    Logger.info("[PathHoldout] #{label(s)} ended: #{reason} (wave #{s.wave})")

    :telemetry.execute(
      [:bezgelor, :path, :holdout, :ended],
      %{count: 1, waves: s.wave},
      Map.put(telemetry(s), :result, reason)
    )

    notify = if Keyword.get(opts, :notify, true), do: s.participants, else: []
    ends = for p <- Enum.concat(notify, s.helpers), do: {:packet, p, ending(s, reason)}

    # (a quest's victory can count a little later: `Scripts.QuestHoldouts` does the rest then)
    later? = reason == :success and Map.get(s.plan, :done_after_ms, 0) > 0
    shown = if later?, do: [], else: hidden(s, notify, :show_to)
    rewards = if reason == :success and not later?, do: for(p <- s.participants, action <- rewards(s, p), do: action), else: []

    folds = if reason == :success, do: [], else: beacon_looks(s, notify, @box, ctx)
    free = folds ++ starter_in_use(s, notify, false) ++ shown ++ if(shared_start?(s, ctx), do: [], else: starter_look(s.plan, :idle))

    {ends ++ free ++ no_vigor(s, s.participants) ++ rewards ++ starter_goes(s, reason) ++ clean_up(s, reason) ++ Thieves.clean_up(s.plan) ++ Burrows.clean_up(s, ctx) ++
       beacon_goes(s, reason, ctx) ++ defenders_rise(s) ++ starter_let_go(s, ctx) ++ [{:cancel_timers} | defenders_go(s, ctx)],
     %{s | done: true, mode: :inactive}}
  end

  # Does the unit it started with have another holdout running (the twin quest's, for a player of the other faction)? Then
  # it keeps its look until that one ends.
  defp shared_start?(%{plan: %{look: %{}, start: start, objective_id: own, world: world}}, ctx) do
    Enum.any?(
      BezgelorData.QuestHoldouts.in_world(world),
      &(&1.start == start and &1.objective_id != own and Context.running?(ctx, {:quest_holdout, &1.objective_id}))
    )
  end

  defp shared_start?(_s, _ctx), do: false

  # A quest's defenders go with the end of the run (`on_unload/1`), or run off or stand for a while first where the plan says so:
  # the run is over when that is done.
  defp defenders_go(%{plan: %{defend_leave: %{speed: nil, after_ms: after_ms}}}, _ctx),
    do: [{:timer, :defenders_gone, Holdout.scale(max(Enum.max(after_ms), 1))}]

  defp defenders_go(%{plan: %{defend_leave: %{} = leave}} = s, ctx) do
    runs =
      for unit <- Context.spawned(ctx, :defend),
          %{alive?: true, position: from} <- [Context.creature(ctx, unit)],
          do: {unit, off_to(leave, from, s.position)}

    # (each at its place's time)
    offs =
      for {unit, to} <- runs,
          do:
            {unit, to, Holdout.scale(max(Enum.at(leave.after_ms, Map.get(s.posts, unit, 0)), 1)),
             run_ms(ctx, unit, to, leave.speed)}

    # (who works is at it until it goes)
    work = if s.plan.defend_works, do: Enum.flat_map(runs, &work(s, elem(&1, 0), ctx)), else: []

    gone = Enum.max(for({_, _, off, ms} <- offs, do: off + ms), fn -> 1 end)

    work ++
      for({unit, to, off, _} <- offs, do: {:timer, {:defender_off, unit}, off, to}) ++
      [{:timer, :defenders_gone, gone}]
  end

  defp defenders_go(_s, _ctx), do: [{:finish}]

  # The way of one who runs off: straight, or where the terrain is far from that line (the client lowers a moving unit by
  # 2 m at most), in legs of `@leg` or less, each to the terrain there.
  defp legs(world, {x, y, z} = from, {tx, ty, tz} = to) do
    n = max(ceil(Context.distance(from, to) / @leg), 1)

    between =
      for i <- 1..(n - 1)//1,
          part = i / n,
          {lx, ly, lz} = {x + (tx - x) * part, y + (ty - y) * part, z + (tz - z) * part} do
        case Terrain.height_at(world, lx, lz) do
          # (not under the floor of a building)
          ground when is_number(ground) and abs(ground - ly) <= @hollow ->
            {abs(ground - ly), {lx, ground, lz}}

          _ ->
            {0.0, {lx, ly, lz}}
        end
      end

    if Enum.any?(between, fn {off, _} -> off > 1.5 end),
      do: Enum.map(between, &elem(&1, 1)) ++ [to],
      else: [to]
  end

  defp leg_ms(from, to, speed), do: max(round(1000 * Context.distance(from, to) / speed), 1)

  # Where a defender runs to: the plan's point, or that far straight out from the place.
  defp off_to(%{to: {_, _, _} = to}, _from, _place), do: to

  defp off_to(%{distance: d}, {x, y, z}, {px, _, pz}) do
    away = max(:math.sqrt((x - px) ** 2 + (z - pz) ** 2), 0.1)
    {x + (x - px) / away * d, y, z + (z - pz) / away * d}
  end

  defp run_ms(ctx, unit, to, speed) do
    case Context.creature(ctx, unit) do
      %{position: from} -> max(round(1000 * Context.distance(from, to) / speed), 1)
      _ -> 0
    end
  end

  # (its own step last: the others can be ones the quest needs too)
  defp rewards(%{plan: %{objective_id: objective} = plan}, player),
    do: for(id <- Map.get(plan, :also_does, []) ++ [objective], do: {:advance_objective, player, id, 1})

  defp rewards(s, player), do: [{:path_mission, player, s.mission, :complete}]

  # A quest's attackers lie where they fell (the recording shows the last wave's bodies after the victory); those it
  # defended go with the run (designed). Who is alive ends its casts before it goes: the client keeps the visual of a
  # channel whose end it is not told (the Optical Blaster of the Wired Malverine, "Welcoming Committee").
  defp clean_up(%{plan: %{objective_id: objective}} = s, reason),
    do: [
      {:stop_casting, {:alive, {:spawned, :wave}}},
      {:despawn, {:alive, {:spawned, :wave}}},
      {:despawn, {:spawned, :ring}},
      {:signal, :map, {:quest_holdout_ended, objective}, {reason, MapSet.to_list(s.participants)}}
    ]

  # (a Soldier's dead lie where they fell too, with their loot: "Conquer the Yeti" shows the boss's body after "VICTORY!")
  defp clean_up(_s, _reason),
    do: [
      {:stop_casting, {:alive, {:spawned, :wave}}},
      {:despawn, {:alive, {:spawned, :wave}}},
      {:despawn, {:spawned, :ground}},
      {:despawn, {:spawned, :ring}},
      {:despawn, {:spawned, :stand}},
      {:despawn, {:spawned, :defend}}
    ]

  # The beacon goes out of the winners' view where the recording has it so (1743); in 156 and 1572 it stays.
  defp beacon_goes(%{plan: %{beacon_goes?: true}} = s, :success, ctx),
    do: for({guid, unit} <- beacons(s, s.participants, ctx), do: {:hide_from, guid, unit})

  defp beacon_goes(_s, _reason, _ctx), do: []

  defp label(%{plan: %{objective_id: objective, quest_id: quest}}), do: "Quest #{quest} (objective #{objective})"
  defp label(s), do: "Mission #{s.mission}"

  defp telemetry(%{plan: %{objective_id: objective}}), do: %{objective_id: objective}
  defp telemetry(s), do: %{mission_id: s.mission}

  defp ending(s, reason),
    do: %ServerPathSoldierHoldoutEnd{
      path_soldier_event_id: s.plan.event,
      reason: Holdout.result(reason)
    }

  defp status(s, ctx), do: for(p <- watchers(s), do: {:packet, p, status_packet(s, ctx, p)})

  defp status_packet(s, ctx, guid) do
    now = now(ctx)
    {items, all} = Thieves.status(s, ctx)

    %ServerPathSoldierHoldoutStatus{
      path_soldier_event_id: s.plan.event,
      units: for(g <- Context.spawned(ctx, :defend), do: %{unit_id: g, value: 0}) ++ items,
      unit_id: Context.holdout_beacon(ctx, guid, args(ctx)[:beacon], s.plan[:beacons] || []),
      is_boss: if(Holdout.boss_wave?(s.plan, Holdout.row(s.plan, max(s.wave - 1, 0))) and s.wave > 0, do: 1, else: 0),
      mode: Holdout.mode(s.mode),
      delay_time: elapsed_ms(s, now),
      wave_index: wave_index(s),
      max_defend_health: 0.0,
      max_auxiliary_health: all,
      start_time_offset: max(now - s.started_at, 0)
    }
  end

  # What the client reads in the status (WildStar64.exe; GitHub #1823, #1501). The handler
  # 0x1406163a0 keeps `delay_time` as time already run, not time left: a timed kind in Active
  # (PathSoldierEventType 2, 3, 6, 8: the 0x14c mask) takes `now - delay_time` as the clock's start,
  # any other status takes `delay_time` as run at receipt (+4) from that moment (+8). Its
  # `GetElapsedTime` (0x140682f40) is +4 - +8 + now, capped at `GetMaxTime` (0x140616b80): a timed
  # kind's maxEventTime; else initialSpawnTime in InitialDelay, maxTimeBetweenWaves between waves,
  # and from the last wave on (types 0, 1, 5) maxEventTime counted from `start_time_offset` instead.
  # The window shows max - elapsed. So a timed holdout's run is since its start, matching the
  # `:time_up` timer here; another kind's is since its last wave (or its start, before the first).
  # Sending the time to the next wave restarted a timed holdout's clock at every wave and put its
  # zero apart from the real end.
  #
  # Before the first wave of a Soldier's StopTheThieves (type 7) the recording of "Suspect Security Scheme" has an empty window, a
  # red bar without a clock or "Items left", for the 7.5 s till the wave: what the client draws when the time has run out. So the
  # whole of the delay is sent as run.
  defp elapsed_ms(%{wave: 0, plan: %{type: 7} = plan, mission: mission}, _now) when mission != nil, do: Holdout.initial_delay_ms(plan)

  defp elapsed_ms(s, now) do
    since =
      if Holdout.timed?(s.plan) or s.wave == 0,
        do: s.started_at,
        else: Map.get(s, :wave_at, s.started_at)

    max(now - since, 0)
  end

  # `wave_index` is the client's number of the last wave released (`Holdout.wave_number/2`): the client counts the
  # different PathSoldierEventWave numbers up to it for `GetWavesReleased` (0x140616cf0) and for "last wave" (equal to
  # the event's wave count, +0x90). For an event numbered from 0, the count in its place makes the last wave come one
  # early.
  #
  # Before the first wave it is -1, no wave: the client then counts every wave (its
  # comparison is unsigned) and its clock can show the whole event's time, "Next wave in: 2:59" running from
  # the start, as retail recordings do of a quest's ("Defend the Gate") and of the Soldiers' ("Conquer the Yeti" 156,
  # 33, "Battlebot Brawl" 1053, "Training Exercise" 1623). With 0 it would count down initialSpawnTime.
  defp wave_index(%{wave: 0}), do: 0xFFFFFFFF
  defp wave_index(s), do: Holdout.wave_number(s.plan, s.wave)

  defp offset({x, y, z}, d), do: {x + d, y, z}

  # The event's units fight at their own Creature2 level, not the beacon's (a
  # scripted spawn otherwise takes its owner's): the beacon is a world object
  # whose level means nothing. A captured beacon has no Level stat, so it had
  # the template's random placeholder, and Fire in the Sky's (1361) level 5
  # attackers came at 9 and 10 against level 4 Soldiers (bez-450).
  defp own_level(opts, creature_id) do
    case CreatureProperties.level(creature_id) do
      nil -> opts
      level -> Map.put(opts, :level, level)
    end
  end
end
