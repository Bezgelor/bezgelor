defmodule BezgelorWorld.Scripts.RedmoonTerror.Starmap do
  @moduledoc """
  The Starmap (objective 4620; the simulation of the Navigation Core): Alpha Cassus (66154), the sun, is the
  fight; the map script spawns it and the planets when a player engages the simulation. Research:
  `docs/raids/redmoon-terror.md` ("6. Navigation Core").

    * **Asteroids and World Enders** (reference: RaidCore `Starmap.lua`): an asteroid (Rogue Asteroid 66233)
      every 26 s, a World Ender (66234) first at 52 s and then every 78 s, from the ring of 84 m around the sun.
      They fly at the sun (designed speeds: 6 m/s, so 14 s; the World Ender 1 m/s, so 76 s) and must be killed on the way;
      one that arrives (within 8 m) hits the sun with Deep Impact (Spell4 75728, circle r30) and loses "Defeat
      the Navigation Core simulation without letting any Cosmic Debris, Rogue Asteroid, or World Ender impact
      Alpha Cassus" (5353).
    * **Catastrophic Solar Event** (reference: at 75, 45 and 12 % of the sun's health; Spell4 87547, cast 4 s):
      the sun's beam kills a planet (Vulpes Nix, then Cassus, then Aldinari: our order, designed).
    * Solar Flare, Solar Winds, Pulsar and the Debris Cluster are the JSON's.

  The orbits (Aldinari 16-23 m, Cassus 36-44 m, Vulpes Nix 53-65 m; the planets stand still here), Planet Cassus's
  resurrections (Spell4 87540, five times), the Wormhole, the Black Hole, Accumulating Mass and the planets' buffs
  (87533-87535) are not built.

  Script state for the simulator: `flights` (`%{k => kind}`), `asteroids`, `enders`, `events`, `impacts`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.RedmoonTerror.Fight

  @asteroid 66_233
  @ender 66_234
  @ring 84.0
  @asteroid_ms 26_000
  @ender_first_ms 52_000
  @ender_every_ms 78_000
  @asteroid_speed 6.0
  @ender_speed 1.0
  @hit_radius 8.0
  @check_ms 500
  @deep_impact 75_728
  @solar_event 87_547
  @planets [66_166, 66_165, 66_155]

  def ring_radius, do: @ring
  def planets, do: @planets

  @impl true
  def on_load(ctx), do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], Map.merge(state(ctx), fresh(ctx))} end)

  defp fresh(ctx) do
    anchor =
      case Context.owner(ctx) do
        %{position: p} -> p
        _ -> {0.0, 0.0, 0.0}
      end

    %{anchor: anchor, flights: %{}, asteroids: 0, enders: 0, events: 0, impacts: 0, seq: 0}
  end

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn ctx ->
      {[{:timer, :asteroid, @asteroid_ms}, {:timer, :ender, @ender_first_ms}, {:timer, :flights, @check_ms}], state(ctx)}
    end)
  end

  @impl true
  def on_timer(:asteroid, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      {actions, s} = launch(ctx, s, :asteroid)
      {actions ++ [{:timer, :asteroid, @asteroid_ms}], %{s | asteroids: s.asteroids + 1}}
    end
  end

  def on_timer(:ender, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      {actions, s} = launch(ctx, s, :ender)
      {actions ++ [{:timer, :ender, @ender_every_ms}], %{s | enders: s.enders + 1}}
    end
  end

  # A flight starts moving a moment after it spawns (the unit has to exist).
  def on_timer({:fly, k}, _data, ctx) do
    s = state(ctx)

    case s.flights[k] do
      nil -> :ok
      kind -> [{:move_to, {:spawned, {:flight, k}}, s.anchor, if(kind == :ender, do: @ender_speed, else: @asteroid_speed)}]
    end
  end

  def on_timer({:flight_flags, k}, _data, _ctx),
    do: [{:set_flags, {:spawned, {:flight, k}}, %{passive: true, stationary: false}}, {:auto_attack, {:spawned, {:flight, k}}, false}]

  # The flights: killed on the way, or arrived.
  def on_timer(:flights, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      {arrived, gone} =
        Enum.reduce(s.flights, {[], []}, fn {k, _kind}, {arr, gone} ->
          case Context.spawned(ctx, {:flight, k}) |> Enum.map(&Context.creature(ctx, &1)) |> Enum.filter(&(&1 && &1.alive?)) do
            [] -> {arr, [k | gone]}
            [u | _] -> if Fight.dist2d(u.position, s.anchor) <= @hit_radius, do: {[k | arr], gone}, else: {arr, gone}
          end
        end)

      impact =
        Enum.flat_map(arrived, fn k ->
          Logger.info("[Script] Starmap: a #{s.flights[k]} hits Alpha Cassus", zone_id: ctx.world_id)
          Fight.mechanic(ctx, "Navigation Core", "impact", to_string(s.flights[k]))
          [{:despawn, {:spawned, {:flight, k}}}, {:cast, :self, @deep_impact, :self}, Fight.fail(Fight.objective("starmap", "impact"), "a #{s.flights[k]} hit Alpha Cassus")]
        end)

      flights = Map.drop(s.flights, arrived ++ gone)
      {impact ++ [{:timer, :flights, @check_ms}], %{s | flights: flights, impacts: s.impacts + length(arrived)}}
    end
  end

  # Catastrophic Solar Event: the beam takes a planet.
  def on_timer({:kill_planet, planet}, _data, _ctx), do: [{:despawn, {:creature_id, planet}}]

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_signal("solar_event", _data, ctx) do
    s = state(ctx)
    n = s.events + 1
    planet = Enum.at(@planets, n - 1)
    Logger.info("[Script] Starmap: Catastrophic Solar Event #{n}", zone_id: ctx.world_id)
    Fight.mechanic(ctx, "Navigation Core", "solar_event", "planet_#{planet}")

    {[{:cast, :self, @solar_event, {:creature_id, planet}}, {:timer, {:kill_planet, planet}, 4_200}, {:signal, :self, :phase, 1 + n}], %{s | events: n}}
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  # A rock from the ring, flying at the sun.
  defp launch(ctx, s, kind) do
    k = s.seq + 1
    angle = :rand.uniform() * 2 * :math.pi()
    {x, y, z} = s.anchor
    from = {x + @ring * :math.cos(angle), y, z + @ring * :math.sin(angle)}
    id = if kind == :ender, do: @ender, else: @asteroid
    Fight.mechanic(ctx, "Navigation Core", "flight", to_string(kind))

    {[{:spawn, id, from, %{tag: {:flight, k}, faction: 1209, level: 50, aggro: false}}, {:timer, {:flight_flags, k}, 200}, {:timer, {:fly, k}, 400}],
     %{s | seq: k, flights: Map.put(s.flights, k, kind)}}
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx -> {for(k <- Map.keys(state(ctx).flights), do: {:despawn, {:spawned, {:flight, k}}}), %{state(ctx) | flights: %{}}} end)
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {for(k <- Map.keys(state(ctx).flights), do: {:despawn, {:spawned, {:flight, k}}}), %{state(ctx) | flights: %{}, events: 0, seq: 0, asteroids: 0, enders: 0}}
    end)
  end
end
