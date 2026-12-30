defmodule BezgelorDb.Repo.Migrations.CreateHousingExpeditions do
  use Ecto.Migration

  # The expeditions of the housing plots: the plot a character goes back to when it leaves one. A new table
  # only: safe on a running server, an older release does not read it, and rolling back drops it.
  def change do
    create table(:character_plot_returns, primary_key: false) do
      add(:character_id, references(:characters, on_delete: :delete_all), primary_key: true)
      add(:residence_id, references(:residences, on_delete: :delete_all), null: false)
      add(:position, {:array, :float}, null: false)
      add(:rotation, {:array, :float}, null: false)

      timestamps(type: :utc_datetime)
    end
  end
end
