defmodule BezgelorWorld.Zone.Platforms do
  @moduledoc """
  Moving platforms: the captured Platform units (EntityType 11) that have a captured spline
  (`entity_splines.json`): elevators such as Exo-Site N22's and Walker's Bluff's, the Algoroc excavation's, the
  water geysers of Ellevar, Galeras's cargo lifters, Whitevale's ferry, tram and floating rocks, Grimvault's
  Eldan elevators and platforms. Player reports 1000, 1015, 1188, 1288, 1290: no lift at all, since the zone
  spawned Platform units only for the hand-written lift (`Zone.Lifts`).

  Each runs along its spline without being called (a round also stands at the ends, below). The client animates it
  from a SetPositionSpline command (spline, mode, speed, and where on it the unit is now,
  `BezgelorProtocol.CreatureMovement.platform_commands/2`), sent to each player the unit comes into view of, and for
  a round to those who see it at each new spline; the server keeps the same clock, so its idea of where the unit is
  (who sees it, where a rider stands) holds.

  ## What is retail and what is ours

  The unit, its place, its spline and, for most, its mode are the capture's. A captured platform on the
  spline of a designed lift (`Zone.Lifts`: the Algoroc cliff's cars, the Celestion lifts) is not spawned: the
  lift is that unit, and both would stand at each end. The three units on one-way splines (mode 0
  or 3), Whitevale's two skyboats and its ferry, make a round (below). Platform units that are doors (`@doors`) are left out: a door swinging all day is not what
  their one-way spline is for. When the zone loads, each platform starts at the point
  of its cycle nearest its captured place, a round at the start of its captured spline (docs/design/designed-values.md,
  "Moving platforms").

  ## A round of one-way splines

  Where a one-way spline ends and another one of the same unit begins, the platform flies on along that one (`legs/2`):
  Thermock Lake's two skyboats (20236; "Smuggler Shakedown", 5134) go up to the smuggler's ship on 5475 and down to the
  dock on 6048, bow first both ways. At the end of each it stands `@stand_ms`, measured in a recording of the live
  game (youtube dW2jEQ4te-E, 34:37.7 to 34:49.7 at the dock). Each starts at the beginning of its captured spline, both at
  once: from the smuggler's ship the recording shows the one going down and the other coming up as that gives it. (The captured
  place, the second node of its spline, says nothing about when: it is that for every platform.)

  Whitevale's ferry (23206) was captured on 6571 in mode 3, from its last node to its first. The client has one more
  spline over the same points, in the same time: 6402, with every facing turned by 180 degrees (`@other_ways`). The client turns
  the facings of a spline it runs in mode 3 by 180 degrees, so at each point the ferry faces the same way on both: it goes
  out on 6402 bow first and comes back on 6571 stern first, and does not turn at a pier. No recording shows it; that it stands as long as the skyboats is
  designed.

  ## Riders

  The client of a player who stands still on a platform sends nothing, so on a captured platform, as on one that
  `start/4` sends off (below), the zone carries the position of a player on foot along, turned with the platform
  (`:rail_riders`; a player who comes into view is shown them on it, `standing_on/2`), and tells their connection every `@told_ms` (`{:ridden, ...}`): the units
  round them come and go as they ride, and the platform itself stays in their view. A player who stands and waits for a
  platform is shown it as it comes (`coming/3`).

  ## A platform a script sends off

  A script's spawn with `rail: spline_id` starts one more (`start/5`): it runs its spline once, from the start and at the
  time of the spline's nodes, turned as the nodes face, and stands at the end or where `{:halt_platform, who}` stops it
  (`halt/3`). What a script spawns `aboard` it (`board/5`) rides along: the client is told the unit stands on the
  platform (SetPlatform, then a position relative to it), and the zone's record of it goes where the platform goes. A
  player on it who does not move sends nothing, so the zone carries their position along too (`:rail_riders`). With
  `rail: {spline_id, :back_and_forth}` it goes to the spline's end and back until its script takes it away. Users: Hycrest
  Insurrection's Population Enforcement Carrier, with its guards, and the two lifts of `Scripts.DarkMysteries`.

  ## Parked platforms

  A Platform unit an instance's data spawns with `"platform": {"parked": true}` (`BezgelorData.Instances.spawns/2`)
  does not move: the Hycrest Insurrection's drop ship (Creature2 17722), where the run starts (designed: its spline,
  4643, circles the start, but a ship that flew from the moment the instance loaded would have left before the
  first player arrived on it). It is a platform all the same, so a player standing on it, whose client then sends
  positions relative to it, is placed in the zone's coordinates (`to_world/3`); its record has no spline and stays
  where it was spawned (`at`).

  A parked platform whose spawn also names a spline (`"spline": 4643`, with `"mode"` and `"speed"`, 0 and -1 when left
  out: once along it, at its nodes' own times) can be sent off later (`launch/3`, a script's `{:launch_platform, who}`):
  the drop ship stays in place until the group is aboard, then flies. From then on it is a moving platform like the
  others; its record keeps where it was parked (`at`) and the facings of its spline's nodes by time (`facings`), so a
  rider's relative position is turned by where the ship faces now (it turns a full circle on its loop) and a point
  of the parked ship can be found on the flying one (`carried/3`).

  ## A path of a home's plug

  The cars of the Ferris Wheel (`Housing.Plugs.prop_units/2`, GitHub #1020) come and go with their plug
  (`refresh/2`), and the client's spline for them (12934) lies where the plug's cell was built, in the plug's own
  world. Their spawn says `platform_path: %{spline_id, period_ms, phase}`: a loop that starts where the unit
  stands, once round in `period_ms`, the unit `phase` (0 to 1) of the way round when the zone's clock is a
  multiple of the period. Viewers are sent its places for the next minute with their times
  (`CreatureMovement.key_commands/5`), and again every half minute.

  Four platforms no capture has are added (`@uncaptured`), on paths of the client that no captured unit uses. The
  paths are the client's; that a platform ran on them is a guess.

  Kept in the zone's state under `:platforms` (`%{guid => platform}`); the creature's state carries the same
  record under `:platform`.

  ## Platforms a script moves

  A Platform unit an instance document marks `carries` stands where it is until its map's script moves it
  (`{:pose, who, samples, :still}`: the exanite pillars of "Power by Proxy"). It is no part of `:platforms`; a rider's
  position is worked out from where the script's motion has it now (`carrier_to_world/3`).
  """

  alias BezgelorCore.{SpatialGrid, Spline}
  alias BezgelorData.Store
  alias BezgelorProtocol.CreatureMovement
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Lifts}

  @platform 11
  # "Exanite Door - M3182 - Grimvault" (53573): a Platform unit that is a door.
  @doors [53_573]
  @one_way [0, 3]
  @back_and_forth 6
  @cyclic 2
  # The captured modes in which the client turns a spline's facings by half a turn (0x1407a37c0): the reversed ones. (No
  # captured platform has 1, 4, 7 or 9, which it turns too, all the way or on the way back.)
  @turned_about [3, 5]
  # One-way splines of the client that belong to a captured unit's way but were not captured ("A round of one-way
  # splines"): the ferry's way out.
  @other_ways %{23_206 => [%{spline_id: 6402, mode: 0}]}
  # A round (`legs/2`): how long it stands at the end of each spline, how near the next one's start must be (m), and how
  # long before it leaves the zone sets a timer for it (ms: more than a creature tick, 250).
  @stand_ms 12_000
  @joins_m 1.0
  @leaves_soon_ms 300
  # A teleport to a place this near the platform the player rides may be one onto it (`relocated/4`).
  @aboard_m 40.0
  # The farthest a place aboard can be from the platform's own (the connection takes one of up to 30 m to the sides and
  # 40 m up as relative, `EntityCommandHandler`).
  @deck_m 60.0
  # How often a rider's connection is told where the ride has brought them, and the platforms that come are looked for.
  @told_ms 1_000

  # What a viewer of a plug's loop is sent: a place a second for a minute, renewed every half minute.
  @keys %{for_ms: 60_000, step_ms: 1_000}
  @renew_ms 30_000

  # `%{world => [{creature, a captured sibling's spline, the splines without a unit}]}`. A guess, for these reasons:
  #   * "Eldan Elevator - Moving Platform - Whitevale - Tract 4" (26388) is captured on 7355, 7368, 7370 and 7372.
  #     7367, 7369 and 7371 are unused paths of the same shape (straight up, seven nodes, the same stops) at the same
  #     facility, with nothing else placed in them. Issue 3249 was filed at the foot of 7371. 7367 has the heights
  #     and times of 7355, and 7369 those of 7368.
  #   * "Eldan Platform - Celestion - T2" (53664) is captured on 17246 and 17248 at Exo-Site N22. 17247 is an unused
  #     path of the same shape there: level, four nodes, 15 seconds.
  # 7373 has the shape too, but nothing more: no report, no twin, and no capture of a platform there, though units
  # 38 m from its foot were captured. It is left alone.
  @uncaptured %{51 => [{26_388, 7355, [7367, 7369, 7371]}, {53_664, 17_246, [17_247]}]}

  @type vec :: {float(), float(), float()}
  @type t :: %{
          required(:spline) => Spline.t() | nil,
          required(:started) => integer() | nil,
          required(:yaw) => float(),
          # Only of a parked one: where it was spawned (its spline is nil until it is launched), and once launched the yaw at each
          # node's time (s).
          optional(:at) => vec(),
          optional(:facings) => [{float(), float()}],
          # Of a captured one and of one a script sent off: the yaw at each point travelled, who is aboard, and how long
          # it had run when it was stopped.
          optional(:yaws) => [float()],
          optional(:aboard) => [non_neg_integer()],
          optional(:halted) => integer() | nil,
          # Only of a round: its splines with the yaws of their points, the one it is on first.
          optional(:legs) => [{Spline.t(), [float()]}],
          # Only of a home's plug's loop: what its viewers are sent, and when next.
          optional(:keys) => %{for_ms: pos_integer(), step_ms: pos_integer()},
          optional(:renew_at) => integer()
        }

  @doc """
  The spawn definitions of `world_id`'s moving platforms, from the world's object spawns (`zone_data`): plain
  objects kept at their captured height, carrying their captured spline under `:platform_spline`.
  """
  @spec spawn_defs(non_neg_integer(), map()) :: [map()]
  def spawn_defs(world_id, zone_data) do
    captured = captured_defs(world_id, zone_data)
    captured ++ uncaptured_defs(world_id, captured)
  end

  # The platforms of `@uncaptured`: each a copy of its captured sibling on its own spline, at that spline's third
  # node, where the captures have the others of its kind.
  defp uncaptured_defs(world_id, captured) do
    for {creature_id, sibling, splines} <- Map.get(@uncaptured, world_id, []),
        %{creature_id: ^creature_id, platform_spline: %{spline_id: ^sibling} = config} = s <-
          captured,
        spline_id <- splines,
        {:ok, %{nodes: [_, _, node | _]}} <- [Store.get_spline(spline_id)] do
      spline = %{config | spline_id: spline_id}
      position = {node.position0, node.position1, node.position2}

      Map.merge(s, %{
        position: Tuple.to_list(position),
        platform_spline: spline,
        rotation: facing(spline, position) || Map.get(s, :rotation)
      })
    end
  end

  defp captured_defs(world_id, zone_data) do
    lifts = lift_paths(world_id)

    found =
      for %{entity_type: @platform, creature_id: creature_id, position: [x, y, z]} = s <-
            Map.get(zone_data, :object_spawns, []),
          creature_id not in @doors,
          {:ok, spline} <- [Store.find_entity_spline(world_id, creature_id, {x, y, z})],
          {creature_id, spline.spline_id} not in lifts,
          do: {s, spline}

    for {%{creature_id: creature_id, position: [x, y, z]} = s, spline} <- found do
      own = for({%{creature_id: ^creature_id}, other} <- found, do: other) ++ Map.get(@other_ways, creature_id, [])
      legs = legs(spline, own)
      spline = if legs == [], do: spline, else: Map.put(spline, :legs, legs)

      Map.merge(s, %{
        plain: true,
        keep_height: true,
        platform_spline: spline,
        respawn_time_ms: 0,
        rotation: facing(spline, {x, y, z}) || Map.get(s, :rotation)
      })
    end
  end

  @doc """
  The round a platform on the one-way spline of `config` makes, by the splines of its kind (`own`): `{spline id, mode}`
  in order, its own first, each starting where the one before ends and the last ending where the first starts; `[]` when
  they do not lead back.
  """
  @spec legs(map(), [map()]) :: [{non_neg_integer(), 0 | 3}]
  def legs(%{spline_id: id, mode: mode}, own) when mode in @one_way do
    ends =
      for %{spline_id: id, mode: mode} <- own, mode in @one_way, {:ok, spline} <- [track(id, mode, -1.0)], into: %{} do
        {{id, mode}, {Spline.position_at_offset(spline, Spline.offset_for_t(spline, 0.0)), Spline.position_at_offset(spline, Spline.offset_for_t(spline, 1.0))}}
      end

    round_from({id, mode}, {id, mode}, ends, [])
  end

  def legs(_config, _own), do: []

  defp round_from(leg, first, ends, done) do
    with {_start, last} <- ends[leg],
         {next, _} <- Enum.find(ends, fn {_leg, {start, _}} -> near?(start, last) end) do
      cond do
        next == first and done != [] -> Enum.reverse([leg | done])
        next == leg or next in done or next == first -> []
        true -> round_from(next, first, ends, [leg | done])
      end
    else
      _ -> []
    end
  end

  defp near?(a, b), do: within?(a, b, @joins_m)

  # `{creature, spline}` of each designed lift of the world (`Zone.Lifts`). A lift is the same unit as
  # the captured one on its path, moved by the zone on demand instead of all the time, and it rests at
  # the spline's start, which can be metres from where the capture parked the unit (2.9 m for the Algoroc
  # cliff's cars, 79 m for the Celestion silo lift): the overlap check (`Zone.SpawnOverlap`, 1 m) does not
  # see them as one, so the captured platform is not spawned at all, and the path says which it is.
  defp lift_paths(world_id) do
    for r <- Lifts.for_world(world_id), do: {r["creature_id"], r["spline"]}
  end

  @doc """
  The rotation (`[yaw, 0, 0]`) the spline of `config` gives a unit at `position`: the yaw of the facing
  quaternion of its node nearest there, nil without nodes. The client turns the unit by these facings
  (SetRotationSpline); the capture's own rotation is 0 for every moving platform. The Arboretum's parked
  lift shows the convention: its capture's rotation is its spline's facing to the digit (`Zone.Lifts`).
  """
  @spec facing(map(), vec()) :: [float()] | nil
  def facing(%{spline_id: spline_id}, position) do
    with {:ok, %{nodes: [_ | _] = nodes}} <- Store.get_spline(spline_id),
         %{facing1: qy, facing3: qw} when is_number(qy) and is_number(qw) <-
           Enum.min_by(nodes, &distance(&1, position)) do
      yaw = 2 * :math.atan2(qy, qw)
      [:math.atan2(:math.sin(yaw), :math.cos(yaw)), 0.0, 0.0]
    else
      _ -> nil
    end
  end

  def facing(_config, _position), do: nil

  defp distance(%{position0: nx, position1: ny, position2: nz}, {x, y, z}),
    do: (nx - x) ** 2 + (ny - y) ** 2 + (nz - z) ** 2

  @doc """
  Start the zone's platforms at `now` (the zone clock, ms): `{creatures, platforms}`, each platform's creature
  state carrying its record under `:platform`.
  """
  @spec index(Creatures.t(), integer()) :: {Creatures.t(), %{non_neg_integer() => t()}}
  def index(%Creatures{} = creatures, now) do
    creatures
    |> Creatures.list()
    |> Enum.reduce({creatures, %{}}, fn creature, {creatures, platforms} ->
      with nil <- parked(creature),
           %{} = config <- get_in(creature, [:spawn_def, :platform_spline]),
           {:ok, spline} <- build(config) do
        platform = captured(config, spline, creature, now)
        guid = creature.entity.guid

        {Creatures.update(
           creatures,
           guid,
           &place(Map.put(&1, :platform, platform), position(platform, now), heading(platform, now))
         ), Map.put(platforms, guid, platform)}
      else
        %{} = platform ->
          guid = creature.entity.guid
          {Creatures.update(creatures, guid, &Map.put(&1, :platform, platform)), Map.put(platforms, guid, platform)}

        _ ->
          {creatures, platforms}
      end
    end)
  end

  # A captured platform's record: a round starts with its own spline, any other at the point nearest its captured place.
  defp captured(%{legs: [_ | _] = ids}, _spline, creature, now) do
    [{spline, yaws} | _] = legs = for {id, mode} <- ids, {:ok, leg} <- [track(id, mode, -1.0)], do: {leg, spline_yaws(id, mode, yaw(creature))}
    %{spline: spline, started: now, yaw: yaw(creature), yaws: yaws, aboard: [], halted: nil, legs: legs}
  end

  defp captured(%{spline_id: id}, spline, creature, now) do
    started = now - trunc(Spline.elapsed_nearest(spline, creature.spawn_position))
    %{spline: spline, started: started, yaw: yaw(creature), yaws: spline_yaws(id, spline.mode, yaw(creature)), aboard: [], halted: nil}
  end

  # The yaw at each point travelled of the spline in `mode`, as the client draws it: the node's facing, half a turn
  # further in the reversed modes (`default` for a node without a facing).
  defp spline_yaws(spline_id, mode, default) do
    {:ok, row} = Store.get_spline(spline_id)
    turn = if mode in @turned_about, do: :math.pi(), else: 0.0

    row.nodes
    |> Enum.slice(1..-2//1)
    |> Enum.map(fn
      %{facing1: qy, facing3: qw} when is_number(qy) and is_number(qw) -> 2 * :math.atan2(qy, qw) + turn
      _ -> default
    end)
    |> unwound()
  end

  # A parked platform (an instance spawn's `platform: %{parked: true}`): where it was spawned, for good.
  defp parked(%{spawn_def: %{platform_parked: true}, spawn_position: at} = creature),
    do: %{spline: nil, started: nil, yaw: yaw(creature), at: at}

  defp parked(_creature), do: nil

  @doc """
  The zone's platforms once units have come or gone (a home's plugs): a new unit with a `platform_path` starts on
  its loop, and one that is gone is no platform any more.
  """
  @spec refresh(map(), integer(), (non_neg_integer(), [map()] -> any())) :: map()
  def refresh(state, now, broadcast \\ &broadcast/2) do
    known = Map.get(state, :platforms) || %{}

    kept =
      Map.filter(known, fn {guid, _} -> Map.has_key?(state.zone_creatures.creatures, guid) end)

    new =
      for creature <- Creatures.list(state.zone_creatures),
          config = get_in(creature, [:spawn_def, :platform_path]),
          not Map.has_key?(kept, creature.entity.guid),
          {:ok, platform} <- [on_loop(config, creature, now)],
          into: %{},
          do: {creature.entity.guid, platform}

    creatures =
      Enum.reduce(new, state.zone_creatures, fn {guid, platform}, creatures ->
        Creatures.update(
          creatures,
          guid,
          &place(Map.put(&1, :platform, platform), position(platform, now))
        )
      end)

    state = %{state | zone_creatures: creatures} |> Map.put(:platforms, Map.merge(kept, new))
    for {guid, platform} <- new, do: broadcast.(guid, key_commands(platform, now))
    state
  end

  @doc false
  def on_loop(%{spline_id: spline_id, period_ms: period_ms, phase: phase}, creature, now) do
    with {:ok, row} <- Store.get_spline(spline_id),
         [_, first | _] = nodes <- row.nodes,
         {x, y, z} = creature.spawn_position,
         length_s when length_s > 0 <- nodes |> Enum.map(&(&1.frame_time || 0.0)) |> Enum.max(),
         nodes =
           Enum.map(nodes, fn n ->
             %{
               position:
                 {n.position0 - first.position0 + x, n.position1 - first.position1 + y,
                  n.position2 - first.position2 + z},
               delay: n.delay || 0.0,
               frame_time: (n.frame_time || 0.0) * period_ms / 1000 / length_s
             }
           end),
         {:ok, spline} <- Spline.new(spline_id, nodes, row.spline_type || 1, @cyclic, -1.0) do
      {:ok,
       %{
         spline: spline,
         started: now - Integer.mod(now, period_ms) - round(phase * period_ms),
         yaw: yaw(creature),
         keys: @keys,
         renew_at: now + @renew_ms
       }}
    else
      _ -> :error
    end
  end

  defp key_commands(%{keys: %{for_ms: for_ms, step_ms: step_ms}} = platform, now),
    do: CreatureMovement.key_commands(platform.spline, now - platform.started, for_ms, step_ms)

  defp broadcast(guid, commands) do
    case BezgelorWorld.CreatureViewers.viewers(guid) do
      [] ->
        :ok

      viewers ->
        data = CreatureMovement.encode(guid, commands)

        Enum.each(
          viewers,
          &BezgelorProtocol.Connection.send_packet(&1, :server_entity_command, data)
        )
    end
  end

  @doc """
  Send the parked platform `guid` off along the spline its spawn names (`platform_spline`) at `now`: `{state,
  commands}`, the commands (`BezgelorProtocol.CreatureMovement.platform_commands/2`) to send to the players who see it,
  or `{state, nil}` when it is not a parked platform with a spline (or already flying).
  """
  @spec launch(map(), non_neg_integer(), integer()) :: {map(), [map()] | nil}
  def launch(state, guid, now) do
    with %{spline: nil, at: at, yaw: yaw} <- get(state, guid),
         %{spawn_def: %{platform_spline: %{} = config}} <- state.zone_creatures.creatures[guid],
         {:ok, spline} <- build(config) do
      platform = %{spline: spline, started: now, yaw: yaw, at: at, facings: facings(config.spline_id)}

      state = %{
        state
        | platforms: Map.put(state.platforms, guid, platform),
          zone_creatures: Creatures.update(state.zone_creatures, guid, &Map.put(&1, :platform, platform))
      }

      {state, BezgelorProtocol.CreatureMovement.platform_commands(spline, 0)}
    else
      _ -> {state, nil}
    end
  end

  # The yaw of each node of a spline at its time from the start (s): the facings the client turns the unit by.
  defp facings(spline_id) do
    case Store.get_spline(spline_id) do
      {:ok, %{nodes: [_ | _] = nodes}} ->
        for %{facing1: qy, facing3: qw} = n <- nodes, is_number(qy) and is_number(qw) do
          yaw = 2 * :math.atan2(qy, qw)
          {(n.frame_time || 0.0) / 1, :math.atan2(:math.sin(yaw), :math.cos(yaw))}
        end

      _ ->
        []
    end
  end

  @doc """
  Where the point `point` of the parked platform (a place on its deck, in the zone's coordinates while it was
  parked) is now that it flies: the same place on the ship (`:position`) and how much more the ship has turned
  (`:turned`, radians). A parked or captured platform: the point itself, turned 0.
  """
  @spec carried(t(), integer(), vec()) :: %{position: vec(), turned: float()}
  def carried(%{at: _, yaw: yaw0, spline: %Spline{}} = platform, now, point) do
    %{position: to_world(platform, now, relative(platform, point)), turned: heading(platform, now) - yaw0}
  end

  def carried(_platform, _now, point), do: %{position: point, turned: 0.0}

  @doc """
  A point of the parked platform (a place on its deck, in the zone's coordinates while it was parked) relative to the
  platform: what a unit standing there tells the client after SetPlatform, and what `to_world/3` turns back.
  """
  @spec relative(t(), vec()) :: vec()
  def relative(%{at: {ax, ay, az}, yaw: yaw0}, {x, y, z}) do
    {dx, dy, dz} = {x - ax, y - ay, z - az}
    {sin, cos} = {:math.sin(yaw0), :math.cos(yaw0)}
    {dx * cos - dz * sin, dy, dx * sin + dz * cos}
  end

  @doc "The spline of a captured platform that makes no round: its captured mode, a one-way one run back and forth (a launched one: as given)."
  @spec build(map()) :: {:ok, Spline.t()} | :error
  def build(%{spline_id: spline_id, mode: mode, speed: speed} = config) do
    track(spline_id, if(mode in @one_way and config[:launched] != true, do: @back_and_forth, else: mode), speed)
  end

  defp track(spline_id, mode, speed) do
    with {:ok, row} <- Store.get_spline(spline_id),
         nodes =
           Enum.map(row.nodes, fn n ->
             %{
               position: {n.position0, n.position1, n.position2},
               delay: n.delay || 0.0,
               frame_time: n.frame_time || 0.0
             }
           end),
         {:ok, spline} <- Spline.new(spline_id, nodes, row.spline_type || 1, mode, speed || -1.0) do
      {:ok, spline}
    else
      _ -> :error
    end
  end

  @doc "Where the platform is at `now`."
  @spec position(t(), integer()) :: vec()
  def position(%{spline: nil, at: at}, _now), do: at
  def position(%{spline: spline} = platform, now), do: Spline.position_at(spline, elapsed(platform, now))

  @doc "How long the platform has run at `now` (ms): not on once it was stopped."
  @spec elapsed(t(), integer()) :: non_neg_integer()
  def elapsed(%{halted: elapsed}, _now) when is_integer(elapsed), do: elapsed
  def elapsed(%{started: started}, now), do: max(0, now - started)

  @doc "The way the platform is turned at `now` (yaw)."
  @spec heading(t(), integer()) :: float()
  def heading(%{yaws: yaws, spline: spline} = platform, now) do
    u = Spline.offset_for_t(spline, Spline.t_at(spline, elapsed(platform, now)))

    [spline.depart, spline.arrive, yaws]
    |> Enum.zip()
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.find_value(List.last(yaws), fn [{from, _, a}, {_, to, b}] ->
      cond do
        u <= from -> a
        u < to -> a + (b - a) * (u - from) / (to - from)
        true -> nil
      end
    end)
  end

  # A launched one: by its spline's node facings, between the two nodes it is between (by the nodes' times; a terminating
  # spline stays at its last).
  def heading(%{facings: [{_, first} | _] = facings, spline: %Spline{} = spline, started: started}, now) do
    {last_s, _} = List.last(facings)
    s = max(0, now - started) / 1000

    s =
      cond do
        last_s <= 0 -> 0.0
        Spline.terminates?(spline) -> min(s, last_s)
        true -> s - Float.floor(s / last_s) * last_s
      end

    facings
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.find_value(first, fn [{s0, y0}, {s1, y1}] ->
      if s >= s0 and s <= s1, do: lerp_angle(y0, y1, if(s1 > s0, do: (s - s0) / (s1 - s0), else: 1.0))
    end)
  end

  def heading(%{yaw: yaw}, _now), do: yaw

  defp lerp_angle(a, b, f) do
    d = :math.atan2(:math.sin(b - a), :math.cos(b - a))
    a + d * f
  end

  @doc "A rider's position relative to the platform as the zone's (as `Zone.Lifts.to_world/3`)."
  @spec to_world(t(), integer(), vec()) :: vec()
  def to_world(platform, now, relative) do
    from_platform(position(platform, now), heading(platform, now), relative)
  end

  @doc "A position in the zone's coordinates relative to the platform at `now` (the inverse of `to_world/3`)."
  @spec to_relative(t(), integer(), vec()) :: vec()
  def to_relative(platform, now, {x, y, z}) do
    {px, py, pz} = position(platform, now)
    yaw = heading(platform, now)
    {sin, cos} = {:math.sin(yaw), :math.cos(yaw)}
    {dx, dz} = {x - px, z - pz}
    {dx * cos - dz * sin, y - py, dx * sin + dz * cos}
  end

  @doc "The unit `unit_id` when it is a platform its map's script moves (`carries`), or nil."
  @spec carrier(map(), non_neg_integer()) :: map() | nil
  def carrier(state, unit_id) do
    case Map.get(state.zone_creatures.creatures, unit_id) do
      %{spawn_def: %{carries: true, entity_type: @platform}} = creature -> creature
      _ -> nil
    end
  end

  @doc "A rider's position relative to a platform a script moves, as the zone's (`to_world/3`)."
  @spec carrier_to_world(map(), integer(), vec()) :: vec()
  def carrier_to_world(creature, now, relative),
    do: from_platform(CreatureCombat.current_position(creature, now), yaw(creature), relative)

  defp from_platform({px, py, pz}, yaw, {rx, ry, rz}) do
    {sin, cos} = {:math.sin(yaw), :math.cos(yaw)}
    {px + rx * cos + rz * sin, py + ry, pz - rx * sin + rz * cos}
  end

  @doc """
  A rider's position relative to a Platform unit that stands still (a creature spawned as one, Hycrest's Chua Warblimp)
  as the zone's: `{:ok, position}`, or `:error` when `unit_id` is no such unit. The client sends the position of a player
  on any Platform unit relative to it, moving or not.
  """
  @spec still_to_world(map(), non_neg_integer(), vec()) :: {:ok, vec()} | :error
  def still_to_world(state, unit_id, relative) do
    case state.zone_creatures.creatures[unit_id] do
      %{spawn_def: %{entity_type: @platform}, entity: %{position: place, rotation: {yaw, _, _}}} -> {:ok, from_platform(place, yaw, relative)}
      _ -> :error
    end
  end

  @doc """
  A unit to spawn on the platform `guid` at `point` (in the zone's coordinates of the parked platform) facing `yaw`:
  `{position, riding}`, where it stands now and the `riding` its spawn carries (`%{platform, relative, yaw}`, its place
  and facing relative to the platform), or nil when `guid` is no platform with a parked place.
  """
  @spec rider(map(), non_neg_integer(), vec(), float(), integer()) :: {vec(), map()} | nil
  def rider(state, guid, point, yaw, now) do
    case get(state, guid) do
      %{at: _, yaw: yaw0} = platform ->
        relative = relative(platform, point)
        {to_world(platform, now, relative), %{platform: guid, relative: relative, yaw: yaw - yaw0}}

      _ ->
        nil
    end
  end

  @doc """
  A player who moved to `position` while standing on the flying platform its client last named (`Zone.FallDamage`'s
  `fall_platform_unit`): where it stands on it, kept in its info (`:on_platform`, `{unit, relative}`), so a player who
  comes later is shown it on the platform (the zone's own record of a rider who stands still stays where it last moved,
  while the platform flies on). Nothing for a player on no flying platform.
  """
  @spec note_rider(map(), non_neg_integer(), vec(), integer()) :: map()
  def note_rider(state, guid, position, now) do
    with %{fall_platform: true, fall_platform_unit: unit} = info <- state.player_info[guid],
         %{facings: _} = platform <- get(state, unit) do
      put_in(state.player_info[guid], Map.put(info, :on_platform, {unit, to_relative(platform, now, position)}))
    else
      %{} = info when is_map_key(info, :on_platform) -> put_in(state.player_info[guid], Map.delete(info, :on_platform))
      _ -> state
    end
  end

  @doc """
  Where the player stands on a platform, `{unit, relative}`, for those who are shown them: on a launched one
  (`note_rider/4`) or as a rider the zone carries; nil on none. One in a saddle or in a taxi is where that is: their own
  unit must not be taken off it.
  """
  @spec standing_on(map(), non_neg_integer()) :: {non_neg_integer(), vec()} | nil
  def standing_on(state, player) do
    info = get_in(state, [:player_info, player]) || %{}
    if info[:mount] || info[:taxi], do: nil, else: info[:on_platform] || riders(state)[player]
  end

  @doc "The platform of unit `unit_id`, or nil."
  @spec get(map(), non_neg_integer()) :: t() | nil
  def get(state, unit_id), do: Map.get(Map.get(state, :platforms) || %{}, unit_id)

  @doc "Is the unit `unit_id` a platform on its way (parked or stopped it is not)?"
  @spec moving?(map(), non_neg_integer() | nil) :: boolean()
  def moving?(state, unit_id) do
    case get(state, unit_id) do
      %{halted: at} when is_integer(at) -> false
      %{spline: %Spline{}} -> true
      _ -> false
    end
  end

  ## A platform a script sends off

  @doc """
  Send the unit `guid` off along the client's spline `spline_id` at the time of its nodes, from its start: once or, with
  `:back_and_forth`, to its end and back for as long as it is there. `{:ok, state}`, or `:error`.
  """
  @spec start(map(), non_neg_integer(), non_neg_integer(), integer(), :once | :back_and_forth) :: {:ok, map()} | :error
  def start(state, guid, spline_id, now, how \\ :once) do
    with {:ok, spline} <- track(spline_id, if(how == :back_and_forth, do: @back_and_forth, else: 0), -1.0),
         {:ok, row} <- Store.get_spline(spline_id) do
      yaws = row.nodes |> Enum.slice(1..-2//1) |> Enum.map(&(2 * :math.atan2(&1.facing1, &1.facing3))) |> unwound()
      platform = %{spline: spline, started: now, yaw: hd(yaws), yaws: yaws, aboard: [], halted: nil}

      {:ok,
       state
       |> put_platform(guid, platform)
       |> update_creature(guid, &(&1 |> Map.put(:platform, platform) |> place(position(platform, now), heading(platform, now))))}
    end
  end

  # Each yaw within half a turn of the one before, so that the way between two is the short one.
  defp unwound([first | rest]) do
    {yaws, _} =
      Enum.map_reduce(rest, first, fn yaw, last ->
        yaw = yaw - 2 * :math.pi() * Float.round((yaw - last) / (2 * :math.pi()))
        {yaw, yaw}
      end)

    [first | yaws]
  end

  @doc """
  Put the unit `guid` aboard the platform `platform_guid` (one sent off by `start/4`), at `at` relative to it and turned by
  `yaw` on it. Unchanged when that is no such platform.
  """
  @spec board(map(), non_neg_integer(), non_neg_integer(), vec(), float()) :: map()
  def board(state, guid, platform_guid, at, yaw) do
    case get(state, platform_guid) do
      %{aboard: aboard} = platform ->
        state
        |> put_platform(platform_guid, %{platform | aboard: [guid | aboard]})
        |> update_creature(guid, &Map.put(&1, :aboard, %{platform: platform_guid, at: at, yaw: yaw, seen_from: &1.entity.position}))

      _ ->
        state
    end
  end

  @doc "Stop a platform sent off by `start/4` where it is: `{commands, state}`, the commands for those who see it."
  @spec halt(map(), non_neg_integer(), integer()) :: {[map()], map()}
  def halt(state, guid, now) do
    case get(state, guid) do
      %{yaws: _, halted: nil} = platform ->
        platform = %{platform | halted: elapsed(platform, now)}
        {position, yaw} = {position(platform, now), heading(platform, now)}
        state = state |> put_platform(guid, platform) |> update_creature(guid, &(&1 |> Map.put(:platform, platform) |> place(position, yaw)))
        {BezgelorProtocol.CreatureMovement.held_commands(position, {yaw, 0.0, 0.0}), state}

      _ ->
        {[], state}
    end
  end

  @doc """
  From where a unit counts as seen: itself, or for one aboard a platform that platform, so that the two come into a player's
  view and leave it together (the client can only put a unit on a platform it knows).
  """
  @spec seen_from(map(), vec()) :: vec()
  def seen_from(%{aboard: %{seen_from: position}}, _own), do: position
  def seen_from(_creature, own), do: own

  @doc "The player `player` now stands on the unit `unit_id` (0: on none), by its client."
  @spec platform_changed(map(), non_neg_integer(), non_neg_integer(), integer()) :: map()
  def platform_changed(state, player, unit_id, now) do
    case {get(state, unit_id), state.entities[player]} do
      {%{yaws: _} = platform, %{position: {_, _, _} = position}} ->
        Map.put(state, :rail_riders, Map.put(riders(state), player, {unit_id, to_relative(platform, now, position)}))

      _ ->
        if Map.has_key?(riders(state), player), do: Map.put(state, :rail_riders, Map.delete(riders(state), player)), else: state
    end
  end

  @doc """
  The server puts the player at `position` (a teleport): away from the platform they rode the ride is over, though their
  client may not have said so yet.
  """
  @spec relocated(map(), non_neg_integer(), vec(), integer()) :: map()
  def relocated(%{rail_riders: riders} = state, player, {x, y, z}, now) when is_map_key(riders, player) do
    {unit_id, _} = riders[player]

    with %{} = platform <- get(state, unit_id),
         {px, py, pz} = position(platform, now),
         true <- (x - px) ** 2 + (y - py) ** 2 + (z - pz) ** 2 <= @aboard_m ** 2 do
      state
    else
      _ -> Map.put(state, :rail_riders, Map.delete(riders, player))
    end
  end

  def relocated(state, _player, _position, _now), do: state

  @doc "The player moved to `position`: a rider in `:rail_riders` is carried on from there."
  @spec rider_moved(map(), non_neg_integer(), vec(), integer()) :: map()
  def rider_moved(%{rail_riders: riders} = state, player, position, now) when is_map_key(riders, player) do
    {unit_id, _} = riders[player]

    case get(state, unit_id) do
      nil -> Map.put(state, :rail_riders, Map.delete(riders, player))
      platform -> Map.put(state, :rail_riders, Map.put(riders, player, {unit_id, to_relative(platform, now, position)}))
    end
  end

  def rider_moved(state, _player, _position, _now), do: state

  @doc """
  The player's own movement in a step from `from` to `to`, `before` and `state` being the zone before and after it: for a rider in
  `:rail_riders`, the places aboard, since the ride itself moves nobody's feet (client test: the explosives' 2 s cast on the train
  was interrupted as movement); for everybody else the step as it is.
  """
  @spec own_step(map(), map(), non_neg_integer(), vec(), vec()) :: {vec(), vec()}
  def own_step(before, state, player, from, to) do
    case {riders(before), riders(state)} do
      {%{^player => {unit_id, was}}, %{^player => {unit_id, is}}} -> {was, is}
      _ -> {from, to}
    end
  end

  defp riders(state), do: Map.get(state, :rail_riders) || %{}

  defp put_platform(state, guid, platform), do: Map.put(state, :platforms, Map.put(Map.get(state, :platforms) || %{}, guid, platform))
  defp update_creature(state, guid, fun), do: %{state | zone_creatures: Creatures.update(state.zone_creatures, guid, fun)}

  @doc "One creature tick: the zone's record of each platform goes to where it now is (nobody about: left)."
  @spec tick(map(), integer()) :: map()
  def tick(%{platforms: platforms} = state, now) when map_size(platforms) > 0 do
    state = Enum.reduce(platforms, state, fn {guid, platform}, state -> round_on(state, guid, platform, now) end)
    platforms = state.platforms

    if MapSet.size(state.players) == 0 do
      if riders(state) == %{}, do: state, else: Map.put(state, :rail_riders, %{})
    else
      Enum.reduce(platforms, state, fn
        {guid, %{yaws: _} = platform}, state ->
          run(state, guid, platform, now)

        {guid, platform}, state ->
          state |> update_creature(guid, &place(&1, position(platform, now))) |> carry_units(guid, platform, now)
      end)
      |> carry_riders(now)
      |> tell_riders(now)
      |> renew(now)
    end
  end

  def tick(state, _now), do: state

  @doc "The platform `guid` of a round goes on with its next spline, when it is time (the timer `tick/2` set)."
  @spec leave(map(), non_neg_integer(), integer()) :: map()
  def leave(state, guid, now) do
    case get(state, guid) do
      %{legs: _} = platform -> round_on(state, guid, platform, now)
      _ -> state
    end
  end

  # A round: at the end of a spline it stands, then goes on along the next, which those who see it are told. One nobody
  # watched may be several further on. The timer lets it leave on time, not at the next tick.
  defp round_on(state, guid, %{legs: _, halted: nil} = platform, now) do
    case next_leg(platform, now) do
      ^platform ->
        left = leaves_at(platform) - now
        if left <= @leaves_soon_ms, do: Process.send_after(self(), {:platform_leaves, guid}, left)
        state

      next ->
        broadcast(guid, CreatureMovement.platform_commands(next.spline, now - next.started))
        state |> put_platform(guid, next) |> update_creature(guid, &Map.put(&1, :platform, next))
    end
  end

  defp round_on(state, _guid, _platform, _now), do: state

  defp next_leg(%{legs: [leg | [{spline, yaws} | _] = rest]} = platform, now) do
    case leaves_at(platform) do
      at when at <= now -> next_leg(%{platform | legs: rest ++ [leg], spline: spline, yaws: yaws, started: at}, now)
      _ -> platform
    end
  end

  defp leaves_at(%{spline: spline, started: started}), do: started + round(spline.cycle_ms) + @stand_ms

  @doc """
  The moving platforms that have come within `range` of a player who has not got them, once every `@told_ms`: `{units,
  state}`. A player's view is looked over as they move; one who stands and waits for the boat would not see it come.
  """
  @spec coming(map(), integer(), number()) :: {[non_neg_integer()], map()}
  def coming(%{platforms: platforms} = state, now, range) when map_size(platforms) > 0 do
    if now - Map.get(state, :platforms_shown, now - @told_ms) >= @told_ms do
      waiting =
        for {player, %{connection: connection}} <- state.player_info,
            %{position: {_, _, _} = at} <- [state.entities[player]],
            do: {connection, at}

      guids =
        for {guid, %{spline: %Spline{}, halted: nil}} <- platforms,
            %{entity: %{position: here}} <- [state.zone_creatures.creatures[guid]],
            near = for({connection, at} <- waiting, within?(at, here, range), do: connection),
            near != [],
            near -- BezgelorWorld.CreatureViewers.viewers(guid) != [],
            do: guid

      {guids, Map.put(state, :platforms_shown, now)}
    else
      {[], state}
    end
  end

  def coming(state, _now, _range), do: {[], state}

  defp within?({ax, ay, az}, {bx, by, bz}, range), do: (ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2 <= range * range

  # The units standing on a launched platform go with it (a script's spawn with `ride`, `spawn_def.riding`).
  defp carry_units(state, guid, %{facings: _} = platform, now) do
    for %{spawn_def: %{riding: %{platform: ^guid, relative: relative}}, entity: %{guid: rider}} <- Creatures.list(state.zone_creatures), reduce: state do
      state -> update_creature(state, rider, &place(&1, to_world(platform, now, relative)))
    end
  end

  defp carry_units(state, _guid, _platform, _now), do: state

  # A captured one, or one a script sent off: it and what is aboard it. When its unit is gone, so is its record.
  defp run(state, guid, platform, now) do
    if Map.has_key?(state.zone_creatures.creatures, guid) do
      {position, yaw} = {position(platform, now), heading(platform, now)}
      state = update_creature(state, guid, &place(&1, position, yaw))

      Enum.reduce(platform.aboard, state, fn passenger, state ->
        update_creature(state, passenger, fn %{aboard: aboard} = c ->
          at = from_platform(position, yaw, aboard.at)
          # (its home goes along: a guard is never far from it, and back there when its fight ends)
          c = %{place(c, at, yaw + aboard.yaw) | spawn_position: at, aboard: %{aboard | seen_from: position}}
          if Map.get(c, :leash_position), do: %{c | leash_position: at}, else: c
        end)
      end)
    else
      %{state | platforms: Map.delete(state.platforms, guid)}
    end
  end

  # A rider who stands still sends nothing, so the zone moves its record of them.
  defp carry_riders(%{rail_riders: riders} = state, now) when map_size(riders) > 0 do
    Enum.reduce(riders, state, fn {player, {unit_id, relative}}, state ->
      with %{halted: nil} = platform <- get(state, unit_id),
           %{position: {_, _, _}} = entity <- state.entities[player],
           true <- within?(relative, {0.0, 0.0, 0.0}, @deck_m) do
        at = to_world(platform, now, relative)

        %{
          state
          | entities: Map.put(state.entities, player, %{entity | position: at}),
            spatial_grid: SpatialGrid.update(state.spatial_grid, player, at)
        }
      else
        # (stopped: they stand where they are; the player or the platform gone: a ride no more)
        %{halted: at} when is_integer(at) -> state
        # (not aboard yet, or no longer: their next place says)
        false -> state
        _ -> Map.put(state, :rail_riders, Map.delete(riders(state), player))
      end
    end)
  end

  defp carry_riders(state, _now), do: state

  # Their connections keep a place of their own (their view, the zone they are in, what is saved): it follows the ride.
  defp tell_riders(%{rail_riders: riders} = state, now) when map_size(riders) > 0 do
    if now - Map.get(state, :riders_told, now - @told_ms) >= @told_ms do
      for {player, {unit_id, _}} <- riders,
          %{connection: connection} when is_pid(connection) <- [Map.get(state, :player_info, %{})[player]],
          %{position: {_, _, _} = at} <- [state.entities[player]],
          do: send(connection, {:ridden, unit_id, at})

      Map.put(state, :riders_told, now)
    else
      state
    end
  end

  defp tell_riders(state, _now), do: state

  defp place(creature, position, yaw),
    do: %{creature | entity: %{creature.entity | position: position, rotation: {yaw, 0.0, 0.0}}}

  # The loops whose viewers are due the next places.
  defp renew(state, now) do
    due =
      for {guid, %{renew_at: at} = platform} <- state.platforms, now >= at, do: {guid, platform}

    renewed =
      for {guid, platform} <- due, into: %{} do
        broadcast(guid, key_commands(platform, now))
        {guid, %{platform | renew_at: now + @renew_ms}}
      end

    %{state | platforms: Map.merge(state.platforms, renewed)}
  end

  defp place(creature, position),
    do: %{creature | entity: %{creature.entity | position: position}}

  defp yaw(%{entity: %{rotation: {yaw, _, _}}}), do: yaw / 1
  defp yaw(_), do: 0.0
end
