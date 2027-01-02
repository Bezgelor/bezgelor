defmodule BezgelorWorld.FieldKit.ReleaseNotesTest do
  @moduledoc """
  The shipped release notes (apps/bezgelor_world/priv/release_notes.json): the real file is checked
  for the rules the players read it under, a malformed file is rejected, an entry shows only the
  sections that have items, and the entries merge with the notices newest first, at most eight.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.BugReport.ReleaseNotes.Parser
  alias BezgelorWorld.BugReport.{News, ReleaseNotes}

  @repo_root Path.expand("../../../../", __DIR__)

  defp entry(attrs) do
    Map.merge(
      %{
        "date" => "2026-10-23",
        "title" => "A release",
        "fixed" => ["A fix."]
      },
      attrs
    )
  end

  defp file(entries), do: Jason.encode!(entries)

  defp items(entry), do: Enum.flat_map(entry.sections, & &1.items)

  describe "groups inside a section" do
    defp group_file(items), do: file([entry(%{"fixed" => items})])

    test "an item may name its group; the section keeps its items in order, each with its group" do
      json =
        group_file([
          %{"text" => "Fare line.", "group" => "All classes"},
          %{"text" => "Another all-class line.", "group" => "All classes", "credit" => "Reported by players"},
          %{"text" => "Esper line.", "group" => "Esper"},
          "A line with no group."
        ])

      assert {:ok, [e]} = Parser.parse(json)
      assert [%{key: :fixed, items: items}] = e.sections
      assert Enum.map(items, & &1.group) == ["All classes", "All classes", "Esper", nil]
      assert Enum.map(items, & &1.text) == ["Fare line.", "Another all-class line.", "Esper line.", "A line with no group."]
    end

    test "the News tab's plain lines have no headings, so a grouped line starts with its group" do
      json =
        group_file([
          %{"text" => "Fare line.", "group" => "All classes"},
          %{"text" => "Esper line.", "group" => "Esper", "credit" => "Reported by players"},
          "Plain line."
        ])

      assert {:ok, [e]} = Parser.parse(json)

      assert e.server == [
               "All classes: Fare line.",
               "Esper: Esper line. (Reported by players)",
               "Plain line."
             ]
    end

    test "a group is one run of items: the same group again after another one is refused" do
      json =
        group_file([
          %{"text" => "One.", "group" => "All classes"},
          %{"text" => "Two.", "group" => "Esper"},
          %{"text" => "Three.", "group" => "All classes"}
        ])

      assert {:error, reason} = Parser.parse(json)
      assert reason =~ "group"
      assert reason =~ "All classes"
    end

    test "a group name is plain text of at most 40 characters" do
      for bad <- ["", "   ", String.duplicate("x", 41), "Two\nlines", "<b>Esper</b>"] do
        assert {:error, reason} = Parser.parse(group_file([%{"text" => "A line.", "group" => bad}])), inspect(bad)
        assert reason =~ "group"
      end

      assert {:ok, _} = Parser.parse(group_file([%{"text" => "A line.", "group" => String.duplicate("x", 40)}]))
    end

    test "the plain body (older add-ons, /c news) starts a grouped bullet with its group" do
      json = group_file([%{"text" => "Fare line.", "group" => "All classes"}, "Plain line."])
      assert {:ok, [e]} = Parser.parse(json)
      assert ReleaseNotes.body(e) == "Fixes:\n- All classes: Fare line.\n- Plain line."
    end

    test "a group in the Field Kit's part is read the same way" do
      json =
        file([
          entry(%{
            "field_kit" => %{"version" => "1.2.0", "fixed" => [%{"text" => "A kit line.", "group" => "All classes"}]}
          })
        ])

      assert {:ok, [e]} = Parser.parse(json)
      assert "All classes: A kit line." in e.field_kit
    end
  end

  describe "the shipped file" do
    test "parses to its entries, newest first, one per date" do
      entries = ReleaseNotes.entries()
      assert [_ | _] = entries
      dates = Enum.map(entries, & &1.date)
      assert dates == Enum.sort(dates, :desc)
      assert dates == Enum.uniq(dates)
    end

    test "every date is ISO 8601 and every entry has items in the sections, in order" do
      for e <- ReleaseNotes.entries() do
        assert {:ok, _} = Date.from_iso8601(e.date)
        assert e.title != ""
        assert [_ | _] = e.sections

        keys = Enum.map(e.sections, & &1.key)
        assert keys == Enum.filter([:new, :improved, :fixed, :known_issues], &(&1 in keys))
        for s <- e.sections, do: assert(s.items != [])
        # (the News tab's server lines also carry the hotfixes' lines)
        hotfix_lines = e.point_releases |> Enum.map(&length(&1.items)) |> Enum.sum()
        assert length(items(e)) + hotfix_lines == length(e.server) + length(e.field_kit)
      end
    end

    test "no entry carries markup, an issue id, a commit hash or a name we do not publish" do
      raw = File.read!(Path.join(@repo_root, "apps/bezgelor_world/priv/release_notes.json"))
      refute raw =~ ~r/[<>&]/
      refute raw =~ ~r/\b(bez|bz)-[0-9a-z]+\b/i
      refute raw =~ ~r/\b([c]laude|[a]nthropic|ai|llm|llms)\b/i

      for e <- ReleaseNotes.entries(),
          text <- [e.title | Enum.flat_map(items(e), &[&1.text | List.wrap(&1.credit)])] do
        assert {:ok, ^text} = Parser.check_text(text, "test")
      end
    end

    test "an entry with a Known Issues section keeps its known issues there, not in its other sections" do
      raw =
        Path.join(@repo_root, "apps/bezgelor_world/priv/release_notes.json")
        |> File.read!()
        |> Jason.decode!()

      with_known = Enum.filter(raw, &Map.has_key?(&1, "known_issues"))
      assert with_known != []

      for e <- with_known,
          key <- ["new", "improved", "fixed"],
          item <- Map.get(e, key, []) do
        text = if is_binary(item), do: item, else: item["text"]
        refute text =~ ~r/\Aknown issue/i, "#{e["date"]} #{key}: #{text}"
      end

      for e <- with_known, item <- e["known_issues"] do
        text = if is_map(item), do: item["text"], else: item

        if is_map(item),
          do: assert(Map.keys(item) == ["locale", "text"], "a known issue is plain text, without a credit")

        assert is_binary(text)
        refute text =~ ~r/\Aknown issue/i, "the section's heading names it: #{text}"
      end
    end

    test "the newest Field Kit version is the add-on's own version" do
      toc = File.read!(Path.join(@repo_root, "addons/BezgelorFieldKit/toc.xml"))
      [_, toc_version] = Regex.run(~r/Version="([\d.]+)"/, toc)

      newest =
        ReleaseNotes.entries()
        |> Enum.find(& &1.field_kit_version)

      assert newest.field_kit_version == toc_version,
             "release_notes.json has Field Kit #{newest.field_kit_version} but the add-on is " <>
               "#{toc_version}: add the release's entry (AGENTS.md, Release notes)"
    end
  end

  describe "the Markdown page" do
    # docs/players/release-notes.md is written by tools/release_notes.py (python3 -I ... --check is the
    # byte-for-byte check); here its releases and items must be the file's, in the file's order.
    test "lists the file's releases and items in order (the page is stale otherwise)" do
      page = File.read!(Path.join(@repo_root, "docs/players/release-notes.md"))
      entries = ReleaseNotes.entries()

      headings = Regex.scan(~r/^## (.+)$/m, page, capture: :all_but_first) |> List.flatten()
      assert headings == Enum.map(entries, &"#{&1.date}: #{ReleaseNotes.heading(&1)}")

      bullets = Regex.scan(~r/^- (.+)$/m, page, capture: :all_but_first) |> List.flatten()

      # (a grouped item's group is a bold line above its bullets on the page, not part of the bullet; the
      # Field Kit's own changes are listed under a "Field Kit <version>" heading)
      assert bullets == Enum.flat_map(entries, fn e -> Enum.map(items(e), &Parser.line/1) end),
             "docs/players/release-notes.md is stale: run python3 -I tools/release_notes.py"

      group_lines = Regex.scan(~r/^\*\*(.+)\*\*$/m, page, capture: :all_but_first) |> List.flatten()

      expected_groups =
        for e <- entries,
            s <- e.sections,
            run <- Enum.chunk_by(s.items, &page_group/1),
            group = page_group(hd(run)),
            do: group

      assert group_lines == expected_groups,
             "docs/players/release-notes.md is stale: run python3 -I tools/release_notes.py"

      refute page =~ "### Server"
    end
  end

  defp page_group(%{field_kit: version}) when is_binary(version), do: "Field Kit #{version}"
  defp page_group(item), do: item.group

  describe "point releases" do
    defp hotfix(attrs \\ %{}) do
      Map.merge(
        %{"version" => "1.2.5.1", "date" => "2026-12-18", "fixed" => ["A hotfix line."]},
        attrs
      )
    end

    defp with_hotfixes(point_releases, attrs \\ %{}) do
      file([
        entry(
          Map.merge(
            %{"date" => "2026-12-18", "version" => "1.2.5", "point_releases" => point_releases},
            attrs
          )
        )
      ])
    end

    test "an entry may carry point releases: version, date and lines, kept apart from its sections" do
      json =
        with_hotfixes([
          hotfix(%{
            "version" => "1.2.5.2",
            "date" => "2026-12-20",
            "fixed" => ["Second.", %{"text" => "Third.", "credit" => "Reported by players"}]
          }),
          hotfix()
        ])

      assert {:ok, [e]} = ReleaseNotes.parse(json)

      assert [
               %{
                 version: "1.2.5.2",
                 date: "2026-12-20",
                 items: [
                   %{text: "Second.", credit: nil},
                   %{text: "Third.", credit: "Reported by players"}
                 ]
               },
               %{version: "1.2.5.1", date: "2026-12-18", items: [%{text: "A hotfix line."}]}
             ] = e.point_releases

      # the home page reads the title and the sections: a hotfix is in neither
      assert [%{key: :fixed, items: [%{text: "A fix."}]}] = e.sections
      assert e.title == "A release"
    end

    test "an entry without point releases has none" do
      assert {:ok, [%{point_releases: []}]} = ReleaseNotes.parse(file([entry(%{})]))
    end

    test "the News tab's lines and the plain body list the hotfix after the entry's own" do
      assert {:ok, [e]} =
               ReleaseNotes.parse(
                 with_hotfixes([
                   hotfix(%{
                     "fixed" => ["One.", %{"text" => "Two.", "credit" => "Reported by players"}]
                   })
                 ])
               )

      assert e.server == [
               "A fix.",
               "Hotfix 1.2.5.1: One.",
               "Hotfix 1.2.5.1: Two. (Reported by players)"
             ]

      assert ReleaseNotes.body(e) ==
               "Fixes:\n- A fix.\nHotfix 1.2.5.1 (2026-12-18):\n- One.\n- Two. (Reported by players)"

      [merged] = News.merge([], [e], 8)
      assert merged.server == e.server
      assert merged.body == ReleaseNotes.body(e)
    end

    test "the hotfix may be dated the entry's day or later" do
      assert {:ok, _} = ReleaseNotes.parse(with_hotfixes([hotfix(%{"date" => "2026-12-18"})]))
      assert {:ok, _} = ReleaseNotes.parse(with_hotfixes([hotfix(%{"date" => "2027-01-02"})]))
    end

    test "a hotfix dated before its release is refused" do
      assert {:error, reason} =
               ReleaseNotes.parse(with_hotfixes([hotfix(%{"date" => "2026-12-17"})]))

      assert reason =~ "is before the entry's 2026-12-18"
    end

    test "a version that does not extend the release's own is refused" do
      for bad <- [
            "1.2.5",
            "1.2.6.1",
            "1.2.50.1",
            "1.2.4.1",
            "1.2.5.1.1",
            "1.2.5.x",
            "1.2.5.",
            "1.2.5.1-rc",
            1
          ] do
        assert {:error, reason} = ReleaseNotes.parse(with_hotfixes([hotfix(%{"version" => bad})])),
               inspect(bad)

        assert reason =~ "must be the entry's 1.2.5 with one more number", inspect(bad)
      end

      assert {:error, _} = ReleaseNotes.parse(with_hotfixes([Map.delete(hotfix(), "version")]))
    end

    test "an entry without a version cannot have a hotfix" do
      json = file([entry(%{"point_releases" => [hotfix()]})])
      assert {:error, reason} = ReleaseNotes.parse(json)
      assert reason =~ "need the entry to have a version"
    end

    test "a hotfix needs at least one line, each one checked like any other" do
      assert {:error, reason} = ReleaseNotes.parse(with_hotfixes([hotfix(%{"fixed" => []})]))
      assert reason =~ "needs at least one line"
      assert {:error, _} = ReleaseNotes.parse(with_hotfixes([Map.delete(hotfix(), "fixed")]))
      assert {:error, _} = ReleaseNotes.parse(with_hotfixes([hotfix(%{"fixed" => [""]})]))

      assert {:error, reason} =
               ReleaseNotes.parse(with_hotfixes([hotfix(%{"fixed" => ["See <b>this</b>."]})]))

      assert reason =~ "markup characters"

      assert {:error, reason} =
               ReleaseNotes.parse(with_hotfixes([hotfix(%{"fixed" => ["Fixed in abc1234."]})]))

      assert reason =~ "commit hash"

      assert {:error, _} =
               ReleaseNotes.parse(
                 with_hotfixes([
                   hotfix(%{"fixed" => [%{"text" => "A line.", "group" => "Everyone"}]})
                 ])
               )
    end

    test "only version, date and fixed are keys of a hotfix, and a date must be a date" do
      assert {:error, reason} = ReleaseNotes.parse(with_hotfixes([hotfix(%{"new" => ["x"]})]))
      assert reason =~ "unknown keys new"

      assert {:error, reason} =
               ReleaseNotes.parse(with_hotfixes([hotfix(%{"date" => "18 December"})]))

      assert reason =~ "ISO 8601"
      assert {:error, _} = ReleaseNotes.parse(with_hotfixes([Map.delete(hotfix(), "date")]))
      assert {:error, _} = ReleaseNotes.parse(with_hotfixes(["1.2.5.1"]))
    end

    test "point releases are a non-empty list, newest first, one per version" do
      assert {:error, _} = ReleaseNotes.parse(with_hotfixes([]))
      assert {:error, _} = ReleaseNotes.parse(with_hotfixes(hotfix()))

      older = hotfix()
      newer = hotfix(%{"version" => "1.2.5.2", "date" => "2026-12-19"})
      assert {:ok, _} = ReleaseNotes.parse(with_hotfixes([newer, older]))
      assert {:error, reason} = ReleaseNotes.parse(with_hotfixes([older, newer]))
      assert reason =~ "newest first"
      assert {:error, _} = ReleaseNotes.parse(with_hotfixes([older, older]))
    end

    test "a hotfix does not make an entry: one entry per date still holds, and the entry needs its own items" do
      only_hotfix =
        file([
          %{
            "date" => "2026-12-18",
            "title" => "T",
            "version" => "1.2.5",
            "point_releases" => [hotfix()]
          }
        ])

      assert {:error, reason} = ReleaseNotes.parse(only_hotfix)
      assert reason =~ "at least one item"

      assert {:error, reason} =
               ReleaseNotes.parse(
                 file([
                   entry(%{
                     "date" => "2026-12-18",
                     "version" => "1.2.5",
                     "point_releases" => [hotfix()]
                   }),
                   entry(%{"date" => "2026-12-18", "version" => "1.2.4"})
                 ])
               )

      assert reason =~ "one per date"
    end

    test "the shipped hotfixes follow the same rules" do
      for e <- ReleaseNotes.entries(), r <- e.point_releases do
        assert String.starts_with?(r.version, e.version <> ".")
        assert r.date >= e.date
        assert r.items != []
      end
    end
  end

  describe "translations" do
    defp translated(text, locale), do: %{"text" => text, "locale" => locale}

    defp translated_entry do
      %{
        "date" => "2026-12-18",
        "version" => "1.2.5",
        "locale" => %{"de" => "(de) A release"},
        "fixed" => [
          translated("Both.", %{"fr" => "(fr) Both.", "de" => "(de) Both."}),
          Map.put(translated("One.", %{"fr" => "(fr) One."}), "credit", "Reported by players"),
          "None."
        ],
        "point_releases" => [
          %{
            "version" => "1.2.5.1",
            "date" => "2026-12-18",
            "fixed" => [translated("Hotfix.", %{"fr" => "(fr) Hotfix."})]
          }
        ]
      }
    end

    defp texts(entry), do: Enum.map(items(entry), &{&1.text, &1[:language]})

    test "a line with a translation reads as it, and one without stays in English" do
      assert {:ok, entries} = ReleaseNotes.parse(file([entry(translated_entry())]))

      assert [french] = ReleaseNotes.in_language(entries, "fr")
      assert texts(french) == [{"(fr) Both.", "fr"}, {"(fr) One.", "fr"}, {"None.", nil}]
      assert Enum.map(items(french), & &1.credit) == [nil, "Reported by players", nil]
      assert french.title == "A release"
      assert [%{items: [%{text: "(fr) Hotfix.", language: "fr"}]}] = french.point_releases

      assert [german] = ReleaseNotes.in_language(entries, "de")
      assert texts(german) == [{"(de) Both.", "de"}, {"One.", nil}, {"None.", nil}]
      assert %{title: "(de) A release", language: "de"} = german

      assert ReleaseNotes.in_language(entries, "en") == entries
    end

    test "the languages on offer are those with a translation anywhere: a title, a line or a hotfix" do
      for {attrs, languages} <- [
            {%{}, []},
            {translated_entry(), ["fr", "de"]},
            {%{"locale" => %{"de" => "(de) A release"}}, ["de"]},
            {Map.take(translated_entry(), ["date", "version", "point_releases"]), ["fr"]}
          ] do
        assert {:ok, entries} = ReleaseNotes.parse(file([entry(attrs)]))
        assert ReleaseNotes.languages(entries) == languages
      end
    end

    test "the game's News tab and /c news stay in English" do
      plain =
        entry(%{
          translated_entry()
          | "fixed" => ["Both.", %{"text" => "One.", "credit" => "Reported by players"}, "None."],
            "point_releases" => [%{"version" => "1.2.5.1", "date" => "2026-12-18", "fixed" => ["Hotfix."]}]
        })

      assert {:ok, [e]} = ReleaseNotes.parse(file([entry(translated_entry())]))
      assert {:ok, [p]} = ReleaseNotes.parse(file([plain]))
      assert {e.server, ReleaseNotes.body(e), e.title} == {p.server, ReleaseNotes.body(p), p.title}
    end

    test "a translation is checked like the English, and may be longer" do
      parse = &ReleaseNotes.parse(file([entry(%{"fixed" => [translated("A fix.", &1)]})]))

      assert {:ok, _} = parse.(%{"fr" => String.duplicate("x", 320)})

      for {locale, reason} <- [
            {%{"fr" => String.duplicate("x", 321)}, "longer than 320"},
            {%{"fr" => "<b>x</b>"}, "markup"},
            {%{"de" => ""}, "empty text in fixed locale de"},
            {%{"de" => 1}, "must be text"},
            {%{"en" => "x"}, "unknown language"},
            {%{"fr-CA" => "x"}, "unknown language"},
            {%{}, "at least one language"},
            {"fr", "at least one language"}
          ] do
        assert {:error, said} = parse.(locale)
        assert said =~ reason, said
      end

      assert {:error, said} = ReleaseNotes.parse(file([entry(%{"locale" => %{"fr" => ""}})]))
      assert said =~ "empty text in title locale fr"
    end
  end

  describe "malformed files are rejected" do
    test "not JSON, and not an array" do
      assert {:error, "not JSON" <> _} = ReleaseNotes.parse("[")
      assert {:error, "the file must hold a JSON array" <> _} = ReleaseNotes.parse("{}")
    end

    test "a missing or bad date" do
      assert {:error, reason} = ReleaseNotes.parse(file([entry(%{"date" => "23 Oct"})]))
      assert reason =~ "entry 1: date"
      assert {:error, _} = ReleaseNotes.parse(file([entry(%{"date" => "2026-02-30"})]))
      assert {:error, _} = ReleaseNotes.parse(file([Map.delete(entry(%{}), "date")]))
    end

    test "an entry with no items" do
      assert {:error, reason} = ReleaseNotes.parse(file([entry(%{"fixed" => []})]))
      assert reason =~ "at least one item"

      assert {:error, _} =
               ReleaseNotes.parse(
                 file([
                   entry(%{"fixed" => [], "field_kit" => %{"version" => "1.1.9", "fixed" => []}})
                 ])
               )
    end

    test "an unknown key, which is most likely a typo or the old layout" do
      for key <- ["fixd", "server"] do
        assert {:error, reason} = ReleaseNotes.parse(file([entry(%{key => ["x"]})]))
        assert reason =~ "unknown keys #{key}"
      end
    end

    test "markup in any text or credit" do
      for text <- ["Fixed <b>this</b>.", "Mining & crafting.", "A > B."] do
        assert {:error, reason} = ReleaseNotes.parse(file([entry(%{"fixed" => [text]})]))
        assert reason =~ "markup"

        item = %{"text" => "A fix.", "credit" => text}
        assert {:error, reason} = ReleaseNotes.parse(file([entry(%{"fixed" => [item]})]))
        assert reason =~ "markup"
      end
    end

    test "a credited item without its credit, or with another key" do
      for item <- [%{"text" => "A fix."}, %{"text" => "A fix.", "credit" => "x", "who" => "y"}] do
        assert {:error, _} = ReleaseNotes.parse(file([entry(%{"fixed" => [item]})]))
      end
    end

    test "an issue id, a commit hash, and the AI names" do
      assert {:error, r1} =
               ReleaseNotes.parse(file([entry(%{"fixed" => ["Fixed in bez-9l2w."]})]))

      assert r1 =~ "issue id"

      assert {:error, r2} =
               ReleaseNotes.parse(file([entry(%{"fixed" => ["Fixed in 7c415826."]})]))

      assert r2 =~ "commit hash"

      for word <- ["Cl" <> "aude", "Anthr" <> "opic", "an AI", "an LLM"] do
        assert {:error, r} =
                 ReleaseNotes.parse(file([entry(%{"fixed" => ["Written by #{word}."]})]))

        assert r =~ "a name we do not publish"
      end
    end

    test "a line break, surrounding spaces, an empty string" do
      assert {:error, _} = ReleaseNotes.parse(file([entry(%{"fixed" => ["one\ntwo"]})]))
      assert {:error, _} = ReleaseNotes.parse(file([entry(%{"fixed" => [" padded"]})]))
      assert {:error, _} = ReleaseNotes.parse(file([entry(%{"fixed" => [""]})]))
    end

    test "a version that is not x.y.z" do
      bad = entry(%{"field_kit" => %{"version" => "1.1", "fixed" => ["x"]}})
      assert {:error, reason} = ReleaseNotes.parse(file([bad]))
      assert reason =~ "is not x.y.z"
      assert {:error, _} = ReleaseNotes.parse(file([entry(%{"version" => "v1"})]))
    end

    test "entries out of order, or a repeated date" do
      newer = entry(%{"date" => "2026-10-23"})
      older = entry(%{"date" => "2026-10-22"})
      assert {:error, reason} = ReleaseNotes.parse(file([older, newer]))
      assert reason =~ "newest first"
      assert {:error, _} = ReleaseNotes.parse(file([newer, newer]))
      assert {:ok, [_, _]} = ReleaseNotes.parse(file([newer, older]))
    end
  end

  describe "sections" do
    test "a section may have as many items as the release needs" do
      many = for n <- 1..30, do: "Fix number #{n}."
      assert {:ok, [entry]} = Parser.parse(file([entry(%{"fixed" => many})]))
      assert length(items(entry)) == 30
    end

    test "only those with items appear, named, in reading order" do
      attrs = %{"new" => ["A feature."], "version" => "1.1.0"}
      assert {:ok, [e]} = ReleaseNotes.parse(file([entry(attrs)]))
      assert Enum.map(e.sections, & &1.label) == ["New Features", "Fixes"]
      assert e.server == ["A feature.", "A fix."]
      assert ReleaseNotes.heading(e) == "1.1.0: A release"
      assert ReleaseNotes.body(e) == "New Features:\n- A feature.\nFixes:\n- A fix."
    end

    test "a credit travels with its line" do
      item = %{"text" => "A fix.", "credit" => "Reported by players"}
      assert {:ok, [e]} = ReleaseNotes.parse(file([entry(%{"fixed" => [item]})]))
      assert e.server == ["A fix. (Reported by players)"]
      assert ReleaseNotes.body(e) == "Fixes:\n- A fix. (Reported by players)"
    end

    test "Known Issues comes after Fixes; its lines say what they are where no heading shows" do
      attrs = %{
        "version" => "1.1.4",
        "known_issues" => ["There is no fall damage yet."],
        "new" => ["A feature."]
      }

      assert {:ok, [e]} = ReleaseNotes.parse(file([entry(attrs)]))
      assert Enum.map(e.sections, & &1.label) == ["New Features", "Fixes", "Known Issues"]
      assert Enum.map(e.sections, & &1.key) == [:new, :fixed, :known_issues]

      assert [%{text: "There is no fall damage yet.", credit: nil, field_kit: nil}] =
               List.last(e.sections).items

      # The body and the Markdown page put it under its heading; the News tab's plain list has none.
      assert ReleaseNotes.body(e) ==
               "New Features:\n- A feature.\nFixes:\n- A fix.\nKnown Issues:\n- There is no fall damage yet."

      assert e.server == ["A feature.", "A fix.", "Known issue: There is no fall damage yet."]
    end

    test "an entry may hold only known issues; an empty Known Issues section is not shown" do
      assert {:ok, [only]} =
               ReleaseNotes.parse(
                 file([entry(%{"fixed" => [], "known_issues" => ["Lifts sit offset."]})])
               )

      assert Enum.map(only.sections, & &1.label) == ["Known Issues"]

      assert {:ok, [none]} = ReleaseNotes.parse(file([entry(%{"known_issues" => []})]))
      assert Enum.map(none.sections, & &1.label) == ["Fixes"]
      assert ReleaseNotes.body(none) == "Fixes:\n- A fix."
    end

    test "a known issue is checked like any other line" do
      assert {:error, reason} =
               ReleaseNotes.parse(file([entry(%{"known_issues" => ["Fixed <b>soon</b>."]})]))

      assert reason =~ "markup"
      assert {:error, _} = ReleaseNotes.parse(file([entry(%{"known_issue" => ["x"]})]))
    end

    test "the Field Kit's items join the same sections and say they are its own" do
      attrs = %{"field_kit" => %{"version" => "1.0.1", "new" => ["Connects."]}}
      assert {:ok, [e]} = ReleaseNotes.parse(file([entry(attrs)]))
      assert Enum.map(e.sections, & &1.label) == ["New Features", "Fixes"]
      assert e.field_kit == ["Connects."]
      assert e.field_kit_version == "1.0.1"

      assert ReleaseNotes.body(e) ==
               "New Features:\n- Field Kit 1.0.1: Connects.\nFixes:\n- A fix."
    end
  end

  describe "merge/3" do
    defp notice(id, date, title \\ nil) do
      %{id: id, title: title || "Notice #{id}", body: "Text #{id}.", date: date}
    end

    defp shipped(date, title \\ nil) do
      {:ok, [e]} =
        ReleaseNotes.parse(
          file([entry(%{"date" => date, "title" => title || "Shipped #{date}"})])
        )

      e
    end

    test "newest first across notices and shipped entries" do
      merged =
        News.merge(
          [notice(1, "2026-10-20"), notice(2, "2026-10-22")],
          [shipped("2026-10-23"), shipped("2026-10-21")],
          8
        )

      assert Enum.map(merged, & &1.date) == ~w(2026-10-23 2026-10-22 2026-10-21 2026-10-20)
    end

    test "on the same date a shipped entry comes before a notice" do
      [first, second] = News.merge([notice(5, "2026-10-23")], [shipped("2026-10-23")], 8)
      assert first.id == "release-2026-10-23"
      assert second.id == 5
    end

    test "at most max in all" do
      notices = for n <- 1..6, do: notice(n, "2026-10-#{String.pad_leading("#{n}", 2, "0")}")
      shipped = [shipped("2026-10-23"), shipped("2026-10-22"), shipped("2026-10-21")]
      merged = News.merge(notices, shipped, 8)
      assert length(merged) == 8
      assert hd(merged).date == "2026-10-23"
    end

    test "a shipped entry has its parts and the body; a notice has empty parts" do
      [s, n] = News.merge([notice(3, "2026-10-20")], [shipped("2026-10-21")], 8)

      assert %{server: ["A fix."], field_kit: [], field_kit_version: nil} = s
      assert s.body == "Fixes:\n- A fix."
      assert %{server: [], field_kit: [], field_kit_version: nil, body: "Text 3."} = n
      assert %{id: 3, title: "Notice 3", date: "2026-10-20"} = n
    end
  end
end
