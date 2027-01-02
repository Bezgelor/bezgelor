defmodule BezgelorProtocol.Handler.CharacterCreateHandler do
  @moduledoc """
  Handler for ClientCharacterCreate packets.

  Validates character creation parameters and creates the character
  in the database.

  ## Overview

  The client sends a CharacterCreationId which references the CharacterCreation
  game table. This table contains the race, class, sex, faction, and starting
  items for the character template. Customizations are applied on top.

  ## Validation

  - Name format (3-30 characters, alphanumeric + spaces; the space counts)
  - Name availability (case-insensitive)
  - Valid character creation template
  - Character slots: the account's slots as the client counts them (the base 2 plus the
    BaseCharacterSlots entitlement, `CharacterListHandler.account_slots/1`; 14 for a
    Signature account), against the characters on this realm (the ones the client lists)
  """

  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.Packets.World.{
    ClientCharacterCreate,
    ServerCharacterCreate
  }

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorData.{RandomStats, Store}
  alias BezgelorDb.{Characters, Inventory}
  alias BezgelorCore.Zone
  alias BezgelorProtocol.{CreationStart, Customization}
  alias BezgelorProtocol.Handler.CharacterListHandler

  require Logger

  # Character name validation: letters, numbers, spaces, apostrophes
  # Must start with a letter, no consecutive spaces
  @name_regex ~r/^[A-Za-z][A-Za-z0-9' ]*$/

  # Customization limits to prevent abuse
  # At most 15 pairs (ServerCharacterList.max_look_pairs/0); the creation screen sends far fewer.
  @max_customization_count BezgelorProtocol.Packets.World.ServerCharacterList.max_look_pairs()
  @max_bone_count 200
  @max_bone_value 10.0
  @min_bone_value -10.0

  # Starting items left out: the Veteran's Utility Crate of the Level 50 rows. No client table says what it holds and
  # the server has no contents for it, so it would never open.
  @no_contents [91_208]

  @impl true
  def handle(payload, state) do
    reader = PacketReader.new(payload)

    case ClientCharacterCreate.read(reader) do
      {:ok, packet, _reader} ->
        create_character(packet, state)

      {:error, reason} ->
        Logger.warning("Failed to parse ClientCharacterCreate: #{inspect(reason)}")
        reply(ServerCharacterCreate.failure(:server_error), state)
    end
  end

  defp create_character(packet, state) do
    case state.session_data[:account_id] do
      nil ->
        Logger.warning("Character create attempted without authenticated account")
        reply(ServerCharacterCreate.failure(:server_error), state)

      account_id ->
        case create(account_id, packet) do
          {:ok, character} -> reply(ServerCharacterCreate.success(character.id, character.world_id), state)
          {:error, reason} -> reply(ServerCharacterCreate.failure(reason), state)
        end
    end
  end

  defp reply(response, state),
    do: {:reply_world_encrypted, :server_character_create, encode_packet(response), state}

  @doc """
  Creates a character for an account from a creation request: the checks, the row's start, the
  appearance, the starting gear. `{:error, reason}` is a ServerCharacterCreate failure. Used by
  the client's request and by `BezgelorProtocol.StarterCharacters`.
  """
  @spec create(integer(), ClientCharacterCreate.t()) ::
          {:ok, BezgelorDb.Schema.Character.t()} | {:error, atom()}
  def create(account_id, %ClientCharacterCreate{} = packet) do
    cond do
      not valid_name?(packet.name) ->
        Logger.debug("Invalid character name rejected: #{inspect(packet.name)}")
        {:error, :invalid_name}

      not valid_customization?(packet) ->
        Logger.warning("Invalid customization data rejected: labels=#{length(packet.labels)}, bones=#{length(packet.bones)}")
        {:error, :server_error}

      true ->
        do_create(account_id, packet)
    end
  end

  @doc """
  Is this a name a character may be given? The rule of character creation; a rename
  (`BezgelorWorld.Handler.CharacterRenameHandler`) asks the same.
  """
  @spec valid_name?(term()) :: boolean()
  def valid_name?(name) when is_binary(name) do
    len = String.length(name)
    trimmed = String.trim(name)

    len in BezgelorDb.Schema.Character.name_length_range() and
      trimmed == name and
      not String.contains?(name, "  ") and
      Regex.match?(@name_regex, name)
  end

  def valid_name?(_), do: false

  # Validate customization data to prevent abuse
  defp valid_customization?(packet) do
    labels_count = length(packet.labels)
    values_count = length(packet.values)
    bones_count = length(packet.bones)

    # Labels and values must match in count
    labels_count == values_count and
      # Limit customization count to prevent abuse
      labels_count <= @max_customization_count and
      # Limit bone count
      bones_count <= @max_bone_count and
      # Validate bone values are within reasonable range
      Enum.all?(packet.bones, &valid_bone_value?/1)
  end

  # Validate bone value is within acceptable range
  defp valid_bone_value?(bone) when is_float(bone) do
    bone >= @min_bone_value and bone <= @max_bone_value
  end

  defp valid_bone_value?(_), do: false

  defp do_create(account_id, packet) do
    # Look up the character creation template
    case Store.get_character_creation(packet.character_creation_id) do
      {:ok, creation_entry} ->
        create_from_template(account_id, packet, creation_entry)

      :error ->
        Logger.warning("Invalid character creation ID: #{packet.character_creation_id}")
        {:error, :server_error}
    end
  end

  defp create_from_template(account_id, packet, creation_entry) do
    # Extract race, class, sex, faction from the creation template
    # The JSON uses string keys like "raceId", "classId", etc.
    race = Map.get(creation_entry, "raceId") || Map.get(creation_entry, :raceId)
    class = Map.get(creation_entry, "classId") || Map.get(creation_entry, :classId)
    sex = Map.get(creation_entry, "sex") || Map.get(creation_entry, :sex)
    faction_id = Map.get(creation_entry, "factionId") || Map.get(creation_entry, :factionId)

    # Get creation start type (0=Arkship, 3=Nexus/Veteran, 4=PreTutorial/Novice, 5=Level50)
    creation_start =
      Map.get(creation_entry, "characterCreationStartEnum") ||
        Map.get(creation_entry, :characterCreationStartEnum) ||
        4

    slots = CharacterListHandler.account_slots(account_id)

    with :ok <- check_slots(account_id, slots),
         :ok <- CreationStart.reserve(creation_entry, account_id) do
      create_with_start(account_id, packet, creation_entry, race, class, sex, faction_id, creation_start, slots)
    else

      {:error, reason} ->
        Logger.warning(
          "[CharacterCreate] Account #{account_id}: creation #{packet.character_creation_id} refused (#{reason})"
        )

        {:error, reason}
    end
  end

  # The account's slots as the client counts them (CharacterListHandler.account_slots/1),
  # against the characters it is shown: the realm's.
  defp check_slots(account_id, slots) do
    if Characters.count_characters(account_id, BezgelorCore.Realm.id()) >= slots,
      do: {:error, :max_characters},
      else: :ok
  end

  defp create_with_start(account_id, packet, creation_entry, race, class, sex, faction_id, creation_start, slots) do
    # The start type's location (the Veteran start depends on the race) and the
    # template's experience (Veteran rows carry level 3's, Level 50 rows level 50's).
    spawn = Zone.starting_location(creation_start, faction_id, race)
    total_xp = CreationStart.experience(creation_entry)
    level = CreationStart.level_for_xp(total_xp)

    # Get current realm ID
    realm_id = BezgelorCore.Realm.id()

    Logger.debug(
      "Creating character from template: race=#{race}, class=#{class}, sex=#{sex}, " <>
        "faction=#{faction_id}, creation_start=#{creation_start}, world_id=#{spawn.world_id}, realm_id=#{realm_id}"
    )

    character_attrs = %{
      name: packet.name,
      sex: sex,
      race: race,
      class: class,
      faction_id: faction_id,
      realm_id: realm_id,
      world_id: spawn.world_id,
      world_zone_id: spawn.zone_id,
      location_x: elem(spawn.position, 0),
      location_y: elem(spawn.position, 1),
      location_z: elem(spawn.position, 2),
      rotation_x: elem(spawn.rotation, 0),
      rotation_y: elem(spawn.rotation, 1),
      rotation_z: elem(spawn.rotation, 2),
      active_path: packet.path,
      level: level,
      total_xp: total_xp
    }

    # Only the labels of the race, sex and faction's index are stored (the client sends no
    # other), and a value the race and sex cannot wear would leave its body slots out
    # (BezgelorProtocol.Customization): keep a value they can.
    index = Customization.index(race, sex, faction_id)
    packet = keep_index_labels(packet, index, account_id)
    packet = keep_wearable_values(packet, index, account_id)

    # Convert customization data
    customization_attrs = ClientCharacterCreate.customization_to_map(packet)

    # Compute appearance visuals from labels/values using CharacterCustomization table
    # This converts the customization options to actual body slot/displayId pairs
    visuals = Customization.visuals(index, packet.labels, packet.values)
    customization_attrs = Map.put(customization_attrs, :visuals, visuals)

    result = Characters.create_character(account_id, character_attrs, customization_attrs, max_characters: slots)
    if not match?({:ok, _}, result), do: CreationStart.refund(creation_entry, account_id)

    case result do
      {:ok, character} ->
        Logger.info("Created character '#{character.name}' (ID: #{character.id}) for account #{account_id} in world #{character.world_id}")

        Bezgelor.Events.emit(:character_created, %{
          account_id: account_id,
          character_id: character.id,
          name: character.name,
          race: race,
          class: class,
          sex: sex,
          faction: faction_id,
          path: packet.path,
          world_id: character.world_id
        })

        # Initialize inventory bags and add starting gear
        Inventory.init_bags(character.id)
        add_starting_gear(character.id, creation_entry)

        Logger.info(
          "[CharacterCreate] #{character.name}: start #{CreationStart.name(creation_start)}, level #{level}, world #{spawn.world_id}"
        )

        :telemetry.execute([:bezgelor, :character, :created], %{count: 1}, %{
          start: CreationStart.name(creation_start),
          faction: faction_id,
          race: race,
          level: level
        })

        {:ok, character}

      {:error, reason} when reason in [:name_taken, :invalid_name, :max_characters, :invalid_faction] ->
        {:error, reason}

      {:error, reason} ->
        Logger.error("Character creation failed: #{inspect(reason)}")
        {:error, :server_error}
    end
  end

  defp encode_packet(%ServerCharacterCreate{} = packet) do
    writer = PacketWriter.new()
    {:ok, writer} = ServerCharacterCreate.write(packet, writer)
    PacketWriter.to_binary(writer)
  end

  defp keep_index_labels(%{labels: labels, values: values} = packet, index, account_id)
       when length(labels) == length(values) do
    case Customization.index_labels(index, labels, values) do
      {_labels, _values, []} ->
        packet

      {kept_labels, kept_values, left_out} ->
        Logger.info(
          "[CharacterCreate] Account #{account_id}: labels outside the index left out: " <>
            inspect(left_out)
        )

        %{packet | labels: kept_labels, values: kept_values}
    end
  end

  defp keep_index_labels(packet, _index, _account_id), do: packet

  defp keep_wearable_values(packet, index, account_id) do
    case Customization.normalize(index, packet.labels, packet.values) do
      {_values, []} ->
        packet

      {values, fixes} ->
        Logger.info(
          "[CharacterCreate] Account #{account_id}: values no row names replaced " <>
            "(label, sent, kept): #{inspect(fixes)}"
        )

        %{packet | values: values}
    end
  end

  # Add starting gear from the character creation template
  defp add_starting_gear(character_id, creation_entry) do
    # CharacterCreation has itemId0 through itemId015
    item_keys = for i <- 0..15, do: item_key(i)

    item_keys
    |> Enum.map(fn key -> get_item_id(creation_entry, key) end)
    |> Enum.filter(&(&1 > 0 and &1 not in @no_contents))
    |> Enum.reduce(MapSet.new(), fn item_id, used ->
      add_starting_item(character_id, item_id, used)
    end)
  end

  # Generate the key for itemId fields (itemId0, itemId01, itemId02, etc.)
  defp item_key(0), do: "itemId0"
  defp item_key(n) when n < 10, do: "itemId0#{n}"
  defp item_key(n), do: "itemId0#{n}"

  defp get_item_id(entry, key) do
    Map.get(entry, key) || Map.get(entry, String.to_atom(key)) || 0
  end

  # Equip a starting item at the first free EquippedItem index its ItemSlot
  # allows (NexusForever Inventory(owner, CharacterCreationEntry) -> ItemCreate
  # -> Bag.GetFirstAvailableBagIndex(ItemSlot)); one that fits none goes to the
  # bags, as in NexusForever (the Veteran rows' Protostar's Revolutionary
  # Rucksack 1). Returns the used indexes.
  defp add_starting_item(character_id, item_id, used) do
    index =
      (Store.get_item_slot(item_id) || 0)
      |> BezgelorProtocol.EquippedSlot.indexes()
      |> Enum.find(&(&1 not in used))

    max_stack =
      case Store.get(:items, item_id) do
        {:ok, item} -> max(Map.get(item, :max_stack_count) || 1, 1)
        :error -> 1
      end

    if index do
      attrs =
        Map.merge(RandomStats.new_item(item_id), %{
          character_id: character_id,
          item_id: item_id,
          container_type: :equipped,
          bag_index: 0,
          slot: index,
          quantity: 1,
          max_stack: max_stack
        })

      case BezgelorDb.Repo.insert(
             BezgelorDb.Schema.InventoryItem.changeset(%BezgelorDb.Schema.InventoryItem{}, attrs)
           ) do
        {:ok, _item} ->
          Logger.debug("Added starting item #{item_id} to equipped index #{index}")

        {:error, changeset} ->
          Logger.warning("Failed to add starting item #{item_id}: #{inspect(changeset.errors)}")
      end

      MapSet.put(used, index)
    else
      case Inventory.add_item(character_id, item_id, 1, %{max_stack: max_stack}) do
        {:ok, _items} ->
          Logger.debug("Added starting item #{item_id} to the bags")

        {:error, reason} ->
          Logger.warning("Failed to add starting item #{item_id} to the bags: #{inspect(reason)}")
      end

      used
    end
  end
end
