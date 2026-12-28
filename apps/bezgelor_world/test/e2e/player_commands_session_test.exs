defmodule BezgelorWorld.E2E.PlayerCommandsSessionTest do
  @moduledoc """
  The four commands every player can use, in one session of a headless client over the real
  protocol, with every server packet checked by the client oracle (docs/design/player-commands.md):

    * `!progress` says how far along Northern Wilds is, and closes with the `!remember` line;
    * `!remember quest` lists the quests, a number picks one, the memory is stored with the
      quest, the zone and the position (and no chat, e-mail or address);
    * `!why` lists what is blocked nearby, `!why <quest name>` says what is left to do on a quest
      that cannot be handed in;
    * `!stuck`: a move cancels the wait; left alone, the player is moved (ServerChangeWorld and the
      whole map-entry sequence go through the oracle), `player.unstuck` records both ends, and a
      second `!stuck` is told about the cooldown.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, PlayerMemories, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 300_000

  @position {4150.8, -724.1, -5382.8}
  @quest_id 3480

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_commands_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_commands_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_commands_listener)}
  end

  setup do
    previous_stuck = Application.get_env(:bezgelor_world, :stuck)
    previous_memories = Application.get_env(:bezgelor_world, :memories)
    Application.put_env(:bezgelor_world, :stuck, wait_ms: 2_000)
    Application.put_env(:bezgelor_world, :memories, min_gap_s: 0, max_per_hour: 10)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :stuck, previous_stuck || [])
      Application.put_env(:bezgelor_world, :memories, previous_memories || [])
      BezgelorWorld.TestHelpers.stop_all_instances()
    end)

    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Commander#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, account: account, email: email, session_key: session_key, character: character}
  end

  defp log_in(ctx) do
    ctx.port
    |> TestClient.connect()
    |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  defp enter_world(client, character) do
    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  defp chat(client, text) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(text)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_chat, payload)
  end

  # The system lines the server sent since the last clear, as text (ServerChat layout).
  defp chat_lines(client, wait_ms \\ 1_500) do
    {client, packets} = TestClient.collect(client, wait_ms)

    lines =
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

    {TestClient.clear(client), lines}
  end

  defp say(client, text), do: client |> chat(text) |> chat_lines()

  # What the stock client sends for "/c <text>": ClientCheat, one wide string (the text after "/c").
  defp slash(client, text) do
    payload = PacketWriter.new() |> PacketWriter.write_wide_string(text) |> PacketWriter.to_binary()
    client |> TestClient.send_packet(:client_cheat, payload) |> chat_lines()
  end

  test "!progress, !remember, !why and !stuck in one session", ctx do
    Bezgelor.Events.TestHelpers.subscribe([:memory_recorded, :player_unstuck, :stuck_cancelled, :why_asked, :guess_asked])
    guid = EntityId.player(ctx.character.id)
    client = ctx |> log_in() |> enter_world(ctx.character)

    # -- !progress ---------------------------------------------------------------------------
    {client, lines} = say(client, "!progress")
    assert Enum.any?(lines, &(&1 =~ "You are in Northern Wilds: ")), inspect(lines)
    assert List.last(lines) == "Remember something different? /c remember <what you remember>"
    assert_receive {:event, :guess_asked, %{scope: :zone}}, 2_000

    {client, lines} = say(client, "!progress help")
    assert Enum.any?(lines, &(&1 =~ "/c remember"))
    refute Enum.any?(lines, &(&1 =~ "/c guess"))

    # -- !remember ---------------------------------------------------------------------------
    accept =
      PacketWriter.new()
      |> PacketWriter.write_bits(300, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(@quest_id, 15)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_quest_accept, accept)
    {client, _} = TestClient.expect(client, :server_quest_state_change)
    client = TestClient.clear(client)

    {client, lines} = say(client, "!remember")
    assert Enum.any?(lines, &(&1 =~ "/c remember <what you remember>"))

    {client, lines} = say(client, "!remember quest")
    assert Enum.any?(lines, &(&1 =~ "1. Reporting for Duty"))
    {client, lines} = say(client, "!remember quest 1")
    assert Enum.any?(lines, &(&1 =~ "Reporting for Duty"))

    {client, lines} = say(client, "!remember The first quest in the Wilds sent you to Durek, and the yetis hit harder")
    assert Enum.any?(lines, &(&1 =~ "Thank you! Your memory (number"))
    assert Enum.any?(lines, &(&1 =~ "checked against other sources"))
    assert_receive {:event, :memory_recorded, %{quest_id: @quest_id}}, 2_000

    [memory] = PlayerMemories.list_for_account(ctx.account.id)
    assert memory.text =~ "yetis hit harder"
    assert memory.quest_id == @quest_id
    assert memory.world_id == 426
    assert memory.context["quest"]["title"] == "Reporting for Duty"
    assert [_, _, _] = memory.context["position"]
    refute Jason.encode!(memory.context) =~ ctx.email

    # -- !why --------------------------------------------------------------------------------
    {client, lines} = say(client, "!why")
    assert lines != []
    assert_receive {:event, :why_asked, %{about: about}}, 2_000
    assert about in [:quest, :nothing_found, :target]

    {client, lines} = say(client, "!why Reporting for Duty")
    assert Enum.any?(lines, &(&1 =~ "'Reporting for Duty' cannot be handed in yet. Still to do:")), inspect(lines)
    assert_receive {:event, :why_asked, %{about: :quest, answer: :blocked, quest_id: @quest_id}}, 2_000

    {client, lines} = say(client, "!why zzzz not a thing")
    assert Enum.any?(lines, &(&1 =~ "could not find"))

    # -- !stuck: moving cancels it -----------------------------------------------------------------
    key = {426, 1}
    {client, lines} = say(client, "!stuck")
    assert Enum.any?(lines, &(&1 =~ "Hold still for 2 seconds"))
    {x, y, z} = @position
    Instance.player_moved(key, guid, {x + 30.0, y, z}, nil)
    {client, lines} = chat_lines(client, 800)
    assert Enum.any?(lines, &(&1 =~ "You moved, so /c stuck was cancelled"))
    assert_receive {:event, :stuck_cancelled, %{reason: :moved}}, 2_000
    Instance.player_moved(key, guid, @position, nil)

    # -- !stuck: left alone, the player is moved --------------------------------------------------
    client = TestClient.clear(client)
    {client, lines} = say(client, "!stuck")
    assert Enum.any?(lines, &(&1 =~ "Hold still for 2 seconds"))

    # Within the open world: moved in place behind a loading screen, no world change.
    {client, packets} = TestClient.collect(client, 4_500)
    assert Enum.any?(packets, fn {op, _} -> op == :server_loading_screen end), "no ServerLoadingScreen after the wait"
    refute Enum.any?(packets, fn {op, _} -> op == :server_change_world end)
    client = TestClient.clear(client)

    assert_receive {:event, :player_unstuck, e}, 2_000
    assert e.character_id == ctx.character.id
    assert {e.from_x, e.from_y, e.from_z} == {Float.round(x, 1), Float.round(y, 1), Float.round(z, 1)}
    assert e.from_world_id == 426 and e.to_world_id == 426
    assert e.destination in [:resurrection_point, :bind_point, :zone_entry]

    # -- !stuck again: the cooldown ----------------------------------------------------------------
    {client, lines} = say(client, "!stuck")
    assert Enum.any?(lines, &(&1 =~ "is not ready yet. You can use it again in"))

    {client, lines} = say(client, "!stuck help")
    assert Enum.any?(lines, &(&1 =~ "Stuck in the scenery?"))

    TestClient.close(client)
  end

  test "/c (ClientCheat) runs the same commands as !, and /c teleport transmat Thayd moves the player", ctx do
    Bezgelor.Events.TestHelpers.subscribe([:guess_asked, :gm_command])
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)
    client = ctx |> log_in() |> enter_world(ctx.character)

    # A player command: the same answer as !progress, and the closing line names /c remember.
    {client, lines} = slash(client, "progress")
    assert Enum.any?(lines, &(&1 =~ "You are in Northern Wilds: ")), inspect(lines)
    assert List.last(lines) == "Remember something different? /c remember <what you remember>"
    assert_receive {:event, :guess_asked, %{scope: :zone}}, 2_000

    # "/c" alone lists the player commands; "/c !stuck help" tolerates the old prefix.
    {client, lines} = slash(client, "")
    assert Enum.any?(lines, &(&1 =~ "/c stuck")), inspect(lines)
    {client, lines} = slash(client, "!stuck help")
    assert Enum.any?(lines, &(&1 =~ "Stuck in the scenery?")), inspect(lines)

    # A GM command, recorded as such with how it was typed, and the move it makes (Thayd, world 51).
    client = TestClient.send_packet(client, :client_cheat, PacketWriter.new() |> PacketWriter.write_wide_string("teleport transmat Thayd") |> PacketWriter.to_binary())
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == 51
    assert_receive {:event, :gm_command, %{command: "teleport", allowed: true, via: :slash}}, 2_000
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)

    TestClient.close(client)
  end

  test "!stuck in a dungeon takes the player to the instance's start, not out of it", ctx do
    Bezgelor.Events.TestHelpers.subscribe([:player_unstuck])
    # (Only to get into the dungeon with a GM command; the four commands themselves need no GM rights.)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)
    client = ctx |> log_in() |> enter_world(ctx.character)

    # Into Stormtalon's Lair (world 382).
    client = chat(client, "!instance enter 382")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == 382
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    [instance] = Enum.filter(BezgelorWorld.Instances.list(), &(&1.world_id == 382))
    start = BezgelorData.Instances.start(BezgelorData.Instances.for_world(382))
    {sx, sy, sz} = start.position

    # Somewhere else in the dungeon, then ask.
    guid = EntityId.player(ctx.character.id)
    Instance.player_moved(instance.key, guid, {sx + 60.0, sy, sz}, nil)
    {client, lines} = say(client, "!stuck")
    assert Enum.any?(lines, &(&1 =~ "Hold still for 2 seconds"))

    {client, packets} = TestClient.collect(client, 4_500)
    assert Enum.any?(packets, fn {op, _} -> op == :server_change_world end), "no ServerChangeWorld after the wait"
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)

    assert_receive {:event, :player_unstuck, e}, 2_000
    assert e.destination == :instance_start
    assert e.from_world_id == 382 and e.to_world_id == 382
    assert {e.to_x, e.to_y, e.to_z} == {Float.round(sx, 1), Float.round(sy, 1), Float.round(sz, 1)}

    TestClient.close(client)
  end
end
