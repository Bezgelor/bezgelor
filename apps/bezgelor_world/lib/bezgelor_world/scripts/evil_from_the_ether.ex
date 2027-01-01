defmodule BezgelorWorld.Scripts.EvilFromTheEther do
  @moduledoc """
  Evil from the Ether (world 3404, an expedition): NexusForever
  `EvilFromTheEtherMapScript`, an `EventBaseContentMapScript` whose OnLoad
  creates public event 781, with the rest of its gameplay as designed in
  `docs/research/2026-10-11-matching.md`.

  Runs once per instance of the expedition (instanced maps, F4): each match's
  instance has its own event. The event (`public_event_definitions.json`,
  entry 781) takes every player of the instance as a member, runs its 24
  objectives in order and begins the capture's phases as it goes
  (`Scripts.EvilFromTheEther.Event` spawns each phase's creatures). When it
  finishes, the group finder is told (`{:match, :finish, result}`): members get
  MatchFinished, the instance closes after the match's close timer.

  The "don't get hit" medal (objective 4942) is lost when a player is hit by one of
  the exploding portals (Etheric Burst, 81986, and its veteran 82773) once the Shade's
  bridge phase has begun: Katja Zarkhov's, and those of the escape after her (`Event`).
  A player who dies after the bridge has begun loses it too: a death is a hit by
  something, and the portal is not the only damage on the bridge.

  ## The portals

  The hall's portal (71132) and the bridge's three large portals (71221) are destroyed
  by killing the Tethered Organisms round them (retail footage: "Kill the Tethered
  Organisms to destroy the portal", the bridge's bar counts portals: 33%, 66%, done).
  The organisms (71133, veteran 71135) are spawns of the instance document; each is
  linked to the nearest portal when it comes into the zone and holds a beam to it
  (Spell4 81640, "Etheric Beam - Being to Portal"). When the last organism of a portal
  is gone, killed or taken out of the zone any other way, the portal dies, and its death
  counts for the step (4921, 4923): a portal cannot stay standing for good with nothing
  left to kill. No player is on the portal's threat list, so a kill credit of the event's
  definition would never come; the script counts it. The portal itself cannot be targeted (designed).

  ## The way back to the group

  No walk leads from Captain Weir's ship to the parts of the Shade the group was taken to
  (the Medical Bay, the upper deck): the event moves the group there once. A player who is on
  the ship later (one who joins late, or `/c stuck`) is taken after it, to the last place the group has
  reached (`routes.holocrypts` of the instance data): two seconds after they enter the map there,
  or as soon as they step into the ship's airlock, as the group did. Not once the group is back on the ship.
  Those who die wake at the nearest of the same places (`BezgelorWorld.HoloCrypt`).
  """
  use BezgelorWorld.Script, map: 3404

  alias BezgelorWorld.Script.Context

  @public_event 781
  @dont_get_hit 4942
  # Etheric Burst (Spell4 81986) and its veteran version (82773): the portal's burst, cast by the portal on itself.
  @etheric_burst [81_986, 82_773]
  @organisms [71_133, 71_135]
  @portals [71_132, 71_221]
  # Katja as she hangs in the air on the bridge, and the large portal she is tied to, until she comes down to fight.
  @floating_katja 71_832
  @katjas_portal 71_134
  # The portals' steps: the hall's one portal, the bridge's three.
  @hall_step 4921
  @bridge_step 4923
  # Etheric Beam - Being to Portal: the tether between an organism and its portal (a channel of one second).
  @beam 81_640
  # The way back to the group (designed): the ship's start and airlock, and the objective that takes the group back there.
  @ship {-438.36, -845.09, 118.85}
  @ship_radius 100.0
  @airlock {-397.61, -842.03, 119.84}
  @airlock_radius 8.6
  @returned 4927
  # The event itself moves the group as a place is reached; only after that are stragglers looked for, each at most once in @again_ms.
  @settle_ms 10_000
  @again_ms 15_000
  @arrive_ms 2_000
  @look_ms 1_000

  @doc "The expedition's public event."
  def public_event, do: @public_event

  @impl true
  def on_load(ctx) do
    instance = BezgelorWorld.Script.Context.instance(ctx)

    {[{:public_event, :start, @public_event}, {:log, :info, "Evil from the Ether started (#{inspect(instance && instance.owner)})"}],
     %{bridge: false, links: %{}}}
  end

  # A Tethered Organism comes into the zone: it is tied to the nearest portal and holds a beam to it. A portal
  # comes into the zone: it cannot be targeted.
  @impl true
  def on_add_to_map(%{type: :creature, creature_id: id, guid: guid, position: position}, ctx) when id in @organisms do
    case nearest_portal(ctx, position) do
      nil ->
        :ok

      portal ->
        links = Map.put(links(ctx), guid, portal.guid)
        {[{:cast, guid, @beam, portal.guid, [repeat_ms: 1_000]}], Map.put(state(ctx) || %{}, :links, links)}
    end
  end

  # The floating Katja holds the same beam to the large portal behind her.
  def on_add_to_map(%{type: :creature, creature_id: @floating_katja, guid: guid}, ctx) do
    case Context.creatures(ctx, @katjas_portal) do
      [portal | _] -> [{:cast, guid, @beam, portal.guid, [repeat_ms: 1_000]}]
      [] -> :ok
    end
  end

  def on_add_to_map(%{type: :creature, creature_id: id, guid: guid}, _ctx) when id in @portals,
    do: [{:set_flags, guid, %{untargetable: true}}]

  # A player enters once the group has left the ship: they are taken after it, when their client is in the world.
  def on_add_to_map(%{type: :player, guid: guid}, ctx) do
    if place(ctx), do: [{:timer, {:follow, guid}, @arrive_ms}], else: :ok
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  # The group has reached a place of the Shade, or is on its way back to the ship.
  @impl true
  def on_public_event_objective(@public_event, @returned, :succeeded, _count, ctx),
    do: {[], (state(ctx) || %{}) |> Map.delete(:place) |> Map.put(:returned, true)}

  def on_public_event_objective(@public_event, objective, :succeeded, _count, _ctx) do
    if reached(objective), do: [{:timer, {:reached, objective}, @settle_ms}], else: :ok
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_timer({:reached, objective}, _data, ctx) do
    state = state(ctx) || %{}

    cond do
      state[:returned] -> :ok
      state[:place] -> {[], Map.put(state, :place, reached(objective))}
      true -> {[{:timer, :airlock, @look_ms}], Map.put(state, :place, reached(objective))}
    end
  end

  def on_timer({:follow, guid}, _data, ctx) do
    case Context.player(ctx, guid) do
      %{} = player -> follow(Enum.filter([player], &near?(&1, @ship, @ship_radius)), ctx)
      nil -> :ok
    end
  end

  def on_timer(:airlock, _data, ctx) do
    if place(ctx) do
      {actions, state} = follow(Enum.filter(Context.players(ctx), &near?(&1, @airlock, @airlock_radius)), ctx)
      {[{:timer, :airlock, @look_ms} | actions], state}
    else
      :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # These players are taken to the place the group has reached.
  defp follow(players, ctx) do
    state = state(ctx) || %{}
    now = Context.now(ctx)
    followed = Map.reject(state[:followed] || %{}, fn {_guid, at} -> now - at >= @again_ms end)

    case state[:place] do
      %{position: position, yaw: yaw} ->
        guids = for %{guid: guid, alive?: true} <- players, not is_map_key(followed, guid), do: guid
        to = %{world_id: 3404, position: position, rotation: {yaw, 0.0, 0.0}}
        {for(guid <- guids, do: {:teleport, guid, to}), Map.put(state, :followed, Map.merge(followed, Map.new(guids, &{&1, now})))}

      _ ->
        {[], state}
    end
  end

  defp near?(%{position: at}, place, radius), do: Context.distance(at, place) <= radius
  defp place(ctx), do: (state(ctx) || %{})[:place]

  # The place an objective reaches (`routes.holocrypts` of the instance data, `after`), or nil.
  defp reached(objective) do
    stations = get_in(BezgelorData.Instances.for_world(3404) || %{}, ["routes", "holocrypts", "stations"]) || []

    Enum.find_value(stations, fn
      %{"after" => ^objective, "position" => [x, y, z]} = s -> %{position: {x / 1, y / 1, z / 1}, yaw: (s["yaw"] || 0) / 1}
      _ -> nil
    end)
  end

  # An organism that leaves the zone without being killed (despawned) counts as gone: its portal must not stay up.
  @impl true
  def on_remove_from_map(%{type: :creature, creature_id: id, guid: guid}, ctx) when id in @organisms,
    do: organism_gone(guid, ctx)

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_signal(:bridge, _data, ctx), do: {[], Map.put(state(ctx) || %{}, :bridge, true)}
  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@public_event, result, _ctx),
    do: [{:match, :finish, if(result == :success, do: :success, else: :failure)}]

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :creature, creature_id: id, guid: guid}, _killer, ctx) when id in @organisms,
    do: organism_gone(guid, ctx)

  # (Katja's Etheric Burst opens the same small portal later: only the hall's, before the bridge has begun, counts)
  def on_unit_death(%{type: :creature, creature_id: 71_132}, _killer, ctx),
    do: if((state(ctx) || %{})[:bridge], do: :ok, else: [{:public_event, :advance, @public_event, @hall_step, 1}])

  def on_unit_death(%{type: :creature, creature_id: 71_221}, _killer, _ctx),
    do: [{:public_event, :advance, @public_event, @bridge_step, 1}]

  def on_unit_death(%{type: :player}, _killer, ctx) do
    if (state(ctx) || %{})[:bridge], do: [{:public_event, :fail, @public_event, @dont_get_hit}], else: :ok
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_creature_spell(_caster, spell4_id, hit, ctx) when spell4_id in @etheric_burst do
    hit_a_player? = Enum.any?(hit, &(Context.player(ctx, &1) != nil))

    if hit_a_player? and (state(ctx) || %{})[:bridge],
      do: [{:public_event, :fail, @public_event, @dont_get_hit}],
      else: :ok
  end

  def on_creature_spell(_caster, _spell4_id, _hit, _ctx), do: :ok

  defp links(ctx), do: (state(ctx) || %{})[:links] || %{}

  # The nearest standing portal to a position (the organisms are placed round their portal).
  defp nearest_portal(ctx, position) do
    @portals
    |> Enum.flat_map(&Context.creatures(ctx, &1))
    |> Enum.min_by(&Context.distance(&1.position, position), fn -> nil end)
  end

  # One organism is gone (killed or removed): when it was the last of its portal's, the portal dies.
  defp organism_gone(guid, ctx) do
    case Map.pop(links(ctx), guid) do
      {nil, _links} ->
        :ok

      {portal, links} ->
        state = Map.put(state(ctx) || %{}, :links, links)
        standing? = Enum.any?(links, fn {organism, p} -> p == portal and alive?(ctx, organism) end)
        if standing?, do: {[], state}, else: {[{:kill, portal}], state}
    end
  end

  defp alive?(ctx, guid) do
    case Context.creature(ctx, guid) do
      %{alive?: alive?} -> alive?
      nil -> false
    end
  end
end

defmodule BezgelorWorld.Scripts.EvilFromTheEther.Event do
  @moduledoc """
  Evil from the Ether's public event 781: brings each phase's creatures in
  (`BezgelorWorld.Scripts.Expedition.phase_actions/2`) and does what the
  retail teleporters did: phase 16 takes the group up to the Shade's upper
  deck (WorldLocation2 50343), phase 18 (the bridge) arms the map script's
  "don't get hit" medal, phase 23 drops the drive schematics where Katja fell,
  phase 25 returns the group to Captain Weir's ship (the expedition's start,
  WorldLocation2 50210) for the final talk. Phase 22 takes the Katja who hangs
  over the bridge away as she comes down to fight. In phase 24 (the escape to the
  teleporter) an exploding portal opens under one of the players every few seconds,
  until phase 25. Phase 2 (the group has gathered at
  the Skyrunner's airlock) takes it into the Shade's Medical Bay
  (WorldLocation2 50688), where the Medbay Door objective is: no walk leads
  there from the airlock (designed, issue 1575).
  """
  use BezgelorWorld.Script, public_event: 781

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Expedition

  @world 3404
  # Inside the Medical Bay's north-west door, facing into the room (designed: docs/design/designed-values.md).
  # The way on from the airlock reaches the Shade at its Crew Quarters, behind doors of later phases (issue 1575).
  @medical_bay 50688
  @upper_deck 50343
  @start 50210
  @katja 71037
  @floating_katja 71832
  @schematics 71821

  # The escape: the portals of Katja's fight go on opening (the small portal 71132, its faction and its time as in her
  # encounter). How often is designed.
  @escape 24
  @portal 71132
  @portal_faction 218
  @portal_ms 3_300
  @burst %{normal: 81_986, veteran: 82_773}
  @burst_every_ms 3_000
  # The bridge and the hall, from Katja's place to the teleporter.
  @escape_way {-53.4, -842.0, 275.0}
  @escape_range 150.0

  @impl true
  def on_public_event_phase(phase, ctx) do
    spawns = Expedition.phase_actions(@world, phase, Expedition.difficulty(ctx))
    {spawns ++ special(phase), %{escape: phase == @escape}}
  end

  @impl true
  def on_timer(:burst, _data, ctx) do
    if (state(ctx) || %{})[:escape], do: burst(ctx) ++ [{:timer, :burst, @burst_every_ms}], else: :ok
  end

  def on_timer({:burst_over, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer(_name, _data, _ctx), do: :ok

  # A portal where one of the players stands: who stays there is hit when its cast ends.
  defp burst(ctx) do
    case Context.players_in_range(ctx, @escape_way, @escape_range) do
      [] ->
        []

      players ->
        %{position: position} = Enum.random(players)
        tag = {:burst, System.unique_integer([:positive])}
        level = Expedition.creature_level(@world, ctx)

        [
          {:spawn, @portal, position, [tag: tag, count: 1, level: level, faction: @portal_faction]},
          # It explodes; it does not fight.
          {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
          {:auto_attack, {:spawned, tag}, false},
          {:cast, {:spawned, tag}, @burst[Expedition.difficulty(ctx)], {:spawned, tag}},
          {:timer, {:burst_over, tag}, @portal_ms}
        ]
    end
  end

  defp special(2), do: [{:teleport, :players, {:world_location, @medical_bay}}]
  defp special(16), do: [{:teleport, :players, {:world_location, @upper_deck}}]
  defp special(18), do: [{:signal, :map, :bridge, nil}]

  defp special(22), do: [{:despawn, {:creature_id, @floating_katja}}]

  defp special(23) do
    case Expedition.position_of(@world, 22, @katja) do
      nil -> []
      position -> [{:spawn, @schematics, position, %{tag: :schematics}}]
    end
  end

  defp special(@escape), do: [{:timer, :burst, @burst_every_ms}]
  defp special(25), do: [{:despawn, {:creature_id, @portal}}, {:teleport, :players, {:world_location, @start}}]
  defp special(_), do: []
end
