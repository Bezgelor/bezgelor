defmodule BezgelorWorld.Scripts.InitializationCoreY83 do
  @moduledoc """
  The Initialization Core Y-83 (world 3040, 20-player raid, one encounter): the map script, one per instance.
  Research: `docs/raids/initialization-core-y83.md`; data: `initialization-core-y83.json` (spawns, the Operants'
  and the units' encounter blocks, the doors, the trash) and `public_event_dungeons.json` (event 595). Build
  notes: `docs/research/2026-10-14-initialization-core-y83.md`.

    * **Public event 595** "Corrupted WiFi" (derived) for every player of the instance. The order is the public
      record's (reference): kill the Phagetouched Freebots (4633) and activate six Control Panels (2681),
      open the Quarantine Door (2682), defeat the Prime Evolutionary Operants (2683). Immortal (2684) and
      Evolutionary Revolutions (4636) are bonus objectives held here; "Challenge 2" (4637) has no mechanic.
    * **The way in** (reference for the objectives, designed for the interaction): a Control Panel (68824, derived)
      is activated by a player once; six of them unlock the Quarantine Door (66047, derived, a door entity
      closed until then); activating the door opens it (the client's cast, Spell4 75561, is 2 s: instant here).
    * **The Operants**: three units of Creature2 50472 (data spawns) and the controller 50979, which the map script
      leaves be. The map script advances 2683 when the **third** Operant dies (the event's kill credit counts each
      unit), then finishes the event.
    * **Hard mode** (reference: patch 05/05/2015, 06/23/2015): the Organic Incinerator panel (65932) in the middle
      of the room, activated before the pull, puts Disintegration Resistant Coating on the Operants (health x 1.6,
      damage x 1.2: the Operants' module) and earns Evolutionary Revolutions if they die with it on. The
      Incinerator's beam (Disintegrate) and Degeneration are not built.
    * **Challenges** (derived objectives): Immortal (2684: a death while the Operants are engaged).
    * **The end**: the third Operant's death completes the event, opens an exit (Creature2 70392, the instance exit
      panel) in the boss room and emits `instance.completed` per player.

  The raid lockout (weekly; the Operants' kill saves) is the instance manager's.

  Logging `[Raid]`; events `encounter.*`, `instance.completed`.
  """
  use BezgelorWorld.Script, map: 3040

  require Logger

  alias BezgelorWorld.Script.Context

  @event 595
  @world 3040
  @encounter "prime_evolutionary_operants"

  @operant 50_472
  @controller 50_979
  @panel 68_824
  @door 66_047
  @incinerator 65_932
  @exit_portal 70_392
  @instance_portal 14
  @panels_needed 6
  @breaker 61_597

  @start {1269.3, -762.69, 1372.2}
  @exit_start_at {1275.3, -762.69, 1368.2}
  @exit_end_at {1268.0, -800.5, 940.0}

  def public_event, do: @event
  def start_at, do: @start
  def panels_needed, do: @panels_needed

  # WorldLocation2 50188, beyond the door on the upper approach (floor -766.107).
  # The April 8, 2015 Carbine deep dive mentions a Holo-Crypt; its trigger and
  # location are design choices here. Event 595 requires Freebots and panels
  # before it credits the door, even though six panels alone open it physically.
  def checkpoint(%{door_open: true, door_credited: true}) do
    {:ok, %{world_id: @world, position: {1286.869, -765.852, 1039.269}, rotation: {0.0, 0.0, 0.0}},
     "Quarantine Door"}
  end

  def checkpoint(_run), do: nil

  @impl true
  def on_public_event_objective(@event, id, :succeeded, _count, ctx) do
    if id == objectives().door, do: {[], %{state(ctx) | door_credited: true}}, else: :ok
  end

  def on_public_event_objective(_, _, _, _, _), do: :ok

  @doc """
  The event's objectives, from the data (#242: no objective id in the scripts' code, the encounter's `objectives`
  block): `%{kill, immortal, hard_mode, freebots, panels, door}`.
  """
  def objectives do
    case encounter() do
      %{"objectives" => o} ->
        %{
          kill: o["kill"],
          immortal: o["immortal"],
          hard_mode: get_in(o, ["challenges", "hard_mode", "id"]),
          freebots: get_in(o, ["way_in", "freebots"]),
          panels: get_in(o, ["way_in", "panels"]),
          door: get_in(o, ["way_in", "door"])
        }

      _ ->
        %{kill: nil, immortal: nil, hard_mode: nil, freebots: nil, panels: nil, door: nil}
    end
  end

  defp encounter, do: Enum.find(BezgelorData.Instances.for_world(@world)["encounters"], &(&1["id"] == @encounter))

  @impl true
  def on_load(ctx) do
    defeated = MapSet.new((Context.instance(ctx) || %{})[:defeated] || [])
    cleared? = MapSet.member?(defeated, @encounter)
    Logger.info("[Raid] Initialization Core Y-83 #{inspect(Context.zone(ctx))}: #{MapSet.size(defeated)} encounters already defeated", zone_id: @world)

    o = objectives()
    %{panels: panels, freebots: freebots, door: door} = o

    # (in the event's order: an objective only takes progress once the one before it has succeeded)
    reopened =
      if cleared?,
        do: [
          {:public_event, :advance, @event, freebots, 4},
          {:public_event, :advance, @event, panels, @panels_needed},
          {:public_event, :advance, @event, door, 1},
          {:public_event, :advance, @event, o.kill, 1}
        ],
        else: []

    {[{:public_event, :start, @event}, {:timer, :setup, 300}] ++ doors(cleared?) ++ gear() ++ reopened,
     %{
       started_at: now(ctx),
       engaged: false,
       engaged_at: nil,
       dead: MapSet.new(),
       panels: MapSet.new(),
       door_open: cleared?,
       door_credited: cleared?,
       done: cleared?,
       hard: false,
       failed: MapSet.new(),
       deaths: 0,
       complete: false
     }}
  end

  defp doors(open?) do
    for %{"creature_id" => id, "position" => [x, y, z]} = d <- doors_data() do
      [{:spawn, id, {x / 1, y / 1, z / 1}, %{door: true, tag: {:door, id}, yaw: (d["yaw"] || 0) / 1 * :math.pi() / 180}}] ++
        if open?, do: [{:door, {:spawned, {:door, id}}, :open}], else: []
    end
    |> List.flatten()
  end

  defp doors_data, do: BezgelorData.Instances.for_world(@world)["doors"] || []

  defp gear do
    [{:spawn, @exit_portal, @exit_start_at, %{entity_type: @instance_portal, tag: :exit}}, {:timer, :gear_flags, 300}]
  end

  @impl true
  def on_timer(:setup, _data, _ctx) do
    inert = %{invulnerable: true, passive: true, stationary: true}

    for id <- [@panel, @incinerator, @breaker, @controller], reduce: [] do
      acc -> acc ++ [{:set_flags, {:creature_id, id}, inert}, {:auto_attack, {:creature_id, id}, false}]
    end
  end

  def on_timer(:gear_flags, _data, _ctx) do
    for tag <- [:exit, :exit_end], reduce: [] do
      acc -> acc ++ [{:set_flags, {:spawned, tag}, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, {:spawned, tag}, false}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- signals from the encounter --------------------------------------------------------------

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), data, ctx)

  defp signal("boss_engaged", _data, ctx) do
    s = state(ctx)
    {[], %{s | engaged: true, engaged_at: s.engaged_at || now(ctx)}}
  end

  defp signal("boss_reset", _data, ctx), do: {[], %{state(ctx) | engaged: false, engaged_at: nil, dead: MapSet.new()}}

  defp signal("challenge_failed", data, ctx), do: fail(ctx, get(data, :objective), get(data, :why))

  defp signal(_name, _data, _ctx), do: :ok

  defp get(data, key) when is_map(data), do: Map.get(data, key) || Map.get(data, Atom.to_string(key))
  defp get(_data, _key), do: nil

  # -- deaths -----------------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player} = player, _killer, ctx) do
    s = %{state(ctx) | deaths: state(ctx).deaths + 1}

    if s.engaged and not s.done do
      {more, s} = fail(%{ctx | state: s}, objectives().immortal, "Immortal: #{player.name} died")
      {more, s}
    else
      {[], s}
    end
  end

  def on_unit_death(%{type: :creature, creature_id: @operant, guid: guid}, _killer, ctx) do
    s = state(ctx)
    dead = MapSet.put(s.dead, guid)
    s = %{s | dead: dead}
    Logger.info("[Raid] an Operant is down: #{MapSet.size(dead)}/3", zone_id: @world)

    if MapSet.size(dead) >= 3, do: finish(%{ctx | state: s}), else: {[], s}
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  defp finish(ctx) do
    s = state(ctx)

    if s.done do
      {[], s}
    else
      o = objectives()
      won = [o.immortal | if(s.hard, do: [o.hard_mode], else: [])] |> Enum.reject(&(MapSet.member?(s.failed, &1) or is_nil(&1)))
      elapsed = now(ctx) - s.started_at
      Logger.info("[Raid] the Prime Evolutionary Operants are defeated after #{div(elapsed, 1000)} s (#{s.deaths} deaths); challenges held: #{inspect(won)}", zone_id: @world)
      Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Initialization Core Y-83", mechanic: "boss_down", outcome: @encounter})

      # (the challenges first: the kill can end the event, and a finished event takes no more progress)
      {Enum.map(won, &{:public_event, :advance, @event, &1, 1}) ++
         [{:public_event, :advance, @event, o.kill, 1}] ++
         [
           {:public_event, :complete, @event, :success},
           {:spawn, @exit_portal, @exit_end_at, %{entity_type: @instance_portal, tag: :exit_end}},
           {:timer, :gear_flags, 300}
         ], %{s | engaged: false, done: true, complete: true}}
    end
  end

  defp fail(ctx, objective, why) do
    s = state(ctx)

    if objective == nil or MapSet.member?(s.failed, objective) or s.complete do
      {[], s}
    else
      Logger.info("[Raid] challenge lost: #{why}", zone_id: @world)
      Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Initialization Core Y-83", mechanic: "challenge #{objective}", outcome: "failed"})
      {[{:public_event, :fail, @event, objective}], %{s | failed: MapSet.put(s.failed, objective)}}
    end
  end

  # -- the way in: panels, the door, the hard-mode panel --------------------------------------------

  @impl true
  def on_activate(player, %{creature_id: @panel} = unit, kind, ctx) when kind in [:activate, :plain, :interact] do
    s = state(ctx)
    guid = Map.get(unit, :guid)

    if guid == nil or MapSet.member?(s.panels, guid) or s.done do
      :ok
    else
      panels = MapSet.put(s.panels, guid)
      Logger.info("[Raid] #{player.name} activates a Control Panel (#{MapSet.size(panels)}/#{@panels_needed})", zone_id: @world)
      Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Initialization Core Y-83", mechanic: "control_panel", outcome: "#{MapSet.size(panels)}"})
      {[{:public_event, :advance, @event, objectives().panels, 1}], %{s | panels: panels}}
    end
  end

  def on_activate(player, %{creature_id: @door}, kind, ctx) when kind in [:activate, :plain, :interact] do
    s = state(ctx)

    cond do
      s.door_open ->
        :ok

      MapSet.size(s.panels) < @panels_needed ->
        [{:whisper, {:creature_id, @door}, player.guid, "The Quarantine Door is locked: activate the Control Panels (#{MapSet.size(s.panels)}/#{@panels_needed})."}]

      true ->
        Logger.info("[Raid] #{player.name} opens the Quarantine Door", zone_id: @world)
        {[{:door, {:spawned, {:door, @door}}, :open}, {:public_event, :advance, @event, objectives().door, 1}], %{s | door_open: true}}
    end
  end

  def on_activate(player, %{creature_id: @incinerator}, kind, ctx) when kind in [:activate, :plain, :interact] do
    s = state(ctx)

    cond do
      s.hard ->
        :ok

      s.engaged ->
        [{:whisper, {:creature_id, @incinerator}, player.guid, "The Organic Incinerator can only be armed before the pull."}]

      true ->
        Logger.info("[Raid] #{player.name} arms the Organic Incinerator: hard mode", zone_id: @world)
        Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Initialization Core Y-83", mechanic: "hard_mode", outcome: "armed"})
        {[{:signal, {:creature_id, @controller}, "hard_mode", %{}}], %{s | hard: true}}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # -- the end ----------------------------------------------------------------------------------------

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    s = state(ctx)
    elapsed_s = div(now(ctx) - s.started_at, 1000)
    o = objectives()
    held = Enum.count([o.immortal, o.hard_mode], &(not MapSet.member?(s.failed, &1) and (&1 != o.hard_mode or s.hard)))

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: @world,
        difficulty: BezgelorWorld.Script.Encounter.difficulty(ctx),
        duration_s: elapsed_s,
        medal: 0,
        medal_points: 0,
        deaths: s.deaths,
        challenges: held,
        outcome: to_string(result)
      })
    end

    Logger.info("[Raid] event 595 finished: #{result}, #{s.deaths} deaths, #{held} challenges held", zone_id: @world)
    :ok
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok
end
