defmodule BezgelorWorld.Scripts.UltimateProtogames do
  @moduledoc """
  The Ultimate Protogames (world 2980, a level 50 dungeon, the client only queues it as Prime): the game show.
  Runs once per instance. Research and the label of every value: `docs/research/2026-10-12-ultimate-protogames.md`,
  `docs/dungeons/ultimate-protogames.md`, the instance data `ultimate-protogames.json` (`routes.rooms`) and
  `public_event_dungeons.json` (event 594).

    * the group starts in the **lobby** with a Start Button (Creature2 65900, objective 3250); activating it begins the run
      (the signal `"start"` does too: GM, tests);
    * a **run** is six rooms. Rooms 2, 4 and 6 are the boss rooms: Slimy Feast, Bev-O-Rage, then Hut-Hut (`routes.order`'s
      order); rooms 1, 3 and 5 are drawn one from each of three groups of the event rooms that are built (`routes.order`; `Application` env
      `:protogames_event_rooms` fixes the draw, the boss rooms then in the data's order, for tests and GMs);
    * a **room** (`Rooms`' data) is a start position, waves of creatures (timed, or each after the one before is down),
      bosses (the phase of the instance spawns), a way to be done (the boss down, the waves cleared, a timer, a kill count)
      and the **rules** that the client's optional and challenge objectives become: `within` (a clock between two moments),
      `no_death`, `hits` (a spell must not hit a player more than `max` times; with `ms`, only in that time after the
      moment `from`), `wave_unhurt` (a wave cleared without one of the spells hitting a player), `kills` (n of a kind, in a window), `event`
      (something a boss or the room reports, counted or forbidden), `lifetime` (a creature of a wave must not outlive `ms`
      from its wave's arrival), `health_low` (each of its creatures stands at `pct` percent of its health or less at one
      moment, before one of them is destroyed) and `unbuilt` (failed when the room begins, so that no
      points are given for what is not built);
    * between rooms the group is put at the next start after the loot time (20 s); the room begins when a living player
      steps out of the starter ring (`routes.transfer.ring_m` around the start), checked from 6 s after arrival; the turnstile
      objectives ("Go to the Next Event!") count the transfers;
    * the **score** is the medal points of event 594 (`points` of its definition: a room 1000, a boss room 1500, an optional
      500, a challenge 250; all designed); the last room's end completes the event and puts an exit portal beside its start.
  """
  use BezgelorWorld.Script, map: 2980

  require Logger

  alias BezgelorData.Instances
  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.Expedition

  @world 2980
  @event 594
  @start_objective 3250
  @start_button 65_900
  @level 50
  @hostile 1322
  @catch_up_m 300.0
  @catch_up_looks_ms [2_000, 6_000]
  @regroup_ms 15_000
  @ring_check_ms 1_000
  @boss_gap_ms 4_000
  @fast_wave_ms 30_000
  @big_crate 62_549
  @tanks [62_542, 62_543, 62_546]
  # How often a `health_low` rule looks at its creatures (ours).
  @health_low_ms 500
  @tank_fast_ms 60_000
  @big_crate_fast_ms 60_000
  @veggie 62_674
  @veggie_fast_ms 45_000

  @doc "The public event."
  def public_event, do: @event

  @doc "The data of the instance (`routes.rooms`, `routes.order`)."
  def routes, do: (Instances.for_world(@world) || %{})["routes"] || %{}

  @doc """
  The six rooms of a run: three event rooms, one drawn from each of `routes.order.event_groups` in turn (a pool given
  draws three from it instead), between the boss rooms, which come in the data's order (Slimy Feast, Bev-O-Rage,
  Hut-Hut). The `:protogames_event_rooms` env fixes the event rooms.
  """
  def plan(pool \\ nil) do
    order = routes()["order"]
    bosses = order["boss_rooms"]

    events =
      case Application.get_env(:bezgelor_world, :protogames_event_rooms) do
        keys when is_list(keys) and keys != [] -> Enum.map(keys, &to_string/1)
        _ when is_list(pool) -> Enum.take_random(pool, 3)
        _ -> draw(order)
      end

    [e1, e2, e3] = Enum.take(events ++ events, 3)
    [e1, Enum.at(bosses, 0), e2, Enum.at(bosses, 1), e3, Enum.at(bosses, 2)]
  end

  # One event room from each group, the built ones only; without groups, three from the pool.
  defp draw(%{"event_groups" => [_, _, _] = groups} = order) do
    pool = order["event_pool"] || []
    Enum.map(groups, fn group -> group |> Enum.filter(&(&1 in pool)) |> Enum.random() end)
  end

  defp draw(order), do: Enum.take_random(order["event_pool"] || [], 3)

  # -- load ------------------------------------------------------------------------------------

  @impl true
  def on_load(ctx) do
    instance = Context.instance(ctx)
    difficulty = (instance && instance[:difficulty]) || 0

    state = %{
      difficulty: difficulty,
      started_at: now(ctx),
      run_at: nil,
      rooms: [],
      index: -1,
      room: nil,
      complete: false,
      deaths: 0,
      results: []
    }

    Logger.info("[Dungeon] Ultimate Protogames started (difficulty #{difficulty}, #{inspect(instance && instance.owner)})", zone_id: @world)
    {[{:public_event, :start, @event}], state}
  end

  # -- the Start Button -----------------------------------------------------------------------------

  @impl true
  def on_activate(player, %{creature_id: @start_button} = _unit, kind, ctx) when kind in [:activate, :plain, :interact] do
    s = state(ctx)

    if s.index == -1 and not s.complete do
      Logger.info("[Dungeon] Ultimate Protogames: #{player.name} pressed the Start Button")
      begin_run(s, ctx)
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # -- coming back -----------------------------------------------------------------------------------

  # Whoever enters once the run has begun is put where the group is: at the start of the room under way. The portal puts
  # them in the lobby and a login where they left, which can be a room that the group has moved on from. The rooms are
  # islands kilometers apart that only the script's transfers reach, and the Start Button is gone, so neither leads on.
  # After the end it is still the last room: its drops and the exit portal are there.
  @impl true
  def on_add_to_map(%{type: :player, guid: guid, name: name, position: position}, ctx) do
    s = state(ctx)

    case catch_up(s, position) do
      nil ->
        :ok

      start ->
        Logger.info("[Dungeon] Ultimate Protogames: #{name} is put in the group's room, #{s.room.key}", zone_id: @world)
        [{:push, guid, start} | for(ms <- @catch_up_looks_ms, do: {:timer, {:catch_up, guid, ms}, ms})]
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  # The start of the room under way for a player who is far from it, nil for one who is in that room (its bosses
  # stand up to 186 m from the start).
  defp catch_up(%{room: %{cfg: %{"start" => [x, y, z]}}}, position) do
    start = {x / 1, y / 1, z / 1}
    if Context.distance(position, start) > @catch_up_m, do: start
  end

  defp catch_up(_state, _position), do: nil

  # What a room that is left half-way takes with it.
  defp leave_room(%{done: false, cfg: cfg, waves_spawned: waves}) do
    tags = for(n <- 1..waves//1, do: wave_tag(n - 1)) ++ for %{"phase" => phase} <- cfg["bosses"] || [], do: :"phase_#{phase}"
    for tag <- tags, do: {:despawn, {:spawned, tag}}
  end

  defp leave_room(_room), do: []

  # -- signals ---------------------------------------------------------------------------------------

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), data, state(ctx), ctx)

  defp boss(%{"boss" => boss}), do: boss
  defp boss(%{boss: boss}), do: to_string(boss)
  defp boss(_), do: nil

  defp signal("start", _data, %{index: -1, complete: false} = s, ctx), do: begin_run(s, ctx)

  # A tester's way to any room, since a run draws only some of them: `/c script signal room hms_phineas` (GM). The room
  # takes the place of the one under way, Hut-Hut's that of the last one; without a run, one begins there.
  defp signal("room", data, %{complete: false} = s, ctx) do
    key = boss(data)

    if key && room_cfg(key) do
      rooms = if s.rooms == [], do: plan(), else: s.rooms
      index = if key == List.last(rooms), do: length(rooms) - 1, else: max(s.index, 0)
      Logger.info("[Dungeon] Ultimate Protogames: a tester goes to #{key}", zone_id: @world)
      left = leave_room(s.room)
      s = %{s | rooms: List.replace_at(rooms, index, key), run_at: s.run_at || now(ctx)}
      {actions, s} = go_to(s, ctx, index)
      {[{:cancel_timers} | left] ++ actions, s}
    else
      {[], s}
    end
  end

  defp signal("boss_engaged", data, %{room: %{done: false} = room} = s, ctx) do
    id = boss(data)
    room = put_in(room, [:engage_t, id], now(ctx))
    start_clocks(%{s | room: room}, ctx, "engage:" <> to_string(id))
  end

  defp signal("boss_reset", data, %{room: %{done: false} = room} = s, _ctx) do
    id = boss(data)
    room = update_in(room.engage_t, &Map.delete(&1, id))
    {[], %{s | room: close_windows(room, "engage:" <> to_string(id))}}
  end

  defp signal("boss_down", data, %{room: %{done: false} = room} = s, ctx) do
    id = boss(data)
    t = now(ctx)
    Logger.info("[Dungeon] Ultimate Protogames: #{id} is down (room #{room.key})", zone_id: @world)
    s = %{s | room: %{room | down_t: Map.put(room.down_t, id, t)}}

    {a1, s} = reach(s, ctx, "boss:" <> to_string(id))
    {a2, s} = event(s, ctx, "#{id}_down")
    {a3, s} = if id == "ruffles", do: event(s, ctx, "ruffles_down"), else: {[], s}
    {a4, s} = after_boss(s, ctx)
    {a1 ++ a2 ++ a3 ++ a4, s}
  end

  defp signal("mechanic", data, %{room: %{done: false}} = s, ctx), do: event(s, ctx, to_string(data["event"] || data[:event]))
  defp signal(_name, _data, s, _ctx), do: {[], s}

  # -- timers ----------------------------------------------------------------------------------------

  @impl true
  def on_timer({:arrive, index}, _data, ctx) do
    case state(ctx) do
      %{index: ^index, complete: false, room: %{done: true} = room} = s ->
        cond do
          Map.has_key?(room, :rules) -> :ok
          left_ring?(room.cfg, ctx) -> begin_room(s, ctx)
          true -> {[{:timer, {:arrive, index}, @ring_check_ms}], s}
        end

      _ ->
        :ok
    end
  end

  def on_timer({:next, index}, _data, ctx), do: transfer(state(ctx), ctx, index)
  def on_timer({:wave, index, n}, _data, ctx), do: guard(state(ctx), index, &spawn_wave(&1, ctx, n))
  def on_timer({:next_boss, index}, _data, ctx), do: guard(state(ctx), index, &spawn_boss(&1, ctx))
  def on_timer({:within, index, id}, _data, ctx), do: guard(state(ctx), index, &within_expired(&1, ctx, id))
  def on_timer({:hits_over, index, id, start}, _data, ctx), do: guard(state(ctx), index, &hits_over(&1, id, start))
  def on_timer({:lifetime, index, id, n}, _data, ctx), do: guard(state(ctx), index, &lifetime_expired(&1, ctx, id, n))
  def on_timer({:health_low, index}, _data, ctx), do: guard(state(ctx), index, &health_low(&1, ctx))
  def on_timer({:room_time, index}, _data, ctx), do: guard(state(ctx), index, &finish_room(&1, ctx, true))
  def on_timer({:room_fail, index}, _data, ctx), do: guard(state(ctx), index, &finish_room(&1, ctx, false))
  def on_timer({:regroup, index}, _data, ctx), do: guard(state(ctx), index, &regroup(&1, ctx))

  # The move of `on_add_to_map/2` goes out as the client's loading screen ends, and a client can lose it there. So two
  # looks: at 2 s for a client that has acknowledged the move and walks elsewhere, at 6 s for one that has not (until
  # then the server holds its movement, `Teleport.relocate_hold_ms/0`, and sees the player where it was put).
  def on_timer({:catch_up, guid, _ms}, _data, ctx) do
    with %{position: position} <- Context.player(ctx, guid),
         start when start != nil <- catch_up(state(ctx), position) do
      [{:push, guid, start, loading_screen: true}]
    else
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @doc """
  Whether the room can begin: a living player stands outside the starter ring (`routes.transfer.ring_m` around the room's
  start), or no living player is in the zone. "Someone ran out of the circle and started it" (a 2016 run of Hut-Hut,
  https://www.youtube.com/watch?v=eZsj02Rm_NA at 36:44).
  """
  def left_ring?(%{"start" => [x, y, z]}, ctx) do
    ring = routes()["transfer"]["ring_m"] || 10
    living = ctx |> Context.players() |> Enum.filter(& &1.alive?)
    living == [] or Enum.any?(living, &(Context.distance(&1.position, {x / 1, y / 1, z / 1}) > ring))
  end

  def left_ring?(_cfg, _ctx), do: true

  # A timer of a room that is over does nothing.
  defp guard(%{index: i, room: %{done: false}} = s, i, fun), do: fun.(s)
  defp guard(_s, _index, _fun), do: :ok

  # -- a run ---------------------------------------------------------------------------------------------

  defp begin_run(s, ctx) do
    rooms = plan()
    Logger.info("[Dungeon] Ultimate Protogames: the run begins, rooms #{Enum.join(rooms, ", ")}", zone_id: @world)

    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Ultimate Protogames", mechanic: "run", outcome: "started"})

    s = %{s | rooms: rooms, index: 0, run_at: now(ctx)}
    {actions, s} = go_to(s, ctx, 0)
    {[{:public_event, :advance, @event, @start_objective, 1}, {:despawn, {:creature_id, @start_button}}] ++ actions, s}
  end

  defp room_cfg(key), do: routes()["rooms"][key]

  @doc """
  Where /c stuck and the Holo-Crypt put a player of a run under way (`Zone.TeleporterHooks.escape_checkpoint/2`):
  the start of the room the group is in, or nil before the run and after it. The rooms are islands that only the
  transfers reach, so the lobby (the instance's start) left a player outside the run (GitHub #2640).
  """
  @spec checkpoint(map()) :: {:ok, map(), String.t()} | nil
  def checkpoint(%{index: index, complete: false, room: %{cfg: %{"start" => [x, y, z]} = cfg}}) when index >= 0 do
    {:ok, %{world_id: @world, position: {x / 1, y / 1, z / 1}, rotation: {0.0, 0.0, 0.0}}, cfg["name"] || "this room"}
  end

  def checkpoint(_state), do: nil

  # Put the group at the room's start; from `arrive_ms` later the room begins once a player steps out of the starter ring.
  defp go_to(s, ctx, index) do
    key = Enum.at(s.rooms, index)
    cfg = room_cfg(key)
    [x, y, z] = cfg["start"]
    arrive = routes()["transfer"]["arrive_ms"] || 6_000
    Logger.info("[Dungeon] Ultimate Protogames: room #{index + 1} of #{length(s.rooms)}: #{key}", zone_id: @world)

    {[{:push, :players, {x / 1, y / 1, z / 1}}, {:timer, {:arrive, index}, arrive}], %{s | index: index, room: %{done: true, key: key, cfg: cfg, index: index, started_at: now(ctx)}}}
  end

  defp transfer(s, ctx, index) do
    if s.complete or index >= length(s.rooms) do
      :ok
    else
      turnstile = Enum.at(routes()["transfer"]["turnstiles"], max(index - 1, 0))
      {actions, s} = go_to(s, ctx, index)
      {[{:public_event, :advance, @event, turnstile, 1}] ++ actions, s}
    end
  end

  defp begin_room(s, ctx) do
    index = s.index
    key = Enum.at(s.rooms, index)
    cfg = room_cfg(key)
    t = now(ctx)

    rules =
      Map.new(cfg["rules"], fn r ->
        {r["id"], %{cfg: r, status: if(r["kind"] == "unbuilt", do: :failed, else: :hold), count: 0, start: nil, hits: MapSet.new(), hit_count: 0}}
      end)

    room = %{
      key: key,
      cfg: cfg,
      index: index,
      started_at: t,
      done: false,
      mode: cfg["mode"],
      waves_spawned: 0,
      wave_t: %{},
      wave_cleared: MapSet.new(),
      bosses_spawned: [],
      spawn_t: %{},
      engage_t: %{},
      down_t: %{},
      kills: 0,
      rules: rules,
      kill_t: %{},
      pending_boss: cfg["waves"] |> Enum.find_value(& &1["boss_on"])
    }

    s = %{s | room: room}
    {a0, s} = {room_start_actions(cfg, rules), s}
    {a1, s} = start_clocks(s, ctx, "room")
    {a2, s} = if cfg["waves"] == [], do: spawn_boss(s, ctx), else: {[], s}
    {a3, s} = first_waves(s, ctx)

    timers =
      for {kind, name} <- [{"after_ms", :room_time}, {"fail_ms", :room_fail}],
          ms = cfg["done"][kind],
          is_integer(ms),
          do: {:timer, {name, index}, ms}

    {a0 ++ a1 ++ a2 ++ a3 ++ timers ++ health_low_timer(s.room), s}
  end

  # The objectives the client shows from the start (not the timed ones: the event's own clock would run them),
  # and the unbuilt ones failed.
  defp room_start_actions(cfg, rules) do
    mains = if cfg["activate_main"] == false, do: [], else: [cfg["objective"] | cfg["extra_main"] || []]

    activate =
      for id <- mains, do: {:public_event, :activate, @event, id}

    shown =
      for {id, %{cfg: r}} <- rules, r["kind"] != "unbuilt", r["timed"] != true, do: {:public_event, :activate, @event, id}

    failed = for {id, %{cfg: %{"kind" => "unbuilt"}}} <- rules, do: {:public_event, :fail, @event, id}

    activate ++ shown ++ failed
  end

  defp first_waves(%{room: %{cfg: %{"waves" => []}}} = s, _ctx), do: {[], s}

  defp first_waves(%{room: %{cfg: cfg, index: index}} = s, _ctx) do
    first = cfg["first_ms"] || 5_000

    case cfg["mode"] do
      "timed" ->
        every = cfg["every_ms"] || 20_000
        {for(n <- 0..(length(cfg["waves"]) - 1), do: {:timer, {:wave, index, n}, first + n * every}), s}

      _ ->
        {[{:timer, {:wave, index, 0}, first}], s}
    end
  end

  # -- waves ----------------------------------------------------------------------------------------------

  defp wave_tag(n), do: :"wave_#{n}"

  defp spawn_wave(%{room: room} = s, ctx, n) do
    cfg = room.cfg
    wave = Enum.at(cfg["waves"], n)

    cond do
      wave == nil or n < room.waves_spawned ->
        :ok

      true ->
        t = now(ctx)
        # A timed wave arriving while the one before is still up loses the "Clean Sweep".
        {late, s} = if cfg["mode"] == "timed" and n > 0 and not MapSet.member?(room.wave_cleared, n - 1), do: event(s, ctx, "wave_late"), else: {[], s}
        room = %{s.room | waves_spawned: n + 1, wave_t: Map.put(s.room.wave_t, n, t)}
        s = %{s | room: room}
        creatures = wave["spawn"]
        spawns = wave_spawns(cfg, wave, n, creatures)
        {boss, s} = if wave["boss"], do: spawn_boss(s, ctx), else: {[], s}
        {clocks, s} = s |> wave_hits(0) |> start_clocks(ctx, "wave:#{n + 1}")
        # A wave with nothing to kill is cleared as it appears (the Elemental Master's).
        {cleared, s} = if creatures == [], do: wave_cleared(s, ctx, n), else: {[], s}
        {late ++ spawns ++ boss ++ clocks ++ cleared ++ lifetime_timers(s.room, creatures, n), s}
    end
  end

  # One spawn action per creature, around the room's centre (or at the wave's positions).
  defp wave_spawns(cfg, wave, n, creatures) do
    center = List.to_tuple(cfg["center"] || cfg["start"])
    {cx, cy, cz} = center
    radius = cfg["radius"] || 14.0
    list = for %{"creature" => id, "count" => count, "faction" => faction} <- creatures, _ <- 1..count, do: {id, faction}
    total = max(length(list), 1)
    given = wave["at"]

    list
    |> Enum.with_index()
    |> Enum.map(fn {{id, faction}, i} ->
      pos =
        case given && Enum.at(given, i) do
          [x, y, z] ->
            {x / 1, y / 1, z / 1}

          _ ->
            angle = 2 * :math.pi() * i / total + :rand.uniform() * 0.5
            r = radius * (0.5 + :rand.uniform() * 0.5)
            {cx + r * :math.cos(angle), cy, cz + r * :math.sin(angle)}
        end

      hostile = faction != 988 and id not in [62_548, 62_549]
      opts = [tag: wave_tag(n), level: @level, faction: faction || @hostile] ++ if(hostile, do: [aggro: true], else: [])
      {:spawn, id, pos, opts}
    end)
  end

  defp wave_alive?(ctx, n) do
    ctx |> Context.spawned(wave_tag(n)) |> Enum.any?(fn guid -> match?(%{alive?: true}, Context.creature(ctx, guid)) end)
  end

  defp wave_cleared(%{room: room} = s, ctx, n) do
    if MapSet.member?(room.wave_cleared, n) do
      {[], s}
    else
      t = now(ctx)
      cfg = room.cfg
      s = %{s | room: %{room | wave_cleared: MapSet.put(room.wave_cleared, n)}}
      since = t - Map.get(room.wave_t, n, t)
      {fast, s} = if since <= @fast_wave_ms and Enum.at(cfg["waves"], n)["spawn"] != [], do: event(s, ctx, "wave_fast"), else: {[], s}
      {unhurt, s} = if Enum.at(cfg["waves"], n)["spawn"] != [], do: wave_unhurt(s), else: {[], s}
      advance = if cfg["advance_per_wave"] == true and Enum.at(cfg["waves"], n)["spawn"] != [], do: [{:public_event, :advance, @event, cfg["objective"], 1}], else: []

      next =
        if cfg["mode"] != "timed" and n + 1 < length(cfg["waves"]),
          do: [{:timer, {:wave, room.index, n + 1}, cfg["gap_ms"] || 5_000}],
          else: []

      Logger.info("[Dungeon] Ultimate Protogames: wave #{n + 1} of #{room.key} cleared in #{div(since, 1000)} s", zone_id: @world)
      {d, s} = check_done(s, ctx)
      {fast ++ unhurt ++ advance ++ next ++ d, s}
    end
  end

  defp check_waves(%{room: %{waves_spawned: spawned}} = s, ctx) do
    Enum.reduce(0..(spawned - 1)//1, {[], s}, fn n, {acc, s} ->
      if s.room.done or MapSet.member?(s.room.wave_cleared, n) or wave_alive?(ctx, n) do
        {acc, s}
      else
        {a, s} = wave_cleared(s, ctx, n)
        {acc ++ a, s}
      end
    end)
  end

  # `lifetime` rules ("do not allow any Marauder to live longer than 25 s"): a wave with one of the rule's creatures
  # starts a clock of the rule's `ms`; when it runs out, one of them still alive in that wave fails the rule.
  defp lifetime_timers(room, creatures, n) do
    ids = for %{"creature" => id} <- creatures, do: id

    for {id, %{status: :hold, cfg: %{"kind" => "lifetime", "creatures" => watched, "ms" => ms}}} <- room.rules,
        Enum.any?(ids, &(&1 in watched)),
        do: {:timer, {:lifetime, room.index, id, n}, ms}
  end

  defp lifetime_expired(%{room: room} = s, ctx, id, n) do
    case room.rules[id] do
      %{status: :hold, cfg: %{"creatures" => watched, "ms" => ms}} ->
        alive =
          ctx
          |> Context.spawned(wave_tag(n))
          |> Enum.any?(fn guid ->
            case Context.creature(ctx, guid) do
              %{alive?: true, creature_id: cid} -> cid in watched
              _ -> false
            end
          end)

        if alive do
          Logger.info("[Dungeon] Ultimate Protogames: rule #{id} failed: a creature of wave #{n + 1} lived #{div(ms, 1000)} s", zone_id: @world)
          {[{:public_event, :fail, @event, id}], put_rule(s, id, :failed)}
        else
          {[], s}
        end

      _ ->
        :ok
    end
  end

  # -- bosses ----------------------------------------------------------------------------------------------

  defp spawn_boss(%{room: room} = s, ctx) do
    bosses = room.cfg["bosses"] || []

    case Enum.at(bosses, length(room.bosses_spawned)) do
      nil ->
        {[], s}

      %{"enc" => enc, "phase" => phase} ->
        t = now(ctx)
        Logger.info("[Dungeon] Ultimate Protogames: #{enc} appears in #{room.key}", zone_id: @world)
        room = %{room | bosses_spawned: room.bosses_spawned ++ [enc], spawn_t: Map.put(room.spawn_t, enc, t)}
        s = %{s | room: room}
        {clocks, s} = start_clocks(s, ctx, "spawn:" <> enc)
        extra = if enc == "bev_o_rage", do: [{:public_event, :advance, @event, 4669, 1}], else: []
        {Expedition.phase_actions(@world, phase, :normal) ++ extra ++ clocks, s}
    end
  end

  # The boss that fell: the next one of the room comes, or the room may be done.
  defp after_boss(%{room: room} = s, ctx) do
    if length(room.bosses_spawned) < length(room.cfg["bosses"] || []) and room.cfg["waves"] == [] do
      {[{:timer, {:next_boss, room.index}, @boss_gap_ms}], s}
    else
      check_done(s, ctx)
    end
  end

  # -- done ----------------------------------------------------------------------------------------------

  defp check_done(%{room: %{done: false} = room} = s, ctx) do
    cfg = room.cfg
    done = cfg["done"] || %{}
    spawned = length(room.bosses_spawned)
    wanted = length(cfg["bosses"] || [])

    boss_ok =
      case done["boss"] do
        "required" -> spawned == wanted and Enum.all?(room.bosses_spawned, &Map.has_key?(room.down_t, &1))
        "if_spawned" -> Enum.all?(room.bosses_spawned, &Map.has_key?(room.down_t, &1))
        _ -> true
      end

    waves_ok =
      case done["waves"] do
        "cleared" -> room.waves_spawned == length(cfg["waves"]) and MapSet.size(room.wave_cleared) == length(cfg["waves"])
        _ -> true
      end

    kills_ok =
      case done["kills"] do
        %{"n" => n} -> room.kills >= n
        _ -> true
      end

    timer_only = is_integer(done["after_ms"])
    count_goal = cfg["count_goal"]
    crates_ok = is_nil(count_goal) or room.kills >= count_goal

    if boss_ok and waves_ok and kills_ok and crates_ok and not timer_only, do: finish_room(s, ctx, true), else: {[], s}
  end

  defp check_done(s, _ctx), do: {[], s}

  # The room is over: win or lose. Rules resolve, the objective is credited, the next room is planned.
  defp finish_room(%{room: %{done: false} = room} = s, ctx, win?) do
    t = now(ctx)
    cfg = room.cfg
    elapsed = t - room.started_at
    Logger.info("[Dungeon] Ultimate Protogames: room #{room.key} #{if win?, do: "done", else: "failed"} in #{div(elapsed, 1000)} s", zone_id: @world)

    s = %{s | room: %{room | done: true}}
    # (the "to: room" moments)
    {reach_actions, s} = if win?, do: reach_room(s, ctx), else: {[], s}
    room = s.room

    {rule_actions, rules} =
      Enum.reduce(room.rules, {[], room.rules}, fn {id, r}, {acc, rules} ->
        case r.status do
          :hold ->
            if win? and holds?(r), do: {acc ++ ensure(r.cfg, id), Map.put(rules, id, %{r | status: :done})}, else: {acc ++ [{:public_event, :fail, @event, id}], Map.put(rules, id, %{r | status: :failed})}

          _ ->
            {acc, rules}
        end
      end)

    main = for id <- [cfg["objective"] | cfg["extra_main"] || []], do: id

    main_actions =
      if win? do
        Enum.flat_map(main, &ensure_main(&1, cfg))
      else
        [{:public_event, :fail, @event, cfg["objective"]}]
      end

    cleanup = for n <- 0..(max(room.waves_spawned - 1, 0)), room.waves_spawned > 0, do: {:despawn, {:spawned, wave_tag(n)}}

    boss_cleanup =
      for %{"phase" => phase} <- cfg["bosses"] || [], do: {:despawn, {:spawned, :"phase_#{phase}"}}

    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Ultimate Protogames", mechanic: "room #{room.key}", outcome: if(win?, do: "done", else: "failed")})

    s = %{s | room: %{room | rules: rules}, results: s.results ++ [{room.key, win?, elapsed}]}
    last? = s.index == length(s.rooms) - 1
    {tail, s} = if last?, do: finish_run(s, ctx), else: {next_room(s, cfg, win?), s}

    {reach_actions ++ rule_actions ++ main_actions ++ [{:cancel_timer, {:room_time, room.index}}, {:cancel_timer, {:room_fail, room.index}}] ++ cleanup ++ boss_cleanup ++ tail, s}
  end

  defp finish_room(s, _ctx, _win?), do: {[], s}

  defp next_room(s, cfg, win?) do
    loot = if win? and cfg["kind"] == "boss", do: routes()["transfer"]["loot_ms"] || 20_000, else: 6_000
    [{:timer, {:next, s.index + 1}, loot}]
  end

  # Rules that are held to the end succeed; the ones that need something to happen failed if it did not.
  # A `hits` rule with a clock that never started was not played.
  defp holds?(%{start: nil, cfg: %{"kind" => "hits", "ms" => _}}), do: false
  defp holds?(%{cfg: %{"kind" => kind}}) when kind in ["no_death", "hits", "lifetime"], do: true
  defp holds?(%{cfg: %{"kind" => "event", "none" => true}}), do: true
  defp holds?(_), do: false

  defp ensure_main(id, cfg) do
    need = main_count(id, cfg)
    [{:public_event, :activate, @event, id}, {:public_event, :advance, @event, id, need}]
  end

  defp main_count(id, _cfg) do
    case Enum.find(Instances.for_world(@world)["objectives"], &(&1["objective_id"] == id)) do
      %{"count" => c} when is_integer(c) and c > 0 and c < 1_000 -> c
      _ -> 1
    end
  end

  # A rule's objective credited: the whole count (counted rules advance as they go, so this is the rest).
  defp ensure(_rule, id) do
    [{:public_event, :activate, @event, id}, {:public_event, :advance, @event, id, main_count(id, nil)}]
  end

  # -- the end of the run ----------------------------------------------------------------------------------

  defp finish_run(%{room: room} = s, ctx) do
    elapsed = now(ctx) - s.run_at
    won = Enum.count(s.results, fn {_, win?, _} -> win? end)
    Logger.info("[Dungeon] Ultimate Protogames cleared in #{div(elapsed, 1000)} s (#{won} of #{length(s.results)} rooms won, #{s.deaths} deaths)", zone_id: @world)
    [x, y, z] = room.cfg["start"]
    exit = routes()["exit"]

    spawn =
      {:spawn, exit["creature_id"], {x + 4.0, y, z + 4.0}, [entity_type: exit["entity_type"], display_info: exit["display_info"], level: 1, tag: :exit]}

    actions = [spawn, {:public_event, :complete, @event, :success}, {:cancel_timers}]
    {actions, %{s | complete: true}}
  end

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    s = state(ctx)
    {world, _} = Context.zone(ctx)
    event = BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event]
    points = if event, do: BezgelorWorld.PublicEvent.medal_points(event), else: 0
    medal = if event && result == :success, do: BezgelorWorld.PublicEvent.medal_tier(event, 0), else: 0
    won = Enum.count(s.results, fn {_, win?, _} -> win? end)

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: world,
        difficulty: Encounter.difficulty(ctx),
        duration_s: div(now(ctx) - (s.run_at || s.started_at), 1000),
        medal: medal,
        medal_points: points,
        deaths: s.deaths,
        challenges: won,
        outcome: to_string(result)
      })
    end

    Logger.info("[Dungeon] Ultimate Protogames event finished: #{result}, medal #{medal} (#{points} points), #{s.deaths} deaths", zone_id: world)

    # A run that came in by the group finder is over: MatchFinished to the members (a no-op for a run by command).
    [{:match, :finish, if(result == :success, do: :success, else: :failure)}, {:cancel_timers}]
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # -- deaths and kills --------------------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player} = player, _killer, ctx) do
    s = %{state(ctx) | deaths: state(ctx).deaths + 1}
    Logger.info("[Dungeon] Ultimate Protogames: #{player.name} died (#{s.deaths} deaths)", zone_id: @world)

    case s.room do
      %{done: false} = room ->
        {a1, s} = fail_rules(s, "no_death")
        wipe = Context.players(ctx) |> Enum.reject(&(&1.guid == player.guid)) |> Enum.all?(&(not &1.alive?))
        regroup = if wipe, do: [{:timer, {:regroup, room.index}, @regroup_ms}], else: []
        {a1 ++ regroup, s}

      _ ->
        {[], s}
    end
  end

  def on_unit_death(%{type: :creature, creature_id: id}, _killer, ctx) do
    s = state(ctx)

    case s.room do
      %{done: false} = room ->
        {a0, s} = health_low_lost(s, id)
        {a1, s} = count_kill(s, ctx, id)
        {a2, s} = if id in @tanks, do: tank_down(s, ctx), else: {[], s}
        {a3, s} = if id == @big_crate, do: big_crate(s, ctx), else: {[], s}
        {a4, s} = if id == @veggie, do: veggie(s, ctx), else: {[], s}
        {a5, s} = check_waves(s, ctx)
        {a6, s} = if room.pending_boss == id and s.room.bosses_spawned == [], do: spawn_boss(s, ctx), else: {[], s}
        {a7, s} = check_done(s, ctx)
        {a0 ++ a1 ++ a2 ++ a3 ++ a4 ++ a5 ++ a6 ++ a7, s}

      _ ->
        :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  defp tank_down(s, ctx) do
    {a, s} = event(s, ctx, "tank_down")
    fast = if now(ctx) - s.room.started_at <= @tank_fast_ms, do: event(s, ctx, "tank_fast"), else: {[], s}
    {b, s} = fast
    {a ++ b, s}
  end

  defp big_crate(s, ctx) do
    room = s.room
    n = Enum.find_value(0..max(room.waves_spawned - 1, 0), fn n -> Enum.any?(Enum.at(room.cfg["waves"], n)["spawn"], &(&1["creature"] == @big_crate)) && n end)
    since = now(ctx) - Map.get(room.wave_t, n, now(ctx))
    if since <= @big_crate_fast_ms, do: event(s, ctx, "big_crate_fast"), else: {[], s}
  end

  defp veggie(s, ctx) do
    room = s.room
    n = Enum.find_value(0..max(room.waves_spawned - 1, 0), fn n -> Enum.any?(Enum.at(room.cfg["waves"], n)["spawn"], &(&1["creature"] == @veggie)) && n end)
    since = now(ctx) - Map.get(room.wave_t, n, now(ctx))
    if since <= @veggie_fast_ms, do: event(s, ctx, "veggie_fast"), else: {[], s}
  end

  # A creature died in the room: the room's count (crates, the combo meter), and the kill rules.
  defp count_kill(%{room: room} = s, ctx, id) do
    cfg = room.cfg
    t = now(ctx)
    counted = id in (cfg["count_creatures"] || [])
    done_kills = cfg["done"]["kills"]
    counted_done = done_kills != nil and id in done_kills["creatures"]

    room = if counted or counted_done, do: %{room | kills: room.kills + 1}, else: room
    s = %{s | room: room}

    progress =
      cond do
        counted and is_integer(cfg["count_goal"]) and room.kills <= cfg["count_goal"] -> [{:public_event, :advance, @event, cfg["objective"], 1}]
        counted_done and room.kills <= done_kills["n"] -> for(m <- cfg["extra_main"] || [], m != 4669, do: {:public_event, :advance, @event, m, 1})
        true -> []
      end

    {rule_actions, s} =
      Enum.reduce(room.rules, {[], s}, fn {rid, r}, {acc, s} ->
        case r do
          %{status: :hold, cfg: %{"kind" => "kills", "creatures" => creatures} = rc} ->
            if id in creatures do
              times = [t | Map.get(s.room.kill_t, rid, [])]
              times = if rc["ms"], do: Enum.filter(times, &(t - &1 <= rc["ms"])), else: times
              s = put_in(s.room.kill_t[rid], times)
              advance = if rc["ms"], do: [], else: [{:public_event, :advance, @event, rid, 1}]

              if length(times) >= rc["n"] do
                {acc ++ advance ++ (if rc["ms"], do: ensure(rc, rid), else: []), put_rule(s, rid, :done)}
              else
                {acc ++ advance, s}
              end
            else
              {acc, s}
            end

          _ ->
            {acc, s}
        end
      end)

    {progress ++ rule_actions, s}
  end

  defp put_rule(s, id, status), do: update_in(s.room.rules[id], &%{&1 | status: status})

  # -- rules --------------------------------------------------------------------------------------------------

  # A moment the clocks wait for ("room", "engage:<boss>", "spawn:<boss>", "wave:<n>"): `within` rules starting there get
  # their timers, and so do the `hits` rules that have a time.
  defp start_clocks(%{room: room} = s, ctx, moment) do
    t = now(ctx)

    Enum.reduce(room.rules, {[], s}, fn {id, r}, {acc, s} ->
      case r do
        %{status: :hold, start: nil, cfg: %{"kind" => "within", "from" => ^moment, "ms" => ms}} ->
          s = put_in(s.room.rules[id], %{r | start: t})
          {acc ++ [{:timer, {:within, room.index, id}, ms}], s}

        %{status: :hold, start: nil, cfg: %{"kind" => "hits", "from" => ^moment, "ms" => ms}} ->
          s = put_in(s.room.rules[id], %{r | start: t, hits: MapSet.new(), hit_count: 0})
          {acc ++ [{:timer, {:hits_over, room.index, id, t}, ms}], s}

        _ ->
          {acc, s}
      end
    end)
  end

  # A moment the `within` rules end at ("boss:<id>", "room"): on time they succeed, late they fail.
  defp reach(%{room: room} = s, ctx, moment) do
    t = now(ctx)

    Enum.reduce(room.rules, {[], s}, fn {id, r}, {acc, s} ->
      case r do
        %{status: :hold, start: start, cfg: %{"kind" => "within", "to" => ^moment, "ms" => ms} = rc} when is_integer(start) ->
          if t - start <= ms,
            do: {acc ++ ensure(rc, id), put_rule(s, id, :done)},
            else: {acc ++ [{:public_event, :fail, @event, id}], put_rule(s, id, :failed)}

        _ ->
          {acc, s}
      end
    end)
  end

  defp reach_room(s, ctx), do: reach(s, ctx, "room")

  defp within_expired(%{room: room} = s, _ctx, id) do
    case room.rules[id] do
      %{status: :hold} ->
        Logger.info("[Dungeon] Ultimate Protogames: challenge #{id} lost (time)", zone_id: @world)
        {[{:public_event, :fail, @event, id}], put_rule(s, id, :failed)}

      _ ->
        :ok
    end
  end

  # A `hits` rule's time is over and it was not lost: done. `start` tells its clock from one that a wipe ended.
  defp hits_over(%{room: room} = s, id, start) do
    case room.rules[id] do
      %{status: :hold, start: ^start, cfg: cfg} -> {ensure(cfg, id), put_rule(s, id, :done)}
      _ -> :ok
    end
  end

  # The boss went home: the clock of a `hits` rule from his pull starts again with the next one.
  defp close_windows(room, moment) do
    update_in(room.rules, fn rules ->
      Map.new(rules, fn
        {id, %{status: :hold, cfg: %{"kind" => "hits", "from" => ^moment}} = r} -> {id, %{r | start: nil}}
        rule -> rule
      end)
    end)
  end

  # `wave_unhurt` rules ("complete the next wave without taking any telegraph damage"): the hits since the wave arrived.
  defp wave_hits(%{room: room} = s, count) do
    rules =
      Map.new(room.rules, fn
        {id, %{cfg: %{"kind" => "wave_unhurt"}} = r} -> {id, %{r | hit_count: count}}
        rule -> rule
      end)

    %{s | room: %{room | rules: rules}}
  end

  defp wave_unhurt(%{room: room} = s) do
    Enum.reduce(room.rules, {[], s}, fn
      {id, %{status: :hold, hit_count: 0, cfg: %{"kind" => "wave_unhurt"} = rc}}, {acc, s} -> {acc ++ ensure(rc, id), put_rule(s, id, :done)}
      _, acc -> acc
    end)
  end

  defp fail_rules(%{room: room} = s, kind) do
    Enum.reduce(room.rules, {[], s}, fn {id, r}, {acc, s} ->
      case r do
        %{status: :hold, cfg: %{"kind" => ^kind}} -> {acc ++ [{:public_event, :fail, @event, id}], put_rule(s, id, :failed)}
        _ -> {acc, s}
      end
    end)
  end

  # `health_low` rules ("get all of the tanks to 50% health without destroying any of them"): looked at every
  # `@health_low_ms` while one is open.
  defp health_low_timer(room) do
    if Enum.any?(room.rules, &match?({_, %{status: :hold, cfg: %{"kind" => "health_low"}}}, &1)),
      do: [{:timer, {:health_low, room.index}, @health_low_ms}],
      else: []
  end

  defp health_low(%{room: room} = s, ctx) do
    {actions, s} =
      Enum.reduce(room.rules, {[], s}, fn
        {id,
         %{
           status: :hold,
           cfg: %{"kind" => "health_low", "creatures" => creatures, "pct" => pct} = rc
         }},
        {acc, s} ->
          low? = fn creature ->
            units = Context.creatures(ctx, creature)
            units != [] and Enum.all?(units, &(&1.alive? and &1.health_pct <= pct))
          end

          if Enum.all?(creatures, low?),
            do: {acc ++ ensure(rc, id), put_rule(s, id, :done)},
            else: {acc, s}

        _, acc ->
          acc
      end)

    {actions ++ health_low_timer(s.room), s}
  end

  defp health_low_lost(%{room: room} = s, creature) do
    Enum.reduce(room.rules, {[], s}, fn
      {id, %{status: :hold, cfg: %{"kind" => "health_low", "creatures" => creatures}}},
      {acc, s} ->
        if creature in creatures,
          do: {acc ++ [{:public_event, :fail, @event, id}], put_rule(s, id, :failed)},
          else: {acc, s}

      _, acc ->
        acc
    end)
  end

  # Something the room or a boss reports.
  defp event(%{room: %{} = room} = s, _ctx, name) do
    Enum.reduce(room.rules, {[], s}, fn {id, r}, {acc, s} ->
      case r do
        %{status: :hold, cfg: %{"kind" => "event", "name" => ^name} = rc} ->
          cond do
            rc["none"] ->
              Logger.info("[Dungeon] Ultimate Protogames: challenge #{id} lost (#{name})", zone_id: @world)
              {acc ++ [{:public_event, :fail, @event, id}], put_rule(s, id, :failed)}

            true ->
              count = r.count + 1
              s = put_in(s.room.rules[id], %{r | count: count})
              need = rc["n"] || 1

              if count >= need do
                {acc ++ ensure(rc, id), put_rule(s, id, :done)}
              else
                {acc ++ [{:public_event, :advance, @event, id, 1}], s}
              end
          end

        _ ->
          {acc, s}
      end
    end)
  end

  defp event(s, _ctx, _name), do: {[], s}

  # Creature spells that hit players.
  @impl true
  def on_creature_spell(_caster, spell4_id, hit, ctx) do
    s = state(ctx)

    case s.room do
      %{done: false, rules: rules} ->
        players = Enum.filter(hit, &(Context.player(ctx, &1) != nil))

        if players == [] do
          :ok
        else
          {actions, s} =
            Enum.reduce(rules, {[], s}, fn {id, r}, {acc, s} ->
              case r do
                # (its time has not begun)
                %{start: nil, cfg: %{"kind" => "hits", "ms" => _}} ->
                  {acc, s}

                %{status: :hold, cfg: %{"kind" => "wave_unhurt", "spells" => spells}} ->
                  if spell4_id in spells, do: {acc, put_in(s.room.rules[id].hit_count, r.hit_count + length(players))}, else: {acc, s}

                %{status: :hold, cfg: %{"kind" => "hits", "spells" => spells} = rc} ->
                  if spell4_id in spells do
                    {hits, hit_count} =
                      if rc["distinct"],
                        do: {Enum.reduce(players, r.hits, &MapSet.put(&2, &1)), nil},
                        else: {r.hits, r.hit_count + length(players)}

                    total = if rc["distinct"], do: MapSet.size(hits), else: hit_count
                    s = put_in(s.room.rules[id], %{r | hits: hits, hit_count: hit_count || r.hit_count})

                    if total > (rc["max"] || 0) do
                      Logger.info("[Dungeon] Ultimate Protogames: challenge #{id} lost (spell #{spell4_id} hit a player)", zone_id: @world)
                      {acc ++ [{:public_event, :fail, @event, id}], put_rule(s, id, :failed)}
                    else
                      {acc, s}
                    end
                  else
                    {acc, s}
                  end

                _ ->
                  {acc, s}
              end
            end)

          {actions, s}
        end

      _ ->
        :ok
    end
  end

  # A wipe: the players come back at the room's start ("Players now respawn inside of the starter ring upon a wipe", Patch 03/03/2015).
  defp regroup(%{room: %{cfg: cfg}} = s, _ctx) do
    [x, y, z] = cfg["start"]
    Logger.info("[Dungeon] Ultimate Protogames: the group is back at the start of #{s.room.key}", zone_id: @world)
    {[{:push, :players, {x / 1, y / 1, z / 1}}], s}
  end
end
