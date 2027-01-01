defmodule BezgelorWorld.E2E.WoodhavenTransmatBoundSessionTest do
  @moduledoc """
  Report 321 (Celestion): after binding at the Transmat Terminal, the terminal could not be used
  for the quest any more. The quest in Celestion with a terminal step is "Touring Woodhaven" (9087,
  Exile): its objective 16461 "Select the Woodhaven Transmat Terminal" (index 4, ActivateEntity,
  sequential, TargetGroup 8177) on terminal 31058, bind point 43. Its step 3 is 18906, "Talk to the
  Rented Mount Vendor" (TalkTo 68601).

  A bind is the terminal's use for that step (`BezgelorWorld.Handler.BindHandler`). A player who
  bound while the steps before it were open, or bound in an earlier session, has nothing left to do
  at the terminal: the step counts as soon as it can progress
  (`BezgelorWorld.Zone.PlayerQuests.credit_bound_terminal/1`), and a second bind there is still
  accepted.

  With the headless client (every packet the server sends is checked by the real client's parser).
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.{Accounts, CharacterServices, Characters, Realms, Repo}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.TestClient

  @moduletag :database
  @moduletag timeout: 600_000

  @world 51
  @zone 1557
  @terminal {1065.947, -950.287, -2486.33}
  @far {1090.0, -950.0, -2486.3}
  @terminal_creature 31_058
  @quest 9087
  @index 4
  @bind_point 43
  @exile 167
  # 18906: TalkTo the Rented Mount Vendor 68601 (QuestObjectiveType 3)
  @talk_to 3
  @mount_vendor 68_601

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
        name: :e2e_woodhaven_transmat_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_woodhaven_transmat_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_woodhaven_transmat_listener)}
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
        name: "Wtb#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 7,
        faction_id: @exile,
        world_id: @world,
        world_zone_id: @zone,
        location_x: x,
        location_y: y,
        location_z: z
      })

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

    %{account: account, email: email, session_key: session_key, character: character}
  end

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
    client = TestClient.send_packet(client, :client_entered_world, <<@zone::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, packets} = TestClient.collect(client, 500)
    {TestClient.clear(client), packets}
  end

  defp terminal do
    BezgelorWorld.Zone.Instance.creatures_in_range({@world, 1}, @terminal, 25.0)
    |> Enum.find(&(&1.entity.creature_id == @terminal_creature))
    |> case do
      nil -> flunk("terminal #{@terminal_creature} not near #{inspect(@terminal)}")
      creature -> creature.entity.guid
    end
  end

  defp bind(client), do: BezgelorWorld.BindWindow.bind(client, terminal())

  defp guid(p), do: BezgelorCore.EntityId.player(p.character.id)

  defp quest(p) do
    {:ok, snap} = BezgelorWorld.Zone.Instance.command_snapshot({@world, 1}, guid(p), nil)
    assert %{} = quest = snap.unit.quests.quests[@quest], "quest #{@quest} not in the log"
    quest
  end

  test "bound before the mount vendor step: the terminal step counts once it is done", ctx do
    p = player(@terminal, [1, 1, 1, 0, 0, 1])
    {client, _} = enter(ctx.port, p)

    # The bind, before the step can count: accepted, nothing credited yet.
    client = bind(client)
    {client, bound} = TestClient.expect(client, :server_bind_point)
    assert <<@bind_point::little-16>> = bound
    {client, packets} = TestClient.collect(client, 1_500)
    refute Enum.any?(packets, fn {op, _} -> op == :server_quest_objective_update end)
    assert quest(p).objectives == [1, 1, 1, 0, 0, 1]

    # The mount vendor step is done: the terminal step follows, with no second use of the terminal.
    BezgelorWorld.Zone.Instance.quest_objective({@world, 1}, guid(p), @talk_to, @mount_vendor)
    BezgelorWorld.TestHelpers.wait_until(fn -> quest(p).state == 2 end, 5_000)
    assert quest(p).objectives == [1, 1, 1, 1, 1, 1]
    TestClient.close(client)
  end

  test "bound in an earlier session: the step counts at login; the terminal still binds", ctx do
    p = player(@far, [1, 1, 1, 1, 0, 1])
    :ok = CharacterServices.set_bind_point(p.character.id, @bind_point)
    {client, entry} = enter(ctx.port, p)

    assert Enum.at(quest(p).objectives, @index) == 1
    assert quest(p).state == 2
    assert Enum.any?(entry, fn {op, _} -> op == :server_quest_objective_update end)
    assert Enum.any?(entry, fn {op, _} -> op == :server_quest_state_change end)
    TestClient.close(client)

    # At the terminal, the same bind is accepted again.
    p2 = player(@terminal, [1, 1, 1, 1, 0, 1])
    :ok = CharacterServices.set_bind_point(p2.character.id, @bind_point)
    {client, _} = enter(ctx.port, p2)
    assert quest(p2).state == 2
    client = bind(client)
    {client, bound} = TestClient.expect(client, :server_bind_point)
    assert <<@bind_point::little-16>> = bound
    assert CharacterServices.get(p2.character.id).bind_point_id == @bind_point
    TestClient.close(client)
  end
end
