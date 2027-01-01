defmodule BezgelorPortalWeb.ReleaseNotesFeedController do
  @moduledoc """
  The release notes (`BezgelorWorld.BugReport.ReleaseNotes`) in two forms other than the page (#1181):

    * `GET /community/release-notes.atom`: an Atom feed of the newest releases, for feed readers and the
      feed bots of Discord servers. An entry keeps its id and its date, and a hotfix moves its `updated`.
    * `GET /community/release-notes.json`: every release, for programs.

  Both are public, and the notes change only with the server's version, so they may be cached for a while.
  """
  use BezgelorPortalWeb, :controller

  alias BezgelorWorld.BugReport.ReleaseNotes

  @page "/community/release-notes"
  @newest 15

  def atom(conn, _params) do
    conn
    |> cached()
    |> put_resp_content_type("application/atom+xml")
    |> send_resp(200, feed(ReleaseNotes.entries()))
  end

  def data(conn, _params) do
    conn
    |> cached()
    |> json(%{
      url: page(),
      releases: Enum.map(ReleaseNotes.entries(), &release/1)
    })
  end

  @doc "The Atom document for these entries, newest first."
  @spec feed([ReleaseNotes.entry()]) :: String.t()
  def feed(entries) do
    entries = Enum.take(entries, @newest)
    updated = entries |> Enum.map(&updated/1) |> Enum.max(fn -> "1970-01-01" end)

    """
    <?xml version="1.0" encoding="utf-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom">
      <title>Bezgelor release notes</title>
      <id>#{text(page())}</id>
      <link rel="alternate" type="text/html" href="#{text(page())}"/>
      <link rel="self" type="application/atom+xml" href="#{text(page() <> ".atom")}"/>
      <updated>#{moment(updated)}</updated>
      <author><name>Bezgelor</name></author>
    #{Enum.map_join(entries, "", &entry/1)}</feed>
    """
  end

  defp entry(entry) do
    """
      <entry>
        <title>#{entry |> ReleaseNotes.heading() |> text()}</title>
        <id>#{text(address(entry))}</id>
        <link rel="alternate" type="text/html" href="#{text(address(entry))}"/>
        <published>#{moment(entry.date)}</published>
        <updated>#{moment(updated(entry))}</updated>
        <content type="text">#{entry |> ReleaseNotes.body() |> text()}</content>
      </entry>
    """
  end

  defp release(entry) do
    %{
      version: entry.version,
      date: entry.date,
      title: entry.title,
      url: address(entry),
      sections:
        for(
          s <- entry.sections,
          do: %{key: s.key, label: s.label, items: Enum.map(s.items, &item/1)}
        ),
      hotfixes:
        for(
          r <- entry.point_releases,
          do: %{version: r.version, date: r.date, items: Enum.map(r.items, &item/1)}
        )
    }
  end

  defp item(item), do: Map.take(item, [:text, :group, :credit, :field_kit])

  # The day of the release's last change: its newest hotfix, or its own.
  defp updated(entry), do: Enum.max([entry.date | Enum.map(entry.point_releases, & &1.date)])

  defp page, do: BezgelorPortalWeb.Endpoint.url() <> @page
  defp address(entry), do: "#{page()}#release-#{entry.date}"
  defp moment(date), do: date <> "T00:00:00Z"
  defp text(text), do: Plug.HTML.html_escape(text)

  defp cached(conn), do: put_resp_header(conn, "cache-control", "public, max-age=300")
end
