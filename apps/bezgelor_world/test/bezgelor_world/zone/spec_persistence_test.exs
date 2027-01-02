defmodule BezgelorWorld.Zone.SpecPersistenceTest do
  use BezgelorDb.DataCase, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{ActionSets, Inventory, Paths, Repo}
  alias BezgelorProtocol.{AbilityPackets, PacketReader}

  alias BezgelorProtocol.Packets.World.{
    ClientCommitAmpSpec,
    ClientNonSpellActionSetChanges,
    ClientRequestActionSetChanges,
    ClientRespecAmps
  }

  alias BezgelorWorld.{Portal, TestHelpers, WorldManager}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @credits 10_000
  @relentless 18309
  @reserves 18585
  @crit_amp 23
  @crit_spell 56845
  @campfire 18975
  @single_price 150

  setup tags do
    build = tags[:build]
    stores = [ability_store: :db, innate_passives: true]

    stores =
      if build == :path_switch,
        do: Keyword.put(stores, :path_store, BezgelorWorld.Path.DbStore),
        else: stores

    settings =
      for {key, value} <- stores do
        previous = Application.fetch_env(:bezgelor_world, key)
        Application.put_env(:bezgelor_world, key, value)
        {key, previous}
      end

    on_exit(fn ->
      for {key, previous} <- settings do
        case previous do
          {:ok, value} -> Application.put_env(:bezgelor_world, key, value)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    active_path = if build == :path_switch, do: 1, else: 0
    {_, character} = account_with_character(%{level: 15, active_path: active_path})
    {:ok, _} = Inventory.modify_currency(character.id, :gold, @credits)

    if build == :path_switch do
      # Settler with Campfire earned (level 4), and an unlocked Soldier Path.
      for {path, xp, level} <- [{1, 270, 4}, {0, 0, 1}] do
        entry = %{path: path, unlocked: true, total_xp: xp, level_rewarded: level}
        :ok = Paths.save_entry(character.id, entry)
      end
    end

    saved = saved_build(build)
    if build != :missing, do: :ok = ActionSets.save(character.id, saved)

    world_id = 960_000 + System.unique_integer([:positive])
    zone = {world_id, 1}

    {:ok, pid} =
      InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Build persistence"})

    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: character.level,
      position: {1000.0, 10.0, 1000.0},
      rotation: {0.0, 0.0, 0.0},
      health: 1000,
      max_health: 1000
    }

    ctx = %{
      account_id: character.account_id,
      character: character,
      character_id: character.id,
      saved: saved,
      zone: zone,
      pid: pid,
      guid: guid
    }

    if build == :read_failure do
      # The zone shares this sandbox. Rename the relation just for its entry read.
      Repo.query!("ALTER TABLE character_action_sets RENAME TO cls01_saved_action_sets")
    end

    :ok = Instance.enter(zone, entity, character, self())

    case build do
      :read_failure ->
        Repo.query!("ALTER TABLE cls01_saved_action_sets RENAME TO character_action_sets")

      :missing ->
        :ok

      _ ->
        TestHelpers.wait_until(fn -> crit_aura(ctx) != nil end)
    end

    {:ok, Map.put(ctx, :before, info(ctx))}
  end

  test "a paid AMP replacement keeps the old build and credits when the set write fails", ctx do
    reject_writes(ctx, "character_action_sets")

    request(ctx, {:commit_amps, %ClientCommitAmpSpec{amps: []}})

    assert_receive {:"$gen_cast", {:send_packet, :server_amp_list, data}}
    assert amps(data) == [@crit_amp]
    assert_unchanged(ctx)
    refute_paid_publication()
  end

  test "a wallet write failure keeps a respec intact, and a retry saves and charges once", ctx do
    reject_writes(ctx, "character_currencies")
    respec = {:respec, %ClientRespecAmps{spec_index: 0, respec_type: 2, value: @crit_amp}}

    request(ctx, respec)

    assert_receive {:"$gen_cast", {:send_packet, :server_amp_list, data}}
    assert amps(data) == [@crit_amp]
    assert_unchanged(ctx)
    refute_paid_publication()

    Repo.query!("DROP TRIGGER cls01_reject_write ON character_currencies")
    request(ctx, respec)

    assert_receive {:"$gen_cast", {:send_packet, :server_amp_respec_result, respec_result}}
    {:ok, 1, reader} = PacketReader.read_bits(PacketReader.new(respec_result), 7)
    {:ok, 0, reader} = PacketReader.read_byte(reader)
    assert {:ok, 1, _} = PacketReader.read_byte(reader)

    assert_receive {:"$gen_cast", {:send_packet, :server_combat_reward, reward}}
    {:ok, 0, reader} = PacketReader.read_bits(PacketReader.new(reward), 5)
    # Level 15 single-AMP respec: 137 × 1.1, rounded down.
    expected_credits = @credits - @single_price
    assert {:ok, ^expected_credits, _} = PacketReader.read_uint64(reader)

    assert_receive {:"$gen_cast", {:send_packet, :server_amp_list, data}}
    assert amps(data) == []
    assert_receive {:"$gen_cast", {:send_packet, :server_spell_buff_remove, _}}
    assert crit_aura(ctx) == nil
    assert info(ctx).spells.amps == []
    assert info(ctx).spec.sets[0].amps == []
    assert ActionSets.load(ctx.character_id).sets[0].amps == []
    assert Inventory.get_currency(ctx.character_id, :gold) == expected_credits
    refute_paid_publication()
  end

  test "a free save reports failure and changes nothing until storage recovers", ctx do
    reject_writes(ctx, "character_action_sets")
    changes = change_bar()

    request(ctx, changes)

    assert_receive {:"$gen_cast", {:send_packet, :server_action_set, data}}
    assert {result, @relentless} = action_set(data)
    assert result != 1
    assert_unchanged(ctx)
    refute_paid_publication()

    Repo.query!("DROP TRIGGER cls01_reject_write ON character_action_sets")
    request(ctx, changes)

    assert_receive {:"$gen_cast", {:send_packet, :server_action_set, data}}
    assert action_set(data) == {1, @reserves}
    assert ActionSets.load(ctx.character_id).sets[0].slots == %{0 => @reserves}
    assert info(ctx).spec.sets[0].slots == %{0 => @reserves}
    assert crit_aura(ctx) != nil
    assert Inventory.get_currency(ctx.character_id, :gold) == @credits
    refute_paid_publication()
  end

  @tag build: :read_failure
  test "defaults shown after a failed build read cannot overwrite the recovered saved build",
       ctx do
    assert ctx.before.spec.sets[0].amps == []
    assert ActionSets.load(ctx.character_id) == ctx.saved

    request(ctx, change_bar())

    assert_receive {:"$gen_cast", {:send_packet, :server_action_set, data}}
    assert {result, _slot} = action_set(data)
    assert result != 1
    Instance.spec_grant(ctx.zone, ctx.guid, {:amp_power, 1})

    assert {:error, :storage_unavailable} =
             Instance.spec_admin(ctx.zone, ctx.guid, {:reset, :sets})

    assert info(ctx).spec == ctx.before.spec
    assert ActionSets.load(ctx.character_id) == ctx.saved
    assert Inventory.get_currency(ctx.character_id, :gold) == @credits
  end

  test "an online admin receives the write error instead of an acknowledged reset", ctx do
    reject_writes(ctx, "character_action_sets")

    assert {:error, :storage_unavailable} =
             Instance.spec_admin(ctx.zone, ctx.guid, {:reset, :amps})

    assert_unchanged(ctx)
    refute_receive {:"$gen_cast", {:send_packet, :server_ability_book, _}}
  end

  test "an online admin edit that times out in the zone queue never writes", ctx do
    register_session(ctx)
    :ok = :sys.suspend(ctx.pid)

    try do
      assert {:error, :zone_unavailable} =
               Portal.ability_command(ctx.character_id, {:reset, :amps})
    after
      :ok = :sys.resume(ctx.pid)
    end

    # A synchronous call from the same sender drains the rejected edit before the assertions.
    Instance.info(ctx.pid)
    assert_unchanged(ctx)
    refute_receive {:"$gen_cast", {:send_packet, :server_ability_book, _}}

    assert :ok = Portal.ability_command(ctx.character_id, {:reset, :amps})
    assert ActionSets.load(ctx.character_id).sets[0].amps == []
    assert info(ctx).spec.sets[0].amps == []
  end

  test "an admin edit already saved can reply successfully after the queue timeout", ctx do
    register_session(ctx)
    tag = make_ref()
    test_pid = self()
    {world_id, _} = ctx.zone

    # This event is emitted in the zone after saving but before replying.
    :ok =
      :telemetry.attach(
        tag,
        [:bezgelor, :ability, :admin],
        &__MODULE__.pause_admin_reply/4,
        {world_id, test_pid, tag}
      )

    on_exit(fn -> :telemetry.detach(tag) end)
    task = Task.async(fn -> Portal.ability_command(ctx.character_id, {:reset, :amps}) end)

    try do
      assert_receive {^tag, :saved}, 2_000
      assert ActionSets.load(ctx.character_id).sets[0].amps == []
      assert Task.yield(task, 10_500) == nil
    after
      send(ctx.pid, {tag, :reply})
    end

    assert Task.await(task) == :ok
    assert info(ctx).spec.sets[0].amps == []
  end

  def pause_admin_reply(_event, _measurements, %{zone_id: world_id}, {world_id, test_pid, tag}) do
    send(test_pid, {tag, :saved})

    receive do
      {^tag, :reply} -> :ok
    after
      15_000 -> :ok
    end
  end

  def pause_admin_reply(_event, _measurements, _meta, _config), do: :ok

  @tag build: :admin
  test "resetting online action sets deletes the saved rows and restores the starter build",
       ctx do
    starter = AbilityPackets.default_action_set(ctx.character)
    assert starter != %{}
    assert info(ctx).spec.sets[0].slots != starter
    assert crit_aura(ctx) != nil

    assert :ok = Instance.spec_admin(ctx.zone, ctx.guid, {:reset, :sets})

    cleared = %{ctx.saved | sets: %{}}
    assert ActionSets.load(ctx.character_id) == cleared
    assert Inventory.get_currency(ctx.character_id, :gold) == @credits

    default = %{ActionSets.empty_set() | slots: starter}
    assert info(ctx).spec.sets[0] == default
    assert info(ctx).spec.sets[1] == ActionSets.empty_set()
    assert info(ctx).spells.amps == []
    assert_receive {:"$gen_cast", {:send_packet, :server_ability_book, _}}
    assert_receive {:"$gen_cast", {:send_packet, :server_spell_buff_remove, _}}
    assert crit_aura(ctx) == nil

    assert {:ok, entity} = Instance.leave(ctx.zone, ctx.guid)
    assert :ok = Instance.enter(ctx.zone, entity, ctx.character, self())

    reloaded = AbilityPackets.with_defaults(cleared, ctx.character)
    assert AbilityPackets.spec_state(ctx.character) == reloaded
    assert info(ctx).spec == reloaded
    assert crit_aura(ctx) == nil
    assert ActionSets.load(ctx.character_id) == cleared
  end

  @tag build: :admin
  test "an online reset does not replace the live build when its saved sets cannot be deleted",
       ctx do
    reject_writes(ctx, "character_action_sets", {"DELETE", "OLD"})

    assert {:error, :storage_unavailable} =
             Instance.spec_admin(ctx.zone, ctx.guid, {:reset, :sets})

    assert_unchanged(ctx)
    refute_receive {:"$gen_cast", {:send_packet, :server_ability_book, _}}
  end

  @tag build: :admin
  test "an online bonus reduction is refused if it would overspend an inactive set", ctx do
    assert {:error, :ability_budget_exceeded} =
             Instance.spec_admin(ctx.zone, ctx.guid, {:bonus, 0, ctx.saved.bonus_tier_points})

    assert_unchanged(ctx)
    refute_receive {:"$gen_cast", {:send_packet, :server_ability_book, _}}
  end

  test "only the equipped Gadget may fill the gadget slot", ctx do
    {:ok, [item]} = Inventory.add_item(ctx.character_id, 14_924, 1)
    {:ok, equipped} = Inventory.move_item(item, :equipped, 0, 11)
    gadget = AbilityPackets.spell4_base(52_552)
    assert is_integer(gadget)
    prefix = [@relentless | List.duplicate(0, 7)]
    packet = %ClientRequestActionSetChanges{actions: prefix ++ [gadget], action_set_index: 0}

    request(ctx, {:changes, packet})
    assert info(ctx).spec.sets[0].slots == %{0 => @relentless, 8 => gadget}
    assert ActionSets.load(ctx.character_id).sets[0].slots[8] == gadget
    assert AbilityPackets.spec_state(ctx.character).sets[0].slots[8] == gadget

    request(ctx, {:changes, %{packet | actions: prefix ++ [@reserves]}})
    assert info(ctx).spec.sets[0].slots[8] == gadget
    assert ActionSets.load(ctx.character_id).sets[0].slots[8] == gadget

    {:ok, _} = Inventory.move_item(equipped, :bag, 0, item.slot)
    actions = [@reserves | List.duplicate(0, 7)] ++ [gadget]
    request(ctx, {:changes, %{packet | actions: actions}})
    assert info(ctx).spec.sets[0].slots == %{0 => @reserves}
    assert ActionSets.load(ctx.character_id).sets[0].slots == %{0 => @reserves}
  end

  # GitHub #1047: "An equipped gadget does not appear in the gadget slot on the action bar."
  test "the bar shows the gadget button, before and after a gadget was saved in the set", ctx do
    {:ok, [item]} = Inventory.add_item(ctx.character_id, 54_678, 1)
    {:ok, _} = Inventory.move_item(item, :equipped, 0, 11)

    # What the character enters with.
    bars =
      for {:server_action_set, data} <- AbilityPackets.initial_packets(ctx.character),
          do: slot(data, 8)

    assert bars == List.duplicate({3, 0}, 4)

    # The stock editor sends the gadget's ability along with the others: Rookie Shiphand's Dynamo
    # casts "Gadget - Power - Tier 1" (Spell4 78921).
    gadget = AbilityPackets.spell4_base(78_921)
    actions = [@relentless | List.duplicate(0, 7)] ++ [gadget]

    request(
      ctx,
      {:changes, %ClientRequestActionSetChanges{actions: actions, action_set_index: 0}}
    )

    assert_receive {:"$gen_cast", {:send_packet, :server_action_set, data}}
    assert {slot(data, 0), slot(data, 8)} == {{4, @relentless}, {3, 0}}
  end

  test "using the gadget tells the client its spell's cooldown", ctx do
    {:ok, [item]} = Inventory.add_item(ctx.character_id, 54_678, 1)
    {:ok, item} = Inventory.move_item(item, :equipped, 0, 11)

    use = %{
      guid: item.id,
      item_id: item.item_id,
      character_id: ctx.character_id,
      zone: ctx.zone,
      entity_guid: ctx.guid
    }

    request = %{spell4_id: 78_921, tier: 1, target_id: ctx.guid, client_cast_id: 1, item_use: use}
    assert :started = Instance.use_item(ctx.zone, ctx.guid, request, 0, %{})

    # ServerSpellCooldownStart, type 1: the spell's own, 60 s.
    assert_receive {:"$gen_cast", {:send_packet, :server_spell_cooldown_start, own}}
    assert {1, 78_921, 78_921, 60_000} = cooldown(own)
  end

  test "an inventory read failure leaves the Gadget and shared zone intact", ctx do
    {:ok, [item]} = Inventory.add_item(ctx.character_id, 14_924, 1)
    {:ok, _} = Inventory.move_item(item, :equipped, 0, 11)
    gadget = AbilityPackets.spell4_base(52_552)
    actions = fn class_spell -> [class_spell | List.duplicate(0, 7)] ++ [gadget] end
    packet = %ClientRequestActionSetChanges{actions: actions.(@relentless), action_set_index: 0}

    request(ctx, {:changes, packet})
    before = info(ctx).spec
    saved = ActionSets.load(ctx.character_id)
    assert saved.sets[0].slots[8] == gadget

    Repo.query!("ALTER TABLE inventory_items RENAME TO cls06_saved_inventory_items")
    edit = {:changes, %{packet | actions: actions.(@reserves)}}
    request(ctx, edit)

    assert info(ctx).spec == before
    assert ActionSets.load(ctx.character_id) == saved
    assert {:error, :storage_unavailable} = AbilityPackets.equipped_gadget_base(ctx.character)
    assert AbilityPackets.spec_state(ctx.character).sets[0].slots[8] == gadget

    Repo.query!("ALTER TABLE cls06_saved_inventory_items RENAME TO inventory_items")
    request(ctx, edit)
    assert info(ctx).spec.sets[0].slots == %{0 => @reserves, 8 => gadget}
    assert ActionSets.load(ctx.character_id).sets[0].slots == %{0 => @reserves, 8 => gadget}
  end

  @tag build: :path_switch
  test "repeated class-bar saves ignore a revoked Path selection when the new Path has none", ctx do
    assert info(ctx).spec.sets[0].slots[9] == @campfire
    :ok = Instance.path(ctx.zone, ctx.guid, {:change, 0, false})
    assert info(ctx).character.active_path == 0

    packet = %ClientRequestActionSetChanges{action_set_index: 0}
    actions = fn class_spell, path_spell -> [class_spell | List.duplicate(0, 8)] ++ [path_spell] end

    for class_spell <- [@reserves, @relentless] do
      request(ctx, {:changes, %{packet | actions: actions.(class_spell, @campfire)}})
      assert info(ctx).spec.sets[0].slots == %{0 => class_spell}
      assert ActionSets.load(ctx.character_id).sets[0].slots == %{0 => class_spell}
      refute @campfire in AbilityPackets.present(info(ctx).spells.abilities)
    end

    before = ActionSets.load(ctx.character_id)

    for invalid <- [@relentless, 999_999] do
      request(ctx, {:changes, %{packet | actions: actions.(@reserves, invalid)}})
      assert info(ctx).spec.sets[0].slots == %{0 => @relentless}
      assert ActionSets.load(ctx.character_id) == before
    end
  end

  @tag build: :path_switch
  test "switching Path immediately clears the old saved ability without changing the other build entries",
       ctx do
    assert info(ctx).spec.sets[0].slots[9] == @campfire
    old_index = Enum.find_index(info(ctx).spells.abilities, &(&1 == @campfire))
    assert is_integer(old_index)

    :ok = Instance.path(ctx.zone, ctx.guid, {:change, 0, false})
    before = info(ctx)
    assert before.character.active_path == 0
    refute Map.has_key?(before.spec.sets[0].slots, 9)
    refute @campfire in before.spells.action_set
    assert Enum.at(before.spells.abilities, old_index) == {:vacant, @campfire}

    {:server_ability_remove, removal} =
      before.character |> AbilityPackets.removal_packets([{old_index, @campfire}]) |> hd()

    assert_receive {:ability_slots_changed, _, _, [{:server_ability_remove, ^removal} | packets]}
    assert Keyword.has_key?(packets, :server_action_set)

    expected_saved = update_in(ctx.saved, [:sets, 0, :slots], &Map.delete(&1, 9))
    assert ActionSets.load(ctx.character_id) == expected_saved

    assert :ok = Instance.spec_admin(ctx.zone, ctx.guid, {:bonus, 1, 0})
    updated = info(ctx)
    assert updated.spec.sets == before.spec.sets
    refute @campfire in updated.spells.action_set
    assert ActionSets.load(ctx.character_id) == %{expected_saved | bonus_power: 1}

    {:server_ability_book, book} =
      before.spells.abilities
      |> AbilityPackets.present()
      |> AbilityPackets.ability_book(updated.spec)
      |> AbilityPackets.encode()

    assert_receive {:"$gen_cast", {:send_packet, :server_ability_book, ^book}}

    shortcut = %ClientNonSpellActionSetChanges{
      action_bar_index: 12,
      shortcut_type: 3,
      object_id: 26,
      spec_index: 0
    }

    request(ctx, {:shortcut, shortcut})

    assert info(ctx).spec.sets[0].shortcuts == %{12 => {3, 26}}
    refute Map.has_key?(ActionSets.load(ctx.character_id).sets[0].slots, 9)
  end

  @tag build: :missing
  test "a character with no saved build can save its first one", ctx do
    assert ActionSets.load(ctx.character_id).sets == %{}

    request(ctx, change_bar())

    assert_receive {:"$gen_cast", {:send_packet, :server_action_set, data}}
    assert action_set(data) == {1, @reserves}
    assert ActionSets.load(ctx.character_id).sets[0].slots == %{0 => @reserves}
  end

  defp saved_build(:admin) do
    base = saved_build(nil)

    %{
      base
      | unlocked_specs: [0, 2],
        unlocked_amps: [61],
        bonus_power: 1,
        bonus_tier_points: 2,
        last_switch_at: ~U[2026-10-11 12:00:00.000000Z],
        sets: %{
          0 => %{
            slots: %{4 => @relentless},
            tiers: %{@relentless => 2},
            amps: [@crit_amp],
            shortcuts: %{12 => {3, 26}}
          },
          1 => %{
            slots: %{5 => @reserves},
            tiers: %{@reserves => 2},
            # A level-15 Warrior needs one bonus power for these thirteen AMPs.
            amps: [23, 24, 25, 27, 28, 29, 35, 36, 37, 16, 17, 18, 52],
            shortcuts: %{30 => {1, 1234}}
          }
        }
    }
  end

  defp saved_build(:path_switch) do
    base = saved_build(nil)
    put_in(base, [:sets, 0, :slots, 9], @campfire)
  end

  defp saved_build(_build) do
    set = %{ActionSets.empty_set() | slots: %{0 => @relentless}, amps: [@crit_amp]}
    %{ActionSets.new_state() | sets: %{0 => set}}
  end

  defp reject_writes(ctx, table, {events, row} \\ {"INSERT OR UPDATE", "NEW"}) do
    # Like the mail atomicity tests, use transactional DDL that the sandbox rolls back.
    Repo.query!("""
    CREATE FUNCTION cls01_reject_write() RETURNS trigger AS $$
    BEGIN RAISE EXCEPTION 'injected build persistence failure'; END
    $$ LANGUAGE plpgsql
    """)

    Repo.query!("""
    CREATE TRIGGER cls01_reject_write BEFORE #{events} ON #{table}
    FOR EACH ROW WHEN (#{row}.character_id = #{ctx.character_id})
    EXECUTE FUNCTION cls01_reject_write()
    """)
  end

  defp register_session(ctx) do
    {world_id, instance_id} = ctx.zone
    connection = self()
    :ok = WorldManager.register_session(ctx.account_id, ctx.character_id, nil, connection)
    on_exit(fn -> WorldManager.unregister_session(ctx.account_id, connection) end)
    :ok = WorldManager.set_entity_guid(ctx.account_id, ctx.guid)
    :ok = WorldManager.update_session_zone(ctx.account_id, world_id, instance_id)
  end

  defp change_bar do
    {:changes,
     %ClientRequestActionSetChanges{
       actions: [@reserves],
       action_set_index: 0,
       action_tiers: [],
       amps: []
     }}
  end

  defp request(ctx, request), do: Instance.spec_request(ctx.zone, ctx.guid, request)
  defp info(ctx), do: :sys.get_state(ctx.pid).player_info[ctx.guid]

  defp crit_aura(ctx),
    do: Enum.find(Map.values(Map.get(info(ctx), :auras, %{})), &(&1.spell4_id == @crit_spell))

  defp assert_unchanged(ctx) do
    assert ActionSets.load(ctx.character_id) == ctx.saved
    assert Inventory.get_currency(ctx.character_id, :gold) == @credits
    assert info(ctx).spec == ctx.before.spec
    assert info(ctx).spells == ctx.before.spells
    assert crit_aura(ctx) != nil
  end

  defp refute_paid_publication do
    for opcode <- [:server_amp_respec_result, :server_combat_reward, :server_spell_buff_remove] do
      refute_receive {:"$gen_cast", {:send_packet, ^opcode, _}}, 50
    end
  end

  defp amps(data) do
    {:ok, 0, reader} = PacketReader.read_bits(PacketReader.new(data), 3)
    {:ok, count, reader} = PacketReader.read_bits(reader, 7)

    {amps, _} =
      Enum.map_reduce(List.duplicate(nil, count), reader, fn _, r ->
        {:ok, amp, r} = PacketReader.read_uint16(r)
        {amp, r}
      end)

    amps
  end

  defp action_set(data) do
    {:ok, 0, reader} = PacketReader.read_bits(PacketReader.new(data), 3)
    {:ok, _, reader} = PacketReader.read_bits(reader, 2)
    {:ok, result, reader} = PacketReader.read_bits(reader, 6)
    {:ok, _, reader} = PacketReader.read_bits(reader, 6)
    {:ok, _, reader} = PacketReader.read_bits(reader, 4)
    {:ok, _, reader} = PacketReader.read_bits(reader, 9)
    {:ok, 0, reader} = PacketReader.read_uint32(reader)
    {:ok, first_slot, _} = PacketReader.read_uint32(reader)
    {result, first_slot}
  end

  # What a slot of a ServerActionSet holds: `{ShortcutType, object id}`.
  defp slot(data, slot) do
    {:ok, _, reader} = PacketReader.read_bits(PacketReader.new(data), 3 + 2 + 6 + 6)

    Enum.reduce(0..slot, {nil, reader}, fn _, {_, r} ->
      {:ok, type, r} = PacketReader.read_bits(r, 4)
      {:ok, _location, r} = PacketReader.read_bits(r, 9)
      {:ok, _bag_index, r} = PacketReader.read_uint32(r)
      {:ok, object, r} = PacketReader.read_uint32(r)
      {{type, object}, r}
    end)
    |> elem(0)
  end

  defp cooldown(data) do
    {:ok, type, r} = PacketReader.read_bits(PacketReader.new(data), 3)
    {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
    {:ok, type_id, r} = PacketReader.read_uint32(r)
    {:ok, ms, _} = PacketReader.read_uint32(r)
    {type, spell4_id, type_id, ms}
  end
end
