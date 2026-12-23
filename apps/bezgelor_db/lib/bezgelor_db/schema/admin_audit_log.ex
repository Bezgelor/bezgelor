defmodule BezgelorDb.Schema.AdminAuditLog do
  @moduledoc """
  Database schema for admin action audit logging.

  Records all administrative actions for accountability and debugging.

  ## Fields

  - `admin_account_id` - The admin who performed the action
  - `action` - The action performed (e.g., "user.ban", "character.grant_item")
  - `target_type` - Type of target (e.g., "account", "character")
  - `target_id` - ID of the target entity
  - `details` - JSON map with action-specific details
  - `ip_address` - IP address of the admin
  - `realm_id` - The server instance (realm) the action was taken on (docs/design/instances.md); set
    to this node's realm when the entry is written
  """

  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{
          id: integer() | nil,
          admin_account_id: integer() | nil,
          action: String.t() | nil,
          target_type: String.t() | nil,
          target_id: integer() | nil,
          details: map() | nil,
          ip_address: String.t() | nil,
          realm_id: integer() | nil,
          inserted_at: DateTime.t() | nil
        }

  schema "admin_audit_log" do
    belongs_to :admin_account, BezgelorDb.Schema.Account

    field :action, :string
    field :target_type, :string
    field :target_id, :integer
    field :details, :map
    field :ip_address, BezgelorDb.Schema.InetText
    field :realm_id, :integer

    timestamps(updated_at: false, type: :utc_datetime)
  end

  @doc """
  Changeset for creating an audit log entry.
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(audit_log, attrs) do
    audit_log
    |> cast(attrs, [
      :admin_account_id,
      :action,
      :target_type,
      :target_id,
      :details,
      :ip_address,
      :realm_id
    ])
    |> put_realm()
    |> validate_required([:action])
  end

  defp put_realm(changeset) do
    if get_field(changeset, :realm_id),
      do: changeset,
      else: put_change(changeset, :realm_id, BezgelorCore.Realm.id())
  end
end
