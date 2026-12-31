defmodule BezgelorWorld.MetLocks do
  @moduledoc """
  A request whose transaction PostgreSQL ends because it and another waited for each other
  (`BezgelorDb.WriteBehind.refuse_locked/1`), for tests in the sandbox: its rollback takes this away again.
  """

  alias BezgelorDb.Repo

  @doc "The next `times` transactions that write to `table` end so, each at its first row."
  @spec next(String.t(), pos_integer()) :: :ok
  def next(table, times \\ 1) do
    # A sequence keeps its count when a transaction is rolled back.
    Repo.query!("CREATE TEMP SEQUENCE met_locks")

    Repo.query!("""
    CREATE FUNCTION pg_temp.meet_locks() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      IF nextval('pg_temp.met_locks') <= #{times} THEN
        RAISE EXCEPTION 'waited in a circle' USING ERRCODE = 'deadlock_detected';
      END IF;
      RETURN COALESCE(NEW, OLD);
    END $$
    """)

    Repo.query!("""
    CREATE TRIGGER meet_locks BEFORE INSERT OR UPDATE OR DELETE ON #{table}
    FOR EACH ROW EXECUTE FUNCTION pg_temp.meet_locks()
    """)

    :ok
  end
end
