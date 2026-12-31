defmodule BezgelorPortal.RuntimeConfigTest do
  @moduledoc """
  config/runtime.exs as a production release reads it (deploy/env.example lists the variables):
  the game servers' addresses and ports, the Resend mailer, and the refusals that stop a
  misconfigured server from starting.
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  @runtime Path.expand("../../../../config/runtime.exs", __DIR__)

  @base %{
    "DATABASE_URL" => "ecto://u:p@127.0.0.1:5432/bezgelor",
    "SECRET_KEY_BASE" => String.duplicate("s", 64),
    "CLOAK_KEY" => Base.encode64(:binary.copy(<<1>>, 32)),
    "PHX_HOST" => "bezgelor.example",
    "WORLD_PUBLIC_ADDRESS" => "203.0.113.7",
    "RESEND_API_KEY" => "re_test"
  }

  @optional ~w(PHX_IP API_IP API_PORT AUTH_PORT REALM_PORT WORLD_PORT REALM_NAME REALM_ID
               START_AUTH START_REALM CHAT_LOG_RETENTION_DAYS REALM_HANDOFF_SECRET HANDOFF_REALMS
               HANDOFF_LISTEN HANDOFF_URL GRAFANA_PATH SESSION_COOKIE_SECURE
               BOTS BOTS_PORT BOTS_EXTERNAL BOTS_MAX BOTS_PER_PERSON BOTS_TOKEN_DAYS
               DISCORD_CLIENT_ID DISCORD_CLIENT_SECRET
               RUN_FEED_KEY RUN_FEED_DATABASE_URL RUN_FEED_LISTEN RUN_FEED_START RUN_FEED_WORLD_BOSSES RUN_FEED_VIEWER)

  setup do
    names = Map.keys(@base) ++ @optional
    saved = Map.new(names, &{&1, System.get_env(&1)})

    on_exit(fn ->
      Enum.each(saved, fn
        {name, nil} -> System.delete_env(name)
        {name, value} -> System.put_env(name, value)
      end)
    end)

    Enum.each(@optional, &System.delete_env/1)
    :ok
  end

  defp read(env) do
    Enum.each(env, fn
      {name, nil} -> System.delete_env(name)
      {name, value} -> System.put_env(name, value)
    end)

    Config.Reader.read!(@runtime, env: :prod)
  end

  test "production reads the game servers, health API and mailer from the environment" do
    config =
      read(
        Map.merge(@base, %{
          "PHX_IP" => "127.0.0.1",
          "API_IP" => "127.0.0.1",
          "WORLD_PORT" => "24001",
          "REALM_NAME" => "Test Realm"
        })
      )

    assert config[:bezgelor_world][:public_address] == "203.0.113.7"
    assert config[:bezgelor_world][:port] == 24001
    assert config[:bezgelor_auth][:port] == 6600
    assert config[:bezgelor_realm][:port] == 23115
    assert config[:bezgelor_realm][:realm_name] == "Test Realm"
    assert config[:bezgelor_api][:ip] == {127, 0, 0, 1}
    assert config[:bezgelor_api][:port] == 4002
    assert config[:bezgelor_portal][BezgelorPortalWeb.Endpoint][:http][:ip] == {127, 0, 0, 1}
    assert config[:bezgelor_portal][BezgelorPortal.Mailer][:api_key] == "re_test"
  end

  test "bots run only where BOTS is on, and Bot Link is this host's unless said otherwise" do
    assert read(@base)[:bezgelor_bots] == nil
    on = read(Map.merge(@base, %{"BOTS" => "on"}))[:bezgelor_bots]
    assert on[:enabled]
    assert on[:link] == %{port: 4510, external: false}
    assert on[:limits] == %{}

    set = %{"BOTS" => "on", "BOTS_PORT" => "4600", "BOTS_EXTERNAL" => "on", "BOTS_MAX" => "50", "BOTS_PER_PERSON" => "0"}
    bots = read(Map.merge(@base, set))[:bezgelor_bots]
    assert bots[:link] == %{port: 4600, external: true}
    assert bots[:limits] == %{total: 50, per_owner: 0}
    days = read(Map.merge(@base, %{"BOTS" => "on", "BOTS_TOKEN_DAYS" => "7"}))
    assert days[:bezgelor_db][:bot_token_days] == 7

    for wrong <- ~w(0 366 soon) do
      assert_raise RuntimeError, ~r/BOTS_TOKEN_DAYS/, fn ->
        read(Map.merge(@base, %{"BOTS" => "on", "BOTS_TOKEN_DAYS" => wrong}))
      end
    end

    assert_raise RuntimeError, ~r/BOTS_MAX/, fn -> read(Map.merge(@base, %{"BOTS" => "on", "BOTS_MAX" => "many"})) end
  end

  test "an instance can leave the login and realm servers to another one" do
    on = read(@base)
    assert on[:bezgelor_auth][:start_server] == true
    assert on[:bezgelor_realm][:start_server] == true

    off = read(Map.merge(@base, %{"START_AUTH" => "off", "START_REALM" => "false"}))
    assert off[:bezgelor_auth][:start_server] == false
    assert off[:bezgelor_realm][:start_server] == false
    # The world server is not switched by these.
    refute Keyword.has_key?(off[:bezgelor_world], :start_server)

    half = read(Map.merge(@base, %{"START_AUTH" => "on", "START_REALM" => "0"}))
    assert half[:bezgelor_auth][:start_server] == true
    assert half[:bezgelor_realm][:start_server] == false
  end

  test "production refuses to start without a usable world address or mail key" do
    assert_raise RuntimeError, ~r/WORLD_PUBLIC_ADDRESS is missing/, fn ->
      read(Map.put(@base, "WORLD_PUBLIC_ADDRESS", nil))
    end

    assert_raise RuntimeError, ~r/must be an IPv4 address/, fn ->
      read(Map.put(@base, "WORLD_PUBLIC_ADDRESS", "play.bezgelor.example"))
    end

    assert_raise RuntimeError, ~r/RESEND_API_KEY is missing/, fn ->
      read(Map.put(@base, "RESEND_API_KEY", nil))
    end

    # An empty value is missing too: it would start a server whose mail fails without a word.
    assert_raise RuntimeError, ~r/RESEND_API_KEY is missing/, fn ->
      read(Map.put(@base, "RESEND_API_KEY", ""))
    end

    assert_raise RuntimeError, ~r/SECRET_KEY_BASE is missing/, fn ->
      read(Map.put(@base, "SECRET_KEY_BASE", " "))
    end

    assert_raise RuntimeError, ~r/DATABASE_URL environment variable is missing/, fn ->
      read(Map.put(@base, "DATABASE_URL", ""))
    end

    assert_raise RuntimeError, ~r/WORLD_PORT is not a port number/, fn ->
      read(Map.put(@base, "WORLD_PORT", "70000"))
    end
  end

  test "the realm handoff is off unless REALM_HANDOFF_SECRET is set" do
    refute Keyword.has_key?(read(@base)[:bezgelor_protocol] || [], :handoff)

    secret = String.duplicate("h", 64)
    live = read(Map.merge(@base, %{"REALM_HANDOFF_SECRET" => secret, "HANDOFF_REALMS" => "2, 3"}))
    live = live[:bezgelor_protocol][:handoff]

    assert live[:secret] == secret
    assert live[:realms] == [2, 3]
    assert live[:listen] == {{127, 0, 0, 1}, 4003}
    assert live[:url] == nil
    # The return tickets' key comes from SECRET_KEY_BASE, which the test world never has.
    assert byte_size(live[:ticket_key]) == 32
    refute live[:ticket_key] == secret

    test_world =
      read(
        Map.merge(@base, %{
          "REALM_HANDOFF_SECRET" => secret,
          "HANDOFF_REALMS" => nil,
          "HANDOFF_URL" => "http://10.0.0.1:4003/",
          "HANDOFF_LISTEN" => "10.0.0.1:4100"
        })
      )[:bezgelor_protocol][:handoff]

    assert test_world[:url] == "http://10.0.0.1:4003"
    assert test_world[:listen] == {{10, 0, 0, 1}, 4100}
    assert test_world[:realms] == []

    assert_raise RuntimeError, ~r/at least 32 characters/, fn ->
      read(Map.put(@base, "REALM_HANDOFF_SECRET", "short"))
    end

    assert_raise RuntimeError, ~r/HANDOFF_URL is http/, fn ->
      read(Map.merge(@base, %{"REALM_HANDOFF_SECRET" => secret, "HANDOFF_URL" => "http://10.0.0.1:4003/internal"}))
    end

    assert_raise RuntimeError, ~r/HANDOFF_LISTEN is ADDRESS:PORT/, fn ->
      read(Map.merge(@base, %{"REALM_HANDOFF_SECRET" => secret, "HANDOFF_LISTEN" => "4003"}))
    end

    assert_raise RuntimeError, ~r/HANDOFF_REALMS holds realm ids/, fn ->
      read(Map.merge(@base, %{"REALM_HANDOFF_SECRET" => secret, "HANDOFF_LISTEN" => nil, "HANDOFF_REALMS" => "two"}))
    end
  end

  test "the feed of runs is off unless its key and its database are set, together" do
    refute Keyword.has_key?(read(@base)[:bezgelor_runs] || [], :key)
    on = %{"RUN_FEED_KEY" => "feed_" <> String.duplicate("k", 32), "RUN_FEED_DATABASE_URL" => "ecto://u:p@127.0.0.1:5432/runs"}
    runs = read(Map.merge(@base, on))[:bezgelor_runs]
    assert runs[:key] == on["RUN_FEED_KEY"]
    assert runs[Bezgelor.Runs.Repo][:url] == on["RUN_FEED_DATABASE_URL"]
    assert {runs[:listen], runs[:start_at], runs[:world_bosses]} == {{{127, 0, 0, 1}, 4005}, nil, true}
    assert runs[:viewer] == nil

    more = %{"RUN_FEED_LISTEN" => "[::1]:4100", "RUN_FEED_START" => "2027-01-20T18:00:00Z", "RUN_FEED_WORLD_BOSSES" => "0",
             "RUN_FEED_VIEWER" => "https://viewer.example/{kind}/{id}"}
    runs = @base |> Map.merge(on) |> Map.merge(more) |> read() |> Keyword.fetch!(:bezgelor_runs)
    assert {runs[:listen], runs[:start_at], runs[:world_bosses]} == {{{0, 0, 0, 0, 0, 0, 0, 1}, 4100}, ~U[2027-01-20 18:00:00Z], false}
    assert runs[:viewer] == more["RUN_FEED_VIEWER"]

    none = Map.new(Map.merge(on, more), fn {name, _} -> {name, nil} end)

    for {wrong, message} <- [
          {%{"RUN_FEED_DATABASE_URL" => nil}, ~r/together or not at all/},
          {%{"RUN_FEED_KEY" => nil}, ~r/together or not at all/},
          {%{"RUN_FEED_KEY" => "short"}, ~r/at least 24/},
          {%{"RUN_FEED_DATABASE_URL" => @base["DATABASE_URL"]}, ~r/must not be the main database/},
          {%{"RUN_FEED_LISTEN" => "4005"}, ~r/ADDRESS:PORT/},
          {%{"RUN_FEED_START" => "tomorrow"}, ~r/a moment like/}
        ] do
      assert_raise RuntimeError, message, fn -> @base |> Map.merge(none) |> Map.merge(on) |> Map.merge(wrong) |> read() end
    end
  end

  test "production refuses to start without a website host name" do
    assert_raise RuntimeError, ~r/PHX_HOST is missing/, fn ->
      read(Map.put(@base, "PHX_HOST", nil))
    end

    assert_raise RuntimeError, ~r/PHX_HOST is missing/, fn ->
      read(Map.put(@base, "PHX_HOST", "   "))
    end

    config = read(Map.put(@base, "PHX_HOST", "bezgelor.com"))
    assert config[:bezgelor_portal][BezgelorPortalWeb.Endpoint][:url][:host] == "bezgelor.com"
  end

  test "Discord account linking is on with both DISCORD_CLIENT_ID and DISCORD_CLIENT_SECRET" do
    assert read(@base)[:bezgelor_portal][:discord_oauth] == nil

    config =
      read(Map.merge(@base, %{"DISCORD_CLIENT_ID" => "1234", "DISCORD_CLIENT_SECRET" => "secret"}))

    assert config[:bezgelor_portal][:discord_oauth] == [client_id: "1234", client_secret: "secret"]

    for half <- [
          %{"DISCORD_CLIENT_ID" => "1234", "DISCORD_CLIENT_SECRET" => nil},
          %{"DISCORD_CLIENT_ID" => nil, "DISCORD_CLIENT_SECRET" => "secret"}
        ] do
      assert_raise RuntimeError, ~r/set together or not at all/, fn ->
        read(Map.merge(@base, half))
      end
    end
  end

  test "CHAT_LOG_RETENTION_DAYS from the environment, read when the release starts" do
    # config/config.exs gives the default (7) at build time; the server's value wins here.
    assert read(@base)[:bezgelor_world][:chat_log_retention_days] == nil

    assert read(Map.put(@base, "CHAT_LOG_RETENTION_DAYS", "30"))[:bezgelor_world][
             :chat_log_retention_days
           ] == 30

    assert read(Map.put(@base, "CHAT_LOG_RETENTION_DAYS", "0"))[:bezgelor_world][
             :chat_log_retention_days
           ] == 0

    assert_raise RuntimeError, ~r/CHAT_LOG_RETENTION_DAYS is not a whole number/, fn ->
      read(Map.put(@base, "CHAT_LOG_RETENTION_DAYS", "-1"))
    end

    assert_raise RuntimeError, ~r/CHAT_LOG_RETENTION_DAYS is not a whole number/, fn ->
      read(Map.put(@base, "CHAT_LOG_RETENTION_DAYS", "a week"))
    end
  end

  test "GRAFANA_PATH: the admin sidebar's Grafana link, a path on this website" do
    assert read(@base)[:bezgelor_portal][:grafana_path] == nil
    assert read(Map.put(@base, "GRAFANA_PATH", ""))[:bezgelor_portal][:grafana_path] == nil

    assert read(Map.put(@base, "GRAFANA_PATH", "/admin/grafana/"))[:bezgelor_portal][
             :grafana_path
           ] == "/admin/grafana/"

    for value <- ["https://grafana.example/", "//grafana.example/", "admin/grafana"] do
      assert_raise RuntimeError, ~r/GRAFANA_PATH is not a path on this website/, fn ->
        read(Map.put(@base, "GRAFANA_PATH", value))
      end
    end
  end

  test "SESSION_COOKIE_SECURE: unset follows the request's scheme, or forced on or off" do
    assert read(@base)[:bezgelor_portal][:session_cookie_secure] == nil

    assert read(Map.put(@base, "SESSION_COOKIE_SECURE", "true"))[:bezgelor_portal][
             :session_cookie_secure
           ] == true

    assert read(Map.put(@base, "SESSION_COOKIE_SECURE", "false"))[:bezgelor_portal][
             :session_cookie_secure
           ] == false

    assert_raise RuntimeError, ~r/SESSION_COOKIE_SECURE is not true or false/, fn ->
      read(Map.put(@base, "SESSION_COOKIE_SECURE", "sometimes"))
    end
  end
end
