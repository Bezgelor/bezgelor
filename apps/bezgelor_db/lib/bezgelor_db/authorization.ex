defmodule BezgelorDb.Authorization do
  @moduledoc """
  Authorization context for RBAC (Role-Based Access Control).

  ## Overview

  This module provides the primary interface for authorization operations:

  - Managing permissions (seeded, read-only)
  - Managing roles (CRUD, permission assignment)
  - Assigning roles to accounts
  - Checking permissions for accounts
  - Audit logging for admin actions

  ## Instance default roles

  An account holds the roles assigned to it and, on this realm, the instance's default roles
  (`BezgelorCore.Realm.default_roles/0`; "Tester" on the testing realm, none on production). The
  permission checks (`has_permission?/2`, `has_any_permission?/2`, `get_account_permissions/1`)
  count both; `get_account_roles/1` lists only the stored assignments. An assignment can be limited
  to one realm (`account_roles.realm_id`; nil is every realm): it counts only on that realm.

  ## Usage

      # Check if account has permission
      if Authorization.has_permission?(account, "users.ban") do
        # perform action
      end

      # Assign a role
      {:ok, _} = Authorization.assign_role(account, role, admin_account)

      # Log an admin action
      Authorization.log_action(admin, "user.ban", "account", target_id, %{reason: "..."})
  """

  import Ecto.Query

  require Logger

  alias BezgelorDb.Authorization.{DefaultRoles, Registry, Rules}
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{Account, Permission, Role, RolePermission, AccountRole, AdminAuditLog}

  # Refusals of one verb for one account within this many seconds of its last refusal row add to
  # that row instead of writing a new one (`log_gm_command/2`; a designed value).
  @denied_collapse_s 60

  # The outcomes of an audit entry whose permission check passed. A command that raised ("failed")
  # was allowed to run.
  @granted_outcomes ["ran", "failed"]

  # ============================================================================
  # Permission Functions
  # ============================================================================

  @doc """
  List all permissions.

  ## Returns

  List of all permissions ordered by category and key.
  """
  @spec list_permissions() :: [Permission.t()]
  def list_permissions do
    Permission
    |> order_by([p], [p.category, p.key])
    |> Repo.all()
  end

  @doc """
  List permissions grouped by category.

  ## Returns

  Map of category => [permissions]

  ## Example

      %{
        "user_management" => [%Permission{key: "users.view"}, ...],
        "character_management" => [%Permission{key: "characters.edit"}, ...]
      }
  """
  @spec list_permissions_by_category() :: %{String.t() => [Permission.t()]}
  def list_permissions_by_category do
    list_permissions()
    |> Enum.group_by(& &1.category)
  end

  @doc """
  Get a permission by its unique key.

  ## Parameters

  - `key` - The permission key (e.g., "users.ban")

  ## Returns

  - `Permission` struct if found
  - `nil` if not found
  """
  @spec get_permission_by_key(String.t()) :: Permission.t() | nil
  def get_permission_by_key(key) when is_binary(key) do
    Repo.get_by(Permission, key: key)
  end

  # ============================================================================
  # Role Functions
  # ============================================================================

  @doc """
  List all roles with permission counts.

  ## Returns

  List of roles with virtual `permission_count` field populated.
  """
  @spec list_roles() :: [Role.t()]
  def list_roles do
    Role
    |> order_by([r], r.name)
    |> preload(:permissions)
    |> Repo.all()
  end

  @doc """
  Get a role by ID with permissions preloaded.

  ## Parameters

  - `id` - The role ID

  ## Returns

  - `{:ok, role}` if found
  - `{:error, :not_found}` if not found
  """
  @spec get_role(integer()) :: {:ok, Role.t()} | {:error, :not_found}
  def get_role(id) when is_integer(id) do
    case Repo.get(Role, id) |> Repo.preload(:permissions) do
      nil -> {:error, :not_found}
      role -> {:ok, role}
    end
  end

  @doc """
  Get a role by name.

  ## Parameters

  - `name` - The role name

  ## Returns

  - `Role` struct if found
  - `nil` if not found
  """
  @spec get_role_by_name(String.t()) :: Role.t() | nil
  def get_role_by_name(name) when is_binary(name) do
    Repo.get_by(Role, name: name) |> Repo.preload(:permissions)
  end

  @doc """
  Get all permissions for a role.

  ## Parameters

  - `role` - The role struct (permissions will be preloaded if not already)

  ## Returns

  - List of Permission structs
  """
  @spec get_role_permissions(Role.t()) :: [Permission.t()]
  def get_role_permissions(%Role{} = role) do
    role = Repo.preload(role, :permissions)
    role.permissions
  end

  @doc """
  Create a new role.

  ## Parameters

  - `attrs` - Map with `:name`, optional `:description`

  ## Returns

  - `{:ok, role}` on success
  - `{:error, changeset}` on failure
  """
  @spec create_role(map()) :: {:ok, Role.t()} | {:error, Ecto.Changeset.t()}
  def create_role(attrs) do
    changeset = Role.changeset(%Role{}, attrs)

    with :ok <- check_default_role(changeset, []) do
      Repo.insert(changeset)
    end
  end

  @doc """
  Update a role's name or description.

  Protected roles can still have their description updated.

  ## Parameters

  - `role` - The role to update
  - `attrs` - Map with `:name` and/or `:description`

  ## Returns

  - `{:ok, role}` on success
  - `{:error, changeset}` on failure
  """
  @spec update_role(Role.t(), map()) :: {:ok, Role.t()} | {:error, Ecto.Changeset.t()}
  def update_role(role, attrs) do
    changeset = Role.changeset(role, attrs)

    if changed?(changeset, :name) or changed?(changeset, :rule) do
      with :ok <- check_default_role(changeset, stored_keys(role)), do: Repo.update(changeset)
    else
      Repo.update(changeset)
    end
  end

  # A role that is (or would become, by its name) one of this instance's default roles may not be
  # given tester or staff permissions where default roles may not hold them
  # (`BezgelorDb.Authorization.DefaultRoles`): the boot check alone would let an edit after boot
  # give every account those. `keys` are the role's permissions when it has no rule.
  defp check_default_role(changeset, keys) do
    keys =
      case Ecto.Changeset.get_field(changeset, :rule) do
        nil -> keys
        rule -> Rules.effective(rule)
      end

    case default_role_change(Ecto.Changeset.get_field(changeset, :name), keys) do
      :ok -> :ok
      {:error, msg} -> {:error, Ecto.Changeset.add_error(changeset, :name, msg)}
    end
  end

  defp default_role_change(name, keys) do
    case DefaultRoles.check_change(name, keys) do
      :ok ->
        :ok

      {:info, msg} ->
        Logger.info(msg)
        :ok

      {:error, msg} ->
        Logger.error("role #{inspect(name)} not changed: #{msg}")
        {:error, msg}
    end
  end

  defp stored_keys(%Role{id: nil}), do: []

  defp stored_keys(%Role{id: id}) do
    Repo.all(
      from(p in Permission,
        join: rp in RolePermission,
        on: rp.permission_id == p.id,
        where: rp.role_id == ^id,
        select: p.key
      )
    )
  end

  defp changed?(changeset, field), do: Map.has_key?(changeset.changes, field)

  @doc """
  Delete a role.

  Protected roles cannot be deleted.

  ## Parameters

  - `role` - The role to delete

  ## Returns

  - `{:ok, role}` on success
  - `{:error, :protected}` if role is protected
  - `{:error, changeset}` on other failure
  """
  @spec delete_role(Role.t()) :: {:ok, Role.t()} | {:error, :protected | Ecto.Changeset.t()}
  def delete_role(%Role{protected: true}), do: {:error, :protected}

  def delete_role(role) do
    holders = role_account_ids(role)

    with {:ok, deleted} <- Repo.delete(role) do
      # The assignments went with the role: for each account it is a role removed.
      Enum.each(holders, &role_removed(&1, 1))
      {:ok, deleted}
    end
  end

  @doc "The accounts `role` is assigned to (on any realm), each once."
  @spec role_account_ids(Role.t()) :: [integer()]
  def role_account_ids(%Role{id: id}) do
    Repo.all(
      from(ar in AccountRole, where: ar.role_id == ^id, distinct: true, select: ar.account_id)
    )
  end

  @doc """
  Say that `role` lost a permission: `[:bezgelor, :account, :permissions_removed]` for each account
  it is assigned to, so what stands on the account's permissions (its open admin pages,
  `BezgelorPortal.SessionEnd`) reads them again. `set_role_permissions/2` and
  `BezgelorDb.Authorization.Sync.apply_rules/1` call it.
  """
  @spec permissions_removed(Role.t()) :: :ok
  def permissions_removed(%Role{} = role) do
    for account_id <- role_account_ids(role) do
      :telemetry.execute([:bezgelor, :account, :permissions_removed], %{count: 1}, %{
        account_id: account_id,
        role_id: role.id
      })
    end

    :ok
  end

  @doc """
  Set the permissions for a role, replacing any existing permissions.

  ## Parameters

  - `role` - The role to update
  - `permission_ids` - List of permission IDs to assign

  ## Returns

  - `{:ok, role}` with permissions preloaded
  - `{:error, reason}` on failure
  """
  @spec set_role_permissions(Role.t(), [integer()]) :: {:ok, Role.t()} | {:error, any()}
  def set_role_permissions(role, permission_ids) when is_list(permission_ids) do
    keys = Repo.all(from(p in Permission, where: p.id in ^permission_ids, select: p.key))

    with :ok <- default_role_change(role.name, keys),
         had = stored_keys(role),
         {:ok, role} <- replace_role_permissions(role, permission_ids) do
      if had -- keys != [], do: permissions_removed(role)
      {:ok, role}
    end
  end

  defp replace_role_permissions(role, permission_ids) do
    Repo.transaction(fn ->
      # Delete existing role permissions
      from(rp in RolePermission, where: rp.role_id == ^role.id)
      |> Repo.delete_all()

      # Insert new role permissions
      entries =
        Enum.map(permission_ids, fn permission_id ->
          %{role_id: role.id, permission_id: permission_id}
        end)

      if length(entries) > 0 do
        Repo.insert_all(RolePermission, entries)
      end

      # Return role with fresh permissions
      Repo.preload(role, :permissions, force: true)
    end)
  end

  # ============================================================================
  # Account Role Functions
  # ============================================================================

  @doc """
  Get the roles assigned to an account that hold on this realm (assignments for every realm and for
  this one; not the instance's default roles).

  ## Parameters

  - `account` - The account (or account ID)

  ## Returns

  List of roles with permissions preloaded.
  """
  @spec get_account_roles(Account.t() | integer()) :: [Role.t()]
  def get_account_roles(%Account{id: id}), do: get_account_roles(id)

  def get_account_roles(account_id) when is_integer(account_id) do
    from(r in Role,
      join: ar in subquery(assignments(account_id)),
      on: ar.role_id == r.id,
      preload: :permissions
    )
    |> Repo.all()
  end

  @doc """
  Get all permissions for an account (union of all role permissions).

  ## Parameters

  - `account` - The account (or account ID)

  ## Returns

  List of unique permissions across all roles.
  """
  @spec get_account_permissions(Account.t() | integer()) :: [Permission.t()]
  def get_account_permissions(%Account{id: id}), do: get_account_permissions(id)

  def get_account_permissions(account_id) when is_integer(account_id) do
    from(p in Permission,
      join: rp in RolePermission,
      on: rp.permission_id == p.id,
      where: rp.role_id in subquery(held_role_ids(account_id)),
      distinct: true,
      order_by: [p.category, p.key]
    )
    |> Repo.all()
  end

  @doc """
  Assign a role to an account.

  ## Parameters

  - `account` - The account receiving the role
  - `role` - The role to assign
  - `assigner` - The admin account assigning the role (optional)
  - `opts` - `realm_id:` holds the role on that server instance only (docs/design/instances.md);
    without it the role holds on every realm

  ## Returns

  - `{:ok, account_role}` on success
  - `{:error, :already_assigned}` if role already assigned
  - `{:error, changeset}` on other failure
  """
  @spec assign_role(Account.t(), Role.t(), Account.t() | nil, keyword()) ::
          {:ok, AccountRole.t()} | {:error, :already_assigned | Ecto.Changeset.t()}
  def assign_role(account, role, assigner \\ nil, opts \\ []) do
    attrs = %{
      account_id: account.id,
      role_id: role.id,
      assigned_by: if(assigner, do: assigner.id),
      assigned_at: DateTime.utc_now() |> DateTime.truncate(:second),
      realm_id: Keyword.get(opts, :realm_id)
    }

    case %AccountRole{} |> AccountRole.changeset(attrs) |> Repo.insert() do
      {:ok, account_role} -> {:ok, account_role}
      {:error, %{errors: [account_id: _]}} -> {:error, :already_assigned}
      {:error, changeset} -> {:error, changeset}
    end
  end

  @doc """
  Remove a role from an account.

  ## Parameters

  - `account` - The account
  - `role` - The role to remove

  ## Returns

  - `{:ok, count}` with number of removed assignments (0 or 1)
  """
  @spec remove_role(Account.t(), Role.t()) :: {:ok, integer()}
  def remove_role(account, role) do
    {count, _} =
      from(ar in AccountRole,
        where: ar.account_id == ^account.id and ar.role_id == ^role.id
      )
      |> Repo.delete_all()

    role_removed(account.id, count)
    {:ok, count}
  end

  # A live connection that stands on the role ends with it (Bot Link), and the account's open
  # website pages are disconnected (BezgelorPortal.SessionEnd).
  defp role_removed(account_id, count) do
    :telemetry.execute([:bezgelor, :account, :role_removed], %{count: count}, %{
      account_id: account_id
    })
  end

  @doc """
  Check if an account has a specific permission.

  ## Parameters

  - `account` - The account (or account ID)
  - `permission_key` - The permission key to check (e.g., "users.ban")

  ## Returns

  `true` if the account has the permission, `false` otherwise.

  ## Example

      if Authorization.has_permission?(account, "users.ban") do
        # can ban users
      end
  """
  @spec has_permission?(Account.t() | integer(), String.t()) :: boolean()
  def has_permission?(%Account{id: id}, permission_key), do: has_permission?(id, permission_key)

  def has_permission?(account_id, permission_key) when is_integer(account_id) and is_binary(permission_key) do
    has_any_permission?(account_id, [permission_key])
  end

  @doc """
  Check if an account has any of the given permissions.

  ## Parameters

  - `account` - The account (or account ID)
  - `permission_keys` - List of permission keys to check

  ## Returns

  `true` if the account has at least one of the permissions, `false` otherwise.
  """
  @spec has_any_permission?(Account.t() | integer(), [String.t()]) :: boolean()
  def has_any_permission?(%Account{id: id}, permission_keys), do: has_any_permission?(id, permission_keys)

  def has_any_permission?(account_id, permission_keys) when is_integer(account_id) and is_list(permission_keys) do
    query =
      from(p in Permission,
        join: rp in RolePermission,
        on: rp.permission_id == p.id,
        where: rp.role_id in subquery(held_role_ids(account_id)) and p.key in ^permission_keys,
        select: count(p.id)
      )

    Repo.one(query) > 0
  end

  @doc """
  Whether `actor` may change `target`'s account (a ban, a closure, its second factor, its roles):
  only when the actor holds, on this realm, every staff permission the target holds
  (`BezgelorDb.Authorization.Registry.staff_keys/0`). Accounts with the same permissions may act on
  each other, and an account may act on itself.

  A role the target holds on another realm only counts too: the account is the same there.
  """
  @spec may_act_on?(Account.t() | integer(), Account.t() | integer()) :: boolean()
  def may_act_on?(%Account{id: id}, target), do: may_act_on?(id, target)
  def may_act_on?(actor, %Account{id: id}), do: may_act_on?(actor, id)
  def may_act_on?(id, id) when is_integer(id), do: true

  def may_act_on?(actor_id, target_id) when is_integer(actor_id) and is_integer(target_id) do
    held =
      from(rp in RolePermission,
        where: rp.role_id in subquery(held_role_ids(actor_id)),
        select: rp.permission_id
      )

    # The instance's default roles are not asked about: the actor holds them as well.
    more =
      from(p in Permission,
        join: rp in RolePermission,
        on: rp.permission_id == p.id,
        join: ar in AccountRole,
        on: ar.role_id == rp.role_id,
        where: ar.account_id == ^target_id and p.key in ^Registry.staff_keys(),
        where: p.id not in subquery(held)
      )

    not Repo.exists?(more)
  end

  @doc """
  Whether an account holds `permission_key` for the realm `realm_id`, which may be another server's
  realm (live deciding who may enter its test world). For this node's own realm it is
  `has_permission?/2`. For another realm only the account's assignments count, those for every
  realm and those for `realm_id`; this node's default roles describe this node only.
  """
  @spec has_permission_on_realm?(integer() | nil, String.t(), integer()) :: boolean()
  def has_permission_on_realm?(nil, _permission_key, _realm_id), do: false

  def has_permission_on_realm?(account_id, permission_key, realm_id) do
    account_id in holders_on_realm([account_id], permission_key, realm_id)
  end

  @doc """
  Of `account_ids`, those holding `permission_key` for the realm `realm_id`
  (`has_permission_on_realm?/3`), in one query.
  """
  @spec holders_on_realm([integer()], String.t(), integer()) :: [integer()]
  def holders_on_realm([], _permission_key, _realm_id), do: []

  def holders_on_realm(account_ids, permission_key, realm_id)
      when is_list(account_ids) and is_binary(permission_key) and is_integer(realm_id) do
    if realm_id == BezgelorCore.Realm.id() do
      Enum.filter(account_ids, &has_permission?(&1, permission_key))
    else
      from(ar in AccountRole,
        join: rp in RolePermission,
        on: rp.role_id == ar.role_id,
        join: p in Permission,
        on: p.id == rp.permission_id,
        where:
          ar.account_id in ^account_ids and p.key == ^permission_key and
            (is_nil(ar.realm_id) or ar.realm_id == ^realm_id),
        distinct: true,
        select: ar.account_id
      )
      |> Repo.all()
    end
  end

  @doc """
  The instance's default roles that exist in the database (`BezgelorCore.Realm.default_roles/0`,
  matched by name ignoring case): the roles every account holds on this realm.
  """
  @spec instance_default_roles() :: [Role.t()]
  def instance_default_roles do
    case default_role_names() do
      [] -> []
      names ->
        Repo.all(from(r in Role, where: fragment("lower(?)", r.name) in ^names, order_by: r.id))
    end
  end

  # The ids of the roles an account holds: its own assignments and the instance's default roles.
  defp held_role_ids(account_id) do
    names = default_role_names()

    assigned = from(ar in assignments(account_id), select: ar.role_id)

    case names do
      [] ->
        assigned

      names ->
        from(r in Role,
          where: r.id in subquery(assigned) or fragment("lower(?)", r.name) in ^names,
          select: r.id
        )
    end
  end

  # An account's role assignments that hold on this realm: those for every realm (realm_id nil) and
  # those for this one.
  defp assignments(account_id) do
    realm_id = BezgelorCore.Realm.id()

    from(ar in AccountRole,
      where: ar.account_id == ^account_id and (is_nil(ar.realm_id) or ar.realm_id == ^realm_id)
    )
  end

  defp default_role_names, do: Enum.map(BezgelorCore.Realm.default_roles(), &String.downcase/1)

  # ============================================================================
  # Audit Log Functions
  # ============================================================================

  @doc """
  Log an admin action.

  ## Parameters

  - `admin` - The admin account performing the action
  - `action` - The action being performed (e.g., "user.ban")
  - `target_type` - Type of target (e.g., "account", "character")
  - `target_id` - ID of the target entity
  - `details` - Map with action-specific details
  - `ip_address` - Optional IP address string

  ## Returns

  - `{:ok, log_entry}` on success
  - `{:error, changeset}` on failure
  """
  @spec log_action(Account.t(), String.t(), String.t() | nil, integer() | nil, map(), String.t() | nil) ::
          {:ok, AdminAuditLog.t()} | {:error, Ecto.Changeset.t()}
  def log_action(admin, action, target_type \\ nil, target_id \\ nil, details \\ %{}, ip_address \\ nil) do
    result =
      %AdminAuditLog{}
      |> AdminAuditLog.changeset(%{
        admin_account_id: admin.id,
        action: action,
        target_type: target_type,
        target_id: target_id,
        details: details,
        ip_address: ip_address
      })
      |> Repo.insert()

    # The event stream mirrors the audit log as admin.action (Bezgelor.Events.AuditBridge
    # turns this into an emit; this app sits below the stream and cannot call it).
    with {:ok, _entry} <- result do
      :telemetry.execute([:bezgelor, :admin, :audit], %{count: 1}, %{
        admin_account_id: admin.id,
        action: action,
        target_type: target_type,
        target_id: target_id
      })
    end

    result
  end

  @doc """
  Record a privileged chat command in the admin audit log (docs/design/roles-and-permissions.md):
  the action is `gm_command.<verb>`, the target the character that typed it, and `details` holds
  the command line, its arguments, the permission it needs and the outcome (`"ran"`, `"denied"`
  or `"failed"`). Does nothing for an account that does not exist; never raises.

  Refusals are collapsed: the first refusal of a verb for an account is a row of its own, and
  further refusals of that verb for that account within #{@denied_collapse_s} seconds of it add to
  that row (`"count"`, `"last_at"`, `"last_command"`) instead of writing new ones. A player who
  keeps asking for a command they may not run writes at most one row per verb a minute.
  """
  @spec log_gm_command(integer() | nil, map()) :: {:ok, AdminAuditLog.t()} | :skipped
  def log_gm_command(account_id, %{verb: verb} = details) when is_integer(account_id) do
    if Repo.exists?(from(a in Account, where: a.id == ^account_id)) do
      details = Map.new(details, fn {k, v} -> {to_string(k), v} end)
      action = "gm_command.#{verb}"

      collapsed = if details["outcome"] == "denied", do: add_refusal(account_id, action, details)

      case collapsed ||
             log_action(%{id: account_id}, action, "character", details["character_id"], details) do
        {:ok, entry} -> {:ok, entry}
        {:error, _} -> :skipped
      end
    else
      :skipped
    end
  rescue
    _ -> :skipped
  catch
    :exit, _ -> :skipped
  end

  def log_gm_command(_account_id, _details), do: :skipped

  @doc """
  Record a refused entry to a gated realm (`realms.required_permission`, the test world's entry
  gate) in the admin audit log: action `realm.entry_denied`, target the realm, `details` the
  permission, the door (`"realm_select"` on live's Change Realm, `"redeem"` at the handoff) and the
  outcome `"denied"`. Repeats by the same account within #{@denied_collapse_s} seconds add to one
  row (`"count"`), as for refused commands. Never raises.
  """
  @spec log_realm_refusal(integer() | nil, integer(), String.t(), String.t()) ::
          {:ok, AdminAuditLog.t()} | :skipped
  def log_realm_refusal(account_id, realm_id, permission_key, door) when is_integer(account_id) do
    details = %{
      "permission" => permission_key,
      "door" => door,
      "outcome" => "denied",
      "command" => door
    }

    if Repo.exists?(from(a in Account, where: a.id == ^account_id)) do
      case add_refusal(account_id, "realm.entry_denied", details) ||
             log_action(%{id: account_id}, "realm.entry_denied", "realm", realm_id, details) do
        {:ok, entry} -> {:ok, entry}
        {:error, _} -> :skipped
      end
    else
      :skipped
    end
  rescue
    _ -> :skipped
  catch
    :exit, _ -> :skipped
  end

  def log_realm_refusal(_account_id, _realm_id, _permission_key, _door), do: :skipped

  # The refusal row of `action` for this account written in the last @denied_collapse_s seconds on
  # this realm, its count raised by one: `{:ok, entry}`, or nil when there is none (bez-vxk1: every
  # refused privileged request from an ordinary player was a row of its own, so repeating one
  # could bury the staff entries). Two refusals at the same instant may both write a row; the
  # bound is per minute, not exact.
  defp add_refusal(account_id, action, details) do
    since = DateTime.add(DateTime.utc_now(), -@denied_collapse_s, :second)
    realm_id = BezgelorCore.Realm.id()

    latest =
      from(l in AdminAuditLog,
        where:
          l.admin_account_id == ^account_id and l.action == ^action and l.realm_id == ^realm_id and
            l.inserted_at >= ^since and fragment("?->>'outcome'", l.details) == "denied",
        order_by: [desc: l.id],
        limit: 1,
        select: l.id
      )
      |> Repo.one()

    if latest do
      now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
      command = to_string(details["command"] || "")

      {1, [entry]} =
        from(l in AdminAuditLog,
          where: l.id == ^latest,
          select: l,
          update: [
            set: [
              details:
                fragment(
                  "coalesce(?, '{}'::jsonb) || jsonb_build_object('count', coalesce((?->>'count')::int, 1) + 1, 'last_at', ?::text, 'last_command', ?::text)",
                  l.details,
                  l.details,
                  ^now,
                  ^command
                )
            ]
          ]
        )
        |> Repo.update_all([])

      {:ok, entry}
    end
  end

  @doc """
  Query audit log entries with filters.

  ## Options

  - `:admin_id` - Filter by admin account ID
  - `:action` - Filter by action (exact match or prefix with *)
  - `:target_type` - Filter by target type
  - `:target_id` - Filter by target ID
  - `:result` - Filter by permission result, `:granted` or `:denied` (`audit_result/1`)
  - `:from` - Filter entries after this datetime
  - `:to` - Filter entries before this datetime
  - `:limit` - Maximum number of entries to return (default 100)
  - `:offset` - Number of entries to skip (for pagination)

  ## Returns

  List of audit log entries, most recent first.
  """
  @spec list_audit_log(keyword()) :: [AdminAuditLog.t()]
  def list_audit_log(opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    offset = Keyword.get(opts, :offset, 0)

    query =
      from(log in AdminAuditLog,
        order_by: [desc: log.inserted_at],
        limit: ^limit,
        offset: ^offset,
        preload: [:admin_account]
      )

    query
    |> maybe_filter_by_admin(opts[:admin_id])
    |> maybe_filter_by_action(opts[:action])
    |> maybe_filter_by_target_type(opts[:target_type])
    |> maybe_filter_by_target_id(opts[:target_id])
    |> maybe_filter_by_result(opts[:result])
    |> maybe_filter_by_date_range(opts[:from], opts[:to])
    |> Repo.all()
  end

  defp maybe_filter_by_admin(query, nil), do: query
  defp maybe_filter_by_admin(query, admin_id) do
    from(log in query, where: log.admin_account_id == ^admin_id)
  end

  defp maybe_filter_by_action(query, nil), do: query
  defp maybe_filter_by_action(query, action) do
    if String.ends_with?(action, "*") do
      prefix = String.trim_trailing(action, "*")
      from(log in query, where: like(log.action, ^"#{prefix}%"))
    else
      from(log in query, where: log.action == ^action)
    end
  end

  defp maybe_filter_by_target_type(query, nil), do: query
  defp maybe_filter_by_target_type(query, target_type) do
    from(log in query, where: log.target_type == ^target_type)
  end

  defp maybe_filter_by_target_id(query, nil), do: query
  defp maybe_filter_by_target_id(query, target_id) do
    from(log in query, where: log.target_id == ^target_id)
  end

  defp maybe_filter_by_result(query, nil), do: query

  defp maybe_filter_by_result(query, :granted) do
    from(log in query, where: fragment("?->>'outcome'", log.details) in ^@granted_outcomes)
  end

  defp maybe_filter_by_result(query, :denied) do
    from(log in query, where: fragment("?->>'outcome'", log.details) == "denied")
  end

  defp maybe_filter_by_date_range(query, nil, nil), do: query
  defp maybe_filter_by_date_range(query, from, nil) do
    from(log in query, where: log.inserted_at >= ^from)
  end
  defp maybe_filter_by_date_range(query, nil, to) do
    from(log in query, where: log.inserted_at <= ^to)
  end
  defp maybe_filter_by_date_range(query, from, to) do
    from(log in query, where: log.inserted_at >= ^from and log.inserted_at <= ^to)
  end

  @doc """
  The permission result of an audit entry, from the outcome in its details: `:granted` (`"ran"` or
  `"failed"`), `:denied`, or nil for an entry without an outcome (portal actions).
  """
  @spec audit_result(AdminAuditLog.t()) :: :granted | :denied | nil
  def audit_result(%AdminAuditLog{details: %{"outcome" => "denied"}}), do: :denied

  def audit_result(%AdminAuditLog{details: %{"outcome" => o}}) when o in @granted_outcomes,
    do: :granted

  def audit_result(%AdminAuditLog{}), do: nil

  @doc """
  Get audit history for a specific admin account.

  ## Parameters

  - `admin` - The admin account (or account ID)
  - `opts` - Options (same as `list_audit_log/1`)

  ## Returns

  List of audit log entries by this admin.
  """
  @spec get_account_audit_history(Account.t() | integer(), keyword()) :: [AdminAuditLog.t()]
  def get_account_audit_history(admin_or_id, opts \\ [])
  def get_account_audit_history(%Account{id: id}, opts), do: get_account_audit_history(id, opts)

  def get_account_audit_history(admin_id, opts) when is_integer(admin_id) do
    list_audit_log(Keyword.put(opts, :admin_id, admin_id))
  end
end
