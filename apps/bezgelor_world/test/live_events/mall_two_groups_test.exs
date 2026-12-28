defmodule BezgelorWorld.LiveEvents.MallTwoGroupsTest do
  @moduledoc """
  Two groups in the SuperMall at once (world 3094, public event 679), over real TCP sessions with the client's own
  messages for the way in and out: four players click Thayd's teleporter at the same time, each group gets its own
  copy of the mall, and both play their run to the end, turn by turn.

  After every step of one group the other group's copy is compared with what it was before the step
  (`alone/3`): its objectives with their counts (the clocks, which run by themselves, left out), its members, its
  players and the units its stations need. In the
  middle one player of the first group leaves through the exit portal, and one of the second loses the connection
  and logs in again. The first group wins its bonuses and gets gold, the second lets its clocks run out and gets
  bronze; each player's ColdCash, OmniBits and bag are read from the database.

  The steps are moved on by a game master's `/c event advance`, except the first group's plushies (taken by
  touching them) and both Main Events (the units are killed). What the stations ask of a player is their own tests'.
  """
  use ExUnit.Case, async: false

  import BezgelorDb.DataCase, only: [ensure_realm: 0]
  import BezgelorWorld.ScriptCase, only: [activity: 2, damage: 4, eventually: 2]
  import BezgelorWorld.ShiphandHelpers, only: [move: 3]
  import BezgelorWorld.TestHelpers, only: [wait_until: 1, wait_until: 2]

  alias BezgelorCore.EntityId
  alias BezgelorDb.{AccountCurrencies, Accounts, Characters, Inventory}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, LiveEvents, ProcessLookup, TestClient, WorldManager}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.PublicEvent.Commands
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database
  @moduletag timeout: 600_000

  @mall 3094
  @event 679
  @thayd 51
  @city {@thayd, 1}
  # WorldLocation2 49203 on the city's ground, where the Thayd teleporter stands.
  @pad {3717.8, -839.7, -1650.9}
  @teleporter 68_654
  @exit_portal 68_926
  # InteractionType.InstancePortal, what the client sends for a click on either.
  @portal_click 0x24

  @cold_cash 9
  @omnibits 6

  @greeter 4388
  @plushies 4485
  @plushie 68_341
  @showroom_gather 4578
  @turret 72_396
  @bots [68_469, 68_472]
  @probe 68_468
  # The greeter's place, far from the Bargain Basement (a step over 20 m is a relocation).
  @far_from_the_store {560.9, -908.1, 119.0}

  # Each station's steps, in order.
  @steps %{
    4609 => [4609, 4485],
    4567 => [4567, 4566],
    4603 => [4603, 4601],
    4537 => [4537, 4502, 4503, 4504, 4505]
  }
  # The bonus goals that open beside a station's last step: the clocks, and what is there to win by hand.
  @clocks [4608, 4602, 4559, 4488, 4489]
  @bonuses [4572, 4488, 4489]
  # Units the stations need: plushies, bobbleheads, slanks, nests, doors, presents, gifts, turrets, bots, probe.
  @units Enum.concat([
           [68_341, 68_415, 68_121, 68_123, 72_562, 68_124, 68_140],
           [68_141, 68_250, 68_329, 68_331, 68_333, 68_190, 68_373],
           [68_374, 68_375, 68_832, 68_833, 68_834, 72_396, 68_469],
           [68_472, 68_468]
         ])

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :mall_two_groups_listener
      )

    on_exit(fn -> TcpListener.stop(:mall_two_groups_listener) end)
    {:ok, port: TcpListener.get_port(:mall_two_groups_listener)}
  end

  # The database connection as `BezgelorDb.DataCase` gives it, but for as long as the test takes: loading Thayd
  # and playing two runs can pass the two minutes a connection may be held otherwise.
  setup do
    owner = Sandbox.start_owner!(BezgelorDb.Repo, shared: true, ownership_timeout: :infinity)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
  end

  setup do
    before = LiveEvents.overrides()
    :ok = LiveEvents.override("supermall", :on)
    store = Application.fetch_env(:bezgelor_world, :quest_store)
    # The pay is written where a live server writes it.
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :live_event_overrides, before)

      for {world, id} <- Enum.map(Instances.list(), & &1.key) ++ [@city] do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end

      case store do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    # Thayd's world is the whole continent: let its zone load before anyone enters it.
    {:ok, pid} = InstanceSupervisor.start_instance(@thayd, 1, %{id: @thayd, name: "Alizar"})
    :sys.get_state(pid, 120_000)
    :ok
  end

  test "two groups play their own run each; steps, medals, pay and leaving of one don't touch the other",
       ctx do
    # A new station of the draw needs its steps here.
    assert Enum.sort(Map.keys(@steps)) == Enum.sort(Stations.finished(Stations.definition()))

    {a1, a2} = group_up(log_in(ctx.port, "Goldone"), log_in(ctx.port, "Goldtwo"))
    {b1, b2} = group_up(log_in(ctx.port, "Bronzeone"), log_in(ctx.port, "Bronzetwo"))

    # All four click before any has loaded; then they arrive in turn.
    [a1, b1, a2, b2] = Enum.map([a1, b1, a2, b2], &go_in/1)
    [a1, b1, a2, b2] = Enum.map([a1, b1, a2, b2], &loaded/1)

    a = session(a1).zone_key
    b = session(b1).zone_key
    assert {@mall, _} = a
    assert {@mall, _} = b
    assert a != b, "the two groups are in one copy of the mall: #{inspect(a)}"
    assert session(a2).zone_key == a, "the first group is split over two copies"
    assert session(b2).zone_key == b, "the second group is split over two copies"
    assert players(a) == ids([a1, a2])
    assert players(b) == ids([b1, b2])

    # The greeter: some may stand at the marker already, so both runs are past it before anything is compared.
    for {zone, gm} <- [{a, a1}, {b, b1}], do: step(zone, gm, @greeter)
    [a_first | a_rest] = Stations.drawn_in_zone(a)
    [b_first | b_rest] = Stations.drawn_in_zone(b)
    assert Enum.sort([a_first | a_rest]) == Enum.sort([b_first | b_rest])

    # The first station of each, turn by turn.
    alone(b, "the first group's station #{a_first}", fn -> play(:gold, a, a1, a_first) end)
    alone(a, "the second group's station #{b_first}", fn -> play(:bronze, b, b1, b_first) end)

    # One of the second group loses the connection.
    b2 =
      alone(a, "a lost connection in the second group", fn ->
        ref = Process.monitor(b2.connection)
        TestClient.close(b2.client)
        assert_receive {:DOWN, ^ref, :process, _, _}, 10_000
        wait_until(fn -> players(b) == ids([b1]) end, 10_000)
        b2
      end)

    # One of the first group leaves through the exit portal.
    a2 = alone(b, "a player of the first group leaving", fn -> leave(a2, a) end)
    assert players(a) == ids([a1])

    # The rest of the stations, turn by turn.
    for {next_a, next_b} <- Enum.zip(a_rest, b_rest) do
      alone(b, "the first group's station #{next_a}", fn -> play(:gold, a, a1, next_a) end)
      alone(a, "the second group's station #{next_b}", fn -> play(:bronze, b, b1, next_b) end)
    end

    # The one who lost the connection logs in again: into the own group's copy, to the run as it stands.
    b2 =
      alone(a, "a player of the second group coming back", fn ->
        before = settled(b).objectives
        b2 = log_in(ctx.port, b2)

        assert session(b2).zone_key == b,
               "came back to #{inspect(session(b2).zone_key)}, not #{inspect(b)}"

        assert settled(b).objectives == before
        b2
      end)

    # The first group's Main Event ends its run, and pays its one player who is there: nobody else.
    assert alone(b, "the first group's Main Event", fn -> play_main_event(a, a1) end) == :gold
    paid(a1, :gold)
    for p <- [a2, b1, b2], do: unpaid(p)

    # The first group's last player leaves; the second group's run stands.
    a1 = alone(b, "the first group's last player leaving", fn -> leave(a1, a) end)

    assert play_main_event(b, b1) == :bronze
    for p <- [b1, b2], do: paid(p, :bronze)
    paid(a1, :gold)
    unpaid(a2)

    [b1, b2] = for p <- [b1, b2], do: leave(p, b)

    # Nothing is paid late: two ticks of the zones later all have what they had.
    Process.sleep(2_100)
    paid(a1, :gold)
    unpaid(a2)
    for p <- [b1, b2], do: paid(p, :bronze)
    for p <- [a1, a2, b1, b2], do: assert(Process.alive?(p.connection))
  end

  # -- what one group's step must leave as it was ----------------------------------------------------

  # Runs `fun` and compares the other group's copy before and after it.
  defp alone(other, what, fun) do
    before = settled(other)
    result = fun.()
    now = settled(other)

    for {part, was} <- before do
      assert now[part] == was,
             "#{what} changed the other group's #{part}: #{inspect(changed(was, now[part]))}"
    end

    result
  end

  defp changed(was, now) when is_map(was) and is_map(now),
    do: for({k, v} <- now, was[k] != v, do: {k, was[k], v})

  defp changed(was, now), do: {was, now}

  # The copy when nothing of its own is under way: the same twice in a row.
  defp settled(zone, tries \\ 40) do
    first = snapshot(zone)
    Process.sleep(400)

    case snapshot(zone) do
      ^first -> first
      _ when tries > 0 -> settled(zone, tries - 1)
      last -> flunk("the copy #{inspect(zone)} never rests: #{inspect(last)}")
    end
  end

  # (a clock opens and runs out by itself, so the clocks are left out)
  defp snapshot(zone) do
    e = running(zone)

    %{
      objectives:
        for(
          o <- (e && e.objective_states) || [],
          o.id not in @clocks,
          into: %{},
          do: {o.id, {o.status, o.count}}
        ),
      sequence: e && e.run.sequence,
      members: e && e.members,
      players: players(zone),
      units:
        zone
        |> living()
        |> Enum.map(& &1.entity.creature_id)
        |> Enum.filter(&(&1 in @units))
        |> Enum.frequencies()
    }
  end

  # -- the run ---------------------------------------------------------------------------------------

  # A station by its steps. For gold the bonuses are won, for bronze every clock has run out before the last step.
  defp play(medal, zone, p, station) do
    {last, first} = List.pop_at(@steps[station], -1)
    for id <- first, do: step(zone, p, id)
    await(zone, last, :active)

    if medal == :gold do
      for id <- @bonuses, status(zone, id) == :active, do: advance(zone, p, id)
    else
      if station == 4537, do: assert(eventually(fn -> status(zone, 4559) == :active end, 12_000))

      for id <- @clocks, status(zone, id) == :active do
        run_out(zone, id)
        await(zone, id, :failed)
      end
    end

    if medal == :gold and last == @plushies,
      do: touch_plushies(zone, p),
      else: step(zone, p, last)

    await(zone, last, :succeeded)
  end

  defp step(zone, p, id) do
    unless status(zone, id) == :succeeded do
      await(zone, id, :active)

      # A gather has its headcount from the zone's next tick on; before it the command moves nothing.
      assert eventually(fn -> objective(zone, id).required > 0 end, 3_000)
      advance(zone, p, id)
      await(zone, id, :succeeded)
    end
  end

  defp advance(zone, p, id) do
    said = Commands.event(["advance", "#{@event}", "#{id}", "100"], zone, guid(p))
    assert said == "Advanced #{@event} objective #{id} by 100."
  end

  defp touch_plushies(zone, p) do
    plushies = creatures(zone, @plushie)
    assert length(plushies) == 40

    for unit <- plushies do
      move(zone, guid(p), @far_from_the_store)
      move(zone, guid(p), unit.entity.position)
    end

    await(zone, @plushies, :succeeded)
    assert creatures(zone, @plushie) == []
  end

  defp play_main_event(zone, p) do
    # (the units are level 50 and fight back)
    :ok = strong(zone, p)
    step(zone, p, @showroom_gather)

    for {ids, count} <- [{[@turret], 4}, {@bots, 2}, {[@probe], 1}],
        do: clear(zone, p, ids, count)

    assert eventually(fn -> finished(zone) end, 8_000),
           "the Main Event's last kill did not end the run: #{inspect(running(zone))}"

    assert %{status: :success, run_medal: %{tier: tier}} = finished(zone)
    assert tier > 0, "the run has no medal: #{inspect(finished(zone).run_medal)}"

    # The next run waits for an arrival: the medal stays on the tracker of who is still inside.
    refute eventually(fn -> running(zone) end, 2_500), "a new run began with nobody arriving"
    Enum.at([:bronze, :silver, :gold], tier - 1)
  end

  defp clear(zone, p, ids, count) do
    units =
      eventually(
        fn ->
          found = Enum.flat_map(ids, &creatures(zone, &1))
          length(found) >= count and found
        end,
        8_000
      )

    assert is_list(units) and length(units) == count, "#{count} of #{inspect(ids)} never stood"
    for unit <- units, do: damage(zone, unit.entity.guid, guid(p), 100_000_000)
  end

  defp strong(zone, p) do
    _ = Instance.update_entity(zone, guid(p), &%{&1 | health: 5_000_000, max_health: 5_000_000})
    :ok
  end

  # A time limit is over: its start is set back.
  defp run_out(zone, clock) do
    path =
      [Access.key!(:public_events), Access.key!(:events), @event] ++
        [Access.key!(:objectives), clock]

    :sys.replace_state(zone_pid(zone), fn state ->
      update_in(state, path, &%{&1 | activated_at: &1.activated_at - 600_000})
    end)
  end

  defp running(zone),
    do: zone |> activity(:public_events) |> Map.get(:running) |> Enum.find(&(&1.id == @event))

  defp finished(zone),
    do: zone |> activity(:public_events) |> Map.get(:finished) |> Enum.find(&(&1.id == @event))

  defp objective(zone, id) do
    case running(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp status(zone, id), do: (objective(zone, id) || %{})[:status]

  defp await(zone, id, status) do
    assert eventually(fn -> status(zone, id) == status end, 10_000),
           "objective #{id} is #{inspect(objective(zone, id))}, not #{status}"
  end

  # The living units of a creature id.
  defp creatures(zone, id), do: zone |> living() |> Enum.filter(&(&1.entity.creature_id == id))

  defp living(zone) do
    zone
    |> Instance.creatures_in_range({0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&((&1.entity.health || 0) > 0))
  end

  # -- the pay ---------------------------------------------------------------------------------------

  # What the database holds for a player: ColdCash, OmniBits, and the bags of a run (by item id).
  defp purse(p) do
    items =
      for i <- Inventory.get_items(p.character.id, :bag),
          i.item_id in [85_133, 85_134],
          do: {i.item_id, i.quantity}

    {Map.get(Inventory.money(p.character.id), @cold_cash, 0),
     AccountCurrencies.balance(p.account.id, @omnibits), items}
  end

  defp paid(p, medal) do
    reward = Stations.definition().run.reward
    name = Atom.to_string(medal)
    expected = {reward[name], reward["omnibits"][name], [{reward["items"][name], 1}]}

    assert eventually(fn -> purse(p) == expected end, 5_000),
           "#{p.character.name} has #{inspect(purse(p))}, not the #{medal} pay #{inspect(expected)}"
  end

  defp unpaid(p),
    do:
      assert(
        purse(p) == {0, 0, []},
        "#{p.character.name} was not to be paid: #{inspect(purse(p))}"
      )

  # -- the players -----------------------------------------------------------------------------------

  defp guid(p), do: EntityId.player(p.character.id)
  defp ids(ps), do: ps |> Enum.map(& &1.character.id) |> Enum.sort()

  # The characters the zone has inside.
  defp players(zone), do: Instance.info(zone).occupants |> Map.keys() |> Enum.sort()

  # Log in beside the teleporter: a new player by name, or one from before.
  defp log_in(port, name) when is_binary(name) do
    email = "malltwo#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))
    {x, y, z} = @pad

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: ensure_realm().id,
        name: name <> letters(System.unique_integer([:positive])),
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        level: 20,
        world_id: @thayd,
        world_zone_id: 4408,
        location_x: x + 1.0,
        location_y: y,
        location_z: z
      })

    log_in(port, %{account: account, email: email, session_key: session_key, character: character})
  end

  defp log_in(port, %{account: account} = p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.hello_realm(account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.clear(client)
    p = p |> Map.merge(%{client: client, connection: nil}) |> loaded()
    %{connection_pid: connection} = WorldManager.list_sessions()[account.id]
    %{p | client: TestClient.clear(p.client), connection: connection}
  end

  # A number as letters: a group invitation names the player, and a name has no digits.
  defp letters(number), do: number |> Integer.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()

  # The client has loaded the world it was sent: ClientEnteredWorld, and the loading screen goes.
  defp loaded(p) do
    client = TestClient.send_packet(p.client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    %{p | client: client}
  end

  defp click(p, unit) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(unit)
      |> PacketWriter.write_bits(@portal_click, 7)
      |> PacketWriter.to_binary()

    %{p | client: TestClient.send_packet(p.client, :client_entity_interact, payload)}
  end

  # Click the teleporter and get the world change: the client is loading the mall.
  defp go_in(p), do: p |> click(teleporter()) |> expect_world(@mall)

  # Walk to the mall's exit portal, click it and load the city.
  defp leave(p, zone) do
    portal = unit(zone, @exit_portal)
    assert portal, "the mall has no exit portal"

    p =
      p
      |> walk(portal.entity.position)
      |> click(portal.entity.guid)
      |> expect_world(@thayd)
      |> loaded()

    assert session(p).zone_key == @city
    refute p.character.id in if(zone_pid(zone), do: players(zone), else: [])
    p
  end

  # ServerChangeWorld (its world id is the first 15 bits).
  defp expect_world(p, world) do
    {client, <<low, high, _::binary>>} = TestClient.expect(p.client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == world
    %{p | client: client}
  end

  defp walk(p, to) do
    client = TestClient.send_packet(p.client, :client_entity_command, Wire.move(0, to))
    p = %{p | client: client}
    wait_until(fn -> near?(session(p).entity.position, to) end)
    p
  end

  defp near?({ax, ay, az}, {bx, by, bz}), do: abs(ax - bx) + abs(ay - by) + abs(az - bz) < 0.5

  defp group_up(a, b) do
    invite =
      PacketWriter.new()
      |> PacketWriter.write_wide_string(b.character.name)
      |> PacketWriter.write_wide_string("")
      |> PacketWriter.to_binary()

    a_client = TestClient.send_packet(a.client, :client_group_invite, invite)

    {b_client, <<group::little-64, _::bits>>} =
      TestClient.expect(b.client, :server_group_invite_received)

    response =
      PacketWriter.new()
      |> PacketWriter.write_uint64(group)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.to_binary()

    b_client = TestClient.send_packet(b_client, :client_group_invite_response, response)
    {b_client, _} = TestClient.expect(b_client, :server_group_join)
    {a_client, _} = TestClient.expect(a_client, :server_group_member_add)
    BezgelorWorld.Group.Manager.sync()
    {%{a | client: a_client}, %{b | client: b_client}}
  end

  # -- what the server has --------------------------------------------------------------------------

  defp session(p), do: :sys.get_state(p.connection, 30_000).session_data

  defp zone_pid(key), do: ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key)

  defp teleporter do
    wait_until(fn -> unit(@city, @teleporter) != nil end)
    unit(@city, @teleporter).entity.guid
  end

  defp unit(key, creature_id) do
    :sys.get_state(zone_pid(key), 30_000).zone_creatures.creatures
    |> Map.values()
    |> Enum.find(&(&1.entity.creature_id == creature_id))
  end
end
