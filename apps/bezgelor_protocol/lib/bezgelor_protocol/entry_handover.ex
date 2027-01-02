defmodule BezgelorProtocol.EntryHandover do
  @moduledoc """
  A character that is selected while another connection still has it: a player who comes back before the server saw
  the old connection drop, or a second client.

  `take_over/4` runs in the new connection, before anything of the character is read and before the account lock is
  taken. It asks the connection that has the character to stand down (`{:stand_down, ...}` in
  `BezgelorProtocol.Connection`): that one finishes the message it is at, takes the character out of the world as a
  logout does (its place, its queued writes) and answers. What the new connection reads and sends its client after
  that is what the old one left behind. Nothing is done in the character's name while the new client loads.

  The old connection's client is told and served no more, but its process stays until the new one is in the world
  (`release/1`) or gives up. The group, the guild and the group finder follow that process, so the character keeps its
  group and its place in a queue or a match, as it does over a loading screen.

  A third login that comes while the second one loads takes over from it in the same way, and the connections that stood
  by for the second stand by for the third (`pass_on/2`).

  Only the new connection waits, `limit_ms/0` at most. One that has not answered by then hangs in a message of its
  client and is ended. For the zone, the group and the queue that is a connection that dropped.

  Then what the account's characters were at is brought to its end (`settle/4`): the unit of a connection that was ended
  leaves its zone, a trade is over, a transaction that was being stored is, and the queued writes of all of them are made.
  A zone that hangs is waited for half a minute (`zone_wait_ms/0`). After that the account's other characters play; the
  one that still stands there does not until that zone has answered or is gone.
  The same goes for a connection that dropped, or left, while its zone did not answer (`Connection.leave_world/2`).
  Only then is the new character read. If that takes too long the choice is refused, and the client says to try again in a
  minute.

  An account plays one of its characters at a time (`sign_out_others/5`). One of another connection that is in the world
  or on a loading screen is signed out as the next is selected: that connection finishes the message it is at, takes its
  character out of the world as a logout does, says so, tells its client and ends. For its group, its queue and its match
  that is a logout. It has the same time to answer, and one that does not ends in the same way.
  """

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Characters, WriteBehind}
  alias BezgelorWorld.{Instances, Trade, WorldManager}
  alias BezgelorWorld.Zone.Instance

  @compile {:no_warn_undefined, [Instances, Trade, WorldManager, Instance]}

  require Logger

  @limit_ms 3_000
  # One that is found once the time is up (a login that came in between) is asked all the same, and has this long.
  @least_ms 1_000
  # What the account's characters were at is waited for this long after the limit.
  @settle_ms 5_000
  # A zone that has not let an ended connection's character go after this long keeps the others of the account waiting for
  # a second at each login.
  @zone_wait_ms 30_000
  @overdue_ms 1_000
  # A connection says that it has the character no more, and its row stays: asked this often, 10 ms apart, then ended.
  @asked 100

  @doc "How long a login waits for the character's other connection, in milliseconds."
  @spec limit_ms() :: pos_integer()
  def limit_ms, do: @limit_ms

  @doc "How long a login waits, after `limit_ms/0`, for what the account's characters were at, in milliseconds."
  @spec settle_ms() :: pos_integer()
  def settle_ms, do: @settle_ms

  @doc """
  How long the zone of a connection that was ended may keep the account's logins waiting for its unit to leave, in
  milliseconds. One that has not let it go by then hangs: it keeps out only the character that stands there, and a login
  of another one asks it for a moment.
  """
  @spec zone_wait_ms() :: pos_integer()
  def zone_wait_ms, do: Application.get_env(:bezgelor_world, :entry_zone_wait_ms, @zone_wait_ms)

  @doc "When a login that begins now stops waiting (monotonic milliseconds)."
  @spec deadline() :: integer()
  def deadline, do: now() + @limit_ms

  @doc """
  Take the character over from the other connections that have it, until `deadline`. Returns those that stand by, with
  the ones that already do (`standing`). None of the others is alive then, whether they had answered or not.
  """
  @spec take_over(integer(), integer(), [pid()], integer(), non_neg_integer()) :: [pid()]
  def take_over(account_id, character_id, standing, deadline, asked \\ 0) do
    case WorldManager.holders(account_id, character_id) -- [self() | standing] do
      [pid | _] ->
        ref = Process.monitor(pid)
        send(pid, {:stand_down, self(), character_id})

        {standing, asked} =
          receive do
            {:standing_by, ^pid, ^character_id, others} ->
              {Enum.uniq([pid | others ++ standing]), 0}

            # It left the character by itself: its row goes in a moment.
            {:not_standing_by, ^pid, ^character_id} when asked < @asked ->
              {pause(standing), asked + 1}

            {:not_standing_by, ^pid, ^character_id} ->
              finish(account_id, character_id, pid, ref)
              {pause(standing), 0}

            {:DOWN, ^ref, :process, ^pid, _reason} ->
              {pause(standing), 0}
          after
            max(deadline - now(), @least_ms) ->
              finish(account_id, character_id, pid, ref)

              # (an answer that crossed with the end: those that stood by for it stand by for this one)
              receive do
                {:standing_by, ^pid, ^character_id, others} -> {Enum.uniq(others ++ standing), 0}
              after
                0 -> {pause(standing), 0}
              end
          end

        Process.demonitor(ref, [:flush])
        take_over(account_id, character_id, standing, deadline, asked)

      [] ->
        standing
    end
  end

  @doc """
  Sign out the other characters of the account that a connection other than this one and those that stand by
  (`standing`) has, until `deadline`.
  """
  @spec sign_out_others(integer(), integer(), [pid()], integer(), non_neg_integer()) :: :ok
  def sign_out_others(account_id, character_id, standing, deadline, asked \\ 0) do
    case others(account_id, standing) |> Enum.reject(&(elem(&1, 0) == character_id)) do
      [{other_id, pid} | _] ->
        ref = Process.monitor(pid)
        send(pid, {:sign_out, self(), other_id})

        asked =
          receive do
            # (its row goes in a moment)
            {:signed_out, ^pid, ^other_id} when asked < @asked ->
              asked + 1

            {:signed_out, ^pid, ^other_id} ->
              finish(account_id, other_id, pid, ref)
              0

            {:DOWN, ^ref, :process, ^pid, _reason} ->
              0
          after
            max(deadline - now(), @least_ms) ->
              finish(account_id, other_id, pid, ref)
              0
          end

        Process.demonitor(ref, [:flush])
        sign_out_others(account_id, character_id, pause(standing), deadline, asked)

      [] ->
        :ok
    end
  end

  # Ends a connection that has a character and does not give it up. That it was ended is kept with the account until
  # what it was at is over (`settle/4`), whichever connection waits for that.
  defp finish(account_id, character_id, pid, ref) do
    Logger.warning(
      "Character #{character_id}: ending its other connection, which does not answer"
    )

    WorldManager.ending(account_id, character_id, pid)
    Process.exit(pid, :kill)

    receive do
      {:DOWN, ^ref, :process, ^pid, _reason} -> :ok
    end
  end

  @doc """
  Wait until what the characters of the account (`character_ids`) were at is over and stored, so that `character_id` can
  be read. `deadline` is that of the login; this may take `settle_ms/0` longer. Call it when none of them is played any
  more.
  """
  @spec settle(integer(), integer(), [integer()], integer()) :: :ok | {:error, :timeout}
  def settle(account_id, character_id, character_ids, deadline) do
    until = deadline + @settle_ms
    ended = WorldManager.ended(account_id)

    with {:ok, hanging} <- out_of_their_zones(ended, character_id, until),
         over = ended -- hanging,
         true <- Enum.all?(character_ids, &trade_over?(&1, until)),
         true <- Enum.all?(over, &(Characters.await_rows(elem(&1, 0), left(until)) == :ok)),
         true <- Enum.all?(character_ids, &(WriteBehind.flush(&1, :all, left(until)) == :ok)) do
      if over != [], do: WorldManager.settled(account_id, over)
      # (what a zone that hangs still has of its character is not stored)
      if List.keymember?(hanging, character_id, 0), do: {:error, :timeout}, else: :ok
    else
      _ -> {:error, :timeout}
    end
  end

  # Those of `ended` whose zones hang; an error for one that is still waited for.
  defp out_of_their_zones(ended, chosen, until) do
    Enum.reduce_while(ended, {:ok, []}, fn row, {:ok, hanging} ->
      case out_of_the_zone(row, chosen, until) do
        :over -> {:cont, {:ok, hanging}}
        :hangs -> {:cont, {:ok, [row | hanging]}}
        :timeout -> {:halt, {:error, :timeout}}
      end
    end)
  end

  # The unit of a connection that was ended leaves as at a logout. The zone answers once what it stores for the player
  # is stored (`Zone.PendingSaves`) and what waited for that is queued.
  defp out_of_the_zone({_character_id, _pid, nil, _ago, _zone}, _chosen, _until), do: :over

  defp out_of_the_zone({character_id, pid, zone_key, ago, zone}, chosen, until) do
    overdue? = ago >= zone_wait_ms()

    # (a slow zone is given its time for the character that is to be read)
    wait =
      if overdue? and character_id != chosen,
        do: min(left(until), @overdue_ms),
        else: left(until)

    case left_zone(zone, character_id, pid, wait) do
      :hangs when not overdue? ->
        :timeout

      :hangs ->
        Logger.error(
          "Zone #{inspect(zone_key)} has not let character #{character_id} go for #{div(ago, 1_000)} s: " <>
            "the others of its account are let in"
        )

        :hangs

      :left ->
        # Its place in an instance is kept for a while, as after any other drop: from when it was ended.
        at = DateTime.add(DateTime.utc_now(), -ago, :millisecond)
        Instances.logged_out(%{zone_key: zone_key, character_id: character_id}, at)
        :over
    end
  end

  # (mostly the zone has seen the connection end by then, and the unit is gone)
  defp left_zone(nil, _character_id, _pid, _wait), do: :left

  defp left_zone(zone, character_id, pid, wait) do
    _ = Instance.leave_status(zone, EntityId.player(character_id), pid, :logout, wait)
    :left
  catch
    :exit, {:timeout, _} -> :hangs
    # The zone is gone, and its units with it. (One that was started again under its key has none of them.)
    :exit, _ -> :left
  end

  # An exchange that is under way is made, any other trade ends.
  defp trade_over?(character_id, until) do
    cond do
      not Trade.active?(character_id) ->
        true

      now() >= until ->
        false

      true ->
        Trade.leave(character_id)
        Process.sleep(10)
        trade_over?(character_id, until)
    end
  end

  defp left(until), do: max(until - now(), 100)

  # The account's characters on other connections. One that stands by has given its character up.
  defp others(account_id, standing) do
    ours = [self() | standing]
    for {_id, pid} = row <- WorldManager.account_holders(account_id), pid not in ours, do: row
  end

  defp pause(standing) do
    Process.sleep(10)
    standing
  end

  @doc """
  Has no other connection a character of the account, does no zone still have `character_id` of one that ended, and is
  nothing of `character_ids` left to write? Call under the
  account lock, after `take_over/4`, `sign_out_others/4` and `settle/4`. One who came in between is to be asked too
  (false). One that stands by has given its character up, though its row goes a moment later.
  """
  @spec free?(integer(), integer(), [integer()], [pid()]) :: boolean()
  def free?(account_id, character_id, character_ids, standing),
    do:
      others(account_id, standing) == [] and
        not List.keymember?(WorldManager.ended(account_id), character_id, 0) and
        Enum.all?(character_ids, &(WriteBehind.pending(&1) == 0))

  @doc """
  The connection that calls this gives the character up to `pid`, before it was in the world itself: those that stand
  by for it stand by for `pid` from now on.
  """
  @spec pass_on([pid()], pid()) :: :ok
  def pass_on(standing, pid), do: Enum.each(standing, &send(&1, {:stand_by_for, self(), pid}))

  @doc "The new connection is in the world, or gave up: those that stand by for it may end."
  @spec release([pid()]) :: :ok
  def release(standing), do: Enum.each(standing, &send(&1, {:handover_over, self()}))

  defp now, do: System.monotonic_time(:millisecond)
end
