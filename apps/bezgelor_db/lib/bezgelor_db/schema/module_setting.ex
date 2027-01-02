defmodule BezgelorDb.Schema.ModuleSetting do
  @moduledoc """
  One setting of a server module (`BezgelorDb.Modules`). `realm_id` 0 applies to every realm; a row with a
  realm id overrides it there. The value is stored as `%{"v" => value}` so any JSON scalar fits.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key false
  schema "module_settings" do
    field(:module, :string, primary_key: true)
    field(:realm_id, :integer, primary_key: true, default: 0)
    field(:key, :string, primary_key: true)
    field(:value, :map)
    field(:updated_by_account_id, :integer)

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{}

  def changeset(row, attrs) do
    row
    |> cast(attrs, [:module, :realm_id, :key, :value, :updated_by_account_id])
    |> validate_required([:module, :realm_id, :key, :value])
  end
end
