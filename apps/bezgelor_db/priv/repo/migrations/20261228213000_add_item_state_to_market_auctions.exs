defmodule BezgelorDb.Repo.Migrations.AddItemStateToMarketAuctions do
  use Ecto.Migration

  # The state of a listed item its auction had no place for: the circuit of crafted gear, its runes and how many of
  # its imbuements are done (as in `inventory_items`).
  def change do
    # A migration that has to wait longer than this stops, with nothing changed, and is run again.
    execute("SET LOCAL lock_timeout TO '5s'", "SET LOCAL lock_timeout TO '5s'")

    alter table(:market_auctions) do
      add :circuit, :map
      add :runes, :map
      add :imbuement_progress, :integer, null: false, default: 0
    end
  end
end
