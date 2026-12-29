defmodule BezgelorDb.Repo.Migrations.AddRenownDayToCharacterCurrencies do
  use Ecto.Migration

  # The open-world daily renown count of a character (BezgelorDb.Inventory.add_renown/3). Two columns with
  # constant defaults, no rewrite of rows: safe on a running server, an older release does not read them,
  # and rolling back drops them.
  def change do
    alter table(:character_currencies) do
      add(:renown_day, :date)
      add(:renown_day_count, :integer, null: false, default: 0)
    end
  end
end
