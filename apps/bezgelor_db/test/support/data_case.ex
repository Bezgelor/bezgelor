defmodule BezgelorDb.DataCase do
  @moduledoc """
  Case template for tests that touch the database.

  Gives each test its own sandbox owner, shared with every process the test starts
  (`shared: true`, unless the test module is `async: true`), and stops it when the test
  ends. Tests using this template are tagged `:database`.

  Also provides fixture helpers so that tests do not have to know which attributes a
  valid character needs: a realm, and a `{race, faction}` pair from the client's
  CharacterCreation table (race 0 is not a playable race).

  Other apps use it too: bezgelor_db compiles `test/support` in the test environment.
  An app's `test_helper.exs` starts ExUnit with `BezgelorDb.DataCase.start_exunit/1`.
  """

  use ExUnit.CaseTemplate

  alias BezgelorDb.{Accounts, Characters, Realms, Repo}

  using do
    quote do
      import BezgelorDb.DataCase

      @moduletag :database
    end
  end

  setup :checkout_sandbox

  @doc """
  Starts ExUnit for an app whose tests touch the database. Call it from `test_helper.exs`
  instead of `ExUnit.start/1`; `opts` are the usual `ExUnit.start/1` options.

    * puts the sandbox pool in `:manual` mode, so a test that forgets to check out a
      connection fails every time with an ownership error. (In the default `:auto` mode
      it works until an earlier test's shared connection exits, which leaves the pool in
      manual mode: the failure then depends on test order.)
    * tests tagged `:database` run when PostgreSQL answers, and are excluded, with a
      loud notice, when it does not. Set `REQUIRE_DATABASE=1` to fail instead of
      excluding (CI). `mix test --exclude database` opts out.
    * without the database, an `include: [:no_client_data]` (no client data, see
      `BezgelorData.DataDir.test_tags/0`) narrows to `no_client_data: true`, leaving out
      the modules tagged `no_client_data: :database`.
  """
  def start_exunit(opts \\ []) do
    excluded = Keyword.get(opts, :exclude, [])
    database? = database_available?()
    excluded = if database?, do: excluded, else: [:database | excluded]
    if database?, do: seed_home_realm()
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)

    # An include overrides every exclude, so without client data (include :no_client_data)
    # the database modules, tagged `no_client_data: :database`, would run without the
    # database. Narrow the include to the modules that need neither.
    included =
      opts
      |> Keyword.get(:include, [])
      |> Enum.map(fn
        :no_client_data when not database? -> {:no_client_data, true}
        tag -> tag
      end)

    ExUnit.start(opts |> Keyword.put(:exclude, excluded) |> Keyword.put(:include, included))
  end

  # The realm the server runs as is `config :bezgelor_realm, :realm_id` (default 1), and
  # character select refuses a character of another realm. Tests that take "the first
  # realm" (`ensure_realm/0`, or `List.first(Realms.list_realms()) || create`) must find
  # that realm, so it exists in the test database from the start, committed outside any
  # sandbox. The id sequence is moved past it so that a realm a test creates never
  # collides with it.
  defp seed_home_realm do
    id = Application.get_env(:bezgelor_realm, :realm_id, 1)

    Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
      Repo.insert_all(
        "realms",
        [
          %{
            id: id,
            name: "Home realm (test)",
            address: "127.0.0.1",
            port: 24000,
            type: "pve",
            flags: 0,
            online: false,
            note_text_id: 0,
            inserted_at: DateTime.utc_now() |> DateTime.truncate(:second),
            updated_at: DateTime.utc_now() |> DateTime.truncate(:second)
          }
        ],
        on_conflict: :nothing
      )

      Repo.query!(
        "SELECT setval(pg_get_serial_sequence('realms', 'id'), GREATEST((SELECT last_value FROM realms_id_seq), $1))",
        [id]
      )
    end)
  end

  @doc false
  def database_available? do
    config = Repo.config()
    host = String.to_charlist(config[:hostname] || "localhost")

    case :gen_tcp.connect(host, config[:port] || 5432, [], 1_000) do
      {:ok, socket} ->
        :gen_tcp.close(socket)
        true

      {:error, reason} ->
        if System.get_env("REQUIRE_DATABASE") in ["1", "true"] do
          raise "REQUIRE_DATABASE is set but PostgreSQL is not reachable at " <>
                  "#{config[:hostname]}:#{config[:port]} (#{inspect(reason)})"
        end

        IO.puts(
          :stderr,
          "\n*** PostgreSQL is not reachable at #{config[:hostname]}:#{config[:port]} " <>
            "(#{inspect(reason)}): the :database tests are NOT run. ***\n"
        )

        false
    end
  end

  @doc """
  Setup callback: an owner for the test's database connection, shared with every process
  the test starts (unless the module is `async: true`), stopped when the test ends.
  `use BezgelorDb.DataCase` does this for every test; a module that has only some
  database tests can `import BezgelorDb.DataCase` and `setup :checkout_sandbox` in the
  relevant `describe`.

  The sandbox takes the connection away after 120 s, and what the test wrote with it. A test that
  runs longer says how long it needs it: `@tag ownership_timeout: ms`.
  """
  def checkout_sandbox(tags) do
    timeout = tags |> Map.take([:ownership_timeout]) |> Map.to_list()
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, [shared: not tags[:async]] ++ timeout)
    ExUnit.Callbacks.on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    :ok
  end

  @doc "Returns the first realm, creating one if the table is empty."
  def ensure_realm do
    case Realms.list_realms() do
      [realm | _] ->
        realm

      [] ->
        {:ok, realm} =
          Realms.create_realm(%{name: "Test", address: "127.0.0.1", port: 24000, type: :pve})

        realm
    end
  end

  @doc "Creates an account with a unique email."
  def create_account(prefix \\ "test") do
    email = "#{prefix}#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    account
  end

  @doc """
  Valid attributes for `Characters.create_character/2,3`: a unique name, the first
  realm and an Exile Human (race 1, faction 167; the Dominion side is faction 166).
  Pass `overrides` to change any of them.
  """
  def character_attrs(overrides \\ %{}) do
    Map.merge(
      %{
        realm_id: ensure_realm().id,
        name: "Hero#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 1,
        world_zone_id: 1
      },
      Map.new(overrides)
    )
  end

  @doc "Creates a character for `account_id`; returns the `create_character` result."
  def create_character(account_id, overrides \\ %{}) do
    Characters.create_character(account_id, character_attrs(overrides))
  end

  @doc "Creates a character, raising unless it succeeds."
  def create_character!(account_id, overrides \\ %{}) do
    {:ok, character} = create_character(account_id, overrides)
    character
  end

  @doc "Creates an account and a character on it; returns `{account, character}`."
  def account_with_character(overrides \\ %{}) do
    account = create_account("char")
    {account, create_character!(account.id, overrides)}
  end

  # Rows that name a character and outlive it: no foreign key takes them along.
  @outlive_a_character [{"mail_log", "recipient_id"}, {"mail_log", "sender_id"}, {"write_receipts", "writer_id"}]

  @doc """
  Deletes an account that a test committed outside the sandbox: with its characters, and with the rows that name one of
  them in the tables without a foreign key.
  """
  def delete_account!(account_id) do
    %{rows: ids} = Repo.query!("SELECT id FROM characters WHERE account_id = $1", [account_id])
    ids = List.flatten(ids)
    # First, as this waits for a transaction that is still changing the character: what it commits is found below.
    Repo.query!("DELETE FROM characters WHERE id = ANY($1)", [ids])

    for {table, column} <- @outlive_a_character,
        do: Repo.query!("DELETE FROM #{table} WHERE #{column} = ANY($1)", [ids])

    Repo.query!("DELETE FROM accounts WHERE id = $1", [account_id])
    :ok
  end

  @doc """
  Extracts errors from a changeset as a map of field => [error messages].
  """
  def errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
