defmodule BezgelorProtocol.Packets.World.ServerCharacterList do
  @moduledoc """
  List of characters for the account.

  ## Overview

  Sent after successful world server authentication.
  Contains all characters for the account with their details and appearance.

  ## Packet Structure (bit-packed)

  ```
  server_time              : uint64         - Server timestamp (ms since epoch)
  character_count          : uint32         - Number of characters
  characters               : Character[]    - Character entries
  enabled_creation_count   : uint32         - Enabled character creation IDs count
  enabled_creation_ids     : uint32[]       - Enabled creation IDs
  disabled_creation_count  : uint32         - Disabled character creation IDs count
  disabled_creation_ids    : uint32[]       - Disabled creation IDs
  realm_id                 : 14 bits        - Current realm ID
  char_remove_identity     : Identity       - Character being removed
  char_remove_time         : uint32         - Time until removal (seconds)
  char_reservation_count   : uint32         - Reserved character slots
  max_characters           : uint32         - Maximum character slots
  additional_count         : uint32         - Additional character slots
  faction_restriction      : 14 bits        - Faction restriction (0=none)
  free_level_50            : bool (1 bit)   - Free level 50 enabled
  ```

  ## Character Structure

  ```
  id               : uint64      - Character ID
  name             : wide_string - Character name
  sex              : 2 bits      - 0=male, 1=female
  race             : 5 bits      - Race ID
  class            : 5 bits      - Class ID
  faction          : uint32      - Faction ID
  level            : uint32      - Character level
  appearance_count : uint32      - Appearance items
  appearance       : ItemVisual[]
  gear_count       : uint32      - Equipped gear items
  gear             : ItemVisual[]
  world_id         : 15 bits     - World ID
  world_zone_id    : 15 bits     - Zone ID
  realm_id         : 14 bits     - Realm ID
  position         : float32 x3  - X, Y, Z position
  yaw              : float32     - Yaw rotation
  pitch            : float32     - Pitch rotation
  path             : 3 bits      - Path ID
  is_locked        : 1 bit       - Character locked
  requires_rename  : 1 bit       - Needs rename
  gear_mask        : uint32      - Gear visibility mask
  costume_count    : 4 bits      - Pieces of the worn costume (7, or 0 with none worn)
  costume_items    : uint32[]    - Item2 IDs: chest, legs, head, shoulder, feet, hands, weapon
  costume_dyes     : uint32[]    - Their packed dyes (`BezgelorProtocol.Appearance`)
  bone_count       : uint32      - Bone customizations
  bones            : float32[]   - Bone values
  last_logged_out  : float32     - Days since last login
  ```

  ## The worn costume

  The client keeps `gear_mask`, seven `costume_items` and seven `costume_dyes` for each character and
  dresses its model from them (`ApplyCharacterToActor`, 0x140027380). For each costume slot: a clear
  mask bit hides the slot; else an item it knows is shown in place of the listed gear, with its dyes; else
  the listed gear shows. So any other numbers sent here are worn as items. The look's labels and values
  were: label 1 is an item, a chest, and hid the equipped one (#1463). The client draws the face and body
  from `appearance` and `bones`, and has no labels in this message.
  """

  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.{Appearance, PacketWriter}

  @max_look_pairs 15

  @doc "The most appearance pairs (labels and values) a stored look may have."
  def max_look_pairs, do: @max_look_pairs

  defstruct server_time: 0,
            characters: [],
            enabled_character_creation_ids: [],
            disabled_character_creation_ids: [],
            realm_id: nil,
            char_remove_identity: nil,
            char_remove_time: 0,
            char_reservation_count: 0,
            max_characters: 12,
            additional_count: 0,
            faction_restriction: 0,
            free_level_50: false

  defmodule CharacterEntry do
    @moduledoc """
    Character entry in the character list.
    """
    defstruct [
      :id,
      :name,
      :sex,
      :race,
      :class,
      :faction,
      :level,
      appearance: [],
      gear: [],
      world_id: 0,
      world_zone_id: 0,
      realm_id: nil,
      position: {0.0, 0.0, 0.0},
      yaw: 0.0,
      pitch: 0.0,
      path: 0,
      is_locked: false,
      requires_rename: false,
      gear_mask: 0,
      costume_items: [],
      costume_dyes: [],
      bones: [],
      last_logged_out_days: 0.0
    ]

    @type t :: %__MODULE__{
            id: non_neg_integer(),
            name: String.t(),
            sex: non_neg_integer(),
            race: non_neg_integer(),
            class: non_neg_integer(),
            faction: non_neg_integer(),
            level: non_neg_integer(),
            appearance: [ItemVisual.t()],
            gear: [ItemVisual.t()],
            world_id: non_neg_integer(),
            world_zone_id: non_neg_integer(),
            realm_id: non_neg_integer(),
            position: {float(), float(), float()},
            yaw: float(),
            pitch: float(),
            path: non_neg_integer(),
            is_locked: boolean(),
            requires_rename: boolean(),
            gear_mask: non_neg_integer(),
            costume_items: [non_neg_integer()],
            costume_dyes: [non_neg_integer()],
            bones: [float()],
            last_logged_out_days: float()
          }
  end

  defmodule ItemVisual do
    @moduledoc """
    Visual appearance data for an equipped item slot.
    """
    defstruct slot: 0,
              display_id: 0,
              colour_set_id: 0,
              dye_data: 0

    @type t :: %__MODULE__{
            slot: non_neg_integer(),
            display_id: non_neg_integer(),
            colour_set_id: non_neg_integer(),
            dye_data: integer()
          }
  end

  defmodule Identity do
    @moduledoc """
    Realm + Character identity.
    """
    defstruct realm_id: 0,
              id: 0

    @type t :: %__MODULE__{
            realm_id: non_neg_integer(),
            id: non_neg_integer()
          }
  end

  @type t :: %__MODULE__{
          server_time: non_neg_integer(),
          characters: [CharacterEntry.t()],
          enabled_character_creation_ids: [non_neg_integer()],
          disabled_character_creation_ids: [non_neg_integer()],
          realm_id: non_neg_integer(),
          char_remove_identity: Identity.t() | nil,
          char_remove_time: non_neg_integer(),
          char_reservation_count: non_neg_integer(),
          max_characters: non_neg_integer(),
          additional_count: non_neg_integer(),
          faction_restriction: non_neg_integer(),
          free_level_50: boolean()
        }

  @impl true
  def opcode, do: :server_character_list

  @impl true
  @spec write(t(), PacketWriter.t()) :: {:ok, PacketWriter.t()}
  def write(%__MODULE__{} = packet, writer) do
    # Server time (uint64) - use bits for continuous stream
    writer = PacketWriter.write_uint64_bits(writer, packet.server_time)

    # Character count and characters
    writer = PacketWriter.write_uint32_bits(writer, length(packet.characters))
    writer = Enum.reduce(packet.characters, writer, &write_character/2)

    # Enabled character creation IDs
    writer = PacketWriter.write_uint32_bits(writer, length(packet.enabled_character_creation_ids))

    writer =
      Enum.reduce(packet.enabled_character_creation_ids, writer, fn id, w ->
        PacketWriter.write_uint32_bits(w, id)
      end)

    # Disabled character creation IDs
    writer = PacketWriter.write_uint32_bits(writer, length(packet.disabled_character_creation_ids))

    writer =
      Enum.reduce(packet.disabled_character_creation_ids, writer, fn id, w ->
        PacketWriter.write_uint32_bits(w, id)
      end)

    # Realm ID (14 bits)
    writer = PacketWriter.write_bits(writer, packet.realm_id || BezgelorCore.Realm.id(), 14)

    # Character remove identity
    identity = packet.char_remove_identity || %Identity{}
    writer = PacketWriter.write_bits(writer, identity.realm_id, 14)
    writer = PacketWriter.write_bits(writer, identity.id, 64)

    # Character remove time, reservation count, max characters, additional count
    writer = PacketWriter.write_bits(writer, packet.char_remove_time, 32)
    writer = PacketWriter.write_bits(writer, packet.char_reservation_count, 32)
    writer = PacketWriter.write_bits(writer, packet.max_characters, 32)
    writer = PacketWriter.write_bits(writer, packet.additional_count, 32)

    # Faction restriction (14 bits)
    writer = PacketWriter.write_bits(writer, packet.faction_restriction, 14)

    # Free level 50 (1 bit bool)
    writer = PacketWriter.write_bits(writer, if(packet.free_level_50, do: 1, else: 0), 1)

    # Flush remaining bits
    writer = PacketWriter.flush_bits(writer)

    {:ok, writer}
  end

  # Write a single character entry (bit-packed)
  # All writes use bit-stream functions to maintain continuous bit stream
  defp write_character(char, writer) do
    # ID (uint64) - use bits version to maintain continuous stream
    writer = PacketWriter.write_uint64_bits(writer, char.id)

    # Name (wide string)
    writer = PacketWriter.write_wide_string(writer, char.name || "")

    # Sex (2 bits), Race (5 bits), Class (5 bits)
    writer = PacketWriter.write_bits(writer, char.sex || 0, 2)
    writer = PacketWriter.write_bits(writer, char.race || 0, 5)
    writer = PacketWriter.write_bits(writer, char.class || 0, 5)

    # Faction (uint32), Level (uint32)
    writer = PacketWriter.write_bits(writer, char.faction || 0, 32)
    writer = PacketWriter.write_bits(writer, char.level || 1, 32)

    # Appearance items
    appearance = char.appearance || []
    writer = PacketWriter.write_bits(writer, length(appearance), 32)
    writer = Enum.reduce(appearance, writer, &write_item_visual/2)

    # Gear items
    gear = char.gear || []
    writer = PacketWriter.write_bits(writer, length(gear), 32)
    writer = Enum.reduce(gear, writer, &write_item_visual/2)

    # World ID (15 bits), World Zone ID (15 bits), Realm ID (14 bits)
    writer = PacketWriter.write_bits(writer, char.world_id || 0, 15)
    writer = PacketWriter.write_bits(writer, char.world_zone_id || 0, 15)
    writer = PacketWriter.write_bits(writer, char.realm_id || BezgelorCore.Realm.id(), 14)

    # Position (3 floats) + Yaw + Pitch
    # Use write_float32_bits to maintain continuous bit stream
    {x, y, z} = char.position || {0.0, 0.0, 0.0}
    writer = PacketWriter.write_float32_bits(writer, x)
    writer = PacketWriter.write_float32_bits(writer, y)
    writer = PacketWriter.write_float32_bits(writer, z)
    writer = PacketWriter.write_float32_bits(writer, char.yaw || 0.0)
    writer = PacketWriter.write_float32_bits(writer, char.pitch || 0.0)

    # Path (3 bits), IsLocked (1 bit), RequiresRename (1 bit)
    writer = PacketWriter.write_bits(writer, char.path || 0, 3)
    writer = PacketWriter.write_bits(writer, if(char.is_locked, do: 1, else: 0), 1)
    writer = PacketWriter.write_bits(writer, if(char.requires_rename, do: 1, else: 0), 1)

    # GearMask (uint32)
    writer = PacketWriter.write_bits(writer, char.gear_mask || 0, 32)

    # The worn costume's items, then their dyes (one 4-bit count for both)
    writer = PacketWriter.write_bits(writer, length(char.costume_items), 4)

    writer =
      Enum.reduce(char.costume_items ++ char.costume_dyes, writer, fn value, w ->
        PacketWriter.write_bits(w, value, 32)
      end)

    # Bones
    # Use write_float32_bits to maintain continuous bit stream
    bones = char.bones || []
    writer = PacketWriter.write_bits(writer, length(bones), 32)

    writer =
      Enum.reduce(bones, writer, fn bone, w ->
        PacketWriter.write_float32_bits(w, bone)
      end)

    # Last logged out days (float32)
    # Use write_float32_bits to maintain continuous bit stream
    PacketWriter.write_float32_bits(writer, char.last_logged_out_days || 0.0)
  end

  # Write ItemVisual (bit-packed)
  defp write_item_visual(item, writer) do
    # Slot (7 bits), DisplayId (15 bits), ColourSetId (14 bits), DyeData (int32)
    writer = PacketWriter.write_bits(writer, item.slot || 0, 7)
    writer = PacketWriter.write_bits(writer, item.display_id || 0, 15)
    writer = PacketWriter.write_bits(writer, item.colour_set_id || 0, 14)
    # DyeData is a signed int32, write as 32 bits
    PacketWriter.write_bits(writer, item.dye_data || 0, 32)
  end

  @doc """
  Build a character list packet from database characters.

  ## Parameters

  - `characters` - List of character maps from database
  - `max_characters` - Maximum character slots (default 12)
  - `opts` - Options map with:
    - `:gear` - Map of character_id => [ItemVisual] for equipped gear
    - `:costumes` - Map of character_id => the worn costume (`BezgelorDb.Costumes`), or nil
  """
  @spec from_characters([map()], non_neg_integer(), map()) :: t()
  def from_characters(characters, max_characters \\ 12, opts \\ %{}) do
    server_time = System.system_time(:millisecond)
    gear_by_character = Map.get(opts, :gear, %{})
    costume_by_character = Map.get(opts, :costumes, %{})

    entries =
      Enum.map(characters, fn char ->
        # Calculate days since last login (negative value, per NexusForever)
        last_logged_out_days =
          case char.last_online do
            %DateTime{} = dt ->
              diff_seconds = DateTime.diff(DateTime.utc_now(), dt, :second)
              # Multiply by -1 to match NexusForever format
              -(diff_seconds / 86400.0)

            nil ->
              0.0

            _ ->
              0.0
          end

        # Convert position from database format
        # Character schema has location_x, location_y, location_z fields
        {x, y, z} =
          cond do
            # Check for separate location fields (from Character schema)
            Map.has_key?(char, :location_x) ->
              {char.location_x || 0.0, char.location_y || 0.0, char.location_z || 0.0}

            # Legacy: position as a map
            is_map(Map.get(char, :position)) ->
              pos = char.position
              {Map.get(pos, :x, 0.0), Map.get(pos, :y, 0.0), Map.get(pos, :z, 0.0)}

            # Legacy: position as a tuple
            is_tuple(Map.get(char, :position)) ->
              char.position

            true ->
              {0.0, 0.0, 0.0}
          end

        # Extract customization data from appearance association
        {bones, visuals} = get_customization_data(char)

        # Convert stored visuals to ItemVisual structs
        appearance_items = convert_visuals_to_item_visuals(visuals)

        # Get gear visuals from the provided gear map (keyed by character_id)
        gear_items = Map.get(gear_by_character, char.id, [])
        costume = Map.get(costume_by_character, char.id)
        {costume_items, costume_dyes} = costume_pieces(costume)

        %CharacterEntry{
          id: char.id,
          name: char.name,
          sex: char.sex || 0,
          race: char.race || 0,
          class: char.class || 0,
          faction: char.faction_id || 0,
          level: char.level || 1,
          appearance: appearance_items,
          gear: gear_items,
          world_id: char.world_id || 0,
          world_zone_id: char.world_zone_id || 0,
          realm_id: Map.get(char, :realm_id) || BezgelorCore.Realm.id(),
          position: {x, y, z},
          # Use rotation_z as yaw (horizontal rotation)
          yaw: Map.get(char, :rotation_z, 0.0) || 0.0,
          # Use rotation_x as pitch (vertical rotation)
          pitch: Map.get(char, :rotation_x, 0.0) || 0.0,
          path: char.active_path || 0,
          is_locked: false,
          requires_rename: false,
          gear_mask: gear_mask(char, costume),
          costume_items: costume_items,
          costume_dyes: costume_dyes,
          bones: bones,
          last_logged_out_days: last_logged_out_days
        }
      end)

    %__MODULE__{
      server_time: server_time,
      characters: entries,
      enabled_character_creation_ids: [],
      disabled_character_creation_ids: [],
      realm_id: BezgelorCore.Realm.id(),
      char_remove_identity: %Identity{realm_id: 0, id: 0},
      char_remove_time: 0,
      char_reservation_count: 0,
      max_characters: max_characters,
      additional_count: 0,
      faction_restriction: 0,
      free_level_50: false
    }
  end

  # The item and the dyes of each costume slot, in the client's order: 0 for an empty one. Nothing
  # with no costume worn: the client then shows the listed gear.
  defp costume_pieces(nil), do: {[], []}

  defp costume_pieces(%{items: items}) do
    0..(Appearance.slot_count() - 1)
    |> Enum.map(fn slot ->
      piece = Map.get(items, slot, %{})
      {Map.get(piece, :item2_id, 0), Map.get(piece, :dye_data, 0)}
    end)
    |> Enum.unzip()
  end

  # Extract the bones and visuals from the character's appearance association
  defp get_customization_data(char) do
    case Map.get(char, :appearance) do
      %{bones: bones, visuals: visuals} when is_list(bones) and is_list(visuals) ->
        {bones, visuals}

      %{bones: bones} when is_list(bones) ->
        # Legacy: only bones stored
        {bones, []}

      _ ->
        {[], []}
    end
  end

  # Convert stored visuals (maps with :slot and :display_id) to ItemVisual structs
  defp convert_visuals_to_item_visuals(visuals) when is_list(visuals) do
    Enum.map(visuals, fn visual ->
      # Handle both atom and string keys (from database JSON serialization)
      slot = Map.get(visual, :slot) || Map.get(visual, "slot") || 0
      display_id = Map.get(visual, :display_id) || Map.get(visual, "display_id") || 0

      %ItemVisual{
        slot: slot,
        display_id: display_id,
        colour_set_id: 0,
        dye_data: 0
      }
    end)
  end

  defp convert_visuals_to_item_visuals(_), do: []

  # Gear visibility: set bit = visible, 0xFFFFFFFF = all visible. A worn costume's own mask stands as saved, so
  # 0 hides all of it, as in the world.
  defp gear_mask(_char, %{visibility_mask: mask}), do: mask
  defp gear_mask(char, nil), do: normalize_gear_mask(Map.get(char, :gear_mask, -1))

  # Convert gear_mask from database (signed) to protocol (unsigned)
  # -1 (signed) = 0xFFFFFFFF (unsigned) = all visible
  # 0 = treat as all visible for backward compatibility
  defp normalize_gear_mask(0), do: 0xFFFFFFFF
  defp normalize_gear_mask(-1), do: 0xFFFFFFFF
  defp normalize_gear_mask(nil), do: 0xFFFFFFFF
  defp normalize_gear_mask(mask) when mask < 0, do: mask + 0x100000000
  defp normalize_gear_mask(mask), do: mask
end
