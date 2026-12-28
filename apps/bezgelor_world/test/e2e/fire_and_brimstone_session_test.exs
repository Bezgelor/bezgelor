defmodule BezgelorWorld.E2E.FireAndBrimstoneSessionTest do
  @moduledoc """
  "Fire and Brimstone" (5609, GitHub #3959) over a client's session: a Dreg Tent the player burns stays and burns, for
  them alone; with the third the quest is achieved and every tent burns; the fires are there again after a new login.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Accounts
  alias BezgelorProtocol.{ClientOracle, TcpListener}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.Instance

  @world 870
  @quest 5609
  @tent 24_312
  @fire 24_415
  # The kill step counts per mille (`Quest.Info.dynamic?/1`).
  @kills_done 1000
  # The tent of the report (4357).
  @tent_at {-7104.979, -995.6426, -995.4805}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_fire_and_brimstone_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_fire_and_brimstone_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_fire_and_brimstone_listener)}
  end

  test "a burned tent stays and burns for its player alone, and again after a login", %{
    port: port
  } do
    burner = player(:accepted, [0, @kills_done], %{})
    other = player(:accepted, [0, 0], %{})
    client = log_in(port, burner)
    witness = log_in(port, other)
    zone_pid = zone_pid()
    {tent, fires} = units()

    {client, before_use} = TestClient.collect(client, 350)
    {witness, _} = TestClient.collect(witness, 350)
    assert created(before_use, fires) == []

    client =
      TestClient.send_packet(client, :client_activate_unit_cast, Wire.activate_unit(1, tent.guid))

    {client, _} = TestClient.expect(client, :server_quest_objective_update, 15_000)
    {client, after_use} = TestClient.collect(client, 2_000)

    assert created(after_use, fires) == [tent.bit]
    refute destroyed?(after_use, tent.guid)

    if ClientOracle.available?() do
      for {:server_entity_create, payload} <- after_use,
          do: assert(:ok = ClientOracle.accepts?(:server_entity_create, payload))
    end

    {witness, seen} = TestClient.collect(witness, 500)
    assert created(seen, fires) == []

    TestClient.close(client)
    client = log_in(port, burner)
    {client, again} = TestClient.collect(client, 1_500)
    assert created(again, fires) == [tent.bit]
    assert zone_pid() == zone_pid

    TestClient.close(client)
    TestClient.close(witness)
  end

  test "the third tent achieves the quest and every tent in view burns", %{port: port} do
    # Two burned elsewhere in the camp, the kills done.
    [a, b] = Enum.take(other_bits(), 2)

    burner =
      player(:accepted, [2, @kills_done], %{
        0 => Bitwise.bor(Bitwise.bsl(1, a), Bitwise.bsl(1, b))
      })

    client = log_in(port, burner)
    {tent, fires} = units()
    {client, _} = TestClient.collect(client, 350)

    client =
      TestClient.send_packet(client, :client_activate_unit_cast, Wire.activate_unit(1, tent.guid))

    {client, _} = TestClient.expect(client, :server_quest_objective_update, 15_000)
    {client, after_use} = TestClient.collect(client, 2_000)

    assert %{state: 2} = MemoryStore.dump(burner.character.id).quests[@quest]
    lit = created(after_use, fires)
    assert tent.bit in lit
    assert length(lit) > 1
    TestClient.close(client)
  end

  # The record of the use ends after some minutes; the checklist bit stays with the quest.
  test "a tent that burns is not used again, however long ago it was burned", %{port: port} do
    bit = report_bit()
    burner = player(:accepted, [1, @kills_done], %{0 => Bitwise.bsl(1, bit)})
    client = log_in(port, burner)
    {tent, fires} = units()
    {client, seen} = TestClient.collect(client, 1_500)
    assert created(seen, fires) == [bit]

    client =
      TestClient.send_packet(client, :client_activate_unit_cast, Wire.activate_unit(1, tent.guid))

    {client, after_use} = TestClient.collect(client, 3_500)
    assert List.keymember?(after_use, :server_spell_cast_result, 0)
    refute List.keymember?(after_use, :server_spell_start, 0)
    refute List.keymember?(after_use, :server_quest_objective_update, 0)
    assert %{state: 1, objectives: [1 | _]} = MemoryStore.dump(burner.character.id).quests[@quest]
    TestClient.close(client)
  end

  test "who completed the quest before sees the tents burn", %{port: port} do
    client = log_in(port, player(:completed, [3, @kills_done], %{}))
    {_tent, fires} = units()
    {client, seen} = TestClient.collect(client, 1_500)
    assert length(created(seen, fires)) > 1
    TestClient.close(client)
  end

  defp player(state, objectives, checklist) do
    {x, y, z} = @tent_at

    {account, character} =
      account_with_character(%{
        race: 1,
        faction_id: 166,
        world_id: @world,
        world_zone_id: 1325,
        level: 4,
        location_x: x + 1.0,
        location_y: y,
        location_z: z
      })

    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    MemoryStore.save_quest(character.id, %{
      id: @quest,
      state: QuestLog.state(state),
      flags: 0,
      objectives: objectives,
      checklist: checklist,
      reset: nil
    })

    %{account: account, character: character}
  end

  defp zone_pid, do: GenServer.whereis(Instance.via_tuple(@world, 1))

  defp in_view, do: Instance.creatures_in_range({@world, 1}, @tent_at, 400.0, true)

  # The tent of the report, and the checklist index of each fire by its guid.
  defp units do
    creatures = in_view()

    tent =
      Enum.find(creatures, &(&1.entity.creature_id == @tent and &1.entity.position == @tent_at))

    fires =
      for %{entity: %{creature_id: @fire} = e, spawn_def: d} <- creatures,
          into: %{},
          do: {e.guid, d.quest_checklist_idx}

    {%{guid: tent.entity.guid, bit: tent.spawn_def.quest_checklist_idx}, fires}
  end

  defp report_bit, do: hd(for {bit, @tent_at} <- tents(), do: bit)
  defp other_bits, do: for({bit, at} <- tents(), at != @tent_at, do: bit)

  defp tents do
    {:ok, defs, _} = BezgelorWorld.Zone.Creatures.world_spawn_defs(@world)

    for %{creature_id: @tent} = d <- defs do
      [x, y, z] = if is_tuple(d.position), do: Tuple.to_list(d.position), else: d.position
      {d.quest_checklist_idx, {x, y, z}}
    end
  end

  defp created(packets, fires) do
    Enum.sort(
      for {:server_entity_create, <<guid::little-32, _::binary>>} <- packets,
          is_map_key(fires, guid),
          uniq: true,
          do: fires[guid]
    )
  end

  defp destroyed?(packets, guid) do
    Enum.any?(packets, fn
      {:server_entity_destroy, <<^guid::little-32, _::binary>>} -> true
      _ -> false
    end)
  end

  defp log_in(port, %{account: account, character: character}) do
    key = :crypto.strong_rand_bytes(16)
    {:ok, _} = Accounts.update_session_key(account, Base.encode16(key))

    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command, :server_item_add])
      |> TestClient.hello_realm(account.id, key, account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)
      |> TestClient.send_packet(:client_character_select, <<character.id::little-64>>)
      |> TestClient.expect(:server_player_create)
      |> elem(0)
      |> TestClient.send_packet(:client_entered_world, <<0::little-16>>)

    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    client
  end
end
