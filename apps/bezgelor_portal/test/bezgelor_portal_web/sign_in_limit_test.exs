defmodule BezgelorPortalWeb.SignInLimitTest do
  @moduledoc """
  Password attempts on the website are limited: signing in, changing the password and turning
  2-Step Verification off.

  A source (the client address) gets few tries at one account, so a guesser is stopped without
  stopping the owner, who comes from elsewhere. An account that many sources are trying gives
  each source one try per window, and never refuses every source.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias BezgelorCrypto.{Password, Totp}
  alias BezgelorDb.{Accounts, Repo, TwoFactor}
  alias BezgelorDb.Schema.Account
  alias BezgelorPortal.{Auth, Notifier}

  @password "rightpassword1"
  @wrong "wrongpassword1"
  @limited "Too many sign-in attempts"
  @refused "Too many wrong passwords"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  defp email, do: "limit#{System.unique_integer([:positive])}@example.invalid"

  defp account do
    {:ok, account} = Accounts.create_account(email(), @password)
    Repo.get!(Account, account.id)
  end

  defp unique_ip do
    n = System.unique_integer([:positive])
    "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"
  end

  # A visitor behind the proxy: loopback peer, the address in X-Forwarded-For.
  defp visitor(ip), do: build_conn() |> put_req_header("x-forwarded-for", ip)

  defp login(ip, address, password) do
    {:ok, view, _html} = live(visitor(ip), ~p"/login")
    html = render_submit(view, "login", %{"login" => %{"email" => address, "password" => password}})
    {view, html}
  end

  defp signs_in?(ip, account) do
    {view, _html} = login(ip, account.email, @password)
    has_element?(view, "#login-callback[phx-trigger-action]")
  end

  defp wrong(ip, address), do: elem(login(ip, address, @wrong), 1)

  describe "signing in" do
    test "five tries at an address from one source, then a plain refusal, registered or not" do
      for address <- [account().email, email()] do
        ip = unique_ip()
        for _ <- 1..5, do: assert(wrong(ip, address) =~ "Invalid email or password.")

        {view, html} = login(ip, String.upcase(address), @password)
        assert html =~ @limited
        refute has_element?(view, "#login-callback[phx-trigger-action]")
      end
    end

    test "a guesser does not stop the owner, who comes from elsewhere" do
      account = account()
      guesser = unique_ip()
      for _ <- 1..8, do: wrong(guesser, account.email)

      assert signs_in?(unique_ip(), account)
    end

    test "one source is limited over many addresses" do
      ip = unique_ip()
      for _ <- 1..10, do: assert(wrong(ip, email()) =~ "Invalid email or password.")

      account = account()
      assert elem(login(ip, account.email, @password), 1) =~ @limited
    end

    test "an address many sources are trying gives each one try, and the owner still gets in" do
      account = account()
      guessers = for _ <- 1..5, do: unique_ip()
      for ip <- guessers, _ <- 1..4, do: wrong(ip, account.email)

      fresh = unique_ip()
      assert wrong(fresh, account.email) =~ "Invalid email or password."
      assert wrong(fresh, account.email) =~ @limited

      assert signs_in?(unique_ip(), account)
    end

    test "a right password starts the source's count at that address again" do
      account = account()
      ip = unique_ip()
      for _ <- 1..4, do: wrong(ip, account.email)
      assert signs_in?(ip, account)
      for _ <- 1..4, do: assert(wrong(ip, account.email) =~ "Invalid email or password.")
    end

    test "the addresses of one IPv6 network are one source" do
      account = account()
      network = "2001:db8:#{System.unique_integer([:positive]) |> rem(65_536) |> Integer.to_string(16)}:1"
      for n <- 1..5, do: wrong("#{network}::#{n}", account.email)

      assert wrong("#{network}::99", account.email) =~ @limited
    end

    test "a refusal is logged with the account, not the address or the password" do
      account = account()
      ip = unique_ip()
      for _ <- 1..5, do: wrong(ip, account.email)

      log = capture_log(fn -> wrong(ip, account.email) end)

      assert log =~ "[SignIn] refused"
      assert log =~ "account #{account.id}"
      assert log =~ ip
      refute log =~ account.email
      refute log =~ @wrong
    end

    test "a password reset starts the count again for the browser that did it" do
      account = account()
      ip = unique_ip()
      for _ <- 1..5, do: wrong(ip, account.email)

      {:ok, _} = Notifier.deliver_password_reset_email(account)
      [mail | _] = Swoosh.Adapters.Local.Storage.Memory.all() |> Enum.filter(&(&1.to == [{"", account.email}]))
      [_, token] = Regex.run(~r{/reset-password#([A-Za-z0-9_.\-]+)}, mail.text_body)

      post(visitor(ip), "/reset-password", %{
        "token" => token,
        "reset" => %{"password" => "anotherpassword2", "password_confirmation" => "anotherpassword2"}
      })

      {view, _html} = login(ip, account.email, "anotherpassword2")
      assert has_element?(view, "#login-callback[phx-trigger-action]")
    end
  end

  # ---- the signed-in pages that ask for the password ------------------------------

  defp signed_in(ip, account),
    do:
      visitor(ip)
      |> init_test_session(%{
        current_account_id: account.id,
        session_epoch: Auth.session_epoch(Repo.get!(Account, account.id))
      })

  defp change_password(view, current) do
    render_submit(view, "change_password", %{
      "password_change" => %{
        "current_password" => current,
        "new_password" => "changedpassword3",
        "new_password_confirmation" => "changedpassword3"
      }
    })
  end

  defp password?(account, password) do
    account = Repo.get!(Account, account.id)
    Password.verify_password(account.email, password, account.salt, account.verifier)
  end

  test "changing the password: five wrong current passwords from a source, then none is checked" do
    account = account()
    {:ok, view, _} = live(signed_in(unique_ip(), account), ~p"/settings")
    render_click(view, "switch_tab", %{"tab" => "security"})
    for _ <- 1..5, do: assert(change_password(view, @wrong) =~ "Current password is incorrect.")

    assert change_password(view, @password) =~ @refused
    assert password?(account, @password)

    # The owner, from elsewhere, is not stopped.
    {:ok, view, _} = live(signed_in(unique_ip(), account), ~p"/settings")
    render_click(view, "switch_tab", %{"tab" => "security"})
    change_password(view, @password)
    assert password?(account, "changedpassword3")
  end

  test "turning 2-Step Verification off: the password is limited the same way" do
    account = account()
    secret = Totp.new_secret()
    {:ok, _} = TwoFactor.enable(account, secret, [])
    {:ok, view, _} = live(signed_in(unique_ip(), account), ~p"/settings/totp/disable")

    disable = fn password ->
      render_submit(view, "disable", %{
        "disable" => %{"password" => password, "code" => Totp.code(secret, System.os_time(:second))}
      })
    end

    for _ <- 1..5, do: assert(disable.(@wrong) =~ "Invalid password.")

    assert disable.(@password) =~ @refused
    assert TwoFactor.enabled?(Repo.get!(Account, account.id))
  end
end
