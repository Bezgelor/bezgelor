defmodule BezgelorPortalWeb.HelpControllerTest do
  use BezgelorPortalWeb.ConnCase, async: true
  @moduletag :no_client_data

  alias BezgelorPortalWeb.PlayerDocs

  defp title(html) do
    [_, t] = Regex.run(~r/<title[^>]*>([^<]*)<\/title>/, html)
    t |> String.trim() |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
  end

  test "the index lists the guides and returns 200 without login", %{conn: conn} do
    html = conn |> get("/help") |> html_response(200)
    assert title(html) == "Help · Bezgelor"
    assert html =~ "Help for"

    for page <- PlayerDocs.pages() do
      assert html =~ ~s(href="#{page.path}")
      assert html =~ page.title
    end

    assert html =~ ~s(href="/community/release-notes")
    refute html =~ ~s(href="/help/release-notes")
  end

  test "the index explains the chat-command style", %{conn: conn} do
    html = conn |> get("/help") |> html_response(200)
    assert html =~ "carry the chat icon"
    assert html =~ ~s(class="game-command")
  end

  test "a chat command in a guide carries the chat-command style", %{conn: conn} do
    html = conn |> get("/help/reporting-bugs") |> html_response(200)
    assert html =~ ~r{<code[^>]*game-command[^>]*>/c bug</code>}
  end

  test "the bug reporting guide renders with its title, anchors and code", %{conn: conn} do
    html = conn |> get("/help/reporting-bugs") |> html_response(200)
    assert title(html) == "Reporting a bug · Help · Bezgelor"
    assert html =~ "doc-prose"
    # the title is in the page header now, with the id the Markdown heading had
    assert html =~ ~s(<h1 id="reporting-a-bug")
    refute html =~ "All help pages"
    assert html =~ ~s(<h2 id="what-happens-next">)
    assert html =~ "<table"
    assert html =~ "/c bug status"
  end

  test "the commands guide says how to type /c and that ! still works", %{conn: conn} do
    html = conn |> get("/help/typing-commands") |> html_response(200)
    assert title(html) == "Typing commands · Help · Bezgelor"
    assert html =~ "/c stuck"
    assert html =~ "Unknown command"
    assert html =~ "Shift+1"
    assert html =~ ~s(href="/help/reporting-bugs")
  end

  test "the guides say what to type where /c is a chat channel, and link to it", %{conn: conn} do
    html = conn |> get("/help/typing-commands") |> html_response(200)
    assert html =~ "!why quest"
    assert html =~ "/cc stuck"
    assert html =~ ~s(id="if-c-is-a-chat-channel-in-your-language")

    for {slug, command} <- [{"reporting-bugs", "!bug"}, {"getting-unstuck", "!stuck"}] do
      html = conn |> get("/help/#{slug}") |> html_response(200)
      assert html =~ command
      assert html =~ ~s(href="/help/typing-commands#if-c-is-a-chat-channel-in-your-language")
    end
  end

  test "the travelling guide renders with its title", %{conn: conn} do
    html = conn |> get("/help/getting-around") |> html_response(200)
    assert title(html) == "Getting around · Help · Bezgelor"
    assert html =~ "Transmat Terminal"
    assert html =~ "Dash not ready"
  end

  test "the guides for the commands everyone can use are listed, and link to each other", %{conn: conn} do
    html = conn |> get("/help") |> html_response(200)

    for slug <- ~w(typing-commands getting-unstuck getting-around asking-why how-complete-is-it remembering-the-original) do
      assert html =~ ~s(href="/help/#{slug}")
    end

    assert conn |> get("/help/getting-unstuck") |> html_response(200) =~ "/c stuck cancel"
    assert conn |> get("/help/getting-unstuck") |> html_response(200) =~ ~s(href="/help/getting-around")
    assert conn |> get("/help/asking-why") |> html_response(200) =~ "fully understand yet"
    assert conn |> get("/help/how-complete-is-it") |> html_response(200) =~ ~s(href="/help/remembering-the-original")
    assert conn |> get("/help/remembering-the-original") |> html_response(200) =~ "not a fact"
    # the bug guide points at them
    assert conn |> get("/help/reporting-bugs") |> html_response(200) =~ ~s(href="/help/getting-unstuck")
  end

  test "every guide renders", %{conn: conn} do
    for page <- PlayerDocs.pages() do
      assert conn |> get(page.path) |> html_response(200) =~ page.title
    end
  end

  test "the old release notes address leads to the Community page", %{conn: conn} do
    assert conn |> get("/help/release-notes") |> redirected_to() == "/community/release-notes"
  end

  test "the release notes page shows each release's sections, each with its icon", %{conn: conn} do
    html = conn |> get("/community/release-notes") |> html_response(200)
    assert title(html) == "Release notes · Bezgelor"
    entries = BezgelorWorld.BugReport.ReleaseNotes.entries()

    for e <- entries, do: assert(html =~ ~s(id="release-#{e.date}"))
    for label <- ["New Features", "Improvements", "Fixes"], do: assert(html =~ label)
    for icon <- ~w(hero-sparkles hero-arrow-up-circle hero-wrench-screwdriver), do: assert(html =~ icon)
    assert html =~ "Field Kit "
    assert html =~ "Reported by players"
    refute html =~ ">Server<"

    # a section shows only when it has items: one heading for each section of each release
    headings = Regex.scan(~r/<h3[^>]*>/, html) |> length()
    assert headings == entries |> Enum.map(&length(&1.sections)) |> Enum.sum()
  end

  test "a release's known issues have their own section after its fixes, with its icon", %{conn: conn} do
    html = conn |> get("/community/release-notes") |> html_response(200)
    entries = BezgelorWorld.BugReport.ReleaseNotes.entries()
    entry = Enum.find(entries, fn e -> Enum.any?(e.sections, &(&1.key == :known_issues)) end)
    assert entry, "no release has a Known Issues section"

    [_, article] = String.split(html, ~s(id="release-#{entry.date}"), parts: 2)
    [article, _] = String.split(article, "</article>", parts: 2)

    [before_known, known] = String.split(article, ~s(class="rel-sec rel-known"), parts: 2)
    assert before_known =~ ~s(class="rel-sec rel-fixed")
    assert known =~ "hero-exclamation-triangle"
    assert known =~ ~r/<h3[^>]*>\s*<span[^>]*><\/span>\s*Known Issues\s*<\/h3>/

    escape = &(&1 |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string())
    known_items = Enum.find(entry.sections, &(&1.key == :known_issues)).items

    for item <- known_items do
      assert known =~ escape.(item.text)
      refute before_known =~ escape.(item.text)
    end

    refute article =~ "Known issue:"
  end

  test "a tag after a release line has no space inside its edges, so it cannot break after its left border",
       %{conn: conn} do
    html = conn |> get("/community/release-notes") |> html_response(200)
    assert html =~ ~r/>Reported by players<\/span>/
    assert html =~ ~r/>Community contribution<\/span>/
    refute html =~ ~r/>\s+Reported by players\s+<\/span>/
  end

  test "the release notes page opens the newest three releases and folds the older ones away", %{conn: conn} do
    html = conn |> get("/community/release-notes") |> html_response(200)
    entries = BezgelorWorld.BugReport.ReleaseNotes.entries()
    {newest, earlier} = Enum.split(entries, 3)
    assert earlier != []

    [before_fold, folded] = String.split(html, ~s(<details id="earlier-releases"), parts: 2)
    [folded, _after] = String.split(folded, "</details>", parts: 2)
    escape = &(&1 |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string())

    assert folded =~ "Earlier releases (#{length(earlier)})"

    for e <- newest do
      assert before_fold =~ ~s(id="release-#{e.date}")
      assert before_fold =~ escape.(e.title)
    end

    for e <- earlier do
      assert folded =~ ~s(id="release-#{e.date}")
      refute before_fold =~ ~s(id="release-#{e.date}")
    end

    assert folded =~ escape.(hd(earlier).title)

    # newest first: the anchors appear in the order of the file
    dates = Regex.scan(~r/id="release-([\d-]+)"/, html) |> Enum.map(&List.last/1)
    assert dates == Enum.map(entries, & &1.date)
  end

  test "the Community menu and page link to the release notes, under the roadmap", %{conn: conn} do
    links = Enum.flat_map(BezgelorPortalWeb.CommunityDocs.nav(), fn {_, links} -> links end)
    hrefs = Enum.map(links, &elem(&1, 1))
    roadmap = Enum.find_index(hrefs, &(&1 == "/community/docs/roadmap"))
    assert Enum.at(hrefs, roadmap + 1) == "/community/release-notes"

    html = conn |> get("/community") |> html_response(200)
    assert html =~ ~s(id="release-notes")
  end

  test "an unknown guide is a styled 404", %{conn: conn} do
    html = conn |> get("/help/nope") |> html_response(404)
    assert html =~ "Page not found"
    assert conn |> get("/help/..%2Fcommunity%2Ffidelity-map") |> response(404)
  end

  test "the footer, the download FAQ and the community page link to it", %{conn: conn} do
    for path <- ["/", "/download", "/community", "/about", "/news"] do
      assert conn |> get(path) |> html_response(200) =~ ~s(href="/help"), path
    end

    assert conn |> get("/download") |> html_response(200) =~ "/help/reporting-bugs"
    assert conn |> get("/community") |> html_response(200) =~ ~s(href="/help")
    assert conn |> get("/news") |> html_response(200) =~ "/help/reporting-bugs"
  end
end
