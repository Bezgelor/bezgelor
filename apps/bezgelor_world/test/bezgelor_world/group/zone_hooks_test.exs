defmodule BezgelorWorld.Group.ZoneHooksTest do
  # Uses the application's Group.Manager (membership comes from its ETS table). Group.Manager.request/2
  # asks Moderation.shadowed?, which looks the account up in the database when Presence has none.
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.Group.{Manager, ZoneHooks}

  @a 9_100_001
  @b 9_100_002
  @c 9_100_003

  defp online(cid, name) do
    Manager.player_online(cid, %{
      name: name,
      faction: 167,
      race: 1,
      class: 1,
      sex: 0,
      level: 3,
      path: 0,
      guid: EntityId.player(cid),
      connection: self(),
      world_id: 426,
      world_zone_id: 647,
      instance_id: 1,
      position: {0.0, 0.0, 0.0},
      health: 600,
      health_max: 600
    })
  end

  setup do
    online(@a, "HookA")
    online(@b, "HookB")
    online(@c, "HookC")
    Manager.request(:invite, [@a, "HookB", System.monotonic_time(:millisecond)])
    Manager.sync()
    Manager.request(:invite_response, [@b, Manager.group_id(@a), true])
    Manager.sync()

    on_exit(fn ->
      for cid <- [@a, @b, @c], do: Manager.player_offline(cid)
      Manager.request(:leave, [@a, Manager.group_id(@a) || 0, true])
      Manager.sync()
    end)

    :ok
  end

  defp zone(players, instance \\ nil) do
    %{
      zone_data: if(instance, do: %{instance: instance}, else: %{}),
      player_info:
        Map.new(players, fn {cid, _pos, _hp, ghost} ->
          {EntityId.player(cid), %{character: %{id: cid}, ghost: ghost}}
        end),
      entities:
        Map.new(players, fn {cid, pos, hp, _ghost} ->
          {EntityId.player(cid),
           %Entity{guid: EntityId.player(cid), type: :player, position: pos, health: hp}}
        end)
    }
  end

  # A grouped player's zone info with a shield of 900 (ShieldCapacityMax, property 41), 350 left.
  defp shielded(cid),
    do: %{
      character: %{id: cid, name: "HookB"},
      ghost: nil,
      properties: %{41 => 900.0},
      shield: 350
    }

  # The first four packed floats of a ServerGroupMemberStatUpdate: health, max, shield, max.
  # Before them: group id 64, identity 14 + 64, levels 7 + 7, 17, member id 16, 5 x (16 + 8).
  defp vitals(payload) do
    {:ok, _, reader} =
      payload
      |> PacketReader.new()
      |> PacketReader.read_bits(64 + 14 + 64 + 7 + 7 + 17 + 16 + 5 * 24)

    {vitals, _reader} =
      Enum.map_reduce([:health, :health_max, :shield, :shield_max], reader, fn key, reader ->
        {:ok, bits, reader} = PacketReader.read_bits(reader, 16)
        {{key, bits}, reader}
      end)

    vitals
  end

  # The path at the end of a ServerGroupMemberStatUpdate: after the 12 packed floats and the two
  # phase flags of 32 bits.
  defp path(payload) do
    {:ok, _, reader} =
      payload
      |> PacketReader.new()
      |> PacketReader.read_bits(64 + 14 + 64 + 7 + 7 + 17 + 16 + 5 * 24 + 12 * 16 + 2 * 32)

    {:ok, path, _reader} = PacketReader.read_bits(reader, 3)
    path
  end

  # The packets the members (all of them this process) were sent as the group formed.
  defp forget_messages do
    receive do
      _ -> forget_messages()
    after
      0 -> :ok
    end
  end

  # A value as a packed float's 16 bits.
  defp packed(value) do
    writer = PacketWriter.write_packed_float(PacketWriter.new(), value / 1)

    {:ok, bits, _} =
      writer |> PacketWriter.to_binary() |> PacketReader.new() |> PacketReader.read_bits(16)

    bits
  end

  test "the zone reports a member's shield, and the others are sent it with the health" do
    b = EntityId.player(@b)

    state = %{
      zone_id: 426,
      players_in_combat: MapSet.new(),
      player_info: %{b => shielded(@b)},
      entities: %{
        b => %Entity{
          guid: b,
          type: :player,
          level: 3,
          position: {900.0, 0.0, 0.0},
          health: 500,
          max_health: 600
        }
      }
    }

    forget_messages()
    ZoneHooks.report(state)

    assert_receive {:"$gen_cast", {:send_packet, :server_group_member_stat_update, payload}},
                   3_000

    assert vitals(payload) == [
             health: packed(500),
             health_max: packed(600),
             shield: packed(350),
             shield_max: packed(900)
           ]

    assert %{shield: 350, shield_max: 900} = Manager.state().players[@b]
  end

  test "the zone reports a member's new path, and both group windows are sent it" do
    b = EntityId.player(@b)

    state = %{
      zone_id: 426,
      players_in_combat: MapSet.new(),
      player_info: %{b => put_in(shielded(@b), [:character, :active_path], 2)},
      entities: %{
        b => %Entity{
          guid: b,
          type: :player,
          level: 3,
          position: {0.0, 0.0, 0.0},
          health: 600,
          max_health: 600
        }
      }
    }

    forget_messages()
    ZoneHooks.report(state)

    # One for the other member, one for the member itself (both are this process).
    for _ <- 1..2 do
      assert_receive {:"$gen_cast", {:send_packet, :server_group_member_stat_update, payload}},
                     3_000

      assert path(payload) == 2
    end

    assert %{path: 2} = Manager.state().players[@b]
  end

  test "a member who enters a zone brings its shield, before the zone's first report" do
    b = EntityId.player(@b)

    entity = %Entity{
      guid: b,
      type: :player,
      level: 3,
      position: {0.0, 0.0, 0.0},
      health: 500,
      max_health: 600
    }

    ZoneHooks.entered({22, 1}, entity, shielded(@b), self())

    assert %{world_id: 22, name: "HookB", health: 500, shield: 350, shield_max: 900} =
             Manager.state().players[@b]
  end

  test "group members near the kill share it; strangers, the dead and the far away don't" do
    a = EntityId.player(@a)
    b = EntityId.player(@b)
    creature = %Entity{position: {0.0, 0.0, 0.0}}
    assert Manager.members(@a) == [@a, @b]

    near =
      zone([
        {@a, {1.0, 0.0, 0.0}, 600, nil},
        {@b, {50.0, 0.0, 0.0}, 600, nil},
        {@c, {2.0, 0.0, 0.0}, 600, nil}
      ])

    assert Enum.sort(ZoneHooks.credited(near, [a], creature)) == Enum.sort([a, b])

    far = zone([{@a, {1.0, 0.0, 0.0}, 600, nil}, {@b, {150.0, 0.0, 0.0}, 600, nil}])
    assert ZoneHooks.credited(far, [a], creature) == [a]

    dead = zone([{@a, {1.0, 0.0, 0.0}, 600, nil}, {@b, {5.0, 0.0, 0.0}, 0, %{guid: 1}}])
    assert ZoneHooks.credited(dead, [a], creature) == [a]
  end

  test "in an instance the whole party there takes a kill's quest credit; its experience keeps the near, living rule" do
    a = EntityId.player(@a)
    b = EntityId.player(@b)
    creature = %Entity{position: {0.0, 0.0, 0.0}}
    run = %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []}

    # (@b across the arena; @c near, but no groupmate)
    players = [
      {@a, {1.0, 0.0, 0.0}, 600, nil},
      {@b, {140.0, 0.0, 0.0}, 600, nil},
      {@c, {2.0, 0.0, 0.0}, 600, nil}
    ]

    assert Enum.sort(ZoneHooks.quest_credited(zone(players, run), [a], creature)) ==
             Enum.sort([a, b])

    assert ZoneHooks.credited(zone(players, run), [a], creature) == [a]

    # (a member that died at the pull is still on the run)
    dead = [{@a, {1.0, 0.0, 0.0}, 600, nil}, {@b, {5.0, 0.0, 0.0}, 0, %{guid: 1}}]

    assert Enum.sort(ZoneHooks.quest_credited(zone(dead, run), [a], creature)) ==
             Enum.sort([a, b])

    assert ZoneHooks.credited(zone(dead, run), [a], creature) == [a]

    # The open world keeps one rule for both: alive and within 100 units.
    assert ZoneHooks.quest_credited(zone(players), [a], creature) == [a]
    assert ZoneHooks.quest_credited(zone(dead), [a], creature) == [a]
  end
end
