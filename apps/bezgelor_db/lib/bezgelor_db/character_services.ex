defmodule BezgelorDb.CharacterServices do
  @moduledoc """
  A character's everyday-service state: the bind point (BindPoint.tbl row), the
  ExtraBankSlots entitlement bought for the bank, and when the Recall cooldown
  ends (`characters.bind_point_id`, `bank_slots_bought`, `recall_ready_at`),
  when the death dialog's Wake Here cooldown ends (`wake_here_ready_at`), when the Stuck
  window's free death is ready again (`stuck_ready_at`), and a Provisionary mount licence's buff
  (`rental_mount_spell`, `rental_mount_until`).

  Plain reads and writes; the rules (which bind points exist, what a bank slot
  costs, the cooldown) live in `BezgelorWorld.BindPoint`, `BezgelorWorld.Bank`
  and `BezgelorWorld.Recall`. Writes are idempotent (they set values).
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{AccountEntitlement, Character, CharacterEntitlement}

  @type state :: %{
          bind_point_id: non_neg_integer(),
          bank_slots_bought: non_neg_integer(),
          recall_ready_at: DateTime.t() | nil,
          wake_here_ready_at: DateTime.t() | nil,
          rental_mount_spell: non_neg_integer() | nil,
          rental_mount_until: DateTime.t() | nil,
          stuck_ready_at: DateTime.t() | nil
        }

  @doc "The service state of a character, or nil when it doesn't exist."
  @spec get(integer()) :: state() | nil
  def get(character_id) do
    Character
    |> where([c], c.id == ^character_id)
    |> select([c], %{
      bind_point_id: c.bind_point_id,
      bank_slots_bought: c.bank_slots_bought,
      recall_ready_at: c.recall_ready_at,
      wake_here_ready_at: c.wake_here_ready_at,
      rental_mount_spell: c.rental_mount_spell,
      rental_mount_until: c.rental_mount_until,
      stuck_ready_at: c.stuck_ready_at
    })
    |> Repo.one()
  end

  @doc """
  The bank bag slots a character bought with credits (`own`), its account's count of
  the entitlement `entitlement_id` (`account`) and the character's own count of it
  (`claimed`), or nil when the character doesn't exist.
  """
  @spec bank_slots(integer(), integer()) ::
          %{own: non_neg_integer(), account: non_neg_integer(), claimed: non_neg_integer()} | nil
  def bank_slots(character_id, entitlement_id) do
    Character
    |> where([c], c.id == ^character_id)
    |> join(:left, [c], e in AccountEntitlement,
      on: e.account_id == c.account_id and e.entitlement_id == ^entitlement_id
    )
    |> join(:left, [c], ce in CharacterEntitlement,
      on: ce.character_id == c.id and ce.entitlement_id == ^entitlement_id
    )
    |> select([c, e, ce], %{
      own: c.bank_slots_bought,
      account: coalesce(e.amount, 0),
      claimed: coalesce(ce.amount, 0)
    })
    |> Repo.one()
  end

  @doc "Bind a character to a BindPoint.tbl row (0 clears it)."
  @spec set_bind_point(integer(), non_neg_integer()) :: :ok | {:error, :not_found}
  def set_bind_point(character_id, bind_point_id) do
    write(character_id, bind_point_id: bind_point_id)
  end

  @doc "Set the number of bank bag slots bought (the ExtraBankSlots entitlement)."
  @spec set_bank_slots_bought(integer(), non_neg_integer()) :: :ok | {:error, :not_found}
  def set_bank_slots_bought(character_id, count) when count >= 0 do
    write(character_id, bank_slots_bought: count)
  end

  @doc "Record when the Recall cooldown ends (nil clears it)."
  @spec set_recall_ready_at(integer(), DateTime.t() | nil) :: :ok | {:error, :not_found}
  def set_recall_ready_at(character_id, ready_at) do
    write(character_id, recall_ready_at: ready_at && DateTime.truncate(ready_at, :second))
  end

  @doc "Record when the Wake Here cooldown ends (nil clears it; `BezgelorWorld.Death`)."
  @spec set_wake_here_ready_at(integer(), DateTime.t() | nil) :: :ok | {:error, :not_found}
  def set_wake_here_ready_at(character_id, ready_at) do
    write(character_id, wake_here_ready_at: ready_at && DateTime.truncate(ready_at, :second))
  end

  @doc "Record when the Stuck window's free death is ready again (nil clears it; `BezgelorWorld.Recall`)."
  @spec set_stuck_ready_at(integer(), DateTime.t() | nil) :: :ok | {:error, :not_found}
  def set_stuck_ready_at(character_id, ready_at) do
    write(character_id, stuck_ready_at: ready_at && DateTime.truncate(ready_at, :second))
  end

  @doc """
  Record a Provisionary mount licence's buff: the licence spell and when the buff
  ends (`BezgelorWorld.Zone.RentalMountHooks`). nil for both clears it.
  """
  @spec set_rental_mount(integer(), non_neg_integer() | nil, DateTime.t() | nil) ::
          :ok | {:error, :not_found}
  def set_rental_mount(character_id, spell4_id, until) do
    write(character_id,
      rental_mount_spell: spell4_id,
      rental_mount_until: until && DateTime.truncate(until, :second)
    )
  end

  @doc """
  Milliseconds left on the Recall cooldown at `now` (0 when it is over or was
  never started).
  """
  @spec recall_remaining_ms(state() | nil, DateTime.t()) :: non_neg_integer()
  def recall_remaining_ms(nil, _now), do: 0
  def recall_remaining_ms(%{recall_ready_at: nil}, _now), do: 0

  def recall_remaining_ms(%{recall_ready_at: ready_at}, now),
    do: max(DateTime.diff(ready_at, now, :millisecond), 0)

  defp write(character_id, fields) do
    {count, _} =
      Character
      |> where([c], c.id == ^character_id)
      |> Repo.update_all(
        set: fields ++ [updated_at: DateTime.truncate(DateTime.utc_now(), :second)]
      )

    if count == 1, do: :ok, else: {:error, :not_found}
  end
end
