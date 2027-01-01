defmodule BezgelorDb.Schema.ModuleRealm do
  @moduledoc "Whether a server module is enabled on a realm (`BezgelorDb.Modules`)."
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key false
  schema "module_realms" do
    field(:module, :string, primary_key: true)
    field(:realm_id, :integer, primary_key: true)
    field(:enabled, :boolean, default: false)
    field(:updated_by_account_id, :integer)

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{}

  def changeset(row, attrs) do
    row
    |> cast(attrs, [:module, :realm_id, :enabled, :updated_by_account_id])
    |> validate_required([:module, :realm_id, :enabled])
  end
end
