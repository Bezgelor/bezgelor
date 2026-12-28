defmodule BezgelorProtocol.ClientOracle.WorldPacketsTest do
  @moduledoc """
  Server packets checked against the real client's parser (see
  `BezgelorProtocol.ClientOracle`). Skipped unless the client binary is present.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.{ClientOracle, CreatureMovement}

  alias BezgelorProtocol.Packets.World.{
    ServerEntityCommand,
    ServerEntityCreate,
    ServerEntityDestroy,
    ServerQuestList,
    ServerStoreCategories
  }

  describe "ServerQuestInit (0x035F)" do
    test "empty quest log" do
      assert :ok =
               ClientOracle.accepts?(
                 :server_quest_list,
                 ClientOracle.encode(ServerQuestList, %ServerQuestList{})
               )
    end

    test "active and completed quests with objectives" do
      packet = %ServerQuestList{
        completed: [1177, 1178],
        active: [
          %{quest_id: 5861, state: :complete, objectives: [%{current: 3}, %{current: 1}]},
          %{quest_id: 7000, state: :accepted, objectives: []}
        ],
        daily_random_seed: 0xDEADBEEF
      }

      assert :ok =
               ClientOracle.accepts?(
                 :server_quest_list,
                 ClientOracle.encode(ServerQuestList, packet)
               )
    end
  end

  describe "ServerEntityCommand (0x0638)" do
    test "creature path movement as sent by the creature AI" do
      packet = %ServerEntityCommand{
        guid: 0x4000_0001,
        time: 123_456,
        server_controlled: true,
        commands: [
          %{type: :set_state, state: 0x02},
          %{type: :set_move_defaults, blend: false},
          %{type: :set_rotation_defaults, blend: false},
          %{
            type: :set_position_path,
            positions: [{1.0, 2.0, 3.0}, {4.0, 5.0, 6.0}, {7.0, 8.0, 9.0}],
            speed: 3.0,
            spline_type: :linear,
            spline_mode: :one_shot,
            offset: 0,
            blend: true
          }
        ]
      }

      assert :ok =
               ClientOracle.accepts?(
                 :server_entity_command,
                 ClientOracle.encode(ServerEntityCommand, packet)
               )
    end

    test "a chase leg bent over a hill (eleven points, the most Zone.ChaseTerrain sends)" do
      points = for i <- 0..10, do: {4183.6 + i * 3.0, -710.5 + min(i, 10 - i) * 1.2, -5331.1}
      payload = CreatureMovement.encode(0x4000_0001, CreatureMovement.path_commands(points, 10.0))

      assert :ok = ClientOracle.accepts?(:server_entity_command, payload)

      # The client reads the whole message: no bytes are left over or missing.
      assert {:ok, %{consumed_bits: bits}} = ClientOracle.unpack(:server_entity_command, payload)
      assert div(bits + 7, 8) == byte_size(payload)
    end

    test "table spline patrol launch as sent by the creature AI" do
      nodes =
        for x <- [-5.0, 0.0, 10.0, 20.0, 25.0],
            do: %{position: {x, -700.0, 100.0}, delay: 10.0}

      {:ok, spline} = BezgelorCore.Spline.new(15022, nodes, 1, 8, 3.0)
      payload = CreatureMovement.encode(0x4000_0001, CreatureMovement.spline_commands(spline, 1.37))

      assert :ok = ClientOracle.accepts?(:server_entity_command, payload)
    end

    test "creature stop, path and default commands" do
      for commands <- [
            CreatureMovement.stop_commands({4706.3, -734.7, -5662.1}),
            CreatureMovement.path_commands([{1.0, 2.0, 3.0}, {4.0, 5.0, 6.0}], 2.5),
            [
              %{type: :set_velocity_defaults, blend: false},
              %{type: :set_state_default},
              %{type: :set_mode_default},
              %{type: :set_mode, mode: 3}
            ],
            # A unit drawn larger (SetScale), blended
            [%{type: :set_scale, scale: 1.21, blend: true}]
          ] do
        assert :ok =
                 ClientOracle.accepts?(
                   :server_entity_command,
                   CreatureMovement.encode(0x4000_0001, commands)
                 )
      end
    end

    test "position, rotation and move commands" do
      packet = %ServerEntityCommand{
        guid: 0x2000_0001,
        time: 1,
        commands: [
          %{type: :set_position, position: {29.1, -853.9, -560.2}, blend: false},
          %{type: :set_rotation, rotation: {-2.75, 0.0, 0.0}, blend: false},
          %{type: :set_move, move: {0.0, 0.0, 1.0}, blend: false}
        ]
      }

      assert :ok =
               ClientOracle.accepts?(
                 :server_entity_command,
                 ClientOracle.encode(ServerEntityCommand, packet)
               )
    end

    test "a creature in combat facing its target" do
      packet = %ServerEntityCommand{
        guid: 0x4000_0001,
        time: 1,
        server_controlled: true,
        commands: [
          %{type: :set_state_default},
          %{type: :set_position, position: {29.1, -853.9, -560.2}, blend: true},
          %{type: :set_rotation_face_unit, unit_id: 0x2000_0001, blend: false}
        ]
      }

      payload = ClientOracle.encode(ServerEntityCommand, packet)
      assert :ok = ClientOracle.accepts?(:server_entity_command, payload)

      assert {:error, _} =
               ClientOracle.accepts?(:server_entity_command, binary_part(payload, 0, byte_size(payload) - 1))
    end
  end

  test "ServerEntityDestroy (0x0355)" do
    packet = %ServerEntityDestroy{guid: 0x4000_0001}

    assert :ok =
             ClientOracle.accepts?(
               :server_entity_destroy,
               ClientOracle.encode(ServerEntityDestroy, packet)
             )
  end

  describe "ServerStoreCategories (0x0988)" do
    test "empty storefront (what the server sends today)" do
      packet = %ServerStoreCategories{categories: [], real_currency: 1}

      assert :ok =
               ClientOracle.accepts?(
                 :server_store_categories,
                 ClientOracle.encode(ServerStoreCategories, packet)
               )
    end

    test "categories and currency packages" do
      packet = %ServerStoreCategories{
        categories: [
          %{
            name: "Mounts",
            description: "Ride in style",
            category_id: 1,
            parent_category_id: 0,
            index: 1,
            visible: true
          },
          %{
            name: "Hoverboards",
            description: "",
            category_id: 2,
            parent_category_id: 1,
            index: 2,
            visible: false
          }
        ],
        real_currency: 1,
        currency_packages: [%{id: 1, name: "1000 NCoin", count: 1000, price: 9.99}]
      }

      assert :ok =
               ClientOracle.accepts?(
                 :server_store_categories,
                 ClientOracle.encode(ServerStoreCategories, packet)
               )
    end
  end

  describe "ServerEntityCreate (0x0262)" do
    defp creature_state(entity_type) do
      %{
        entity: %BezgelorCore.Entity{
          guid: 0x4000_0001,
          type: :creature,
          name: "Holoring",
          level: 3,
          position: {91.0, -850.0, -470.0},
          rotation: {1.5, 0.0, 0.0},
          health: 100,
          max_health: 100,
          creature_id: 73416,
          faction: 219
        },
        template: %{display_info: 29333, max_health: 100, level: 3, faction: :neutral},
        ai: BezgelorCore.AI.new({91.0, -850.0, -470.0}, wander_enabled: false),
        spawn_def: %{
          entity_type: entity_type,
          creature_id: 73416,
          display_info: 29333,
          faction1: 219,
          faction2: 219
        },
        world_id: 3460
      }
    end

    for {name, type} <- [non_player: 0, collectable_unit: 8, simple: 10, simple_collidable: 32] do
      test "creature spawn as #{name}" do
        packet = ServerEntityCreate.from_creature(creature_state(unquote(type)))
        payload = ClientOracle.encode(ServerEntityCreate, packet)

        assert :ok = ClientOracle.accepts?(:server_entity_create, payload)

        assert {:error, _} =
                 ClientOracle.accepts?(
                   :server_entity_create,
                   binary_part(payload, 0, byte_size(payload) - 4)
                 )
      end
    end

    test "a unit bound to a prop of the client's world (WorldPlacement type 1) is read to the last bit" do
      # The Field Assignment Terminal in Thayd: ActivePropId 4435923 in the retail capture.
      plain = creature_state(10)
      bound = %{plain | spawn_def: Map.put(plain.spawn_def, :active_prop_id, 4_435_923)}

      plain_packet = ServerEntityCreate.from_creature(plain)
      bound_packet = ServerEntityCreate.from_creature(bound)
      assert bound_packet.active_prop_id == 4_435_923
      assert plain_packet.active_prop_id == 0

      plain_payload = ClientOracle.encode(ServerEntityCreate, plain_packet)
      bound_payload = ClientOracle.encode(ServerEntityCreate, bound_packet)

      assert :ok = ClientOracle.accepts?(:server_entity_create, bound_payload)

      assert {:error, _} =
               ClientOracle.accepts?(
                 :server_entity_create,
                 binary_part(bound_payload, 0, byte_size(bound_payload) - 4)
               )

      # WorldPlacement type 0 is 3 bits, type 1 is 2 + 64 + 14: 77 bits more, exactly.
      {:ok, plain_read} = ClientOracle.unpack(:server_entity_create, plain_payload)
      {:ok, bound_read} = ClientOracle.unpack(:server_entity_create, bound_payload)
      assert bound_read.consumed_bits - plain_read.consumed_bits == 77
    end

    test "every unit type that carries a prop is read: mailbox, door, bind point" do
      for type <- [12, 4, 19] do
        state = creature_state(type)
        state = %{state | spawn_def: Map.put(state.spawn_def, :active_prop_id, 320_934)}

        assert :ok =
                 ClientOracle.accepts?(
                   :server_entity_create,
                   ClientOracle.encode(ServerEntityCreate, ServerEntityCreate.from_creature(state))
                 )
      end
    end

    test "vendor creature with captured spawn stats (Data-type StandState) and two factions" do
      state = creature_state(0)

      state = %{
        state
        | spawn_def:
            Map.merge(state.spawn_def, %{
              vendor: true,
              faction2: 166,
              stat_overrides: [
                %{stat_id: 0, value: 51_803_840.0},
                %{stat_id: 10, value: 50.0},
                %{stat_id: 12, value: 1.0},
                %{stat_id: 13, value: 0.0},
                %{stat_id: 14, value: 4745.0},
                %{stat_id: 15, value: 1.0},
                %{stat_id: 20, value: 46_024_420.0},
                %{stat_id: 21, value: 2.0},
                %{stat_id: 22, value: 0.0}
              ]
            })
      }

      packet = ServerEntityCreate.from_creature(state)
      assert packet.create_flags == 0x04

      assert :ok =
               ClientOracle.accepts?(
                 :server_entity_create,
                 ClientOracle.encode(ServerEntityCreate, packet)
               )
    end

    test "player with stats, appearance and gear" do
      packet = %ServerEntityCreate{
        guid: 0x2000_0001,
        entity_type: 20,
        character_id: 1,
        realm_id: 1,
        name: "Tester",
        race: 1,
        class: 1,
        sex: 0,
        group_id: 0,
        bones: [0.1, -0.2, 0.0],
        title: 0,
        create_flags: 0,
        stats: [{0, 0, 500}, {10, 0, 3}, {15, 0, 1}],
        properties: [{7, 500.0, 500.0}],
        time: 1234,
        visible_items: [{24, 5, 0, 0}, {25, 135, 0, 0}, {1, 4567, 0, -1}],
        faction1: 167,
        faction2: 167,
        display_info: 0,
        outfit_info: 0,
        position: {61.8, -848.5, -500.3},
        rotation: {-2.75, 0.0, 0.0}
      }

      assert :ok =
               ClientOracle.accepts?(
                 :server_entity_create,
                 ClientOracle.encode(ServerEntityCreate, packet)
               )
    end

    test "a player in a guild and two circles carries the nameplate and the guild ids" do
      packet = %ServerEntityCreate{
        guid: 0x2000_0001,
        entity_type: 20,
        character_id: 1,
        realm_id: 1,
        name: "Tester",
        bones: [],
        guild_name: "Tank Commanders",
        guild_type: 1,
        guild_ids: [7, 8, 9],
        stats: [{0, 0, 500}, {10, 0, 3}, {15, 0, 1}],
        properties: [{7, 500.0, 500.0}],
        time: 1234,
        faction1: 167,
        faction2: 167,
        position: {61.8, -848.5, -500.3},
        rotation: {-2.75, 0.0, 0.0}
      }

      payload = ClientOracle.encode(ServerEntityCreate, packet)
      assert :ok = ClientOracle.accepts?(:server_entity_create, payload)
      # one more guild id is 64 more bits
      longer = ClientOracle.encode(ServerEntityCreate, %{packet | guild_ids: [7, 8, 9, 10]})
      assert byte_size(longer) >= byte_size(payload) + 7
      assert :ok = ClientOracle.accepts?(:server_entity_create, longer)
    end
  end
end
