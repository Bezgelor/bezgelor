defmodule BezgelorWorld.E2E.MallMainEventSessionTest do
  @moduledoc """
  The SuperMall's Main Event over a real TCP session (the real handler and the real `CreatureView` sync):
  what the CLIENT is sent when the stages open.

  One character (Warrior, level 50) logs in, enters the mall by `!instance enter 3094`, plays the greeting
  and the stations the run drew (the zone's own moves and uses), walks to the showroom by `ClientEntityCommand`,
  and kills the four Proto-Turrets (the damage of a player, with credit). The test then reads the session's
  inbox: the creates of the Hyper-Bots and the Proto-Probe, and the spell packets (ServerSpellStart, ServerSpellGo)
  of the stage's creatures. A second case stands the player at the greeter's marker, 242 m from the showroom, when
  the stage opens, and walks it (a client move) towards the showroom: the view sync must create the units then.

  What the zone itself sends is traced (`Connection.send_packet/3` calls for creates and spell starts), so a
  missing packet says whether the zone sent none or the session got none. `CONN_EXPECT_CASTS=1` asserts that the
  turrets, the bots and the probe each cast at least once (the attacks and Enforcer branches); without it the
  casts are printed (`CONN ...` lines).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorWorld.{GroupRun, Instances, LiveEvents, MallRunStations, TestClient}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  @moduletag timeout: 900_000

  @mall 3094
  @event 679
  @greeter 4388
  @greeter_marker 49_197
  @showroom 49_113
  @showroom_gather 4578
  @main 4577
  @ferris_gather 4567
  @ferris_captures 4566
  @turret 72_396
  @bots [68_469, 68_472]
  @probe 68_468
  @enforcer 72_239

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_mall_main_event_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_mall_main_event_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_mall_main_event_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    before = {LiveEvents.scheduled(), LiveEvents.overrides()}
    :ok = LiveEvents.override("winterfest", :on)
    :ok = LiveEvents.override("supermall", :on)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      {_scheduled, overrides} = before
      Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    :ok
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp until(fun, what, tries \\ 100), do: GroupRun.until(fun, what, tries)

  defp running(zone),
    do:
      zone
      |> Instance.activity(:public_events)
      |> Map.get(:running)
      |> Enum.find(&(&1.id == @event))

  defp status(zone, id) do
    case running(zone) do
      nil -> nil
      e -> (Enum.find(e.objective_states, &(&1.id == id)) || %{})[:status]
    end
  end

  defp await_status(zone, id, wanted),
    do:
      until(
        fn -> status(zone, id) == wanted end,
        "objective #{id} #{wanted}: #{inspect(running(zone))}",
        150
      )

  defp alive(zone, creature) do
    zone
    |> Instance.creatures_in_range({0.0, 0.0, 0.0}, 100_000.0, true)
    |> Enum.filter(
      &(&1.entity.creature_id == creature and &1.ai.state != :dead and (&1.entity.health || 0) > 0)
    )
  end

  # -- what the zone sends (traced) -----------------------------------------------------------------

  # Calls of `Connection.send_packet/3` for creates and spell starts, as {to, opcode, guid-or-caster, ms}.
  defp start_trace do
    test = self()

    tracer =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:trace_ts, _pid, :call, {_, :send_packet, [to, op, data]}, _ts} ->
              id =
                case op do
                  :server_entity_create ->
                    <<g::little-32, _::bitstring>> = data
                    g

                  :server_spell_start ->
                    SpellPacketDecode.start(data).caster_id

                  _ ->
                    nil
                end

              send(test, {:zone_sent, to, op, id})
              loop.(loop)

            _ ->
              loop.(loop)
          end
        end

        loop.(loop)
      end)

    :erlang.trace_pattern(
      {BezgelorProtocol.Connection, :send_packet, 3},
      [
        {[:_, :server_entity_create, :_], [], []},
        {[:_, :server_spell_start, :_], [], []}
      ],
      [:local]
    )

    :erlang.trace(:all, true, [:call, :timestamp, {:tracer, tracer}])
    :ok
  end

  defp stop_trace do
    :erlang.trace(:all, false, [:call])
    :erlang.trace_pattern({BezgelorProtocol.Connection, :send_packet, 3}, false, [:local])
  end

  defp zone_sent(acc) do
    receive do
      {:zone_sent, to, op, id} -> zone_sent([{to, op, id} | acc])
    after
      0 -> acc
    end
  end

  # -- the session's side ------------------------------------------------------------------------------

  defp created(client),
    do: for({:server_entity_create, <<g::little-32, _::bitstring>>} <- client.inbox, do: g)

  defp cast_starts(client) do
    for {:server_spell_start, bin} <- client.inbox do
      st = SpellPacketDecode.start(bin)
      {st.caster_id, st.spell4_id}
    end
  end

  # The spell starts of the bots in the inbox: %{{creature id, spell4} => count}.
  defp bot_casts(client, ids) do
    for({c, sp} <- cast_starts(client), Map.has_key?(ids, c), do: {ids[c], sp})
    |> Enum.frequencies()
  end

  # Reads the session for `ms` more.
  defp listen(client, ms) do
    {client, _} = TestClient.collect(client, ms)
    client
  end

  defp wait_creates(client, guids, ms) do
    deadline = System.monotonic_time(:millisecond) + ms
    do_wait_creates(client, guids, deadline)
  end

  defp do_wait_creates(client, guids, deadline) do
    client = listen(client, 500)
    seen = created(client)

    cond do
      Enum.all?(guids, &(&1 in seen)) -> {client, true}
      System.monotonic_time(:millisecond) > deadline -> {client, false}
      true -> do_wait_creates(client, guids, deadline)
    end
  end

  # -- playing -----------------------------------------------------------------------------------------

  defp to_main_event(port, ctx) do
    p = GroupRun.player("Mall", 0, 1, 50)
    MemoryStore.reset(p.character.id)
    on_exit(fn -> MemoryStore.reset(p.character.id) end)

    client = GroupRun.enter(port, p)
    client = GroupRun.chat(client, "!instance enter #{@mall}")
    {client, @mall} = GroupRun.change_world(client)
    {client, _} = TestClient.expect(client, :server_instance_settings)
    client = GroupRun.loaded(client)
    guid = EntityId.player(p.character.id)

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @mall))
    zone = instance.key
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: 50_000_000, max_health: 50_000_000})

    await_status(zone, @greeter, :active)
    move(zone, guid, wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)

    for id <- MallRunStations.drawn_in_zone(zone) do
      if id == @ferris_gather do
        await_status(zone, @ferris_gather, :active)
        move(zone, guid, wl(49_035))
        await_status(zone, @ferris_gather, :succeeded)
        await_status(zone, @ferris_captures, :active)
        assert :ok = Instance.activity(zone, {:advance, @event, @ferris_captures, 20})
        await_status(zone, @ferris_captures, :succeeded)
      else
        MallRunStations.win(zone, id, guid, [])
      end
    end

    await_status(zone, @showroom_gather, :active)
    _ = ctx
    {client, zone, guid}
  end

  defp kill_turrets(zone, guid) do
    turrets =
      until(
        fn -> length(l = alive(zone, @turret)) >= 4 and l end,
        "four turrets"
      )

    for t <- turrets, do: Instance.damage_creature(zone, t.entity.guid, guid, 100_000_000)
    await_status(zone, 5060, :succeeded)
  end

  defp report(label, client, zone_msgs) do
    creates = created(client)
    starts = cast_starts(client)
    by = Enum.frequencies(for {c, s} <- starts, do: {c, s})

    IO.puts(
      "CONN #{label} session got #{length(creates)} creates and #{length(starts)} spell starts"
    )

    IO.puts("CONN #{label} session spell starts (caster, spell4): #{inspect(by)}")

    sent = Enum.frequencies(for {_to, op, _id} <- zone_msgs, do: op)
    IO.puts("CONN #{label} zone sent (all connections): #{inspect(sent)}")
    {creates, starts}
  end

  test "the bots and the probe reach the session when the stage opens, with the player in the showroom",
       ctx do
    {client, zone, guid} = to_main_event(ctx.port, ctx)
    start_trace()
    client = GroupRun.move(client, wl(@showroom))
    await_status(zone, @showroom_gather, :succeeded)
    await_status(zone, @main, :active)
    client = TestClient.clear(client)
    client = listen(client, 1_500)

    kill_turrets(zone, guid)

    bots =
      until(fn -> length(l = Enum.flat_map(@bots, &alive(zone, &1))) == 2 and l end, "the bots")

    bot_guids = for b <- bots, do: b.entity.guid
    {client, ok?} = wait_creates(client, bot_guids, 10_000)
    sent = zone_sent([])

    sent_bots = for {to, :server_entity_create, g} <- sent, g in bot_guids, do: {to, g}

    assert ok?,
           "the bots #{inspect(bot_guids)} stand in the zone; the zone sent their creates to #{inspect(sent_bots)}; the session got #{inspect(Enum.filter(created(client), &(&1 in bot_guids)))}"

    # The player stands in the showroom, 7.5 m from each bot: listen, then walk up to each bot in turn (client
    # moves), so that what a bot does at a distance and what it does in reach are both on the wire.
    ids = Map.new(bots, &{&1.entity.guid, &1.entity.creature_id})
    client = listen(client, 15_000)
    at_marker = bot_casts(client, ids)

    client =
      Enum.reduce(bots, client, fn b, c ->
        {x, y, z} = b.entity.position
        c = GroupRun.move(c, {x, y, z + 3.0})
        listen(c, 8_000)
      end)

    near = bot_casts(client, ids)
    IO.puts("CONN bots at the marker (caster creature, spell4 => n): #{inspect(at_marker)}")
    IO.puts("CONN bots after walking up to each (caster creature, spell4 => n): #{inspect(near)}")
    _ = report("bots", client, zone_sent(sent))

    if System.get_env("CONN_EXPECT_CASTS") == "1" do
      for id <- @bots do
        assert Enum.any?(near, fn {{c, _}, _} -> c == id end),
               "no spell start of creature #{id} reached the session, near or far (zone creatures: #{inspect(ids)})"
      end
    end

    for b <- bots, do: Instance.damage_creature(zone, b.entity.guid, guid, 100_000_000)
    await_status(zone, 5061, :succeeded)

    probes =
      until(
        fn -> length(l = alive(zone, @probe) ++ alive(zone, @enforcer)) >= 1 and l end,
        "the last stage's unit"
      )

    probe_guids = for u <- probes, do: u.entity.guid
    {client, ok?} = wait_creates(client, probe_guids, 10_000)

    assert ok?,
           "the last stage's units #{inspect(probe_guids)} stand in the zone; the session did not get their creates"

    client = listen(client, 15_000)
    {creates, starts} = report("probe", client, zone_sent(sent))
    stop_trace()

    if System.get_env("CONN_EXPECT_CASTS") == "1" do
      casters = for {c, _} <- starts, uniq: true, do: c
      all = for u <- probes, do: u.entity.guid
      missing = all -- casters

      assert missing == [],
             "no spell start reached the session from #{inspect(missing)} (creates seen: #{length(creates)})"
    end
  end

  test "the bots reach a player who was 242 m away when the stage opened, once it walks closer (view sync)",
       ctx do
    {client, zone, guid} = to_main_event(ctx.port, ctx)
    start_trace()
    client = GroupRun.move(client, wl(@showroom))
    await_status(zone, @showroom_gather, :succeeded)
    await_status(zone, @main, :active)

    # far away, by the client's own move
    client = GroupRun.move(client, wl(@greeter_marker))
    client = TestClient.clear(client)
    kill_turrets(zone, guid)

    bots =
      until(fn -> length(l = Enum.flat_map(@bots, &alive(zone, &1))) == 2 and l end, "the bots")

    bot_guids = for b <- bots, do: b.entity.guid
    client = listen(client, 3_000)
    far = Enum.filter(created(client), &(&1 in bot_guids))
    IO.puts("CONN far: creates of the bots at the greeter's marker: #{inspect(far)}")
    assert far == [], "the bots were created for a player 242 m away"

    # walks closer, by the client's own moves, in steps
    {fx, fy, fz} = wl(@greeter_marker)
    {tx, ty, tz} = wl(@showroom)

    client =
      Enum.reduce(1..8, client, fn i, c ->
        t = i / 8
        c = GroupRun.move(c, {fx + (tx - fx) * t, fy + (ty - fy) * t, fz + (tz - fz) * t})
        listen(c, 300)
      end)

    {client, ok?} = wait_creates(client, bot_guids, 10_000)
    sent = zone_sent([])
    IO.puts("CONN far: zone sent #{inspect(Enum.frequencies(for {_t, op, _g} <- sent, do: op))}")

    assert ok?,
           "the player walked to the showroom and the view sync did not create the bots #{inspect(bot_guids)} (session creates: #{length(created(client))})"

    client = listen(client, 10_000)
    _ = report("far", client, sent)
    stop_trace()
  end
end
