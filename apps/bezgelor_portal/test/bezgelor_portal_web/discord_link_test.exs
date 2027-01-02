defmodule BezgelorPortalWeb.DiscordLinkTest do
  @moduledoc """
  Linking a Discord account from the settings page (issue #2048): a fresh password (or a
  two-factor code) starts it, the OAuth2 authorization-code flow with `state` bound to the session
  and PKCE finishes it, and the access token is used once for `/users/@me`. Discord is a fake
  (`config :bezgelor_portal, :discord_oauth, req_options: [plug: ...]`); no test reaches the
  network. Without a Discord application configured the section is hidden and the routes are 404.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  import Ecto.Query

  alias BezgelorCrypto.Totp
  alias BezgelorDb.{Accounts, Repo, TwoFactor}
  alias BezgelorDb.Schema.{Account, AdminAuditLog}

  @client_id "1234567890"
  @client_secret "test-client-secret"
  @discord_id "112233445566778899"
  @discord_user %{
    "id" => @discord_id,
    "username" => "alice_on_discord",
    "global_name" => "Alice"
  }

  setup do
    on_exit(fn -> Application.delete_env(:bezgelor_portal, :discord_oauth) end)
    :ok
  end

  # A fake Discord: answers the token exchange (checking the PKCE verifier against the challenge
  # the authorize URL carried, as Discord does), /users/@me and the revocation, and reports each
  # request to the test process.
  defp configure(opts \\ []) do
    test = self()
    user = Keyword.get(opts, :user, @discord_user)

    # A function plug (Req's `plug:` option): Req calls it in place, and ConnTest dispatches in
    # place, so it runs in the test process and the authorize URL's challenge is in its dictionary.
    fake = fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      method = conn.method |> String.downcase() |> String.to_atom()
      headers = Enum.group_by(conn.req_headers, &elem(&1, 0), &elem(&1, 1))
      send(test, {:discord, method, conn.request_path, headers, body})

      {status, response} =
        case {method, conn.request_path} do
          {:post, "/api/v10/oauth2/token"} ->
            form = URI.decode_query(body)
            challenge = Process.get(:challenge)

            if form["code_verifier"] && pkce(form["code_verifier"]) == challenge &&
                 form["code"] == "good-code" do
              {200,
               Jason.encode!(%{
                 access_token: "access-123",
                 token_type: "Bearer",
                 scope: "identify"
               })}
            else
              {400, Jason.encode!(%{error: "invalid_grant"})}
            end

          {:get, "/api/v10/users/@me"} ->
            {200, Jason.encode!(user)}

          {:post, "/api/v10/oauth2/token/revoke"} ->
            {200, ""}
        end

      Plug.Conn.send_resp(conn, status, response)
    end

    Application.put_env(:bezgelor_portal, :discord_oauth,
      client_id: @client_id,
      client_secret: @client_secret,
      req_options: [plug: fake]
    )
  end

  defp pkce(verifier), do: Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false)

  defp player(opts \\ []) do
    {:ok, account} =
      Accounts.create_account("p#{System.unique_integer([:positive])}@test.local", "password")

    if Keyword.get(opts, :two_factor, false) do
      secret = Totp.new_secret()
      {:ok, account} = TwoFactor.enable(account, secret, [])
      {Repo.get!(Account, account.id), secret}
    else
      {account, nil}
    end
  end

  defp login_as(account),
    do:
      build_conn()
      |> init_test_session(%{
        current_account_id: account.id,
        session_epoch: BezgelorPortal.Auth.session_epoch(account)
      })

  defp reload(account), do: Repo.get!(Account, account.id)

  defp audit(account, action) do
    Repo.all(
      from(l in AdminAuditLog,
        where: l.target_type == "account" and l.target_id == ^account.id and l.action == ^action
      )
    )
  end

  # The settings page: Link Discord, the password (or code), and the hidden form's token.
  defp reauth_for_link(account, field \\ {"password", "password"}) do
    {:ok, view, _} = live(login_as(account), ~p"/settings")
    render_click(view, "discord_begin", %{"action" => "link"})
    {name, value} = field
    html = render_submit(view, "discord_reauth", %{"discord_reauth" => %{name => value}})
    {view, html}
  end

  defp link_token(html) do
    [_, token] = Regex.run(~r/name="link_token"[^>]*value="([^"]+)"/, html)
    token
  end

  # POST the token: the redirect to Discord, its query, and the conn carrying the session.
  defp start(account, token) do
    conn = post(login_as(account), ~p"/settings/discord/link", %{"link_token" => token})
    location = redirected_to(conn, 302)
    {conn, location}
  end

  defp authorize_query(location) do
    uri = URI.parse(location)
    {uri, URI.decode_query(uri.query || "")}
  end

  defp callback(conn, params) do
    conn |> recycle() |> get(~p"/settings/discord/callback?#{params}")
  end

  # The whole flow up to Discord's redirect back: {conn after start, authorize query}.
  defp started(account) do
    {_view, html} = reauth_for_link(account)
    {conn, location} = start(account, link_token(html))
    {_uri, query} = authorize_query(location)
    Process.put(:challenge, query["code_challenge"])
    {conn, query}
  end

  describe "without a Discord application" do
    test "the settings page has no Discord section and the routes are 404" do
      {account, _} = player()
      {:ok, _view, html} = live(login_as(account), ~p"/settings")
      refute html =~ "discord-link"
      refute html =~ "Link Discord"

      conn = get(login_as(account), ~p"/settings/discord/callback?code=x&state=y")
      assert conn.status == 404

      conn = post(login_as(account), ~p"/settings/discord/link", %{"link_token" => "x"})
      assert conn.status == 404
    end
  end

  describe "linking" do
    setup do
      configure()
      :ok
    end

    test "the settings page offers Link Discord" do
      {account, _} = player()
      {:ok, view, _} = live(login_as(account), ~p"/settings")
      assert has_element?(view, "#discord-link")
      assert has_element?(view, "#discord-link-button")
    end

    test "a wrong password gives no start token" do
      {account, _} = player()
      {_view, html} = reauth_for_link(account, {"password", "wrong"})
      assert html =~ "Current password is incorrect."
      refute html =~ "link_token"
    end

    test "the start sends the browser to Discord with scope identify, state and an S256 challenge" do
      {account, _} = player()
      {_view, html} = reauth_for_link(account)
      {_conn, location} = start(account, link_token(html))
      {uri, query} = authorize_query(location)

      assert uri.scheme == "https"
      assert uri.host == "discord.com"
      assert uri.path == "/oauth2/authorize"
      assert query["response_type"] == "code"
      assert query["client_id"] == @client_id
      assert query["scope"] == "identify"
      assert query["redirect_uri"] == url(~p"/settings/discord/callback")
      assert query["code_challenge_method"] == "S256"
      assert byte_size(query["state"]) >= 32
      assert byte_size(query["code_challenge"]) == 43
      refute location =~ @client_secret
    end

    test "a valid callback links the account, uses the token once and writes an audit row" do
      {account, _} = player()
      {conn, query} = started(account)

      conn = callback(conn, %{"code" => "good-code", "state" => query["state"]})
      assert redirected_to(conn) == ~p"/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "alice_on_discord"

      account = reload(account)
      assert account.discord_id == @discord_id
      assert account.discord_username == "alice_on_discord"
      assert account.discord_linked_at

      assert_received {:discord, :post, "/api/v10/oauth2/token", headers, body}
      form = URI.decode_query(body)
      assert form["grant_type"] == "authorization_code"
      assert form["code"] == "good-code"
      assert form["redirect_uri"] == url(~p"/settings/discord/callback")
      assert pkce(form["code_verifier"]) == query["code_challenge"]
      refute Map.has_key?(form, "client_secret")
      assert ["Basic " <> basic] = headers["authorization"]
      assert Base.decode64!(basic) == "#{@client_id}:#{@client_secret}"

      assert_received {:discord, :get, "/api/v10/users/@me", me_headers, _}
      assert me_headers["authorization"] == ["Bearer access-123"]

      # The token is revoked after the one call and never stored
      assert_received {:discord, :post, "/api/v10/oauth2/token/revoke", _, revoke_body}
      assert URI.decode_query(revoke_body)["token"] == "access-123"
      refute inspect(Repo.get!(Account, account.id)) =~ "access-123"

      assert [row] = audit(account, "account.discord_link")
      assert row.details["discord_id"] == "112233445566778899"
    end

    test "a forged state is refused before Discord is called" do
      {account, _} = player()
      {conn, _query} = started(account)

      conn = callback(conn, %{"code" => "good-code", "state" => "forged-state-value"})
      assert redirected_to(conn) == ~p"/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Start again"
      assert reload(account).discord_id == nil
      refute_received {:discord, _, _, _, _}
      assert audit(account, "account.discord_link") == []
    end

    test "a callback without a link started in this session is refused" do
      {account, _} = player()

      conn =
        get(
          login_as(account),
          ~p"/settings/discord/callback?#{%{"code" => "good-code", "state" => "anything"}}"
        )

      assert redirected_to(conn) == ~p"/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Start again"
      refute_received {:discord, _, _, _, _}
    end

    test "the state of an earlier start does not match the latest one" do
      {account, _} = player()
      {_conn, first} = started(account)
      {conn, second} = started(account)
      assert first["state"] != second["state"]

      conn = callback(conn, %{"code" => "good-code", "state" => first["state"]})
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Start again"
      assert reload(account).discord_id == nil
    end

    test "a callback is used once: the same state cannot finish a second link" do
      {account, _} = player()
      {conn, query} = started(account)

      conn = callback(conn, %{"code" => "good-code", "state" => query["state"]})
      assert reload(account).discord_id

      {:ok, _} = Accounts.unlink_discord(reload(account))
      conn = callback(conn, %{"code" => "good-code", "state" => query["state"]})
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Start again"
      assert reload(account).discord_id == nil
    end

    test "Discord refusing the PKCE verifier links nothing" do
      {account, _} = player()
      {conn, query} = started(account)
      # Discord holds a different challenge than the one this session's verifier answers
      Process.put(:challenge, "not-the-challenge")

      conn = callback(conn, %{"code" => "good-code", "state" => query["state"]})
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Discord did not confirm"
      assert reload(account).discord_id == nil
      refute_received {:discord, :get, "/api/v10/users/@me", _, _}
    end

    test "the player cancelling on Discord links nothing" do
      {account, _} = player()
      {conn, query} = started(account)

      conn = callback(conn, %{"error" => "access_denied", "state" => query["state"]})
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "cancelled"
      assert reload(account).discord_id == nil
      refute_received {:discord, _, _, _, _}
    end

    test "a Discord user linked to another account is refused with a clear message" do
      {other, _} = player()
      {:ok, _} = Accounts.link_discord(other, %{id: "112233445566778899", username: "someone"})

      {account, _} = player()
      {conn, query} = started(account)
      conn = callback(conn, %{"code" => "good-code", "state" => query["state"]})

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~
               "already linked to another Bezgelor account"

      assert reload(account).discord_id == nil
      assert reload(other).discord_id == @discord_id
    end

    test "a different Discord user within the cooldown after an unlink is refused" do
      {account, _} = player()

      {:ok, account} =
        Accounts.link_discord(account, %{id: "555555555555555555", username: "old"})

      {:ok, account} = Accounts.unlink_discord(account)

      {conn, query} = started(account)
      conn = callback(conn, %{"code" => "good-code", "state" => query["state"]})

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "unlinked recently"
      assert reload(account).discord_id == nil
    end
  end

  describe "a fresh authentication" do
    setup do
      configure()
      :ok
    end

    test "a start token for another account is refused" do
      {account, _} = player()
      {other, _} = player()
      {_view, html} = reauth_for_link(other)

      conn =
        post(login_as(account), ~p"/settings/discord/link", %{"link_token" => link_token(html)})

      assert redirected_to(conn) == ~p"/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Start again"
    end

    test "a forged or stale start token is refused" do
      {account, _} = player()

      conn = post(login_as(account), ~p"/settings/discord/link", %{"link_token" => "forged"})
      assert redirected_to(conn) == ~p"/settings"

      stale =
        Phoenix.Token.sign(BezgelorPortalWeb.Endpoint, "discord_link_start", {account.id, nil},
          signed_at: System.system_time(:second) - 120
        )

      conn = post(login_as(account), ~p"/settings/discord/link", %{"link_token" => stale})
      assert redirected_to(conn) == ~p"/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Start again"
    end

    test "a link started more than ten minutes ago cannot finish" do
      {account, _} = player()

      old =
        Phoenix.Token.encrypt(
          BezgelorPortalWeb.Endpoint,
          "discord_link",
          %{account_id: account.id, state: "old-state", verifier: String.duplicate("v", 43)},
          signed_at: System.system_time(:second) - 601
        )

      conn =
        build_conn()
        |> init_test_session(%{current_account_id: account.id, discord_link: old})
        |> get(~p"/settings/discord/callback?#{%{"code" => "good-code", "state" => "old-state"}}")

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Start again"
      refute_received {:discord, _, _, _, _}
    end

    test "with two-factor on, an authenticator code starts the link instead of the password" do
      {account, secret} = player(two_factor: true)
      {:ok, view, _} = live(login_as(account), ~p"/settings")
      html = render_click(view, "discord_begin", %{"action" => "link"})
      assert html =~ ~s(name="discord_reauth[code]")
      refute html =~ ~s(name="discord_reauth[password]")

      html = render_submit(view, "discord_reauth", %{"discord_reauth" => %{"code" => "000000"}})
      refute html =~ "link_token"

      code = Totp.code(secret, System.os_time(:second))
      html = render_submit(view, "discord_reauth", %{"discord_reauth" => %{"code" => code}})
      assert link_token(html)
    end
  end

  describe "the linked account on the settings page" do
    setup do
      configure()
      {account, _} = player()

      {:ok, account} =
        Accounts.link_discord(account, %{id: "112233445566778899", username: "alice_on_discord"})

      %{account: account}
    end

    test "shows the linked name and the date", %{account: account} do
      {:ok, view, html} = live(login_as(account), ~p"/settings")
      assert html =~ "alice_on_discord"
      assert html =~ Calendar.strftime(account.discord_linked_at, "%B %d, %Y")
      assert has_element?(view, "#discord-unlink-button")
      refute has_element?(view, "#discord-link-button")
    end

    test "unlinking needs the password and writes an audit row", %{account: account} do
      {:ok, view, _} = live(login_as(account), ~p"/settings")
      render_click(view, "discord_begin", %{"action" => "unlink"})

      html =
        render_submit(view, "discord_reauth", %{"discord_reauth" => %{"password" => "wrong"}})

      assert html =~ "Current password is incorrect."
      assert reload(account).discord_id == @discord_id

      html =
        render_submit(view, "discord_reauth", %{"discord_reauth" => %{"password" => "password"}})

      assert html =~ "unlinked"
      assert reload(account).discord_id == nil
      assert [row] = audit(account, "account.discord_unlink")
      assert row.details["discord_id"] == "112233445566778899"
    end

    test "an unlink event without the password step changes nothing", %{account: account} do
      {:ok, view, _} = live(login_as(account), ~p"/settings")
      render_submit(view, "discord_reauth", %{"discord_reauth" => %{"password" => "password"}})
      assert reload(account).discord_id == @discord_id
    end

    test "the badge opt-out is a checkbox, on by default", %{account: account} do
      {:ok, view, _} = live(login_as(account), ~p"/settings")
      assert has_element?(view, "#discord-badge-form input[name='show_badge'][checked]")

      view |> element("#discord-badge-form") |> render_change(%{"show_badge" => "false"})
      assert reload(account).discord_badge_hidden == true

      view |> element("#discord-badge-form") |> render_change(%{"show_badge" => "true"})
      assert reload(account).discord_badge_hidden == false
    end
  end
end
