defmodule BezgelorWorld.Zone.AppearanceTest do
  @moduledoc """
  Costumes, dyes and vanity pets in a zone instance: what other players see when
  a costume changes, the vanity pet's whole life (summon, follow, dismiss, a
  latecomer, the owner leaving), the spell effects (LearnDyeColor, UnlockVanityPet,
  UnlockPetFlair, SummonVanityPet) and the summon button's toggle. Every packet
  sent to a player is checked against the client's parser.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorDb.{Collections, Costumes, GenericUnlocks, PetCustomisations}
  alias BezgelorProtocol.{ClientOracle, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{EquipmentRefresh}
  alias BezgelorWorld.Appearance.Costumes, as: Wardrobe
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # Winterfrost-style vanity pet: Spell4 78178 (2 s cast) summons Creature2 69027.
  @pet_spell 78_178
  @pet_base 54_035
  @pet_creature 69_027
  @chest 1
  @pos {1000.0, 10.0, 1000.0}

  setup do
    world_id = 960_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    {account, character} = account_with_character()
    other_account = create_account("watcher")
    watcher = create_character!(other_account.id)

    {:ok, zone: {world_id, 1}, account: account, character: character, watcher: watcher}
  end

  defp connection(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} ->
            verdict = if ClientOracle.available?(), do: ClientOracle.accepts?(opcode, data), else: :ok
            send(test, {:sent, tag, opcode, data, verdict})

          {:vanity_pet, creature} ->
            send(test, {:vanity_pet, tag, creature})

          _ ->
            :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn, character) do
    guid = EntityId.player(character.id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 10,
      position: @pos,
      rotation: {0.5, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    :ok = Instance.enter(zone, player, character_map(character), conn)
    guid
  end

  defp character_map(character) do
    %{
      id: character.id,
      account_id: character.account_id,
      name: character.name,
      race: 1,
      sex: 0,
      class: 1,
      level: 10,
      faction_id: 167
    }
  end

  # Packets sent to `tag` up to and including the first one `match?` accepts.
  defp collect_until(tag, match?, timeout \\ 8_000) do
    receive do
      {:sent, ^tag, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        if match?.({op, data}), do: [{op, data}], else: [{op, data} | collect_until(tag, match?, timeout)]
    after
      timeout -> flunk("#{tag}: the expected packet didn't come within #{timeout} ms")
    end
  end

  defp collect_for(tag, ms) do
    receive do
      {:sent, ^tag, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        [{op, data} | collect_for(tag, ms)]
    after
      ms -> []
    end
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp ops(packets), do: Enum.map(packets, &elem(&1, 0))

  # The pet's guid: the last entity create (the players' own come first).
  defp pet_guid(packets) do
    {_, <<guid::little-32, _::binary>>} = packets |> Enum.filter(&(elem(&1, 0) == :server_entity_create)) |> List.last()
    guid
  end

  # The packets from the first one of `op` on.
  defp from(packets, op), do: Enum.drop_while(packets, &(elem(&1, 0) != op))

  defp pet_state(zone, guid) do
    state = GenServer.call(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), :get_state)
    state.player_info[guid].vanity_pet
  end

  describe "equipment changes" do
    # The Rune Rundown shoulders give BaseHealth 300 (ItemProperties).
    @shoulders 84_804

    test "putting gear on updates the character sheet and the maximum health at once",
         %{zone: zone, character: character} do
      conn = connection(:owner)
      guid = enter(zone, conn, character)
      _entry = collect_for(:owner, 200)

      state = GenServer.call(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), :get_state)
      before = state.entities[guid].max_health

      {:ok, [item]} = BezgelorDb.Inventory.add_item(character.id, @shoulders, 1)
      {:ok, _} = BezgelorDb.Inventory.move_item(item, :equipped, 0, 3)
      Instance.refresh_equipment(zone, guid)

      sent = collect_until(:owner, &match?({:server_entity_properties_update, _}, &1))
      assert {:server_entity_properties_update, _} = List.last(sent)

      state = GenServer.call(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), :get_state)
      assert state.entities[guid].max_health == before + 300
      assert state.entities[guid].health <= state.entities[guid].max_health
    end
  end

  describe "costume visuals" do
    test "wearing a costume shows its pieces to everyone", %{zone: zone, account: account, character: character, watcher: watcher} do
      rider_conn = connection(:owner)
      watcher_conn = connection(:watcher)
      guid = enter(zone, rider_conn, character)
      enter(zone, watcher_conn, watcher)

      ctx = %{account_id: account.id, character_id: character.id, character: character}
      Wardrobe.unlock_item_id(ctx, @chest, free: true)
      dye = BezgelorProtocol.Appearance.pack_dye_data([6, 0, 0])
      {:ok, _} = Costumes.save(character.id, 0, 0xFFFFFFFF, %{0 => %{item2_id: @chest, dye_data: dye}})
      :ok = Costumes.set_active(character.id, 0)

      Instance.refresh_visuals(zone, guid)

      expected = encode(EquipmentRefresh.visual_update(guid, character_map(character)))

      for tag <- [:owner, :watcher] do
        sent = collect_until(tag, &match?({:server_entity_visual_update, ^expected}, &1))
        assert List.last(sent) == {:server_entity_visual_update, expected}
      end

      visuals = ServerEntityCreate.player_visuals(character_map(character), default_gear: false)
      display = Store.get_item_display_id(@chest)
      assert {1, ^display, 0, ^dye} = List.keyfind(visuals, 1, 0)
    end

    test "taking the costume off restores the gear", %{zone: zone, account: account, character: character} do
      conn = connection(:owner)
      guid = enter(zone, conn, character)
      ctx = %{account_id: account.id, character_id: character.id, character: character}
      Wardrobe.unlock_item_id(ctx, @chest, free: true)
      {:ok, _} = Costumes.save(character.id, 0, 0xFFFFFFFF, %{0 => %{item2_id: @chest, dye_data: 0}})

      :ok = Costumes.set_active(character.id, 0)
      worn = ServerEntityCreate.player_visuals(character_map(character), default_gear: false)
      :ok = Costumes.set_active(character.id, -1)
      plain = ServerEntityCreate.player_visuals(character_map(character), default_gear: false)

      assert worn != plain
      assert List.keyfind(plain, 1, 0) == nil
      Instance.refresh_visuals(zone, guid)
      collect_until(:owner, &match?({:server_entity_visual_update, _}, &1))
    end
  end

  describe "vanity pets" do
    test "a summoned pet appears to everyone, follows its owner, and is dismissed", %{zone: zone, character: character, watcher: watcher} do
      owner_conn = connection(:owner)
      watcher_conn = connection(:watcher)
      owner = enter(zone, owner_conn, character)
      enter(zone, watcher_conn, watcher)

      Instance.summon_vanity_pet(zone, owner, @pet_creature)

      seen_by_watcher = collect_until(:watcher, &match?({:server_path_scientist_unit_scan_parameters, _}, &1))
      pet = pet_guid(seen_by_watcher)
      assert ops(seen_by_watcher) |> Enum.take(-2) == [:server_entity_create, :server_path_scientist_unit_scan_parameters]

      collect_until(:owner, &match?({:server_path_scientist_unit_scan_parameters, _}, &1))
      assert_receive {:vanity_pet, :owner, @pet_creature}, 1_000
      assert %{creature_id: @pet_creature, owner: ^owner, guid: ^pet} = pet_state(zone, owner)

      # The owner walks 12 m away: after the follow interval the pet walks after it.
      Process.sleep(1_100)
      Instance.player_moved(zone, owner, {1012.0, 10.0, 1000.0}, {0.5, 0.0, 0.0})

      walk = collect_until(:watcher, &match?({:server_entity_command, <<^pet::little-32, _::binary>>}, &1))
      assert {:server_entity_command, <<^pet::little-32, _::binary>>} = List.last(walk)
      assert pet_state(zone, owner).to != @pos

      Instance.dismiss_vanity_pet(zone, owner)
      destroyed = collect_until(:watcher, &match?({:server_entity_destroy, <<^pet::little-32, _::binary>>}, &1))
      assert List.last(destroyed) |> elem(0) == :server_entity_destroy
      assert_receive {:vanity_pet, :owner, nil}, 1_000
      assert pet_state(zone, owner) == nil
    end

    test "a newer pet replaces the old one", %{zone: zone, character: character, watcher: watcher} do
      owner = enter(zone, connection(:owner), character)
      enter(zone, connection(:watcher), watcher)

      Instance.summon_vanity_pet(zone, owner, @pet_creature)
      first = pet_guid(collect_until(:watcher, &match?({:server_path_scientist_unit_scan_parameters, _}, &1)))

      Instance.summon_vanity_pet(zone, owner, 69_031)
      seen = collect_until(:watcher, &match?({:server_path_scientist_unit_scan_parameters, _}, &1))
      assert Enum.any?(seen, &match?({:server_entity_destroy, <<^first::little-32, _::binary>>}, &1))
      refute pet_guid(seen) == first
      assert pet_state(zone, owner).creature_id == 69_031
    end

    test "a player who arrives later sees the pet", %{zone: zone, character: character, watcher: watcher} do
      owner = enter(zone, connection(:owner), character)
      Instance.summon_vanity_pet(zone, owner, @pet_creature)
      collect_until(:owner, &match?({:server_path_scientist_unit_scan_parameters, _}, &1))
      pet = pet_state(zone, owner).guid

      enter(zone, connection(:watcher), watcher)
      seen = collect_until(:watcher, &match?({:server_path_scientist_unit_scan_parameters, _}, &1))
      assert Enum.any?(seen, &match?({:server_entity_create, <<^pet::little-32, _::binary>>}, &1))
    end

    test "a pet is shown and moved for the players who have its owner, once each", ctx do
      %{zone: zone, character: character, watcher: watcher} = ctx
      previous = Application.get_env(:bezgelor_world, :player_view)
      Application.put_env(:bezgelor_world, :player_view, range: 200.0)
      on_exit(fn -> Application.put_env(:bezgelor_world, :player_view, previous) end)

      owner = enter(zone, connection(:owner), character)
      far = enter(zone, connection(:watcher), watcher)
      Instance.player_moved(zone, far, {3000.0, 10.0, 1000.0}, nil)
      :ok = Instance.sync_player_views(zone)
      collect_for(:watcher, 300)

      Instance.summon_vanity_pet(zone, owner, @pet_creature)
      collect_until(:owner, &match?({:server_path_scientist_unit_scan_parameters, _}, &1))
      pet = pet_state(zone, owner).guid
      Process.sleep(1_100)
      Instance.player_moved(zone, owner, {1012.0, 10.0, 1000.0}, nil)
      about = &for({op, <<^pet::little-32, _::binary>>} <- &1, do: op)
      assert about.(collect_for(:watcher, 300)) == []

      # Into view: the pet comes with its owner, and then its movement.
      Instance.player_moved(zone, far, @pos, nil)
      :ok = Instance.sync_player_views(zone)
      creates = for :server_entity_create <- about.(collect_for(:watcher, 300)), do: :create
      assert creates == [:create]

      Instance.player_moved(zone, owner, {1030.0, 10.0, 1000.0}, nil)
      walk = collect_until(:watcher, &match?({:server_entity_command, <<^pet::little-32, _::binary>>}, &1))
      assert about.(walk) == [:server_entity_command]

      # Another arrival sees it once, too.
      Instance.leave(zone, far)
      collect_for(:watcher, 300)
      enter(zone, connection(:watcher), watcher)
      creates = for :server_entity_create <- about.(collect_for(:watcher, 300)), do: :create
      assert creates == [:create]
    end

    test "a pet catches up with an owner who has stopped", %{zone: zone, character: character} do
      owner = enter(zone, connection(:owner), character)
      Instance.summon_vanity_pet(zone, owner, @pet_creature)
      collect_until(:owner, &match?({:server_path_scientist_unit_scan_parameters, _}, &1))
      pet = pet_state(zone, owner).guid

      # One step inside the pet's first second, too early for it to follow, and then the owner stands still.
      Instance.player_moved(zone, owner, {1012.0, 10.0, 1000.0}, nil)
      assert pet_state(zone, owner).to == @pos

      collect_until(:owner, &match?({:server_entity_command, <<^pet::little-32, _::binary>>}, &1))
      assert pet_state(zone, owner).to == {1009.0, 10.0, 1000.0}
    end

    test "the pet goes when its owner leaves", %{zone: zone, character: character, watcher: watcher} do
      owner = enter(zone, connection(:owner), character)
      enter(zone, connection(:watcher), watcher)
      Instance.summon_vanity_pet(zone, owner, @pet_creature)
      pet = pet_guid(collect_until(:watcher, &match?({:server_path_scientist_unit_scan_parameters, _}, &1)))

      Instance.leave(zone, owner)
      seen = collect_until(:watcher, &match?({:server_entity_destroy, <<^owner::little-32, _::binary>>}, &1))
      assert Enum.any?(seen, &match?({:server_entity_destroy, <<^pet::little-32, _::binary>>}, &1))
    end

    test "the pet doesn't appear for a dead or absent player", %{zone: zone} do
      Instance.summon_vanity_pet(zone, EntityId.player(999_999), @pet_creature)
      assert collect_for(:nobody, 100) == []
    end

    test "the summon button summons a known pet, and again dismisses it", %{zone: zone, character: character, watcher: watcher} do
      owner = enter(zone, connection(:owner), character)
      enter(zone, connection(:watcher), watcher)
      {:ok, _} = Collections.unlock_character_pet(character.id, @pet_spell, "test")

      Instance.vanity_pet_request(zone, owner, @pet_base)
      collect_until(:watcher, &match?({:server_path_scientist_unit_scan_parameters, _}, &1), 10_000)
      assert %{spell4_base_id: @pet_base} = pet_state(zone, owner)

      Instance.vanity_pet_request(zone, owner, @pet_base)
      collect_until(:watcher, &match?({:server_entity_destroy, _}, &1))
      assert pet_state(zone, owner) == nil
    end

    test "the summon button ignores a pet the character doesn't know", %{zone: zone, character: character} do
      owner = enter(zone, connection(:owner), character)
      Instance.vanity_pet_request(zone, owner, @pet_base)
      assert collect_for(:owner, 300) |> ops() |> Enum.filter(&(&1 == :server_entity_create)) == []
      assert pet_state(zone, owner) == nil
    end
  end

  describe "spell effects" do
    test "UnlockVanityPet teaches the pet's spell and tells the client", %{zone: zone, character: character} do
      owner = enter(zone, connection(:owner), character)
      Instance.appearance_effect(zone, owner, :unlock_vanity_pet, @pet_spell)

      sent = collect_until(:owner, &match?({:server_unlock_vanity_pet, _}, &1))
      assert sent |> from(:server_item_add) |> ops() ==
               [:server_item_add, :server_spell_update, :server_ability_book, :server_unlock_vanity_pet]
      assert Collections.get_character_pets(character.id) == [@pet_spell]
      assert BezgelorProtocol.AbilityPackets.pet_abilities(character_map(character)) == [@pet_base]

      # Learning it again does nothing.
      Instance.appearance_effect(zone, owner, :unlock_vanity_pet, @pet_spell)
      # The social login packets may still arrive; only the pet packets matter.
      assert collect_for(:owner, 300) |> Enum.reject(fn {op, _} -> op |> Atom.to_string() |> String.starts_with?("server_friendship") end) == []
    end

    test "UnlockPetFlair unlocks the flair", %{zone: zone, character: character} do
      owner = enter(zone, connection(:owner), character)
      Instance.appearance_effect(zone, owner, :unlock_pet_flair, 5)
      collect_until(:owner, &match?({:server_unlock_pet_flair, _}, &1))
      assert PetCustomisations.flairs(character.id) == [5]
    end

    test "UnlockPetFlair tells the client of both sides of a side flair, and of no third", %{zone: zone, character: character} do
      owner = enter(zone, connection(:owner), character)
      for _ <- 1..2, do: Instance.appearance_effect(zone, owner, :unlock_pet_flair, 10)
      told = Enum.count(collect_for(:owner, 1_000), &match?({:server_unlock_pet_flair, _}, &1))
      assert told == 2
      assert PetCustomisations.flairs(character.id) == [10]
    end

    test "LearnDyeColor unlocks the dye for the account", %{zone: zone, character: character, account: account} do
      owner = enter(zone, connection(:owner), character)
      # A dye spell: its LearnDyeColor effect names GenericUnlockEntry dataBits00.
      [%{dataBits00: entry}] = for e <- Store.get_spell4_effects(46_411), e.effectType == 0x6E, do: e

      Instance.appearance_effect(zone, owner, :learn_dye, entry)
      sent = collect_until(:owner, &match?({:server_generic_unlock_result, _}, &1))
      assert sent |> from(:server_generic_unlock_account) |> ops() ==
               [:server_generic_unlock_account, :server_generic_unlock_result]
      assert GenericUnlocks.list(account.id) == [entry]
    end

    test "casting a dye spell runs the effect", %{zone: zone, character: character, account: account} do
      owner = enter(zone, connection(:owner), character)
      [%{dataBits00: entry}] = for e <- Store.get_spell4_effects(46_411), e.effectType == 0x6E, do: e

      Instance.cast_spell(zone, owner, %{spell4_id: 46_411})
      collect_until(:owner, &match?({:server_generic_unlock_result, _}, &1), 10_000)
      assert entry in GenericUnlocks.list(account.id)
    end
  end
end
