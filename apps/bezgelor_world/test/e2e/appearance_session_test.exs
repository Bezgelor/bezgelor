defmodule BezgelorWorld.E2E.AppearanceSessionTest do
  @moduledoc """
  The account layer, costumes, dyes and vanity pets over the wire with the
  headless client: every packet the server sends is checked by the real
  client's parser. Unlock a costume item and a dye, save a costume with the
  dye (credits charged), wear it and see the visual update, take an account
  item, learn and summon a vanity pet and dismiss it, equip flair and name a pet,
  learn a pet and a mount on another action set.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Costumes, GenericUnlocks, PetCustomisations, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient

  @moduletag timeout: 300_000

  @position {4150.8, -724.1, -5382.8}
  # Chest armour, ItemSlot 1, with three dye channels; GenericUnlockEntry 1 is DyeColorRamp 7.
  @chest 1
  @pet_spell 78_178
  @pet_base 54_035

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_appearance_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_appearance_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_appearance_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)

    email = "e2eapp#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Robot#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 10,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, account: account, email: email, session_key: session_key, character: character}
  end

  defp log_in(ctx) do
    ctx.port
    |> TestClient.connect()
    |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  defp enter_world(client, character) do
    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    client
  end

  defp chat(client, text) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(text)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_chat, payload)
  end

  defp bits(w, value, count), do: PacketWriter.write_bits(w, value, count)

  # ClientCostumeSave: index, type, mannequin decor id, 7 x (item, 3 ramps), mask, token.
  defp costume_save(index, parts) do
    w = PacketWriter.new() |> bits(index, 32) |> bits(0, 2) |> bits(0, 64)

    w =
      Enum.reduce(0..6, w, fn slot, w ->
        {item, [a, b, c]} = Map.get(parts, slot, {0, [0, 0, 0]})
        w |> bits(item, 18) |> bits(a, 32) |> bits(b, 32) |> bits(c, 32)
      end)

    w |> bits(0xFFFFFFFF, 32) |> bits(0, 1) |> PacketWriter.to_binary()
  end

  test "login packets: costumes, flair, rewards, account items", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, packets} = TestClient.collect(client, 500)
    ops = Enum.map(packets, &elem(&1, 0))

    for op <- [:server_costume_list, :server_costume_item_list, :server_pet_customisation_list, :server_premium_rewards, :server_account_items] do
      assert op in ops, "#{op} was not sent at world entry"
    end

    # Costumes and the costume item list come before ServerPlayerCreate; the rest after.
    assert Enum.find_index(ops, &(&1 == :server_costume_list)) < Enum.find_index(ops, &(&1 == :server_player_create)) or
             :server_player_create not in ops

    TestClient.close(client)
  end

  test "unlock a costume item and a dye, save a costume, wear it", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    client = chat(client, "!costume unlock #{@chest}")
    {client, unlock} = TestClient.expect(client, :server_costume_item_unlock)
    # Item2 id (18 bits), then UnlockSuccess (0) in 32 bits
    assert fields(unlock, [18, 32]) == [@chest, 0]
    assert BezgelorDb.Costumes.unlocked_items(ctx.account.id) == [@chest]

    client = chat(client, "!dye unlock 1")
    {client, _} = TestClient.expect(client, :server_generic_unlock_account)
    {client, result} = TestClient.expect(client, :server_generic_unlock_result)
    assert fields(result, [3]) == [1]
    assert GenericUnlocks.list(ctx.account.id) == [1]

    client = chat(client, "!currency character add credits 5000")
    {client, _} = TestClient.expect(client, :server_combat_reward)

    # Save costume 0: the chest piece dyed with ramp 7 in channel 0.
    client = TestClient.send_packet(client, :client_costume_save, costume_save(0, %{0 => {@chest, [7, 0, 0]}}))
    {client, _paid} = TestClient.expect(client, :server_combat_reward)
    {client, costume} = TestClient.expect(client, :server_costume)
    {client, saved} = TestClient.expect(client, :server_costume_save_result)
    # index 0, type 0, result Saved (0)
    assert fields(saved, [32, 2, 4]) == [0, 0, 0]
    assert byte_size(costume) == 65

    stored = Costumes.get(ctx.character.id, 0)
    assert stored.items[0].item2_id == @chest
    assert BezgelorProtocol.Appearance.unpack_dye_data(stored.items[0].dye_data) == [6, 0, 0]
    # level 10, chest, ramp multiplier 0.35: ceil(384 * 0.35) = 135 copper
    assert BezgelorDb.Inventory.get_currency(ctx.character.id, :gold) == 5000 - 135

    # Wear it: everyone (the player included) gets its visuals.
    client = TestClient.send_packet(TestClient.clear(client), :client_costume_set, <<0::little-32>>)
    {client, _} = TestClient.expect(client, :server_entity_visual_update)
    assert Costumes.active_index(ctx.character.id) == 0

    visuals =
      BezgelorProtocol.Packets.World.ServerEntityCreate.player_visuals(
        %{id: ctx.character.id, class: 1, appearance: nil},
        default_gear: false
      )

    display = BezgelorData.Store.get_item_display_id(@chest)
    assert {1, ^display, 0, dye} = List.keyfind(visuals, 1, 0)
    assert dye != 0

    # A second wear inside the 15 s cooldown is ignored (the client has switched
    # already; the server keeps its costume).
    client = TestClient.send_packet(client, :client_costume_set, <<0xFFFFFFFF::little-32>>)
    {client, _} = TestClient.collect(client, 300)
    assert Costumes.active_index(ctx.character.id) == 0
    TestClient.close(client)
  end

  test "account currency and account items", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    client = chat(client, "!account currency add servicetoken 25")
    {client, grant} = TestClient.expect(client, :server_account_currency_grant)
    # type 9 (5 bits), then the new balance (64 bits)
    assert fields(grant, [5, 64]) == [9, 25]
    assert BezgelorDb.AccountCurrencies.balances(ctx.account.id) == %{9 => 25}

    # An account item that gives 1 Omnibits.
    client = chat(client, "!account item add 85")
    {client, _} = TestClient.expect(client, :server_account_item_add)
    [row] = BezgelorDb.AccountItems.list(ctx.account.id)

    take = PacketWriter.new() |> PacketWriter.write_bits(row.id, 64) |> PacketWriter.to_binary()
    client = TestClient.send_packet(TestClient.clear(client), :client_account_item_take, take)
    {client, removed} = TestClient.expect(client, :server_account_item_remove)
    assert fields(removed, [64]) == [row.id]
    {client, _} = TestClient.expect(client, :server_account_currency_grant)
    {client, result} = TestClient.expect(client, :server_account_operation_result)
    assert fields(result, [32, 32]) == [3, 0]
    assert BezgelorDb.AccountCurrencies.balances(ctx.account.id) == %{6 => 1, 9 => 25}
    TestClient.close(client)
  end

  # GitHub #2978: the client's own double click on a Multi-Claim item (the first login milestone).
  test "a Multi-Claim account item over the wire: a double click gives one, the item stays", ctx do
    milestone = BezgelorData.Store.list(:daily_login_rewards) |> Enum.filter(&(&1.dailyLoginRewardTierEnum == 1)) |> Enum.min_by(& &1.loginDay)
    {:ok, %{item2Id: item_id}} = BezgelorData.Store.get_account_item(milestone.rewardObjectValue)
    {:ok, row} = BezgelorDb.AccountItems.add(ctx.account.id, milestone.rewardObjectValue)

    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, entry} = TestClient.collect(client, 500)
    assert List.keymember?(entry, :server_account_items, 0)

    take = PacketWriter.new() |> PacketWriter.write_bits(row.id, 64) |> PacketWriter.to_binary()

    client =
      client
      |> TestClient.clear()
      |> TestClient.send_packet(:client_account_item_take, take)
      |> TestClient.send_packet(:client_account_item_take, take)

    {client, packets} = TestClient.collect(client, 1_000)
    results = for {:server_account_operation_result, payload} <- packets, do: fields(payload, [32, 32])
    # TakeItem: Ok, then Prereq (the item is held)
    assert results == [[3, 0], [3, 20]]
    refute List.keymember?(packets, :server_account_item_remove, 0)
    assert Enum.count(packets, &(elem(&1, 0) == :server_item_add)) == 1
    assert BezgelorWorld.Inventory.item_count(BezgelorWorld.Inventory.load(ctx.character.id), item_id) == 1
    assert Enum.map(BezgelorDb.AccountItems.list(ctx.account.id), & &1.id) == [row.id]
    TestClient.close(client)
  end

  test "learn a vanity pet, summon it, dismiss it; flair and naming", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    client = chat(client, "!pet vanity #{@pet_spell}")
    {client, _} = TestClient.expect(client, :server_item_add)
    {client, _} = TestClient.expect(client, :server_spell_update)
    {client, unlock} = TestClient.expect(client, :server_unlock_vanity_pet)
    assert fields(unlock, [18]) == [@pet_spell]

    # The VanityPets window: summon (a 2 s cast, then the pet).
    summon = PacketWriter.new() |> PacketWriter.write_bits(@pet_base, 18) |> PacketWriter.to_binary()
    client = TestClient.send_packet(TestClient.clear(client), :client_summon_vanity_pet, summon)
    {client, _} = TestClient.expect(client, :server_spell_start)
    {client, _} = TestClient.expect(client, :server_path_scientist_unit_scan_parameters, 15_000)

    state = GenServer.call(BezgelorWorld.Zone.Instance.via_tuple(426, 1), :get_state)
    player = BezgelorCore.EntityId.player(ctx.character.id)
    assert %{creature_id: 69_027, guid: pet} = state.player_info[player].vanity_pet

    # The owner walks 12 m away: the walk of the pet reaches the client (GitHub #1512).
    Process.sleep(1_100)
    {x, y, z} = state.entities[player].position
    client = TestClient.clear(client)
    BezgelorWorld.Zone.Instance.player_moved({426, 1}, player, {x + 12.0, y, z}, nil)
    {client, _} = expect_command(client, pet)

    # The same request again dismisses it.
    client = TestClient.send_packet(TestClient.clear(client), :client_summon_vanity_pet, summon)
    {client, _} = expect_destroy(client, pet)

    # Flair: unlock one and put it on a scanbot, then name the scanbot.
    client = chat(client, "!pet flair 5")
    {client, _} = TestClient.expect(client, :server_unlock_pet_flair)

    equip =
      PacketWriter.new()
      |> bits(0, 2)
      |> bits(7, 32)
      |> bits(1, 16)
      |> bits(5, 14)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(TestClient.clear(client), :client_pet_customisation, equip)
    {client, _} = TestClient.expect(client, :server_pet_customisation)
    assert %{flairs: [0, 5, 0, 0]} = PetCustomisations.customisation(ctx.character.id, 0, 7)

    rename =
      PacketWriter.new()
      |> bits(0, 2)
      |> bits(7, 32)
      |> PacketWriter.write_wide_string("Beep Boop")
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(TestClient.clear(client), :client_path_scientist_set_scanner_name, rename)
    {client, _} = TestClient.expect(client, :server_pet_customisation)
    assert %{name: "Beep Boop"} = PetCustomisations.customisation(ctx.character.id, 0, 7)

    # A flair that isn't unlocked is refused with the client's own failure message.
    bad =
      PacketWriter.new() |> bits(0, 2) |> bits(7, 32) |> bits(0, 16) |> bits(6, 14) |> PacketWriter.to_binary()

    client = TestClient.send_packet(TestClient.clear(client), :client_pet_customisation, bad)
    {client, _} = TestClient.expect(client, :server_pet_customisation_failed)
    TestClient.close(client)
  end

  # The Spacefaring Dagun: the item in the bags, its summon spell and Spell4Base. The Equivar's summon spell.
  @dagun_item 53_695
  @dagun_spell 78_421
  @dagun_base 54_233
  @equivar 2823

  test "a pet and a mount learned on the second action set are in the book of all four, and after a relog", ctx do
    equivar_base = BezgelorProtocol.AbilityPackets.spell4_base(@equivar)
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)
    client = TestClient.send_packet(client, :client_set_spec, PacketWriter.new() |> bits(1, 3) |> PacketWriter.to_binary())
    {client, changed} = TestClient.expect(client, :server_spec_changed)
    assert fields(changed, [3, 32]) == [1, 0]

    # The pet as a player learns it: from the item in the bags.
    client = chat(client, "!item add #{@dagun_item}")
    {client, _} = TestClient.expect(client, :server_item_add)
    %{slot: slot} = Enum.find(BezgelorDb.Inventory.get_items(ctx.character.id, :bag), &(&1.item_id == @dagun_item))
    client = use_item(TestClient.clear(client), slot)
    {client, book} = TestClient.expect(client, :server_ability_book, 10_000)
    assert book_entries(book) == for(set <- 0..3, do: [@dagun_base, 1, set])
    {client, unlock} = TestClient.expect(client, :server_unlock_vanity_pet)
    assert fields(unlock, [18]) == [@dagun_spell]

    client = chat(TestClient.clear(client), "!mount unlock #{@equivar}")
    {client, book} = TestClient.expect(client, :server_ability_book)
    assert book_entries(book) == for(set <- 0..3, do: [equivar_base, 1, set])
    {client, _} = TestClient.expect(client, :server_unlock_mount)

    # Summoning it on this set works, as it did when the book had set 0 only.
    summon = PacketWriter.new() |> bits(@dagun_base, 18) |> PacketWriter.to_binary()
    client = TestClient.send_packet(TestClient.clear(client), :client_summon_vanity_pet, summon)
    {client, _} = TestClient.expect(client, :server_spell_start)
    TestClient.close(client)
    Process.sleep(500)

    # Logged in again, still on the second set.
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, packets} = TestClient.collect(client, 1_000)
    {:server_ability_book, book} = List.keyfind(packets, :server_ability_book, 0)
    entries = book_entries(book)

    for base <- [@dagun_base, equivar_base] do
      assert Enum.filter(entries, &(hd(&1) == base)) == for(set <- 0..3, do: [base, 1, set])
    end

    TestClient.close(client)
  end

  # ServerAbilityBook: a count, then Spell4Base (18 bits), tier (4) and action set (3) of each entry.
  defp book_entries(data) do
    [count] = fields(data, [32])
    [_ | values] = fields(data, [32 | List.duplicate([18, 4, 3], count) |> List.flatten()])
    Enum.chunk_every(values, 3)
  end

  # ClientItemUse: casting id, the item's location (Inventory 1, its slot), no target.
  defp use_item(client, slot) do
    widths = [{1, 32}, {1, 9}, {slot, 32}, {0, 32}, {0, 9}, {0, 32}, {0, 96}]
    payload = Enum.reduce(widths, PacketWriter.new(), fn {value, width}, w -> bits(w, value, width) end)
    TestClient.send_packet(client, :client_item_use, PacketWriter.to_binary(payload))
  end

  # The bit-packed fields of a payload, least significant bit first.
  defp fields(payload, widths) do
    {values, _} =
      Enum.map_reduce(widths, BezgelorProtocol.PacketReader.new(payload), fn width, reader ->
        {:ok, value, reader} = BezgelorProtocol.PacketReader.read_bits(reader, width)
        {value, reader}
      end)

    values
  end

  defp expect_command(client, guid, left \\ 200)
  defp expect_command(_client, guid, 0), do: flunk("no movement of unit #{guid} reached the client")

  defp expect_command(client, guid, left) do
    {client, command} = TestClient.expect(client, :server_entity_command, 5_000)

    case command do
      <<^guid::little-32, _::bits>> -> {client, command}
      _other -> expect_command(client, guid, left - 1)
    end
  end

  defp expect_destroy(client, guid) do
    {client, destroy} = TestClient.expect(client, :server_entity_destroy, 15_000)

    case destroy do
      <<^guid::little-32, _::bits>> -> {client, destroy}
      _other -> expect_destroy(client, guid)
    end
  end
end
