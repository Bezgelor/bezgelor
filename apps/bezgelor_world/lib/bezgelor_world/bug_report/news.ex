defmodule BezgelorWorld.BugReport.News do
  @moduledoc """
  The News tab of the Field Kit and `/c news` (docs/design/field-kit.md, "News").

  Two parts, one source each:

  * **Fixes you helped with**: the account's own bug reports whose fix is in the running server
    (`BezgelorWorld.BugReport.Retest.state/2` is `:check`, waiting for the player's check, or
    `:works`, confirmed). Nothing is stored here; the retest queue decides, so a report reads the
    same on the News tab, in `/c bug list` and in the login line.
  * **Release notes**: the entries of `priv/release_notes.json` (`BezgelorWorld.BugReport.ReleaseNotes`,
    written with every release, see AGENTS.md) merged with the published notices of kind
    `release_notes` (`BezgelorDb.Notices.active/1`), which staff can still write in the portal. Newest
    first, at most `@max_notes` in all. A file entry has its `server` and `field_kit` lists; a notice
    has its text only (notices cannot hold markup).

  `data/2` is what the add-on's `news` request answers; `chat_lines/2` is the same content as
  chat lines for a player without the add-on.
  """

  alias BezgelorDb.BugReports
  alias BezgelorDb.Notices
  alias BezgelorWorld.BugReport.{Chat, ReleaseNotes, Retest}

  @max_notes 8
  @max_fixes 20

  @doc "The News tab's data: `%{fixes: [...], notes: [...]}`, plain lists of maps."
  @spec data(map() | nil, keyword()) :: %{fixes: [map()], notes: [map()]}
  def data(session, opts \\ []) do
    %{fixes: fixes(session, opts), notes: notes(opts)}
  end

  @doc "The fixes the account helped with that are deployed: `:check` (to confirm) or `:works`."
  @spec fixes(map() | nil, keyword()) :: [map()]
  def fixes(session, opts \\ [])

  def fixes(%{account_id: account_id}, opts) when is_integer(account_id) do
    account_id
    |> BugReports.fixed_for_account(@max_fixes)
    |> Enum.flat_map(fn report ->
      case Retest.state(report, opts) do
        :check -> [fix_entry(report, "check", opts)]
        :works -> [fix_entry(report, "works", opts)]
        _ -> []
      end
    end)
  end

  def fixes(_session, _opts), do: []

  defp fix_entry(report, state, opts) do
    Map.merge(Chat.facts(report), %{
      report_id: report.id,
      about: Retest.about(report),
      quest_id: report.quest_id,
      state: state,
      status_text: Retest.status_text(report, opts),
      note: report.reply_note
    })
  end

  @doc "The latest release notes now: the shipped entries and the published notices, newest first."
  @spec notes(keyword()) :: [map()]
  def notes(opts \\ []) do
    now = Keyword.get(opts, :now, DateTime.utc_now())

    db =
      now
      |> Notices.active()
      |> Enum.filter(&(&1.kind == "release_notes"))
      |> Enum.sort_by(fn n -> {unix(n), n.id} end, :desc)
      |> Enum.take(@max_notes)
      |> Enum.map(fn n -> %{id: n.id, title: n.title, body: n.body || "", date: date(n)} end)

    merge(db, Keyword.get(opts, :shipped, ReleaseNotes.entries()), @max_notes)
  end

  @doc """
  Merges notices (`%{id, title, body, date}`) with shipped entries, newest first, at most `max` in
  all. On the same date a shipped entry comes before a notice, and a newer notice before an older one.
  A shipped entry becomes `%{id, title, body, date, server, field_kit, field_kit_version}`, its body
  composed by `ReleaseNotes.body/1`; a notice gets empty `server` and `field_kit` lists and no version.
  """
  @spec merge([map()], [ReleaseNotes.entry()], pos_integer()) :: [map()]
  def merge(notices, entries, max) do
    shipped =
      Enum.map(entries, fn e ->
        %{
          id: "release-#{e.date}",
          title: ReleaseNotes.heading(e),
          body: ReleaseNotes.body(e),
          date: e.date,
          server: e.server,
          field_kit: e.field_kit,
          field_kit_version: e.field_kit_version,
          rank: 1,
          sub: 0
        }
      end)

    from_notices =
      Enum.map(notices, fn n ->
        Map.merge(n, %{server: [], field_kit: [], field_kit_version: nil, rank: 0, sub: n.id})
      end)

    (shipped ++ from_notices)
    |> Enum.sort_by(fn n -> {n.date || "", n.rank, n.sub} end, :desc)
    |> Enum.take(max)
    |> Enum.map(&Map.drop(&1, [:rank, :sub]))
  end

  # Chronological order (DateTime structs do not compare as terms).
  defp unix(n), do: DateTime.to_unix(n.starts_at || n.inserted_at, :microsecond)

  defp date(%{starts_at: %DateTime{} = at}), do: at |> DateTime.to_date() |> Date.to_iso8601()
  defp date(%{inserted_at: %DateTime{} = at}), do: at |> DateTime.to_date() |> Date.to_iso8601()
  defp date(_), do: nil

  @doc """
  The same news as chat lines, for `/c news` and for a player without the add-on. The fix lines
  name the commands that answer them (the retest queue's own).
  """
  @spec chat_lines(map() | nil, keyword()) :: [String.t()]
  def chat_lines(session, opts \\ []), do: session |> data(opts) |> lines()

  @doc "The chat lines of the given news data (`data/2`, or the part of it `fit/2` keeps)."
  @spec lines(%{fixes: [map()], notes: [map()]}) :: [String.t()]
  def lines(%{fixes: fixes, notes: notes}) do
    fix_lines =
      case fixes do
        [] ->
          ["No fixes you reported are waiting for a check."]

        _ ->
          ["Fixes you reported:"] ++
            Enum.flat_map(fixes, fn f ->
              head =
                "  #{f.report_id}. #{f.about}: #{f.status_text}" <>
                  if(f.state == "check",
                    do:
                      " (/c bug confirm #{f.report_id}, or /c bug reopen #{f.report_id} <what happens>)",
                    else: ""
                  )

              [head] ++ Chat.detail_lines(f, "     ")
            end)
      end

    note_lines =
      case notes do
        [] -> ["No release notes yet."]
        _ -> ["Release notes:"] ++ Enum.flat_map(notes, &note_lines/1)
      end

    fix_lines ++ note_lines
  end

  @doc """
  The news cut to fit one Field Kit message: `fits?.(data, lines)` says whether a reply with this
  data and these lines can be sent. Returns `{data, lines}`, the whole news when it fits.

  Otherwise a shipped entry first loses its `body`, which repeats its `server` and `field_kit`
  items: the add-on draws an entry from those parts (since 1.1.9) and reads neither the body nor
  the lines, so the card is unchanged and the lines keep the entry's heading only (`/c news` still
  prints it all). While that is still too long, the oldest release note is left out (the newest
  stays longest). A newest entry that is still too long keeps the first of its items, as many as
  fit, and a last item says how many more there are. While that would be less than half of them, the
  last fix is left out first (the News tab does not draw the fixes: *My reports* and `/c news` have
  them all). When notes are left out, a last note says how many and where to read them (the
  website's release notes page), so nothing is cut silently; the add-on shows it as a card with a
  heading only.
  """
  @spec fit(%{fixes: [map()], notes: [map()]}, (map(), [String.t()] -> boolean())) ::
          {%{fixes: [map()], notes: [map()]}, [String.t()]}
  def fit(%{notes: notes} = data, fits?) do
    lines = lines(data)

    if fits?.(data, lines),
      do: {data, lines},
      else: fit(%{data | notes: Enum.map(notes, &without_body/1)}, fits?, length(notes), 0)
  end

  defp without_body(%{server: [], field_kit: []} = note), do: note
  defp without_body(note), do: %{note | body: ""}

  defp fit(data, fits?, kept, left_out) do
    shown = %{data | notes: Enum.take(data.notes, kept) ++ left_out_note(left_out)}
    lines = lines(shown)

    cond do
      fits?.(shown, lines) -> {shown, lines}
      kept > 1 -> fit(data, fits?, kept - 1, left_out + 1)
      shortened = kept == 1 && shorten(data, fits?, left_out) -> shortened
      data.fixes != [] -> fit(%{data | fixes: Enum.drop(data.fixes, -1)}, fits?, kept, left_out)
      kept == 1 -> fit(data, fits?, 0, left_out + 1)
      true -> {shown, lines}
    end
  end

  # The newest entry with the most of its first items that fit, or nil when that is less than half of
  # them and there are fixes to leave out instead (or when not even one item fits).
  defp shorten(%{notes: [%{server: [_ | _] = items} = newest | _]} = data, fits?, left_out) do
    first = fn count ->
      server = Enum.take(items, count) ++ [more_items(length(items) - count)]
      shown = %{data | notes: [%{newest | server: server} | left_out_note(left_out)]}
      lines = lines(shown)
      if fits?.(shown, lines), do: {shown, lines}
    end

    at_least = if data.fixes == [], do: 1, else: max(1, div(length(items), 2))
    most(first, at_least, length(items) - 1, nil)
  end

  defp shorten(_data, _fits?, _left_out), do: nil

  defp most(_first, low, high, best) when low > high, do: best

  defp most(first, low, high, best) do
    middle = div(low + high, 2)

    case first.(middle) do
      nil -> most(first, low, middle - 1, best)
      shown -> most(first, middle + 1, high, shown)
    end
  end

  defp more_items(1), do: "1 more change is on the website: Community, Release notes."
  defp more_items(n), do: "#{n} more changes are on the website: Community, Release notes."

  defp left_out_note(0), do: []

  defp left_out_note(n) do
    what = if n == 1, do: "1 older release note is", else: "#{n} older release notes are"

    [
      %{
        id: "left-out",
        title: "#{what} on the website: Community, Release notes.",
        body: "",
        date: nil,
        server: [],
        field_kit: [],
        field_kit_version: nil
      }
    ]
  end

  # A one-line body follows the title; a body of sections (a shipped entry) goes under it, indented.
  defp note_lines(%{title: title, body: body, date: date}) do
    head = if date, do: "  #{date} #{title}", else: "  #{title}"

    case String.split(body, "\n", trim: true) do
      [] -> [head]
      [one] -> [head <> ": " <> one]
      lines -> [head | Enum.map(lines, &("    " <> &1))]
    end
  end
end
