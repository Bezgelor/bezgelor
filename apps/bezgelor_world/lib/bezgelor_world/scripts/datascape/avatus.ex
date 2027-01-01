defmodule BezgelorWorld.Scripts.Datascape.Avatus do
  @moduledoc """
  Avatus (Datascape, objective 399; Creature2 30505): the encounter block in
  `datascape.json` plus the grids, the Holo Hands and Cannons, the portals and the
  final showdown. Research: `docs/raids/datascape.md` ("7. Avatus").

    * **Grids** (reference, RaidCore: first 21 s into a main phase, then 112 s in
      phases 1 and 2, 81 s in phase 3): "SECURITY PROTOCOL: Gun Grid Activated" -
      Gun Grid (45321, cast 8 s, square 250), Laser Grid (46047) in phase 2, Threat
      Deterrent Grid (46066) in phase 3.
    * **Holo Hands and Cannons** (reference: 22 s into a phase, active 93 / 93 / 64
      s): two Holo Hands (48977) in phase 1, three Lateral Shot Cannons (47771) in
      phases 2 and 3 (hands 600,000 and cannons 500,000 health, designed); gone
      when their time is up.
    * **Portals** (reference: at 75 and 50 %, "Avatus' power begins to surge!
      Portals have opened!", at most 10 players per color): Avatus can't be hurt
      for the time the rooms take (90 s, designed); the color-room bosses stand on a
      ring around him (designed: the arenas of zones 2371-2373 are not placed):
      Mobius Physics Constructor (yellow) and Unstoppable Object Simulation (green)
      at 75 %, Excessive Force Protocol (red) and Infinite Logic Loop (blue) at 50 %
      (1,200,000 health each, designed). Dead, or the time up (the raid takes 40 % of
      its health, designed), Avatus goes on. Their challenges (2513-2516) are held
      unless lost: Tactical Strike (2515) is lost after 135 s (reference, derived
      135000 ms); the others' conditions (platforms, matrices, towers) are not tracked.
    * **Final Showdown** (reference: at 25 %, Avatus against the Caretaker, "destroy
      cannons every 23 s"): the Caretaker (32378) stands by, Avatus casts Clashing
      Forces (45779) every 23 s and two cannons come with it (500,000 health,
      designed); Avatus can be hurt.

  Script state for the simulator: `main` (phase 1-3), `rooms`, `grids`, `showdown`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}

  @event 157

  @hand 48_977
  @cannon 47_771
  @caretaker 32_378
  @rooms_75 [{:yellow, 46_267, 2513}, {:green, 32_272, 2516}]
  @rooms_50 [{:red, 46_268, 2515}, {:blue, 46_266, 2514}]
  @room_health 1_200_000
  # The Best Defense (2516) is a pool of 18 towers (type 21): held, it is filled at the end
  @room_amount %{2516 => 18}
  @tactical_strike 2515
  @tactical_ms 135_000

  @gun_grid 45_321
  @laser_grid 46_047
  @threat_grid 46_066
  @clash 45_779

  @grid_first 21_000
  @grid_every %{1 => 112_000, 2 => 112_000, 3 => 81_000}
  @holo_first 22_000
  @holo_window %{1 => 93_000, 2 => 93_000, 3 => 64_000}
  @hand_health 600_000
  @cannon_health 500_000
  @portal_ms 90_000
  @portal_loss 0.4
  @clash_every 23_000
  @ring 40.0

  @doc "The grid spell of a main phase."
  def grid_spell(1), do: @gun_grid
  def grid_spell(2), do: @laser_grid
  def grid_spell(3), do: @threat_grid
  def grid_spell(_), do: @gun_grid

  @doc "The color rooms of a portal opening (1: 75 %, 2: 50 %): `[{color, creature id, challenge}]`."
  def rooms(1), do: @rooms_75
  def rooms(2), do: @rooms_50

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      centre =
        case Context.owner(ctx) do
          %{position: p} -> p
          _ -> {0.0, 0.0, 0.0}
        end

      {[], Map.merge(state(ctx), %{centre: centre, main: 1, portals: 0, rooms: %{}, room_bosses: [], grids: 0, adds: 0, showdown: false, failed_rooms: [], room_started: nil})}
    end)
  end

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn ctx ->
      {main_phase(1), %{state(ctx) | main: 1}}
    end)
  end

  defp main_phase(_main), do: [{:timer, :grid, @grid_first}, {:timer, :holo, @holo_first}]

  # -- grids -------------------------------------------------------------------------------------

  @impl true
  def on_timer(:grid, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil -> :ok
      s.phase in ["portals1", "portals2"] -> :ok
      true ->
        name = Enum.at(["Gun Grid", "Laser Grid", "Threat Deterrent Grid"], min(s.main, 3) - 1)
        Logger.info("[Script] Avatus: SECURITY PROTOCOL: #{name} Activated.", zone_id: ctx.world_id)
        mechanic(ctx, "grid", String.downcase(String.replace(name, " ", "_")))

        {[{:yell, :self, "SECURITY PROTOCOL: #{name} Activated."}, {:cast, :self, grid_spell(s.main), :self}, {:timer, :grid, Map.get(@grid_every, min(s.main, 3))}],
         %{s | grids: s.grids + 1}}
    end
  end

  # Hands (phase 1) or Cannons (phases 2 and 3).
  def on_timer(:holo, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil or s.phase in ["portals1", "portals2"] ->
        :ok

      true ->
        {cx, cy, cz} = s.centre
        {id, count, health} = if s.main == 1, do: {@hand, 2, @hand_health}, else: {@cannon, 3, @cannon_health}
        n = s.adds + 1
        tag = {:holo, n}
        Logger.info("[Script] Avatus: #{count} #{if s.main == 1, do: "Holo Hands", else: "Holo Cannons"} (phase #{s.main})", zone_id: ctx.world_id)
        mechanic(ctx, if(s.main == 1, do: "holo_hands", else: "holo_cannons"), "spawned")

        spawns =
          for k <- 0..(count - 1) do
            a = 2 * :math.pi() * k / count + 0.4
            {:spawn, id, {cx + 30.0 * :math.cos(a), cy, cz + 30.0 * :math.sin(a)}, %{tag: tag, faction: 1209, level: 50, aggro: true}}
          end

        {spawns ++ [{:timer, {:holo_flags, tag, health}, 400}, {:timer, {:holo_gone, tag}, Map.get(@holo_window, min(s.main, 3))}], %{s | adds: n}}
    end
  end

  def on_timer({:holo_flags, tag, health}, _data, _ctx), do: [{:set_max_health, {:spawned, tag}, health}]
  def on_timer({:holo_gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  # -- portals --------------------------------------------------------------------------------------

  def on_timer(:portal_over, _data, ctx) do
    s = state(ctx)

    if s.room_bosses != [] do
      Logger.info("[Script] Avatus: the rooms took too long", zone_id: ctx.world_id)
      mechanic(ctx, "portals", "timeout")
      raid = for p <- Context.players(ctx), p.alive?, do: {:hurt, p.guid, round((p.max_health || 1) * @portal_loss), nil}

      # The red room's boss goes with the portals, not by the raid: its challenge is lost now. Left open, it would
      # succeed with the event, as a timed bonus does (`PublicEvent.finish/3`), if Avatus died within its 135 s.
      {lost, s} = if red_standing?(s), do: tactical_lost(s), else: {[], s}
      {raid ++ lost ++ close_portals(ctx, s), %{s | room_bosses: []}}
    else
      :ok
    end
  end

  def on_timer({:room_flags, tag}, _data, _ctx), do: [{:set_max_health, {:spawned, tag}, @room_health}]

  def on_timer(:tactical_strike, _data, ctx) do
    s = state(ctx)

    if red_standing?(s), do: tactical_lost(s), else: :ok
  end

  # -- showdown -----------------------------------------------------------------------------------------

  def on_timer(:clash, _data, ctx) do
    s = state(ctx)

    if s.showdown and s.phase != nil do
      {cx, cy, cz} = s.centre
      n = s.adds + 1
      tag = {:holo, n}

      {[{:cast, :self, @clash, :self}] ++
         for(k <- 0..1, do: {:spawn, @cannon, {cx + 25.0 * :math.cos(k * :math.pi() + 1.0), cy, cz + 25.0 * :math.sin(k * :math.pi() + 1.0)}, %{tag: tag, faction: 1209, level: 50, aggro: true}}) ++
         [{:timer, {:holo_flags, tag, @cannon_health}, 400}, {:timer, {:holo_gone, tag}, @clash_every * 2}, {:timer, :clash, @clash_every}],
       %{s | adds: n}}
    else
      :ok
    end
  end

  def on_timer(:caretaker_flags, _data, _ctx),
    do: [{:set_flags, {:spawned, :caretaker}, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, {:spawned, :caretaker}, false}]

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # -- phases (from the JSON's on_enter signals) ------------------------------------------------------------

  @impl true
  def on_signal("portals", _data, ctx) do
    s = state(ctx)
    n = s.portals + 1
    rooms = rooms(min(n, 2))
    {cx, cy, cz} = s.centre
    Logger.info("[Script] Avatus: Portals have opened! (#{n})", zone_id: ctx.world_id)
    mechanic(ctx, "portals", "opened_#{n}")

    spawns =
      for {{color, id, _obj}, k} <- Enum.with_index(rooms) do
        a = k * :math.pi() + 0.7
        {:spawn, id, {cx + @ring * :math.cos(a), cy, cz + @ring * :math.sin(a)}, %{tag: {:room, color}, faction: 1209, level: 50, aggro: true}}
      end

    flags = for {color, _, _} <- rooms, do: {:timer, {:room_flags, {:room, color}}, 400}
    bosses = for {color, id, obj} <- rooms, do: {color, {id, obj}}

    # (the event counts the client's failure time, the same 135 s, from the opening)
    tactical =
      if Enum.any?(rooms, fn {c, _, _} -> c == :red end),
        do: [
          {:public_event, :activate, @event, @tactical_strike},
          {:timer, :tactical_strike, @tactical_ms}
        ],
        else: []

    {[
       {:yell, :self, "Avatus' power begins to surge! Portals have opened!"},
       {:set_flags, :self, %{invulnerable: true}}
     ] ++ spawns ++ flags ++ tactical ++ [{:timer, :portal_over, @portal_ms}],
     %{s | portals: n, room_bosses: bosses, rooms: Map.new(bosses)}}
  end

  def on_signal("showdown", _data, ctx) do
    s = state(ctx)
    {cx, cy, cz} = s.centre
    Logger.info("[Script] Avatus: the Final Showdown (the Caretaker)", zone_id: ctx.world_id)
    mechanic(ctx, "showdown", "started")

    {[
       {:yell, :self, "The Caretaker stands against Avatus!"},
       {:spawn, @caretaker, {cx - 18.0, cy, cz}, %{tag: :caretaker, faction: 1209, level: 50}},
       {:timer, :caretaker_flags, 400},
       {:timer, :clash, 5_000},
       {:cancel_timer, :holo}
     ], %{s | showdown: true, main: 3}}
  end

  # A color room's boss died.
  def on_signal(:room_down, creature_id, ctx) do
    s = state(ctx)
    color = Enum.find_value(s.rooms, fn {c, {id, _}} -> if id == creature_id, do: c end)

    if color != nil and Enum.any?(s.room_bosses, fn {c, _} -> c == color end) do
      {_, obj} = s.rooms[color]
      room_bosses = Enum.reject(s.room_bosses, fn {c, _} -> c == color end)
      held = if obj in s.failed_rooms, do: [], else: [{:public_event, :advance, @event, obj, Map.get(@room_amount, obj, 1)}]
      mechanic(ctx, "room", "#{color}_down")

      if room_bosses == [] do
        {held ++ close_portals(ctx, s), %{s | room_bosses: []}}
      else
        {held, %{s | room_bosses: room_bosses}}
      end
    else
      :ok
    end
  end

  def on_signal(:main_phase, main, ctx) do
    {main_phase(main), %{state(ctx) | main: main}}
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  defp red_standing?(s), do: List.keymember?(s.room_bosses, :red, 0)

  defp tactical_lost(s),
    do:
      {[{:public_event, :fail, @event, @tactical_strike}],
       %{s | failed_rooms: [@tactical_strike | s.failed_rooms]}}

  # The rooms are done: Avatus goes on in the next main phase.
  defp close_portals(ctx, s) do
    main = min(s.main + 1, 3)
    Logger.info("[Script] Avatus: the portals close, phase #{main}", zone_id: ctx.world_id)

    [
      {:cancel_timer, :portal_over},
      {:cancel_timer, :tactical_strike},
      {:set_flags, :self, %{invulnerable: false}},
      {:signal, :self, :phase, main},
      {:signal, :self, :main_phase, main}
    ] ++ for(c <- [:yellow, :green, :red, :blue], do: {:despawn, {:spawned, {:room, c}}})
  end

  # -- reset, death ------------------------------------------------------------------------------------------

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      s = state(ctx)

      {cleanup(s) ++
         [
           {:set_flags, :self, %{invulnerable: false}},
           {:public_event, :deactivate, @event, @tactical_strike}
         ],
       %{
         s
         | main: 1,
           portals: 0,
           rooms: %{},
           room_bosses: [],
           grids: 0,
           adds: 0,
           showdown: false,
           failed_rooms: []
       }}
    end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx -> {cleanup(state(ctx)), state(ctx)} end)
  end

  defp cleanup(s) do
    holos = for n <- 1..max(s.adds, 1), do: {:despawn, {:spawned, {:holo, n}}}
    holos ++ for(c <- [:yellow, :green, :red, :blue], do: {:despawn, {:spawned, {:room, c}}}) ++ [{:despawn, {:spawned, :caretaker}}]
  end

  defp mechanic(ctx, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Avatus", mechanic: mechanic, outcome: outcome, world_id: ctx.world_id, instance_id: instance_id})
  end
end

defmodule BezgelorWorld.Scripts.Datascape.ColorRoom do
  @moduledoc """
  A color-room boss of Avatus's portals (Creature2 46267 Mobius Physics Constructor
  yellow, 32272 Unstoppable Object Simulation green, 46268 Excessive Force Protocol
  red, 46266 Infinite Logic Loop blue): its death is told to Avatus
  (`BezgelorWorld.Scripts.Datascape.Avatus`).
  """
  use BezgelorWorld.Script, creature: [46_267, 32_272, 46_268, 46_266]

  alias BezgelorWorld.Script.Context

  @impl true
  def on_death(_killer, ctx) do
    id = Context.owner(ctx) && Context.owner(ctx).creature_id
    [{:signal, {:creature_id, 30_505}, :room_down, id}]
  end
end
