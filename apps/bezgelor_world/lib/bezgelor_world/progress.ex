defmodule BezgelorWorld.Progress do
  @moduledoc """
  The progression event feed: achievements, titles and reputation.

  Anything that happens to a character which might count towards something -
  a kill, a quest, a level, a zone entered, credits earned, a taxi taken, a
  group joined, a path mission - is **published** here with `publish/2`. That
  is a message to the character's `BezgelorWorld.Progress.Tracker` (found in a
  Registry), never a call: the zone tick, a quest turn-in or a loot roll does
  not wait, and with no tracker (the player left, or a test) the event is
  dropped. The tracker evaluates it (`BezgelorWorld.Progress.Engine`),
  persists what changed, tells the client and, for a new active title, the
  zone.

  ## Events

      {:kill, creature_id, creature_faction}
      {:kill, creature_id, creature_faction, {world_id, world_zone_id}}  the kill and its place, whose reputation it pays (Progress.KillZones)
      {:quest_complete, quest_id}
      {:level, level}
      {:zone_entered, [world_zone_id | parents], world_id}
      {:path_mission_completed, path, mission_type}  PathMission.pathMissionTypeEnum
      {:path_level, path, level}
      {:path_changed, path}
      {:currency, currency_type, amount}      earned (loot, quests), never spent
      {:loot, item_id, count, quality}        an item looted (picked up, won, assigned, mailed)
      {:item_acquired, item_id}               an item entered the inventory, from any source
      {:item_consumed, item_id}               an item was used up (BezgelorWorld.ItemUse; "You consumed ...")
      {:achievement_completed, id}            an achievement completed (counts for those that list it)
      {:achievement_sync}                     count every completed achievement once (at tracker start)
      {:taxi_node, taxi_node_id}
      {:group_joined}
      {:emote, creature_id, emote_id}         an emote aimed at a creature
      {:title_grant, title_id}                quest, path, spell or achievement reward
      {:achievement_advance, id, amount}      a spell's AchievementAdvance effect hit the player
      {:reputation_gain, faction_id, amount, source}
      {:public_event, event_id, reward_tier}  a public event completed (tier 0-3)
      {:challenge, challenge_id, tiers, first_gold?}  a challenge completed
      {:craft, item_id, count}                crafts of a schematic that makes item_id (BezgelorWorld.Crafting)
      {:tradeskill_tier, tier_id}             a TradeskillTier reached (learning is tier 1)
      {:tradeskill_tiers, tiers}              the character's tiers (`%{tradeskill_id => tier}`); every tier reached counts

  `achievement criteria` that no event feeds yet are listed in
  `BezgelorData.AchievementTypes` and the research doc.

  ## Players and the feed

  `start_tracker/2` is called at world entry, `stop/1` when the player leaves
  the world. `attach_zone/3` tells the tracker where the player is, so a title
  change reaches the right zone. Admin and GM changes use `command/2`, which
  works for online characters (through the tracker, with packets) and offline
  ones (straight on the stored data).
  """

  alias BezgelorWorld.Progress.{Effects, Engine, Store, Tracker}

  require Logger

  @registry BezgelorWorld.Progress.Registry
  @supervisor BezgelorWorld.Progress.Supervisor

  @doc "Publish an event for a character. Never blocks."
  @spec publish(integer() | nil, tuple()) :: :ok
  def publish(character_id, event) when is_integer(character_id) do
    case whereis(character_id) do
      nil ->
        :telemetry.execute([:bezgelor, :progress, :dropped], %{count: 1}, %{kind: elem(event, 0)})

      pid ->
        send(pid, {:progress, event})
    end

    :ok
  end

  def publish(_character_id, _event), do: :ok

  @doc "The tracker of an online character, or nil."
  @spec whereis(integer()) :: pid() | nil
  def whereis(character_id) do
    case Registry.lookup(@registry, character_id) do
      [{pid, _}] -> pid
      [] -> nil
    end
  end

  @doc """
  Start (or find) the tracker for `character` whose client is `connection`.

  A tracker that is already running follows `connection` from now on: a
  teleport re-enters on the same connection, but a player back in the game
  while the server has not yet seen the closed game's connection drop enters
  on a new one, and the login packets and everything after them must reach
  the new client.
  """
  @spec start_tracker(pid(), map()) :: {:ok, pid()} | {:error, term()}
  def start_tracker(connection, character) do
    args = %{
      connection: connection,
      character: Map.take(character, [:id, :name, :level, :race, :class, :faction_id, :active_path, :world_id, :world_zone_id])
    }

    case DynamicSupervisor.start_child(@supervisor, {Tracker, args}) do
      {:ok, pid} ->
        initial_tiers(character.id)
        {:ok, pid}

      {:error, {:already_started, pid}} ->
        case follow(pid, connection) do
          :ok -> {:ok, pid}
          # It stopped meanwhile (the old connection's logout): start a fresh one.
          :stopped -> start_tracker(connection, character)
        end

      {:error, reason} = error ->
        Logger.error("[Progress] Could not start tracker for character #{character.id}: #{inspect(reason)}")
        error
    end
  end

  # The tradeskill tiers Prerequisite type 19 reads (BezgelorWorld.Tradeskills.refresh_tiers/1), from
  # the character's saved tradeskills: without them a quest that needs a tradeskill tier ("Beginner
  # Tailor Materials", 10296) is refused until something else sends them.
  defp initial_tiers(character_id) do
    BezgelorWorld.Tradeskills.refresh_tiers(character_id)
  rescue
    error ->
      Logger.warning("[Progress] No tradeskill tiers for character #{character_id}: #{Exception.message(error)}")
      :ok
  end

  defp follow(pid, connection) do
    GenServer.call(pid, {:connection, connection})
  catch
    :exit, _ -> :stopped
  end

  @doc "Stop a character's tracker (the player left the world)."
  @spec stop(integer()) :: :ok
  def stop(character_id) do
    case whereis(character_id) do
      nil -> :ok
      pid -> GenServer.stop(pid, :normal)
    end
  catch
    :exit, _ -> :ok
  end

  @doc """
  Stop a character's tracker if it still serves `connection` (that connection
  left the world). A tracker a newer connection has taken over (`start_tracker/2`)
  keeps running.
  """
  @spec stop(integer(), pid()) :: :ok
  def stop(character_id, connection) do
    with pid when is_pid(pid) <- whereis(character_id) do
      # Like GenServer.stop/2, return once it has ended, so a relog on the same connection
      # starts a fresh tracker.
      ref = Process.monitor(pid)

      case stop_for(pid, connection) do
        :stopping ->
          receive do
            {:DOWN, ^ref, :process, ^pid, _} -> :ok
          after
            5_000 -> :ok
          end

        _kept_or_gone ->
          Process.demonitor(ref, [:flush])
      end
    end

    :ok
  end

  defp stop_for(pid, connection) do
    GenServer.call(pid, {:stop_for, connection})
  catch
    :exit, _ -> :gone
  end

  @doc "Tell the tracker which zone instance and entity the player is in."
  @spec attach_zone(integer(), {non_neg_integer(), non_neg_integer()}, non_neg_integer()) :: :ok
  def attach_zone(character_id, zone, guid) do
    if pid = whereis(character_id), do: GenServer.cast(pid, {:attach_zone, zone, guid})
    :ok
  end

  @doc "The player entered a world: send the client its achievement list (once per connection, #2211) and its lore."
  @spec send_initial(integer()) :: :ok
  def send_initial(character_id) do
    if pid = whereis(character_id), do: GenServer.cast(pid, :send_initial)
    :ok
  end

  # ---------------------------------------------------------------------------
  # Commands (GM chat, portal) and inspection
  # ---------------------------------------------------------------------------

  @doc """
  Run an `Engine.command/3` command on a character, online or not. Returns
  `:ok` or `{:error, reason}`. Online, the player's client is told; offline,
  the stored data is changed.
  """
  @spec command(integer(), tuple()) :: :ok | {:error, term()}
  def command(character_id, command) do
    case whereis(character_id) do
      nil -> offline_command(character_id, command)
      pid -> GenServer.call(pid, {:command, command}, 5_000)
    end
  catch
    :exit, reason -> {:error, {:unavailable, reason}}
  end

  @doc "A character's progression state (`Engine.t()`), online or from the store."
  @spec state(integer()) :: {:ok, Engine.t()} | {:error, :no_character}
  def state(character_id) do
    case whereis(character_id) do
      nil -> load_offline(character_id)
      pid -> {:ok, GenServer.call(pid, :state, 5_000)}
    end
  catch
    :exit, _ -> load_offline(character_id)
  end

  defp offline_command(character_id, command) do
    with {:ok, engine} <- load_offline(character_id) do
      {_engine, result, effects} = Engine.command(engine, command, DateTime.utc_now() |> DateTime.truncate(:second))

      Effects.run(effects, %{
        character_id: character_id,
        name: engine.name,
        connection: nil,
        zone: nil,
        guid: nil
      })

      result
    else
      {:error, :no_character} -> {:error, :no_character}
    end
  end

  defp load_offline(character_id) do
    case BezgelorDb.Characters.get_character(character_id) do
      nil ->
        {:error, :no_character}

      character ->
        {:ok,
         Engine.new(
           character.id,
           character.name,
           Map.take(character, [:level, :race, :class, :faction_id, :active_path, :world_id, :world_zone_id]),
           Store.impl().load(character.id)
         )}
    end
  end
end
