defmodule BezgelorWorld.E2E.EvilFromTheEtherTeleporterWalkTest do
  @moduledoc """
  Evil from the Ether (world 3404), the way from the Teleport Controls to the upper deck's first hall as a lone player
  goes it, after a fresh login into the running expedition: the door out of the Controls' room is drawn open, the stairs
  south of the corridor lead up to the teleporter, the two organisms stand there, the pad takes the player to the upper
  deck, and the hall's portal falls with its three organisms.

  Everything is read from what the client is sent (ServerEntityCreate, ServerEntityDeathState, ServerSpellStart), and the
  character walks in steps of two metres at most. The ways are the ones `tools/traversal` finds in the client's own map
  geometry (map doors 7059786 and 7024521 open): none of them goes through a wall.
  """
  use BezgelorDb.DataCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 600_000

  @world 3404
  @event 781
  @before_controls [
    {4895, 1},
    {4908, 1},
    {4937, 1},
    {4956, 3},
    {4957, 1},
    {4938, 1},
    {4939, 1},
    {4940, 1},
    {4941, 2},
    {4974, 1},
    {4975, 1}
  ]
  # (prop ids of the map: 7059786, 7024521, 7024522)
  @controls_door {0.153, -844.864, 119.025}
  @deck_door {-53.312, -844.795, 197.887}
  @hall_door {-53.349, -842.183, 233.267}
  @open 4
  @beam 81_640

  # The first steps of the stairs, inside the only gap of the railing (x -15.8 to -11.9), 43 m from the marker.
  @foot {-14.0, -844.2, 138.0}
  @to_the_stairs [
    {15.6, -847.8, 118.4},
    {13.6, -847.9, 119.4},
    {11.6, -847.8, 121.4},
    {6.6, -847.4, 121.4},
    {2.6, -845.3, 121.4},
    {0.6, -844.9, 121.4},
    {-1.4, -845.2, 122.4},
    {-3.4, -845.2, 122.4},
    {-10.4, -845.2, 126.4},
    {-14.0, -845.1, 130.0},
    {-14.0, -845.1, 135.0},
    @foot
  ]
  @up_the_stairs [
    {-14.0, -843.4, 140.5},
    {-14.0, -842.6, 143.5},
    {-14.0, -841.8, 146.0},
    {-10.5, -841.2, 148.5},
    {-8.0, -840.7, 151.0},
    {-4.5, -840.2, 156.5},
    {-1.5, -840.2, 162.5},
    {1.0, -840.0, 168.5},
    {4.6, -840.2, 176.0}
  ]
  @to_the_pad [{4.8, -840.2, 176.4}, {29.8, -840.2, 176.4}, {36.8, -840.1, 173.4}]
  @to_the_hall [{-53.4, -845.0, 166.5}, {-53.4, -845.0, 196.5}, {-53.4, -845.1, 215.5}]

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_efte_walk_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_efte_walk_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_efte_walk_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    {:ok, player: GroupRun.player("Etherwalk", 1, 1, 22)}
  end

  # -- what the client is sent --------------------------------------------------------------------------------------------------

  defp seen(client, ms \\ 500) do
    {client, packets} = TestClient.collect(client, ms)
    {client, for({:server_entity_create, data} <- packets, do: create(data))}
  end

  # A ServerEntityCreate as far as its stats: a door's stand state is stat 12.
  defp create(data) do
    r = PacketReader.new(data)
    {:ok, guid, r} = PacketReader.read_bits(r, 32)
    {:ok, type, r} = PacketReader.read_bits(r, 6)
    base = %{guid: guid, type: type, creature: nil, stats: %{}}

    if type in [0, 4, 8, 10, 32] do
      {:ok, creature, r} = PacketReader.read_bits(r, 18)
      {:ok, _checklist, r} = if type == 4, do: {:ok, 0, r}, else: PacketReader.read_bits(r, 8)
      {:ok, _flags, r} = PacketReader.read_bits(r, 8)
      {:ok, n, r} = PacketReader.read_bits(r, 5)
      {stats, _r} = Enum.reduce(List.duplicate(nil, n), {%{}, r}, &stat/2)
      %{base | creature: creature, stats: stats}
    else
      base
    end
  end

  defp stat(_, {stats, r}) do
    {:ok, id, r} = PacketReader.read_bits(r, 5)
    {:ok, kind, r} = PacketReader.read_bits(r, 2)
    {:ok, value, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = if kind == 2, do: PacketReader.read_bits(r, 32), else: {:ok, 0, r}
    {Map.put(stats, id, value), r}
  end

  # The door bound to a map prop: how the client has it, by the create (stand state) and any change after it.
  defp assert_open(client, zone, {x, _, z} = place) do
    doors = GroupRun.alive(zone, [71_266, 71_152, 71_153])

    door =
      Enum.find_value(doors, fn %{entity: %{position: {dx, _, dz}} = e} ->
        (abs(dx - x) < 0.1 and abs(dz - z) < 0.1) && e.guid
      end)

    assert door, "no door at #{inspect(place)}: #{inspect(Enum.map(doors, & &1.entity.position))}"
    {client, creates} = seen(client)
    created = Enum.find(creates, &(&1.guid == door))
    assert created, "door #{inspect(place)} is not sent to the client"

    changes =
      for {:server_entity_stand_state, <<^door::little-32, rest::bits>>} <- client.inbox do
        {:ok, stand, _} = rest |> PacketReader.new() |> PacketReader.read_bits(4)
        stand
      end

    assert List.last([created.stats[12] | changes]) == @open,
           "door #{inspect(place)} is sent shut: created #{inspect(created.stats)}, then #{inspect(changes)}"

    client
  end

  defp await_creatures(client, id, n, tries \\ 40) do
    {client, creates} = seen(client, 250)
    list = creates |> Enum.filter(&(&1.creature == id)) |> Enum.uniq_by(& &1.guid)

    cond do
      length(list) >= n -> {client, list}
      tries == 0 -> flunk("the client is sent #{length(list)} of #{id}, not #{n}")
      true -> await_creatures(client, id, n, tries - 1)
    end
  end

  # -- what the player does -----------------------------------------------------------------------------------------------------

  # On foot, two metres at most a step; `each` is asked after every step and may end the walk.
  defp walk(client, [from | places], stop? \\ fn -> false end) do
    client = GroupRun.move(client, from)

    Enum.reduce_while(Enum.zip([from | places], places), {client, from}, fn {{ax, ay, az},
                                                                             {bx, by, bz}},
                                                                            {client, _} ->
      n = max(1, ceil(:math.sqrt((bx - ax) ** 2 + (bz - az) ** 2) / 2))

      Enum.reduce_while(1..n, {:cont, {client, nil}}, fn i, {_, {client, _}} ->
        at = {ax + (bx - ax) * i / n, ay + (by - ay) * i / n, az + (bz - az) * i / n}
        client = GroupRun.move(client, at)
        if stop?.(), do: {:halt, {:halt, {client, at}}}, else: {:cont, {:cont, {client, at}}}
      end)
    end)
  end

  defp status(zone, id, wanted),
    do:
      GroupRun.until(
        fn -> GroupRun.objective_status(zone, @event, id) == wanted end,
        "objective #{id} #{wanted}"
      )

  defp advance(client, zone, steps) do
    for {id, n} <- steps, reduce: client do
      client ->
        status(zone, id, :active)

        # (4908 counts who stands there: before its first tick it wants nobody, and an advance is lost)
        if id == 4908, do: Process.sleep(1_500)
        client = GroupRun.chat(client, "!event advance #{@event} #{id} #{n}")
        status(zone, id, :succeeded)
        # The first step up to the Medical Bay moves the player: the client loads there.
        if id == 4908 do
          {client, @world} = GroupRun.change_world(client)
          GroupRun.loaded(client)
        else
          client
        end
    end
  end

  # Set up with commands, logged out at `place`, and logged in again as the tester does: `{client, zone}`, with everything
  # the fresh login was sent in the inbox.
  defp fresh_login_at(ctx, steps, {x, y, z} = place) do
    [client] = GroupRun.enter_by_command([GroupRun.enter(ctx.port, ctx.player)], @world)
    zone = GroupRun.instance_zone(@world, [ctx.player], @event)

    client =
      client
      |> advance(zone, steps)
      |> TestClient.clear()
      |> GroupRun.chat("!teleport coordinates #{x} #{y} #{z} #{@world}")

    {client, @world} = GroupRun.change_world(client)
    client = GroupRun.loaded(client)

    guid = BezgelorCore.EntityId.player(ctx.player.character.id)

    GroupRun.until(
      fn ->
        match?({:ok, %{position: at}} when is_tuple(at), Instance.get_entity(zone, guid)) and
          near?(zone, guid, place)
      end,
      "at #{inspect(place)}"
    )

    Process.sleep(1_000)
    TestClient.close(client)

    GroupRun.until(
      fn -> Instance.get_entity(zone, guid) in [:error, nil, {:error, :not_found}] end,
      "logged out"
    )

    client = GroupRun.enter(ctx.port, ctx.player, keep: true)
    GroupRun.until(fn -> near?(zone, guid, place) end, "logged in again at #{inspect(place)}")

    ^zone = GroupRun.instance_zone(@world, [ctx.player], @event)
    {client, zone, guid}
  end

  defp near?(zone, guid, {x, _, z}) do
    case Instance.get_entity(zone, guid) do
      {:ok, %{position: {px, _, pz}}} -> abs(px - x) < 3 and abs(pz - z) < 3
      _ -> false
    end
  end

  # From the foot of the stairs to the end of the hall's portal.
  defp foot_to_hall(client, zone, guid, fight_at) do
    # The pad is in the client's world before the player goes up, and "Find the Teleporter" waits for them.
    assert GroupRun.objective_status(zone, @event, 4976) == :active
    {client, [pad]} = await_creatures(client, 71_224, 1)
    assert pad.type == 32

    {client, found_at} =
      walk(client, [@foot | @up_the_stairs], fn ->
        GroupRun.objective_status(zone, @event, 4976) == :succeeded
      end)

    status(zone, 4976, :succeeded)
    status(zone, 4977, :active)
    {client, organisms} = await_creatures(client, 71_628, 2)

    {client, _} =
      walk(client, [
        found_at | Enum.drop_while(@up_the_stairs, fn {_, _, z} -> z <= elem(found_at, 2) end)
      ])

    # The organisms stand on the pad. The player goes there, onto the ground they hold, and kills them on it: the pad
    # must take a player who does not move any more (its marker lies 13 m before it).
    # The other run kills them from the top of the stairs and goes to the pad then.
    client = if fight_at == :pad, do: elem(walk(client, @to_the_pad), 0), else: client
    for o <- organisms, do: Instance.damage_creature(zone, o.guid, guid, 100_000_000)
    status(zone, 4977, :succeeded)

    client =
      if fight_at == :pad,
        do: client,
        else:
          client
          |> walk(@to_the_pad, fn ->
            GroupRun.objective_status(zone, @event, 4979) == :succeeded
          end)
          |> elem(0)

    status(zone, 4979, :succeeded)
    {client, @world} = GroupRun.change_world(client)
    client = client |> TestClient.clear() |> GroupRun.loaded_keeping()
    # (another unit id after the change of world)
    guid = guid |> BezgelorCore.EntityId.character_id() |> BezgelorCore.EntityId.player()
    assert GroupRun.until(fn -> near?(zone, guid, {-53.35, 0.0, 164.51}) end, "on the upper deck")

    # The upper deck: its door is open, the hall's portal stands behind it with its three organisms, tied by their beams.
    client = assert_open(client, zone, @deck_door)

    {client, _} =
      walk(client, @to_the_hall, fn ->
        GroupRun.objective_status(zone, @event, 4920) == :succeeded
      end)

    status(zone, 4920, :succeeded)
    status(zone, 4921, :active)
    {client, [portal | _]} = await_creatures(client, 71_132, 1)
    {client, tethered} = await_creatures(client, 71_133, 3)
    client = assert_open(client, zone, @hall_door)
    {client, _} = TestClient.collect(client, 2_500)

    beams =
      for {:server_spell_start, <<_::little-32, spell::little-32, _::binary>>} <- client.inbox,
          Bitwise.band(spell, 0x3FFFF) == @beam,
          do: spell

    assert length(beams) >= 3, "the client is sent #{length(beams)} beams"

    for o <- Enum.take(tethered, 2), do: Instance.damage_creature(zone, o.guid, guid, 100_000_000)
    Process.sleep(500)
    assert GroupRun.objective_status(zone, @event, 4921) == :active
    for o <- Enum.drop(tethered, 2), do: Instance.damage_creature(zone, o.guid, guid, 100_000_000)
    status(zone, 4921, :succeeded)
    status(zone, 4922, :active)
    {client, _} = TestClient.collect(client, 1_000)

    gone =
      for {op, <<g::little-32, _::binary>>} <- client.inbox,
          op in [:server_entity_death_state, :server_entity_destroy],
          g == portal.guid,
          do: op

    assert gone != [], "the client is not told that the portal is gone"
    client
  end

  test "a fresh login in the Controls' room: the controls, the open door, the stairs, the pad, the upper deck, the hall",
       ctx do
    {client, zone, guid} = fresh_login_at(ctx, @before_controls, hd(@to_the_stairs))
    client = assert_open(client, zone, @controls_door)
    {client, [controls]} = await_creatures(client, 71_631, 1)
    client = GroupRun.move(client, {13.0, -847.8, 113.0})

    client =
      TestClient.send_packet(
        client,
        :client_activate_unit_cast,
        <<1::little-32, controls.guid::little-32>>
      )

    status(zone, 4978, :succeeded)
    {client, _} = walk(client, @to_the_stairs)
    client = foot_to_hall(client, zone, guid, :pad)
    TestClient.close(client)
  end

  test "a fresh login at the foot of the stairs, with the controls already used: up, the pad, the upper deck, the hall",
       ctx do
    {client, zone, guid} = fresh_login_at(ctx, @before_controls ++ [{4978, 1}], @foot)
    client = assert_open(client, zone, @controls_door)
    client = foot_to_hall(client, zone, guid, :stairs)
    TestClient.close(client)
  end
end
