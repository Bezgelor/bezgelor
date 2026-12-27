defmodule BezgelorDb.Instances do
  @moduledoc """
  Instanced maps' persistent state (F4, `BezgelorWorld.Instances`):

  - lockouts (`BezgelorDb.Schema.InstanceLockout`): a character saved to an
    instance of a world with a lockout until a reset time, with the encounters
    defeated in it;
  - return locations (`BezgelorDb.Schema.CharacterInstanceReturn`): where a
    character in an instanced world goes back to, and the instance it logged
    out in.

  Writes are idempotent: saving the same encounter twice, or the same return
  location, changes nothing.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{Character, CharacterInstanceReturn, InstanceLockout}

  # -- lockouts ---------------------------------------------------------------------

  @doc "A character's lockouts that have not expired at `now`, soonest expiry first."
  @spec lockouts(integer(), DateTime.t()) :: [InstanceLockout.t()]
  def lockouts(character_id, now \\ DateTime.utc_now()) do
    InstanceLockout
    |> where([l], l.character_id == ^character_id and l.expires_at > ^now)
    |> order_by([l], asc: l.expires_at)
    |> Repo.all()
  end

  @doc "A character's unexpired lockout to a world at a difficulty, or nil."
  @spec lockout(integer(), integer(), integer(), DateTime.t()) :: InstanceLockout.t() | nil
  def lockout(character_id, world_id, difficulty, now \\ DateTime.utc_now()) do
    InstanceLockout
    |> where(
      [l],
      l.character_id == ^character_id and l.world_id == ^world_id and l.difficulty == ^difficulty and
        l.expires_at > ^now
    )
    |> Repo.one()
  end

  @doc "Every character saved to `instance_id` (unexpired)."
  @spec lockouts_for_instance(integer(), DateTime.t()) :: [InstanceLockout.t()]
  def lockouts_for_instance(instance_id, now \\ DateTime.utc_now()) do
    InstanceLockout
    |> where([l], l.instance_id == ^instance_id and l.expires_at > ^now)
    |> Repo.all()
  end

  @doc """
  Save `character_id` to an instance with `encounter` defeated in it. A
  character already saved to that instance gains the encounter (once); an
  expired save, or one to another instance, is replaced.
  """
  @spec save(map(), String.t() | nil) :: {:ok, InstanceLockout.t()} | {:error, term()}
  def save(%{character_id: cid, world_id: world_id, difficulty: difficulty} = attrs, encounter) do
    Repo.transaction(fn ->
      existing =
        InstanceLockout
        |> where([l], l.character_id == ^cid and l.world_id == ^world_id and l.difficulty == ^difficulty)
        |> lock("FOR UPDATE")
        |> Repo.one()

      now = DateTime.utc_now()

      encounters =
        case existing do
          %InstanceLockout{instance_id: id, expires_at: at, encounters: e}
          when id == attrs.instance_id ->
            if DateTime.compare(at, now) == :gt, do: e, else: []

          _ ->
            []
        end

      encounters = if encounter, do: Enum.uniq(encounters ++ [encounter]), else: encounters
      changes = attrs |> Map.take([:instance_id, :prime_level, :expires_at]) |> Map.put(:encounters, encounters)

      result =
        case existing do
          nil ->
            %InstanceLockout{} |> InstanceLockout.changeset(Map.merge(attrs, changes)) |> Repo.insert()

          lockout ->
            lockout |> InstanceLockout.changeset(changes) |> Repo.update()
        end

      case result do
        {:ok, lockout} -> lockout
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc "Remove a character's lockout to a world (all difficulties without `difficulty`)."
  @spec delete_lockout(integer(), integer(), integer() | nil) :: non_neg_integer()
  def delete_lockout(character_id, world_id, difficulty \\ nil) do
    query = where(InstanceLockout, [l], l.character_id == ^character_id and l.world_id == ^world_id)
    query = if difficulty, do: where(query, [l], l.difficulty == ^difficulty), else: query
    {n, _} = Repo.delete_all(query)
    n
  end

  @doc "Remove every lockout to `instance_id` (a GM reset of the instance)."
  @spec delete_instance(integer()) :: non_neg_integer()
  def delete_instance(instance_id) do
    {n, _} = InstanceLockout |> where([l], l.instance_id == ^instance_id) |> Repo.delete_all()
    n
  end

  @doc "Delete lockouts that expired at or before `now`; returns how many."
  @spec expire(DateTime.t()) :: non_neg_integer()
  def expire(now \\ DateTime.utc_now()) do
    {n, _} = InstanceLockout |> where([l], l.expires_at <= ^now) |> Repo.delete_all()
    n
  end

  @doc """
  The highest saved instance id: a lockout's, or that of the instance a character logged out in. Instance numbering
  continues above it after a restart, so that neither names another instance then.
  """
  @spec max_instance_id() :: integer()
  def max_instance_id do
    max(
      Repo.one(from l in InstanceLockout, select: max(l.instance_id)) || 0,
      Repo.one(from r in CharacterInstanceReturn, select: max(r.instance_id)) || 0
    )
  end

  @doc "Unexpired lockouts with their character's name (portal), newest first."
  @spec list(DateTime.t(), pos_integer()) :: [map()]
  def list(now \\ DateTime.utc_now(), limit \\ 500) do
    from(l in InstanceLockout,
      join: c in Character,
      on: c.id == l.character_id,
      where: l.expires_at > ^now,
      order_by: [desc: l.updated_at],
      limit: ^limit,
      select: %{lockout: l, character_name: c.name}
    )
    |> Repo.all()
  end

  # -- return locations -------------------------------------------------------------

  @doc "A character's return location, or nil."
  @spec get_return(integer()) :: CharacterInstanceReturn.t() | nil
  def get_return(character_id), do: Repo.get(CharacterInstanceReturn, character_id)

  @doc """
  Store where a character goes back to: `%{world_id, world_zone_id, position:
  {x, y, z}, rotation: {x, y, z}}` (insert or replace; the instance it is in is
  cleared).
  """
  @spec put_return(integer(), map()) :: {:ok, CharacterInstanceReturn.t()} | {:error, term()}
  def put_return(character_id, %{world_id: world_id, position: {x, y, z}} = location) do
    {rx, ry, rz} = Map.get(location, :rotation) || {0.0, 0.0, 0.0}

    attrs = %{
      character_id: character_id,
      world_id: world_id,
      world_zone_id: Map.get(location, :zone_id) || Map.get(location, :world_zone_id) || 0,
      position: [x / 1, y / 1, z / 1],
      rotation: [rx / 1, ry / 1, rz / 1],
      instance_world_id: nil,
      instance_id: nil,
      logged_out_at: nil
    }

    %CharacterInstanceReturn{}
    |> CharacterInstanceReturn.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:character_id, :inserted_at]},
      conflict_target: :character_id
    )
  end

  @doc "Record the instance a character logged out in (relog puts it back)."
  @spec mark_logout(integer(), {integer(), integer()}, DateTime.t()) :: :ok
  def mark_logout(character_id, {world_id, instance_id}, at \\ DateTime.utc_now()) do
    CharacterInstanceReturn
    |> where([r], r.character_id == ^character_id)
    |> Repo.update_all(
      set: [
        instance_world_id: world_id,
        instance_id: instance_id,
        logged_out_at: DateTime.truncate(at, :second)
      ]
    )

    :ok
  end

  @doc "Forget a character's return location (it is back in the open world)."
  @spec clear_return(integer()) :: :ok
  def clear_return(character_id) do
    CharacterInstanceReturn |> where([r], r.character_id == ^character_id) |> Repo.delete_all()
    :ok
  end
end
