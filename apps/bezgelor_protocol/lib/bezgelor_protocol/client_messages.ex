defmodule BezgelorProtocol.ClientMessages do
  @moduledoc """
  The messages a client sends, written the way the client's pack functions write them (bit-packed, no byte
  alignment). Each is the payload after the opcode, and is noted with its fields.

  For the programs that play a client: a bot's body (`apps/bezgelor_bots`) and the day-one bot of the tests.
  The layouts are the ones the handlers read.
  """

  alias BezgelorProtocol.PacketWriter

  @doc "ClientCharacterCreate: CharacterCreationId u32, Name wide string, Path 3, customisation u32 count + labels + values, bones u32 count + floats."
  def character_create(creation_id, name, path) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(creation_id)
    |> PacketWriter.write_wide_string(name)
    |> PacketWriter.write_bits(path, 3)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.to_binary()
  end

  @doc "ClientCharacterSelect: CharacterId u64."
  def character_select(id),
    do: PacketWriter.new() |> PacketWriter.write_uint64(id) |> PacketWriter.to_binary()

  @doc "ClientEnteredWorld: the client finished loading (u16, the zone it thinks it's in)."
  def entered_world(zone_id), do: <<zone_id::little-16>>

  @doc "ClientVendorPurchase: VendorIndex u32, VendorItemQty u32."
  def vendor_purchase(index, quantity),
    do:
      PacketWriter.new()
      |> PacketWriter.write_uint32(index)
      |> PacketWriter.write_uint32(quantity)
      |> PacketWriter.to_binary()

  @doc """
  ClientConvertResource: ResourceConversion 14, source units u32 (not conversions), item guid u64 (0 from
  the Convert window).
  """
  def convert_resource(conversion, amount, item_guid \\ 0),
    do:
      PacketWriter.new()
      |> PacketWriter.write_bits(conversion, 14)
      |> PacketWriter.write_uint32(amount)
      |> PacketWriter.write_uint64(item_guid)
      |> PacketWriter.to_binary()

  @doc "ClientPathExplorerProgressReport: PathMission 15, ExplorerNodeIndex 32 (the node the path action was made at)."
  def path_explorer_report(mission, index), do: bits([{mission, 15}, {index, 32}])

  @doc "ClientPathScientistRequestScanbot: scanbot profile id 32, a flag bit (the path action key held: 0)."
  def scientist_request_scanbot(profile \\ 1), do: bits([{profile, 32}, {0, 1}])

  @doc "ClientCastPathExplorerSearching: ClientSpellCastUniqueId 32, SearchRadiusBand 2, PathExplorerScavengerClue 14 (a dig)."
  def path_explorer_search(cast_id, clue), do: bits([{cast_id, 32}, {0, 2}, {clue, 14}])

  @doc "ClientPathSettlerImprovementBuildTier: PathSettlerImprovementGroup 14, Tier 32 (at the depot whose window is open)."
  def settler_build_tier(group, tier), do: bits([{group, 14}, {tier, 32}])

  @doc "ClientPurchaseFlightPath: count u32, then the TaxiRoute ids in travel order (u32 each)."
  def flight_path(route_ids), do: bits([{length(route_ids), 32} | Enum.map(route_ids, &{&1, 32})])

  @doc "ClientEntityInteract: UnitId u32, InteractionType 7 bits (TalkTo 0x25, Vendor 0x31, FlightPath 0x30)."
  def interact(unit, type \\ 0x25),
    do:
      PacketWriter.new()
      |> PacketWriter.write_uint32(unit)
      |> PacketWriter.write_bits(type, 7)
      |> PacketWriter.to_binary()

  @doc "ClientQuestAccept: ItemLocation (Location 9 bits, 300 = none; BagIndex u32), QuestId 15."
  def quest_accept(quest_id, location \\ 300, bag_index \\ 0) do
    PacketWriter.new()
    |> PacketWriter.write_bits(location, 9)
    |> PacketWriter.write_uint32(bag_index)
    |> PacketWriter.write_bits(quest_id, 15)
    |> PacketWriter.to_binary()
  end

  @doc "ClientQuestComplete: QuestId 15, RewardSelection 15, IsCommunicatorMsg 1."
  def quest_complete(quest_id, reward \\ 0, communicator \\ false) do
    PacketWriter.new()
    |> PacketWriter.write_bits(quest_id, 15)
    |> PacketWriter.write_bits(reward, 15)
    |> PacketWriter.write_bits(if(communicator, do: 1, else: 0), 1)
    |> PacketWriter.to_binary()
  end

  @doc "ClientCommunicatorAction: QuestId 15, Engaged 1."
  def communicator_action(quest_id, engaged \\ true),
    do: bits([{quest_id, 15}, {if(engaged, do: 1, else: 0), 1}])

  @doc "ClientActivateUnitCast: ClientCastId u32, UnitId u32."
  def activate_unit(cast_id, unit), do: <<cast_id::little-32, unit::little-32>>

  @doc "ClientSpellClientSideInteraction: the server's cast id u32, CSIResponse 3 bits (3 started, 1 success, 0 failure, 2 cancelled), base spell id + 1 (u32)."
  def csi_response(cast_id, response, base_plus_one) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(cast_id)
    |> PacketWriter.write_bits(response, 3)
    |> PacketWriter.write_bits(base_plus_one, 32)
    |> PacketWriter.to_binary()
  end

  @doc "ClientActivateUnit (press F on a unit with no activate spell)."
  def activate_plain(unit), do: <<unit::little-32>>

  @doc "ClientVehicleBoard: the unit, seat type 3 (the first free seat), seat position 0."
  def vehicle_board(unit), do: bits([{unit, 32}, {3, 2}, {0, 3}])

  @doc "ClientCastSpell: ClientSpellCastUniqueId u32, BagIndex u16, TargetUnitId u32, ButtonPressed 1."
  def cast_spell(cast_id, bag_index, target, pressed \\ true) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(cast_id)
    |> PacketWriter.write_uint16(bag_index)
    |> PacketWriter.write_uint32(target)
    |> PacketWriter.write_bits(if(pressed, do: 1, else: 0), 1)
    |> PacketWriter.to_binary()
  end

  @doc """
  ClientCastObjectiveAbility: ClientSpellCastUniqueId u32, Spell4Id 18 bits, TargetUnitId u32, Position
  (3 x float32: the point a ground-targeted spell is placed at; the bots place it at their feet).
  """
  def cast_objective_ability(cast_id, spell4_id, target, {x, y, z} \\ {0.0, 0.0, 0.0}) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(cast_id)
    |> PacketWriter.write_bits(spell4_id, 18)
    |> PacketWriter.write_uint32(target)
    |> PacketWriter.write_float32(x / 1)
    |> PacketWriter.write_float32(y / 1)
    |> PacketWriter.write_float32(z / 1)
    |> PacketWriter.to_binary()
  end

  @doc """
  ClientGameCommand: a press of button `index` of the action bar in ShortcutSet slot `set` (0 the vehicle's): the cast
  counter u32, the button and the slot 4 bits each, the target's UnitId u32 and Position (3 x float32).
  """
  def bar_button(cast_id, set, index, target, {x, y, z} \\ {0.0, 0.0, 0.0}) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(cast_id)
    |> PacketWriter.write_bits(index, 4)
    |> PacketWriter.write_bits(set, 4)
    |> PacketWriter.write_uint32(target)
    |> PacketWriter.write_float32(x / 1)
    |> PacketWriter.write_float32(y / 1)
    |> PacketWriter.write_float32(z / 1)
    |> PacketWriter.to_binary()
  end

  @doc "ClientEntitySelect: UnitId u32."
  def entity_select(unit), do: <<unit::little-32>>

  @doc "ClientCastDefaultAttack (the auto attack toggle byte)."
  def default_attack, do: <<1>>

  @doc "ClientEntityCommand: Time u32, count u32, SetPosition (5 bits = 2, Vector3, blend 1) and SetRotation (14)."
  def move(time, {x, y, z}, yaw \\ nil) do
    commands =
      [{2, {x, y, z}}] ++ if(yaw, do: [{14, {yaw, 0.0, 0.0}}], else: [])

    writer =
      PacketWriter.new()
      |> PacketWriter.write_uint32(time)
      |> PacketWriter.write_uint32(length(commands))

    commands
    |> Enum.reduce(writer, fn {id, v}, w ->
      w
      |> PacketWriter.write_bits(id, 5)
      |> PacketWriter.write_vector3(v)
      |> PacketWriter.write_bits(0, 1)
    end)
    |> PacketWriter.to_binary()
  end

  @doc "ClientZoneChange: PreviousZoneId 15, NewZoneId 15."
  def zone_change(previous, new), do: bits([{previous, 15}, {new, 15}])

  @doc "ClientChat on the command channel: channel 14 bits (1), chat id u64, wide string, format count 5, message id u16."
  def chat(text) do
    PacketWriter.new()
    |> PacketWriter.write_bits(1, 14)
    |> PacketWriter.write_uint64(0)
    |> PacketWriter.write_wide_string(text)
    |> PacketWriter.write_bits(0, 5)
    |> PacketWriter.write_uint16(0)
    |> PacketWriter.to_binary()
  end

  @doc "ClientItemMove: From (Location 9, BagIndex u32), To (Location 9, BagIndex u32). Equipped 0, Inventory 1."
  def item_move({from_loc, from_index}, {to_loc, to_index}) do
    PacketWriter.new()
    |> PacketWriter.write_bits(from_loc, 9)
    |> PacketWriter.write_uint32(from_index)
    |> PacketWriter.write_bits(to_loc, 9)
    |> PacketWriter.write_uint32(to_index)
    |> PacketWriter.to_binary()
  end

  @doc "ClientItemUse: CastingId u32, Location (9 bits, BagIndex u32; 1 = inventory), TargetUnitId u32, TargetLocation (none), Position 3 floats."
  def item_use(casting_id, slot, target) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(casting_id)
    |> PacketWriter.write_bits(1, 9)
    |> PacketWriter.write_uint32(slot)
    |> PacketWriter.write_uint32(target)
    |> PacketWriter.write_bits(0, 9)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_float32(0.0)
    |> PacketWriter.write_float32(0.0)
    |> PacketWriter.write_float32(0.0)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  @doc "ClientItemDelete: ItemLocation (Location 9, BagIndex u32)."
  def item_delete({loc, index}),
    do:
      PacketWriter.new()
      |> PacketWriter.write_bits(loc, 9)
      |> PacketWriter.write_uint32(index)
      |> PacketWriter.to_binary()

  @doc "ClientSellItemToVendor: ItemLocation (Location 9, BagIndex u32), Quantity u32 (0: the whole stack)."
  def vendor_sell({loc, index}, quantity \\ 0) do
    PacketWriter.new()
    |> PacketWriter.write_bits(loc, 9)
    |> PacketWriter.write_uint32(index)
    |> PacketWriter.write_uint32(quantity)
    |> PacketWriter.to_binary()
  end

  @doc "ClientResurrectAccept: UnitId u32, ResurrectionType 7 bits (1 Wake Here), data u32 (0)."
  def resurrect_accept(unit, type \\ 1) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(unit)
    |> PacketWriter.write_bits(type, 7)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.to_binary()
  end

  @doc "ClientRequestActionSetChanges: actions 4-bit count + u32 each, spec 3, tiers 5-bit count + (base 18, tier 8), AMPs 7-bit count + u16 each."
  def action_set_changes(actions, spec, tiers, amps) do
    writer = PacketWriter.write_bits(PacketWriter.new(), length(actions), 4)
    writer = Enum.reduce(actions, writer, &PacketWriter.write_uint32(&2, &1))
    writer = PacketWriter.write_bits(writer, spec, 3)
    writer = PacketWriter.write_bits(writer, length(tiers), 5)

    writer =
      Enum.reduce(tiers, writer, fn {base, tier}, w ->
        w |> PacketWriter.write_bits(base, 18) |> PacketWriter.write_bits(tier, 8)
      end)

    writer = PacketWriter.write_bits(writer, length(amps), 7)

    writer
    |> then(&Enum.reduce(amps, &1, fn amp, w -> PacketWriter.write_uint16(w, amp) end))
    |> PacketWriter.to_binary()
  end

  @doc "ClientLootVacuum: the Vacuum key, no fields."
  def loot_vacuum, do: <<>>

  @doc "ClientLootItem: OwnerUnitId u32, LootUnitId u32, Request 1."
  def loot_item(owner, unit), do: bits([{owner, 32}, {unit, 32}, {0, 1}])

  @doc "Server0635, which the client sends: the ticket of the ServerMovementControl it answers."
  def movement_control_ack(ticket), do: <<ticket::little-32>>

  @doc "ClientCinematicState: state 8 bits (3, ended), cancelled camera action 1 bit (no)."
  def cinematic_done, do: <<3, 0>>

  @doc "The network layer's ping: one byte below 20, answered with the same."
  def ping(sequence), do: <<rem(sequence, 20)>>

  @doc """
  ClientEntityCommand for a walking player: the position and, when given, the velocity (3 half floats, 0 to
  stop) and the facing.
  """
  def walk(time, position, velocity \\ nil, yaw \\ nil) do
    commands =
      [{2, position}] ++
        if(velocity, do: [{8, velocity}], else: []) ++
        if(yaw, do: [{14, {yaw, 0.0, 0.0}}], else: [])

    writer =
      PacketWriter.new()
      |> PacketWriter.write_bits(rem(time, 0x1_0000_0000), 32)
      |> PacketWriter.write_uint32(length(commands))

    commands
    |> Enum.reduce(writer, fn {id, {x, y, z}}, w ->
      w = PacketWriter.write_bits(w, id, 5)
      vector = {x / 1, y / 1, z / 1}

      w =
        if id == 8,
          do: PacketWriter.write_packed_vector3(w, vector),
          else: PacketWriter.write_vector3(w, vector)

      PacketWriter.write_bits(w, 0, 1)
    end)
    |> PacketWriter.to_binary()
  end

  @doc "ClientChat: channel 14 bits (4 Say, 7 Party), chat id u64, text, no formats, message id u16."
  def chat(channel, text) do
    PacketWriter.new()
    |> PacketWriter.write_bits(channel, 14)
    |> PacketWriter.write_uint64(0)
    |> PacketWriter.write_wide_string(text)
    |> PacketWriter.write_bits(0, 5)
    |> PacketWriter.write_uint16(0)
    |> PacketWriter.to_binary()
  end

  @doc "ClientChatWhisper: to name, to realm (none: this one), text, no formats, message id u16, account whisper 1."
  def whisper(name, text) do
    PacketWriter.new()
    |> PacketWriter.write_wide_string(name)
    |> PacketWriter.write_wide_string("")
    |> PacketWriter.write_wide_string(text)
    |> PacketWriter.write_bits(0, 5)
    |> PacketWriter.write_uint16(0)
    |> PacketWriter.write_bits(0, 1)
    |> PacketWriter.to_binary()
  end

  @doc "ClientEmote: EmoteId 14, Seed u32, TargetUnitId u32, Targeted 1, Silent 1."
  def emote(id, target \\ 0),
    do: bits([{id, 14}, {0, 32}, {target, 32}, {if(target == 0, do: 0, else: 1), 1}, {0, 1}])

  @doc "ClientQuestAbandon: QuestId 15."
  def quest_abandon(quest_id), do: bits([{quest_id, 15}])

  @doc "ClientGroupInvite: name, realm (none: this one)."
  def group_invite(name) do
    PacketWriter.new()
    |> PacketWriter.write_wide_string(name)
    |> PacketWriter.write_wide_string("")
    |> PacketWriter.to_binary()
  end

  @doc "ClientGroupInviteResponse: GroupId u64, accept 1, u32."
  def group_invite_response(group_id, accept?),
    do: bits([{group_id, 64}, {if(accept?, do: 1, else: 0), 1}, {0, 32}])

  @doc "ClientGroupLeave: GroupId u64, disband 1."
  def group_leave(group_id), do: bits([{group_id, 64}, {0, 1}])

  @doc "Fields written back to back: [{value, bits}]."
  def bits(fields) do
    fields
    |> Enum.reduce(PacketWriter.new(), fn {v, w}, acc -> PacketWriter.write_bits(acc, v, w) end)
    |> PacketWriter.to_binary()
  end
end
