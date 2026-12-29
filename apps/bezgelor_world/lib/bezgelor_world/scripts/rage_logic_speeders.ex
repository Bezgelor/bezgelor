defmodule BezgelorWorld.Scripts.RageLogicSpeeders do
  @moduledoc """
  Rage Logic's speeders (world 1627): the ride from the Positron (public event 213) to the asteroid and the fight on it (214).

    * A player who boards one of the six parked speeders rides it (`Zone.Mounts`, whose `vehicle_bar/1` gives each kind its
      weapons); the parked one leaves that player's view until they get off again.
    * The four doors between the bridge and the speeders are shut until a player comes within 15 m, then stay open.
    * The first choice (objective 781) opens the hatch in the hull before the speeders. Event 213 goes on until a player nears it,
      riding or on foot: the screens go black before anyone is outside, 213 ends quietly (no medals: the mission's are 214's), 214 begins and the whole group is on the
      asteroid. There each player sees the arrival (`BezgelorWorld.Cinematic.RageLogicArrival`) once, and is then on the kind of
      speeder they chose (the Rocket Launcher Speeder without a choice).
    * On the asteroid three speeders are parked where the group lands, for a player who lost theirs.
    * A blue ring marks the factory's entrance while it is the objective (786). Once the group is in it the speeders are gone, with
      the client's own line about it (StoryPanel 2102), and none gets into the factory: whoever rides on to its door, or comes back
      with another speeder, loses it too.
    * The factory's door is shut until 786 succeeds, then stays open.
    * When 781 succeeds with nobody aboard (a GM's advance) the group goes down at once.

  Reference: a player's account of the retail mission (choose a vehicle, drive through the lower hatch, black, a cinematic, on the
  asteroid with the vehicle, each vehicle with abilities of its own) and the Jabbithole sightings (driven speeders on the way to
  the hatch at x 1191 to 1205; all three kinds at the landing place). What the first one at
  the hatch does for the others and the spare speeders' use are designed. The ring, the speeders' end in it and the line are seen in a
  retail video: https://www.youtube.com/watch?v=FTnnJb4gIVo&t=366s.
  """
  use BezgelorWorld.Script, map: 1627

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Cinematic.RageLogicArrival
  alias BezgelorWorld.Script.Context

  @lobby 213
  @assault 214
  @choose 781
  @factory 786

  @speeders [32_249, 43_809, 43_810]
  @default_speeder 32_249
  @landing 24_756

  @door 22_494
  # The hatch in the hull before the row of speeders, and the bay's floor: the bridge is above it.
  @hatch {1151.6, 6.5, -1788.7}
  # The screen takes a second to go black. A speeder is some 20 m further by then, so it begins this far before the hatch (x 1151.6).
  @hatch_x 1176.0
  @hatch_width 25.0
  @hatch_ceiling 15.0

  # The doors inside the ship: the bridge's, the next one, and the two into the bay.
  @inner_doors [{1129.9, 22.5, -1788.8}, {1168.2, 22.5, -1788.7}, {1247.8, 12.1, -1836.9}, {1247.8, 12.1, -1740.1}]
  # A door takes over a second to swing up, and lets a player through at once. In a retail video the first one begins to open some
  # 20 m before the runner and the second some 10 m, and both are up when they get there:
  # https://www.youtube.com/watch?v=FuS35KQq2RQ&t=67s
  @door_reach 15.0

  # The factory's entrance: WorldLocation2 36417 with the ring of Creature2 58819 ("Gather Marker - PE214 - Cave"), whose model has
  # this radius (the objective's too: `radii` of the event's definition), and the door behind it.
  @entrance 36_417
  @ring 58_819
  @ring_radius 21.5
  @factory_door {207.1, -756.1, -114.6}
  @door_radius 8.0
  # StoryPanel 2102: the line of a destroyed speeder.
  @bike_lost %ServerStoryPanelCustomShow{text_id: 410_256, panel_type: 1, duration_ms: 6_000, style: 0}

  @tick_ms 250
  # (on the ship: a speeder is quick)
  @ship_tick_ms 100
  @black_ms 1_100
  @mount_ms 1_000
  # A player whose client never reports the end of the arrival gets their speeder this long after it.
  @arrival_grace_ms 5_000

  @impl true
  def on_load(_ctx), do: {[{:timer, :look, @tick_ms}], %{stage: :ship, chosen: %{}, taken: %{}, opened: [], arrived: []}}

  # A speeder is boarded: the player rides one of that kind (`Zone.Instance`), their choice.
  @impl true
  def on_activate(%{guid: player}, %{guid: unit, creature_id: id}, _kind, ctx) when id in @speeders do
    s = Context.state(ctx)

    # (the one left behind for another is there again)
    back = for old <- List.wrap(s.taken[player]), old != unit, do: {:show_to, player, old}

    {back ++ [{:hide_from, player, unit}] ++ if(s.stage == :ship, do: open_door(ctx, @hatch), else: []),
     %{s | chosen: Map.put(s.chosen, player, id), taken: Map.put(s.taken, player, unit)}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_public_event_objective(@lobby, @choose, :succeeded, _count, _ctx), do: [{:timer, :nobody_aboard, @tick_ms}]

  def on_public_event_objective(@assault, @factory, :active, _count, _ctx),
    do: [{:spawn, @ring, entrance(), %{tag: :ring, entity_type: 10, faction: 219}}]

  def on_public_event_objective(@assault, @factory, :succeeded, _count, ctx),
    do: {[{:despawn, {:spawned, :ring}}] ++ open_door(ctx, @factory_door) ++ take_speeders(riders(ctx)), %{Context.state(ctx) | stage: :factory}}

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # The group comes down to the asteroid through a world change: each player who joins sees the arrival, the first time, and then
  # gets their speeder. (The end of the fade is the end of a cinematic too, so it comes before this one.)
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    s = Context.state(ctx)

    cond do
      s.stage != :asteroid ->
        :ok

      player in s.arrived ->
        [{:timer, {:aboard, player}, @mount_ms}]

      true ->
        {[
           {:fade_end, player},
           {:cinematic, player, RageLogicArrival},
           {:timer, {:aboard, player}, RageLogicArrival.duration_ms() + @arrival_grace_ms}
         ], %{s | arrived: [player | s.arrived]}}
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  # Seen to its end, or skipped.
  @impl true
  def on_cinematic_end(player, RageLogicArrival, _ctx), do: [{:timer, {:aboard, player}, 0}]
  def on_cinematic_end(_player, _cinematic, _ctx), do: :ok

  @impl true
  def on_timer(:look, _data, ctx) do
    s = Context.state(ctx)
    riders = riders(ctx)
    # Off the speeder: the parked one is there for them again.
    left = Map.drop(s.taken, Enum.map(riders, & &1.guid))
    shown = for {player, unit} <- left, Context.player(ctx, player), do: {:show_to, player, unit}
    doors = if s.stage == :ship, do: doors_reached(ctx, s.opened), else: []
    shown = shown ++ for(door <- doors, do: {:door, door, :open})
    s = %{s | taken: Map.drop(s.taken, Map.keys(left)), opened: doors ++ s.opened}

    lost = take_speeders(Enum.filter(riders, &into_factory?(&1.position, s.stage)))
    actions = shown ++ lost ++ [{:timer, :look, if(s.stage == :ship, do: @ship_tick_ms, else: @tick_ms)}]

    # (the hatch is open once a speeder is chosen)
    if s.stage == :ship and s.chosen != %{} and Enum.any?(Context.players(ctx), &at_hatch?(&1.position)),
      do: down(actions, s),
      else: {actions, s}
  end

  def on_timer(:nobody_aboard, _data, ctx) do
    s = Context.state(ctx)
    if s.stage == :ship and s.chosen == %{}, do: down([], s), else: :ok
  end

  def on_timer(:land, _data, ctx) do
    {[
       {:public_event, :stop, @lobby, :reset},
       {:public_event, :start, @assault},
       {:teleport, :players, {:world_location, @landing}}
     ], %{Context.state(ctx) | stage: :asteroid, taken: %{}}}
  end

  def on_timer({:aboard, player}, _data, ctx) do
    s = Context.state(ctx)

    if s.stage == :asteroid and Context.player(ctx, player) != nil and Context.mounted(ctx, player) == nil,
      do: [{:mount, player, Map.get(s.chosen, player, @default_speeder)}, {:fade_end, player}],
      else: [{:fade_end, player}]
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp down(actions, s), do: {actions ++ [{:fade, :players}, {:timer, :land, @black_ms}], %{s | stage: :black}}

  defp riders(ctx), do: for(%{guid: guid} = p <- Context.players(ctx), Context.mounted(ctx, guid) in @speeders, do: p)
  defp take_speeders(riders), do: Enum.flat_map(riders, &[{:dismount, &1.guid}, {:packet, &1.guid, @bike_lost}])

  # At the factory's door at any time, and in the ring once the way in is open.
  defp into_factory?(position, :factory), do: Context.distance(position, entrance()) < @ring_radius
  defp into_factory?(position, :asteroid), do: Context.distance(position, @factory_door) < @door_radius
  defp into_factory?(_position, _stage), do: false

  defp entrance do
    {:ok, at} = BezgelorData.get_world_location(@entrance)
    {at.position0, at.position1, at.position2}
  end

  defp open_door(ctx, at) do
    for door <- Context.creatures(ctx, @door), Context.distance(door.position, at) < 3.0, do: {:door, door.guid, :open}
  end

  # The inner doors still shut that a player stands before.
  defp doors_reached(ctx, opened) do
    players = Context.players(ctx)

    for at <- @inner_doors,
        Enum.any?(players, &(Context.distance(&1.position, at) < @door_reach)),
        door <- Context.creatures(ctx, @door),
        door.guid not in opened,
        Context.distance(door.position, at) < 1.0,
        do: door.guid
  end

  defp at_hatch?({x, y, z}),
    do: x < @hatch_x and y < @hatch_ceiling and abs(z - elem(@hatch, 2)) < @hatch_width
end
