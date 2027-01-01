defmodule Bezgelor.Runs.Feed do
  @moduledoc """
  Reading the feed (docs/design/run-feed.md): what is after a number, or, when there is nothing yet,
  what comes within a few seconds. It reads the outbox's database and nothing else, never a zone
  and never the main database.

  Batch contents are fixed when written. Readers catching up see the same names and guilds as live readers.
  """

  alias Bezgelor.Runs.{Lines, Readers}

  @most_wait 25
  # A client further behind than this is catching up, and gets its answers in turn (`Bezgelor.Runs.Readers`). (Numbers are
  # milliseconds. After a quiet hour the next line looks the same, and then nobody else is in the way.)
  @behind_ms 60_000

  @type answer :: %{lines: iodata(), latest: non_neg_integer()}

  @doc """
  The lines after `seq`; `wait`: the seconds to wait for one (at most #{@most_wait}). `pack` is done to the lines while it
  is still this reader's turn. All of it has a low priority: nobody in the game waits for it.
  """
  @spec read(non_neg_integer(), number(), ([iodata()] -> iodata())) ::
          {:ok, answer()} | {:error, :full | :down}
  def read(seq, wait \\ 0, pack \\ & &1) do
    case Readers.enter() do
      :ok ->
        priority = Process.flag(:priority, :low)

        try do
          with {:ok, answer} <- read_after(seq, wait),
               do: {:ok, %{answer | lines: pack.(answer.lines)}}
        after
          Readers.leave()
          Process.flag(:priority, priority)
        end

      :full ->
        {:error, :full}
    end
  catch
    # (the feed's processes are starting again)
    :exit, _ -> {:error, :down}
  end

  defp read_after(seq, wait) do
    case Readers.latest() do
      nil ->
        {:error, :down}

      latest ->
        latest = if latest > seq, do: latest, else: news(seq, deadline(wait)) || latest
        if latest - seq > @behind_ms, do: Readers.turn()

        lines =
          if latest > seq,
            do:
              for(
                {n, body} <- Lines.after_seq(seq),
                do: [~s({"seq":), to_string(n), ",", body, "}\n"]
              ),
            else: []

        {:ok, %{lines: lines, latest: latest}}
    end
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      require Logger
      Logger.warning("[Runs] the feed could not be read: #{Exception.message(error)}")
      {:error, :down}
  end

  defp deadline(wait),
    do: System.monotonic_time(:millisecond) + round(min(max(wait, 0), @most_wait) * 1_000)

  defp news(seq, deadline) do
    receive do
      {:runs_news, latest} when latest > seq -> latest
      {:runs_news, _} -> news(seq, deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> nil
    end
  end
end
