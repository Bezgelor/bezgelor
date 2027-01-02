defmodule BezgelorWorld.HeldWrites do
  @moduledoc "A character whose queued writes are not made in time (`BezgelorDb.WriteBehind`), for tests."

  alias BezgelorDb.WriteBehind

  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc """
  From now on a write of the character waits, and every flush of all its tags ends without it, one that names no time
  of its own after `flush_timeout`. The function that comes back lets it be made; the end of the test does so too.
  """
  @spec hold(integer(), pos_integer()) :: (-> :ok)
  def hold(character_id, flush_timeout \\ 50) do
    settings = Application.get_env(:bezgelor_db, :write_behind, [])
    write = fn -> WriteBehind.enqueue(character_id, :held, fn -> :ok end) end
    :ok = write.()
    :ok = WriteBehind.flush(character_id)
    [{writer, _}] = Registry.lookup(WriteBehind.registry(), character_id)

    release = fn ->
      Application.put_env(:bezgelor_db, :write_behind, settings)
      if Process.alive?(writer), do: :sys.resume(writer)
      :ok = WriteBehind.flush(character_id)
    end

    on_exit(release)
    :ok = :sys.suspend(writer)
    :ok = write.()

    Application.put_env(
      :bezgelor_db,
      :write_behind,
      Keyword.put(settings, :flush_timeout, flush_timeout)
    )

    release
  end
end
