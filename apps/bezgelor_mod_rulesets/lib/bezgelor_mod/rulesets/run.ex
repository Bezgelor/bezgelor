defmodule BezgelorMod.Rulesets.Run do
  @moduledoc """
  One character's run of one ruleset (table `runs` of the schema `mod_rulesets`). `state` is `active`, `finished` (the
  last level reached), `fallen` (a Hardcore death) or `left`.
  """
  use Ecto.Schema

  @type t :: %__MODULE__{}

  @schema_prefix "mod_rulesets"
  schema "runs" do
    field(:realm_id, :integer)
    field(:character_id, :integer)
    field(:ruleset, :string)
    field(:state, :string, default: "active")
    field(:joined_at, :utc_datetime)
    field(:joined_level, :integer)
    field(:ended_at, :utc_datetime)
    field(:ended_level, :integer)
    field(:leave_at, :utc_datetime)
    field(:data, :map, default: %{})
  end
end
