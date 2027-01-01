defmodule BezgelorPortalWeb.OidcTwoSitesTest do
  @moduledoc """
  Two sites registered under one issuer (docs/design/openid-provider.md, "Several sites"): each has its
  own question, codes, address and secret, and neither can use the other's.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag no_client_data: :database

  import ExUnit.CaptureLog

  alias BezgelorDb.Oidc, as: Store
  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorDb.Schema.{Account, OidcCode, OidcConsent, OidcSubject}
  alias BezgelorPortal.Oidc

  @one %{
    id: "dred",
    name: "DRED",
    uri: "https://dred.example.invalid/auth/callback",
    secret: "secret-of-one"
  }
  @two %{
    id: "book",
    name: "The Book",
    uri: "https://book.example.invalid/signin",
    secret: "secret-of-two"
  }

  setup_all do
    key = :public_key.generate_key({:rsa, 2048, 65_537})
    {:ok, pem: :public_key.pem_encode([:public_key.pem_entry_encode(:RSAPrivateKey, key)])}
  end

  setup %{pem: pem} do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    configure(
      [issuer: "https://portal.example.invalid", signing_key: pem, clients: [site(@two)]] ++
        site(@one)
    )

    on_exit(fn -> Application.delete_env(:bezgelor_portal, :oidc_provider) end)

    {:ok, account} = Accounts.create_account("t#{unique()}@example.invalid", "hunter22hunter")
    {:ok, account: Repo.get!(Account, account.id), ip: unique_ip()}
  end

  defp configure(settings), do: Application.put_env(:bezgelor_portal, :oidc_provider, settings)
  defp settings, do: Application.get_env(:bezgelor_portal, :oidc_provider)

  defp site(site, secret \\ nil) do
    [
      client_id: site.id,
      client_name: site.name,
      redirect_uri: site.uri,
      client_secret_sha256: Base.encode16(:crypto.hash(:sha256, secret || site.secret))
    ]
  end

  defp unique, do: System.unique_integer([:positive])

  defp unique_ip do
    n = unique()
    "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"
  end

  defp visitor(ip), do: build_conn() |> put_req_header("x-forwarded-for", ip)
  defp next(conn, ip), do: conn |> recycle() |> put_req_header("x-forwarded-for", ip)

  defp verifier, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

  defp request(site, verifier, changes \\ %{}) do
    Map.merge(
      %{
        "response_type" => "code",
        "client_id" => site.id,
        "redirect_uri" => site.uri,
        "scope" => "openid email",
        "state" => "state-#{site.id}",
        "nonce" => "nonce-1",
        "code_challenge" => Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false),
        "code_challenge_method" => "S256"
      },
      changes
    )
  end

  defp authorize(context, site, verifier \\ verifier(), changes \\ %{}) do
    visitor(context.ip)
    |> init_test_session(%{current_account_id: context.account.id})
    |> get("/oauth/authorize", request(site, verifier, changes))
  end

  # The query of a redirect to this site, and to no other.
  defp returned(conn, site) do
    uri = conn |> redirected_to() |> URI.parse()
    assert URI.to_string(%{uri | query: nil}) == site.uri
    query = URI.decode_query(uri.query)
    assert query["state"] == "state-#{site.id}"
    query
  end

  # The question this site's sign-in leads to, as the browser shows it.
  defp asked(context, site, verifier \\ verifier()) do
    conn = authorize(context, site, verifier)
    assert redirected_to(conn) == "/oauth/consent"
    page = conn |> next(context.ip) |> get("/oauth/consent")
    html = html_response(page, 200)
    assert html =~ "Continue to #{site.name}"
    assert html =~ URI.parse(site.uri).host
    page
  end

  defp press(page, ip, button) do
    hidden =
      page
      |> html_response(200)
      |> LazyHTML.from_document()
      |> LazyHTML.query("#consent-form input[type=hidden]")
      |> Enum.map(&{LazyHTML.attribute(&1, "name"), LazyHTML.attribute(&1, "value")})
      |> Map.new(fn {[name], [value]} -> {name, value} end)

    page |> next(ip) |> post("/oauth/consent", Map.put(hidden, "decision", button))
  end

  defp exchange(ip, site, code, verifier, changes \\ %{}) do
    body =
      Map.merge(
        %{
          "grant_type" => "authorization_code",
          "code" => code,
          "redirect_uri" => site.uri,
          "code_verifier" => verifier
        },
        changes
      )

    visitor(ip)
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> put_req_header("authorization", "Basic " <> Base.encode64("#{site.id}:#{site.secret}"))
    |> post("/oauth/token", URI.encode_query(body))
  end

  defp claims(conn) do
    [_, payload, _] = conn |> json_response(200) |> Map.fetch!("id_token") |> String.split(".")
    payload |> Base.url_decode64!(padding: false) |> Jason.decode!()
  end

  test "each site asks once, and going back to the first asks nothing", context do
    %{ip: ip} = context

    subjects =
      for site <- [@one, @two] do
        verifier = verifier()
        query = context |> asked(site, verifier) |> press(ip, "continue") |> returned(site)
        claims = ip |> exchange(site, query["code"], verifier) |> claims()
        assert claims["aud"] == site.id
        claims["sub"]
      end

    # One issuer, one subject (`subject_types_supported`).
    assert [subject, subject] = subjects
    assert byte_size(subject) == 32

    for site <- [@one, @two, @one],
        do: assert(context |> authorize(site) |> returned(site) |> Map.has_key?("code"))

    assert Repo.all(OidcConsent) |> Enum.map(& &1.client_id) |> Enum.sort() == ["book", "dred"]
  end

  test "cancelling on one site leaves the other's yes, and its own earlier one", context do
    %{account: account, ip: ip} = context
    :ok = Store.consent(account.id, @one.id, "openid email")
    :ok = Store.consent(account.id, @two.id, "openid")

    # The second site now wants the address too.
    query = context |> asked(@two) |> press(ip, "cancel") |> returned(@two)
    assert query["error"] == "access_denied"

    assert context |> authorize(@one) |> returned(@one) |> Map.has_key?("code")
    asked(context, @two)

    conn = authorize(context, @two, verifier(), %{"scope" => "openid"})
    assert conn |> returned(@two) |> Map.has_key?("code")
  end

  test "a yes from before there were several sites still counts, for its site only", context do
    %{account: account} = context
    subject = Store.subject(account.id)

    # As the older release writes it, also while it runs beside this one.
    Repo.get_by!(OidcSubject, account_id: account.id)
    |> Ecto.Changeset.change(
      consented_at: ~U[2026-12-20 10:00:00Z],
      consent_client_id: @one.id,
      consent_scope: "openid email"
    )
    |> Repo.update!()

    assert context |> authorize(@one) |> returned(@one) |> Map.has_key?("code")
    context |> asked(@two) |> press(context.ip, "continue") |> returned(@two)

    # The second site's yes did not take the first one's place, and the subject is the same.
    assert context |> authorize(@one) |> returned(@one) |> Map.has_key?("code")
    assert Store.subject(account.id) == subject
    assert Repo.get_by!(OidcSubject, account_id: account.id).consent_client_id == @one.id
  end

  test "a site with the other's address gets the error page", context do
    for {site, other} <- [{@one, @two}, {@two, @one}] do
      conn = authorize(context, site, verifier(), %{"redirect_uri" => other.uri})
      assert html_response(conn, 400) =~ ~s(id="oidc-error")
      assert get_resp_header(conn, "location") == []
    end

    assert Repo.all(OidcCode) == []
  end

  test "a code works with its own site's credentials and address only", context do
    %{account: account, ip: ip} = context
    for site <- [@one, @two], do: :ok = Store.consent(account.id, site.id, "openid email")

    code = fn site, verifier ->
      (context |> authorize(site, verifier) |> returned(site))["code"]
    end

    for {site, other} <- [{@one, @two}, {@two, @one}] do
      verifier = verifier()

      # The other site with its own credentials, also when it names this one's address.
      for uri <- [other.uri, site.uri] do
        conn =
          exchange(ip, other, code.(site, verifier), verifier, %{"redirect_uri" => uri})

        assert json_response(conn, 400) == %{"error" => "invalid_grant"}
      end

      # This site with the other's address.
      conn =
        exchange(ip, site, code.(site, verifier), verifier, %{"redirect_uri" => other.uri})

      assert json_response(conn, 400) == %{"error" => "invalid_grant"}

      # One's id with the other's secret, and credentials that name another client in the body.
      good = code.(site, verifier)
      conn = exchange(ip, %{site | secret: other.secret}, good, verifier)
      assert json_response(conn, 401) == %{"error" => "invalid_client"}
      conn = exchange(ip, site, good, verifier, %{"client_id" => other.id})
      assert json_response(conn, 401) == %{"error" => "invalid_client"}

      assert (ip |> exchange(site, good, verifier) |> claims())["aud"] == site.id
    end
  end

  test "a disabled site is not there, the other goes on, and nobody is asked again later",
       context do
    %{account: account, ip: ip} = context
    for site <- [@one, @two], do: :ok = Store.consent(account.id, site.id, "openid email")
    both = settings()

    first_off = Keyword.put(both, :client_disabled, true)
    second_off = Keyword.put(both, :clients, [[{:disabled, true} | site(@two)]])

    for {off, site, other} <- [{first_off, @one, @two}, {second_off, @two, @one}] do
      verifier = verifier()
      query = context |> authorize(site, verifier) |> returned(site)
      waiting = visitor(ip) |> get("/oauth/authorize", request(site, verifier))
      assert redirected_to(waiting) == "/login"

      configure(off)
      assert context |> authorize(site) |> html_response(400) =~ ~s(id="oidc-error")
      assert waiting |> next(ip) |> get("/oauth/continue") |> redirected_to() == "/dashboard"
      conn = exchange(ip, site, query["code"], verifier)
      assert json_response(conn, 401) == %{"error" => "invalid_client"}

      query = context |> authorize(other, verifier) |> returned(other)
      assert (ip |> exchange(other, query["code"], verifier) |> claims())["aud"] == other.id

      configure(both)
      assert context |> authorize(site) |> returned(site) |> Map.has_key?("code")
    end
  end

  test "one site's new secret leaves the other's alone", context do
    %{account: account, ip: ip} = context
    for site <- [@one, @two], do: :ok = Store.consent(account.id, site.id, "openid email")
    configure(Keyword.put(settings(), :clients, [site(@two, "a-new-secret")]))

    verifier = verifier()
    code = (context |> authorize(@two, verifier) |> returned(@two))["code"]
    assert ip |> exchange(@two, code, verifier) |> json_response(401)
    assert ip |> exchange(%{@two | secret: "a-new-secret"}, code, verifier) |> json_response(200)

    code = (context |> authorize(@one, verifier) |> returned(@one))["code"]
    assert ip |> exchange(@one, code, verifier) |> json_response(200)
  end

  test "a site whose settings cannot be used is off alone, and the log says which", context do
    Store.consent(context.account.id, @one.id, "openid email")
    bad = Keyword.put(site(@two), :client_secret_sha256, "not-a-hash")
    configure(Keyword.put(settings(), :clients, [bad]))

    log = capture_log(fn -> Oidc.log_unusable() end)
    assert log =~ "[OIDC] registered site number 2 is off"
    for value <- Keyword.values(bad), do: refute(log =~ value)

    assert context |> authorize(@two) |> html_response(400)
    assert context |> authorize(@one) |> returned(@one) |> Map.has_key?("code")
  end

  test "the sign-in page names the site the visitor came from", %{ip: ip} do
    for site <- [@one, @two] do
      conn = visitor(ip) |> get("/oauth/authorize", request(site, verifier()))
      assert redirected_to(conn) == "/login"

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "Sign in to continue to #{site.name}."
    end
  end
end
