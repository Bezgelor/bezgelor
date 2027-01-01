defmodule BezgelorPortal.Oidc do
  @moduledoc """
  The website as an OpenID Connect provider for the sites registered with it
  (docs/design/openid-provider.md): its settings, its signing key, the two public documents and
  the ID token. `BezgelorPortalWeb.OidcController` answers the requests, `BezgelorDb.Oidc` stores
  the codes, the subjects and the players' answers.

  Configured by `config :bezgelor_portal, :oidc_provider`, set from the `OIDC_*` variables in
  `config/runtime.exs`: `issuer` and `signing_key`, the first site's `client_id`, `client_name`,
  `redirect_uri`, `client_secret_sha256` and `client_disabled`, and in `clients` a list with the
  further sites (the same names, and `disabled`).

  A site that is disabled, or whose settings cannot be used, does not exist here; the others go on.
  Without an issuer, a readable key and one site, `provider/0` is `:error` and every endpoint answers 404.

  Signing is RS256 with Erlang's `:public_key`: OpenID Connect requires every provider to have it.
  """

  require Logger

  @token_seconds 300
  @min_key_bits 2048
  @scopes ["openid", "email"]

  defmodule Client do
    @moduledoc "A registered site."
    @derive {Inspect, only: [:id, :name, :redirect_uri]}
    @enforce_keys [:id, :name, :redirect_uri, :secret_hash]
    defstruct @enforce_keys

    @type t :: %__MODULE__{}
  end

  defmodule Provider do
    @moduledoc "The provider's settings with the signing key read."
    @derive {Inspect, only: [:issuer, :clients]}
    @enforce_keys [:issuer, :clients, :key, :jwk]
    defstruct @enforce_keys

    @type t :: %__MODULE__{}
  end

  @doc "The provider's settings, or `:error` when they are missing, incomplete or unreadable."
  @spec provider() :: {:ok, Provider.t()} | :error
  def provider do
    config = Application.get_env(:bezgelor_portal, :oidc_provider, [])

    with true <- safe_address?(config[:issuer]),
         {:ok, key} <- read_key(config[:signing_key]),
         [_ | _] = clients <- for({_, {:ok, client}} <- enabled(config), do: client) do
      {:ok, %Provider{issuer: config[:issuer], clients: clients, key: key, jwk: jwk(key)}}
    else
      _ -> :error
    end
  end

  @doc "The registered site with this client id. A disabled one is not there."
  @spec client(Provider.t(), term()) :: {:ok, Client.t()} | :error
  def client(%Provider{clients: clients}, client_id) do
    case Enum.find(clients, &(&1.id == client_id)) do
      nil -> :error
      client -> {:ok, client}
    end
  end

  # The sites that are not disabled, each with its number among all of them, read.
  defp enabled(config) do
    first = [
      client_id: config[:client_id],
      client_name: config[:client_name],
      redirect_uri: config[:redirect_uri],
      client_secret_sha256: config[:client_secret_sha256],
      disabled: config[:client_disabled]
    ]

    for {site, number} <- Enum.with_index([first | Keyword.get(config, :clients, [])], 1),
        site[:disabled] != true,
        do: {number, read_client(site)}
  end

  defp read_client(site) do
    with true <- present?(site[:client_id]) and present?(site[:client_name]),
         true <- safe_address?(site[:redirect_uri]),
         true <- present?(site[:client_secret_sha256]),
         {:ok, <<_::256>> = hash} <- Base.decode16(site[:client_secret_sha256], case: :mixed) do
      {:ok,
       %Client{
         id: site[:client_id],
         name: site[:client_name],
         redirect_uri: site[:redirect_uri],
         secret_hash: hash
       }}
    else
      _ -> :error
    end
  end

  @doc "Say at start when there are settings that do not work, without any of their values."
  @spec log_unusable() :: :ok
  def log_unusable do
    sites = :bezgelor_portal |> Application.get_env(:oidc_provider, []) |> enabled_sites()

    if sites != [] and provider() == :error do
      Logger.error(
        "[OIDC] the provider is off: OIDC_ISSUER or OIDC_REDIRECT_URI is not an https address, or " <>
          "OIDC_CLIENT_SECRET_SHA256 or OIDC_SIGNING_KEY cannot be used " <>
          "(docs/design/openid-provider.md, Setup)"
      )
    else
      for {number, :error} <- sites do
        Logger.error(
          "[OIDC] registered site number #{number} is off: its redirect address is not an https " <>
            "address, or its secret's hash cannot be used (docs/design/openid-provider.md, Setup)"
        )
      end
    end

    :ok
  end

  defp enabled_sites([]), do: []
  defp enabled_sites(config), do: enabled(config)

  defp present?(value), do: is_binary(value) and value != ""

  # Codes and tokens travel over HTTPS only, except to a site on this computer.
  defp safe_address?(address) when is_binary(address) do
    case URI.parse(address) do
      %URI{scheme: "https", host: host} when host not in [nil, ""] -> true
      %URI{scheme: "http", host: host} -> host in ["localhost", "127.0.0.1", "::1"]
      _ -> false
    end
  end

  defp safe_address?(_), do: false

  # An RSA private key of at least 2048 bits in PEM, or that PEM in Base64 on one line (an
  # environment file holds one line per setting).
  defp read_key("-----BEGIN" <> _ = pem) do
    with [{_type, _der, :not_encrypted} = entry] <- :public_key.pem_decode(pem),
         key when elem(key, 0) == :RSAPrivateKey <- :public_key.pem_entry_decode(entry),
         true <- key |> elem(2) |> Integer.digits(2) |> length() >= @min_key_bits do
      {:ok, key}
    else
      _ -> :error
    end
  rescue
    _ -> :error
  end

  defp read_key(encoded) when is_binary(encoded) do
    case Base.decode64(encoded, ignore: :whitespace) do
      {:ok, "-----BEGIN" <> _ = pem} -> read_key(pem)
      _ -> :error
    end
  end

  defp read_key(_), do: :error

  # The public half as a JSON Web Key. Its id is the key's RFC 7638 thumbprint, so another key has
  # another id.
  defp jwk(key) do
    n = key |> elem(2) |> unsigned()
    e = key |> elem(3) |> unsigned()
    kid = b64(:crypto.hash(:sha256, ~s({"e":"#{e}","kty":"RSA","n":"#{n}"})))
    %{"kty" => "RSA", "use" => "sig", "alg" => "RS256", "kid" => kid, "n" => n, "e" => e}
  end

  defp unsigned(integer), do: integer |> :binary.encode_unsigned() |> b64()

  @doc "The discovery document (`/.well-known/openid-configuration`)."
  @spec discovery(Provider.t()) :: map()
  def discovery(%Provider{issuer: issuer}) do
    %{
      "issuer" => issuer,
      "authorization_endpoint" => issuer <> "/oauth/authorize",
      "token_endpoint" => issuer <> "/oauth/token",
      "jwks_uri" => issuer <> "/oauth/jwks",
      "response_types_supported" => ["code"],
      "response_modes_supported" => ["query"],
      "grant_types_supported" => ["authorization_code"],
      "subject_types_supported" => ["public"],
      "id_token_signing_alg_values_supported" => ["RS256"],
      "token_endpoint_auth_methods_supported" => ["client_secret_basic"],
      "code_challenge_methods_supported" => ["S256"],
      "scopes_supported" => @scopes,
      "claims_supported" => ~w(iss aud sub iat exp nonce email email_verified),
      "claims_parameter_supported" => false,
      "request_parameter_supported" => false,
      "request_uri_parameter_supported" => false
    }
  end

  @doc "The public signing key as a key set (`/oauth/jwks`)."
  @spec jwks(Provider.t()) :: map()
  def jwks(%Provider{jwk: jwk}), do: %{"keys" => [jwk]}

  @doc """
  The scopes given for a requested `scope`: those we know, or `:error` without `openid`. An
  unknown one is left out, as the standard says.
  """
  @spec granted_scope(String.t()) :: {:ok, String.t()} | :error
  def granted_scope(requested) do
    requested = String.split(requested, " ", trim: true)

    if "openid" in requested,
      do: {:ok, Enum.join(Enum.filter(@scopes, &(&1 in requested)), " ")},
      else: :error
  end

  @doc "Whether `verifier` is the PKCE verifier of the S256 `challenge` (RFC 7636)."
  @spec verifier_matches?(term(), String.t()) :: boolean()
  def verifier_matches?(verifier, challenge) when is_binary(verifier) do
    verifier =~ ~r/\A[A-Za-z0-9\-._~]{43,128}\z/ and
      Plug.Crypto.secure_compare(b64(:crypto.hash(:sha256, verifier)), challenge)
  end

  def verifier_matches?(_, _), do: false

  @doc "The registered site whose id and secret these are. One site's secret does not count for another."
  @spec authenticate(Provider.t(), String.t(), String.t()) :: {:ok, Client.t()} | :error
  def authenticate(%Provider{} = provider, client_id, secret) do
    found = client(provider, client_id)

    # A secret is always compared, so the time does not say whether the site is there.
    hash =
      case found do
        {:ok, client} -> client.secret_hash
        :error -> <<0::256>>
      end

    if Plug.Crypto.secure_compare(:crypto.hash(:sha256, secret), hash), do: found, else: :error
  end

  @doc "How long an ID token is valid, in seconds."
  @spec token_seconds() :: pos_integer()
  def token_seconds, do: @token_seconds

  @doc """
  The signed ID token for an account, for one site: nothing but its subject and, with the scope
  `email`, its address. There is no name in it: an account has no public one.
  """
  @spec id_token(
          Provider.t(),
          Client.t(),
          BezgelorDb.Schema.Account.t(),
          String.t(),
          String.t(),
          String.t()
        ) :: String.t()
  def id_token(%Provider{} = provider, %Client{} = client, account, subject, nonce, scope) do
    now = System.system_time(:second)

    claims = %{
      "iss" => provider.issuer,
      "aud" => client.id,
      "sub" => subject,
      "iat" => now,
      "exp" => now + @token_seconds,
      "nonce" => nonce
    }

    claims =
      if "email" in String.split(scope),
        do:
          Map.merge(claims, %{
            "email" => account.email,
            "email_verified" => BezgelorDb.Accounts.email_confirmed?(account)
          }),
        else: claims

    header = %{"alg" => "RS256", "typ" => "JWT", "kid" => provider.jwk["kid"]}
    signed = b64(Jason.encode!(header)) <> "." <> b64(Jason.encode!(claims))
    signed <> "." <> b64(:public_key.sign(signed, :sha256, provider.key))
  end

  defp b64(binary), do: Base.url_encode64(binary, padding: false)
end
