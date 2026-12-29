defmodule BezgelorDb.Repo.Migrations.AddItemLevelToGuildBankAndAuctions do
  use Ecto.Migration

  # The level, quality and Prime tier of one copy (BezgelorData.ScaledItems), as in `inventory_items`, for an item in
  # the guild bank or the auction house. An auction's `item_level` and `item_quality` are its search fields, so there
  # the copy's own are `copy_level` and `copy_quality`. Null: the item has those of its Item2 row.
  def change do
    # A migration that has to wait longer than this stops, with nothing changed, and is run again.
    execute("SET LOCAL lock_timeout TO '5s'", "SET LOCAL lock_timeout TO '5s'")

    alter table(:guild_bank_items) do
      add :item_level, :integer
      add :item_quality, :integer
      add :prime_tier, :integer
    end

    alter table(:market_auctions) do
      add :copy_level, :integer
      add :copy_quality, :integer
      add :prime_tier, :integer
    end
  end
end
