defmodule BezgelorWorld.Appearance.StylistLoadTest do
  @moduledoc """
  The stylist under load, through the real handlers (`Handler.NpcHandler` for the stylist
  click, `Handler.StylistHandler` for the save) in a running zone:

    * a crowd: many players at one stylist save new looks at the same time, over and over;
    * a flood: one player sends saves as fast as it can.

  Checked: no save is lost or charged twice (each character's credits and stored look), every
  player in the zone is sent every look (ServerEntityVisualUpdate and ServerEntityBoneUpdate),
  and the zone keeps answering (the round trip of a `:player_count` call while the saves run,
  which waits behind whatever the zone has queued).

  Opt-in (`:soak`): `mix test --include soak apps/bezgelor_world/test/bezgelor_world/appearance/stylist_load_test.exs`.
  `STYLIST_LOAD_PLAYERS` and `STYLIST_LOAD_SAVES` change the crowd's size and saves per player.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Characters, Inventory}
  alias BezgelorProtocol.{Customization, PacketWriter}
  alias BezgelorProtocol.CustomizationReference, as: Ref
  alias BezgelorWorld.Handler.{NpcHandler, StylistHandler}
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}

  @moduletag :soak
  @moduletag timeout: 900_000

  # A Human man of faction 167 (the fixture's character), as in StylistTest: the labels of his
  # index, the ones the client sends, each at its first offered value, from the client tables.
  @human_man if(BezgelorData.DataDir.available?(),
               do: Ref.base(Ref.load(), {167, 1, 0}),
               else: []
             )
  @labels Enum.map(@human_man, &elem(&1, 0))
  @values Enum.map(@human_man, &elem(&1, 1))
  # Hair color (label 4) goes back and forth between 1 and 2: each save changes it, 15 gold.
  @hair_price 150_000
  @stylist_pos [1003.0, 10.0, 1000.0]
  @player_pos {1000.0, 10.0, 1000.0}

  setup do
    world_id = 980_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Load"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    zone = {world_id, 1}
    {:ok, zone: zone, stylist: spawn_stylist(zone)}
  end

  defp env_int(name, default) do
    case Integer.parse(System.get_env(name, "")) do
      {n, ""} when n > 0 -> n
      _ -> default
    end
  end

  defp spawn_stylist({world_id, instance_id}) do
    via = Instance.via_tuple(world_id, instance_id)

    :sys.replace_state(via, fn st ->
      {{:ok, _}, zc} =
        Creatures.spawn_dynamic(st.zone_creatures, %{creature_id: 51_913, position: @stylist_pos})

      %{st | zone_creatures: zc}
    end)

    :sys.get_state(via).zone_creatures.creatures
    |> Enum.find_value(fn {guid, cr} -> if cr.entity.creature_id == 51_913, do: guid end)
  end

  # A connection that counts what it is sent, by opcode; `{:counts, from}` asks for them.
  defp connection do
    spawn_link(fn -> count(%{}) end)
  end

  defp count(counts) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, _data}} ->
        count(Map.update(counts, opcode, 1, &(&1 + 1)))

      {:counts, from} ->
        send(from, {:counts, self(), counts}) && count(counts)

      _ ->
        count(counts)
    end
  end

  defp counts(conn) do
    send(conn, {:counts, self()})

    receive do
      {:counts, ^conn, counts} -> counts
    after
      30_000 -> flunk("a connection did not answer")
    end
  end

  # A player in the zone at the stylist, with credits; its connection state after the click.
  defp player(zone, stylist, credits) do
    account = create_account("load")
    character = create_character!(account.id)

    {:ok, _} =
      character.appearance
      |> BezgelorDb.Schema.CharacterAppearance.changeset(%{
        labels: @labels,
        values: @values,
        bones: [],
        visuals: Customization.visuals(1, 0, 167, @labels, @values)
      })
      |> BezgelorDb.Repo.update()

    character = Characters.get_character(account.id, character.id)
    {:ok, _} = Inventory.modify_currency(character.id, :gold, credits)
    guid = EntityId.player(character.id)
    conn = connection()

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 50,
      position: @player_pos,
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    :ok = Instance.enter(zone, entity, character, conn)

    state = %{
      session_data: %{
        account_id: account.id,
        character_id: character.id,
        character: character,
        in_world: true,
        world_id: elem(zone, 0),
        instance_id: 1,
        entity_guid: guid,
        entity: %{position: @player_pos}
      }
    }

    {:ok, state} = NpcHandler.handle(interact(stylist, 69), state)
    %{account: account, character: character, conn: conn, state: state}
  end

  defp interact(unit, type) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(unit)
    |> PacketWriter.write_bits(type, 7)
    |> PacketWriter.to_binary()
  end

  defp save(values) do
    w = PacketWriter.new() |> PacketWriter.write_bits(1, 5) |> PacketWriter.write_bits(0, 2)
    w = PacketWriter.write_bits(w, length(@labels), 32)
    w = Enum.reduce(@labels ++ values, w, &PacketWriter.write_bits(&2, &1, 32))
    w = PacketWriter.write_bits(w, 0, 32)
    w |> PacketWriter.write_bits(0, 1) |> PacketWriter.to_binary()
  end

  defp hair(n),
    do:
      Enum.map(Enum.zip(@labels, @values), fn {l, v} -> if l == 4, do: 1 + rem(n, 2), else: v end)

  # `saves` saves in a row by one player; returns {player, final state, [ms per save]}.
  defp run_saves(player, saves) do
    {state, times} =
      Enum.reduce(1..saves, {player.state, []}, fn n, {state, times} ->
        t = System.monotonic_time(:microsecond)

        state =
          case StylistHandler.handle(save(hair(n)), state) do
            {:reply_multi_world_encrypted, _, state} -> state
            {:ok, state} -> state
          end

        {state, [(System.monotonic_time(:microsecond) - t) / 1000 | times]}
      end)

    {player, state, times}
  end

  # The zone's answer time to a light call, every 20 ms until told to stop: [ms].
  defp probe(zone) do
    parent = self()

    spawn_link(fn ->
      loop = fn loop, acc ->
        receive do
          :stop -> send(parent, {:probe, acc})
        after
          20 ->
            t = System.monotonic_time(:microsecond)

            _ =
              GenServer.call(
                Instance.via_tuple(elem(zone, 0), elem(zone, 1)),
                :player_count,
                30_000
              )

            loop.(loop, [(System.monotonic_time(:microsecond) - t) / 1000 | acc])
        end
      end

      loop.(loop, [])
    end)
  end

  defp stop_probe(pid) do
    send(pid, :stop)

    receive do
      {:probe, times} -> times
    after
      30_000 -> []
    end
  end

  defp pct(list, p) do
    sorted = Enum.sort(list)
    Enum.at(sorted, min(length(sorted) - 1, trunc(length(sorted) * p)), 0.0)
  end

  defp report(label, times, probe_times) do
    IO.puts(
      "\n[#{label}] saves: #{length(times)}, per save p50 #{Float.round(pct(times, 0.5), 1)} ms, " <>
        "p95 #{Float.round(pct(times, 0.95), 1)} ms, max #{Float.round(Enum.max(times, fn -> 0.0 end), 1)} ms; " <>
        "zone answer p50 #{Float.round(pct(probe_times, 0.5), 2)} ms, p95 #{Float.round(pct(probe_times, 0.95), 2)} ms, " <>
        "max #{Float.round(Enum.max(probe_times, fn -> 0.0 end), 1)} ms (#{length(probe_times)} probes)"
    )
  end

  # Wait until every connection has been sent `n` of `opcode`, or the deadline passes.
  defp settled(conns, opcode, n, deadline_ms) do
    counts = Enum.map(conns, &Map.get(counts(&1), opcode, 0))

    cond do
      Enum.all?(counts, &(&1 >= n)) -> counts
      deadline_ms <= 0 -> counts
      true -> Process.sleep(200) && settled(conns, opcode, n, deadline_ms - 200)
    end
  end

  test "a crowd: many players save at one stylist at the same time", %{
    zone: zone,
    stylist: stylist
  } do
    n = env_int("STYLIST_LOAD_PLAYERS", 50)
    saves = env_int("STYLIST_LOAD_SAVES", 20)
    players = for _ <- 1..n, do: player(zone, stylist, 10_000_000)

    before =
      Map.new(players, fn p -> {p.character.id, Inventory.get_currency(p.character.id, :gold)} end)

    # Each connection's count before the saves (entering sends some visual updates already).
    base =
      Map.new(players, fn p ->
        {p.conn, Map.get(counts(p.conn), :server_entity_visual_update, 0)}
      end)

    probe_pid = probe(zone)

    results =
      players
      |> Task.async_stream(&run_saves(&1, saves), max_concurrency: n, timeout: 600_000)
      |> Enum.map(fn {:ok, r} -> r end)

    probe_times = stop_probe(probe_pid)
    times = Enum.flat_map(results, &elem(&1, 2))
    report("crowd #{n} players x #{saves} saves", times, probe_times)

    # Every save stored and charged once.
    for {p, state, _} <- results do
      stored = Characters.get_character(p.account.id, p.character.id)

      assert stored.appearance.values == hair(saves),
             "character #{p.character.id}: last look not stored"

      assert Inventory.get_currency(p.character.id, :gold) ==
               before[p.character.id] - saves * @hair_price

      assert state.session_data.character.appearance.values == hair(saves)
    end

    # Every player was sent every save's look (its own and everyone else's).
    conns = Enum.map(players, & &1.conn)
    expected = n * saves
    sent = settled(conns, :server_entity_visual_update, expected, 120_000)

    for {conn, got} <- Enum.zip(conns, sent) do
      assert got - base[conn] >= expected,
             "a player was sent #{got - base[conn]} of #{expected} visual updates"
    end

    bones = settled(conns, :server_entity_bone_update, expected, 60_000)
    assert Enum.all?(bones, &(&1 >= expected))
    # The zone kept answering: no single wait over 2 s.
    assert Enum.max(probe_times, fn -> 0.0 end) < 2_000
  end

  test "a flood: one player sends saves as fast as it can", %{zone: zone, stylist: stylist} do
    saves = env_int("STYLIST_FLOOD_SAVES", 500)
    # A crowd watching, so every save goes out to many players.
    watchers = for _ <- 1..20, do: player(zone, stylist, 0)
    p = player(zone, stylist, saves * @hair_price + 1)
    gold = Inventory.get_currency(p.character.id, :gold)

    probe_pid = probe(zone)
    {_p, state, times} = run_saves(p, saves)
    probe_times = stop_probe(probe_pid)
    report("flood #{saves} saves, 21 players watching", times, probe_times)

    assert Inventory.get_currency(p.character.id, :gold) == gold - saves * @hair_price
    assert Characters.get_character(p.account.id, p.character.id).appearance.values == hair(saves)
    assert state.session_data.character.appearance.values == hair(saves)

    # The one with nothing left is refused, and nothing is charged.
    left = Inventory.get_currency(p.character.id, :gold)
    assert left < @hair_price
    assert {:ok, _} = StylistHandler.handle(save(hair(saves + 1)), state)
    assert Inventory.get_currency(p.character.id, :gold) == left

    sent = settled(Enum.map(watchers, & &1.conn), :server_entity_visual_update, saves, 120_000)
    assert Enum.all?(sent, &(&1 >= saves))
    assert Enum.max(probe_times, fn -> 0.0 end) < 2_000
  end
end
