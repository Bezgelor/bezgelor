defmodule BezgelorWorld.Zone.Lifts do
  @moduledoc """
  Lifts: Platform units (EntityType 11) the server moves along a client spline while players stand
  on them. The first is the Arboretum's (Exo-Lab 71, world 990): the pit under the lab has no other
  way out.

  ## What is retail

  The unit (Creature2 36162, "Everstar Grove - Exolab lift platform elevator"), its place (the
  NexusForever capture, parked on the pit floor) and its path (the client's Spline2 10881: it starts
  0.15 m from the capture, rises 35.2 m to the lab floor in 3.87 s, and faces the way the capture
  does). Until now the zone never spawned a Platform unit, so the pit had no lift.

  ## What is ours (docs/design/designed-values.md, "Lifts")

  Nothing in the data says what makes the lift move. It rests at its bottom, as captured. A player
  who stands on it, or at the landing where it is not, for `board_ms` calls it: it goes to the player
  (a call from the other end) or carries the players aboard to the other end, after `dwell_ms` at the
  end it has reached. With nobody aboard it goes back to the bottom after `return_ms`, so the pit
  always has a lift.

  A lift may also have controls (the record's `controls`, Creature2 ids): a panel whose activate spell
  brings nothing itself, retail's server having moved the platform. Using one sends a lift that is not
  on a trip to its other end (`control_used/4`). The Elder Vault's Platform Control Panel (48259, "Hacking
  the Grid", Levian Bay) sends its platform (48235) up spline 14767.

  ## How it moves

  One SetPositionSpline command to the unit's viewers (mode 0 up, mode 3 down, speed -1: timed by the
  nodes' frameTime, as the client times every table spline, `BezgelorCore.Spline`). The client
  animates it; the server keeps the position for the zone's view and for the riders. The unit is
  moved in the zone's records at the start of a trip, so a player who comes into range during it
  sees the lift where it will be.

  ## A lift of a home's plug

  The Rocket Platform's elevator (`Housing.Plugs.prop_units/2`, GitHub #1020) comes and goes with its plug
  (`refresh/1`). The client's spline for it (22719) lies where the plug's cell was built, in the plug's own
  world, not on the plot. Such a record says `"path_from_unit" => true`: the path starts where the unit
  stands, and a trip is sent as the places themselves with their times (SetPositionKeys, `CreatureMovement.key_commands/5`)
  instead of the spline's id.

  ## An elevator that runs by itself

  A record with `"runs" => true` is not called: its unit goes back and forth on its spline all the time, with the waits
  of the spline's nodes, as the captured elevators do (`BezgelorWorld.Zone.Platforms`, mode 6). Here it has only its
  record and its spawn definition; `index/1` leaves it out. Farside's four Eldan Elevators (Creature2 26388,
  "Tell Us Everything", 6163 and 6495) are such: the world was never captured, and the same unit runs so in Whitevale.

  ## The riders

  A player standing on a Platform unit sends SetPlatform(unit) and positions relative to it (the
  client resolves a rider against the platform's matrix, docs/research/2026-10-10-taxis.md).
  `to_world/4` turns such a position back into the zone's coordinates (the platform's place plus the
  offset turned by its yaw), so the server's idea of where the rider is (visibility, triggers) holds. The
  sign of the yaw turn is not read from the client; the error is at most the rider's distance from the
  platform's centre and ends when the player steps off, the client then sending world positions.

  Kept in the zone's state under `:lifts` (`%{guid => lift}`).
  """

  require Logger

  alias BezgelorCore.Spline
  alias BezgelorData.Store
  alias BezgelorProtocol.CreatureMovement
  alias BezgelorWorld.Zone.Creatures

  @file_name "designed_lifts.json"

  # Explicit state: Move (0x02) without the Walk bit 0x100, the way the taxi flies
  # (BezgelorProtocol.TaxiFlight), so the client does not lower the lift onto the terrain; 0 at rest.
  @state_moving 0x0002
  @state_rest 0

  # The vertical band around a lift end in which a player counts as standing there.
  @band_below 2.5
  @band_above 3.0

  # A trip sent as timed places has one this often.
  @key_ms 250

  @type vec :: {float(), float(), float()}

  @type lift :: %{
          guid: non_neg_integer(),
          creature_id: non_neg_integer(),
          controls: [non_neg_integer()],
          bottom: vec(),
          top: vec(),
          yaw: float(),
          up: Spline.t(),
          down: Spline.t(),
          dwell_ms: non_neg_integer(),
          board_ms: non_neg_integer(),
          return_ms: non_neg_integer(),
          reach: float(),
          call_reach: float(),
          by_keys: boolean(),
          at: :bottom | :top,
          moving: nil | %{to: :bottom | :top, started: integer(), duration_ms: float()},
          ready_at: nil | integer(),
          idle_since: nil | integer(),
          waiting: %{non_neg_integer() => integer()},
          platform_riders: MapSet.t(non_neg_integer())
        }

  ## Data

  @doc "The lifts of `world_id` (the records of `designed_lifts.json`)."
  @spec for_world(non_neg_integer()) :: [map()]
  def for_world(world_id), do: Map.get(all(), world_id, [])

  @doc "Every world's lift records: `%{world_id => [record]}`."
  @spec all() :: %{non_neg_integer() => [map()]}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        lifts = load()
        :persistent_term.put({__MODULE__, :all}, lifts)
        lifts

      lifts ->
        lifts
    end
  end

  @doc false
  def parse(%{"lifts" => lifts}) when is_list(lifts), do: Enum.group_by(lifts, & &1["world_id"])
  def parse(_), do: %{}

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      parse(json)
    else
      _ -> %{}
    end
  end

  @doc """
  The spawn definitions of the lifts of `world_id`, in the shape of `creature_spawns.json`: a
  Platform unit sent at its captured height (`keep_height`: the explicit state, so the client does
  not lower it onto the terrain), a plain object (no health, no fighting), carrying its record
  under `lift`. One that `runs` carries its path under `platform_spline` too, for `Zone.Platforms`.
  """
  @spec spawn_defs(non_neg_integer()) :: [map()]
  def spawn_defs(world_id) do
    for r <- for_world(world_id) do
      %{
        world_id: world_id,
        entity_type: r["entity_type"] || 11,
        creature_id: r["creature_id"],
        position: Enum.map(r["position"], &(&1 * 1.0)),
        rotation: Enum.map(r["rotation"] || [0.0, 0.0, 0.0], &(&1 * 1.0)),
        area_id: r["area_id"] || 0,
        display_info: r["display_info"] || 0,
        outfit_info: 0,
        faction1: 0,
        faction2: 0,
        respawn_time_ms: 0,
        patrol_path_id: nil,
        designed: true,
        quest_id: 0,
        keep_height: true,
        plain: true,
        lift: r,
        label: r["basis"]
      }
      |> Map.merge(running(r))
    end
  end

  # Back and forth, timed by the nodes of the spline: as the capture has the elevators of the other worlds.
  defp running(%{"runs" => true, "spline" => spline_id}), do: %{platform_spline: %{spline_id: spline_id, mode: 6, speed: -1.0}}
  defp running(_record), do: %{}

  ## Index

  @doc "The zone's lifts that are called, from the Platform units its spawns created: `%{guid => lift}`."
  @spec index(Creatures.t()) :: %{non_neg_integer() => lift()}
  def index(%Creatures{} = creatures) do
    for creature <- Creatures.list(creatures),
        record = get_in(creature, [:spawn_def, :lift]),
        record["runs"] != true,
        {:ok, lift} <- [build(creature.entity.guid, record, creature.spawn_position)],
        into: %{},
        do: {lift.guid, lift}
  end

  @doc """
  The zone's lifts once units have come or gone (a home's plugs): a new unit with a record becomes a lift,
  one that is gone is none, and the others keep what they were doing.
  """
  @spec refresh(map()) :: map()
  def refresh(state) do
    there = index(state.zone_creatures)
    put_lifts(state, Map.merge(there, Map.take(lifts(state), Map.keys(there))))
  end

  @doc false
  @spec build(non_neg_integer(), map(), vec() | nil) :: {:ok, lift()} | :error
  def build(guid, record, unit \\ nil) do
    spline_id = record["spline"]

    with {:ok, spline} <- Store.get_spline(spline_id),
         nodes = spline |> spline_nodes() |> from_unit(record, unit),
         {:ok, up} <- Spline.new(spline_id, nodes, spline.spline_type || 1, 0, -1.0),
         {:ok, down} <- Spline.new(spline_id, nodes, spline.spline_type || 1, 3, -1.0) do
      {:ok,
       %{
         guid: guid,
         creature_id: record["creature_id"],
         controls: record["controls"] || [],
         bottom: Spline.position_at_offset(up, 0.0),
         top: Spline.position_at_offset(up, 1.0),
         yaw: (record["rotation"] || [0.0]) |> hd() |> Kernel./(1),
         up: up,
         down: down,
         dwell_ms: record["dwell_ms"] || 4000,
         board_ms: record["board_ms"] || 1500,
         return_ms: record["return_ms"] || 15_000,
         reach: (record["reach"] || 2.5) / 1,
         call_reach: (record["call_reach"] || record["reach"] || 2.5) / 1,
         by_keys: record["path_from_unit"] == true,
         at: :bottom,
         moving: nil,
         # nil until it first arrives: the zone's clock (System.monotonic_time) is negative, so
         # no number stands for "long ago".
         ready_at: nil,
         idle_since: nil,
         waiting: %{},
         platform_riders: MapSet.new()
       }}
    else
      other ->
        Logger.warning("[Lift] #{inspect(record["creature_id"])}: spline #{inspect(spline_id)} unusable: #{inspect(other)}")
        :error
    end
  end

  defp spline_nodes(spline) do
    Enum.map(spline.nodes, fn node ->
      %{
        position: {node.position0, node.position1, node.position2},
        delay: node.delay || 0.0,
        frame_time: node.frame_time || 0.0
      }
    end)
  end

  # The same path from where the unit stands. (The first travelled node is the second, `BezgelorCore.Spline`.)
  defp from_unit([_, %{position: {sx, sy, sz}} | _] = nodes, %{"path_from_unit" => true}, {x, y, z}) do
    for %{position: {px, py, pz}} = node <- nodes, do: %{node | position: {px - sx + x, py - sy + y, pz - sz + z}}
  end

  defp from_unit(nodes, _record, _unit), do: nodes

  ## Where a lift is

  @doc "The lift's place at `now`: an end, or on its spline during a trip."
  @spec position(lift(), integer()) :: vec()
  def position(%{moving: nil, at: :bottom, bottom: p}, _now), do: p
  def position(%{moving: nil, at: :top, top: p}, _now), do: p

  def position(%{moving: %{to: to, started: started}} = lift, now) do
    spline = if to == :top, do: lift.up, else: lift.down
    Spline.position_at(spline, max(0, now - started))
  end

  @doc """
  A rider's position relative to the platform `lift` as the zone's: the platform's place plus the
  offset turned by the platform's yaw (see the moduledoc on the sign).
  """
  @spec to_world(lift(), integer(), vec()) :: vec()
  def to_world(%{yaw: yaw} = lift, now, {rx, ry, rz}) do
    {px, py, pz} = position(lift, now)
    {sin, cos} = {:math.sin(yaw), :math.cos(yaw)}
    {px + rx * cos + rz * sin, py + ry, pz - rx * sin + rz * cos}
  end

  ## The zone

  @doc "The zone's lifts."
  @spec lifts(map()) :: %{non_neg_integer() => lift()}
  def lifts(state), do: Map.get(state, :lifts) || %{}

  @doc "A client's SetPlatform: the player now stands on `unit_id` (0: on none)."
  @spec platform_changed(map(), non_neg_integer(), non_neg_integer()) :: map()
  def platform_changed(state, player, unit_id) do
    lifts =
      Map.new(lifts(state), fn {guid, lift} ->
        riders =
          if guid == unit_id,
            do: MapSet.put(lift.platform_riders, player),
            else: MapSet.delete(lift.platform_riders, player)

        {guid, %{lift | platform_riders: riders}}
      end)

    put_lifts(state, lifts)
  end

  @doc "The lift `unit_id` as the zone knows it, or nil."
  @spec get(map(), non_neg_integer()) :: lift() | nil
  def get(state, unit_id), do: Map.get(lifts(state), unit_id)

  @doc """
  One creature tick: every lift decides, from the players near it, whether to go. `now` is the zone
  clock (ms). `broadcast` is `(guid, commands) -> any`, sending entity commands to the unit's viewers.
  """
  @spec tick(map(), integer(), (non_neg_integer(), [map()] -> any())) :: map()
  def tick(state, now, broadcast \\ &broadcast/2) do
    case lifts(state) do
      lifts when map_size(lifts) == 0 ->
        state

      lifts ->
        players = player_positions(state)

        Enum.reduce(Map.keys(lifts), state, fn guid, state ->
          {lift, action} = step(lifts(state)[guid], now, players)
          state = put_lifts(state, Map.put(lifts(state), guid, lift))
          apply_action(state, lift, action, now, broadcast)
        end)
    end
  end

  @doc """
  A unit of Creature2 `creature_id` was used (its activation counted): every lift it controls that is not
  on a trip goes to its other end. `broadcast` as for `tick/3`.
  """
  @spec control_used(map(), non_neg_integer(), integer(), (non_neg_integer(), [map()] -> any())) ::
          map()
  def control_used(state, creature_id, now, broadcast \\ &broadcast/2) do
    lifts(state)
    |> Map.values()
    |> Enum.filter(&(creature_id in &1.controls and &1.moving == nil))
    |> Enum.reduce(state, fn lift, state ->
      to = if lift.at == :bottom, do: :top, else: :bottom
      apply_action(state, lift, {:go, to}, now, broadcast)
    end)
  end

  defp player_positions(state) do
    for guid <- state.players,
        %{position: {_, _, _} = position} <- [Map.get(state.entities, guid)],
        into: %{},
        do: {guid, position}
  end

  @doc """
  One lift's decision (pure): `{lift, action}` where `action` is nil, `{:go, to}` (a trip starts),
  or `:arrived`.
  """
  @spec step(lift(), integer(), %{non_neg_integer() => vec()}) ::
          {lift(), nil | {:go, :bottom | :top} | :arrived}
  def step(%{moving: %{started: started, duration_ms: duration, to: to}} = lift, now, _players) do
    if now - started >= duration do
      {%{lift | at: to, moving: nil, ready_at: now + lift.dwell_ms, idle_since: now, waiting: %{}}, :arrived}
    else
      {lift, nil}
    end
  end

  def step(lift, now, players) do
    here = position(lift, now)
    other = if lift.at == :bottom, do: lift.top, else: lift.bottom

    # Standing on it: its platform riders, or anyone within reach of where it is.
    aboard = for {guid, p} <- players, near?(p, here, lift.reach) or MapSet.member?(lift.platform_riders, guid), do: guid
    # Standing at the landing at the other end: a call.
    calling = for {guid, p} <- players, near?(p, other, lift.call_reach), do: guid

    waiting = track(lift.waiting, aboard ++ calling, now)
    lift = %{lift | waiting: waiting}

    ready? = fn guids -> Enum.any?(guids, &(now - Map.get(waiting, &1, now) >= lift.board_ms)) end
    other_end = if lift.at == :bottom, do: :top, else: :bottom

    cond do
      lift.ready_at != nil and now < lift.ready_at ->
        {lift, nil}

      aboard != [] and ready?.(aboard) ->
        {lift, {:go, other_end}}

      calling != [] and ready?.(calling) ->
        {lift, {:go, other_end}}

      aboard == [] and calling == [] and lift.at == :top and lift.idle_since != nil and
          now - lift.idle_since >= lift.return_ms ->
        {lift, {:go, :bottom}}

      true ->
        {lift, nil}
    end
  end

  # guid => the moment it was first seen at the lift (only while it stays).
  defp track(waiting, guids, now), do: Map.new(guids, fn guid -> {guid, Map.get(waiting, guid, now)} end)

  defp near?({x, y, z}, {lx, ly, lz}, reach) do
    dy = y - ly
    dy >= -@band_below and dy <= @band_above and (x - lx) * (x - lx) + (z - lz) * (z - lz) <= reach * reach
  end

  defp apply_action(state, _lift, nil, _now, _broadcast), do: state

  defp apply_action(state, lift, :arrived, _now, broadcast) do
    broadcast.(lift.guid, [%{type: :set_state, state: @state_rest}])
    state
  end

  defp apply_action(state, lift, {:go, to}, now, broadcast) do
    spline = if to == :top, do: lift.up, else: lift.down

    broadcast.(
      lift.guid,
      if(lift.by_keys, do: CreatureMovement.key_commands(spline, 0, spline.cycle_ms, @key_ms), else: trip_commands(spline))
    )

    # The zone's record of the unit goes to where the trip ends.
    destination = if to == :top, do: lift.top, else: lift.bottom

    zone_creatures =
      Creatures.update(state.zone_creatures, lift.guid, fn c ->
        %{c | entity: %{c.entity | position: destination}}
      end)

    state = %{state | zone_creatures: zone_creatures}

    lifts =
      Map.update!(lifts(state), lift.guid, fn l ->
        %{l | moving: %{to: to, started: now, duration_ms: spline.cycle_ms}, waiting: %{}}
      end)

    put_lifts(state, lifts)
  end

  @doc "The commands of a trip along `spline`."
  @spec trip_commands(Spline.t()) :: [map()]
  def trip_commands(%Spline{} = spline) do
    [
      %{type: :set_state, state: @state_moving},
      %{type: :set_move_defaults, blend: false},
      %{
        type: :set_position_spline,
        spline_id: spline.spline_id,
        speed: spline.speed,
        position: 0.0,
        mode: spline.mode,
        offset: 0,
        blend: false,
        is_continuing: false,
        adjust_speed_to_length: true
      }
    ]
  end

  defp put_lifts(state, lifts), do: Map.put(state, :lifts, lifts)

  defp broadcast(guid, commands) do
    case BezgelorWorld.CreatureViewers.viewers(guid) do
      [] ->
        :ok

      viewers ->
        data = CreatureMovement.encode(guid, commands)
        Enum.each(viewers, &BezgelorProtocol.Connection.send_packet(&1, :server_entity_command, data))
    end
  end
end
