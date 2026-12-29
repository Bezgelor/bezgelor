defmodule BezgelorPortalWeb.OidcControllerTest do
  @moduledoc """
  Signing in to the registered site with a Bezgelor account (docs/design/openid-provider.md):
  OpenID Connect's authorisation code flow with PKCE, played from the site's side.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag no_client_data: :database

  import Ecto.Query
  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias BezgelorCrypto.Totp
  alias BezgelorDb.{Accounts, Repo, TwoFactor}
  alias BezgelorDb.Schema.{Account, AdminAuditLog, OidcCode, OidcSubject}
  alias BezgelorDb.Oidc, as: Store
  alias BezgelorPortal.Oidc
  alias Swoosh.Adapters.Local.Storage.Memory, as: Mailbox

  @issuer "https://portal.example.invalid"
  @client_id "site"
  @redirect_uri "https://site.example.invalid/auth/callback"
  # A character that form encoding changes, as a generated secret may hold
  @secret "s3cret+with/odd=chars"
  @password "hunter22hunter"

  setup_all do
    key = :public_key.generate_key({:rsa, 2048, 65_537})
    {:ok, pem: :public_key.pem_encode([:public_key.pem_entry_encode(:RSAPrivateKey, key)])}
  end

  setup %{pem: pem} do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    configure(
      issuer: @issuer,
      client_id: @client_id,
      client_name: "The Site",
      redirect_uri: @redirect_uri,
      client_secret_sha256: Base.encode16(:crypto.hash(:sha256, @secret), case: :lower),
      signing_key: Base.encode64(pem)
    )

    on_exit(fn -> Application.delete_env(:bezgelor_portal, :oidc_provider) end)

    {:ok, account} = Accounts.create_account("o#{unique()}@example.invalid", @password)
    {:ok, account: Repo.get!(Account, account.id), ip: unique_ip()}
  end

  defp configure(settings), do: Application.put_env(:bezgelor_portal, :oidc_provider, settings)
  defp settings, do: Application.get_env(:bezgelor_portal, :oidc_provider)
  defp unique, do: System.unique_integer([:positive])

  defp unique_ip do
    n = unique()
    "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"
  end

  # A visitor behind the proxy, with an address of their own for the limits.
  defp visitor(ip), do: build_conn() |> put_req_header("x-forwarded-for", ip)

  defp signed_in(ip, account),
    do: visitor(ip) |> init_test_session(%{current_account_id: account.id})

  defp verifier, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
  defp challenge(v), do: Base.url_encode64(:crypto.hash(:sha256, v), padding: false)

  defp request(verifier, changes \\ %{}) do
    %{
      "response_type" => "code",
      "client_id" => @client_id,
      "redirect_uri" => @redirect_uri,
      "scope" => "openid profile email",
      "state" => "state-1",
      "nonce" => "nonce-1",
      "code_challenge" => challenge(verifier),
      "code_challenge_method" => "S256"
    }
    |> Map.merge(changes)
    |> Map.reject(fn {_, v} -> v == nil end)
  end

  # The query of a redirect back to the site.
  defp returned(conn) do
    uri = conn |> redirected_to() |> URI.parse()
    assert URI.to_string(%{uri | query: nil}) == @redirect_uri
    URI.decode_query(uri.query)
  end

  # For an account that has agreed before.
  defp code(ip, account, verifier) do
    agreed(account)
    query = signed_in(ip, account) |> get("/oauth/authorize", request(verifier)) |> returned()
    assert query["state"] == "state-1"
    assert is_binary(query["code"])
    query["code"]
  end

  defp agreed(account), do: Store.consent(account.id, @client_id, "openid email")

  defp basic(id \\ @client_id, secret \\ @secret),
    do: "Basic " <> Base.encode64(URI.encode_www_form(id) <> ":" <> URI.encode_www_form(secret))

  defp exchange(ip, code, verifier, changes \\ %{}, auth \\ basic()) do
    body =
      %{
        "grant_type" => "authorization_code",
        "code" => code,
        "redirect_uri" => @redirect_uri,
        "client_id" => @client_id,
        "code_verifier" => verifier
      }
      |> Map.merge(changes)
      |> Map.reject(fn {_, v} -> v == nil end)

    conn = visitor(ip) |> put_req_header("content-type", "application/x-www-form-urlencoded")
    conn = if auth, do: put_req_header(conn, "authorization", auth), else: conn
    post(conn, "/oauth/token", URI.encode_query(body))
  end

  defp error(conn, status), do: json_response(conn, status)["error"]

  # The claims of an ID token, after checking its signature with what the key set endpoint serves.
  defp claims(id_token) do
    [header, payload, signature] = String.split(id_token, ".")
    %{"alg" => "RS256", "kid" => kid} = header |> unb64() |> Jason.decode!()

    %{"keys" => keys} = build_conn() |> get("/oauth/jwks") |> json_response(200)
    assert [%{"kty" => "RSA", "n" => n, "e" => e}] = Enum.filter(keys, &(&1["kid"] == kid))
    public = {:RSAPublicKey, :binary.decode_unsigned(unb64(n)), :binary.decode_unsigned(unb64(e))}

    assert :public_key.verify(header <> "." <> payload, :sha256, unb64(signature), public)
    refute :public_key.verify(header <> "." <> payload <> "x", :sha256, unb64(signature), public)
    payload |> unb64() |> Jason.decode!()
  end

  defp unb64(text), do: Base.url_decode64!(text, padding: false)

  describe "the public documents" do
    test "discovery names the issuer and the endpoints, without a session" do
      conn = get(build_conn(), "/.well-known/openid-configuration")
      doc = json_response(conn, 200)

      assert doc["issuer"] == @issuer
      assert doc["authorization_endpoint"] == @issuer <> "/oauth/authorize"
      assert doc["token_endpoint"] == @issuer <> "/oauth/token"
      assert doc["jwks_uri"] == @issuer <> "/oauth/jwks"
      assert doc["code_challenge_methods_supported"] == ["S256"]
      assert doc["id_token_signing_alg_values_supported"] == ["RS256"]
      assert conn.resp_cookies == %{}
    end

    test "the key set holds the public half only" do
      %{"keys" => [key]} = build_conn() |> get("/oauth/jwks") |> json_response(200)
      assert key |> Map.keys() |> Enum.sort() == ~w(alg e kid kty n use)
    end
  end

  describe "without its settings" do
    test "every endpoint is 404: none, one missing, a bad hash, a bad or short key", %{pem: pem} do
      good = settings()
      short = :public_key.generate_key({:rsa, 1024, 65_537})
      short = :public_key.pem_encode([:public_key.pem_entry_encode(:RSAPrivateKey, short)])

      broken =
        [[]] ++
          Enum.map(Keyword.keys(good), &Keyword.delete(good, &1)) ++
          [
            Keyword.put(good, :issuer, "http://portal.example.invalid"),
            Keyword.put(good, :redirect_uri, "http://site.example.invalid/auth/callback"),
            Keyword.put(good, :redirect_uri, "/auth/callback"),
            Keyword.put(good, :client_secret_sha256, @secret),
            Keyword.put(good, :signing_key, "not a key"),
            Keyword.put(good, :signing_key, Base.encode64("-----BEGIN nonsense")),
            Keyword.put(good, :signing_key, Base.encode64(short))
          ]

      for settings <- broken do
        configure(settings)

        for path <-
              ~w(/.well-known/openid-configuration /oauth/jwks /oauth/authorize /oauth/continue) do
          assert build_conn() |> get(path) |> response(404)
        end

        assert build_conn() |> post("/oauth/token", %{}) |> response(404)
      end

      # The key as plain PEM works too.
      configure(Keyword.put(good, :signing_key, pem))
      assert build_conn() |> get("/oauth/jwks") |> json_response(200)

      # A site being developed on the same computer.
      configure(Keyword.put(good, :redirect_uri, "http://localhost:8080/auth/callback"))
      assert build_conn() |> get("/oauth/jwks") |> json_response(200)
    end

    test "the line logged at start holds none of the values" do
      configure(Keyword.put(settings(), :signing_key, "not-a-key-value"))
      log = capture_log(fn -> Oidc.log_unusable() end)
      assert log =~ "[OIDC] the provider is off"
      for value <- Keyword.values(settings()), do: refute(log =~ value)
    end

    test "the settings do not show their secrets when inspected" do
      {:ok, provider} = Oidc.provider()
      text = inspect(provider, limit: :infinity)
      refute text =~ "RSAPrivateKey"
      refute text =~ "secret"
    end
  end

  describe "a signed-in account" do
    test "gets a code, and the code an ID token with the agreed claims only", %{
      account: account,
      ip: ip
    } do
      verifier = verifier()
      conn = exchange(ip, code(ip, account, verifier), verifier)
      answer = json_response(conn, 200)

      assert answer["token_type"] == "Bearer"
      assert get_resp_header(conn, "cache-control") == ["no-store"]

      claims = claims(answer["id_token"])

      assert claims |> Map.keys() |> Enum.sort() ==
               ~w(aud email email_verified exp iat iss nonce sub)

      assert claims["iss"] == @issuer
      assert claims["aud"] == @client_id
      assert claims["nonce"] == "nonce-1"
      assert claims["email"] == account.email
      assert claims["email_verified"] == true
      assert claims["exp"] - claims["iat"] == 300
      assert abs(claims["iat"] - System.system_time(:second)) < 30
      # 24 random bytes: nothing of the account's own
      assert claims["sub"] =~ ~r/\A[A-Za-z0-9_-]{32}\z/
    end

    test "without the scope email, no address", %{account: account, ip: ip} do
      verifier = verifier()
      agreed(account)

      conn =
        signed_in(ip, account)
        |> get("/oauth/authorize", request(verifier, %{"scope" => "openid"}))

      answer = ip |> exchange(returned(conn)["code"], verifier) |> json_response(200)

      assert claims(answer["id_token"]) |> Map.keys() |> Enum.sort() ==
               ~w(aud exp iat iss nonce sub)
    end

    test "keeps its subject over sign-ins and a change of address; another account has another",
         context do
      %{account: account, ip: ip} = context
      {:ok, other} = Accounts.create_account("x#{unique()}@example.invalid", @password)

      subject = fn account ->
        verifier = verifier()
        answer = ip |> exchange(code(ip, account, verifier), verifier) |> json_response(200)
        claims(answer["id_token"])["sub"]
      end

      first = subject.(account)

      changed =
        account
        |> Ecto.Changeset.change(email: "new#{unique()}@example.invalid")
        |> Repo.update!()

      assert subject.(changed) == first
      assert subject.(other) != first
    end

    test "the audit log has the sign-in, without the code or the address", %{
      account: account,
      ip: ip
    } do
      code = code(ip, account, verifier())

      assert [entry] =
               Repo.all(AdminAuditLog) |> Enum.filter(&(&1.admin_account_id == account.id))

      assert entry.action == "oidc.sign_in"
      assert entry.details == %{"client_id" => @client_id}
      refute inspect(entry) =~ code
    end

    test "the code is stored only as its hash", %{account: account, ip: ip} do
      code = code(ip, account, verifier())
      assert [row] = Repo.all(OidcCode)
      assert row.code_hash == :crypto.hash(:sha256, code)
      refute row |> Map.from_struct() |> Map.values() |> Enum.any?(&(&1 == code))
    end
  end

  describe "an authorisation request that is wrong" do
    test "a wrong client id or redirect address: an error page, no redirect", %{
      account: account,
      ip: ip
    } do
      for changes <- [
            %{"client_id" => "other"},
            %{"client_id" => nil},
            %{"redirect_uri" => nil},
            %{"redirect_uri" => @redirect_uri <> "/"},
            %{"redirect_uri" => @redirect_uri <> "?x=1"},
            %{"redirect_uri" => "https://evil.example.invalid/auth/callback"},
            %{"redirect_uri" => [@redirect_uri]},
            %{"redirect_uri" => String.replace(@redirect_uri, "https", "http")}
          ],
          conn <- [signed_in(ip, account), visitor(ip)] do
        conn = get(conn, "/oauth/authorize", request(verifier(), changes))
        assert html_response(conn, 400) =~ ~s(id="oidc-error"), inspect(changes)
        assert get_resp_header(conn, "location") == []
        refute get_session(conn, :oidc_request)
      end

      assert Repo.all(OidcCode) == []
    end

    test "anything else goes back to the site as an error, with its state", %{
      account: account,
      ip: ip
    } do
      for {changes, error} <- [
            {%{"code_challenge" => nil}, "invalid_request"},
            {%{"code_challenge" => "short"}, "invalid_request"},
            {%{"code_challenge_method" => "plain"}, "invalid_request"},
            {%{"code_challenge_method" => nil}, "invalid_request"},
            {%{"nonce" => nil}, "invalid_request"},
            {%{"nonce" => String.duplicate("n", 256)}, "invalid_request"},
            {%{"response_mode" => "fragment"}, "invalid_request"},
            {%{"prompt" => "login"}, "invalid_request"},
            {%{"max_age" => "0"}, "invalid_request"},
            {%{"request" => "x"}, "request_not_supported"},
            {%{"request_uri" => "https://x.invalid"}, "request_uri_not_supported"},
            {%{"response_type" => "token"}, "unsupported_response_type"},
            {%{"scope" => "email"}, "invalid_scope"},
            {%{"scope" => nil}, "invalid_scope"}
          ] do
        query =
          signed_in(ip, account)
          |> get("/oauth/authorize", request(verifier(), changes))
          |> returned()

        assert query == %{"error" => error, "state" => "state-1"}, inspect(changes)
      end

      query =
        signed_in(ip, account)
        |> get("/oauth/authorize", request(verifier(), %{"state" => nil}))
        |> returned()

      assert query == %{"error" => "invalid_request"}
      assert Repo.all(OidcCode) == []
    end

    test "a visitor's address gets 60 requests in 15 minutes, another address its own", context do
      %{account: account, ip: ip} = context
      wrong = request(verifier(), %{"nonce" => nil})

      for _ <- 1..60 do
        query = signed_in(ip, account) |> get("/oauth/authorize", wrong) |> returned()
        assert query["error"] == "invalid_request"
      end

      conn = signed_in(ip, account) |> get("/oauth/authorize", request(verifier()))
      assert html_response(conn, 429) =~ "Too many sign-in requests"
      assert code(unique_ip(), account, verifier())
    end

    test "an account gets 20 codes in 15 minutes from all addresses, another account its own",
         context do
      %{account: account} = context
      for _ <- 1..20, do: code(unique_ip(), account, verifier())

      conn = signed_in(unique_ip(), account) |> get("/oauth/authorize", request(verifier()))
      assert html_response(conn, 429) =~ "Too many sign-in requests"
      assert rows(account) == {20, %{"oidc.sign_in" => 20}}

      {:ok, other} = Accounts.create_account("o#{unique()}@example.invalid", @password)
      assert code(unique_ip(), other, verifier())
    end

    test "an old copy of the cookie does not get round that limit", context do
      %{account: account, ip: ip} = context
      conn = signed_in(ip, account) |> get("/oauth/authorize", request(verifier()))
      assert redirected_to(conn) == "/oauth/consent"
      waiting = get_session(conn, :oidc_request)
      page = conn |> next(ip) |> get("/oauth/consent")

      # The session as it was when the question was shown, again and again.
      copy = fn ->
        visitor(unique_ip())
        |> init_test_session(%{current_account_id: account.id, oidc_request: waiting})
      end

      for _ <- 1..15, do: post(copy.(), "/oauth/consent", decision(page, "continue"))
      for _ <- 1..15, do: get(copy.(), "/oauth/continue")

      assert rows(account) == {20, %{"oidc.consent" => 1, "oidc.sign_in" => 20}}
    end
  end

  # How many codes the account has, and how many entries of each kind in the staff audit log.
  defp rows(account) do
    codes = Enum.count(Repo.all(OidcCode), &(&1.account_id == account.id))
    entries = for e <- Repo.all(AdminAuditLog), e.admin_account_id == account.id, do: e.action
    {codes, Enum.frequencies(entries)}
  end

  describe "a visitor who is not signed in" do
    defp start(ip, verifier, changes \\ %{}) do
      conn = visitor(ip) |> get("/oauth/authorize", request(verifier, changes))
      assert redirected_to(conn) == "/login"
      conn
    end

    # The same browser's next request.
    defp next(conn, ip), do: conn |> recycle() |> put_req_header("x-forwarded-for", ip)

    test "signs in with a password and a 2-step code, and comes back to the request", context do
      %{account: account, ip: ip} = context
      secret = Totp.new_secret()
      {:ok, _} = TwoFactor.enable(account, secret, [])
      verifier = verifier()
      conn = start(ip, verifier)

      {:ok, view, html} = conn |> next(ip) |> live("/login")
      assert html =~ "Sign in to continue to The Site."

      {:error, {_, %{to: "/auth/totp-verify" <> _ = path}}} =
        render_submit(view, "login", %{
          "login" => %{"email" => account.email, "password" => @password}
        })

      # The password alone gives nothing.
      assert Repo.all(OidcCode) == []

      {:ok, view, _} = conn |> next(ip) |> live(path)

      render_submit(view, "verify", %{
        "totp" => %{"code" => Totp.code(secret, System.os_time(:second))}
      })

      conn = view |> form("#totp-callback") |> follow_trigger_action(next(conn, ip))
      assert redirected_to(conn) == "/oauth/continue"

      # The first time, the page asks before anything is handed over.
      conn = conn |> next(ip) |> get("/oauth/continue")
      assert redirected_to(conn) == "/oauth/consent"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == nil
      assert Repo.all(OidcCode) == []

      conn = conn |> next(ip) |> get("/oauth/consent")
      conn = conn |> next(ip) |> post("/oauth/consent", decision(conn, "continue"))
      query = returned(conn)
      assert query["state"] == "state-1"

      answer = ip |> exchange(query["code"], verifier) |> json_response(200)
      assert claims(answer["id_token"])["email"] == account.email

      # Once: the request is gone from the session.
      conn = conn |> next(ip) |> get("/oauth/continue")
      assert redirected_to(conn) == "/dashboard"
    end

    test "the request waits encrypted in the session", %{ip: ip} do
      conn = start(ip, verifier(), %{"state" => "state-to-hide"})
      assert get_session(conn, :return_to) == "/oauth/continue"
      refute get_session(conn, :oidc_request) =~ "state-to-hide"
      refute get_session(conn, :oidc_request) |> inspect() =~ "site.example"
    end

    test "/oauth/continue takes nothing from its address, and nothing but our own request",
         context do
      %{account: account, ip: ip} = context
      conn = signed_in(ip, account) |> get("/oauth/continue", request(verifier()))
      assert redirected_to(conn) == "/dashboard"

      wrong = %{client_id: @client_id, redirect_uri: "https://evil.example.invalid/", prompt: nil}
      old = [signed_at: System.system_time(:second) - 700]

      waiting = %{
        client_id: @client_id,
        redirect_uri: @redirect_uri,
        state: "s",
        nonce: "n",
        code_challenge: challenge(verifier()),
        scope: "openid",
        prompt: nil
      }

      for pending <- [
            "forged",
            Phoenix.Token.encrypt(BezgelorPortalWeb.Endpoint, "oidc_request", wrong),
            Phoenix.Token.encrypt(BezgelorPortalWeb.Endpoint, "oidc_request", waiting, old)
          ] do
        conn =
          visitor(ip)
          |> init_test_session(%{current_account_id: account.id, oidc_request: pending})
          |> get("/oauth/continue")

        assert redirected_to(conn) == "/dashboard"
      end

      assert Repo.all(OidcCode) == []
    end

    test "prompt=none never shows the sign-in page", %{ip: ip} do
      conn = visitor(ip) |> get("/oauth/authorize", request(verifier(), %{"prompt" => "none"}))
      assert returned(conn) == %{"error" => "login_required", "state" => "state-1"}
    end
  end

  # The form of a consent page that was shown, with one of its buttons.
  defp decision(page, button) do
    form =
      page |> html_response(200) |> LazyHTML.from_document() |> LazyHTML.query("#consent-form")

    form
    |> LazyHTML.query("input[type=hidden]")
    |> Enum.map(&{LazyHTML.attribute(&1, "name"), LazyHTML.attribute(&1, "value")})
    |> Map.new(fn {[name], [value]} -> {name, value} end)
    |> Map.put("decision", button)
  end

  describe "the question before the first sign-in" do
    # A signed-in browser that has been sent to the page, and the page. CSRF protection is on, as it
    # is outside tests.
    defp asked(ip, account, changes \\ %{}) do
      conn = signed_in(ip, account) |> get("/oauth/authorize", request(verifier(), changes))
      assert redirected_to(conn) == "/oauth/consent"
      conn |> next(ip) |> get("/oauth/consent")
    end

    defp protected(conn), do: put_private(conn, :plug_skip_csrf_protection, false)

    test "names what the site receives, and no other site can frame it", %{
      account: account,
      ip: ip
    } do
      page = asked(ip, account)
      html = html_response(page, 200)

      receives =
        html |> LazyHTML.from_document() |> LazyHTML.query("#consent-receives") |> LazyHTML.text()

      assert html =~ "Continue to The Site"
      assert html =~ "site.example.invalid"
      assert receives =~ "A random ID"
      assert receives =~ account.email
      assert receives =~ "verified"

      assert get_resp_header(page, "x-frame-options") == ["DENY"]
      assert [policy] = get_resp_header(page, "content-security-policy")
      assert policy =~ "frame-ancestors 'none'"
      assert get_resp_header(page, "cache-control") == ["no-store"]
      assert Repo.all(OidcCode) == []
      assert Repo.all(OidcSubject) == []
    end

    test "says exactly what was approved", %{account: account, ip: ip} do
      text =
        asked(ip, account)
        |> html_response(200)
        |> String.replace(~r/<[^>]*>/, " ")
        |> String.replace(~r/\s+/, " ")

      for phrase <- [
            "You are signing in to The Site (site.example.invalid) with your Bezgelor account.",
            "The Site receives: A random ID that stands for your account, always the same one " <>
              "Your email address: #{account.email} That this address is verified",
            "The Site does not receive: Your password or 2-Step Verification codes " <>
              "Your characters or other game data Your linked Discord account",
            "You are asked this once. After that, signing in to The Site takes you straight there.",
            "Continue to The Site Cancel"
          ] do
        assert text =~ phrase
      end
    end

    test "without the scope email it does not mention the address", %{account: account, ip: ip} do
      refute asked(ip, account, %{"scope" => "openid"}) |> html_response(200) =~ account.email
    end

    test "continue: a code at once, and the second time no question", %{account: account, ip: ip} do
      page = asked(ip, account)
      conn = page |> next(ip) |> protected() |> post("/oauth/consent", decision(page, "continue"))
      query = returned(conn)
      assert query["state"] == "state-1"
      assert query["code"]

      # The yes counts from the button on: that code was never exchanged.
      conn = signed_in(ip, account) |> get("/oauth/authorize", request(verifier()))
      assert returned(conn)["code"]

      actions =
        for e <- Repo.all(AdminAuditLog), e.admin_account_id == account.id, do: e.action

      assert Enum.sort(actions) == ["oidc.consent", "oidc.sign_in", "oidc.sign_in"]
    end

    test "cancel: back to the site as access_denied, with the state, and asked again later",
         context do
      %{account: account, ip: ip} = context
      page = asked(ip, account)
      conn = page |> next(ip) |> protected() |> post("/oauth/consent", decision(page, "cancel"))
      assert returned(conn) == %{"error" => "access_denied", "state" => "state-1"}
      assert Repo.all(OidcCode) == []
      assert Repo.all(OidcSubject) == []

      conn = conn |> next(ip) |> get("/oauth/consent")
      assert redirected_to(conn) == "/dashboard"
      assert asked(ip, account)
    end

    test "a forged POST is refused and records nothing", %{account: account, ip: ip} do
      page = asked(ip, account)
      good = decision(page, "continue")

      for params <- [Map.delete(good, "_csrf_token"), %{good | "_csrf_token" => "forged"}] do
        assert_error_sent 403, fn ->
          page |> next(ip) |> protected() |> post("/oauth/consent", params)
        end
      end

      assert Repo.all(OidcSubject) == []
      assert Repo.all(OidcCode) == []
    end

    test "an answer to another question asks again", %{account: account, ip: ip} do
      # Asked without the address, then, in another tab, with it.
      first = asked(ip, account, %{"scope" => "openid"})
      second = first |> next(ip) |> get("/oauth/authorize", request(verifier()))
      conn = second |> next(ip) |> post("/oauth/consent", decision(first, "continue"))
      assert redirected_to(conn) == "/oauth/consent"
      assert Repo.all(OidcSubject) == []
      assert conn |> next(ip) |> get("/oauth/consent") |> html_response(200) =~ account.email
    end

    test "a yes is kept for what the site gets, not for a scope it asks for in vain",
         %{account: account, ip: ip} do
      page = asked(ip, account, %{"scope" => "openid profile email"})
      conn = page |> next(ip) |> protected() |> post("/oauth/consent", decision(page, "continue"))
      assert returned(conn)["code"]

      # Once `profile` gives something, this yes does not cover it, and the player is asked again.
      assert [%{consent_scope: "openid email"}] = Repo.all(OidcSubject)
      refute Store.consented?(account.id, @client_id, "openid profile email")
    end

    test "a yes holds for that site and those scopes only", %{account: account, ip: ip} do
      :ok = Store.consent(account.id, @client_id, "openid")
      assert asked(ip, account)

      :ok = Store.consent(account.id, "another", "openid email")
      assert asked(ip, account)
    end

    test "prompt=none never shows the page", %{account: account, ip: ip} do
      conn =
        signed_in(ip, account)
        |> get("/oauth/authorize", request(verifier(), %{"prompt" => "none"}))

      assert returned(conn) == %{"error" => "consent_required", "state" => "state-1"}
    end

    test "an account suspended while the page is open gets no code", %{account: account, ip: ip} do
      page = asked(ip, account)
      {:ok, _} = Accounts.create_suspension(account, "test ban")
      conn = page |> next(ip) |> post("/oauth/consent", decision(page, "continue"))
      refute conn |> get_resp_header("location") |> List.to_string() =~ "code="
      assert Repo.all(OidcCode) == []
      assert Repo.all(OidcSubject) == []
    end
  end

  describe "an account that may not sign in" do
    test "suspended, banned or closed: to the sign-in page with the reason, no code", %{ip: ip} do
      refusals = [
        {&Accounts.create_suspension(&1, "test ban"), :banned},
        {&Accounts.create_suspension(&1, "test", 24), :suspended},
        {&Accounts.soft_delete_account/1, :closed}
      ]

      for {refuse, kind} <- refusals do
        {:ok, account} = Accounts.create_account("r#{unique()}@example.invalid", @password)
        {:ok, _} = refuse.(account)
        conn = signed_in(ip, account) |> get("/oauth/authorize", request(verifier()))
        assert redirected_to(conn) == "/login"

        refused = Phoenix.Flash.get(conn.assigns.flash, :account_refused)
        assert refused == kind or match?({^kind, _}, refused)
      end

      assert Repo.all(OidcCode) == []
    end

    test "an unverified email: a page that says so, no code", %{account: account, ip: ip} do
      account |> Ecto.Changeset.change(email_verified_at: nil) |> Repo.update!()
      conn = signed_in(ip, account) |> get("/oauth/authorize", request(verifier()))
      assert html_response(conn, 403) =~ "Verify your email address first"
      assert Repo.all(OidcCode) == []
    end

    test "an address nobody has confirmed: one mail, its link, and then the question", context do
      %{account: account, ip: ip} = context
      grandfathered(account)
      Mailbox.delete_all()

      conn = signed_in(ip, account) |> get("/oauth/authorize", request(verifier()))
      page = conn |> html_response(200) |> LazyHTML.from_document()
      text = page |> LazyHTML.query("#confirm-ask") |> LazyHTML.text() |> String.trim()

      assert text ==
               "The Site receives your email address, and we have never checked that this one is yours. " <>
                 "We'll send an email to #{account.email}. Click the link in it, then sign in to The Site " <>
                 "again. You do this once."

      assert Mailbox.all() == []

      conn = conn |> next(ip) |> post("/oauth/confirm-email")
      assert html_response(conn, 200) =~ "We sent the email. The link in it works for 24 hours."
      assert [mail] = Mailbox.all()
      assert mail.to == [{"", account.email}]
      assert Repo.all(OidcCode) == []

      [path] = Regex.run(~r"/verify/[^\s]+", mail.text_body)
      conn = conn |> next(ip) |> get(path)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Your email address is verified."

      conn = signed_in(ip, account) |> get("/oauth/authorize", request(verifier()))
      assert redirected_to(conn) == "/oauth/consent"

      # Confirmed: the form sends nothing more.
      assert signed_in(ip, account) |> post("/oauth/confirm-email") |> redirected_to() ==
               "/dashboard"

      assert length(Mailbox.all()) == 1
    end

    test "an address nobody has confirmed, when the site asked without a page or without the address",
         context do
      %{account: account, ip: ip} = context
      grandfathered(account)
      agreed(account)

      silent = request(verifier(), %{"prompt" => "none"})
      conn = signed_in(ip, account) |> get("/oauth/authorize", silent)
      assert returned(conn) == %{"error" => "interaction_required", "state" => "state-1"}

      conn =
        signed_in(ip, account)
        |> get("/oauth/authorize", request(verifier(), %{"scope" => "openid"}))

      assert returned(conn)["code"]
    end

    test "3 mails to confirm the address in 15 minutes, and none without the CSRF token or a session",
         context do
      %{account: account, ip: ip} = context
      grandfathered(account)
      Mailbox.delete_all()

      for _ <- 1..3,
          do: assert(signed_in(ip, account) |> post("/oauth/confirm-email") |> html_response(200))

      assert signed_in(ip, account) |> post("/oauth/confirm-email") |> html_response(429)

      assert_error_sent 403, fn ->
        signed_in(ip, account) |> protected() |> post("/oauth/confirm-email")
      end

      assert visitor(ip) |> post("/oauth/confirm-email") |> redirected_to() == "/dashboard"
      assert length(Mailbox.all()) == 3
    end

    test "a token never calls an unconfirmed address verified", %{account: account, ip: ip} do
      verifier = verifier()
      code = code(ip, account, verifier)
      grandfathered(account)

      assert claims((exchange(ip, code, verifier) |> json_response(200))["id_token"])[
               "email_verified"
             ] == false
    end

    # Marked verified by 20261129090000_grandfather_email_verification only.
    defp grandfathered(account) do
      {1, _} =
        Repo.update_all(from(m in "schema_migrations", where: m.version == 20_261_129_090_000),
          set: [inserted_at: ~N[2026-11-30 12:00:05]]
        )

      Repo.get!(Account, account.id)
      |> Ecto.Changeset.change(
        inserted_at: ~U[2026-11-01 08:00:00Z],
        email_verified_at: ~U[2026-11-30 12:00:02Z]
      )
      |> Repo.update!()
    end

    test "changes between the code and its exchange count", %{ip: ip} do
      for change <- [
            &Accounts.create_suspension(&1, "test ban"),
            &Accounts.soft_delete_account/1,
            &(&1 |> Ecto.Changeset.change(email_verified_at: nil) |> Repo.update()),
            &(&1
              |> Ecto.Changeset.change(web_sessions_revoked_at: DateTime.utc_now())
              |> Repo.update()),
            &Repo.delete/1
          ] do
        {:ok, account} = Accounts.create_account("c#{unique()}@example.invalid", @password)
        account = Repo.get!(Account, account.id)
        verifier = verifier()
        code = code(ip, account, verifier)
        {:ok, _} = change.(account)
        assert ip |> exchange(code, verifier) |> error(400) == "invalid_grant"
      end

      assert Repo.all(OidcCode) == []
    end
  end

  describe "the token endpoint" do
    test "a code works once", %{account: account, ip: ip} do
      verifier = verifier()
      code = code(ip, account, verifier)
      assert ip |> exchange(code, verifier) |> json_response(200)
      assert ip |> exchange(code, verifier) |> error(400) == "invalid_grant"
    end

    test "a code expires after 60 seconds", %{account: account, ip: ip} do
      verifier = verifier()
      code = code(ip, account, verifier)
      [row] = Repo.all(OidcCode)
      assert DateTime.diff(row.expires_at, DateTime.utc_now()) in 50..60

      row
      |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(), -1))
      |> Repo.update!()

      assert ip |> exchange(code, verifier) |> error(400) == "invalid_grant"
    end

    test "a wrong verifier, redirect address or registered client is refused and uses the code up",
         context do
      %{account: account, ip: ip} = context

      for changes <- [
            %{"code_verifier" => verifier()},
            %{"code_verifier" => nil},
            %{"redirect_uri" => @redirect_uri <> "/"},
            %{"redirect_uri" => nil}
          ] do
        verifier = verifier()
        code = code(ip, account, verifier)

        assert ip |> exchange(code, verifier, changes) |> error(400) == "invalid_grant",
               inspect(changes)

        assert ip |> exchange(code, verifier) |> error(400) == "invalid_grant"
      end

      verifier = verifier()
      code = code(ip, account, verifier)
      configure(Keyword.put(settings(), :client_id, "another"))

      assert ip
             |> exchange(code, verifier, %{"client_id" => "another"}, basic("another"))
             |> error(400) ==
               "invalid_grant"
    end

    test "a challenge is not its own verifier", %{account: account, ip: ip} do
      verifier = verifier()
      code = code(ip, account, verifier)
      assert ip |> exchange(code, challenge(verifier)) |> error(400) == "invalid_grant"
    end

    test "the site must sign in with HTTP Basic, and a refusal leaves the code alone", context do
      %{account: account, ip: ip} = context
      verifier = verifier()
      code = code(ip, account, verifier)

      for {changes, auth} <- [
            {%{}, nil},
            {%{"client_secret" => @secret}, nil},
            {%{}, basic(@client_id, "wrong")},
            {%{}, basic("other", @secret)},
            {%{}, "Basic " <> Base.encode64("#{@client_id}:%zz")},
            {%{"client_id" => "other"}, basic()}
          ] do
        conn = exchange(ip, code, verifier, changes, auth)
        assert error(conn, 401) == "invalid_client"
        assert ["Basic" <> _] = get_resp_header(conn, "www-authenticate")
      end

      assert ip |> exchange(code, verifier) |> json_response(200)
    end

    test "parameters in the address do not count", %{account: account, ip: ip} do
      verifier = verifier()

      query =
        URI.encode_query(%{
          "grant_type" => "authorization_code",
          "code" => code(ip, account, verifier),
          "redirect_uri" => @redirect_uri,
          "code_verifier" => verifier
        })

      conn =
        visitor(ip) |> put_req_header("authorization", basic()) |> post("/oauth/token?" <> query)

      assert error(conn, 400) == "invalid_request"
    end

    test "another grant type is refused", %{ip: ip} do
      changes = %{"grant_type" => "client_credentials"}
      assert ip |> exchange("x", verifier(), changes) |> error(400) == "unsupported_grant_type"
    end

    test "20 wrong client passwords from an address, then 429; the right one always works",
         context do
      %{account: account, ip: ip} = context
      wrong = fn -> exchange(ip, "x", verifier(), %{}, basic(@client_id, "wrong")) end
      for _ <- 1..20, do: assert(error(wrong.(), 401) == "invalid_client")
      assert error(wrong.(), 429) == "temporarily_unavailable"

      verifier = verifier()
      code = code(unique_ip(), account, verifier)
      assert ip |> exchange(code, verifier) |> json_response(200)
    end

    test "the site's own exchanges are not limited", %{ip: ip} do
      # All of them come from its one server.
      for _ <- 1..400,
          do: assert(ip |> exchange("unknown", verifier()) |> error(400) == "invalid_grant")
    end
  end

  describe "the logs" do
    setup do
      level = Logger.level()
      Logger.configure(level: :debug)
      on_exit(fn -> Logger.configure(level: level) end)
    end

    test "hold no code, verifier, secret, token or address, even at debug", %{
      account: account,
      ip: ip
    } do
      verifier = verifier()
      test = self()

      log =
        capture_log([level: :debug], fn ->
          code = code(ip, account, verifier)
          answer = ip |> exchange(code, verifier) |> json_response(200)
          again = code(ip, account, verifier)
          ip |> exchange(again, verifier()) |> error(400)
          ip |> exchange(again, verifier, %{}, basic(@client_id, "wrong-secret")) |> error(401)
          send(test, {:values, [code, again, answer["id_token"], answer["access_token"]]})
        end)

      assert_received {:values, values}
      # The log is there, with the request and what we say ourselves.
      assert log =~ "/oauth/token"
      assert log =~ "[OIDC] token refused: verifier"

      for value <- [verifier, @secret, "wrong-secret", basic(), settings()[:signing_key] | values],
          do: refute(log =~ value)

      oidc_lines = log |> String.split("\n") |> Enum.filter(&(&1 =~ "[OIDC]"))
      refute Enum.join(oidc_lines) =~ account.email
    end

    test "hold no 2-step code", %{account: account, ip: ip} do
      secret = Totp.new_secret()
      {:ok, account} = TwoFactor.enable(account, secret, [])

      path =
        "/auth/totp-verify?pending=" <>
          BezgelorPortal.Auth.totp_pending_token(Repo.get!(Account, account.id))

      {:ok, view, _} = live(visitor(ip), path)

      log =
        capture_log([level: :debug], fn ->
          render_submit(view, "verify", %{"totp" => %{"code" => "918273"}})
        end)

      assert log =~ "verify"
      refute log =~ "918273"
    end
  end
end
