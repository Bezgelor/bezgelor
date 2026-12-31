defmodule BezgelorWorld.RealCommits do
  @moduledoc """
  Tests of what survives a crash or a lost connection need real transactions: the sandbox's never commit, and its one
  connection is shared by every process, so a slow write would hold up everyone's reads too.

  `setup/1` gives the test the pool as it is live. What the test makes is deleted afterwards, also when it fails: the
  accounts of `player/1` with all their rows, the triggers of `slow/2` and `refuse/1`, and the senders of system mail.
  A test that leaves a row in any table fails, with the table's name: the tests after it would read that row.
  Writes still queued by earlier tests are made before the rows are counted, or the test fails.

  `lost_answers/0` puts a relay between the server and PostgreSQL. After `lose_answer/1` the next COMMIT of a transaction
  that wrote to the named table reaches the database, and the connection is cut before its answer comes back: the
  write is stored, and the server sees a failure.
  """

  alias BezgelorDb.{Characters, DataCase, Repo, WriteBehind}
  alias Ecto.Adapters.SQL.Sandbox

  import ExUnit.Assertions
  import ExUnit.Callbacks, only: [on_exit: 1]

  @word __MODULE__.Word
  # Made when first needed, and nobody's in particular.
  @shared ~w(mail_senders realms)

  @doc "Real commits for this test, with the quest and progress stores on the database."
  def setup(env \\ [quest_store: BezgelorWorld.Quest.DbStore]) do
    # Also when the writes below are not made and the rest of this never runs.
    on_exit(fn -> Sandbox.mode(Repo, :manual) end)
    Sandbox.mode(Repo, :auto)
    make_waiting_writes!(System.monotonic_time(:millisecond) + 30_000)
    saved = for {key, _} <- env, do: {key, Application.fetch_env(:bezgelor_world, key)}
    for {key, value} <- env, do: Application.put_env(:bezgelor_world, key, value)
    before = row_counts()
    shared = for table <- @shared, do: {table, ids(table)}
    {:ok, made} = Agent.start(fn -> [] end)
    Process.put(__MODULE__, made)
    # These tests end more writers than the supervisor puts up with in five seconds.
    restarts(1_000)

    on_exit(fn ->
      for {key, value} <- saved do
        case value do
          {:ok, value} -> Application.put_env(:bezgelor_world, key, value)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end

      try do
        made |> Agent.get(& &1) |> undo_all()
        for {table, ids} <- shared, do: Repo.query!("DELETE FROM #{table} WHERE id <> ALL($1)", [ids])
        nothing_left!(before)
      after
        Sandbox.mode(Repo, :manual)
        Agent.stop(made)
        restarts(3)
      end
    end)

    :ok
  end

  # What the tests before this one left in the write queue is written now. Written after the count it would be taken for
  # rows of this test. None is skipped: a write that is not made by `deadline` fails the test here.
  defp make_waiting_writes!(deadline) do
    case WriteBehind.Tables.characters() do
      [] ->
        :ok

      ids ->
        for id <- ids do
          left = deadline - System.monotonic_time(:millisecond)

          assert left > 0 and WriteBehind.flush(id, :all, left) == :ok,
                 "writes of the tests before this one are still waiting: #{inspect(WriteBehind.Tables.queues())}"
        end

        make_waiting_writes!(deadline)
    end
  end

  # Every one of them, also when one before it fails.
  defp undo_all([]), do: :ok

  defp undo_all([undo | rest]) do
    undo.()
  after
    undo_all(rest)
  end

  defp nothing_left!(before) do
    left = for {table, count} <- row_counts(), count > Map.get(before, table, 0), do: {table, count - before[table]}
    if left != [], do: raise("the test left rows in the database: #{inspect(left)}")
  end

  defp row_counts do
    %{rows: tables} = Repo.query!("SELECT tablename::text FROM pg_tables WHERE schemaname = 'public'")
    count = fn [table] -> "SELECT '#{table}'::text, count(*) FROM \"#{table}\"" end
    %{rows: rows} = tables |> Enum.map_join(" UNION ALL ", count) |> Repo.query!()
    Map.new(rows, &List.to_tuple/1)
  end

  defp ids(table), do: Repo.query!("SELECT id FROM #{table}").rows |> List.flatten()

  defp restarts(max),
    do: :sys.replace_state(BezgelorDb.WriteBehind.Supervisor, &%{&1 | max_restarts: max})

  defp undo(fun), do: Agent.update(Process.get(__MODULE__), &[fun | &1])

  @doc "An account with one character at `level` with `gold`."
  def player(opts \\ []) do
    account = DataCase.create_account("char")
    undo(fn -> DataCase.delete_account!(account.id) end)
    character = DataCase.create_character!(account.id)
    undo(fn -> WriteBehind.Tables.forget(character.id) end)
    level = Keyword.get(opts, :level, 3)

    :ok =
      Characters.set_experience(
        character.id,
        BezgelorWorld.Quest.Experience.min_xp_for_level(level) + 10,
        level
      )

    if gold = opts[:gold], do: {:ok, _} = Characters.add_currency(character.id, :gold, gold)

    Characters.get_character(character.id)
  end

  @doc "Every insert or update of `table` takes `ms` longer, 0 for no longer."
  def slow(table, ms), do: trigger(table, "PERFORM pg_sleep(#{ms / 1000});")

  @doc "Every insert or update of `table` is refused, until `slow(table, 0)`."
  def refuse(table), do: trigger(table, "RAISE EXCEPTION 'refused by the test';")

  defp trigger(table, body) do
    name = "test_#{table}"

    Repo.query!(
      "CREATE OR REPLACE FUNCTION #{name}() RETURNS trigger AS $$ BEGIN #{body} RETURN NEW; END $$ LANGUAGE plpgsql"
    )

    Repo.query!(
      "CREATE OR REPLACE TRIGGER #{name} BEFORE INSERT OR UPDATE ON #{table} FOR EACH ROW EXECUTE FUNCTION #{name}()"
    )

    undo(fn -> Repo.query!("DROP FUNCTION IF EXISTS #{name}() CASCADE") end)
    :ok
  end

  @doc """
  The result of `action`, which meets the rows of a transaction that is not committed yet: `work` is done in a
  transaction on another connection, `action` runs until it waits for a lock, then `meanwhile`, then the commit.
  """
  def while_uncommitted(work, action, meanwhile \\ fn -> :ok end) do
    test = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          work.()
          send(test, :uncommitted)

          receive do
            :commit -> :ok
          after
            30_000 -> Repo.rollback(:timeout)
          end
        end)
      end)

    assert_receive :uncommitted, 10_000
    action = Task.async(action)
    await_lock_wait(System.monotonic_time(:millisecond) + 10_000)
    meanwhile.()
    send(holder.pid, :commit)
    assert {:ok, :ok} = Task.await(holder, 30_000)
    Task.await(action, 30_000)
  end

  defp await_lock_wait(deadline) do
    %{rows: [[n]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    cond do
      n > 0 -> :ok
      System.monotonic_time(:millisecond) > deadline -> flunk("nothing waited for the transaction")
      true -> Process.sleep(10) && await_lock_wait(deadline)
    end
  end

  # -- lost answers -------------------------------------------------------------------

  @doc "Reach the database through the relay from now on."
  def lost_answers do
    direct = Application.get_env(:bezgelor_db, Repo)
    config = Repo.config()
    :persistent_term.put(@word, nil)

    {:ok, listen} =
      :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])

    {:ok, port} = :inet.port(listen)
    to = {String.to_charlist(config[:hostname]), config[:port]}
    relay = spawn(fn -> accept(listen, to) end)
    :ok = :gen_tcp.controlling_process(listen, relay)

    # Before what the test made is deleted (`setup/1`): that goes to the database directly again.
    on_exit(fn ->
      restart_repo(direct)
      Process.exit(relay, :kill)
    end)

    restart_repo(Keyword.merge(direct, hostname: "127.0.0.1", port: port))
  end

  @doc "Lose the answer to the next COMMIT of a transaction that names `table`."
  def lose_answer(table), do: :persistent_term.put(@word, table)

  @doc "Has it been lost?"
  def answer_lost?, do: :persistent_term.get(@word) == nil

  defp restart_repo(config) do
    Application.put_env(:bezgelor_db, Repo, config)
    :ok = Supervisor.terminate_child(BezgelorDb.Supervisor, Repo)
    {:ok, _} = Supervisor.restart_child(BezgelorDb.Supervisor, Repo)
    :ok = Sandbox.mode(Repo, :auto)
  end

  defp accept(listen, to) do
    {:ok, client} = :gen_tcp.accept(listen)
    pid = spawn(fn -> receive(do: (:go -> relay(client, to))) end)
    :ok = :gen_tcp.controlling_process(client, pid)
    send(pid, :go)
    accept(listen, to)
  end

  defp relay(client, {host, port}) do
    {:ok, server} = :gen_tcp.connect(host, port, [:binary, active: true])
    :ok = :inet.setopts(client, active: true)
    pump(client, server, "", false)
  end

  # `sent`: what the server sent since its last BEGIN.
  defp pump(client, server, sent, cut?) do
    receive do
      {:tcp, ^client, data} ->
        sent = if data =~ ~r/begin/i, do: data, else: sent <> data
        word = :persistent_term.get(@word)
        cut? = cut? or (word != nil and data =~ ~r/commit/i and String.contains?(sent, word))
        :gen_tcp.send(server, data)
        pump(client, server, sent, cut?)

      {:tcp, ^server, data} ->
        if cut? do
          :persistent_term.put(@word, nil)
          :gen_tcp.close(client)
          :gen_tcp.close(server)
        else
          :gen_tcp.send(client, data)
          pump(client, server, sent, cut?)
        end

      {:tcp_closed, _} ->
        :gen_tcp.close(client)
        :gen_tcp.close(server)
    end
  end
end
