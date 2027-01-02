defmodule BezgelorWorld.Housing.ResidenceFlowTest do
  @moduledoc """
  Housing through the real handlers and the residence's zone instance: a
  character of level 14 owns a residence (ServerHousingBasics), goes home
  (an instance keyed by the residence, its residence/plots/bar on map entry),
  decorates (crate, place, move, refused moves, buying with credits),
  remodels, and visitors: a player in the residence sees the changes, privacy
  keeps a stranger out and sends a no-longer-welcome visitor out; relogging
  inside puts the owner back; recall to house. The test process is the
  owner's connection.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Authorization, Characters, Friendships, Realms}
  alias BezgelorDb.Authorization.Sync
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.Housing, as: P
  alias BezgelorWorld.{Housing, Instances, WorldManager}
  alias BezgelorWorld.Housing.{Commands, Neighbours}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @open 625
  @house 1229

  setup do
    {:ok, account} =
      Accounts.create_account(
        "house#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "HouseRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    # (visitors of another account: the owner's other characters are roommates)
    {:ok, other} =
      Accounts.create_account(
        "guest#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    make = fn prefix, account ->
      {:ok, c} =
        Characters.create_character(account.id, %{
          realm_id: realm.id,
          name: "#{prefix}#{System.unique_integer([:positive])}",
          sex: 0,
          race: 1,
          class: 1,
          faction_id: 166,
          level: 14,
          world_id: @open,
          world_zone_id: 0,
          location_x: 10.0,
          location_y: 20.0,
          location_z: 30.0
        })

      c
    end

    owner = make.("Owner", account)
    alt = make.("Alt", account)
    visitor = make.("Visitor", other)
    stranger = make.("Stranger", other)

    on_exit(fn ->
      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, owner: owner, alt: alt, visitor: visitor, stranger: stranger, state: state}
  end

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _] = packets, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    {packets, enter_world(state)}
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, packets, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(packets)
    _ = Manager.call(:list)
    state
  end

  defp world_of(packets) do
    {:server_world_enter, <<low, high, _::binary>>} =
      List.keyfind(packets, :server_world_enter, 0)

    Bitwise.band(low + high * 256, 0x7FFF)
  end

  # A connection for a second player in the zone: forwards what it is sent.
  defp forwarder(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, _data}} -> send(test, {tag, opcode})
          {:run, _from, _ref, _fun} -> send(test, {tag, :run})
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp join(key, character, conn) do
    character = Characters.get_character(character.id)

    entity = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: character.level,
      position: {1573.0, -707.0, 1322.0},
      rotation: {0.0, 0.0, 0.0}
    }

    :ok = Instance.enter(key, entity, character, conn)
  end

  defp summary(key),
    do: GenServer.call(Instance.via_tuple(key |> elem(0), key |> elem(1)), {:housing, :summary})

  defp decor_entry(rid, id, attrs) do
    Map.merge(
      %{
        residence: {1, rid},
        id: id,
        decor_type: 4,
        mannequin: 0,
        flags: 0,
        hook_index: 0,
        plot_index: 0x7FFF_FFFF,
        scale: 1.0,
        position: {50.0, -700.0, -100.0},
        rotation: {0.0, 0.0, 0.0, 1.0},
        decor_info_id: 4,
        active_prop_unit_id: 0,
        parent_id: 0,
        colour_shift: 0,
        use_service_token: false
      },
      Map.new(attrs)
    )
  end

  defp drain_packets(acc \\ []) do
    receive do
      {:"$gen_cast", {:send_packet, _, _}} = message -> drain_packets([message | acc])
    after
      50 -> Enum.reverse(acc)
    end
  end

  defp flush_packets do
    receive do
      {:"$gen_cast", {:send_packet, _, _}} -> flush_packets()
    after
      50 -> :ok
    end
  end

  test "level 14 owns a residence; home is its instance; decorate, buy, remodel; a visitor sees it; privacy",
       %{owner: owner, visitor: visitor, stranger: stranger, state: state} do
    Bezgelor.Events.TestHelpers.subscribe([
      :housing_claimed,
      :housing_entered,
      :housing_decor_acquired,
      :housing_decor_placed,
      :housing_decor_moved,
      :housing_decor_removed,
      :housing_remodelled,
      :housing_renamed,
      :housing_privacy_changed,
      :housing_refused
    ])

    {packets, state} = log_in(state, owner)

    # ServerHousingBasics carries the residence created at level 14 (IsResidenceOwner).
    assert {:server_housing_basics, <<rid::little-64, 0::little-64, 0::little-32>>} =
             List.keyfind(packets, :server_housing_basics, 0)

    assert %{id: ^rid, name: name} = Housing.residence_of(owner.id)
    assert name == "#{owner.name}'s House"
    assert List.keyfind(packets, :server_housing_neighbours, 0)
    owner_id = owner.id

    assert_receive {:event, :housing_claimed,
                    %{character_id: ^owner_id, residence_id: ^rid, reason: :level}}

    # Home: the residence world, keyed to the residence; its state comes with the map entry.
    {packets, state} = Commands.run(["home"], state)
    assert world_of(packets) == @house
    assert List.keyfind(packets, :server_housing_residences, 0)
    assert List.keyfind(packets, :server_housing_plots, 0)
    # The Construction Yard plug entity comes right ahead of them (#1828): the player's own, then the plug's.
    assert ahead = Enum.find_index(packets, &(elem(&1, 0) == :server_housing_residences))
    assert {:server_entity_create, _} = Enum.at(packets, ahead - 1)
    assert List.keyfind(packets, :server_show_action_bar, 0)
    # No decor yet: no decor message (never an empty one).
    refute List.keyfind(packets, :server_housing_residence_decor, 0)
    assert %{world_id: @open, position: {10.0, 20.0, 30.0}} = state.session_data.instance_return

    state = enter_world(state)
    assert {@house, _} = key = state.session_data.zone_key
    # (Only this residence's instance: other tests may leave theirs running.)
    assert [%{kind: :residence, owner: {:residence, ^rid}}] =
             Enum.filter(Instances.list(), &(&1.key == key))
    assert_receive {:"$gen_cast", {:send_packet, :server_housing_ownership, <<_::binary>>}}, 2_000

    assert_receive {:event, :housing_entered,
                    %{character_id: ^owner_id, residence_id: ^rid, relation: :owner}},
                   2_000

    # A visitor in the residence.
    join(key, visitor, forwarder(:visitor))
    flush_packets()

    # Decor into the crate (GM).
    {_, state} = Commands.run(["decor", "add", "4", "2"], state)
    assert_receive {:visitor, :server_housing_residence_decor}, 2_000
    [d1, d2] = Db.load(rid).decor
    assert_receive {:event, :housing_decor_acquired, %{residence_id: ^rid, count: 2, source: :gm}}
    assert d1.decor_type == 0 and d2.decor_type == 0

    # Place one from the crate (ClientHousingDecorUpdate Change).
    Housing.zone_request(state.session_data, {:decor_update, 1, [decor_entry(rid, d1.id, [])]})
    assert {:ok, %{placed: 1, crated: 1}} = summary(key)

    assert %{decor_type: 4, x: 50.0, z: -100.0, scale: 1.0} =
             BezgelorDb.Repo.get(BezgelorDb.Schema.ResidenceDecor, d1.id)

    assert_receive {:visitor, :server_housing_residence_decor}, 2_000

    assert_receive {:event, :housing_decor_placed,
                    %{character_id: ^owner_id, decor_info_id: 4, bought: false}}

    # Move it.
    Housing.zone_request(
      state.session_data,
      {:decor_update, 1, [decor_entry(rid, d1.id, position: {60.0, -700.0, -90.0})]}
    )

    _ = summary(key)
    assert %{x: 60.0} = BezgelorDb.Repo.get(BezgelorDb.Schema.ResidenceDecor, d1.id)
    assert_receive {:event, :housing_decor_moved, %{residence_id: ^rid}}

    # Out of bounds: refused, the client is told where it really is.
    flush_packets()

    Housing.zone_request(
      state.session_data,
      {:decor_update, 1, [decor_entry(rid, d1.id, position: {9000.0, -700.0, 0.0})]}
    )

    _ = summary(key)
    assert_receive {:"$gen_cast", {:send_packet, :server_housing_result, _}}, 2_000
    assert_receive {:"$gen_cast", {:send_packet, :server_housing_residence_decor, _}}, 2_000
    assert %{x: 60.0} = BezgelorDb.Repo.get(BezgelorDb.Schema.ResidenceDecor, d1.id)

    # Buying (Create into the crate): refused without the credits, then paid.
    flush_packets()

    Housing.zone_request(
      state.session_data,
      {:decor_update, 0, [decor_entry(rid, 0, decor_type: 0)]}
    )

    _ = summary(key)
    assert_receive {:"$gen_cast", {:send_packet, :server_housing_result, _}}, 2_000
    assert {:ok, %{crated: 1}} = summary(key)

    {:ok, _} = BezgelorDb.Inventory.modify_currency(owner.id, :gold, 30_000)

    Housing.zone_request(
      state.session_data,
      {:decor_update, 0, [decor_entry(rid, 0, decor_type: 0)]}
    )

    assert {:ok, %{crated: 2}} = summary(key)
    assert BezgelorDb.Inventory.money(owner.id)[1] == 7_500
    assert_receive {:"$gen_cast", {:send_packet, :server_combat_reward, _}}, 2_000
    assert_receive {:event, :housing_decor_acquired, %{residence_id: ^rid, source: :vendor}}
    assert_receive {:event, :housing_refused, %{result: 21}}

    # A decor item from the bags into the crate (Item2 15083 -> Barrel, decor 29): the item is used up.
    model = BezgelorWorld.Inventory.load(owner.id)
    {:ok, model} = BezgelorWorld.Inventory.add(model, 15_083, 1)
    {:ok, _} = BezgelorWorld.Inventory.commit(model)

    [item] =
      Enum.filter(
        BezgelorWorld.Inventory.items(BezgelorWorld.Inventory.load(owner.id)),
        &(&1.item_id == 15_083)
      )

    assert {:ok, [_ | _]} = Housing.add_item_to_crate(state.session_data, item.id)
    assert {:ok, %{crated: 3}} = summary(key)

    assert Enum.filter(
             BezgelorWorld.Inventory.items(BezgelorWorld.Inventory.load(owner.id)),
             &(&1.item_id == 15_083)
           ) == []

    assert {:error, _} = Housing.add_item_to_crate(state.session_data, item.id)
    [barrel] = for d <- Db.load(rid).decor, d.decor_info_id == 29, do: d

    Housing.zone_request(
      state.session_data,
      {:decor_update, 2, [decor_entry(rid, barrel.id, decor_type: 0, decor_info_id: 29)]}
    )

    # Destroy the crated one; crate all.
    Housing.zone_request(
      state.session_data,
      {:decor_update, 2, [decor_entry(rid, d2.id, decor_type: 0)]}
    )

    assert {:ok, %{crated: 1, placed: 1}} = summary(key)
    Housing.zone_request(state.session_data, {:crate_all, {1, rid}})
    assert {:ok, %{crated: 2, placed: 0}} = summary(key)
    assert_receive {:event, :housing_decor_removed, %{how: :destroyed}}
    assert_receive {:event, :housing_decor_removed, %{how: :crate_all, count: 1}}

    # Remodel (roof, door; their HousingDecorInfo costs, 25007 + 50 credits):
    # refused short of the credits, then paid; everyone in the residence is told.
    flush_packets()

    remodel =
      {:remodel,
       %{
         residence: {1, rid},
         wallpaper: 0,
         roof: 13,
         entryway: 0,
         door: 26,
         sky: 0,
         music: 0,
         ground: 0,
         operation: 1
       }}

    Housing.zone_request(state.session_data, remodel)
    _ = summary(key)
    assert_receive {:"$gen_cast", {:send_packet, :server_housing_result, _}}, 2_000
    assert %{roof_decor_info_id: 0} = Db.get(rid)

    {:ok, _} = BezgelorDb.Inventory.modify_currency(owner.id, :gold, 30_000)
    Housing.zone_request(state.session_data, remodel)
    _ = summary(key)
    assert %{roof_decor_info_id: 13, door_decor_info_id: 26} = Db.get(rid)
    assert BezgelorDb.Inventory.money(owner.id)[1] == 37_500 - 25_057
    assert_receive {:event, :housing_remodelled, %{residence_id: ^rid, fields: fields}}
    assert :roof_decor_info_id in fields
    assert_receive {:visitor, :server_housing_residences}, 2_000

    # A bought option is kept (#1534): the door changed away is paid (HousingDecorInfo 97, 50
    # credits), changed back to the one bought before is free; so is an interior wallpaper
    # (HousingWallpaperInfo 6 "Wood", 1000 credits, and 8 "Chua Metal", 5000).
    money = fn -> BezgelorDb.Inventory.money(owner.id)[1] end
    {:remodel, fields} = remodel
    paid = 37_500 - 25_057

    Housing.zone_request(state.session_data, {:remodel, %{fields | roof: 0, door: 97}})
    _ = summary(key)
    assert %{door_decor_info_id: 97} = Db.get(rid)
    assert money.() == paid - 50

    Housing.zone_request(state.session_data, {:remodel, %{fields | roof: 0, door: 26}})
    _ = summary(key)
    assert %{door_decor_info_id: 26, unlocked_decor: unlocked} = Db.get(rid)
    assert money.() == paid - 50, "the door bought before is charged again"
    assert Enum.all?([13, 26, 97], &(&1 in unlocked))

    {:ok, _} = BezgelorDb.Inventory.modify_currency(owner.id, :gold, 200_000)
    before = money.()
    paper = fn id -> {:interior_wallpaper, %{decor: [%{flags: 412, hook_index: 1, decor_info_id: id}]}} end

    flush_packets()

    for id <- [6, 8, 6] do
      Housing.zone_request(state.session_data, paper.(id))
      _ = summary(key)
    end

    # Each new one is shown free at once: the residence again, with its unlock bit (HousingWallpaperInfo
    # unlockIndex: 4 for "Wood", 6 for "Chua Metal"); switching back to Wood unlocks nothing new.
    unlocks =
      for {:"$gen_cast", {:send_packet, :server_housing_residences, data}} <- drain_packets() do
        [%{unlocks: bits}] = BezgelorWorld.HousingDecode.residences(data)
        bits
      end

    assert [w, c] = unlocks, "the residence is not sent again after a new interior wallpaper"
    assert 4 in w and 4 in c and 6 in c and 6 not in w

    assert money.() == before - 1_000 - 5_000,
           "the interior wallpaper bought before is charged again"
    assert %{unlocked_wallpapers: unlocked, decor: decor} = Db.load(rid)
    assert 6 in unlocked and 8 in unlocked
    assert [6] = for(%{decor_type: 3, hook_index: 1, decor_info_id: id} <- decor, do: id)

    # Rename (through the zone).
    assert [] = Housing.rename(state.session_data, {1, rid}, "Sky Hut")
    assert %{name: "Sky Hut"} = Db.get(rid)

    assert [%P.ServerHousingResult{result: 47}] =
             Housing.rename(state.session_data, {1, rid}, "x")

    # Privacy: neighbours only. The visitor isn't a neighbour: sent out.
    assert [] = Housing.set_privacy(state.session_data, 1)
    assert_receive {:visitor, :run}, 2_000
    assert %{privacy_level: 1} = Db.get(rid)
    assert_receive {:event, :housing_renamed, %{residence_id: ^rid}}
    assert_receive {:event, :housing_privacy_changed, %{residence_id: ^rid, level: 1}}

    # A stranger can't visit; a neighbour can.
    stranger_state = %{state | session_data: %{character: stranger, character_id: stranger.id}}

    assert {[%P.ServerHousingResult{result: 26}], _} =
             Housing.visit(stranger_state, %{player_name: owner.name, target: {0, 0}})

    :ok = Db.link(rid, owner.id, elem(Housing.ensure_residence(visitor), 1).id, visitor.id)
    assert Housing.may_visit?(Db.get(rid), visitor)
    refute Housing.may_visit?(Db.get(rid), stranger)

    # Back to public: the random list offers it to the stranger, by its owner's identity.
    assert [] = Housing.set_privacy(state.session_data, 0)
    [list] = Housing.random_list(stranger_state.session_data)
    assert Enum.any?(list.residences, &(&1.id == owner.id and &1.name == "Sky Hut"))
  end

  # The owner at home with `n` decor in the crate: `{state, zone key, residence id, decor ids}`.
  defp home_with_decor(state, owner, n) do
    {:ok, %{id: rid}} = Housing.ensure_residence(owner)
    {:ok, ^n} = Housing.add_decor(rid, 29, n, :gm, owner.id)
    {_packets, state} = log_in(state, owner)
    {_packets, state} = Commands.run(["home"], state)
    state = enter_world(state)
    {state, state.session_data.zone_key, rid, decor_ids(rid)}
  end

  defp decor_ids(rid), do: Db.load(rid).decor |> Enum.map(& &1.id) |> Enum.sort()

  # A decor request of `character`, in the residence, and what its connection (`forwarder/1`) stands for.
  defp decorate(state, key, character, op, entries) do
    session = %{
      state.session_data
      | character: character,
        character_id: character.id,
        entity_guid: EntityId.player(character.id)
    }

    _ = Housing.zone_request(session, {:decor_update, op, entries})
    # (the request is a cast: the summary comes after it)
    _ = summary(key)
    :ok
  end

  test "a roommate places and crates decor, but can't destroy it; the owner can", %{
    owner: owner,
    visitor: roommate,
    state: state
  } do
    {state, key, rid, [first, _second] = ids} = home_with_decor(state, owner, 2)
    :ok = Db.put_neighbour(rid, roommate.id, 1)
    :ok = GenServer.call(Instance.via_tuple(elem(key, 0), elem(key, 1)), {:housing, :neighbours_changed})
    join(key, roommate, forwarder(:roommate))
    placed = decor_entry(rid, first, decor_info_id: 29)

    decorate(state, key, roommate, 1, [placed])
    assert %{decor_type: 4} = Enum.find(Db.load(rid).decor, &(&1.id == first))

    decorate(state, key, roommate, 2, [placed])
    assert decor_ids(rid) == ids
    # Told why (Neighbour_InvalidPermissions), and that the decor still stands.
    assert_receive {:roommate, :server_housing_result}, 1_000

    decorate(state, key, roommate, 1, [%{placed | decor_type: 0, plot_index: 0x7FFF_FFFF}])
    assert %{decor_type: 0} = Enum.find(Db.load(rid).decor, &(&1.id == first))

    decorate(state, key, owner, 2, [placed])
    assert decor_ids(rid) == ids -- [first]
  end

  test "the owner's other character decorates the house without an invite, and may enter it when it is for roommates", %{
    owner: owner,
    alt: alt,
    stranger: stranger,
    state: state
  } do
    {state, key, rid, [id]} = home_with_decor(state, owner, 1)
    placed = decor_entry(rid, id, decor_info_id: 29)

    # Another account's character may not.
    join(key, stranger, forwarder(:stranger))
    decorate(state, key, stranger, 1, [placed])
    assert [%{decor_type: 0}] = Db.load(rid).decor

    join(key, alt, forwarder(:alt))
    assert_receive {:alt, :server_housing_ownership}, 2_000
    decorate(state, key, alt, 1, [placed])
    assert [%{decor_type: 4}] = Db.load(rid).decor

    {:ok, _} = Db.update(rid, %{privacy_level: 2})
    assert Housing.may_visit?(Db.get(rid), alt)
    refute Housing.may_visit?(Db.get(rid), stranger)
    # Private is the owner's alone.
    {:ok, _} = Db.update(rid, %{privacy_level: 3})
    refute Housing.may_visit?(Db.get(rid), alt)
  end

  test "a player the owner ignores can't visit, by name or from the list, also with the owner offline",
       %{owner: owner, visitor: visitor, state: state} do
    {:ok, %{id: rid}} = Housing.ensure_residence(owner)
    name = owner.name
    {_, state} = log_in(as_account_of(state, visitor), visitor)
    {:ok, _} = Friendships.put(owner.id, visitor.id, 1)

    for request <- [
          %{player_name: name, target: {0, 0}},
          %{player_name: "", target: {1, owner.id}}
        ] do
      assert {[%P.ServerHousingResult{residence_id: ^rid, player_name: ^name, result: 27}],
              ^state} =
               Housing.visit(state, request)
    end

    # The visitor's own ignore list has no say in it.
    {:ok, _} = Friendships.put(owner.id, visitor.id, 0)
    {:ok, _} = Friendships.put(visitor.id, owner.id, 1)
    {packets, _} = Housing.visit(state, %{player_name: name, target: {0, 0}})
    refute Enum.any?(packets, &match?(%P.ServerHousingResult{}, &1))
  end

  test "a visitor signs in where they were; one the owner has ignored since, in their own house",
       %{owner: owner, visitor: visitor, state: state} do
    {:ok, %{id: rid}} = Housing.ensure_residence(owner)
    {:ok, %{id: own}} = Housing.ensure_residence(visitor)
    {_, state} = log_in(as_account_of(state, visitor), visitor)
    {_, state} = Housing.visit(state, %{player_name: owner.name, target: {0, 0}})
    state = enter_world(state)
    assert house(state) == rid

    # Signing in again: back in the house they were visiting.
    state = sign_in_again(state, visitor)
    assert house(state) == rid

    # A game master stays welcome.
    {:ok, _} = Friendships.put(owner.id, visitor.id, 1)
    ExUnit.CaptureIO.capture_io(fn -> Sync.run() end)
    account = Accounts.get_by_id(visitor.account_id)
    gm = Authorization.get_role_by_name("Game Master")
    {:ok, _} = Authorization.assign_role(account, gm)
    state = sign_in_again(state, visitor)
    assert house(state) == rid

    Authorization.remove_role(account, gm)
    state = sign_in_again(state, visitor)
    assert house(state) == own
  end

  # The connection of a player signed in with the character's own account.
  defp as_account_of(state, character),
    do: %{state | session_data: %{account_id: character.account_id}}

  defp sign_in_again(state, character) do
    state = Connection.leave_world(state)
    _ = Manager.call(:list)
    {_, state} = log_in(state, character)
    state
  end

  # The residence whose instance the connection is in.
  defp house(state) do
    key = state.session_data.zone_key
    assert %{owner: {:residence, rid}} = Enum.find(Instances.list(), &(&1.key == key))
    rid
  end

  test "no neighbour invite between players of whom one ignores the other", %{
    owner: owner,
    visitor: visitor
  } do
    {:ok, _} = Housing.ensure_residence(owner)
    {:ok, _} = Housing.ensure_residence(visitor)
    name = visitor.name

    # The invitee is online: the invite reaches this process.
    :ok = WorldManager.register_session(visitor.id, visitor.id, name, self())
    on_exit(fn -> WorldManager.unregister_session(visitor.id) end)
    flush_packets()
    invite = fn -> Neighbours.invite(%{character: owner}, name, nil) end

    {:ok, _} = Friendships.put(visitor.id, owner.id, 1)
    assert [%P.ServerHousingResult{player_name: ^name, result: 44}] = invite.()

    {:ok, _} = Friendships.put(visitor.id, owner.id, 0)
    {:ok, _} = Friendships.put(owner.id, visitor.id, 1)
    assert [%P.ServerHousingResult{player_name: ^name, result: 43}] = invite.()
    assert [] = drain_packets()

    {:ok, _} = Friendships.put(owner.id, visitor.id, 0)
    assert [] = invite.()

    assert [{:"$gen_cast", {:send_packet, :server_housing_neighbour_invite_received, _}}] =
             drain_packets()

    _ = Neighbours.respond(%{character: visitor}, false)
  end

  test "relog inside the residence: back in it; recall to house; take me home", %{
    owner: owner,
    state: state
  } do
    {_, state} = log_in(state, owner)
    {_, state} = Commands.run(["home"], state)
    state = enter_world(state)
    key = state.session_data.zone_key

    state = Connection.leave_world(state)
    _ = Manager.call(:list)

    {packets, state} = log_in(state, owner)
    assert world_of(packets) == @house
    assert List.keyfind(packets, :server_housing_plots, 0)
    assert state.session_data.zone_key == key

    # Leave, then Recall - House's destination is the residence's entrance.
    {_, state} = Commands.run(["leave"], state)
    state = enter_world(state)
    assert state.session_data.zone_key == {@open, 1}

    assert {:ok, %{world_id: @house, instance: %{owner: {:residence, _}}}} =
             BezgelorWorld.Recall.house_destination(owner.id)

    # Take me home works from anywhere.
    {packets, state} = Housing.take_me_home(state)
    assert world_of(packets) == @house
    state = enter_world(state)
    assert state.session_data.zone_key == key
  end

  test "reaching level 14 in a session creates the residence and sends the basics at once (#1661)" do
    {:ok, account} =
      Accounts.create_account(
        "grow#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm = List.first(Realms.list_realms())

    {:ok, young} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Grow#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 166,
        level: 13,
        world_id: @open,
        world_zone_id: 0
      })

    assert Housing.residence_of(young.id) == nil

    info = %{character: young, guid: EntityId.player(young.id)}
    {info, out} = BezgelorWorld.Zone.PlayerQuests.grant_xp(info, 100_000_000, 1)
    assert info.character.level >= Housing.min_level()

    residence = Housing.residence_of(young.id)
    assert residence, "no residence after the level up"

    opcode = P.ServerHousingBasics.opcode()
    assert {:player, ^opcode, <<id::little-64, _::binary>>} = List.keyfind(out, opcode, 1)
    assert id == residence.id

    # A level below 14 in the same way sends nothing of the kind.
    {:ok, other} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Low#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 166,
        level: 3,
        world_id: @open,
        world_zone_id: 0
      })

    {_info, out} =
      BezgelorWorld.Zone.PlayerQuests.grant_xp(
        %{character: other, guid: EntityId.player(other.id)},
        1,
        1
      )

    refute List.keyfind(out, opcode, 1)
    assert Housing.residence_of(other.id) == nil

    # A character already past 14 gets no second packet from a level up.
    {_info, out} =
      BezgelorWorld.Zone.PlayerQuests.grant_xp(%{info | character: info.character}, 100_000_000, 1)

    refute List.keyfind(out, opcode, 1)
  end

  test "below level 14 there's no residence until one is made", %{state: state} do
    {:ok, account} =
      Accounts.create_account(
        "young#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm = List.first(Realms.list_realms())

    {:ok, young} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Young#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 166,
        level: 3,
        world_id: @open,
        world_zone_id: 0
      })

    {packets, state} = log_in(%{state | session_data: %{account_id: account.id}}, young)

    assert {:server_housing_basics, <<0::little-64, _::binary>>} =
             List.keyfind(packets, :server_housing_basics, 0)

    assert Housing.residence_of(young.id) == nil
    assert {:error, :no_residence} = BezgelorWorld.Recall.house_destination(young.id)

    # !house makes one.
    {packets, _state} = Commands.run(["home"], state)
    assert world_of(packets) == @house
    assert Housing.residence_of(young.id)
    wait_until(fn -> Instances.list() != [] end)
  end

  # Names are of two words in the client ("Casero Novato").
  test "!house visit and !house neighbour take a name of two words", %{
    owner: owner,
    state: state
  } do
    host = named_like(owner, "Two Words#{System.unique_integer([:positive])}")
    mate = named_like(owner, "Room Mate#{System.unique_integer([:positive])}")
    {:ok, %{id: residence}} = Housing.ensure_residence(host)

    {_, state} = log_in(state, owner)

    {packets, state} =
      Commands.run(["visit" | host.name |> String.downcase() |> String.split()], state)

    assert List.keyfind(packets, :server_world_enter, 0), "no visit to #{host.name}"
    assert world_of(packets) == @house
    state = enter_world(state)
    key = state.session_data.zone_key

    assert [%{owner: {:residence, ^residence}}] =
             Enum.filter(Instances.list(), &(&1.key == key))

    {_, state} = Commands.run(["neighbour" | String.split(host.name)], state)
    {_, _state} = Commands.run(["neighbour" | String.split(mate.name)] ++ ["roommate"], state)

    assert Db.neighbours(Housing.residence_of(owner.id).id)
           |> Enum.map(&{&1.name, &1.permission})
           |> Enum.sort() == [{mate.name, 1}, {host.name, 0}]
  end

  defp named_like(%{account_id: account, realm_id: realm}, name) do
    {:ok, character} =
      Characters.create_character(account, %{
        realm_id: realm,
        name: name,
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 166,
        level: 14,
        world_id: @open,
        world_zone_id: 0
      })

    character
  end
end
