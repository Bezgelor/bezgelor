defmodule BezgelorProtocol.Handler.CharacterSelectHandler do
  @moduledoc """
  Handler for ClientCharacterSelect packets.

  Validates character ownership and initiates world entry.
  Sends ServerWorldEnter with character spawn location.

  ## Flow

  1. Validate character belongs to authenticated account and to this realm
     (a character of another realm gets ServerCharacterSelectFail)
  2. Reserve the build for entry and update the character's last_online timestamp
  3. Get spawn location (saved position or default)
  4. Send ServerWorldEnter + initialization packets
  5. Client loads world and sends ClientEnteredWorld
  """

  @behaviour BezgelorProtocol.Handler
  alias BezgelorProtocol.Packets.World.{ClientCharacterSelect, ServerCharacterSelectFail}
  alias BezgelorProtocol.{Connection, MapEntry, PacketReader, PacketWriter}
  alias BezgelorDb.Characters
  alias BezgelorCore.Zone

  @compile {:no_warn_undefined, [BezgelorWorld.Instances, BezgelorWorld.Vendor]}

  require Logger

  @impl true
  def handle(payload, state) do
    reader = PacketReader.new(payload)

    case ClientCharacterSelect.read(reader) do
      {:ok, packet, _reader} ->
        select_character(packet, state)

      {:error, reason} ->
        Logger.warning("Failed to parse ClientCharacterSelect: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp select_character(packet, state) do
    account_id = state.session_data[:account_id]

    if is_nil(account_id) do
      Logger.warning("Character select attempted without authenticated account")
      {:error, :not_authenticated}
    else
      # Read the position and announce the unit id on the same side of a world change.
      Connection.with_world_lock(state.session_data, fn ->
        do_select(account_id, packet.character_id, state)
      end)
    end
  end

  defp do_select(account_id, character_id, state) do
    # A quick relog: the last session's queued writes land first (BezgelorDb.WriteBehind). While they can't, the character
    # would be read as it was before them.
    case is_integer(character_id) and BezgelorDb.WriteBehind.flush(character_id) do
      {:error, :timeout} -> refuse(state)
      _ -> select_stored(account_id, character_id, state)
    end
  end

  defp select_stored(account_id, character_id, state) do
    this_realm_id = BezgelorCore.Realm.id()

    case stored_character(account_id, character_id) do
      {:error, :unavailable} ->
        refuse(state)

      nil ->
        Logger.warning(
          "Character #{character_id} not found or doesn't belong to account #{account_id}"
        )

        {:error, :character_not_found}

      %{realm_id: realm_id} when realm_id != this_realm_id ->
        # The account's character on another realm: the realm list shows only this
        # realm's characters, so a client asking for it is not following the flow.
        Logger.warning(
          "Character #{character_id} of account #{account_id} belongs to realm #{realm_id}, " <>
            "not this realm (#{this_realm_id})"
        )

        refuse(state)

      character ->
        select_for_entry(account_id, character, state)
    end
  end

  # A database that is away is no reason to lose the connection: the player can choose again.
  defp stored_character(account_id, character_id) do
    Characters.get_character(account_id, character_id)
  rescue
    error in DBConnection.ConnectionError ->
      Logger.error("Character #{character_id} not read: #{Exception.message(error)}")
      {:error, :unavailable}
  end

  defp select_for_entry(account_id, character, state) do
    case Connection.start_ability_entry(state, character.id) do
      {:ok, state} ->
        # Rested experience earned while offline (before last_online moves on).
        character = accrue_rest(character)

        # Update last login time
        {:ok, _updated} = Characters.update_last_online(character)

        # The client starts this character with an empty buyback list; so does the server, so a
        # character never sees or buys back the sales of the one before it on this connection.
        BezgelorWorld.Vendor.reset_session()

        # Debug: log appearance data
        if character.appearance do
          Logger.debug("Character appearance visuals: #{inspect(character.appearance.visuals)}")
          Logger.debug("Character appearance bones: #{inspect(character.appearance.bones)}")
        else
          Logger.warning("Character #{character.id} has no appearance data!")
        end

        # Get spawn location. In an instanced world: back into the instance it
        # logged out in (if it still runs and may be entered), else its return
        # location (BezgelorWorld.Instances).
        {spawn, session_changes} = BezgelorWorld.Instances.login_spawn(character, Zone.spawn_location(character))
        state = %{state | session_data: Map.merge(state.session_data, session_changes)}

        # NexusForever Player.OnAddToMap (the same packets go out on every
        # teleport): ServerChangeWorld, the player's entity, ServerPlayerCreate, ...
        {packets, state} = MapEntry.add_to_map(state, character, spawn)
        Connection.track_map_entry(:selection, state.session_data)

        # Set character metadata for log tracing
        Logger.metadata(char: character.name, character_id: character.id)

        Logger.info(
          "Account #{account_id} entering world with character '#{character.name}' (ID: #{character.id})"
        )

        # The player joins its zone instance at world entry (WorldEntryHandler),
        # once the client has loaded the world.
        {:reply_multi_world_encrypted, packets, state}

      {:error, _} ->
        refuse(state)
    end
  end

  # ServerCharacterSelectFail (Failed); the connection stays open on the character select.
  defp refuse(state) do
    {:ok, writer} = ServerCharacterSelectFail.write(ServerCharacterSelectFail.failed(), PacketWriter.new())
    {:reply_world_encrypted, :server_character_select_fail, PacketWriter.to_binary(writer), state}
  end

  defp accrue_rest(character) do
    pool = character.rest_bonus_xp || 0

    accrued =
      BezgelorProtocol.RestedXp.accrue(
        pool,
        character.level || 1,
        BezgelorProtocol.RestedXp.offline_seconds(character)
      )

    rest = pool + BezgelorProtocol.RestedXp.allowed(accrued - pool, :offline, character)

    if rest != pool do
      :ok = Characters.set_experience(character.id, character.total_xp || 0, character.level || 1, rest)
      Logger.info("Character #{character.id} rested: #{pool} -> #{rest} rest experience")
    end

    %{character | rest_bonus_xp: rest}
  rescue
    error ->
      Logger.error("Character #{character.id} rest experience not saved: #{Exception.message(error)}")
      character
  end
end
