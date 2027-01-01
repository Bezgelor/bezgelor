defmodule BezgelorMod.AccountAchievements.Completion do
  @moduledoc "One achievement an account has completed (table `completions` of the schema `mod_account_achievements`)."
  use Ecto.Schema

  @schema_prefix "mod_account_achievements"
  @primary_key false
  schema "completions" do
    field(:account_id, :integer, primary_key: true)
    field(:achievement_id, :integer, primary_key: true)
    field(:first_character_id, :integer)
    field(:completed_at, :utc_datetime)
  end
end
