defmodule BezgelorWorld.FieldKit.NewsTest do
  @moduledoc """
  The News tab and `/c news` (BezgelorWorld.BugReport.News, the `news` request of the Field Kit):
  the fixes an account helped with (deployed, to check or confirmed; never the open or reopened
  ones) and the latest published release notes, as data and as chat lines.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  alias BezgelorDb.Authorization.Sync
  alias BezgelorDb.{BugReports, Notices, Repo}
  alias BezgelorDb.Schema.Notice
  alias BezgelorWorld.BugReport.News
  alias BezgelorWorld.FieldKit.Requests

  setup do
    ExUnit.CaptureIO.capture_io(fn -> Sync.run() end)
    {account, character} = account_with_character()

    state = %{
      session_data: %{
        account_id: account.id,
        character_id: character.id,
        character_name: character.name
      }
    }

    Repo.delete_all(Notice)
    {:ok, account: account, character: character, state: state}
  end

  defp ask(state, op, args \\ %{}) do
    {messages, _packets, state} = Requests.handle(%{v: 1, id: 21, op: op, args: args}, state)
    {messages |> List.last() |> Jason.decode!(), state}
  end

  # A report of the account whose bead was closed a day ago: fixed, and the fix is in this server.
  defp fixed_report(account, character) do
    {:ok, r} =
      BugReports.create(%{
        account_id: account.id,
        character_id: character.id,
        source: "field_kit",
        area: "quest",
        quest_id: 3480,
        description: "x",
        context: %{"quest" => %{"title" => "Reporting for Duty"}}
      })

    {:ok, r} =
      BugReports.update(r, %{
        status: "fixed",
        bead_id: "bz-n#{r.id}",
        fixed_at: DateTime.add(DateTime.utc_now(), -86_400, :second)
      })

    r
  end

  defp states(data), do: Enum.map(data.fixes, &{&1.report_id, &1.state})

  test "the fixes: to check (deployed) and confirmed; open, reopened and not yet deployed are left out",
       %{
         account: account,
         character: character,
         state: state
       } do
    check = fixed_report(account, character)
    confirmed = fixed_report(account, character)
    reopened = fixed_report(account, character)
    {:ok, open} = BugReports.update(fixed_report(account, character), %{status: "filed"})

    not_deployed =
      fixed_report(account, character)
      |> then(
        &BugReports.update(&1, %{fixed_at: DateTime.add(DateTime.utc_now(), 3600, :second)})
      )
      |> elem(1)

    {%{"ok" => true}, state} = ask(state, "bug.confirm", %{"report_id" => confirmed.id})

    {%{"ok" => true}, state} =
      ask(state, "bug.reopen", %{"report_id" => reopened.id, "note" => "still"})

    data = News.data(state.session_data)
    assert states(data) == [{confirmed.id, "works"}, {check.id, "check"}]
    refute Enum.any?(data.fixes, &(&1.report_id in [open.id, reopened.id, not_deployed.id]))

    [entry | _] = data.fixes
    assert entry.about == "'Reporting for Duty'"
  end

  test "release notes: published notices only, newest first, at most eight", %{state: state} do
    now = DateTime.utc_now()
    ago = fn days -> DateTime.add(now, -days * 86_400, :second) end

    {:ok, _} =
      Notices.create(%{title: "Draft", body: "x", kind: "release_notes", status: "draft"})

    {:ok, _} =
      Notices.create(%{
        title: "Community day",
        body: "x",
        kind: "community",
        status: "published",
        starts_at: ago.(1)
      })

    {:ok, _} =
      Notices.create(%{
        title: "Old",
        body: "Plain text.",
        kind: "release_notes",
        status: "published",
        starts_at: ago.(9)
      })

    for n <- 1..9 do
      {:ok, _} =
        Notices.create(%{
          title: "Patch #{n}",
          body: "Changes #{n}.",
          kind: "release_notes",
          status: "published",
          starts_at: ago.(n)
        })
    end

    # shipped: [] leaves the file's entries out, so only the notices are counted
    titles = News.data(state.session_data, shipped: []).notes |> Enum.map(& &1.title)
    assert titles == Enum.map(1..8, &"Patch #{&1}")

    assert %{notes: [%{body: "Changes 1.", date: date}]} = %{
             notes: Enum.take(News.notes(shipped: []), 1)
           }

    assert is_binary(date)
  end

  test "the shipped entries are on the page, newest first, with their parts", %{state: state} do
    notes = News.data(state.session_data).notes
    shipped = BezgelorWorld.BugReport.ReleaseNotes.entries()
    assert Enum.map(notes, & &1.date) == shipped |> Enum.map(& &1.date) |> Enum.take(8)

    first = hd(notes)
    assert first.server == hd(shipped).server
    assert first.field_kit_version == hd(shipped).field_kit_version

    lines = News.chat_lines(state.session_data)
    heading = BezgelorWorld.BugReport.ReleaseNotes.heading(hd(shipped))
    assert "  #{hd(shipped).date} #{heading}" in lines
    assert "    #{hd(hd(shipped).sections).label}:" in lines
    refute "    Server:" in lines
  end

  test "the chat lines say what to answer and show the notes", %{
    account: account,
    character: character,
    state: state
  } do
    r = fixed_report(account, character)

    {:ok, _} =
      Notices.create(%{
        title: "Patch 1.1",
        body: "Shiny things.",
        kind: "release_notes",
        status: "published"
      })

    lines = News.chat_lines(state.session_data, shipped: [])
    assert "Fixes you reported:" in lines
    assert Enum.any?(lines, &(&1 =~ "#{r.id}. 'Reporting for Duty': fixed, please check it"))
    assert Enum.any?(lines, &(&1 =~ "/c bug confirm #{r.id}"))
    assert "Release notes:" in lines
    assert Enum.any?(lines, &(&1 =~ "Patch 1.1: Shiny things."))
  end

  test "nothing to report: both parts say so", %{state: state} do
    assert News.chat_lines(state.session_data, shipped: []) == [
             "No fixes you reported are waiting for a check.",
             "No release notes yet."
           ]
  end

  # A fixed report with the given fields, deployed (fixed a day ago).
  defp fixed_with(account, character, attrs) do
    {:ok, r} =
      BugReports.create(
        Map.merge(
          %{
            account_id: account.id,
            character_id: character.id,
            source: "field_kit",
            area: "other",
            description: "x",
            context: %{}
          },
          attrs
        )
      )

    {:ok, r} =
      BugReports.update(r, %{
        status: "fixed",
        bead_id: "bz-f#{r.id}",
        fixed_at: DateTime.add(DateTime.utc_now(), -86_400, :second)
      })

    r
  end

  @tag skip: @needs_client_data
  test "the fix rows say what was written, what it was about and when it was filed", %{
    account: account,
    character: character,
    state: state
  } do
    today = DateTime.to_date(DateTime.utc_now()) |> Date.to_iso8601()
    long = String.duplicate("the Darkspur Smuggler did not count ", 12)

    ability =
      fixed_with(account, character, %{
        area: "combat",
        ability_id: 3,
        description: "Martin Fury keeps hitting"
      })

    creature =
      fixed_with(account, character, %{area: "npc", target_creature_id: 55, description: long})

    quest =
      fixed_with(account, character, %{
        area: "quest",
        quest_id: 3480,
        context: %{"quest" => %{"title" => "Reporting for Duty"}},
        description: "  "
      })

    {:ok, _} =
      BugReports.update(creature, %{reply_note: "Fixed in the next update."})

    entries = Map.new(News.data(state.session_data).fixes, &{&1.report_id, &1})

    a = entries[ability.id]
    assert a.target == "Martin Fury"
    assert a.about == "'Martin Fury'"
    assert a.category == "Combat or an ability"
    assert a.description == "Martin Fury keeps hitting"
    assert a.filed == today
    assert a.note == nil

    c = entries[creature.id]
    assert c.target == "Darkspur Smuggler"
    assert c.category == "A character in the world (NPC or creature)"
    assert String.length(c.description) == 400
    assert String.ends_with?(c.description, "...")
    assert String.starts_with?(c.description, "the Darkspur Smuggler did not count")
    assert c.note == "Fixed in the next update."

    q = entries[quest.id]
    assert q.target == "Reporting for Duty"
    assert q.description == nil
    assert q.category == "Quest"
  end

  @tag skip: @needs_client_data
  test "the chat lines show the same facts, and say so when nothing was written", %{
    account: account,
    character: character,
    state: state
  } do
    r = fixed_with(account, character, %{area: "npc", target_creature_id: 55, description: ""})
    {:ok, _} = BugReports.update(r, %{reply_note: "Thanks, it is fixed."})

    lines = News.chat_lines(state.session_data)
    assert Enum.any?(lines, &(&1 =~ "#{r.id}. 'Darkspur Smuggler': fixed, please check it"))
    assert "     Category: A character in the world (NPC or creature)" in lines
    assert "     You wrote: (no description)" in lines
    assert "     Filed #{DateTime.to_date(DateTime.utc_now()) |> Date.to_iso8601()}" in lines
    assert "     We said: Thanks, it is fixed." in lines
  end

  test "the news op answers the same as the chat command, for everyone, and is in hello", %{
    account: account,
    character: character,
    state: state
  } do
    fixed_report(account, character)

    {%{"ok" => true, "data" => data, "lines" => lines}, _} = ask(state, "news")
    assert [%{"state" => "check", "about" => "'Reporting for Duty'"}] = data["fixes"]

    # The chat command's lines whenever the whole news fits one message; else as News.fit/2 cuts
    # them (the shipped notes are already more than one message holds).
    full = News.data(state.session_data)
    chat = News.chat_lines(state.session_data)
    assert {_data, ^lines} = News.fit(full, &fits?/2)
    if fits?(full, chat), do: assert(lines == chat)

    {%{"data" => hello}, _} = ask(state, "hello")
    assert Map.has_key?(hello["ops"], "news")
    assert hello["ops"]["news"] == true
  end

  # -- one message: ServerICCommDirectedMessage carries at most 32767 bytes ------------------------

  @max_bytes BezgelorProtocol.Packets.World.ICComm.ServerDirectedMessage.max_bytes()

  defp fits?(data, lines),
    do: byte_size(BezgelorWorld.FieldKit.Protocol.ok(2_147_483_647, data, lines)) <= @max_bytes

  # Release entries of `count` items each (about 80 bytes an item, so 60 items are about 5 KB in
  # each of the body, the parts and the lines), newest first. The 1.1.2 entry of batch 1.1.2e has
  # about 110 items and made the reply about 74 KB in all.
  defp big_entries(entries \\ 8, count \\ 60) do
    for n <- entries..1//-1 do
      items =
        for i <- 1..count,
            do: %{
              text: "Release #{n}, item #{i}: a plain sentence about what was fixed for players.",
              credit: nil,
              field_kit: nil
            }

      %{
        date: "2026-12-0#{n}",
        title: "Release #{n}",
        version: "1.1.#{n}",
        sections: [%{key: :fixed, label: "Fixes", items: items}],
        server: Enum.map(items, & &1.text),
        field_kit: ["Field Kit line #{n}."],
        field_kit_version: "1.1.#{n}"
      }
    end
  end

  test "the news op's reply fits one message, whatever its request id", %{state: state} do
    {messages, _packets, _state} =
      Requests.handle(%{v: 1, id: 2_147_483_647, op: "news", args: %{}}, state)

    reply = List.last(messages)
    assert byte_size(reply) <= @max_bytes, "the news reply is #{byte_size(reply)} bytes"

    %{"ok" => true, "data" => %{"notes" => [newest | _]}} = Jason.decode!(reply)
    assert newest["title"] == News.notes() |> hd() |> Map.fetch!(:title)
  end

  test "too much news: the newest notes are kept, and a last note says how many are left out", %{
    account: account,
    character: character,
    state: state
  } do
    fixed_report(account, character)
    # Eight releases of 100 items: about 64 KB even sent once each.
    full = News.data(state.session_data, shipped: big_entries(8, 100))
    assert length(full.notes) == 8
    refute fits?(full, News.lines(full)), "the test entries should be too large for one message"

    {data, lines} = News.fit(full, &fits?/2)
    assert fits?(data, lines)
    assert lines == News.lines(data)

    {kept, [left_out]} = Enum.split(data.notes, -1)
    assert kept != []

    # The newest notes, in order, with the parts the add-on draws; only the body (the same items
    # again) is left out.
    assert kept == full.notes |> Enum.take(length(kept)) |> Enum.map(&%{&1 | body: ""}),
           "the newest notes are kept, in order"

    assert Enum.all?(kept, &(length(&1.server) == 100 and &1.field_kit != []))
    left = 8 - length(kept)
    assert left > 1

    assert left_out.title ==
             "#{left} older release notes are on the website: Community, Release notes."

    assert %{date: nil, body: "", server: [], field_kit: []} = left_out
    assert data.fixes == full.fixes
    assert List.last(lines) == "  " <> left_out.title
  end

  test "one release too long to send three times is sent once, as its parts, with nothing left out",
       %{state: state} do
    full = News.data(state.session_data, shipped: big_entries(1, 150))
    refute fits?(full, News.lines(full))

    {data, lines} = News.fit(full, &fits?/2)
    assert fits?(data, lines)
    assert [%{body: "", server: server, title: "1.1.1: Release 1"}] = data.notes
    assert length(server) == 150
    assert "  2026-12-01 1.1.1: Release 1" in lines
  end

  test "one release too long on its own keeps its first items, says how many more there are, and the fixes stay",
       %{account: account, character: character, state: state} do
    fixed_report(account, character)
    full = News.data(state.session_data, shipped: big_entries(2, 500))

    {data, lines} = News.fit(full, &fits?/2)
    assert fits?(data, lines)
    assert lines == News.lines(data)
    assert data.fixes == full.fixes

    assert [%{title: "1.1.2: Release 2", server: server}, %{title: left_out}] = data.notes
    assert left_out == "1 older release note is on the website: Community, Release notes."

    {items, [more]} = Enum.split(server, -1)
    assert items != []
    all = hd(full.notes).server
    assert items == Enum.take(all, length(items))

    assert more ==
             "#{500 - length(items)} more changes are on the website: Community, Release notes."

    # As many as fit: with one more item the reply is too long.
    [newest | rest] = data.notes
    one_more = Enum.take(all, length(items) + 1) ++ [more]
    longer = %{data | notes: [%{newest | server: one_more} | rest]}
    refute fits?(longer, News.lines(longer))
  end

  test "the longest list of fixes leaves at least half of a long release, and the count stays right",
       %{account: account, character: character, state: state} do
    text = String.duplicate("the Darkspur Smuggler did not count ", 12)

    for _ <- 1..25 do
      {:ok, _} =
        account
        |> fixed_with(character, %{
          area: "quest",
          quest_id: 3480,
          context: %{"quest" => %{"title" => "Reporting for Duty"}},
          description: text
        })
        |> BugReports.update(%{reply_note: String.slice(text, 0, 400)})
    end

    # The shipped notes, and test entries of 150 and of 500 items.
    for shipped <- [
          BezgelorWorld.BugReport.ReleaseNotes.entries(),
          big_entries(8, 150),
          big_entries(8, 500)
        ] do
      full = News.data(state.session_data, shipped: shipped)
      assert length(full.fixes) == 20
      refute fits?(%{full | notes: []}, News.lines(%{full | notes: []}))

      {data, lines} = News.fit(full, &fits?/2)
      assert fits?(data, lines)
      assert data.fixes == Enum.take(full.fixes, length(data.fixes))

      all = hd(full.notes).server
      newest = hd(data.notes)
      assert newest.title == hd(full.notes).title

      if newest.server != all do
        {items, [more]} = Enum.split(newest.server, -1)
        kept = length(items)
        assert items == Enum.take(all, kept)
        assert more =~ ~r/^#{length(all) - kept} more changes? (is|are) on the website/
        assert data.fixes == [] or kept >= div(length(all), 2)
      end
    end
  end

  test "news that fits is not cut", %{state: state} do
    full = News.data(state.session_data, shipped: Enum.take(big_entries(), 1))
    assert News.fit(full, &fits?/2) == {full, News.lines(full)}
  end
end
