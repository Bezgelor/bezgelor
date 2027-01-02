defmodule BezgelorPortalWeb.ReleaseLanguagesTest do
  @moduledoc """
  The release notes page reads in the reader's language where the file has a translation, and in English
  where it has none.
  """
  use BezgelorPortalWeb.ConnCase
  @moduletag :no_client_data

  alias BezgelorWorld.BugReport.ReleaseNotes

  @path "/community/release-notes"

  defp translated(conn) do
    json =
      Jason.encode!([
        %{
          "date" => "2026-12-18",
          "version" => "1.2.5",
          "title" => "The title",
          "locale" => %{"fr" => "(fr) title"},
          "fixed" => [
            %{
              "text" => "First line.",
              "credit" => "Reported by players",
              "locale" => %{"fr" => "(fr) first.", "de" => "(de) first."}
            },
            "Second line."
          ],
          "point_releases" => [
            %{
              "version" => "1.2.5.1",
              "date" => "2026-12-19",
              "fixed" => [%{"text" => "Hotfix line.", "locale" => %{"fr" => "(fr) hotfix."}}]
            }
          ]
        }
      ])

    {:ok, entries} = ReleaseNotes.parse(json)
    assign(conn, :release_entries, entries)
  end

  defp page(conn, path \\ @path), do: conn |> get(path) |> html_response(200)

  test "the browser's language is shown, a line without a translation in English", %{conn: conn} do
    html = conn |> translated() |> put_req_header("accept-language", "fr-FR,en;q=0.5") |> page()

    assert html =~ ~s(<h2 lang="fr">\(fr\) title</h2>)

    assert html =~
             ~r/<span lang="fr">\(fr\) first\.<\/span>\s*<span class="credit">Reported by players/

    assert html =~ ~s(<span lang="fr">\(fr\) hotfix.</span>)
    assert html =~ "Second line."
    refute html =~ "First line."
    refute html =~ "(de)"
  end

  test "the language chosen on the page wins over the browser's", %{conn: conn} do
    conn = conn |> translated() |> put_req_header("accept-language", "fr")

    html = page(conn, @path <> "?lang=de")
    assert html =~ "(de) first."
    assert html =~ "<h2>The title</h2>"
    refute html =~ "(fr)"

    html = page(conn, @path <> "?lang=en")
    assert html =~ "First line."
    refute html =~ "(fr)"
  end

  test "the page links every language that has a translation and marks the one shown", %{
    conn: conn
  } do
    html = conn |> translated() |> page(@path <> "?lang=de")
    [_, switch] = String.split(html, ~s(id="release-languages"), parts: 2)
    [switch, _] = String.split(switch, "</nav>", parts: 2)

    links =
      Regex.scan(~r/<a href="([^"]+)" lang="(\w+)"([^>]*)>/, switch, capture: :all_but_first)

    assert for([href, code, rest] <- links, do: {href, code, rest =~ "aria-current"}) == [
             {@path <> "?lang=en", "en", false},
             {@path <> "?lang=fr", "fr", false},
             {@path <> "?lang=de", "de", true}
           ]
  end

  test "without a translation in the file the page is in English and has no switch", %{conn: conn} do
    {:ok, entries} =
      ReleaseNotes.parse(
        Jason.encode!([%{"date" => "2026-12-18", "title" => "T", "fixed" => ["A fix."]}])
      )

    conn = conn |> assign(:release_entries, entries) |> put_req_header("accept-language", "fr")
    html = page(conn, @path <> "?lang=fr")

    assert html =~ "A fix."
    refute html =~ "release-languages"
  end

  test "a cache is told that the answer depends on the browser's language", %{conn: conn} do
    assert conn |> translated() |> get(@path) |> get_resp_header("vary") == ["accept-language"]
  end
end
