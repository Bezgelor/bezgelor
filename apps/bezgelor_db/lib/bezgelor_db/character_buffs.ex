defmodule BezgelorDb.CharacterBuffs do
  @moduledoc """
  The persistent buffs of a character, for the next login. Which buffs these are, when they are written and how they go
  on again is `BezgelorWorld.Spell.CarriedBuffs`'s. The rows stay while the character is in the game, so that a server
  that crashes loses little; each write takes the place of the one before.

  A release before the table keeps one of them, a Provisionary mount licence, in two columns of the character: its spell
  and the moment it ends (`rental_mount_spell`, `rental_mount_until`). Each write brings them up to date, so that a server
  that goes back a release still has the licences bought since. Where `get/1` finds something else in them than was
  written here, the older release did it (it was before this one, or the server had gone back to it), and the licence
  of the columns takes the place of the table's: with the time it has left, or gone when that has run out.
  """

  import Ecto.Query

  alias BezgelorDb.{Characters, Repo, WriteBehind}
  alias BezgelorDb.Schema.{Character, CharacterBuff}

  # The mount licences (Spell4Group 576), each with the row (Spell4Effects id) that lasts.
  @licences %{
    77_357 => 202_173,
    77_501 => 202_557,
    77_503 => 202_577,
    77_505 => 202_579,
    80_223 => 212_115
  }
  # In the columns a licence has the spell that was bought. The older release puts the "Buff Only" spell on again and writes
  # that one down: so its use of a licence shows, also when the end is the same.
  @bought %{77_501 => 77_357, 77_505 => 77_503}

  @doc "The spells of the Provisionary mount licences."
  @spec licences() :: [pos_integer()]
  def licences, do: Map.keys(@licences)

  @typedoc "A buff: the milliseconds each of its rows (Spell4Effects id) has left, nil when it lasts until removed."
  @type buff :: %{
          spell4_id: pos_integer(),
          stacks: pos_integer(),
          rows: %{pos_integer() => integer() | nil}
        }

  @doc "Keep `buffs`, in their order, in place of all kept before. Queued (`WriteBehind`), the newest write only."
  @spec put(integer(), [buff()]) :: :ok
  def put(character_id, buffs) do
    at = DateTime.utc_now()

    rows =
      for buff <- buffs do
        left = Map.new(buff.rows, fn {row, ms} -> {Integer.to_string(row), ms} end)

        %{
          character_id: character_id,
          spell4_id: buff.spell4_id,
          stacks: buff.stacks,
          rows: left,
          kept_at: at
        }
      end

    write = fn ->
      Repo.transaction(fn ->
        Repo.delete_all(of(character_id))
        # (A character deleted meanwhile has none.)
        if rows != [] and Repo.exists?(where(Character, id: ^character_id)),
          do: Repo.insert_all(CharacterBuff, rows)

        write_columns(character_id, columns(rows))
      end)
    end

    WriteBehind.enqueue(character_id, :character, write, key: :buffs, what: "persistent buffs")
  end

  @doc """
  The buffs kept for the character, in their order, each with the time since they were written (`away_ms`). Raises when they
  cannot be read, also when the last write is still under way: the rows are not the character's buffs then.
  """
  @spec get(integer()) :: [map()]
  def get(character_id) do
    # A logout a moment ago may still be writing them.
    :ok = WriteBehind.flush(character_id, [:character], 5_000)
    {found, rows} = read(character_id)

    for buff <- if(found == columns(rows), do: rows, else: take_over(character_id)) do
      left = Map.new(buff.rows, fn {row, ms} -> {String.to_integer(row), ms} end)
      away = max(DateTime.diff(DateTime.utc_now(), buff.kept_at, :millisecond), 0)
      %{spell4_id: buff.spell4_id, stacks: buff.stacks, rows: left, away_ms: away}
    end
  end

  # The two columns and the rows, as they are at one moment.
  defp read(character_id) do
    found =
      Repo.all(
        from(c in Character,
          left_join: b in CharacterBuff,
          on: b.character_id == c.id,
          where: c.id == ^character_id,
          order_by: b.id,
          select: {{c.rental_mount_spell, c.rental_mount_until}, b}
        )
      )

    case found do
      [] -> {{nil, nil}, []}
      [{columns, _} | _] -> {columns, for({_, %CharacterBuff{} = row} <- found, do: row)}
    end
  end

  # The older release's licence, when the columns do not say what this one wrote. Returns the rows there are then.
  defp take_over(character_id) do
    {:ok, rows} =
      Repo.transaction(fn ->
        _ = Characters.lock_for_write(character_id)
        {found, rows} = read(character_id)

        if found != columns(rows) do
          Repo.delete_all(where(of(character_id), [b], b.spell4_id in ^licences()))
          row = licence(character_id, found, DateTime.utc_now())
          Repo.insert_all(CharacterBuff, row)
          write_columns(character_id, columns(row))
        end

        elem(read(character_id), 1)
      end)

    rows
  end

  defp licence(character_id, {spell4_id, %DateTime{} = until}, now)
       when is_map_key(@licences, spell4_id) do
    case DateTime.diff(until, now, :millisecond) do
      left when left > 0 ->
        rows = %{Integer.to_string(@licences[spell4_id]) => left}
        [%{character_id: character_id, spell4_id: spell4_id, stacks: 1, rows: rows, kept_at: now}]

      _ ->
        []
    end
  end

  defp licence(_character_id, _columns, _now), do: []

  # What the two columns say of `rows` (of the table): the licence that lasts longest.
  defp columns(rows) do
    ends =
      for %{spell4_id: spell4_id} = row when is_map_key(@licences, spell4_id) <- rows,
          left when is_integer(left) <- Map.values(row.rows),
          do:
            {Map.get(@bought, spell4_id, spell4_id),
             DateTime.add(row.kept_at, left, :millisecond)}

    case Enum.max_by(ends, &elem(&1, 1), DateTime, fn -> nil end) do
      nil -> {nil, nil}
      {spell4_id, until} -> {spell4_id, DateTime.truncate(until, :second)}
    end
  end

  defp write_columns(character_id, {spell4_id, until}) do
    # (Most characters have no licence, and nothing to write.)
    changed = where(Character, [c], c.id == ^character_id)
    changed = if until, do: changed, else: where(changed, [c], not is_nil(c.rental_mount_until))
    Repo.update_all(changed, set: [rental_mount_spell: spell4_id, rental_mount_until: until])
  end

  defp of(character_id), do: where(CharacterBuff, [b], b.character_id == ^character_id)
end
