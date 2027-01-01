defmodule BezgelorDb.Modules do
  @moduledoc """
  Which server modules a realm enables and their settings (`BezgelorDb.Schema.ModuleRealm`,
  `BezgelorDb.Schema.ModuleSetting`). The module system itself is `apps/bezgelor_modules`.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{ModuleRealm, ModuleSetting}

  @doc "The ids of the modules enabled on `realm_id`."
  @spec enabled(integer()) :: [String.t()]
  def enabled(realm_id) do
    Repo.all(
      from(r in ModuleRealm, where: r.realm_id == ^realm_id and r.enabled, select: r.module)
    )
  end

  @doc "Enable or disable a module on a realm."
  @spec set_enabled(String.t(), integer(), boolean(), integer() | nil) ::
          {:ok, ModuleRealm.t()} | {:error, Ecto.Changeset.t()}
  def set_enabled(module, realm_id, enabled?, account_id \\ nil) do
    %ModuleRealm{}
    |> ModuleRealm.changeset(%{
      module: module,
      realm_id: realm_id,
      enabled: enabled?,
      updated_by_account_id: account_id
    })
    |> Repo.insert(
      on_conflict: {:replace, [:enabled, :updated_by_account_id, :updated_at]},
      conflict_target: [:module, :realm_id]
    )
  end

  @doc """
  A module's stored settings for a realm: `%{"key" => value}`. A realm's own row wins over the row that
  applies to every realm.
  """
  @spec settings(String.t(), integer()) :: %{String.t() => term()}
  def settings(module, realm_id) do
    from(s in ModuleSetting,
      where: s.module == ^module and s.realm_id in [0, ^realm_id],
      order_by: [asc: s.realm_id]
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn s, acc -> Map.put(acc, s.key, s.value["v"]) end)
  end

  @doc "Store one setting. `realm_id` 0 is the value for every realm."
  @spec put_setting(String.t(), integer(), String.t(), term(), integer() | nil) ::
          {:ok, ModuleSetting.t()} | {:error, Ecto.Changeset.t()}
  def put_setting(module, realm_id, key, value, account_id \\ nil) do
    %ModuleSetting{}
    |> ModuleSetting.changeset(%{
      module: module,
      realm_id: realm_id,
      key: key,
      value: %{"v" => value},
      updated_by_account_id: account_id
    })
    |> Repo.insert(
      on_conflict: {:replace, [:value, :updated_by_account_id, :updated_at]},
      conflict_target: [:module, :realm_id, :key]
    )
  end

  @doc """
  Run the Ecto migrations in `path` in the Postgres schema `prefix` (created if missing), which also holds their
  `schema_migrations`: a module's own tables (`Bezgelor.Modules.Migrate`). Running it again does nothing when
  everything has run. The migrator's table lock is not used: only the module registry migrates, one module at a
  time.
  """
  @spec migrate(Path.t(), String.t()) :: :ok
  def migrate(path, prefix) do
    Repo.query!(~s(CREATE SCHEMA IF NOT EXISTS "#{prefix}"))
    Ecto.Migrator.run(Repo, path, :up, all: true, prefix: prefix, log: false, migration_lock: false)
    :ok
  end
end
