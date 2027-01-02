defmodule BezgelorAuth.LoginThrottle do
  @moduledoc """
  Counts refused passwords per account and per client address, and locks a key out for a while
  once it has too many: the limit on password guessing at the game login (STS) and on the website.

  * **Keys.** An account is counted by its email in lower case, whether or not an account has
    that email (so a lockout says nothing about which addresses are registered). A client is
    counted by its IPv4 address, or by the /64 network of an IPv6 address (one household or
    host usually has a whole /64; `ip_key/1`).
  * **Lockout.** The `free`-th refusal in a row locks the key out for `base_ms`, and each one
    after that for twice as long as the one before, up to `max_ms` (`lockout_ms/2`). A locked key is
    refused before any password work, and refusals while locked are not counted, so a lockout
    never grows past the cap; it ends on its own. The count goes back to zero once `window_ms`
    has passed since the last refusal and since the lockout ended, or when the account's
    password is accepted (the address's count stays).
  * **Why both.** The account count stops many addresses guessing one account's password; the
    cap keeps an attacker who knows a player's email from locking them out for long (at most
    `max_ms` after the attacker stops). The address count stops one address trying a password
    over many accounts; its allowance is larger, since a household or a NAT shares an address.

  * **Attempts in flight.** `check/2` is asked at LoginStart and `reserve/2` at KeyData, where the
    password is checked. `reserve/2` has passwords checked as if one came after another: no more
    at a time than the key has refusals left, the others wait for their turn, and all that still
    wait when the key locks are refused.

  The limits are `config :bezgelor_auth, :login_throttle` (`limits/0`; see
  docs/design/designed-values.md, "Account security: password guessing").

  Reads are straight from ETS; writes go through this process, so parallel refusals are all
  counted. The table is swept every minute.
  """

  use GenServer

  @table __MODULE__
  @sweep_ms 60_000

  @defaults [
    window_ms: 15 * 60_000,
    base_ms: 60_000,
    account_free: 5,
    account_max_ms: 15 * 60_000,
    ip_free: 20,
    ip_max_ms: 60 * 60_000,
    connection_failures: 3
  ]

  @doc "The limits: the defaults above with `config :bezgelor_auth, :login_throttle` over them."
  @spec limits() :: keyword()
  def limits,
    do: Keyword.merge(@defaults, Application.get_env(:bezgelor_auth, :login_throttle, []))

  @doc "How many refused proofs one STS connection may have before it is closed."
  @spec connection_failures() :: pos_integer()
  def connection_failures, do: limits()[:connection_failures]

  def start_link(_opts), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc """
  `:ok`, or `{:error, :throttled}` when the account (an email) or the client address is locked
  out. Either may be nil.
  """
  @spec check(term(), String.t() | nil) :: :ok | {:error, :throttled}
  def check(ip, email) do
    now = now()

    if Enum.any?(keys(ip, email), &locked?(&1, now)), do: {:error, :throttled}, else: :ok
  end

  @doc "Count a refused password for the account (an email) and the client address."
  @spec failed(term(), String.t() | nil) :: :ok
  def failed(ip, email), do: GenServer.call(__MODULE__, {:failed, keys(ip, email)})

  @doc """
  Ask to check one password for the account (an email) and the client address: `{:ok, attempt}`,
  to be ended with `complete/2`, or `{:error, :throttled}` when either is locked out. While either
  has as many attempts being checked as it has refusals left (one, once its allowance is used up
  and its lockout has ended), the caller waits until one ends. An attempt whose process dies is
  dropped, uncounted.
  """
  @spec reserve(term(), String.t() | nil) :: {:ok, reference()} | {:error, :throttled}
  def reserve(ip, email),
    do: GenServer.call(__MODULE__, {:reserve, keys(ip, email)}, :infinity)

  @doc """
  End an attempt `reserve/2` allowed. `:refused`: a wrong password, counted for the account and the
  address. `:accepted`: the account's count starts again from zero (the address's stays).
  `:uncounted`: no guess (a right password on an account that may not log in, or a server error).
  """
  @spec complete(reference(), :refused | :accepted | :uncounted) :: :ok
  def complete(attempt, outcome) when outcome in [:refused, :accepted, :uncounted],
    do: GenServer.call(__MODULE__, {:complete, attempt, outcome})

  @doc """
  The lockout after `failures` refusals in a row: none below `free`, `base_ms` at `free`, doubled
  per further refusal, at most `max_ms`.
  """
  @spec lockout_ms(non_neg_integer(), keyword()) :: non_neg_integer()
  def lockout_ms(failures, limits) do
    over = failures - limits[:free]

    if over < 0,
      do: 0,
      else: min(limits[:base_ms] * Integer.pow(2, min(over, 30)), limits[:max_ms])
  end

  @doc """
  The key a client address is counted under: the IPv4 address as text, or the /64 network of an
  IPv6 address (`"2001:db8:1:2::/64"`; an IPv4-mapped IPv6 address counts as its IPv4 address).
  Takes a tuple or text; nil (or text that is no address) gives nil, or the text itself.
  """
  @spec ip_key(term()) :: String.t() | nil
  def ip_key(nil), do: nil
  def ip_key({_, _, _, _} = ip), do: ip |> :inet.ntoa() |> to_string()

  def ip_key({0, 0, 0, 0, 0, 0xFFFF, hi, lo}),
    do: ip_key({div(hi, 256), rem(hi, 256), div(lo, 256), rem(lo, 256)})

  def ip_key({a, b, c, d, _, _, _, _}),
    do: to_string(:inet.ntoa({a, b, c, d, 0, 0, 0, 0})) <> "/64"

  def ip_key(text) when is_binary(text) do
    case :inet.parse_address(String.to_charlist(text)) do
      {:ok, ip} -> ip_key(ip)
      {:error, _} -> text
    end
  end

  def ip_key(_), do: nil

  # Server

  @impl true
  def init(_) do
    :ets.new(@table, [:named_table, :set, :protected, read_concurrency: true])
    Process.send_after(self(), :sweep, @sweep_ms)
    # attempts: the keys of each attempt being checked, by the monitor of its process;
    # in_flight: how many of them each key has; waiting: the callers of reserve/2 queued for a
    # place, by the key that has none. A key with a queue always has an attempt in flight, and
    # the end of that attempt serves the queue.
    {:ok, %{attempts: %{}, in_flight: %{}, waiting: %{}}}
  end

  @impl true
  def handle_call({:failed, keys}, _from, state) do
    record_failures(keys)
    {:reply, :ok, state}
  end

  def handle_call({:reserve, keys}, from, state),
    do: {:noreply, answer(decide(keys, state), {from, keys}, state)}

  def handle_call({:complete, attempt, outcome}, _from, state) do
    Process.demonitor(attempt, [:flush])
    {keys, state} = end_attempt(state, attempt)

    case outcome do
      :refused -> record_failures(keys)
      :accepted -> for {:account, _} = key <- keys, do: :ets.delete(@table, key)
      :uncounted -> :ok
    end

    {:reply, :ok, Enum.reduce(keys, state, &serve_queue/2)}
  end

  @impl true
  def handle_info(:sweep, state) do
    now = now()
    window = limits()[:window_ms]
    # {key, failures, last_failure, locked_until}: gone once a window has passed since both.
    :ets.select_delete(@table, [
      {{:_, :_, :"$1", :"$2"}, [{:<, :"$1", now - window}, {:<, :"$2", now - window}], [true]}
    ])

    Process.send_after(self(), :sweep, @sweep_ms)
    {:noreply, state}
  end

  def handle_info({:DOWN, attempt, :process, _pid, _reason}, state) do
    {keys, state} = end_attempt(state, attempt)
    {:noreply, Enum.reduce(keys, state, &serve_queue/2)}
  end

  # What a caller of reserve/2 gets now: a refusal, a wait for the key that has no place left, or
  # its attempt.
  defp decide(keys, state) do
    now = now()
    limits = limits()
    places = Enum.map(keys, &{&1, places(&1, now, limits)})

    if Enum.any?(places, fn {_key, n} -> n == 0 end) do
      :refuse
    else
      case Enum.find(places, fn {key, n} -> Map.get(state.in_flight, key, 0) >= n end) do
        {key, _n} -> {:wait, key}
        nil -> :admit
      end
    end
  end

  defp answer(:refuse, {from, _keys}, state) do
    GenServer.reply(from, {:error, :throttled})
    state
  end

  defp answer({:wait, key}, caller, state) do
    queue = Map.get(state.waiting, key, :queue.new())
    %{state | waiting: Map.put(state.waiting, key, :queue.in(caller, queue))}
  end

  # A caller that died while it waited is told apart by the monitor, which then reports at once.
  defp answer(:admit, {{pid, _tag} = from, keys}, state) do
    attempt = Process.monitor(pid)
    GenServer.reply(from, {:ok, attempt})
    in_flight = Enum.reduce(keys, state.in_flight, &Map.update(&2, &1, 1, fn n -> n + 1 end))
    %{state | attempts: Map.put(state.attempts, attempt, keys), in_flight: in_flight}
  end

  # An attempt of this key has ended: answer those who wait for it, in turn, up to the first who
  # must go on waiting for it.
  defp serve_queue(key, state) do
    with %{^key => queue} <- state.waiting,
         {{:value, {_from, keys} = caller}, rest} = :queue.out(queue),
         decision when decision != {:wait, key} <- decide(keys, state) do
      waiting =
        if :queue.is_empty(rest),
          do: Map.delete(state.waiting, key),
          else: %{state.waiting | key => rest}

      serve_queue(key, answer(decision, caller, %{state | waiting: waiting}))
    else
      _ -> state
    end
  end

  defp end_attempt(state, attempt) do
    {keys, attempts} = Map.pop(state.attempts, attempt, [])

    in_flight =
      Enum.reduce(keys, state.in_flight, fn key, counts ->
        case counts do
          %{^key => n} when n > 1 -> %{counts | key => n - 1}
          _ -> Map.delete(counts, key)
        end
      end)

    {keys, %{state | attempts: attempts, in_flight: in_flight}}
  end

  # How many attempts a key may have in flight: none while it is locked, otherwise the refusals it
  # has left before a lockout, and one once they are used up (its refusal locks the key again).
  defp places(key, now, limits) do
    free = key_limits(key, limits)[:free]

    case :ets.lookup(@table, key) do
      [{^key, failures, last, locked_until}] ->
        cond do
          locked_until > now -> 0
          now - max(last, locked_until) > limits[:window_ms] -> free
          true -> max(free - failures, 1)
        end

      [] ->
        free
    end
  end

  defp record_failures(keys) do
    now = now()
    limits = limits()
    Enum.each(keys, &record_failure(&1, now, limits))
  end

  # A refusal while the key is locked is not counted (the lock never grows past its cap); after
  # `window_ms` without a refusal the count starts again.
  defp record_failure(key, now, limits) do
    # Times are monotonic milliseconds, which can be negative: "not locked" is a lock that ended
    # now, never a fixed sentinel such as 0.
    failures =
      case :ets.lookup(@table, key) do
        [{^key, failures, last, locked_until}] ->
          cond do
            locked_until > now -> :locked
            # Quiet for a window since the last refusal and since the lockout ended.
            now - max(last, locked_until) > limits[:window_ms] -> 1
            true -> failures + 1
          end

        [] ->
          1
      end

    unless failures == :locked do
      lock = lockout_ms(failures, key_limits(key, limits))
      :ets.insert(@table, {key, failures, now, now + lock})
    end
  end

  defp key_limits({:account, _}, l),
    do: [free: l[:account_free], base_ms: l[:base_ms], max_ms: l[:account_max_ms]]

  defp key_limits({:ip, _}, l),
    do: [free: l[:ip_free], base_ms: l[:base_ms], max_ms: l[:ip_max_ms]]

  defp locked?(key, now) do
    case :ets.lookup(@table, key) do
      [{_, _, _, locked_until}] -> locked_until > now
      [] -> false
    end
  end

  defp keys(ip, email) do
    ip_key = ip_key(ip)
    account = if is_binary(email) and email != "", do: email |> String.trim() |> String.downcase()

    Enum.reject([ip_key && {:ip, ip_key}, account && {:account, account}], &is_nil/1)
  end

  defp now, do: System.monotonic_time(:millisecond)
end
