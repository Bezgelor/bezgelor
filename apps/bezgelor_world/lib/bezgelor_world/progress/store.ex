defmodule BezgelorWorld.Progress.Store do
  @moduledoc """
  Persistence for a character's achievements, titles and reputation, used by
  the player's `BezgelorWorld.Progress.Tracker`. Writes happen as changes
  happen (one statement per event), so a crash loses nothing but the event
  being handled, and a teleport or relog reads what was written.

  The implementation is `Application.get_env(:bezgelor_world, :progress_store)`,
  default `BezgelorWorld.Progress.DbStore`; tests without a database use
  `BezgelorWorld.Progress.MemoryStore`. Rows are the shapes
  `Progress.Achievements.rows/1`, `Progress.Titles.rows/1` and
  `BezgelorDb.Reputations` use.
  """

  require Logger

  @type loaded :: %{
          achievements: [map()],
          titles: [map()],
          active_title: non_neg_integer(),
          reputations: %{non_neg_integer() => float()},
          lore: %{
            datacubes: [map()],
            archive: [map()],
            hex_groups: %{non_neg_integer() => [non_neg_integer()]},
            tutorials: [non_neg_integer()]
          }
        }

  @doc "What is saved of the character. Raises (or exits) when it cannot be read."
  @callback load(character_id :: integer()) :: loaded()
  @callback save_achievements(character_id :: integer(), rows :: [map()]) :: :ok
  @callback save_account_grants(character_id :: integer(), rows :: [map()]) :: :ok
  @callback delete_achievement(character_id :: integer(), achievement_id :: integer()) :: :ok
  @callback save_titles(character_id :: integer(), rows :: [map()]) :: :ok
  @callback save_active_title(character_id :: integer(), title_id :: integer()) :: :ok
  @callback save_reputation(character_id :: integer(), faction_id :: integer(), amount :: float()) :: :ok
  @callback delete_reputation(character_id :: integer(), faction_id :: integer()) :: :ok
  @callback completed_by_others?(character_id :: integer(), achievement_id :: integer()) :: boolean()

  # Lore and exploration (BezgelorDb.Lore)
  @callback save_datacube(integer(), 0 | 2, integer(), integer()) :: :ok
  @callback delete_datacube(integer(), 0 | 2, integer()) :: :ok
  @callback save_archive(integer(), integer(), integer(), integer()) :: :ok
  @callback delete_archive(integer(), integer()) :: :ok
  @callback save_hex_groups(integer(), integer(), [integer()]) :: :ok
  @callback delete_hex_groups(integer(), integer() | :all) :: :ok
  @callback save_tutorial(integer(), integer()) :: :ok
  @callback delete_tutorials(integer(), integer() | :all) :: :ok

  @doc "`load/1` of the configured store, or `{:error, :unavailable}` when what is saved cannot be read (logged)."
  @spec read(integer()) :: {:ok, loaded()} | {:error, :unavailable}
  def read(character_id) do
    {:ok, impl().load(character_id)}
  rescue
    error -> not_read(character_id, Exception.message(error))
  catch
    :exit, reason -> not_read(character_id, inspect(reason, limit: 8))
  end

  defp not_read(character_id, reason) do
    Logger.error("[Progress] Could not load character #{character_id}: #{reason}")
    {:error, :unavailable}
  end

  @doc """
  Run `fun` (the writes of the reputation a hand-in gave) and take the entry `ref` off what the character is owed, as one
  (`BezgelorWorld.Progress.Owed`). `{:error, :settled}`, without running it, when that was done before.
  """
  @callback settle(character_id :: integer(), ref :: String.t(), (-> term())) :: {:ok, term()} | {:error, term()}

  @doc "The configured implementation."
  @spec impl() :: module()
  def impl, do: Application.get_env(:bezgelor_world, :progress_store, BezgelorWorld.Progress.DbStore)
end

defmodule BezgelorWorld.Progress.DbStore do
  @moduledoc """
  `BezgelorWorld.Progress.Store` on the database (`BezgelorDb.Achievements`,
  `Titles`, `Reputations`). Errors of a write are logged, not raised: they must
  not take the tracker (or anything calling it) down. `load/1` raises: what was not
  read must not be taken for "nothing" and written over.
  """
  @behaviour BezgelorWorld.Progress.Store

  alias BezgelorDb.{Achievements, Lore, Reputations, Titles}
  alias BezgelorDb.WriteBehind.Receipts

  require Logger

  @impl true
  def load(character_id) do
    # Before the reputations: an entry settled in between is then found settled, not missing from both.
    owed = Receipts.owed(character_id)

    %{
      owed: owed,
      achievements:
        for a <- Achievements.list(character_id) do
          %{achievement_id: a.achievement_id, data0: a.data0, data1: a.data1, date_completed: a.date_completed}
        end,
      titles:
        for t <- Titles.list(character_id) do
          %{title_id: t.title_id, time_remaining: t.time_remaining, revoked: t.revoked}
        end,
      active_title: Titles.active(character_id),
      reputations: Reputations.amounts(character_id),
      lore: %{
        datacubes: Lore.list_datacubes(character_id),
        archive: Lore.list_archive(character_id),
        hex_groups: Lore.list_hex_groups(character_id),
        tutorials: Lore.list_tutorials(character_id)
      }
    }
  end

  @impl true
  def save_achievements(character_id, rows),
    do: safely("save achievements", fn -> Achievements.save_all(character_id, rows) end)

  @impl true
  def save_account_grants(character_id, rows),
    do: safely("save account grants", fn -> Achievements.save_account_grants(character_id, rows) end)

  @impl true
  def delete_achievement(character_id, id),
    do: safely("delete achievement #{id}", fn -> Achievements.delete(character_id, id) end)

  @impl true
  def save_titles(character_id, rows),
    do: safely("save titles", fn -> Titles.save_all(character_id, rows) end)

  @impl true
  def save_active_title(character_id, title_id),
    do: safely("save active title", fn -> Titles.set_active(character_id, title_id) end)

  @impl true
  def save_reputation(character_id, faction_id, amount),
    do: safely("save reputation", fn -> Reputations.save(character_id, faction_id, amount) end)

  @impl true
  def delete_reputation(character_id, faction_id),
    do: safely("delete reputation", fn -> Reputations.delete(character_id, faction_id) end)

  @impl true
  def settle(character_id, ref, fun) do
    Receipts.settle(character_id, ref, fun)
  rescue
    error -> {:error, Exception.message(error)}
  end

  @impl true
  def completed_by_others?(character_id, achievement_id) do
    Achievements.completed_by_others?(character_id, achievement_id)
  rescue
    _ -> true
  end

  @impl true
  def save_datacube(character_id, kind, id, progress),
    do: safely("save datacube #{id}", fn -> Lore.save_datacube(character_id, kind, id, progress) end)

  @impl true
  def delete_datacube(character_id, kind, id),
    do: safely("delete datacube #{id}", fn -> Lore.delete_datacube(character_id, kind, id) end)

  @impl true
  def save_archive(character_id, article, unlocked, viewed),
    do: safely("save archive article #{article}", fn -> Lore.save_archive(character_id, article, unlocked, viewed) end)

  @impl true
  def delete_archive(character_id, article),
    do: safely("delete archive article #{article}", fn -> Lore.delete_archive(character_id, article) end)

  @impl true
  def save_hex_groups(character_id, zone_map, ids),
    do: safely("save zone map hex groups", fn -> Lore.save_hex_groups(character_id, zone_map, ids) end)

  @impl true
  def delete_hex_groups(character_id, which),
    do: safely("delete zone map hex groups", fn -> Lore.delete_hex_groups(character_id, which) end)

  @impl true
  def save_tutorial(character_id, id), do: safely("save tutorial #{id}", fn -> Lore.save_tutorial(character_id, id) end)

  @impl true
  def delete_tutorials(character_id, which),
    do: safely("delete tutorials", fn -> Lore.delete_tutorials(character_id, which) end)

  defp safely(what, fun) do
    fun.()
    :ok
  rescue
    error ->
      Logger.error("[Progress] Could not #{what}: #{Exception.message(error)}")
      :ok
  end
end

defmodule BezgelorWorld.Progress.MemoryStore do
  @moduledoc """
  In-memory `BezgelorWorld.Progress.Store` (an ETS table), for tests and
  running without a database.
  """
  @behaviour BezgelorWorld.Progress.Store

  @table __MODULE__

  defp empty,
    do: %{
      achievements: %{},
      titles: %{},
      active_title: 0,
      reputations: %{},
      datacubes: %{},
      archive: %{},
      hex_groups: %{},
      tutorials: MapSet.new()
    }

  @doc "Forget a character."
  def reset(character_id) do
    ensure_table()
    :ets.delete(@table, character_id)
    :ok
  end

  @impl true
  def settle(_character_id, _ref, fun), do: {:ok, fun.()}

  @impl true
  def load(character_id) do
    data = data(character_id)

    %{
      achievements: data.achievements |> Enum.sort() |> Enum.map(&elem(&1, 1)),
      titles: data.titles |> Enum.sort() |> Enum.map(&elem(&1, 1)),
      active_title: data.active_title,
      reputations: data.reputations,
      lore: %{
        datacubes: for({{kind, id}, progress} <- Enum.sort(data.datacubes), do: %{kind: kind, datacube_id: id, progress: progress}),
        archive: for({id, {u, v}} <- Enum.sort(data.archive), do: %{article_id: id, unlocked_flags: u, viewed_flags: v}),
        hex_groups: Map.new(data.hex_groups, fn {zone, set} -> {zone, Enum.sort(set)} end),
        tutorials: data.tutorials |> MapSet.to_list() |> Enum.sort()
      }
    }
  end

  @impl true
  def save_achievements(character_id, rows) do
    update(character_id, fn d ->
      # as the database does, a row an account granted keeps its source when it is saved again
      keep = fn row, acc ->
        case acc do
          %{source: source} -> Map.put(row, :source, source)
          _ -> row
        end
      end

      %{d | achievements: Enum.reduce(rows, d.achievements, &Map.put(&2, &1.achievement_id, keep.(&1, Map.get(&2, &1.achievement_id))))}
    end)
  end

  @impl true
  def save_account_grants(character_id, rows) do
    update(character_id, fn d ->
      %{d | achievements: Enum.reduce(rows, d.achievements, &Map.put(&2, &1.achievement_id, Map.put(&1, :source, "account")))}
    end)
  end

  @doc "Was the achievement given to the character by an account grant?"
  def account_granted?(character_id, achievement_id),
    do: match?(%{source: "account"}, Map.get(data(character_id).achievements, achievement_id))

  @impl true
  def delete_achievement(character_id, id),
    do: update(character_id, fn d -> %{d | achievements: Map.delete(d.achievements, id)} end)

  @impl true
  def save_titles(character_id, rows) do
    update(character_id, fn d ->
      %{d | titles: Enum.reduce(rows, d.titles, &Map.put(&2, &1.title_id, &1))}
    end)
  end

  @impl true
  def save_active_title(character_id, title_id),
    do: update(character_id, fn d -> %{d | active_title: title_id} end)

  @impl true
  def save_reputation(character_id, faction_id, amount),
    do: update(character_id, fn d -> %{d | reputations: Map.put(d.reputations, faction_id, amount * 1.0)} end)

  @impl true
  def delete_reputation(character_id, faction_id),
    do: update(character_id, fn d -> %{d | reputations: Map.delete(d.reputations, faction_id)} end)

  @impl true
  def save_datacube(character_id, kind, id, progress),
    do: update(character_id, fn d -> %{d | datacubes: Map.put(d.datacubes, {kind, id}, progress)} end)

  @impl true
  def delete_datacube(character_id, kind, id),
    do: update(character_id, fn d -> %{d | datacubes: Map.delete(d.datacubes, {kind, id})} end)

  @impl true
  def save_archive(character_id, article, unlocked, viewed),
    do: update(character_id, fn d -> %{d | archive: Map.put(d.archive, article, {unlocked, viewed})} end)

  @impl true
  def delete_archive(character_id, article),
    do: update(character_id, fn d -> %{d | archive: Map.delete(d.archive, article)} end)

  @impl true
  def save_hex_groups(character_id, zone_map, ids) do
    update(character_id, fn d ->
      %{d | hex_groups: Map.update(d.hex_groups, zone_map, MapSet.new(ids), &MapSet.union(&1, MapSet.new(ids)))}
    end)
  end

  @impl true
  def delete_hex_groups(character_id, :all), do: update(character_id, fn d -> %{d | hex_groups: %{}} end)

  def delete_hex_groups(character_id, zone_map),
    do: update(character_id, fn d -> %{d | hex_groups: Map.delete(d.hex_groups, zone_map)} end)

  @impl true
  def save_tutorial(character_id, id),
    do: update(character_id, fn d -> %{d | tutorials: MapSet.put(d.tutorials, id)} end)

  @impl true
  def delete_tutorials(character_id, :all), do: update(character_id, fn d -> %{d | tutorials: MapSet.new()} end)

  def delete_tutorials(character_id, id),
    do: update(character_id, fn d -> %{d | tutorials: MapSet.delete(d.tutorials, id)} end)

  @impl true
  def completed_by_others?(character_id, achievement_id) do
    ensure_table()

    @table
    |> :ets.tab2list()
    |> Enum.any?(fn {id, d} ->
      case Map.get(d.achievements, achievement_id) do
        %{date_completed: %DateTime{}} = row -> id != character_id and Map.get(row, :source) != "account"
        _ -> false
      end
    end)
  end

  defp data(character_id) do
    ensure_table()

    case :ets.lookup(@table, character_id) do
      [{_, data}] -> data
      [] -> empty()
    end
  end

  defp update(character_id, fun) do
    :ets.insert(@table, {character_id, fun.(data(character_id))})
    :ok
  end

  defp ensure_table do
    if :ets.whereis(@table) == :undefined do
      # Owned by a process of its own so it outlives the caller.
      caller = self()

      spawn(fn ->
        try do
          :ets.new(@table, [:named_table, :public, :set])
        rescue
          ArgumentError -> :already_created
        end

        send(caller, {@table, :ready})
        Process.sleep(:infinity)
      end)

      receive do
        {@table, :ready} -> :ok
      after
        1_000 -> :ok
      end
    end

    :ok
  end
end
