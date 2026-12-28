defmodule BezgelorDb.Repo.Migrations.AddItemLevel do
  use Ecto.Migration

  # The level, quality and Prime tier of one copy of an item whose level is not fixed
  # (BezgelorData.ScaledItems). Null: the item has the level and quality of its Item2 row.
  def change do
    for table <- [:inventory_items, :character_mail_attachments] do
      alter table(table) do
        add(:item_level, :integer)
        add(:item_quality, :integer)
        add(:prime_tier, :integer)
      end
    end
  end
end
