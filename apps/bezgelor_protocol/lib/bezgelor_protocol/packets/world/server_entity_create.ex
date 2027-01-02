defmodule BezgelorProtocol.Packets.World.ServerEntityCreate do
  @moduledoc """
  Server packet to create an entity in the game world.

  This packet is sent when an entity becomes visible to a player, including
  when the player first enters the world (player becomes visible to themselves).

  ## Wire Format (from NexusForever)

  ```
  guid                : uint32
  type                : 6 bits (EntityType enum)
  entity_model        : varies by type (PlayerEntityModel for players)
  create_flags        : 8 bits
  stats_count         : 5 bits
  stats[]             : StatValueInitial structs
  time                : uint32 (movement time)
  commands_count      : 5 bits
  commands[]          : EntityCommand (id 5 bits + model data)
  properties_count    : 8 bits
  properties[]        : PropertyValue structs
  visible_items_count : 7 bits
  visible_items[]     : ItemVisual structs
  spell_init_count    : 9 bits
  spell_init[]        : SpellInit structs
  current_spell_id    : uint32
  faction1            : 14 bits
  faction2            : 14 bits
  unit_tag_owner      : uint32
  group_tag_owner     : uint64
  unknown_a8          : type 2 bits + data
  world_placement     : type 2 bits + data (type 1: active_prop_id 64 bits, socket_id 14 bits)
  unknown_c8          : type 2 bits + data
  minimap_marker      : 14 bits
  display_info        : 17 bits
  outfit_info         : 15 bits
  ```

  ## PlayerEntityModel Format (type = 20)

  ```
  id                  : uint64 (character ID)
  realm_id            : 14 bits
  name                : wide string (bit-packed)
  race                : 5 bits
  class               : 5 bits
  sex                 : 2 bits
  group_id            : uint64
  pet_ids_count       : 8 bits
  pet_ids[]           : uint32 each
  guild_name          : wide string
  guild_type          : 4 bits
  guild_ids_count     : 5 bits
  guild_ids[]         : uint64 each
  bones_count         : 6 bits
  bones[]             : float32 each
  pvp_flag            : 3 bits
  unknown_4c          : 8 bits
  title               : 14 bits
  ```

  ## NonPlayerEntityModel Format (type = 0, for creatures/NPCs)

  ```
  creature_id         : 18 bits
  quest_checklist_idx : 8 bits
  ```
  """

  @behaviour BezgelorProtocol.Packet.Writable
  @compile {:no_warn_undefined, [BezgelorWorld.Guild.Manager]}

  import Bitwise, only: [&&&: 2]

  alias BezgelorData.{Floors, Store, Terrain}
  alias BezgelorProtocol.{CreatureMovement, PacketWriter, StandingSpells}
  alias BezgelorProtocol.Packets.World.SpellInit
  alias BezgelorDb.WornCache

  # EntityType values (from NexusForever)
  # NexusForever EntityType values (NexusForever.Game.Static/Entity/EntityType.cs)
  @entity_type_nonplayer 0
  # Destructible: a thing to shoot to pieces (NexusForever DestructibleEntityModel)
  @entity_type_destructible 2
  @entity_type_vehicle 3
  @entity_type_door 4
  @entity_type_harvest_unit 5
  @entity_type_mount 7
  @entity_type_taxi 9
  @entity_type_collectable_unit 8
  @entity_type_simple 10
  # Platform: a unit players stand on and the server moves, a lift (NexusForever PlatformEntity;
  # its model is the NonPlayer one, {CreatureId(18), QuestChecklistIdx(8)})
  @entity_type_platform 11
  @entity_type_mailbox 12
  @entity_type_ai_turret 13
  # InstancePortal: the way into (or out of) an instanced map (NexusForever InstancePortalEntity)
  @entity_type_instance_portal 14
  # BindPoint: a Transmat Terminal (NexusForever BindPointEntity)
  @entity_type_bind_point 19
  # Plug: a housing plug (a FABkit or a house) on a residence plot (NexusForever PlugEntity)
  @entity_type_plug 15

  @entity_type_pinata_loot 18
  @entity_type_player 20
  # GuildType 1: a guild, whose name the nameplate shows under the character's
  @guild_type_guild 1
  @entity_type_pet 24
  @entity_type_ghost 23
  @entity_type_simple_collidable 32
  @entity_type_housing_harvest_plug 34
  @entity_type_housing_plant 35

  # Entity types whose model is {CreatureId(18), QuestChecklistIdx(8)}
  # (NonPlayer/CollectableUnit/Simple/AiTurret/SimpleCollidableEntityModel in
  # NexusForever). CollectableUnit: quest objects to gather from, e.g. the
  # Exile Supply Crates (12919) of "Scattered Supplies".
  # The movement mode of one that swims (`walk_mode/2`)
  @mode_swim 1

  @unit_model_types [
    @entity_type_nonplayer,
    @entity_type_collectable_unit,
    @entity_type_simple,
    @entity_type_ai_turret,
    @entity_type_simple_collidable
  ]

  @doc "Entity types spawnable through the creature pipeline (share the NonPlayer model)."
  def unit_model_types, do: @unit_model_types

  @doc "EntityType Platform: a lift players stand on (`BezgelorWorld.Zone.Lifts`)."
  def platform_type, do: @entity_type_platform

  @doc """
  EntityType MailBox: spawned through the creature pipeline too, but its model
  is the creature id alone (NexusForever `MailboxEntityModel`), and it has no
  stats or properties of a unit.
  """
  def mailbox_type, do: @entity_type_mailbox

  @doc """
  EntityType HarvestUnit (5): a gathering node (mining, survivalist, relic
  hunter, farming) or a quest object to destroy (BezgelorWorld.Zone.Harvest).
  Spawned through the creature pipeline like a mailbox, with the same model
  (CreatureId 18 bits, NexusForever `HarvestUnitEntityModel`) and no unit stats.
  """
  def harvest_unit_type, do: @entity_type_harvest_unit

  @doc """
  EntityTypes Vehicle (3) and Taxi (9): a unit with seats. The client reads both with its
  Vehicle model (CreatureId, UnitVehicleId, the passengers; see `write_entity_model/2`), and
  offers to board one with a free seat (`BezgelorWorld.Zone.VehicleSeats`). A world unit of
  either type is spawned through the creature pipeline with its `unit_vehicle_id`.
  """
  def vehicle_types, do: [@entity_type_vehicle, @entity_type_taxi]

  @doc "EntityType Door (NexusForever DoorEntity)."
  def door_type, do: @entity_type_door

  @doc """
  EntityType BindPoint (a Transmat Terminal): spawned through the creature
  pipeline like a mailbox, with the same model (the creature id alone,
  NexusForever `BindpointEntityModel`) and no unit stats.
  """
  def bind_point_type, do: @entity_type_bind_point

  @doc """
  EntityType InstancePortal (14): the way into or out of an instanced map
  (BezgelorWorld.Instances). Spawned through the creature pipeline like a
  mailbox; its model is CreatureId 18 and RemainingTimeMs 32 (NexusForever
  `InstancePortalEntityModel`, client struct 0x140095ed0; the tooltip's
  `GetInstancePortalRemainingTime`), with no unit stats.
  """
  def instance_portal_type, do: @entity_type_instance_portal

  @doc """
  EntityType PinataLoot (18): a loot drop on the ground. Its model is
  CreatureId 18 (the pinata creature, LootPinataInfo.creature2IdChest),
  ItemId 32, ItemCount 32, LootType 4 (LootItemType). Its unit id is the
  LootUnitId of the matching ServerLootNotify item; the client shows a dice
  attachment while the item awaits a roll or the master looter, picks up cash
  by walking over it, and offers the rest to the Vacuum key and to a click
  (ClientLootItem).
  """
  def pinata_loot_type, do: @entity_type_pinata_loot

  @doc """
  EntityType Plug (15): a housing plug on a residence plot
  (BezgelorWorld.Zone.HousingHooks). Its model is SocketId 14 (the plot's
  HousingPlotInfo.worldSocketId), PlugId 15 (the plug's world,
  HousingPlugItem.worldIdPlug0n) and PlugFlags 6 (NexusForever `PlugModel`, 63).
  """
  def plug_type, do: @entity_type_plug

  # Stat enum values (from NexusForever)
  @stat_health 0
  # Float stats: Resource0 (Endurance, the sprint meter) and Dash.
  @stat_resource0 2
  @stat_dash 9
  @stat_level 10
  @stat_sheathed 15
  @stat_stand_state 12
  @stat_shield 20
  # Unnamed in NexusForever (Unknown22): what the unit's absorb has left (`BezgelorWorld.Zone.PlayerResources`).
  @stat_absorb 22
  @door_health 101

  # StatType values
  @stat_type_integer 0
  @stat_type_float 1
  # Data stats carry a value and a data word (NexusForever StatValueInitial)
  @stat_type_data 2

  # NexusForever Stat attribute types for the per-spawn stats captured in
  # entity_stats (creature_spawns.json stat_overrides). Health and Shield are
  # not taken from there: NexusForever replaces them with the creature's maximum.
  @spawn_stat_types %{
    10 => @stat_type_integer,
    11 => @stat_type_integer,
    12 => @stat_type_data,
    13 => @stat_type_integer,
    14 => @stat_type_integer,
    15 => @stat_type_integer,
    17 => @stat_type_integer,
    19 => @stat_type_float,
    21 => @stat_type_integer,
    22 => @stat_type_integer,
    23 => @stat_type_float,
    24 => @stat_type_float,
    25 => @stat_type_float,
    26 => @stat_type_integer
  }

  # EntityCreateFlag (NexusForever): the client's "Vendor" activation, and so a
  # vendor's nameplate, is driven by this flag alone (client 0x140479560).
  @create_flag_has_interaction_prereq 0x04
  # EntityCreateFlag UseDefaultBirthSequence (NexusForever's name): asked for by a spawn with `birth: true`.
  @create_flag_birth_sequence 0x01

  # Property enum values (from NexusForever)
  @property_base_health 7
  @property_shield_capacity_max 41
  @property_interrupt_armor_threshold 44

  # EntityCommand values
  @cmd_set_platform 1
  @cmd_set_position 2
  @cmd_set_velocity 8
  @cmd_set_velocity_defaults 10
  @cmd_set_move 11
  @cmd_set_move_defaults 13
  @cmd_set_rotation 14
  @cmd_set_scale 22
  @cmd_set_state 24
  @cmd_set_state_default 26
  @cmd_set_mode 27
  @cmd_set_mode_default 29

  defstruct guid: 0,
            entity_type: @entity_type_player,
            # Player entity model fields (type = 20)
            character_id: 0,
            realm_id: nil,
            name: "",
            race: 1,
            class: 1,
            sex: 0,
            group_id: 0,
            bones: [],
            title: 0,
            # The guild shown on the nameplate and the ids of all the player's
            # guilds (BezgelorWorld.Guild.Manager)
            guild_name: "",
            guild_type: 0,
            guild_ids: [],
            # NonPlayer entity model fields (type = 0)
            creature_id: 0,
            quest_checklist_idx: 0,
            # The prop of the client's world this unit replaces (WorldPlacement; 0: none)
            active_prop_id: 0,
            # UnknownC8 type 1's 18-bit value, which the client keeps at unit+0x140 and matches
            # against TargetGroups of type 9 (0: the structure is of type 0; BezgelorData.UnitNameGroups)
            unit_name_id: 0,
            # Mount entity model fields (type = 7): UnitVehicle id, owner unit id
            # and passengers (%{seat_type, seat_position, unit_id})
            unit_vehicle_id: 0,
            owner_id: 0,
            passengers: [],
            # Pet entity model (type = 24): the owner (owner_id above) and a name
            pet_name: "",
            # PinataLoot entity model fields (type = 18); creature_id is the pinata
            # creature. loot_type is the LootItemType.
            item_id: 0,
            item_count: 0,
            loot_type: 0,
            # Plug entity model fields (type = 15): world socket, plug world, flags. The socket is also that of
            # active_prop_id's prop, for one of a plug's cell, and of any other unit on a housing plot
            socket_id: 0,
            plug_id: 0,
            plug_flags: 63,
            # Tagging (Unit:IsTagged / IsTaggedByMe): the tagging player's unit id
            # and group id (ServerUnitTagOwner updates them later).
            unit_tag_owner: 0,
            group_tag_owner: 0,
            # Common entity fields
            create_flags: 0,
            # Stats: list of {stat_id, stat_type, value} tuples
            # stat_type: 0 = Integer, 1 = Float
            stats: [],
            # Properties: list of {property_id, base_value, value} tuples
            # Values are floats
            properties: [],
            time: 0,
            # Visible items: list of {slot, display_id, colour_set_id, dye_data} tuples
            # These define the visual appearance (body parts, armor, etc.)
            visible_items: [],
            # Spells already running on the unit (SpellInit entries; BezgelorProtocol.StandingSpells)
            spell_inits: [],
            faction1: 166,
            faction2: 166,
            display_info: 0,
            outfit_info: 0,
            # Position/rotation for commands
            position: {0.0, 0.0, 0.0},
            rotation: {0.0, 0.0, 0.0},
            # Initial movement commands: :explicit (zero velocity/move, state 0,
            # mode Walk) or :client_defaults (NexusForever's commands for a fresh
            # entity: the client derives velocity, move, state and mode itself)
            initial_commands: :explicit,
            # The movement mode the create sets (SetMode) in place of ModeDefault: 2 (hover) for a
            # hover creature (`creature_mode/2`); nil leaves ModeDefault, which the client makes 0
            mode: nil,
            # SetScale: the client's scale on top of the Creature2 modelScale (1.0 as it is)
            scale: 1.0

  @type stat :: {stat_id :: non_neg_integer(), stat_type :: 0 | 1, value :: number()}
  @type property :: {property_id :: non_neg_integer(), base_value :: float(), value :: float()}
  @type item_visual ::
          {slot :: non_neg_integer(), display_id :: non_neg_integer(),
           colour_set_id :: non_neg_integer(), dye_data :: integer()}

  @type t :: %__MODULE__{
          guid: non_neg_integer(),
          entity_type: non_neg_integer(),
          # Player fields
          character_id: non_neg_integer(),
          realm_id: non_neg_integer(),
          name: String.t(),
          race: non_neg_integer(),
          class: non_neg_integer(),
          sex: non_neg_integer(),
          group_id: non_neg_integer(),
          bones: [float()],
          title: non_neg_integer(),
          # NonPlayer (creature) fields
          creature_id: non_neg_integer(),
          quest_checklist_idx: non_neg_integer(),
          active_prop_id: non_neg_integer(),
          unit_name_id: non_neg_integer(),
          # Common fields
          create_flags: non_neg_integer(),
          stats: [stat()],
          properties: [property()],
          time: non_neg_integer(),
          visible_items: [item_visual()],
          spell_inits: [map()],
          faction1: non_neg_integer(),
          faction2: non_neg_integer(),
          display_info: non_neg_integer(),
          outfit_info: non_neg_integer(),
          position: {float(), float(), float()},
          rotation: {float(), float(), float()},
          initial_commands: :explicit | :client_defaults,
          mode: non_neg_integer() | nil,
          scale: float()
        }

  @impl true
  def opcode, do: :server_entity_create

  @impl true
  @spec write(t(), PacketWriter.t()) :: {:ok, PacketWriter.t()}
  def write(%__MODULE__{} = packet, writer) do
    writer =
      writer
      # Guid
      |> PacketWriter.write_bits(packet.guid, 32)
      # EntityType (6 bits)
      |> PacketWriter.write_bits(packet.entity_type, 6)
      # EntityModel - varies by type
      |> write_entity_model(packet)
      # CreateFlags (8 bits)
      |> PacketWriter.write_bits(packet.create_flags, 8)
      # Stats count (5 bits) + stats array
      |> PacketWriter.write_bits(length(packet.stats), 5)
      |> write_stats(packet.stats)
      # Time
      |> PacketWriter.write_bits(packet.time, 32)
      # Commands (8 default commands)
      |> write_default_commands(packet)
      # Properties count (8 bits) + properties array
      |> PacketWriter.write_bits(length(packet.properties), 8)
      |> write_properties(packet.properties)
      # VisibleItems count (7 bits) + items array
      |> PacketWriter.write_bits(length(packet.visible_items), 7)
      |> write_visible_items(packet.visible_items)
      # SpellInitData count (9 bits) + entries
      |> PacketWriter.write_bits(length(packet.spell_inits), 9)
      |> write_spell_inits(packet.spell_inits)
      # CurrentSpellUniqueId
      |> PacketWriter.write_bits(0, 32)
      # Faction1 (14 bits)
      |> PacketWriter.write_bits(packet.faction1, 14)
      # Faction2 (14 bits)
      |> PacketWriter.write_bits(packet.faction2, 14)
      # UnitTagOwner
      |> PacketWriter.write_bits(packet.unit_tag_owner, 32)
      # GroupTagOwner (uint64)
      |> PacketWriter.write_bits(packet.group_tag_owner, 64)
      # UnknownA8: type=0, bool=false
      |> PacketWriter.write_bits(0, 2)
      |> PacketWriter.write_bits(0, 1)
      # WorldPlacement: type 1 (ActivePropId 64 bits, SocketId 14 bits) for a unit bound to a
      # prop of the client's own world, else type 0 and a false bool
      |> write_world_placement(packet)
      # UnknownC8: type 1 (a 32-bit value, kept at unit+0x138, and an 18-bit one, kept at unit+0x140)
      # where the packet has a unit name id (`from_creature/1`: BezgelorData.UnitNameGroups.name_id/1),
      # else type 0 and a false bool
      |> write_unknown_c8(packet.unit_name_id)
      # MiniMapMarker (14 bits)
      |> PacketWriter.write_bits(0, 14)
      # DisplayInfo (17 bits); one the client does not have would stop its game for an error report
      |> PacketWriter.write_bits(Store.display_info_or_none(packet.display_info), 17)
      # OutfitInfo (15 bits)
      |> PacketWriter.write_bits(packet.outfit_info, 15)
      |> PacketWriter.flush_bits()

    {:ok, writer}
  end

  defp write_spell_inits(writer, inits),
    do: Enum.reduce(inits, writer, &SpellInit.write/2)

  # NexusForever ServerEntityCreate.UnknownStructureC8. The client reads type 1 as 32 bits then 18
  # bits (0x140080e80) and stores the second at unit+0x140 (0x140456960), where a type 9 TargetGroup
  # is matched (0x1403b4960). The first stays 0: it is the value type 15 objectives match at
  # unit+0x138, and a non-zero one also registers the unit under it (0x14045ad90).
  defp write_unknown_c8(writer, id) when is_integer(id) and id > 0 do
    writer
    |> PacketWriter.write_bits(1, 2)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.write_bits(id, 18)
  end

  defp write_unknown_c8(writer, _id) do
    writer
    |> PacketWriter.write_bits(0, 2)
    |> PacketWriter.write_bits(0, 1)
  end

  # NexusForever ServerEntityCreate.WorldPlacement. Retail sent type 1 for every unit that
  # stands where the world file has a prop of its own (the Field Assignment Terminal, Transmat
  # Terminals, mailboxes, doors: the NexusForever captures' `ActivePropId`). The client then
  # shows the unit's model in place of that prop; without it prop and unit are drawn on top
  # of each other, which flickers, and the prop cannot be selected. A prop of a cell placed at a world
  # socket (a housing plot's plug) is known by that socket too; the map's own props have socket 0.
  defp write_world_placement(writer, %{active_prop_id: prop, socket_id: socket}) when is_integer(prop) and prop > 0 do
    writer
    |> PacketWriter.write_bits(1, 2)
    |> PacketWriter.write_bits(prop, 64)
    |> PacketWriter.write_bits(socket || 0, 14)
  end

  # A unit on a housing plot that stands for no prop: the WorldSocket alone. By it the client knows whose residence
  # the unit belongs to, which the residence prerequisites (182 owner, 186 neighbour, 260 plug use) ask of the unit.
  # The models of the types below carry their socket themselves.
  defp write_world_placement(writer, %{socket_id: socket, entity_type: type})
       when is_integer(socket) and socket > 0 and
              type not in [@entity_type_plug, @entity_type_housing_harvest_plug, @entity_type_housing_plant] do
    writer
    |> PacketWriter.write_bits(1, 2)
    |> PacketWriter.write_bits(0, 64)
    |> PacketWriter.write_bits(socket, 14)
  end

  defp write_world_placement(writer, _packet) do
    writer
    |> PacketWriter.write_bits(0, 2)
    |> PacketWriter.write_bits(0, 1)
  end

  # Branch entity model writing based on entity type
  defp write_entity_model(writer, %{entity_type: type} = packet) when type in @unit_model_types do
    write_nonplayer_entity_model(writer, packet)
  end

  # NexusForever PlatformEntityModel: CreatureId 18 bits, QuestChecklistIdx 8 (the NonPlayer layout).
  defp write_entity_model(writer, %{entity_type: @entity_type_platform} = packet) do
    write_nonplayer_entity_model(writer, packet)
  end

  # NexusForever MailboxEntityModel, DoorEntityModel, BindpointEntityModel,
  # HarvestUnitEntityModel and DestructibleEntityModel: CreatureId 18 bits.
  defp write_entity_model(writer, %{entity_type: type} = packet)
       when type in [
              @entity_type_mailbox,
              @entity_type_door,
              @entity_type_bind_point,
              @entity_type_harvest_unit,
              @entity_type_destructible
            ] do
    PacketWriter.write_bits(writer, packet.creature_id, 18)
  end

  # NexusForever InstancePortalEntityModel: CreatureId 18 bits, RemainingTimeMs 32
  # (0: a permanent portal).
  defp write_entity_model(writer, %{entity_type: @entity_type_instance_portal} = packet) do
    writer
    |> PacketWriter.write_bits(packet.creature_id, 18)
    |> PacketWriter.write_bits(Map.get(packet, :remaining_time_ms) || 0, 32)
  end

  defp write_entity_model(writer, %{entity_type: @entity_type_player} = packet) do
    write_player_entity_model(writer, packet)
  end

  # NexusForever PlugModel: SocketId 14, PlugId 15, PlugFlags 6.
  defp write_entity_model(writer, %{entity_type: @entity_type_plug} = packet) do
    writer
    |> PacketWriter.write_bits(packet.socket_id, 14)
    |> PacketWriter.write_bits(packet.plug_id, 15)
    |> PacketWriter.write_bits(packet.plug_flags, 6)
  end

  # Housing harvest plug (34) and plant ground (35): CreatureId 18, WorldSocket id 14.
  defp write_entity_model(writer, %{entity_type: type} = packet)
       when type in [@entity_type_housing_harvest_plug, @entity_type_housing_plant] do
    writer
    |> PacketWriter.write_bits(packet.creature_id, 18)
    |> PacketWriter.write_bits(packet.socket_id, 14)
  end

  defp write_entity_model(writer, %{entity_type: @entity_type_ghost} = packet) do
    write_ghost_entity_model(writer, packet)
  end

  # NexusForever PetEntityModel (a class pet: the Engineer's bots, the Esper's
  # Geist): CreatureId 18 bits, OwnerId uint32, Unknown1 15 bits, Name (wide
  # string).
  defp write_entity_model(writer, %{entity_type: @entity_type_pet} = packet) do
    writer
    |> PacketWriter.write_bits(packet.creature_id, 18)
    |> PacketWriter.write_bits(packet.owner_id, 32)
    |> PacketWriter.write_bits(0, 15)
    |> PacketWriter.write_wide_string(packet.pet_name || "")
  end

  # PinataLootEntityModel: CreatureId 18, ItemId 32, ItemCount 32, LootType 4.
  defp write_entity_model(writer, %{entity_type: @entity_type_pinata_loot} = packet) do
    writer
    |> PacketWriter.write_bits(packet.creature_id, 18)
    |> PacketWriter.write_bits(packet.item_id, 32)
    |> PacketWriter.write_bits(packet.item_count, 32)
    |> PacketWriter.write_bits(packet.loot_type, 4)
  end

  # NexusForever MountEntityModel: CreatureId 18 bits, UnitVehicleId 14 bits,
  # OwnerId uint32, passenger count 3 bits, then each passenger (VehiclePassenger:
  # SeatType 2 bits, SeatPosition 3 bits, UnitId uint32).
  defp write_entity_model(writer, %{entity_type: @entity_type_mount} = packet) do
    writer =
      writer
      |> PacketWriter.write_bits(packet.creature_id, 18)
      |> PacketWriter.write_bits(packet.unit_vehicle_id, 14)
      |> PacketWriter.write_bits(packet.owner_id, 32)
      |> PacketWriter.write_bits(length(packet.passengers), 3)

    Enum.reduce(packet.passengers, writer, fn p, w ->
      w
      |> PacketWriter.write_bits(p.seat_type, 2)
      |> PacketWriter.write_bits(p.seat_position, 3)
      |> PacketWriter.write_bits(p.unit_id, 32)
    end)
  end

  # A taxi (EntityType 9) or a vehicle (3): the client reads both with its Vehicle
  # model reader (ServerEntityCreate unpack 0x140096fa0, model table 0x140c1ea30: types 3
  # and 9 -> 0x140096750): CreatureId 18 bits, UnitVehicleId 14 bits, passenger
  # count 3 bits and the passengers. No OwnerId: NexusForever's TaxiEntityModel
  # has one, the client doesn't read it.
  defp write_entity_model(writer, %{entity_type: type} = packet)
       when type in [@entity_type_taxi, @entity_type_vehicle] do
    writer =
      writer
      |> PacketWriter.write_bits(packet.creature_id, 18)
      |> PacketWriter.write_bits(packet.unit_vehicle_id, 14)
      |> PacketWriter.write_bits(length(packet.passengers), 3)

    Enum.reduce(packet.passengers, writer, fn p, w ->
      w
      |> PacketWriter.write_bits(p.seat_type, 2)
      |> PacketWriter.write_bits(p.seat_position, 3)
      |> PacketWriter.write_bits(p.unit_id, 32)
    end)
  end

  # Default to player model for unknown types (shouldn't happen)
  # Every other type has its own model layout; writing one with the wrong layout
  # desynchronizes the rest of the packet, so refuse instead of guessing.
  defp write_entity_model(_writer, %{entity_type: type}) do
    raise ArgumentError, "no entity model writer for entity type #{inspect(type)}"
  end

  # NonPlayer entity model (creatures, NPCs)
  defp write_nonplayer_entity_model(writer, packet) do
    writer
    # CreatureId (18 bits)
    |> PacketWriter.write_bits(packet.creature_id, 18)
    # QuestChecklistIdx (8 bits)
    |> PacketWriter.write_bits(packet.quest_checklist_idx, 8)
  end

  # Player entity model
  defp write_player_entity_model(writer, packet) do
    writer
    # Id (uint64) - character ID
    |> PacketWriter.write_bits(packet.character_id, 64)
    # RealmId (14 bits)
    |> PacketWriter.write_bits(packet.realm_id || BezgelorCore.Realm.id(), 14)
    # Name (wide string)
    |> PacketWriter.write_character_name(packet.name)
    # Race (5 bits)
    |> PacketWriter.write_bits(packet.race, 5)
    # Class (5 bits)
    |> PacketWriter.write_bits(packet.class, 5)
    # Sex (2 bits)
    |> PacketWriter.write_bits(packet.sex, 2)
    # GroupId (uint64)
    |> PacketWriter.write_bits(packet.group_id, 64)
    # PetIdList count (8 bits) - empty
    |> PacketWriter.write_bits(0, 8)
    # GuildName (wide string), GuildType (4 bits) and GuildIds (5 bit count, uint64 each)
    |> PacketWriter.write_wide_string(packet.guild_name)
    |> PacketWriter.write_bits(packet.guild_type, 4)
    |> write_guild_ids(packet.guild_ids)
    # Bones count (6 bits)
    |> PacketWriter.write_bits(length(packet.bones), 6)
    |> write_bones(packet.bones)
    # PvPFlag (3 bits) - Disabled = 0
    |> PacketWriter.write_bits(0, 3)
    # Unknown4C (8 bits)
    |> PacketWriter.write_bits(0, 8)
    # Title (14 bits)
    |> PacketWriter.write_bits(packet.title, 14)
  end

  # Ghost entity model (NexusForever GhostEntityModel): a player model without
  # pets, PvP flag and Unknown4C.
  defp write_ghost_entity_model(writer, packet) do
    writer
    |> PacketWriter.write_bits(packet.character_id, 64)
    |> PacketWriter.write_bits(packet.realm_id || BezgelorCore.Realm.id(), 14)
    |> PacketWriter.write_character_name(packet.name)
    |> PacketWriter.write_bits(packet.race, 5)
    |> PacketWriter.write_bits(packet.class, 5)
    |> PacketWriter.write_bits(packet.sex, 2)
    |> PacketWriter.write_bits(packet.group_id, 64)
    # GuildName, GuildType, GuildIds
    |> PacketWriter.write_wide_string(packet.guild_name)
    |> PacketWriter.write_bits(packet.guild_type, 4)
    |> write_guild_ids(packet.guild_ids)
    |> PacketWriter.write_bits(length(packet.bones), 6)
    |> write_bones(packet.bones)
    |> PacketWriter.write_bits(packet.title, 14)
  end

  defp write_guild_ids(writer, ids) do
    ids = Enum.take(ids, 31)
    Enum.reduce(ids, PacketWriter.write_bits(writer, length(ids), 5), &PacketWriter.write_uint64(&2, &1))
  end

  defp write_bones(writer, []), do: writer

  defp write_bones(writer, [bone | rest]) do
    writer
    |> PacketWriter.write_float32_bits(bone)
    |> write_bones(rest)
  end

  # Write stats array - each stat is {stat_id, stat_type, value}
  # stat_type: 0 = Integer (value as uint32), 1 = Float (value as float32)
  defp write_stats(writer, []), do: writer

  defp write_stats(writer, [{stat_id, stat_type, value} | rest]) do
    writer
    # Stat enum (5 bits)
    |> PacketWriter.write_bits(stat_id, 5)
    # StatType (2 bits) - 0 = Integer, 1 = Float
    |> PacketWriter.write_bits(stat_type, 2)
    # Value - depends on type
    |> write_stat_value(stat_type, value)
    |> write_stats(rest)
  end

  defp write_stat_value(writer, 0, value) do
    # Integer type - write as uint32
    PacketWriter.write_bits(writer, trunc(value), 32)
  end

  defp write_stat_value(writer, 1, value) do
    # Float type - write as float32
    PacketWriter.write_float32_bits(writer, value / 1.0)
  end

  defp write_stat_value(writer, 2, value) do
    # Data type - value as uint32, then the data word (unused by spawns)
    writer
    |> PacketWriter.write_bits(trunc(value), 32)
    |> PacketWriter.write_bits(0, 32)
  end

  # Write properties array - each property is {property_id, base_value, value}
  # Both values are floats
  defp write_properties(writer, []), do: writer

  defp write_properties(writer, [{property_id, base_value, value} | rest]) do
    writer
    # Property enum (8 bits)
    |> PacketWriter.write_bits(property_id, 8)
    # BaseValue (float32)
    |> PacketWriter.write_float32_bits(base_value / 1.0)
    # Value (float32)
    |> PacketWriter.write_float32_bits(value / 1.0)
    |> write_properties(rest)
  end

  # Write visible items array - each item is {slot, display_id, colour_set_id, dye_data}
  defp write_visible_items(writer, []), do: writer

  defp write_visible_items(writer, [{slot, display_id, colour_set_id, dye_data} | rest]) do
    writer
    # Slot (7 bits)
    |> PacketWriter.write_bits(slot, 7)
    # DisplayId (15 bits)
    |> PacketWriter.write_bits(display_id, 15)
    # ColourSetId (14 bits)
    |> PacketWriter.write_bits(colour_set_id, 14)
    # DyeData (int32 - signed)
    |> write_signed_int32(dye_data)
    |> write_visible_items(rest)
  end

  defp write_signed_int32(writer, value) when value < 0 do
    # Two's complement for negative numbers
    unsigned = :erlang.band(value, 0xFFFFFFFF)
    PacketWriter.write_bits(writer, unsigned, 32)
  end

  defp write_signed_int32(writer, value) do
    PacketWriter.write_bits(writer, value, 32)
  end

  # NexusForever's commands for a fresh, stationary entity
  # (MovementManager.GetNetworkEntityCommands after each command group's
  # Initialise): Platform, Position, VelocityDefaults, MoveDefaults, Rotation,
  # Scale, StateDefault, ModeDefault.
  #
  # StateDefault matters: the client then derives the state, including bit 0x100
  # for Walk mode, and only with that bit does it lower a server-controlled unit
  # onto the ground (client movement tick 0x1405b5070). Explicit SetState(0)
  # leaves units floating wherever their position is above the terrain.
  defp write_default_commands(writer, %{initial_commands: :client_defaults} = packet) do
    writer
    |> PacketWriter.write_bits(8, 5)
    |> write_command(@cmd_set_platform, &PacketWriter.write_bits(&1, 0, 32))
    |> write_command(@cmd_set_position, fn w ->
      w
      |> PacketWriter.write_vector3(packet.position)
      |> PacketWriter.write_bits(0, 1)
    end)
    # Blend = false
    |> write_command(@cmd_set_velocity_defaults, &PacketWriter.write_bits(&1, 0, 1))
    |> write_command(@cmd_set_move_defaults, &PacketWriter.write_bits(&1, 0, 1))
    |> write_command(@cmd_set_rotation, fn w ->
      w
      |> PacketWriter.write_vector3(packet.rotation)
      |> PacketWriter.write_bits(0, 1)
    end)
    |> write_command(@cmd_set_scale, fn w ->
      w
      |> PacketWriter.write_packed_float(packet.scale || 1.0)
      |> PacketWriter.write_bits(0, 1)
    end)
    # Strafe = false
    |> write_command(@cmd_set_state_default, &PacketWriter.write_bits(&1, 0, 1))
    |> write_initial_mode(packet)
  end

  # Explicit zero velocity/move, state 0 and mode Walk (what NexusForever's
  # GetInitialNetworkEntityCommands sends when a loading entity needs
  # resynchronisation). Used for players.
  defp write_default_commands(writer, packet) do
    # 8 commands
    writer
    |> PacketWriter.write_bits(8, 5)
    # SetPlatform (1) - UnitId = 0
    |> write_command(@cmd_set_platform, fn w ->
      PacketWriter.write_bits(w, 0, 32)
    end)
    # SetPosition (2) - Position + Blend=false
    |> write_command(@cmd_set_position, fn w ->
      w
      |> PacketWriter.write_vector3(packet.position)
      |> PacketWriter.write_bits(0, 1)
    end)
    # SetVelocity (8) - Velocity = 0,0,0 + Blend=false
    |> write_command(@cmd_set_velocity, fn w ->
      w
      |> PacketWriter.write_packed_vector3({0.0, 0.0, 0.0})
      |> PacketWriter.write_bits(0, 1)
    end)
    # SetMove (11) - Move = 0,0,0 + Blend=false
    |> write_command(@cmd_set_move, fn w ->
      w
      |> PacketWriter.write_packed_vector3({0.0, 0.0, 0.0})
      |> PacketWriter.write_bits(0, 1)
    end)
    # SetRotation (14) - Rotation + Blend=false
    |> write_command(@cmd_set_rotation, fn w ->
      w
      |> PacketWriter.write_vector3(packet.rotation)
      |> PacketWriter.write_bits(0, 1)
    end)
    # SetScale (22) - Scale (1.0 unless the spawn says) + Blend=false
    |> write_command(@cmd_set_scale, fn w ->
      w
      |> PacketWriter.write_packed_float(packet.scale || 1.0)
      |> PacketWriter.write_bits(0, 1)
    end)
    # SetState (24) - StateFlags = 0
    |> write_command(@cmd_set_state, fn w ->
      PacketWriter.write_bits(w, 0, 32)
    end)
    # SetMode (27) - ModeType = 0 (Ground), or the packet's mode
    |> write_command(@cmd_set_mode, fn w ->
      PacketWriter.write_bits(w, packet.mode || 0, 32)
    end)
  end

  # ModeDefault (an unused bit): the client's mode default is always 0, ground (its
  # evaluator 0x1407832f0 writes 0). A hover creature gets SetMode 2 instead (`creature_mode/2`).
  defp write_initial_mode(writer, %{mode: mode}) when is_integer(mode),
    do: write_command(writer, @cmd_set_mode, &PacketWriter.write_bits(&1, mode, 32))

  defp write_initial_mode(writer, _packet),
    do: write_command(writer, @cmd_set_mode_default, &PacketWriter.write_bits(&1, 0, 1))

  defp write_command(writer, command_id, write_model_fn) do
    writer
    |> PacketWriter.write_bits(command_id, 5)
    |> write_model_fn.()
  end

  @doc """
  Create an entity create packet from character data and spawn location.

  Spawn location maps have:
  - world_id: integer
  - position: {x, y, z} tuple
  - rotation: {rx, ry, rz} tuple
  - max_health, health (optional): the player's vitals (PlayerProperties'
    BaseHealth); without them a 200 + 50 per level placeholder
  - max_shield, shield (optional): the player's shield (property 41 and Stat 20). The client
    draws no shield bar on the unit without the maximum
  - absorb (optional): what the player's absorb has left (Stat 22)
  - dead (optional): true for a dead player, created with health 0. The client
    derives a unit's dead state from that stat alone (create 0x140456960: dead
    when Health is 0, then the unit death 0x14045e740 puts it in the dead pose),
    so a player who comes into view later sees the corpse lying
  """
  @spec from_character(map(), map()) :: t()
  def from_character(character, spawn) do
    require Logger

    # Generate GUID for player entity
    player_guid = BezgelorCore.EntityId.player(character.id)

    # Extract position and rotation from spawn tuples
    {x, y, z} = spawn.position

    # Get bones from appearance if available
    bones =
      case character do
        %{appearance: %{bones: bones}} when is_list(bones) -> bones
        _ -> []
      end

    # Health must be > 0 or the player spawns dead (wanted only with `:dead`).
    # The caller gives the player's real vitals in `spawn` (`:max_health` from
    # PlayerProperties' BaseHealth, and `:health`, BezgelorProtocol.MapEntry and
    # the zone); 200 + 50 per level is only a fallback for callers that don't
    # know them.
    level = character.level || 1
    max_health = vital(spawn[:max_health]) || 200 + level * 50
    health =
      if spawn[:dead] == true, do: 0, else: min(vital(spawn[:health]) || max_health, max_health)

    # Endurance (Stat Resource0) and Dash start full (NexusForever
    # Player.Initialise sets Dash 200 and Resource0 500): the sprint meter
    # and the client's own dash check read them. `spawn` gives their maximums
    # (properties ResourceMax_0 / ResourceMax_7).
    resources =
      for {stat, key} <- [{@stat_resource0, :endurance}, {@stat_dash, :dash}],
          value = spawn[key],
          is_number(value) and value > 0,
          do: {stat, @stat_type_float, value / 1}

    max_shield = vital(spawn[:max_shield])
    shield = if max_shield, do: [{@stat_shield, @stat_type_integer, min(spawn[:shield] || max_shield, max_shield)}], else: []

    absorb = if value = vital(spawn[:absorb]), do: [{@stat_absorb, @stat_type_integer, value}], else: []

    stats =
      [
        {@stat_health, @stat_type_integer, health},
        {@stat_level, @stat_type_integer, level},
        {@stat_sheathed, @stat_type_integer, 1}
      ] ++ resources ++ shield ++ absorb

    # Build properties - BaseHealth (Property 7) is required for max health display
    # Property format: {property_id, base_value, value} - both floats
    properties = [
      {@property_base_health, max_health / 1.0, max_health / 1.0}
      | if(max_shield, do: [{@property_shield_capacity_max, max_shield / 1.0, max_shield / 1.0}], else: [])
    ]

    visible_items = player_visuals(character)
    {guild_name, guild_type, guild_ids} = nameplate_fields(character)

    %__MODULE__{
      guid: player_guid,
      entity_type: @entity_type_player,
      character_id: character.id,
      realm_id: BezgelorCore.Realm.id(),
      name: character.name,
      race: character.race || 1,
      class: character.class || 1,
      sex: character.sex || 0,
      group_id: 0,
      bones: bones,
      title: Map.get(character, :title) || 0,
      guild_name: guild_name,
      guild_type: guild_type,
      guild_ids: guild_ids,
      create_flags: 0,
      stats: stats,
      properties: properties,
      time: BezgelorCore.EntityClock.now(),
      visible_items: visible_items,
      faction1: character.faction_id || 166,
      faction2: character.faction_id || 166,
      display_info: 0,
      outfit_info: 0,
      position: {x, y, z},
      # Rotation vector as the client sends it in SetRotation (yaw is the first
      # component, as in NexusForever); pass it through unchanged.
      rotation: spawn.rotation
    }
  end

  defp vital(value) when is_number(value) and value >= 1, do: trunc(value)
  defp vital(_value), do: nil

  # The nameplate guild and the guilds of a character (BezgelorWorld.Guild.Manager,
  # an ETS read; none when the world application isn't running).
  # The line under the name is a bot's label ("Bot", "Companion"), whatever guild it is in.
  defp nameplate_fields(character) do
    case character.name && BezgelorDb.BotNames.label(character.name) do
      nil -> guild_fields(character.id)
      label -> {label, @guild_type_guild, []}
    end
  end

  defp guild_fields(character_id) do
    {name, type} = BezgelorWorld.Guild.Manager.nameplate_info(character_id)
    {name, type, BezgelorWorld.Guild.Manager.guild_ids(character_id)}
  rescue
    _ -> {"", 0, []}
  end

  @doc """
  The ghost a dead player controls (NexusForever `GhostEntity.Initialise`): the
  owner's name, race, class, sex, level, factions, appearance and position,
  with 101 health, sheathed, and the default birth sequence. `player` is the
  owner's ServerEntityCreate (from `from_character/2`).
  """
  @spec ghost(t(), non_neg_integer(), {float(), float(), float()}, {float(), float(), float()}) ::
          t()
  def ghost(%__MODULE__{} = player, ghost_guid, position, rotation) do
    level =
      Enum.find_value(player.stats, 1, fn
        {@stat_level, _type, level} -> level
        _ -> nil
      end)

    %{
      player
      | guid: ghost_guid,
        entity_type: @entity_type_ghost,
        create_flags: 0x01,
        stats: [
          {@stat_health, @stat_type_integer, 101},
          {@stat_level, @stat_type_integer, level},
          {@stat_sheathed, @stat_type_integer, 1}
        ],
        properties: [{@property_base_health, 101.0, 101.0}],
        time: BezgelorCore.EntityClock.now(),
        position: position,
        rotation: rotation
    }
  end

  @doc """
  A player's mount (NexusForever `MountEntity` / `VehicleEntity.Initialise`):
  entity type 7 with its creature, UnitVehicle, owner and passengers; Health
  800, Level 3 and Sheathed 800 (NexusForever's placeholder stats, "temp") and
  BaseHealth 800, or the `:health`, `:max_health` and `:level` of a vehicle that fights
  with its own (the client draws them in the pilot's frame); at the owner's position and facing, with the creature's
  display info and the default commands of a new entity.

  `mount` has `:guid, :creature_id, :vehicle_id, :owner_id, :display_info,
  :position, :rotation, :passengers, :faction`, `:visible_items` (its flair, as
  item visuals) and `:create_flags` (UseDefaultBirthSequence 0x01 when it
  appears, Immediate 0x02 for later viewers, as NexusForever's
  MountEntity.OnAddToMap). With `vehicle: true` it is a Vehicle (3) instead: the client's player
  is then in a vehicle and not mounted, and their frame shows the vehicle's health (TargetFrame.lua,
  `IsInVehicle`).
  """
  @spec mount(map()) :: t()
  def mount(mount) do
    max_health = Map.get(mount, :max_health) || 800

    %__MODULE__{
      guid: mount.guid,
      entity_type: if(Map.get(mount, :vehicle, false), do: @entity_type_vehicle, else: @entity_type_mount),
      creature_id: mount.creature_id,
      unit_vehicle_id: mount.vehicle_id,
      owner_id: mount.owner_id,
      passengers: Map.get(mount, :passengers, []),
      create_flags: Map.get(mount, :create_flags, 0x01),
      stats: [
        {@stat_health, @stat_type_integer, Map.get(mount, :health) || 800},
        {@stat_level, @stat_type_integer, Map.get(mount, :level) || 3},
        {@stat_sheathed, @stat_type_integer, 800}
      ],
      properties: [{@property_base_health, max_health / 1, max_health / 1}],
      time: BezgelorCore.EntityClock.now(),
      faction1: Map.get(mount, :faction, 0),
      faction2: Map.get(mount, :faction, 0),
      display_info: Map.get(mount, :display_info, 0),
      visible_items: Map.get(mount, :visible_items, []),
      position: mount.position,
      rotation: mount.rotation,
      initial_commands: :client_defaults
    }
  end

  @doc """
  A taxi vehicle (EntityType 9, `BezgelorWorld.Zone.TaxiVehicle`): its creature,
  UnitVehicle and passengers, with the creature's display info and faction;
  Health 800, Level 3 and BaseHealth 800 like a mount (NexusForever's vehicle
  placeholders), or its `:level`. Its commands are explicit (state 0, not lowered onto the
  ground): it is created at the passenger and then flown along a spline.

  Its StandState (Stat 12) is the taxi model's animated-prop state: State0 (3)
  on the ground, State1 (4) flying (`BezgelorWorld.Zone.TaxiVehicle`).

  `taxi` has `:guid, :creature_id, :vehicle_id, :display_info, :faction,
  :position, :rotation` and optionally `:passengers`, `:create_flags`
  (UseDefaultBirthSequence 0x01 when it appears, Immediate 0x02 for later viewers)
  and `:stand_state` (State1, flying, by default).
  """
  @spec taxi(map()) :: t()
  def taxi(taxi) do
    %__MODULE__{
      guid: taxi.guid,
      entity_type: @entity_type_taxi,
      creature_id: taxi.creature_id,
      unit_vehicle_id: taxi.vehicle_id,
      passengers: Map.get(taxi, :passengers, []),
      create_flags: Map.get(taxi, :create_flags, 0x01),
      stats: [
        {@stat_health, @stat_type_integer, 800},
        {@stat_level, @stat_type_integer, Map.get(taxi, :level) || 3},
        {@stat_stand_state, @stat_type_data, Map.get(taxi, :stand_state, 4)}
      ],
      properties: [{@property_base_health, 800.0, 800.0}],
      time: BezgelorCore.EntityClock.now(),
      faction1: Map.get(taxi, :faction, 0),
      faction2: Map.get(taxi, :faction, 0),
      display_info: Map.get(taxi, :display_info, 0),
      position: taxi.position,
      rotation: taxi.rotation,
      initial_commands: :explicit
    }
  end

  @doc """
  A player's vanity pet (NexusForever `PetEntity.Initialise`): entity type 24
  with its creature, owner and name; Health 800, Level 3, Sheathed 0 and
  BaseHealth 800 (NexusForever's placeholders), the creature's display info, at
  `position` facing `rotation`, with the default commands of a new entity.

  `pet` has `:guid, :creature_id, :owner_id, :display_info, :position, :rotation`
  and optionally `:name`, `:faction` (the owner's) and `:create_flags`
  (UseDefaultBirthSequence 0x01 when it appears, Immediate 0x02 for later viewers).
  """
  @spec vanity_pet(map()) :: t()
  def vanity_pet(pet) do
    %__MODULE__{
      guid: pet.guid,
      entity_type: @entity_type_pet,
      creature_id: pet.creature_id,
      owner_id: pet.owner_id,
      pet_name: Map.get(pet, :name, ""),
      create_flags: Map.get(pet, :create_flags, 0x01),
      stats: [
        {@stat_health, @stat_type_integer, 800},
        {@stat_level, @stat_type_integer, 3},
        {@stat_sheathed, @stat_type_integer, 0}
      ],
      properties: [{@property_base_health, 800.0, 800.0}],
      time: BezgelorCore.EntityClock.now(),
      faction1: Map.get(pet, :faction, 0),
      faction2: Map.get(pet, :faction, 0),
      display_info: Map.get(pet, :display_info, 0),
      position: pet.position,
      rotation: pet.rotation,
      initial_commands: :client_defaults
    }
  end

  @doc """
  A player's visible items as `{slot, display_id, colour_set_id, dye_data}`:
  its appearance (body) visuals followed by its equipped gear visuals and its
  guild's holomark (`BezgelorProtocol.Holomark`). With
  `default_gear: true` (entity creation), class default gear stands in when
  nothing visible is equipped; a visual update after unequipping must not.
  The worn items and costume come from `BezgelorDb.WornCache`: a zone entry
  describes every player in the zone.
  """
  @spec player_visuals(map(), keyword()) :: [tuple()]
  def player_visuals(character, opts \\ [default_gear: true]) do
    # Each appearance visual is %{slot: n, display_id: n} or with string keys
    appearance_items =
      case character do
        %{appearance: %{visuals: visuals}} when is_list(visuals) ->
          Enum.map(visuals, fn visual ->
            slot = visual[:slot] || visual["slot"] || 0
            display_id = visual[:display_id] || visual["display_id"] || 0
            colour_set_id = visual[:colour_set_id] || visual["colour_set_id"] || 0
            dye_data = visual[:dye_data] || visual["dye_data"] || 0
            {slot, display_id, colour_set_id, dye_data}
          end)

        _ ->
          []
      end

    gear =
      if Keyword.get(opts, :default_gear, true) do
        get_gear_visuals(character.id, character.class)
      else
        character.id
        |> WornCache.equipped()
        |> BezgelorProtocol.EquippedSlot.coloured_visuals()
      end

    # The worn costume (BezgelorProtocol.Appearance) lies over the gear.
    gear = BezgelorProtocol.Appearance.apply_costume(gear, BezgelorProtocol.Appearance.worn_costume(character.id))

    appearance_items ++ gear ++ holomark_visuals(character)
  end

  # Of the guild on the nameplate (NexusForever `GuildManager.UpdateGuildAffiliation`).
  defp holomark_visuals(character) do
    BezgelorProtocol.Holomark.visuals(
      BezgelorWorld.Guild.Manager.holomark(character.id),
      Map.get(character, :flags)
    )
  rescue
    UndefinedFunctionError -> []
  end

  @doc """
  Create an entity create packet from an Entity struct.
  Used by WorldEntryHandler when spawning entities after world loading.
  """
  @spec from_entity(struct()) :: t()
  def from_entity(entity) do
    # Extract position and rotation tuples
    {pos_x, pos_y, pos_z} = entity.position || {0.0, 0.0, 0.0}
    rotation = entity.rotation || {0.0, 0.0, 0.0}

    # Build stats from entity - health must be > 0 to be alive
    health = entity.health || 250
    level = entity.level || 1
    max_health = entity.max_health || health

    stats = [
      {@stat_health, @stat_type_integer, health},
      {@stat_level, @stat_type_integer, level},
      {@stat_sheathed, @stat_type_integer, 1}
    ]

    # Properties - BaseHealth for max health display
    properties = [
      {@property_base_health, max_health / 1.0, max_health / 1.0}
    ]

    %__MODULE__{
      guid: entity.guid,
      entity_type: @entity_type_player,
      character_id: entity.account_id || 0,
      realm_id: BezgelorCore.Realm.id(),
      name: entity.name || "",
      race: 1,
      class: 1,
      sex: 0,
      group_id: 0,
      bones: [],
      title: 0,
      create_flags: 0,
      stats: stats,
      properties: properties,
      time: BezgelorCore.EntityClock.now(),
      faction1: entity.faction || 166,
      faction2: entity.faction || 166,
      display_info: entity.display_info || 0,
      outfit_info: 0,
      position: {pos_x, pos_y, pos_z},
      rotation: rotation
    }
  end

  @doc """
  A PinataLoot entity (type 18): a loot drop on the ground whose unit id is
  the drop's LootUnitId.

  `attrs`: `:creature_id` (the pinata creature, LootPinataInfo.creature2IdChest),
  `:item_id`, `:item_count`, `:loot_type` (LootItemType id), `:position`, and
  optionally `:rotation`, `:faction` (default 0: neutral to everyone),
  `:display_info`. Like a Simple entity it carries health 1 and level 1, and
  explicit initial commands at its position.
  """
  @spec pinata_loot(non_neg_integer(), map()) :: t()
  def pinata_loot(guid, attrs) do
    faction = Map.get(attrs, :faction, 0)

    %__MODULE__{
      guid: guid,
      entity_type: @entity_type_pinata_loot,
      creature_id: Map.fetch!(attrs, :creature_id),
      item_id: Map.get(attrs, :item_id, 0),
      item_count: Map.get(attrs, :item_count, 1),
      loot_type: Map.get(attrs, :loot_type, 0),
      stats: [
        {@stat_health, @stat_type_integer, 1},
        {@stat_level, @stat_type_integer, 1}
      ],
      time: BezgelorCore.EntityClock.now(),
      faction1: faction,
      faction2: faction,
      display_info: Map.get(attrs, :display_info, 0),
      position: Map.fetch!(attrs, :position),
      rotation: Map.get(attrs, :rotation, {0.0, 0.0, 0.0}),
      initial_commands: :explicit
    }
  end

  @doc """
  Create a creature entity packet from creature data.

  ## Parameters

  - `creature_state` - Creature state from CreatureManager containing:
    - `entity` - The Entity struct with guid, position, health, etc.
    - `template` - CreatureTemplate with creature_id, level, faction, display_info
    - `spawn_def` - Optional spawn definition with faction/display overrides

  ## Examples

      iex> ServerEntityCreate.from_creature(creature_state)
      %ServerEntityCreate{entity_type: 0, creature_id: 2370, ...}
  """
  @spec from_creature(map()) :: t()
  def from_creature(%{entity: entity, template: template} = creature_state) do
    # Extract position and rotation
    {pos_x, pos_y, pos_z} = entity.position || {0.0, 0.0, 0.0}
    rotation = entity.rotation || {0.0, 0.0, 0.0}

    # Get creature_id from entity (set during spawn) or template
    creature_id = entity.creature_id || template.id || 0

    # Get spawn_def for faction/display overrides
    spawn_def = Map.get(creature_state, :spawn_def, %{})

    {faction, faction2} = creature_factions(creature_state)

    # Get display_info from spawn_def, entity, or template
    display_info =
      cond do
        spawn_def[:display_info] && spawn_def[:display_info] > 0 -> spawn_def[:display_info]
        entity.display_info && entity.display_info > 0 -> entity.display_info
        template.display_info && template.display_info > 0 -> template.display_info
        true -> 0
      end

    # Build stats - creatures need health and level
    health = entity.health || template.max_health || 100
    max_health = entity.max_health || template.max_health || health
    health = BezgelorProtocol.ShownHealth.of(health, max_health)
    level = entity.level || template.level || 1

    # A harvest node captured with its health is sent with it, its level and its maximum, so the
    # client shows a unit that can be attacked. So is a quest object of the harvest unit type (one
    # that needs no tradeskill: the Osun Ore Deposits of "Exanite Examination", the Fallen Trees of
    # "A Fiery Escape"), which is there to be destroyed: NexusForever's capture holds Health and Level
    # for every one of them, and sent plain the client offered nothing to attack. And so is a
    # Destructible, captured with the same two.
    node? =
      spawn_def[:entity_type] == @entity_type_destructible or
        (spawn_def[:entity_type] == @entity_type_harvest_unit and
           (captured_health?(spawn_def[:stat_overrides]) or quest_object?(creature_id)))

    mailbox? =
      spawn_def[:entity_type] in [
        @entity_type_mailbox,
        @entity_type_platform,
        @entity_type_bind_point,
        @entity_type_instance_portal,
        @entity_type_harvest_unit,
        @entity_type_housing_harvest_plug,
        @entity_type_housing_plant
      ] and not node?

    door? = spawn_def[:entity_type] == @entity_type_door

    # A Simple unit (a quest giver who only stands there, a panel, a chest, a corpse to search) has no
    # health, level or maximum of its own: NexusForever's capture holds none for any of its 18,055 Simple
    # spawns, while it holds both for nearly every non-player. The client shows a unit without health with
    # its name alone; sent with health, it got a bar below it (issue 2242). Nothing can attack one
    # (`BezgelorWorld.Spell.Unit.attackable?/1`); one a script has hurt or killed is still sent as it is.
    simple? =
      spawn_def[:entity_type] == @entity_type_simple and health > 0 and health >= max_health

    # A mailbox, a bind point or a harvest node captured without health is a plain world entity
    # (NexusForever MailboxEntity, BindPointEntity, HarvestUnitEntity): only the stats captured
    # with its spawn, no health, level or properties. A door (NexusForever DoorEntity) has 101 health ("sniffs showed all
    # doors had 101hp") and its StandState: State0 (3) closed, State1 (4) open.
    stats =
      merge_spawn_stats(
        cond do
          spawn_def[:entity_type] == @entity_type_housing_plant ->
            [{@stat_health, @stat_type_integer, Map.get(spawn_def, :health) || health}]

          mailbox? ->
            []

          door? ->
            [
              {@stat_health, @stat_type_integer, @door_health},
              {@stat_stand_state, @stat_type_data, if(Map.get(creature_state, :door_open), do: 4, else: 3)}
            ]

          node? ->
            [
              {@stat_health, @stat_type_integer, health},
              {@stat_level, @stat_type_integer, level}
            ]

          simple? ->
            resting_stat(creature_state, creature_id)

          true ->
            [
              {@stat_health, @stat_type_integer, health},
              {@stat_level, @stat_type_integer, level},
              {@stat_sheathed, @stat_type_integer, 0}
            ] ++
              shield_stat(creature_state) ++
              resting_stat(creature_state, creature_id)
        end,
        spawn_def[:stat_overrides]
      )

    stats = door_stand_state(stats, creature_state)
    standing = standing_mode(creature_state)
    stats = node_stand_state(stats, spawn_def, creature_id)

    # Properties - BaseHealth for max health display
    properties =
      cond do
        mailbox? or simple? -> []
        door? -> [{@property_base_health, @door_health / 1.0, @door_health / 1.0}]
        true -> [{@property_base_health, max_health / 1.0, max_health / 1.0}] ++ shield_max(creature_state) ++ armor_threshold(spawn_def)
      end

    # Get outfit_info from entity (populated from creature data), spawn_def, or default
    outfit_info =
      cond do
        entity.outfit_info && entity.outfit_info > 0 -> entity.outfit_info
        spawn_def[:outfit_info] && spawn_def[:outfit_info] > 0 -> spawn_def[:outfit_info]
        true -> 0
      end

    %__MODULE__{
      guid: entity.guid,
      entity_type: spawn_entity_type(spawn_def),
      creature_id: creature_id,
      # A world vehicle's seats and who sits in them (BezgelorWorld.Zone.VehicleSeats).
      unit_vehicle_id: spawn_def[:unit_vehicle_id] || 0,
      passengers: Map.get(creature_state, :passengers) || [],
      quest_checklist_idx: spawn_def[:quest_checklist_idx] || 0,
      active_prop_id: spawn_def[:active_prop_id] || 0,
      socket_id: spawn_def[:socket_id] || 0,
      unit_name_id: BezgelorData.UnitNameGroups.name_id(creature_id),
      # (a pet's owner, or the unit a spawn belongs to: a Subdue's Disarmed Weapon, Zone.SubdueHooks)
      owner_id: get_in(spawn_def, [:pet, :owner]) || spawn_def[:owner] || 0,
      create_flags: creature_create_flags(spawn_def) + stealth_flag(creature_id),
      stats: stats,
      properties: properties,
      time: BezgelorCore.EntityClock.now(),
      # (`{slot, display_id, colour_set_id, dye_data}`: a Disarmed Weapon shows its player's weapon)
      visible_items: spawn_def[:visible_items] || [],
      faction1: faction,
      faction2: faction2,
      display_info: display_info,
      outfit_info: outfit_info,
      position: {pos_x, pos_y, pos_z},
      rotation: rotation,
      # `keep_height` (a scene prop, BezgelorWorld.Zone.SceneProps): the explicit state 0,
      # without the Walk bit 0x100 the client lowers a unit onto the terrain with.
      # (So is one on a prop of the map, where it walks, while it is there: `standing_mode/1`.)
      initial_commands:
        if(spawn_def[:keep_height] || standing in [:raised, {:ashore, :raised}],
          do: :explicit,
          else: :client_defaults
        ),
      # (a spawn's own `mode`: 3, Free, for a unit placed tipped over, whose pitch and roll the client
      # applies only outside the Walk mode, BezgelorWorld.Zone.ScriptHooks)
      # (one that swims is made swimming where it does)
      mode:
        spawn_def[:mode] || creature_mode(creature_state, creature_id) ||
          if(standing == :swim, do: @mode_swim),
      # (a spawn's own `scale`: a stand-in drawn at another creature's size, Scripts.InfestationShip's sealed breach)
      scale: spawn_def[:scale] || 1.0,
      # A spell its spawn makes it wear (`BezgelorProtocol.StandingSpells`), except on a corpse and on one that thawed.
      spell_inits:
        if(Map.get(Map.get(creature_state, :ai, %{}), :state) == :dead or Map.get(creature_state, :thawed) == true,
          do: [],
          else: StandingSpells.spell_inits(creature_id, entity.guid)
        )
    }
  end

  @doc """
  The movement mode a creature has by itself, the one it is created in: its spawn's own `mode`, else
  `creature_mode/2`'s, else 0 (Walk). For what sets a mode later on (a patrol's launch).
  """
  @spec movement_mode(map()) :: non_neg_integer()
  def movement_mode(%{entity: entity} = creature_state) do
    spawn_def = Map.get(creature_state, :spawn_def) || %{}
    spawn_def[:mode] || creature_mode(creature_state, entity.creature_id) || 0
  end

  # How far from the nearest of its places a creature is still on their prop, in a fight and when it was thrown or died there, and how
  # far above or below that place (designed).
  @prop_reach 6.0
  @prop_close 2.0
  @prop_level 1.0
  # How far the client takes a unit in Walk mode down to the terrain (its movement tick).
  @client_lowers 2.0

  @doc """
  The mode a creature takes its idle walks in, for `CreatureMovement.path_commands/3`: `:raised` for one in Walk mode that walks on
  a prop of the map (`raised` in its spawn definition: its home and the places it walks to, `BezgelorWorld.Zone.CreatureWander`),
  else `movement_mode/1`.

  With `points`, for the way of one that fights, or the spot it stops at: `:raised` only when each of them is on its prop, as far as
  those places tell, or so far over the terrain that the client could not take it down there. Anywhere else the client stands it on
  the ground, as every other creature.

  One that swims (`swims?/1`): `:swim` on its idle ways, and with `points` when all of them are in the water; else
  `{:ashore, mode}`, so that nobody swims over land.
  """
  @spec walk_mode(map(), [{number(), number(), number()}] | nil) :: CreatureMovement.mode()
  def walk_mode(creature_state, points \\ nil) do
    cond do
      not swims?(creature_state) -> on_foot(creature_state, points)
      points == nil or in_water?(creature_state, points) -> :swim
      true -> {:ashore, on_foot(creature_state, points)}
    end
  end

  defp on_foot(creature_state, points) do
    places = places_on_prop(creature_state)

    if places != [] and
         (points == nil or
            Enum.all?(points, &(near?(&1, places, @prop_reach) or high?(creature_state, &1)))),
       do: :raised,
       else: movement_mode(creature_state)
  end

  @doc """
  Does it swim (`swims` in its spawn definition, set once when it is made: `BezgelorWorld.Zone.CreatureWander.spawned/1`)?
  The client picks a unit's animations by its mode (ModelSequenceByMode), and the models of fish have none for a walk, an
  attack, a wound, or a death in Walk mode: they are stiff there. In Swim mode they have all of them.
  """
  @spec swims?(map()) :: boolean()
  def swims?(%{spawn_def: %{swims: surface}} = creature_state) when surface not in [false, nil],
    do: movement_mode(creature_state) == 0

  def swims?(_creature_state), do: false

  @doc "The mode a creature takes its route in (`CreatureMovement.spline_commands/3`): `:swim` for one that swims, else `movement_mode/1`."
  @spec route_mode(map()) :: non_neg_integer() | :swim
  def route_mode(creature_state),
    do: if(swims?(creature_state), do: :swim, else: movement_mode(creature_state))

  # Is it in the water at each of these points: not over the surface its home is under, and the water there not shallow? Where no
  # terrain is known, the point itself has to be that far down.
  @shallow 1.0
  defp in_water?(%{spawn_def: %{swims: surface}} = creature_state, points)
       when is_number(surface) do
    Enum.all?(points, fn {x, y, z} ->
      y <= surface and
        surface - (Terrain.height_at(Map.get(creature_state, :world_id), x, z) || y) >= @shallow
    end)
  end

  # (the height of the water over its home is not known: it swims there only)
  defp in_water?(_creature_state, _points), do: false

  @doc """
  As `walk_mode/1`, for one that is at `point` or sets out from there with nobody to fight: one that swims was perhaps thrown
  ashore, or left there when its fight ended, and is on foot until it is back in the water or at a place of its own.
  """
  @spec idle_mode(map(), {number(), number(), number()}) :: CreatureMovement.mode()
  def idle_mode(%{spawn_def: %{swims: surface}} = creature_state, point)
      when is_number(surface) do
    own = List.wrap(Map.get(creature_state, :spawn_position)) ++ places_on_prop(creature_state)

    if own != [] and near?(point, own, @prop_close),
      do: walk_mode(creature_state),
      else: walk_mode(creature_state, [point])
  end

  def idle_mode(creature_state, _point), do: walk_mode(creature_state)

  @doc """
  As `walk_mode/2`, for one that something threw to `point`, or that died there. It keeps the height it had, so its places tell only
  close by whether the prop is still under it: farther away the floors of the map do (`BezgelorData.Floors`, for single events).
  """
  @spec rest_mode(map(), {number(), number(), number()}) :: CreatureMovement.mode()
  def rest_mode(creature_state, point) do
    cond do
      not swims?(creature_state) -> at_rest(creature_state, point)
      in_water?(creature_state, [point]) -> :swim
      true -> {:ashore, at_rest(creature_state, point)}
    end
  end

  defp at_rest(creature_state, point) do
    places = places_on_prop(creature_state)

    if places != [] and (near?(point, places, @prop_close) or floor?(creature_state, point)),
      do: :raised,
      else: movement_mode(creature_state)
  end

  # Its home and the places it walks to, when it walks on a prop in Walk mode.
  defp places_on_prop(%{spawn_def: %{raised: [_ | _] = places}} = creature_state),
    do: if(movement_mode(creature_state) == 0, do: places, else: [])

  defp places_on_prop(_creature_state), do: []

  defp near?({x, y, z}, places, reach) do
    {off, level} =
      places
      |> Enum.map(fn {px, py, pz} -> {(px - x) * (px - x) + (pz - z) * (pz - z), abs(py - y)} end)
      |> Enum.min()

    off <= reach * reach and level <= @prop_level
  end

  # The client lowers a unit by 2 m at most: farther up it would only sink into what it stands on.
  defp high?(creature_state, {x, y, z}) do
    case Terrain.height_at(Map.get(creature_state, :world_id), x, z) do
      height when is_number(height) -> y - height > @client_lowers
      nil -> false
    end
  end

  # (Where the files know nothing its places tell, as in a fight.)
  defp floor?(creature_state, {x, y, z} = point) do
    case Floors.at(Map.get(creature_state, :world_id), x, z) do
      :unknown -> on_foot(creature_state, [point]) == :raised
      surfaces -> Enum.any?(surfaces, &match?({h, :floor} when abs(h - y) <= @prop_level, &1))
    end
  end

  # The mode of one who is seen for the first time: idle or on its way home it is on its walk, dead or in a fight where it is decides.
  defp standing_mode(%{entity: %{position: position}} = creature_state) do
    case Map.get(creature_state, :ai) do
      %{state: :dead} -> rest_mode(creature_state, position)
      %{state: :combat} -> walk_mode(creature_state, [position])
      _ -> idle_mode(creature_state, position)
    end
  end

  defp standing_mode(_creature_state), do: 0

  @mode_hover 2
  @flag_hover 0x1000
  @flag_swimmer 0x200
  @object_archetype 29

  @doc """
  The movement mode a creature is created in: 2 (hover) when its Creature2 `flags` carry 0x1000
  (hover) and it is neither an object (archetype 29) nor a swimmer (0x200), else nil (ModeDefault,
  which the client makes 0, ground).

  The client picks a unit's animations by its mode (unit +0x1088: ModelSequenceByMode; the death in
  0x14046e5f0: 2 Default_Hover_Death 621, 0 Default_Death 165). A hover model such as the Eeklu
  (Iruki Boldbeard) has only the hover set: in mode 0 its death resolves to Default_Stand and the
  corpse stays standing. Retail's mode for these units is not captured: designed
  (docs/design/designed-values.md, "Hover creatures"). The row is `creature_state[:creature_row]` when given,
  else the Creature2 row.
  """
  @spec creature_mode(map(), non_neg_integer()) :: non_neg_integer() | nil
  def creature_mode(creature_state, creature_id) do
    row = Map.get(creature_state, :creature_row) || creature_row(creature_id)

    if hover_row?(row),
      do: @mode_hover
  end

  defp hover_row?(%{} = row) do
    flags = Map.get(row, :flags) || 0

    (flags &&& @flag_hover) != 0 and (flags &&& @flag_swimmer) == 0 and
      Map.get(row, :creature2ArcheTypeId) != @object_archetype
  end

  defp hover_row?(_row), do: false

  defp creature_row(creature_id) do
    case BezgelorData.Store.get_creature_full(creature_id) do
      {:ok, row} -> row
      _ -> nil
    end
  rescue
    # (the creature table not loaded)
    ArgumentError -> nil
  end

  @doc """
  A creature's `{faction1, faction2}`: the spawn's factions, else the entity's,
  else 219 (neutral). The client uses Faction1, falling back to Faction2 when
  Faction1 doesn't resolve.
  """
  @spec creature_factions(map()) :: {non_neg_integer(), non_neg_integer()}
  def creature_factions(%{entity: entity} = creature_state) do
    spawn_def = Map.get(creature_state, :spawn_def) || %{}

    faction =
      cond do
        spawn_def[:faction1] && spawn_def[:faction1] > 0 -> spawn_def[:faction1]
        entity.faction && entity.faction > 0 -> entity.faction
        true -> 219
      end

    faction2 =
      if spawn_def[:faction2] && spawn_def[:faction2] > 0, do: spawn_def[:faction2], else: faction

    {faction, faction2}
  end

  # StandState values of the animated-prop states (NexusForever StandState; the client picks
  # AP_State0_Idle 1118, AP_State1_Idle 1120, AP_State2_Idle 1122 and AP_State3_Idle 6670 for
  # them, WildStar64.exe 0x14046e720 cases 3, 4, 5 and 0xb).
  @prop_stand_states %{"0" => 3, "1" => 4, "2" => 5, "3" => 11}

  defp pose_state(creature_state) do
    case Map.get(creature_state, :pose) do
      {state, _emote} -> state
      _ -> nil
    end
  end

  @doc """
  The StandState a creature is created in when its Creature2 description names one
  ("NPEU - Screen - Flavor - State3 - KLW", "Active Prop (State0)"), else nil.

  An animated prop's model shows one look per state: the New Player Experience's
  destination screens (PRP_DestinationScreen_*.m3) have Default_Stand and AP_State0-3_Idle,
  each on its own stretch of the model's timeline. A unit created with no StandState
  stat is in Stand (0), which the client plays as Default_Stand: the blank screen. Eight
  Creature2 rows name a state this way (the docking bays' screens and monitors among them);
  "Dead-State 2" (20725) is a corpse pose, not a prop state, and is not read.
  """
  @spec named_stand_state(non_neg_integer()) :: non_neg_integer() | nil
  def named_stand_state(creature_id) do
    with {:ok, %{description: description}} when is_binary(description) <- BezgelorData.get_creature(creature_id),
         [_, n] <- Regex.run(~r/\bState(\d)\b/, description) do
      Map.get(@prop_stand_states, n)
    else
      _ -> nil
    end
  rescue
    # (the creature table not loaded)
    ArgumentError -> nil
  end

  # NexusForever NonPlayerEntity sets HasInteractionPrereq for vendors. The client reads it as
  # the unit's Vendor activation (`@create_flag_has_interaction_prereq`), so it is a vendor's
  # alone: on a harvest node it gave every node a vendor prompt, and F or a right-click sent
  # the vendor interaction, which opened an empty shop named after the node and gathered at
  # once without the cast (#1737). A node's "F" comes from its invisible companion unit
  # (`BezgelorWorld.Zone.Creatures`, harvest_companion), whose press starts the gathering cast.
  defp creature_create_flags(spawn_def) do
    if(spawn_def[:vendor], do: @create_flag_has_interaction_prereq, else: 0) +
      if spawn_def[:birth], do: @create_flag_birth_sequence, else: 0
  end

  # A creature with a shield (BezgelorWorld.Zone.CreatureShield) is sent with what is left of it and its maximum.
  defp shield_stat(%{max_shield: max} = creature_state),
    do: [{@stat_shield, @stat_type_integer, Map.get(creature_state, :shield, max)}]

  defp shield_stat(_creature_state), do: []

  defp shield_max(%{max_shield: max}), do: [{@property_shield_capacity_max, max / 1.0, max / 1.0}]
  defp shield_max(_creature_state), do: []

  # IsStealthed: the client draws the unit see-through (`ServerUnitStealth`). The hidden Snowshadow Saboteur of "Spy Hunter" (5075,
  # GitHub #3741), "Stealthed No Combat" in the client's own words, is seen so by who hunts him in three recordings
  # (https://www.youtube.com/watch?v=NuFSMnbOvRQ&t=166s); with the flag the client shows the same.
  @create_flag_stealthed 0x10
  @stealthed [19_899]

  defp stealth_flag(creature_id) when creature_id in @stealthed, do: @create_flag_stealthed
  defp stealth_flag(_creature_id), do: 0

  # Per-spawn stats captured by NexusForever (entity_stats), e.g. the level a
  # creature was seen at, sheathed weapons, StandState (sitting, lying down).
  # They replace our computed values; Health and Shield are ours.
  # The maximum of a creature's interrupt armor is a property the client works
  # out from its own tables (CreatureLevel x Creature2Difficulty, or the
  # creature's Creature2OverrideProperties: -1, impervious, for 499 creatures,
  # most scripted bosses). The target frame draws the armor from that maximum,
  # so a creature whose script set its armor (`:interrupt_armor_max`) is
  # created with the maximum the server holds.
  defp armor_threshold(spawn_def) do
    case spawn_def[:interrupt_armor_max] do
      max when is_number(max) -> [{@property_interrupt_armor_threshold, max / 1.0, max / 1.0}]
      _ -> []
    end
  end

  # A resting creature in its rest pose (`BezgelorWorld.Zone.CreatureRest`: `{state, emote}`, the emote
  # follows in ServerEntityStandState), else the state its description names.
  defp resting_stat(creature_state, creature_id) do
    case pose_state(creature_state) || named_stand_state(creature_id) do
      nil -> []
      state -> [{@stat_stand_state, @stat_type_data, state}]
    end
  end

  defp captured_health?(overrides) when is_list(overrides),
    do: Enum.any?(overrides, &match?(%{stat_id: @stat_health, value: value} when value >= 1, &1))

  defp captured_health?(_overrides), do: false

  # A harvest unit's creature with harvesting data but no gathering tradeskill (TradeskillHarvestingInfo
  # tier 0): a quest object to destroy, not a gathering node.
  defp quest_object?(creature_id) when is_integer(creature_id),
    do: match?(%{tradeskill_id: nil}, BezgelorData.Tradeskills.harvest_node(creature_id))

  defp quest_object?(_creature_id), do: false

  defp merge_spawn_stats(stats, overrides) when is_list(overrides) do
    spawn_stats =
      for %{stat_id: id, value: value} <- overrides,
          type = Map.get(@spawn_stat_types, id),
          type != nil,
          do: {id, type, value}

    ids = MapSet.new(spawn_stats, &elem(&1, 0))
    Enum.reject(stats, fn {id, _, _} -> MapSet.member?(ids, id) end) ++ spawn_stats
  end

  defp merge_spawn_stats(stats, _overrides), do: stats

  # A unit a script opened or shut as a door (`{:door, _, :open | :close}`: a Door, or a Simple unit
  # such as Kel Ulgar's Osun Door, 59905) is created in that StandState, State1 (4) open or State0 (3)
  # shut, over a captured one, so a player who comes into view later sees it as it is.
  defp door_stand_state(stats, %{door_open: open?}) when is_boolean(open?),
    do: List.keystore(stats, @stat_stand_state, 0, {@stat_stand_state, @stat_type_data, if(open?, do: 4, else: 3)})

  defp door_stand_state(stats, _creature_state), do: stats

  # A mining or relic node is created dug in (BezgelorData.BurrowedNodes: StandState 7); the emote
  # that holds its Default_Cast_Burrow_Loop follows in ServerEntityStandState (CreatureView).
  defp node_stand_state(stats, %{entity_type: @entity_type_harvest_unit}, creature_id) do
    case BezgelorData.BurrowedNodes.pose(creature_id) do
      {state, _emote} ->
        List.keystore(stats, @stat_stand_state, 0, {@stat_stand_state, @stat_type_data, state})

      nil ->
        stats
    end
  end

  defp node_stand_state(stats, _spawn_def, _creature_id), do: stats

  defp spawn_entity_type(spawn_def) do
    case spawn_def[:entity_type] do
      type when type in @unit_model_types -> type
      # A vehicle needs its UnitVehicle (the model's seats); without one it is a plain unit.
      type when type in [@entity_type_vehicle, @entity_type_taxi] ->
        if (spawn_def[:unit_vehicle_id] || 0) > 0, do: type, else: @entity_type_nonplayer

      @entity_type_mailbox -> @entity_type_mailbox
      @entity_type_platform -> @entity_type_platform
      @entity_type_pet -> @entity_type_pet
      @entity_type_door -> @entity_type_door
      @entity_type_bind_point -> @entity_type_bind_point
      @entity_type_harvest_unit -> @entity_type_harvest_unit
      @entity_type_destructible -> @entity_type_destructible
      @entity_type_instance_portal -> @entity_type_instance_portal
      @entity_type_housing_harvest_plug -> @entity_type_housing_harvest_plug
      @entity_type_housing_plant -> @entity_type_housing_plant
      _ -> @entity_type_nonplayer
    end
  end

  # Get gear visuals for a character from their equipped inventory items
  # Falls back to class default visuals if inventory items have no display_id
  # Returns list of {slot, display_id, colour_set_id, dye_data} tuples
  defp get_gear_visuals(character_id, class_id) do
    # Get all equipped items for this character
    equipped_items = WornCache.equipped(character_id)

    # Try to get display_ids from inventory items using ItemDisplaySourceEntry lookup
    # Visible equipped items, keyed by the item's ItemSlot (ItemDisplaySourceEntry
    # resolves the display ids of items without one of their own)
    gear_from_inventory =
      equipped_items
      |> BezgelorProtocol.EquippedSlot.coloured_visuals()

    # If we have gear with display_ids, use that; otherwise fall back to class defaults
    if Enum.any?(gear_from_inventory) do
      gear_from_inventory
    else
      # Get default gear visuals based on class
      BezgelorData.Store.get_class_gear_visuals(class_id)
      |> Enum.map(fn %{slot: slot, display_id: display_id} ->
        {slot, display_id, 0, 0}
      end)
    end
  end
end
