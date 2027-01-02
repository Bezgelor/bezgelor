defmodule BezgelorWorld.Path.Admin do
  @moduledoc """
  A character's paths for the portal (admin paths tab, player view): its
  path levels and every mission it has progress in or that its current
  episodes offer, and the admin actions complete / reset a mission.

  An online character is read and changed in its zone instance
  (`BezgelorWorld.Zone.Instance.path_admin/3`), so its client is told at
  once; an offline one's stored progress (`BezgelorWorld.Path.Store`) is
  read and edited.
  """

  require Logger

  alias BezgelorData.Paths, as: PathData
  alias BezgelorWorld.Path.{Missions, Store}
  alias BezgelorWorld.WorldManager
  alias BezgelorWorld.Zone.Instance

  @path_names %{0 => "Soldier", 1 => "Settler", 2 => "Scientist", 3 => "Explorer"}

  @type_names %{
    0 => "Holdout",
    2 => "Scan",
    3 => "Area",
    4 => "Assassinate",
    5 => "Demolition",
    6 => "Rescue",
    7 => "SWAT",
    12 => "Door",
    13 => "Scavenger hunt",
    14 => "Scan checklist",
    15 => "Vista",
    16 => "Cartography",
    17 => "Activate checklist",
    18 => "Power map",
    19 => "Hub",
    20 => "Field study",
    21 => "Project",
    22 => "Experimentation",
    23 => "Specimen survey",
    24 => "Datacube",
    25 => "Civil service",
    26 => "Public safety",
    27 => "Cache"
  }

  @doc "Path name."
  def path_name(path), do: Map.get(@path_names, path, "?")

  @doc "Mission type name."
  def type_name(type), do: Map.get(@type_names, type, "Type #{type}")

  @doc """
  The paths view of a character: `%{online?, active, levels: [%{path, name,
  level, xp, unlocked}], episode, missions: [%{id, name, type, type_name,
  episode, episode_name, completed, progress, needed, style, location}]}`.
  Missions are the active path's: those with progress plus the current
  episode's (online) or the episodes it has progress in.
  """
  @spec view(integer()) :: {:ok, map()} | {:error, term()}
  def view(character_id) do
    case path_state(character_id) do
      {:ok, path, online?, faction} ->
        {:ok, build(path, online?, faction)}

      error ->
        error
    end
  end

  defp path_state(character_id) do
    case zone_of(character_id) do
      {zone, faction} ->
        case Instance.path_admin(zone, character_id, :state) do
          {:ok, path} -> {:ok, path, true, faction}
          _ -> offline_state(character_id)
        end

      nil ->
        offline_state(character_id)
    end
  catch
    :exit, _ -> offline_state(character_id)
  end

  defp offline_state(character_id) do
    case BezgelorDb.Characters.get_character(character_id) do
      nil ->
        {:error, :not_found}

      character ->
        active = Map.get(character, :active_path) || 0
        stored = Store.impl().load(character_id, active)
        {:ok, Map.merge(stored, %{active: active, episode: nil}), false, character.faction_id}
    end
  end

  defp zone_of(character_id) do
    case WorldManager.get_session_by_character(character_id) do
      %{zone_id: zone_id, instance_id: instance_id} when is_integer(zone_id) ->
        faction =
          case BezgelorDb.Characters.get_character(character_id) do
            nil -> nil
            c -> c.faction_id
          end

        {{zone_id, instance_id || 1}, faction}

      _ ->
        nil
    end
  end

  defp build(path, online?, faction) do
    active = path.active

    levels =
      for p <- 0..3 do
        entry = Map.get(path.entries, p, %{total_xp: 0, unlocked: p == active})

        %{
          path: p,
          name: path_name(p),
          xp: entry.total_xp,
          level: PathData.level_for_xp(p, entry.total_xp),
          unlocked: entry.unlocked
        }
      end

    episodes =
      path.missions
      |> Map.keys()
      |> Enum.map(&PathData.mission/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.filter(&(&1.pathTypeEnum == active))
      |> Enum.map(& &1.pathEpisodeId)
      |> then(&[path[:episode] | &1])
      |> Enum.reject(&(&1 in [nil, 0]))
      |> Enum.uniq()

    missions =
      for episode <- episodes,
          row <- PathData.episode_missions(episode, faction),
          do: mission_row(row, Map.get(path.missions, row.id) || Missions.new(row), faction)

    %{
      online?: online?,
      active: active,
      active_name: path_name(active),
      episode: path[:episode],
      levels: levels,
      missions: Enum.sort_by(missions, &{&1.episode, &1.id})
    }
  end

  defp mission_row(row, progress, faction) do
    needed = Missions.needed_for(row, faction)
    style = Missions.style(row)

    done =
      case style do
        :bits -> Missions.popcount(progress.objective_flags)
        :count -> progress.objective_flags
        :flag -> if(progress.completed, do: 1, else: 0)
      end

    %{
      id: row.id,
      name: text(row.localizedTextIdName),
      type: row.pathMissionTypeEnum,
      type_name: type_name(row.pathMissionTypeEnum),
      episode: row.pathEpisodeId,
      episode_name: episode_name(row.pathEpisodeId),
      completed: progress.completed,
      progress: done,
      needed: needed,
      style: style,
      location: row.worldLocation2Id00
    }
  end

  @doc "Complete a mission (admin): online through the zone, offline in the store."
  @spec complete(integer(), non_neg_integer()) :: :ok | {:error, term()}
  def complete(character_id, mission_id), do: change(character_id, mission_id, :complete)

  @doc "Reset a mission to new (admin)."
  @spec reset(integer(), non_neg_integer()) :: :ok | {:error, term()}
  def reset(character_id, mission_id), do: change(character_id, mission_id, :reset)

  defp change(character_id, mission_id, op) do
    with %{} = row <- PathData.mission(mission_id) || {:error, :unknown_mission} do
      request =
        if op == :complete,
          do: {:complete_mission, mission_id},
          else: {:reset_mission, mission_id}

      result =
        case zone_of(character_id) do
          {zone, _} ->
            case Instance.path_admin(zone, character_id, request) do
              {:ok, _} -> :ok
              _ -> offline_change(character_id, row, op)
            end

          nil ->
            offline_change(character_id, row, op)
        end

      if result == :ok do
        Logger.info("[Path] Admin #{op} of mission #{mission_id} for character #{character_id}")
        :telemetry.execute([:bezgelor, :path, :admin], %{count: 1}, %{op: op})
      end

      result
    end
  catch
    :exit, reason -> {:error, reason}
  end

  defp offline_change(character_id, row, op) do
    case BezgelorDb.Characters.get_character(character_id) do
      nil ->
        {:error, :not_found}

      character ->
        progress = Missions.new(row)

        progress =
          if op == :complete,
            do: Missions.complete(progress, row, character.faction_id),
            else: progress

        Store.impl().save_mission(character_id, progress)
    end
  end

  defp episode_name(id) do
    case PathData.episode(id) do
      %{localizedTextIdName: t} -> text(t)
      _ -> "Episode #{id}"
    end
  end

  defp text(id) do
    case BezgelorData.get_text(id) do
      {:ok, t} -> t
      :error -> "##{id}"
    end
  end
end
