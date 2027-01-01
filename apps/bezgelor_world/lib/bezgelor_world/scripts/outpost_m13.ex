defmodule BezgelorWorld.Scripts.OutpostM13 do
  @moduledoc """
  Outpost M-13 (world 1319, an expedition): NexusForever
  `OutpostM13MapScript`, an `EventBaseContentMapScript` for public event 108,
  extended as designed in `docs/research/2026-10-11-matching.md` (NexusForever
  has no spawns for this map). The event is
  `Scripts.OutpostM13.Event`'s: it spawns each phase's creatures around the
  objectives' anchors and takes the group from the Steady Traveler through
  its airlock to the outpost.

  The gathering outside the mine (4701), the raiders' camp there (4697) and
  their leader (4700) are veteran steps: a normal run goes from the dead
  miners' datachrons straight to searching the mine (the retail objective
  tracker of a normal run, reported by a community tester). On normal this
  script completes the three as they open, and `Event` leaves their camp
  (phase 3) unspawned.

  Two cinematics (reconstructed, see their modules): each player who lands on
  the surface sees `Cinematic.OutpostM13Arrival` once, and the shuttle's ladder
  shows `Cinematic.OutpostM13Departure` before it takes its player home
  (retail: https://www.youtube.com/watch?v=UXxj9Q5NgyA&t=234s and &t=1002s).

  ## The way back to the group

  No walk leads from the Steady Traveler to the asteroid: the Exit Panel moves the group there
  once, and a dead player is not moved. Whoever is alive on the ship after that (one who was dead or
  still loading then, one who joins late) is taken after the group, to the last place it has reached
  (`routes.holocrypts` of the instance data). Those who die wake at the nearest of the same places
  (`BezgelorWorld.HoloCrypt`). On veteran the gathering outside the mine (4701) waits for every member,
  so one left behind on the ship held up the whole group.
  """
  use BezgelorWorld.Script, map: 1319

  alias BezgelorWorld.Cinematic.{OutpostM13Arrival, OutpostM13Departure}
  alias BezgelorWorld.Script.Context

  @public_event 108
  @veteran_only [4701, 4697, 4700]

  @doc "Objectives a normal run skips (completed as they open)."
  def veteran_only, do: @veteran_only

  @doc "Whether the zone's instance is a veteran run."
  def veteran?(ctx) do
    instance = Context.instance(ctx)
    ((instance && instance[:difficulty]) || 0) == 1
  end

  @doc "The expedition's public event."
  def public_event, do: @public_event

  # Searching a dead miner for its datachron (656) wakes what grew in it: one to three Infector Embryos
  # crawl out (retail, a community tester; Creature2 29703 "Infector Embryo - Fodder - Horde", 69085 on
  # veteran, the hive's faction 513), each miner once. How many of the three is chance (designed).
  @dead_miners [29_512, 29_578, 29_579, 29_581, 29_582, 29_583, 29_585, 29_586, 29_587]
  @embryo %{normal: 29_703, veteran: 69_085}
  @hive_faction 513
  @door_controls 41_221
  @barracks_gate 41_224

  @impl true
  def on_activate(_player, %{creature_id: cid, guid: guid} = miner, _kind, ctx) when cid in @dead_miners do
    s = Context.state(ctx) || %{}
    searched = Map.get(s, :searched, MapSet.new())

    cond do
      MapSet.member?(searched, guid) -> :ok
      true -> {embryos(miner, ctx), Map.put(s, :searched, MapSet.put(searched, guid))}
    end
  end

  # The Door Controls by the barracks (41221, phase 8: they appear when the ten datachrons, 656, are in)
  # open the barracks gate (41224, on map prop 2502137), which stands closed until then (retail, a
  # community tester). On normal "search the mine" (1439) opens in the same moment; on veteran the gathering
  # (4701) and the raiders' camp come first, and both lie beyond the gate, so the controls cannot wait for 1439.
  # It stays open: nothing in the run closes it again (designed), so the controls are spent and out of
  # use (designed too). No row of the client says when their use ends: their one prerequisite (16327, 656 is done) is
  # prerequisiteIdAnimState, not a condition of the use.
  def on_activate(_player, %{creature_id: @door_controls}, _kind, _ctx),
    do: [
      {:door, {:creature_id, @barracks_gate}, :open},
      {:in_use, {:creature_id, @door_controls}, true}
    ]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @doc false
  def embryos(%{position: {x, y, z}}, ctx) do
    {cid, level} = if veteran?(ctx), do: {@embryo.veteran, 50}, else: {@embryo.normal, 14}

    n = :rand.uniform(3)

    for i <- 1..n do
      angle = i * 2 * :math.pi() / n
      {:spawn, cid, {x + 1.5 * :math.cos(angle), y, z + 1.5 * :math.sin(angle)},
       %{tag: :embryos, level: level, faction: @hive_faction, aggro: true}}
    end
  end

  def embryos(_miner, _ctx), do: []

  # A Hive Pod that breaks lets out the miner cocooned in it (retail, a community tester): Creature2 23571
  # "Rescued Miner- Fodder - Unarmed - W1319" (69126 on veteran, Friendly To All 219) stands up where the
  # pod was and jogs out of the mine, then is gone (retail). The way out (towards the barracks gate, the
  # mine's mouth), the pace (a jog) and when he goes are ours (designed).
  @hive_pods [23_514, 69_079]
  @rescued_miner %{normal: 23_571, veteran: 69_126}
  @friendly 219
  # Where a rescued miner runs: the mine's mouth by the barracks (guess), at a jog.
  @mine_mouth {-340.0, -530.0, 300.0}
  @jog_speed 8.0
  @stand_up_ms 1_500
  @run_max_ms 15_000

  @impl true
  def on_unit_death(%{type: :creature, creature_id: cid} = pod, _killer, ctx) when cid in @hive_pods,
    do: rescued_miner(pod, ctx)

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @doc false
  def rescued_miner(%{position: {x, y, z} = at} = pod, ctx) do
    {cid, level} = if veteran?(ctx), do: {@rescued_miner.veteran, 50}, else: {@rescued_miner.normal, 14}
    tag = {:rescued_miner, Map.get(pod, :guid, :erlang.unique_integer([:positive]))}
    # (out towards the mine's mouth, at his own height: the mover keeps him on the ground)
    {mx, _, mz} = @mine_mouth
    out = {mx, y, mz}
    ms = round(:math.sqrt((mx - x) ** 2 + (mz - z) ** 2) / @jog_speed * 1000)

    [
      {:spawn, cid, at, %{tag: tag, level: level, faction: @friendly, yaw: :rand.uniform() * 2 * :math.pi()}},
      {:timer, {:rescued_run, tag, out}, @stand_up_ms},
      {:timer, {:rescued_gone, tag}, @stand_up_ms + min(ms, @run_max_ms)}
    ]
  end

  def rescued_miner(_pod, _ctx), do: []

  @impl true
  def on_timer({:rescued_run, tag, out}, _data, _ctx), do: [{:move_to, {:spawned, tag}, out, @jog_speed}]
  def on_timer({:rescued_gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer({:departed, player}, _data, ctx), do: departed(player, ctx)
  def on_timer(:stragglers, _data, ctx), do: stragglers(ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  # The shuttle's ladder (36660, the only exit portal here): its player sees the departure first, and leaves when
  # it ends or they skip it. A player whose client never reports the end leaves this long after it (designed).
  @grace_ms 5_000

  @impl true
  def on_exit_portal(player, _creature_id, ctx) do
    s = Context.state(ctx) || %{}
    leaving = Map.get(s, :leaving, MapSet.new())
    wait = {:timer, {:departed, player}, OutpostM13Departure.duration_ms() + @grace_ms}

    if MapSet.member?(leaving, player),
      # (used again, a click that was under way: the first one stands)
      do: [{:log, :info, "player #{player} is already leaving"}],
      else:
        {[{:cinematic, player, OutpostM13Departure}, wait],
         Map.put(s, :leaving, MapSet.put(leaving, player))}
  end

  @impl true
  def on_cinematic_end(player, OutpostM13Departure, ctx), do: departed(player, ctx)
  def on_cinematic_end(_player, _cinematic, _ctx), do: :ok

  defp departed(player, ctx) do
    {here?, s} = stop_leaving(player, ctx)

    {if(here?, do: [{:cancel_timer, {:departed, player}}, {:leave_instance, player}], else: []),
     s}
  end

  # A player who goes another way meanwhile (logged out, the group's end) is not taken out later.
  @impl true
  def on_remove_from_map(%{guid: player}, ctx) do
    {here?, s} = stop_leaving(player, ctx)
    {if(here?, do: [{:cancel_timer, {:departed, player}}], else: []), s}
  end

  defp stop_leaving(player, ctx) do
    s = Context.state(ctx) || %{}
    leaving = Map.get(s, :leaving, MapSet.new())
    {MapSet.member?(leaving, player), Map.put(s, :leaving, MapSet.delete(leaving, player))}
  end

  @impl true
  def on_load(ctx) do
    instance = Context.instance(ctx)
    {[{:public_event, :start, @public_event}, {:log, :info, "Outpost M-13 started (#{inspect(instance && instance.owner)})"}], %{}}
  end

  @impl true
  def on_public_event_finish(@public_event, result, _ctx),
    do: [{:match, :finish, if(result == :success, do: :success, else: :failure)}]

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # The gold medal's 20 minutes (4702) run from the cargo hold on: they open when "go to the cargo
  # hold" (1442) is done (the retail tracker showed no timer on the bridge; a community tester).
  @gold_timer 4702
  @cargo_hold 1442
  @surface 262
  # The surface's auras (`Event`): the mission's flashlight helmet (34077) and the asteroid's low gravity (30398).
  @surface_auras [34_077, 30_398]

  # The way back to the group (designed). The event itself moves the group at 262; stragglers are looked for only
  # after that, every @look_ms, and taken when two looks in a row find them on the ship (their client is in the
  # world by then), each at most once in @again_ms (a slow client is still loading).
  @settle_ms 10_000
  @look_ms 2_000
  @again_ms 15_000
  # The ship lies ten kilometres east of the asteroid (x 9680 to 9810; the asteroid's x is below -100).
  @ship_x 5_000.0

  # A player who comes into the map once the group is on the surface gets the surface's auras. The teleport down
  # takes each player out of the map and back in, which drops the auras `Event` gave just before it (a community
  # tester saw neither the helmet nor the low gravity), so they are given again here, on arrival.
  @impl true
  def on_add_to_map(%{type: :player, guid: guid} = player, ctx) do
    s = Context.state(ctx) || %{}

    if Map.get(s, :surface) do
      auras = for(spell <- @surface_auras, do: {:apply_aura, guid, spell})
      landed = Map.get(s, :landed, MapSet.new())

      # The arrival plays where the group lands, once for each player (not to one who comes back later).
      if at_landing?(player) and not MapSet.member?(landed, guid),
        do:
          {auras ++ [{:cinematic, guid, OutpostM13Arrival}],
           Map.put(s, :landed, MapSet.put(landed, guid))},
        else: auras
    else
      :ok
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @landing_radius 30.0
  defp at_landing?(%{position: position}),
    do:
      Context.distance(position, BezgelorWorld.Scripts.OutpostM13.Event.arrival_position()) <=
        @landing_radius

  @doc "The surface's auras: the flashlight helmet and the low gravity."
  def surface_auras, do: @surface_auras

  @impl true
  def on_public_event_objective(@public_event, @cargo_hold, :succeeded, _count, _ctx),
    do: [{:public_event, :activate, @public_event, @gold_timer}]

  # "Go to the asteroid surface" (262) done: the group is taken down (`Event`, phase 2), and from now on every
  # player who comes into the map (the teleport down, a rejoin) wears the mission's helmet in the low gravity.
  # From here on stragglers are looked for on the ship.
  def on_public_event_objective(@public_event, @surface, :succeeded, _count, ctx) do
    state =
      Map.merge(Context.state(ctx) || %{}, %{surface: true, place: reached(@surface), aboard: []})

    {[{:timer, :stragglers, @settle_ms}], state}
  end

  def on_public_event_objective(@public_event, objective, :active, _count, ctx) when objective in @veteran_only do
    if veteran?(ctx), do: :ok, else: [{:public_event, :succeed, @public_event, objective}]
  end

  # The group has reached a further place of the asteroid: stragglers are taken there.
  def on_public_event_objective(@public_event, objective, :succeeded, _count, ctx) do
    case reached(objective) do
      nil -> :ok
      place -> {[], Map.put(Context.state(ctx) || %{}, :place, place)}
    end
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # The living players on the ship once the group has left it: those seen there at the last look too are taken
  # to the place the group has reached.
  defp stragglers(ctx) do
    state = Context.state(ctx) || %{}
    now = Context.now(ctx)
    sent = Map.reject(state[:sent] || %{}, fn {_guid, at} -> now - at >= @again_ms end)

    aboard =
      for %{guid: guid, alive?: true, position: {x, _, _}} <- Context.players(ctx),
          x > @ship_x,
          not is_map_key(sent, guid),
          do: guid

    late = for guid <- aboard, guid in (state[:aboard] || []), do: guid

    {for(guid <- late, do: {:teleport, guid, state.place}) ++ [{:timer, :stragglers, @look_ms}],
     Map.merge(state, %{aboard: aboard -- late, sent: Map.merge(sent, Map.new(late, &{&1, now}))})}
  end

  # The place on the asteroid an objective reaches (`routes.holocrypts` of the instance data, `after`), or nil.
  defp reached(objective) do
    stations =
      get_in(BezgelorData.Instances.for_world(1319) || %{}, ["routes", "holocrypts", "stations"])

    Enum.find_value(stations || [], fn
      %{"after" => ^objective, "position" => [x, y, z], "yaw" => yaw} ->
        %{world_id: 1319, position: {x / 1, y / 1, z / 1}, rotation: {yaw / 1, 0.0, 0.0}}

      _ ->
        nil
    end)
  end
end

defmodule BezgelorWorld.Scripts.OutpostM13.Event do
  @moduledoc """
  Outpost M-13's public event 108: phase spawns, and the airlock (phase 2
  begins when the Exit Panel is used: the group is taken down to the asteroid's
  surface, where retail set it down, and wears the mission's flashlight helmet in
  the asteroid's low gravity).
  """
  use BezgelorWorld.Script, public_event: 108

  alias BezgelorWorld.Scripts.Expedition

  @world 1319
  # Where the Exit Panel sets the group down on the surface (measured in the client, facing as measured):
  # not on Foreman Krause's marker (WorldLocation2 33042), the group walks to him (1440).
  @krause_marker 33042
  @arrival_position {-121.55, -520.33, -158.35}
  @arrival_yaw 112.35 * :math.pi() / 180

  # On the surface every player wears the mission's helmet (Spell4 34077 "W1319 Shiphand Mission - Flashlight
  # Helmet": a DisguiseOutfit 9286, the Shiphand bubble helmet, as Fragment Zero's 78215) and the asteroid's low
  # gravity (30398 "Low Gravity - W1319 Zone Applied").
  @surface_auras [34_077, 30_398]

  # Phase 3 is the raiders' camp outside the mine: veteran only (`Scripts.OutpostM13`).
  @veteran_phases [3]

  @impl true
  def on_public_event_phase(phase, ctx) when phase in @veteran_phases do
    if BezgelorWorld.Scripts.OutpostM13.veteran?(ctx),
      do: Expedition.phase_actions(@world, phase, :veteran),
      else: []
  end

  def on_public_event_phase(phase, ctx),
    do:
      scatter(Expedition.phase_actions(@world, phase, Expedition.difficulty(ctx))) ++
        special(phase, ctx)

  # The Accelerite Shards lie a little differently each run: up to 1.5 m from their places in the
  # instance document, never closer than 2.5 m to another shard (designed; the places follow
  # retail footage). A shard that finds no free spot in ten draws keeps its place.
  @shard 23_451
  @scatter 1.5
  @apart 2.5

  @doc false
  def scatter(actions) do
    {out, _placed} =
      Enum.map_reduce(actions, [], fn
        {:spawn, @shard, at, opts}, placed ->
          spot = Enum.find(Stream.repeatedly(fn -> nudge(at) end) |> Enum.take(10), at, &clear?(&1, placed))
          {{:spawn, @shard, spot, opts}, [spot | placed]}

        action, placed ->
          {action, placed}
      end)

    out
  end

  defp nudge({x, y, z}) do
    angle = :rand.uniform() * 2 * :math.pi()
    r = :math.sqrt(:rand.uniform()) * @scatter
    {x + r * :math.cos(angle), y, z + r * :math.sin(angle)}
  end

  defp clear?({x, _, z}, placed), do: Enum.all?(placed, fn {px, _, pz} -> :math.sqrt((x - px) ** 2 + (z - pz) ** 2) >= @apart end)

  defp special(2, ctx) do
    [{:teleport, :players, outpost_arrival()}] ++
      for(p <- BezgelorWorld.Script.Context.players(ctx), spell <- @surface_auras, do: {:apply_aura, p.guid, spell}) ++
      hall_groups(BezgelorWorld.Scripts.OutpostM13.veteran?(ctx))
  end

  defp special(_, _ctx), do: []

  # The hive's young in the outpost hall (a community tester, from the client's map): by each of seven dead miners
  # a group of three or four waits from the landing on, at random each run: three Larval Infectors, two and two
  # Infector Embryos, one and three, or four embryos (Creature2 29612 / 29703; 69084 / 69085 on veteran).
  @hall_dead_miners [
    {-330.0, -506.0, 118.0},
    {-329.0, -503.0, 151.0},
    {-314.0, -506.0, 90.0},
    {-292.0, -506.0, 137.0},
    {-280.0, -506.0, 103.0},
    {-259.0, -506.0, 135.0},
    {-234.0, -503.0, 105.0}
  ]
  @hall_groups [{3, 0}, {2, 2}, {1, 3}, {0, 4}]
  @larval %{false => 29_612, true => 69_084}
  @embryo %{false => 29_703, true => 69_085}
  @hive_faction 513

  @doc "The dead miners in the hall with a group of the hive's young by them."
  def hall_dead_miners, do: @hall_dead_miners

  @doc false
  def hall_groups(veteran?) do
    level = if veteran?, do: 50, else: 14

    Enum.flat_map(@hall_dead_miners, fn {x, y, z} ->
      {larvals, embryos} = Enum.random(@hall_groups)
      group = List.duplicate(@larval[veteran?], larvals) ++ List.duplicate(@embryo[veteran?], embryos)
      n = length(group)

      for {cid, i} <- Enum.with_index(group) do
        angle = i * 2 * :math.pi() / n
        {:spawn, cid, {x + 2.5 * :math.cos(angle), y, z + 2.5 * :math.sin(angle)},
         %{tag: :hall_young, level: level, faction: @hive_faction, yaw: angle + :math.pi()}}
      end
    end)
  end

  @doc "Where the Exit Panel sets the group down."
  def arrival_position, do: @arrival_position

  # The marker's world and zone (the surface), the measured place and facing.
  @doc false
  def outpost_arrival do
    {:ok, loc} = BezgelorProtocol.Teleport.world_location(@krause_marker)
    %{loc | position: @arrival_position, rotation: {@arrival_yaw, 0.0, 0.0}}
  end
end
