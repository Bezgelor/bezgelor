defmodule BezgelorMod.Rulesets.Fellowships do
  @moduledoc """
  The fellowships of Together Forever, in the database (`fellowships` and `members` of the schema `mod_rulesets`).
  Changed only by `BezgelorMod.Rulesets.Store`, one at a time.
  """

  import Ecto.Query

  alias BezgelorDb.Repo

  @prefix "mod_rulesets"

  @type t :: %{
          id: integer(),
          founder_id: integer(),
          members: [%{character_id: integer(), joined_at: DateTime.t()}]
        }

  @doc "The character's fellowship, with its members from the longest-standing on, or nil."
  @spec of(integer()) :: t() | nil
  def of(character_id) do
    from(m in "members",
      prefix: ^@prefix,
      join: f in "fellowships",
      prefix: ^@prefix,
      on: f.id == m.fellowship_id,
      where: m.character_id == ^character_id,
      select: %{id: f.id, founder_id: f.founder_id}
    )
    |> Repo.one()
    |> case do
      nil -> nil
      fellowship -> Map.put(fellowship, :members, members(fellowship.id))
    end
  end

  defp members(id) do
    from(m in "members",
      prefix: ^@prefix,
      where: m.fellowship_id == ^id,
      order_by: m.id,
      select: %{character_id: m.character_id, joined_at: type(m.joined_at, :utc_datetime)}
    )
    |> Repo.all()
  end

  @doc "Every member of a fellowship on the realm: `{character, fellowship}`."
  @spec all(integer()) :: [{integer(), integer()}]
  def all(realm_id) do
    from(m in "members",
      prefix: ^@prefix,
      join: f in "fellowships",
      prefix: ^@prefix,
      on: f.id == m.fellowship_id,
      where: f.realm_id == ^realm_id,
      select: {m.character_id, m.fellowship_id}
    )
    |> Repo.all()
  end

  @doc "A new fellowship with its founder in it; answers its id."
  @spec found(integer(), integer()) :: integer()
  def found(realm_id, founder_id) do
    row = %{realm_id: realm_id, founder_id: founder_id, created_at: now()}

    {1, [%{id: id}]} =
      Repo.insert_all("fellowships", [row], prefix: @prefix, returning: [:id])

    add(id, founder_id)
    id
  end

  @spec add(integer(), integer()) :: :ok
  def add(fellowship_id, character_id) do
    row = %{fellowship_id: fellowship_id, character_id: character_id, joined_at: now()}
    {1, _} = Repo.insert_all("members", [row], prefix: @prefix)
    :ok
  end

  @doc """
  Take a character out of its fellowship. When it was the founder's place, the longest-standing member has it now; the
  last one to go ends the fellowship.
  """
  @spec remove(integer()) :: :ok
  def remove(character_id) do
    case of(character_id) do
      nil ->
        :ok

      %{id: id} = fellowship ->
        Repo.delete_all(
          from(m in "members", prefix: ^@prefix, where: m.character_id == ^character_id)
        )

        left = Enum.reject(fellowship.members, &(&1.character_id == character_id))
        mine = from(f in "fellowships", prefix: ^@prefix, where: f.id == ^id)

        cond do
          left == [] -> Repo.delete_all(mine)
          fellowship.founder_id != character_id -> :ok
          true -> Repo.update_all(mine, set: [founder_id: hd(left).character_id])
        end

        :ok
    end
  end

  defp now, do: DateTime.utc_now(:second)
end
