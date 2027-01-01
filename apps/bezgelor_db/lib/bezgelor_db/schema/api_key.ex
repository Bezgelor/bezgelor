defmodule BezgelorDb.Schema.ApiKey do
  @moduledoc """
  A key a program reads this server's data with (`BezgelorDb.ApiKeys`). The key itself is shown once and never
  stored: `key_hash` is its SHA-256.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @type t :: %__MODULE__{}

  @most_per_minute 6_000

  schema "api_keys" do
    field(:name, :string)
    field(:contact, :string)
    field(:permissions, {:array, :string}, default: [])
    field(:per_minute, :integer, default: 60)
    field(:key_hash, :binary, redact: true)
    field(:created_by, :integer)
    field(:last_used_at, :utc_datetime)
    field(:expires_at, :utc_datetime)
    field(:revoked_at, :utc_datetime)

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc "What staff choose for a new key. `known` are the permissions there are."
  @spec changeset(t(), map(), [String.t()]) :: Ecto.Changeset.t()
  def changeset(key, attrs, known) do
    key
    |> cast(attrs, [:name, :contact, :permissions, :per_minute, :expires_at])
    |> update_change(:permissions, &Enum.uniq/1)
    |> validate_required([:name, :contact, :per_minute])
    |> validate_length(:name, max: 60)
    |> validate_length(:contact, max: 120)
    |> validate_subset(:permissions, known)
    |> validate_number(:per_minute,
      greater_than: 0,
      less_than_or_equal_to: @most_per_minute
    )
    |> validate_change(:expires_at, fn :expires_at, at ->
      if DateTime.after?(at, DateTime.utc_now()), do: [], else: [expires_at: "is in the past"]
    end)
    |> something_to_read()
  end

  defp something_to_read(changeset) do
    if get_field(changeset, :permissions) in [nil, []],
      do: add_error(changeset, :permissions, "choose at least one"),
      else: changeset
  end
end
