defmodule BezgelorDb.Housing do
  @moduledoc """
  Residences, their plots, decor and neighbours (`BezgelorWorld.Housing`).

  NexusForever keeps every residence in memory and saves dirty fields every
  60 s (`GlobalResidenceManager.SaveResidences`). Here the residence's zone
  instance (or, when no instance runs, the connection or the admin portal)
  writes each change as it happens, so a crash loses nothing. Every write is
  keyed by the residence and decor ids, so a retried write is harmless.
  """

  import Ecto.Query

  alias BezgelorDb.Repo

  alias BezgelorDb.Schema.{
    Character,
    Residence,
    ResidenceDecor,
    ResidenceNeighbour,
    ResidencePlot
  }

  # -- residences -------------------------------------------------------------------

  @doc "A character's residence (no associations), or nil."
  @spec get_by_owner(integer()) :: Residence.t() | nil
  def get_by_owner(character_id), do: Repo.get_by(Residence, owner_id: character_id)

  @doc "Has a character of the account (a deleted one does not count) a residence?"
  @spec account_residence?(integer()) :: boolean()
  def account_residence?(account_id) do
    from(r in Residence,
      join: c in Character,
      on: c.id == r.owner_id,
      where: c.account_id == ^account_id and is_nil(c.deleted_at)
    )
    |> Repo.exists?()
  end

  @doc "A residence by id (no associations), or nil."
  @spec get(integer()) :: Residence.t() | nil
  def get(residence_id), do: Repo.get(Residence, residence_id)

  @doc """
  Create a residence for `owner_id` with `attrs` and its `plots`
  (`[%{index, plot_info_id, plug_item_id, plug_facing, build_state}]`), in one
  transaction. A second create for the same owner returns the existing one.
  """
  @spec create(integer(), map(), [map()]) :: {:ok, Residence.t()} | {:error, term()}
  def create(owner_id, attrs, plots) do
    Repo.transaction(fn ->
      case get_by_owner(owner_id) do
        %Residence{} = existing ->
          existing

        nil ->
          residence =
            %Residence{}
            |> Residence.changeset(Map.put(attrs, :owner_id, owner_id))
            |> Repo.insert!()

          for plot <- plots do
            %ResidencePlot{}
            |> ResidencePlot.changeset(Map.put(plot, :residence_id, residence.id))
            |> Repo.insert!()
          end

          residence
      end
    end)
  rescue
    error in Ecto.ConstraintError -> {:error, error.message}
  end

  @doc "A residence with its plots, decor and neighbours (with names), or nil."
  @spec load(integer()) :: Residence.t() | nil
  def load(residence_id) do
    case Repo.get(Residence, residence_id) do
      nil -> nil
      residence -> Repo.preload(residence, [:plots, :decor, :owner, neighbours: :character])
    end
  end

  @doc "Change a residence's columns."
  @spec update(integer(), map()) :: {:ok, Residence.t()} | {:error, term()}
  def update(residence_id, attrs) do
    case Repo.get(Residence, residence_id) do
      nil -> {:error, :not_found}
      residence -> residence |> Residence.changeset(attrs) |> Repo.update()
    end
  end

  @doc "Delete a residence (and, by cascade, its plots, decor and neighbours)."
  @spec delete(integer()) :: :ok
  def delete(residence_id) do
    Repo.delete_all(from(r in Residence, where: r.id == ^residence_id))
    :ok
  end

  @doc """
  The residence of the character named `name` (case-insensitive; deleted
  characters have none), with the owner's name, or nil.
  """
  @spec by_owner_name(String.t()) :: Residence.t() | nil
  def by_owner_name(name) do
    from(r in Residence,
      join: c in Character,
      on: c.id == r.owner_id,
      where: fragment("lower(?)", c.name) == ^String.downcase(name) and is_nil(c.deleted_at),
      preload: [owner: c]
    )
    |> Repo.one()
  end

  @doc """
  Up to `limit` public residences in random order (NexusForever
  `GetRandomVisitableResidences`: 50), excluding `exclude_owner`'s:
  `[%{id, name, owner_name}]`.
  """
  @spec random_public(pos_integer(), integer() | nil) :: [map()]
  def random_public(limit \\ 50, exclude_owner \\ nil) do
    query =
      from(r in Residence,
        join: c in Character,
        on: c.id == r.owner_id,
        where: r.privacy_level == 0 and is_nil(c.deleted_at),
        order_by: fragment("random()"),
        limit: ^limit,
        select: %{id: r.id, name: r.name, owner_name: c.name, owner_id: c.id}
      )

    query = if exclude_owner, do: where(query, [r], r.owner_id != ^exclude_owner), else: query
    Repo.all(query)
  end

  @doc """
  Residences for the admin portal, newest first: `[%{id, name, owner_id,
  owner_name, privacy_level, placed, crated, neighbours, updated_at}]`.
  `search` filters on the owner or residence name.
  """
  @spec list(keyword()) :: [map()]
  def list(opts \\ []) do
    limit = Keyword.get(opts, :limit, 200)

    decor =
      from(d in ResidenceDecor,
        group_by: d.residence_id,
        select: %{
          residence_id: d.residence_id,
          placed: fragment("count(*) filter (where ? <> 0)", d.decor_type),
          crated: fragment("count(*) filter (where ? = 0)", d.decor_type)
        }
      )

    neighbours =
      from(n in ResidenceNeighbour,
        group_by: n.residence_id,
        select: %{residence_id: n.residence_id, count: count(n.id)}
      )

    query =
      from(r in Residence,
        left_join: c in Character,
        on: c.id == r.owner_id,
        left_join: d in subquery(decor),
        on: d.residence_id == r.id,
        left_join: n in subquery(neighbours),
        on: n.residence_id == r.id,
        order_by: [desc: r.updated_at, desc: r.id],
        limit: ^limit,
        select: %{
          id: r.id,
          name: r.name,
          owner_id: r.owner_id,
          owner_name: c.name,
          privacy_level: r.privacy_level,
          placed: coalesce(d.placed, 0),
          crated: coalesce(d.crated, 0),
          neighbours: coalesce(n.count, 0),
          updated_at: r.updated_at
        }
      )

    query =
      case Keyword.get(opts, :search) do
        s when is_binary(s) and s != "" ->
          like = "%#{String.downcase(s)}%"

          where(
            query,
            [r, c],
            fragment("lower(?)", c.name) |> like(^like) or
              fragment("lower(?)", r.name) |> like(^like)
          )

        _ ->
          query
      end

    Repo.all(query)
  end

  @doc "`%{placed: n, crated: n}` for a residence."
  @spec decor_counts(integer()) :: %{placed: non_neg_integer(), crated: non_neg_integer()}
  def decor_counts(residence_id) do
    from(d in ResidenceDecor,
      where: d.residence_id == ^residence_id,
      select: %{
        placed: fragment("count(*) filter (where ? <> 0)", d.decor_type),
        crated: fragment("count(*) filter (where ? = 0)", d.decor_type)
      }
    )
    |> Repo.one()
  end

  # -- plots --------------------------------------------------------------------------

  @doc "Change a plot (its plug, facing, build state)."
  @spec put_plot(integer(), non_neg_integer(), map()) :: :ok | {:error, term()}
  def put_plot(residence_id, index, attrs) do
    case Repo.get_by(ResidencePlot, residence_id: residence_id, index: index) do
      nil ->
        {:error, :not_found}

      plot ->
        case plot |> ResidencePlot.changeset(attrs) |> Repo.update() do
          {:ok, _} -> :ok
          error -> error
        end
    end
  end

  # -- decor --------------------------------------------------------------------------

  @doc "Insert decor rows for a residence (one per attrs map); returns them with their ids."
  @spec insert_decor(integer(), [map()]) :: {:ok, [ResidenceDecor.t()]} | {:error, term()}
  def insert_decor(residence_id, attrs_list) do
    Repo.transaction(fn ->
      for attrs <- attrs_list do
        %ResidenceDecor{}
        |> ResidenceDecor.changeset(Map.put(attrs, :residence_id, residence_id))
        |> Repo.insert!()
      end
    end)
  rescue
    error -> {:error, Exception.message(error)}
  end

  @doc "Change decor rows of a residence: `[{decor_id, attrs}]`, in one transaction."
  @spec update_decor(integer(), [{integer(), map()}]) :: :ok | {:error, term()}
  def update_decor(residence_id, changes) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.transaction(fn ->
      for {id, attrs} <- changes do
        set =
          attrs
          |> Map.take(ResidenceDecor.fields())
          |> Map.put(:updated_at, now)
          |> Enum.to_list()

        from(d in ResidenceDecor, where: d.id == ^id and d.residence_id == ^residence_id)
        |> Repo.update_all(set: set)
      end
    end)
    |> case do
      {:ok, _} -> :ok
      error -> error
    end
  end

  @doc "Save a costume only if the same mannequin is still placed in this residence."
  @spec save_mannequin(integer(), integer(), integer(), map()) :: :ok | {:error, :not_found}
  def save_mannequin(residence_id, id, info_id, costume) do
    query =
      from(d in ResidenceDecor,
        where: d.residence_id == ^residence_id and d.id == ^id,
        where: d.decor_info_id == ^info_id and d.decor_type not in [0, 3]
      )

    set = [
      mannequin_mask: costume.mannequin_mask,
      mannequin_items: costume.mannequin_items,
      mannequin_dyes: costume.mannequin_dyes,
      updated_at: DateTime.utc_now() |> DateTime.truncate(:second)
    ]

    case Repo.update_all(query, set: set) do
      {1, _} -> :ok
      {0, _} -> {:error, :not_found}
    end
  end

  @doc "Delete decor rows of a residence."
  @spec delete_decor(integer(), [integer()]) :: :ok
  def delete_decor(residence_id, ids) do
    Repo.delete_all(
      from(d in ResidenceDecor, where: d.residence_id == ^residence_id and d.id in ^ids)
    )

    :ok
  end

  @doc """
  Reset a residence to a new one's state: decor deleted (or, with `keep_decor:
  true`, crated, all but the interior options), `attrs` (the default remodel and
  name) applied and the plots given `plots` (`[%{index, plug_item_id,
  plug_facing, build_state}]`).
  """
  @spec reset(integer(), map(), [map()], keyword()) :: :ok | {:error, term()}
  def reset(residence_id, attrs, plots, opts \\ []) do
    Repo.transaction(fn ->
      if Keyword.get(opts, :keep_decor, false) do
        # An interior option (type 3) is a HousingWallpaperInfo id: in the crate it would be another decor.
        Repo.delete_all(from(d in ResidenceDecor, where: d.residence_id == ^residence_id and d.decor_type == 3))

        from(d in ResidenceDecor, where: d.residence_id == ^residence_id)
        |> Repo.update_all(
          set: [
            decor_type: 0,
            hook_index: 0,
            x: 0.0,
            y: 0.0,
            z: 0.0,
            qx: 0.0,
            qy: 0.0,
            qz: 0.0,
            qw: 1.0,
            scale: 0.0,
            plot_index: 2_147_483_647,
            decor_parent_id: 0
          ]
        )
      else
        Repo.delete_all(from(d in ResidenceDecor, where: d.residence_id == ^residence_id))
      end

      {:ok, _} = __MODULE__.update(residence_id, attrs)

      for plot <- plots do
        :ok = put_plot(residence_id, plot.index, Map.delete(plot, :index))
      end

      :ok
    end)
    |> case do
      {:ok, :ok} -> :ok
      error -> error
    end
  end

  # -- neighbours ---------------------------------------------------------------------

  @doc "A residence's neighbours: `[%{character_id, name, permission, level, faction_id}]`."
  @spec neighbours(integer()) :: [map()]
  def neighbours(residence_id) do
    from(n in ResidenceNeighbour,
      join: c in Character,
      on: c.id == n.character_id,
      where: n.residence_id == ^residence_id and is_nil(c.deleted_at),
      order_by: [asc: c.name],
      select: %{
        character_id: c.id,
        name: c.name,
        permission: n.permission,
        level: c.level,
        faction_id: c.faction_id
      }
    )
    |> Repo.all()
  end

  @doc "The neighbour row of `character_id` on a residence, or nil."
  @spec neighbour(integer(), integer()) :: ResidenceNeighbour.t() | nil
  def neighbour(residence_id, character_id),
    do: Repo.get_by(ResidenceNeighbour, residence_id: residence_id, character_id: character_id)

  @doc "Add (or update) a neighbour of a residence."
  @spec put_neighbour(integer(), integer(), non_neg_integer()) :: :ok | {:error, term()}
  def put_neighbour(residence_id, character_id, permission \\ 0) do
    %ResidenceNeighbour{}
    |> ResidenceNeighbour.changeset(%{
      residence_id: residence_id,
      character_id: character_id,
      permission: permission
    })
    |> Repo.insert(
      on_conflict: [
        set: [
          permission: permission,
          updated_at: DateTime.utc_now() |> DateTime.truncate(:second)
        ]
      ],
      conflict_target: [:residence_id, :character_id]
    )
    |> case do
      {:ok, _} -> :ok
      error -> error
    end
  end

  @doc "Remove a neighbour from a residence."
  @spec remove_neighbour(integer(), integer()) :: :ok
  def remove_neighbour(residence_id, character_id) do
    Repo.delete_all(
      from(n in ResidenceNeighbour,
        where: n.residence_id == ^residence_id and n.character_id == ^character_id
      )
    )

    :ok
  end

  @doc "Count of a residence's neighbours: those `neighbours/1` lists, so no deleted character."
  @spec neighbour_count(integer()) :: non_neg_integer()
  def neighbour_count(residence_id),
    do:
      Repo.aggregate(
        from(n in ResidenceNeighbour,
          join: c in Character,
          on: c.id == n.character_id,
          where: n.residence_id == ^residence_id and is_nil(c.deleted_at)
        ),
        :count
      )

  @doc """
  Make two residences neighbours of each other (an accepted invite: designed
  as mutual), in one transaction; permissions already set are kept.
  """
  @spec link(integer(), integer(), integer(), integer()) :: :ok | {:error, term()}
  def link(residence_a, owner_a, residence_b, owner_b) do
    Repo.transaction(fn ->
      for {residence_id, character_id} <- [{residence_a, owner_b}, {residence_b, owner_a}] do
        %ResidenceNeighbour{}
        |> ResidenceNeighbour.changeset(%{
          residence_id: residence_id,
          character_id: character_id,
          permission: 0
        })
        |> Repo.insert!(on_conflict: :nothing, conflict_target: [:residence_id, :character_id])
      end

      :ok
    end)
    |> case do
      {:ok, :ok} -> :ok
      error -> error
    end
  end

  @doc "Undo `link/4`: neither residence lists the other's owner any more."
  @spec unlink(integer(), integer(), integer() | nil, integer()) :: :ok
  def unlink(residence_a, owner_a, residence_b, owner_b) do
    Repo.transaction(fn ->
      remove_neighbour(residence_a, owner_b)
      if residence_b, do: remove_neighbour(residence_b, owner_a)
    end)

    :ok
  end
end
