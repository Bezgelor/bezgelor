defmodule BezgelorPortalWeb.CrashLogSecretsTest do
  @moduledoc """
  What a crash writes to the server log: a page that crashes while it handles a form logs its last
  message, and that holds the form as the browser sent it. No password or code may stand there.
  """

  use BezgelorPortalWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias BezgelorDb.{Accounts, Repo}

  @password "A1bbbbbbbbbbbb"
  @typed "typed-by-hand-7"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> away(owner) end)
    Hammer.delete_buckets("login:127.0.0.1")

    {:ok, account} =
      Accounts.create_account("crash-#{System.unique_integer([:positive])}@example.invalid", @password)

    %{account: account, owner: owner}
  end

  # The database goes away: every query raises from now on.
  defp away(owner), do: if(Process.alive?(owner), do: Ecto.Adapters.SQL.Sandbox.stop_owner(owner))

  # Submits the form on a page that crashes for want of the database; what was logged.
  defp crash_log(form, owner) do
    Process.flag(:trap_exit, true)
    away(owner)

    log =
      capture_log(fn ->
        assert catch_exit(render_submit(form))
        Logger.flush()
      end)

    assert log =~ "terminating" and log =~ "Last message", "the page did not crash: #{log}"
    assert log =~ "[FILTERED]"
    log
  end

  test "the sign-in page", %{account: account, owner: owner} do
    {:ok, view, _html} = live(build_conn(), ~p"/login")
    log = view |> form("form[phx-submit=login]", login: %{email: account.email, password: @typed}) |> crash_log(owner)

    refute log =~ @typed
  end

  test "the settings page", %{account: account, owner: owner} do
    conn = Plug.Test.init_test_session(build_conn(), %{"current_account_id" => account.id})
    {:ok, view, _html} = live(conn, ~p"/settings")
    render_click(view, "switch_tab", %{"tab" => "security"})

    fields = %{current_password: @typed, new_password: @typed <> "-new", new_password_confirmation: @typed <> "-new"}
    log = view |> form("form[phx-submit=change_password]", password_change: fields) |> crash_log(owner)

    refute log =~ @typed
  end

  test "a form as a browser encodes it, and one without a secret" do
    printed = fn value ->
      inspect(%Phoenix.Socket.Message{event: "event", payload: %{"type" => "form", "value" => value}})
    end

    for field <- ~w(login%5Bpassword%5D verify%5Bcode%5D password_change%5Bnew_password%5D code) do
      refute printed.("a%5Bb%5D=1&#{field}=#{@typed}&c=2") =~ @typed
    end

    assert printed.("email_change%5Bnew_email%5D=somebody") =~ "somebody"
  end

  test "an account that is printed keeps its secrets", %{account: account} do
    account = %{account | game_token: "token-7", session_key: "key-7", totp_secret_encrypted: "totp-7", backup_codes_hashed: ["hash-7"]}
    printed = inspect(account, limit: :infinity, printable_limit: :infinity)

    assert printed =~ account.email
    for secret <- [account.salt, account.verifier, "token-7", "key-7", "totp-7", "hash-7"], do: refute(printed =~ secret)
  end
end
