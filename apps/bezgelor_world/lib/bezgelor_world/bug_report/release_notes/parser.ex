defmodule BezgelorWorld.BugReport.ReleaseNotes.Parser do
  @moduledoc """
  Reads and checks `priv/release_notes.json` (`BezgelorWorld.BugReport.ReleaseNotes`). Used at compile
  time for the shipped file and by the tests for malformed files, so it depends on nothing else of
  the server.
  """

  # The sections of an entry, in the order players read them. Known Issues lists what still does not
  # work, after the fixes; an entry without it reads as before.
  @sections [
    new: "New Features",
    improved: "Improvements",
    fixed: "Fixes",
    known_issues: "Known Issues"
  ]
  @section_keys Enum.map(@sections, fn {key, _} -> Atom.to_string(key) end)
  @keys ["date", "title", "version", "field_kit", "point_releases", "locale" | @section_keys]
  @field_kit_keys ["version" | @section_keys]
  @point_release_keys ["version", "date", "fixed"]
  # What a point release is called on the page, in the News tab and in `/c news`.
  @point_release_term "Hotfix"
  @item_keys ["text", "credit", "group", "locale"]
  # The languages a text may be translated into. English is the text itself.
  @languages ["fr", "de"]
  @max_text 240
  # A translation is often longer than its English, and only the website's page shows it.
  @max_translation 320
  @max_group 40

  @doc "Parses the JSON text of a release notes file: `{:ok, entries}` (checked, newest first) or `{:error, reason}`."
  def parse(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, list} when is_list(list) -> check_all(list)
      {:ok, _not_a_list} -> {:error, "the file must hold a JSON array of entries"}
      {:error, %Jason.DecodeError{} = e} -> {:error, "not JSON: #{Exception.message(e)}"}
    end
  end

  defp check_all(list) do
    with {:ok, entries} <- check_entries(list, 1, []),
         :ok <- check_order(entries) do
      {:ok, entries}
    end
  end

  defp check_entries([], _n, acc), do: {:ok, Enum.reverse(acc)}

  defp check_entries([raw | rest], n, acc) do
    case check_entry(raw) do
      {:ok, entry} -> check_entries(rest, n + 1, [entry | acc])
      {:error, reason} -> {:error, "entry #{n}: #{reason}"}
    end
  end

  defp check_order(entries) do
    dates = Enum.map(entries, & &1.date)

    if dates == Enum.sort(dates, :desc) and dates == Enum.uniq(dates) do
      :ok
    else
      {:error, "the entries must be newest first, one per date"}
    end
  end

  defp check_entry(%{} = raw) do
    with :ok <- known_keys(raw, @keys, "entry"),
         {:ok, date} <- check_date(raw["date"]),
         {:ok, title} <- check_text(raw["title"], "title"),
         {:ok, locale} <- check_locale(raw["locale"], "title"),
         {:ok, version} <- check_optional_version(raw["version"]),
         {:ok, own} <- check_sections(raw, nil),
         {:ok, kit, kit_version} <- check_field_kit(Map.get(raw, "field_kit")),
         {:ok, point_releases} <-
           check_point_releases(Map.get(raw, "point_releases"), date, version),
         :ok <- at_least_one(own, kit) do
      {:ok,
       %{
         date: date,
         title: title,
         locale: locale,
         version: version,
         sections: sections(own, kit),
         point_releases: point_releases,
         server: lines(own) ++ point_release_lines(point_releases),
         field_kit: lines(kit),
         field_kit_version: kit_version
       }}
    end
  end

  defp check_entry(_), do: {:error, "an entry must be a JSON object"}

  # The items of each section found in `map`, as `%{key => [item]}`; `kit` is the Field Kit version
  # the items belong to (nil for the game's own).
  defp check_sections(map, kit) do
    Enum.reduce_while(@sections, {:ok, %{}}, fn {key, _label}, {:ok, acc} ->
      name = Atom.to_string(key)

      with {:ok, items} <- check_items(Map.get(map, name, []), name, kit),
           :ok <- check_group_runs(items, name) do
        {:cont, {:ok, Map.put(acc, key, items)}}
      else
        error -> {:halt, error}
      end
    end)
  end

  @doc "The languages a text may be translated into, as the codes used in the file (English is not one)."
  def languages, do: @languages

  @doc "What a point release is called (\"Hotfix\")."
  def point_release_term, do: @point_release_term

  # A point release (`{"version": "1.2.5.1", "date": "2026-12-18", "fixed": [...]}`) is a small fix
  # release of the entry's own release: its version is the entry's with one more number, its date is
  # not before the entry's, and it lists at least one line. They come newest first. The entry's date
  # stays the one entry per date; a point release shares it or follows it.
  defp check_point_releases(nil, _date, _version), do: {:ok, []}

  defp check_point_releases([], _date, _version),
    do: {:error, "point_releases must not be empty (leave it out)"}

  defp check_point_releases(_list, _date, nil),
    do: {:error, "point_releases need the entry to have a version"}

  defp check_point_releases(list, date, version) when is_list(list) do
    with {:ok, releases} <- check_each_point_release(list, date, version, []),
         :ok <- check_point_release_order(releases) do
      {:ok, releases}
    end
  end

  defp check_point_releases(_other, _date, _version),
    do: {:error, "point_releases must be a list"}

  defp check_each_point_release([], _date, _version, acc), do: {:ok, Enum.reverse(acc)}

  defp check_each_point_release([raw | rest], date, version, acc) do
    case check_point_release(raw, date, version) do
      {:ok, release} -> check_each_point_release(rest, date, version, [release | acc])
      {:error, reason} -> {:error, "point release #{length(acc) + 1}: #{reason}"}
    end
  end

  defp check_point_release(%{} = raw, date, version) do
    with :ok <- known_keys(raw, @point_release_keys, "point release"),
         {:ok, own_version} <- check_point_version(raw["version"], version),
         {:ok, own_date} <- check_date(raw["date"]),
         :ok <- not_before(own_date, date),
         {:ok, items} <- check_items(Map.get(raw, "fixed"), "point release #{own_version}", nil),
         :ok <- at_least_one_line(items, own_version),
         :ok <- no_groups(items, own_version) do
      {:ok, %{version: own_version, date: own_date, items: items}}
    end
  end

  defp check_point_release(_, _date, _version),
    do: {:error, "a point release must be a JSON object"}

  defp check_point_version(own, parent) when is_binary(own) do
    if String.starts_with?(own, parent <> ".") and own =~ ~r/\A\d+\.\d+\.\d+\.\d+\z/,
      do: {:ok, own},
      else:
        {:error,
         "version #{inspect(own)} must be the entry's #{parent} with one more number (x.y.z.n)"}
  end

  defp check_point_version(own, parent),
    do:
      {:error,
       "version #{inspect(own)} must be the entry's #{parent} with one more number (x.y.z.n)"}

  defp not_before(own_date, date) do
    if own_date >= date,
      do: :ok,
      else: {:error, "date #{own_date} is before the entry's #{date}"}
  end

  defp at_least_one_line([], version), do: {:error, "#{version} needs at least one line in fixed"}
  defp at_least_one_line(_items, _version), do: :ok

  defp no_groups(items, version) do
    if Enum.any?(items, & &1.group),
      do: {:error, "#{version}: a point release line takes no group"},
      else: :ok
  end

  # Newest first, as the entries are: a later number never comes after an earlier one, and a number
  # is used once.
  defp check_point_release_order(releases) do
    numbers =
      Enum.map(releases, &(&1.version |> String.split(".") |> List.last() |> String.to_integer()))

    if numbers == Enum.sort(numbers, :desc) and numbers == Enum.uniq(numbers),
      do: :ok,
      else: {:error, "point releases must be newest first, one per version"}
  end

  # The News tab's plain lines for the point releases, after the entry's own.
  defp point_release_lines(releases) do
    for %{version: version, items: items} <- releases, item <- items do
      "#{@point_release_term} #{version}: #{line(item)}"
    end
  end

  # Only the sections that have items, in order.
  defp sections(own, kit) do
    for {key, label} <- @sections,
        items = Map.get(own, key, []) ++ Map.get(kit, key, []),
        items != [] do
      %{key: key, label: label, items: items}
    end
  end

  # The same items as plain lines in section order (the News tab's lists), credits in brackets. The
  # News tab draws these lists without section headings, so a known issue says what it is.
  defp lines(by_section) do
    for {key, _} <- @sections, item <- Map.get(by_section, key, []), do: list_line(key, item)
  end

  defp list_line(:known_issues, item), do: "Known issue: " <> grouped(item, line(item))
  defp list_line(_key, item), do: grouped(item, line(item))

  defp grouped(%{group: group}, line) when is_binary(group), do: "#{group}: #{line}"
  defp grouped(_item, line), do: line

  @doc "An item as one line of plain text with its group in front (for lists that have no group headings)."
  def line_with_group(item), do: grouped(item, line(item))

  @doc "An item as one line of plain text: its text, with the credit in brackets."
  def line(%{text: text, credit: nil}), do: text
  def line(%{text: text, credit: credit}), do: "#{text} (#{credit})"

  defp known_keys(map, allowed, where) do
    case Map.keys(map) -- allowed do
      [] -> :ok
      unknown -> {:error, "#{where} has unknown keys #{Enum.join(unknown, ", ")}"}
    end
  end

  defp check_date(date) when is_binary(date) do
    case Date.from_iso8601(date) do
      {:ok, _} -> {:ok, date}
      _ -> bad_date(date)
    end
  end

  defp check_date(date), do: bad_date(date)

  defp bad_date(date), do: {:error, "date #{inspect(date)} is not an ISO 8601 date (YYYY-MM-DD)"}

  defp check_field_kit(nil), do: {:ok, %{}, nil}

  defp check_field_kit(%{} = part) do
    with :ok <- known_keys(part, @field_kit_keys, "field_kit"),
         {:ok, version} <- check_version(part["version"], "field_kit version"),
         {:ok, by_section} <- check_sections(part, version) do
      {:ok, by_section, version}
    end
  end

  defp check_field_kit(_), do: {:error, "field_kit must be an object"}

  defp check_optional_version(nil), do: {:ok, nil}
  defp check_optional_version(version), do: check_version(version, "version")

  defp check_version(version, where) when is_binary(version) do
    if version =~ ~r/\A\d+\.\d+\.\d+\z/,
      do: {:ok, version},
      else: {:error, "#{where} #{inspect(version)} is not x.y.z"}
  end

  defp check_version(version, where), do: {:error, "#{where} #{inspect(version)} is not x.y.z"}

  defp check_items(items, _where, _kit) when not is_list(items),
    do: {:error, "items must be a list"}

  defp check_items(items, where, kit) do
    items
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, acc} ->
      case check_item(item, where, kit) do
        {:ok, checked} -> {:cont, {:ok, [checked | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      error -> error
    end
  end

  # An item is its text, or `{"text": ..., "credit": ..., "group": ..., "locale": {"fr": ...}}` when it names
  # who it came from, the group it is listed under (a class, "All classes", an area), or has a translation.
  defp check_item(%{} = item, where, kit) do
    with :ok <- known_keys(item, @item_keys, where),
         {:ok, text} <- check_text(item["text"], where),
         {:ok, group} <- check_group(item["group"], where),
         {:ok, locale} <- check_locale(item["locale"], where),
         {:ok, credit} <- check_credit(item["credit"], group, locale, where) do
      {:ok, %{text: text, credit: credit, group: group, locale: locale, field_kit: kit}}
    end
  end

  defp check_item(item, where, kit) do
    with {:ok, text} <- check_text(item, where) do
      {:ok, %{text: text, credit: nil, group: nil, locale: %{}, field_kit: kit}}
    end
  end

  # The object form names a credit, a group or a translation: an item with only text is a plain string.
  defp check_credit(nil, group, locale, _where) when is_binary(group) or map_size(locale) > 0,
    do: {:ok, nil}

  defp check_credit(credit, _group, _locale, where), do: check_text(credit, where <> " credit")

  # The translations of the text beside it, by language. Any of them may be missing (the page then shows the
  # English), and each is checked like the English.
  defp check_locale(nil, _where), do: {:ok, %{}}

  defp check_locale(%{} = locale, where) when map_size(locale) > 0 do
    Enum.reduce_while(locale, {:ok, locale}, fn {language, text}, ok ->
      with :ok <- known_language(language, where),
           {:ok, _text} <- check_text(text, "#{where} locale #{language}", @max_translation) do
        {:cont, ok}
      else
        error -> {:halt, error}
      end
    end)
  end

  defp check_locale(_other, where),
    do: {:error, "#{where} locale must be an object with at least one language (leave it out)"}

  defp known_language(language, _where) when language in @languages, do: :ok

  defp known_language(language, where),
    do: {:error, "#{where} locale has the unknown language #{inspect(language)} (known: #{Enum.join(@languages, ", ")})"}

  defp check_group(nil, _where), do: {:ok, nil}

  defp check_group(group, where) do
    with {:ok, group} <- check_text(group, where <> " group") do
      if String.length(group) <= @max_group,
        do: {:ok, group},
        else: {:error, "#{where} group is longer than #{@max_group} characters: #{inspect(group)}"}
    end
  end

  # The page lists a section's items under their group headings as they come, so a group is one run:
  # the same group again after another one would be listed twice.
  defp check_group_runs(items, where) do
    groups = items |> Enum.map(& &1.group) |> Enum.chunk_by(& &1) |> Enum.map(&hd/1) |> Enum.reject(&is_nil/1)

    case groups -- Enum.uniq(groups) do
      [] -> :ok
      [again | _] -> {:error, "#{where}: the group #{inspect(again)} comes again after another group"}
    end
  end

  defp at_least_one(own, kit) do
    if Enum.all?(Map.values(own) ++ Map.values(kit), &(&1 == [])),
      do: {:error, "an entry needs at least one item"},
      else: :ok
  end

  @doc """
  Plain text for players: non-empty, one line, no markup, no issue ids, no commit hashes and no
  names we do not publish. Returns `{:ok, text}` or `{:error, reason}`.
  """
  def check_text(text, where, max \\ @max_text)

  def check_text(text, where, max) when is_binary(text) do
    cond do
      String.trim(text) == "" ->
        {:error, "empty text in #{where}"}

      text != String.trim(text) ->
        {:error, "text with surrounding spaces in #{where}: #{inspect(text)}"}

      String.length(text) > max ->
        {:error, "text longer than #{max} characters in #{where}"}

      String.contains?(text, ["\n", "\r", "\t"]) ->
        {:error, "text with a line break in #{where}"}

      String.match?(text, ~r/[<>&]/) ->
        {:error, "markup characters in #{where}: #{inspect(text)}"}

      String.match?(text, ~r/\b(bez|bz)-[0-9a-z]+\b/i) ->
        {:error, "an issue id in #{where}: #{inspect(text)}"}

      hash_like?(text) ->
        {:error, "a commit hash in #{where}: #{inspect(text)}"}

      String.match?(text, ~r/\b([c]laude|[a]nthropic|ai|llm|llms)\b/i) ->
        {:error, "a name we do not publish in #{where}: #{inspect(text)}"}

      true ->
        {:ok, text}
    end
  end

  def check_text(text, where, _max), do: {:error, "#{where} must be text, got #{inspect(text)}"}

  # A word of 7 to 40 lowercase hex digits with both a digit and a letter (a commit abbreviation).
  defp hash_like?(text) do
    text
    |> String.split(~r/[^0-9A-Za-z]+/, trim: true)
    |> Enum.any?(fn w ->
      String.match?(w, ~r/\A[0-9a-f]{7,40}\z/) and String.match?(w, ~r/\d/) and
        String.match?(w, ~r/[a-f]/)
    end)
  end
end
