defmodule BezgelorProtocol.Inactivity do
  @moduledoc """
  Logs out a player who has done nothing for a while (`ConnectionLimits`: `inactivity_warning_ms`, `inactivity_logout_ms`).

  The client shows "You lost connection with the server due to inactivity." for ServerForceKick's reason 7, so retail had
  such a logout. When it came is not known: the times are ours (docs/design/designed-values.md, "Network and session").

  `note/1` is told every message the client sends (`BezgelorProtocol.RateLimit.dispatch/4`, so the one inside a wrapper),
  and all of them count as something the player did, except those the client sends by itself (`automatic?/1`): two
  recordings of a character standing still for 30 minutes held these and no other. A message this server does not know
  is not told to `note/1`. The time is kept in the connection's process dictionary, since a handler that ends in an
  error gives no session back.

  `check/2` says what to do now, and when to ask again. A player who waits in a dungeon or PvP queue is not logged out:
  the queue counts as something they do, for as long as it lasts. The same goes for the character screens and for
  loading.
  """

  alias BezgelorProtocol.ConnectionLimits

  @last :bezgelor_last_input
  @warned :bezgelor_inactivity_warned

  @automatic [
    :client_statistics_watchdog,
    :client_statistics_connection,
    :client_statistics_gfx,
    :client_statistics_framerate,
    :client_pregame_keep_alive,
    # After about 5 minutes without input the client marks the player as away by itself.
    :client_friendship_set_auto_response_message,
    :client_friendship_account_personal_presence_change
  ]
  # The message inside is told by its own name.
  @wrappers [:client_encrypted, :client_packed, :client_packed_world]

  @doc "Does the client send this message without the player doing anything?"
  @spec automatic?(atom()) :: boolean()
  def automatic?(opcode), do: opcode in @automatic

  @doc "The client sent `opcode`."
  @spec note(atom()) :: :ok
  def note(opcode) when opcode in @wrappers or opcode in @automatic, do: :ok
  def note(opcode), do: stamp(opcode)

  @doc "How long after the connection's start `check/2` is asked first."
  @spec first_check_ms() :: pos_integer()
  def first_check_ms, do: warning_ms()

  @doc """
  What to do with the player of the calling connection: `{:wait, ms}` and `{:warn, line, ms}` ask again after `ms`;
  `{:logout, idle_ms, opcode}` names the last message that counted. `in_world?` is false at the character screens;
  `queued?` is asked only when the player has been idle long enough to matter.
  """
  @spec check(boolean(), (-> boolean())) ::
          {:wait, pos_integer()}
          | {:warn, String.t(), pos_integer()}
          | {:logout, non_neg_integer(), atom()}
  def check(in_world?, queued?) do
    {last, opcode} = Process.get(@last) || begin_now()
    now = now()
    idle = now - last
    warned = Process.get(@warned)
    grace = max(logout_ms() - warning_ms(), 1)

    cond do
      not in_world? ->
        stamp(:not_in_world)
        {:wait, warning_ms()}

      idle < warning_ms() ->
        {:wait, warning_ms() - idle}

      queued?.() ->
        stamp(:in_queue)
        {:wait, warning_ms()}

      # (a warning given before the last input belongs to an earlier pause)
      warned == nil or warned < last ->
        Process.put(@warned, now)
        {:warn, line(idle, grace), grace}

      now - warned < grace ->
        {:wait, grace - (now - warned)}

      true ->
        {:logout, idle, opcode}
    end
  end

  @doc "The line a player reads before the logout."
  @spec line(non_neg_integer(), non_neg_integer()) :: String.t()
  def line(idle_ms, left_ms),
    do:
      "You have been inactive for #{minutes(idle_ms)}. You will be logged out in #{minutes(left_ms)}."

  defp minutes(ms) do
    case max(round(ms / 60_000), 1) do
      1 -> "1 minute"
      n -> "#{n} minutes"
    end
  end

  defp begin_now do
    stamp(:connected)
    Process.get(@last)
  end

  defp stamp(opcode) do
    Process.put(@last, {now(), opcode})
    :ok
  end

  defp now, do: System.monotonic_time(:millisecond)
  defp warning_ms, do: ConnectionLimits.get(:game, :inactivity_warning_ms)
  defp logout_ms, do: ConnectionLimits.get(:game, :inactivity_logout_ms)
end
