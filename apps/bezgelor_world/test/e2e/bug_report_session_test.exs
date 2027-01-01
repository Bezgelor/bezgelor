defmodule BezgelorWorld.E2E.BugReportSessionTest do
  @moduledoc """
  A headless client files a quest bug through the `!bug` conversation over the real protocol,
  and a bead appears after the sync; the client's own Report a Bug window does the same with its
  packet (docs/design/bug-reports.md). Every server packet is checked by the client oracle.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.BugReportFixtures, only: [br_workspace: 0]

  alias BezgelorDb.{Accounts, BugReports, Characters, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.BugReport.{Br, Sync}
  alias BezgelorWorld.TestClient

  @moduletag timeout: 180_000

  @position {4150.8, -724.1, -5382.8}
  @quest_id 3480

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_bug_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_bug_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_bug_listener)}
  end

  setup do
    previous = Application.get_env(:bezgelor_world, :bug_reports)
    # The second report of the test (the client window) comes right after the first.
    Application.put_env(:bezgelor_world, :bug_reports, min_gap_s: 0, max_per_hour: 10)
    on_exit(fn -> Application.put_env(:bezgelor_world, :bug_reports, previous || []) end)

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
        name: "Reporter#{System.unique_integer([:positive])}",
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
    client
  end

  # ClientChat: channel 14 bits, chat id u64, wide string, 5-bit format count, u16 message id.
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

  # The system lines the server sent since `clear/1`, as text (ServerChat layout).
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

  defp say(client, text) do
    client |> chat(text) |> chat_lines()
  end

  test "a report number of 20 digits is answered, and the connection goes on", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)
    long = String.duplicate("9", 20)

    client =
      for command <- ["confirm #{long}", "confirm -#{long}", "reopen #{long} still there", "withdraw #{long}", "restore #{long}"],
          reduce: client do
        client ->
          {client, lines} = say(client, "!bug #{command}")
          assert Enum.any?(lines, &(&1 == "You have no report with that number.")), "#{command}: #{inspect(lines)}"
          client
      end

    {client, lines} = say(client, "!bug status")
    assert Enum.any?(lines, &(&1 =~ "You have not sent any reports yet"))
    TestClient.close(client)
  end

  test "a client files a quest bug with !bug and a bead appears after the sync", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    # Accept Reporting for Duty (Commander Durek is within sight of this spot).
    accept =
      PacketWriter.new()
      |> PacketWriter.write_bits(300, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(@quest_id, 15)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_quest_accept, accept)
    {client, _} = TestClient.expect(client, :server_quest_state_change)
    client = TestClient.clear(client)

    # The conversation, in the player's own words.
    {client, lines} = say(client, "!bug")
    assert Enum.any?(lines, &(&1 =~ "1. Quest"))

    {client, lines} = say(client, "!bug 1")
    assert Enum.any?(lines, &(&1 =~ "1. Reporting for Duty"))
    assert Enum.any?(lines, &(&1 =~ "0. None of these"))

    {client, lines} = say(client, "!bug 1")
    assert Enum.any?(lines, &(&1 =~ "An objective didn't count"))

    {client, lines} = say(client, "!bug 1")
    assert Enum.any?(lines, &(&1 =~ "in your own words"))

    {client, lines} = say(client, "!bug I killed three yetis and the tracker still says 0")
    # No confirm step: the words send the report, and the reply shows what was sent.
    assert Enum.any?(lines, &(&1 =~ "Quest: Reporting for Duty"))
    assert Enum.any?(lines, &(&1 =~ "Your report (number"))

    [report] = BugReports.list_for_account(ctx.account.id)
    assert report.source == "chat"
    assert report.area == "quest"
    assert report.quest_id == @quest_id
    assert report.issue == "didnt_count"
    assert report.character_id == ctx.character.id
    assert report.description == "I killed three yetis and the tracker still says 0"
    assert report.context["quest"]["title"] == "Reporting for Duty"
    assert report.context["quest"]["state"] == "accepted"
    assert report.context["world"]["world_id"] == 426
    assert report.context["character"]["level"] == 3
    assert report.context["server"]["client_build"] == 16_042
    assert [_x, _y, _z] = report.context["position"]

    # The client's own Report a Bug window: subcategory 19 (Quest / Cannot complete), the quest, text.
    window =
      PacketWriter.new()
      |> PacketWriter.write_bits(19, 16)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_bits(@quest_id, 32)
      |> PacketWriter.write_wide_string("Cannot hand it in")
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_report_bug, window)
    {client, lines} = chat_lines(client)
    assert Enum.any?(lines, &(&1 =~ "Your report (number"))

    assert [%{source: "client_window", subcategory_id: 19, quest_id: @quest_id}, %{source: "chat"}] =
             BugReports.list_for_account(ctx.account.id)

    # !bug status in plain words.
    {client, lines} = say(client, "!bug status")
    assert Enum.any?(lines, &(&1 =~ "Reporting for Duty: received"))
    TestClient.close(client)

    # The sync files a bead per report, in a temporary workspace.
    if System.find_executable("br") do
      dir = br_workspace()
      on_exit(fn -> File.rm_rf(dir) end)

      assert {:ok, %{filed: 2}} = Sync.run(workspace: dir)
      assert {:ok, beads} = Br.list_reports(workspace: dir)
      assert length(beads) == 2
      assert Enum.all?(beads, &("area-quest" in &1["labels"] and "player-report" in &1["labels"]))
      assert Enum.any?(beads, &String.contains?(&1["title"], "Reporting for Duty"))
      refute Enum.any?(beads, &String.contains?(&1["description"], ctx.character.name))
      assert Enum.all?(BugReports.list_for_account(ctx.account.id), &(&1.status == "filed" and &1.bead_id))
    end
  end
end
