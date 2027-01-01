defmodule BezgelorPortalWeb.ContentController do
  use BezgelorPortalWeb, :controller

  alias BezgelorPortalWeb.{Language, News}
  alias BezgelorWorld.BugReport.ReleaseNotes

  def about(conn, _params) do
    render_page(
      conn,
      :about,
      "About",
      "What Bezgelor is, who it builds on (NexusForever, Carbine's WildStar) and how to contribute."
    )
  end

  def terms(conn, _params) do
    render_page(
      conn,
      :terms,
      "Terms of Service",
      "Draft terms for playing on Bezgelor, an unofficial WildStar fan server that is still in development."
    )
  end

  def privacy(conn, _params) do
    render_page(
      conn,
      :privacy,
      "Privacy Policy",
      "Draft privacy policy: what Bezgelor records, how long it keeps it and what is published."
    )
  end

  def download(conn, _params) do
    render_page(
      conn,
      :download,
      "Download",
      "What you need to connect to Bezgelor: your own WildStar client, an account and the launcher.",
      field_kit_version: BezgelorPortal.FieldKit.version(),
      field_kit_sha256:
        case BezgelorPortal.FieldKit.sha256() do
          {:ok, sha256} -> sha256
          {:error, _} -> nil
        end,
      linux_installer_url: BezgelorPortal.LinuxInstaller.installer_url(conn),
      linux_installer_sha256:
        case BezgelorPortal.LinuxInstaller.sha256(
               conn.host,
               BezgelorPortal.LinuxInstaller.installer_url(conn)
             ) do
          {:ok, sha256} -> sha256
          {:error, _} -> nil
        end
    )
  end

  def community(conn, _params) do
    render_page(
      conn,
      :community,
      "Community",
      if(BezgelorPortalWeb.Community.discord?(),
        do: "Talk with other Bezgelor players and testers on Discord and follow development on GitHub.",
        else: "Follow Bezgelor's development on GitHub and help us get it right."
      )
    )
  end

  # The newest releases show open; every older one sits in a collapsed "Earlier releases" block.
  @open_releases 3

  # The notes read in the reader's language where they are translated. The rest of the page is in English.
  def release_notes(conn, params) do
    entries = conn.assigns[:release_entries] || ReleaseNotes.entries()
    languages = [Language.default() | ReleaseNotes.languages(entries)]
    accepted = conn |> get_req_header("accept-language") |> Enum.join(",")
    language = Language.choose(params["lang"], accepted, languages)
    {newest, earlier} = entries |> ReleaseNotes.in_language(language) |> Enum.split(@open_releases)

    conn
    # A cache between here and the reader must not give one reader's language to the next.
    |> put_resp_header("vary", "accept-language")
    |> render_page(
      :release_notes,
      "Release notes",
      "What changed in Bezgelor, release by release: new features, improvements and fixes, and who helped.",
      language: language,
      languages: languages,
      newest: newest,
      earlier: earlier
    )
  end

  def news(conn, _params) do
    render_page(
      conn,
      :news,
      "News",
      "News from Bezgelor: what has been built, what has been tested and what we are still guessing.",
      posts: News.all()
    )
  end

  defp render_page(conn, template, title, description, extra \\ []) do
    conn
    |> assign(:page_title, title)
    |> assign(:meta_description, description)
    |> render(template, [current_account: conn.assigns[:current_account]] ++ extra)
  end
end
