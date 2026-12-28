defmodule BezgelorDb.Release do
  @moduledoc """
  Database tasks for a `mix release`, where Mix is not available. Run them with the
  release's `eval` command; the release reads its configuration (DATABASE_URL and the rest)
  from the environment as it does when it starts:

      bin/bezgelor eval "BezgelorDb.Release.migrate()"
      bin/bezgelor eval "BezgelorDb.Release.seed()"
      bin/bezgelor eval 'BezgelorDb.Release.grant_role("me@example.com", "Super Admin")'
      bin/bezgelor eval "BezgelorDb.Release.rollback(BezgelorDb.Repo, 20260101000000)"

  `deploy/deploy.sh` runs `migrate/0` and `seed/0` on every deploy (docs/deploy/README.md).
  """

  require Logger

  @app :bezgelor_db

  @doc "Run every pending migration of every repository."
  @spec migrate() :: :ok
  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} =
        Ecto.Migrator.with_repo(repo, fn repo ->
          # A test world on live's database stops before its first migration.
          BezgelorDb.DisposableGuard.enforce!()
          Ecto.Migrator.run(repo, :up, all: true)
        end)
    end

    :ok
  end

  @doc "Roll `repo` back to (and including the down of everything after) migration `version`."
  @spec rollback(module(), integer()) :: :ok
  def rollback(repo, version) do
    load_app()

    {:ok, _, _} =
      Ecto.Migrator.with_repo(repo, fn repo ->
        BezgelorDb.DisposableGuard.enforce!()
        Ecto.Migrator.run(repo, :down, to: version)
      end)

    :ok
  end

  @doc """
  The idempotent production seeds: the permissions and roles (`priv/repo/seeds/`, through
  `BezgelorDb.Authorization.Sync`; docs/design/roles-and-permissions.md) and this
  server's realm row, whose address and port come from the world server's configuration
  (`WORLD_PUBLIC_ADDRESS`, `WORLD_PORT`, `REALM_ID`, `REALM_NAME`). Unlike `priv/repo/seeds.exs`
  it adds no second (test) realm, which would show players an unreachable realm.
  """
  @spec seed() :: :ok
  def seed do
    load_app()

    for app <- [:bezgelor_realm, :bezgelor_world], do: Application.load(app)

    {:ok, _, _} =
      Ecto.Migrator.with_repo(BezgelorDb.Repo, fn _repo ->
        BezgelorDb.DisposableGuard.enforce!()
        seeds = Application.app_dir(@app, "priv/repo/seeds")

        for file <- ["permissions.exs", "roles.exs"] do
          Code.eval_file(Path.join(seeds, file))
        end

        upsert_realm()
      end)

    :ok
  end

  @doc """
  Give the account with `email` the role `role_name` (a built-in role: "Player", "Moderator",
  "Game Master", "Senior GM", "Admin" or "Super Admin", see `BezgelorDb.Authorization.Rules`; or
  one made on the website). Used once for the first administrator after they have signed up on the
  website.
  """
  @spec grant_role(String.t(), String.t()) :: :ok | {:error, term()}
  def grant_role(email, role_name) do
    load_app()

    {:ok, result, _} =
      Ecto.Migrator.with_repo(BezgelorDb.Repo, fn _repo ->
        with {:account, account} when not is_nil(account) <-
               {:account, BezgelorDb.Accounts.get_by_email(email)},
             {:role, role} when not is_nil(role) <-
               {:role, BezgelorDb.Authorization.get_role_by_name(role_name)} do
          case BezgelorDb.Authorization.assign_role(account, role) do
            {:ok, _} -> :ok
            {:error, :already_assigned} -> :ok
            {:error, changeset} -> {:error, changeset}
          end
        else
          {:account, nil} -> {:error, {:no_account, email}}
          {:role, nil} -> {:error, {:no_role, role_name}}
        end
      end)

    IO.puts("grant_role #{email} #{role_name}: #{inspect(result)}")
    result
  end

  @doc """
  Add or change another server's row in this database's realm list, so the client's Change
  Realm offers it: on live, the test world's row (docs/design/test-world.md). `attrs` holds
  `name`, `address` (the IPv4 address clients reach that world on), `port`, and optionally
  `type` (`:pve`), `flags` and `note_text_id`. The realm monitor marks it online while its port
  answers.

      bin/bezgelor eval 'BezgelorDb.Release.put_realm(2, %{name: "Bezgelor - Testing", address: "203.0.113.5", port: 24001})'
  """
  @spec put_realm(pos_integer(), map()) :: :ok | {:error, term()}
  def put_realm(id, attrs) do
    load_app()
    attrs = Map.put_new(attrs, :type, :pve)

    {:ok, result, _} =
      Ecto.Migrator.with_repo(BezgelorDb.Repo, fn _repo -> BezgelorDb.Realms.upsert_realm(id, attrs) end)

    case result do
      {:ok, realm} ->
        IO.puts("Realm #{realm.id} #{realm.name}: #{realm.address}:#{realm.port} (#{realm.type})")
        :ok

      {:error, changeset} ->
        IO.puts("put_realm #{id}: #{inspect(changeset.errors)}")
        {:error, changeset.errors}
    end
  end

  @doc """
  Marks this node's database as a disposable test world's (`BezgelorDb.DatabaseIdentity`), once,
  right after the test world's own database is created, before its first migration (`migrate/0`
  refuses on a disposable node until it is marked). Refuses a database that already has tables
  (migrations or data: it may be live's, through an env file copied from live). Refuses unless this
  node is configured as a disposable instance (`INSTANCE_DISPOSABLE=1`), so live's environment
  cannot mark live's database.

      INSTANCE_DISPOSABLE=1 bin/bezgelor eval 'BezgelorDb.Release.mark_disposable()'
  """
  @spec mark_disposable() :: :ok | {:error, :not_disposable | :not_new}
  def mark_disposable do
    load_app()
    for app <- [:bezgelor_realm, :bezgelor_world], do: Application.load(app)

    if BezgelorCore.Realm.disposable?() do
      {:ok, result, _} =
        Ecto.Migrator.with_repo(BezgelorDb.Repo, fn _repo ->
          BezgelorDb.DatabaseIdentity.mark_disposable()
        end)

      case result do
        :ok ->
          IO.puts("This database is marked disposable (a test world's).")
          :ok

        {:error, :not_new} ->
          IO.puts(
            "mark_disposable: refused, this database already has tables (migrations or data), " <>
              "so it may be live's: check DATABASE_URL. Only a database just created is marked. " <>
              "For a test world, drop and create its own database and mark it before the first " <>
              "migration: bezgelor-instance wipe <instance> does that (dropdb, createdb, " <>
              "mark_disposable, migrate)."
          )

          {:error, :not_new}
      end
    else
      IO.puts("mark_disposable: refused, this node is not INSTANCE_DISPOSABLE=1")
      {:error, :not_disposable}
    end
  end

  @doc """
  Remove another server's row from this database's realm list (`put_realm/2` undone). Refuses
  this server's own realm and a realm that still has characters here.
  """
  @spec remove_realm(pos_integer()) :: :ok | {:error, term()}
  def remove_realm(id) do
    load_app()
    for app <- [:bezgelor_realm, :bezgelor_world], do: Application.load(app)

    {:ok, result, _} =
      Ecto.Migrator.with_repo(BezgelorDb.Repo, fn repo ->
        import Ecto.Query

        cond do
          id == BezgelorCore.Realm.id() ->
            {:error, :own_realm}

          repo.exists?(from c in "characters", where: c.realm_id == ^id) ->
            {:error, :has_characters}

          realm = BezgelorDb.Realms.get_realm(id) ->
            {:ok, _} = BezgelorDb.Realms.delete_realm(realm)
            :ok

          true ->
            :ok
        end
      end)

    IO.puts("remove_realm #{id}: #{inspect(result)}")
    result
  end

  @doc """
  Exchange the first Genesis Keys (42222, 42223), which no vendor sells any more, for the later key
  of their owner's side (`BezgelorDb.GenesisKeys`). Once, for a server that sold them. Without
  `:run` it only prints what it would do.

      bezgelor-release eval 'BezgelorDb.Release.swap_genesis_keys()'
      bezgelor-release eval 'BezgelorDb.Release.swap_genesis_keys(:run)'

  Two ways, both in a shell on the server and with the game stopped for `:run`:

    * once a release that has this function is active, as above: `bezgelor-release` (deploy/bin) runs
      it in the current release with the instance's settings;
    * before it is active, with that release's own `bin/bezgelor eval`, by its full path, as the
      service's user and with the instance's settings loaded first (`bin/bezgelor` alone does not have
      them). It needs no migration or seed: it reads and writes the characters and the inventory.

  The printed undo is for the first way. After going back to a release without this function, run
  the same expression the second way, with the newer release's `bin/bezgelor`.

  Run it while the game is stopped: `eval` is a process of its own, and a running game keeps the bags
  of the characters who are online in memory. It prints each row it changed (no names) and the
  command that undoes it, once: keep the output. A second run changes nothing.
  """
  @spec swap_genesis_keys(:dry_run | :run) :: :ok | {:error, term()}
  def swap_genesis_keys(mode \\ :dry_run) when mode in [:dry_run, :run] do
    load_app()

    {:ok, result, _} =
      Ecto.Migrator.with_repo(BezgelorDb.Repo, fn _repo ->
        %{changes: changes, left: left} = BezgelorDb.GenesisKeys.plan()
        for {id, reason} <- left, do: IO.puts("item row #{id}: left alone (#{reason})")
        if mode == :run, do: BezgelorDb.GenesisKeys.swap(), else: {:ok, changes}
      end)

    print_key_swap(result, mode)
  end

  @doc """
  Undo `swap_genesis_keys/1`, while the game is stopped, with the command it printed: a list of
  `{item row, old key, new key}`. It also names the rows it leaves alone.
  """
  @spec undo_genesis_keys([{integer(), integer(), integer()}]) :: :ok | {:error, term()}
  def undo_genesis_keys(rows) when is_list(rows) do
    load_app()

    {:ok, result, _} =
      Ecto.Migrator.with_repo(BezgelorDb.Repo, fn _repo -> BezgelorDb.GenesisKeys.undo(rows) end)

    with {:ok, changes} <- result do
      put_back = MapSet.new(changes, & &1.id)

      for {id, _from, _to} <- rows,
          id not in put_back,
          do: IO.puts("item row #{id}: left alone (changed since)")
    end

    print_key_swap(result, :undo)
  end

  defp print_key_swap({:ok, changes}, mode) do
    for %{id: id, from: from, to: to, place: {container, bag, slot}} <- changes,
        do: IO.puts("item row #{id}: #{from} -> #{to} (#{container} #{bag}/#{slot})")

    IO.puts(
      "#{length(changes)} Genesis Key(s) #{if mode == :dry_run, do: "would change", else: "changed"}"
    )

    if mode == :run and changes != [] do
      rows = inspect(Enum.map(changes, &{&1.id, &1.from, &1.to}), limit: :infinity)
      IO.puts("To undo, while the game is stopped:")
      IO.puts("bezgelor-release eval 'BezgelorDb.Release.undo_genesis_keys(#{rows})'")
    end

    :ok
  end

  defp print_key_swap({:error, reason}, _mode) do
    IO.puts("Genesis Keys: nothing changed: #{inspect(reason)}")
    {:error, reason}
  end

  defp upsert_realm do
    alias BezgelorDb.Repo
    alias BezgelorDb.Schema.Realm

    world = Application.get_all_env(:bezgelor_world)
    id = BezgelorCore.Realm.id()

    attrs = %{
      # The realm list shows the instance label after the name ("Bezgelor - Testing").
      name: BezgelorCore.Realm.display_name(),
      address: Keyword.get(world, :public_address, "127.0.0.1"),
      port: Keyword.get(world, :port, 24000),
      type: Application.get_env(:bezgelor_realm, :realm_type, :pve),
      flags: Application.get_env(:bezgelor_realm, :realm_flags, 0),
      note_text_id: Application.get_env(:bezgelor_realm, :realm_note_text_id, 0)
    }

    realm = Repo.get(Realm, id) || %Realm{id: id}

    realm
    |> Realm.changeset(attrs)
    |> Repo.insert_or_update!()

    IO.puts("Realm #{id} #{attrs.name}: #{attrs.address}:#{attrs.port} (#{attrs.type})")
  end

  defp repos, do: Application.fetch_env!(@app, :ecto_repos)

  defp load_app do
    # `eval` does not start the applications; :ssl is started for a DATABASE_URL with ssl=true.
    Application.ensure_all_started(:ssl)
    Application.load(@app)
  end
end
