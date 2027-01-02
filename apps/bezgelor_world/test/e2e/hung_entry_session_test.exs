defmodule BezgelorWorld.E2E.HungEntrySessionTest do
  @moduledoc """
  A zone that hangs while it takes a player in (`BezgelorWorld.Zone.Admission`): the login fails after a while, the
  account can play again, and once the zone goes on it keeps nothing of the player.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.{ClientMessages, TcpListener}
  alias BezgelorWorld.{GroupRun, Progress, TestClient, WorldManager}
  alias BezgelorWorld.Zone.Admission

  @moduletag :capture_log
  @moduletag timeout: 600_000

  @world 426
  # Thayd, on the continent (world, zone, place)
  @elsewhere {51, 4408, {3717.6, -837.912, -1638.79}}
  # Of `Zone.Instance`, for the whole entry
  @entry_ms 10_000

  defmodule HangingQuests do
    @moduledoc "The quest store, whose `load/1` does not come back in a zone for the player named in `:hanging_entry`."
    @behaviour BezgelorWorld.Quest.Store

    @impl true
    def load(id) do
      with {^id, test} <- Application.get_env(:bezgelor_world, :hanging_entry),
           [_ | _] <- Registry.keys(BezgelorWorld.ZoneRegistry, self()) do
        send(test, {:hangs, self()})

        receive do
          :go_on -> :ok
        end
      end

      store().load(id)
    end

    @impl true
    def save_quest(id, quest), do: store().save_quest(id, quest)
    @impl true
    def delete_quest(id, quest), do: store().delete_quest(id, quest)
    @impl true
    def complete_quest(id, quest), do: store().complete_quest(id, quest)
    @impl true
    def save_experience(id, total, level, rest),
      do: store().save_experience(id, total, level, rest)

    @impl true
    def add_currency(id, currency, amount), do: store().add_currency(id, currency, amount)

    @impl true
    def add_account_currency(id, currency, amount, details),
      do: store().add_account_currency(id, currency, amount, details)

    defp store, do: Application.fetch_env!(:bezgelor_world, :hanging_entry_store)
  end

  setup do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_hung_entry_listener
      )

    store = BezgelorWorld.Quest.Store.impl()
    before = Application.get_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :hanging_entry_store, store)

    on_exit(fn ->
      if before,
        do: Application.put_env(:bezgelor_world, :quest_store, before),
        else: Application.delete_env(:bezgelor_world, :quest_store)

      for key <- [:hanging_entry, :hanging_entry_store, :admission_answer_ms],
          do: Application.delete_env(:bezgelor_world, key)

      TcpListener.stop(:e2e_hung_entry_listener)
      BezgelorWorld.TestHelpers.stop_all_instances()
    end)

    {:ok, port: TcpListener.get_port(:e2e_hung_entry_listener)}
  end

  defp loading(port, p) do
    port
    |> TestClient.connect()
    |> TestClient.oracle_sample(3, 25)
    |> TestClient.skip_oracle([:server_item_add])
    |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
    |> TestClient.send_packet(
      :client_character_select,
      ClientMessages.character_select(p.character.id)
    )
    |> TestClient.expect(:server_player_create, 60_000)
    |> elem(0)
  end

  defp holds?(zone, p) do
    state = :sys.get_state(zone, 60_000)
    guid = EntityId.player(p.character.id)

    Map.has_key?(state.entities, guid) or Map.has_key?(state.player_info, guid) or
      MapSet.member?(state.players, guid)
  end

  test "the login ends, the account plays on, and the zone keeps nothing of the player", %{
    port: port
  } do
    p = GroupRun.player("Halfway", 1, 1, 10)
    {world, zone_id, {x, y, z}} = @elsewhere

    alt = %{
      p
      | character:
          create_character!(p.account.id, %{
            level: 10,
            world_id: world,
            world_zone_id: zone_id,
            location_x: x,
            location_y: y,
            location_z: z
          })
    }

    Application.put_env(:bezgelor_world, :admission_answer_ms, 1_000)
    Application.put_env(:bezgelor_world, :hanging_entry, {p.character.id, self()})
    Application.put_env(:bezgelor_world, :quest_store, HangingQuests)

    client = loading(port, p)
    [connection] = selected(p)
    down = Process.monitor(connection)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    assert_receive {:hangs, zone}, 120_000
    assert [{@world, 1}] = Registry.keys(BezgelorWorld.ZoneRegistry, zone)

    # The client is told that the connection to the world is lost, and the connection is gone with what it held.
    {client, _} = TestClient.expect(client, :server_force_kick, @entry_ms + 6_000)
    assert TestClient.closed_by_server?(client, 10_000)
    assert_receive {:DOWN, ^down, :process, ^connection, _}, 10_000

    # The zone still hangs, and another character of the account plays.
    other = GroupRun.enter(port, alt)
    TestClient.close(other)
    refute_received {:hangs, _}

    Application.delete_env(:bezgelor_world, :hanging_entry)
    send(zone, :go_on)
    wait_until(fn -> not holds?(zone, p) end, 10_000)
    Process.sleep(500)
    refute holds?(zone, p)
    assert WorldManager.get_session_by_character(p.character.id) == nil

    # And the player comes in as if nothing had been.
    again = GroupRun.enter(port, p)
    assert holds?(zone, p)
    TestClient.close(again)
    wait_until(fn -> not holds?(zone, p) end, 10_000)
  end

  defp selected(p) do
    for {{:selection, account, id}, pid, _, _, _} <- :ets.tab2list(WorldManager.MapEntries),
        account == p.account.id and id == p.character.id,
        do: pid
  end

  # -- the three places where a zone is waited for ----------------------------------------------------------------------

  defmodule Zone do
    @moduledoc """
    Answers an entry as a zone does, up to the message named `hangs_at`, which it takes and never answers. The caller is
    sent the gate of the login then.
    """
    use GenServer

    def start(hangs_at, name \\ nil),
      do: GenServer.start(__MODULE__, hangs_at, if(name, do: [name: name], else: []))

    @impl true
    def init(hangs_at), do: {:ok, hangs_at}

    @impl true
    def handle_call({:enter, _, %{prepare_login: _}, _, _, _, _}, _from, at),
      do: {:reply, :ready, at}

    def handle_call({:check_visit, _, _, _}, _from, at), do: {:reply, :present, at}

    def handle_call({:enter, _, _, _, _, _, _, %{handover: true}}, _from, at),
      do: {:reply, :drain, at}

    def handle_call({:enter, _, _, _, _, _, _, guard}, from, :enter = at),
      do: take(guard, from, at)

    def handle_call({:leave_visit, _, _, _, guard}, from, :leave = at), do: take(guard, from, at)

    def handle_call({:leave_visit, _, _, _, guard}, _from, at) do
      :ok = :atomics.put(guard.gate, 1, 1)
      with {:slow, ms} <- at, do: Process.sleep(ms)
      {:reply, {:retired, nil}, at}
    end

    # (the gate is open since the old unit went)
    def handle_call({:install_login, _, guard}, from, :install = at), do: take(guard, from, at)

    defp take(guard, {caller, _}, at) do
      :ok = :atomics.put(guard.gate, 1, 1)
      send(caller, {:gate, guard.gate})
      {:noreply, at}
    end
  end

  # What a login gets whose zone, or the one its character still stands in, hangs at `at`.
  defp login(at, old_at \\ nil, answer_ms \\ 300) do
    Application.put_env(:bezgelor_world, :admission_answer_ms, answer_ms)
    p = GroupRun.player("Placed", 1, 1, 10)
    world = 976_000 + System.unique_integer([:positive])
    {:ok, zone} = Zone.start(at)

    {:ok, old} =
      Zone.start(old_at || at, {:via, Registry, {BezgelorWorld.ZoneRegistry, {world, 2}, 0}})

    # (where the character still stands)
    if at != :enter do
      WorldManager.track_entry(:visit, %{
        account_id: p.account.id,
        character_id: p.character.id,
        character: %{id: p.character.id},
        spawn_location: %{world_id: world},
        instance_id: 2,
        map_entry_ref: make_ref()
      })
    end

    session = %{account_id: p.account.id, character_id: p.character.id, map_entry_ref: make_ref()}
    entity = %{guid: EntityId.player(p.character.id)}
    started = System.monotonic_time(:millisecond)
    result = Admission.enter(zone, {world, 1}, entity, p.character, session, %{}, 2_000)
    took = System.monotonic_time(:millisecond) - started
    Progress.stop(p.character.id)
    for pid <- [zone, old], do: Process.exit(pid, :kill)
    assert took < 2_000 + answer_ms + 1_500
    {result, took}
  end

  # (the gate is all it looks at: `Admission` shuts it as it gives up)
  test "an install that a zone comes to after the gate is shut does nothing" do
    gate = :atomics.new(1, [])
    :atomics.put(gate, 1, 2)
    guard = %{zone: self(), gate: gate, tracker: self()}
    request = {:enter, %{guid: 1}, %{}, self(), %{}, make_ref(), %{}}

    assert {:reply, {:error, :login_cancelled}, :unchanged} =
             BezgelorWorld.Zone.Instance.handle_call(
               {:install_login, request, guard},
               {self(), make_ref()},
               :unchanged
             )
  end

  for {at, what} <- [
        enter: "takes the player in",
        leave: "lets the character's old unit go",
        install: "takes the player over from another zone"
      ] do
    test "a zone that hangs as it #{what} is given up", _ctx do
      assert {{:error, :timeout}, _} = login(unquote(at))
      # What it comes to later finds the gate shut (the test above).
      assert_received {:gate, gate}
      assert :atomics.get(gate, 1) == 2
    end
  end

  # The entry's time is 2 s and the answer's 3 s more: the old zone uses up 3.5 s of the five, the new one has the rest.
  test "the two zones of a login share the time for the answer" do
    assert {{:error, :timeout}, took} = login(:install, {:slow, 3_500}, 3_000)
    assert took >= 4_900
    assert took < 6_000
  end
end
