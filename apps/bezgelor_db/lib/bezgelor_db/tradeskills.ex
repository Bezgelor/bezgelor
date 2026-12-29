defmodule BezgelorDb.Tradeskills do
  @moduledoc """
  Persistence for tradeskills, crafting and gathering: a character's
  tradeskills (XP, active, talents), the schematics it was taught or discovered,
  its supply satchel and its crafting state. The rules are in
  `BezgelorWorld.Tradeskills` and `BezgelorWorld.Crafting`; this module only
  stores rows.

  Writes are upserts of absolute values or atomic increments, so a retried
  write is harmless; the craft itself runs in one transaction with the
  inventory (`BezgelorWorld.Crafting`).
  """

  import Ecto.Query

  alias BezgelorDb.Repo

  alias BezgelorDb.Schema.{
    CharacterCraftingState,
    CharacterSchematic,
    CharacterSupplySatchel,
    CharacterTradeskill
  }

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  # -- tradeskills ---------------------------------------------------------------

  @doc "A character's tradeskills: `[%{tradeskill_id, xp, active, talent_points, talents}]`, by tradeskill id."
  @spec list_tradeskills(integer()) :: [map()]
  def list_tradeskills(character_id) do
    CharacterTradeskill
    |> where([t], t.character_id == ^character_id)
    |> order_by([t], t.tradeskill_id)
    |> select([t], %{
      tradeskill_id: t.tradeskill_id,
      xp: t.xp,
      active: t.active,
      talent_points: t.talent_points,
      talents: t.talents
    })
    |> Repo.all()
  end

  @doc "Store a tradeskill (absolute values; inserts it if new)."
  @spec put_tradeskill(integer(), integer(), map()) :: :ok
  def put_tradeskill(character_id, tradeskill_id, attrs) do
    t = now()
    fields = Map.take(attrs, [:xp, :active, :talent_points, :talents])

    Repo.insert_all(
      CharacterTradeskill,
      [Map.merge(%{character_id: character_id, tradeskill_id: tradeskill_id, inserted_at: t, updated_at: t}, fields)],
      on_conflict: {:replace, Map.keys(fields) ++ [:updated_at]},
      conflict_target: [:character_id, :tradeskill_id]
    )

    :ok
  end

  @doc "Add XP to a known tradeskill atomically. Returns `{:ok, new_xp}` or `{:error, :not_known}`."
  @spec add_xp(integer(), integer(), non_neg_integer()) :: {:ok, non_neg_integer()} | {:error, :not_known}
  def add_xp(character_id, tradeskill_id, amount) do
    {count, rows} =
      CharacterTradeskill
      |> where([t], t.character_id == ^character_id and t.tradeskill_id == ^tradeskill_id)
      |> select([t], t.xp)
      |> Repo.update_all(inc: [xp: amount], set: [updated_at: now()])

    case {count, rows} do
      {1, [xp]} -> {:ok, xp}
      _ -> {:error, :not_known}
    end
  end

  @doc "Forget a tradeskill entirely (admin). Returns the rows removed."
  @spec delete_tradeskill(integer(), integer()) :: non_neg_integer()
  def delete_tradeskill(character_id, tradeskill_id) do
    {count, _} =
      CharacterTradeskill
      |> where([t], t.character_id == ^character_id and t.tradeskill_id == ^tradeskill_id)
      |> Repo.delete_all()

    count
  end

  # -- schematics ------------------------------------------------------------------

  @doc "A character's stored schematics: `[%{schematic_id, tradeskill_id, learned, discovery_x, discovery_y}]`."
  @spec list_schematics(integer()) :: [map()]
  def list_schematics(character_id) do
    CharacterSchematic
    |> where([s], s.character_id == ^character_id)
    |> order_by([s], s.schematic_id)
    |> select([s], %{
      schematic_id: s.schematic_id,
      tradeskill_id: s.tradeskill_id,
      learned: s.learned,
      discovery_x: s.discovery_x,
      discovery_y: s.discovery_y
    })
    |> Repo.all()
  end

  @doc "Mark a schematic learned (keeps a variant's grid coordinates). Returns `true` when it was not learned before."
  @spec learn_schematic(integer(), integer(), integer()) :: boolean()
  def learn_schematic(character_id, schematic_id, tradeskill_id) do
    t = now()

    before =
      CharacterSchematic
      |> where([s], s.character_id == ^character_id and s.schematic_id == ^schematic_id)
      |> select([s], s.learned)
      |> Repo.one()

    Repo.insert_all(
      CharacterSchematic,
      [%{character_id: character_id, schematic_id: schematic_id, tradeskill_id: tradeskill_id, learned: true, inserted_at: t, updated_at: t}],
      on_conflict: {:replace, [:learned, :updated_at]},
      conflict_target: [:character_id, :schematic_id]
    )

    before != true
  end

  @doc """
  Give a discoverable variant its grid centre for this character, unless it
  already has one. Returns the stored `{x, y}`.
  """
  @spec ensure_discovery(integer(), integer(), integer(), {float(), float()}) :: {float(), float()}
  def ensure_discovery(character_id, schematic_id, tradeskill_id, {x, y}) do
    t = now()

    Repo.insert_all(
      CharacterSchematic,
      [
        %{
          character_id: character_id,
          schematic_id: schematic_id,
          tradeskill_id: tradeskill_id,
          learned: false,
          discovery_x: x,
          discovery_y: y,
          inserted_at: t,
          updated_at: t
        }
      ],
      on_conflict: :nothing,
      conflict_target: [:character_id, :schematic_id]
    )

    CharacterSchematic
    |> where([s], s.character_id == ^character_id and s.schematic_id == ^schematic_id)
    |> select([s], {s.discovery_x, s.discovery_y})
    |> Repo.one()
    |> case do
      {nil, nil} -> {x, y}
      coords -> coords
    end
  end

  @doc "Forget a stored schematic (admin). Returns the rows removed."
  @spec forget_schematic(integer(), integer()) :: non_neg_integer()
  def forget_schematic(character_id, schematic_id) do
    {count, _} =
      CharacterSchematic
      |> where([s], s.character_id == ^character_id and s.schematic_id == ^schematic_id)
      |> Repo.delete_all()

    count
  end

  # -- supply satchel ----------------------------------------------------------------

  @doc """
  A character's supply satchel: `%{material_id => amount}` (amounts above 0).

  Pass `flush_pending: false` if the caller drained its writer before locking the character: a write queued since then
  may wait for that lock, and waiting for it here would hold both up.
  """
  @spec satchel(integer(), keyword()) :: %{non_neg_integer() => pos_integer()}
  def satchel(character_id, opts \\ []) do
    if Keyword.get(opts, :flush_pending, true), do: BezgelorDb.WriteBehind.flush(character_id, [:satchel])

    CharacterSupplySatchel
    |> where([s], s.character_id == ^character_id and s.amount > 0)
    |> select([s], {s.material_id, s.amount})
    |> Repo.all()
    |> Map.new()
  end

  @doc "Set satchel amounts (absolute): `%{material_id => amount}`. `flush_pending: false` as for `satchel/2`."
  @spec put_satchel(integer(), %{non_neg_integer() => non_neg_integer()}, keyword()) :: :ok
  def put_satchel(character_id, amounts, opts \\ [])
  def put_satchel(_character_id, amounts, _opts) when map_size(amounts) == 0, do: :ok

  def put_satchel(character_id, amounts, opts) do
    # Absolute amounts: a queued (older) save must not land after this one.
    if Keyword.get(opts, :flush_pending, true), do: BezgelorDb.WriteBehind.flush(character_id, [:satchel])
    t = now()

    rows =
      for {material_id, amount} <- amounts,
          do: %{character_id: character_id, material_id: material_id, amount: amount, inserted_at: t, updated_at: t}

    Repo.insert_all(CharacterSupplySatchel, rows,
      on_conflict: {:replace, [:amount, :updated_at]},
      conflict_target: [:character_id, :material_id]
    )

    :ok
  end

  # -- crafting state ----------------------------------------------------------------

  @doc "A character's crafting state: `%{relearn_cooldown_until, relearn_count, current_craft}`."
  @spec crafting_state(integer()) :: map()
  def crafting_state(character_id) do
    case Repo.get(CharacterCraftingState, character_id) do
      nil -> %{relearn_cooldown_until: nil, relearn_count: 0, current_craft: nil}
      s -> %{relearn_cooldown_until: s.relearn_cooldown_until, relearn_count: s.relearn_count, current_craft: s.current_craft}
    end
  end

  @doc "Start a relearn cooldown (until `until`) and count a swap."
  @spec put_relearn_cooldown(integer(), DateTime.t() | nil, non_neg_integer()) :: :ok
  def put_relearn_cooldown(character_id, until, count) do
    t = now()
    until = until && DateTime.truncate(until, :second)

    Repo.insert_all(
      CharacterCraftingState,
      [%{character_id: character_id, relearn_cooldown_until: until, relearn_count: count, inserted_at: t, updated_at: t}],
      on_conflict: {:replace, [:relearn_cooldown_until, :relearn_count, :updated_at]},
      conflict_target: [:character_id]
    )

    :ok
  end

  @doc "Store (or clear, with nil) the coordinate craft in progress."
  @spec put_current_craft(integer(), map() | nil) :: :ok
  def put_current_craft(character_id, craft) do
    t = now()

    Repo.insert_all(
      CharacterCraftingState,
      [%{character_id: character_id, current_craft: craft, inserted_at: t, updated_at: t}],
      on_conflict: {:replace, [:current_craft, :updated_at]},
      conflict_target: [:character_id]
    )

    :ok
  end

  @doc "Lock the character's row for the rest of the transaction (serialises crafts of one character)."
  @spec lock_character!(integer()) :: :ok
  def lock_character!(character_id) do
    Repo.query!("SELECT id FROM characters WHERE id = $1 FOR UPDATE", [character_id])
    :ok
  end
end
