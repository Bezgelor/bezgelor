defmodule BezgelorWorld.Zone.MoveBatch do
  @moduledoc """
  The movement a zone is about to relay, kept for a few milliseconds so that each player is sent one message with
  all of it instead of one for every step of every neighbour.

  A crowd of n players relays about n * n movement packets for every step they all take, and each used to be a
  message from the zone to a connection and a write to its socket. With a window (`MOVEMENT_BATCH_MS`, 20 ms) the
  first move arms a timer, later ones join it, and the timer sends each viewer what came in between, in the
  order it came. No move is dropped or merged. 0 relays every move at once.

  The zone keeps the order between a player's movement and everything else about it: whatever else it sends about that
  player, its create and its destroy included, goes after the moves that wait (`Zone.Instance`, `flush_moves/1`
  and `flush_moves_of/2`).

  The moves wait in the zone's process dictionary: the functions that send packets, which have to let them go first,
  do not return the zone's state.
  """

  @key __MODULE__
  @default_window_ms 20

  @typedoc "A move: the player it is relayed for, and its ServerEntityCommand."
  @type move :: {guid :: non_neg_integer(), data :: binary()}

  @doc """
  How long moves wait, in milliseconds; 0 is not at all. Read from the config on each call, so the console can change it
  on a running server: `Application.put_env(:bezgelor_world, :movement_batch_ms, ms)`.
  """
  @spec window_ms() :: non_neg_integer()
  def window_ms, do: Application.get_env(:bezgelor_world, :movement_batch_ms, @default_window_ms)

  @doc "Add a move. `:first` when none waited, so that the caller arms the timer."
  @spec add(non_neg_integer(), binary()) :: :first | :waiting
  def add(guid, data) do
    waiting = Process.get(@key, [])
    Process.put(@key, [{guid, data} | waiting])
    if waiting == [], do: :first, else: :waiting
  end

  @doc "Take every move that waits, in the order they came."
  @spec take() :: [move()]
  def take do
    case Process.get(@key, []) do
      [] ->
        []

      waiting ->
        Process.put(@key, [])
        Enum.reverse(waiting)
    end
  end

  @doc "Take the moves of one player that wait, in the order they came."
  @spec take(non_neg_integer()) :: [move()]
  def take(guid) do
    case Process.get(@key, []) do
      [] ->
        []

      waiting ->
        case Enum.split_with(waiting, &(elem(&1, 0) == guid)) do
          {[], _} ->
            []

          {taken, rest} ->
            Process.put(@key, rest)
            Enum.reverse(taken)
        end
    end
  end

  @doc """
  What each connection is sent: connection => its moves, in order. `viewers` gives the connections that are sent the
  moves of a player.
  """
  @spec by_connection([move()], (non_neg_integer() -> [pid()])) :: %{pid() => [binary()]}
  def by_connection(moves, viewers) do
    moves
    |> Enum.reverse()
    |> Enum.reduce({%{}, %{}}, fn {guid, data}, {bundles, seen} ->
      seen = Map.put_new_lazy(seen, guid, fn -> viewers.(guid) end)

      bundles =
        Enum.reduce(seen[guid], bundles, fn connection, bundles ->
          case bundles do
            %{^connection => later} -> %{bundles | connection => [data | later]}
            _ -> Map.put(bundles, connection, [data])
          end
        end)

      {bundles, seen}
    end)
    |> elem(0)
  end
end
