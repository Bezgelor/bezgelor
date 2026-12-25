defmodule BezgelorWorld.LiveEvents.MallRunFlowTest do
  @moduledoc """
  The SuperMall's run in a real zone instance: arriving in the mall starts public event 679 with the
  greeter step, the greeting completes by gathering at the greeter's marker as the definition says,
  Phineas Rotostar's welcome (`BezgelorWorld.Cinematic.ProtostarHolidayIntro`) plays on arrival, and
  leaving through the Mall Exit Portal ends the run so that the next entry starts a fresh one. A
  player who leaves in the middle of the run leaves no stuck event behind.

  The map script is `BezgelorWorld.Scripts.ProtostarWinterfestMapScript`; each test states it in
  `start_zone/1` so the world's own spawns load (`BezgelorWorld.ScriptCase`).
  """
  use BezgelorWorld.ScriptCase, async: false

  setup do
    BezgelorWorld.SuperMallOpen.open()
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorData.Instances
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @event 679
  # The creatures of each station by its gather. A station the run does not finish is closed, and its
  # creatures do not stand. A literal, so the test does not depend on the code it checks (the
  # closed-stations test checks it against the definition).
  @station_creatures %{
    4609 => [68_341, 68_415, 68_491],
    4526 => [
      68_266,
      68_286,
      72_461,
      72_464,
      72_468,
      68_270,
      68_507,
      68_508,
      68_509,
      68_510,
      68_511,
      68_513
    ],
    4562 => [68_226, 70_760, 68_546],
    4574 => [68_238],
    4616 => [68_831, 68_863, 68_823, 68_922],
    4575 => [68_408, 68_311, 68_335, 68_338, 68_947],
    4573 => [68_946],
    4618 => [68_308],
    4615 => [68_214, 68_245, 68_150]
  }

  # The greeter step of the run, and the marker at which it gathers.
  @greeter 4388
  @greeter_marker 49_197
  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_301,
      scripts: [{:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil}],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  # The run while it is going: only the running events, not the last finished one.
  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  defp objective(zone, id) do
    case running(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  # The run the zone plays: its seed, the stations it drew and the sequence they make (the event
  # summary's `run`, `Zone.PublicEvents.list/1`).
  defp run_view(zone) do
    case running(zone) do
      nil -> nil
      e -> e[:run]
    end
  end

  # The first step the drawn run plays after the opening (the greeter): the first station's first step.
  defp drawn_first_step(%{sequence: [opening | [first | _]]}),
    do: hd(first ++ opening) && hd(first)

  # A station group's id: its first step (`PublicEvent.Run.station_id/2`).
  defp station_ids(stations),
    do: for(group <- stations, do: group |> List.flatten() |> List.first())

  defp lively_creatures(zone) do
    {:ok, pid} = {:ok, GenServer.whereis({:via, Registry, {BezgelorWorld.ZoneRegistry, zone}})}

    for {_guid, c} <- :sys.get_state(pid).zone_creatures.creatures, c.ai.state != :dead do
      c.entity.creature_id
    end
  end

  # Every cinematic packet the connection received within `ms`, in order.
  defp cinematic_packets(ms \\ 1_500) do
    for {op, payload} <- collect_packets(ms),
        op in [:server_cinematic_notify, :server_cinematic_complete],
        do: {op, payload}
  end

  test "every unit main's mall places, and every unit the run counts, stands in the zone" do
    zone = zone()
    ids = MapSet.new(lively_creatures(zone))
    definition = BezgelorWorld.PublicEvent.Definitions.get(@event)

    # Placed in the document, never standing while their station is closed.
    closed =
      for {gather, creatures} <- @station_creatures,
          gather not in definition.run.finished,
          creature <- creatures,
          do: creature

    placed =
      for spawn <- Instances.spawns(Instances.for_world(@mall), :normal),
          spawn.creature_id not in closed,
          do: spawn

    for spawn <- placed, do: assert(spawn.creature_id in ids, "creature #{spawn.creature_id}")

    relied =
      Enum.uniq(
        Enum.flat_map(definition.credit, fn {_o, c} -> c.kill ++ c.activate end) ++
          Enum.flat_map(definition.abilities, fn {_o, a} -> a.creatures end)
      )

    # The units a Main Event stage spawns are the event's own (objective_spawns): the zone places them
    # when their stage opens, not standing from the start, so they are not in the map yet.
    spawned =
      for {_objective, specs} <- Map.get(definition, :objective_spawns, %{}),
          %{creature_id: creature} <- specs,
          into: MapSet.new(),
          do: creature

    # (a closed station's creatures are not relied on: the station is not drawn)
    relied = relied -- closed

    # The Nest Slanks are let out of a destroyed nest (`Scripts.Winterfest.FerrisSlanks`), not standing from
    # the start; the nests that let them out are placed (the loop above).
    spawned = MapSet.put(spawned, BezgelorWorld.Scripts.Winterfest.FerrisSlanks.released())

    assert relied != []
    for id <- relied, do: assert(id in ids or id in spawned, "creature #{id}")
  end

  test "arriving starts the run at the greeter and plays Phineas' welcome on the way in" do
    zone = zone()
    # Nobody there yet: no event, and the greeter stands.
    assert running(zone) == nil

    conn = connection()
    enter(zone, conn, position: wl(47_085), character: [level: 20])

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000) ||
             flunk("the run did not start: #{inspect(running(zone))}")

    # The step needs one member in its area: the count is the players gathered there.
    assert eventually(
             fn -> match?(%{count: 0, required: 1}, objective(zone, @greeter)) end,
             3_000
           ) ||
             flunk("the greeter step is #{inspect(objective(zone, @greeter))}")

    # The welcome: a start Notify with its flags and 39 s, the closing Notify, and Complete.
    packets = cinematic_packets()

    assert [notify | _] = packets

    assert {:server_cinematic_notify, <<_flags::16, _cancel::16, duration::little-32, _::binary>>} =
             notify

    assert duration == BezgelorWorld.Cinematic.ProtostarHolidayIntro.duration_ms()
    assert {:server_cinematic_complete, _} = List.last(packets)
    assert Enum.count(packets, &match?({:server_cinematic_complete, _}, &1)) == 1

    assert script_errors(zone) == []
  end

  test "the greeting completes by gathering at the greeter's marker" do
    zone = zone()
    conn = connection()
    player = enter(zone, conn, position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    # Out of the area, the step stays open.
    move(zone, player, wl(49_320))
    _ = Instance.info(zone)
    assert %{status: :active, count: 0} = objective(zone, @greeter)

    # At the greeter's marker, the group is gathered and the next step opens.
    move(zone, player, wl(@greeter_marker))
    _ = Instance.info(zone)

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @greeter)) end, 5_000) ||
             flunk("the greeting did not complete: #{inspect(objective(zone, @greeter))}")

    # The drawn run's first station opens: its first step is the step after the greeter.
    first = run_view(zone) |> drawn_first_step()

    assert eventually(fn -> match?(%{status: :active}, objective(zone, first)) end, 5_000) ||
             flunk("the first station did not open: #{inspect(running(zone))}")

    assert script_errors(zone) == []
  end

  test "the zone plays a drawn run: the finished stations, in the drawn order, then the Main Event" do
    definition = BezgelorWorld.PublicEvent.Definitions.get(@event)
    run = definition.run

    zone = zone()
    conn = connection()
    _player = enter(zone, conn, position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    drawn = run_view(zone)
    assert drawn, "the running event reports no run: #{inspect(running(zone))}"

    # The finished stations (as many as are finished, up to the draw), none of them twice, each one of
    # the pool's own stations (a station is a list of steps, and a step is the objectives it opens
    # together: AutoMania's display count 4568 goes with the Chua display 5102).
    assert length(drawn.stations) == min(run.draw, length(run.finished))
    assert station_ids(drawn.stations) -- run.finished == []

    if length(run.finished) <= run.draw,
      do: assert(Enum.sort(station_ids(drawn.stations)) == Enum.sort(run.finished))

    assert station_ids(drawn.stations) == Enum.uniq(station_ids(drawn.stations))

    pool = BezgelorWorld.PublicEvent.Run.pool(definition)

    for group <- drawn.stations,
        do: assert(group in pool, "station #{inspect(group)} is not in the pool")

    # (a station that is not finished is not in the pool a run draws from)
    unfinished_steps =
      for g <- run.stations, hd(List.flatten(g)) not in run.finished, s <- List.flatten(g), do: s

    # (once every station of the pool is finished there is none to look for)
    assert unfinished_steps != [] or
             Enum.sort(station_ids(run.stations)) == Enum.sort(run.finished)

    assert Enum.all?(unfinished_steps, &(&1 not in List.flatten(drawn.sequence)))

    # The sequence the zone plays is the opening, the drawn stations' steps in drawn order (a step a
    # list of the objectives it opens together), then the Main Event.
    opening = Enum.map(run.opening, &List.flatten/1)
    main_event = Enum.map(run.main_event, &List.flatten/1)

    steps = Enum.flat_map(drawn.stations, & &1)

    assert drawn.sequence == opening ++ steps ++ main_event

    # The step after the greeter is the first drawn station's first step, not the file's 4574.
    assert hd(hd(steps)) == hd(tl(List.flatten(drawn.sequence)))
  end

  test "a second entry draws its own run, not the one before it" do
    zone = zone()
    conn = connection()
    player = enter(zone, conn, position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    first = run_view(zone)
    assert first

    # Out, and in again: the run the zone starts is a fresh draw (`Run.draw_again/3`).
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
    _ = Instance.info(zone)
    assert eventually(fn -> running(zone) == nil end, 5_000)

    _player = enter(zone, connection(), position: wl(47_085), character: [level: 20])
    assert eventually(fn -> run_view(zone) != nil end, 5_000)

    second = run_view(zone)
    assert second.seed != first.seed, "the second run reused the first run's seed"
    # (with one finished station the drawn order can come out the same: the draw is the seed's)
  end

  test "leaving through the Mall Exit Portal ends the run, and a second entry starts a fresh one" do
    zone = zone()
    conn = connection()
    player = enter(zone, conn, position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    move(zone, player, wl(@greeter_marker))
    _ = Instance.info(zone)
    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @greeter)) end, 5_000)
    assert %{status: :active} = running(zone)

    # The Mall Exit Portal is the way out: using it asks the connection to go through it, and the
    # connection teleports the player out (`BezgelorWorld.Instances.exit_instance/2`), which takes
    # the player out of the zone. The test stands in for that last step.
    assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(68_926)

    exit_unit =
      Enum.find(
        Instance.creatures_in_range(zone, {0.0, 0.0, 0.0}, 100_000.0, true),
        &(&1.entity.creature_id == 68_926)
      )

    exit_position = exit_unit.entity.position
    move(zone, player, exit_position)
    collect_packets(200)
    Instance.activate_unit(zone, player, exit_unit.entity.guid, :cast, 7)
    assert_receive {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _}, 3_000
    Instance.client_side_interaction(zone, player, cast_id, 3)
    Instance.client_side_interaction(zone, player, cast_id, 1)
    assert_receive {:connection_message, {:use_portal, unit}}, 3_000
    assert unit == exit_unit.entity.guid

    # Out: the zone sees the player leave, and the run ends with them.
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
    _ = Instance.info(zone)

    assert eventually(fn -> running(zone) == nil end, 5_000) ||
             flunk("the run outlived its players: #{inspect(running(zone))}")

    # A new arrival starts it again at the greeter, with nothing carried over.
    conn = connection()
    enter(zone, conn, position: wl(47_085), character: [level: 20])

    assert eventually(
             fn -> match?(%{status: :active, count: 0}, objective(zone, @greeter)) end,
             5_000
           ) ||
             flunk("the second run did not start: #{inspect(running(zone))}")

    assert %{status: :inactive} = objective(zone, run_view(zone) |> drawn_first_step())
    assert script_errors(zone) == []
  end

  test "a player who leaves in the middle of the run leaves no stuck event behind" do
    zone = zone()
    conn = connection()
    player = enter(zone, conn, position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    # Away before the greeting, and gone.
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
    _ = Instance.info(zone)

    assert eventually(fn -> running(zone) == nil end, 5_000) ||
             flunk("the run outlived the player who left: #{inspect(running(zone))}")

    # The next shopper gets a whole run, from its first step.
    conn = connection()
    enter(zone, conn, position: wl(47_085), character: [level: 20])

    assert eventually(
             fn -> match?(%{status: :active, count: 0}, objective(zone, @greeter)) end,
             5_000
           ) ||
             flunk("the run after the leaver did not start: #{inspect(running(zone))}")

    assert script_errors(zone) == []
  end

  test "a group that dies keeps its run, and leaving afterwards still starts a clean one" do
    zone = zone()
    conn = connection()
    player = enter(zone, conn, position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    # The shopper dies where it stands: the run goes on, the greeter step still open.
    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    _ = Instance.info(zone)
    assert %{status: :active} = objective(zone, @greeter)

    # Waking at the holo-crypt does not restart the run either (the same shopper is still in it).
    assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
    _ = Instance.info(zone)
    assert %{status: :active} = objective(zone, @greeter)

    # Leaving from there ends it, and the next arrival starts over.
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
    _ = Instance.info(zone)

    assert eventually(fn -> running(zone) == nil end, 5_000) ||
             flunk("the run outlived the dead shopper: #{inspect(running(zone))}")

    conn = connection()
    enter(zone, conn, position: wl(47_085), character: [level: 20])

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000) ||
             flunk("the run after the death did not start: #{inspect(running(zone))}")

    assert script_errors(zone) == []
  end

  # The Holo-Crypt wake is a world change into the same instance (`Zone.DeathHooks`): the zone sees the shopper
  # leave (`Instance.transfer_out/3`, the same instance) and come in again.
  test "a shopper alone in the mall who wakes at the Holo-Crypt still has the run" do
    zone = zone()
    id = 910_000 + System.unique_integer([:positive])
    player = enter(zone, connection(), id: id, position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    move(zone, player, wl(@greeter_marker))
    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @greeter)) end, 5_000)
    before = for o <- running(zone).objective_states, do: {o.id, o.status}

    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player, true)
    # The client loads for a moment: nobody is in the mall.
    Process.sleep(1_000)
    assert running(zone), "the run ended while its only shopper was loading"

    woken = change_unit_id(id)

    assert ^woken =
             enter(zone, connection(), id: id, position: wl(47_085), character: [level: 20])

    _ = Instance.info(zone)
    # (the zone takes a player into the event on its next tick)
    assert eventually(fn -> running(zone).members == 1 end, 5_000)
    assert before == for(o <- running(zone).objective_states, do: {o.id, o.status})
    assert script_errors(zone) == []
  end

  # The wake gives the shopper their other unit id (`BezgelorCore.EntityId.next_player/1`): the zone knows
  # them again, and once they leave for good the run ends as for anybody.
  test "a shopper who woke at the Holo-Crypt and then leaves ends the run" do
    id = 910_000 + System.unique_integer([:positive])
    zone = zone()
    player = enter(zone, connection(), id: id, position: wl(47_085), character: [level: 20])
    move(zone, player, wl(@greeter_marker))
    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @greeter)) end, 5_000)
    before = for o <- running(zone).objective_states, do: {o.id, o.status}

    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player, true)
    woken = change_unit_id(id)

    assert ^woken =
             enter(zone, connection(), id: id, position: wl(47_085), character: [level: 20])

    assert eventually(fn -> running(zone).members == 1 end, 5_000)
    assert before == for(o <- running(zone).objective_states, do: {o.id, o.status})

    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, woken)

    assert eventually(fn -> running(zone) == nil end, 5_000),
           "the run waits for a shopper who has left"

    assert script_errors(zone) == []
  end

  # A crash or a lost connection is no leaving: the instance, and the run in it, waits for a relog
  # (`Instances.Rules.empty_unload_ms/0`, as every instance does).
  test "a shopper alone in the mall who loses the connection finds the run again" do
    zone = zone()
    conn = connection()
    player = enter(zone, conn, position: wl(47_085), character: [level: 20])
    move(zone, player, wl(@greeter_marker))
    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @greeter)) end, 5_000)
    before = for o <- running(zone).objective_states, do: {o.id, o.status}

    Process.unlink(conn)
    Process.exit(conn, :kill)
    assert eventually(fn -> running(zone) == nil or running(zone).members == 0 end, 5_000)
    assert running(zone), "the run ended when its only shopper lost the connection"

    assert ^player = enter(zone, connection(), position: wl(47_085), character: [level: 20])
    _ = Instance.info(zone)
    # (the zone takes a player into the event on its next tick)
    assert eventually(fn -> running(zone).members == 1 end, 5_000)
    assert before == for(o <- running(zone).objective_states, do: {o.id, o.status})

    # Back inside, a real leaving ends the run as before.
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)

    assert eventually(fn -> running(zone) == nil end, 5_000),
           "the run outlived its shopper: #{inspect(running(zone))}"

    assert script_errors(zone) == []
  end

  test "a shopper who leaves does not end the run of one who is loading" do
    zone = zone()
    a = enter(zone, connection(), id: 7_101, position: wl(47_085), character: [level: 20])
    b = enter(zone, connection(), id: 7_102, position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, a, true)
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, b)
    _ = Instance.info(zone)
    assert running(zone), "the leaver took the run of the shopper who was loading"

    woken = change_unit_id(7_101)

    assert ^woken =
             enter(zone, connection(), id: 7_101, position: wl(47_085), character: [level: 20])

    _ = Instance.info(zone)
    # (the zone takes a player into the event on its next tick)
    assert eventually(fn -> running(zone).members == 1 end, 5_000)
    assert script_errors(zone) == []
  end
end
