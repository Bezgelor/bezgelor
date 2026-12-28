defmodule BezgelorPortalWeb.DownloadPlatformsTest do
  use BezgelorPortalWeb.ConnCase, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias BezgelorPortalWeb.SiteComponents

  # The download page's "Choose your platform" section: every system has a card and a guide, each
  # carries an honest badge, and the guides are all in the HTML so the page works without JavaScript.

  @platforms ~w(windows linux steam-deck mac)

  test "the page lists all four systems, each with a card and its own guide", %{conn: conn} do
    html = conn |> get("/download") |> html_response(200)

    assert html =~ "Choose your platform"

    for platform <- @platforms do
      assert html =~ ~s(data-platform="#{platform}"), "no card for #{platform}"
      assert html =~ ~s(href="#platform-#{platform}"), "no link to the #{platform} guide"
      assert html =~ ~s(id="platform-#{platform}"), "no #{platform} guide"

      assert html =~ ~s(data-platform-guide="#{platform}"),
             "the #{platform} guide is not picker-aware"
    end

    for name <- ["Windows", "Linux", "Steam Deck", "Mac"] do
      assert html =~ ~r/<span class="text-lg font-bold text-white">#{name}<\/span>/, name
    end
  end

  test "every system carries its status: Windows supported, Linux and Mac in testing, Steam Deck untested",
       %{conn: conn} do
    html = conn |> get("/download") |> html_response(200)

    # two badges per system (its card and its guide heading)
    assert length(Regex.scan(~r/data-status="supported"/, html)) == 2
    assert length(Regex.scan(~r/data-status="in_testing"/, html)) == 4
    assert length(Regex.scan(~r/data-status="untested"/, html)) == 2

    assert html =~ "Supported</span>: fully tested."
    assert html =~ "In testing</span>: works on the configurations listed"
    assert html =~ "Untested</span>: not yet run"
    refute html =~ "Draft"
    refute html =~ "community-tested"

    for {platform, status} <- [
          {"windows", "supported"},
          {"linux", "in_testing"},
          {"steam-deck", "untested"},
          {"mac", "in_testing"}
        ] do
      guide = guide_html(html, platform)
      assert guide =~ ~s(data-status="#{status}"), platform

      for other <- ~w(supported in_testing untested) -- [status] do
        refute guide =~ ~s(data-status="#{other}"), "#{platform} also shows #{other}"
      end
    end
  end

  test "without JavaScript every guide is shown: none is rendered hidden", %{conn: conn} do
    html = conn |> get("/download") |> html_response(200)

    refute html =~ ~r/data-platform-guide="[a-z-]+"[^>]*\shidden/
    assert html =~ ~s(data-platform-picker)
  end

  test "the Linux card and guide link to the Linux client guide, which renders", %{conn: conn} do
    html = conn |> get("/download") |> html_response(200)
    assert guide_html(html, "linux") =~ ~s(href="/community/docs/linux-client")

    linux = conn |> get("/community/docs/linux-client") |> html_response(200)
    assert linux =~ "Running the WildStar client on Linux"
    assert linux =~ "doc-prose"

    index = conn |> get("/community/docs") |> html_response(200)
    assert index =~ ~s(href="/community/docs/linux-client")
  end

  # The Linux steps are tested in linux_installer_test.exs.

  test "the Windows steps keep the launcher, the client folder and the Field Kit", %{conn: conn} do
    html = conn |> get("/download") |> html_response(200)
    windows = guide_html(html, "windows")

    assert windows =~ "C:\\Program Files (x86)\\NCSOFT\\WildStar\\Client64"
    assert windows =~ "Download Launcher"
    assert windows =~ ~s(href="/downloads/bezgelor-launcher.bat")
    assert windows =~ ~s(href="/downloads/field-kit.zip")
  end

  test "the Steam Deck guide says it is untested and links to its guide page", %{conn: conn} do
    html = conn |> get("/download") |> html_response(200)

    guide = guide_html(html, "steam-deck")
    assert guide =~ "This configuration has not yet been tested."
    assert guide =~ "An installer script for this platform is planned."
    assert guide =~ ~s(href="/community/docs/steam-deck")

    page = conn |> get("/community/docs/steam-deck") |> html_response(200)
    assert page =~ "Running the WildStar client on a Steam Deck"
    assert page =~ "Untested"
    assert page =~ "This configuration has not yet been tested."
    assert page =~ "Tester checklist"
    refute page =~ "UNTESTED"
    refute page =~ "Draft"
  end

  test "the Mac guide installs with the script, starts from the application and links its guide page",
       %{conn: conn} do
    html = conn |> get("/download") |> html_response(200)

    guide = guide_html(html, "mac")
    assert guide =~ "tools/macos/bezgelor-macos.sh install"
    assert guide =~ "WildStar (Bezgelor)"
    assert guide =~ ~s(href="/community/docs/macos")
    refute guide =~ "has not yet been tested"
    refute guide =~ "An installer script for this platform is planned."

    page = conn |> get("/community/docs/macos") |> html_response(200)
    assert page =~ "Running the WildStar client on a Mac"
    assert page =~ "In testing"
    assert page =~ "tools/macos/bezgelor-macos.sh install"
    assert page =~ "Tester checklist"
    refute page =~ "has not yet been tested"
    refute page =~ "UNTESTED"
    refute page =~ "Draft"
  end

  test "the field kit install steps say they are for Windows", %{conn: conn} do
    html = conn |> get("/download") |> html_response(200)
    assert html =~ "The steps below are for Windows."
  end

  test "a tell-us line points at the in-game bug report and the issue channel", %{conn: conn} do
    html = conn |> get("/download") |> html_response(200)

    tell =
      html
      |> String.split(~s(id="tell-us"), parts: 2)
      |> Enum.at(1, "")
      |> String.split("</div>")
      |> hd()

    assert tell =~ "Tell us how it went"
    assert tell =~ "/c bug"
    assert tell =~ "Report a problem"
    assert tell =~ "GitHub issue"
  end

  test "the home page names the systems and says which are tested", %{conn: conn} do
    html = conn |> get("/") |> html_response(200)
    assert html =~ "Windows, Linux, Steam Deck or Mac"
    assert html =~ "says which ones are tested"
  end

  test "the platform badge renders its label and status" do
    for {status, label} <- [
          supported: "Supported",
          in_testing: "In testing",
          untested: "Untested"
        ] do
      badge = render_component(&SiteComponents.platform_badge/1, status: status)
      assert badge =~ label
      assert badge =~ ~s(data-status="#{status}")
      assert SiteComponents.platform_badge_label(status) == label
    end
  end

  # The HTML of one guide: from its opening tag to the next guide (or the Tell-us line).
  defp guide_html(html, platform) do
    [_, rest] = String.split(html, ~s(id="platform-#{platform}"), parts: 2)

    rest
    |> String.split(~r/id="(platform-|tell-us)/, parts: 2)
    |> hd()
  end
end
