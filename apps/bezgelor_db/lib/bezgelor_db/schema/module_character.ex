defmodule BezgelorDb.Schema.ModuleCharacter do
  @moduledoc "A character a server module owns, on an account of kind `\"module\"` (`BezgelorDb.Modules`)."
  use Ecto.Schema

  @primary_key false
  schema "module_characters" do
    field(:module, :string, primary_key: true)
    field(:realm_id, :integer, primary_key: true)
    field(:name, :string, primary_key: true)
    field(:account_id, :integer)
    field(:character_id, :integer)

    timestamps(type: :utc_datetime)
  end
end
