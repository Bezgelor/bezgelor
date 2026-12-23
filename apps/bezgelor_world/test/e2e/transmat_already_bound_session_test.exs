defmodule BezgelorWorld.E2E.TransmatAlreadyBoundSessionTest do
  @moduledoc """
  The Transmat step of a town tour with the headless client (every packet the server sends is
  checked by the real client's parser), for a player bound at the terminal before the step could
  count (report 701; `BezgelorWorld.Zone.PlayerQuests.credit_bound_terminal/1`):

    * bound already (before the quest, or while the steps before it were open): the step is done
      at the next login;
    * a bind while an earlier sequential step is open credits nothing yet.

  Bloodfire Village (Deradune, world 22): its Transmat Terminal (Creature2 10817, bind point 8,
  Dominion). Quest 9875 "Bloodfire Village Amenities": its last objective, 18910 (ActivateEntity,
  TargetGroup 8393 = creature 10817, sequential), is binding there.
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.{Accounts, CharacterServices, Characters, Realms, Repo}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.TestClient

  @moduletag :database
  @moduletag timeout: 600_000

  @terminal {-5598.124, -983.4636, -782.9216}
  @far {-5568.0, -983.4, -782.9}
  @quest 9875
  @index 4
  @bind_point 8

  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    # The script index is built on the first zone load (seconds); build it once here so a test's
    # world entry does not pay for it.
    BezgelorWorld.Script.Registry.all()

    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_transmat_bound_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_transmat_bound_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_transmat_bound_listener)}
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    :ok
  end

  defp player(position, objectives) do
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {x, y, z} = position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Tmb#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 6,
        faction_id: 166,
        world_id: 22,
        world_zone_id: 1215,
        location_x: x,
        location_y: y,
        location_z: z
      })

    # Quest 9875 accepted, in the tests' quest store (BezgelorWorld.Quest.MemoryStore).
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    :ok =
      MemoryStore.save_quest(character.id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

    %{account: account, email: email, session_key: session_key, character: character, zone: 1215}
  end

  # Enter the world; the packets of the entry.
  defp enter(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle(@unchecked)
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(TestClient.clear(client), :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    client = TestClient.send_packet(client, :client_entered_world, <<p.zone::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, packets} = TestClient.collect(client, 500)
    {TestClient.clear(client), packets}
  end

  defp unit(position, creature_id) do
    BezgelorWorld.Zone.Instance.creatures_in_range({22, 1}, position, 25.0)
    |> Enum.find(&(&1.entity.creature_id == creature_id))
    |> case do
      nil -> flunk("creature #{creature_id} not near #{inspect(position)}")
      creature -> creature.entity.guid
    end
  end

  defp quest(p) do
    guid = BezgelorCore.EntityId.player(p.character.id)
    {:ok, snap} = BezgelorWorld.Zone.Instance.command_snapshot({22, 1}, guid, nil)
    assert %{} = quest = snap.unit.quests.quests[@quest], "quest #{@quest} not in the log"
    quest
  end

  defp progress(p), do: Enum.at(quest(p).objectives, @index)

  test "a player already bound at the terminal gets the step at the next login", ctx do
    p = player(@far, [1, 1, 1, 1, 0])
    :ok = CharacterServices.set_bind_point(p.character.id, @bind_point)
    {client, entry} = enter(ctx.port, p)

    assert progress(p) == 1
    # It was the last objective: the quest is ready to hand in (Achieved), and the client is told.
    assert quest(p).state == 2
    assert Enum.any?(entry, fn {op, _} -> op == :server_quest_objective_update end)
    assert Enum.any?(entry, fn {op, _} -> op == :server_quest_state_change end)
    TestClient.close(client)
  end

  # Bound while an earlier sequential step (the mailbox, index 2) is open: nothing counts yet.
  test "a bind before the earlier steps are done credits nothing yet", ctx do
    p = player(@terminal, [1, 1, 0, 1, 0])
    {client, _} = enter(ctx.port, p)
    terminal = unit(@terminal, 10_817)

    client = BezgelorWorld.BindWindow.bind(client, terminal)

    {client, bind} = TestClient.expect(client, :server_bind_point)
    assert <<@bind_point::little-16>> = bind
    {client, packets} = TestClient.collect(client, 1_500)
    refute Enum.any?(packets, fn {op, _} -> op == :server_quest_objective_update end)
    assert quest(p).objectives == [1, 1, 0, 1, 0]
    assert CharacterServices.get(p.character.id).bind_point_id == @bind_point
    TestClient.close(client)
  end
end
