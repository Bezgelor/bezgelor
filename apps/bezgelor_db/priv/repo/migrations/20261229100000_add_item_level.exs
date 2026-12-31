defmodule BezgelorDb.Repo.Migrations.AddItemLevel do
  use Ecto.Migration

  # The level, quality and Prime tier of one copy of an item whose level is not fixed
  # (BezgelorData.ScaledItems). Null: the item has the level and quality of its Item2 row.
  def change do
    # A migration that has to wait longer than this stops, with nothing changed, and is run again.
    execute("SET LOCAL lock_timeout TO '5s'", "SET LOCAL lock_timeout TO '5s'")

    for table <- [:inventory_items, :character_mail_attachments] do
      alter table(table) do
        add(:item_level, :integer)
        add(:item_quality, :integer)
        add(:prime_tier, :integer)
      end
    end
  end
end
