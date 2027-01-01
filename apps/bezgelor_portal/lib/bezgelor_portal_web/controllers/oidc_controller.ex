defmodule BezgelorPortalWeb.OidcController do
  @moduledoc """
  Signing in to a registered site with a Bezgelor account: OpenID Connect's authorisation code
  flow with PKCE (docs/design/openid-provider.md, `BezgelorPortal.Oidc`).

    * `GET /oauth/authorize` checks the request. A wrong client id or redirect address gets an
      error page here and never a redirect; any other mistake goes back to the site as an
      `error`. A signed-in account gets a code at once. Anyone else goes to the sign-in page: the
      checked request waits in the session, encrypted, for 10 minutes, and the sign-in (with its
      2-step code) comes back to `GET /oauth/continue`, a fixed address with nothing in it.
    * `GET /oauth/consent` asks an account the first time on each site, naming what it receives. The answer
      is a `POST` with a CSRF token. Yes is recorded at once (`BezgelorDb.Oidc.consent/3`), so an
      abandoned sign-in does not ask again; no goes back to the site as `access_denied`.
    * An account whose address nobody has confirmed (`Accounts.email_confirmed?/1`) is asked to do so
      first, when the site wants the address: `POST /oauth/confirm-email` sends the verification mail.
    * `POST /oauth/token` exchanges the code. The site signs in with HTTP Basic; parameters count
      only in the body, so a code or verifier is never part of an address.
    * The two public documents: `GET /.well-known/openid-configuration` and `GET /oauth/jwks`.

  The account is checked at both steps: not banned, suspended or closed, a person's and not a
  bot's, with a verified email, and no password reset since it signed in. All of it is 404 while the provider is
  not configured. Logs name the reason of a refusal and never a parameter's value.
  """
  use BezgelorPortalWeb, :controller

  require Logger

  alias BezgelorDb.{Accounts, Authorization}
  alias BezgelorDb.Oidc, as: Store
  alias BezgelorPortal.{Auth, Notifier, Oidc, RateLimiter}
  alias BezgelorPortalWeb.{AuthController, ClientIp}

  @pending_key :oidc_request
  @pending_salt "oidc_request"
  # Seconds a visitor has to sign in before the request must be started again
  @pending_max_age 600
  # `state` and `nonce` are the site's; the waiting request has to fit in the session cookie.
  @max_value_bytes 255

  plug :require_provider
  plug :private

  @doc "GET /.well-known/openid-configuration"
  def discovery(conn, _params), do: json(conn, Oidc.discovery(conn.assigns.provider))

  @doc "GET /oauth/jwks"
  def jwks(conn, _params), do: json(conn, Oidc.jwks(conn.assigns.provider))

  # ---- Authorisation -------------------------------------------------------------

  @doc "GET /oauth/authorize"
  def authorize(conn, params) do
    provider = conn.assigns.provider

    with :ok <- RateLimiter.check_oidc_authorize(client_ip(conn)),
         {:ok, client} <- registered(provider, params) do
      case check_request(params) do
        {:ok, request} -> answer(conn, request)
        {:error, error} -> send_back(conn, client.redirect_uri, error, params["state"])
      end
    else
      {:error, :rate_limited} ->
        error_page(conn, :too_many_requests, :rate_limited)

      {:error, reason} ->
        Logger.warning("[OIDC] authorisation refused: #{reason}")
        error_page(conn, :bad_request, reason)
    end
  end

  @doc "GET /oauth/continue: back from the sign-in page."
  def continue(conn, _params) do
    # The sign-in's "Welcome back!" would otherwise wait for the next visit to this site.
    conn = clear_flash(conn)

    case waiting(conn) do
      {:ok, request} -> conn |> delete_session(@pending_key) |> answer(request)
      :error -> no_longer_waiting(conn)
    end
  end

  @doc "GET /oauth/consent: the question an account is asked the first time."
  def consent(conn, _params) do
    account = conn.assigns.current_account

    case waiting(conn) do
      {:ok, request} when account != nil ->
        render(conn |> put_view(html: BezgelorPortalWeb.OidcHTML), :consent,
          page_title: "Continue to #{site_name(conn, request)}",
          site: site_name(conn, request),
          host: URI.parse(request.redirect_uri).host,
          email: if("email" in String.split(request.scope), do: account.email),
          question: question(conn)
        )

      {:ok, request} ->
        conn |> delete_session(@pending_key) |> answer(request)

      :error ->
        no_longer_waiting(conn)
    end
  end

  @doc "POST /oauth/consent: the answer, for the page that was shown."
  def decide(conn, params) do
    case waiting(conn) do
      {:ok, request} ->
        if params["question"] == question(conn),
          do: conn |> delete_session(@pending_key) |> decided(params["decision"], request),
          # Another request or account since the page was shown: ask about that one.
          else: redirect(conn, to: ~p"/oauth/consent")

      :error ->
        no_longer_waiting(conn)
    end
  end

  defp decided(conn, "continue", request) do
    account = conn.assigns.current_account

    if account != nil and check_account(account) == :ok do
      record_yes(account, request)
    end

    answer(conn, request)
  end

  defp decided(conn, _cancel, request),
    do: send_back(conn, request.redirect_uri, "access_denied", request.state)

  # Once: the session is a cookie, so an answer can be sent again with an older copy of it.
  defp record_yes(account, request) do
    unless Store.consented?(account.id, request.client_id, request.scope) do
      :ok = Store.consent(account.id, request.client_id, request.scope)

      {:ok, _entry} =
        Authorization.log_action(account, "oidc.consent", "account", account.id, %{
          "client_id" => request.client_id,
          "scope" => request.scope
        })
    end
  end

  # What the page asks: this waiting request, by this account with this address.
  defp question(conn) do
    asked = {get_session(conn, @pending_key), account_key(conn.assigns.current_account)}
    Base.url_encode64(:crypto.hash(:sha256, :erlang.term_to_binary(asked)), padding: false)
  end

  defp account_key(nil), do: nil
  defp account_key(account), do: {account.id, account.email}

  defp waiting(conn), do: read_pending(conn.assigns.provider, get_session(conn, @pending_key))

  defp no_longer_waiting(conn) do
    conn
    |> delete_session(@pending_key)
    |> put_flash(
      :info,
      "That sign-in request is no longer waiting. Start again on the other site."
    )
    |> redirect(to: ~p"/dashboard")
  end

  # A registered site and its own one address, compared as they are.
  defp registered(provider, params) do
    case Oidc.client(provider, params["client_id"]) do
      {:ok, client} ->
        if params["redirect_uri"] == client.redirect_uri,
          do: {:ok, client},
          else: {:error, :redirect_uri}

      :error ->
        {:error, :client_id}
    end
  end

  # The name of the site a checked request is from.
  defp site_name(conn, request) do
    {:ok, client} = Oidc.client(conn.assigns.provider, request.client_id)
    client.name
  end

  # From here on a mistake is told to the site.
  defp check_request(params) do
    with :ok <- unsupported(params),
         :ok <-
           if(params["response_type"] == "code",
             do: :ok,
             else: {:error, "unsupported_response_type"}
           ),
         :ok <- valid(params["response_mode"] in [nil, "query"]),
         :ok <- valid(value?(params["state"]) and value?(params["nonce"])),
         :ok <- valid(params["code_challenge_method"] == "S256"),
         :ok <- valid(challenge?(params["code_challenge"])),
         {:ok, scope} <- scope(params["scope"]) do
      {:ok,
       %{
         client_id: params["client_id"],
         redirect_uri: params["redirect_uri"],
         state: params["state"],
         nonce: params["nonce"],
         code_challenge: params["code_challenge"],
         scope: scope,
         prompt: params["prompt"]
       }}
    end
  end

  # What the standard allows a provider to leave out, and says to refuse instead of ignoring. A
  # session is enough here, so a request for a fresh sign-in cannot be met.
  defp unsupported(%{"request" => _}), do: {:error, "request_not_supported"}
  defp unsupported(%{"request_uri" => _}), do: {:error, "request_uri_not_supported"}
  defp unsupported(%{"max_age" => _}), do: {:error, "invalid_request"}
  defp unsupported(%{"prompt" => prompt}) when prompt != "none", do: {:error, "invalid_request"}
  defp unsupported(_params), do: :ok

  defp valid(true), do: :ok
  defp valid(false), do: {:error, "invalid_request"}

  defp value?(value),
    do:
      is_binary(value) and value != "" and byte_size(value) <= @max_value_bytes and
        String.printable?(value)

  defp challenge?(challenge), do: is_binary(challenge) and challenge =~ ~r/\A[A-Za-z0-9_-]{43}\z/

  defp scope(scope) when is_binary(scope) do
    with :error <- Oidc.granted_scope(scope), do: {:error, "invalid_scope"}
  end

  defp scope(_), do: {:error, "invalid_scope"}

  # A checked request: a code for the signed-in account, or the sign-in page.
  defp answer(conn, request) do
    case conn.assigns.current_account do
      nil when request.prompt == "none" ->
        send_back(conn, request.redirect_uri, "login_required", request.state)

      nil ->
        conn
        |> keep_waiting(request)
        |> AuthController.put_return_to(~p"/oauth/continue")
        |> say_why(request)
        |> redirect(to: ~p"/login")

      account ->
        case check_account(account) do
          :ok ->
            cond do
              not address_ready?(account, request.scope) ->
                unconfirmed(conn, account, request)

              Store.consented?(account.id, request.client_id, request.scope) ->
                issue(conn, account, request)

              true ->
                ask(conn, request)
            end

          {:error, reason} ->
            Logger.warning("[OIDC] authorisation refused: #{reason}, account #{account.id}")
            error_page(conn, :forbidden, reason)
        end
    end
  end

  defp address_ready?(account, scope),
    do: "email" not in String.split(scope) or Accounts.email_confirmed?(account)

  defp unconfirmed(conn, _account, %{prompt: "none"} = request),
    do: send_back(conn, request.redirect_uri, "interaction_required", request.state)

  defp unconfirmed(conn, account, request),
    do: confirm_page(conn, account, site_name(conn, request), false)

  defp confirm_page(conn, account, site, sent?) do
    conn
    |> put_view(html: BezgelorPortalWeb.OidcHTML)
    |> render(:confirm_email,
      page_title: "Confirm your email address",
      site: site,
      email: account.email,
      sent?: sent?
    )
  end

  @doc "POST /oauth/confirm-email: the mail an account needs before its address goes to the site."
  def confirm_email(conn, _params) do
    account = conn.assigns.current_account

    if account == nil or Accounts.email_confirmed?(account) do
      redirect(conn, to: ~p"/dashboard")
    else
      with :ok <- RateLimiter.check_oidc_mail(account.id),
           {:ok, _mail} <- Notifier.deliver_verification_email(account) do
        # This page names no site.
        confirm_page(conn, account, nil, true)
      else
        {:error, :rate_limited} ->
          error_page(conn, :too_many_requests, :rate_limited)

        {:error, reason} ->
          Logger.warning(
            "[OIDC] verification mail failed, account #{account.id}: #{inspect(reason)}"
          )

          error_page(conn, :service_unavailable, :mail_failed)
      end
    end
  end

  # On the sign-in page: where this sign-in leads, unless the page has to say why it was refused.
  defp say_why(conn, request) do
    if Phoenix.Flash.get(conn.assigns.flash, :account_refused),
      do: conn,
      else: put_flash(conn, :info, "Sign in to continue to #{site_name(conn, request)}.")
  end

  defp ask(conn, %{prompt: "none"} = request),
    do: send_back(conn, request.redirect_uri, "consent_required", request.state)

  defp ask(conn, request), do: conn |> keep_waiting(request) |> redirect(to: ~p"/oauth/consent")

  defp keep_waiting(conn, request) do
    put_session(
      conn,
      @pending_key,
      Phoenix.Token.encrypt(BezgelorPortalWeb.Endpoint, @pending_salt, request)
    )
  end

  # The waiting request, for at most 10 minutes and only while its site is registered with that address.
  defp read_pending(provider, pending) when is_binary(pending) do
    with {:ok, %{client_id: id, redirect_uri: uri} = request} <-
           Phoenix.Token.decrypt(BezgelorPortalWeb.Endpoint, @pending_salt, pending,
             max_age: @pending_max_age
           ),
         {:ok, _client} <- registered(provider, %{"client_id" => id, "redirect_uri" => uri}) do
      {:ok, request}
    else
      _ -> :error
    end
  end

  defp read_pending(_provider, _pending), do: :error

  # Counted here for the account, because an older copy of the session's cookie brings a waiting
  # request back without `authorize/2`; each code is also an entry in the staff audit log.
  defp issue(conn, account, request) do
    case RateLimiter.check_oidc_sign_in(account.id) do
      :ok -> issue_code(conn, account, request)
      {:error, :rate_limited} -> error_page(conn, :too_many_requests, :rate_limited)
    end
  end

  defp issue_code(conn, account, request) do
    code =
      Store.issue_code(
        account.id,
        request
        |> Map.take([:client_id, :redirect_uri, :scope, :nonce, :code_challenge])
        |> Map.put(:session_epoch, Auth.session_epoch(account))
      )

    {:ok, _entry} =
      Authorization.log_action(account, "oidc.sign_in", "account", account.id, %{
        "client_id" => request.client_id
      })

    redirect(conn, external: with_query(request.redirect_uri, code: code, state: request.state))
  end

  defp send_back(conn, redirect_uri, error, state) do
    Logger.warning("[OIDC] authorisation refused: #{error}")
    query = if value?(state), do: [error: error, state: state], else: [error: error]
    redirect(conn, external: with_query(redirect_uri, query))
  end

  defp with_query(uri, query),
    do: uri |> URI.parse() |> URI.append_query(URI.encode_query(query)) |> URI.to_string()

  # ---- Token ---------------------------------------------------------------------

  @doc "POST /oauth/token"
  def token(conn, _params) do
    provider = conn.assigns.provider
    # The body only: what is in the address does not count.
    params = conn.body_params

    with {:ok, client} <- client(conn, provider, params),
         :ok <- grant_type(params),
         {:ok, row} <- take_code(params["code"]),
         :ok <- bound(row, client, params),
         {:ok, account} <- code_account(row) do
      subject = Store.subject(account.id)
      Logger.info("[OIDC] signed in to #{client.id}: account #{account.id}")

      json(conn, %{
        "id_token" => Oidc.id_token(provider, client, account, subject, row.nonce, row.scope),
        # The standard wants one in the answer. Nothing accepts it: there is no userinfo.
        "access_token" => Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false),
        "token_type" => "Bearer",
        "expires_in" => Oidc.token_seconds(),
        "scope" => row.scope
      })
    else
      {:error, :rate_limited} ->
        token_error(conn, :too_many_requests, "temporarily_unavailable", :rate_limited)

      {:error, :client} ->
        conn
        |> put_resp_header("www-authenticate", ~s(Basic realm="oauth"))
        |> token_error(:unauthorized, "invalid_client", :client)

      {:error, {error, reason}} ->
        token_error(conn, :bad_request, error, reason)
    end
  end

  # HTTP Basic, each half form-encoded (RFC 6749, 2.3.1). A client id in the body must agree.
  defp client(conn, provider, params) do
    with {id, secret} <- Plug.BasicAuth.parse_basic_auth(conn),
         {:ok, id} <- form_decode(id),
         {:ok, secret} <- form_decode(secret),
         {:ok, client} <- Oidc.authenticate(provider, id, secret),
         true <- Map.get(params, "client_id", id) == id do
      {:ok, client}
    else
      _ ->
        # Only failures count: all of a site's exchanges come from its one address.
        with :ok <- RateLimiter.count_oidc_client_failure(client_ip(conn)), do: {:error, :client}
    end
  end

  defp form_decode(value) do
    {:ok, URI.decode_www_form(value)}
  rescue
    ArgumentError -> :error
  end

  defp grant_type(%{"grant_type" => "authorization_code"}), do: :ok

  defp grant_type(%{"grant_type" => type}) when is_binary(type),
    do: {:error, {"unsupported_grant_type", :grant_type}}

  defp grant_type(_), do: {:error, {"invalid_request", :grant_type}}

  defp take_code(code) when is_binary(code) and code != "" do
    with :error <- Store.take_code(code), do: {:error, {"invalid_grant", :code}}
  end

  defp take_code(_), do: {:error, {"invalid_request", :code}}

  # The code is used up by now, whatever the answer.
  defp bound(row, client, params) do
    cond do
      row.client_id != client.id ->
        {:error, {"invalid_grant", :client_id}}

      row.redirect_uri != params["redirect_uri"] ->
        {:error, {"invalid_grant", :redirect_uri}}

      not Oidc.verifier_matches?(params["code_verifier"], row.code_challenge) ->
        {:error, {"invalid_grant", :verifier}}

      true ->
        :ok
    end
  end

  defp code_account(row) do
    with %{} = account <- Auth.open_account(row.account_id, row.session_epoch),
         :ok <- check_account(account) do
      {:ok, account}
    else
      _ -> {:error, {"invalid_grant", :account}}
    end
  end

  defp token_error(conn, status, error, reason) do
    Logger.warning("[OIDC] token refused: #{reason}")
    conn |> put_status(status) |> json(%{"error" => error})
  end

  # ---- Shared --------------------------------------------------------------------

  # Beyond what a session already says (Auth.open_account/3: open, not suspended, no reset since).
  defp check_account(%{kind: "human"} = account), do: Accounts.check_email_verified(account)
  defp check_account(_bot), do: {:error, :not_a_person}

  defp client_ip(conn), do: ClientIp.rate_limit_key(%{address: conn.remote_ip}, conn.req_headers)

  defp error_page(conn, status, reason) do
    conn
    |> put_status(status)
    |> put_view(html: BezgelorPortalWeb.OidcHTML)
    |> render(:error, page_title: "Sign-in not possible", reason: reason)
  end

  defp require_provider(conn, _opts) do
    case Oidc.provider() do
      {:ok, provider} ->
        assign(conn, :provider, provider)

      :error ->
        conn
        |> put_status(:not_found)
        |> put_view(html: BezgelorPortalWeb.ErrorHTML)
        |> put_format("html")
        |> render("404.html")
        |> halt()
    end
  end

  # No copy of a code or token in a cache, no address with a code passed on, and no other page may
  # show these in a frame. No `form-action`: browsers apply it to the redirect after the answer too.
  defp private(conn, _opts) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_header("content-security-policy", "base-uri 'self'; frame-ancestors 'none';")
    |> put_resp_header("x-frame-options", "DENY")
  end
end
