defmodule BezgelorWorld.Scripts.WorldBoss do
  @moduledoc """
  An open-world boss's lifecycle, as a map script bound by the registry to
  the boss's world for every world boss with a `script` block in
  `world-bosses.json` (its args are the boss spec, see
  `BezgelorWorld.Script.EncounterSpec.load_world_bosses/1`). The fight itself
  is the boss's encounter script (`BezgelorWorld.Script.Encounter`).

  States (**guess**, built from the public event's objective types as the
  research doc proposes; docs/world-bosses/kraggar.md):

    * `:idle` - waiting for the natural respawn (uniformly 24-48 h after the
      boss's first start or the last kill: "1-2 days", reference) or a summon;
    * `:arriving` - the public event starts and the arrival countdown runs
      (the timer objective, 120 s for Kraggar: "... is reforming!", derived);
    * `:active` - the boss is spawned at its WorldLocation2 anchor;
    * a lost fight changes nothing here: the boss walks home, heals to full and
      stands there again (`BezgelorWorld.Script.Encounter`), and its event goes on.
      What anybody earned in the event so far is gone (the signal `:fight_lost` of the
      boss's `on_reset`): a boss sent home again and again pays nothing;
    * the kill: the kill objective advances, the public event completes
      (success), and the natural respawn timer starts again.

  A boss stands "until defeated or 1 week has passed at which time he will reset" (reference: the 1.0.9 patch notes of
  2014-06-26, about Kraggar; the same for the others is derived). The public event stays with it from the arrival
  on, however long nobody is near (other events end after three minutes without players), so whoever comes finds
  the event running. It ends with the kill, or quietly when the boss goes without one: after the week, on the
  `:despawn` signal, when anything else takes it off the map, or when this script unloads.

  An arrival can also wait on **plates** (`world_boss.plates` in the data; Mechathorn's objective 2654,
  "Stand on all 6 pressure plates"): while the boss is arriving the script checks once a second whether a
  live player stands on every plate, and then the boss arrives at once, as the Data Cache would bring him
  (designed: the plates are a way to skip the wait; the positions are a guess).

  **A restart keeps the schedule** (`BezgelorWorld.WorldBoss.Store`; designed). The next arrival is drawn once and
  saved as a date and time, and so is the end of a boss's week. When the zone starts again:

    * a boss who was up is up again, at full health, with the rest of her week and her event;
    * an arrival still to come comes at its time; one that passed meanwhile comes soon after the start;
    * a week that ended meanwhile starts a normal wait, and so does a boss with nothing saved.

  A lost fight does not start the week again: it runs from the arrival. A schedule that cannot be read gives a
  normal wait for now and is not overwritten by it.

  Signals (the portal's "trigger hook" and the `/c script` GM command):
  `:summon` (start the arrival now), `:spawn_now` (skip the countdown),
  `:despawn` (remove the boss, back to idle), each for one boss of the world (`mine?/2`). The Data Cache summon (75
  Progenitor Access Particles, derived) needs item use on the cache and comes
  with the public events feature.
  """
  use BezgelorWorld.Script

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.WorldBoss.Store

  require Logger

  @hour_ms 3_600_000
  @plate_check_ms 1_000
  # A boss nobody defeats stands for a week; one in a fight when it is over gets another ten minutes (designed).
  @stays_ms 7 * 24 * @hour_ms
  @fight_ms 600_000
  # An arrival that was due while the server was down comes this long after the start, then its countdown (designed).
  @overdue_ms 60_000

  @impl true
  def on_load(ctx) do
    boss = args(ctx)
    away = %{phase: :idle, since: now(ctx), leaves_at: nil}

    case Store.impl().load(ctx.world_id, boss.slug) do
      {:ok, %{leaves_at: %DateTime{} = leaves_at}} ->
        if from_now(leaves_at) > 0,
          do: spawn_boss(ctx, [start_event(boss)], %{away | leaves_at: leaves_at}),
          else: {[next_arrival(ctx)], away}

      {:ok, %{arrives_at: arrives_at}} ->
        {[{:timer, :natural_spawn, max(from_now(arrives_at), @overdue_ms)}], away}

      {:ok, nil} ->
        {[next_arrival(ctx)], away}

      :error ->
        {[{:timer, :natural_spawn, wait_ms(boss)}], away}
    end
  end

  # Several bosses can share a world (Kraggar, Metal Maw Prime and Grendelus in Eastern, Metal Maw,
  # Dreamspore and King Honeygrave in Western, Scorchwing and Gargantua in Blighthaven's): a signal is for
  # one of them. `data.boss` names it (a slug); a GM's command carries his `position` and goes to the
  # boss whose anchor is nearest; a signal with neither (the portal's trigger) goes to the world's default
  # boss (`world_boss.default_in_world` in the data), else the first by slug.
  @impl true
  def on_signal(name, data, ctx) when name in [:summon, "summon"] do
    cond do
      not mine?(data, ctx) -> :ok
      state(ctx).phase in [:idle, :defeated] -> arrive(ctx)
      true -> :ok
    end
  end

  def on_signal(name, data, ctx) when name in [:spawn_now, "spawn_now"] do
    cond do
      not mine?(data, ctx) -> :ok
      state(ctx).phase == :active -> :ok
      true -> spawn_boss(ctx, [start_event(args(ctx)), {:cancel_timer, :arrive}])
    end
  end

  def on_signal(name, data, ctx) when name in [:fight_lost, "fight_lost"] do
    if mine?(data, ctx) and state(ctx).phase == :active,
      do: [{:public_event, :start_over, args(ctx).public_event_id}],
      else: :ok
  end

  def on_signal(name, data, ctx) when name in [:despawn, "despawn"] do
    if mine?(data, ctx) do
      gone(ctx, [{:despawn, {:spawned, :boss}}])
    else
      :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @doc """
  Is a signal for this boss? (see above). With one boss in the world every signal is.
  """
  def mine?(data, ctx) do
    boss = args(ctx)

    siblings =
      BezgelorWorld.Script.Registry.world_bosses()
      |> Map.values()
      |> Enum.filter(&(&1.world_id == boss.world_id))
      |> Enum.sort_by(& &1.slug)

    case {field(data, :boss), field(data, :position), siblings} do
      {_, _, [_]} -> true
      {slug, _, _} when is_binary(slug) -> slug == boss.slug
      {_, {_, _, _} = position, _} -> nearest(siblings, position).slug == boss.slug
      _ -> (Enum.find(siblings, & &1.default) || hd(siblings)).slug == boss.slug
    end
  end

  defp field(%{} = data, key), do: Map.get(data, key) || Map.get(data, Atom.to_string(key))
  defp field(_data, _key), do: nil

  defp nearest(bosses, position),
    do: Enum.min_by(bosses, &BezgelorWorld.Script.Context.distance(&1.position, position))

  @impl true
  def on_timer(:natural_spawn, _data, ctx) do
    if state(ctx).phase in [:idle, :defeated], do: arrive(ctx), else: :ok
  end

  def on_timer(:arrive, _data, ctx) do
    if state(ctx).phase == :arriving, do: spawn_boss(ctx, []), else: :ok
  end

  def on_timer(:week, _data, ctx) do
    boss = args(ctx)

    cond do
      state(ctx).phase != :active ->
        :ok

      Enum.any?(BezgelorWorld.Script.Context.creatures(ctx, boss.creature_id), & &1.in_combat?) ->
        [{:timer, :week, @fight_ms}]

      true ->
        Logger.info("[Script] #{boss.name} leaves: nobody defeated it in a week", zone_id: ctx.world_id)
        gone(ctx, [{:despawn, {:spawned, :boss}}])
    end
  end

  # The plates: once every plate has a player on it the wait is over.
  def on_timer(:plates, _data, ctx) do
    boss = args(ctx)

    cond do
      state(ctx).phase != :arriving or boss.plates == nil ->
        :ok

      plates_covered?(ctx, boss.plates) ->
        Logger.info("[Script] #{boss.name}: all #{length(boss.plates.positions)} plates are held, the wait is over", zone_id: ctx.world_id)
        BezgelorWorld.Scripts.BossKit.mechanic(boss.name, "pressure_plates", "bypassed")
        spawn_boss(ctx, [{:cancel_timer, :arrive}])

      true ->
        [{:timer, :plates, @plate_check_ms}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :creature, creature_id: id}, _killer, ctx) do
    boss = args(ctx)

    if id == boss.creature_id and state(ctx).phase == :active do
      advance =
        if boss.kill_objective_id,
          do: [{:public_event, :advance, boss.public_event_id, boss.kill_objective_id, 1}],
          else: []

      {advance ++
         [
           {:public_event, :complete, boss.public_event_id, :success},
           announce("#{boss.name} has been defeated!"),
           next_arrival(ctx)
         ], %{state(ctx) | phase: :defeated, since: now(ctx), leaves_at: nil}}
    else
      :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # The boss left the map without a kill (after one the phase is no longer `:active`).
  @impl true
  def on_remove_from_map(%{type: :creature, creature_id: id}, ctx) do
    if id == args(ctx).creature_id and state(ctx).phase == :active, do: gone(ctx, []), else: :ok
  end

  def on_remove_from_map(_unit, _ctx), do: :ok

  @impl true
  def on_unload(ctx) do
    if state(ctx).phase in [:arriving, :active], do: [stop_event(args(ctx))], else: :ok
  end

  # -- steps ---------------------------------------------------------------------------

  defp start_event(boss), do: {:public_event, :start, boss.public_event_id, :stays}
  defp stop_event(boss), do: {:public_event, :stop, boss.public_event_id, :reset}

  # Back to waiting, without a kill: the event ends quietly and the natural respawn timer starts again.
  defp gone(ctx, extra) do
    boss = args(ctx)

    {extra ++ [stop_event(boss), {:cancel_timer, :arrive}, {:cancel_timer, :plates}, next_arrival(ctx)],
     %{state(ctx) | phase: :idle, since: now(ctx), leaves_at: nil}}
  end

  defp arrive(ctx) do
    boss = args(ctx)

    countdown =
      if boss.countdown_objective_id,
        do: [{:public_event, :activate, boss.public_event_id, {boss.countdown_objective_id, 1}}],
        else: []

    plates =
      if boss.plates,
        do: [
          {:public_event, :activate, boss.public_event_id, {boss.plates.objective_id, length(boss.plates.positions)}},
          {:timer, :plates, @plate_check_ms}
        ],
        else: []

    {[start_event(boss)] ++
       countdown ++
       plates ++
       [
         announce("#{boss.name} is coming!"),
         {:timer, :arrive, boss.arrival_ms}
       ], %{state(ctx) | phase: :arriving, since: now(ctx)}}
  end

  defp spawn_boss(ctx, extra, state \\ nil) do
    boss = args(ctx)
    state = state || state(ctx)
    leaves_at = state.leaves_at || arrived(ctx)
    Logger.info("[Script] #{boss.name} spawns at #{inspect(boss.position)}", zone_id: ctx.world_id)

    kill =
      if boss.kill_objective_id,
        do: [{:public_event, :activate, boss.public_event_id, boss.kill_objective_id}],
        else: []

    # The wait is over (the plates were held, or the defence system has run down): the plates objective is done.
    plates =
      if boss.plates,
        do: [
          {:cancel_timer, :plates},
          {:public_event, :advance, boss.public_event_id, boss.plates.objective_id, length(boss.plates.positions)}
        ],
        else: []

    {extra ++
       plates ++
       kill ++
       [
         # (he drops nothing himself: what the kill gives comes through the event, `Loot.BossBags`)
         {:spawn, boss.creature_id, boss.position,
          [tag: :boss, yaw: boss.yaw, loot: false] ++
            if(boss.level, do: [level: boss.level], else: [])},
         {:timer, :week, max(from_now(leaves_at), @fight_ms)},
         announce("#{boss.name} has arrived!")
       ], %{state | phase: :active, since: now(ctx), leaves_at: leaves_at}}
  end

  # Is there a live player on every plate? (2D distance: the plates stand on the ground, players at their own height.)
  defp plates_covered?(ctx, %{positions: positions, radius: radius}) do
    players = ctx |> BezgelorWorld.Script.Context.players() |> Enum.filter(& &1.alive?)

    Enum.all?(positions, fn {px, _py, pz} ->
      Enum.any?(players, fn %{position: {x, _y, z}} -> :math.sqrt((x - px) * (x - px) + (z - pz) * (z - pz)) <= radius end)
    end)
  end

  # The next natural arrival: drawn once, and saved as a time.
  defp next_arrival(ctx) do
    ms = wait_ms(args(ctx))
    save(ctx, from_now_at(ms), nil)
    {:timer, :natural_spawn, ms}
  end

  # The boss is here: her week starts, and both ends of it are saved.
  defp arrived(ctx) do
    leaves_at = from_now_at(@stays_ms)
    save(ctx, DateTime.utc_now(), leaves_at)
    leaves_at
  end

  defp save(ctx, arrives_at, leaves_at),
    do: Store.impl().save(ctx.world_id, args(ctx).slug, %{arrives_at: arrives_at, leaves_at: leaves_at})

  # The schedule is in the clock's time: the zone's own (`now/1`) starts again with the server.
  defp from_now(at), do: DateTime.diff(at, DateTime.utc_now(), :millisecond)
  defp from_now_at(ms), do: DateTime.add(DateTime.utc_now(), ms, :millisecond)

  # Uniformly between the min and max natural respawn (designed; "1-2 days").
  defp wait_ms(boss) do
    {min_h, max_h} = boss.respawn_hours
    min_h * @hour_ms + :rand.uniform(max((max_h - min_h) * @hour_ms, 1))
  end

  # A system line to everyone in the zone (the public event's tracker shows
  # the countdown and the kill objective: BezgelorWorld.Zone.PublicEvents).
  defp announce(text), do: {:packet, :players, ServerChat.system(text)}
end
