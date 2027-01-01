defmodule BezgelorWorld.BugReport.ReleaseNotes do
  @moduledoc """
  The release notes shipped with the server: `apps/bezgelor_world/priv/release_notes.json`, read at
  compile time (a malformed file stops the build, with the reason from `Parser.parse/1`).

  One entry per release or deploy day, newest first:

      {"date": "2026-10-23", "title": "short plain title", "version": "1.1.0",
       "new": ["plain sentence", ...],
       "improved": [{"text": "plain sentence", "credit": "Reported by players"}],
       "fixed": ["plain sentence", {"text": "plain sentence", "group": "All classes"}, ...],
       "known_issues": ["plain sentence", ...],
       "field_kit": {"version": "1.1.9", "fixed": ["plain sentence", ...]},
       "point_releases": [{"version": "1.1.0.1", "date": "2026-10-24", "fixed": ["plain sentence", ...]}]}

  `version` and each section may be left out; an entry needs at least one item. The sections read
  New Features, Improvements, Fixes, then Known Issues: what still does not work in the release, one
  plain sentence each, without a "Known issue:" prefix (the heading says it; the News tab's plain
  lists, which have no headings, add it). An item may name a `group` (a class, "All classes", an area):
  the page lists a section's items under their group headings, in order, a group being one run of
  items, and the News tab's plain lines start with it. An item may also carry translations of its text,
  `{"text": "plain sentence", "locale": {"fr": "...", "de": "..."}}`, and an entry's own `locale` those of
  its title. The website shows them to readers of that language, and the English where one is missing
  (`in_language/2`); the News tab, `/c news` and the Markdown page are in English. The text is for
  players: plain sentences, no issue ids, commit hashes, code names or markup. The website's page
  (`/community/release-notes`) reads `sections`, `tools/release_notes.py` writes the same entries as
  `docs/players/release-notes.md`, and the News tab and `/c news` read them through
  `BezgelorWorld.BugReport.News`.
  """

  alias BezgelorWorld.BugReport.ReleaseNotes.Parser

  @path Path.expand("../../../priv/release_notes.json", __DIR__)
  @external_resource @path

  @entries (case Parser.parse(File.read!(@path)) do
              {:ok, entries} -> entries
              {:error, reason} -> raise ArgumentError, "#{@path}: #{reason}"
            end)

  @typedoc """
  One line of a section; `group` is the heading it is listed under inside the section (a class, \"All classes\",
  an area) or nil; `field_kit` is the add-on version it belongs to, or nil. `locale` holds the text's
  translations by language; `language` is there only when `in_language/2` put one in the text's place.
  """
  @type item :: %{
          optional(:language) => String.t(),
          text: String.t(),
          credit: String.t() | nil,
          group: String.t() | nil,
          locale: %{String.t() => String.t()},
          field_kit: String.t() | nil
        }

  @typedoc """
  A checked entry: `date` (ISO 8601), `title`, the release `version` if it has one, its non-empty
  `sections` in reading order, the same items as plain lines (`server`: the game's, `field_kit`: the
  add-on's), and the Field Kit version. `point_releases` are its hotfixes, newest first, as
  `%{version, date, items}` (`items` being lines of the same kind as a section's, with no group).
  `locale` and `language` are the title's, as an item's are its text's.
  """
  @type entry :: %{
          optional(:language) => String.t(),
          date: String.t(),
          title: String.t(),
          locale: %{String.t() => String.t()},
          version: String.t() | nil,
          sections: [
            %{key: :new | :improved | :fixed | :known_issues, label: String.t(), items: [item()]}
          ],
          server: [String.t()],
          field_kit: [String.t()],
          field_kit_version: String.t() | nil,
          point_releases: [%{version: String.t(), date: String.t(), items: [item()]}]
        }

  @doc "The shipped entries, newest first. Checked when this module compiles."
  @spec entries() :: [entry()]
  def entries, do: @entries

  @doc "Checks the JSON text of a release notes file (see `Parser.parse/1`)."
  defdelegate parse(json), to: Parser

  @doc "The languages these entries have at least one translation in, in the parser's order."
  @spec languages([entry()]) :: [String.t()]
  def languages(entries) do
    used =
      for entry <- entries,
          part <- [entry | entry.sections ++ entry.point_releases],
          text <- [part | Map.get(part, :items, [])],
          language <- Map.keys(Map.get(text, :locale, %{})),
          into: MapSet.new(),
          do: language

    Enum.filter(Parser.languages(), &(&1 in used))
  end

  @doc """
  The entries as a reader of `language` sees them: each title and line that has a translation in it reads as
  that translation and says so (`language`); the others stay in English.
  """
  @spec in_language([entry()], String.t()) :: [entry()]
  def in_language(entries, language) do
    for entry <- entries do
      %{
        translate(entry, :title, language)
        | sections: Enum.map(entry.sections, &items_in(&1, language)),
          point_releases: Enum.map(entry.point_releases, &items_in(&1, language))
      }
    end
  end

  defp items_in(part, language),
    do: %{part | items: Enum.map(part.items, &translate(&1, :text, language))}

  defp translate(%{locale: locale} = said, key, language) do
    case locale do
      %{^language => text} -> said |> Map.put(key, text) |> Map.put(:language, language)
      _none -> said
    end
  end

  @doc "The entry's title, after its version when it has one."
  @spec heading(entry()) :: String.t()
  def heading(%{version: nil, title: title}), do: title
  def heading(%{version: version, title: title}), do: "#{version}: #{title}"

  @doc """
  The entry's plain body: each section that has items, its name and then one bullet a line
  ("Fixes:" then "- ..."), then each hotfix the same way ("Hotfix 1.2.5.1 (2026-12-18):"). Older
  add-ons and `/c news` show this text.
  """
  @spec body(entry()) :: String.t()
  def body(entry) do
    sections =
      Enum.flat_map(entry.sections, fn s ->
        [s.label <> ":" | Enum.map(s.items, &("- " <> plain(&1)))]
      end)

    hotfixes =
      for %{version: version, date: date, items: items} <- Map.get(entry, :point_releases, []),
          line <- [
            "#{Parser.point_release_term()} #{version} (#{date}):"
            | Enum.map(items, &("- " <> plain(&1)))
          ],
          do: line

    Enum.join(sections ++ hotfixes, "\n")
  end

  @doc "An item as one line of plain text, naming the Field Kit when it is the add-on's."
  @spec plain(item()) :: String.t()
  def plain(%{field_kit: nil} = item), do: Parser.line_with_group(item)
  def plain(%{field_kit: version} = item), do: "Field Kit #{version}: " <> Parser.line_with_group(item)
end
