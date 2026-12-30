defmodule BezgelorDb.Warplots do
  @moduledoc """
  Warplots (`BezgelorWorld.Warplots`): a warparty's residence row and its War Coins.

  A warplot is a row of `residences` whose `guild_owner_id` is the warparty and which has no owner, so everything
  `BezgelorDb.Housing` does by residence id (plots, decor, loading) serves it as it is. The War Coins are the
  warparty's (`guild_data.war_coins`), as the client shows them in its warparty bank; its boss tokens and kits are items
  of that bank (`BezgelorDb.Guilds`).
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{GuildData, Residence, ResidencePlot}

  @doc "A warparty's warplot (no associations), or nil."
  @spec get_by_guild(integer()) :: Residence.t() | nil
  def get_by_guild(guild_id), do: Repo.get_by(Residence, guild_owner_id: guild_id)

  @doc """
  Create a warparty's warplot with `attrs` and its `plots` (as `BezgelorDb.Housing.create/3`), in one transaction. When
  the warparty has one, or two members ask at once, the one that exists is returned.
  """
  @spec create(integer(), map(), [map()]) :: {:ok, Residence.t()} | {:error, term()}
  def create(guild_id, attrs, plots) do
    Repo.transaction(fn ->
      # (The warparty's row is locked: the second of two members waits, then finds the first one's.)
      case Repo.one(from(d in GuildData, where: d.guild_id == ^guild_id, lock: "FOR UPDATE")) do
        nil -> Repo.rollback(:no_guild)
        _ -> get_by_guild(guild_id) || insert(guild_id, attrs, plots)
      end
    end)
  end

  defp insert(guild_id, attrs, plots) do
    residence =
      %Residence{}
      |> Residence.changeset(Map.put(attrs, :guild_owner_id, guild_id))
      |> Repo.insert!()

    for plot <- plots do
      %ResidencePlot{}
      |> ResidencePlot.changeset(Map.put(plot, :residence_id, residence.id))
      |> Repo.insert!()
    end

    residence
  end

  # -- War Coins --------------------------------------------------------------------------

  @doc "A warparty's War Coins."
  @spec war_coins(integer()) :: non_neg_integer()
  def war_coins(guild_id),
    do: Repo.one(from(d in GuildData, where: d.guild_id == ^guild_id, select: d.war_coins)) || 0

  @doc "Add War Coins to a warparty, or take them (`delta` negative), and return the new amount."
  @spec adjust_war_coins(integer(), integer()) ::
          {:ok, non_neg_integer()} | {:error, :insufficient}
  def adjust_war_coins(guild_id, delta) do
    {n, rows} =
      from(d in GuildData,
        where: d.guild_id == ^guild_id and d.war_coins + ^delta >= 0,
        select: d.war_coins
      )
      |> Repo.update_all(inc: [war_coins: delta])

    if n == 1, do: {:ok, hd(rows)}, else: {:error, :insufficient}
  end
end
