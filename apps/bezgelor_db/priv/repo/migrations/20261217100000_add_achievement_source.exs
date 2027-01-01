defmodule BezgelorDb.Repo.Migrations.AddAchievementSource do
  use Ecto.Migration

  # Where a completed achievement came from: "play" (the character did it, or a GM or the portal gave it) or
  # "account" (a server module gave it from another character of the account, see apps/bezgelor_modules).
  # The realm-first check and the first-completions list ignore "account" rows.
  def change do
    alter table(:achievements) do
      add(:source, :string, null: false, default: "play")
    end
  end
end
