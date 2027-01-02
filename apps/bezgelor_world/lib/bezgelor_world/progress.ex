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
      {:account_currency, type, collected}    all the account ever collected of an account currency (`Progress.AccountCurrency`)
      {:loot, item_id, count, quality}        an item looted (picked up, won, assigned, mailed)
      {:item_acquired, item_id}               an item entered the inventory, from any source
      {:item_consumed, item_id}               an item was used up (BezgelorWorld.ItemUse; "You consumed ...")
      {:spell_cast, spell4_id}                a spell cast that an achievement counts ("Water Dancer")
      {:achievement_completed, id}            an achievement completed (counts for those that list it)
      {:achievement_sync}                     count every completed achievement once (at tracker start)
      {:taxi_node, taxi_node_id}
      {:group_joined}
      {:emote, creature_id, emote_id}         an emote aimed at a creature
      {:title_grant, title_id}                quest, path, spell or achievement reward
      {:titles_due, title_ids}                titles of path levels reached; those never had are granted
      {:achievement_advance, id, amount}      a spell's AchievementAdvance effect hit the player
      {:reputation_gain, faction_id, amount, source}
      {:public_event, event_id, reward_tier}  a public event completed (tier 0-3)
      {:challenge, challenge_id, tiers, first_gold?}  a challenge completed (once a run, with its first medal)
      {:challenge_gold, challenge_id}         the first gold of a challenge, as a later medal of the run
      {:reward_track_finished, rewards, world_id}  every reward of a Challenge reward track claimed: how many it has, and its world
      {:craft, item_id, count}                crafts of a schematic that makes item_id (BezgelorWorld.Crafting)
      {:tradeskill_tier, tier_id}             a TradeskillTier reached (learning is tier 1)
      {:tradeskill_tiers, tiers}              the character's tiers (`%{tradeskill_id => tier}`); every tier reached counts
      {:housing_plugs, plug_ids, different}   plugs the owner placed, and how many different ones in all (at tracker start: all)
      {:housing_neighbour}                    a neighbour set (at tracker start: the residence has one)
      {:housing_visitors, n}                  players in the character's residence at once
      {:housing_decor_bought, count}          decor bought for the character's own residence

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
  @tracker_timeout 5_000

  @doc """
  Publish an event for a character. Never blocks. Inside a transaction whose announcements are held
  (`Bezgelor.Events.hold/1`: a quest hand-in) it goes out once the transaction has committed.
  """
  @spec publish(integer() | nil, tuple()) :: :ok
  def publish(character_id, event) when is_integer(character_id),
    do: Bezgelor.Events.defer(fn -> deliver(character_id, event) end)

  def publish(_character_id, _event), do: :ok

  @doc """
  Count an event that must not be missed, and return once it is counted. Without a tracker (the character is entering the
  world, or is just leaving it) it is counted in the stored progress, which the next tracker starts from.
  It is a write of its own: what the caller has saved stays saved when the count cannot be (the log says so).
  """
  @spec count(integer(), tuple()) :: :ok | {:error, term()}
  def count(character_id, event) do
    case whereis(character_id) do
      nil -> offline_command(character_id, {:count, event})
      pid -> GenServer.call(pid, {:count, event}, @tracker_timeout)
    end
  catch
    # It ended before it came to the event.
    :exit, {reason, {GenServer, :call, _}} when reason in [:noproc, :normal, :shutdown] ->
      offline_command(character_id, {:count, event})

    :exit, reason ->
      {:error, {:unavailable, reason}}
  end

  defp deliver(character_id, event) do
    case whereis(character_id) do
      nil ->
        :telemetry.execute([:bezgelor, :progress, :dropped], %{count: 1}, %{kind: elem(event, 0)})

      pid ->
        send(pid, {:progress, event})
    end
  end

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
    with {:ok, pid} <- prepare_tracker(connection, character, @tracker_timeout, :ready) do
      GenServer.cast(pid, {:connection, connection})
      {:ok, pid}
    end
  end

  @doc "Keep a tracker alive through admission without displacing its current connection."
  def reserve_login(character, gate, timeout) do
    prepare_tracker(self(), character, timeout, {:reserve, self(), gate})
  end

  defp prepare_tracker(connection, character, timeout, request) do
    deadline = System.monotonic_time(:millisecond) + min(timeout, @tracker_timeout)
    prepare_tracker(connection, character, deadline, request, true)
  end

  defp prepare_tracker(connection, character, deadline, request, retry?) do
    args = %{
      connection: connection,
      character:
        Map.take(character, [
          :id,
          :name,
          :level,
          :race,
          :class,
          :faction_id,
          :active_path,
          :world_id,
          :world_zone_id,
          :account_id
        ])
    }

    result =
      case whereis(character.id) do
        nil -> DynamicSupervisor.start_child(@supervisor, {Tracker, args})
        pid -> {:error, {:already_started, pid}}
      end

    case result do
      {:ok, pid} ->
        initial_tiers(character.id)
        BezgelorWorld.Housing.count_home(character.id)
        {:ok, pid}

      {:error, {:already_started, pid}} ->
        try do
          timeout = max(0, deadline - System.monotonic_time(:millisecond))
          :ok = GenServer.call(pid, request, timeout)
          {:ok, pid}
        catch
          :exit, _ ->
            case request do
              {:reserve, _, gate} -> release_login(pid, gate)
              :ready -> :ok
            end

            if retry? and not Process.alive?(pid) and System.monotonic_time(:millisecond) < deadline do
              prepare_tracker(connection, character, deadline, request, false)
            else
              {:error, :tracker_unavailable}
            end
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

  @doc "Redirect before entry events in sender order. Only the connection waits for the reply."
  def follow_login(pid, connection, gate), do: GenServer.cast(pid, {:admit, connection, gate})

  @doc false
  def await_login(pid, gate) do
    monitor = Process.monitor(pid)

    try do
      receive do
        {:following, ^pid, ^gate} ->
          if Process.alive?(pid), do: :ok, else: {:error, :tracker_unavailable}

        {:DOWN, ^monitor, :process, ^pid, _} ->
          {:error, :tracker_unavailable}
      after
        @tracker_timeout -> {:error, :tracker_unavailable}
      end
    after
      Process.demonitor(monitor, [:flush])
    end
  end

  @doc false
  def release_login(pid, gate), do: GenServer.cast(pid, {:release, gate})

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
  @spec state(integer()) :: {:ok, Engine.t()} | {:error, :no_character | :unavailable}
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
    end
  end

  defp load_offline(character_id) do
    case BezgelorDb.Characters.get_character(character_id) do
      nil ->
        {:error, :no_character}

      character ->
        with {:ok, loaded} <- Store.read(character.id) do
          facts = Map.take(character, [:level, :race, :class, :faction_id, :active_path, :world_id, :world_zone_id])
          {:ok, Engine.new(character.id, character.name, facts, loaded)}
        end
    end
  end
end
