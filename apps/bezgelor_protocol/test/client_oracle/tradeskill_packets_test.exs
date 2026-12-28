defmodule BezgelorProtocol.ClientOracle.TradeskillPacketsTest do
  @moduledoc """
  Tradeskills, crafting and the supply satchel: every server message, checked
  against the client's own parser (accepted whole, rejected when cut short),
  the HarvestUnit entity, and the readers of the client's messages, built from
  the decompiled pack layouts (docs/community/protocol/families/tradeskills.md,
  docs/research/2026-10-11-crafting.md).
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.{ClientOracle, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ClientTradeskills, ServerEntityCreate}
  alias BezgelorProtocol.Packets.World.Tradeskills, as: P

  defp cut(payload), do: binary_part(payload, 0, byte_size(payload) - 1)

  defp check(packet) do
    module = packet.__struct__
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(module.opcode(), payload), "#{inspect(module)} rejected"

    if byte_size(payload) > 0,
      do: assert({:error, _} = ClientOracle.accepts?(module.opcode(), cut(payload)))

    payload
  end

  @mining %{tradeskill_id: 13, xp: 1250, active: true, proficiency_flags: 0, talent_points: 0, talents: []}
  @weaponsmith %{tradeskill_id: 1, xp: 300, active: true, proficiency_flags: 0, talent_points: 2, talents: [155, 0, 157]}

  describe "server messages" do
    test "ServerProfessionsLoad (0x0856): professions, schematics, discoveries, cooldown" do
      payload =
        check(%P.ServerProfessionsLoad{
          professions: [@mining, @weaponsmith, %{@mining | tradeskill_id: 2, active: false}],
          learned: [32, 982, 1100],
          discovered: [{1099, 2.5, 1.75}, {983, -1.0, 0.5}],
          discovered_flags: [1, 0],
          relearn_cooldown: 3600
        })

      assert <<3::little-32, 13::little-32, 1250::little-32, 1::little-32, _::binary>> = payload
      check(%P.ServerProfessionsLoad{})
    end

    test "ServerProfessionUpdate (0x0860): one profession, 60 bytes" do
      payload = check(%P.ServerProfessionUpdate{profession: @weaponsmith})
      assert byte_size(payload) == 60
      assert <<1::little-32, 300::little-32, 1::little-32, 0::little-32, 2::little-32, 155::little-32, 0::little-32, 157::little-32, _::binary>> = payload
    end

    test "ServerSchematicAddLearned (0x085F) and ServerSchematicRemoveLearned (0x085E)" do
      payload = check(%P.ServerSchematicAddLearned{tradeskill_id: 2, schematic_id: 1099, discovery_x: 2.5, discovery_y: -1.25})
      assert <<2::little-32, 1099::little-32, 2.5::little-float-32, -1.25::little-float-32>> = payload
      assert <<1::little-32, 77::little-32>> = check(%P.ServerSchematicRemoveLearned{tradeskill_id: 1, schematic_id: 77})
    end

    test "ServerTradeskillRelearnCooldown (0x0861)" do
      assert <<86_400::little-32>> = check(%P.ServerTradeskillRelearnCooldown{cooldown: 86_400})
    end

    test "ServerProfessionModifiers (0x084C): none, and one" do
      check(%P.ServerProfessionModifiers{modifiers: []})

      check(%P.ServerProfessionModifiers{
        modifiers: [%{type: 1, tradeskill_id: 2, item_type_id: 0, item_material_id: 0, coefficient: 1.1, fixed_value: 0}]
      })
    end

    test "ServerCraftingCurrentCraft (0x0854)" do
      check(%P.ServerCraftingCurrentCraft{
        schematic_id: 1098,
        schematic_count: 1,
        additive_count: 2,
        item_modifiers: [14_649],
        item_id: 18_520,
        discovery_x: 1.5,
        discovery_y: 0.75
      })
    end

    test "ServerCraftingCurrentCraft (0x0854) of a circuit craft: the sockets' groups in GlyphData" do
      # low byte 1, then 3 bits per socket: Fire, Air, Life
      glyph = 1 + Bitwise.bsl(4, 8) + Bitwise.bsl(1, 11) + Bitwise.bsl(6, 14)

      payload =
        check(%P.ServerCraftingCurrentCraft{schematic_id: 5599, schematic_count: 1, glyph_data: glyph})

      # schematic 15 bits, CraftStats 64, then GlyphData 32 (bit-packed, not byte aligned)
      assert byte_size(payload) == 69
    end

    test "ServerItemAdd (0x0111) of crafted gear: circuit data, five stat multipliers, the power core" do
      alias BezgelorProtocol.Packets.World.{NetworkItem, ServerItemAdd}

      stored = %{
        id: 91,
        item_id: 81_281,
        container_type: :bag,
        slot: 0,
        quantity: 1,
        charges: 0,
        durability: 100,
        circuit: %{"props" => [34, 32, 0, 0, 0], "mults" => [1.0625, 0.875], "apsp" => 1, "apsp_max" => 2, "core" => 13_940}
      }

      packet = ServerItemAdd.from_db(stored, :craft)
      <<charged::little-32>> = <<1.0625::float-little-32>>
      assert hd(packet.microchips) == charged
      assert length(packet.microchips) == 5
      assert packet.core_item_id == 13_940
      assert Bitwise.band(packet.random_circuit_data, 0xFFFF) == 35 + Bitwise.bsl(33, 8)

      payload = ClientOracle.encode(ServerItemAdd, packet)
      assert :ok = ClientOracle.accepts?(:server_item_add, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_item_add, cut(payload))
      assert NetworkItem.circuit_fields(nil) == %{}
    end

    test "ServerItemDelete (0x0148) with the Salvage reason, and the materials' ServerItemAdd" do
      alias BezgelorProtocol.Packets.World.{ServerItemAdd, ServerItemDelete}
      payload = ClientOracle.encode(ServerItemDelete, %ServerItemDelete{guid: 77, reason: :salvage})
      assert :ok = ClientOracle.accepts?(:server_item_delete, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_item_delete, cut(payload))

      add = ServerItemAdd.from_db(%{id: 78, item_id: 81_821, container_type: :bag, slot: 2, quantity: 2, charges: 0, durability: 100}, :salvage)
      payload = ClientOracle.encode(ServerItemAdd, add)
      assert :ok = ClientOracle.accepts?(:server_item_add, payload)
    end

    test "ServerCraftingFinish (0x0853): a pass with returned materials, and a fail" do
      check(%P.ServerCraftingFinish{
        pass: true,
        schematic_id: 1099,
        item_id: 18_521,
        hot_or_cold: 2,
        direction: 3,
        earned_xp: 10,
        materials_returned: [14_273, 14_649]
      })

      check(%P.ServerCraftingFinish{pass: false, schematic_id: 1098, item_id: 0, earned_xp: 2})
    end

    test "ServerTradeskillSigilResult (0x085D): 4 bits" do
      check(%P.ServerTradeskillSigilResult{result: 3})
    end

    test "ServerSupplySatchelUpdate (0x0199): material 14 bits, count 16" do
      payload = check(%P.ServerSupplySatchelUpdate{material_id: 189, stack_count: 250})
      <<v::little-32>> = payload
      assert Bitwise.band(v, 0x3FFF) == 189
      assert Bitwise.bsr(v, 14) |> Bitwise.band(0xFFFF) == 250
    end
  end

  describe "entities" do
    test "ServerEntityCreate of a HarvestUnit (5) captured without health: creature id model, only its dug-in StandState" do
      state = %{
        entity: %BezgelorCore.Entity{
          guid: 0x4000_0010,
          type: :creature,
          name: "Iron Node",
          level: 10,
          position: {3606.116, -844.536, -2145.469},
          rotation: {0.0, 0.0, 0.0},
          health: 1,
          max_health: 1,
          creature_id: 18_563,
          faction: 219
        },
        template: %{display_info: 27_356, max_health: 1, level: 10, faction: :neutral},
        ai: BezgelorCore.AI.new({3606.116, -844.536, -2145.469}, wander_enabled: false),
        spawn_def: %{entity_type: 5, creature_id: 18_563, display_info: 27_356, faction1: 219, faction2: 219},
        world_id: 51
      }

      packet = ServerEntityCreate.from_creature(state)
      assert packet.entity_type == 5
      # (an Iron Node sits dug in, BezgelorData.BurrowedNodes)
      assert packet.stats == [{12, 2, 7}]

      payload = ClientOracle.encode(ServerEntityCreate, packet)
      assert :ok = ClientOracle.accepts?(:server_entity_create, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_entity_create, binary_part(payload, 0, byte_size(payload) - 4))

      node = put_in(state.spawn_def[:stat_overrides], [%{stat_id: 0, value: 1540.0}, %{stat_id: 10, value: 10.0}])
      node = %{node | entity: %{node.entity | health: 1540, max_health: 1540}}
      packet = ServerEntityCreate.from_creature(node)
      assert packet.stats == [{0, 0, 1540}, {10, 0, 10}, {12, 2, 7}]
      assert packet.properties == [{7, 1540.0, 1540.0}]
      assert :ok = ClientOracle.accepts?(:server_entity_create, ClientOracle.encode(ServerEntityCreate, packet))
    end
  end

  describe "client messages" do
    defp bin(fields) do
      fields
      |> Enum.reduce(PacketWriter.new(), fn {v, n}, w -> PacketWriter.write_bits(w, v, n) end)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()
    end

    test "ClientTradeskillLearn (0x0857)" do
      assert {:ok, %{learn: 13, drop: 0}} = ClientTradeskills.read(:client_tradeskill_learn, bin([{13, 32}, {0, 32}]))
      assert {:ok, %{learn: 15, drop: 18}} = ClientTradeskills.read(:client_tradeskill_learn, bin([{15, 32}, {18, 32}]))
    end

    test "ClientCraftingSimpleCraft (0x0850), CraftItem (0x0851), AutoCraft (0x0852)" do
      assert {:ok, %{spellcast_id: 7, station_unit_id: 900, schematic_id: 32}} =
               ClientTradeskills.read(:client_crafting_simple_craft, bin([{7, 32}, {900, 32}, {32, 32}]))

      assert {:ok, %{schematic_id: 1098, count: 1, catalyst_item_id: 0x2_0001}} =
               ClientTradeskills.read(:client_crafting_craft_item, bin([{1, 32}, {900, 32}, {1098, 32}, {1, 32}, {0x2_0001, 18}]))

      assert {:ok, %{schematic_id: 32, count: 5}} =
               ClientTradeskills.read(:client_crafting_craft_item_auto_craft, bin([{1, 32}, {900, 32}, {32, 32}, {5, 32}]))
    end

    test "ClientCraftingAdditive (0x084A) and ClientCraftingAbandon (0x084D)" do
      assert {:ok, %{station_unit_id: 900, additive_item_id: 18_647, catalyst_item_id: 0}} =
               ClientTradeskills.read(:client_crafting_additive, bin([{900, 32}, {18_647, 18}, {0, 18}]))

      assert {:ok, %{}} = ClientTradeskills.read(:client_crafting_abandon, <<>>)
    end

    test "ClientCraftingComplexCraft (0x084F)" do
      assert {:ok, %{schematic_id: 77, power_core_item_id: 1234, ap_sp_split_delta: 5, charge_counts: [1, 2]}} =
               ClientTradeskills.read(
                 :client_crafting_complex_craft,
                 bin([{1, 32}, {900, 32}, {77, 32}, {0, 64}, {1234, 18}, {5, 32}, {2, 3}, {1, 32}, {2, 32}])
               )
    end

    test "talents: ClientTradeskillPickTalent (0x084E), ClientTradeskillResetTalents (0x0858)" do
      assert {:ok, %{tradeskill_id: 2, tier: 43, bonus_id: 155}} =
               ClientTradeskills.read(:client_tradeskill_pick_talent, bin([{2, 32}, {43, 32}, {155, 32}]))

      assert {:ok, %{tradeskill_id: 2}} = ClientTradeskills.read(:client_tradeskill_reset_talents, bin([{2, 32}]))
    end

    test "runes: ClientCraftingRuneInstall (0x085B), RuneSlotClear (0x085A), RuneSlotAdd (0x0859), RuneSlotReroll (0x085C)" do
      assert {:ok, %{item_guid: 77, rune_item_ids: [78_240, 0, 78_242]}} =
               ClientTradeskills.read(:client_crafting_rune_install, bin([{77, 64}, {3, 32}, {78_240, 32}, {0, 32}, {78_242, 32}]))

      assert {:ok, %{item_guid: 77, slot_index: 2, recover: true, use_group_currency: false}} =
               ClientTradeskills.read(:client_crafting_rune_slot_clear, bin([{77, 64}, {2, 32}, {1, 1}, {0, 1}]))

      assert {:ok, %{item_guid: 77, not_fusion: true, rune_type: 9}} =
               ClientTradeskills.read(:client_crafting_rune_slot_add, bin([{77, 64}, {1, 1}, {9, 5}]))

      assert {:ok, %{item_guid: 77, slot_index: 1, rune_type: 0}} =
               ClientTradeskills.read(:client_crafting_rune_slot_reroll, bin([{77, 64}, {1, 32}, {0, 5}]))

      # more runes than any item has slots is refused
      assert {:error, _} = ClientTradeskills.read(:client_crafting_rune_install, bin([{77, 64}, {99, 32}]))
    end

    test "ClientItemUseLootBag (0x015E): ItemLocation (location 9, bag index u32), then the item guid u64" do
      assert {:ok, %{location: 1, bag_index: 12, item_guid: 4_401}} =
               ClientTradeskills.read(:client_item_use_loot_bag, bin([{1, 9}, {12, 32}, {4_401, 64}]))

      assert {:error, _} = ClientTradeskills.read(:client_item_use_loot_bag, bin([{1, 9}]))
    end

    test "ServerItemAdd (0x0111) of engraved gear: slot types in RandomGlyphData, the runes in Glyphs" do
      alias BezgelorProtocol.Packets.World.ServerItemAdd

      stored = %{
        id: 92,
        item_id: 1219,
        container_type: :equipped,
        slot: 1,
        quantity: 1,
        charges: 0,
        durability: 100,
        runes: %{"slots" => [4, 2, 7], "installed" => [78_240, 0, 0]}
      }

      packet = ServerItemAdd.from_db(stored)
      assert packet.glyphs == [78_240, 0, 0]
      # 1219 starts with 2 slots (quality 4): the third was bought, bits 3-5 = 1.
      assert packet.random_glyph_data ==
               Bitwise.bsl(4, 7) + Bitwise.bsl(2, 10) + Bitwise.bsl(7, 13) + Bitwise.bsl(1, 3)
      payload = ClientOracle.encode(ServerItemAdd, packet)
      assert :ok = ClientOracle.accepts?(:server_item_add, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_item_add, cut(payload))
    end

    test "ServerItemAdd of rune gear: the client reads the circuit-present marker (top byte of RandomCircuitData)" do
      alias BezgelorProtocol.Packets.World.ServerItemAdd

      # Rune Rundown shoulders (Item2 family 1): without the marker the client clears the slot types
      # of an armour item and "add slot" crashes (bez-x8q7); see network_item_rune_circuit_test.exs.
      stored = %{id: 93, item_id: 84_804, container_type: :bag, slot: 1, quantity: 1, charges: 0, durability: 100}
      packet = ServerItemAdd.from_db(stored)
      assert packet.random_circuit_data == Bitwise.bsl(1, 56)

      payload = ClientOracle.encode(ServerItemAdd, packet)
      assert {:ok, %{struct: struct}} = ClientOracle.unpack(:server_item_add, payload)

      # The client's message struct: RandomCircuitData at +0x28 (8 bytes), RandomGlyphData at +0x30.
      <<_::binary-size(0x28), circuit::little-unsigned-64, glyph::little-unsigned-32, _::binary>> =
        Base.decode16!(struct, case: :lower)

      assert circuit == Bitwise.bsl(1, 56)
      assert glyph == Bitwise.bsl(6, 7)
      assert :ok = ClientOracle.accepts?(:server_item_add, payload)
    end

    test "supply satchel: ClientItemMoveToSupplySatchel (0x012A), ClientItemMoveFromSupplySatchel (0x0184)" do
      assert {:ok, %{item_guid: 99, amount: 20}} =
               ClientTradeskills.read(:client_item_move_to_supply_satchel, bin([{99, 64}, {20, 32}]))

      assert {:ok, %{material_id: 189, amount: 5, location: 1, bag_index: 3}} =
               ClientTradeskills.read(:client_item_move_from_supply_satchel, bin([{189, 14}, {5, 32}, {1, 9}, {3, 32}]))
    end
  end
end
