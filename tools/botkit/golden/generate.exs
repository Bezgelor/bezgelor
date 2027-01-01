# Golden vectors for the bot kit's Python tests, made by the server's own code.
#
#   * server messages: the server's encoders (`write/2` of the packet modules) on fixed
#     values; the Python decoder must read back those values;
#   * client messages: the bytes the server's own test clients send (the day-one bot's
#     `BezgelorWorld.DayOne.Wire`, `BezgelorWorld.TestClient`) or, where those have no
#     packer, the client layout written here; every one is read back by the server's
#     reader (the vector stores what it read). The Python encoder must produce the bytes;
#   * opcodes: the server's value for every message the kit uses;
#   * crypto: the packet cipher's keys and output, RC4, and an SRP6 exchange the server's
#     SRP6 code accepts (server private value fixed, client private value fixed).
#
# Run from the repository root (test environment: it uses the test-support packers):
#
#     MIX_ENV=test mix run --no-start tools/botkit/golden/generate.exs
#
# It writes tools/botkit/tests/golden/vectors.json.

alias BezgelorCrypto.{PacketCrypt, RC4, SRP6}
alias BezgelorProtocol.{Opcode, PacketReader, PacketWriter}
alias BezgelorProtocol.Packets.Realm, as: R
alias BezgelorProtocol.Packets.World, as: W
alias BezgelorWorld.DayOne.Wire

defmodule Golden do
  def hex(bin), do: Base.encode16(bin, case: :lower)

  def encode(%module{} = struct) do
    {:ok, writer} = module.write(struct, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  def server(name, %module{} = struct, expect),
    do: %{name: name, opcode: Opcode.to_integer(module.opcode()), hex: hex(encode(struct)), expect: expect}

  def server_raw(name, opcode, bin, expect),
    do: %{name: name, opcode: Opcode.to_integer(opcode), hex: hex(bin), expect: expect}

  # A client vector: the Python call (function and keyword arguments), the bytes, and what
  # the server's reader made of them.
  def client(name, function, args, opcode, bin, read),
    do: %{name: name, function: function, args: args, opcode: Opcode.to_integer(opcode), hex: hex(bin), read: read}

  def reader(module, bin) do
    {:ok, packet, _} = module.read(PacketReader.new(bin))
    packet |> Map.from_struct() |> jsonable()
  end

  def ordered(m) when is_map(m) and not is_struct(m),
    do: m |> Enum.map(fn {k, v} -> {to_string(k), ordered(v)} end) |> Enum.sort() |> Jason.OrderedObject.new()

  def ordered(l) when is_list(l), do: Enum.map(l, &ordered/1)
  def ordered(v), do: v

  def jsonable(%{__struct__: _} = s), do: s |> Map.from_struct() |> jsonable()
  def jsonable(m) when is_map(m), do: Map.new(m, fn {k, v} -> {k, jsonable(v)} end)
  def jsonable(l) when is_list(l), do: Enum.map(l, &jsonable/1)
  def jsonable(t) when is_tuple(t), do: t |> Tuple.to_list() |> jsonable()
  def jsonable(b) when is_binary(b), do: if(String.valid?(b), do: b, else: hex(b))
  def jsonable(v), do: v

  # The client side of SRP6 with a fixed private value (BezgelorAuth.Test.Srp6Client's
  # arithmetic): {A, M1, K}.
  def srp_client(email, password, salt, b_bytes, a_priv) do
    n = SRP6.n()
    g = SRP6.g()
    b = :binary.decode_unsigned(b_bytes, :little)
    a = :crypto.mod_pow(g, a_priv, n) |> :binary.decode_unsigned()
    k = hash(true, [n, g])
    u = hash(true, [a, b])
    p = :crypto.hash(:sha256, "#{String.downcase(email)}:#{password}")
    x = hash(true, [:binary.decode_unsigned(salt, :little), :binary.decode_unsigned(p, :little)])
    base = Integer.mod(b - k * (:crypto.mod_pow(g, x, n) |> :binary.decode_unsigned()), n)
    s = :crypto.mod_pow(base, a_priv + u * x, n) |> :binary.decode_unsigned()
    key = interleave(s)
    h_n = pad(hash(false, [n]), 32)
    h_g = pad(hash(false, [g]), 32)
    xor_ng = :crypto.exor(h_n, h_g)
    h_i = :crypto.hash(:sha256, email)

    m1 =
      hash(false, [
        :binary.decode_unsigned(xor_ng, :little),
        :binary.decode_unsigned(h_i, :little),
        :binary.decode_unsigned(salt, :little),
        a,
        b,
        :binary.decode_unsigned(key, :little)
      ])

    {bytes(a), pad(m1, 32), key}
  end

  defp hash(reverse?, ints) do
    data = for i <- ints, into: <<>>, do: padded4(bytes(i))
    h = :crypto.hash(:sha256, data)
    h = if reverse?, do: h |> :binary.bin_to_list() |> Enum.chunk_every(4) |> Enum.reverse() |> List.flatten() |> :binary.list_to_bin(), else: h
    :binary.decode_unsigned(h, :little)
  end

  defp interleave(s) do
    s_bytes = bytes(s)
    t = s_bytes |> :binary.bin_to_list() |> Enum.reverse()
    first_zero = Enum.find_index(:binary.bin_to_list(s_bytes), &(&1 == 0)) || byte_size(s_bytes)
    len = if first_zero < length(t) - 4, do: length(t) - first_zero, else: 4
    e = for i <- 0..(div(len, 2) - 1), do: Enum.at(t, i * 2)
    f = for i <- 0..(div(len, 2) - 1), do: Enum.at(t, i * 2 + 1)
    g = :crypto.hash(:sha256, :binary.list_to_bin(e))
    h = :crypto.hash(:sha256, :binary.list_to_bin(f))
    for(i <- 0..63, do: if(rem(i, 2) == 0, do: :binary.at(g, div(i, 2)), else: :binary.at(h, div(i, 2)))) |> :binary.list_to_bin()
  end

  defp padded4(b), do: b <> :binary.copy(<<0>>, rem(4 - rem(byte_size(b), 4), 4))

  defp bytes(0), do: <<0>>
  defp bytes(i), do: :binary.encode_unsigned(i, :little)

  defp pad(i, size) do
    b = bytes(i)
    if byte_size(b) < size, do: b <> :binary.copy(<<0>>, size - byte_size(b)), else: binary_part(b, 0, size)
  end
end


session_key = Base.decode16!("00112233445566778899AABBCCDDEEFF")
token = Base.decode16!("E6098DE8EDECE48501AB23CD45EF6789")

# -- client messages -------------------------------------------------------------------------------------

email = "bot@example.com"
utf16_email = :unicode.characters_to_binary(email <> <<0>>, :utf8, {:utf16, :little})

hello_auth =
  PacketWriter.new()
  |> PacketWriter.write_uint32(16_042)
  |> PacketWriter.write_uint64(0x1588)
  |> PacketWriter.write_uint16(String.length(email) + 1)
  |> PacketWriter.write_bytes(utf16_email)
  |> PacketWriter.write_bytes(:binary.copy(<<0>>, 16))
  |> PacketWriter.write_bytes(token)
  |> then(fn w -> Enum.reduce(1..4, w, fn _, w -> PacketWriter.write_uint32(w, 0) end) end)
  |> then(fn w -> Enum.reduce(1..3, w, fn _, w -> PacketWriter.write_wide_string(w, "") end) end)
  |> then(fn w -> Enum.reduce(1..6, w, fn _, w -> PacketWriter.write_uint32(w, 0) end) end)
  |> PacketWriter.write_wide_string("")
  |> then(fn w -> Enum.reduce(1..10, w, fn _, w -> PacketWriter.write_uint32(w, 0) end) end)
  |> PacketWriter.to_binary()

# BezgelorWorld.TestClient.hello_realm/4
hello_realm =
  PacketWriter.new()
  |> PacketWriter.write_uint32(3)
  |> PacketWriter.write_bytes(session_key)
  |> PacketWriter.write_uint64(0)
  |> PacketWriter.write_wide_string(email)
  |> PacketWriter.write_uint32(3)
  |> PacketWriter.to_binary()

# Wire.chat/1's layout on the Say channel (BezgelorWorld.Social: ChatChannelType Say is 4).
say =
  PacketWriter.new()
  |> PacketWriter.write_bits(4, 14)
  |> PacketWriter.write_uint64(0)
  |> PacketWriter.write_wide_string("Hello, Nexus")
  |> PacketWriter.write_bits(0, 5)
  |> PacketWriter.write_uint16(0)
  |> PacketWriter.to_binary()

loot_item = PacketWriter.new() |> PacketWriter.write_bits(1_073_744_451, 32) |> PacketWriter.write_bits(1_610_612_801, 32) |> PacketWriter.write_bits(0, 1) |> PacketWriter.to_binary()
move = Wire.move(123_456, {4110.5, -658.25, -5145.75}, 0.75)
{:ok, move_read} = W.ClientEntityCommand.read(move)
{:ok, cast_read} = BezgelorProtocol.Handler.CastSpellHandler.read(:client_cast_spell, Wire.cast_spell(7, 3, 1_073_744_451, true))
{:ok, attack_read} = BezgelorProtocol.Handler.DefaultAttackHandler.read(Wire.default_attack())
{:ok, loot_read} = W.ClientLoot.read(:client_loot_item, loot_item)

client = [
  Golden.client("ClientHelloAuth", "hello_auth", %{email: email, game_token: Golden.hex(token)}, :client_hello_auth, hello_auth, Golden.reader(R.ClientHelloAuth, hello_auth)),
  Golden.client("ClientHelloRealm", "hello_realm", %{account_id: 3, session_key: Golden.hex(session_key), email: email}, :client_hello_realm, hello_realm, Golden.reader(W.ClientHelloRealm, hello_realm)),
  Golden.client("ClientCharacterCreate", "character_create", %{creation_id: 339, name: "Botkitsample", path: 2}, :client_character_create,
    Wire.character_create(339, "Botkitsample", 2), Golden.reader(W.ClientCharacterCreate, Wire.character_create(339, "Botkitsample", 2))),
  Golden.client("ClientCharacterSelect", "character_select", %{character_id: 14}, :client_character_select, Wire.character_select(14), Golden.reader(W.ClientCharacterSelect, Wire.character_select(14))),
  Golden.client("ClientEnteredWorld", "entered_world", %{world_zone_id: 648}, :client_entered_world, Wire.entered_world(648), %{}),
  Golden.client("ClientEntityCommand", "entity_command", %{time_ms: 123_456, position: [4110.5, -658.25, -5145.75], yaw: 0.75}, :client_entity_command, move, Golden.jsonable(move_read)),
  Golden.client("ClientEntitySelect", "entity_select", %{unit_id: 1_073_744_451}, :client_entity_select, Wire.entity_select(1_073_744_451), Golden.reader(W.ClientEntitySelect, Wire.entity_select(1_073_744_451))),
  Golden.client("ClientCastDefaultAttack", "cast_default_attack", %{keep_attacking: true}, :client_cast_default_attack, Wire.default_attack(), Golden.jsonable(attack_read)),
  Golden.client("ClientCastSpell", "cast_spell", %{cast_id: 7, bag_index: 3, target_id: 1_073_744_451, pressed: true}, :client_cast_spell, Wire.cast_spell(7, 3, 1_073_744_451, true), Golden.jsonable(cast_read)),
  Golden.client("ClientEntityInteract", "entity_interact", %{unit_id: 1_073_741_899}, :client_entity_interact, Wire.interact(1_073_741_899), Golden.reader(W.ClientEntityInteract, Wire.interact(1_073_741_899))),
  Golden.client("ClientQuestAccept", "quest_accept", %{quest_id: 3480}, :client_quest_accept, Wire.quest_accept(3480), Golden.reader(W.ClientQuestAccept, Wire.quest_accept(3480))),
  Golden.client("ClientQuestComplete", "quest_complete", %{quest_id: 3480, reward: 2, communicator: true}, :client_quest_complete, Wire.quest_complete(3480, 2, true), Golden.reader(W.ClientQuestComplete, Wire.quest_complete(3480, 2, true))),
  Golden.client("ClientLootVacuum", "loot_vacuum", %{}, :client_loot_vacuum, <<>>, %{}),
  Golden.client("ClientLootItem", "loot_item", %{owner_unit_id: 1_073_744_451, loot_unit_id: 1_610_612_801}, :client_loot_item, loot_item, Golden.jsonable(loot_read)),
  Golden.client("ClientChat (command channel)", "chat", %{text: "Hello, Nexus", channel: 1}, :client_chat, Wire.chat("Hello, Nexus"), Golden.reader(W.Chat.ClientChat, Wire.chat("Hello, Nexus"))),
  Golden.client("ClientChat (say)", "chat", %{text: "Hello, Nexus"}, :client_chat, say, Golden.reader(W.Chat.ClientChat, say)),
  Golden.client("ClientResurrectAccept", "resurrect_accept", %{unit_id: 536_870_926, rez_type: 1}, :client_resurrect_accept, Wire.resurrect_accept(536_870_926, 1), Golden.reader(W.ClientResurrectAccept, Wire.resurrect_accept(536_870_926, 1))),
  Golden.client("ClientSelectRealm", "select_realm", %{realm_id: 2}, :client_realm_select, <<2::little-32>>, %{}),
  Golden.client("Server0635", "movement_control_ack", %{ticket: 5}, :server0635, <<5::little-32>>, %{})
]

# -- server messages ------------------------------------------------------------------------------------------

# BezgelorProtocol.Connection's ServerHello (send_server_hello/1, private), world connection.
hello =
  PacketWriter.new()
  |> PacketWriter.write_bits(16_042, 32)
  |> PacketWriter.write_bits(1, 32)
  |> PacketWriter.write_bits(21, 32)
  |> PacketWriter.write_bits(0, 32)
  |> PacketWriter.write_bits(0, 64)
  |> PacketWriter.write_bits(0, 16)
  |> PacketWriter.write_bits(11, 5)
  |> PacketWriter.write_bits(0x97998A0, 32)
  |> PacketWriter.write_bits(0, 32)
  |> PacketWriter.write_bits(0, 64)
  |> PacketWriter.write_bits(0, 32)
  |> PacketWriter.to_binary()

character = %W.ServerCharacterList.CharacterEntry{
  id: 14,
  name: "Botkitsample",
  sex: 0,
  race: 1,
  class: 1,
  faction: 167,
  level: 3,
  appearance: [%W.ServerCharacterList.ItemVisual{slot: 1, display_id: 100}],
  gear: [%W.ServerCharacterList.ItemVisual{slot: 2, display_id: 200, dye_data: 5}],
  world_id: 426,
  world_zone_id: 648,
  realm_id: 1,
  position: {4110.5, -658.25, -5145.75},
  yaw: 0.5,
  path: 2,
  gear_mask: 0xFFFFFFFF,
  costume_items: [1, 2],
  costume_dyes: [3, 4],
  bones: [0.5, 0.25],
  last_logged_out_days: -1.5
}

entity = %W.ServerEntityCreate{
  guid: 1_073_744_451,
  entity_type: 0,
  creature_id: 51_126,
  quest_checklist_idx: 0,
  create_flags: 3,
  stats: [{0, 0, 442}, {10, 0, 3}, {2, 1, 500.0}],
  properties: [{7, 442.0, 442.0}],
  time: 9999,
  visible_items: [{1, 2, 3, -4}],
  faction1: 1208,
  faction2: 1208,
  position: {3939.0, -687.5, -5247.5},
  rotation: {1.5, 0.0, 0.0},
  display_info: 1234,
  outfit_info: 56
}

door = %W.ServerEntityCreate{
  guid: 1_073_744_452,
  entity_type: 4,
  creature_id: 17_462,
  active_prop_id: 884_629,
  stats: [{0, 0, 1}, {12, 2, 3}],
  position: {3928.715, -1030.101, -3845.225}
}

player_entity = %W.ServerEntityCreate{
  guid: 536_870_926,
  entity_type: 20,
  character_id: 14,
  name: "Botkitsample",
  race: 1,
  class: 1,
  guild_name: "Guild",
  guild_ids: [77],
  bones: [0.5],
  title: 9,
  stats: [{0, 0, 1200}, {10, 0, 3}],
  properties: [{7, 1200.0, 1200.0}],
  faction1: 167,
  faction2: 167,
  active_prop_id: 99,
  position: {4110.5, -658.25, -5145.75},
  initial_commands: :client_defaults
}

pinata = %W.ServerEntityCreate{
  guid: 1_610_612_801,
  entity_type: 18,
  creature_id: 4567,
  item_id: 7299,
  item_count: 2,
  loot_type: 0,
  faction1: 0,
  faction2: 0,
  position: {3939.0, -687.5, -5240.0}
}

commands = %W.ServerEntityCommand{
  guid: 1_073_744_451,
  time: 4242,
  time_reset: false,
  server_controlled: true,
  commands: [
    %{type: :set_state, state: 1},
    %{type: :set_move_defaults, blend: false},
    %{type: :set_position_path, positions: [{1.0, 2.0, 3.0}, {4.0, 5.0, 6.0}], speed: 4.0, spline_type: :linear, spline_mode: :one_shot, offset: 0, blend: true},
    %{type: :set_rotation, rotation: {0.25, 0.0, 0.0}, blend: false},
    %{type: :set_position_spline, spline_id: 321, speed: 2.5, position: 0.5, mode: 2},
    %{type: :set_rotation_face_unit, unit_id: 536_870_926, blend: true},
    %{type: :set_move, move: {1.0, 0.0, 0.0}, blend: false},
    %{type: :set_position, position: {10.5, 20.25, 30.75}, blend: false}
  ]
}

loot_item_struct = %W.LootItem{loot_unit_id: 1_610_612_801, type: :static_item, item_id: 7299, amount: 1, can_loot: true, master_list: [{1, 14}]}
cash = %W.LootItem{loot_unit_id: 1_610_612_802, type: :cash, item_id: 1, amount: 8, can_loot: true}

server = [
  Golden.server_raw("ServerHello", :server_hello, hello, %{auth_version: 16_042, realm_id: 1, realm_group_id: 21, connection_type: 11, auth_message: 0x97998A0}),
  Golden.server("ServerAuthAccepted", %R.ServerAuthAccepted{disconnected_for_lag: 0}, %{disconnected_for_lag: 0}),
  Golden.server("ServerAuthDenied", %R.ServerAuthDenied{result: :account_suspended, error_value: 7, suspended_days: 2.5}, %{result: 21, error_value: 7, suspended_days: 2.5}),
  Golden.server("ServerRealmMessages", %R.ServerRealmMessages{messages: [%R.ServerRealmMessages.Message{index: 0, message: "Found a bug? Type /c bug in chat"}]},
    %{"messages.0.0": "Found a bug? Type /c bug in chat"}),
  Golden.server("ServerRealmInfo", %R.ServerRealmInfo{address: R.ServerRealmInfo.ip_to_uint32("10.1.2.3"), port: 24_000, session_key: session_key, account_id: 3, realm_name: "Bezgelor", flags: 1, type: :pvp, note_text_id: 77},
    %{host: "10.1.2.3", port: 24_000, session_key: Golden.hex(session_key), account_id: 3, realm_name: "Bezgelor", flags: 1, type: 1, note_text_id: 77}),
  Golden.server("ServerCharacterList", %W.ServerCharacterList{server_time: 1_792_731_952_528, characters: [character], enabled_character_creation_ids: [338, 339], disabled_character_creation_ids: [21], realm_id: 1, char_remove_identity: %W.ServerCharacterList.Identity{realm_id: 1, id: 9}, max_characters: 12},
    %{server_time: 1_792_731_952_528, "characters.0.id": 14, "characters.0.name": "Botkitsample", "characters.0.class_id": 1, "characters.0.race": 1, "characters.0.faction": 167, "characters.0.level": 3,
      "characters.0.world_id": 426, "characters.0.world_zone_id": 648, "characters.0.position": [4110.5, -658.25, -5145.75], "characters.0.yaw": 0.5, "characters.0.path": 2,
      enabled_creation_ids: [338, 339], disabled_creation_ids: [21], realm_id: 1, max_characters: 12}),
  Golden.server("ServerCharacterCreate", %W.ServerCharacterCreate{result: :success, character_id: 14, world_id: 426}, %{character_id: 14, world_id: 426, result: 3}),
  Golden.server("ServerCharacterCreate (name taken)", %W.ServerCharacterCreate{result: :name_taken, character_id: 0, world_id: 0}, %{character_id: 0, result: W.ServerCharacterCreate.result_to_code(:name_taken)}),
  Golden.server("ServerRealmList", %W.ServerRealmList{realms: [%W.ServerRealmList.RealmInfo{realm_id: 2, realm_name: "Mikros", type: 1, status: 1, population: 2, account_realm_data: %W.ServerRealmList.AccountRealmData{realm_id: 2, character_count: 3, last_played_character: "Botkitsample", last_played_time: 5}}], messages: [%W.ServerRealmList.ServerMessage{index: 0, messages: ["hi", "there"]}]},
    %{"realms.0.realm_id": 2, "realms.0.name": "Mikros", "realms.0.type": 1, "realms.0.status": 1, "realms.0.population": 2, "realms.0.character_count": 3, "realms.0.last_played_character": "Botkitsample", "messages.0": ["hi", "there"]}),
  Golden.server("ServerNewRealm", %W.ServerNewRealm{session_key: session_key, address: R.ServerRealmInfo.ip_to_uint32("127.0.0.1"), port: 24_001, realm_name: "Mikros", flags: 2, type: 1},
    %{session_key: Golden.hex(session_key), host: "127.0.0.1", port: 24_001, realm_name: "Mikros", flags: 2, type: 1}),
  Golden.server("ServerChangeWorld", %W.ServerWorldEnter{world_id: 426, position_x: 4110.5, position_y: -658.25, position_z: -5145.75, yaw: 0.5, pitch: 0.0},
    %{world_id: 426, position: [4110.5, -658.25, -5145.75], yaw: 0.5, pitch: 0.0}),
  Golden.server("ServerPlayerChanged", %W.ServerPlayerChanged{guid: 536_870_926, unknown1: 1}, %{guid: 536_870_926, unknown: 1}),
  Golden.server("ServerInstanceSettings", %W.ServerInstanceSettings{difficulty: 1, prime_level: 2, flags: 3, client_entity_send_update_interval: 125},
    %{difficulty: 1, prime_level: 2, flags: 3, entity_send_update_interval_ms: 125}),
  Golden.server("ServerMovementControl", %W.ServerMovementControl{ticket: 5, immediate: true, unit_id: 536_870_926}, %{ticket: 5, immediate: true, unit_id: 536_870_926}),
  Golden.server("ServerEntityCreate (creature)", entity,
    %{guid: 1_073_744_451, entity_type: 0, "model.creature_id": 51_126, create_flags: 3, "stats.0": 442, "stats.10": 3, "stats.2": 500.0, time: 9999, "properties.7": [442.0, 442.0],
      faction1: 1208, faction2: 1208, display_info: 1234, outfit_info: 56, "commands.1.fields.vector": [3939.0, -687.5, -5247.5], "commands.4.fields.vector": [1.5, 0.0, 0.0]}),
  Golden.server("ServerEntityCreate (player)", player_entity,
    %{guid: 536_870_926, entity_type: 20, "model.name": "Botkitsample", "model.character_id": 14, "model.guild_name": "Guild", "model.title": 9, "stats.0": 1200, faction1: 167,
      "commands.1.fields.vector": [4110.5, -658.25, -5145.75]}),
  Golden.server("ServerEntityCreate (pinata)", pinata, %{guid: 1_610_612_801, entity_type: 18, "model.creature_id": 4567, "model.item_id": 7299, "model.item_count": 2, "model.loot_type": 0}),
  Golden.server("ServerEntityCreate (door)", door,
    %{guid: door.guid, entity_type: 4, "model.creature_id": 17_462, "model.active_prop_id": 884_629, "stats.12": 3}),
  Golden.server("ServerEntityStandState", %W.ServerEntityStandState{unit_id: door.guid, stand_state: 4, emote_id: 0},
    %{unit_id: door.guid, stand_state: 4, emote_id: 0}),
  Golden.server("ServerEntityDestroy", %W.ServerEntityDestroy{guid: 1_073_744_451}, %{guid: 1_073_744_451}),
  Golden.server("ServerEntityCommand", commands,
    %{guid: 1_073_744_451, time: 4242, time_reset: false, server_controlled: true, "commands.0.fields.value": 1, "commands.2.fields.positions": [[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]],
      "commands.2.fields.speed": 4.0, "commands.3.fields.vector": [0.25, 0.0, 0.0], "commands.4.fields.spline_id": 321, "commands.4.fields.speed": 2.5, "commands.4.fields.mode": 2,
      "commands.5.fields.unit_id": 536_870_926, "commands.6.fields.vector": [1.0, 0.0, 0.0], "commands.7.fields.vector": [10.5, 20.25, 30.75]}),
  Golden.server("ServerEntityHealthUpdate", %W.ServerEntityHealthUpdate{unit_id: 1_073_744_451, health: 400}, %{unit_id: 1_073_744_451, health: 400}),
  Golden.server("ServerPlayerHealthUpdate", %W.ServerPlayerHealthUpdate{unit_id: 536_870_926, health: 1100, mask: 3}, %{unit_id: 536_870_926, health: 1100, mask: 3}),
  Golden.server("ServerEntityStatUpdateInteger", %W.ServerEntityStatUpdateInteger{unit_id: 536_870_926, stat: 20, value: 450}, %{unit_id: 536_870_926, stat: 20, value: 450}),
  Golden.server("ServerEntityStatUpdateFloat", %W.ServerEntityStatUpdateFloat{unit_id: 536_870_926, stat: 2, value: 500.0}, %{unit_id: 536_870_926, stat: 2, value: 500.0}),
  Golden.server("ServerEntityPropertiesUpdate", %W.ServerEntityPropertiesUpdate{unit_id: 536_870_926, properties: [{7, 1250.0, 1300.0}]}, %{unit_id: 536_870_926, "properties.7": [1250.0, 1300.0]}),
  Golden.server("ServerEntityDeathState", %W.ServerEntityDeathState{unit_id: 1_073_744_451, dead: true, reason: 2, rez_health: 10}, %{unit_id: 1_073_744_451, dead: true, reason: 2, rez_health: 10}),
  Golden.server("ServerUnitEnteredCombat", %W.ServerUnitEnteredCombat{unit_id: 1_073_744_451, in_combat: true}, %{unit_id: 1_073_744_451, in_combat: true}),
  Golden.server("ServerEntityTargetUnit", %W.ServerEntityTargetUnit{unit_id: 1_073_744_451, new_target_id: 536_870_926, threat_level: 4}, %{unit_id: 1_073_744_451, target_id: 536_870_926, threat_level: 4}),
  Golden.server("ServerQuestInit", %W.ServerQuestList{completed: [100, %{quest_id: 101, completed_today: true}], inactive: [%{quest_id: 200, state: 5}], active: [%{quest_id: 3480, state: 1, flags: 2, objectives: [1, 0], timer: 30}], daily_random_seed: 7},
    %{completed: [100, 101], "inactive.0.quest_id": 200, "inactive.0.state": 5, "active.0.quest_id": 3480, "active.0.state": 1, "active.0.flags": 2, "active.0.objectives": [1, 0], "active.0.timer": 30}),
  Golden.server("ServerQuestStateChange", %W.ServerQuestStateChange{quest_id: 3480, state: 1, quest_objective_id: 9}, %{quest_id: 3480, state: 1, objective_id: 9}),
  Golden.server("ServerQuestObjectiveUpdate", %W.ServerQuestObjectiveUpdate{quest_id: 3480, objective_index: 1, completed: 4}, %{quest_id: 3480, objective_index: 1, progress: 4}),
  Golden.server("ServerCombatLog (damage)", %W.ServerCombatLog{entry: {:damage, %{mitigated_damage: 19, raw_damage: 25, shield: 1, absorption: 2, overkill: 3, glance: 4, killed: true, damage_type: 1, effect_type: 8, cast_data: %{caster_id: 536_870_926, target_id: 1_073_744_451, spell4_id: 70_054, combat_result: 2}}}},
    %{type: 3, kind: "damage", amount: 19, killed: true, caster_id: 536_870_926, target_id: 1_073_744_451, spell4_id: 70_054, combat_result: 2, "details.raw_damage": 25, "details.overkill": 3, "details.effect_type": 8}),
  Golden.server("ServerCombatLog (heal)", %W.ServerCombatLog{entry: {:heal, %{amount: 50, overheal: 5, absorption: 0, effect_type: 10, cast_data: %{caster_id: 1, target_id: 2, spell4_id: 3, combat_result: 1}}}},
    %{type: 12, kind: "heal", amount: 50, caster_id: 1, target_id: 2, spell4_id: 3, combat_result: 1, "details.overheal": 5}),
  Golden.server("ServerCombatLog (deflect)", %W.ServerCombatLog{entry: {:deflect, %{multi_hit: false, cast_data: %{caster_id: 1, target_id: 2, spell4_id: 70_045, combat_result: 0}}}},
    %{type: 17, kind: "deflect", caster_id: 1, target_id: 2, spell4_id: 70_045, combat_result: 0}),
  Golden.server("ServerChat", %W.Chat.ServerChat{channel_type: 1, chat_id: 5, from_realm_id: 1, from_id: 14, from_name: "Botkitsample", from_realm: "Bezgelor", text: "Hello, Nexus", formats: [%{type: 5, start: 0, stop: 3, model: {:quest_id, 3480}}], unit_id: 536_870_926},
    %{channel: 1, chat_id: 5, from_character_id: 14, from_name: "Botkitsample", from_realm: "Bezgelor", text: "Hello, Nexus", unit_id: 536_870_926}),
  Golden.server("ServerSpellCastResult", %W.ServerSpellCastResult{client_spell_cast_unique_id: 12, spell4_id: 58_591, cast_result: 0x0F}, %{client_cast_id: 12, spell4_id: 58_591, result: 0x0F}),
  Golden.server("ServerSpellStart", %W.ServerSpellStart{server_unique_id: 78_312, spell4_id: 55_543, root_spell4_id: 55_543, parent_spell4_id: 0, caster_id: 536_870_926, primary_target_id: 1_073_744_451},
    %{server_cast_id: 78_312, spell4_id: 55_543, root_spell4_id: 55_543, parent_spell4_id: 0, caster_id: 536_870_926, primary_target_id: 1_073_744_451}),
  Golden.server("ServerSpellConfirmCast", %W.ServerSpellConfirmCast{client_spell_cast_unique_id: 1, server_unique_id: 78_312, primary_target_id: 1_073_744_451}, %{client_cast_id: 1, server_cast_id: 78_312, primary_target_id: 1_073_744_451}),
  Golden.server("ServerSpellFinish", %W.ServerSpellFinish{server_unique_id: 78_312}, %{server_cast_id: 78_312}),
  Golden.server("ServerLootNotify", %W.ServerLootNotify{owner_unit_id: 1_073_744_451, parent_unit_id: 0, explosion: false, items: [cash, loot_item_struct]},
    %{owner_unit_id: 1_073_744_451, explosion: false, "items.0.loot_unit_id": 1_610_612_802, "items.0.type": 2, "items.0.amount": 8, "items.0.can_loot": true,
      "items.1.loot_unit_id": 1_610_612_801, "items.1.type": 0, "items.1.item_id": 7299, "items.1.amount": 1}),
  Golden.server("ServerLootGrant", %W.ServerLootGrant{owner_unit_id: 1_073_744_451, looter_unit_id: 536_870_926, item: loot_item_struct},
    %{owner_unit_id: 1_073_744_451, looter_unit_id: 536_870_926, "item.loot_unit_id": 1_610_612_801, "item.item_id": 7299}),
  Golden.server("ServerDialogStart", %W.ServerDialogStart{dialog_unit_id: 1_073_741_899, unused: false}, %{unit_id: 1_073_741_899}),
  Golden.server("ServerExperienceGained", %W.ServerExperienceGained{total_xp_gained: 12, rest_xp_amount: 3, signature_xp_amount: 0, reason: 2, unit_target: 1_073_744_451},
    %{total: 12, rest_bonus: 3, signature_bonus: 0, reason: 2, unit_id: 1_073_744_451}),
  Golden.server("ServerActionSet", %W.ServerActionSet{spec_index: 0, unlocked: 1, result: 1, spells: %{0 => 18_309, 1 => 37_968}, shortcuts: %{12 => {2, 4321}}},
    %{spec: 0, unlocked: 1, result: 1, abilities: %{"0" => 18_309, "1" => 37_968}, "slots.12.shortcut_type": 2, "slots.12.object_id": 4321}),
  Golden.server("ServerItemAdd", %W.ServerItemAdd{guid: 0x7000_0000_0003, item_id: 18_309, location: :ability, bag_index: 3, stack_count: 1, durability: 1.0, microchips: [5], glyphs: [6, 7], reason: :no_reason},
    %{"item.guid": 0x7000_0000_0003, "item.item_id": 18_309, "item.location": 4, "item.bag_index": 3, "item.stack_count": 1, "item.durability": 1.0, reason: 0x31}),
  Golden.server("ServerGenericError", %W.ServerGenericError{error: 0x1B}, %{error: 0x1B}),
  Golden.server("ServerResurrectionShow", %W.ServerResurrectionShow{ghost_id: 9, rez_cost: 0, time_until_rez_ms: 1000, dead: true, show_rez_flags: 3, has_caster_rez_request: false, time_until_wake_here_ms: 2000, time_until_force_rez_ms: 3000},
    %{ghost_id: 9, time_until_rez_ms: 1000, dead: true, show_rez_flags: 3, time_until_wake_here_ms: 2000, time_until_force_rez_ms: 3000})
]

# -- opcodes ------------------------------------------------------------------------------------------------------

# The kit's message names (the client's, docs/community/protocol/messages.json) and the server's atoms.
opcode_names = [
  {"ServerHello", :server_hello}, {"ServerAuthEncrypted", :server_auth_encrypted}, {"ServerRealmEncrypted", :server_realm_encrypted},
  {"ClientEncrypted", :client_encrypted}, {"ClientHelloAuth", :client_hello_auth}, {"ClientHelloRealm", :client_hello_realm},
  {"ServerAuthAccepted", :server_auth_accepted}, {"ServerAuthDenied", :server_auth_denied}, {"ServerRealmMessages", :server_realm_messages},
  {"ServerRealmInfo", :server_realm_info}, {"ClientPregameKeepAlive", :client_pregame_keep_alive}, {"ClientCharacterList", :client_character_list},
  {"ServerCharacterList", :server_character_list}, {"ClientCharacterCreate", :client_character_create}, {"ServerCharacterCreate", :server_character_create},
  {"ClientCharacterSelect", :client_character_select}, {"ServerCharacterSelectFail", :server_character_select_fail}, {"ClientRealmList", :client_realm_list},
  {"ServerRealmList", :server_realm_list}, {"ClientSelectRealm", :client_realm_select}, {"ServerNewRealm", :server_new_realm},
  {"ServerChangeWorld", :server_change_world}, {"ClientEnteredWorld", :client_entered_world}, {"ServerPlayerEnteredWorld", :server_player_entered_world},
  {"ServerPlayerChanged", :server_player_changed}, {"ServerInstanceSettings", :server_instance_settings}, {"ServerMovementControl", :server_movement_control},
  {"Server0635", :server0635}, {"ServerEntityCreate", :server_entity_create}, {"ServerEntityDestroy", :server_entity_destroy},
  {"ServerEntityStandState", :server_entity_stand_state},
  {"ServerEntityCommand", :server_entity_command}, {"ClientEntityCommand", :client_entity_command}, {"ServerEntityHealthUpdate", :server_entity_health_update},
  {"ServerPlayerHealthUpdate", :server_player_health_update}, {"ServerEntityStatUpdateInteger", :server_entity_stat_update_integer},
  {"ServerEntityStatUpdateFloat", :server_entity_stat_update_float}, {"ServerEntityPropertiesUpdate", :server_entity_properties_update},
  {"ServerEntityDeathState", :server_entity_death_state}, {"ServerUnitEnteredCombat", :server_unit_entered_combat}, {"ServerEntityTargetUnit", :server_entity_target_unit},
  {"ServerQuestInit", :server_quest_init}, {"ServerQuestStateChange", :server_quest_state_change}, {"ServerQuestObjectiveUpdate", :server_quest_objective_update},
  {"ServerCombatLog", :server_combat_log}, {"ServerChat", :server_chat}, {"ClientChat", :client_chat}, {"ServerSpellCastResult", :server_spell_cast_result},
  {"ServerSpellStart", :server_spell_start}, {"ServerSpellConfirmCast", :server_spell_confirm_cast}, {"ServerSpellFinish", :server_spell_finish},
  {"ServerLootNotify", :server_loot_notify}, {"ServerLootGrant", :server_loot_grant}, {"ServerDialogStart", :server_dialog_start},
  {"ServerExperienceGained", :server_experience_gained}, {"ServerActionSet", :server_action_set}, {"ServerItemAdd", :server_item_add},
  {"ServerGenericError", :server_generic_error}, {"ServerResurrectionShow", :server_resurrection_show}, {"ClientResurrectAccept", :client_resurrect_accept},
  {"ClientEntitySelect", :client_entity_select}, {"ClientCastDefaultAttack", :client_cast_default_attack}, {"ClientCastSpell", :client_cast_spell},
  {"ClientEntityInteract", :client_entity_interact}, {"ClientQuestAccept", :client_quest_accept}, {"ClientQuestComplete", :client_quest_complete},
  {"ClientLootVacuum", :client_loot_vacuum}, {"ClientLootItem", :client_loot_item}
]

opcodes = Map.new(opcode_names, fn {name, atom} -> {name, Opcode.to_integer(atom)} end)

# -- crypto -------------------------------------------------------------------------------------------------------

sample = "the quick brown fox jumps over the lazy dog, 0123456789"
auth_key = PacketCrypt.key_from_auth_build()
ticket_key = PacketCrypt.key_from_ticket(session_key)
{:ok, enc_auth} = PacketCrypt.encrypt(PacketCrypt.new(auth_key), sample)
{:ok, enc_ticket} = PacketCrypt.encrypt(PacketCrypt.new(ticket_key), sample)
{:ok, ^sample} = PacketCrypt.decrypt(PacketCrypt.new(ticket_key), enc_ticket)
rc4_key = :binary.list_to_bin(Enum.to_list(1..64))
{rc4_1, rc4_state} = RC4.encrypt(RC4.init(rc4_key), "first message")
{rc4_2, _} = RC4.encrypt(rc4_state, "second message")

srp_email = "Bot@Example.com"
srp_password = "hunter22"
salt = Base.decode16!("0102030405060708090A0B0C0D0E0F10")
verifier = SRP6.generate_verifier(salt, srp_email, srp_password)
{:ok, srp} = SRP6.new_server(srp_email, salt, verifier)
srp = %{srp | private_b: 0x1234_5678_9ABC_DEF0_1122_3344_5566_7788}
{:ok, b_bytes, srp} = SRP6.server_credentials(srp)
a_priv = 0x0FED_CBA9_8765_4321_0FED_CBA9_8765_4321_0FED_CBA9_8765_4321_0FED_CBA9_8765_4321
{a_bytes, m1, client_key} = Golden.srp_client(srp_email, srp_password, salt, b_bytes, a_priv)
{:ok, srp} = SRP6.calculate_secret(srp, a_bytes)
{:ok, server_key, srp} = SRP6.calculate_session_key(srp)
^server_key = client_key
{:ok, srp} = SRP6.verify_client_evidence(srp, m1)
{:ok, m2} = SRP6.server_evidence(srp)

crypto = %{
  sample: sample,
  session_key: Golden.hex(session_key),
  auth_key: auth_key,
  ticket_key: ticket_key,
  encrypted_auth: Golden.hex(enc_auth),
  encrypted_ticket: Golden.hex(enc_ticket),
  rc4_key: Golden.hex(rc4_key),
  rc4: [Golden.hex(rc4_1), Golden.hex(rc4_2)],
  srp: %{email: srp_email, password: srp_password, salt: Golden.hex(salt), b: Golden.hex(b_bytes), a_private: Integer.to_string(a_priv, 16), a: Golden.hex(a_bytes), m1: Golden.hex(m1), key: Golden.hex(server_key), m2: Golden.hex(m2)},
  game_token: %{guid: "e88d09e6-eced-85e4-01ab-23cd45ef6789", bytes: Golden.hex(token)}
}

out = Path.expand("../tests/golden/vectors.json", __DIR__)
File.mkdir_p!(Path.dirname(out))

# Keys sorted, so the file only changes when a vector does.
File.write!(
  out,
  Jason.encode!(
    Golden.ordered(%{
      generated_by: "tools/botkit/golden/generate.exs",
      client: client,
      server: server,
      opcodes: opcodes,
      crypto: crypto
    }),
    pretty: true
  ) <> "\n"
)

IO.puts("wrote #{out}: #{length(client)} client and #{length(server)} server messages, #{map_size(opcodes)} opcodes")
