defmodule BezgelorDb.Repo.Migrations.AddCraftedByToItems do
  use Ecto.Migration

  # The character that crafted an item, and the same for its copy in a mail, the guild bank or the auction house.
  # Null: nobody did, or it was crafted before this was kept. No foreign key: an item outlives the character that
  # made it. Code from before the column neither reads nor writes it.
  def change do
    # A migration that has to wait longer than this stops, with nothing changed, and is run again.
    execute("SET LOCAL lock_timeout TO '5s'", "SET LOCAL lock_timeout TO '5s'")

    for table <- [
          :inventory_items,
          :character_mail_attachments,
          :guild_bank_items,
          :market_auctions
        ] do
      alter table(table) do
        add(:crafted_by, :bigint)
      end
    end
  end
end
