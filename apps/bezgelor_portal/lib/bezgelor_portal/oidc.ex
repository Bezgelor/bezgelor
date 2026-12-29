defmodule BezgelorPortal.Oidc do
  @moduledoc """
  The website as an OpenID Connect provider for one registered site
  (docs/design/openid-provider.md): its settings, its signing key, the two public documents and
  the ID token. `BezgelorPortalWeb.OidcController` answers the requests, `BezgelorDb.Oidc` stores
  the codes and the subjects.

  Configured by `config :bezgelor_portal, :oidc_provider` (`issuer`, `client_id`,
  `client_name`, `redirect_uri`, `client_secret_sha256`, `signing_key`), set from the `OIDC_*` variables in `config/runtime.exs`.
  Without all of them, or with a key that cannot be read, `provider/0` is `:error` and every
  endpoint answers 404.

  Signing is RS256 with Erlang's `:public_key`: OpenID Connect requires every provider to have it.
  """

  require Logger

  @token_seconds 300
  @min_key_bits 2048
  @scopes ["openid", "email"]
  @settings [
    :issuer,
    :client_id,
    :client_name,
    :redirect_uri,
    :client_secret_sha256,
    :signing_key
  ]

  defmodule Provider do
    @moduledoc "The provider's settings with the signing key read."
    @derive {Inspect, only: [:issuer, :client_id, :client_name, :redirect_uri]}
    @enforce_keys [
      :issuer,
      :client_id,
      :client_name,
      :redirect_uri,
      :client_secret_hash,
      :key,
      :jwk
    ]
    defstruct @enforce_keys

    @type t :: %__MODULE__{}
  end

  @doc "The provider's settings, or `:error` when they are missing, incomplete or unreadable."
  @spec provider() :: {:ok, Provider.t()} | :error
  def provider do
    config = Application.get_env(:bezgelor_portal, :oidc_provider, [])

    values = Enum.map(@settings, &config[&1])

    with true <- Enum.all?(values, &present?/1),
         [issuer, client_id, client_name, redirect_uri, secret_hash, key] = values,
         true <- safe_address?(issuer) and safe_address?(redirect_uri),
         {:ok, <<_::256>> = hash} <- Base.decode16(secret_hash, case: :mixed),
         {:ok, key} <- read_key(key) do
      {:ok,
       %Provider{
         issuer: issuer,
         client_id: client_id,
         client_name: client_name,
         redirect_uri: redirect_uri,
         client_secret_hash: hash,
         key: key,
         jwk: jwk(key)
       }}
    else
      _ -> :error
    end
  end

  @doc "Say at start when there are settings that do not work, without any of their values."
  @spec log_unusable() :: :ok
  def log_unusable do
    if Application.get_env(:bezgelor_portal, :oidc_provider, []) != [] and provider() == :error do
      Logger.error(
        "[OIDC] the provider is off: OIDC_ISSUER or OIDC_REDIRECT_URI is not an https address, or " <>
          "OIDC_CLIENT_SECRET_SHA256 or OIDC_SIGNING_KEY cannot be used " <>
          "(docs/design/openid-provider.md, Setup)"
      )
    end

    :ok
  end

  defp present?(value), do: is_binary(value) and value != ""

  # Codes and tokens travel over HTTPS only, except to a site on this computer.
  defp safe_address?(address) do
    case URI.parse(address) do
      %URI{scheme: "https", host: host} when host not in [nil, ""] -> true
      %URI{scheme: "http", host: host} -> host in ["localhost", "127.0.0.1", "::1"]
      _ -> false
    end
  end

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

  defp read_key(encoded) do
    case Base.decode64(encoded, ignore: :whitespace) do
      {:ok, "-----BEGIN" <> _ = pem} -> read_key(pem)
      _ -> :error
    end
  end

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

  @doc "Whether these are the registered site's id and secret."
  @spec client?(Provider.t(), String.t(), String.t()) :: boolean()
  def client?(%Provider{} = provider, client_id, secret) do
    # Both are always compared.
    secret? =
      Plug.Crypto.secure_compare(:crypto.hash(:sha256, secret), provider.client_secret_hash)

    client_id == provider.client_id and secret?
  end

  @doc "How long an ID token is valid, in seconds."
  @spec token_seconds() :: pos_integer()
  def token_seconds, do: @token_seconds

  @doc """
  The signed ID token for an account: nothing but its subject and, with the scope `email`, its
  address. There is no name in it: an account has no public one.
  """
  @spec id_token(Provider.t(), BezgelorDb.Schema.Account.t(), String.t(), String.t(), String.t()) ::
          String.t()
  def id_token(%Provider{} = provider, account, subject, nonce, scope) do
    now = System.system_time(:second)

    claims = %{
      "iss" => provider.issuer,
      "aud" => provider.client_id,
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
