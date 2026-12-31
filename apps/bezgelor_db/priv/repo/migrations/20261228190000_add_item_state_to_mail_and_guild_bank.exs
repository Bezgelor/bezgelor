defmodule BezgelorDb.Repo.Migrations.AddItemStateToMailAndGuildBank do
  use Ecto.Migration

  # The state of an item that its snapshot in a mail or in the guild bank had no place for: the circuit of
  # crafted gear, its runes and how many of its imbuements are done (as in `inventory_items`).
  def change do
    # A migration that has to wait longer than this stops, with nothing changed, and is run again.
    execute("SET LOCAL lock_timeout TO '5s'", "SET LOCAL lock_timeout TO '5s'")

    for table <- [:character_mail_attachments, :guild_bank_items] do
      alter table(table) do
        add :circuit, :map
        add :runes, :map
        add :imbuement_progress, :integer, null: false, default: 0
      end
    end
  end
end
