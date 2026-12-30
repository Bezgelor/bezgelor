defmodule BezgelorDb.Schema.CharacterPlotReturn do
  @moduledoc """
  The residence a character entered a housing expedition from, and where it stood there: the place the
  expedition's way out leads to (`BezgelorWorld.Housing.PlotReturn`).
  """
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  @primary_key false
  schema "character_plot_returns" do
    belongs_to(:character, BezgelorDb.Schema.Character, primary_key: true)
    belongs_to(:residence, BezgelorDb.Schema.Residence)
    field(:position, {:array, :float})
    field(:rotation, {:array, :float})

    timestamps(type: :utc_datetime)
  end

  @fields ~w(character_id residence_id position rotation)a

  def changeset(row, attrs) do
    row
    |> cast(attrs, @fields)
    |> validate_required(@fields)
    |> validate_length(:position, is: 3)
    |> validate_length(:rotation, is: 3)
    |> foreign_key_constraint(:character_id)
    |> foreign_key_constraint(:residence_id)
  end
end
