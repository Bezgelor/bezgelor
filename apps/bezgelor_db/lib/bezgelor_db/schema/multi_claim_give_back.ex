defmodule BezgelorDb.Schema.MultiClaimGiveBack do
  @moduledoc """
  The mark that an account got its lost Multi-Claim account items back, and which
  (`BezgelorDb.MultiClaimGiveBacks`).
  """
  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:account_id, :id, autogenerate: false}
  schema "multi_claim_give_backs" do
    field :account_item_ids, {:array, :integer}, default: []

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
