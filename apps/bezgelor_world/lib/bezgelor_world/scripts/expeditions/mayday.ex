defmodule BezgelorWorld.Scripts.Expeditions.Mayday do
  @moduledoc """
  Mayday (housing expedition, world 1901, public event 337 "Mayday!"): a ship overrun by hydras, and Vyntus Veros, who knows how to
  freeze what let them in.

  ## The run

    1. The **Comm Console** (objective 1283), Vyntus's **tools** (1284) and Vyntus himself, in the eastern airlock (1285).
    2. **The mid-ship hall** (1885): he walks ahead of the group to the first coolant station. A pack that cuts off the hall runs into
       the Freeze Chamber there.
    3. The **Freeze Ray**: a tank (1286) and its filling (1287), six Weapon Parts (1288), the Power Core (1289). Then it is a button on
       the tracker (1862, Spell4 46976) until the end.
    4. The **Power Station** (1290), and back to the South Bay (1860).
    5. **The defence** (1861): Vyntus works for 120 s while hydras come from five places, faster and faster. The run is lost if he
       dies.
    6. **The Mega Freeze Ray** (1895) takes the Artaxian Terror, and the run is won.

  **A hydra** that dies splits into three Hydra Spawn, unless it is frozen (by the ray or a Freeze Chamber). **The Artaxian Terror**
  walks a round through the middle, the north and the east of the ship from the moment the hall is behind the group: nothing hurts him,
  and he kills whom he reaches.

  The order is that of the event's objectives and of Vyntus's lines; the places are players' sightings and the client's own
  (`tools/research/housing_mayday.py`, docs/research/2026-12-25-housing-expeditions.md). The waves, what they do to Vyntus and when the
  doors open are designed (docs/design/designed-values.md, "Housing expeditions").
  """
  use BezgelorWorld.Script, map: 1901

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Expeditions
  alias BezgelorWorld.Zone.CreatureCombat

  @world 1901
  @event 337

  @fetch_tools 1284
  @bring_tools 1285
  @through_hall 1885
  @tank 1286
  @fill 1287
  @parts 1288
  @charge 1289
  @reroute 1290
  @return 1860
  @defend 1861
  @the_shot 1895

  @hydra 38_815
  @hydra_spawn 48_643
  @wave_hydra 48_975
  @wave_spawn 48_976
  @hydras [@hydra, @hydra_spawn, @wave_hydra, @wave_spawn]
  @door 48_571
  @part 48_789
  @tank_unit 48_786
  @giant 50_366

  # Whoever has one of these is frozen: the Freeze Ray's cast and the stun it proxies (10 s), the Freeze Chamber's.
  @freezes [46_976, 71_493, 47_108]
  @freeze_chamber 47_108
  # "AOI 14m Detrimental": the circle round the Terror.
  @circle 48_706
  @fear_hydras 47_171
  @mega_ray 47_167

  # Vyntus's lines (CommunicatorMessages).
  @find_tools 3839
  @do_not_fight 3840
  @eastern_airlock 3841
  @bay_door 3842
  @cut_off 4774
  @how_to_freeze 3845
  @freeze_ray 4772
  @escaped 3844
  @filling_station 4762
  @enough_nitrogen 4773
  @great_work 4763
  @power_core 3846
  @can_freeze 3931
  @power_station 4761
  @cutting_us_off 4768
  @follow_me 4775
  @keep_them_off 4764
  @ends_the_beast 3843

  @tick_ms 250
  # (ticks in a second)
  @second 4
  # Between two of his lines that follow each other.
  @line_ms 7_000
  # From the end of the defence to the shot, and how long the shot may take before the Terror falls anyway.
  @aim_ms 3_000
  @shot_ms 12_000

  # They stand where they are put, whatever goes on around them.
  @bystander %{passive: true, invulnerable: true, never_fights: true}

  @doc "The expedition's public event."
  def public_event, do: @event

  @impl true
  def on_load(ctx) do
    {actions, s} = Expeditions.start(ctx, @event)

    {actions ++ doors() ++ vyntus() ++ chambers() ++ [{:timer, :tick, @tick_ms}],
     Map.merge(s, %{
       ticks: 0,
       doors: %{},
       frozen: MapSet.new(),
       chambers: %{},
       used: MapSet.new(),
       guide: [],
       back: nil,
       defence: nil,
       stood: %{},
       done: MapSet.new()
     })}
  end

  defp doors do
    doors = config("doors")

    for {name, %{"at" => at, "yaw" => yaw, "prop" => prop}} <- doors do
      {:spawn, doors["creature"], Expeditions.at(at),
       %{
         door: true,
         tag: {:door, name},
         yaw: radians(yaw),
         active_prop_id: prop,
         keep_height: true
       }}
    end
  end

  defp vyntus do
    %{"creature" => creature, "waits" => at, "waits_yaw" => yaw} = config("vyntus")

    [
      {:spawn, creature, Expeditions.at(at), %{tag: :vyntus, yaw: radians(yaw)}},
      {:set_flags, {:spawned, :vyntus}, @bystander}
    ]
  end

  defp chambers do
    %{"creature" => creature, "at" => places} = config("chambers")

    for {at, n} <- Enum.with_index(places),
        action <- [
          {:spawn, creature, Expeditions.at(at), %{tag: {:chamber, n}}},
          {:set_flags, {:spawned, {:chamber, n}},
           Map.merge(@bystander, %{stationary: true, untargetable: true})}
        ],
        do: action
  end

  # -- the event ----------------------------------------------------------------------

  @impl true
  def on_public_event_objective(@event, objective, :active, 0, ctx),
    do: opens(objective, Context.state(ctx))

  def on_public_event_objective(@event, objective, :succeeded, _count, ctx) do
    s = Context.state(ctx)
    done(objective, %{s | done: MapSet.put(s.done, objective)})
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # What an objective opens with.
  defp opens(@fetch_tools, s),
    do: {[prop(48_780, "tools", 10) | lines([@find_tools, @do_not_fight])], ready(s, ["west"])}

  defp opens(@bring_tools, s), do: {lines([@eastern_airlock]), ready(s, ["east"])}

  defp opens(@through_hall, s) do
    %{"hall" => hall, "station" => station} = config("vyntus")
    way = walk(hall) ++ [{:until, :hall}] ++ walk(station) ++ [{:until, :through}]
    {lines([@bay_door]), %{ready(s, ["bay"]) | guide: way}}
  end

  # The middle of the ship is open, and the big one with it.
  defp opens(@tank, s),
    do:
      {[prop(@tank_unit, "tank", 20), prop(48_788, "filling_station", 20)] ++
         parts() ++ terror() ++ lines([@how_to_freeze, @freeze_ray, @escaped]),
       ready(s, ["central", "west_wing", "east_wing", "north"])}

  defp opens(@charge, s),
    do: {[prop(48_791, "power_core", 20), {:timer, {:line, @charge, @power_core}, @line_ms}], s}

  defp opens(@reroute, s),
    do:
      {[prop(48_797, "power_station", 10) | lines([@can_freeze, @power_station])],
       ready(s, ["power_control"])}

  # He runs ahead, whether anybody follows or not.
  defp opens(@return, s) do
    %{"back" => back, "run" => run} = config("vyntus")
    way = Enum.map(back, &Expeditions.at/1)

    {[{:move_path, {:spawned, :vyntus}, way, run} | lines([@cutting_us_off, @follow_me])],
     %{s | guide: [], back: List.last(way)}}
  end

  defp opens(@defend, s),
    do:
      {[
         {:despawn, {:spawned, :terror}},
         {:clear_flags, {:spawned, :vyntus}, [:invulnerable]} | lines([@keep_them_off])
       ], %{s | defence: 0}}

  defp opens(_objective, s), do: {[], s}

  # What follows it.
  defp done(@tank, s),
    do:
      {[
         {:despawn, {:spawned, @tank_unit}},
         {:public_event, :activate, @event, @fill} | lines([@filling_station])
       ], s}

  defp done(@fill, s), do: {lines([@enough_nitrogen]), s}
  defp done(@parts, s), do: {[{:despawn, {:spawned, :parts}} | lines([@great_work])], s}

  defp done(@defend, s) do
    %{"ray" => ray, "terror" => giant} = config("defence")

    {[
       {:set_flags, {:spawned, :vyntus}, @bystander},
       {:spawn, ray["creature"], Expeditions.at(ray["at"]),
        %{tag: :ray, entity_type: 10, keep_height: true, faction: ray["faction"]}},
       {:spawn, giant["creature"], Expeditions.at(giant["at"]),
        %{tag: :giant, yaw: radians(180.0)}},
       {:set_flags, {:spawned, :giant},
        %{passive: true, never_fights: true, stationary: true, no_loot: true}},
       {:cast, {:spawned, :vyntus}, @fear_hydras, :self},
       {:public_event, :activate, @event, @the_shot},
       {:timer, :shoot, @aim_ms},
       {:timer, :fall, @aim_ms + @shot_ms}
     ], %{s | defence: nil}}
  end

  defp done(_objective, s), do: {[], s}

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    {actions, s} = Expeditions.finish(ctx, @world, @event, result)
    # Those still alive are gone, also from a run that is lost: nobody has to fight their way out.
    gone = for c <- hydras(ctx), do: {:despawn, c.guid}
    line = if result == :success, do: lines([@ends_the_beast]), else: []
    {gone ++ line ++ actions, %{s | defence: nil}}
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # -- what the objectives bring in ------------------------------------------------------

  defp prop(creature, name, type),
    do:
      {:spawn, creature, Expeditions.at(config("places")[name]),
       %{tag: creature, entity_type: type, keep_height: true}}

  defp parts do
    %{"creature" => creature, "at" => at, "count" => count, "apart" => apart} = config("parts")

    [
      {:spawn, creature, Expeditions.draw(at, count, apart),
       %{tag: :parts, entity_type: 20, keep_height: true}}
    ]
  end

  defp terror do
    %{"creature" => creature, "at" => at, "round" => round, "speed" => speed, "run" => run} =
      terror = config("terror")

    who = {:spawned, :terror}

    [
      {:spawn, creature, Expeditions.at(at), %{tag: :terror}},
      {:set_flags, who, %{invulnerable: true, aggro_range: terror["notices"]}},
      {:set_run_speed, who, run},
      {:apply_aura, who, @circle},
      {:patrol, who, Enum.map(round, &Expeditions.at/1), %{speed: speed, mode: :cyclic}}
    ]
  end

  # -- what players use ------------------------------------------------------------------

  # A part belongs to one player.
  def refuses_unit?(_player, unit, s), do: MapSet.member?(s.used, unit)

  @impl true
  def on_activate(_player, %{creature_id: @part, guid: unit}, _kind, ctx) do
    s = Context.state(ctx)
    {[{:despawn, unit}], %{s | used: MapSet.put(s.used, unit)}}
  end

  def on_activate(_player, %{creature_id: @door, guid: unit}, _kind, ctx) do
    s = Context.state(ctx)

    case for {name, :ready} <- s.doors, unit in Context.spawned(ctx, {:door, name}), do: name do
      [name] -> {[open(name)], put_in(s.doors[name], :open)}
      [] -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # -- timers -----------------------------------------------------------------------------

  @impl true
  def on_timer(:tick, _data, ctx) do
    s = Context.state(ctx)
    s = %{s | ticks: s.ticks + 1, frozen: frozen(ctx)}
    steps = [&reached/2] ++ if(rem(s.ticks, @second) == 0, do: seconds(), else: [])

    {actions, s} =
      Enum.reduce(steps, {[], s}, fn step, {actions, s} ->
        {more, s} = step.(ctx, s)
        {actions ++ more, s}
      end)

    {actions ++ [{:timer, :tick, @tick_ms}], s}
  end

  # A line that waits for another, unless its objective is done with.
  def on_timer({:line, objective, line}, _data, ctx),
    do: if(objective in Context.state(ctx).done, do: :ok, else: [Expeditions.line(line)])

  def on_timer({:line, line}, _data, _ctx), do: [Expeditions.line(line)]

  def on_timer(:shoot, _data, _ctx),
    do: [{:cast, {:spawned, :ray}, @mega_ray, {:spawned, :giant}}]

  def on_timer(:fall, _data, _ctx), do: [{:kill, {:spawned, :giant}}]
  def on_timer(_name, _data, _ctx), do: :ok

  defp seconds,
    do: [&openings/2, &freeze_chambers/2, &escort/2, &waves/2, &onslaught/2]

  # -- doors --

  # A door that is ready opens for a player, or for Vyntus, who comes near.
  defp openings(ctx, s) do
    reach = config("doors")["reach"]
    near = Expeditions.alive(ctx) ++ List.wrap(Expeditions.unit(ctx, :vyntus))

    opened =
      for {name, :ready} <- s.doors,
          Expeditions.near?(near, Expeditions.at(config("doors")[name]["at"]), reach),
          do: name

    {Enum.map(opened, &open/1), %{s | doors: Map.merge(s.doors, Map.new(opened, &{&1, :open}))}}
  end

  defp ready(s, names),
    do: %{s | doors: Map.merge(Map.new(names, &{&1, :ready}), s.doors)}

  defp open(name), do: {:door, {:spawned, {:door, name}}, :open}

  # -- hydras --

  defp hydras(ctx), do: for(id <- @hydras, c <- Context.creatures(ctx, id), do: c)

  defp frozen(ctx),
    do: for(c <- hydras(ctx), frozen?(ctx, c.guid), into: MapSet.new(), do: c.guid)

  defp frozen?(ctx, guid), do: Enum.any?(@freezes, &(Context.stacks(ctx, guid, &1) > 0))

  # A Freeze Chamber goes off when a hydra comes near it, and again after its time.
  defp freeze_chambers(ctx, s) do
    %{"at" => places, "reach" => reach, "every_s" => every} = config("chambers")
    hydras = hydras(ctx)

    off =
      for {at, n} <- Enum.with_index(places),
          s.ticks >= Map.get(s.chambers, n, 0),
          Enum.any?(hydras, &(Context.distance(&1.position, Expeditions.at(at)) <= reach)),
          do: n

    {for(n <- off, do: {:cast, {:spawned, {:chamber, n}}, @freeze_chamber, :self}),
     %{s | chambers: Map.merge(s.chambers, Map.new(off, &{&1, s.ticks + every * @second}))}}
  end

  @impl true
  def on_unit_death(%{type: :player}, _killer, ctx), do: Expeditions.player_died(ctx)

  # Unfrozen, it splits into three.
  def on_unit_death(%{creature_id: id, guid: guid, position: at}, _killer, ctx)
      when id in [@hydra, @wave_hydra] do
    if MapSet.member?(Context.state(ctx).frozen, guid) or frozen?(ctx, guid) do
      :ok
    else
      {spawn, tag} = if id == @hydra, do: {@hydra_spawn, :spawn}, else: {@wave_spawn, :wave}
      [{:spawn, spawn, Expeditions.ring(at, 1.5, 3), %{tag: tag}}]
    end
  end

  def on_unit_death(%{creature_id: @giant}, _killer, _ctx),
    do: [{:public_event, :succeed, @event, @the_shot}]

  def on_unit_death(%{creature_id: id}, _killer, _ctx) do
    if id == config("vyntus")["creature"],
      do: [{:public_event, :fail, @event, @defend}],
      else: :ok
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # -- the Terror --

  # Whoever he reaches is dead.
  defp reached(ctx, s) do
    kills = config("terror")["kills"]

    {for(
       terror <- Expeditions.living(ctx, :terror),
       p <- Expeditions.alive(ctx),
       Context.distance(p.position, terror.position) <= kills,
       do: {:hurt, p.guid, 2 * p.max_health, terror.guid}
     ), s}
  end

  # -- Vyntus --

  defp escort(ctx, s) do
    case s.guide do
      [{:until, :hall} | rest] ->
        cond do
          Context.spawned(ctx, :hall) == [] ->
            {[Expeditions.line(@cut_off) | cut_off()], s}

          Expeditions.living(ctx, :hall) == [] ->
            {[], %{s | guide: rest}}

          true ->
            {going, s} = Expeditions.standing(s, free(ctx, :hall))
            to = Expeditions.at(config("hall")["to"])
            {for(c <- going, do: {:move_to, c.guid, to, config("defence")["speed"]}), s}
        end

      [{:until, :through}] ->
        {[{:public_event, :succeed, @event, @through_hall}], %{s | guide: []}}

      [] ->
        arrived(ctx, s)

      guide ->
        {actions, guide} = Expeditions.guide(ctx, :vyntus, guide, config("vyntus")["speed"])
        {actions, %{s | guide: guide}}
    end
  end

  # The pack that cuts off the hall.
  defp cut_off do
    %{"creature" => creature, "from" => from} = config("hall")

    # (they fight nobody: what a Freeze Chamber does to a creature that fights it is undone when it finds no player to
    # turn on)
    [
      {:spawn, creature, Enum.map(from, &Expeditions.at/1), %{tag: :hall}},
      {:set_flags, {:spawned, :hall}, %{passive: true, never_fights: true}}
    ]
  end

  # Back at his work: the defence begins once everybody is there.
  defp arrived(_ctx, %{back: nil} = s), do: {[], s}

  defp arrived(ctx, %{back: at} = s) do
    vyntus = Expeditions.unit(ctx, :vyntus)

    if vyntus != nil and Context.distance(vyntus.position, at) <= 1.0 and
         @return in s.done do
      {x, y, z} = vyntus.position
      yaw = radians(config("vyntus")["works_yaw"])
      work = {x - :math.sin(yaw), y, z - :math.cos(yaw)}

      {[{:face, vyntus.guid, work}, {:public_event, :activate, @event, @defend}],
       %{s | back: nil}}
    else
      {[], s}
    end
  end

  # -- the defence --

  defp waves(_ctx, %{defence: nil} = s), do: {[], s}

  defp waves(ctx, s) do
    %{"waves_s" => waves, "each" => each, "further" => further} = d = config("defence")
    second = s.defence + 1
    s = %{s | defence: second}

    if second in waves do
      count = each + further * max(length(Context.players(ctx)) - 1, 0)

      {for(
         _ <- 1..count,
         way = Enum.random(d["ways"]),
         do: {:spawn, d["creature"], way |> hd() |> Expeditions.at(), %{tag: :wave}}
       ), s}
    else
      {[], s}
    end
  end

  defp free(ctx, tag), do: Expeditions.free(ctx, Expeditions.living(ctx, tag))

  # Every hydra of the waves that fights nobody goes for Vyntus, and those beside him take their share of his health.
  defp onslaught(_ctx, %{defence: nil} = s), do: {[], s}

  defp onslaught(ctx, s) do
    d = config("defence")

    case Expeditions.unit(ctx, :vyntus) do
      %{alive?: true} = vyntus ->
        {beside, away} =
          ctx
          |> free(:wave)
          |> Enum.split_with(&(Context.distance(&1.position, vyntus.position) <= d["reach"]))

        {going, s} = Expeditions.standing(s, away)

        blows =
          if rem(s.defence, d["every_s"]) == 0,
            do: Enum.flat_map(beside, &blow(&1, vyntus, d)),
            else: []

        {for(c <- going, do: {:move_path, c.guid, way(d, c, vyntus), d["speed"]}) ++ blows, s}

      _ ->
        {[], s}
    end
  end

  # From the place it came in by along that place's way, from anywhere else straight on; each to a place of its own beside him.
  defp way(d, c, vyntus) do
    way = Enum.find(d["ways"], [], &(Context.distance(c.position, Expeditions.at(hd(&1))) < 3.0))
    beside = Expeditions.ring(vyntus.position, d["reach"] - 1.0, 8) |> Enum.at(rem(c.guid, 8))
    (way |> Enum.drop(1) |> Enum.drop(-1) |> Enum.map(&Expeditions.at/1)) ++ [beside]
  end

  # Its own swing, for the look of it, and its share.
  defp blow(c, vyntus, d) do
    share = if c.creature_id == d["creature"], do: d["share"], else: d["spawn_share"]

    swing =
      for spell <- c.creature_id |> CreatureCombat.auto_attacks(c.display_info) |> Enum.take(1),
          do: {:cast, c.guid, spell, vyntus.guid, visual_only: true, visual_target: true}

    swing ++ [{:hurt, vyntus.guid, max(round(vyntus.max_health * share), 1), c.guid}]
  end

  # -- small things ------------------------------------------------------------------------

  defp config(part), do: Expeditions.config(@world)[part]
  defp radians(degrees), do: degrees * :math.pi() / 180
  defp walk(points), do: for(p <- points, do: {:walk, Expeditions.at(p)})

  # One line after the other.
  defp lines([first | rest]),
    do: [
      Expeditions.line(first)
      | for({line, n} <- Enum.with_index(rest, 1), do: {:timer, {:line, line}, n * @line_ms})
    ]
end
