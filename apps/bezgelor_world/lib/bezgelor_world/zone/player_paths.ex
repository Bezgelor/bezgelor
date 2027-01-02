defmodule BezgelorWorld.Zone.PlayerPaths do
  @moduledoc """
  The path side of a player owned by a zone instance: path XP and levels with
  their rewards (NexusForever `PathManager`), path change and unlock requests
  (`ClientPathChangeRequestHandler` / `ClientPathUnlockHandler`), and path
  missions - designed, NexusForever has none (`BezgelorWorld.Path.Missions`).

  Like `BezgelorWorld.Zone.PlayerQuests`, every function takes the player's
  zone `info` and returns `{info, outbound}` (`{:player | :all, opcode, payload}`).
  The state is `info.path`:

      %{active, entries: %{path => %{path, unlocked, total_xp, level_rewarded}},
        activated_at, missions: %{mission_id => progress}, episode, zone_id,
        checked_units: %{mission_id => [{unit key, checked_at_ms}]},
        shortcuts: MapSet of {spell4_id, mission_id} tool spells the client was sent,
        sent_episodes: MapSet of episode ids the client holds since the last map entry}

  ## Episodes (designed from the client's handlers)

  The client only knows the episodes and missions the server sends, and
  forgets them on every map entry: the ServerChangeWorld (`0x1403b6de0`) and
  ServerPlayerCreate (`0x1403b5f80`) handlers delete them all (`0x14056e380`).
  ServerPathInitialise doesn't: its handler (`0x1404927d0`) builds the new
  path object, which copies the old one's episode map (`0x14056e070`), so a
  path change or unlock keeps every episode the client holds. So on entering
  a zone instance, and when the player crosses into another top-level zone,
  the player gets ServerPathEpisodeProgress for the episode of its active path
  in that zone (PathEpisode.worldZoneId, through parent zones) and for every
  other episode it has progress in, then ServerPathSetCurrentEpisode.

  Each episode is sent at most once per map entry (`sent_episodes`). The
  client's ServerPathEpisodeProgress handler (`0x14056e520`) deletes the
  episode object it already holds for that id, builds the new one and fires
  PlayerPathRefresh from inside that constructor (`0x14056da50`), and only
  then puts the new object in its episode map: during the event the map still
  points at the deleted object. The path UI's handler walks that map, and the
  client crashed reading the freed episode's missions (`0x1406edc4f`,
  "OnPlayerPathRefresh", 2026-12-02 and 2026-12-03, both on a map entry at
  zone 0 whose zone resolution then sent the episode again; and `0x1403d7bd9`
  in PathMission:GetType, 2026-12-06, on GM path changes back and forth, each
  of which sent the new path's episode again). An episode the client already
  holds is made current with ServerPathSetCurrentEpisode alone; its missions'
  later changes go by ServerPathMissionUpdate.

  Every mission of the current episode that the player's faction can do is
  given (unlocked) on arrival - live WildStar unlocked most of them as the
  player came near or met the contact NPC; there is no proximity system yet.
  A mission's progress is saved once it changes.

  ## Rewards (designed where NexusForever has nothing)

    * Mission complete: path XP (`Missions.reward_xp/2`).
    * Episode complete (every mission of it done): its PathReward type 2 items.
    * Path level: NexusForever `GrantLevelUpReward` - PathReward type 0 rows of
      the PathLevel id without flags whose prerequisite the player meets (the
      faction rows, Prerequisite 18 Dominion / 19 Exile: most path titles and the
      uniforms; reports 1415, 1770): items (reason PathReward)
      and spells (the path abilities, added to the spell book now). Titles
      are published to `BezgelorWorld.Progress` (`{:title_grant, id}`);
      NexusForever's level-up spell 53234 isn't cast.
  """

  import Bitwise

  require Logger

  alias BezgelorData.Paths, as: PathData
  alias BezgelorData.Store, as: DataStore
  alias BezgelorProtocol.{AbilityPackets, PacketWriter, PathPackets}

  alias BezgelorProtocol.Packets.World.{
    ServerItemError,
    ServerPathChangeResult,
    ServerPathEpisodeProgress,
    ServerPathExplorerPowerMapFailed,
    ServerPathMissionUpdate,
    ServerPathSetCurrentEpisode,
    ServerPathSoldierTriggerOrdersTextOnUnit,
    ServerPathUnlockResult,
    ServerPathUpdateXp,
    ServerQuestSpellShortcut,
    ServerSetUnitPathType
  }

  alias BezgelorWorld.Ability.{Loadout, Persistence}
  alias BezgelorWorld.Account.Currencies
  alias BezgelorWorld.Crafting.Payment
  alias BezgelorWorld.{EconomyEvents, Inventory}
  alias BezgelorWorld.Path.{Missions, Store}
  alias BezgelorWorld.Storefront.Mode
  alias BezgelorWorld.SupplySatchel

  @type outbound :: [
          {:player | :all, atom(), binary()}
          | {:ability_slots, [AbilityPackets.learned_slot()], [{atom(), binary()}]}
        ]

  # PathMission.pathMissionTypeEnum: an Explorer's power map (tracking).
  @power_map 18

  # GenericError
  @ok 0x00
  @path_already_unlocked 0xA2
  @path_insufficient_funds 0xA3
  @path_change_insufficient_funds 0xA4
  @path_change_not_unlocked 0xA5
  @path_change_on_cooldown 0xA6
  @path_change_requested 0xA7

  # GameFormula: unlock cost (service tokens); path change cooldown (s) / bypass cost (service
  # tokens). The client's GetPathUnlockCost (FUN_1406f1310) and GetPathChangeCooldownBypassCost
  # (FUN_1406f11f0) show the same fields in the prompt the player agrees to.
  @formula_unlock 2365
  @formula_change 2366

  # ---------------------------------------------------------------------------
  # Loading and episodes

  @doc "The path state of a character entering a zone, from the store."
  @spec load(map()) :: map()
  def load(character) do
    active = active_path(character)

    stored =
      case Map.get(character, :id) do
        id when is_integer(id) -> Store.impl().load(id, active)
        _ -> nil
      end

    stored =
      stored ||
        %{
          entries:
            Map.new(0..3, &{&1, %{path: &1, unlocked: &1 == active, total_xp: 0, level_rewarded: 0}}),
          missions: %{},
          activated_at: nil
        }

    %{
      active: active,
      entries: stored.entries,
      activated_at: stored.activated_at,
      missions: stored.missions,
      episode: nil,
      zone_id: nil,
      checked_units: %{},
      shortcuts: MapSet.new(),
      sent_episodes: MapSet.new()
    }
  end

  @doc """
  The player entered the zone instance in WorldZone `zone_id`: its episodes
  (see the moduledoc), the current one last.
  """
  @spec entered(map(), non_neg_integer() | nil) :: {map(), outbound()}
  def entered(info, zone_id) do
    info = ensure_loaded(info)
    # The map entry's ServerChangeWorld emptied the client's episodes.
    episodes(%{info | path: Map.put(info.path, :sent_episodes, MapSet.new())}, zone_id)
  end

  # The active path's episodes in WorldZone `zone_id` and those it has progress in,
  # the current one last; an episode the client holds (`sent_episodes`) isn't sent
  # again (see the moduledoc).
  defp episodes(info, zone_id) do
    path = info.path
    current = PathData.episode_for_zone(path.active, zone_id)
    {info, current_missions} = give_episode_missions(info, current)

    episode_ids =
      info.path.missions
      |> Map.keys()
      |> Enum.map(&PathData.mission/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.filter(&(&1.pathTypeEnum == path.active))
      |> Enum.map(& &1.pathEpisodeId)
      |> Enum.uniq()
      |> Enum.reject(&(current && &1 == current.id))
      |> Enum.sort()

    others = for id <- episode_ids, not episode_sent?(info, id), do: player(episode_progress(info, id))

    current_out =
      case current do
        nil ->
          []

        ep ->
          if episode_sent?(info, ep.id),
            do: [],
            else: [player(%ServerPathEpisodeProgress{episode_id: ep.id, missions: Enum.map(current_missions, &wire/1)})]
      end

    episode_id = if current, do: current.id, else: 0
    info = put_in(info.path.episode, episode_id)
    info = put_in(info.path.zone_id, zone_id)
    sent = if current, do: [current.id | episode_ids], else: episode_ids
    info = Enum.reduce(sent, info, &mark_episode_sent(&2, &1))
    # The started missions' tool spells after the missions (the client's GetSpell
    # needs the mission known); a repeated add is harmless.
    {info, removals, additions} = sync_shortcuts(info, :all)
    shortcut_out = removals ++ additions

    {info, others ++ current_out ++ [player(%ServerPathSetCurrentEpisode{episode_id: episode_id})] ++ shortcut_out}
  end

  @doc """
  The player crossed into WorldZone `zone_id` (ClientZoneChange): when that
  zone has another episode of the active path, it becomes the current one.
  An episode the client already holds isn't sent again (see the moduledoc).
  """
  @spec zone_changed(map(), non_neg_integer()) :: {map(), outbound()}
  def zone_changed(info, zone_id) do
    info = ensure_loaded(info)

    case PathData.episode_for_zone(info.path.active, zone_id) do
      %{id: id} = episode when id != info.path.episode ->
        {info, failed} = fail_power_map(info)

        {info, progress_out} =
          if episode_sent?(info, id) do
            {info, []}
          else
            {info, missions} = give_episode_missions(info, episode)
            {mark_episode_sent(info, id),
             [player(%ServerPathEpisodeProgress{episode_id: id, missions: Enum.map(missions, &wire/1)})]}
          end

        info = info |> put_in([:path, :episode], id) |> put_in([:path, :zone_id], zone_id)
        {info, failed ++ progress_out ++ [player(%ServerPathSetCurrentEpisode{episode_id: id})]}

      _ ->
        {put_in(info.path.zone_id, zone_id), []}
    end
  end

  # A power map's run ends with its episode or path. The client looks the mission up among those of the current episode
  # (0x1404804a0), so it must hear of the end before it hears of the other episode: later it ignores the message, and the
  # window of the run stays on the screen (seen in the client). The script ends the run itself at its next look.
  defp fail_power_map(%{power_map_running: mission_id} = info) do
    row = PathData.mission(mission_id)

    {Map.delete(info, :power_map_running),
     [player(%ServerPathExplorerPowerMapFailed{path_explorer_power_map_id: row.objectId})]}
  end

  defp fail_power_map(info), do: {info, []}

  # The current episode's missions for the player's faction, given (saved
  # progress or new) - returns the progress list for the client.
  defp give_episode_missions(info, nil), do: {info, []}

  defp give_episode_missions(info, episode) do
    rows = PathData.episode_missions(episode.id, Map.get(info.character, :faction_id))

    missions =
      for row <- rows, do: Map.get(info.path.missions, row.id) || Missions.new(row)

    {info, missions}
  end

  # Has the client got episode `id` since the last map entry? (A second
  # ServerPathEpisodeProgress for it can crash the client: see the moduledoc.)
  defp episode_sent?(info, id), do: MapSet.member?(Map.get(info.path, :sent_episodes, MapSet.new()), id)

  defp mark_episode_sent(info, id),
    do: %{info | path: Map.update(info.path, :sent_episodes, MapSet.new([id]), &MapSet.put(&1, id))}

  # An episode the player has progress in but isn't in: its missions for the
  # player's faction, with saved progress.
  defp episode_progress(info, episode_id) do
    rows = PathData.episode_missions(episode_id, Map.get(info.character, :faction_id))

    %ServerPathEpisodeProgress{
      episode_id: episode_id,
      missions: for(row <- rows, do: wire(Map.get(info.path.missions, row.id) || Missions.new(row)))
    }
  end

  # ---------------------------------------------------------------------------
  # Mission progress

  @doc """
  The player got kill credit for a creature: Assassinate / SWAT missions, once
  started at their beacon (`Missions.awaits_beacon?/2`).
  """
  @spec creature_killed(map(), non_neg_integer()) :: {map(), outbound()}
  def creature_killed(info, creature_id) do
    progress_missions(info, fn row, progress ->
      case Missions.driver(row) do
        {:kill, target} ->
          if Missions.targets?(target, creature_id),
            do: {:update, Missions.add_one(progress, target)},
            else: :skip

        _ ->
          :skip
      end
    end)
  end

  @doc """
  The player activated (ClientActivateUnitCast) unit `unit_guid` of creature
  `creature_id`: Demolition / Rescue / ActivateChecklist missions. A checklist
  counts each unit once, in the unit's own bit (`checklist_bit`, its spawn's QuestChecklistIdx)
  so the client draws that unit done and no other.
  """
  @spec activated(map(), non_neg_integer(), term(), non_neg_integer() | nil) ::
          {map(), outbound()}
  def activated(info, creature_id, unit_guid \\ nil, checklist_bit \\ nil) do
    progress_missions(info, fn row, progress ->
      case Missions.driver(row) do
        {:activate, target} ->
          # A unit counts once per mission (`unit_guid` is the zone's unit key: the
          # creature, its spawn and which life of it, so a respawn counts again).
          checked = get_in(info, [:path, :checked_units, row.id]) || []

          cond do
            not Missions.targets?(target, creature_id) -> :skip
            unit_guid && checked?(checked, unit_guid) -> :skip
            true -> {:update, Missions.add_one(progress, target), {:checked, unit_guid}}
          end

        {:activate_checklist, target} ->
          checked = get_in(info, [:path, :checked_units, row.id]) || []

          cond do
            not Missions.targets?(target, creature_id) -> :skip
            unit_guid && checked?(checked, unit_guid) -> :skip
            true ->
              {:update, Missions.add_check(progress, target, checklist_bit),
               {:checked, unit_guid}}
          end

        _ ->
          :skip
      end
    end)
  end

  # A unit reference is its key, or `{key, period_ms}` (`Zone.Instance.unit_key/3`): a
  # checked unit counts again once its respawn period has passed since it was checked.
  defp split_ref({key, period}) when is_integer(period), do: {key, period}
  defp split_ref(key), do: {key, :infinity}

  defp checked?(checked, ref) do
    {key, period} = split_ref(ref)
    now = System.system_time(:millisecond)

    Enum.any?(checked, fn {k, at} -> k == key and (period == :infinity or now - at < period) end)
  end

  @doc """
  Has the unit (`Creatures.unit_ref/2`) counted for the player's mission `mission_id` in its present life?
  True for the use that finishes the mission too. A use that counts nothing (before the beacon, on another
  path, after the mission is done) leaves no record and does not change the answer.
  """
  @spec unit_counted?(map(), non_neg_integer(), term()) :: boolean()
  def unit_counted?(info, mission_id, unit_ref),
    do: checked?(get_in(info, [:path, :checked_units, mission_id]) || [], unit_ref)

  @doc """
  Has the unit counted, in its present life, for a Demolition or Rescue mission that only counts its units
  (`Missions.driver/1` `:activate`)? Such a unit is spent for the player: whom they freed is free, what they blew up
  is gone. The client has no other way to show it. A checklist's units it draws done itself, by their bits.
  """
  @spec unit_recorded?(map(), term()) :: boolean()
  def unit_recorded?(info, unit_ref) do
    Enum.any?(get_in(info, [:path, :checked_units]) || %{}, fn {mission_id, checked} ->
      match?({:activate, _}, mission_id |> PathData.mission() |> Missions.driver()) and
        checked?(checked, unit_ref)
    end)
  end

  @doc """
  Does an open activation mission (Demolition, Rescue, ActivateChecklist) of the player's current episode have a use
  for the unit `unit_ref` of `creature_id`? One that only counts its units has none for a unit it has counted
  (`unit_recorded?/2`). The zone keeps such a unit in view for the player even when their quests are done with it.
  """
  @spec uses_unit?(map(), non_neg_integer(), term()) :: boolean()
  def uses_unit?(info, creature_id, unit_ref) do
    info = ensure_loaded(info)

    case info.path.episode do
      id when is_integer(id) and id > 0 ->
        id
        |> PathData.episode_missions(Map.get(info.character, :faction_id))
        |> Enum.any?(fn row ->
          progress = Map.get(info.path.missions, row.id) || Missions.new(row)

          not progress.completed and
            case Missions.driver(row) do
              {:activate, target} ->
                Missions.targets?(target, creature_id) and
                  not unit_counted?(info, row.id, unit_ref)

              {:activate_checklist, target} ->
                Missions.targets?(target, creature_id)

              _ ->
                false
            end
        end)

      _ ->
        false
    end
  end

  # Run `fun` over the current episode's open missions of the active path;
  # apply the updates it returns.
  defp progress_missions(info, fun) do
    info = ensure_loaded(info)

    case info.path.episode do
      id when is_integer(id) and id > 0 ->
        rows = PathData.episode_missions(id, Map.get(info.character, :faction_id))

        Enum.reduce(rows, {info, []}, fn row, {info, out} ->
          progress = Map.get(info.path.missions, row.id) || Missions.new(row)

          # A Soldier mission with a beacon counts nothing until the beacon started it.
          if progress.completed or Missions.awaits_beacon?(row, progress) do
            {info, out}
          else
            case fun.(row, progress) do
              :skip ->
                {info, out}

              {:update, new} ->
                {info, more} = save_progress(info, row, progress, new)
                {info, out ++ more}

              {:update, new, {:checked, guid}} ->
                info =
                  if guid,
                    do:
                      update_in(info.path.checked_units, fn units ->
                        {key, _period} = split_ref(guid)
                        entry = {key, System.system_time(:millisecond)}

                        Map.update(units, row.id, [entry], fn old ->
                          Enum.reject(old, fn {k, _at} -> k == key end) ++ [entry]
                        end)
                      end),
                    else: info

                {info, more} = save_progress(info, row, progress, new)
                {info, out ++ more}
            end
          end
        end)

      _ ->
        {info, []}
    end
  end

  @doc """
  The open (not completed) missions of the current episode for the player's
  faction whose type is in `types` (PathMission rows), with their progress.
  """
  @spec open_missions(map(), [non_neg_integer()]) :: [{map(), Missions.progress()}]
  def open_missions(info, types) do
    info = ensure_loaded(info)

    case info.path.episode do
      id when is_integer(id) and id > 0 ->
        for row <- PathData.episode_missions(id, Map.get(info.character, :faction_id)),
            row.pathMissionTypeEnum in types,
            progress = Map.get(info.path.missions, row.id) || Missions.new(row),
            not progress.completed,
            do: {row, progress}

      _ ->
        []
    end
  end

  @doc """
  Whether the player has completed every mission of a Settler hub that is for their faction: the
  depot window then shows its tiers' second price (WildStar64.exe 0x1406848f0). Like the client's,
  the answer is yes for a hub with no mission for them.
  """
  @spec hub_done?(map(), non_neg_integer()) :: boolean()
  def hub_done?(info, hub_id) do
    info = ensure_loaded(info)
    allowed = [0 | List.wrap(PathData.faction_enum(Map.get(info.character, :faction_id)))]

    hub_id
    |> PathData.hub_missions()
    |> Enum.filter(&(&1.pathMissionFactionEnum in allowed))
    |> Enum.all?(&match?(%{completed: true}, Map.get(info.path.missions, &1.id)))
  end

  @doc """
  A step of a mission driven by its own system (`Missions.advance/3`:
  `{:add, n}`, `{:bit, index}`, `:complete`): only for a mission of the active
  path in the current episode; saved, sent and rewarded like any progress.

  `{:running, true | false}`: a power map's run begins or ends (`BezgelorWorld.Scripts.PathTracking`). That is no
  progress, so nothing of it is saved or sent; `unit_view/1` reads the mission as started meanwhile.
  """
  @spec advance(map(), non_neg_integer(), term()) :: {map(), outbound()}
  def advance(info, mission_id, {:running, true}),
    do: {Map.put(info, :power_map_running, mission_id), []}

  # (Only that mission's: the script ends a run at its next look, and another can have begun by then.)
  def advance(%{power_map_running: mission_id} = info, mission_id, {:running, false}),
    do: {Map.delete(info, :power_map_running), []}

  def advance(info, _mission_id, {:running, false}), do: {info, []}

  def advance(info, mission_id, step) do
    info = ensure_loaded(info)

    with %{} = row <- PathData.mission(mission_id),
         true <- row.pathTypeEnum == info.path.active and row.pathEpisodeId == info.path.episode,
         progress = Map.get(info.path.missions, mission_id) || Missions.new(row),
         false <- progress.completed do
      new = Missions.advance(progress, row, step)

      if new != progress,
        do: :telemetry.execute([:bezgelor, :path, :mission, :progress], %{count: 1}, %{type: row.pathMissionTypeEnum}),
        else: :ok

      save_progress(info, row, progress, new)
    else
      _ -> {info, []}
    end
  end

  @doc """
  A Soldier mission's beacon was used (Assassinate, Demolition, Rescue, SWAT):
  the mission goes from Unlocked to Started (saved, ServerPathMissionUpdate)
  and a SWAT mission's tool spell goes on the path tracker. Using the beacon
  of a mission already started sends its state again (the client may still
  show the beacon's prompt); a completed or unknown mission changes nothing.
  """
  @spec start_mission(map(), non_neg_integer(), non_neg_integer() | nil) :: {map(), outbound()}
  def start_mission(info, mission_id, beacon \\ nil) do
    info = ensure_loaded(info)
    orders = orders(mission_id, beacon)

    case {PathData.mission(mission_id), progress(info, mission_id)} do
      {%{} = row, %{completed: false} = progress} ->
        if Missions.started?(progress) do
          {info, [player(struct(ServerPathMissionUpdate, wire(progress))) | orders]}
        else
          Logger.info("[Path] Character #{character_id(info)} started path mission #{mission_id} at its beacon")

          emit(info, :path_mission_started, %{
            path_mission_id: mission_id,
            path: info.path.active,
            mission_type: row.pathMissionTypeEnum
          })

          :telemetry.execute([:bezgelor, :path, :soldier, :started], %{count: 1}, %{
            mission_id: mission_id,
            type: row.pathMissionTypeEnum
          })

          {info, out} = save_progress(info, row, progress, Missions.advance(progress, row, :start))
          {info, out ++ orders}
        end

      _ ->
        {info, []}
    end
  end

  # The beacon speaks the mission's orders (ServerPathSoldierTriggerOrdersTextOnUnit:
  # what the client shows when a Soldier mission starts at its beacon).
  defp orders(_mission_id, nil), do: []

  defp orders(mission_id, beacon),
    do: [player(%ServerPathSoldierTriggerOrdersTextOnUnit{path_mission_id: mission_id, unit_id: beacon})]

  @doc "Progress of a mission (saved or new), or nil for an unknown mission."
  @spec progress(map(), non_neg_integer()) :: Missions.progress() | nil
  def progress(info, mission_id) do
    info = ensure_loaded(info)

    case PathData.mission(mission_id) do
      nil -> nil
      row -> Map.get(info.path.missions, mission_id) || Missions.new(row)
    end
  end

  @doc """
  Reset a mission to new (admin): saved as not started. The client can't be
  told: it has no message that takes a mission back to unstarted, and a fresh
  path log (ServerPathInitialise) mid-session deletes the client's PathMission
  objects while the path tracker still holds them (handler `0x1404927d0` frees
  the old path; with a SWAT tool button on the tracker the client crashed,
  2026-10-14). So only the mission's tool spell leaves the tracker now; the
  client sees the reset mission at the next map entry (relog, teleport or
  zone change), which sends the path log as every entry does.
  """
  @spec reset_mission(map(), non_neg_integer()) :: {map(), outbound()}
  def reset_mission(info, mission_id) do
    info = ensure_loaded(info)

    case PathData.mission(mission_id) do
      nil ->
        {info, []}

      row ->
        fresh = Missions.new(row)
        info = put_in(info.path.missions[mission_id], fresh)
        info = update_in(info.path.checked_units, &Map.delete(&1, mission_id))
        store(info, &Store.impl().save_mission(&1, fresh))
        Logger.info("[Path] Character #{character_id(info)} path mission #{mission_id} reset (the client sees it at the next map entry)")
        {info, removals, _additions} = sync_shortcuts(info, :changes)
        {info, removals}
    end
  end

  @doc """
  Complete a mission outright (GM command). For a mission of an episode the
  client doesn't hold the client is sent that episode afterwards (it ignores
  updates for missions it doesn't know); one it holds already isn't sent
  again (see the moduledoc).
  """
  @spec complete_mission(map(), non_neg_integer()) :: {map(), outbound()}
  def complete_mission(info, mission_id) do
    info = ensure_loaded(info)

    with %{} = row <- PathData.mission(mission_id),
         progress = Map.get(info.path.missions, mission_id) || Missions.new(row),
         false <- progress.completed do
      {info, out} = save_progress(info, row, progress, Missions.complete(progress, row))
      episode_id = row.pathEpisodeId

      if episode_id == info.path.episode or episode_sent?(info, episode_id) do
        {info, out}
      else
        {mark_episode_sent(info, episode_id), out ++ [player(episode_progress(info, episode_id))]}
      end
    else
      _ -> {info, []}
    end
  end

  # Save a mission's new progress, tell the client, and reward a completion.
  defp save_progress(info, _row, old, old), do: {info, []}

  defp save_progress(info, row, old, new) do
    info = put_in(info.path.missions[row.id], new)
    store(info, &Store.impl().save_mission(&1, new))

    update = player(struct(ServerPathMissionUpdate, wire(new)))
    {info, removals, additions} = sync_shortcuts(info, :changes)
    update = removals ++ [update | additions]

    if new.completed and not old.completed do
      Logger.info("[Path] Character #{character_id(info)} completed path mission #{row.id}")
      # Progress.Feed passes it on (and the Galactic Archive opens Scientist lore entries for particular missions)
      emit(info, :path_mission_completed, %{
        path_mission_id: row.id,
        path: info.path.active,
        mission_type: row.pathMissionTypeEnum
      })
      {info, reward_out} = mission_completed(info, row)
      {info, update ++ reward_out}
    else
      {info, update}
    end
  end

  # ---------------------------------------------------------------------------
  # Mission tool spells (a SWAT mission's gun: ServerQuestSpellShortcut, reason 0)

  @doc """
  The `{spell4_id, mission_id}` tool spells the player's started, unfinished
  missions of the active path put on the path tracker (`Missions.tool_spell/1`).
  The client's PathMission GetSpell looks the mission up among the shortcuts the
  server sent with reason 0 (0x140680ec0 -> 0x1403ba420), and the tracker draws
  the spell button when it finds one.
  """
  @spec mission_shortcuts(map()) :: MapSet.t({non_neg_integer(), non_neg_integer()})
  def mission_shortcuts(info) do
    info = ensure_loaded(info)

    for {id, progress} <- info.path.missions,
        not progress.completed,
        Missions.started?(progress),
        %{} = row <- [PathData.mission(id)],
        row.pathTypeEnum == info.path.active,
        spell = Missions.tool_spell(row),
        is_integer(spell),
        into: MapSet.new(),
        do: {spell, id}
  end

  @doc "May the player cast `spell4_id` as a path mission's tool (ClientCastObjectiveAbility)?"
  @spec mission_ability?(map(), non_neg_integer()) :: boolean()
  def mission_ability?(info, spell4_id),
    do: Enum.any?(mission_shortcuts(info), fn {spell, _} -> spell == spell4_id end)

  # ServerQuestSpellShortcut for the change in the tool spells (`:changes`), or
  # every wanted one again (`:all`, world entry and path change): `{info,
  # removals, additions}`. Removals go out before the mission update that caused
  # them (the client still knows the mission), additions after it.
  defp sync_shortcuts(info, mode) do
    shown = Map.get(info.path, :shortcuts) || MapSet.new()
    wanted = mission_shortcuts(info)
    removed = MapSet.difference(shown, wanted)
    added = if mode == :all, do: wanted, else: MapSet.difference(wanted, shown)

    for {spell, mission} <- MapSet.difference(wanted, shown) do
      Logger.info("[Path] Character #{character_id(info)} path mission #{mission} tool spell #{spell} on the tracker")
      emit(info, :path_tool_spell, %{path_mission_id: mission, spell4_id: spell})
    end

    {put_in(info, [:path, :shortcuts], wanted), Enum.map(Enum.sort(removed), &shortcut(&1, false)),
     Enum.map(Enum.sort(added), &shortcut(&1, true))}
  end

  # Take every tool spell off the tracker (before a ServerPathInitialise, which
  # deletes the client's PathMission objects that a tracker button still holds).
  defp clear_shortcuts(info) do
    shown = Map.get(info.path, :shortcuts) || MapSet.new()
    {put_in(info, [:path, :shortcuts], MapSet.new()), Enum.map(Enum.sort(shown), &shortcut(&1, false))}
  end

  defp shortcut({spell, mission}, add) do
    player(%ServerQuestSpellShortcut{
      spell4_id: spell,
      reason: ServerQuestSpellShortcut.reason_path(),
      source_id: mission,
      add: add
    })
  end

  defp mission_completed(info, row) do
    path = info.path.active
    level = level(info, path)
    {info, xp_out} = add_xp(info, Missions.reward_xp(path, level))
    {info, episode_out} = maybe_episode_complete(info, row.pathEpisodeId)
    {info, xp_out ++ episode_out}
  end

  defp maybe_episode_complete(info, episode_id) do
    rows = PathData.episode_missions(episode_id, Map.get(info.character, :faction_id))

    done? =
      rows != [] and
        Enum.all?(rows, fn row -> match?(%{completed: true}, Map.get(info.path.missions, row.id)) end)

    if done? do
      Logger.info("[Path] Character #{character_id(info)} completed path episode #{episode_id}")

      out =
        for reward <- PathData.episode_rewards(episode_id),
            reward.item2Id > 0,
            packet <- give_item(info, reward.item2Id, max(reward.count, 1)),
            do: player(packet)

      {info, out}
    else
      {info, []}
    end
  end

  # ---------------------------------------------------------------------------
  # XP and levels

  @doc """
  Add path XP to the active path (NexusForever `PathManager.AddXp`): nothing at
  the level cap; each level gained grants its rewards; ServerPathUpdateXP with
  the new total (the client works out the level itself).
  """
  @spec add_xp(map(), non_neg_integer()) :: {map(), outbound()}
  def add_xp(info, amount) when amount <= 0, do: {ensure_loaded(info), []}

  def add_xp(info, amount) do
    info = ensure_loaded(info)
    path = info.path.active
    entry = info.path.entries[path]
    old_level = PathData.level_for_xp(path, entry.total_xp)

    if old_level >= PathData.max_level() do
      {info, []}
    else
      total = entry.total_xp + amount
      new_level = PathData.level_for_xp(path, total)
      entry = %{entry | total_xp: total}
      info = put_in(info.path.entries[path], entry)

      {info, reward_out} =
        if new_level > old_level,
          do: level_rewards(info, path, (old_level + 1)..new_level//1),
          else: {info, []}

      store(info, &Store.impl().save_entry(&1, info.path.entries[path]))
      {info, [player(%ServerPathUpdateXp{total_xp: total}) | reward_out]}
    end
  end

  defp level_rewards(info, path, levels) do
    Logger.info("[Path] Character #{character_id(info)} reached path level #{Enum.max(levels)}")

    {info, out, spells} =
      Enum.reduce(levels, {info, [], []}, fn level, {info, out, spells} ->
        rewards = for r <- PathData.level_rewards(path, level), reward_met?(info, r.prerequisiteId), do: r

        items =
          for r <- rewards, r.item2Id > 0, packet <- give_item(info, r.item2Id, 1), do: player(packet)

        new_spells = for r <- rewards, r.spell4Id > 0, do: r.spell4Id

        # NexusForever PathManager.GrantReward: PathReward.characterTitleId -> TitleManager.AddTitle
        for r <- rewards, r.characterTitleId > 0, do: publish(info, {:title_grant, r.characterTitleId})

        {info, out ++ items, spells ++ new_spells}
      end)

    info = put_in(info.path.entries[path].level_rewarded, Enum.max(levels))
    emit(info, :path_level_up, %{path: path, level: Enum.max(levels)})
    {info, ability_out} = add_abilities(info, spells)
    {info, out ++ ability_out}
  end

  # NexusForever GrantLevelUpReward: a row with a prerequisite is granted when the player meets it.
  # The level rows' prerequisites are the player's faction (BaseFaction 250).
  defp reward_met?(_info, id) when id in [0, nil], do: true

  defp reward_met?(info, id) do
    character = info.character

    BezgelorWorld.Spell.Prerequisite.met?(id, %{
      type: :player,
      faction: Map.get(character, :faction_id),
      level: Map.get(character, :level),
      class: Map.get(character, :class),
      race: Map.get(character, :race)
    })
  end

  # Path ability spells into the spell book now (NexusForever SpellManager.AddSpell).
  defp add_abilities(info, spell4_ids) do
    known = get_in(info, [:spells, :abilities]) || []

    new = spell_bases(spell4_ids)

    if new == [] or not is_integer(character_id(info)) do
      {info, []}
    else
      {slots, added, packets} = AbilityPackets.grant_abilities(info.character, known, new)
      info = if Map.has_key?(info, :spells), do: put_in(info.spells.abilities, slots), else: info
      {info, if(added == [], do: [], else: [{:ability_slots, slots, packets}])}
    end
  end

  defp spell_bases(spell4_ids) do
    spell4_ids
    |> Enum.map(&AbilityPackets.spell4_base/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  # Match map entry's active-Path grants without shifting any live cast indexes.
  defp sync_path_abilities(
         %{character: %{id: id} = character, spells: %{abilities: known} = spells} = info,
         old_path
       )
       when is_integer(id) do
    new_path = info.path.active
    wanted = spell_bases(PathData.ability_spells(new_path, level(info, new_path)))
    lost = spell_bases(PathData.ability_spells(old_path, level(info, old_path))) -- wanted
    gone = path_only(lost, character, Map.get(spells, :amp_ids, []))
    positions = for {base, index} <- Enum.with_index(known), base in gone, do: {index, base}
    kept = AbilityPackets.drop_abilities(known, gone)
    {slots, added, grants} = AbilityPackets.grant_abilities(character, kept, wanted)
    {info, bar_packets} = prune_path_bars(info, lost)

    packets =
      AbilityPackets.removal_packets(character, positions) ++
        grants ++
        path_book_packet(info, slots, positions != [] or added != []) ++ bar_packets

    info = put_in(info.spells.abilities, slots)
    {info, if(packets == [], do: [], else: [{:ability_slots, slots, packets}])}
  end

  defp sync_path_abilities(info, _old_path), do: {info, []}

  defp path_only([], _character, _amps), do: []

  defp path_only(lost, character, amps),
    do: lost -- AbilityPackets.class_abilities(character, amps)

  defp path_book_packet(%{character: character, spec: spec}, slots, true),
    do: [
      AbilityPackets.encode(
        AbilityPackets.book_packet(character, AbilityPackets.present(slots), spec)
      )
    ]

  defp path_book_packet(_info, _slots, _changed?), do: []

  defp prune_path_bars(%{spec: spec, character: character} = info, [_ | _] = lost) do
    changed = cleared_sets(spec.sets, character, lost)

    if map_size(changed) == 0 do
      {info, []}
    else
      if Map.get(info.spells, :spec_available?, true), do: persist_cleared_sets(character, lost)
      new = %{spec | sets: Map.merge(spec.sets, changed)}
      level = character.level || 1

      bars =
        for index <- Enum.sort(Map.keys(changed)),
            do: AbilityPackets.action_set_packet(new, index, level)

      points = AbilityPackets.ability_points_packet(new, level)

      points =
        if points != AbilityPackets.ability_points_packet(spec, level), do: [points], else: []

      info =
        info |> Map.put(:spec, new) |> put_in([:spells, :action_set], Loadout.action_set(new))

      {info, Enum.map(bars ++ points, &AbilityPackets.encode/1)}
    end
  end

  defp prune_path_bars(info, _lost), do: {info, []}

  defp cleared_sets(sets, character, lost) do
    for {index, set} <- sets,
        placed = Map.values(set.slots),
        affected = Enum.filter(lost, &(&1 in placed or Map.has_key?(set.tiers, &1))),
        removed = path_only(affected, character, set.amps),
        removed != [],
        into: %{} do
      {index,
       %{
         set
         | slots: Map.reject(set.slots, fn {_slot, base} -> base in removed end),
           tiers: Map.drop(set.tiers, removed)
       }}
    end
  end

  # Amend saved rows only. The live build includes synthesized defaults for unsaved sets.
  defp persist_cleared_sets(character, lost) do
    with {:ok, saved} <- Persistence.fetch_saved(character),
         changed when map_size(changed) > 0 <- cleared_sets(saved.sets, character, lost) do
      Persistence.save_partial(character.id, %{saved | sets: changed})
    end
  end

  # ---------------------------------------------------------------------------
  # Path change and unlock

  @doc """
  ClientPathChangeRequest (NexusForever `ClientPathChangeRequestHandler`): while the
  change cooldown runs (GameFormula 2366: seconds, token cost) only a request with
  `use_tokens` changes the path, for service tokens; once it is over the change is free
  whatever the request says. `force: true` (GM command)
  skips the checks (to the path already active it does nothing), and sends no ServerPathChangeResult: no
  request is being answered, and the client's PlayerPath addon reads that result into
  the Mission Log window it opened to ask (`OnPathChangeResult`), which is not there
  otherwise (an Addon Error).
  """
  @spec change_path(map(), 0..3, boolean(), keyword()) :: {map(), outbound()}
  def change_path(info, path, use_tokens, opts \\ []) do
    info = ensure_loaded(info)
    now = Keyword.get(opts, :now, DateTime.utc_now())
    force = Keyword.get(opts, :force, false)
    {cooldown, cost} = change_cooldown()

    on_cooldown =
      case info.path.activated_at do
        nil -> false
        at -> DateTime.diff(now, at, :second) < cooldown
      end

    result =
      cond do
        path not in 0..3 -> @path_change_not_unlocked
        # (a GM change to the path the character has: nothing to change and nobody asked)
        force and path == info.path.active -> :unchanged
        path == info.path.active -> @path_change_requested
        force -> @ok
        on_cooldown and not use_tokens -> @path_change_on_cooldown
        not info.path.entries[path].unlocked -> @path_change_not_unlocked
        on_cooldown -> :for_tokens
        true -> @ok
      end

    # The path left behind is saved with the change: until it has a row of its own, only being
    # the active path makes it unlocked (`BezgelorDb.Paths.entries/2`).
    left = info.path.entries[info.path.active]

    save = fn id ->
      with :ok <- Store.impl().save_entry(id, left), do: Store.impl().set_active_path(id, path, now)
    end

    case result do
      @ok ->
        store(info, save)
        {info, failed} = fail_power_map(info)
        {info, out} = activate_path(info, path, now, not force)
        {info, failed ++ out}

      :unchanged ->
        {info, []}

      :for_tokens ->
        case buy(info, cost, "path_change", save) do
          {:ok, charged} ->
            {info, failed} = fail_power_map(info)
            {info, out} = activate_path(info, path, now, true)
            {info, charged ++ failed ++ out}

          {:error, _reason} ->
            {info, [player(%ServerPathChangeResult{result: @path_change_insufficient_funds})]}
        end

      refused ->
        {info, [player(%ServerPathChangeResult{result: refused})]}
    end
  end

  # NexusForever PathManager.ActivatePath: result, unit path type to everyone,
  # the path log; then the new path's episodes the client doesn't hold yet (the
  # path log keeps those it has) and its abilities. `reply?`: answer a
  # ClientPathChangeRequest. The caller has saved the change.
  defp activate_path(info, path, now, reply?) do
    old_path = info.path.active
    Logger.info("[Path] Character #{character_id(info)} changed path to #{path}")
    emit(info, :path_changed, %{path: path, from: old_path})
    entries = Map.update!(info.path.entries, path, &%{&1 | unlocked: true})
    character = info.character |> Map.put(:active_path, path) |> Map.put(:path_activated_at, now)

    info =
      %{info | character: character}
      |> put_in([:path], %{info.path | active: path, entries: entries, activated_at: now, episode: nil})

    log = PathPackets.initialise(path, entries, now, now)
    {info, cleared} = clear_shortcuts(info)
    {info, episode_out} = episodes(info, info.path.zone_id)

    {info, ability_out} = sync_path_abilities(info, old_path)

    reply = if reply?, do: [player(%ServerPathChangeResult{result: @ok})], else: []

    {info,
     cleared ++
     reply ++
     [
       all(%ServerSetUnitPathType{unit_id: Map.get(info, :guid, 0), path: path}),
       player(log)
     ] ++ episode_out ++ ability_out}
  end

  @doc """
  ClientPathUnlockRequest (NexusForever `ClientPathUnlockHandler`): costs
  service tokens (GameFormula 2365). `force: true` (GM command) unlocks for free.
  """
  @spec unlock_path(map(), 0..3, keyword()) :: {map(), outbound()}
  def unlock_path(info, path, opts \\ []) do
    info = ensure_loaded(info)

    cond do
      path not in 0..3 ->
        {info, [unlock_result(info, @path_insufficient_funds)]}

      info.path.entries[path].unlocked ->
        {info, [unlock_result(info, @path_already_unlocked)]}

      true ->
        entry = %{info.path.entries[path] | unlocked: true}
        save = &Store.impl().save_entry(&1, entry)

        paid =
          if Keyword.get(opts, :force, false),
            do: {store(info, save), []},
            else: buy(info, unlock_cost(), "path_unlock", save)

        case paid do
          {:ok, charged} ->
            Logger.info("[Path] Character #{character_id(info)} unlocked path #{path}")
            {info, out} = unlocked(put_in(info.path.entries[path], entry))
            {info, charged ++ out}

          {:error, _reason} ->
            {info, [unlock_result(info, @path_insufficient_funds)]}
        end
    end
  end

  # The path log with the new path, and the episodes it gives.
  defp unlocked(info) do
    log = PathPackets.initialise(info.path.active, info.path.entries, info.path.activated_at)
    {info, cleared} = clear_shortcuts(info)
    {info, episode_out} = episodes(info, info.path.zone_id)
    {info, cleared ++ [unlock_result(info, @ok), player(log)] ++ episode_out}
  end

  defp unlock_result(info, result),
    do: player(%ServerPathUnlockResult{result: result, unlocked_path_mask: unlocked_mask(info)})

  # Takes `cost` service tokens from the player's account and saves what they pay for (`save`, a
  # `BezgelorWorld.Path.Store` write given the character id) in one transaction: `{:ok, packets}`
  # with the new balance, or `{:error, reason}` with nothing taken and nothing saved. A free
  # store takes no tokens (`BezgelorWorld.Storefront.Mode`), as for costume dyes and the stylist.
  # This runs in the zone's process, so a database that fails must not take the zone down.
  defp buy(info, cost, reason, save) do
    character_id = character_id(info)
    account_id = Map.get(info.character, :account_id)

    result =
      cond do
        character_id == nil or not is_integer(account_id) ->
          {:error, :no_account}

        Mode.free?() ->
          with :ok <- save.(character_id), do: {:ok, []}

        # Path writes still in the queue go first: the payment does not wait for them while it holds the balance.
        BezgelorDb.WriteBehind.flush(character_id, [:paths]) != :ok ->
          {:error, :path_writes_waiting}

        true ->
          opts = [actor: "character #{character_id}", write: fn -> save.(character_id) end]

          with {:ok, _balance, packets} <-
                 Currencies.spend(account_id, Currencies.service_token(), cost, reason, opts),
               do: {:ok, Enum.map(packets, &player/1)}
      end

    with {:error, why} <- result do
      Logger.info("[Path] Character #{character_id} #{reason} for #{cost} service tokens refused: #{inspect(why)}")
      result
    end
  rescue
    error ->
      Logger.error("[Path] Character #{character_id(info)} #{reason} failed: #{Exception.message(error)}")
      {:error, :failed}
  catch
    :exit, why ->
      Logger.error("[Path] Character #{character_id(info)} #{reason} failed: #{inspect(why, limit: 3)}")
      {:error, :failed}
  end

  # ---------------------------------------------------------------------------

  @doc """
  What the path prerequisites (types 53, 54, 61, 67, 91, 155) read about a player, as
  the client holds it: `:path_level`, the active path's level, and `:path_missions`,
  mission id => `%{row, progress}` for the current episode's missions (the only
  ones the client knows: ServerPathEpisodeProgress of the current episode, its
  missions for the player's faction, saved progress or new; a power map whose run
  goes on reads as started); `:path_episode`, the
  current episode id; `:path_completed`, the ids of every mission the player has
  completed; `:path_faction`, the player's faction (which missions an episode has
  for them).
  """
  @spec unit_view(map()) :: map()
  def unit_view(%{path: %{active: active, episode: episode} = path} = info) when is_integer(active) do
    level =
      case path.entries do
        %{^active => %{total_xp: xp}} -> PathData.level_for_xp(active, xp)
        _ -> 1
      end

    missions =
      case episode do
        id when is_integer(id) and id > 0 ->
          for row <- PathData.episode_missions(id, Map.get(info.character, :faction_id)),
              into: %{},
              do:
                {row.id,
                 %{
                   row: row,
                   progress: running(Map.get(path.missions, row.id) || Missions.new(row), row, info)
                 }}

        _ ->
          %{}
      end

    completed =
      for {id, progress} <- path.missions, Map.get(progress, :completed) == true, into: MapSet.new(), do: id

    %{
      path_level: level,
      path_missions: missions,
      path_episode: episode,
      path_completed: completed,
      path_faction: Map.get(info.character, :faction_id)
    }
  end

  def unit_view(_info), do: %{}

  # A power map reads as started while its run goes on, as the client's own object answers, and only then: what an
  # earlier version saved of a press of Start does not count.
  defp running(progress, %{pathMissionTypeEnum: @power_map, id: id}, info) do
    if info[:power_map_running] == id,
      do: Missions.advance(progress, nil, :start),
      else: %{progress | state_flags: progress.state_flags &&& bnot(1)}
  end

  defp running(progress, _row, _info), do: progress

  @doc "The active path's level."
  @spec level(map(), 0..3) :: pos_integer()
  def level(info, path), do: PathData.level_for_xp(path, info.path.entries[path].total_xp)

  @doc """
  Run a path request for the player (`BezgelorWorld.Zone.Instance.path/3`):
  `{:change, path, use_tokens}`, `{:unlock, path}`, `{:zone, world_zone_id}`,
  and the GM commands `{:add_xp, n}`, `{:complete_mission, id}`,
  `{:force_change, path}`, `{:force_unlock, path}`, `:describe`.
  """
  @spec request(map(), tuple() | atom()) :: {map(), outbound()}
  def request(info, {:change, path, use_tokens}), do: change_path(info, path, use_tokens)
  def request(info, {:unlock, path}), do: unlock_path(info, path)
  def request(info, {:zone, zone_id}), do: zone_changed(info, zone_id)
  def request(info, {:add_xp, amount}), do: add_xp(info, amount)
  def request(info, {:complete_mission, id}), do: complete_mission(info, id)
  def request(info, {:force_change, path}), do: change_path(info, path, false, force: true)
  def request(info, {:force_unlock, path}), do: unlock_path(info, path, force: true)
  def request(info, {:advance, mission_id, step}), do: advance(info, mission_id, step)
  def request(info, {:reset_mission, mission_id}), do: reset_mission(info, mission_id)

  def request(info, :describe) do
    info = ensure_loaded(info)
    lines = [describe(info) | mission_lines(info)]

    {info,
     Enum.map(lines, fn line ->
       player(BezgelorProtocol.Packets.World.Chat.ServerChat.system(line))
     end)}
  end

  def request(info, other) do
    Logger.warning("[Path] Unknown path request #{inspect(other)}")
    {info, []}
  end

  @doc "A short description of the path state (GM command)."
  @spec describe(map()) :: String.t()
  def describe(info) do
    info = ensure_loaded(info)
    path = info.path.active
    entry = info.path.entries[path]

    "Path #{path_name(path)} level #{level(info, path)} (#{entry.total_xp} XP), " <>
      "episode #{info.path.episode || 0}"
  end

  # The current episode's missions: id, type, progress (GM command).
  defp mission_lines(info) do
    case info.path.episode do
      id when is_integer(id) and id > 0 ->
        for row <- PathData.episode_missions(id, Map.get(info.character, :faction_id)) do
          progress = Map.get(info.path.missions, row.id) || Missions.new(row)

          done =
            case Missions.style(row) do
              :bits -> "#{Missions.popcount(progress.objective_flags)}/#{Missions.needed_for(row)}"
              :count -> "#{progress.objective_flags}/#{Missions.needed_for(row)}"
              :flag -> "open"
            end

          state = if progress.completed, do: "complete", else: done
          "  mission #{row.id} type #{row.pathMissionTypeEnum}: #{state} " <>
            "(/c teleport location #{row.worldLocation2Id00})"
        end

      _ ->
        ["  (no episode for this zone)"]
    end
  end

  defp path_name(0), do: "Soldier"
  defp path_name(1), do: "Settler"
  defp path_name(2), do: "Scientist"
  defp path_name(3), do: "Explorer"

  defp unlocked_mask(info) do
    Enum.reduce(info.path.entries, 0, fn {path, entry}, mask ->
      if entry.unlocked, do: bor(mask, bsl(1, path)), else: mask
    end)
  end

  defp unlock_cost do
    case DataStore.get_game_formula(@formula_unlock) do
      {:ok, %{dataint0: cost}} -> cost
      _ -> 60
    end
  end

  defp change_cooldown do
    case DataStore.get_game_formula(@formula_change) do
      {:ok, %{dataint0: seconds, dataint01: cost}} -> {seconds, cost}
      _ -> {1800, 10}
    end
  end

  @doc """
  Give items (`[{item_id, count}]`, settler resources) to the player:
  `{info, outbound}`. A material goes to the supply satchel first, as a
  harvested or looted material does (`Zone.Loot` `to_satchel/4`); the rest,
  or an item that is no material, to the bags.
  """
  @spec give_items(map(), [{non_neg_integer(), pos_integer()}]) :: {map(), outbound()}
  def give_items(info, items) do
    out = for {item, count} <- items, packet <- give_satchel_item(info, item, count), do: player(packet)
    {info, out}
  end

  @doc """
  Take items (`[{item_id, count}]`, a settler build's costs) from the player's supply satchel and
  bags together (`BezgelorWorld.Crafting.Payment`), all or nothing: `{:ok, info, packets}` or
  `{:error, :not_enough_resources}`. Looted and gathered Settler resources go to the satchel
  while it has room, and the client counts both before it offers the build (GitHub #993).
  """
  @spec take_items(map(), [{non_neg_integer(), pos_integer()}]) :: {:ok, map(), [struct()]} | {:error, atom()}
  def take_items(info, []), do: {:ok, info, []}

  def take_items(info, costs) do
    case character_id(info) do
      nil -> {:error, :no_character}
      id -> pay(info, id, costs)
    end
  rescue
    error ->
      Logger.warning("[Path] Taking items failed: #{Exception.message(error)}")
      {:error, :inventory}
  end

  defp pay(info, id, costs) do
    paid =
      BezgelorDb.WriteBehind.transaction(id, fn ->
        BezgelorDb.Tradeskills.lock_character!(id)

        case Payment.take(id, costs, :path_reward) do
          {:ok, packets, deltas} -> {packets, deltas}
          {:error, reason} -> BezgelorDb.Repo.rollback(reason)
        end
      end)

    case paid do
      {:ok, {packets, deltas}} ->
        EconomyEvents.items(id, deltas, :path_reward)
        {:ok, info, packets}

      {:error, {:missing, _item, _short}} ->
        {:error, :not_enough_resources}

      {:error, reason} when is_atom(reason) ->
        {:error, reason}

      {:error, reason} ->
        Logger.warning("[Path] Taking items failed: #{inspect(reason)}")
        {:error, :inventory}
    end
  end

  # Put what fits of a material in the supply satchel, the rest (or a non-material item) to the bags.
  defp give_satchel_item(info, item_id, count) do
    case character_id(info) do
      nil ->
        []

      id ->
        # (under the lock of a vendor's exchange, as `Loot.to_satchel/4`)
        stored =
          if SupplySatchel.material_id(item_id) do
            BezgelorWorld.Inventory.with_write_lock(id, fn ->
              satchel = SupplySatchel.load(id)
              {satchel2, added, rest} = SupplySatchel.add(satchel, item_id, count)
              {added, rest, SupplySatchel.save(id, satchel, satchel2, write_behind: true)}
            end)
          else
            {0, count, []}
          end

        case stored do
          {0, _, _} ->
            give_item(info, item_id, count)

          {added, rest, packets} ->
            EconomyEvents.items(id, [{item_id, added}], :path_reward)
            if rest > 0, do: packets ++ give_item(info, item_id, rest), else: packets
        end
    end
  rescue
    error ->
      Logger.warning("[Path] Satchel for reward item #{item_id} failed: #{Exception.message(error)}")
      give_item(info, item_id, count)
  end

  defp give_item(info, item_id, count) do
    case character_id(info) do
      nil ->
        []

      id ->
        model = Inventory.load(id)

        with {:ok, model} <- Inventory.create(model, item_id, count, :path_reward),
             {:ok, packets} <- Inventory.commit(model) do
          packets
        else
          {:error, :item_inventory_full} -> [%ServerItemError{error_code: :item_inventory_full}]
          {:error, reason} ->
            Logger.warning("[Path] Reward item #{item_id} failed: #{inspect(reason)}")
            []
        end
    end
  rescue
    error ->
      Logger.warning("[Path] Reward item #{item_id} failed: #{Exception.message(error)}")
      []
  end

  defp ensure_loaded(%{path: %{active: _}} = info), do: info
  defp ensure_loaded(info), do: Map.put(info, :path, load(info.character))

  defp active_path(character) do
    case Map.get(character, :active_path) do
      path when path in 0..3 -> path
      _ -> 0
    end
  end

  defp store(info, fun) do
    if id = character_id(info), do: fun.(id)
    :ok
  end

  # A progression event for BezgelorWorld.Progress (achievements, titles, reputation).
  defp publish(info, event), do: BezgelorWorld.Progress.publish(character_id(info), event)

  # A stream event (Bezgelor.Events); Progress.Feed passes path events on to achievements.
  defp emit(info, name, attrs) do
    if id = character_id(info), do: Bezgelor.Events.emit(name, Map.put(attrs, :character_id, id))
    :ok
  end

  defp character_id(info) do
    case Map.get(info.character, :id) do
      id when is_integer(id) -> id
      _ -> nil
    end
  end

  # Mission progress as the path packets take it.
  defp wire(progress) do
    %{
      path_mission_id: progress.mission_id,
      completed: progress.completed,
      objective_completion_flags: progress.objective_flags,
      state_flags: progress.state_flags
    }
  end

  defp player(%module{} = packet), do: {:player, module.opcode(), encode(packet)}
  defp all(%module{} = packet), do: {:all, module.opcode(), encode(packet)}

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
