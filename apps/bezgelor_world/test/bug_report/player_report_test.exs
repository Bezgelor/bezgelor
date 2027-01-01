defmodule BezgelorWorld.Social.ReportPlayerTest do
  @moduledoc """
  The client's Report Player window reaches the staff queue (docs/design/player-reports.md): the
  message as the client packs it, through the handler, to the stored report.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  import BezgelorWorld.BugReportFixtures
  import ExUnit.CaptureLog

  alias BezgelorDb.PlayerReports
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.BugReportHandler
  alias BezgelorWorld.Social.ReportPlayer

  setup do
    {account, character} = account_with_character()
    {target_account, target} = account_with_character()

    {:ok,
     state: %{session_data: session(account, character)},
     account: account,
     character: character,
     target_account: target_account,
     target: target}
  end

  # reason: 0 spam, 1 bot, 2 cheat, 3 AFK. source: 0 a typed name, 1 mail, 4 in the world, 5 chat.
  defp send_report(state, fields) do
    f =
      Map.merge(%{character_id: 0, reason: 0, source: 0, text: "", object: 0, days: 0.0}, fields)

    <<days::32>> = <<f.days::float-32>>

    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(if(f.character_id == 0, do: 0, else: 1), 14)
      |> PacketWriter.write_bits(f.character_id, 64)
      |> PacketWriter.write_bits(f.reason, 3)
      |> PacketWriter.write_bits(f.source, 4)
      |> PacketWriter.write_wide_string(f.text)
      |> PacketWriter.write_bits(f.object, 64)
      |> PacketWriter.write_bits(days, 32)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    assert {:ok, ^state} = BugReportHandler.incident(payload, state)
  end

  test "a reported chat line: who, by whom, the line and when it was shown", ctx do
    # twelve minutes ago
    send_report(ctx.state, %{
      character_id: ctx.target.id,
      source: 5,
      text: "cheap gold here",
      days: -12 / 1440
    })

    assert [report] = PlayerReports.list()
    assert report.reporter_account_id == ctx.account.id
    assert report.reporter_character_id == ctx.character.id
    assert report.reporter_name == ctx.character.name
    assert report.target_account_id == ctx.target_account.id
    assert report.target_character_id == ctx.target.id
    assert report.target_name == ctx.target.name

    assert %{
             reason: "spam",
             source: "chat",
             text: "cheap gold here",
             status: "open",
             mail_id: nil
           } = report

    assert report.world_id == 426 and report.zone_id == 647
    assert_in_delta DateTime.diff(DateTime.utc_now(), report.happened_at), 720, 5
  end

  test "a reported mail keeps the mail's id", ctx do
    send_report(ctx.state, %{
      character_id: ctx.target.id,
      source: 1,
      text: "Gold\nbuy now",
      object: 4711
    })

    assert [%{source: "mail", mail_id: 4711, text: "Gold\nbuy now", happened_at: nil}] =
             PlayerReports.list()
  end

  test "a typed name finds its character, whatever its case; it is no reported text", ctx do
    send_report(ctx.state, %{reason: 1, text: String.upcase(ctx.target.name)})
    assert [report] = PlayerReports.list()
    assert report.target_character_id == ctx.target.id
    assert report.target_name == ctx.target.name
    assert %{reason: "bot", source: "default", text: nil} = report
  end

  test "a name nobody has is kept for staff to see", ctx do
    send_report(ctx.state, %{reason: 2, text: "Nobody Atall"})

    assert [%{target_name: "Nobody Atall", target_character_id: nil, target_account_id: nil}] =
             PlayerReports.list()
  end

  test "ids and texts no character or mail can have do not stop the connection", ctx do
    send_report(ctx.state, %{
      character_id: 0xFFFFFFFFFFFFFFFF,
      reason: 7,
      source: 1,
      object: 0xFFFFFFFFFFFFFFFF,
      text: "a\0b" <> String.duplicate("x", 6000)
    })

    assert [report] = PlayerReports.list()
    assert %{reason: "unknown", target_character_id: nil, mail_id: nil} = report
    assert String.starts_with?(report.text, "abx")
    assert String.length(report.text) == 4000
  end

  test "the same report twice is one; past the hourly limit no new one is stored", ctx do
    report = %{character_id: ctx.target.id, source: 4, reason: 1}
    send_report(ctx.state, report)
    send_report(ctx.state, report)
    assert [%{reports: 2}] = PlayerReports.list()

    for n <- 2..(ReportPlayer.max_per_hour() + 3),
        do: send_report(ctx.state, %{character_id: ctx.target.id, source: 5, text: "line #{n}"})

    assert length(PlayerReports.list(limit: 100)) == ReportPlayer.max_per_hour()
  end

  test "neither the text nor a name is written to the server log", ctx do
    level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      capture_log(fn ->
        send_report(ctx.state, %{character_id: ctx.target.id, source: 5, text: "secret words"})
        send_report(ctx.state, %{text: "Typed Name"})
      end)

    assert log =~ "filed (spam, chat)"
    refute log =~ "secret words"
    refute log =~ "Typed Name"
    refute log =~ ctx.target.name
  end
end
