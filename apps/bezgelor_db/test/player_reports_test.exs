defmodule BezgelorDb.PlayerReportsTest do
  @moduledoc "The staff queue of the Report Player window: repeats, the hourly limit, history, decisions, the mail's record."
  use BezgelorDb.DataCase

  alias BezgelorDb.{ChatModeration, Mail, PlayerReports}

  @limit 20

  defp attrs(overrides \\ %{}) do
    Map.merge(
      %{
        realm_id: 1,
        reporter_account_id: 1001,
        reporter_character_id: 11,
        reporter_name: "Reporter",
        target_account_id: 2002,
        target_character_id: 22,
        target_name: "Target",
        reason: "spam",
        source: "chat",
        text: "buy my gold"
      },
      overrides
    )
  end

  defp file(overrides \\ %{}, limit \\ @limit), do: PlayerReports.file(attrs(overrides), limit)

  test "the same report while it is open counts on the one that is there" do
    assert {:ok, first, :new} = file()
    assert first.status == "open" and first.reports == 1

    assert {:ok, again, :again} = file()
    assert again.id == first.id
    assert again.reports == 2
    assert DateTime.compare(again.last_reported_at, first.last_reported_at) != :lt

    # Another line, reason or reporter is a report of its own.
    assert {:ok, _, :new} = file(%{text: "another line"})
    assert {:ok, _, :new} = file(%{reason: "bot"})
    assert {:ok, _, :new} = file(%{reporter_account_id: 1002})

    # And so is the same one after a decision.
    {:ok, _} = PlayerReports.handle(again, "dismissed", 1, nil)
    assert {:ok, later, :new} = file()
    assert later.id != first.id
  end

  test "a report with no text and no known player finds its twin too" do
    nobody = %{text: nil, target_account_id: nil, target_character_id: nil, target_name: "Nobody"}
    assert {:ok, first, :new} = file(nobody)
    assert {:ok, again, :again} = file(nobody)
    assert again.id == first.id
    assert {:ok, _, :new} = file(%{nobody | target_name: "Somebody"})
  end

  test "an account files only so many new reports in an hour; a repeat is still counted" do
    {:ok, first, :new} = file(%{}, 2)
    {:ok, _, :new} = file(%{text: "2"}, 2)
    assert {:error, :rate_limited} = file(%{text: "3"}, 2)
    assert {:ok, %{id: id}, :again} = file(%{}, 2)
    assert id == first.id
    assert {:ok, _, :new} = file(%{text: "3", reporter_account_id: 1002}, 2)
  end

  test "staff filter by status and reason and page by id" do
    {:ok, a, :new} = file()
    {:ok, b, :new} = file(%{reason: "cheat"})
    {:ok, _} = PlayerReports.handle(b, "acted", 1, "banned")

    assert Enum.map(PlayerReports.list(), & &1.id) == [b.id, a.id]
    assert Enum.map(PlayerReports.list(status: "open"), & &1.id) == [a.id]
    assert Enum.map(PlayerReports.list(reason: "cheat"), & &1.id) == [b.id]
    assert Enum.map(PlayerReports.list(before: b.id), & &1.id) == [a.id]
    assert PlayerReports.status_counts() == %{"open" => 1, "acted" => 1}
    assert PlayerReports.get(0) == nil
    assert PlayerReports.get(0xFFFFFFFFFFFFFFFF) == nil
  end

  test "the history counts the other reports about the account and by the reporter" do
    {:ok, report, :new} = file()
    {:ok, second, :new} = file(%{text: "2"})
    {:ok, _} = PlayerReports.handle(second, "dismissed", 1, nil)

    {:ok, _, :new} =
      file(%{reporter_account_id: 1002, target_character_id: 23, target_name: "Alt"})

    assert PlayerReports.history(report) == %{
             target: %{total: 2, open: 1, reporters: 2},
             reporter: %{total: 1, acted: 0, dismissed: 1}
           }

    {:ok, unknown, :new} =
      file(%{target_account_id: nil, target_character_id: nil, reporter_account_id: 5})

    assert PlayerReports.history(unknown).target == %{total: 0, open: 0, reporters: 0}
  end

  test "a decision is kept with who made it; the second of two at the same time is refused" do
    {:ok, report, :new} = file()
    assert {:ok, acted} = PlayerReports.handle(report, "acted", 7, "muted for a day")
    assert %{status: "acted", note: "muted for a day", handled_by: 7} = acted
    assert acted.handled_at

    assert {:error, :changed} = PlayerReports.handle(report, "dismissed", 8, nil)
    assert PlayerReports.get(report.id).status == "acted"

    assert {:ok, %{status: "open"}} = PlayerReports.handle(acted, "open", 8, nil)
    assert {:error, %Ecto.Changeset{}} = PlayerReports.handle(report, "bogus", 8, nil)
  end

  test "the mail log's record is given only for a mail from the reported player to the reporter" do
    log = %{
      event: "sent",
      mail_id: 900,
      sender_type: 0,
      sender_id: 22,
      recipient_id: 11,
      subject: "Gold"
    }

    {:ok, _} = Mail.log(log)
    {:ok, _} = Mail.log(%{log | mail_id: 901, recipient_id: 33, subject: "Private"})

    {:ok, mine, :new} = file(%{source: "mail", mail_id: 900})
    {:ok, other, :new} = file(%{source: "mail", mail_id: 901, text: "2"})

    assert PlayerReports.mail_record(mine).subject == "Gold"
    assert PlayerReports.mail_record(other) == nil
    {:ok, no_mail, :new} = file()
    assert PlayerReports.mail_record(no_mail) == nil
  end

  test "the chat log beside a report leaves out the whispers to others" do
    now = DateTime.utc_now()
    at = &DateTime.add(now, &1, :second)
    line = %{channel_type: 4, sender_character_id: 22, text: "", inserted_at: at.(-30)}
    whisper = Map.merge(line, %{channel_type: 6, recipient_name: "X"})

    for row <- [
          %{line | text: "too old", inserted_at: at.(-3600)},
          %{line | text: "said", inserted_at: at.(-60)},
          Map.merge(whisper, %{text: "to the reporter", recipient_character_id: 11}),
          Map.merge(whisper, %{text: "to a friend", recipient_character_id: 33}),
          # a whisper that reached nobody has a name and no id
          Map.merge(whisper, %{text: "to nobody"}),
          %{line | text: "somebody else", sender_character_id: 99},
          %{line | text: "later", inserted_at: at.(300)}
        ],
        do: ChatModeration.insert_logs([row])

    assert Enum.map(ChatModeration.lines_before(22, 11, now, 10), & &1.text) == [
             "said",
             "to the reporter"
           ]

    assert Enum.map(ChatModeration.lines_before(22, nil, now, 10), & &1.text) == ["said"]
  end
end
