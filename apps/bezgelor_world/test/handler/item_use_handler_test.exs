defmodule BezgelorWorld.Handler.ItemUseHandlerTest do
  @moduledoc """
  ClientItemUse end to end: packet bytes in, the item's ItemSpecial spell cast in the
  player's zone instance, the stack or charge used up and saved, and a refusal
  (cooldown, prerequisite, no such item) answered and consuming nothing.

  Items (Item2 ids, level 1-15 content):

    * 18059 - quest food (Collected Food, stack 25), special 39101 "Small Heal", cooldown 1 s
    * 5735  - a quest clicky (no charges, stack 1), special 5642, cooldown 6 s: costs nothing
    * 6081  - Q3222's explosive (3 charges), special 3614, spell 7782, a 2 s cast without cooldown
    * 12402 - a quest item whose special needs prerequisite 624 (level at least 20)
    * 1     - a shirt whose MaxCharges is 0xFFFFFFFF (not a charged item)

  The item is used up when the cast executes, not when it starts: a double press during
  the cast spends one charge, an interrupted cast none.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Achievements, Characters, Inventory, Realms, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ClientItemUse
  alias BezgelorWorld.Handler.ItemUseHandler
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @food 18059
  @clicky 5735
  @explosive 6081
  @level_item 12402

  @cast_result_cooldown 0x0F

  setup do
    {:ok, account} =
      Accounts.create_account(
        "itemuse#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "ItemRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Itemuser#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 1
      })

    item = fn item_id, slot, quantity, max_stack ->
      {:ok, item} =
        %InventoryItem{}
        |> InventoryItem.changeset(%{
          character_id: character.id,
          item_id: item_id,
          container_type: :bag,
          bag_index: 0,
          slot: slot,
          quantity: quantity,
          max_stack: max_stack
        })
        |> Repo.insert()

      item
    end

    items = %{
      food: item.(@food, 0, 5, 25),
      clicky: item.(@clicky, 1, 1, 1),
      explosive: item.(@explosive, 2, 1, 1),
      levelled: item.(@level_item, 3, 1, 1)
    }

    world_id = 940_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 1,
      position: {0.0, 0.0, 0.0}
    }

    :ok =
      Instance.enter(
        {world_id, 1},
        entity,
        Map.put(character, :appearance, nil),
        fake_connection()
      )

    state = %{
      session_data: %{
        character_id: character.id,
        world_id: world_id,
        instance_id: 1,
        entity_guid: guid
      }
    }

    {:ok, character: character, items: items, state: state, zone: {world_id, 1}, guid: guid}
  end

  # Forwards every packet the zone sends the player to the test.
  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  # ClientItemUse: CastingId, Location, TargetUnitId, TargetLocation, Position.
  defp use_packet(casting_id, slot, target \\ 0) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(casting_id)
    |> PacketWriter.write_bits(1, 9)
    |> PacketWriter.write_uint32(slot)
    |> PacketWriter.write_uint32(target)
    |> PacketWriter.write_bits(0, 9)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_float32(1.0)
    |> PacketWriter.write_float32(2.0)
    |> PacketWriter.write_float32(3.0)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  defp use_item(state, casting_id, slot) do
    case ItemUseHandler.handle(use_packet(casting_id, slot), state) do
      {:reply_multi_world_encrypted, packets, _state} -> Enum.map(packets, &elem(&1, 0))
      {:ok, _state} -> []
    end
  end

  # ServerSpellCastResult: client cast id u32, Spell4 id 18 bits, CastResult 9 bits.
  defp assert_cast_refused(casting_id, result) do
    assert_receive {:sent, :server_spell_cast_result, data}
    reader = BezgelorProtocol.PacketReader.new(data)
    {:ok, id, reader} = BezgelorProtocol.PacketReader.read_uint32(reader)
    {:ok, _spell, reader} = BezgelorProtocol.PacketReader.read_bits(reader, 18)
    {:ok, got, _reader} = BezgelorProtocol.PacketReader.read_bits(reader, 9)
    assert {id, got} == {casting_id, result}
  end

  test "the packet reads as the client's 242 bits" do
    payload = use_packet(7, 3, 99)
    assert byte_size(payload) == 31

    assert {:ok,
            %ClientItemUse{
              casting_id: 7,
              location: %{location: 1, bag_index: 3},
              target_unit_id: 99,
              position: {1.0, 2.0, 3.0}
            }, _} =
             ClientItemUse.read(BezgelorProtocol.PacketReader.new(payload))
  end

  test "a consumable casts its special's spell, loses one of the stack, and a second use on cooldown consumes nothing",
       ctx do
    %{items: items, state: state, character: character} = ctx
    {:ok, _} = Registry.register(BezgelorWorld.Progress.Registry, character.id, nil)

    assert [] = use_item(state, 101, 0)
    assert_receive {:sent, :server_spell_start, _}, 1_000
    assert_receive {:sent, :server_item_stack_count_update, _}, 2_000
    assert %{quantity: 4} = Inventory.get_item(character.id, items.food.id)
    # the use is counted for "You consumed ..." achievements (type 80)
    assert_receive {:progress, {:item_consumed, @food}}, 1_000

    # Spell4 39101 has a cooldown: the immediate second use is refused, nothing consumed
    # (refused by the caster, or by the item's own cast still finishing: both ServerSpellCastResult)
    case use_item(state, 102, 0) do
      [] -> assert_cast_refused(102, @cast_result_cooldown)
      [:server_spell_cast_result] -> :ok
    end

    refute_receive {:sent, :server_item_stack_count_update, _}, 300
    assert %{quantity: 4} = Inventory.get_item(character.id, items.food.id)
  end

  test "a quest clicky (no charges, no stack) casts and costs nothing; on cooldown it is refused",
       ctx do
    %{items: items, state: state, character: character} = ctx

    assert [] = use_item(state, 201, 1)
    assert_receive {:sent, :server_spell_start, _}, 1_000
    assert_receive {:sent, :server_spell_go, _}, 1_000

    assert [] = use_item(state, 202, 1)
    assert_cast_refused(202, @cast_result_cooldown)
    assert %{quantity: 1} = Inventory.get_item(character.id, items.clicky.id)
  end

  test "a double press during a cast spends one charge, not two", ctx do
    %{items: items, state: state, character: character} = ctx

    assert [] = use_item(state, 301, 2)
    assert_receive {:sent, :server_spell_start, _}, 1_000
    # still casting (2 s): the second press is refused, the first cast goes on
    assert [:server_spell_cast_result] = use_item(state, 302, 2)
    assert %{charges: nil} = Inventory.get_item(character.id, items.explosive.id)

    assert_receive {:sent, :server_spell_go, _}, 4_000
    assert_receive {:sent, :server_item_add, _}, 2_000
    assert %{charges: 2} = Inventory.get_item(character.id, items.explosive.id)
    refute_receive {:sent, :server_item_add, _}, 300
  end

  test "an interrupted cast leaves the charge", ctx do
    %{items: items, state: state, character: character, zone: zone, guid: guid} = ctx

    assert [] = use_item(state, 311, 2)
    assert_receive {:sent, :server_spell_start, <<cast_id::little-32, _::bitstring>>}, 1_000
    Instance.stop_cast(zone, guid, cast_id)

    refute_receive {:sent, :server_spell_go, _}, 2_600
    refute_receive {:sent, :server_item_add, _}, 100
    assert %{charges: nil} = Inventory.get_item(character.id, items.explosive.id)
  end

  test "the last charge deletes the item", ctx do
    %{state: state, character: character} = ctx

    {:ok, last} =
      %InventoryItem{}
      |> InventoryItem.changeset(%{
        character_id: character.id,
        item_id: @explosive,
        container_type: :bag,
        bag_index: 0,
        slot: 4,
        quantity: 1,
        max_stack: 1,
        charges: 1
      })
      |> Repo.insert()

    assert [] = use_item(state, 601, 4)
    assert_receive {:sent, :server_item_delete, _}, 4_000
    assert Inventory.get_item(character.id, last.id) == nil
  end

  test "a second item of a pet flair the character has is refused and stays in the bag", ctx do
    %{state: state, character: character} = ctx

    # Item 44849: Spell4 72272 "Mount Customization - Ground - Phageform - Side", PetFlair 10; no prerequisite asks for it.
    [first, second] =
      for slot <- [4, 5] do
        {:ok, item} =
          %InventoryItem{}
          |> InventoryItem.changeset(%{
            character_id: character.id,
            item_id: 44_849,
            container_type: :bag,
            bag_index: 0,
            slot: slot,
            quantity: 1,
            max_stack: 1
          })
          |> Repo.insert()

        item
      end

    assert [] = use_item(state, 611, 4)
    for _ <- 1..2, do: assert_receive({:sent, :server_unlock_pet_flair, _}, 4_000)
    assert Inventory.get_item(character.id, first.id) == nil

    assert [:server_generic_error, :server_chat, :server_spell_cast_result] = use_item(state, 612, 5)
    refute_receive {:sent, :server_unlock_pet_flair, _}, 1_000
    assert %{quantity: 1} = Inventory.get_item(character.id, second.id)
  end

  test "an item is refused only when all it gives is known: a title, and a hoverboard with its flairs", ctx do
    %{character: %{id: id}} = ctx
    alias BezgelorWorld.ItemUse.Known
    spell = &BezgelorData.Store.get_item_special(&1).spell4IdOnActivate

    # "Title: The Bojo" (CharacterTitle 368), had, taken away and had again.
    bojo = spell.(81_279)
    assert Known.refusal(id, bojo) == nil
    :ok = BezgelorDb.Titles.save(id, %{title_id: 368})
    assert Known.refusal(id, bojo) =~ "this title"
    :ok = BezgelorDb.Titles.save(id, %{title_id: 368, revoked: true})
    assert Known.refusal(id, bojo) == nil

    # The Blue Steel Hoverboard's package also gives flairs 190 to 192, which three other items give one by one.
    for flair <- 190..192, do: BezgelorDb.PetCustomisations.unlock_flair(id, flair)
    assert Known.refusal(id, spell.(86_715)) =~ "this customization"
    assert Known.refusal(id, spell.(86_714)) == nil
    assert Known.refusal(id, spell.(@food)) == nil
  end

  test "a recipe, a mount or a vanity pet the character has is refused, one it has not is taken",
       ctx do
    %{character: %{id: id}} = ctx
    alias BezgelorDb.{Collections, Tradeskills}
    alias BezgelorWorld.ItemUse.Known
    spell = &BezgelorData.Store.get_item_special(&1).spell4IdOnActivate

    gives = fn item ->
      for e <- BezgelorData.Store.get_spell4_effects(spell.(item)), do: e.dataBits00
    end

    # A recipe that is learned is refused; a variant found on the grid is not.
    [one] = gives.(13_025)
    assert Known.refusal(id, spell.(13_025)) == nil
    Tradeskills.ensure_discovery(id, one, 1, {0.0, 0.0})
    assert Known.refusal(id, spell.(13_025)) == nil
    Tradeskills.learn_schematic(id, one, 1)
    assert Known.refusal(id, spell.(13_025)) =~ "already know this recipe"

    for {item, unlock, word} <- [
          {34_025, &Collections.unlock_character_mount/3, "this mount"},
          {53_824, &Collections.unlock_character_pet/3, "this pet"}
        ] do
      [given] = gives.(item)
      assert Known.refusal(id, spell.(item)) == nil
      {:ok, _} = unlock.(id, given, "spell")
      assert Known.refusal(id, spell.(item)) =~ word
    end
  end

  # Item 13025 has one charge; item 28280 has none and no stack. Each is one GiveSchematic row.
  # The client's TradeskillSchematic2 has no row for what these teach: nothing could be learned.
  test "a recipe that can teach nothing is refused", %{character: %{id: id}} do
    alias BezgelorData.{Store, Tradeskills}
    alias BezgelorWorld.ItemUse.Known

    spells =
      for %{id: item} <- Store.list(:items),
          %{spell4IdOnActivate: spell} <- [Store.get_item_special(item)],
          do: spell

    {empty, full} =
      spells
      |> Enum.filter(&match?([%{effectType: 0x26} | _], Store.get_spell4_effects(&1)))
      |> Enum.split_with(fn spell ->
        spell
        |> Store.get_spell4_effects()
        |> Enum.all?(&(Tradeskills.schematic(&1.dataBits00) == nil))
      end)

    # Item rows, by what their spell teaches.
    assert {length(empty), length(full)} == {709, 285}

    for spell <- Enum.uniq(empty),
        do: assert(Known.refusal(id, spell) =~ "nothing to teach", "spell #{spell}")

    for spell <- Enum.uniq(full), do: assert(Known.refusal(id, spell) == nil, "spell #{spell}")
  end

  for {item_id, charges} <- [{13_025, "one charge"}, {28_280, "no charge"}] do
    test "a recipe with #{charges} is used up when it is learned; a second one stays in the bag, and the chat says why",
         ctx do
      %{state: state, character: character} = ctx
      item_id = unquote(item_id)

      [first, second] =
        for slot <- [4, 5] do
          {:ok, item} =
            %InventoryItem{}
            |> InventoryItem.changeset(%{
              character_id: character.id,
              item_id: item_id,
              container_type: :bag,
              bag_index: 0,
              slot: slot,
              quantity: 1,
              max_stack: 1
            })
            |> Repo.insert()

          item
        end

      assert [] = use_item(state, 621, 4)
      assert_receive {:sent, :server_schematic_add_learned, _}, 6_000
      assert Inventory.get_item(character.id, first.id) == nil

      assert [:server_generic_error, :server_chat, :server_spell_cast_result] =
               use_item(state, 622, 5)

      assert %{quantity: 1} = Inventory.get_item(character.id, second.id)
    end
  end

  test "the client is sent an unstored charge count as the item's MaxCharges, never 0" do
    assert BezgelorProtocol.Packets.World.NetworkItem.default_charges(@explosive) == 3

    assert %{charges: 3} =
             BezgelorProtocol.Packets.World.NetworkItem.from_db(%{
               id: 1,
               item_id: @explosive,
               container_type: :bag,
               slot: 0,
               quantity: 1,
               charges: nil,
               durability: 100
             })

    # MaxCharges 0xFFFFFFFF is no charges
    assert BezgelorProtocol.Packets.World.NetworkItem.default_charges(1) == 0
  end

  test "an item with MaxCharges 0xFFFFFFFF is not read as charged and costs nothing", ctx do
    {:ok, shirt} =
      %InventoryItem{}
      |> InventoryItem.changeset(%{
        character_id: ctx.character.id,
        item_id: 1,
        container_type: :bag,
        bag_index: 0,
        slot: 5,
        quantity: 1,
        max_stack: 1
      })
      |> Repo.insert()

    model = BezgelorWorld.Inventory.load(ctx.character.id)
    item = BezgelorWorld.Inventory.get_item_by_guid(model, shirt.id)
    assert {:ok, %{packets: []}} = BezgelorWorld.Inventory.use_item(model, item)
  end

  test "an item whose prerequisite is not met answers GenericError and the cast result, and casts and consumes nothing",
       ctx do
    %{items: items, state: state, character: character} = ctx

    assert [:server_generic_error, :server_spell_cast_result] = use_item(state, 401, 3)
    assert %{quantity: 1} = Inventory.get_item(character.id, items.levelled.id)
    refute_receive {:sent, :server_spell_start, _}, 200
  end

  # Blighthaven's tier point checks achievement 5697 == 0. A stale player unit
  # without that achievement must not allow a second redemption.
  test "a saved one-time unlock completion refuses the item even if absent from the player cache",
       ctx do
    %{state: state, character: character} = ctx

    assert {:ok,
            %{prerequisiteTypeId0: 7, prerequisiteComparisonId0: 1, objectId0: 5697, value0: 0}} =
             BezgelorData.Store.get_prerequisite(36153)

    :ok =
      Achievements.save_all(character.id, [
        %{achievement_id: 5697, data0: 1, data1: 0, date_completed: DateTime.utc_now()}
      ])

    assert BezgelorWorld.Spell.Prerequisite.met?(
             36153,
             BezgelorWorld.Spell.Unit.player_facts(character)
           )

    {:ok, unlock} =
      %InventoryItem{}
      |> InventoryItem.changeset(%{
        character_id: character.id,
        item_id: 49_972,
        container_type: :bag,
        bag_index: 0,
        slot: 6,
        quantity: 1,
        max_stack: 1
      })
      |> Repo.insert()

    assert [:server_generic_error, :server_spell_cast_result] = use_item(state, 402, 6)
    assert %{quantity: 1} = Inventory.get_item(character.id, unlock.id)
    refute_receive {:sent, :server_spell_start, _}, 200
  end

  # A quest item (Item2 5729) whose spell 5645 lands Activate (0x07) on the unit it is aimed at: the unit
  # counts as activated for the player, like any other activate spell's success.
  test "an item whose spell lands Activate on a quest unit gives the activation credit", ctx do
    %{state: state, zone: {world_id, _} = zone, guid: guid} = ctx

    {:ok, mine} = BezgelorWorld.CreatureManager.spawn_creature(1, {1.0, 0.0, 0.0}, world_id)

    :ok =
      Instance.update_creature(zone, mine, fn c ->
        entity = %{c.entity | creature_id: 24_251, health: 100}

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 0})
      end)

    # "Mind the Mines, Scrap the Scrab" accepted: ActivateEntity, the Disarm of creature 24251.
    BezgelorWorld.Quest.Store.impl().save_quest(ctx.character.id, %{
      id: 5593,
      state: 1,
      flags: 2,
      objectives: [0, 0],
      reset: nil
    })

    Instance.leave(zone, guid)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: ctx.character.name,
      level: 1,
      position: {0.0, 0.0, 0.0}
    }

    :ok =
      Instance.enter(zone, entity, Map.put(ctx.character, :appearance, nil), fake_connection())

    {:ok, _} =
      %InventoryItem{}
      |> InventoryItem.changeset(%{
        character_id: ctx.character.id,
        item_id: 5729,
        container_type: :bag,
        bag_index: 0,
        slot: 6,
        quantity: 1,
        max_stack: 1
      })
      |> Repo.insert()

    ItemUseHandler.handle(use_packet(801, 6, mine), state)
    assert_receive {:sent, :server_spell_go, _}, 4_000
    assert_receive {:sent, :server_quest_objective_update, data}, 2_000

    {:ok, 5593, reader} =
      BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)

    {:ok, 0, reader} = BezgelorProtocol.PacketReader.read_uint32(reader)
    assert {:ok, 1, _} = BezgelorProtocol.PacketReader.read_uint32(reader)
  end

  # The Personal Runecrafting Station (81275): the row that puts it aims at the primary target, and the client names no
  # target, or the one the player happens to have.
  for {name, target} <- [none: 0, "a unit out of reach": 4_000_000_001] do
    test "a personal station is put up whatever the player has targeted (#{name})", ctx do
      {:ok, _} =
        %InventoryItem{}
        |> InventoryItem.changeset(%{
          character_id: ctx.character.id,
          item_id: 81_275,
          container_type: :bag,
          bag_index: 0,
          slot: 6,
          quantity: 1,
          max_stack: 99
        })
        |> Repo.insert()

      assert {:ok, _} = ItemUseHandler.handle(use_packet(811, 6, unquote(target)), ctx.state)
      # (a cast of 3 s)
      assert_receive {:sent, :server_spell_go, _}, 6_000

      {world_id, instance_id} = ctx.zone
      pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
      owner = ctx.guid
      assert [%{owner: ^owner, creature_id: 71_681}] = Map.values(:sys.get_state(pid).summons)
    end
  end

  test "an empty slot is answered with a refused cast", ctx do
    assert [:server_spell_cast_result] = use_item(ctx.state, 501, 20)
  end

  test "a zone that is gone answers with a refused cast instead of crashing the connection",
       ctx do
    state = %{ctx.state | session_data: %{ctx.state.session_data | world_id: 999_999_999}}
    assert [:server_spell_cast_result] = use_item(state, 701, 1)
  end
end
