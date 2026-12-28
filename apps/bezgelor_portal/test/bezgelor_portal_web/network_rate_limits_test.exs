defmodule BezgelorPortalWeb.NetworkRateLimitsTest do
  @moduledoc """
  The website's per-address limits count an IPv6 client by its /64 network: one household or host
  usually holds a whole /64, so counting each address was no limit at all. Sign-up also has a
  site-wide cap per hour, against mass account creation from many addresses.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias BezgelorDb.Accounts
  alias BezgelorPortalWeb.ClientIp

  @loopback %{address: {127, 0, 0, 1}, port: 4000, ssl_cert: nil}
  @password "hunter22hunter"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    Hammer.delete_buckets("registration:all")
    on_exit(fn -> Hammer.delete_buckets("registration:all") end)
    :ok
  end

  defp conn_from(ip) do
    build_conn()
    |> Map.put(:remote_ip, {127, 0, 0, 1})
    |> Plug.Conn.put_req_header("x-forwarded-for", ip)
  end

  # A fresh /64 of the documentation prefix for each test, so the buckets never meet.
  defp network do
    n = System.unique_integer([:positive])

    "2001:db8:#{Integer.to_string(rem(div(n, 65_536), 65_536), 16)}:#{Integer.to_string(rem(n, 65_536), 16)}"
  end

  # An IPv4 visitor address of its own (in 100.64.0.0/10, which no other test uses).
  defp ipv4 do
    n = System.unique_integer([:positive])
    "100.#{64 + rem(div(n, 65_536), 64)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"
  end

  defp register_from(ip, params \\ %{}) do
    {:ok, view, _html} = live(conn_from(ip), "/register")

    render_submit(view, "register", %{
      "registration" =>
        Map.merge(
          %{
            "email" => "",
            "password" => "",
            "password_confirmation" => "",
            "terms_accepted" => "false"
          },
          params
        )
    })
  end

  describe "rate_limit_key/2" do
    test "an IPv6 client counts as its /64, an IPv4 client as its address" do
      assert ClientIp.rate_limit_key(@loopback, [{"x-forwarded-for", "2001:db8:1:2:aaaa::1"}]) ==
               "2001:db8:1:2::/64"

      assert ClientIp.rate_limit_key(@loopback, [{"x-forwarded-for", "2001:db8:1:2:bbbb::9"}]) ==
               "2001:db8:1:2::/64"

      assert ClientIp.rate_limit_key(@loopback, [{"x-forwarded-for", "203.0.113.7"}]) ==
               "203.0.113.7"

      assert ClientIp.rate_limit_key(@loopback, [{"x-forwarded-for", "::ffff:203.0.113.7"}]) ==
               "203.0.113.7"

      assert ClientIp.rate_limit_key(nil, nil) == "unknown"
    end

    test "the address itself is still there for anything that is not a rate limit" do
      assert ClientIp.from_connect_info(@loopback, [{"x-forwarded-for", "2001:db8::1"}]) ==
               "2001:db8::1"
    end
  end

  defp email, do: "cap#{System.unique_integer([:positive])}@example.invalid"

  defp valid(email) do
    %{
      "email" => email,
      "password" => @password,
      "password_confirmation" => @password,
      "terms_accepted" => "true"
    }
  end

  defp sign_up(ip) do
    email = email()
    {email, register_from(ip, valid(email))}
  end

  defp configure(key, value) do
    previous = Application.fetch_env(:bezgelor_portal, key)
    Application.put_env(:bezgelor_portal, key, value)

    on_exit(fn ->
      case previous do
        {:ok, old} -> Application.put_env(:bezgelor_portal, key, old)
        :error -> Application.delete_env(:bezgelor_portal, key)
      end
    end)
  end

  test "thirty form mistakes leave the first valid sign-up free" do
    configure(:rate_limits, signup_global: {1, 3_600_000})
    {:ok, view, _} = live(conn_from(ipv4()), "/register")
    email = email()
    good = valid(email)

    for _ <- 1..10,
        mistake <- [
          Map.put(good, "password_confirmation", "different"),
          Map.merge(good, %{
            "password" => "12345678901234567",
            "password_confirmation" => "12345678901234567"
          }),
          Map.delete(good, "terms_accepted")
        ] do
      render_submit(view, "register", %{"registration" => mistake})
    end

    refute Accounts.get_by_email(email)
    render_submit(view, "register", %{"registration" => good})
    assert Accounts.get_by_email(email)
    assert_redirect(view, "/login")
  end

  test "an existing address has the same reply and counts against both limits" do
    configure(:rate_limits, signup: {2, 3_600_000}, signup_global: {2, 3_600_000})
    ip = ipv4()
    address = email()

    replies =
      for _ <- 1..2 do
        {:ok, view, _} = live(conn_from(ip), "/register")
        render_submit(view, "register", %{"registration" => valid(address)})
        assert_redirect(view, "/login")
      end

    assert [first, second] = replies
    assert first == second
    assert Accounts.get_by_email(address)
    assert register_from(ip, valid(email())) =~ "sign-ups from your network"
    assert register_from(ipv4(), valid(email())) =~ "Sign-up is very busy"
  end

  describe "per /64" do
    test "twenty valid sign-ups share one network allowance and a refusal leaves room for another network" do
      configure(:rate_limits, signup_global: {21, 3_600_000})
      configure(:discord_invite_url, nil)
      net = network()

      for _ <- 1..20 do
        {address, _} = sign_up(net <> "::a")
        assert Accounts.get_by_email(address)
      end

      {blocked, html} = sign_up(net <> "::b")
      assert html =~ "sign-ups from your network"
      assert html =~ ~s(value="#{blocked}")
      refute html =~ "ask us on Discord"
      refute Accounts.get_by_email(blocked)

      {other, _} = sign_up(network() <> "::a")
      assert Accounts.get_by_email(other)

      {full, html} = sign_up(network() <> "::b")
      assert html =~ "Sign-up is very busy"
      assert html =~ ~s(value="#{full}")
      refute Accounts.get_by_email(full)
    end

    test "each refusal logs only its limit and the support link uses the configured invite" do
      configure(:rate_limits, signup: {1, 3_600_000}, signup_global: {1, 3_600_000})
      configure(:discord_invite_url, "https://example.invalid/help")
      ip = ipv4()
      {accepted, _} = sign_up(ip)
      assert Accounts.get_by_email(accepted)
      level = Logger.level()
      on_exit(fn -> Logger.configure(level: level) end)
      Logger.configure(level: :info)

      log =
        capture_log([level: :info, format: "$level $message\n"], fn ->
          {_, html} = sign_up(ip)
          assert html =~ "sign-ups from your network"
          assert html =~ ~s(href="https://example.invalid/help")
          {_, html} = sign_up(ipv4())
          assert html =~ "Sign-up is very busy"
        end)

      assert Enum.filter(String.split(log, "\n"), &String.contains?(&1, "Sign-up refused")) ==
               ["info Sign-up refused by address limit", "info Sign-up refused by site limit"]
    end

    test "sign-in: two addresses of one /64 share the limit" do
      net = network()

      login = fn ip ->
        {:ok, view, _html} = live(conn_from(ip), "/login")
        email = "nobody#{System.unique_integer([:positive])}@example.invalid"
        render_submit(view, "login", %{"login" => %{"email" => email, "password" => "x"}})
      end

      for i <- 1..10, do: refute(login.(net <> "::#{i}") =~ "Too many sign-in attempts")
      assert login.(net <> "::ff") =~ "Too many sign-in attempts"
    end
  end

  describe "the site-wide sign-up cap" do
    setup do
      configure(:rate_limits, signup_global: {2, 60_000 * 60})
      :ok
    end

    test "over the cap a valid sign-up from a new address is refused and creates no account" do
      {first, _} = sign_up(ipv4())
      {second, _} = sign_up(ipv4())
      assert Accounts.get_by_email(first)
      assert Accounts.get_by_email(second)

      {third, html} = sign_up(ipv4())
      assert html =~ "Sign-up is very busy"
      refute Accounts.get_by_email(third)
    end

    test "attempts that create nothing do not use the cap up" do
      for _ <- 1..3, do: register_from(ipv4())
      {email, _html} = sign_up(ipv4())
      assert Accounts.get_by_email(email)
    end
  end
end
