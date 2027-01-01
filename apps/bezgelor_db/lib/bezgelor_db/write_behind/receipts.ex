defmodule BezgelorDb.WriteBehind.Receipts do
  @moduledoc """
  A writer's receipt (`BezgelorDb.WriteBehind.Writer`): the number of the last job written for a character, stored
  in the same transaction as the job.

  A transaction can be committed and still look failed: the connection is lost before the answer to the COMMIT
  arrives, or the writer ends before it takes the job off its queue. The job would run again, and a gain ("+83
  copper") would be given twice. The writer asks here before it tries again: a job whose number is covered is done.

  Job numbers rise for as long as the VM runs (`System.unique_integer/1`), so a receipt counts only for the `run`
  that wrote it. One row for each writer, written over by each transaction.

  `owed` holds what a hand-in gave that another process must still carry out: the reputation, which belongs to the
  player's progress tracker. It is stored with the hand-in and taken off with the reputation (`settle/3`), so a crash
  in between neither loses it nor gives it twice.
  """

  alias BezgelorDb.Repo

  @run_key {__MODULE__, :run}

  @doc "The name of this run of the VM."
  @spec run() :: String.t()
  def run do
    case :persistent_term.get(@run_key, nil) do
      nil ->
        :persistent_term.put(
          @run_key,
          12 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower)
        )

        :persistent_term.get(@run_key)

      run ->
        run
    end
  end

  @doc "Note, inside the writer's transaction, that every job up to `seq` is written."
  @spec write(integer(), integer()) :: :ok
  def write(writer_id, seq) do
    Repo.query!(
      """
      INSERT INTO write_receipts AS r (writer_id, run, last_job) VALUES ($1, $2, $3)
      ON CONFLICT (writer_id) DO UPDATE SET run = EXCLUDED.run, last_job = EXCLUDED.last_job
      """,
      [writer_id, run(), seq]
    )

    :ok
  end

  @doc """
  Is the job `seq` of this run written already? A transaction of an earlier try can still be on its way to the disk, long
  after the server gave up on its answer. It holds the receipt's row, so this read locks the row: it waits for that
  transaction to end, and sees what it wrote.
  """
  @spec written?(integer(), integer()) :: boolean()
  def written?(writer_id, seq) do
    %{rows: [[run, last_job]]} =
      Repo.query!(
        """
        INSERT INTO write_receipts AS r (writer_id) VALUES ($1)
        ON CONFLICT (writer_id) DO UPDATE SET writer_id = r.writer_id
        RETURNING r.run, r.last_job
        """,
        [writer_id]
      )

    run == run() and last_job >= seq
  end

  @doc "Store `entry` (a JSON map) as owed to the character under `ref`, in the transaction that is open."
  @spec owe(integer(), String.t(), map()) :: :ok
  def owe(character_id, ref, entry) do
    Repo.query!(
      """
      INSERT INTO write_receipts AS r (writer_id, owed) VALUES ($1, $2)
      ON CONFLICT (writer_id) DO UPDATE SET owed = r.owed || EXCLUDED.owed
      """,
      [character_id, %{ref => entry}]
    )

    :ok
  end

  @doc "What is still owed to the character: `[{ref, entry}]`."
  @spec owed(integer()) :: [{String.t(), map()}]
  def owed(character_id) do
    case Repo.query!("SELECT owed FROM write_receipts WHERE writer_id = $1", [character_id]) do
      %{rows: [[%{} = owed]]} -> Enum.sort(owed)
      _ -> []
    end
  end

  @doc """
  Carry out what is owed under `ref`: `fun` runs in the transaction that takes it off. `{:ok, result}`, or
  `{:error, :settled}` without running `fun` when it was carried out before.
  """
  @spec settle(integer(), String.t(), (-> result)) :: {:ok, result} | {:error, term()}
        when result: var
  def settle(character_id, ref, fun) do
    Repo.transaction(fn ->
      case Repo.query!(
             "UPDATE write_receipts SET owed = owed - $2::text WHERE writer_id = $1 AND owed ? $2::text",
             [
               character_id,
               ref
             ]
           ) do
        %{num_rows: 1} -> fun.()
        _ -> Repo.rollback(:settled)
      end
    end)
  end
end
