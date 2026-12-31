defmodule BezgelorWorld.Scripts.Skullcano do
  @moduledoc """
  Skullcano (world 1263, a dungeon): what the bosses' encounter scripts
  (`skullcano.json`, `Script.Encounter`, `Scripts.Skullcano.*`) do not do by themselves.
  Runs once per instance. Research and the label of every value:
  `docs/research/2026-10-12-skullcano.md`, `docs/dungeons/skullcano.md`.

    * starts public event 148 "No Merrier Place Than Hell" (medals by points); Tugga,
      Thunderfoot, Octog and Mordechai are its objectives;
    * the **branch**: when Thunderfoot dies the Molten Chasm (objective 339, the
      Chasm Branch Door) or the Molten Cavern (340, the Cave Branch Door) opens, at random
      (the research does not know how retail chose: guess; `/c script signal
      branch_chasm|branch_cavern` forces it before he dies). The event's phase 1 (chasm)
      or 2 (cavern) brings that path's creatures (`Skullcano.Event`) and its optional objective
      (337 / 338) and challenge (839 / 838) become active;
    * the **Molten Cavern** gauntlet: Chief Kaskalak walks the lava tube (a route of the
      unassigned anchors) when a player is near him and waits for the group; a player more
      than 10 m from him (his Heat Dissipation Field, 31223) gains heat and, after 4 s of it,
      loses 6% of their health a second (Molten Heat, designed: the spell's own
      coefficient is 0); arriving finishes objective 328;
    * the **Molten Chasm** gauntlet: Laveka's fireballs, fissures, totems and the flame
      walls are creatures of the phase; reaching the far end finishes objective 329;
    * Octog's death opens Mordechai's door; Mordechai's engagement starts challenge 841's 600 s;
    * the **challenges**: a death fails 840 (and 838 in the cavern), Tugga eating meat 941,
      a tremor that hit a player on the ground 942, Octog dying with fewer than ten Broken
      Armor 943, a blinded player or an overload that did not blind Mordechai 944, a Dark
      Fireball that hit a player 839; Tugga skipped fails 941 at the end. 943 is veteran's:
      only that fight has the Monkey Mines that give Broken Armor, so on normal it does not
      open and gold is lower by its points;
    * optional objectives with no spell: the Jailors freeing Prisoners (336, three each),
      the Primal Fire Essences (337, `Skullcano.Essence`) and every trash kill towards Kill
      Enemies (5345, designed);
    * **Mordechai's death** completes his objective, earns the timer bonus 3203 within 45
      minutes and completes the event; `instance.completed` is emitted per player when the
      event ends (medal by points: `Definitions`, event 148).
  """
  use BezgelorWorld.Script, map: 1263

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorData.Instances

  @world 1263
  @event 148
  @timer_bonus 3203
  @bonus_minutes 45

  @chasm 339
  @cavern 340
  @obj_thunderfoot 322
  @obj_octog 323
  @obj_mordechai 324
  @obj_chasm_crossed 329
  @obj_escort 328
  @obj_jailors 336
  @obj_essences 337
  @obj_nodes 338
  @obj_cavern_heat 838
  @obj_laveka 839
  @obj_deathless 840
  @obj_time 841
  @obj_tugga_diet 941
  @obj_jump 942
  @obj_bosun 943
  @obj_starin 944
  @obj_kill_enemies 5345
  # Its points (the client's row): what gold is less on normal, where it does not open.
  @bosun_points 300
  @challenges [838, 839, 840, 841, 941, 942, 943, 944]

  @kaskalak [33_452, 24_788]
  @chasm_door 24_695
  @cave_door 24_694
  @mordechai_door 32_943
  @dark_fireball [31_067, 39_422]

  # Kaskalak: walking speed, how close the group must be for him to move on, the field.
  @kaskalak_speed 3.5
  @follow_range 30.0
  @field_range 10.0
  @start_range 15.0
  @heat_grace_s 4
  @heat_share 0.06
  @arrive_range 6.0
  @chasm_end_range 25.0
  @tick_ms 1_000

  @doc "The public event."
  def public_event, do: @event

  @doc """
  Shared Holo-Crypt for this run. Reloaded (2015-09-28) places crypts near
  Thunderfoot and Octog; `HoloCrypt` cites the unlock outside Mordechai on entry.
  WL50130/50138 are within 4 m of prp_holocrypt_000.m3 props 7012020/7012036.
  Unlocking on engagement is a guess, as is WL48261 on the approach from
  WL50959/60, 65 m from Mordechai and 131 m from the pit.
  """
  def checkpoint(%{crypt: :terraformer}),
    do: crypt({-852.3, -693.5, -460.27}, -36.5, "Terraformer entrance")

  def checkpoint(%{crypt: stage}) when stage in [:octog, :octog_down],
    do: crypt({-586.3, -870.32, -1030.26}, 88.2, "Bosun Octog")

  def checkpoint(%{crypt: :thunderfoot}), do: crypt({177.43, -920.94, -453.61}, 0.0, "Thunderfoot")
  def checkpoint(_), do: nil

  defp crypt(position, degrees, label) do
    rotation = {degrees * :math.pi() / 180, 0.0, 0.0}
    {:ok, %{world_id: @world, position: position, rotation: rotation}, label}
  end

  @impl true
  def on_load(ctx) do
    instance = Context.instance(ctx)
    difficulty = (instance && instance[:difficulty]) || 0

    state = %{
      difficulty: difficulty,
      started_at: now(ctx),
      lost: MapSet.new(),
      deaths: 0,
      complete: false,
      crypt: nil,
      branch: nil,
      forced: nil,
      tugga: false,
      gauntlet: nil,
      escort: %{started: false, index: 1, moving: false},
      returning: MapSet.new(),
      heat: %{}
    }

    Logger.info("[Dungeon] Skullcano started (difficulty #{difficulty}, #{inspect(instance && instance.owner)})", zone_id: @world)

    {[{:public_event, :start, @event}] ++ normal_medal(difficulty) ++ door_spawns(), state}
  end

  # "Bury the Bosun" (943) wants ten Broken Armor, which only the Monkey Mines give, and those are the veteran fight's:
  # on normal it is not opened, and gold is the event's less its points, so gold can be had there as on veteran
  # (docs/design/designed-values.md, "Skullcano").
  defp normal_medal(1), do: []

  defp normal_medal(_) do
    gold =
      case BezgelorWorld.PublicEvent.Definitions.get(@event) do
        %{thresholds: [b, s, g]} -> [{:public_event, :thresholds, @event, [b, s, g - @bosun_points]}]
        _ -> []
      end

    [{:public_event, :deactivate, @event, @obj_bosun} | gold]
  end

  defp challenges(1), do: @challenges
  defp challenges(_), do: List.delete(@challenges, @obj_bosun)

  # -- signals ---------------------------------------------------------------------------------

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), data, state(ctx), ctx)

  defp boss(%{"boss" => boss}), do: boss
  defp boss(%{boss: boss}), do: to_string(boss)
  defp boss(_), do: nil

  defp signal("boss_engaged", data, state, ctx) do
    case boss(data) do
      "thunderfoot" when is_nil(state.crypt) and not state.complete ->
        {[], %{state | crypt: :thunderfoot}}

      "octog" when state.crypt == :thunderfoot and state.gauntlet == :done and not state.complete ->
        {[], %{state | crypt: :octog}}

      "mordechai" ->
        Logger.info("[Dungeon] Skullcano: Mordechai engaged (challenge 841 runs)", zone_id: @world)
        state = if state.crypt == :octog_down, do: %{state | crypt: :terraformer}, else: state
        {ensure_active(ctx, @obj_time), state}

      _ ->
        {[], state}
    end
  end

  defp signal("boss_down", data, state, ctx) do
    case boss(data) do
      "tugga" -> {[], %{state | tugga: true}}
      "thunderfoot" -> thunderfoot_down(state, ctx)
      "octog" -> octog_down(state, ctx)
      "mordechai" -> finish(state, ctx)
      _ -> {[], state}
    end
  end

  defp signal("meat_eaten", _data, state, ctx), do: fail(state, @obj_tugga_diet, "Tugga ate meat", ctx)

  defp signal("tremor_hit", _data, state, ctx), do: fail(state, @obj_jump, "Seismic Tremor hit a player on the ground", ctx)

  defp signal("octog_down", %{"stacks" => stacks} = data, %{difficulty: 1} = state, ctx) do
    goal = data["goal"] || 10
    if stacks >= goal, do: {[], state}, else: fail(state, @obj_bosun, "Octog died with #{stacks} Broken Armor (#{goal} wanted)", ctx)
  end

  defp signal("blinded", _data, state, ctx), do: fail(state, @obj_starin, "a player was blinded by the Terraformer", ctx)
  defp signal("overload_missed", _data, state, ctx), do: fail(state, @obj_starin, "Mordechai was not blinded by an overload", ctx)

  defp signal("essence", _data, state, _ctx), do: {[{:public_event, :advance, @event, @obj_essences, 1}], state}

  defp signal("branch_chasm", _data, state, ctx), do: force(state, :chasm, ctx)
  defp signal("branch_cavern", _data, state, ctx), do: force(state, :cavern, ctx)

  defp signal(_name, _data, state, _ctx), do: {[], state}

  # -- the branch ---------------------------------------------------------------------------------

  defp thunderfoot_down(state, ctx) do
    {branch_actions, state} = choose(state, state.forced || Enum.random([:chasm, :cavern]), ctx)
    {ensure(ctx, @obj_thunderfoot) ++ branch_actions, state}
  end

  # A GM forcing the path: before Thunderfoot dies it picks it, after it (no branch yet) it opens it now.
  defp force(%{branch: nil} = state, branch, ctx) do
    if objective_status(ctx, @obj_thunderfoot) == :succeeded do
      choose(state, branch, ctx)
    else
      Logger.info("[Dungeon] Skullcano: the branch will be the #{branch} (GM)", zone_id: @world)
      {[], %{state | forced: branch}}
    end
  end

  defp force(state, _branch, _ctx), do: {[], state}

  defp choose(%{branch: nil} = state, branch, ctx) do
    {objective, door, optional, challenge} =
      case branch do
        :chasm -> {@chasm, @chasm_door, @obj_essences, @obj_laveka}
        :cavern -> {@cavern, @cave_door, @obj_nodes, @obj_cavern_heat}
      end

    Logger.info("[Dungeon] Skullcano: the #{branch} path opens", zone_id: @world)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Skullcano", mechanic: "branch", outcome: to_string(branch)})

    actions =
      ensure(ctx, objective) ++
        [door(door, :open), {:public_event, :activate, @event, optional}, {:public_event, :activate, @event, challenge}, {:timer, :tick, @tick_ms}]

    {actions, %{state | branch: branch, gauntlet: :running, crypt: :thunderfoot}}
  end

  defp choose(state, _branch, _ctx), do: {[], state}

  defp octog_down(state, ctx) do
    actions = ensure(ctx, @obj_octog) ++ [door(@mordechai_door, :open)]

    case state do
      %{crypt: stage, gauntlet: :done, complete: false} when stage in [:thunderfoot, :octog] ->
        {actions ++ [{:timer, :tick, @tick_ms}], %{state | crypt: :octog_down}}

      _ ->
        {actions, state}
    end
  end

  # -- timers: the gauntlets ------------------------------------------------------------------------

  @impl true
  def on_timer(:tick, _data, ctx) do
    state = state(ctx)

    case state do
      %{gauntlet: :running, branch: :cavern} -> cavern_tick(state, ctx)
      %{gauntlet: :running, branch: :chasm} -> chasm_tick(state, ctx)
      %{crypt: :octog_down, complete: false} -> room_tick(state, ctx)
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # 372 and 376 have no script. Approximate TG8218 by live entry within
  # 15 m of WL18093 (objective 376), short of the door 20 m away.
  defp room_tick(state, ctx) do
    if Context.players_in_range(ctx, {-787.34, -692.7, -457.93}, 15.0) == [] do
      {[{:timer, :tick, @tick_ms}], state}
    else
      {[], %{state | crypt: :terraformer}}
    end
  end

  defp chasm_tick(state, ctx) do
    {x, y, z} = list_to_tuple(route(:chasm_end))

    if Enum.any?(Context.players_in_range(ctx, {x, y, z}, @chasm_end_range), & &1.alive?) do
      Logger.info("[Dungeon] Skullcano: the Molten Chasm is crossed", zone_id: @world)
      {ensure(ctx, @obj_chasm_crossed), %{state | gauntlet: :done}}
    else
      {[{:timer, :tick, @tick_ms}], state}
    end
  end

  defp cavern_tick(state, ctx) do
    kaskalak = Enum.find_value(@kaskalak, fn id -> Enum.find(Context.creatures(ctx, id), & &1.alive?) end)
    players = Enum.filter(Context.players(ctx), & &1.alive?)
    route = Enum.map(route(:cavern), &list_to_tuple/1)

    case kaskalak do
      nil ->
        {[{:timer, :tick, @tick_ms}], state}

      %{guid: guid, position: position} ->
        # A wipe can leave Kaskalak hundreds of metres down the tube. Let
        # returning players reach his field before resuming their heat timer.
        rejoined = for p <- players, Context.distance(p.position, position) <= @field_range, do: p.guid
        state = %{state | returning: Enum.reduce(rejoined, state.returning, &MapSet.delete(&2, &1))}
        near = Enum.any?(players, &(Context.distance(&1.position, position) <= @follow_range))
        started = state.escort.started or Enum.any?(players, &(Context.distance(&1.position, position) <= @start_range))

        # He has reached the furthest waypoint he stands at (he may be moved past some: a GM, a knockback).
        reached =
          route
          |> Enum.with_index()
          |> Enum.filter(fn {point, _} -> Context.distance(position, point) <= @arrive_range end)
          |> Enum.map(&elem(&1, 1))
          |> Enum.max(fn -> -1 end)

        index = max(state.escort.index, reached + 1)
        escort = %{state.escort | index: index, moving: state.escort.moving and index == state.escort.index}
        target = Enum.at(route, index)

        cond do
          target == nil ->
            Logger.info("[Dungeon] Skullcano: Chief Kaskalak has led the group through the Molten Cavern", zone_id: @world)
            {ensure(ctx, @obj_escort) ++ [{:stop, guid}], %{state | gauntlet: :done, heat: %{}, escort: %{escort | started: true}}}

          not started ->
            {[{:timer, :tick, @tick_ms}], state}

          near and not escort.moving ->
            {heat_actions, heat} = heat(state, players, position)
            {[{:move_to, guid, target, @kaskalak_speed}, {:timer, :tick, @tick_ms}] ++ heat_actions, %{state | heat: heat, escort: %{escort | started: true, moving: true}}}

          not near and escort.moving ->
            {heat_actions, heat} = heat(state, players, position)
            {[{:stop, guid}, {:timer, :tick, @tick_ms}] ++ heat_actions, %{state | heat: heat, escort: %{escort | started: true, moving: false}}}

          true ->
            {heat_actions, heat} = heat(state, players, position)
            {[{:timer, :tick, @tick_ms}] ++ heat_actions, %{state | heat: heat, escort: %{escort | started: true}}}
        end
    end
  end

  # The heat of the cavern: outside Kaskalak's field a second at a time; past the grace, a share of the health.
  defp heat(state, players, kaskalak_position) do
    # The tube runs west from WL18273. Keep returning players east of
    # Kaskalak's initial follow range clear of the heat at Thunderfoot.
    [[start_x, _, _] | _] = route(:cavern)

    Enum.reduce(players, {[], %{}}, fn p, {actions, heat} ->
      {x, _, _} = p.position
      exposed = p.guid not in state.returning and x <= start_x + @follow_range and
                  Context.distance(p.position, kaskalak_position) > @field_range
      seconds = if exposed, do: Map.get(state.heat, p.guid, 0) + 1, else: 0

      if seconds > @heat_grace_s and p.max_health do
        {actions ++ [{:hurt, p.guid, max(trunc(p.max_health * @heat_share), 1), nil}], Map.put(heat, p.guid, seconds)}
      else
        {actions, Map.put(heat, p.guid, seconds)}
      end
    end)
  end

  # -- deaths --------------------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player} = player, _killer, ctx) do
    state = %{state(ctx) | deaths: state(ctx).deaths + 1}
    Logger.info("[Dungeon] Skullcano: #{player.name} died (#{state.deaths} deaths)", zone_id: @world)
    {deathless, state} = fail(state, @obj_deathless, "#{player.name} died", ctx)

    {heat, state} =
      if state.branch == :cavern and state.gauntlet == :running do
        state = %{state | returning: MapSet.put(state.returning, player.guid)}
        fail(state, @obj_cavern_heat, "#{player.name} died in the Molten Cavern", ctx)
      else
        {[], state}
      end

    {deathless ++ heat, state}
  end

  def on_unit_death(%{type: :creature, creature_id: id}, _killer, _ctx) do
    cond do
      trash?(id) -> [{:public_event, :advance, @event, @obj_kill_enemies, 1}] ++ jailor_credit(id)
      true -> :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # A Jailor's death frees its prisoners: three objective credits (designed; the Jailor script tells the prisoners).
  defp jailor_credit(id) when id in [24_510, 24_908], do: [{:public_event, :advance, @event, @obj_jailors, 3}]
  defp jailor_credit(_id), do: []

  @doc "Creature2 ids of the dungeon's trash (the spawns with a `pack`, both difficulties)."
  def trash_ids do
    for %{"pack" => _, "creature_id" => ids} <- (Instances.for_world(@world) || %{})["spawns"] || [],
        id <- if(is_map(ids), do: Map.values(ids), else: [ids]),
        into: MapSet.new(),
        do: id
  end

  defp trash?(id), do: MapSet.member?(trash_ids(), id)

  # -- challenges from creature spells --------------------------------------------------------------

  @impl true
  def on_creature_spell(_caster, spell4_id, hit, ctx) do
    players = Enum.filter(hit, &(Context.player(ctx, &1) != nil))

    cond do
      players == [] -> :ok
      spell4_id in @dark_fireball -> fail(state(ctx), @obj_laveka, "struck by Laveka", ctx)
      true -> :ok
    end
  end

  # -- the end: Mordechai down ------------------------------------------------------------------------

  defp finish(state, ctx) do
    elapsed = now(ctx) - state.started_at
    in_time? = elapsed <= @bonus_minutes * 60_000

    Logger.info("[Dungeon] Skullcano cleared in #{div(elapsed, 1000)} s (timer bonus #{in_time?}, #{state.deaths} deaths)", zone_id: @world)

    # (Tugga is optional: without him the diet challenge is not earned)
    {diet, state} = if state.tugga, do: {[], state}, else: fail(state, @obj_tugga_diet, "Tugga was not killed", ctx)

    actions =
      diet ++
        ensure(ctx, @obj_mordechai) ++
        [{:public_event, :advance, @event, @obj_time, 1}] ++
        if(in_time?, do: [{:public_event, :advance, @event, @timer_bonus, 1}], else: []) ++
        [{:public_event, :complete, @event, :success}, {:cancel_timers}]

    {actions, %{state | complete: true, gauntlet: :done}}
  end

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    s = state(ctx)
    {world, _} = Context.zone(ctx)
    event = BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event]
    points = if event, do: BezgelorWorld.PublicEvent.medal_points(event), else: 0
    medal = if event && result == :success, do: BezgelorWorld.PublicEvent.medal_tier(event, 0), else: 0
    won = MapSet.difference(MapSet.new(challenges(s.difficulty)), s.lost) |> MapSet.size()

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: world,
        difficulty: Encounter.difficulty(ctx),
        duration_s: div(now(ctx) - s.started_at, 1000),
        medal: medal,
        medal_points: points,
        deaths: s.deaths,
        challenges: won,
        outcome: to_string(result)
      })
    end

    Logger.info("[Dungeon] Skullcano event finished: #{result}, medal #{medal} (#{points} points), #{s.deaths} deaths", zone_id: world)

    # A run that came in by the group finder is over: MatchFinished to the members (a no-op for a run by command).
    [{:match, :finish, if(result == :success, do: :success, else: :failure)}, {:cancel_timers}]
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # -- the event's objectives ---------------------------------------------------------------------------

  # A main objective done whatever the order the group took: activated if it wasn't, then completed.
  defp ensure(ctx, objective) do
    case objective_status(ctx, objective) do
      :succeeded -> []
      :active -> [{:public_event, :advance, @event, objective, 1}]
      _ -> [{:public_event, :activate, @event, objective}, {:public_event, :advance, @event, objective, 1}]
    end
  end

  defp ensure_active(ctx, objective) do
    case objective_status(ctx, objective) do
      status when status in [:active, :succeeded, :failed] -> []
      _ -> [{:public_event, :activate, @event, objective}]
    end
  end

  defp objective_status(ctx, objective) do
    with %{} = event <- BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event],
         %{status: status} <- event.objectives[objective],
         do: status,
         else: (_ -> nil)
  end

  # A medal objective lost (once): the event fails the objective, the stream hears of it.
  defp fail(state, objective, reason, ctx) do
    if MapSet.member?(state.lost, objective) or state.complete do
      {[], state}
    else
      Logger.info("[Dungeon] Skullcano: challenge #{objective} lost: #{reason}", zone_id: @world)

      Bezgelor.Events.emit(:encounter_mechanic, %{
        character_id: nil,
        name: "Skullcano",
        mechanic: "challenge #{objective}",
        outcome: "failed"
      })

      _ = ctx
      {[{:public_event, :fail, @event, objective}], %{state | lost: MapSet.put(state.lost, objective)}}
    end
  end

  # -- the doors and the route ----------------------------------------------------------------------------

  defp doors do
    case Instances.for_world(@world) do
      %{"doors" => doors} -> doors
      _ -> []
    end
  end

  defp door(id, state), do: {:door, {:spawned, {:door, id}}, state}

  defp door_spawns do
    for %{"creature_id" => id, "position" => [x, y, z]} = d <- doors() do
      {:spawn, id, {x / 1, y / 1, z / 1}, door: true, tag: {:door, id}, yaw: (d["yaw"] || 0) / 1 * :math.pi() / 180}
    end
  end

  # `routes` of the instance data: the cavern's walk and where the chasm ends (derived anchors, the order a guess).
  defp route(key) do
    case Instances.for_world(@world) do
      %{"routes" => %{"cavern" => %{"points" => cavern}, "chasm_end" => %{"position" => chasm_end}}} ->
        if key == :cavern, do: cavern, else: chasm_end

      _ ->
        []
    end
  end

  defp list_to_tuple([x, y, z]), do: {x / 1, y / 1, z / 1}

  @doc "Kaskalak's route and where the chasm ends (for the tests)."
  def routes, do: %{cavern: Enum.map(route(:cavern), &list_to_tuple/1), chasm_end: list_to_tuple(route(:chasm_end))}
end

defmodule BezgelorWorld.Scripts.Skullcano.Event do
  @moduledoc """
  Public event 148 of Skullcano: the phase of the path the group took brings that
  path's creatures into the world (`Scripts.Expedition.phase_actions/3` with the instance's
  difficulty): phase 1, the Molten Chasm (the event's `succeeded:339`), phase 2, the Molten
  Cavern (`succeeded:340`).
  """
  use BezgelorWorld.Script, public_event: 148

  alias BezgelorWorld.Scripts.Expedition
  alias BezgelorWorld.Script.Context

  @impl true
  def on_public_event_phase(phase, ctx) when phase in [1, 2] do
    difficulty = if ((Context.instance(ctx) || %{})[:difficulty] || 0) == 1, do: :veteran, else: :normal
    Expedition.phase_actions(1263, phase, difficulty)
  end

  def on_public_event_phase(_phase, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.Skullcano.Jailor do
  @moduledoc """
  The Redmoon Jailors (24510 / 24908), whose Enslave tether makes the three Redmoon
  Prisoners of their pack attack (the research: wildstaronline-archive Skullcano). Here the
  prisoners within 25 m of the Jailor turn on his target when he is pulled
  (`Skullcano.Prisoner`), and are freed (and objective 336 advances by three) when he dies.
  """
  use BezgelorWorld.Script, creature: [24_510, 24_908]

  @prisoners [24_507, 24_508, 24_509, 24_905, 24_906, 24_907]

  @impl true
  def on_enter_combat(target, ctx) do
    case owner(ctx) do
      %{position: position} ->
        for id <- @prisoners, do: {:signal, {:creature_id, id}, :enslave, %{position: position, target: target}}

      _ ->
        :ok
    end
  end

  @impl true
  def on_death(_killer, ctx) do
    case owner(ctx) do
      %{position: position} -> for id <- @prisoners, do: {:signal, {:creature_id, id}, :freed, %{position: position}}
      _ -> :ok
    end
  end
end

defmodule BezgelorWorld.Scripts.Skullcano.Prisoner do
  @moduledoc "A Redmoon Prisoner (24507-24509, veteran 24905-24907): peaceful until its Jailor is pulled, hostile while he lives, free when he dies."
  use BezgelorWorld.Script, creature: [24_507, 24_508, 24_509, 24_905, 24_906, 24_907]

  alias BezgelorWorld.Script.Context

  @hostile 390
  @friendly 219
  @near 25.0
  @enslaved_ms 60_000

  @impl true
  def on_signal(:enslave, %{position: position, target: target}, ctx) do
    if near?(ctx, position), do: [{:set_faction, :self, @hostile}, {:fixate, :self, target, @enslaved_ms}], else: :ok
  end

  def on_signal(:freed, %{position: position}, ctx) do
    if near?(ctx, position), do: [{:evade, :self}, {:set_faction, :self, @friendly}, {:timer, :go, 6_000}], else: :ok
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer(:go, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok

  # Seen from above: a Jailor hovers, and his corpse comes to rest on the floor under him (Zone.CorpseFall).
  defp near?(ctx, {x, _, z}) do
    case owner(ctx) do
      %{position: {mx, _, mz}, alive?: true} -> Context.distance({mx, 0.0, mz}, {x, 0.0, z}) <= @near
      _ -> false
    end
  end
end

defmodule BezgelorWorld.Scripts.Skullcano.Essence do
  @moduledoc """
  A Primal Fire Essence (Creature2 51861, objective 337): a player who comes within 4 m
  of it gathers it (the client's "jump through it" is not read: guess, the same
  stand-in as the tutorial's Primal Manifestations).
  """
  use BezgelorWorld.Script, creature: 51_861, range: 4.0

  @impl true
  def on_load(_ctx), do: {[{:set_flags, :self, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, :self, false}], %{}}

  @impl true
  def on_enter_range(player, _ctx) do
    if player.alive?, do: [{:signal, :map, "essence", %{}}, {:despawn, :self}], else: :ok
  end
end

defmodule BezgelorWorld.Scripts.Skullcano.FlameWall do
  @moduledoc """
  The Molten Chasm's Flame Walls (Creature2 39137 / 39191): they cast Flame Wall (Spell4
  41285, 30 m x 6 m, a 60 s channel) and sweep 40 m back and forth along the field (the place
  and the length are guesses).
  """
  use BezgelorWorld.Script, creature: [39_137, 39_191]

  @flame_wall 41_285
  @sweep 40.0
  @speed 2.5

  @impl true
  def on_load(ctx) do
    case owner(ctx) do
      %{position: {x, y, z}} ->
        {[
           {:set_flags, :self, %{invulnerable: true, passive: true}},
           {:auto_attack, :self, false},
           {:cast, :self, @flame_wall, :self},
           {:patrol, :self, [{x, y, z}, {x, y, z + @sweep}], speed: @speed, mode: :back_and_forth},
           {:timer, :recast, 58_000}
         ], %{}}

      _ ->
        {[], %{}}
    end
  end

  @impl true
  def on_timer(:recast, _data, _ctx), do: [{:cast, :self, @flame_wall, :self}, {:timer, :recast, 58_000}]
  def on_timer(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.Skullcano.Kaskalak do
  @moduledoc "Chief Kaskalak (33452 / 24788), the Molten Cavern's guide: he fights nobody and cannot be hurt; the map script walks him (`Scripts.Skullcano`)."
  use BezgelorWorld.Script, creature: [33_452, 24_788]

  @impl true
  def on_load(_ctx), do: {[{:set_flags, :self, %{invulnerable: true, passive: true}}, {:auto_attack, :self, false}], %{}}
end
