defmodule BezgelorPortalWeb.ReleaseNotesFeedTest do
  @moduledoc "The release notes as an Atom feed and as JSON (#1181)."
  use BezgelorPortalWeb.ConnCase
  @moduletag :no_client_data

  alias BezgelorPortalWeb.ReleaseNotesFeedController
  alias BezgelorWorld.BugReport.ReleaseNotes

  # A document `:xmerl_scan` can read, and the texts at a path of it (it stops with an exit on malformed XML).
  defp parse(xml) do
    {doc, _rest} = xml |> :binary.bin_to_list() |> :xmerl_scan.string(quiet: true)
    doc
  end

  defp texts(doc, path) do
    for node <- :xmerl_xpath.string(String.to_charlist(path), doc),
        do: node |> then(&:xmerl_xpath.string(~c"string(.)", &1)) |> elem(2) |> to_string()
  end

  test "a feed reader gets the newest releases, whatever it says it accepts" do
    newest = Enum.take(ReleaseNotes.entries(), 15)

    for accept <- ["application/atom+xml", "application/xml", "*/*", "text/html"] do
      conn =
        build_conn() |> put_req_header("accept", accept) |> get("/community/release-notes.atom")

      doc = conn |> response(200) |> parse()

      assert conn |> get_resp_header("content-type") |> hd() =~ "application/atom+xml"
      assert texts(doc, "/feed/entry/title") == Enum.map(newest, &ReleaseNotes.heading/1)
      assert length(Enum.uniq(texts(doc, "/feed/entry/id"))) == length(newest)
    end
  end

  test "a title with markup in it is text, and a hotfix moves the day of the last change" do
    {:ok, entries} =
      ReleaseNotes.parse(
        Jason.encode!([
          %{
            date: "2026-12-16",
            title: "Fights and finds",
            version: "1.2.5",
            fixed: ["The door \"opens\" again."],
            point_releases: [
              %{version: "1.2.5.1", date: "2026-12-18", fixed: ["The lift works."]}
            ]
          }
        ])
      )

    # (the notes file refuses markup characters; the feed does not rely on that)
    entries = Enum.map(entries, &%{&1 | title: "Fights & <finds>"})
    doc = entries |> ReleaseNotesFeedController.feed() |> parse()

    assert texts(doc, "/feed/entry/title") == ["1.2.5: Fights & <finds>"]
    assert texts(doc, "/feed/entry/published") == ["2026-12-16T00:00:00Z"]
    assert texts(doc, "/feed/entry/updated") == ["2026-12-18T00:00:00Z"]
    assert texts(doc, "/feed/updated") == ["2026-12-18T00:00:00Z"]
    assert [body] = texts(doc, "/feed/entry/content")
    assert body =~ ~s(The door "opens" again.)
    assert body =~ "The lift works."
  end

  test "programs get every release as JSON", %{conn: conn} do
    json = conn |> get("/community/release-notes.json") |> json_response(200)
    entries = ReleaseNotes.entries()

    assert Enum.map(json["releases"], & &1["date"]) == Enum.map(entries, & &1.date)

    for {told, entry} <- Enum.zip(json["releases"], entries) do
      assert told["url"] =~ "/community/release-notes#release-#{entry.date}"

      assert for(s <- told["sections"], i <- s["items"], do: i["text"]) ==
               for(s <- entry.sections, i <- s.items, do: i.text)
    end
  end

  test "the page names both", %{conn: conn} do
    html = conn |> get("/community/release-notes") |> html_response(200)
    assert html =~ ~r/<link[^>]*rel="alternate"[^>]*href="\/community\/release-notes\.atom"/s
    assert html =~ ~s(href="/community/release-notes.json")
    refute build_conn() |> get("/about") |> html_response(200) =~ "application/atom+xml"
  end
end
