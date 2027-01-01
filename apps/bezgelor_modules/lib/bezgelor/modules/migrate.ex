defmodule Bezgelor.Modules.Migrate do
  @moduledoc """
  A module's own tables. Its migrations (`migrations_path/0`, default `priv/migrations` of its app) run with
  `Ecto.Migrator` in the Postgres schema `mod_<id>`, which also holds the module's `schema_migrations`, so a
  module never touches core tables and uninstalling it is dropping its schema. Running it again does nothing
  when everything has run (`BezgelorDb.Modules.migrate/2`).
  """

  require Logger

  @doc "Run the module's pending migrations; a module without a migrations directory has nothing to run."
  @spec up(module(), atom()) :: :ok
  def up(module, id) do
    path = path(module)

    if File.dir?(path) do
      BezgelorDb.Modules.migrate(path, prefix(id))
    end

    :ok
  end

  @doc "The Postgres schema of module `id`."
  @spec prefix(atom()) :: String.t()
  def prefix(id), do: "mod_#{id}"

  defp path(module) do
    if function_exported?(module, :migrations_path, 0) do
      module.migrations_path()
    else
      case :application.get_application(module) do
        {:ok, app} -> Application.app_dir(app, "priv/migrations")
        :undefined -> ""
      end
    end
  end
end
