defmodule BezgelorPortalWeb.DocsControllerTest do
  use BezgelorPortalWeb.ConnCase
  @moduletag :no_client_data
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  alias BezgelorPortalWeb.CommunityDocs

  # The public community documents: rendered at compile time from docs/community.

  test "the index lists the pages and the test reports without login", %{conn: conn} do
    html = conn |> get("/community/docs") |> html_response(200)
    assert html =~ "How Bezgelor is"
    assert html =~ "/community/docs/instance-testing"
    assert html =~ "/community/docs/wildstar-delta"
    assert html =~ "/community/docs/test-reports"
  end

  test "each allowlisted page renders", %{conn: conn} do
    for page <- CommunityDocs.pages() do
      html = conn |> get("/community/docs/#{page.slug}") |> html_response(200)
      assert html =~ "doc-prose"
      assert html =~ page.title |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
    end
  end

  test "the instance testing page has its results tables and the honest retail wording", %{
    conn: conn
  } do
    html = conn |> get("/community/docs/instance-testing") |> html_response(200)
    assert html =~ "<table"
    assert html =~ "None of these kill times was measured from footage"
    assert html =~ "Blade-Wind the Invoker"
  end

  test "the fidelity map has its system and zone tables, and links stay on the site", %{
    conn: conn
  } do
    html = conn |> get("/community/docs/fidelity-map") |> html_response(200)
    assert html =~ "<table"
    assert html =~ "Zone measurements"
    assert html =~ "Northern Wilds"
    assert html =~ "Creature health and level"
    assert html =~ ~s(href="/community/docs/instance-testing")
    assert html =~ "https://github.com/Bezgelor/bezgelor/issues/"

    assert conn |> get("/community/docs") |> html_response(200) =~ "/community/docs/fidelity-map"

    assert conn |> get("/community/docs/on-fidelity") |> html_response(200) =~
             ~s(href="/community/docs/fidelity-map")
  end

  test "the status page has its zone table, links its reports on the site and is current", %{
    conn: conn
  } do
    html = conn |> get("/community/docs/status") |> html_response(200)
    assert html =~ "<table"
    assert html =~ "Northern Wilds"
    assert html =~ ~s(href="/community/docs/reports/coverage-audit-)

    if python = System.find_executable("python3") do
      root = Path.expand("../../../../..", __DIR__)

      {out, status} =
        System.cmd(python, ["-I", Path.join(root, "tools/status/build.py"), "--check"],
          stderr_to_stdout: true,
          cd: root
        )

      assert status == 0, out
    end
  end

  test "every levelling page renders, and the generated pages are current", %{conn: conn} do
    slugs = ~w(levelling levelling-warrior levelling-engineer levelling-esper levelling-medic
               levelling-spellslinger levelling-stalker)

    for slug <- slugs do
      html = conn |> get("/community/docs/#{slug}") |> html_response(200)
      assert html =~ "doc-prose"
      assert html =~ "<table"
    end

    html = conn |> get("/community/docs/levelling") |> html_response(200)
    # The band's heading is "Class against class" until the current bot has a round, then
    # "Leaderboard" over "The latest round of the current bot, class against class."
    assert html =~ ~r/class against class/i
    assert html =~ "Fun facts from the latest runs"
    assert html =~ ~s(href="/community/docs/levelling-warrior")
    assert html =~ ~s(href="/community/docs/reports/day-one-)

    html = conn |> get("/community/docs/levelling-medic") |> html_response(200)
    assert html =~ "What stopped it"
    assert html =~ "What keeps coming back"
    assert html =~ ~s(href="/community/docs/levelling")

    if python = System.find_executable("python3") do
      root = Path.expand("../../../../..", __DIR__)

      {out, status} =
        System.cmd(python, ["-I", Path.join(root, "tools/day_one/levelling_pages.py"), "--check"],
          stderr_to_stdout: true,
          cd: root
        )

      assert status == 0, out
    end
  end

  test "the testing status page states the release bar, the platforms and how to help, and is current",
       %{conn: conn} do
    html = conn |> get("/community/docs/testing-status") |> html_response(200)
    assert html =~ "doc-prose"
    assert html =~ "The release bar for 1.0"
    assert html =~ "Where it stands"
    assert html =~ "<table"
    assert html =~ "Platform status"
    assert html =~ "Help us test"
    assert html =~ "Untested"
    assert html =~ ~s(href="/community/docs/levelling")
    assert html =~ ~s(href="/community/docs/status")

    index = conn |> get("/community/docs") |> html_response(200)
    assert :binary.match(index, "/community/docs/testing-status") != :nomatch

    assert elem(:binary.match(index, "/community/docs/testing-status"), 0) <
             elem(:binary.match(index, "/community/docs/architecture"), 0)

    assert conn |> get("/") |> html_response(200) =~ ~s(href="/community/docs/testing-status")

    assert conn |> get("/download") |> html_response(200) =~
             ~s(href="/community/docs/testing-status")

    assert conn |> get("/help/how-complete-is-it") |> html_response(200) =~
             ~s(href="/community/docs/testing-status")

    if python = System.find_executable("python3") do
      root = Path.expand("../../../../..", __DIR__)

      {out, status} =
        System.cmd(python, ["-I", Path.join(root, "tools/day_one/levelling_pages.py"), "--check"],
          stderr_to_stdout: true,
          cd: root
        )

      assert status == 0, out
    end
  end

  test "the roadmap has a timeline, one panel per milestone and the generated release state", %{
    conn: conn
  } do
    html = conn |> get("/community/docs/roadmap") |> html_response(200)
    state = CommunityDocs.roadmap()

    assert html =~ "doc-prose"
    assert html =~ "data-roadmap"
    assert html =~ "How we test"

    assert html =~
             "A milestone is reached when every item above is validated. Anything that is not validated is a blocker."

    assert html =~ "Endgame content"
    refute html =~ "Level 50 content"
    assert html =~ "Roadmap at a glance"

    assert html =~
             "Stages, not dates. Each column is a milestone; select one to read its checklist."

    assert html =~ "simulated"
    assert html =~ "Played through: players have finished it on the live server"
    refute html =~ "no person has played it"
    # The poster header carries only the title and that line: no release badge, marker or banner.
    refute html =~ "Validated through"
    refute html =~ state.working_on
    assert html =~ ~s(class="rm-col rm-col-current")
    # The levelling lanes are listed by class, not by class and faction.
    assert html =~ "Classes"
    # Public events shows its reason in its note, not as a full validation.
    assert html =~ "69 of the 115 open-world events"
    assert html =~ "Full playthroughs"
    refute html =~ "Levelling lanes"
    # Plain wording only: no release bar, part numbers, confirming runs or routes.
    refute html =~ "release bar"
    refute html =~ "Release bar"
    refute html =~ "part 2"
    refute html =~ "No blockers"
    refute html =~ "Confirming"
    refute html =~ "Steam Deck route"
    assert html =~ "Steam Deck client"
    assert html =~ ~s(aria-controls="milestone-1-15")
    assert html =~ ~s(aria-expanded="false")

    for m <- state.milestones do
      assert html =~ ~s(id="milestone-#{m.id}")
    end

    # The release is reached only when the generated bar says so; the 1.0 detail shows the generated status.
    assert html =~ state.release.label
    refute html =~ "Preview of the reached state"
    refute state.preview

    if python = System.find_executable("python3") do
      root = Path.expand("../../../../..", __DIR__)

      {out, status} =
        System.cmd(python, ["-I", Path.join(root, "tools/community/roadmap.py"), "--check"],
          stderr_to_stdout: true,
          cd: root
        )

      assert status == 0, out
    end

    assert conn |> get("/community/docs") |> html_response(200) =~ "/community/docs/roadmap"

    # The poster is the page: it comes before the detail panels, which open on click (JavaScript) and are
    # anchored sections without it.
    {poster_at, _} = :binary.match(html, ~s(id="rm-poster"))
    {details_at, _} = :binary.match(html, ~s(id="rm-details"))
    assert poster_at < details_at
    refute html =~ ~s(class="rm-timeline")
    assert html =~ "Close details"

    # The poster shows the work, not the counting: every item is a chip with its state icon, and no page text
    # counts validated or simulated items.
    assert html =~ "rm-chip-level"
    assert html =~ "Algoroc"
    assert html =~ "Protogames Academy"
    refute Regex.match?(~r/\d+ (validated|played through|simulated)\b/, html)

    # The Roadmap is in the Community group of the Workshop, so the breadcrumb says Community.
    assert html =~ ~s(href="/community/docs#community")
  end

  test "the roadmap is in the Community menu and on the community landing above how the server works",
       %{conn: conn} do
    assert conn |> get("/") |> html_response(200) =~
             ~s(href="/community/docs/roadmap" class="nav-dropdown-link">Roadmap</a>)

    landing = conn |> get("/community") |> html_response(200)
    {roadmap_at, _} = :binary.match(landing, ~s(href="/community/docs/roadmap"))
    {architecture_at, _} = :binary.match(landing, ~s(id="architecture"))
    assert roadmap_at < architecture_at
    assert landing =~ "Where Bezgelor is going"
  end

  @tag skip: @needs_client_data
  test "the coverage matrix page renders, and it and the objective lint are current", %{
    conn: conn
  } do
    html = conn |> get("/community/docs/coverage-matrix") |> html_response(200)
    assert html =~ "doc-prose"
    assert html =~ "<table"
    assert html =~ "COMPLETED"

    if python = System.find_executable("python3") do
      root = Path.expand("../../../../..", __DIR__)

      for tool <- ["tools/day_one/coverage_matrix.py", "tools/day_one/objective_lint.py"] do
        {out, status} =
          System.cmd(python, ["-I", Path.join(root, tool), "--check"],
            stderr_to_stdout: true,
            cd: root
          )

        assert status == 0, out
      end
    end
  end

  test "the engineering notes page renders, is in the Community menu and the index, and its anchors work",
       %{conn: conn} do
    html = conn |> get("/community/docs/engineering-notes") |> html_response(200)
    assert html =~ "doc-prose"
    assert html =~ "Verdict: Adopted"
    assert html =~ "Notes in progress"
    assert html =~ ~s(href="/community/docs/testing-status")
    assert html =~ ~s(href="/community/release-notes")
    assert html =~ "game-command"

    for anchor <- ~w(what-the-automated-players-found-2026-10-25
                     from-one-long-run-to-coverage-2026-10-25
                     can-the-real-client-be-automated-for-testing-2026-10-25
                     notes-in-progress) do
      assert html =~ ~s(id="#{anchor}"), anchor
      assert html =~ ~s(href="##{anchor}"), anchor
    end

    source =
      File.read!(Path.expand("../../../../../docs/community/engineering-notes.md", __DIR__))

    refute source =~
             ~r/[c]laude|[a]nthropic|\bLLM\b|\bAI\b|docs\/private|docs\/plans|\bbez-[a-z0-9]+/i

    assert {"Engineering notes", "/community/docs/engineering-notes"} in Enum.flat_map(
             CommunityDocs.nav(),
             fn {_title, links} -> links end
           )

    index = conn |> get("/community/docs") |> html_response(200)
    assert index =~ ~s(href="/community/docs/engineering-notes")
    assert conn |> get("/") |> html_response(200) =~ "Engineering notes"
  end

  test "the semantic registry page has its tables, and on-fidelity links to it", %{conn: conn} do
    html = conn |> get("/community/docs/semantic-registry") |> html_response(200)
    assert html =~ "<table"
    assert html =~ "Quest objective types"
    assert html =~ "QuestState"

    assert conn |> get("/community/docs/on-fidelity") |> html_response(200) =~
             ~s(href="/community/docs/semantic-registry")
  end

  test "the report index and every report render", %{conn: conn} do
    html = conn |> get("/community/docs/test-reports") |> html_response(200)
    assert html =~ "Encounter simulator"

    reports = CommunityDocs.reports()
    assert length(reports) > 5

    for r <- reports do
      assert conn |> get("/community/docs/reports/#{r.slug}") |> html_response(200) =~ "doc-prose"
    end
  end

  test "links between the pages resolve; others point at the repository", %{conn: conn} do
    for page <-
          CommunityDocs.pages() ++
            Enum.map(CommunityDocs.reports(), &CommunityDocs.report(&1.slug)) do
      hrefs =
        ~r/href="(\/community\/docs[^"#]*)/
        |> Regex.scan(page.html, capture: :all_but_first)
        |> List.flatten()
        |> Enum.uniq()

      for href <- hrefs do
        assert conn |> get(href) |> response(200), "#{page.slug} links to #{href}"
      end

      refute page.html =~ ~r/href="(?!https?:|\/|#)/, "#{page.slug} has a relative link left"
    end

    assert BezgelorPortalWeb.CommunityDocs.Markdown.rewrite_href(
             "../design/provenance.md",
             "",
             []
           ) ==
             "https://github.com/Bezgelor/bezgelor/blob/main/docs/design/provenance.md"

    assert BezgelorPortalWeb.CommunityDocs.Markdown.rewrite_href("test-reports/", "", []) ==
             "/community/docs/test-reports"

    assert BezgelorPortalWeb.CommunityDocs.Markdown.rewrite_href(
             "ground-truth-reconciliation.md#coverage",
             "",
             []
           ) == "/community/docs/ground-truth-reconciliation#coverage"

    # A link to a page of this site stays on the site; it is not a file in the repository.
    for href <- ["/download#platform-windows", "/help/reporting-bugs", "/downloads/field-kit.zip"] do
      assert BezgelorPortalWeb.CommunityDocs.Markdown.rewrite_href(href, "", []) == href
    end
  end

  test "site links in the Markdown pages stay on the site", %{conn: conn} do
    testing = conn |> get("/community/docs/testing-status") |> html_response(200)
    assert testing =~ ~s(href="/download#platform-windows")
    assert testing =~ ~s(href="/help/reporting-bugs")

    for path <- [
          "/community/docs/testing-status",
          "/community/docs/self-hosting",
          "/community/docs/self-hosting-admin-commands",
          "/help/field-kit"
        ] do
      html = conn |> get(path) |> html_response(200)

      refute html =~ ~r{github\.com/Bezgelor/bezgelor/blob/main/(download|downloads|help)/},
             "#{path} sends a site link to the repository"
    end

    assert conn |> get("/help/field-kit") |> html_response(200) =~
             ~s(href="/downloads/field-kit.zip")
  end

  test "every chip on the roadmap page is one height, and every icon sits at the same centre", %{
    conn: conn
  } do
    # Measured in a headless browser with the shared checker (tools/community/roadmap_layout_check.js). The poster's
    # chips are checked by tools/community/test_roadmap.py. Without a browser this check is skipped.
    browser =
      Enum.find_value(
        ~w(chromium chromium-browser google-chrome chrome),
        &System.find_executable/1
      )

    if browser do
      root = Path.expand("../../../../..", __DIR__)
      html = conn |> get("/community/docs/roadmap") |> html_response(200)
      js = File.read!(Path.join(root, "tools/community/roadmap_layout_check.js"))
      dir = Path.join(System.tmp_dir!(), "roadmap-layout-#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      path = Path.join(dir, "page.html")
      File.write!(path, html <> "<script>" <> js <> "</script>")

      {dom, 0} =
        System.cmd(
          browser,
          [
            "--headless",
            "--no-sandbox",
            "--disable-gpu",
            "--user-data-dir=" <> Path.join(dir, "profile"),
            "--hide-scrollbars",
            "--window-size=1600,1200",
            "--virtual-time-budget=3000",
            "--dump-dom",
            "file://" <> path
          ],
          # Chromium keeps its socket under TMPDIR, and a long TMPDIR (a worktree path) makes that socket path too long
          # for the kernel: it aborts. The browser therefore gets a short TMPDIR of its own.
          env: [{"TMPDIR", "/tmp"}]
        )

      File.rm_rf!(dir)

      [_, json] = Regex.scan(~r/<pre id="rm-layout-report">([^<]*)<\/pre>/, dom) |> List.last()

      report =
        json
        |> String.replace("&quot;", "\"")
        |> String.replace("&amp;", "&")
        |> String.replace("&lt;", "<")
        |> String.replace("&gt;", ">")
        |> Jason.decode!()

      assert report["problems"] == [], inspect(report)
      assert report["rows"] > 5, inspect(report)

      assert Enum.sort(report["states"]) == [
               "in-progress",
               "played-through",
               "simulated",
               "untested",
               "validated"
             ],
             inspect(report)
    end
  end

  test "an unknown slug or report gives 404", %{conn: conn} do
    assert conn |> get("/community/docs/nope") |> response(404)
    assert conn |> get("/community/docs/reports/nope") |> response(404)
    assert conn |> get("/community/docs/..%2Fdesign%2Fprovenance") |> response(404)
  end

  test "the community page links to the documents", %{conn: conn} do
    assert conn |> get("/community") |> html_response(200) =~ "How Bezgelor is built and tested"
  end

  test "every #anchor link between community pages lands on a heading", %{conn: conn} do
    pages =
      CommunityDocs.pages() ++ Enum.map(CommunityDocs.reports(), &CommunityDocs.report(&1.slug))

    for page <- pages do
      own_ids = ids_in(page.html)

      for [_, frag] <- Regex.scan(~r/href="#([^"]+)"/, page.html) do
        assert frag in own_ids, "#{page.slug} links to #" <> frag <> " but has no such heading"
      end

      for [_, path, frag] <- Regex.scan(~r/href="(\/community\/docs[^"#]*)#([^"]+)"/, page.html) do
        target = conn |> get(path) |> html_response(200)

        assert frag in ids_in(target),
               "#{page.slug} links to #{path}##{frag}, which has no such heading"
      end
    end
  end

  test "headings carry ids and client strings with brackets render as text", %{conn: conn} do
    html = conn |> get("/community/docs/instance-testing") |> html_response(200)
    assert html =~ ~s(<h2 id="how-we-compare-with-retail">)

    delta = conn |> get("/community/docs/wildstar-delta") |> html_response(200)
    assert delta =~ "[M][TELEGRAPH]"
    refute delta =~ ~s(href="at")
  end

  test "the test reports page opens with a public introduction and keeps the developer notes below",
       %{
         conn: conn
       } do
    html = conn |> get("/community/docs/test-reports") |> html_response(200)
    assert html =~ "Bezgelor is tested by machines before it is tested by people"
    assert html =~ ~s(<h2 id="for-developers">)

    # the group list comes before the developer commands
    [before_dev, _] = :binary.split(html, ~s(<h2 id="for-developers">))
    assert before_dev =~ "Day one (levelling)"
    refute before_dev =~ "bezgelor.day_one.v1"
  end

  defp ids_in(html) do
    for [_, id] <- Regex.scan(~r/\bid="([^"]+)"/, html), do: id
  end
end
