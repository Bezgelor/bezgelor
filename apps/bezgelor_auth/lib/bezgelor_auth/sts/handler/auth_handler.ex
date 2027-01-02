defmodule BezgelorAuth.Sts.Handler.AuthHandler do
  @moduledoc """
  Handler for /Auth/* endpoints.

  Implements SRP6 authentication flow:
  1. LoginStart - Client sends email, server returns salt and B
  2. KeyData - Client sends A and M1, server verifies and returns M2
  3. LoginFinish - Complete login; with 2FA the reply may ask for the
     2-Step Verification code first (`BezgelorAuth.Sts.TwoStep`), and the
     client sends LoginFinish again after `/Auth/VerifySecondaryAuth`
  4. RequestGameToken - Get token to pass to realm server
  """

  require Logger

  alias BezgelorAuth.LoginThrottle
  alias BezgelorAuth.Sts.{Packet, Session, TwoStep}
  alias BezgelorCrypto.SRP6
  alias BezgelorDb.Accounts

  # STS error code 3320, answered at /Auth/KeyData once the password is right. The client's
  # LoginStart callback (decompiled 0x1400b2f20) turns it into login event 0x22, whose handler
  # (0x140037220) shows text 758613, "The email address associated with this
  # NCSOFT account has not yet been verified. Please follow the directions in
  # the verification email sent to you at the time of account creation.", with
  # the same form reset as the 3002 refusal (docs/research/2026-10-11-game-2fa.md,
  # the error-text table). Whether the client shows it from the KeyData callback too is not
  # confirmed; if it does not, answer 3002 there.
  @error_email_not_verified 3320
  @error_invalid_credentials 3002
  # STS error code 3023, answered at /Auth/LoginFinish to a banned or suspended account whose
  # password proof was right. The client shows text 588395, "This account is currently suspended.
  # Please contact Customer Support for assistance." for 3023 and 3746 at LoginFinish only
  # (docs/research/2026-10-11-game-2fa.md, the error-text table); at KeyData it has no such text,
  # which is why the proof is accepted first.
  @error_suspended 3023

  @doc """
  Handle /Auth/LoginStart

  Request body contains email.
  Response contains salt and B as base64-encoded binary.

  Refused here: an account or address locked out after too many refused passwords (3002,
  BezgelorAuth.LoginThrottle), and nothing else. An account that is banned, suspended, closed or not yet verified gets the same salt and B as
  any account, so LoginStart does not tell which emails have such an account. Once its password
  proof is right, a closed account is refused at KeyData (3002), an unverified one too (3320),
  and a banned or suspended one passes KeyData and is refused at LoginFinish (3023). An unknown
  email gets a made-up salt and B and is refused at KeyData (3002).
  """
  @spec handle_login_start(Packet.t(), Session.t()) ::
          {:ok, binary(), Session.t()}
          | {:error, integer(), String.t(), Session.t()}
          | {:error, integer(), String.t(), integer(), Session.t()}
  def handle_login_start(packet, session) do
  # :login_start / :key_exchanged / :authenticated: the client restarting the
  # login on the same connection - back at its login form after a refused
  # code, or after a later stage failed (the realm server refused it, a world
  # connection broke) and it tries again on the connection it still holds.
  # An authenticated session restarts from scratch: start_login/2 clears the
  # SRP proof, the session key and any pending second factor.
  if session.state not in [:connected, :login_start, :key_exchanged, :authenticated] do
    {:error, 400, "Bad Request", session}
  else
      # Parse the request body to get email
      case parse_login_start_request(packet.body) do
        {:ok, email} ->
          Logger.debug("[STS] LoginStart for: #{email}")
          login_start(email, session)

        {:error, reason} ->
          Logger.warning("[STS] Invalid LoginStart request: #{inspect(reason)}")
          {:error, 400, "Bad Request", session}
      end
    end
  end

  # Too many refused passwords for this account or from this address (BezgelorAuth.LoginThrottle):
  # refused before the account is looked up and before any SRP work, with the 3002 reply a wrong
  # password gets (the client shows "Invalid account name or password").
  defp login_start(email, session) do
    case LoginThrottle.check(session.client_ip, email) do
      :ok ->
        start_for_account(email, session)

      {:error, :throttled} ->
        Logger.info("[STS] login refused: too many refused passwords (#{LoginThrottle.ip_key(session.client_ip)})")
        failed(session, :throttled, %{email_hash: Bezgelor.Events.Ip.hash_value(email)})
        {:error, 401, "Invalid credentials", session}
    end
  end

  defp start_for_account(email, session) do
    case Accounts.get_by_email(email) do
      # No account: answered like a known email (a made-up salt and B,
      # Session.start_decoy_login/2), so LoginStart does not tell which emails
      # have accounts; KeyData then refuses it with 401, which
      # Packet.error_response maps to STS error code 3002 (the client shows
      # "Invalid account name or password"; bez-k91).
      nil ->
        Logger.debug("[STS] Account not found: #{email}")
        failed(session, :unknown_account, %{email_hash: Bezgelor.Events.Ip.hash_value(email)})
        {:ok, new_session, salt, public_b} = Session.start_decoy_login(session, email)
        {:ok, build_login_start_response(salt, public_b), %{new_session | typed_email: email}}

      account ->
        {:ok, new_session, salt, public_b} = Session.start_login(session, account)
        new_session = %{new_session | typed_email: email}
        {:ok, build_login_start_response(salt, public_b), new_session}
    end
  end

  # What an account's state allows at KeyData once its password proof is right: `:ok`, or the
  # refusal (status, text, STS code). A closed account is refused as a wrong password is (the
  # client shows "Invalid account name or password"); an account whose email is not verified yet
  # gets the client's own text for 3320 ("The email address associated with this NCSOFT
  # account has not yet been verified..."). A banned or suspended account is not refused here:
  # the client has no suspended text for KeyData, so it passes and `suspension_refusal/1` refuses
  # it at LoginFinish. Checked only after the proof, so the refusal tells nothing to someone who
  # does not know the password.
  defp account_refusal(%{deleted_at: closed_at} = account) when closed_at != nil do
    Logger.info("[STS] login refused: account closed", account_id: account.id)
    {:closed, %{account_id: account.id}, 403, "Account closed", @error_invalid_credentials}
  end

  defp account_refusal(account) do
    case Accounts.check_email_verified(account) do
      :ok ->
        :ok

      {:error, :email_not_verified} ->
        # A banned or suspended account is told so at LoginFinish, even when it is not verified.
        if suspension_refusal(account) do
          :ok
        else
          Logger.info("[STS] login refused: email not verified", account_id: account.id)

          {:email_not_verified, %{account_id: account.id}, 403, "Email not verified",
           @error_email_not_verified}
        end
    end
  end

  # The refusal of a banned or suspended account at LoginFinish, or nil. The account is read
  # again, so a ban made after the password proof counts.
  defp suspension_refusal(account) do
    case Accounts.check_suspension(Accounts.get_by_id(account.id) || account) do
      {:error, :account_banned} ->
        Logger.info("[STS] login refused: account banned", account_id: account.id)
        {:banned, %{account_id: account.id}}

      {:error, {:account_suspended, days}} ->
        Logger.info("[STS] login refused: account suspended (#{days} days remaining)", account_id: account.id)
        {:suspended, %{account_id: account.id, days: days}}

      :ok ->
        nil
    end
  end

  # A refused login on the event stream (gross abuse detection counts these).
  defp failed(session, reason, attrs) do
    Bezgelor.Events.emit(:session_login_failed, Map.merge(attrs, %{server: :auth, reason: reason, ip: session.client_ip}))
  end

  @doc """
  Handle /Auth/KeyData

  Client sends A and M1, we verify and return M2.
  """
  @spec handle_key_data(Packet.t(), Session.t()) ::
          {:ok_init_encryption, binary(), Session.t()}
          | {:error, integer(), String.t(), Session.t()}
          | {:error, integer(), String.t(), integer(), Session.t()}
  def handle_key_data(packet, session) do
    if session.state != :login_start do
      {:error, 400, "Bad Request", session}
    else
      case parse_key_data_request(packet.body) do
        {:ok, client_public_a, client_proof_m1} ->
          # No client sends an A that is no public key. It is refused before the lockout is asked:
          # it is no password try, so it would hold a place there without ever being counted.
          if SRP6.public_key?(client_public_a) do
            reserved_check(session, client_public_a, client_proof_m1)
          else
            Logger.warning("[STS] KeyData refused: A is no SRP6 public key")

            {:error, 500, "Internal error",
             Session.refuse_proof(session, LoginThrottle.connection_failures())}
          end

        {:error, reason} ->
          Logger.warning("[STS] Invalid KeyData request: #{inspect(reason)}")
          {:error, 400, "Bad Request", session}
      end
    end
  end

  # The lockout (BezgelorAuth.LoginThrottle) holds here too, where the password is checked:
  # LoginThrottle.reserve/2.
  defp reserved_check(session, client_public_a, client_proof_m1) do
    case LoginThrottle.reserve(session.client_ip, session.typed_email) do
      {:error, :throttled} ->
        Logger.info(
          "[STS] login refused at KeyData: too many refused passwords (#{LoginThrottle.ip_key(session.client_ip)})"
        )

        failed(session, :throttled, throttle_attrs(session))

        {:error, 401, "Invalid credentials",
         Session.refuse_proof(session, LoginThrottle.connection_failures())}

      {:ok, attempt} ->
        check_proof(session, attempt, client_public_a, client_proof_m1)
    end
  end

  # The SRP6 proof of a login the lockout let through; every way it ends is told to
  # LoginThrottle.complete/2.
  defp check_proof(session, attempt, client_public_a, client_proof_m1) do
    case key_exchange(session, client_public_a, client_proof_m1) do
      {:ok, new_session, server_proof_m2} ->
        case account_refusal(new_session.account) do
          :ok ->
            LoginThrottle.complete(attempt, :accepted)
            response = build_key_data_response(server_proof_m2)
            # Signal that encryption should be initialized after sending this response
            {:ok_init_encryption, response, new_session}

          {reason, attrs, status, text, code} ->
            # The password was right, so this is no password guess (not counted for
            # the lockout); the exchange ends with no session key and no reply to
            # encrypt (Session.refuse_proof/2).
            LoginThrottle.complete(attempt, :uncounted)
            failed(session, reason, attrs)

            {:error, status, text, code,
             Session.refuse_proof(session, LoginThrottle.connection_failures())}
        end

      # A refused proof ends the exchange (Session.refuse_proof/2): one password per
      # LoginStart, the refusal counted for the account and the address
      # (BezgelorAuth.LoginThrottle), and the connection closed after a few.
      # An unknown email's refusal was put on the event stream at LoginStart.
      {:error, :invalid_proof} ->
        if session.account,
          do: failed(session, :bad_password, %{account_id: session.account.id})

        LoginThrottle.complete(attempt, :refused)
        Logger.warning("[STS] Invalid client proof M1 - SRP6 authentication failed")
        Logger.warning("[STS] Typed email versus the account's: " <> email_shape(session))

        Logger.warning(
          "[STS] This usually means the password is wrong or the account was created with incompatible SRP6 credentials"
        )

        {:error, 401, "Invalid credentials",
         Session.refuse_proof(session, LoginThrottle.connection_failures())}

      {:error, reason} ->
        LoginThrottle.complete(attempt, :uncounted)
        Logger.warning("[STS] Key exchange error: #{inspect(reason)}")

        {:error, 500, "Internal error",
         Session.refuse_proof(session, LoginThrottle.connection_failures())}
    end
  end

  # What a login refused at KeyData by the lockout is put on the event stream with: the account when
  # it is known, otherwise the hashed email, as LoginStart does.
  defp throttle_attrs(%{account: %{id: id}}), do: %{account_id: id}

  defp throttle_attrs(session),
    do: %{email_hash: session.typed_email && Bezgelor.Events.Ip.hash_value(session.typed_email)}

  # The proof of a login without an account (Session.start_decoy_login/2) is worked out like any
  # other, so it takes as long, and is always refused.
  defp key_exchange(%{account: nil} = session, client_public_a, client_proof_m1) do
    case Session.key_exchange(session, client_public_a, client_proof_m1) do
      {:error, reason} when reason != :invalid_proof -> {:error, reason}
      _ -> {:error, :invalid_proof}
    end
  end

  defp key_exchange(session, client_public_a, client_proof_m1),
    do: Session.key_exchange(session, client_public_a, client_proof_m1)

  @doc """
  Handle /Auth/LoginFinish

  Complete the login process.
  """
  @spec handle_login_finish(Packet.t(), Session.t()) :: {:ok, binary(), Session.t()} | {:error, integer(), String.t(), Session.t()}
  def handle_login_finish(packet, session) do
    if session.state != :key_exchanged do
      # Only after the SRP6 proof: LoginStart alone (an email) must never
      # lead to a game token.
      Logger.warning("[STS] LoginFinish before the password proof (state #{session.state})")
      {:error, 401, "Unauthorized", session}
    else
      # A banned or suspended account is refused before the 2FA code is asked (the password
      # proof is already right, so this tells nothing to anyone without the password). The
      # session stays :key_exchanged, never :authenticated, so RequestGameToken is refused.
      case suspension_refusal(session.account) do
        {reason, attrs} ->
          failed(session, reason, attrs)
          {:error, 403, "Forbidden", @error_suspended, session}

        nil ->
          finish_login(session, packet)
      end
    end
  end

  defp finish_login(session, packet) do
    case TwoStep.login_finish(session, packet.body) do
      {:finish, session} ->
        {:ok, new_session} = Session.finish_login(session)
        Logger.info("[STS] login complete", account_id: new_session.account.id)

        Bezgelor.Events.emit(:session_login, %{
          server: :auth,
          account_id: new_session.account.id,
          ip: new_session.client_ip
        })

        {:ok, build_login_finish_response(new_session.account), new_session}

      {:challenge, body, session} ->
        {:ok, body, session}

      {:refuse, code, _reason, session} ->
        {:error, 403, "Forbidden", code, session}
    end
  end

  @doc """
  Handle /Auth/RequestGameToken

  Return a game token that the client will pass to the realm server.
  """
  @spec handle_request_game_token(Packet.t(), Session.t()) :: {:ok, binary(), Session.t()} | {:error, integer(), String.t(), Session.t()}
  def handle_request_game_token(_packet, session) do
    if session.state != :authenticated or password_changed?(session.account) do
      {:error, 401, "Unauthorized", session}
    else
      # Get both token formats:
      # - game_token: GUID string for client (e.g., "e88d09e6-eced-85e4-...")
      # - game_token_raw: Raw hex for database matching client bytes (e.g., "E6098DE8...")
      game_token = Session.get_game_token(session)
      game_token_raw = Session.get_game_token_raw(session)

      # Store the RAW format in database - this matches what client sends to realm server
      account = session.account
      {:ok, _} = Accounts.update_game_token(account, game_token_raw)

      # Send the GUID string format to client
      response = build_game_token_response(game_token)
      {:ok, response, session}
    end
  end

  # This connection proved a password that is no longer the account's (a reset, or a change on
  # the website): no new game token for it. The client logs in again.
  defp password_changed?(%{id: id, verifier: verifier}) do
    case Accounts.get_by_id(id) do
      %{verifier: ^verifier} -> false
      _ -> true
    end
  end

  # Request parsing helpers

  # How the email the client typed differs from the stored one (never the password): the proof is made from the
  # typed text, so a different letter case or a stray space explains a refused proof.
  defp email_shape(%{typed_email: typed, account: %{email: stored}}) when is_binary(typed) and is_binary(stored) do
    "typed_length=#{String.length(typed)} stored_length=#{String.length(stored)} " <>
      "exact=#{typed == stored} same_ignoring_case=#{String.downcase(typed) == String.downcase(stored)} " <>
      "typed_has_upper=#{typed != String.downcase(typed)} typed_has_space=#{typed != String.trim(typed) or String.contains?(typed, " ")} " <>
      "typed_non_ascii=#{not String.match?(typed, ~r/\A[\x00-\x7F]*\z/)}"
  end

  defp email_shape(_), do: "unknown"

  defp parse_login_start_request(body) do
    # The request body is XML-like or just contains the email
    # For simplicity, try to extract email from XML or plain text
    cond do
      String.contains?(body, "<LoginName>") ->
        case Regex.run(~r/<LoginName>([^<]+)<\/LoginName>/, body) do
          [_, email] -> {:ok, String.trim(email)}
          _ -> {:error, :invalid_format}
        end

      String.contains?(body, "LoginName=") ->
        case Regex.run(~r/LoginName=([^\s&]+)/, body) do
          [_, email] -> {:ok, String.trim(email)}
          _ -> {:error, :invalid_format}
        end

      # Try base64 decode as binary format
      true ->
        try do
          decoded = Base.decode64!(body)
          # Binary format: length (4 bytes) + email bytes
          <<email_len::little-32, email_bytes::binary-size(email_len), _rest::binary>> = decoded
          {:ok, email_bytes}
        rescue
          _ ->
            # Last resort: treat the whole body as email
            if String.contains?(body, "@") do
              {:ok, String.trim(body)}
            else
              {:error, :invalid_format}
            end
        end
    end
  end

  defp parse_key_data_request(body) do
    try do
      # Client sends XML: <Request><KeyData>base64data</KeyData></Request>
      key_data =
        case Regex.run(~r/<KeyData>([^<]+)<\/KeyData>/, body) do
          [_, data] -> data
          _ -> body  # Fallback to raw body
        end

      # Base64 decode the key data
      decoded = Base.decode64!(key_data)
      # Binary format: A_len (4 bytes) + A + M1_len (4 bytes) + M1
      <<a_len::little-32, client_a::binary-size(a_len),
        m1_len::little-32, client_m1::binary-size(m1_len), _rest::binary>> = decoded
      {:ok, client_a, client_m1}
    rescue
      _ -> {:error, :invalid_format}
    end
  end

  # Response building helpers

  defp build_login_start_response(salt, public_b) do
    # Format: XML with base64(salt_len + salt + b_len + b)
    salt_len = byte_size(salt)
    b_len = byte_size(public_b)

    data = <<salt_len::little-32, salt::binary, b_len::little-32, public_b::binary>>
    key_data = Base.encode64(data)

    "<Reply><KeyData>#{key_data}</KeyData></Reply>"
  end

  defp build_key_data_response(server_proof_m2) do
    # Format: XML with base64(m2_len + m2)
    m2_len = byte_size(server_proof_m2)
    data = <<m2_len::little-32, server_proof_m2::binary>>
    key_data = Base.encode64(data)

    "<Reply><KeyData>#{key_data}</KeyData></Reply>"
  end

  defp build_login_finish_response(_account) do
    # Return XML with account info (no XML declaration per NexusForever)
    "<Reply>\n<LocationId></LocationId>\n<UserId></UserId>\n<UserCenter>0</UserCenter>\n<UserName></UserName>\n<AccessMask>1</AccessMask>\n</Reply>"
  end

  defp build_game_token_response(game_token) do
    # Return XML with game token (no XML declaration per NexusForever)
    "<Reply>\n<Token>#{game_token}</Token>\n</Reply>"
  end
end
