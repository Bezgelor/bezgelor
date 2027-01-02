defmodule BezgelorProtocol.Packets.World.Group do
  @moduledoc """
  Shared structures of the group (party) messages, in NexusForever's layouts
  (`NexusForever.Network.World/Message/Model/Shared/{Identity,GroupCharacter,
  GroupMember,Group}.cs`), bit-packed with no alignment. Every server message
  using them is checked against the client's own parser
  (`test/client_oracle/group_packets_test.exs`).

  Maps used by the writers:

    * identity: `{realm_id, character_id}` (realm 14 bits, id uint64)
    * character (GroupCharacter): `name, faction, race, class, sex, level,
      effective_level, path, group_member_id, health, health_max, shield,
      shield_max, ..., realm_id, world_zone_id, world_id`
    * member (GroupMember): `identity, flags, character, index`
    * group: `id, flags, members, max_size, loot_rule, loot_rule_threshold,
      loot_threshold, harvest_rule, leader (identity), realm_id, markers`
  """

  alias BezgelorProtocol.PacketWriter

  @doc "Identity: RealmId 14 bits, Id uint64."
  def write_identity(writer, {realm_id, id}) do
    writer
    |> PacketWriter.write_bits(realm_id, 14)
    |> PacketWriter.write_uint64(id)
  end

  @vitals [
    :health,
    :health_max,
    :shield,
    :shield_max,
    :interrupt_armor,
    :interrupt_armor_max,
    :absorption,
    :absorption_max,
    :focus,
    :focus_max,
    :healing_absorb,
    :healing_absorb_max
  ]

  @doc "The twelve vitals of a member, in the order the messages carry them."
  def vitals, do: @vitals

  @doc """
  GroupCharacter. NexusForever names the 12 uint16 after the mentoring target
  `Unknown11..22` and leaves them 0; they sit where ServerGroupMemberStatUpdate
  has its 12 packed floats (health, shield, interrupt armor, absorption, focus,
  healing absorb, each with its maximum), so they are written the same way.
  NexusForever follows every GroupCharacter with a stat update anyway.
  """
  def write_character(writer, c) do
    writer =
      writer
      |> PacketWriter.write_character_name(Map.get(c, :name, ""))
      |> PacketWriter.write_bits(Map.get(c, :faction, 0), 14)
      |> PacketWriter.write_bits(Map.get(c, :race, 0), 14)
      |> PacketWriter.write_bits(Map.get(c, :class, 0), 14)
      |> PacketWriter.write_bits(Map.get(c, :sex, 0), 2)
      |> PacketWriter.write_bits(Map.get(c, :level, 1), 7)
      |> PacketWriter.write_bits(Map.get(c, :effective_level, Map.get(c, :level, 1)), 7)
      |> PacketWriter.write_bits(Map.get(c, :path, 0), 3)
      |> PacketWriter.write_bits(0, 17)
      |> PacketWriter.write_uint16(Map.get(c, :group_member_id, 0))
      |> write_stat_list()
      # MentoringTarget: the member this one mentors ({0, 0}: none)
      |> write_identity(Map.get(c, :mentoring_target) || {0, 0})
      |> PacketWriter.write_uint32(0)

    writer =
      Enum.reduce(@vitals, writer, fn key, w ->
        PacketWriter.write_packed_float(w, Map.get(c, key, 0) * 1.0)
      end)

    writer
    |> PacketWriter.write_bits(Map.get(c, :realm_id) || BezgelorCore.Realm.id(), 14)
    |> PacketWriter.write_bits(Map.get(c, :world_zone_id, 0), 15)
    |> PacketWriter.write_uint32(Map.get(c, :world_id, 0))
    # PhaseId
    |> PacketWriter.write_uint32(1)
    # SyncedToGroup
    |> PacketWriter.write_bits(1, 1)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_uint32(0)
    # UnknownStruct1 list (empty)
    |> PacketWriter.write_uint32(0)
  end

  @doc "Five `{uint16 0, byte 48}` entries (NexusForever GroupCharacter.UnknownStruct0 defaults)."
  def write_stat_list(writer) do
    Enum.reduce(1..5, writer, fn _, w ->
      w |> PacketWriter.write_uint16(0) |> PacketWriter.write_byte(48)
    end)
  end

  @doc "GroupMember: identity, flags uint32, GroupCharacter, GroupIndex uint32."
  def write_member(writer, m) do
    writer
    |> write_identity(m.identity)
    |> PacketWriter.write_uint32(m.flags)
    |> write_character(m.character)
    |> PacketWriter.write_uint32(m.index)
  end

  @doc "Group (NexusForever Shared/Group.cs)."
  def write_group(writer, g) do
    writer =
      writer
      |> PacketWriter.write_uint64(g.id)
      |> PacketWriter.write_uint32(g.flags)
      |> PacketWriter.write_uint32(length(g.members))
      |> PacketWriter.write_uint32(g.max_size)
      |> PacketWriter.write_bits(g.loot_rule, 3)
      |> PacketWriter.write_bits(g.loot_rule_threshold, 3)
      |> PacketWriter.write_bits(g.loot_threshold, 4)
      |> PacketWriter.write_bits(g.harvest_rule, 2)

    writer = Enum.reduce(g.members, writer, &write_member(&2, &1))

    writer =
      writer
      |> write_identity(g.leader)
      |> PacketWriter.write_bits(Map.get(g, :realm_id) || BezgelorCore.Realm.id(), 14)
      |> PacketWriter.write_uint32(length(Map.get(g, :markers, [])))

    Enum.reduce(Map.get(g, :markers, []), writer, fn {marker, unit_id}, w ->
      w |> PacketWriter.write_uint32(marker) |> PacketWriter.write_uint32(unit_id)
    end)
  end

  def bit(true), do: 1
  def bit(false), do: 0
end

defmodule BezgelorProtocol.Packets.World.ServerGroupInviteResult do
  @moduledoc "ServerGroupInviteResult (0x041D): GroupId uint64, Name wide string, Result 5 bits (GroupInviteResult)."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct group_id: 0, name: "", result: 0

  @impl true
  def opcode, do: :server_group_invite_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> PacketWriter.write_character_name(p.name)
     |> PacketWriter.write_bits(p.result, 5)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupInviteReceived do
  @moduledoc """
  ServerGroupInviteReceived (0x041F): GroupId uint64, LeaderIndex uint32,
  InviterIndex uint32 (0-based positions in the member list), member count
  uint32, GroupCharacter per member.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct group_id: 0, leader_index: 0, inviter_index: 0, members: []

  @impl true
  def opcode, do: :server_group_invite_received

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_uint64(p.group_id)
      |> PacketWriter.write_uint32(p.leader_index)
      |> PacketWriter.write_uint32(p.inviter_index)
      |> PacketWriter.write_uint32(length(p.members))

    {:ok, Enum.reduce(p.members, writer, &Group.write_character(&2, &1))}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupJoin do
  @moduledoc "ServerGroupJoin (0x0427): TargetPlayer identity (the joiner), then the whole Group."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.Packets.World.Group

  defstruct target: {1, 0}, group: nil

  @impl true
  def opcode, do: :server_group_join

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok, writer |> Group.write_identity(p.target) |> Group.write_group(p.group)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupMemberAdd do
  @moduledoc "ServerGroupMemberAdd (0x0405): GroupId uint64, Unknown0 uint32, GroupMember."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct group_id: 0, member: nil

  @impl true
  def opcode, do: :server_group_member_add

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> PacketWriter.write_uint32(0)
     |> Group.write_member(p.member)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupMemberStatUpdate do
  @moduledoc """
  ServerGroupMemberStatUpdate (0x0466): GroupId uint64, TargetPlayer identity,
  Level 7, EffectiveLevel 7, Unk1 17, GroupMemberId uint16, 5 x {uint16, byte},
  12 packed floats (health, max, shield, max, interrupt armor, max, absorption,
  max, focus, max, healing absorb, max), PhaseFlags1 uint32, PhaseFlags2 uint32,
  Path 3 bits.

  The phase flags say whether the member and the player see each other. The client keeps
  them on the member (WildStar64.exe 0x140607490: PhaseFlags1 at +0xec, PhaseFlags2 at +0xf0)
  and `GroupLib.GetMemberVisibility` (0x140744860) answers `bCanISee` = PhaseFlags1 AND the
  player's own flags, `bCanSeeMe` = PhaseFlags2 AND the player's other flags. The player's
  flags start at 1 (0x1403e2c86) and only ServerPhaseVisibilityWorldLocation changes them,
  which the server never sends. The group window marks a member whose flags miss as in
  another phase (GroupDisplay.lua `DrawMemberPortrait`, `Group_WrongPhaseMember`), so both are
  1, as in NexusForever (`Character.PhaseFlags1/2`). We had sent 0 and every member was marked
  so (production reports 351, 674).
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  # The phase every player is in (the client's own default, see the moduledoc).
  @phase_flags 1

  defstruct group_id: 0, target: {1, 0}, character: %{}

  @impl true
  def opcode, do: :server_group_member_stat_update

  @impl true
  def write(%__MODULE__{group_id: group_id, target: target, character: c}, writer) do
    level = Map.get(c, :level, 1)

    writer =
      writer
      |> PacketWriter.write_uint64(group_id)
      |> Group.write_identity(target)
      |> PacketWriter.write_bits(level, 7)
      |> PacketWriter.write_bits(Map.get(c, :effective_level, level), 7)
      |> PacketWriter.write_bits(0, 17)
      |> PacketWriter.write_uint16(Map.get(c, :group_member_id, 0))
      |> Group.write_stat_list()

    writer =
      Enum.reduce(Group.vitals(), writer, fn key, w ->
        PacketWriter.write_packed_float(w, Map.get(c, key, 0) * 1.0)
      end)

    {:ok,
     writer
     |> PacketWriter.write_uint32(@phase_flags)
     |> PacketWriter.write_uint32(@phase_flags)
     |> PacketWriter.write_bits(Map.get(c, :path, 0), 3)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupPositionUpdate do
  @moduledoc """
  ServerGroupPositionUpdate (0x0469): GroupId uint64, WorldId 15 bits, count
  uint32, then all identities, all positions (3 x float32), all WorldZoneIds
  (uint32), all flags (uint32: 1 PvP combat, 2 PvE combat) - each as its own run.
  `updates` is a list of `%{identity, position, world_zone_id, flags}`.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct group_id: 0, world_id: 0, updates: []

  @impl true
  def opcode, do: :server_group_position_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_uint64(p.group_id)
      |> PacketWriter.write_bits(p.world_id, 15)
      |> PacketWriter.write_uint32(length(p.updates))

    writer = Enum.reduce(p.updates, writer, &Group.write_identity(&2, &1.identity))
    writer = Enum.reduce(p.updates, writer, &PacketWriter.write_vector3(&2, &1.position))
    writer = Enum.reduce(p.updates, writer, &PacketWriter.write_uint32(&2, &1.world_zone_id))
    {:ok, Enum.reduce(p.updates, writer, &PacketWriter.write_uint32(&2, Map.get(&1, :flags, 0)))}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupLeave do
  @moduledoc "ServerGroupLeave (0x042D): to the player leaving. GroupId uint64, Reason 4 bits (RemoveReason)."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct group_id: 0, reason: 3

  @impl true
  def opcode, do: :server_group_leave

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok, writer |> PacketWriter.write_uint64(p.group_id) |> PacketWriter.write_bits(p.reason, 4)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupRemove do
  @moduledoc "ServerGroupRemove (0x0450): to the group. GroupId uint64, Unk0 uint32, TargetPlayer identity, Reason 4 bits."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct group_id: 0, target: {1, 0}, reason: 3

  @impl true
  def opcode, do: :server_group_remove

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> PacketWriter.write_uint32(0)
     |> Group.write_identity(p.target)
     |> PacketWriter.write_bits(p.reason, 4)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupPromote do
  @moduledoc "ServerGroupPromote (0x0447): GroupId uint64, LeaderIndex uint32 (GroupIndex), NewLeader identity."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct group_id: 0, leader_index: 0, leader: {1, 0}

  @impl true
  def opcode, do: :server_group_promote

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> PacketWriter.write_uint32(p.leader_index)
     |> Group.write_identity(p.leader)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupMemberFlagsChanged do
  @moduledoc """
  ServerGroupMemberFlagsChanged (0x0437): GroupId uint64, MemberIndex uint32,
  TargetPlayer identity, ChangedFlags uint32 (the member's flags), IsFromPromotion 1 bit.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct group_id: 0, member_index: 0, target: {1, 0}, flags: 0, from_promotion: false

  @impl true
  def opcode, do: :server_group_member_flags_changed

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> PacketWriter.write_uint32(p.member_index)
     |> Group.write_identity(p.target)
     |> PacketWriter.write_uint32(p.flags)
     |> PacketWriter.write_bits(Group.bit(p.from_promotion), 1)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupMentor do
  @moduledoc """
  ServerGroupMentor (0x0441, not in NexusForever): a member starts or stops
  mentoring another. GroupId uint64, MemberIndex uint32 (the mentor's), Mentor
  identity, Mentee identity, Cancel 1 bit.

  Read from the client (WildStar64, unpack of message 0x441 and its handler): with
  Cancel clear the client records the mentee on the mentor's group member, which
  `GroupLib` reports as `bIsMentoring` / `nMenteeIdx` and fires
  `Group_MentorRelationship`; with Cancel set it clears it. ServerGroupJoin carries
  the same relationship in each GroupCharacter's MentoringTarget.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct group_id: 0, member_index: 0, mentor: {1, 0}, mentee: {1, 0}, cancel: false

  @impl true
  def opcode, do: :server_group_mentor

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> PacketWriter.write_uint32(p.member_index)
     |> Group.write_identity(p.mentor)
     |> Group.write_identity(p.mentee)
     |> PacketWriter.write_bits(Group.bit(p.cancel), 1)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupActionResult do
  @moduledoc """
  ServerGroupActionResult (0x0443): GroupId uint64, Identity, Result 6 bits
  (GroupActionResult). NexusForever writes Result as 32 bits; the client reads 6.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct group_id: 0, target: {1, 0}, result: 0

  @impl true
  def opcode, do: :server_group_action_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> Group.write_identity(p.target)
     |> PacketWriter.write_bits(p.result, 6)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupUpdatePlayerRealm do
  @moduledoc """
  ServerGroupUpdatePlayerRealm (0x0467): a member changed world. GroupId
  uint64, TargetPlayer identity, RealmId 14, ZoneId 15, MapId uint32, PhaseId
  uint32, IsSyncdToGroup 1 bit.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct group_id: 0, target: nil, realm_id: nil, world_zone_id: 0, world_id: 0

  @impl true
  def opcode, do: :server_group_update_player_realm

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> Group.write_identity(p.target || {BezgelorCore.Realm.id(), 0})
     |> PacketWriter.write_bits(p.realm_id || BezgelorCore.Realm.id(), 14)
     |> PacketWriter.write_bits(p.world_zone_id, 15)
     |> PacketWriter.write_uint32(p.world_id)
     |> PacketWriter.write_uint32(1)
     |> PacketWriter.write_bits(1, 1)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupLootRulesChange do
  @moduledoc """
  ServerGroupLootRulesChange (0x042F): GroupId uint64, UnknownDWord uint32,
  LootRulesUnderThreshold 3, LootRulesThresholdAndOver 3, Threshold 4, Harvest 2.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct group_id: 0, loot_rule: 1, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 1

  @impl true
  def opcode, do: :server_group_loot_rules_change

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> PacketWriter.write_uint32(0)
     |> PacketWriter.write_bits(p.loot_rule, 3)
     |> PacketWriter.write_bits(p.loot_rule_threshold, 3)
     |> PacketWriter.write_bits(p.loot_threshold, 4)
     |> PacketWriter.write_bits(p.harvest_rule, 2)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupFlagsChanged do
  @moduledoc "ServerGroupFlagsChanged (0x0410): GroupId uint64, Unk0 uint32, Flags uint32 (GroupFlags)."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct group_id: 0, flags: 0

  @impl true
  def opcode, do: :server_group_flags_changed

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> PacketWriter.write_uint32(0)
     |> PacketWriter.write_uint32(p.flags)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupMaxSizeChange do
  @moduledoc "ServerGroupMaxSizeChange (0x0462): GroupId uint64, NewFlags uint32, NewMaxSize uint32."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct group_id: 0, flags: 0, max_size: 5

  @impl true
  def opcode, do: :server_group_max_size_change

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> PacketWriter.write_uint32(p.flags)
     |> PacketWriter.write_uint32(p.max_size)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupSendReadyCheck do
  @moduledoc "ServerGroupSendReadyCheck (0x044C): GroupId uint64, Invoker identity, Message wide string."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct group_id: 0, invoker: {1, 0}, message: ""

  @impl true
  def opcode, do: :server_group_send_ready_check

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> Group.write_identity(p.invoker)
     |> PacketWriter.write_wide_string(p.message)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupMarkUnit do
  @moduledoc "ServerGroupMarkUnit (0x045B): GroupId uint64, Marker uint32 (GroupMarker), UnitId uint32 (0 clears)."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct group_id: 0, marker: 0, unit_id: 0

  @impl true
  def opcode, do: :server_group_mark_unit

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> PacketWriter.write_uint32(p.marker)
     |> PacketWriter.write_uint32(p.unit_id)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerZoneMapPing do
  @moduledoc """
  ServerZoneMapPing (0x045A): a player pinged the zone map. Pinger identity, Position Vector3.

  The client (dispatch case 0x1403f07a3) looks the identity up among the player units it
  knows and, if found, raises the Lua event ZoneMapPing(unit id, position) that the zone
  map draws; an identity it has no unit for is ignored.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct pinger: {0, 0}, position: {0.0, 0.0, 0.0}

  @impl true
  def opcode, do: :server_zone_map_ping

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok, writer |> Group.write_identity(p.pinger) |> PacketWriter.write_vector3(p.position)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerEntityGroupAssociation do
  @moduledoc "ServerEntityGroupAssociation (0x0936): a player unit's group (shown to everyone who sees it). UnitId uint32, GroupId uint64."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct unit_id: 0, group_id: 0

  @impl true
  def opcode, do: :server_entity_group_association

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok, writer |> PacketWriter.write_uint32(p.unit_id) |> PacketWriter.write_uint64(p.group_id)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerQuestShared do
  @moduledoc "ServerQuestShared (0x0363): a player offers a quest. SharerUnitId uint32, QuestId 15 bits."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct sharer_unit_id: 0, quest_id: 0

  @impl true
  def opcode, do: :server_quest_shared

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint32(p.sharer_unit_id)
     |> PacketWriter.write_bits(p.quest_id, 15)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerQuestShareResult do
  @moduledoc """
  ServerQuestShareResult (0x0461): how a quest share went, shown as a chat line. QuestId
  15 bits, Audience 3 bits, Result uint32, UnitId uint32 (the client's layout).

  The client (handler 0x140603610) picks the text from one of three result tables by
  `audience`: 1 for the player who shared, 2 for the player offered the quest, 3 for a third
  set it has (log full, level, prerequisites, group, cannot share). `$1` is the unit
  `unit_id` names (the player itself when 0), `$2` the quest. The results are listed in
  `BezgelorWorld.Group.QuestShare`.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct quest_id: 0, audience: 1, result: 0, unit_id: 0

  @impl true
  def opcode, do: :server_quest_share_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.quest_id, 15)
     |> PacketWriter.write_bits(p.audience, 3)
     |> PacketWriter.write_uint32(p.result)
     |> PacketWriter.write_uint32(p.unit_id)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupReferral do
  @moduledoc "ServerGroupReferral (0x044F): to the leader, a member suggests someone. GroupId uint64, InviteeIdentity, InviteeName wide string."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct group_id: 0, invitee: {1, 0}, name: ""

  @impl true
  def opcode, do: :server_group_referral

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> Group.write_identity(p.invitee)
     |> PacketWriter.write_character_name(p.name)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupRequestJoinResponse do
  @moduledoc "ServerGroupRequestJoinResponse (0x0424): to the leader, someone asks to join. GroupId uint64, GroupMember (the requester)."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct group_id: 0, member: nil

  @impl true
  def opcode, do: :server_group_request_join_response

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok, writer |> PacketWriter.write_uint64(p.group_id) |> Group.write_member(p.member)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGroupRequestJoinResult do
  @moduledoc "ServerGroupRequestJoinResult (0x0456): GroupId uint64, Name wide string, Result 5 bits (GroupInviteResult), IsJoin 1 bit (request, not referral)."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Group

  defstruct group_id: 0, name: "", result: 0, is_join: true

  @impl true
  def opcode, do: :server_group_request_join_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.group_id)
     |> PacketWriter.write_character_name(p.name)
     |> PacketWriter.write_bits(p.result, 5)
     |> PacketWriter.write_bits(Group.bit(p.is_join), 1)}
  end
end
