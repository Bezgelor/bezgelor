defmodule BezgelorDb.Schema.CharacterBuff do
  @moduledoc """
  A persistent buff of a character, for the next login: its spell, its stacks, the milliseconds each of its rows
  (Spell4Effects id, as a string) had left when it was written, nil for one that lasts until removed, and when that was.
  """
  use Ecto.Schema

  @type t :: %__MODULE__{}

  schema "character_buffs" do
    belongs_to(:character, BezgelorDb.Schema.Character)
    field(:spell4_id, :integer)
    field(:stacks, :integer, default: 1)
    field(:rows, :map)
    field(:kept_at, :utc_datetime_usec)
  end
end
