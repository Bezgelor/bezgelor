defmodule BezgelorWorld.E2E.SupermallOfferRefusalSessionTest do
  @moduledoc """
  The SuperMall is closed in 1.2.7 (live event `supermall` off) while Papa Phineas still shows the offer
  "To the Lofty Outlet": the client builds the offer from his Creature2 row. Accepting it must be refused
  over the wire. A Dominion character in Illium accepting 9829 from Papa Phineas (68648), and an Exile
  character in Thayd accepting 9830 from Papa Phineas (68652), send the client's own ClientQuestAccept
  (location 300, none). Each refusal must leave the quest out of the log, take and give nothing, and send
  the player a line of chat. With the event on, the same accept puts the quest in the log. A GM's
  `/c quest add` is not refused, by design (the tester command goes through `QuestLog.force_accept/2`).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Quests, Realms, WriteBehind}
  alias BezgelorDb.Inventory, as: Stored
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.{LiveEvents, TestClient}
  alias BezgelorWorld.Zone.InstanceSupervisor

  @moduletag timeout: 400_000

  @supermall "supermall"
  @winterfest "winterfest"

  # The words for `:event_closed` (BezgelorWorld.Why.QuestRefusal.text/4), as the player's chat line.
  @closed_line "This quest is not available right now: its event is closed."

  # Papa Phineas and a spot two metres from him, in each capital (world_locations 49200 and 49202).
  @illium %{
    world_id: 22,
    zone: 2196,
    quest: 9829,
    giver: 68_648,
    faction_id: 166,
    position: {-3482.5, -884.964, -991.752}
  }
  @thayd %{
    world_id: 51,
    zone: 4408,
    quest: 9830,
    giver: 68_652,
    faction_id: 167,
    position: {3720.2, -837.912, -1638.79}
  }

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :supermall_offer_refusal_listener
      )

    on_exit(fn -> TcpListener.stop(:supermall_offer_refusal_listener) end)
    {:ok, port: TcpListener.get_port(:supermall_offer_refusal_listener)}
  end

  setup do
    previous_overrides = Application.fetch_env(:bezgelor_world, :live_event_overrides)
    previous_gm = Application.fetch_env(:bezgelor_world, :gm_commands_for_all)
    previous_store = Application.fetch_env(:bezgelor_world, :quest_store)

    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)

    # Papa Phineas stands (winterfest on), the SuperMall is closed: the owner's situation.
    LiveEvents.override(@winterfest, :on)
    LiveEvents.override(@supermall, :off)

    on_exit(fn ->
      restore(:live_event_overrides, previous_overrides)
      restore(:gm_commands_for_all, previous_gm)
      restore(:quest_store, previous_store)

      # World entry starts the capital's zone and nothing stops it: left running, the next test would
      # get it with whatever a third one made of its events.
      for %{world_id: world} <- [@illium, @thayd], do: InstanceSupervisor.stop_instance(world, 1)
    end)

    :ok
  end

  defp restore(key, {:ok, value}), do: Application.put_env(:bezgelor_world, key, value)
  defp restore(key, :error), do: Application.delete_env(:bezgelor_world, key)

  test "Dominion in Illium: accepting To the Lofty Outlet (9829) from Papa Phineas is refused with the SuperMall closed",
       %{port: port} do
    p = player(@illium, level: 10)
    client = enter(port, p)
    before = snapshot(p.character)

    {client, lines, packets} = accept(client, @illium.quest)

    assert_refused(client, p.character, packets, lines, @illium.quest)
    assert snapshot(p.character) == before, "bags, credits or currencies changed on a refused accept"
  end

  test "Exile in Thayd: accepting Lofty Outlet, Exile (9830) from Papa Phineas is refused with the SuperMall closed",
       %{port: port} do
    p = player(@thayd, level: 10)
    client = enter(port, p)
    before = snapshot(p.character)

    {client, lines, packets} = accept(client, @thayd.quest)

    assert_refused(client, p.character, packets, lines, @thayd.quest)
    assert snapshot(p.character) == before, "bags, credits or currencies changed on a refused accept"
  end

  test "control: with the SuperMall open the same Dominion accept puts 9829 in the log", %{port: port} do
    LiveEvents.override(@supermall, :on)

    p = player(@illium, level: 10)
    client = enter(port, p)
    before = snapshot(p.character)

    {client, lines, packets} = accept(client, @illium.quest)

    assert Enum.any?(packets, &match?({:server_quest_state_change, _}, &1)),
           "quest 9829 was not accepted with the SuperMall open (the accept path is broken)"

    refute Enum.any?(lines, &(&1 == @closed_line))
    WriteBehind.flush(p.character.id)
    assert Quests.get_quest(p.character.id, @illium.quest), "quest 9829 is not in the log with the SuperMall open"
    TestClient.close(client)
  end

  test "a GM's /c quest add 9829 with the SuperMall closed is not refused (tester command, by design)", %{
    port: port
  } do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    p = player(@illium, level: 10)
    client = enter(port, p)

    {client, lines, _packets} = slash(client, "quest add #{@illium.quest}")
    refute Enum.any?(lines, &(&1 == @closed_line)), "the GM add was refused: #{inspect(lines)}"

    WriteBehind.flush(p.character.id)
    assert Quests.get_quest(p.character.id, @illium.quest)
    TestClient.close(client)
  end

  # -- the checks ------------------------------------------------------------------------------

  defp assert_refused(client, character, packets, lines, quest_id) do
    if Enum.any?(packets, &match?({:server_quest_state_change, _}, &1)),
      do: flunk("quest #{quest_id} was accepted (a state change was sent) with the SuperMall closed")

    # Nothing in the log: the write-behind queue is flushed first, so a late write cannot hide one.
    WriteBehind.flush(character.id)

    if Quests.get_quest(character.id, quest_id),
      do: flunk("quest #{quest_id} is in the log with the SuperMall closed")

    refute Quests.has_completed?(character.id, quest_id)

    # The player is answered: exactly one refusal line, the general one.
    assert [line] = Enum.filter(lines, &(&1 == @closed_line)),
           "no refusal line for quest #{quest_id}: chat was #{inspect(lines)}"

    assert line == @closed_line
    TestClient.close(client)
  end

  # Bags, credits and every currency (ColdCash, type 9, among them), as they are before and after.
  defp snapshot(character) do
    %{
      items:
        character.id
        |> Stored.get_items()
        |> Enum.map(&{&1.item_id, &1.container_type, &1.bag_index, &1.slot, &1.quantity})
        |> Enum.sort(),
      currencies: Stored.get_currencies(character.id)
    }
  end

  # -- a headless client (as the tester replication test) ---------------------------------------

  defp player(%{world_id: world, zone: zone, faction_id: faction, position: position}, opts) do
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {x, y, z} = position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Mall" <> Integer.to_string(System.unique_integer([:positive])),
        sex: 0,
        race: 1,
        class: 1,
        level: Keyword.fetch!(opts, :level),
        faction_id: faction,
        world_id: world,
        world_zone_id: zone,
        location_x: x,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character, zone: zone}
  end

  # Entering the world, as the client does (a connection the server drops while the previous zone winds
  # down is made again once).
  defp enter(port, p, tries \\ 2) do
    enter_once(port, p)
  rescue
    error in ExUnit.AssertionError ->
      if tries > 1 do
        Process.sleep(1_500)
        enter(port, p, tries - 1)
      else
        reraise error, __STACKTRACE__
      end
  end

  defp enter_once(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select = PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)

    client = TestClient.send_packet(client, :client_entered_world, <<p.zone::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    {client, _} = TestClient.collect(client, 1_000)
    TestClient.clear(client)
  end

  # ClientQuestAccept as the client sends it at a giver: ItemLocation (9 bits, 300 = none), bag index
  # u32, QuestId 15 bits. Returns the chat lines the server sent back, and every packet.
  defp accept(client, quest_id) do
    packet =
      PacketWriter.new()
      |> PacketWriter.write_bits(300, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(quest_id, 15)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_quest_accept, packet)
    {client, packets} = collect_chat(client, 3_000)
    {TestClient.clear(client), chat_lines(packets), packets}
  end

  # `/c <text>` as the client types it (ClientCheat).
  defp slash(client, text) do
    payload = PacketWriter.new() |> PacketWriter.write_wide_string(text) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_cheat, payload)
    {client, packets} = collect_chat(client, 2_500)
    {TestClient.clear(client), chat_lines(packets), packets}
  end

  defp collect_chat(client, max_ms) do
    collect_until_chat(client, System.monotonic_time(:millisecond) + max_ms)
  end

  # The time the client itself takes to check what came (a teleport brings hundreds of packets) is not the server's:
  # the deadline moves by it, or the reply lies unread behind them when it has passed.
  defp collect_until_chat(client, deadline) do
    started = System.monotonic_time(:millisecond)
    {client, packets} = TestClient.collect(client, 300)
    deadline = deadline + max(0, System.monotonic_time(:millisecond) - started - 300)

    cond do
      Enum.any?(packets, &match?({:server_chat, _}, &1)) -> TestClient.collect(client, 400)
      System.monotonic_time(:millisecond) >= deadline -> {client, packets}
      true -> collect_until_chat(client, deadline)
    end
  end

  # The system lines in `packets`, as text (ServerChat layout).
  defp chat_lines(packets) do
    for {:server_chat, payload} <- packets do
      {:ok, _channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
      {:ok, _id, r} = PacketReader.read_bits(r, 64)
      {:ok, _flags, r} = PacketReader.read_bits(r, 3)
      {:ok, _realm, r} = PacketReader.read_bits(r, 14)
      {:ok, _from, r} = PacketReader.read_bits(r, 64)
      {:ok, _name, r} = PacketReader.read_wide_string(r)
      {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
      {:ok, _presence, r} = PacketReader.read_bits(r, 3)
      {:ok, text, _r} = PacketReader.read_wide_string(r)
      text
    end
  end
end
