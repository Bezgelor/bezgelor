defmodule BezgelorWorld.Lore.View do
  @moduledoc """
  A character's lore and exploration as the admin portal shows it: names from
  the client text table next to the stored numbers. Read-only; changes go
  through `BezgelorWorld.Progress.command/2` (`BezgelorWorld.Lore.Events`).
  """

  import Bitwise

  alias BezgelorData.Lore
  alias BezgelorWorld.Lore.{Archive, Datacubes, ZoneCompletion, ZoneMap}

  @type_labels %{0 => "Datacube", 1 => "Tale", 2 => "Journal entry"}
  @faction_labels %{0 => "Both", 1 => "Exile", 2 => "Dominion"}

  # -- datacubes ---------------------------------------------------------------------

  @doc """
  Datacubes and journal volumes: the character's own when `query` is empty,
  otherwise every datacube / volume whose id, title or zone matches. At most `limit`.
  Rows: `%{kind, id, name, type, zone, faction, progress, parts, status}`.
  """
  @spec datacubes(map(), String.t(), keyword()) :: [map()]
  def datacubes(%{lore: lore}, query \\ "", opts \\ []) do
    limit = Keyword.get(opts, :limit, 60)
    query = normalize(query)

    candidates =
      if query == "" do
        for {{kind, id}, _} <- Enum.sort(lore.datacubes), row <- List.wrap(source(kind, id)), do: row
      else
        all_datacubes() |> Enum.filter(&matches?(&1, query))
      end

    candidates |> Enum.take(limit) |> Enum.map(&datacube_row(&1, lore.datacubes))
  end

  defp all_datacubes do
    for(d <- Lore.datacubes(), do: {:datacube, d}) ++ for(v <- Lore.volumes(), do: {:volume, v})
  end

  defp source(:datacube, id), do: with(d when d != nil <- Lore.datacube(id), do: {:datacube, d})
  defp source(:volume, id), do: with(v when v != nil <- Lore.volume(id), do: {:volume, v})

  defp matches?({:datacube, d}, q) do
    String.contains?(Integer.to_string(d.id), q) or String.contains?(String.downcase(text(d.localizedTextIdTitle)), q) or
      String.contains?(String.downcase(zone_name(d.worldZoneId)), q)
  end

  defp matches?({:volume, v}, q) do
    String.contains?("v#{v.id}", q) or String.contains?("volume #{v.id}", q) or
      String.contains?(String.downcase(text(v.localizedTextIdName)), q)
  end

  defp datacube_row({:datacube, d}, owned) do
    progress = Map.get(owned, {:datacube, d.id})
    complete? = progress != nil and Datacubes.complete?(:datacube, d.id, progress)

    %{
      kind: :datacube,
      id: d.id,
      name: text(d.localizedTextIdTitle, "Datacube #{d.id}"),
      type: Map.get(@type_labels, d.datacubeTypeEnum, "?"),
      zone: zone_name(d.worldZoneId),
      faction: Map.get(@faction_labels, d.datacubeFactionEnum, "?"),
      progress: progress,
      parts: if(d.datacubeTypeEnum == 1, do: "#{popcount(progress || 0)}/#{d.unlockCount}", else: nil),
      status: status(progress, complete?)
    }
  end

  defp datacube_row({:volume, v}, owned) do
    progress = Map.get(owned, {:volume, v.id})
    complete? = progress != nil and Datacubes.complete?(:volume, v.id, progress)

    %{
      kind: :volume,
      id: v.id,
      name: text(v.localizedTextIdName, "Journal volume #{v.id}"),
      type: "Journal volume",
      zone: "",
      faction: "",
      progress: progress,
      parts: "#{popcount(progress || 0)}/#{length(v.datacubes)}",
      status: status(progress, complete?)
    }
  end

  defp status(nil, _), do: :none
  defp status(_, true), do: :complete
  defp status(_, false), do: :partial

  @doc "Totals for the header: `%{datacubes, tales, volumes, complete_volumes, articles, entries}`."
  @spec summary(map()) :: map()
  def summary(%{lore: lore}), do: Map.merge(Datacubes.totals(lore.datacubes), Archive.totals(lore.archive))

  # -- Galactic Archive ----------------------------------------------------------------

  @doc """
  Archive articles: the character's own when `query` is empty, else every article
  whose id or title matches. Rows: `%{id, title, zone, entries, status}` with
  `entries: [%{id, index, heading, unlocked?}]`.
  """
  @spec articles(map(), String.t(), keyword()) :: [map()]
  def articles(%{lore: lore}, query \\ "", opts \\ []) do
    limit = Keyword.get(opts, :limit, 30)
    query = normalize(query)

    candidates =
      if query == "" do
        for {id, _} <- Enum.sort(lore.archive), a <- List.wrap(Lore.article(id)), do: a
      else
        Enum.filter(Lore.articles(), fn a ->
          String.contains?(Integer.to_string(a.id), query) or String.contains?(String.downcase(text(a.localizedTextIdTitle)), query)
        end)
      end

    candidates
    |> Enum.take(limit)
    |> Enum.map(fn a ->
      flags = Archive.flags(lore.archive, a.id)

      entries =
        for {entry, i} <- Enum.with_index(a.entries), entry != 0 do
          %{
            id: entry,
            index: i,
            heading: text(Map.get(Lore.entry(entry) || %{}, :localizedTextIdHeading, 0), "Entry #{entry}"),
            unlocked?: (flags.unlocked &&& 1 <<< i) != 0
          }
        end

      unlocked = Enum.count(entries, & &1.unlocked?)

      %{
        id: a.id,
        title: text(a.localizedTextIdTitle, "Article #{a.id}"),
        zone: zone_name(a.worldZoneId),
        entries: entries,
        viewed?: flags.viewed == flags.unlocked and flags.unlocked != 0,
        status: cond do
          unlocked == 0 -> :none
          unlocked == length(entries) -> :complete
          true -> :partial
        end
      }
    end)
  end

  # -- zone completion -------------------------------------------------------------------

  @doc """
  Zone completion rows for the character's faction: `%{map_zone_id, name, percent,
  goals, done, exploration, faction}`; `completed_quests` are Quest2 ids,
  `completed_challenges` Challenge ids.
  """
  @spec zones(map(), [non_neg_integer()], [non_neg_integer()]) :: [map()]
  def zones(
        %{lore: lore, character: character},
        completed_quests \\ [],
        completed_challenges \\ []
      ) do
    faction = Lore.faction_enum(character[:faction_id])

    lore
    |> ZoneCompletion.all(faction, %{
      completed_quests: completed_quests,
      completed_challenges: completed_challenges
    })
    |> Enum.map(fn row ->
      zone = Lore.map_zone(row.map_zone_id) || %{}

      Map.merge(row, %{
        name: text(Map.get(zone, :localizedTextIdName, 0), "Map zone #{row.map_zone_id}"),
        faction_label: Map.get(@faction_labels, row.faction_enum, "?"),
        revealed?: Map.has_key?(lore.zone_map, row.map_zone_id)
      })
    end)
    |> Enum.sort_by(&{&1.name, &1.faction_enum})
  end

  @doc "Percent of a zone map revealed."
  @spec explored(map(), non_neg_integer()) :: non_neg_integer()
  def explored(%{lore: lore}, map_zone_id), do: ZoneMap.percent(lore.zone_map, map_zone_id)

  # -- tutorials ----------------------------------------------------------------------------

  @doc "Tutorials the server has sent: `[%{id, title, category}]`; all zone tutorials unsent ones are in `unsent/1`."
  @spec tutorials(map()) :: [map()]
  def tutorials(%{lore: lore}), do: lore.tutorials |> Enum.sort() |> Enum.map(&tutorial_row/1)

  @doc "Zone welcome tutorials for the character's faction that the server has not sent yet (and could: they have a zone)."
  @spec unsent(map()) :: [map()]
  def unsent(%{lore: lore, character: character}) do
    faction = Lore.faction_enum(character[:faction_id])

    for t <- BezgelorData.Store.list(:zone_tutorials) |> Enum.sort_by(& &1.id),
        t.zones != [],
        t.faction in [0, faction] or faction == 0,
        not MapSet.member?(lore.tutorials, t.id),
        do: tutorial_row(t.id)
  end

  defp tutorial_row(id) do
    row = Lore.tutorial(id) || %{}

    %{
      id: id,
      title: text(Lore.tutorial_title_text_id(id), "Tutorial #{id}"),
      category: Map.get(row, :tutorialCategoryEnum)
    }
  end

  # -- helpers ----------------------------------------------------------------------------

  defp zone_name(0), do: ""

  defp zone_name(zone_id) do
    case BezgelorData.Store.get(:zones, zone_id) do
      {:ok, %{name_text_id: id}} -> text(id, "Zone #{zone_id}")
      _ -> "Zone #{zone_id}"
    end
  end

  defp text(id, default \\ "")
  defp text(0, default), do: default

  defp text(id, default) do
    case BezgelorData.get_text(id) do
      {:ok, text} -> text
      :error -> default
    end
  end

  defp normalize(query), do: query |> to_string() |> String.trim() |> String.downcase()

  defp popcount(0), do: 0
  defp popcount(n), do: (n &&& 1) + popcount(n >>> 1)
end
