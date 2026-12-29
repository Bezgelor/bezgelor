defmodule BezgelorPortalWeb.DiscordLinksTest do
  # Changes application config, so it must not run alongside the other page tests.
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :no_client_data

  alias BezgelorPortalWeb.Community

  @pages ~w(/ /about /terms /privacy /download /community /news /features /login /community/docs)

  setup do
    previous = Application.get_env(:bezgelor_portal, :discord_invite_url)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_portal, :discord_invite_url, previous),
        else: Application.delete_env(:bezgelor_portal, :discord_invite_url)
    end)
  end

  describe "with an invite set" do
    setup do
      Application.put_env(:bezgelor_portal, :discord_invite_url, "https://discord.gg/abc123")
      :ok
    end

    test "every page that offers Discord links to the one configured invite", %{conn: conn} do
      assert Community.discord_url() == "https://discord.gg/abc123"

      for path <- @pages do
        html = conn |> get(path) |> html_response(200)
        refute html =~ "discord.gg/bezgelor", path
        assert html =~ "https://discord.gg/abc123", "#{path} has no Discord link"
      end

      community = conn |> get("/community") |> html_response(200)
      assert community =~ ~s(id="chat")
      assert community =~ "Join Discord"

      home = conn |> get("/") |> html_response(200)
      assert home =~ "Discord chat"
    end

    test "the support wording offers Discord and GitHub issues", %{conn: conn} do
      login = conn |> get("/login") |> html_response(200)
      assert login =~ "Forgot your password?"
      assert login =~ ">Discord</a>"
      assert login =~ "GitHub issue"
    end
  end

  describe "with no invite" do
    for value <- [nil, "", "   ", "not a url", "javascript:alert(1)"] do
      test "#{inspect(value)} hides every Discord link", %{conn: conn} do
        if unquote(value) == nil,
          do: Application.delete_env(:bezgelor_portal, :discord_invite_url),
          else: Application.put_env(:bezgelor_portal, :discord_invite_url, unquote(value))

        refute Community.discord?()
        assert Community.discord_url() == nil

        for path <- @pages do
          html = conn |> get(path) |> html_response(200) |> String.replace(~r/<!--.*?-->/s, "")
          refute html =~ "discord.gg", "#{path} still links to Discord"
          refute html =~ "Join Discord", path
          refute html =~ "Discord chat", path
          refute html =~ ~s(aria-label="Discord"), path
          refute html =~ "javascript:alert", path
        end
      end
    end

    test "support wording falls back to GitHub issues and the in-game command", %{conn: conn} do
      Application.delete_env(:bezgelor_portal, :discord_invite_url)

      login = conn |> get("/login") |> html_response(200)
      assert login =~ "Forgot your password?"
      assert login =~ "GitHub issue"
      refute login =~ ">Discord</a>"

      download = conn |> get("/download") |> html_response(200)
      assert download =~ "GitHub issue"
      assert download =~ "/c bug"
      refute download =~ ">Discord</a>"

      about = conn |> get("/about") |> html_response(200)
      assert about =~ "GitHub issues"
      assert about =~ "/c bug"

      news = conn |> get("/news") |> html_response(200)
      assert news =~ "Follow on GitHub"

      community = conn |> get("/community") |> html_response(200)
      refute community =~ ~s(id="chat")
      assert community =~ "github.com/Bezgelor/bezgelor"

      footer_support = conn |> get("/") |> html_response(200)
      assert footer_support =~ "/c bug"
      assert footer_support =~ "github.com/Bezgelor/bezgelor/issues"
    end
  end
end
