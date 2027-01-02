defmodule BezgelorWorld.Portal do
  @moduledoc """
  The admin portal's view of, and actions on, the running world.

  Everything here is backed by a real system:

  - online players and kicks (WorldManager sessions; a kick stops the
    connection normally so its logout path runs)
  - announcements (ServerRealmBroadcast, NexusForever's `!broadcast message`,
    oracle-tested; encoded once per broadcast)
  - zone instances (Zone.InstanceSupervisor / Zone.Instance info)
  - moving an online character (BezgelorProtocol.Teleport, in its connection)
  - server status

  Systems that don't exist yet (public events, world bosses, dungeon
  instances and lockouts, maintenance mode, MOTD) have no functions here; see
  `docs/research/2026-10-10-portal-audit.md` for what each becomes as its
  feature lands. Every admin action is logged with the `[Portal]` tag and
  emits a `[:bezgelor, :portal, action]` telemetry event; the LiveViews write
  the audit log.
  """

  alias BezgelorProtocol.{AbilityEntryGuard, PacketWriter, Teleport}
  alias BezgelorProtocol.Packets.World.ServerRealmBroadcast
  alias BezgelorWorld.{Services, WorldManager}
  alias BezgelorWorld.Zone.InstanceSupervisor

  require Logger

  @info_timeout 1_000

  # ============================================================================
  # Players
  # ============================================================================

  @doc """
  All online players: account_id, character_id, character_name, zone_id (the
  zone instance's world id), instance_id, entity_guid, connection_pid.
  """
  @spec list_online_players() :: [map()]
  def list_online_players do
    WorldManager.list_sessions()
    |> Enum.map(fn {account_id, session} ->
      %{
        account_id: account_id,
        character_id: session.character_id,
        character_name: session.character_name || "Unknown",
        zone_id: session.zone_id,
        instance_id: session.instance_id,
        entity_guid: session.entity_guid,
        connection_pid: session.connection_pid,
        bot: session.bot
      }
    end)
  end

  @doc "Number of online players. Bots are not counted."
  @spec online_player_count() :: non_neg_integer()
  def online_player_count, do: WorldManager.session_count()

  @doc "Online players per zone id."
  @spec players_by_zone() :: %{(non_neg_integer() | nil) => non_neg_integer()}
  def players_by_zone do
    list_online_players()
    |> Enum.frequencies_by(& &1.zone_id)
  end

  @doc """
  Disconnect an account's game connections: the player in the world and any signed-in connection
  at character select (the connection's logout path runs).
  """
  @spec kick_player(non_neg_integer(), String.t()) :: :ok | {:error, :not_online}
  def kick_player(account_id, reason \\ "Kicked by administrator") do
    in_world =
      case WorldManager.get_session(account_id) do
        nil -> []
        session -> [session.connection_pid]
      end

    connected =
      if Process.whereis(BezgelorWorld.AccountConnections),
        do: for({pid, _} <- Registry.lookup(BezgelorWorld.AccountConnections, account_id), do: pid),
        else: []

    case Enum.uniq(in_world ++ connected) do
      [] ->
        {:error, :not_online}

      pids ->
        end_login_values(account_id)
        Enum.each(pids, &kick(%{connection_pid: &1}, reason, account_id: account_id))
    end
  end

  # A kicked account signs in again at the login server: the session key and game token issued
  # before would let the client straight back into the world (BezgelorDb.Accounts.clear_login_values/1).
  # Without the database they stay, and the player is disconnected all the same: a ban and a
  # password reset have ended them already, with the change itself.
  defp end_login_values(account_id) do
    BezgelorDb.Accounts.clear_login_values(account_id)
  catch
    kind, reason ->
      Logger.error(
        "[Portal] Login values of account #{account_id} not ended: #{Exception.format_banner(kind, reason)}"
      )
  end

  @doc """
  Disconnect a player by character id. This one (a GM changing the character's tutorial) is not a
  sanction: the login values stay.
  """
  @spec kick_player_by_character(non_neg_integer(), String.t()) :: :ok | {:error, :not_online}
  def kick_player_by_character(character_id, reason \\ "Kicked by administrator") do
    case WorldManager.get_session_by_character(character_id) do
      nil -> {:error, :not_online}
      session -> kick(session, reason, character_id: character_id)
    end
  end

  defp kick(session, reason, who) do
    send(session.connection_pid, {:disconnect, reason})
    Logger.info("[Portal] Kicked #{inspect(who)}: #{reason}")
    :telemetry.execute([:bezgelor, :portal, :kick], %{count: 1}, Map.new(who))
    :ok
  end

  # ============================================================================
  # Moving a player
  # ============================================================================

  @doc """
  Move an online character now (the admin Teleport button). `target` holds any of
  `:world_id`, `:location_x`, `:location_y` and `:location_z`; coordinates it leaves out
  come from where the player stands, and a move to another world needs all three. Runs
  in the character's connection, as `/c teleport` does, and returns where the player was
  sent.

  `{:error, :offline}` when the character isn't online: the caller changes the saved
  place instead. After any other error but `:timeout` nothing moved: `:dead`,
  `:pending`, `:on_taxi`, `:not_in_world`, `:invalid_world`, `:invalid_destination`,
  `:incomplete_position`, or an instance's own reason.
  """
  @spec teleport_character(integer(), map()) :: {:ok, map()} | {:error, atom() | String.t()}
  def teleport_character(character_id, target) do
    if Services.online?(character_id) do
      with {:ok, location} = moved <- Services.run(character_id, &move(&1, target)) do
        Logger.info("[Portal] Moved character #{character_id} to #{inspect(location)}")

        :telemetry.execute([:bezgelor, :portal, :teleport], %{count: 1}, %{
          character_id: character_id,
          world_id: location.world_id
        })

        moved
      end
    else
      {:error, :offline}
    end
  end

  # In the character's connection.
  defp move(state, target) do
    session = state.session_data

    with %{position: {_, _, _} = here} <- session[:entity],
         {:ok, location} <- destination(session[:world_id], here, target) do
      case Teleport.teleport_to(state, Map.put(location, :source, :gm)) do
        {:ok, packets, state} -> {{:ok, location}, packets, state}
        {:error, reason, packets, state} -> {{:error, reason}, packets, state}
      end
    else
      {:error, reason} -> {{:error, reason}, [], state}
      _ -> {{:error, :not_in_world}, [], state}
    end
  end

  defp destination(current_world, {x, y, z}, target) do
    world_id = Map.get(target, :world_id, current_world)
    given = [target[:location_x], target[:location_y], target[:location_z]]

    if world_id != current_world and Enum.any?(given, &is_nil/1) do
      {:error, :incomplete_position}
    else
      [x, y, z] = Enum.zip_with(given, [x, y, z], &((&1 || &2) / 1))
      {:ok, %{world_id: world_id, position: {x, y, z}}}
    end
  end

  # ============================================================================
  # Announcements
  # ============================================================================

  @doc """
  Announce to every online player (ServerRealmBroadcast). `tier` is the
  BroadcastTier: `:high` (notification window and chat line), `:medium`
  (centre-screen notice and chat line, the default) or `:low` (chat only).
  Returns the number of players it was sent to.
  """
  @spec broadcast_system_message(String.t(), ServerRealmBroadcast.tier()) :: non_neg_integer()
  def broadcast_system_message(message, tier \\ :medium) do
    sessions = WorldManager.list_sessions() |> Enum.map(fn {_account_id, s} -> s end)
    count = announce(sessions, message, tier)
    Logger.info("[Portal] Realm broadcast (#{tier}) to #{count} players: #{message}")

    :telemetry.execute([:bezgelor, :portal, :broadcast], %{count: count}, %{
      scope: :realm,
      tier: tier
    })

    count
  end

  @doc "Announce to the players in one zone (world id). Returns how many got it."
  @spec broadcast_to_zone(non_neg_integer(), String.t(), ServerRealmBroadcast.tier()) ::
          non_neg_integer()
  def broadcast_to_zone(zone_id, message, tier \\ :medium) do
    count = announce(WorldManager.get_zone_sessions(zone_id), message, tier)
    Logger.info("[Portal] Zone #{zone_id} broadcast (#{tier}) to #{count} players: #{message}")

    :telemetry.execute([:bezgelor, :portal, :broadcast], %{count: count}, %{
      scope: :zone,
      zone_id: zone_id,
      tier: tier
    })

    count
  end

  # Encoded once; each connection only encrypts and frames it.
  defp announce(sessions, message, tier) do
    {:ok, writer} =
      ServerRealmBroadcast.write(ServerRealmBroadcast.new(tier, message), PacketWriter.new())

    payload = PacketWriter.to_binary(writer)

    Enum.reduce(sessions, 0, fn session, n ->
      send(session.connection_pid, {:send_packet, :server_realm_broadcast, payload})
      n + 1
    end)
  end

  @doc "Announce a restart in `minutes` to everybody online, with a countdown (`BezgelorWorld.RestartNotice`)."
  @spec announce_restart(term()) :: {:ok, non_neg_integer()} | {:error, :minutes | :unavailable}
  def announce_restart(minutes), do: BezgelorWorld.RestartNotice.announce(minutes)

  @doc "Call an announced restart off and tell everybody online."
  @spec cancel_restart() :: {:ok, non_neg_integer()} | {:error, :not_announced | :unavailable}
  def cancel_restart, do: BezgelorWorld.RestartNotice.cancel()

  @doc "The minutes until the announced restart, 0 for a while once the time is up, or nil."
  @spec restart_minutes_left() :: non_neg_integer() | nil
  def restart_minutes_left, do: BezgelorWorld.RestartNotice.minutes_left()

  # ============================================================================
  # Zone instances
  # ============================================================================

  @doc """
  Running zone instances: zone_id (world id), instance_id, zone_name,
  player_count, creature_count. An instance too busy to answer within a
  second is left out.
  """
  @spec list_zone_instances() :: [map()]
  def list_zone_instances do
    InstanceSupervisor.list_instances()
    |> Enum.flat_map(fn {_zone_id, _instance_id, pid} ->
      try do
        info = GenServer.call(pid, :info, @info_timeout)
        [Map.take(info, [:zone_id, :instance_id, :zone_name, :player_count, :creature_count])]
      catch
        :exit, _ -> []
      end
    end)
    |> Enum.sort_by(&{&1.zone_id, &1.instance_id})
  end

  @doc """
  Players per zone, with the zone's name, busiest first. A caller that already has
  `list_zone_instances/0`'s answer passes it, so the zones are not asked again.
  """
  @spec zone_player_counts([map()]) :: [
          %{zone_id: integer(), zone_name: String.t(), player_count: integer()}
        ]
  def zone_player_counts(instances \\ list_zone_instances()) do
    names = Map.new(instances, &{&1.zone_id, &1.zone_name})

    players_by_zone()
    |> Enum.map(fn {zone_id, count} ->
      %{
        zone_id: zone_id || 0,
        zone_name: Map.get(names, zone_id) || "Zone #{inspect(zone_id)}",
        player_count: count
      }
    end)
    |> Enum.sort_by(& &1.player_count, :desc)
  end

  @doc "Online players in one zone instance."
  @spec zone_instance_players(non_neg_integer(), non_neg_integer()) :: [map()]
  def zone_instance_players(zone_id, instance_id) do
    Enum.filter(list_online_players(), &(&1.zone_id == zone_id and &1.instance_id == instance_id))
  end

  # Instanced maps (F4, BezgelorWorld.Instances.Admin): instances with their
  # owners, players and saved characters; lockouts; resets; sending a player in.
  @doc "Running instances of instanced worlds."
  defdelegate list_instanced_maps(), to: BezgelorWorld.Instances.Admin, as: :list
  @doc "A character's lockouts, return location and current instance."
  defdelegate character_instances(character_id), to: BezgelorWorld.Instances.Admin, as: :character_state
  @doc "Remove a character's lockout to a world."
  defdelegate reset_lockout(character_id, world_id, difficulty \\ nil), to: BezgelorWorld.Instances.Admin
  @doc "Reset a running instance (its players are sent to their return locations)."
  defdelegate reset_instance(key, opts \\ []), to: BezgelorWorld.Instances.Admin
  @doc "A character's New Player Experience progress (BezgelorWorld.Tutorial.Admin)."
  defdelegate tutorial_progress(character), to: BezgelorWorld.Tutorial.Admin, as: :progress
  @doc "Skip a character's New Player Experience (kicks it if online)."
  defdelegate skip_tutorial(character_id), to: BezgelorWorld.Tutorial.Admin, as: :skip
  @doc "Reset a character's New Player Experience (kicks it if online)."
  defdelegate reset_tutorial(character_id), to: BezgelorWorld.Tutorial.Admin, as: :reset

  @doc "Send an online character into an instance."
  defdelegate teleport_into_instance(character_id, world_id, opts \\ %{}),
    to: BezgelorWorld.Instances.Admin,
    as: :teleport_into

  @doc "The Eldan Teleporters (`BezgelorWorld.Teleporters`): every pad, with its provenance and basis."
  defdelegate list_teleporters(), to: BezgelorWorld.Teleporters, as: :list

  # Housing (BezgelorWorld.Housing.Admin): residences, a residence's detail,
  # the GM actions on it, a character's residence.
  @doc "Residences (search by owner or residence name)."
  defdelegate list_residences(opts \\ []), to: BezgelorWorld.Housing.Admin, as: :list
  @doc "One residence's detail, or nil."
  defdelegate residence(residence_id), to: BezgelorWorld.Housing.Admin, as: :show
  @doc "A character's residence summary, or nil."
  defdelegate character_residence(character_id), to: BezgelorWorld.Housing.Admin
  @doc "Add decor to a residence's crate."
  defdelegate grant_residence_decor(residence_id, decor_info_id, count), to: BezgelorWorld.Housing.Admin, as: :grant_decor
  @doc "Remove a decor from a residence."
  defdelegate remove_residence_decor(residence_id, decor_id), to: BezgelorWorld.Housing.Admin, as: :remove_decor
  @doc "Repair a residence plot's plug (its upkeep starts over, free)."
  defdelegate repair_residence_plug(residence_id, plot_index), to: BezgelorWorld.Housing.Admin, as: :repair_plug
  @doc "Reset a residence."
  defdelegate reset_residence(residence_id, opts \\ []), to: BezgelorWorld.Housing.Admin, as: :reset
  @doc "Set a residence's privacy."
  defdelegate set_residence_privacy(residence_id, level), to: BezgelorWorld.Housing.Admin, as: :set_privacy
  @doc "Send an online character into a residence."
  defdelegate teleport_into_residence(character_id, residence_id), to: BezgelorWorld.Housing.Admin, as: :teleport_into

  # ============================================================================
  # Characters
  # ============================================================================

  @doc """
  Give an offline character `count` of `item_id` (BezgelorWorld.Inventory, the
  NexusForever inventory port, as `/c item add`). Online characters are refused: their
  connection owns inventory changes (use `/c item add` in game); system mail
  delivery comes with the mail port.
  """
  @spec grant_item(non_neg_integer(), non_neg_integer(), pos_integer()) ::
          :ok | {:error, :online | atom()}
  def grant_item(character_id, item_id, count) when count > 0 do
    if WorldManager.get_session_by_character(character_id) do
      {:error, :online}
    else
      model = BezgelorWorld.Inventory.load(character_id)

      with {:ok, model} <-
             BezgelorWorld.Inventory.create(model, item_id, count, :player_requested),
           {:ok, _packets} <- BezgelorWorld.Inventory.commit(model, reason: :admin) do
        Logger.info("[Portal] Granted item #{item_id} x#{count} to character #{character_id}")

        :telemetry.execute([:bezgelor, :portal, :grant_item], %{count: count}, %{
          character_id: character_id,
          item_id: item_id
        })

        :ok
      end
    end
  rescue
    error ->
      Logger.warning(
        "[Portal] Item grant #{item_id} to #{character_id} failed: #{Exception.message(error)}"
      )

      {:error, :invalid_item}
  end

  @doc """
  An online character's spell state from its zone (`Zone.Instance.spell_state/2`):
  `%{auras, vitals, cooldowns, interrupt_armor, absorb, pets}`, auras with
  their spell names; `{:error, :offline}` when it isn't online.
  """
  @spec character_spell_state(non_neg_integer()) :: {:ok, map()} | {:error, :offline}
  def character_spell_state(character_id) do
    with %{zone_id: zone_id, entity_guid: guid} = session
         when is_integer(zone_id) and is_integer(guid) <-
           WorldManager.get_session_by_character(character_id),
         %{} = state <-
           BezgelorWorld.Zone.Instance.spell_state(
             {zone_id, Map.get(session, :instance_id) || 1},
             guid
           ) do
      auras = Enum.map(state.auras, &Map.put(&1, :name, spell_name(&1.spell4_id)))
      {:ok, %{state | auras: auras}}
    else
      _ -> {:error, :offline}
    end
  end

  @doc """
  GM action: remove every aura of an online character (passives come back on
  its next zone entry). Returns how many went.
  """
  @spec clear_character_auras(non_neg_integer()) :: {:ok, non_neg_integer()} | {:error, :offline}
  def clear_character_auras(character_id) do
    with %{zone_id: zone_id, entity_guid: guid} = session
         when is_integer(zone_id) and is_integer(guid) <-
           WorldManager.get_session_by_character(character_id),
         {:ok, count} <-
           BezgelorWorld.Zone.Instance.clear_auras(
             {zone_id, Map.get(session, :instance_id) || 1},
             guid
           ) do
      Logger.info("[Portal] Cleared #{count} aura(s) of character #{character_id}")

      :telemetry.execute([:bezgelor, :portal, :clear_auras], %{count: count}, %{
        character_id: character_id
      })

      {:ok, count}
    else
      _ -> {:error, :offline}
    end
  end

  @doc """
  Spell effect telemetry since start: rows run by effect type and outcome
  (`Spell.EffectCoverage.stats/0`), as `[%{type, handled, visual, unhandled}]`.
  """
  @spec spell_effect_stats() :: [map()]
  def spell_effect_stats do
    BezgelorWorld.Spell.EffectCoverage.stats()
    |> Enum.group_by(fn {{type, _}, _} -> type end, fn {{_, outcome}, n} -> {outcome, n} end)
    |> Enum.map(fn {type, counts} ->
      Map.merge(%{type: type, handled: 0, visual: 0, unhandled: 0}, Map.new(counts))
    end)
    |> Enum.sort_by(&(-(&1.handled + &1.visual + &1.unhandled)))
  end

  defp spell_name(spell4_id) do
    case BezgelorData.Store.get(:spells, spell4_id) do
      {:ok, %{description: d}} when is_binary(d) -> d
      _ -> "Spell4 #{spell4_id}"
    end
  end

  # ============================================================================
  # Limited Action Sets: tiers, AMPs, sets, stance
  # (BezgelorWorld.Ability, BezgelorWorld.Zone.SpecHooks; docs/research/2026-10-11-amps.md)
  # ============================================================================

  @doc """
  A character's action sets, tiers, AMPs and stance, ready to render
  (`BezgelorWorld.Ability.View.summary/2`), and whether the character is
  playing. What an online character holds is saved as it changes, so the
  stored state is current either way.
  """
  @spec ability_state(non_neg_integer()) ::
          {:ok, map(), boolean()} | {:error, :no_character | :storage_unavailable}
  def ability_state(character_id) do
    case BezgelorDb.Characters.get_character(character_id) do
      nil ->
        {:error, :no_character}

      character ->
        character = %{character | level: character.level || 1}

        with {:ok, state} <- BezgelorWorld.Ability.Persistence.fetch(character) do
          {:ok, BezgelorWorld.Ability.View.summary(state, character),
           WorldManager.get_session_by_character(character_id) != nil}
        end
    end
  end

  @doc """
  Change a character's action sets (`BezgelorWorld.Zone.SpecHooks.admin/4`
  has the actions: `{:reset, :amps | :tiers | :sets}`, `{:unlock_spec, n}`,
  `{:lock_spec, n}`, `{:bonus, power, tier_points}`, `{:unlock_amp, id}`). An online player's client is told at once; an offline
  character's stored state is edited. An edit that overlaps login is refused.
  The LiveView writes the audit log.
  """
  @spec ability_command(non_neg_integer(), term()) :: :ok | {:error, term()}
  def ability_command(character_id, action) do
    result = guarded_ability_command(character_id, action)

    Logger.info("[Portal] Ability #{inspect(action)} for character #{character_id}: #{inspect(result)}")

    :telemetry.execute([:bezgelor, :portal, :ability], %{count: 1}, %{
      character_id: character_id,
      action: elem(action, 0),
      ok: result == :ok
    })

    result
  end

  defp guarded_ability_command(character_id, action) do
    case AbilityEntryGuard.claim(character_id) do
      :ok ->
        try do
          with %{} = character <- BezgelorDb.Characters.get_character(character_id) do
            character = %{character | level: character.level || 1}

            case WorldManager.get_session_by_character(character_id) do
              nil -> BezgelorWorld.Zone.SpecHooks.admin_offline(character, action)
              session -> online_ability_command(session, action, character.level)
            end
          else
            nil -> {:error, :no_character}
          end
        after
          AbilityEntryGuard.release(character_id)
        end

      {:error, :busy} ->
        {:error, :zone_unavailable}
    end
  end

  defp online_ability_command(
         %{zone_id: zone_id, entity_guid: guid} = session,
         action,
         stored_level
       )
       when is_integer(zone_id) and is_integer(guid) do
    BezgelorWorld.Zone.Instance.spec_admin(
      {zone_id, Map.get(session, :instance_id) || 1},
      guid,
      action,
      stored_level
    )
  catch
    :exit, _ -> {:error, :zone_unavailable}
  end

  defp online_ability_command(_session, _action, _stored_level), do: {:error, :zone_unavailable}

  # ============================================================================
  # Player-to-player trades (BezgelorWorld.Trade; the log is the event stream)
  # ============================================================================

  @doc """
  Trades in progress: `trade_id`, `phase` (:invited | :open), `a` and `b` (the
  initiator and the target: `character_id`, `name`, `items` as
  `%{guid, item_id, quantity}`, `credits`, `committed?`), `started_ms`
  (monotonic) and `world` (`{world_id, instance_id}`).
  """
  @spec list_active_trades() :: [map()]
  def list_active_trades do
    BezgelorWorld.Trade.list() |> Enum.reject(&(&1.phase == :starting))
  end

  # ============================================================================
  # Duels (BezgelorWorld.Zone.Duels; history in BezgelorDb.Duels)
  # ============================================================================

  @doc """
  Duels in progress in every zone instance: id, zone_id, instance_id, phase
  (:requested | :countdown | :active), challenger, opponent (names),
  challenger_id, opponent_id, seconds (in the current phase). An instance too
  busy to answer within a second is left out.
  """
  @spec list_active_duels() :: [map()]
  def list_active_duels do
    InstanceSupervisor.list_instances()
    |> Enum.flat_map(fn {_zone_id, _instance_id, pid} ->
      try do
        BezgelorWorld.Zone.Instance.duels(pid, :list)
      catch
        :exit, _ -> []
      end
    end)
    |> Enum.sort_by(&{&1.zone_id, &1.instance_id, &1.id})
  end

  @doc "A GM ends a duel: cancelled for both (ServerDuelResult reason 5), recorded with cause gm."
  @spec end_duel(non_neg_integer(), non_neg_integer(), pos_integer()) ::
          :ok | {:error, :not_found}
  def end_duel(zone_id, instance_id, duel_id) do
    with {_, _, pid} <-
           Enum.find(InstanceSupervisor.list_instances(), fn {z, i, _} ->
             z == zone_id and i == instance_id
           end),
         :ok <- BezgelorWorld.Zone.Instance.duels(pid, {:end, duel_id}) do
      Logger.info("[Portal] Ended duel #{duel_id} in zone #{zone_id}/#{instance_id}")

      :telemetry.execute([:bezgelor, :portal, :end_duel], %{count: 1}, %{
        zone_id: zone_id,
        duel_id: duel_id
      })

      :ok
    else
      _ -> {:error, :not_found}
    end
  catch
    :exit, _ -> {:error, :not_found}
  end

  @doc """
  Set a character's "ignore duel requests" (CharacterFlag 0x8). Saved at once;
  an online character's zone applies it at once too (its client's own
  checkbox shows the change from its next login).
  """
  @spec set_ignore_duels(non_neg_integer(), boolean()) :: {:ok, integer()} | {:error, term()}
  def set_ignore_duels(character_id, ignore?) do
    with {:ok, flags} <-
           BezgelorDb.Characters.set_flag(
             character_id,
             BezgelorWorld.Zone.DuelHooks.ignore_flag(),
             ignore?
           ) do
      case WorldManager.get_session_by_character(character_id) do
        %{zone_id: zone_id, entity_guid: guid} = session
        when is_integer(zone_id) and is_integer(guid) ->
          BezgelorWorld.Zone.Instance.duel(
            {zone_id, session[:instance_id] || 1},
            guid,
            {:ignore, ignore?}
          )

        _ ->
          :ok
      end

      Logger.info("[Portal] Character #{character_id} ignore duel requests: #{ignore?}")

      :telemetry.execute([:bezgelor, :portal, :ignore_duels], %{count: 1}, %{
        character_id: character_id
      })

      {:ok, flags}
    end
  end

  # ============================================================================
  # Progression: achievements, titles, reputation (BezgelorWorld.Progress)
  # ============================================================================

  @doc """
  A character's progression state for the portal: `{:ok, state, online?}`.
  An online character's comes from its tracker (what the client sees); an
  offline one's from the database.
  """
  @spec progress_state(non_neg_integer()) ::
          {:ok, BezgelorWorld.Progress.Engine.t(), boolean()} | {:error, :no_character | :unavailable}
  def progress_state(character_id) do
    online? = BezgelorWorld.Progress.whereis(character_id) != nil

    with {:ok, state} <- BezgelorWorld.Progress.state(character_id), do: {:ok, state, online?}
  end

  @doc """
  Change a character's progression (see `BezgelorWorld.Progress.Engine.command/3`
  for the commands). An online player's client is told at once; an offline
  character's stored data is changed. Logged and counted as
  `[:bezgelor, :portal, :progress]`; the LiveView writes the audit log.
  """
  @spec progress_command(non_neg_integer(), tuple()) :: :ok | {:error, term()}
  def progress_command(character_id, command) do
    result = BezgelorWorld.Progress.command(character_id, command)

    Logger.info(
      "[Portal] Progress #{elem(command, 0)} for character #{character_id}: #{inspect(result)}"
    )

    :telemetry.execute([:bezgelor, :portal, :progress], %{count: 1}, %{
      character_id: character_id,
      command: elem(command, 0),
      ok: result == :ok
    })

    result
  end

  @doc "Who completed each achievement first, oldest first (the realm-first board)."
  @spec first_completions(pos_integer()) :: [map()]
  def first_completions(limit \\ 20), do: BezgelorDb.Achievements.first_completions(limit: limit)

  # ============================================================================
  # Social: presence, chat moderation, GM whispers
  # (BezgelorWorld.Social.*; docs/research/2026-10-11-social.md)
  # ============================================================================

  @doc """
  Online characters as the social services know them: character_id,
  account_id, name, level, class, race, faction, path, world_zone_id,
  world_id, presence (0 available, 1 away, 2 busy, 3 invisible), logged_in_at.
  """
  @spec online_characters() :: [map()]
  def online_characters do
    BezgelorWorld.Social.Presence.all()
    |> Enum.map(
      &Map.take(&1, [
        :character_id,
        :account_id,
        :name,
        :level,
        :class,
        :race,
        :faction,
        :path,
        :world_zone_id,
        :world_id,
        :presence,
        :logged_in_at
      ])
    )
    |> Enum.sort_by(&String.downcase(&1.name))
  end

  @doc """
  Silence a character. Options: `:minutes` (none: until lifted), `:reason`,
  `:account_wide`, `:admin_account_id`, `:mode` (`"normal"`, the default: lines are refused and the
  player is told; `"shadow"`: lines look sent, reach nobody, and the player is told nothing).
  """
  @spec mute_character(non_neg_integer(), keyword()) :: {:ok, struct()} | {:error, term()}
  def mute_character(character_id, opts \\ []) do
    with %{} = character <- BezgelorDb.Friendships.character(character_id) do
      attrs = %{
        character_id: character_id,
        account_id: character.account_id,
        account_wide: Keyword.get(opts, :account_wide, false),
        reason: Keyword.get(opts, :reason),
        mode: Keyword.get(opts, :mode, "normal"),
        muted_by_account_id: Keyword.get(opts, :admin_account_id),
        minutes: Keyword.get(opts, :minutes)
      }

      Logger.info("[Portal] Muting character #{character_id}: #{inspect(opts)}")
      :telemetry.execute([:bezgelor, :portal, :mute], %{count: 1}, %{character_id: character_id})
      BezgelorWorld.Social.Moderation.mute(attrs)
    else
      nil -> {:error, :not_found}
    end
  end

  @doc "Mail held back by shadow mutes (see `BezgelorWorld.Mail.Admin.held/1`)."
  defdelegate held_mail(opts \\ []), to: BezgelorWorld.Mail.Admin, as: :held

  @doc "Let a held mail through to its recipient."
  defdelegate release_held_mail(mail_id, admin_account_id), to: BezgelorWorld.Mail.Admin, as: :release_held

  @doc "Give a held mail back to its sender."
  defdelegate return_held_mail(mail_id, admin_account_id), to: BezgelorWorld.Mail.Admin, as: :return_held

  @doc "Lift a mute."
  @spec lift_mute(non_neg_integer(), non_neg_integer() | nil) ::
          {:ok, struct()} | {:error, term()}
  def lift_mute(mute_id, admin_account_id) do
    Logger.info("[Portal] Lifting mute #{mute_id}")
    :telemetry.execute([:bezgelor, :portal, :unmute], %{count: 1}, %{mute_id: mute_id})
    BezgelorWorld.Social.Moderation.lift(mute_id, admin_account_id)
  end

  @doc """
  Whisper to an online character as a GM; the player sees it from
  `"GM <label>"`. `{:error, :not_online}` if it isn't.
  """
  @spec gm_whisper(String.t(), non_neg_integer(), String.t(), non_neg_integer() | nil) ::
          :ok | {:error, :not_online}
  def gm_whisper(label, character_id, text, admin_account_id) do
    :telemetry.execute([:bezgelor, :portal, :gm_whisper], %{count: 1}, %{
      character_id: character_id
    })

    BezgelorWorld.Social.Moderation.gm_whisper(label, character_id, text, admin_account_id)
  end

  @doc "The custom chat channels with their members (name, flags) and owner."
  @spec chat_channels() :: [map()]
  def chat_channels do
    BezgelorWorld.Social.Chat.channels()
    |> Enum.map(fn channel ->
      names = BezgelorDb.ChatChannels.names_for(Map.keys(channel.members))

      Map.merge(channel, %{
        owner_name: Map.get(names, channel.owner),
        members:
          Enum.map(channel.members, fn {cid, flags} ->
            %{id: cid, name: names[cid], flags: flags}
          end)
      })
    end)
    |> Enum.sort_by(&String.downcase(&1.name))
  end

  @doc "Close a custom channel; its members are told they left."
  @spec close_chat_channel(non_neg_integer()) :: :ok
  def close_chat_channel(chat_id) do
    Logger.info("[Portal] Closing chat channel #{chat_id}")
    :telemetry.execute([:bezgelor, :portal, :close_channel], %{count: 1}, %{chat_id: chat_id})
    BezgelorWorld.Social.Chat.close(chat_id)
  end

  @doc """
  A character's social state for the portal: its list entries, who lists it,
  its invites, its channels, its mutes and whether it is online.
  """
  @spec character_social(non_neg_integer()) :: map()
  def character_social(character_id) do
    graph = BezgelorDb.Friendships.graph(character_id)

    graph
    |> Map.put(:online, BezgelorWorld.Social.Presence.get(character_id))
    |> Map.put(:channels, BezgelorDb.ChatChannels.for_character(character_id))
    |> Map.put(:mutes, BezgelorDb.ChatModeration.mutes_for(character_id))
    |> Map.put(
      :account,
      BezgelorDb.AccountFriends.social(
        case BezgelorDb.Friendships.character(character_id) do
          %{account_id: id} -> id
          _ -> 0
        end
      )
    )
  end

  # ============================================================================
  # Zone scripts (BezgelorWorld.Script, BezgelorWorld.Zone.ScriptHooks)
  # ============================================================================

  @doc """
  The scripts loaded in every running zone instance: `[%{zone_id,
  instance_id, scripts: [summary]}]` (see `BezgelorWorld.Zone.Scripts.summary/1`).
  Instances too busy to answer within a second are left out.
  """
  @spec list_zone_scripts() :: [map()]
  def list_zone_scripts do
    for {zone_id, instance_id, pid} <- InstanceSupervisor.list_instances(),
        scripts = zone_call(pid, :list),
        is_list(scripts) do
      %{zone_id: zone_id, instance_id: instance_id, scripts: scripts}
    end
    |> Enum.sort_by(&{&1.zone_id, &1.instance_id})
  end

  @doc "Recent script errors of every zone instance, newest first."
  @spec script_errors(pos_integer()) :: [map()]
  def script_errors(limit \\ 50) do
    InstanceSupervisor.list_instances()
    |> Enum.flat_map(fn {_z, _i, pid} -> List.wrap(zone_call(pid, :errors)) end)
    |> Enum.sort_by(&DateTime.to_unix(&1.at, :millisecond), :desc)
    |> Enum.take(limit)
  end

  @doc "A zone instance's recent script actions (newest first)."
  @spec script_actions(non_neg_integer(), non_neg_integer()) :: [map()]
  def script_actions(zone_id, instance_id) do
    case zone_pid(zone_id, instance_id) do
      nil -> []
      pid -> List.wrap(zone_call(pid, :log))
    end
  end

  @doc "Every script binding (modules and instance data), for the overview."
  @spec script_bindings() :: [map()]
  def script_bindings, do: BezgelorWorld.Script.Registry.all()

  @doc """
  Reload scripts (`BezgelorWorld.Script.Registry.reload/0`): changed modules
  load where safe, the encounter data is read again, every zone refreshes.
  """
  @spec reload_scripts() :: map()
  def reload_scripts do
    result = BezgelorWorld.Script.Registry.reload()

    :telemetry.execute([:bezgelor, :portal, :reload_scripts], %{count: 1}, %{
      modules: length(result.reloaded)
    })

    result
  end

  @doc """
  Call a script hook as if its event happened (the portal's debug action):
  `hook` an existing hook name, `args` its arguments without the context.
  Returns `:ok` or `{:error, reason}`.
  """
  @spec trigger_script_hook(non_neg_integer(), non_neg_integer(), String.t(), atom(), list()) ::
          :ok | {:error, term()}
  def trigger_script_hook(zone_id, instance_id, key_id, hook, args) do
    with pid when is_pid(pid) <- zone_pid(zone_id, instance_id),
         :ok <- GenServer.call(pid, {:scripts, {:trigger, key_id, hook, args}}, 5_000) do
      Logger.info("[Portal] Triggered #{hook} on a script in zone #{zone_id}/#{instance_id}")

      :telemetry.execute([:bezgelor, :portal, :trigger_script], %{count: 1}, %{
        zone_id: zone_id,
        hook: hook
      })

      :ok
    else
      nil -> {:error, :not_found}
      {:error, _} = error -> error
      other -> {:error, other}
    end
  catch
    :exit, _ -> {:error, :zone_busy}
  end

  defp zone_pid(zone_id, instance_id) do
    Enum.find_value(InstanceSupervisor.list_instances(), fn
      {^zone_id, ^instance_id, pid} -> pid
      _ -> nil
    end)
  end

  defp zone_call(pid, request) do
    GenServer.call(pid, {:scripts, request}, @info_timeout)
  catch
    :exit, _ -> nil
  end

  # ============================================================================
  # Public events and challenges (BezgelorWorld.Zone.PublicEvents, PlayerChallenges)
  # =====================================================================
  @doc """
  Every zone instance's public events: `[%{zone_id, instance_id, running,
  defined, finished}]` (zones with nothing defined or running are left out).
  """
  @spec list_public_events() :: [map()]
  def list_public_events do
    for {zone_id, instance_id, pid} <- InstanceSupervisor.list_instances(),
        %{running: running, defined: defined} = info <- [activity_call(pid, :public_events)],
        running != [] or defined != [] or info.finished != [] do
      Map.merge(info, %{zone_id: zone_id, instance_id: instance_id})
    end
    |> Enum.sort_by(&{&1.zone_id, &1.instance_id})
  end

  @doc "Start a public event in a zone instance (`by` :portal)."
  @spec start_public_event(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: :ok | {:error, term()}
  def start_public_event(zone_id, instance_id, event_id),
    do: zone_activity(zone_id, instance_id, {:start, event_id, :portal})

  @doc "Stop a public event (`how`: :success, :failure, :reset)."
  @spec stop_public_event(non_neg_integer(), non_neg_integer(), non_neg_integer(), atom()) :: :ok | {:error, term()}
  def stop_public_event(zone_id, instance_id, event_id, how),
    do: zone_activity(zone_id, instance_id, {:stop, event_id, how})

  @doc "Advance an objective of a running event."
  @spec advance_public_event(non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer(), integer()) ::
          :ok | {:error, term()}
  def advance_public_event(zone_id, instance_id, event_id, objective_id, n \\ 1),
    do: zone_activity(zone_id, instance_id, {:advance, event_id, objective_id, n})

  @doc "Finished public events (newest first), optionally of one event."
  defdelegate public_event_history(limit \\ 50, event_id \\ nil), to: BezgelorDb.PublicEvents, as: :recent_runs

  @doc "Per-event totals of the history."
  defdelegate public_event_stats(), to: BezgelorDb.PublicEvents, as: :event_stats

  @doc "Per-challenge totals across characters."
  defdelegate challenge_stats(limit \\ 100), to: BezgelorDb.Challenges, as: :stats

  @doc "A character's public events, medals and challenges (the character pages)."
  @spec character_activities(integer()) :: %{events: list(), medals: map(), challenges: list()}
  def character_activities(character_id) do
    %{
      events: BezgelorDb.PublicEvents.for_character(character_id, 25),
      medals: BezgelorDb.PublicEvents.medals(character_id),
      challenges: BezgelorDb.Challenges.for_character(character_id)
    }
  end

  @doc "Clear a character's cooldown on a challenge (stored record; online players also in their zone)."
  @spec clear_challenge_cooldown(integer(), non_neg_integer()) :: :ok | {:error, term()}
  def clear_challenge_cooldown(character_id, challenge_id) do
    guid = BezgelorCore.EntityId.player(character_id)

    online =
      Enum.find_value(InstanceSupervisor.list_instances(), fn {_z, _i, pid} ->
        if activity_call(pid, {:player_challenges, guid}), do: pid
      end)

    result =
      if online,
        do: activity_call(online, {:challenge, guid, :clear_cooldown, challenge_id, 1}),
        else: BezgelorDb.Challenges.clear_cooldown(character_id, challenge_id)

    case result do
      :ok -> :ok
      {:ok, _} -> :ok
      nil -> {:error, :zone_unavailable}
      error -> error
    end
  end

  defp zone_activity(zone_id, instance_id, request) do
    case zone_pid(zone_id, instance_id) do
      nil -> {:error, :zone_not_running}
      pid -> activity_call(pid, request) || {:error, :zone_unavailable}
    end
  end

  defp activity_call(pid, request) do
    GenServer.call(pid, {:activity, request}, @info_timeout)
  catch
    :exit, _ -> nil
  end

  # ============================================================================
  # Account layer, costumes, dyes and pets (BezgelorWorld.Appearance.Admin)
  # ============================================================================
  #
  # Changes go through the game's own rules and reach an online player's client
  # at once; the LiveViews write the audit log (`account.currency_*`,
  # `account.entitlement_*`, `account.item_*`, `character.costume_clear`,
  # `account.dye_*`, `character.pet_*`).

  alias BezgelorWorld.Appearance.Admin, as: AppearanceAdmin

  defdelegate account_currencies(account_id), to: AppearanceAdmin, as: :currencies
  defdelegate account_currency_log(account_id, limit), to: AppearanceAdmin, as: :currency_log
  defdelegate change_account_currency(account_id, currency_id, op, amount, actor), to: AppearanceAdmin, as: :change_currency
  defdelegate account_entitlements(account_id, character_id), to: AppearanceAdmin, as: :entitlements
  defdelegate entitlement_definitions(), to: AppearanceAdmin
  defdelegate change_entitlement(account_id, character_id, id, op, n), to: AppearanceAdmin
  defdelegate account_items(account_id), to: AppearanceAdmin
  defdelegate account_item_choices(), to: AppearanceAdmin
  defdelegate grant_account_item(account_id, account_item_id, kind), to: AppearanceAdmin
  defdelegate remove_account_item(account_id, kind, id), to: AppearanceAdmin
  defdelegate character_wardrobe(character, cap), to: AppearanceAdmin, as: :wardrobe
  defdelegate clear_costumes(character_id), to: AppearanceAdmin
  defdelegate account_dyes(account_id), to: AppearanceAdmin, as: :dyes
  defdelegate dye_count(), to: AppearanceAdmin
  defdelegate unlock_dye(account_id, entry_id), to: AppearanceAdmin
  defdelegate revoke_dye(account_id, entry_id), to: AppearanceAdmin
  defdelegate character_pets(character), to: AppearanceAdmin, as: :pets
  defdelegate grant_pet(character, spell4_id), to: AppearanceAdmin
  defdelegate revoke_pet(character_id, spell4_id), to: AppearanceAdmin
  defdelegate grant_flair(character, flair_id), to: AppearanceAdmin

  @doc "How many costume slots a character has (the CostumeSlots reward property)."
  @spec costume_cap(map()) :: non_neg_integer()
  def costume_cap(character),
    do: BezgelorWorld.Appearance.Costumes.cap(%{account_id: character.account_id, character: character})

  # ============================================================================
  # Loot (BezgelorWorld.Loot, BezgelorWorld.Zone.Loot)
  # ============================================================================

  @doc "A creature's resolved loot table at a level (`BezgelorWorld.Loot.Inspect.creature_table/3`)."
  defdelegate loot_table(creature_id, level, class_id \\ nil), to: BezgelorWorld.Loot.Inspect, as: :creature_table

  @doc "Where an item drops from (`BezgelorWorld.Loot.Inspect.item_sources/1`)."
  defdelegate loot_item_sources(item_id), to: BezgelorWorld.Loot.Inspect, as: :item_sources

  @doc "Kill a creature N times and count the drops (`BezgelorWorld.Loot.Inspect.simulate/4`)."
  defdelegate simulate_loot(creature_id, level, n, opts \\ []), to: BezgelorWorld.Loot.Inspect, as: :simulate

  @doc "The most recent loot handed out, newest first (`BezgelorWorld.Loot.DropLog`)."
  defdelegate recent_drops(limit \\ 100), to: BezgelorWorld.Loot.DropLog, as: :recent

  @doc "The realm loot multipliers (credits, gear, junk, materials)."
  defdelegate loot_multipliers(), to: BezgelorWorld.Loot.Settings, as: :multipliers

  @doc """
  An admin sets a realm loot multiplier (0..10). Stored, applied to the next
  kill in every zone, and written to the admin audit log (`loot.set_multiplier`)
  with the old and new values.
  """
  @spec set_loot_multiplier(map(), String.t(), number()) :: {:ok, float()} | {:error, term()}
  def set_loot_multiplier(admin, name, value) do
    old = Map.get(BezgelorWorld.Loot.Settings.multipliers(), safe_atom(name))

    with {:ok, new} <- BezgelorWorld.Loot.Settings.set(name, value, admin && admin.id) do
      if admin do
        BezgelorDb.Authorization.log_action(admin, "loot.set_multiplier", "realm", nil, %{
          name: name,
          old: old,
          new: new
        })
      end

      Logger.info("[Portal] Loot #{name} multiplier #{inspect(old)} -> #{new}")
      {:ok, new}
    end
  end

  defp safe_atom(name) when is_atom(name), do: name

  defp safe_atom(name) do
    String.to_existing_atom(name)
  rescue
    ArgumentError -> nil
  end

  @doc """
  Loot pinatas on the ground in every zone instance: `%{zone_id, instance_id,
  id, creature_id, item_id, count, quality, kind, rule, state, members, age_s}`.
  """
  @spec active_loot() :: [map()]
  def active_loot do
    now = System.monotonic_time(:millisecond)

    InstanceSupervisor.list_instances()
    |> Enum.flat_map(fn {zone_id, instance_id, pid} ->
      try do
        %{drops: drops} = BezgelorWorld.Zone.Instance.loot_list(pid)

        for d <- drops do
          %{
            zone_id: zone_id,
            instance_id: instance_id,
            id: d.id,
            creature_id: d.creature_id,
            item_id: if(d.drop.kind == :item, do: d.drop.item_id),
            count: d.drop.count,
            quality: d.drop.quality,
            kind: d.drop.kind,
            rule: d.rule,
            state: d.state,
            members: d.members,
            age_s: div(now - d.created_at, 1000)
          }
        end
      catch
        :exit, _ -> []
      end
    end)
  end

  # ============================================================================
  # Guilds (BezgelorWorld.Guild.Manager, BezgelorDb.Guilds)
  # ============================================================================

  @doc """
  Guilds for the admin list: `opts` as `BezgelorDb.Guilds.list/1` (`:search`,
  `:type`, `:include_deleted`, `:limit`), each row with `type_name`.
  """
  @spec list_guilds(keyword()) :: [map()]
  def list_guilds(opts \\ []) do
    for row <- BezgelorDb.Guilds.list(opts), do: Map.put(row, :type_name, BezgelorWorld.Guild.Types.name(row.type))
  end

  @doc """
  One guild for the admin detail page: the running guild (roster with names and
  who is online, ranks, perks, money, influence) merged with its bank items.
  `nil` when there is no such guild; a disbanded guild comes back as
  `%{disbanded: true, ...}` with what the database still has (name, log).
  """
  @spec guild_detail(integer()) :: map() | nil
  def guild_detail(gid) do
    case BezgelorWorld.Guild.Manager.admin_guild(gid) do
      nil -> disbanded_guild(gid)
      guild -> Map.merge(guild, %{disbanded: false, bank_items: BezgelorDb.Guilds.all_bank_items(gid)})
    end
  catch
    :exit, _ -> nil
  end

  defp disbanded_guild(gid) do
    case BezgelorDb.Guilds.get(gid) do
      nil ->
        nil

      row ->
        %{
          id: row.id,
          type: row.type,
          name: row.name || row.original_name,
          disbanded: true,
          deleted_at: row.deleted_at,
          members_view: [],
          ranks: %{},
          perks: %{},
          bank_items: [],
          money: 0,
          influence: 0,
          flags: row.flags,
          leader_id: row.leader_id,
          motd: nil,
          bank_tab_names: []
        }
    end
  end

  @doc """
  What a player may see of their own guilds (the player portal): per guild its
  name, type, message of the day, their rank and the roster with ranks and who
  is online. No bank, no logs.
  """
  @spec player_guilds(integer()) :: [map()]
  def player_guilds(character_id) do
    for m <- BezgelorDb.Guilds.memberships(character_id),
        guild = guild_detail(m.guild_id),
        not guild.disbanded do
      %{
        id: guild.id,
        name: guild.name,
        type: guild.type,
        type_name: BezgelorWorld.Guild.Types.name(guild.type),
        motd: guild.motd,
        rank_name: get_in(guild.ranks, [m.rank, :name]) || "Rank #{m.rank}",
        members:
          for v <- guild.members_view do
            %{
              name: v.name,
              level: v.level,
              class: v.class,
              online: v.online,
              rank_name: get_in(guild.ranks, [v.rank, :name]) || "Rank #{v.rank}",
              leader: v.character_id == guild.leader_id
            }
          end
      }
    end
  end

  @doc "A guild's event log (`:news`, `:money`, `:repair` or `{:tab, n}`), newest first, with character names."
  @spec guild_log(integer(), atom() | tuple(), pos_integer()) :: [map()]
  def guild_log(gid, kind, limit \\ 50) do
    for e <- BezgelorDb.Guilds.events(gid, kind, limit) do
      Map.merge(Map.from_struct(e), %{character_name: log_character_name(e.character_id, e.type)})
    end
  end

  # Slot 1 of the guild news (types 0-2) is a perk or achievement id, not a character.
  defp log_character_name(id, _type) when id in [nil, 0], do: nil
  defp log_character_name(_id, type) when type in 0..2, do: nil

  defp log_character_name(id, _type) do
    case BezgelorDb.Friendships.character(id) do
      %{name: name} -> name
      _ -> nil
    end
  end

  @doc "The perks the data offers, for the GM unlock list: `[%{id, name, cost}]`."
  @spec guild_perk_catalog() :: [map()]
  def guild_perk_catalog do
    for perk <- BezgelorData.Store.guild_perks() do
      %{
        id: perk.id,
        name: BezgelorData.text_or_nil(Map.get(perk, :localizedTextIdTitle, 0)) || "Perk #{perk.id}",
        cost: Map.get(perk, :purchaseInfluenceCost, 0)
      }
    end
  end

  @doc """
  A game master's change to a guild. `action` is one of `:disband`,
  `:force_rename`, `{:rename, name}`, `{:leader, character_id}`,
  `{:kick, character_id}`, `{:influence, delta}`, `{:perk, perk_id}`,
  `{:money, copper_delta}`, `{:give, tab, item_id, count}` and `{:take, bank_item_id}`.
  `by` names the admin in the log. Returns `:ok` or `{:error, reason}`.
  """
  @spec guild_action(integer(), term(), String.t()) :: :ok | {:error, atom()}
  def guild_action(gid, action, by) do
    alias BezgelorWorld.Guild.{Bank, Manager}

    Logger.info("[Portal] #{by} runs #{inspect(action)} on guild #{gid}")
    :telemetry.execute([:bezgelor, :portal, :guild], %{count: 1}, %{guild: gid, action: action_name(action)})

    result =
      case action do
        :disband -> Manager.admin_disband(gid, by)
        :force_rename -> Manager.admin_force_rename(gid, by)
        {:rename, name} -> Manager.admin_rename(gid, name, by)
        {:leader, cid} -> Manager.admin_set_leader(gid, cid, by)
        {:kick, cid} -> Manager.admin_kick(gid, cid, by)
        {:influence, delta} -> Manager.admin_influence(gid, delta, by)
        {:perk, perk} -> Manager.admin_perk(gid, perk, by)
        bank when elem(bank, 0) in [:money, :give, :take] -> Bank.admin(gid, bank, by)
      end

    case result do
      {:error, reason} -> {:error, reason}
      _ -> :ok
    end
  catch
    :exit, _ -> {:error, :unavailable}
  end

  defp action_name(action) when is_atom(action), do: action
  defp action_name(action) when is_tuple(action), do: elem(action, 0)

  # ============================================================================
  # Group finder (BezgelorWorld.Matching.Manager)
  # ============================================================================

  @empty_matching_snapshot %{
    stats: %{entries: 0, players_queued: 0, role_checks: 0, proposals: 0, matches: 0},
    entries: [],
    role_checks: [],
    proposals: [],
    matches: [],
    average_waits: %{},
    penalties: %{}
  }

  @doc """
  The group finder's queues, role checks, proposals and matches (see
  `Matching.Manager.snapshot/0`), or an empty snapshot with zero stats when
  the manager does not answer.
  """
  @spec matching_snapshot() :: map()
  def matching_snapshot do
    case BezgelorWorld.Matching.Manager.snapshot() do
      %{stats: _} = snapshot -> with_battleground_state(snapshot)
      _ -> @empty_matching_snapshot
    end
  catch
    :exit, _ -> @empty_matching_snapshot
  end

  # A battleground's live numbers come from its zone (the finder never calls a zone): `live` on the
  # match is `Zone.PvpHooks.info/1` (state, members and teams, stats, objectives), or nil.
  defp with_battleground_state(snapshot) do
    matches =
      Enum.map(snapshot.matches, fn m ->
        live =
          with %{} <- Map.get(m, :pvp), {_, _} = key <- m.instance do
            try do
              BezgelorWorld.Zone.Instance.pvp_info(key)
            catch
              :exit, _ -> nil
            end
          else
            _ -> nil
          end

        Map.put(m, :live, live)
      end)

    %{snapshot | matches: matches}
  rescue
    _ -> snapshot
  catch
    :exit, _ -> snapshot
  end

  @doc """
  The client's group finder maps (`Matching.Data.maps/0`), each with
  `available?` (can this server run it) and `match_type_name`.
  """
  @spec matching_maps() :: [map()]
  def matching_maps do
    alias BezgelorWorld.Matching.{Data, Rules}

    for m <- Data.maps() do
      Map.merge(m, %{available?: Data.available?(m), match_type_name: Rules.match_type_name(m.match_type)})
    end
  end

  @doc """
  Put these online characters into a match for `map_id` now. `:ok`, or
  `{:error, :no_players | :refused | :unavailable}`.
  """
  @spec matching_force_match([integer()], integer()) :: :ok | {:error, atom()}
  def matching_force_match(character_ids, map_id) do
    Logger.info("[Portal] [Matching] force match of #{inspect(character_ids)} into map #{map_id}")

    :telemetry.execute([:bezgelor, :portal, :matching_force_match], %{count: length(character_ids)}, %{map_id: map_id})

    BezgelorWorld.Matching.Manager.force_match(character_ids, map_id)
  end

  @doc "Take a character out of every queue, role check and proposal."
  @spec matching_remove_player(integer()) :: :ok | {:error, atom()}
  def matching_remove_player(character_id) do
    Logger.info("[Portal] [Matching] remove character #{character_id} from the group finder")
    :telemetry.execute([:bezgelor, :portal, :matching_remove_player], %{count: 1}, %{character_id: character_id})
    BezgelorWorld.Matching.Manager.force_remove(character_id)
  end

  @doc "Close a match: everyone leaves and its instance resets. `{:error, :not_found}` for an unknown match."
  @spec matching_close_match(integer()) :: :ok | {:error, atom()}
  def matching_close_match(match_id) do
    Logger.info("[Portal] [Matching] close match #{match_id}")
    :telemetry.execute([:bezgelor, :portal, :matching_close_match], %{count: 1}, %{match_id: match_id})
    BezgelorWorld.Matching.Manager.force_close(match_id)
  end

  @doc """
  Before a restart: take every queued player out of the group finder and tell
  them (and the players in matches) to queue again when the server is back.
  Queues are in memory and a restart empties them
  (`BezgelorWorld.Matching.Manager.announce_restart/0`; the same runs when the
  world application is asked to stop). `%{queued: n, in_matches: m}`, or
  `{:error, :unavailable}`.
  """
  @spec matching_announce_restart() :: %{queued: non_neg_integer(), in_matches: non_neg_integer()} | {:error, atom()}
  def matching_announce_restart do
    Logger.info("[Portal] [Matching] restart announced to the group finder")
    :telemetry.execute([:bezgelor, :portal, :matching_announce_restart], %{count: 1}, %{})
    BezgelorWorld.Matching.Manager.announce_restart()
  end

  # ============================================================================
  # Server status
  # ============================================================================

  @doc "online_players, active_zones (zone instances running), uptime_seconds."
  @spec server_status() :: map()
  def server_status do
    %{
      online_players: online_player_count(),
      active_zones: InstanceSupervisor.instance_count(),
      uptime_seconds: uptime_seconds()
    }
  end

  defp uptime_seconds do
    {total_ms, _since_last} = :erlang.statistics(:wall_clock)
    div(total_ms, 1000)
  end

  # ============================================================================
  # The storefront (BezgelorWorld.Storefront.Admin)
  # ============================================================================

  @doc "The storefront mode, `:paid | :free` (`config :bezgelor_world, :storefront_mode`)."
  defdelegate store_mode, to: BezgelorWorld.Storefront.Admin, as: :mode

  @doc "The store's category tree."
  defdelegate store_categories, to: BezgelorWorld.Storefront.Admin, as: :categories

  @doc "Offers with their sale state; see `BezgelorWorld.Storefront.Admin.offers/1`."
  defdelegate store_offers(opts \\ []), to: BezgelorWorld.Storefront.Admin, as: :offers

  @doc "The kinds of offer."
  defdelegate store_kinds, to: BezgelorWorld.Storefront.Admin, as: :kinds

  @doc "Change an offer's sale state, prices or flags."
  defdelegate store_update_offer(offer_id, attrs, actor), to: BezgelorWorld.Storefront.Admin, as: :update_offer

  @doc "Put an offer back to the catalog defaults."
  defdelegate store_reset_offer(offer_id), to: BezgelorWorld.Storefront.Admin, as: :reset_offer

  @doc "The store's purchase log."
  defdelegate store_purchases(opts \\ []), to: BezgelorWorld.Storefront.Admin, as: :purchases

  @doc "What was spent in the store, by currency and mode."
  defdelegate store_totals, to: BezgelorWorld.Storefront.Admin, as: :totals

  @doc "An account's daily login, Cosmic Reward Points and reward tiers."
  defdelegate account_rewards(account_id), to: BezgelorWorld.Storefront.Admin
end
