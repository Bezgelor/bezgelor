defmodule BezgelorWorld.BugReport.Context do
  @moduledoc """
  What a bug report carries without the player typing it (docs/design/bug-reports.md).

  `capture/2` runs in the reporting player's connection process, once, when a report is filed,
  and returns one JSON-safe map:

  | key | content |
  |---|---|
  | `character` | id, name, class, level, race, faction |
  | `world` | world id and name, zone id, instance id |
  | `position` | x, y, z |
  | `server` | client build, server version, git commit when known |
  | `quest` | the chosen quest: id, title, state, objectives with progress (nil if none chosen) |
  | `challenge` | the chosen challenge's id, title and server state at submission (nil if none chosen) |
  | `target` | the current target: GUID, kind, ids and, for a creature, its state |
  | `recent_casts` | the last casts: seconds ago, ability id and name, target GUID |
  | `events` | game events of this character from the 60 seconds before (`Bezgelor.Events`) |
  | `log` | server log lines of this character, and server warnings, from the 60 seconds before |
  | `unhandled` | "Unhandled message" warnings and `packet.unhandled` events from the last 5 minutes |
  | `recording` | the lines of the player's own recording (`/c bug record on`), nil without one |

  A target the instance knows only as a player is read from the entity lookup. Anything else
  (a creature, a pet, a prop) is read from the zone's creature state (`Instance.get_creature/2`):
  its health, AI state, combat, leash and the top of its threat list (guids only), position and
  distance to the reporter, with no names. `gone: true` only when neither lookup finds it.

  Not captured, on purpose: chat contents (the report text itself is the only text), whispers,
  e-mail and IP addresses (`LogBuffer.redact/1`; event attributes with ip, email, token or key in
  their name are dropped), anything about other players beyond what the log line of this
  character's own action says.

  The collaborators are replaceable through `opts` so tests need no running zone:
  `:entity_lookup` (`fn guid -> {:ok, entity} | :error end`), `:creature_lookup`
  (`fn guid -> creature_state | nil end`), `:now` (a `DateTime`).
  """

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorWorld.BugReport.{Activity, Challenges, LogBuffer}
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Quest.Store, as: QuestStore
  alias BezgelorWorld.Tradeskills.WorkOrders
  alias BezgelorWorld.Zone.Instance

  require Logger

  @schema 1
  @window_s 60
  @unhandled_window_s 300
  @max_events 40
  @max_log 60

  @classes %{
    1 => "Warrior",
    2 => "Engineer",
    3 => "Esper",
    4 => "Medic",
    5 => "Stalker",
    7 => "Spellslinger"
  }
  @states %{
    1 => "accepted",
    2 => "achieved",
    3 => "completed",
    4 => "botched",
    5 => "mentioned",
    6 => "abandoned",
    7 => "ignored"
  }
  @dropped_event_prefixes ["chat.", "login.", "session.login", "session.connected"]
  @dropped_key ~r/ip|email|token|key|pass/i
  # A quest's flag the client sets when the player tracks it (QuestLog).
  @tracked_flag 0x02

  @doc """
  Capture the context of the player whose connection session is `session` (the connection's
  `session_data`). `opts`: `:quest_id`, `:challenge_id`, `:ability_id`, and `:recording`: `:now` takes the
  player's recording as it is, `:held` as it was when the chat's questions began. Without it a recording is left
  out: the player asked for it to go with their own reports, not with an error the add-on sends by itself.
  """
  @spec capture(map(), keyword()) :: map()
  def capture(session, opts \\ []) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
    character_id = session[:character_id]
    character = session[:character] || %{}
    lookup = Keyword.get(opts, :entity_lookup, entity_lookup(session))
    creature_lookup = Keyword.get(opts, :creature_lookup, creature_lookup(session))
    player = with {:ok, e} <- lookup.(session[:entity_guid]), do: e, else: (_ -> nil)
    activity = Activity.get(character_id)
    zone = with w when not is_nil(w) <- session[:world_id], do: {w, session[:instance_id] || 1}

    %{
      "schema" => @schema,
      "captured_at" => DateTime.to_iso8601(now),
      "character" => character_info(session, character, player),
      "world" => world_info(session, player),
      "position" => position(session, player),
      "server" => server_info(),
      "quest" => quest_info(character_id, Keyword.get(opts, :quest_id)),
      "challenge" => Challenges.capture(session, Keyword.get(opts, :challenge_id)),
      "target" => target_info(activity, player, lookup, creature_lookup),
      "recent_casts" => casts(activity, now),
      "events" => events(character_id, now),
      "log" => log_lines(character_id, zone, now),
      "unhandled" => unhandled(character_id, zone, now),
      "recording" => recording(session, opts[:recording])
    }
    |> json_safe()
  end

  @doc """
  The light part of `capture/2`, for the other player commands that record where the player
  stood (`/c remember`): character, world, position, server, the chosen quest and the target. No
  events, no log lines, no casts. Same privacy rules (no chat, e-mail or IP). Same `opts`.
  """
  @spec basics(map(), keyword()) :: map()
  def basics(session, opts \\ []) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
    character = session[:character] || %{}
    lookup = Keyword.get(opts, :entity_lookup, entity_lookup(session))
    creature_lookup = Keyword.get(opts, :creature_lookup, creature_lookup(session))
    player = with {:ok, e} <- lookup.(session[:entity_guid]), do: e, else: (_ -> nil)

    %{
      "schema" => @schema,
      "captured_at" => DateTime.to_iso8601(now),
      "character" => character_info(session, character, player),
      "world" => world_info(session, player),
      "position" => position(session, player),
      "server" => server_info(),
      "quest" => quest_info(session[:character_id], Keyword.get(opts, :quest_id)),
      "target" =>
        target_info(Activity.get(session[:character_id]), player, lookup, creature_lookup)
    }
    |> json_safe()
  end

  # -- pieces -----------------------------------------------------------------------------

  defp recording(_session, nil), do: nil

  defp recording(session, which),
    do: BezgelorProtocol.SessionRecording.lines(session[:entity_guid], held?: which == :held)

  defp character_info(session, character, player) do
    class = Map.get(character, :class)

    %{
      id: session[:character_id],
      name: session[:character_name] || Map.get(character, :name),
      class: class,
      class_name: Map.get(@classes, class),
      level: (player && player.level) || Map.get(character, :level),
      race: Map.get(character, :race),
      faction_id: Map.get(character, :faction_id)
    }
  end

  # The zone is the one the client last reported (ClientZoneChange, the session's), else the
  # player unit's; 0 is "not known", never a zone (report 45: a unit that entered world 1387 by a
  # teleport kept zone 0, and `0 || session` chose it over the zone the client had reported).
  defp world_info(session, player) do
    world_id = session[:world_id]

    zone_id =
      Enum.find([session[:zone_id], player && player.zone_id], 0, &(is_integer(&1) and &1 > 0))

    %{
      world_id: world_id,
      world_name: world_id && world_name(world_id, zone_id),
      zone_id: zone_id,
      zone_name: zone_name(zone_id),
      instance_id: session[:instance_id]
    }
  end

  @doc """
  The name of a world for a report: the top map (MapZone) the zone `zone_id` lies in, or the world's
  only map, or its instance or asset name (`Instances.Admin.world_name/1`). The World table names
  no world (its localizedTextIdName is 0 for the open worlds); a WorldZone of the same id is
  another place (WorldZone 870 is "Mobile Containment Facility 1" in Murkmire, world 870 Crimson
  Isle).
  """
  @spec world_name(non_neg_integer(), non_neg_integer() | nil) :: String.t() | nil
  def world_name(world_id, zone_id) do
    with id when is_integer(id) <- map_zone(world_id, zone_id),
         %{localizedTextIdName: text_id} <- top_map_zone(id, 0),
         name when is_binary(name) and name != "" <- BezgelorData.text_or_nil(text_id) do
      name
    else
      _ -> BezgelorWorld.Instances.Admin.world_name(world_id)
    end
  end

  @doc """
  The map (MapZone id) a place lies on: the map of the WorldZone `zone_id`, else the world's only
  top map; nil when neither is known. The Field Kit's map pin names it (`GameLib.SetNavPoint`).
  """
  @spec map_zone(non_neg_integer() | nil, non_neg_integer() | nil) :: non_neg_integer() | nil
  def map_zone(world_id, zone_id) do
    BezgelorData.Lore.map_zone_of_world_zone(zone_id) ||
      case for(
             j <- Store.list(:map_zone_world_joins),
             j.worldId == world_id,
             match?(%{mapZoneIdParent: 0}, BezgelorData.Lore.map_zone(j.mapZoneId)),
             uniq: true,
             do: j.mapZoneId
           ) do
        [only] -> only
        _ -> nil
      end
  end

  # A sub-map (the Elder Vault's own map) stands for its top map (Levian Bay).
  defp top_map_zone(id, depth) do
    case BezgelorData.Lore.map_zone(id) do
      %{mapZoneIdParent: parent} when is_integer(parent) and parent > 0 and depth < 8 ->
        top_map_zone(parent, depth + 1) || BezgelorData.Lore.map_zone(id)

      row ->
        row
    end
  end

  defp zone_name(zone_id) when is_integer(zone_id) and zone_id > 0 do
    case BezgelorData.get_zone_with_name(zone_id) do
      {:ok, %{name: name}} when name != "" -> name
      _ -> nil
    end
  end

  defp zone_name(_), do: nil

  defp position(_session, %Entity{position: {x, y, z}}), do: [round1(x), round1(y), round1(z)]

  defp position(session, _player) do
    case session[:entity] do
      %{position: {x, y, z}} -> [round1(x), round1(y), round1(z)]
      _ -> nil
    end
  end

  defp round1(v) when is_number(v), do: Float.round(v * 1.0, 1)
  defp round1(_), do: nil

  defp server_info do
    %{
      client_build: Application.get_env(:bezgelor_crypto, :client_build, 16_042),
      version: app_version(),
      commit: commit()
    }
  end

  defp app_version do
    case Application.spec(:bezgelor_world, :vsn) do
      nil -> nil
      vsn -> to_string(vsn)
    end
  end

  defp commit, do: server_commit()

  @doc """
  The commit the server runs from (short form), read once: from the release's own record
  (`BezgelorWorld.ReleaseInfo`) when it has one, else from git (nil with neither).
  `BezgelorWorld.BugReport.Deploy` reads it at start, so it names the code that is running even
  when the checkout moves on later.
  """
  @spec server_commit() :: String.t() | nil
  def server_commit do
    key = {__MODULE__, :commit}

    case :persistent_term.get(key, :unset) do
      :unset ->
        value = BezgelorWorld.ReleaseInfo.short_commit() || git_commit()

        :persistent_term.put(key, value)
        value

      value ->
        value
    end
  end

  @doc """
  Record the commit the server now runs from: a hot deploy loaded another commit's code
  without a restart (`BezgelorWorld.BugReport.Deploy.code_replaced/1`).
  """
  @spec put_server_commit(String.t() | nil) :: :ok
  def put_server_commit(commit) when is_binary(commit) or is_nil(commit) do
    :persistent_term.put({__MODULE__, :commit}, commit)
    :ok
  end

  defp git_commit do
    case System.cmd("git", ["rev-parse", "--short", "HEAD"], stderr_to_stdout: true) do
      {out, 0} -> String.trim(out)
      _ -> nil
    end
  rescue
    _ -> nil
  end

  @doc "A quest's state and objectives for a character, or nil when the character has no row for it."
  @spec quest_info(integer() | nil, integer() | nil) :: map() | nil
  def quest_info(_character_id, nil), do: nil
  def quest_info(nil, _quest_id), do: nil

  def quest_info(character_id, quest_id) do
    case stored_quests(character_id) do
      {:ok, stored} -> quest_info(stored, quest_id, quest_title(quest_id))
      :error -> %{id: quest_id, title: quest_title(quest_id), state: "not read: the database did not answer"}
    end
  end

  # A report goes out without its quests rather than not at all.
  defp stored_quests(character_id) do
    {:ok, QuestStore.impl().load(character_id)}
  rescue
    error ->
      Logger.warning("[BugReport] quests not read: #{Exception.message(error)}", character_id: character_id)
      :error
  end

  defp quest_info(stored, quest_id, title) do
    log = QuestLog.new(stored)
    quest = Map.get(log.quests, quest_id)

    case {quest, Info.get(quest_id)} do
      {nil, _} ->
        state = if QuestLog.loaded?(log, quest_id), do: "not in the quest log", else: "saved, but could not be loaded"
        %{id: quest_id, title: title, state: state}

      {quest, {:ok, info}} ->
        objectives = if progress_kept?(stored, quest_id), do: objectives(info, quest), else: []

        %{
          id: quest_id,
          title: title,
          state: Map.get(@states, quest.state, to_string(quest.state)),
          flags: quest.flags,
          objectives: objectives
        }

      {quest, :error} ->
        %{id: quest_id, title: title, state: Map.get(@states, quest.state), objectives: []}
    end
  end

  # A completed quest comes from quest history, which keeps no objective progress
  # (Quest.DbStore); QuestLog.new/1 fills that with 0s, so listing its objectives would
  # show each at 0. Only a stored record with progress is listed.
  defp progress_kept?(stored, quest_id) do
    case Enum.find(stored, &(&1.id == quest_id)) do
      %{state: 3} = record -> Map.get(record, :objectives, []) != []
      _ -> true
    end
  end

  defp objectives(info, quest) do
    info.objectives
    |> Enum.with_index()
    |> Enum.map(fn {o, i} ->
      progress = Enum.at(quest.objectives, i, 0)
      max = Info.max_progress(o)

      %{
        id: o.id,
        type: o.type,
        text: objective_text(WorkOrders.shown_row(o, quest)),
        progress: progress,
        max: max,
        done: progress >= max
      }
    end)
  end

  @doc "The text of a quest objective as the quest tracker shows it, or nil."
  @spec objective_text(integer()) :: String.t() | nil
  def objective_text(id) do
    with {:ok, o} <- Store.get_quest_objective(id),
         text_id when is_integer(text_id) and text_id > 0 <- Map.get(o, :localizedTextIdFull),
         {:ok, text} <- BezgelorData.get_text(text_id) do
      text
    else
      _ -> nil
    end
  end

  @doc "A quest's title, or nil."
  @spec quest_title(integer()) :: String.t() | nil
  def quest_title(quest_id) do
    case BezgelorData.get_quest_with_title(quest_id) do
      {:ok, %{title: title}} when title != "" -> title
      _ -> nil
    end
  end

  @doc """
  The player's current quests for the `/c bug` quest list: `[%{id, title, tracked}]`, active
  quests (accepted or achieved), the ones the player tracks first (so the quest on screen is
  number 1), then in quest id order; those without a title left out.
  """
  @spec current_quests(integer() | nil) :: [
          %{id: integer(), title: String.t(), tracked: boolean()}
        ]
  def current_quests(nil), do: []

  def current_quests(character_id) do
    stored =
      case stored_quests(character_id) do
        {:ok, stored} -> stored
        :error -> []
      end

    stored
    |> QuestLog.new()
    |> QuestLog.active()
    |> Enum.map(&{&1, Bitwise.band(&1.flags || 0, @tracked_flag) != 0})
    |> Enum.sort_by(fn {q, tracked?} -> {not tracked?, q.id} end)
    |> Enum.flat_map(fn {q, tracked?} ->
      case quest_title(q.id) do
        nil -> []
        title -> [%{id: q.id, title: title, tracked: tracked?}]
      end
    end)
  end

  @doc "The player's last distinct abilities for the `/c bug` combat list: `[%{id, name}]`, newest first."
  @spec recent_abilities(integer() | nil) :: [%{id: integer(), name: String.t()}]
  def recent_abilities(character_id) do
    character_id
    |> Activity.get()
    |> Map.fetch!(:casts)
    |> Enum.map(& &1.ability_id)
    |> Enum.uniq()
    |> Enum.take(8)
    |> Enum.map(fn id -> %{id: id, name: ability_name(id) || "Ability #{id}"} end)
  end

  @doc "The player's current target: `%{guid, name, ...}` or nil."
  @spec current_target(map(), keyword()) :: map() | nil
  def current_target(session, opts \\ []) do
    lookup = Keyword.get(opts, :entity_lookup, entity_lookup(session))
    creature_lookup = Keyword.get(opts, :creature_lookup, creature_lookup(session))
    activity = Activity.get(session[:character_id])
    player = with {:ok, e} <- lookup.(session[:entity_guid]), do: e, else: (_ -> nil)
    target_info(activity, player, lookup, creature_lookup)
  end

  defp target_info(activity, player, lookup, creature_lookup) do
    guid = (player && player.target_guid) || activity.target_guid

    with guid when is_integer(guid) and guid > 0 <- guid do
      case lookup.(guid) do
        {:ok, entity} ->
          entity_target(guid, entity)

        _ ->
          case creature_lookup.(guid) do
            %{} = creature ->
              if Map.get(creature, :despawned, false),
                do: gone_target(guid),
                else: creature_target(guid, creature, player)

            _ ->
              gone_target(guid)
          end
      end
    else
      _ -> nil
    end
  end

  defp entity_target(guid, entity) do
    %{
      guid: guid,
      kind: entity.type,
      creature_id: entity.creature_id,
      name: entity.name || creature_name(entity.creature_id),
      level: entity.level,
      health: entity.health,
      max_health: entity.max_health,
      dead: entity.is_dead
    }
  end

  # A creature target: the instance's live state, without its name. `leashing` is the fight
  # holding a leash point (combat began there) while it is still fighting or running home;
  # `evading` is the running-home AI state itself.
  defp creature_target(guid, %{entity: entity, ai: ai} = creature, player) do
    state = AI.get_state(ai)

    %{
      guid: guid,
      kind: :creature,
      creature_id: entity.creature_id,
      level: entity.level,
      health: entity.health,
      max_health: entity.max_health,
      dead: AI.dead?(ai),
      ai_state: state,
      in_combat: AI.in_combat?(ai),
      evading: state == :evade,
      leashing: Map.get(creature, :leash_position) != nil and state in [:combat, :evade],
      threat: threat_guids(ai),
      position: coordinates(entity.position),
      distance: distance_to(player, entity.position),
      gone: false
    }
  end

  defp gone_target(guid), do: %{guid: guid, name: nil, gone: true}

  defp threat_guids(ai) do
    ai.threat_table
    |> Enum.sort_by(fn {_guid, threat} -> -threat end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.take(3)
  end

  defp coordinates({x, y, z}), do: [round1(x), round1(y), round1(z)]

  defp distance_to(%{position: {x1, y1, z1}}, {x2, y2, z2}) do
    Float.round(
      :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2)),
      1
    )
  end

  defp distance_to(_player, _position), do: nil

  @doc "A creature's name from the client data (its localized name), or nil."
  @spec creature_name(integer() | nil) :: String.t() | nil
  def creature_name(nil), do: nil

  def creature_name(creature_id) do
    with {:ok, creature} <- BezgelorData.get_creature(creature_id),
         id when is_integer(id) and id > 0 <-
           Map.get(creature, :localizedTextIdName) || Map.get(creature, :name_text_id),
         {:ok, name} <- BezgelorData.get_text(id) do
      name
    else
      _ -> nil
    end
  end

  defp casts(activity, now) do
    now_ms = DateTime.to_unix(now, :millisecond)

    for cast <- activity.casts do
      %{
        ago_s: max(div(now_ms - cast.at, 1000), 0),
        ability_id: cast.ability_id,
        ability: ability_name(cast.ability_id),
        target_guid: cast.target_guid
      }
    end
  end

  @doc "An ability's name from the Spell4Base table, or nil."
  @spec ability_name(integer()) :: String.t() | nil
  def ability_name(spell4_base_id) do
    with {:ok, base} <- Store.get_spell4_base(spell4_base_id),
         id when is_integer(id) and id > 0 <- Map.get(base, :localizedTextIdName),
         {:ok, name} <- BezgelorData.get_text(id) do
      name
    else
      _ -> nil
    end
  end

  defp events(nil, _now), do: []

  defp events(character_id, now) do
    since = DateTime.add(now, -@window_s, :second)

    character_id
    |> event_rows(since)
    |> Enum.reject(&dropped_event?/1)
    |> Enum.take(@max_events)
    |> Enum.reverse()
    |> Enum.map(&event_map/1)
  end

  defp event_rows(character_id, since) do
    # Events are batch-written; write what is waiting so the last minute is complete.
    try do
      Bezgelor.Events.flush()
    catch
      :exit, _ -> :ok
    end

    Bezgelor.Events.Query.list(%{involving: character_id, from: since}, limit: 100)
  rescue
    error ->
      Logger.warning(
        "[BugReport] events for the report could not be read: #{Exception.message(error)}"
      )

      []
  end

  defp dropped_event?(row),
    do: Enum.any?(@dropped_event_prefixes, &String.starts_with?(row.type, &1))

  defp event_map(row) do
    %{
      at: DateTime.to_iso8601(row.occurred_at),
      type: row.type,
      subject: if(row.subject_type, do: "#{row.subject_type}:#{row.subject_id}"),
      amount: row.amount,
      data: scrub(row.data)
    }
  end

  defp scrub(data) when is_map(data) do
    data
    |> Enum.reject(fn {k, _} -> Regex.match?(@dropped_key, to_string(k)) end)
    |> Map.new()
  end

  defp scrub(other), do: other

  defp log_lines(character_id, zone, now) do
    since = DateTime.to_unix(now, :microsecond) - @window_s * 1_000_000

    character_id
    |> LogBuffer.lines(since_us: since, zone: zone, limit: @max_log)
    |> Enum.map(&%{at: DateTime.to_iso8601(&1.at), level: &1.level, text: &1.text})
  end

  defp unhandled(character_id, zone, now) do
    since = DateTime.to_unix(now, :microsecond) - @unhandled_window_s * 1_000_000

    from_log =
      character_id
      |> LogBuffer.lines(since_us: since, zone: zone, limit: 200)
      |> Enum.filter(&String.contains?(&1.text, "Unhandled"))
      |> Enum.take(-5)
      |> Enum.map(&%{at: DateTime.to_iso8601(&1.at), text: &1.text})

    from_log
  end

  defp entity_lookup(session) do
    case {session[:world_id], session[:instance_id]} do
      {nil, _} ->
        fn _guid -> :error end

      {world_id, instance_id} ->
        zone = {world_id, instance_id || 1}

        fn
          guid when is_integer(guid) ->
            try do
              Instance.get_entity(zone, guid)
            catch
              :exit, _ -> :error
            end

          _ ->
            :error
        end
    end
  end

  defp creature_lookup(session) do
    case {session[:world_id], session[:instance_id]} do
      {nil, _} ->
        fn _guid -> nil end

      {world_id, instance_id} ->
        zone = {world_id, instance_id || 1}

        fn
          guid when is_integer(guid) ->
            try do
              Instance.get_unit(zone, guid)
            catch
              :exit, _ -> nil
            end

          _ ->
            nil
        end
    end
  end

  # Tuples and atoms to JSON-safe terms, string keys, so the map is the same in memory and as stored.
  defp json_safe(map), do: map |> Jason.encode!() |> Jason.decode!()
end
