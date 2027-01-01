defmodule BezgelorDb.Schema.ModuleReward do
  @moduledoc """
  A reward a server module has paid a character by mail, once per `key` (`BezgelorDb.Modules.reward_once/5`).
  `mail_id` is the mail it came in; the mail itself can be deleted, the row stays.
  """
  use Ecto.Schema

  @primary_key false
  schema "module_rewards" do
    field(:module, :string, primary_key: true)
    field(:realm_id, :integer, primary_key: true)
    field(:character_id, :integer, primary_key: true)
    field(:key, :string, primary_key: true)
    field(:mail_id, :integer)

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
