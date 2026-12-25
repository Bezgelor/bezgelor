defmodule BezgelorWorld.E2E.LiveEventPlugsSessionTest do
  @moduledoc """
  A live event's plugs over real TCP sessions (docs/design/live-events.md, "The city plugs"): they
  come with the map entry of a login and of a teleport, before the client says it has loaded; a GM's
  `/c holiday winterfest off` takes them away from everybody in the city and `on` brings them back;
  another capital has its own; a relog gets them again; an instance has none.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.GroupRun, only: [change_world: 1, chat: 2, player: 6]
  import BezgelorWorld.LivePlugWire
  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.{Instances, LiveEvents, TestClient}
  alias BezgelorWorld.LiveEvents.Plugs
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 900_000

  @capitals [51, 22]
  @thayd {51, 4408, {3717.6, -837.912, -1638.79}}
  @illium "!teleport coordinates -3485 -884 -991 22"
  @back "!teleport coordinates 3717.6 -837.912 -1638.79 51"

  # The place a snow bed takes, and the free one beside the road (docs/design/live-events.md).
  @bed {3700.5, -843.0, -1690.5}
  @beside {3702.5, -843.0, -1690.5}
  @free {3718.5, -843.03, -1685.5}
  @spots %{
    "cell" => 2,
    "sockets" => %{
      "1976" => %{
        "flags" => 63,
        "targets" => [Tuple.to_list(@free)],
        "places" => [[-846, 1850, 1850, -844.0, -842.5, 0]]
      }
    }
  }

  # In the raised arrival plaza of Illium, by the committed rows and lists: on the plug's hill, 6 m over the city's
  # ground, and the city's floor for who was up there, and the free place for who is on that floor; under it, 18 m deep, and the free place for who is there.
  @on_the_hill {-3521.49, -876.41, -1065.49}
  @below_the_hill {-3517.49, -883.41, -1063.48}
  @beside_the_hill {-3487.49, -885.0, -1044.49}
  @under_it {-3509.49, -885.0, -926.49}
  @free_of_it {-3500.49, -885.0, -901.49}
  # On a rock of the decoration in Thayd, whose ground stays (flags 62), and the city's floor beside it.
  @on_the_rock {3968.0, -839.2, -1892.0}
  @by_the_rock {3970.51, -842.88, -1891.48}

  @thayd_rows [{1970, 3242, 62}, {1976, 3245, 63}]
  @illium_rows [{2293, 3244, 62}]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_live_plugs_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_live_plugs_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_live_plugs_listener)}
  end

  setup do
    quiet_events()
    old = Application.fetch_env(:bezgelor_world, :gm_commands_for_all)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      case old do
        {:ok, v} -> Application.put_env(:bezgelor_world, :gm_commands_for_all, v)
        :error -> Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      end

      for i <- Instances.list(), do: Instances.force_reset(i.key)
      for world <- @capitals, do: InstanceSupervisor.stop_instance(world, 1)
    end)

    # A capital holds thousands of units: on a busy machine its load outlasts the call the first
    # login makes into it, so both stand before anybody comes.
    for world <- @capitals do
      {:ok, pid} = InstanceSupervisor.get_or_start_instance(world, 1)
      :sys.get_state(pid, 300_000)
    end

    put_rows(
      %{
        "winterfest" => [
          row(51, 1976, 3245, 63, {3520, -1760, 3776, -1568}),
          row(51, 1970, 3242, 62, {3776, -1728, 4000, -1504}),
          row(22, 2293, 3244, 62, {-3552, -1088, -3392, -896})
        ]
      },
      @spots
    )

    :ok = LiveEvents.override("winterfest", :on)
  end

  defp row(world, socket, plug, flags, area),
    do: %{world_id: world, socket_id: socket, plug_id: plug, flags: flags, area: area, units: []}

  # Log in up to the last packet of the map entry; the client has not said it is loaded yet.
  defp login(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_command, :server_item_add])
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)
      |> TestClient.clear()

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_character_select, select)
  end

  # The plugs that came with the map entry, and those that came between it and a second and a half
  # after the client's ClientEnteredWorld.
  defp entry(client) do
    {client, with_entry} = map_entry(client)

    client =
      client
      |> TestClient.clear()
      |> TestClient.send_packet(:client_entered_world, <<0::little-16>>)

    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, inbox} = TestClient.collect(client, 1_500)
    {TestClient.clear(client), with_entry, plugs(inbox, guids(with_entry))}
  end

  # The plugs of the map entry on its way (one burst; ServerInstanceSettings is in the middle of it).
  defp map_entry(client) do
    {client, _} = TestClient.expect(client, :server_instance_settings, 120_000)
    {client, inbox} = TestClient.collect(client, 2_000)
    {client, plugs(inbox)}
  end

  # The plugs that come and go in a second and a half, from when the last of the `count` that must is there.
  defp seen(client, known, count \\ 0) do
    {client, inbox} = await_plugs(client, known, count, 1_500)
    {TestClient.clear(client), plugs(inbox, known)}
  end

  # An event that begins or ends sends the city's units before its plugs, and the client's parser reads every packet
  # first: the plugs can be seconds behind, so they are waited for, and then whatever else comes in `ms`.
  defp await_plugs(client, known, count, ms) do
    client
    |> read_until(&(length(plugs(&1, known)) >= count), 60_000)
    |> TestClient.collect(ms)
  end

  # A GM's move within the city, up to its loading screen.
  defp go(client, {x, y, z}, world \\ 51) do
    client = client |> TestClient.clear() |> chat("!teleport coordinates #{x} #{y} #{z} #{world}")
    {client, _} = TestClient.expect(client, :server_loading_screen, 30_000)
    {client, _} = TestClient.collect(client, 1_000)
    TestClient.clear(client)
  end

  # Mount up: a mount unlocked by a GM command, cast from its Ability slot (256).
  defp mount(client) do
    client = chat(client, "!mount unlock 2823")
    {client, _} = TestClient.expect(client, :server_unlock_mount, 30_000)
    mount_again(client)
  end

  defp mount_again(client) do
    cast =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_uint16(256)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.to_binary()

    client = client |> TestClient.clear() |> TestClient.send_packet(:client_cast_spell, cast)
    {client, _} = TestClient.expect(client, :server_vehicle_passenger_add, 30_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  # Where the capital's zone has the player, and what it knows of it.
  defp standing(p, world \\ 51),
    do: capital(world).entities[EntityId.player(p.character.id)].position

  defp info(p, world \\ 51), do: capital(world).player_info[EntityId.player(p.character.id)]

  defp capital(world) do
    {:ok, pid} = InstanceSupervisor.get_or_start_instance(world, 1)
    :sys.get_state(pid, 60_000)
  end

  # ServerChangeWorld: world 15 bits, then x, y, z.
  defp change_position(data) do
    bits = data |> :binary.decode_unsigned(:little) |> Bitwise.bsr(15)

    for i <- 0..2 do
      <<value::float-32>> = <<Bitwise.bsr(bits, 32 * i)::32>>
      value
    end
    |> List.to_tuple()
  end

  defp near?({ax, ay, az}, {bx, by, bz}),
    do: abs(ax - bx) < 0.1 and abs(ay - by) < 0.1 and abs(az - bz) < 0.1

  defp ups(plugs), do: Enum.sort(for {:up, _guid, row} <- plugs, do: row)
  defp guids(plugs), do: Enum.sort(for {:up, guid, _row} <- plugs, do: guid)
  defp downs(plugs), do: Enum.sort(for {:down, guid} <- plugs, do: guid)

  test "login, off and on by command, the other capital, back, an instance, a relog; two players",
       %{
         port: port
       } do
    one = player("plug", 1, 1, 50, 167, at: @thayd)
    two = player("plug", 2, 1, 50, 167, at: @thayd)

    # A login: with the map entry, once.
    {a, with_entry, later} = port |> login(one) |> entry()
    assert ups(with_entry) == @thayd_rows
    assert later == []
    thayd = guids(with_entry)

    {b, with_entry, later} = port |> login(two) |> entry()
    assert {ups(with_entry), later} == {@thayd_rows, []}
    # The first player gets nothing more for the second's coming.
    assert {a, []} = seen(a, thayd)

    # The off switch, by one of them, for both; and on again.
    a = chat(a, "!holiday winterfest off")
    {a, gone} = seen(a, thayd, 2)
    assert {ups(gone), downs(gone)} == {[], thayd}
    {b, gone} = seen(b, thayd, 2)
    assert {ups(gone), downs(gone)} == {[], thayd}

    a = chat(a, "!holiday winterfest on")
    {a, back} = seen(a, thayd, 2)
    assert ups(back) == @thayd_rows
    {b, back} = seen(b, thayd, 2)
    assert ups(back) == @thayd_rows

    # Illium has its own, and none of Thayd's.
    {a, world} = a |> chat(@illium) |> change_world()
    assert world == 22
    {a, with_entry, later} = entry(a)
    assert {ups(with_entry), later} == {@illium_rows, []}

    # The event ends while the player loads its way back: the plugs its map entry sent go.
    {a, world} = a |> chat(@back) |> change_world()
    assert world == 51
    {a, with_entry} = map_entry(a)
    assert ups(with_entry) == @thayd_rows
    :ok = LiveEvents.override("winterfest", :off)
    a = a |> TestClient.clear() |> TestClient.send_packet(:client_entered_world, <<0::little-16>>)
    {a, _} = TestClient.expect(a, :server_player_entered_world, 120_000)
    {a, gone} = seen(a, thayd, 2)
    assert {ups(gone), downs(gone)} == {[], thayd}

    # It begins again; the mall (an instance) has none; back in the city they are there again.
    :ok = LiveEvents.override("winterfest", :on)
    {a, back} = seen(a, thayd, 2)
    assert ups(back) == @thayd_rows
    {a, world} = a |> chat("!house") |> change_world()
    assert world not in [22, 51]
    {a, with_entry, later} = entry(a)
    refute Enum.any?(ups(with_entry) ++ ups(later), &(&1 in @thayd_rows or &1 in @illium_rows))
    {a, world} = a |> chat(@back) |> change_world()
    assert world == 51
    {a, with_entry, later} = entry(a)
    assert {ups(with_entry), later} == {@thayd_rows, []}

    # A new login of the second player.
    TestClient.close(b)
    Process.sleep(1_000)
    {b, with_entry, later} = port |> login(two) |> entry()
    assert {ups(with_entry), later} == {@thayd_rows, []}

    for client <- [a, b], do: TestClient.close(client)
  end

  # The tests below are each on their own, since the database lets go of a test after two minutes and a busy
  # machine needs them.
  test "a place a snow bed takes: at a login, and on foot when the event begins; who is beside it stays",
       %{port: port} do
    two = player("plug", 2, 1, 50, 167, at: @thayd)
    {b, with_entry, _} = port |> login(two) |> entry()
    assert ups(with_entry) == @thayd_rows

    # A login whose saved place a snow bed has taken: the map entry itself is at the free place.
    three = player("plug", 3, 1, 50, 167, at: {51, 4408, @bed})
    client = login(port, three)
    {client, change} = TestClient.expect(client, :server_change_world, 60_000)
    assert near?(change_position(change), @free)
    {c, with_entry, later} = entry(client)
    assert {ups(with_entry), later} == {@thayd_rows, []}
    assert near?(standing(three), @free)

    # The event begins with one player on that place and one beside it: the one is taken off it by a whole
    # world change, once, with its plugs in the map entry; the other gets its plugs and nothing else.
    :ok = LiveEvents.override("winterfest", :off)
    c = go(c, @bed)
    b = go(b, @beside)
    assert near?(standing(three), @bed)
    assert near?(standing(two), @beside)

    # (the unit it is now: a world change gives a player's unit its other id)
    unit = EntityId.player(three.character.id)
    :ok = LiveEvents.override("winterfest", :on)
    c = moved_off_once(c, three)

    # Nobody has read this client's socket while the other one changed worlds, and the city's crowd
    # moves: its plugs are behind all that.
    b = read_until(b, &(plugs(&1) != []), 60_000)
    {b, inbox} = TestClient.collect(b, 1_500)
    refute Enum.any?(inbox, &moves?/1)
    assert ups(plugs(inbox)) == @thayd_rows
    assert near?(standing(two), @beside)
    # It sees the other one go.
    assert Enum.any?(
             inbox,
             &match?({:server_entity_destroy, <<^unit::little-32, _::binary>>}, &1)
           )

    for client <- [b, c], do: TestClient.close(client)
  end

  test "on a mount on such a place when the event begins: a whole world change, once, and on foot after it",
       %{port: port} do
    :ok = LiveEvents.override("winterfest", :off)
    one = player("plug", 1, 1, 50, 167, at: @thayd)
    {a, [], []} = port |> login(one) |> entry()
    a = a |> go(@bed) |> mount()
    assert near?(standing(one), @bed)
    assert %{mount: %{}} = info(one)

    :ok = LiveEvents.override("winterfest", :on)
    a = moved_off_once(a, one)
    assert %{mount: nil} = info(one)
    # The connection has it on foot too: a rider's move within the city is no loading screen.
    a = go(a, @beside)
    assert near?(standing(one), @beside)
    TestClient.close(a)
  end

  # The rows and the lists that ship, instead of the stand-in: the arrival plaza comes with its own ground (flags 63).
  defp committed(world \\ 22) do
    {%{"winterfest" => by_world}, []} = Plugs.parse(file("designed_live_event_plugs.json"))

    put_rows(
      %{"winterfest" => Enum.concat(Map.values(by_world))},
      file("designed_live_event_safe_spots.json"),
      file("designed_live_event_after_spots.json")
    )

    assert {2293, 3244, 63} in packed(by_world[22])
    packed(by_world[world])
  end

  defp packed(rows),
    do: Enum.sort(for row <- rows, do: {row.socket_id, row.plug_id, row.flags})

  defp file(name) do
    :bezgelor_data
    |> :code.priv_dir()
    |> Path.join("data/" <> name)
    |> File.read!()
    |> Jason.decode!()
  end

  for {where, world, zone, faction, up, down} <- [
        {"the plug's ground", 22, 2191, 166, @on_the_hill, @below_the_hill},
        {"a prop", 51, 4408, 167, @on_the_rock, @by_the_rock}
      ] do
    @up up
    @down down
    test "who logged out on #{where} and comes in after the event is on the city's floor, and stays there",
         %{port: port} do
      rows = committed(unquote(world))
      place = {unquote(world), unquote(zone), @up}
      one = player("plug", 1, 1, 50, unquote(faction), at: place)
      {a, with_entry, later} = port |> login(one) |> entry()
      assert {ups(with_entry), later} == {rows, []}
      assert near?(standing(one, unquote(world)), @up)
      TestClient.close(a)
      Process.sleep(1_000)

      :ok = LiveEvents.override("winterfest", :off)
      {a, with_entry, later} = port |> login(one) |> entry()
      assert {with_entry, later} == {[], []}
      stands = standing(one, unquote(world))
      assert near?(stands, @down), "it hangs at #{inspect(stands)}"
      {a, inbox} = TestClient.collect(a, 3_500)
      refute Enum.any?(inbox, &moves?/1)
      TestClient.close(a)
    end
  end

  test "who left for an instance from the decoration and comes back after the event is on the city's floor",
       %{port: port} do
    rows = committed()
    one = player("plug", 1, 1, 50, 166, at: {22, 2191, @on_the_hill})
    {a, with_entry, _later} = port |> login(one) |> entry()
    assert ups(with_entry) == rows
    {a, world} = a |> chat("!house") |> change_world()
    assert world not in [22, 51]
    {a, _, _} = entry(a)

    :ok = LiveEvents.override("winterfest", :off)
    {a, world} = a |> TestClient.clear() |> chat("!instance leave") |> change_world()
    assert world == 22
    {a, with_entry, later} = entry(a)
    assert {with_entry, later} == {[], []}
    assert near?(standing(one, 22), @below_the_hill), inspect(standing(one, 22))
    TestClient.close(a)
  end

  test "who stands on a prop of a district that keeps the city's ground is taken off as it goes",
       %{port: port} do
    rows = committed(51)
    one = player("plug", 1, 1, 50, 167, at: {51, 4408, @on_the_rock})
    {a, with_entry, later} = port |> login(one) |> entry()
    assert {ups(with_entry), later} == {rows, []}
    assert near?(standing(one), @on_the_rock)
    :ok = LiveEvents.override("winterfest", :off)
    {a, _} = await_plugs(a, guids(with_entry), length(rows), 0)
    a = moved_off_once(a, one, 51, @by_the_rock, [])
    TestClient.close(a)
  end

  # A stair of the plain city in the same district, far from the terrain's height: the decoration leaves it as it is.
  @on_a_stair {-3458.99, -884.94, -1004.98}
  # What a meal gives, for 30 minutes, and a vendor's drink: a cast of 9.5 s on oneself, then its own buff.
  @fed 34_801
  @drink 79_313

  test "who stands on a stair of the city as the ground of its district goes stays there: its cast goes on to its end, and its buff is kept",
       %{port: port} do
    rows = committed()
    one = player("plug", 1, 1, 50, 166, at: {22, 2191, @on_a_stair})
    guid = EntityId.player(one.character.id)
    {a, with_entry, _later} = port |> login(one) |> entry()
    assert ups(with_entry) == rows

    has? = fn spell ->
      Enum.any?(Instance.spell_state({22, 1}, guid).auras, &(&1.spell4_id == spell))
    end

    Instance.cast_spell({22, 1}, guid, %{spell4_id: @fed, target_id: guid, user_initiated: false})
    wait_until(fn -> has?.(@fed) end, 5_000)

    # The zone has begun the cast when it answers; the event ends right after that, 9.5 s before the cast does.
    a = TestClient.clear(a)
    Instance.cast_spell({22, 1}, guid, %{spell4_id: @drink})
    refute has?.(@drink)
    :ok = LiveEvents.override("winterfest", :off)

    {a, inbox} = await_plugs(a, guids(with_entry), length(rows), 0)
    assert downs(plugs(inbox, guids(with_entry))) == guids(with_entry)
    cast = Enum.find_value(inbox, &cast_of(&1, @drink))
    assert cast, "the cast did not begin"

    went? = &match?({:server_spell_go, <<^cast::little-32, _::binary>>}, &1)
    {a, inbox} = a |> read_until(&Enum.any?(&1, went?), 60_000) |> TestClient.collect(1_500)
    refute Enum.any?(inbox, &moves?/1), "it was moved off the stair"

    started = Enum.find_index(inbox, &cast_of(&1, @drink))
    gone = Enum.find_index(inbox, &(plugs([&1], guids(with_entry)) != []))
    went = Enum.find_index(inbox, went?)
    assert went, "the cast was lost"

    assert started < gone and gone < went,
           "the plugs did not go during the cast: #{inspect({started, gone, went})}"

    assert has?.(@drink), "the cast came to nothing"
    assert has?.(@fed), "the buff was lost"
    assert near?(standing(one, 22), @on_a_stair)
    TestClient.close(a)
  end

  test "a district with its own ground: who stands on it is taken to the city's as it goes, who stands under it is taken off as it comes",
       %{port: port} do
    rows = committed()
    one = player("plug", 1, 1, 50, 166, at: {22, 2191, @on_the_hill})
    {a, with_entry, later} = port |> login(one) |> entry()
    assert {ups(with_entry), later} == {rows, []}
    assert near?(standing(one, 22), @on_the_hill)

    # The ground goes: the plugs, and a whole world change; a client that stands still lets nobody fall.
    :ok = LiveEvents.override("winterfest", :off)
    {a, inbox} = await_plugs(a, guids(with_entry), length(rows), 0)
    assert downs(plugs(inbox, guids(with_entry))) == guids(with_entry)
    a = moved_off_once(a, one, 22, @below_the_hill, [])

    # On the city's ground now, where the hill will stand.
    a = go(a, @under_it, 22)
    assert near?(standing(one, 22), @under_it)
    :ok = LiveEvents.override("winterfest", :on)
    a = moved_off_once(a, one, 22, @free_of_it, rows)
    TestClient.close(a)
  end

  # The floor it is taken to lies under the hill: the ground that comes back would bury it there.
  test "a district with its own ground, off and on again while the player it moves loads: off the city's floor there, once, with its plugs",
       %{port: port} do
    rows = committed()
    one = player("plug", 1, 1, 50, 166, at: {22, 2191, @on_the_hill})
    {a, with_entry, _later} = port |> login(one) |> entry()
    :ok = LiveEvents.override("winterfest", :off)
    {a, _} = await_plugs(a, guids(with_entry), length(rows), 0)
    {a, change} = TestClient.expect(a, :server_change_world, 60_000)
    assert near?(change_position(change), @below_the_hill)
    {a, []} = map_entry(a)
    :ok = LiveEvents.override("winterfest", :on)
    a = a |> TestClient.clear() |> TestClient.send_packet(:client_entered_world, <<0::little-16>>)
    {a, _} = TestClient.expect(a, :server_player_entered_world, 120_000)
    a = moved_off_once(a, one, 22, @beside_the_hill, rows)
    TestClient.close(a)
  end

  test "a district with its own ground, mounted: the same, and on foot after the move", %{
    port: port
  } do
    rows = committed()
    one = player("plug", 1, 1, 50, 166, at: {22, 2191, @on_the_hill})
    {a, with_entry, _later} = port |> login(one) |> entry()
    a = mount(a)
    assert %{mount: %{}} = info(one, 22)

    :ok = LiveEvents.override("winterfest", :off)
    {a, inbox} = await_plugs(a, guids(with_entry), length(rows), 0)
    assert downs(plugs(inbox, guids(with_entry))) == guids(with_entry)
    a = moved_off_once(a, one, 22, @below_the_hill, [])
    assert %{mount: nil} = info(one, 22)

    # Mounted on the city's ground now, where the hill will stand.
    a = a |> go(@under_it, 22) |> mount_again()
    assert %{mount: %{}} = info(one, 22)
    assert near?(standing(one, 22), @under_it)
    :ok = LiveEvents.override("winterfest", :on)
    a = moved_off_once(a, one, 22, @free_of_it, rows)
    assert %{mount: nil} = info(one, 22)
    TestClient.close(a)
  end

  test "the event begins behind the loading screen of a player on its way to such a place: moved at its world entry, once",
       %{port: port} do
    :ok = LiveEvents.override("winterfest", :off)
    one = player("plug", 1, 1, 50, 167, at: @thayd)
    {a, [], []} = port |> login(one) |> entry()
    {a, 22} = a |> chat(@illium) |> change_world()
    {a, [], []} = entry(a)
    {x, y, z} = @bed

    {a, 51} =
      a |> TestClient.clear() |> chat("!teleport coordinates #{x} #{y} #{z} 51") |> change_world()

    {a, []} = map_entry(a)
    :ok = LiveEvents.override("winterfest", :on)
    a = a |> TestClient.clear() |> TestClient.send_packet(:client_entered_world, <<0::little-16>>)
    {a, _} = TestClient.expect(a, :server_player_entered_world, 120_000)
    a = moved_off_once(a, one)
    TestClient.close(a)
  end

  test "dead on such a place when the event begins: after Wake Here a whole world change, with the plugs",
       %{port: port} do
    one = player("plug", 1, 1, 50, 167, at: @thayd)
    BezgelorWorld.Ability.Wallet.set_memory(one.character.id, 1_000_000)
    {a, with_entry, _} = port |> login(one) |> entry()
    assert ups(with_entry) == @thayd_rows
    thayd = guids(with_entry)

    :ok = LiveEvents.override("winterfest", :off)
    a = a |> go(@bed) |> chat("!death kill")
    {a, _} = TestClient.expect(a, :server_resurrection_show, 10_000)
    a = TestClient.clear(a)
    :ok = LiveEvents.override("winterfest", :on)
    {a, inbox} = await_plugs(a, thayd, 2, 2_500)
    assert ups(plugs(inbox, thayd)) == @thayd_rows
    refute Enum.any?(inbox, &moves?/1)
    assert near?(standing(one), @bed)

    accept = Wire.resurrect_accept(EntityId.player(one.character.id), 1)
    a = a |> TestClient.clear() |> TestClient.send_packet(:client_resurrect_accept, accept)
    a = moved_off_once(a, one)
    TestClient.close(a)
  end

  # The zone is busy for a moment, so its word of the event's change is on its way to the client when the
  # teleport takes the player off the map: it waits behind it in the connection.
  test "the event begins, or ends, as a player leaves for elsewhere: only the plugs of where it is, once, and none left at the end",
       %{port: port} do
    one = player("plug", 1, 1, 50, 167, at: @thayd)
    :ok = LiveEvents.override("winterfest", :off)
    {a, [], []} = port |> login(one) |> entry()

    # It begins on the way to the other capital.
    {a, 22} = a |> leaving(51, @illium, :on) |> change_world()
    {a, with_entry, later} = entry(a)
    assert {ups(with_entry), later} == {@illium_rows, []}
    illium = guids(with_entry)
    :ok = LiveEvents.override("winterfest", :off)
    {a, gone} = seen(a, illium ++ thayd_guids(), 1)
    assert {ups(gone), downs(gone)} == {[], illium}

    # On the way back, and it ends on the next way out: nothing is there on arrival, or comes after.
    {a, 51} = a |> leaving(22, @back, :on) |> change_world()
    {a, with_entry, later} = entry(a)
    assert {ups(with_entry), later} == {@thayd_rows, []}
    {a, 22} = a |> leaving(51, @illium, :off) |> change_world()
    {a, with_entry, later} = entry(a)
    assert {ups(with_entry), ups(later)} == {[], []}

    # It begins on the way into an instance, which has none, and as the player loads its way out of one.
    {a, world} = a |> leaving(22, "!house", :on) |> change_world()
    assert world not in @capitals
    {a, with_entry, later} = entry(a)
    refute Enum.any?(ups(with_entry) ++ ups(later), &(&1 in @thayd_rows or &1 in @illium_rows))

    :ok = LiveEvents.override("winterfest", :off)
    {a, 51} = a |> chat(@back) |> change_world()
    {a, []} = map_entry(a)
    :ok = LiveEvents.override("winterfest", :on)
    a = a |> TestClient.clear() |> TestClient.send_packet(:client_entered_world, <<0::little-16>>)
    {a, _} = TestClient.expect(a, :server_player_entered_world, 120_000)
    {a, come} = seen(a, [], 2)
    assert ups(come) == @thayd_rows

    # Every plug it has goes at the end.
    :ok = LiveEvents.override("winterfest", :off)
    {a, gone} = seen(a, thayd_guids(), 2)
    assert {ups(gone), downs(gone)} == {[], thayd_guids()}
    TestClient.close(a)
  end

  defp leaving(client, world, command, mode) do
    {:ok, pid} = InstanceSupervisor.get_or_start_instance(world, 1)
    :ok = :sys.suspend(pid)
    :ok = LiveEvents.override("winterfest", mode)
    client = client |> TestClient.clear() |> chat(command)
    Process.sleep(700)
    :ok = :sys.resume(pid)
    client
  end

  defp thayd_guids,
    do: Enum.sort(for {socket, _, _} <- @thayd_rows, do: Plugs.guid(socket))

  # The world change to the free place, up to well past the zone's next asking (3 s): there is one, with each plug
  # once, no move in place before or after it, and the player stands on the free place.
  defp moved_off_once(client, p, world \\ 51, free \\ @free, rows \\ @thayd_rows) do
    {client, change} = TestClient.expect(client, :server_change_world, 60_000)
    assert near?(change_position(change), free)
    {client, _} = TestClient.expect(client, :server_instance_settings, 120_000)
    {client, _} = TestClient.collect(client, 2_000)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, inbox} = TestClient.collect(client, 4_500)
    assert Enum.filter(inbox, &moves?/1) == []
    assert ups(plugs(inbox)) == rows
    assert near?(standing(p, world), free)
    TestClient.clear(client)
  end

  # Reads until the inbox satisfies `done?`, or for `ms`.
  defp read_until(client, done?, ms) do
    if ms <= 0 or done?.(client.inbox) do
      client
    else
      {client, _} = TestClient.collect(client, 250)
      read_until(client, done?, ms - 250)
    end
  end

  defp moves?({op, _}), do: op in [:server_loading_screen, :server_change_world]

  # The cast id of a ServerSpellStart of `spell` (32 bits, then the spell in 18).
  defp cast_of({:server_spell_start, <<cast::little-32, id::little-24, _::binary>>}, spell),
    do: if(rem(id, 0x40000) == spell, do: cast)

  defp cast_of(_packet, _spell), do: nil
end
