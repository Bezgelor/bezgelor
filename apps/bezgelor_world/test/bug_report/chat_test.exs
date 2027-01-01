defmodule BezgelorWorld.BugReport.ChatTest do
  @moduledoc """
  `!bug` end to end below the network: the conversation in a session, the stored report, the
  rate limit, `!bug status`, and the client window's reports (docs/design/bug-reports.md).
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.BugReportFixtures

  alias BezgelorDb.BugReports
  alias BezgelorWorld.BugReport.{Chat, Reports}
  alias BezgelorWorld.Handler.BugReportHandler
  alias BezgelorProtocol.{PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerQuestObjectiveUpdate

  setup do
    {account, character} = account_with_character()
    {quest_id, title, _} = accept_quest(character.id, 2)

    offers = %{
      quests: fn -> [%{id: quest_id, title: title}] end,
      abilities: fn -> [%{id: 10, name: "Rapid Strike"}] end,
      target: fn -> nil end
    }

    {:ok, account: account, character: character, session: session(account, character), quest_id: quest_id, title: title, offers: offers}
  end

  # Run several answers in a row, as the chat handler would, threading the session.
  defp say(session, offers, answers, clock \\ 1_000) do
    Enum.reduce(answers, {[], session}, fn answer, {_lines, session} ->
      Chat.run(answer, session, offers: offers, clock: clock)
    end)
  end

  test "a player files a quest bug through a few short answers", ctx do
    {lines, session} = say(ctx.session, ctx.offers, ["", "1", "1", "1", "Killed Nex, still 2 of 10"])

    assert Enum.join(lines, " ") =~ "Your report (number"
    refute Map.has_key?(session, :bug_conversation)

    [report] = BugReports.list_for_account(ctx.account.id)
    assert report.source == "chat"
    assert report.area == "quest"
    assert report.issue == "didnt_count"
    assert report.quest_id == ctx.quest_id
    assert report.description == "Killed Nex, still 2 of 10"
    assert report.character_id == ctx.character.id
    assert report.status == "received"
    assert report.context["quest"]["title"] == ctx.title
    assert hd(report.context["quest"]["objectives"])["progress"] == 2
  end

  test "a challenge chosen in chat is named in the saved report after the run ends", ctx do
    offers =
      Map.put(ctx.offers, :challenges, fn ->
        [%{id: 77, title: "Grinding Up Gronyx", active: true}]
      end)

    {_, session} = say(ctx.session, offers, ["", "8", "1", "My last kill did not count"])
    [report] = BugReports.list_for_account(ctx.account.id)
    assert %{area: "challenge", source: "chat", quest_id: nil} = report
    assert %{"id" => 77, "title" => title} = report.context["challenge"]
    assert title == "Grinding Up Gronyx"
    assert [%{summary: ^title, target: ^title, category: "Challenges"}] = Chat.recent(session)
    assert Chat.target(%{report | target_creature_id: 21_001}) == title
  end

  test "a challenge with no selection still files and an incidental target never names it", ctx do
    {_, session} = say(ctx.session, ctx.offers, ["", "8", "The challenge never started"])
    [report] = BugReports.list_for_account(ctx.account.id)
    assert report.area == "challenge"
    assert report.context["challenge"] == nil
    assert [%{summary: "Challenges", target: nil}] = Chat.recent(session)
    assert Chat.target(%{report | target_creature_id: 21_001}) == nil
  end

  test "the conversation is per player: it lives in that player's session only", ctx do
    {_, other_session} = say(session(ctx.account, ctx.character), ctx.offers, [""])
    {_lines, mine} = say(ctx.session, ctx.offers, ["", "1"])
    assert mine.bug_conversation.step == :quest_pick
    assert other_session.bug_conversation.step == :area
  end

  test "cancel files nothing and leaves nothing in the session", ctx do
    {lines, session} = say(ctx.session, ctx.offers, ["", "1", "cancel"])
    assert Enum.join(lines, " ") =~ "Nothing was sent"
    refute Map.has_key?(session, :bug_conversation)
    assert BugReports.list_for_account(ctx.account.id) == []
  end

  test "the rate limit is checked when a report is started, with the time to wait", ctx do
    {_, session} = say(ctx.session, ctx.offers, ["", "9", "first"])
    {lines, _} = say(session, ctx.offers, [""])
    assert Enum.join(lines, " ") =~ ~r/You can send another report in \d+ seconds/
    assert length(BugReports.list_for_account(ctx.account.id)) == 1
  end

  test "a report the limit refuses at the end is kept, and !bug yes sends it later", ctx do
    previous = Application.get_env(:bezgelor_world, :bug_reports)
    on_exit(fn -> Application.put_env(:bezgelor_world, :bug_reports, previous || []) end)
    Application.put_env(:bezgelor_world, :bug_reports, min_gap_s: 0, max_per_hour: 20)

    # Start a report while allowed, then another report fills the limit before its words are in.
    {_, session} = say(ctx.session, ctx.offers, ["", "9"])
    Application.put_env(:bezgelor_world, :bug_reports, min_gap_s: 3600, max_per_hour: 20)
    assert {:ok, _} = Reports.file(ctx.session, %{area: :other, description: "meanwhile"}, context: %{})

    {lines, session} = say(session, ctx.offers, ["kept one"])
    assert Enum.join(lines, " ") =~ "Your report is kept"
    assert length(BugReports.list_for_account(ctx.account.id)) == 1

    Application.put_env(:bezgelor_world, :bug_reports, min_gap_s: 0, max_per_hour: 20)
    {lines, _} = say(session, ctx.offers, ["yes"])
    assert Enum.join(lines, " ") =~ "Thank you!"
    assert length(BugReports.list_for_account(ctx.account.id)) == 2
  end

  test "the rate limit: at most max_per_hour reports an hour", ctx do
    previous = Application.get_env(:bezgelor_world, :bug_reports)
    Application.put_env(:bezgelor_world, :bug_reports, min_gap_s: 0, max_per_hour: 2)
    on_exit(fn -> Application.put_env(:bezgelor_world, :bug_reports, previous || []) end)

    for i <- 1..2, do: assert({:ok, _} = Reports.file(ctx.session, %{area: :other, description: "report #{i}"}, context: %{}))
    assert {:error, :rate_limited} = Reports.file(ctx.session, %{area: :other, description: "three"}, context: %{})

    {lines, _} = say(ctx.session, ctx.offers, [""])
    assert Enum.join(lines, " ") =~ ~r/You can send another report in about \d+ minutes/
  end

  test "an empty report and a too-long one are refused", ctx do
    assert {:error, :empty} = Reports.file(ctx.session, %{area: :other, description: "   "}, context: %{})
    assert {:error, :too_long} = Reports.file(ctx.session, %{area: :other, description: String.duplicate("x", 501)}, context: %{})
    assert {:error, :no_account} = Reports.file(%{}, %{area: :other, description: "x"}, context: %{})
  end

  test "bug.* events are emitted without the player's text", ctx do
    test_pid = self()
    handler = "bug-events-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      handler,
      [[:bezgelor, :bug, :reported], [:bezgelor, :bug, :refused]],
      fn event, measurements, metadata, _ -> send(test_pid, {:event, event, measurements, metadata}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    {:ok, report} = Reports.file(ctx.session, %{area: :quest, quest_id: ctx.quest_id, description: "secret words"}, context: %{})
    assert_receive {:event, [:bezgelor, :bug, :reported], %{length: 12}, meta}
    assert meta.bug_report_id == report.id
    assert meta.source == "chat"
    assert meta.area == "quest"
    refute inspect(meta) =~ "secret words"

    {:error, :too_soon} = Reports.file(ctx.session, %{area: :other, description: "again"}, context: %{})
    assert_receive {:event, [:bezgelor, :bug, :refused], _, %{reason: :too_soon}}
  end

  test "!bug status lists the player's reports in plain words; help explains the commands", ctx do
    assert {["You have not sent any reports yet. Type /c bug to send one."], _} = Chat.run("status", ctx.session)
    {_, session} = say(ctx.session, ctx.offers, ["", "1", "1", "1", "text"])
    {lines, _} = Chat.run("status", session)
    assert Enum.join(lines, "\n") =~ "Quest #{ctx.title}: received"

    {help, _} = Chat.run("help", session)
    assert Enum.join(help, " ") =~ "/c bug cancel"
    assert Enum.join(help, " ") =~ "/c bug withdraw"
  end

  describe "the recording" do
    defmodule Transport do
      @moduledoc false
      def send(_socket, _packet), do: :ok
    end

    # The player's connection, in this process, as the chat command is.
    defp connection(session) do
      %BezgelorProtocol.Connection{
        connection_type: :world,
        state: :authenticated,
        socket: self(),
        transport: Transport,
        encryption: BezgelorCrypto.PacketCrypt.new(BezgelorCrypto.PacketCrypt.key_from_auth_build()),
        session_data: session
      }
    end

    # The server tells the player's client that a quest step went on.
    defp quest_step(session, progress) do
      {:ok, writer} =
        ServerQuestObjectiveUpdate.write(
          %ServerQuestObjectiveUpdate{quest_id: 3480, objective_index: 0, completed: progress},
          PacketWriter.new()
        )

      {:noreply, _} =
        session
        |> connection()
        |> then(
          &BezgelorProtocol.Connection.handle_cast(
            {:send_packet, :server_quest_objective_update, PacketWriter.to_binary(writer)},
            &1
          )
        )
    end

    test "goes with the report as it was when the report began", ctx do
      {lines, session} = Chat.run("record on", ctx.session)
      assert Enum.join(lines, " ") =~ "No chat"
      quest_step(session, 4)

      {_, session} = say(session, ctx.offers, ["", "9"])
      # What happens while the player answers the questions is not what the report is about.
      quest_step(session, 5)
      {lines, _session} = say(session, ctx.offers, ["The step did not count"])

      assert List.last(lines) =~ "recording"
      [report] = BugReports.list_for_account(ctx.account.id)
      assert [line] = report.context["recording"]
      assert line =~ "quest 3480: objective 0 is at 4"
    end

    test "is off until the player asks, and off deletes it", ctx do
      quest_step(ctx.session, 4)
      assert {["Recording is off." <> _], _} = Chat.run("record", ctx.session)

      Chat.run("record on", ctx.session)
      quest_step(ctx.session, 4)
      assert {["Recording is on." <> _], _} = Chat.run("record", ctx.session)
      Chat.run("record off", ctx.session)

      {lines, _} = say(ctx.session, ctx.offers, ["", "9", "No recording here"])
      refute List.last(lines) =~ "recording"
      [report] = BugReports.list_for_account(ctx.account.id)
      assert report.context["recording"] == nil
    end

    test "ends when the character leaves the world", ctx do
      Chat.run("record on", ctx.session)
      ctx.session |> connection() |> BezgelorProtocol.Connection.leave_world()
      assert {["Recording is off." <> _], _} = Chat.run("record", ctx.session)
    end

    test "an error the add-on sends by itself does not take it", ctx do
      Chat.run("record on", ctx.session)
      quest_step(ctx.session, 4)

      error = %{message: "attempt to index a nil value", where: "Wizard.lua:12", version: "1.0.0"}
      assert {:ok, id, _session} = Reports.file_addon_error(ctx.session, error)

      assert %{"addon_error" => %{}, "recording" => nil} = BugReports.get(id).context
    end
  end

  describe "the client's Report a Bug window" do
    defp window_payload(subcategory, unit, quest, text) do
      PacketWriter.new()
      |> PacketWriter.write_bits(subcategory, 16)
      |> PacketWriter.write_bits(unit, 32)
      |> PacketWriter.write_bits(quest, 32)
      |> PacketWriter.write_wide_string(text)
      |> PacketWriter.to_binary()
    end

    test "a Quest / Cannot complete report becomes a quest report with the same context", ctx do
      state = %{session_data: ctx.session}
      payload = window_payload(19, 0, ctx.quest_id, "Cannot hand it in")

      assert {:reply_multi_world_encrypted, [{:server_chat, _}, {:server_chat, _}], _} =
               BugReportHandler.window(payload, state)

      [report] = BugReports.list_for_account(ctx.account.id)
      assert report.source == "client_window"
      assert report.area == "quest"
      assert report.subcategory_id == 19
      assert report.quest_id == ctx.quest_id
      assert report.description == "Cannot hand it in"
      assert report.context["quest"]["title"] == ctx.title
    end

    test "an unknown subcategory still files, under 'other'; a second report within the gap is refused", ctx do
      state = %{session_data: ctx.session}
      assert {:reply_multi_world_encrypted, [_, _], _} = BugReportHandler.window(window_payload(999, 0, 0, "odd"), state)
      assert [%{area: "other", subcategory_id: 999}] = BugReports.list_for_account(ctx.account.id)

      assert {:reply_multi_world_encrypted, [{:server_chat, _}], _} = BugReportHandler.window(window_payload(1, 0, 0, "again"), state)
      assert length(BugReports.list_for_account(ctx.account.id)) == 1
    end

    test "the player report window is logged and put on the stream, not stored as a bug", ctx do
      payload =
        PacketWriter.new()
        |> PacketWriter.write_bits(1, 14)
        |> PacketWriter.write_bits(ctx.character.id, 64)
        |> PacketWriter.write_bits(1, 3)
        |> PacketWriter.write_bits(4, 4)
        |> PacketWriter.write_wide_string("Somebody")
        |> PacketWriter.write_bits(0, 64)
        |> PacketWriter.write_bits(0, 32)
        |> PacketWriter.write_bits(1, 1)
        |> PacketWriter.to_binary()

      assert {:ok, _} = BugReportHandler.incident(payload, %{session_data: ctx.session})
      assert BugReports.list_for_account(ctx.account.id) == []
    end
  end
end
