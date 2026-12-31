defmodule Bezgelor.Runs.Lines do
  @moduledoc """
  The feed's one table: lines with ever higher numbers (docs/design/run-feed.md). `Bezgelor.Runs.Outbox`
  alone writes, `Bezgelor.Runs.Feed` reads.

  The table can hold millions of lines and is on the game's own PostgreSQL. So nothing here goes over all of them while
  the server runs: the numbers are the clock in milliseconds, which makes the primary key an index by age, and the size
  is counted along (`Bezgelor.Runs.Readers.add_size/2`).
  """

  import Ecto.Query

  alias Bezgelor.Runs.Repo

  # One answer, before packing. (A line can be as long itself, and one line always goes out.)
  @answer_bytes 1_000_000
  @answer_lines 1_000

  # Designed (docs/design/designed-values.md, "The feed of runs").
  @keep_days 3
  @most_bytes 4_000_000_000
  # A copy is made of a run that ended this long ago. The latest is less than the days a batch is kept by more than a
  # run can last, so all of it is still there.
  @copy_after_h 24
  @copy_before_h 58
  # A copy's batches: the client's limit is a megabyte, and other names can be longer.
  @copy_bytes 600_000
  # Lines are deleted this many at a time, with a pause after each.
  @piece 2_000
  @pause_ms 100

  @type row :: %{
          seq: pos_integer(),
          body: String.t(),
          bytes: non_neg_integer(),
          about: Ecto.UUID.t() | nil,
          forever: boolean(),
          first: boolean(),
          last: boolean()
        }

  @doc "Write these lines. One that is there already stays as it is."
  @spec insert([row()]) :: :ok
  def insert(rows) do
    rows = for row <- rows, do: %{row | about: row.about && Ecto.UUID.dump!(row.about)}

    # (PostgreSQL takes 65 535 values in one statement, a row has 7)
    for some <- Enum.chunk_every(rows, 5_000),
        do: Repo.insert_all("lines", some, on_conflict: :nothing, conflict_target: :seq)

    :ok
  end

  @doc "Only the newest of the lines that stay for good counts for a player or a run. Older ones have a name that is no longer theirs, or say public of a run that is not."
  @spec only_newest(Ecto.UUID.t()) :: :ok
  def only_newest(about) do
    mine = from(l in "lines", where: l.forever and l.about == type(^about, Ecto.UUID))
    newest = from(l in mine, select: max(l.seq))
    Repo.delete_all(from(l in mine, where: l.seq < subquery(newest)))
    :ok
  end

  @doc "A run that ended a day or two ago, is there as a whole, had a boss fight, and was not used yet; any one of them, or nil."
  @spec finished() :: Ecto.UUID.t() | nil
  def finished do
    start = from(l in "lines", where: l.first and l.about == parent_as(:last).about, select: 1)

    Repo.one(
      from(l in "lines",
        as: :last,
        where: l.last and l.seq > ^ago(@copy_before_h) and l.seq < ^ago(@copy_after_h),
        where: exists(start),
        order_by: fragment("random()"),
        limit: 1,
        select: type(l.about, Ecto.UUID)
      )
    )
  end

  # The number a line written this many hours ago has.
  defp ago(hours), do: System.os_time(:millisecond) - hours * 3_600_000

  @doc "This run was used for a copy."
  @spec used(Ecto.UUID.t()) :: :ok
  def used(run) do
    Repo.update_all(from(l in "lines", where: l.last and l.about == type(^run, Ecto.UUID)),
      set: [last: false]
    )

    :ok
  end

  @doc "The next batches of one run after this number, about as many as fit into one: `[{seq, body}]`."
  @spec of_run(Ecto.UUID.t(), non_neg_integer()) :: [{pos_integer(), String.t()}]
  def of_run(run, seq),
    do:
      some(
        from(l in "lines", where: l.about == type(^run, Ecto.UUID) and not l.forever),
        seq,
        @copy_bytes
      )

  @doc "The highest number written so far, 0 for none."
  @spec last() :: non_neg_integer()
  def last, do: Repo.one(from(l in "lines", select: max(l.seq))) || 0

  @doc "The lines after this number, as many as fit into one answer: `[{seq, body}]`."
  @spec after_seq(non_neg_integer()) :: [{pos_integer(), String.t()}]
  def after_seq(seq), do: some(from(l in "lines"), seq, @answer_bytes)

  defp some(lines, seq, bytes) do
    sized =
      from(l in lines,
        where: l.seq > ^seq,
        order_by: l.seq,
        limit: @answer_lines,
        select: %{
          seq: l.seq,
          body: l.body,
          upto: over(sum(l.bytes), order_by: l.seq),
          bytes: l.bytes
        }
      )

    Repo.all(
      from(l in subquery(sized),
        where: l.upto <= ^bytes or l.upto == l.bytes,
        order_by: l.seq,
        select: {l.seq, l.body}
      )
    )
  end

  @doc "The bodies of the lines about players that were written in the days batches are kept, oldest first."
  @spec orders() :: [String.t()]
  def orders do
    since = DateTime.add(DateTime.utc_now(), -(keep_days() + 1), :day)

    Repo.all(
      from(l in "lines",
        where: l.forever and l.written_at > ^since and like(l.body, ~s("player":%)),
        order_by: l.seq,
        select: l.body
      )
    )
  end

  @doc """
  Delete the batches past their days, and the oldest ones past the size limit; `size` is what `Bezgelor.Runs.Readers`
  has counted. A few at a time, with a pause in between. Returns what went, and up to which number.

  `from` is where the last tidying stopped. Without it PostgreSQL would first walk past everything that was deleted
  since its last vacuum, each time.
  """
  @spec tidy(size() | nil, non_neg_integer()) :: %{
          lines: non_neg_integer(),
          bytes: non_neg_integer(),
          upto: non_neg_integer()
        }
  def tidy(size, from \\ 0) do
    gone = delete(ago(keep_days() * 24), :all, %{lines: 0, bytes: 0, upto: from})
    over = if size, do: size.bytes - most_bytes(), else: 0
    delete(System.os_time(:millisecond), over, gone)
  end

  # The oldest batches below this number, all or until at least so many bytes are gone.
  defp delete(below, bytes, gone) do
    case oldest(below, bytes, gone) do
      [] ->
        gone

      piece ->
        from(l in "lines",
          where: l.seq > ^gone.upto and l.seq <= ^List.last(piece).seq and not l.forever,
          select: l.bytes
        )
        |> Repo.delete_all()
        |> then(fn {n, sizes} ->
          Process.sleep(@pause_ms)

          delete(below, bytes, %{
            lines: gone.lines + n,
            bytes: gone.bytes + Enum.sum(sizes),
            upto: List.last(piece).seq
          })
        end)
    end
  end

  defp oldest(below, bytes, gone) do
    rows =
      from(l in "lines",
        where: l.seq > ^gone.upto and l.seq < ^below and not l.forever,
        order_by: l.seq,
        limit: @piece,
        select: %{seq: l.seq, bytes: l.bytes}
      )

    cond do
      bytes == :all -> Repo.all(rows)
      gone.bytes >= bytes -> []
      true -> rows |> Repo.all() |> enough(bytes - gone.bytes)
    end
  end

  defp enough([], _bytes), do: []
  defp enough([row | _], bytes) when row.bytes >= bytes, do: [row]
  defp enough([row | rest], bytes), do: [row | enough(rest, bytes - row.bytes)]

  @type size :: %{lines: non_neg_integer(), bytes: non_neg_integer()}

  @doc "How many batches there are, and their size before PostgreSQL packs them. Goes over the whole table: once, when the feed starts."
  @spec size() :: size()
  def size do
    Repo.one(
      from(l in "lines",
        where: not l.forever,
        select: %{lines: count(), bytes: type(coalesce(sum(l.bytes), 0), :integer)}
      ),
      timeout: 60_000
    )
  end

  @doc "The days a batch is kept."
  @spec keep_days() :: pos_integer()
  def keep_days, do: Application.get_env(:bezgelor_runs, :keep_days, @keep_days)
  defp most_bytes, do: Application.get_env(:bezgelor_runs, :most_bytes, @most_bytes)
end
