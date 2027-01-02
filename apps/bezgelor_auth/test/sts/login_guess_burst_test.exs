defmodule BezgelorAuth.Sts.LoginGuessBurstTest do
  @moduledoc """
  The lockout of `BezgelorAuth.LoginThrottle` holds at KeyData, where the password is checked, for
  every login and in whatever order the messages come: the allowance is the same. Whoever has the
  right password is not refused for the tries of others being checked at the same moment.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database
  @moduletag :capture_log

  alias BezgelorAuth.LoginThrottle
  alias BezgelorAuth.Test.StsClient
  alias BezgelorCrypto.SRP6
  alias BezgelorDb.Accounts

  @password "hunter22"
  # As many connections as one address may hold on a real server; the tests' configuration allows more.
  @per_address 32

  setup do
    saved = Application.get_env(:bezgelor_protocol, :connection_limits, [])

    Application.put_env(
      :bezgelor_protocol,
      :connection_limits,
      Keyword.put(saved, :sts, max_per_ip: @per_address)
    )

    on_exit(fn -> Application.put_env(:bezgelor_protocol, :connection_limits, saved) end)

    {ref, port} = StsClient.start_listener()
    on_exit(fn -> :ranch.stop_listener(ref) end)
    %{port: port, from: fresh_address()}
  end

  defp fresh_address do
    n = System.unique_integer([:positive])
    {127, rem(div(n, 250), 250) + 1, rem(n, 250) + 2, 78}
  end

  defp account do
    email = "burst#{System.unique_integer([:positive])}@test.local"
    {:ok, _} = Accounts.create_account(email, @password)
    email
  end

  # A connection that has sent LoginStart and holds the server's answer: one password away from
  # a verdict.
  defp begun(port, from, email) do
    {c, 200, salt, b} = port |> StsClient.connect(from: from) |> StsClient.login_start(email)
    fn password -> elem(StsClient.key_data(c, email, password, salt, b), 1) end
  end

  test "a login begun before the account's lockout is refused after it, even with the right password",
       %{port: port, from: from} do
    email = account()
    logins = for _ <- 1..6, do: begun(port, from, email)
    {wrong, [last]} = Enum.split(logins, 5)
    for try <- wrong, do: assert(try.("wrong-password") == 401)
    assert LoginThrottle.check(nil, email) == {:error, :throttled}

    assert last.(@password) == 401,
           "the account was locked out, and the 6th password was still checked and accepted"
  end

  test "a login begun before the address's lockout is refused after it", %{port: port, from: from} do
    email = account()
    last = begun(port, from, email)

    for _ <- 1..5 do
      other = account()
      for _ <- 1..4, do: assert(begun(port, from, other).("wrong-password") == 401)
    end

    assert LoginThrottle.check(from, nil) == {:error, :throttled}

    assert last.(@password) == 401,
           "the address was locked out, and its next password was still checked and accepted"
  end

  test "a burst from one address gets no more than the allowance", %{port: port, from: from} do
    n = checked(port, List.duplicate(from, @per_address), account())

    assert n == LoginThrottle.limits()[:account_free],
           "#{n} passwords checked of #{@per_address} sent at once"
  end

  test "a burst from many addresses gets no more than the allowance", %{port: port} do
    # Ten: both ends of each connection are open files of this process, and 1024 is a usual limit.
    from = for _ <- 1..10, address = fresh_address(), _ <- 1..@per_address, do: address
    n = checked(port, from, account())

    assert n == LoginThrottle.limits()[:account_free],
           "#{n} passwords checked of #{length(from)} sent at once"
  end

  describe "what the lockout still allows" do
    setup do
      saved = Application.get_env(:bezgelor_auth, :login_throttle, [])
      short = [base_ms: 200, account_max_ms: 1_000, ip_max_ms: 1_000]
      Application.put_env(:bezgelor_auth, :login_throttle, Keyword.merge(saved, short))
      on_exit(fn -> Application.put_env(:bezgelor_auth, :login_throttle, saved) end)
    end

    test "once the lockout has ended the right password logs in", %{port: port, from: from} do
      email = account()
      for _ <- 1..5, do: assert(begun(port, from, email).("wrong-password") == 401)
      assert LoginThrottle.check(nil, email) == {:error, :throttled}
      Process.sleep(250)

      assert begun(port, from, email).(@password) == 200,
             "the lockout had ended, and the right password was still refused"
    end

    test "once the lockout has ended a burst gets one more try, which locks the account again",
         %{port: port, from: from} do
      email = account()
      for _ <- 1..5, do: assert(begun(port, from, email).("wrong-password") == 401)
      Process.sleep(250)
      assert checked(port, List.duplicate(from, 20), email) == 1
      assert LoginThrottle.check(nil, email) == {:error, :throttled}
    end

    test "good logins neither lock their address nor keep its old refusals alive", %{from: from} do
      limits = Application.get_env(:bezgelor_auth, :login_throttle)
      Application.put_env(:bezgelor_auth, :login_throttle, Keyword.put(limits, :window_ms, 2_000))

      for i <- 1..19, do: LoginThrottle.failed(from, "other#{i}@test.local")

      for _ <- 1..5 do
        Process.sleep(450)
        {:ok, attempt} = LoginThrottle.reserve(from, "good@test.local")
        :ok = LoginThrottle.complete(attempt, :accepted)
      end

      LoginThrottle.failed(from, "other@test.local")
      assert LoginThrottle.check(from, nil) == :ok, "refusals older than the window were counted"
    end

    test "good logins sent at once all succeed, whatever the address has left", %{port: port} do
      emails = for _ <- 1..@per_address, do: account()

      for refusals <- [0, 15, 19], from = fresh_address() do
        for i <- 1..refusals//1, do: LoginThrottle.failed(from, "other#{i}@test.local")
        logins = for email <- emails, do: begun(port, from, email)
        assert at_once(logins, @password) == List.duplicate(200, @per_address)
      end
    end

    test "the right password of an account that may not log in yet is no refusal",
         %{port: port, from: from} do
      email = "burst#{System.unique_integer([:positive])}@test.local"
      {:ok, _} = Accounts.register_account(email, @password)

      # More of them than the account has places, on connections that stay open.
      logins = for _ <- 1..7, do: begun(port, from, email)
      assert at_once(logins, @password) == List.duplicate(403, 7)
      assert LoginThrottle.check(from, email) == :ok
      assert idle?()
    end

    test "a KeyData whose A is no public key is refused at once and takes no place",
         %{port: port, from: from} do
      email = account()
      holders = for _ <- 1..5, do: holder(from, email)
      for pid <- holders, do: assert_receive({^pid, {:ok, _}})

      n = SRP6.n()
      # Three to a connection: the third closes it.
      client = StsClient.connect(port, from: from)

      client =
        Enum.reduce([0, n, n + 5], client, fn a, client ->
          {client, 200, _salt, _b} = StsClient.login_start(client, email)
          a = :binary.encode_unsigned(a, :little)
          data = Base.encode64(<<byte_size(a)::little-32, a::binary, 32::little-32, 0::256>>)
          xml = "<Request>\n<KeyData>#{data}</KeyData>\n</Request>\n"

          # It would wait for a place, all five being held, and the client gives up after 5 seconds.
          assert {client, 500, _} = StsClient.request(client, "/Auth/KeyData", xml)
          client
        end)

      assert StsClient.closed?(client)
      Enum.each(holders, &Process.exit(&1, :kill))
      assert idle?()
      assert LoginThrottle.check(from, email) == :ok
    end

    test "an attempt whose connection dies gives its place to the next", %{from: from} do
      email = account()
      holders = for _ <- 1..5, do: holder(from, email)
      for pid <- holders, do: assert_receive({^pid, {:ok, _}})
      waiting = holder(from, email)
      refute_receive {^waiting, _}, 50

      Process.exit(hd(holders), :kill)
      assert_receive {^waiting, {:ok, _}}

      # One that dies while it waits holds nothing up either.
      gone = holder(from, email)
      refute_receive {^gone, _}, 50
      Enum.each([gone, waiting | holders], &Process.exit(&1, :kill))
      assert idle?(), "attempts of dead connections were still held after 2 seconds"
      assert LoginThrottle.check(from, email) == :ok
    end
  end

  # A process that asks for an attempt, reports the answer and keeps the attempt.
  defp holder(from, email) do
    test = self()

    spawn(fn ->
      send(test, {self(), LoginThrottle.reserve(from, email)})
      Process.sleep(:infinity)
    end)
  end

  defp idle?(tries \\ 100) do
    cond do
      :sys.get_state(LoginThrottle) == %{attempts: %{}, in_flight: %{}, waiting: %{}} -> true
      tries == 0 -> false
      true -> Process.sleep(20) && idle?(tries - 1)
    end
  end

  # The replies to a password sent on every one of these begun logins at the same moment.
  defp at_once(logins, password) do
    logins
    |> Enum.map(fn try -> Task.async(fn -> try.(password) end) end)
    |> Task.await_many(20_000)
  end

  # How many wrong passwords the server checked when all are sent at once (each one checked is a
  # session_login_failed event with the reason bad_password).
  defp checked(port, addresses, email) do
    logins = for from <- addresses, do: begun(port, from, email)
    before = counted()

    at_once(logins, "wrong-password")
    counted() - before
  end

  defp counted, do: :counters.get(:persistent_term.get(__MODULE__), 1)

  setup do
    counter = :counters.new(1, [])
    :persistent_term.put(__MODULE__, counter)
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      [:bezgelor, :session, :login_failed],
      fn _, _, meta, _ ->
        if meta[:reason] == :bad_password, do: :counters.add(counter, 1, 1)
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end
end
