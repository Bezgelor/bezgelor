defmodule BezgelorProtocol.Handler.WorldEntryHandler do
  @moduledoc """
  ClientEnteredWorld: the client has loaded the world it was sent by
  ServerChangeWorld (`BezgelorProtocol.MapEntry`, at login and on every
  teleport) and the player joins it (NexusForever `Player.OnEnteredWorld`).

  This is the one world-entry path, and it is idempotent: it runs at login, after
  every teleport that rebuilds the map (within a world, across worlds, into and
  out of instances). A duplicate ClientEnteredWorld for a map already joined is
  ignored:

  1. Check the selection or transfer and the identity of the ready zone.
  2. For a login the connection checks the ready zone and tracker, then
     retires any visit in another zone before loading quests. The zone takes
     the unit and redirects progression before its entry hooks.
  3. Register the session and send the inbox and login notices. A transfer
     already owns the visit and updates its session before joining the zone.
  4. Tell `BezgelorWorld.Instances` the player is inside (occupancy, unload).
  5. Creatures around, the quest log and any transfer action set change, then
     ServerPlayerEnteredWorld (dismisses the loading screen). The player's own
     ServerEntityCreate went out with the map entry (NF `AddVisible(self)` in
     `OnAddToMap`) and is not repeated.
  """

  @behaviour BezgelorProtocol.Handler
  @compile {:no_warn_undefined,
            [
              BezgelorWorld.Zone.PlayerQuests,
              BezgelorWorld.Quest.QuestLog,
              BezgelorWorld.Quest.Abilities,
              BezgelorWorld.Mail.Service,
              BezgelorWorld.Guild.Manager,
              BezgelorWorld.Marketplace,
              BezgelorWorld.Marketplace.Notifier,
              BezgelorWorld.LiveEvents,
              BezgelorWorld.Notices,
              BezgelorWorld.Progress,
              BezgelorWorld.WorldManager,
              BezgelorWorld.Instances,
              BezgelorWorld.Zone.Instance,
              BezgelorWorld.Zone.InstanceSupervisor
            ]}

  alias BezgelorProtocol.Packets.World.{ServerPlayerEnteredWorld, ServerSpecChanged}

  alias BezgelorWorld.Zone.PlayerQuests

  alias BezgelorProtocol.{Connection, PacketWriter, Teleport}
  alias BezgelorCore.Entity
  alias BezgelorWorld.Progress
  alias BezgelorWorld.WorldManager
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance
  alias BezgelorWorld.Zone.InstanceSupervisor

  require Logger

  # By then the entry's packets are out.
  @collect_garbage_after_ms 2_000

  @impl true
  def handle(_payload, state) do
    # Direct callers wait outside the account lock too. The wire handler uses
    # its asynchronous watch instead, including on a deferred entry.
    case destination(state) do
      {:ok, _key, zone} ->
        ZoneInstance.await_loaded(zone)
        admit(state, {:ok, zone})

      result ->
        admit(state, result)
    end
  end

  @doc "Start the destination and monitor the exact zone that will answer."
  @spec watch_zone_load(map()) ::
          {:ok, {integer(), integer()}, pid(), reference()} | :skip | {:error, term()}
  def watch_zone_load(state) do
    with {:ok, key, zone} <- destination(state) do
      {:ok, key, zone, ZoneInstance.notify_loaded(zone)}
    end
  end

  defp destination(%{session_data: session} = state) do
    ref = session[:map_entry_ref]

    if is_nil(session[:character]) or Connection.ability_entry_expired?(state) or
         (is_reference(ref) and ref == session[:entered_map_entry_ref]) do
      :skip
    else
      key = zone_key(session)
      case start_zone(key) do
        {:ok, pid} when is_pid(pid) -> {:ok, key, pid}
        {:ok, nil} -> {:error, :instance_not_found}
        {:error, _} = error -> error
      end
    end
  end

  defp zone_key(session) do
    place = session[:spawn_location] || session[:character]
    {place.world_id, session[:instance_id] || 1}
  end

  defp start_zone({world_id, 1}), do: InstanceSupervisor.get_or_start_instance(world_id, 1)
  defp start_zone(zone_key), do: BezgelorWorld.Instances.ensure_running(zone_key)

  @doc "Check ownership and admit only to the zone that reported ready."
  def admit(state, result) do
    Connection.with_world_lock(state.session_data, fn -> enter_world(state, result) end)
  end

  defp enter_world(state, result) do
    character = state.session_data[:character]
    map_entry_ref = state.session_data[:map_entry_ref]

    cond do
      is_nil(character) ->
        Logger.warning("ClientEnteredWorld received without character selected")
        {:error, :no_character_selected}

      Connection.ability_entry_expired?(state) ->
        {:error, :ability_entry_expired}

      is_reference(map_entry_ref) and map_entry_ref == state.session_data[:entered_map_entry_ref] ->
        {:reply_multi_world_encrypted, [], state}

      # The id announced by MapEntry also has to match at initial login:
      # the previous connection may have changed worlds while this one loaded.
      state.session_data[:player_guid] != BezgelorCore.EntityId.player(character.id) ->
        {:error, :stale_transfer}

      not current_transfer?(state.session_data, character.id) ->
        {:error, :stale_transfer}

      # The ownership call can outlive the timer, even with its message queued.
      Connection.ability_entry_expired?(state) ->
        {:error, :ability_entry_expired}

      true ->
        enter_destination(state, zone_key(state.session_data), result)
    end
  end

  # Check before replacing a visit. The PID, never the key, is also the target
  # of the entry call if the zone stops after this check.
  defp enter_destination(state, key, {:ok, zone}) when is_pid(zone) do
    with [{^zone, count}] when is_integer(count) <-
           Registry.lookup(BezgelorWorld.ZoneRegistry, key),
         true <- Process.alive?(zone) do
      spawn_player(state.session_data.character, state, key, zone)
    else
      _ -> unavailable(state, key)
    end
  end

  # The client asks once and waits: it is told, and a new login tries again.
  defp enter_destination(state, {world_id, 1} = key, {:error, reason}) do
    Logger.error("Could not start world #{world_id}: #{inspect(reason)}")
    unavailable(state, key)
  end

  defp enter_destination(state, key, _result), do: unavailable(state, key)

  # What is saved of the player could not be read, or the zone did not answer in time (it may still let the unit in,
  # which then goes with the connection). The way out of an instance would ask the same database.
  @no_answer [:unavailable, :progress_unread, :timeout]

  defp unavailable(state, key, reason \\ :zone_not_loaded)

  defp unavailable(%{session_data: %{pending_teleport: %{}}} = state, {_, id} = key, reason)
       when id != 1 and reason not in @no_answer do
    failed_instance_entry(state, key)
  end

  defp unavailable(state, key, reason) do
    Logger.warning("Could not admit the player to zone instance #{inspect(key)}: #{inspect(reason)}")
    # Encrypted packet wrappers can consume a handler error. End the loading
    # connection through its normal cleanup even for an immediate answer.
    send(self(), {:disconnect, :zone_not_loaded})
    # A second ClientEnteredWorld that is already waiting does not enter again.
    {:ok, put_in(state.session_data[:entered_map_entry_ref], state.session_data[:map_entry_ref])}
  end

  # A late ClientEnteredWorld cannot take over a replacement session or its unit.
  defp current_transfer?(%{pending_teleport: %{} = pending} = session, id) do
    pending[:owner] == {id, session[:map_entry_ref]} and
      Connection.owns_world_session?(session)
  end

  # A second world change can restore the wire GUID. Only the original
  # selection, still held by this connection, can admit the login.
  defp current_transfer?(session, _id), do: WorldManager.owns_entry?(:selection, session)

  defp spawn_player(character, state, zone_key, zone) do
    session = state.session_data
    # A login (not a teleport's re-entry): mail chime, zone scripts' on_login
    # (NF Player.OnLogin when PreviousMap is null).
    login? = is_nil(session[:pending_teleport])

    # Where the map entry put the player (MapEntry's spawn), or the stored location.
    spawn_location = session[:spawn_location]

    spawn =
      if spawn_location do
        %{position: spawn_location.position, rotation: spawn_location.rotation}
      else
        %{
          position:
            {character.location_x || 0.0, character.location_y || 0.0,
             character.location_z || 0.0},
          rotation:
            {character.rotation_x || 0.0, character.rotation_y || 0.0,
             character.rotation_z || 0.0}
        }
      end

    guid = session.player_guid

    entity =
      character
      |> Entity.from_character(guid)
      |> Map.merge(%{position: spawn.position, rotation: spawn.rotation})

    zone_id = if spawn_location, do: spawn_location.zone_id, else: character.world_zone_id

    # The zone needs the WorldZone for path episodes. After a teleport to
    # coordinates it is 0 until the end of the entry, when the zone the client
    # named in ClientEnteredWorld is entered (WorldZone.arrived/2).
    character =
      if is_integer(zone_id) and is_map_key(character, :world_zone_id),
        do: %{character | world_zone_id: zone_id},
        else: character

    # `:arriving`: the client has only just loaded (BezgelorWorld.Zone.Arrival).
    # `:daily_seed`: the number its client drew the day's rotating quests from (QuestLog.seed/2).
    # `:live_plugs`: the live events' plugs the map entry sent (BezgelorWorld.Zone.LiveEventPlugs).
    character =
      Map.merge(character, %{
        login: login?,
        arriving: true,
        daily_seed: session[:daily_seed],
        live_plugs: session[:live_plugs]
      })

    # Read by each try to enter (`Zone.Stored.arrive/2`), once the database answers.
    spell_state = fn -> entry_spell_state(session, login?) end
    pending = session[:pending_communicator] || []

    if login? do
      # Keep the selection, its timer and build claim until the pinned zone
      # takes the login. A refusal leaves only a selection to clean up.
      character = Map.put(character, :login_calls, pending)

      case ZoneInstance.login(zone, zone_key, entity, character, session, spell_state) do
        {:ok, quest_count, packets} ->
          replace_visit(session)
          if session[:deferred_inventory], do: BezgelorDb.Inventory.seed_session(character.id)
          BezgelorWorld.Instances.login_admitted(session)
          state = publish_entry(state, zone_key, entity, zone_id, quest_count, true)
          complete_entry(state, zone, packets, true)

        {:error, reason} ->
          unavailable(state, zone_key, reason)
      end
    else
      # A transfer has already left its old map and owns the new visit.
      leave_other_zone(session[:zone_key], zone_key, guid)

      case PlayerQuests.load_stored(session.character, pending) do
        {:ok, read} -> enter_from_transfer(state, {zone_key, zone, zone_id}, {entity, character, spell_state}, read)
        {:error, :unavailable} -> turned_away(state, zone_key, :unavailable)
      end
    end
  end

  # Not let in: without a world and a unit there is no position to save as the connection ends. The place kept in an
  # instance goes with the logout.
  defp turned_away(state, zone_key, reason) do
    session = state.session_data |> Map.drop([:world_id, :entity]) |> Map.put(:zone_key, zone_key)
    unavailable(%{state | session_data: session}, zone_key, reason)
  end

  defp enter_from_transfer(state, {zone_key, zone, zone_id}, {entity, character, spell_state}, {log, changes}) do
    session = state.session_data

    # The tracker of the login lives on; only one that ended has to read the progress again.
    case Progress.start_tracker(self(), session.character) do
      {:error, :unavailable} -> turned_away(state, zone_key, :unavailable)
      _ -> enter_with_progress(state, {zone_key, zone, zone_id}, {entity, character, spell_state}, {log, changes})
    end
  end

  defp enter_with_progress(state, {zone_key, zone, zone_id}, {entity, character, spell_state}, {log, changes}) do
    session = state.session_data
    packets = changes ++ BezgelorWorld.Quest.Abilities.entry_packets(log)
    Progress.send_initial(character.id)
    state = publish_entry(state, zone_key, entity, zone_id, map_size(log.quests), false)
    state = update_in(state.session_data, &Map.delete(&1, :pending_communicator))

    case enter_zone(zone, zone_key, entity, character, spell_state, session.map_entry_ref) do
      :ok ->
        spec = transfer_spec_packets(session.pending_teleport, Map.get(character, :active_spec))
        complete_entry(state, zone, packets ++ spec, false)

      {:error, :instance_not_found} when elem(zone_key, 1) != 1 ->
        failed_instance_entry(state, zone_key)

      {:error, reason} ->
        turned_away(state, zone_key, reason)
    end
  end

  defp publish_entry(state, {world_id, instance_id} = zone_key, entity, zone_id, quest_count, login?) do
    # A zone starts without the player's StateFlags: the connection tells it what it last heard
    # of the client with the next movement packet (`EntityCommandHandler`).
    session = Map.delete(state.session_data, :zone_move_state)
    character = session.character
    account_id = session.account_id
    guid = entity.guid

    state = %{
      state
      | session_data:
          Map.merge(session, %{
            entity_guid: guid,
            entity: entity,
            in_world: true,
            zone_id: zone_id,
            # The zone is the spawn's, not a client report (BezgelorProtocol.WorldZone).
            zone_reported: false,
            zone_interior: false,
            zone_waiting: nil,
            world_id: world_id,
            instance_id: instance_id,
            zone_key: zone_key,
            # The movement check starts afresh; the new zone reports the speed properties.
            move_check: nil,
            zone_probe: nil,
            move_speed_multiplier: nil,
            mount_speed_multiplier: nil,
            world_entered_at: if(login?, do: System.monotonic_time(:second), else: session[:world_entered_at])
          })
    }

    # Its time played is counted from here (/played).
    state = update_in(state.session_data, &BezgelorProtocol.PlayedTime.start/1)

    Logger.info(
      "Player '#{character.name}' (GUID: #{guid}, Level: #{character.level}) entered world " <>
        "zone_id=#{zone_id} world_id=#{world_id} instance=#{instance_id} at #{inspect(entity.position)} " <>
        "with #{quest_count} quests#{if login?, do: "", else: " (re-entry)"}"
    )

    if login?,
      do:
        Bezgelor.Events.emit(:session_world_entered, %{
          account_id: account_id,
          character_id: character.id,
          world_id: world_id,
          world_zone_id: zone_id,
          instance_id: instance_id,
          level: character.level
        })

    # WorldManager's session (replaced on re-entry) for chat, whispers and the portal.
    WorldManager.register_session(account_id, character.id, character.name, self())
    WorldManager.set_entity_guid(account_id, guid)
    WorldManager.update_session_zone(account_id, world_id, instance_id)
    unless login?, do: Progress.attach_zone(character.id, zone_key, guid)

    # The inbox: all of it at login, again (no chime) on re-entry.
    BezgelorWorld.Mail.Service.login(character.id, self())
    # The player's guilds, circles and bank access (a re-entry on the same connection sends nothing).
    BezgelorWorld.Guild.Manager.login(character, self())
    # An exchange switched off by staff stays off for whoever logs in after it.
    for packet <- BezgelorWorld.Marketplace.login_packets(), do: BezgelorWorld.Marketplace.Notifier.transmit(self(), packet)
    # Login notices (chat lines, a window): a few seconds later, once the client's UI is up.
    if login?, do: BezgelorWorld.Notices.login(account_id, character.id, self())
    # The live events (holidays) that are on, for the client's event list.
    if login?, do: BezgelorWorld.LiveEvents.login(self())

    state
  end

  defp complete_entry(state, zone, packets, login?) do
    session = state.session_data
    state = Connection.finish_ability_entry(state)
    state = update_in(state.session_data, &Map.drop(&1, [:pending_communicator, :deferred_inventory]))
    admitted(session, session.zone_key, session.entity_guid, login?)
    state = put_in(state.session_data[:entered_map_entry_ref], session.map_entry_ref)
    # From here the connection ends with a zone that fails (Connection.watch_zone/2).
    state = Connection.watch_zone(state, zone)

    # A camera that a fall has left behind follows the player again.
    {camera, session_data} = BezgelorProtocol.FixedCamera.arrived(state.session_data, login?)
    state = %{state | session_data: session_data}
    finish_entry(clear_transfer(state), zone, session.entity.position, packets ++ camera)
  end

  # No unit took the spells. Keep the transfer and its reservation until the
  # queued return, without reading a replacement's view or leaving a unit there.
  defp failed_instance_entry(state, key) do
    session = state.session_data
    ref = session.map_entry_ref
    send(self(), {:failed_instance_entry, session.character_id, ref})

    # The return verifies the GUID announced by MapEntry. There is no world
    # to transfer out of, or position to save if the client closes meanwhile.
    session =
      session
      |> Map.drop([:world_id, :entity])
      |> Map.merge(%{entity_guid: session.player_guid, zone_key: key, entered_map_entry_ref: ref})

    packets = [{:server_player_entered_world, encode(%ServerPlayerEnteredWorld{})}]
    {:reply_multi_world_encrypted, packets, %{state | session_data: session}}
  end

  defp finish_entry(state, zone, position, packets) do
    zone_id = state.session_data.zone_id

    # The zone the map puts the player in (a teleport to coordinates knows none): it
    # enters it now that it is in the zone instance (BezgelorProtocol.WorldZone).
    # A world without a zone map (an instance): the zone it arrives in (BezgelorProtocol.WorldZone.arrived/2).
    # The zone rings its server-started calls on entry (`entry_complete/1`): like after an in-world
    # teleport they wait until the client reports its zone, or `HeldCalls.hold_ms/0` has passed. Sent
    # while the client was still settling in, a call ran the Datachron's handler past the client's limit
    # ("Lua event handler has exceeded 6090 ms", 1.2.1).
    state =
      state
      |> then(
        &update_in(&1.session_data, fn s ->
          BezgelorProtocol.HeldCalls.start(Map.put(s, :entered_at_entry, false))
        end)
      )
      |> BezgelorProtocol.WorldZone.moved(position)
      |> BezgelorProtocol.WorldZone.arrived(zone_id)
      |> BezgelorProtocol.WorldZone.entry_complete()

    # 5. Creatures near the player; registers this connection's visible set so
    # later movement updates and creature movement stay in sync (CreatureView).
    {creature_packets, session_data} =
      BezgelorProtocol.CreatureView.enter_world(state.session_data, zone, position)

    state = %{state | session_data: session_data}

    Logger.debug(
      "Sending #{length(creature_packets)} creature entity packets to player at #{inspect(position)}"
    )

    # The line of a wake at a Holo-Crypt or a Recall, behind it: the player's unit is in the new world.
    {voice, session_data} = BezgelorProtocol.ArrivalVoice.entered(state.session_data)
    state = %{state | session_data: session_data}

    # Dismiss loading after the creatures, quest and action set packets. The zone's
    # map scripts (BezgelorWorld.Scripts) send the entry cinematics right after.
    final_packets =
      creature_packets ++
        packets ++
        [{:server_player_entered_world, encode(%ServerPlayerEnteredWorld{})}] ++ voice

    # What the login built is garbage once these packets are out (Connection, :collect_garbage).
    Process.send_after(self(), :collect_garbage, @collect_garbage_after_ms)

    {:reply_multi_world_encrypted, final_packets, state}
  end

  defp clear_transfer(state),
    do: update_in(state.session_data, &Map.drop(&1, [:pending_teleport, :carried_cooldowns]))

  defp admitted(session, zone_key, guid, login?) do
    # The movement mode the client reported (it does so once, with its combat
    # options): the new zone needs it for Sprint mode (Zone.Mobility).
    with mode when is_integer(mode) <- session[:move_speed_mode],
         do: ZoneInstance.mobility(zone_key, guid, {:move_speed, mode})

    # 4. Occupancy of an instanced world (unload timer, group checks, resets).
    BezgelorWorld.Instances.entered(zone_key, session.character.id, self())

    # A vanity pet summoned before a teleport is summoned again here (NexusForever
    # Player.OnAddToMap with PendingTeleport.VanityPetId).
    with creature_id when is_integer(creature_id) <- session[:vanity_pet],
         false <- login? do
      ZoneInstance.summon_vanity_pet(zone_key, guid, creature_id)
    end

    with %{} = place <- session[:translocate],
         false <- login? do
      ZoneInstance.translocate_place(zone_key, guid, place)
    end
  end

  # The transfer's bars are already loaded, but it skips ServerPlayerCreate.
  # Tell the client if the destination restored a different effective set.
  defp transfer_spec_packets(%{previous_spec: previous}, active)
       when is_integer(active) and active != previous,
       do: [{:server_spec_changed, encode(%ServerSpecChanged{action_set_index: active})}]

  defp transfer_spec_packets(_pending, _active), do: []

  # A fresh connection has no previous zone of its own. The same character
  # can still be in an instance when its login selects the open-world return.
  defp replace_visit(session) do
    case WorldManager.track_entry(:visit, session) do
      {:replaced, key, pid, _ref} ->
        # The old zone acknowledged retirement or stopped before admission.
        BezgelorWorld.Instances.replaced(key, session.character_id, pid)

      :ok ->
        :ok
    end
  end

  # The connection is still in another zone instance: leave it. Same instance:
  # the zone replaces the registration itself (Zone.Instance.enter/7).
  defp leave_other_zone(nil, _zone_key, _guid), do: :ok
  defp leave_other_zone(zone_key, zone_key, _guid), do: :ok

  defp leave_other_zone(previous_zone, _zone_key, guid) do
    ZoneInstance.leave(previous_zone, guid)
  catch
    :exit, _ -> :ok
  end

  # A login brings the persistent buffs of the last logout, as they were written down (`:stored_buffs`). So does a change
  # of world when the zone left behind did not say which there are.
  defp entry_spell_state(session, login?) do
    rented = BezgelorProtocol.AbilityPackets.rented_mounts(session[:mount_abilities] || [])
    state = session |> Teleport.carried_spell_state() |> Map.put(:rented_mounts, rented)

    if login? or state.buffs_unread,
      do: Map.put(state, :stored_buffs, stored_buffs(session.character.id)),
      else: state
  end

  defp stored_buffs(character_id) do
    BezgelorDb.CharacterBuffs.get(character_id)
  rescue
    error ->
      Logger.error("Reading the buffs of the last logout failed: #{Exception.message(error)}")
      # Not "none": the next write would take them out of the table.
      :unread
  end

  defp enter_zone(zone, {world_id, instance_id}, entity, character, spell_state, map_entry_ref) do
    ZoneInstance.arrive(zone, entity, character, self(), %{}, map_entry_ref, spell_state)
  catch
    # A reset or shutdown can still stop this exact PID during admission.
    :exit, {reason, _call} when reason in [:shutdown, :noproc, :normal, :killed] ->
      Logger.warning("Zone instance #{world_id}/#{instance_id} stopped while a player entered it")
      {:error, :instance_not_found}

    :exit, {:timeout, _call} ->
      Logger.warning("Zone instance #{world_id}/#{instance_id} did not answer in time as a player entered it")
      {:error, :timeout}
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
