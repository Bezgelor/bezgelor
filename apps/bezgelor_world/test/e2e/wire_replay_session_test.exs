defmodule BezgelorWorld.E2E.WireReplaySessionTest do
  @moduledoc """
  Record a session through the real world listener (log in, list the characters, enter
  the world) and play its client side again (`BezgelorWorld.WireRecording`,
  `BezgelorWorld.WireReplay`, stage 1 of docs/design/replayable-sessions.md): the
  server's replies match the recording apart from the masked fields, a planted change in
  what the server says fails the replay, and no secret is ever written.
  """
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database
  @moduletag :tmp_dir
  @moduletag timeout: 180_000

  alias BezgelorDb.{Accounts, Characters, Notices, Realms, Repo}
  alias BezgelorDb.Schema.{Character, Notice}

  import Ecto.Query, only: [from: 2]
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{TestClient, WireRecording, WireReplay}

  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  @position {4150.8, -724.1, -5382.8}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_wire_replay_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_wire_replay_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_wire_replay_listener)}
  end

  setup do
    email = "replay#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: name(),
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

  # Always 14 characters: the masks below sit after the name, so their place depends on its
  # length.
  defp name do
    n = System.unique_integer([:positive]) |> rem(1_000_000) |> Integer.to_string()
    "Replayed" <> String.pad_leading(n, 6, "0")
  end

  # `path` nil: played without a recording.
  defp play(ctx, path) do
    opts =
      if path, do: [record: path, scenario: "log in, list characters, enter the world"], else: []

    client =
      ctx.port
      |> TestClient.connect(opts)
      |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new()
      |> PacketWriter.write_uint64(ctx.character.id)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    # The social and challenge processes answer world entry on their own: wait for the
    # last of them, so the recording holds the whole burst however busy the machine is.
    {client, _} = TestClient.expect(client, :server_friendship_invite_list, 30_000)
    {client, _} = TestClient.expect(client, :server_challenge_update, 30_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
    logged_out(ctx)
  end

  defp logged_out(ctx),
    do:
      :ok =
        wait_until(
          fn -> BezgelorWorld.WorldManager.get_session(ctx.account.id) == nil end,
          10_000
        )

  # The first world entry changes the character (first-login rewards and achievements), so
  # every test plays the session once unrecorded: the recording and its replay then both
  # start from a character that has been in the world before.
  defp warmed_up(ctx) do
    play(ctx, nil)
    from_the_same_start(ctx)
  end

  # What a session changes about the character and the list shows: when it last logged
  # out (LastLoggedOutDays counts from it). Cleared before the recording and before the
  # replay, so both start alike.
  defp from_the_same_start(ctx) do
    {1, _} =
      Repo.update_all(from(c in Character, where: c.id == ^ctx.character.id),
        set: [last_online: nil]
      )

    ctx
  end

  # What legitimately differs between two plays of this session, each with its reason.
  # Places after the character's name are those of a 14-character name (`name/0`).
  # (The character list's LastLoggedOutDays needs no mask: `from_the_same_start/1`.)
  @mask %{
    # ServerTime (u64 ms) at the start.
    server_character_list: [{0, 64}],
    # Time (u32, BezgelorCore.EntityClock) of the player's entity.
    server_entity_create: [{688, 32}],
    # The in-game time of day, from the wall clock.
    server_time_of_day: [{0, 32}],
    # NextNotifyMs (u32): time left until the next daily login notice.
    server_daily_login_update: [{128, 32}],
    # Cinematic-only units and visual effects are numbered by the server as it makes them.
    server_cinematic_actor_add: [{64, 32}],
    server_cinematic_actor_angle: [{32, 32}],
    server_cinematic_visual_effect_add: [{32, 32}, {81, 32}]
  }

  # Sent by the social and challenge processes at world entry, racing the connection's own
  # replies (and the cinematic): compared in their own order only.
  @unordered [
    :server_friendship_account_personal_status,
    :server_friendship_ignore_strangers_state,
    :server_friendship_account_list,
    :server_friendship_account_invite_list,
    :server_friendship_list,
    :server_friendship_invite_list,
    :server_challenge_update
  ]

  # With the extracted client data, the zone's creatures are in view: their creation,
  # movement, removal, emotes and visuals depend on their AI and timing. The player's own
  # entity and movement stay compared.
  @creature_streams [:server_emote, :server_spell_visual_list_add, :server_entity_stand_state]
  @unit_streams [:server_entity_create, :server_entity_command, :server_entity_destroy]

  defp replay(ctx, path, opts \\ []) do
    player = BezgelorCore.EntityId.player(ctx.character.id)
    other_unit? = &(not match?(<<^player::little-32, _::bitstring>>, &1.payload))

    from_the_same_start(ctx)

    result =
      WireReplay.run(
        path,
        ctx.port,
        [
          credentials: {ctx.account.id, ctx.session_key, ctx.email},
          mask: @mask,
          unordered: @unordered,
          # Progress.Tracker, the zone and Social.Chat send independently.
          interleave: :login_datacubes,
          ignore: for(name <- @unit_streams, do: {name, other_unit?}) ++ @creature_streams
        ] ++ opts
      )

    logged_out(ctx)
    result
  end

  test "a recorded session replays: the server says the same, apart from the masked fields",
       ctx do
    path = Path.join(ctx.tmp_dir, "session.jsonl")
    ctx |> warmed_up() |> play(path)

    {header, events} = WireRecording.read!(path)
    assert header["scenario"] == "log in, list characters, enter the world"
    names = Enum.map(events, & &1[:name])

    assert :server_character_list in names and :server_player_create in names and
             :server_player_entered_world in names

    assert :ok = replay(ctx, path)
  end

  test "a planted change makes the replay fail: a field of one message", ctx do
    path = Path.join(ctx.tmp_dir, "session.jsonl")
    ctx |> warmed_up() |> play(path)

    # The character list (and everything after it) now carries level 4 where the
    # recording has 3.
    {:ok, _} = ctx.character |> Ecto.Changeset.change(level: 4) |> Repo.update()

    assert {:error, mismatch} = replay(ctx, path)
    assert mismatch =~ "expected server_character_list"
    assert mismatch =~ "first differing bit"
  end

  test "a planted change makes the replay fail: a message the recording does not have", ctx do
    path = Path.join(ctx.tmp_dir, "session.jsonl")
    ctx |> warmed_up() |> play(path)

    # Login notices switched on: a realm broadcast arrives after world entry.
    Repo.delete_all(Notice)
    previous = Application.get_env(:bezgelor_world, :notices)
    Application.put_env(:bezgelor_world, :notices, enabled: true, delay_ms: 0)
    on_exit(fn -> Application.put_env(:bezgelor_world, :notices, previous || []) end)

    {:ok, _} =
      Notices.create(%{
        title: "Planted",
        kind: "reminder",
        delivery: "chat",
        status: "published",
        position: 0
      })

    assert {:error, mismatch} = replay(ctx, path, settle_ms: 1_500)
    assert mismatch =~ "server_realm_broadcast"
  end

  test "the session key, the email and the password never reach a recording", ctx do
    path = Path.join(ctx.tmp_dir, "session.jsonl")
    replayed = Path.join(ctx.tmp_dir, "replayed.jsonl")
    ctx |> warmed_up() |> play(path)
    assert :ok = replay(ctx, path, record: replayed)

    {_, events} = WireRecording.read!(path)
    hello = Enum.find(events, &(&1[:name] == :client_hello_realm))
    assert hello.redacted == "credentials"
    refute Map.has_key?(hello, :payload)

    utf16 = &:unicode.characters_to_binary(&1, :utf8, {:utf16, :little})

    for file <- [path, replayed] do
      text = File.read!(file)
      refute text =~ Base.encode16(ctx.session_key, case: :lower)
      refute text =~ Base.encode16(ctx.session_key)
      refute text =~ ctx.email
      refute text =~ Base.encode16(ctx.email, case: :lower)
      refute text =~ Base.encode16(utf16.(ctx.email), case: :lower)
      refute text =~ "password123"
      refute text =~ Base.encode16(utf16.("password123"), case: :lower)
    end
  end
end
