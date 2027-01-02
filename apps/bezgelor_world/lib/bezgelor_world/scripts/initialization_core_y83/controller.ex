defmodule BezgelorWorld.Scripts.InitializationCoreY83.Controller do
  @moduledoc """
  The fight of the Prime Evolutionary Operants, run by the encounter's invisible controller (Creature2 50979
  "Augmenters God Unit"; the Operants are `InitializationCoreY83.Operants`). Research:
  `docs/raids/initialization-core-y83.md` ("Encounter: Prime Evolutionary Operants").

  **Three Operants, one compromised** (reference: RaidCore's header, "at any moment, one of them is compromised
  ... switch boss occur at 60% and 20% of health"). The north Operant starts compromised. Everyone damages the
  compromised one (it takes 25 % more); the tanks hold the other two.

  **The switches** (reference for the thresholds, **guess** for what they do to the others). Each Operant has
  its own health. When the compromised Operant reaches 60 % it starts a *Transmission*; afterwards the
  compromise moves to the next Operant that has not reached 60 % yet (north, west, east, ...). When all three
  have, the same happens at 20 %. When the last one reaches 20 % the Decontamination Sequence begins instead.
  That is five Transmissions. Whether the retail health thresholds were per Operant or shared is not recorded
  anywhere we can read (RaidCore's handler is per unit).

  **Transmission** (Spell4 71356, derived: a 12 s cast that stuns the caster; Group Pull 71468; Fallout 75194 /
  75195; Expulsion 71355): "ENGAGING TECHNOPHAGE TRASMISSION" (datachron, reference). The Operant that casts it
  can't be hurt, the raid is pulled in to it (designed: placed 2.5 m from it) and has 12 s to get out through
  the *Fallout maze*: rings of three 40-50 degree cones (the client's rows: circle r4.2, cones at radii 6-10,
  12-17, 19-24, 26-32, 34-40), the first Transmission with the rings 6-10 and 19-24 (Spell4 75194's telegraphs),
  the others with all five (75195's). The rings turn (designed: 15 degrees a second, each in the other
  direction; the client's Fallout Spin proxies are forced moves), and whoever stands in a cone takes a tick
  (designed: 5 % of maximum health each 0.5 s). At the end *Expulsion* (circle r40) hits everyone still within 40 m
  (designed: 45 %). Strain Incubation is purged (reference: patch 05/05/2015 and 06/02/2015) and a Sternum Buster
  comes out of everyone who had it; the compromise moves on; the next Radiation Bath is 40 s after (reference).

  **Radiation Bath** (Spell4 71164, derived: cast 5 s, channel 4.5 s, 3 cones r6-15 at 45 degrees and a circle
  r3.8; timers reference: first at 27 s, then every ~26 s, 40 s after a Transmission): "<player> is being
  irradiated!". The player is the target (never one the Operants are attacking: Protect Tank Fluff 71153,
  derived); 5 s later the bath opens for 10 s (71188, derived). Standing in it clears Strain Incubation (patch
  05/05/2015: the cones are beneficial), the circle also hurts (designed: 3 % a second).

  **Strain Incubation** (Spell4 49303, derived: a 40 s DoT, then Chest Burst 48608): the players an Operant's
  Strain Injection hits. Its end hurts (designed: 20 %) and a Sternum Buster (Creature2 50425) comes out; so
  does its removal by the bath or a Transmission (reference: RaidCore, the patch notes).

  **The links and the Decontamination Sequence**: an Operant's 15 Nanostrain stacks (the Operant's module) corrupt
  a Prime Purifier: "A Prime Purifier has been corrupted!" and "INITIATING DECONTAMINATION SEQUENCE" (data-
  chron, reference); a System Reboot (Spell4 80412, a 20 s cast, derived) follows that wipes the raid unless the
  stacks are gone by its end (designed). The same wipe comes at the hard enrage, 15 minutes after the pull
  (**guess**: no source gives one). When all three Operants are at 20 % they hit 1.5 times as hard and the circuits are flushed (designed): the burn.

  Script state for the simulator and the portal: `fight` (`nil` or `%{compromised, goal, transmissions, maze, incubating,
  baths, final, ...}`).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.InitializationCoreY83.Fight

  @operant 50_472
  @breaker 61_597
  @buster 50_425
  @field 16_623
  @name "Prime Evolutionary Operants"

  @transmission_yell "ENGAGING TECHNOPHAGE TRASMISSION"
  @purifier_yell "A Prime Purifier has been corrupted!"
  @decontamination_yell "INITIATING DECONTAMINATION SEQUENCE"
  @irradiated "%s is being irradiated!"

  @bath_spell 71_164
  @expulsion_spell 71_355
  @reboot_spell 80_412
  @fallout_casts %{1 => 75_194, 2 => 75_195}

  @bath_first_ms 27_000
  @bath_every_ms 26_000
  @bath_jitter_ms 1_000
  @bath_after_transmission_ms 40_000
  @bath_cast_ms 5_000
  @bath_open_ms 10_000
  @bath_tick_ms 1_000
  @bath_tick_pct 3.0
  # TelegraphDamage 11577 (circle r3.8) and 11583-11585 (three cones, 6-15 m, 45 degrees) of Spell4 71188
  @bath_circle 11_577
  @bath_cones [11_583, 11_584, 11_585]

  @incubation_ms 40_000
  @burst_pct 20.0
  @buster_aggro_range 60.0

  @maze_ms 12_000
  @maze_tick_ms 500
  @maze_tick_pct 5.0
  @maze_spin_deg_s 15.0
  @pull_radius 2.5
  @expulsion_radius 40.0
  @expulsion_pct 45.0
  # The cast-time rows of Spell4 75195 (TelegraphDamage): the circle and the five rings of three cones
  @maze_circle 15_460
  @maze_rings [[15_461, 15_463, 15_465], [15_466, 15_467, 15_468], [15_469, 15_470, 15_471], [15_472, 15_473, 15_474], [15_475, 15_476, 15_477]]
  # the first Transmission uses the rings of Spell4 75194 (6-10 and 19-24)
  @first_rings [0, 2]

  @reboot_ms 20_000
  @enrage_ms 900_000
  @link_back_ms 20_000

  def maze_ms, do: @maze_ms
  def expulsion_radius, do: @expulsion_radius
  def enrage_ms, do: @enrage_ms

  @doc "The maze's rings (lists of TelegraphDamage rows) for the n-th Transmission, with the index of each (the spin direction alternates)."
  def rings(1), do: for(i <- @first_rings, do: {i, Enum.at(@maze_rings, i)})
  def rings(_n), do: Enum.with_index(@maze_rings) |> Enum.map(fn {rows, i} -> {i, rows} end)

  @doc "The yaw of ring `index` `elapsed_ms` into the maze that began facing `yaw`."
  def ring_yaw(yaw, index, elapsed_ms) do
    dir = if rem(index, 2) == 0, do: 1.0, else: -1.0
    yaw + dir * @maze_spin_deg_s * elapsed_ms / 1000 * :math.pi() / 180
  end

  @doc "Is a player at `position` in a cone (or the middle circle) of the n-th Transmission's maze, `elapsed_ms` in?"
  def in_maze?(n, centre, yaw, elapsed_ms, position) do
    Fight.inside?(Fight.telegraph(@maze_circle, centre, yaw), position) or
      Enum.any?(rings(n), fn {i, rows} -> Fight.inside_any?(rows, centre, ring_yaw(yaw, i, elapsed_ms), position) end)
  end

  @doc "Is a player at `position` in the bath at `pos` (`:circle`, `:cone` or nil)? The cones point as the bath does (yaw 0)."
  def in_bath?(pos, position) do
    cond do
      Fight.inside?(Fight.telegraph(@bath_circle, pos, 0.0), position) -> :circle
      Fight.inside_any?(@bath_cones, pos, 0.0, position) -> :cone
      true -> nil
    end
  end

  # The order the compromise travels, and where each Operant stands (by its place).
  def side_of({x, _y, z}) do
    cond do
      z < 860.0 -> :north
      x < 1268.0 -> :west
      true -> :east
    end
  end

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[{:set_flags, :self, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, :self, false}], Map.merge(state(ctx), %{fight: nil, hard: false})}
    end)
  end

  # -- signals ------------------------------------------------------------------------------------

  @impl true
  def on_signal(name, data, ctx) when is_atom(name), do: signal(Atom.to_string(name), data, ctx)
  def on_signal(name, data, ctx) when is_binary(name), do: signal(name, data, ctx)
  def on_signal(name, data, ctx), do: super(name, data, ctx)

  defp signal("hard_mode", _data, ctx) do
    {[{:signal, {:creature_id, @operant}, "hard_mode", %{}}], %{state(ctx) | hard: true}}
  end

  defp signal("engaged", _data, ctx) do
    s = state(ctx)

    if s.fight do
      :ok
    else
      operants = Context.creatures(ctx, @operant)
      units = Map.new(operants, &{side_of(&1.position), &1.guid})
      order = for side <- [:north, :west, :east], guid = units[side], do: guid
      first = List.first(order)
      links = for b <- Context.creatures(ctx, @breaker), do: b.position

      Logger.info("[Script] Operants engaged: #{length(order)} Operants, #{first} compromised", zone_id: ctx.world_id)
      Fight.mechanic(ctx, @name, "fight", "engaged")

      fight = %{
        started: now(ctx),
        units: Map.new(units, fn {side, g} -> {g, side} end),
        order: order,
        compromised: first,
        crossed: Map.new(order, &{&1, MapSet.new()}),
        goal: 60,
        transmissions: 0,
        maze: nil,
        incubating: %{},
        bath: nil,
        baths: 0,
        final: false,
        down: MapSet.new(),
        corrupted: MapSet.new(),
        reboot: nil,
        links: links
      }

      {[
         {:signal, {:creature_id, @operant}, "compromise", %{guid: first}},
         {:timer, :bath, @bath_first_ms},
         {:timer, :enrage_reboot, @enrage_ms}
       ], %{s | fight: fight}}
    end
  end

  defp signal("threshold", data, ctx) do
    s = state(ctx)
    f = s.fight
    unit = get(data, :unit)
    level = get(data, :level)

    cond do
      f == nil or unit == nil ->
        :ok

      true ->
        # (a hit that skips a threshold enters only the deeper phase: crossing 20 % is crossing 60 % too)
        levels = for l <- [60, 20], l >= level, do: l
        f = %{f | crossed: Map.update(f.crossed, unit, MapSet.new(levels), &MapSet.union(&1, MapSet.new(levels)))}
        s = %{s | fight: f}

        cond do
          unit != f.compromised or f.maze != nil or f.final or level != f.goal -> {[], s}
          level == 20 and all_crossed?(f, 20) -> go_final(ctx, s)
          true -> begin_transmission(ctx, s, unit, level)
        end
    end
  end

  defp signal("injected", data, ctx) do
    s = state(ctx)

    if s.fight == nil do
      :ok
    else
      now = now(ctx)
      players = for g <- get(data, :players) || [], match?(%{alive?: true}, Context.player(ctx, g)), not Map.has_key?(s.fight.incubating, g), do: g

      Enum.each(players, &Logger.info("[Script] Operants: Strain Incubation on #{&1}", zone_id: ctx.world_id))
      if players != [], do: Fight.mechanic(ctx, @name, "strain_incubation", "injected_#{length(players)}")

      incubating = Enum.reduce(players, s.fight.incubating, &Map.put(&2, &1, now + @incubation_ms))
      {for(g <- players, do: {:timer, {:burst, g}, @incubation_ms}), %{s | fight: %{s.fight | incubating: incubating}}}
    end
  end

  defp signal("link_broken", data, ctx) do
    s = state(ctx)

    if s.fight == nil do
      :ok
    else
      f = %{s.fight | corrupted: MapSet.delete(s.fight.corrupted, get(data, :unit))}
      {for(p <- get(data, :positions) || [], do: {:timer, {:link_back, p}, @link_back_ms}), %{s | fight: f}}
    end
  end

  defp signal("purifier_corrupted", data, ctx) do
    s = state(ctx)
    f = s.fight

    cond do
      f == nil ->
        :ok

      true ->
        f = %{f | corrupted: MapSet.put(f.corrupted, get(data, :unit))}
        {actions, f} = start_reboot(ctx, f, true)
        {actions, %{s | fight: f}}
    end
  end

  defp signal("operant_down", data, ctx) do
    s = state(ctx)
    f = s.fight

    if f == nil do
      :ok
    else
      down = MapSet.put(f.down, get(data, :guid))

      if MapSet.size(down) >= length(f.order) do
        Logger.info("[Script] Operants: all three are down", zone_id: ctx.world_id)
        Fight.mechanic(ctx, @name, "fight", "defeated")
        {[{:cancel_timers}] ++ cleanup(ctx, f), %{s | fight: nil}}
      else
        {[], %{s | fight: %{f | down: down}}}
      end
    end
  end

  defp signal("evaded", _data, ctx) do
    s = state(ctx)

    if s.fight == nil do
      :ok
    else
      f = s.fight
      Logger.info("[Script] Operants: reset (wipe or leash)", zone_id: ctx.world_id)
      Fight.mechanic(ctx, @name, "fight", "reset")
      links = restore_links(ctx, f.links)
      {[{:cancel_timers}, {:signal, {:creature_id, @operant}, "transmit_end", %{}}] ++ cleanup(ctx, f) ++ links, %{s | fight: nil}}
    end
  end

  defp signal(_name, _data, _ctx), do: :ok

  # -- Radiation Bath ----------------------------------------------------------------------------------

  @impl true
  def on_timer(:bath, _data, ctx) do
    s = state(ctx)
    f = s.fight

    cond do
      f == nil ->
        :ok

      f.maze != nil or f.bath != nil ->
        [{:timer, :bath, 2_000}]

      true ->
        case bath_target(ctx) do
          nil ->
            [{:timer, :bath, 2_000}]

          target ->
            n = f.baths + 1
            tag = {:bath, n}
            Logger.info("[Script] Operants: #{target.name} is being irradiated (bath #{n})", zone_id: ctx.world_id)
            Fight.mechanic(ctx, @name, "radiation_bath", "target_#{n}")

            {[{:yell, :self, String.replace(@irradiated, "%s", to_string(target.name))}] ++
               Fight.hazard(tag, @field, target.position, @bath_spell) ++
               [
                 {:timer, {:bath_open, n}, @bath_cast_ms, %{pos: target.position}},
                 {:timer, {:hazard, tag}, @bath_cast_ms + @bath_open_ms + 500},
                 {:timer, :bath, @bath_cast_ms + @bath_open_ms + jitter(@bath_every_ms - @bath_cast_ms - @bath_open_ms)}
               ], %{s | fight: %{f | baths: n}}}
        end
    end
  end

  def on_timer({:bath_open, n}, data, ctx) do
    s = state(ctx)
    f = s.fight

    if f == nil or f.maze != nil do
      :ok
    else
      pos = get(data, :pos)
      {[{:timer, :bath_tick, @bath_tick_ms}], %{s | fight: %{f | bath: %{n: n, pos: pos, until: now(ctx) + @bath_open_ms}}}}
    end
  end

  def on_timer(:bath_tick, _data, ctx) do
    s = state(ctx)
    f = s.fight

    cond do
      f == nil or f.bath == nil ->
        :ok

      now(ctx) >= f.bath.until or f.maze != nil ->
        {[], %{s | fight: %{f | bath: nil}}}

      true ->
        inside = for p <- alive_players(ctx), where = in_bath?(f.bath.pos, p.position), where != nil, do: {p, where}
        hurt = for {p, :circle} <- inside, do: Fight.pct_hit(p, @bath_tick_pct)
        {purged, f} = purge(ctx, f, Enum.map(inside, fn {p, _} -> p.guid end))
        {hurt ++ purged ++ [{:timer, :bath_tick, @bath_tick_ms}], %{s | fight: f}}
    end
  end

  # -- Strain Incubation ------------------------------------------------------------------------------

  def on_timer({:burst, guid}, _data, ctx) do
    s = state(ctx)
    f = s.fight

    if f == nil or not Map.has_key?(f.incubating, guid) do
      :ok
    else
      f = %{f | incubating: Map.delete(f.incubating, guid)}

      case Context.player(ctx, guid) do
        %{alive?: true} = p ->
          Logger.info("[Script] Operants: #{p.name}'s Strain Incubation bursts", zone_id: ctx.world_id)
          Fight.mechanic(ctx, @name, "strain_incubation", "burst")
          {[Fight.pct_hit(p, @burst_pct)] ++ buster(p.position), %{s | fight: f}}

        _ ->
          {[], %{s | fight: f}}
      end
    end
  end

  # -- Transmission ---------------------------------------------------------------------------------

  def on_timer(:maze, _data, ctx) do
    s = state(ctx)
    f = s.fight

    if f == nil or f.maze == nil do
      :ok
    else
      m = f.maze
      elapsed = now(ctx) - m.at

      hurt =
        for p <- alive_players(ctx), in_maze?(m.n, m.centre, m.yaw, elapsed, p.position), do: Fight.pct_hit(p, @maze_tick_pct)

      Fight.mechanic(ctx, @name, "fallout", "tick_#{length(hurt)}")
      hurt ++ [{:timer, :maze, @maze_tick_ms}]
    end
  end

  def on_timer(:maze_end, _data, ctx) do
    s = state(ctx)
    f = s.fight

    if f == nil or f.maze == nil do
      :ok
    else
      m = f.maze
      players = alive_players(ctx)
      caught = for p <- players, Fight.dist2d(p.position, m.centre) <= @expulsion_radius, do: p
      Logger.info("[Script] Operants: Transmission #{m.n} ends, Expulsion hits #{length(caught)}", zone_id: ctx.world_id)
      Fight.mechanic(ctx, @name, "expulsion", "hit_#{length(caught)}")

      {purged, f} = purge(ctx, f, Enum.map(players, & &1.guid))
      f = %{f | maze: nil, bath: nil}
      {next_actions, f} = next_compromised(ctx, f, m.unit)

      {[{:cancel_timer, :maze}, {:cast, m.unit, @expulsion_spell, :self}] ++ Enum.map(caught, &Fight.pct_hit(&1, @expulsion_pct)) ++ purged ++
         [{:signal, {:creature, m.unit}, "transmit_end", %{}}, {:signal, {:creature_id, @operant}, "stacks_clear", %{}}, {:timer, :bath, @bath_after_transmission_ms}] ++
         next_actions, %{s | fight: %{f | corrupted: MapSet.new()}}}
    end
  end

  # -- links, the Decontamination Sequence, the enrage -----------------------------------------------------

  def on_timer({:link_back, pos}, _data, ctx) do
    s = state(ctx)

    if s.fight == nil do
      :ok
    else
      if Enum.any?(Context.creatures(ctx, @breaker), &(Fight.dist2d(&1.position, pos) < 1.0)),
        do: :ok,
        else: [{:spawn, @breaker, pos, %{tag: :links, faction: 1209, level: 50}}, {:timer, :link_flags, 300}]
    end
  end

  def on_timer(:link_flags, _data, _ctx),
    do: [{:set_flags, {:creature_id, @breaker}, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, {:creature_id, @breaker}, false}]

  def on_timer(:enrage_reboot, _data, ctx) do
    s = state(ctx)

    if s.fight == nil do
      :ok
    else
      Logger.info("[Script] Operants: the hard enrage", zone_id: ctx.world_id)
      Fight.mechanic(ctx, @name, "enrage", "reboot")
      {actions, f} = start_reboot(ctx, s.fight, false)
      {actions, %{s | fight: f}}
    end
  end

  # The cast ran out: the raid dies unless the stacks were cleared (always, at the enrage).
  def on_timer(:reboot_end, _data, ctx) do
    s = state(ctx)
    f = s.fight

    cond do
      f == nil or f.reboot == nil ->
        :ok

      f.reboot.enrage or MapSet.size(f.corrupted) > 0 ->
        Logger.info("[Script] Operants: System Reboot wipes the raid", zone_id: ctx.world_id)
        Fight.mechanic(ctx, @name, "system_reboot", "wipe")
        {Enum.map(alive_players(ctx), &Fight.lethal/1), %{s | fight: %{f | reboot: nil}}}

      true ->
        Logger.info("[Script] Operants: System Reboot is stopped, the stacks are gone", zone_id: ctx.world_id)
        Fight.mechanic(ctx, @name, "system_reboot", "stopped")
        {[], %{s | fight: %{f | reboot: nil}}}
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # -- helpers ---------------------------------------------------------------------------------------------

  # A System Reboot (Spell4 80412, a 20 s cast) after a Purifier fell, or at the enrage.
  defp start_reboot(ctx, f, purifier?) do
    if f.reboot != nil do
      {[], f}
    else
      Fight.mechanic(ctx, @name, "system_reboot", if(purifier?, do: "purifier_corrupted", else: "enrage"))

      {[{:yell, :self, @purifier_yell}, {:yell, :self, @decontamination_yell}, {:cast, :self, @reboot_spell, :self}, {:timer, :reboot_end, @reboot_ms}],
       %{f | reboot: %{until: now(ctx) + @reboot_ms, enrage: not purifier?}}}
    end
  end

  defp begin_transmission(ctx, s, unit, level) do
    f = s.fight
    n = f.transmissions + 1

    case Context.creature(ctx, unit) do
      nil ->
        {[], s}

      src ->
        centre = src.position
        yaw = Fight.yaw_to(centre, {1268.0, centre |> elem(1), 876.0})
        until = now(ctx) + @maze_ms
        # (Not one in the Void: a push has no caster and would reach them there.)
        pulled = Context.reached(ctx, alive_players(ctx))
        Logger.info("[Script] Operants: Transmission #{n} from #{unit} at #{level} %", zone_id: ctx.world_id)
        Fight.mechanic(ctx, @name, "transmission", "begun_#{n}")

        pull =
          pulled
          |> Enum.with_index()
          |> Enum.map(fn {p, i} ->
            {x, y, z} = centre
            a = 2 * :math.pi() * i / max(length(pulled), 1)
            {:push, p.guid, {x + @pull_radius * :math.cos(a), y, z + @pull_radius * :math.sin(a)}}
          end)

        maze = %{n: n, unit: unit, at: now(ctx), until: until, centre: centre, yaw: yaw, level: level}

        {[
           {:yell, :self, @transmission_yell},
           {:signal, {:creature_id, @operant}, "compromise", %{guid: nil}},
           {:signal, {:creature, unit}, "transmit", %{n: n, until: until, centre: centre, yaw: yaw}},
           {:cast, unit, Map.get(@fallout_casts, min(n, 2)), :self}
         ] ++ pull ++ [{:timer, :maze, @maze_tick_ms}, {:timer, :maze_end, @maze_ms}],
         %{s | fight: %{f | maze: maze, transmissions: n}}}
    end
  end

  # After a Transmission by `unit`: the compromise moves to the next Operant that has not reached the goal,
  # or the goal drops from 60 to 20 % (when all have reached 60).
  defp next_compromised(_ctx, f, unit) do
    {goal, next} =
      case pick_next(f, unit, 60) do
        nil -> {20, pick_next(f, unit, 20)}
        guid -> {60, guid}
      end

    if next, do: move_compromise(f, next, goal), else: {[], %{f | compromised: nil}}
  end

  defp all_crossed?(f, level), do: Enum.all?(f.order, fn g -> MapSet.member?(f.down, g) or MapSet.member?(Map.get(f.crossed, g, MapSet.new()), level) end)

  # All three at 20 %: the burn (no Transmission: there is nobody left to switch to).
  defp go_final(ctx, s) do
    f = s.fight
    Logger.info("[Script] Operants: all three at 20 %, the Decontamination burn", zone_id: ctx.world_id)
    Fight.mechanic(ctx, @name, "fight", "decontamination_burn")

    {[
       {:signal, {:creature_id, @operant}, "compromise", %{guid: nil}},
       {:signal, {:creature_id, @operant}, "stacks_clear", %{}},
       {:signal, {:creature_id, @operant}, "final", %{}}
     ], %{s | fight: %{f | final: true, goal: 20, compromised: nil, corrupted: MapSet.new()}}}
  end

  defp move_compromise(f, next, goal) do
    {[{:signal, {:creature_id, @operant}, "compromise", %{guid: next}}], %{f | compromised: next, goal: goal}}
  end

  # The next live Operant in the order (after `unit`) that has not reached `goal`.
  defp pick_next(f, unit, goal) do
    order = f.order
    i = Enum.find_index(order, &(&1 == unit)) || -1
    n = length(order)

    Enum.find_value(1..n, fn k ->
      g = Enum.at(order, rem(i + k, n))
      if not MapSet.member?(f.down, g) and not MapSet.member?(Map.get(f.crossed, g, MapSet.new()), goal), do: g
    end)
  end

  # Strain Incubation removed from `guids`: a Sternum Buster comes out of each.
  defp purge(ctx, f, guids) do
    hit = for g <- guids, Map.has_key?(f.incubating, g), do: g

    actions =
      Enum.flat_map(hit, fn g ->
        Fight.mechanic(ctx, @name, "strain_incubation", "purged")

        case Context.player(ctx, g) do
          %{position: pos} -> [{:cancel_timer, {:burst, g}}] ++ buster(pos)
          _ -> [{:cancel_timer, {:burst, g}}]
        end
      end)

    {actions, %{f | incubating: Map.drop(f.incubating, hit)}}
  end

  defp buster(pos) do
    [
      {:spawn, @buster, pos, %{tag: :busters, faction: 1209, level: 50, aggro: true}},
      {:set_flags, {:spawned, :busters}, %{aggro_range: @buster_aggro_range}}
    ]
  end

  defp bath_target(ctx) do
    tanks = for o <- Context.creatures(ctx, @operant), into: MapSet.new(), do: Context.tank(ctx, o.guid)

    # (One in the Void only when nobody else is there, not even a tank.)
    players = Context.within_reach(ctx, alive_players(ctx))

    case Enum.reject(players, &MapSet.member?(tanks, &1.guid)) do
      [] -> List.first(players)
      candidates -> Enum.random(candidates)
    end
  end

  defp alive_players(ctx), do: Enum.filter(Context.players(ctx), & &1.alive?)

  defp cleanup(_ctx, _f) do
    for tag <- [:busters, :links] ++ for(n <- 1..30, do: {:bath, n}), do: {:despawn, {:spawned, tag}}
  end

  # The links broken before a reset come back.
  defp restore_links(ctx, positions) do
    present = Context.creatures(ctx, @breaker)

    missing = for p <- positions, not Enum.any?(present, &(Fight.dist2d(&1.position, p) < 1.0)), do: {:spawn, @breaker, p, %{tag: :links, faction: 1209, level: 50}}
    if missing == [], do: [], else: missing ++ [{:timer, :link_flags, 300}]
  end

  defp jitter(base), do: max(base + :rand.uniform(2 * @bath_jitter_ms + 1) - @bath_jitter_ms - 1, 0)

  defp get(data, key) when is_map(data), do: Map.get(data, key) || Map.get(data, Atom.to_string(key))
  defp get(_data, _key), do: nil
end
