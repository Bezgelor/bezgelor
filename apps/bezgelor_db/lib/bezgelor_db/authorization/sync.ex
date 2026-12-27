defmodule BezgelorDb.Authorization.Sync do
  @moduledoc """
  Writes the permission registry and the role rules to the database (docs/design/roles-and-permissions.md):

    1. `permissions/0`: every permission in `BezgelorDb.Authorization.Registry` is upserted, with its
       domain as the `category`. Rows for keys no longer declared are left alone.
    2. `roles/0`: the built-in roles (`BezgelorDb.Authorization.Rules.builtin/0`) are created or
       brought up to date (description, protected, rule), then every role with a rule gets exactly
       its effective permissions in `role_permissions`. A role without a rule keeps its list.

  Both are idempotent. `BezgelorDb.Release.seed/0` (through `priv/repo/seeds/`) runs them, and so does
  the boot task (`start_link/1`) unless `config :bezgelor_db, sync_permissions_at_boot: false`, so a
  new permission reaches every role whose rule matches it without a seed run.
  """

  import Ecto.Query

  require Logger

  alias BezgelorDb.Authorization.{Registry, Rules}
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{Permission, Role, RolePermission}

  @doc "Upsert every declared permission. Returns `{inserted, updated}`."
  @spec permissions() :: {non_neg_integer(), non_neg_integer()}
  def permissions do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    existing = Repo.all(from(p in Permission, select: {p.key, p})) |> Map.new()

    Enum.reduce(Registry.all(), {0, 0}, fn permission, {ins, upd} ->
      case Map.get(existing, permission.key) do
        nil ->
          Repo.insert!(
            %Permission{
              key: permission.key,
              category: permission.domain,
              description: permission.description,
              inserted_at: now,
              updated_at: now
            },
            on_conflict: {:replace, [:description, :category, :updated_at]},
            conflict_target: :key
          )

          {ins + 1, upd}

        %Permission{category: category, description: description}
        when category == permission.domain and description == permission.description ->
          {ins, upd}

        row ->
          row
          |> Ecto.Changeset.change(
            category: permission.domain,
            description: permission.description,
            updated_at: now
          )
          |> Repo.update!()

          {ins, upd + 1}
      end
    end)
  end

  @doc """
  Create or update the built-in roles, then write every rule role's effective permissions.
  Returns `[{role_name, permission_count}]` for the roles with a rule.
  """
  @spec roles() :: [{String.t(), non_neg_integer()}]
  def roles do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    for %{name: name, description: description, rule: rule} <- Rules.builtin() do
      attrs = %{description: description, protected: true, rule: rule}

      case Repo.get_by(Role, name: name) do
        nil ->
          Repo.insert!(
            struct(Role, Map.merge(attrs, %{name: name, inserted_at: now, updated_at: now}))
          )

        %Role{description: ^description, protected: true, rule: ^rule} ->
          :ok

        role ->
          role |> Ecto.Changeset.change(Map.put(attrs, :updated_at, now)) |> Repo.update!()
      end
    end

    apply_rules()
  end

  @doc """
  Write the effective permissions of every role that has a rule (or of the given roles), adding
  and removing only what differs. Returns `[{role_name, permission_count}]`.
  """
  @spec apply_rules([Role.t()] | nil) :: [{String.t(), non_neg_integer()}]
  def apply_rules(roles \\ nil) do
    roles = roles || Repo.all(from(r in Role, where: not is_nil(r.rule), order_by: r.id))
    ids = Repo.all(from(p in Permission, select: {p.key, p.id})) |> Map.new()

    for %Role{rule: rule} = role <- roles, rule != nil do
      want =
        rule |> Rules.effective() |> Enum.flat_map(&List.wrap(Map.get(ids, &1))) |> MapSet.new()

      have =
        Repo.all(
          from(rp in RolePermission, where: rp.role_id == ^role.id, select: rp.permission_id)
        )
        |> MapSet.new()

      stale = MapSet.difference(have, want) |> MapSet.to_list()

      if stale != [] do
        Repo.delete_all(
          from(rp in RolePermission, where: rp.role_id == ^role.id and rp.permission_id in ^stale)
        )

        # The accounts that hold the role have less than their open pages read.
        BezgelorDb.Authorization.permissions_removed(role)
      end

      missing =
        for id <- MapSet.difference(want, have), do: %{role_id: role.id, permission_id: id}

      if missing != [] do
        Repo.insert_all(RolePermission, missing,
          on_conflict: :nothing,
          conflict_target: [:role_id, :permission_id]
        )
      end

      {role.name, MapSet.size(want)}
    end
  end

  @doc "Run both, as the seeds and the boot task do."
  @spec run() :: {{non_neg_integer(), non_neg_integer()}, [{String.t(), non_neg_integer()}]}
  def run do
    perms = permissions()
    {perms, roles()}
  end

  @doc false
  def child_spec(_opts) do
    %{id: __MODULE__, start: {Task, :start_link, [&boot/0]}, restart: :temporary}
  end

  @doc """
  The boot task: `run/0`, logged, never fatal (an unmigrated or unreachable database is a warning,
  and the seeds bring it up to date later).
  """
  @spec boot() :: :ok
  def boot do
    {{inserted, updated}, roles} = run()

    Logger.info(
      "Permissions: #{length(Registry.all())} declared (#{inserted} new, #{updated} changed); roles: " <>
        Enum.map_join(roles, ", ", fn {name, n} -> "#{name} #{n}" end)
    )
  rescue
    error -> Logger.warning("Permission sync at boot skipped: #{Exception.message(error)}")
  catch
    :exit, reason -> Logger.warning("Permission sync at boot skipped: #{inspect(reason)}")
  end
end
