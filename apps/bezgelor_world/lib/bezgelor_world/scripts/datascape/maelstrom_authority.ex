defmodule BezgelorWorld.Scripts.Datascape.MaelstromAuthority do
  @moduledoc """
  The Maelstrom Authority (Datascape "Air Boss", objective 390; Creature2 30497),
  the encounter block in `datascape.json` plus the platforms, the weather cycle and
  its stations. Research: `docs/raids/datascape.md` ("2. Maelstrom Authority").

    * **Platforms and Shatter** (45503, cast 8 s, circle r70; reference: the fight
      starts with it, "JUMP", Sky Hook / Grapply Hook): six platforms 100 m apart
      along +x from the boss's anchor (guess: "105 anchors in zone 1607 to
      classify"); every 75 s (guess) the boss casts Shatter, and when it lands the
      platform is gone and the boss and the raid are on the next. The players'
      Sky Hook (45519) is an action-bar spell that is not built, so the server
      moves everyone within 75 m of the old platform (designed). A seventh Shatter,
      with no platform left, is the soft enrage: the raid falls.
    * **The weather cycle** (reference, RaidCore Maelstrom.lua): Activate Weather
      Cycle (45104, cast 3 s) at 10 s and at the end of every 60 s cycle (designed
      length: Typhoon comes at 30/60/90 % of "the cycle bar", objective 1619), then
      Air, Ice or Lightning, never the same twice in a row. Each phase of the JSON
      is one weather. **Typhoon** (44525) comes at 30, 60 and 90 % of an Air cycle
      and knocks five players off the platform (35 % of their health, designed:
      the Grapply Hook pulls them back).
    * **Weather Stations** (45451 Galeforce, 45453 Blizzard, 45452 Voltage; reference:
      25 s after the start, 13 s after each cycle): the station casts Accelerate
      Weather (65240, cast 8 s); an interrupt, or killing it (2,000,000 health,
      designed), stops it; completed it moves the cycle bar on by 20 % and loses
      "75, Sunny, Blue Skies" (2504).

  Script state for the simulator: `weather`, `platform`, `meter`, `stations`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}

  @event 157
  @meter_objective 1619

  @shatter 45_503
  @activate 45_104
  @typhoon 44_525
  @station_ids %{air: 45_451, ice: 45_453, lightning: 45_452}
  @weathers [:air, :ice, :lightning]

  @platforms 6
  @platform_gap 100.0
  @platform_radius 75.0
  @shatter_first 3_000
  @shatter_every 75_000
  # The casts' bars (Spell4 castTime).
  @shatter_cast 8_000
  @activate_cast 3_000
  # Safety net only: a cast that runs to its end is heard as `on_cast_completed`, which cancels the timer. This much
  # after the bar the timer stands in for a cast that never started or was dropped.
  @net_ms 1_000
  @cycle_ms 60_000
  @meter_step 3_000
  @station_first 25_000
  @station_after_cycle 13_000
  @station_health 2_000_000
  @accelerate_pct 20
  @typhoon_marks [30, 60, 90]
  @typhoon_victims 5
  @fall_pct 0.35

  @doc "The platform `k` (0-based) from the boss's anchor: 100 m apart along +x (guess)."
  def platform({ax, ay, az}, k), do: {ax + k * @platform_gap, ay, az}

  @doc "The weather after `last`: any other (designed: no repeats)."
  def next_weather(last, pick \\ &Enum.random/1), do: pick.(Enum.reject(@weathers, &(&1 == last)))

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      anchor =
        case Context.owner(ctx) do
          %{position: p} -> p
          _ -> {0.0, 0.0, 0.0}
        end

      {[], Map.merge(state(ctx), %{anchor: anchor, platform: 0, weather: nil, last: nil, meter: 0, marks: [], stations: 0, accelerated: 0, shatters: 0, cycles: 0})}
    end)
  end

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn _ctx ->
      [{:timer, :shatter, @shatter_first}, {:timer, :activate, 10_000}, {:timer, :station, @station_first}]
    end)
  end

  # -- Shatter ----------------------------------------------------------------------------------

  @impl true
  def on_timer(:shatter, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      Logger.info("[Script] Maelstrom Authority: Shatter #{s.shatters + 1} (platform #{s.platform})", zone_id: ctx.world_id)
      mechanic(ctx, "shatter", "cast_#{s.shatters + 1}")

      {[{:yell, :self, "JUMP!"}, {:cast, :self, @shatter, :self}, {:timer, :shattered, @shatter_cast + @net_ms}, {:timer, :shatter, @shatter_every}], s}
    end
  end

  def on_timer(:shattered, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil ->
        :ok

      s.platform + 1 >= @platforms ->
        Logger.info("[Script] Maelstrom Authority: no platform left, the raid falls", zone_id: ctx.world_id)
        mechanic(ctx, "shatter", "no_platform")
        {[{:hurt, :players, 100_000_000, nil}], %{s | shatters: s.shatters + 1}}

      true ->
        next = s.platform + 1
        old = platform(s.anchor, s.platform)
        dest = platform(s.anchor, next)
        # The boss and the raid are on the next platform (Sky Hook, emulated).
        movers = for p <- Context.players(ctx), p.alive?, Context.distance(p.position, old) <= @platform_radius, do: p.guid
        {dx, dy, dz} = dest

        {[{:move_to, :self, dest, 80.0}] ++
           for({guid, k} <- Enum.with_index(movers), do: {:push, guid, {dx + rem(k, 5) * 2.0, dy, dz - 6.0 - div(k, 5) * 2.0}}),
         %{s | platform: next, shatters: s.shatters + 1}}
    end
  end

  # -- the weather cycle --------------------------------------------------------------------------

  def on_timer(:activate, _data, ctx) do
    if state(ctx).phase == nil,
      do: :ok,
      else: [{:cast, :self, @activate, :self}, {:timer, :weather, @activate_cast + @net_ms}]
  end

  def on_timer(:weather, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      weather = next_weather(s.last)
      Logger.info("[Script] Maelstrom Authority: the weather turns to #{weather} (cycle #{s.cycles + 1})", zone_id: ctx.world_id)
      mechanic(ctx, "weather", Atom.to_string(weather))

      {[
         {:signal, :self, :phase, Atom.to_string(weather)},
         {:public_event, :set, @event, {@meter_objective, 0}},
         {:timer, :meter, @meter_step},
         {:timer, :station, @station_after_cycle}
       ], %{s | weather: weather, last: weather, meter: 0, marks: [], cycles: s.cycles + 1}}
    end
  end

  def on_timer(:meter, _data, ctx) do
    s = state(ctx)

    if s.phase == nil or s.weather == nil do
      :ok
    else
      meter = min(s.meter + div(100 * @meter_step, @cycle_ms) + 0, 100)
      crossed = if s.weather == :air, do: Enum.filter(@typhoon_marks, &(&1 <= meter and &1 not in s.marks)), else: []
      s = %{s | meter: meter, marks: s.marks ++ crossed}
      typhoon = if crossed == [], do: [], else: typhoon_actions(ctx)

      tick =
        if meter >= 100,
          do: [{:cast, :self, @activate, :self}, {:timer, :weather, @activate_cast + @net_ms}, {:public_event, :set, @event, {@meter_objective, 100}}],
          else: [{:timer, :meter, @meter_step}, {:public_event, :set, @event, {@meter_objective, meter}}]

      {typhoon ++ tick, if(meter >= 100, do: %{s | weather: nil}, else: s)}
    end
  end

  def on_timer(:station, _data, ctx) do
    s = state(ctx)

    if s.phase == nil or s.weather == nil and s.cycles > 0 do
      :ok
    else
      weather = s.weather || Enum.random(@weathers)
      {x, y, z} = Context.owner(ctx).position
      a = :rand.uniform() * 2 * :math.pi()

      {[
         {:spawn, @station_ids[weather], {x + 30.0 * :math.cos(a), y, z + 30.0 * :math.sin(a)}, %{tag: {:station, s.stations + 1}, faction: 1209, level: 50}},
         {:timer, {:station_flags, s.stations + 1}, 300}
       ], %{s | stations: s.stations + 1}}
    end
  end

  def on_timer({:station_flags, n}, _data, _ctx) do
    tag = {:station, n}
    [{:set_flags, {:spawned, tag}, %{passive: true, stationary: true}}, {:auto_attack, {:spawned, tag}, false}, {:set_max_health, {:spawned, tag}, @station_health}]
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # Typhoon at 30/60/90 %: five players are knocked off the platform and pulled back (designed fall damage).
  defp typhoon_actions(ctx) do
    victims = Context.players(ctx) |> Enum.filter(& &1.alive?) |> Enum.shuffle() |> Enum.take(@typhoon_victims)
    mechanic(ctx, "typhoon", "#{length(victims)}_knocked")
    [{:cast, :self, @typhoon, :self}] ++ for(p <- victims, do: {:hurt, p.guid, round((p.max_health || 1) * @fall_pct), nil})
  end

  # -- the casts' ends: Shatter lands, the weather turns ---------------------------------------------

  @impl true
  def on_cast_completed(@shatter, _hit, ctx), do: cast_over(:shattered, ctx)
  def on_cast_completed(@activate, _hit, ctx), do: cast_over(:weather, ctx)
  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  defp cast_over(timer, ctx), do: Encounter.chain([{:cancel_timer, timer}], ctx, &on_timer(timer, nil, &1))

  # -- stations --------------------------------------------------------------------------------------

  @impl true
  def on_signal(:accelerated, _station, ctx) do
    s = state(ctx)
    Logger.info("[Script] Maelstrom Authority: Accelerate Weather completed", zone_id: ctx.world_id)
    mechanic(ctx, "accelerate_weather", "completed")
    meter = min(s.meter + @accelerate_pct, 100)

    {[
       {:signal, :map, :challenge_failed, %{objective: 2504, why: "a Weather Station cast Accelerate Weather"}},
       {:public_event, :set, @event, {@meter_objective, meter}}
     ], %{s | meter: meter, accelerated: s.accelerated + 1}}
  end

  def on_signal(:station_down, _station, ctx) do
    mechanic(ctx, "weather_station", "destroyed")
    :ok
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      s = state(ctx)
      stations = for n <- 1..max(s.stations, 1), do: {:despawn, {:spawned, {:station, n}}}
      back = [{:move_to, :self, s.anchor, 80.0}]

      {stations ++ back ++ [{:public_event, :set, @event, {@meter_objective, 0}}],
       %{s | platform: 0, weather: nil, last: nil, meter: 0, marks: [], stations: 0, accelerated: 0, shatters: 0, cycles: 0}}
    end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx ->
      s = state(ctx)
      {for(n <- 1..max(s.stations, 1), do: {:despawn, {:spawned, {:station, n}}}), s}
    end)
  end

  defp mechanic(ctx, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Maelstrom Authority", mechanic: mechanic, outcome: outcome, world_id: ctx.world_id, instance_id: instance_id})
  end
end

defmodule BezgelorWorld.Scripts.Datascape.WeatherStation do
  @moduledoc """
  A Weather Station of the Maelstrom Authority (Creature2 45451 Galeforce, 45452
  Voltage, 45453 Blizzard): it casts Accelerate Weather (65240, cast 8 s) every
  12 s (guess), open to an interrupt; completed it tells the boss
  (`accelerated`), interrupted or killed it is gone (`station_down`). See
  `BezgelorWorld.Scripts.Datascape.MaelstromAuthority`.
  """
  use BezgelorWorld.Script, creature: [45_451, 45_452, 45_453]

  @boss 30_497
  @accelerate 65_240
  # Its bar (Spell4 castTime) and a second: the timer only stands in for a cast that never started or was dropped.
  @accelerate_net_ms 9_000

  @impl true
  def on_load(_ctx), do: {[{:timer, :accelerate, 3_000}], %{casting: false}}

  @impl true
  def on_timer(:accelerate, _data, ctx) do
    {[{:set_interrupt_armor, :self, 0}, {:cast, :self, @accelerate, :self}, {:timer, :accelerated, @accelerate_net_ms}, {:timer, :accelerate, 12_000}], %{state(ctx) | casting: true}}
  end

  def on_timer(:accelerated, _data, ctx) do
    s = state(ctx)

    if s.casting,
      do: {[{:signal, {:creature_id, @boss}, :accelerated, ctx.owner}], %{s | casting: false}},
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_cast_completed(@accelerate, _hit, ctx),
    do: BezgelorWorld.Script.Encounter.chain([{:cancel_timer, :accelerated}], ctx, &on_timer(:accelerated, nil, &1))

  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    if @accelerate in spell4_ids, do: {[{:cancel_timer, :accelerated}], %{state(ctx) | casting: false}}, else: :ok
  end

  @impl true
  def on_death(_killer, ctx), do: [{:signal, {:creature_id, @boss}, :station_down, ctx.owner}]
end
