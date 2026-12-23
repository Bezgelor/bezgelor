defmodule BezgelorWorld.Quest.ActivationItemsTest do
  @moduledoc """
  Quest-gated items nothing supplies, end to end with real data: "Fiery Vengeance" (4743,
  level 11) asks to burn three Cartel Slaver Shacks (objective 6553, ActivateTargetGroupChecklist,
  TargetGroup 2187 = creatures 17397/17398/17399). The shacks have no activate spell; the quest
  text names the incendiary grenade, item 12444, whose Item2 `quest2IdActivationRequired` is 4743
  and whose ItemSpecial casts spell 26663 with one Activate effect. Nothing else hands the item
  out, so accepting the quest gives it (a design, docs/design/designed-values.md, Quests).

  Using the item on a shack (ClientItemUse with the unit as the target) credits the objective; the
  same shack doesn't count twice; three shacks achieve the quest. A second accept doesn't stack a
  second grenade. A quest Accepted without its grenade (taken with the bags full) gets it at the next
  bag change that leaves room, or the next zone change.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 1]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Handler.ItemUseHandler
  alias BezgelorWorld.Handler.QuestHandler.CastObjectiveAbility
  alias BezgelorWorld.{CreatureViewers, Inventory}
  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @quest 4743
  @item 12_444
  @spell 26_663
  @shack_objective 6553
  @giver 17_402
  # An item with no use spell and no quest: a filler for the bags.
  @filler 17_581
  @shacks [17_397, 17_398, 17_399]

  @pos {1000.0, -800.0, 1000.0}

  @railgun_quest 3769
  @railgun_objective 4849
  @railgun_spell 24_501
  @railguns [6938, 12_639]
  @railgun_pos {3602.639, -1063.119, -4101.916}
  @railgun_target 20_795
  @railgun_target_pos {3601.139, -1063.119, -4101.916}

  # "Weapons of War": its beam casts the Railgun's spell, and an Analyst is a target of both quests.
  @beam_quest 4951
  @beam_objective 7009
  @beam_item 12_635

  @laser_quest 4982
  @laser_objective 7091
  @laser_item 12_689
  @laser_spell 27_724
  @laser_pos {4654.109, -1010.044, -3696.472}
  @laser_target 19_308
  @laser_target_pos {4652.609, -1010.044, -3696.472}

  setup_all do
    # The lookup tables a server builds as it starts (`BezgelorWorld.Application`). The tests run without them
    # (`config :bezgelor_world, warmup: false`), and run alone the first zone change then built the challenge tables in
    # the zone (several reads of every creature) before it gave the missing item, longer than the 2 s waited for it.
    BezgelorWorld.StartUp.run(BezgelorWorld.StartUp.tables(true))
    Info.warm()
    BezgelorWorld.Warmup.run()
    :ok
  end

  setup context do
    if context[:entry_shortcut], do: :ok, else: setup_player(context[:native_item])
  end

  defp setup_player(native_item) do
    {:ok, account} =
      Accounts.create_account(
        "activation#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "Activation",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Burner#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 51,
        world_zone_id: 1
      })

    unique = 930_000 + System.unique_integer([:positive])

    {world_id, instance_id, pos, level, health} =
      case native_item do
        {_, _, _, pos} -> {51, unique, pos, 24, 100_000}
        nil -> {unique, 1, @pos, 11, 600}
      end

    zone = {world_id, instance_id}

    {:ok, _} =
      InstanceSupervisor.start_instance(world_id, instance_id, %{id: world_id, name: "Test"})

    # The quest's accept prerequisite (7467) is an OR of quest 4737's states: completed satisfies it.
    MemoryStore.save_quest(character.id, %{
      id: 4737,
      state: 3,
      flags: 0,
      objectives: [],
      reset: nil
    })

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, instance_id)
      MemoryStore.reset(character.id)
    end)

    if native_item do
      {quest_id, objective_id, item_id, _pos} = native_item
      {:ok, info} = Info.get(quest_id)
      {entry, _index, _maximum} = open_objective(info, objective_id)
      MemoryStore.save_quest(character.id, entry)
      {:ok, model} = Inventory.create(Inventory.load(character.id), item_id, 1, :quest)
      {:ok, _packets} = Inventory.commit(model)
    end

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: level,
      position: pos,
      rotation: {0.0, 0.0, 0.0},
      health: health,
      max_health: health
    }

    char = %{id: character.id, class: 1, race: 1, level: level, total_xp: 0, faction_id: 167}
    connection = fake_connection()
    :ok = Instance.enter(zone, entity, char, connection)

    state = %{
      session_data: %{
        character_id: character.id,
        world_id: world_id,
        instance_id: instance_id,
        entity_guid: guid
      }
    }

    {:ok, character: character, state: state, zone: zone, guid: guid, connection: connection}
  end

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

  defp offset({x, y, z}, n), do: {x + n * 2.0, y, z}

  defp spawn_creature(zone, creature_id, position, faction \\ 171, checklist_idx \\ 0) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: 1000}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{
          faction1: faction,
          faction2: faction,
          entity_type: 0,
          quest_checklist_idx: checklist_idx
        })
        |> Map.put(:spawn_position, position)
      end)

    guid
  end

  # Puts items with no use spell and no quest into the bags until they are full.
  defp fill_bags(character_id, model \\ nil) do
    model = model || Inventory.load(character_id)

    case Inventory.create(model, @filler, 1, :loot) do
      {:ok, model} -> fill_bags(character_id, model)
      {:error, :item_inventory_full} -> {:ok, _} = Inventory.commit(model)
    end
  end

  defp bag_items(character_id), do: BezgelorDb.Inventory.get_items(character_id, :bag)

  defp item_count(character_id, item_id) do
    for i <- bag_items(character_id),
        i.item_id == item_id,
        reduce: 0,
        do: (acc -> acc + i.quantity)
  end

  defp objective(character_id, index) do
    case MemoryStore.dump(character_id).quests[@quest] do
      %{objectives: objectives} -> Enum.at(objectives, index, 0)
      _ -> nil
    end
  end

  # ClientItemUse: CastingId, Location (bags), TargetUnitId, no target location, position.
  defp use_item(state, slot, target, {x, y, z} \\ {0.0, 0.0, 0.0}) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_bits(1, 9)
      |> PacketWriter.write_uint32(slot)
      |> PacketWriter.write_uint32(target)
      |> PacketWriter.write_bits(0, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_float32(x)
      |> PacketWriter.write_float32(y)
      |> PacketWriter.write_float32(z)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    ItemUseHandler.handle(payload, state)
  end

  defp cast_shortcut(state, cast_id, target) do
    CastObjectiveAbility.handle(Wire.cast_objective_ability(cast_id, @spell, target, @pos), state)
  end

  defp decode_shortcut(payload) do
    {:ok, spell, reader} = PacketReader.read_bits(PacketReader.new(payload), 18)
    {:ok, reason, reader} = PacketReader.read_bits(reader, 3)
    {:ok, source, reader} = PacketReader.read_uint32(reader)
    {:ok, add, _reader} = PacketReader.read_bits(reader, 1)
    {spell, reason, source, add == 1}
  end

  defp use_on(state, character_id, creature_guid) do
    %{slot: slot} = Enum.find(bag_items(character_id), &(&1.item_id == @item))
    use_item(state, slot, creature_guid)
  end

  # The grenade's spell has a cooldown and a cast still going refuses the next press:
  # press it again until it lands (a player waits the cooldown out).
  # A press right after the previous cast is refused (the spell's cooldown, or a cast
  # still going): a player waits it out, so press it again until it lands.
  defp use_until(state, character_id, creature_guid, fun, tries \\ 5) do
    use_on(state, character_id, creature_guid)
    gave = poll_until(fun, 1_000)

    cond do
      gave -> :ok
      tries > 1 -> use_until(state, character_id, creature_guid, fun, tries - 1)
      true -> flunk("the item never credited the objective at #{inspect(creature_guid)}")
    end
  end

  # Press the item until the server runs its spell (ServerSpellGo), so a press the cooldown
  # refused isn't mistaken for one that landed.
  defp use_confirmed(state, character_id, creature_guid, tries \\ 5) do
    use_on(state, character_id, creature_guid)

    receive do
      {:sent, :server_spell_go, _} -> :ok
    after
      700 ->
        if tries > 1 do
          use_confirmed(state, character_id, creature_guid, tries - 1)
        else
          flunk("the item never cast on #{inspect(creature_guid)}")
        end
    end
  end

  defp poll_until(fun, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    poll(fun, deadline)
  end

  defp poll(fun, deadline) do
    cond do
      fun.() -> true
      System.monotonic_time(:millisecond) > deadline -> false
      true -> Process.sleep(50) && poll(fun, deadline)
    end
  end

  test "accepting the quest gives the grenade, and its use on three shacks achieves the quest", %{
    character: character,
    state: state,
    zone: zone,
    guid: guid
  } do
    # The data the rule rests on.
    {:ok, info} = Info.get(@quest)
    assert Info.activation_items(info) == [@item]
    assert BezgelorData.Store.item_quest_activation_required(@item) == @quest
    assert %{spell4IdOnActivate: @spell} = BezgelorData.Store.get_item_special(@item)

    # The bot's plan for the checklist objective uses the item on the shacks, since none
    # of them can be activated.
    objective = Enum.find(info.objectives, &(&1.type == 14))
    assert BezgelorWorld.DayOne.Knowledge.plan(objective) == {:use_item, @item, @shacks}

    # A giver in view; accepting a second time is refused, so nothing stacks.
    spawn_creature(zone, @giver, offset(@pos, 1))
    Instance.quest_accept(zone, guid, @quest)
    wait_until(fn -> item_count(character.id, @item) == 1 end)
    assert item_count(character.id, @item) == 1

    # One grenade per accept, however many times the offer is taken.
    Instance.quest_accept(zone, guid, @quest)
    Process.sleep(300)
    assert item_count(character.id, @item) == 1

    shacks =
      for {creature_id, n} <- Enum.with_index(@shacks, 1),
          do: spawn_creature(zone, creature_id, offset(@pos, n), 171, n - 1)

    # The first shack: the grenade credits objective 0.
    use_on(state, character.id, Enum.at(shacks, 0))
    wait_until(fn -> objective(character.id, 0) == 1 end)
    assert objective(character.id, 0) == 1

    # The same shack again: the spell runs, but there is no second credit (the unit is
    # spent for the player).
    use_confirmed(state, character.id, Enum.at(shacks, 0))
    Process.sleep(500)
    assert objective(character.id, 0) == 1

    # The other two shacks complete the objective, and the quest.
    for index <- [1, 2] do
      use_until(state, character.id, Enum.at(shacks, index), fn ->
        objective(character.id, 0) >= index + 1
      end)
    end

    assert objective(character.id, 0) == 3
    assert MemoryStore.dump(character.id).quests[@quest].state == 2
    # The grenade is a quest clicky: using it costs nothing.
    assert item_count(character.id, @item) == 1
  end

  test "the grenade reports its hit, and the burned shack stays in view", %{
    character: character,
    state: state,
    zone: zone,
    guid: guid,
    connection: connection
  } do
    spawn_creature(zone, @giver, offset(@pos, 1))
    Instance.quest_accept(zone, guid, @quest)
    wait_until(fn -> item_count(character.id, @item) == 1 end)

    shack = spawn_creature(zone, 17_398, offset(@pos, 2))
    CreatureViewers.add(shack, connection)
    on_exit(fn -> CreatureViewers.remove(shack, connection) end)

    use_on(state, character.id, shack)
    wait_until(fn -> objective(character.id, 0) == 1 end)

    assert_receive {:sent, :server_spell_go, payload}

    assert [%{unit_id: ^shack, flags: flags, effects: [%{spell4_effect_id: 43_805}]}] =
             SpellPacketDecode.go(payload).targets

    assert Bitwise.band(flags, 0x04) == 0x04

    # It burns on (`Quest.BurnedUnits`): in a retail recording each shack stands to the hand-in and after (#1595).
    refute_receive {:sent, :server_entity_destroy, <<^shack::little-32, _::binary>>}, 3_000
  end

  test "the grenade's shortcut on the quest tracker names the shack it is pressed at, for the client flies it there", %{
    character: character,
    state: state,
    zone: zone,
    guid: guid
  } do
    spawn_creature(zone, @giver, offset(@pos, 1))
    Instance.quest_accept(zone, guid, @quest)
    wait_until(fn -> item_count(character.id, @item) == 1 end)
    shack = spawn_creature(zone, 17_398, offset(@pos, 2))

    cast_shortcut(state, 31, shack)
    assert_receive {:sent, :server_spell_confirm_cast, payload}, 5_000
    assert %{client_cast_id: 31, primary_target_id: ^shack} = SpellPacketDecode.confirm(payload)
  end

  test "a quest whose supplied item the bags cannot hold is refused, and nothing is accepted", %{
    character: character,
    zone: zone,
    guid: guid
  } do
    spawn_creature(zone, @giver, offset(@pos, 1))
    fill_bags(character.id)

    Instance.quest_accept(zone, guid, @quest)
    Process.sleep(300)

    assert item_count(character.id, @item) == 0
    refute MemoryStore.dump(character.id) |> get_in([:quests, @quest])
  end

  # Takes `count` of `item_id` out of the bags behind the zone's back (no items_changed).
  defp take_from_bags(character_id, item_id, count) do
    model = Inventory.load(character_id)
    {:ok, _} = model |> Inventory.remove_count(item_id, count, :quest) |> Inventory.commit()
  end

  defp quest_state(character_id), do: get_in(MemoryStore.dump(character_id), [:quests, @quest, :state])

  test "the tracker hotkey uses the bag grenade only for an open quest objective", %{
    character: character,
    state: state,
    zone: zone,
    guid: guid
  } do
    spawn_creature(zone, @giver, offset(@pos, 1))
    shack = spawn_creature(zone, hd(@shacks), offset(@pos, 2))

    # Owning the item alone does not authorize its quest shortcut.
    assert {:ok, model} = Inventory.create(Inventory.load(character.id), @item, 1, :quest)
    assert {:ok, _} = Inventory.commit(model)
    assert {:ok, ^state} = cast_shortcut(state, 21, shack)
    refute_receive {:sent, :server_spell_confirm_cast, _}

    Instance.quest_accept(zone, guid, @quest)
    assert_receive {:sent, :server_quest_spell_shortcut, add}, 2_000
    assert decode_shortcut(add) == {@spell, 2, @shack_objective, true}

    # Stale shortcut: remove the bag item without notifying the zone to resupply it.
    take_from_bags(character.id, @item, 1)
    assert item_count(character.id, @item) == 0
    assert {:ok, ^state} = cast_shortcut(state, 22, shack)
    assert_receive {:sent, :server_spell_cast_result, result}, 2_000
    assert {:ok, 22, reader} = PacketReader.read_uint32(PacketReader.new(result))
    assert {:ok, @spell, reader} = PacketReader.read_bits(reader, 18)
    assert {:ok, 0x04, _reader} = PacketReader.read_bits(reader, 9)
    assert objective(character.id, 0) == 0

    Instance.items_changed(zone, guid, :all)
    wait_until(fn -> item_count(character.id, @item) == 1 end)
    assert {:ok, ^state} = cast_shortcut(state, 23, shack)
    wait_until(fn -> objective(character.id, 0) == 1 end)
    assert objective(character.id, 0) == 1
    assert item_count(character.id, @item) == 1

    Instance.quest_abandon(zone, guid, @quest)
    assert_receive {:sent, :server_quest_spell_shortcut, remove}, 2_000
    assert decode_shortcut(remove) == {@spell, 2, @shack_objective, false}
  end

  for {quest_id, objective_id, item_ids} <- [
        {@quest, @shack_objective, [@item]},
        {@laser_quest, @laser_objective, [@laser_item]},
        {4944, 7038, [12_573]},
        {@beam_quest, @beam_objective, [@beam_item]},
        {@railgun_quest, @railgun_objective, @railguns},
        {4771, 6603, [12_452]},
        {4748, 6589, [12_448]},
        {4766, 6606, [12_464]},
        {4663, 6434, [12_397]},
        {3907, 5205, [7142]}
      ] do
    @tag :entry_shortcut
    test "world entry offers the item shortcut for quest #{quest_id} only while the objective is open" do
      assert_entry_shortcut(unquote(quest_id), unquote(objective_id), unquote(item_ids))
    end
  end

  for {item_id, route} <- [{6938, :bag}, {12_639, :bag}, {12_639, :hotkey}] do
    @tag native_item: {@railgun_quest, @railgun_objective, item_id, @railgun_pos}
    test "railgun #{item_id} using #{route} gives exactly one credit for one Analyst", ctx do
      assert_railgun_credit(ctx, unquote(item_id), unquote(route))
    end
  end

  for route <- [:bag, :hotkey] do
    @tag native_item: {@beam_quest, @beam_objective, @beam_item, @railgun_pos}
    test "Reverse Polarity Beam using #{route} gives exactly one credit for one Analyst", ctx do
      assert_analyst_credit(ctx, [@beam_item], @beam_quest, @beam_objective, unquote(route))
    end
  end

  @tag :entry_shortcut
  test "with both quests of the shared spell open, the key uses either quest's item, the railgun first" do
    entries =
      for {quest_id, objective_id} <- [
            {@beam_quest, @beam_objective},
            {@railgun_quest, @railgun_objective}
          ] do
        {:ok, info} = Info.get(quest_id)
        {entry, _index, _maximum} = open_objective(info, objective_id)
        entry
      end

    log = QuestLog.new(entries)
    assert Abilities.cast_source(log, @railgun_spell) == {:item, @railguns ++ [@beam_item]}
  end

  for route <- [:bag, :hotkey] do
    @tag native_item: {@laser_quest, @laser_objective, @laser_item, @laser_pos}
    test "Targeting Laser using #{route} gives exactly one credit for one Repair Construct",
         ctx do
      assert_laser_credit(ctx, unquote(route))
    end
  end

  defp assert_railgun_credit(ctx, item_id, route) do
    assert [%{item_id: ^item_id}] =
             Enum.filter(bag_items(ctx.character.id), &(&1.item_id in @railguns))

    assert_analyst_credit(ctx, @railguns, @railgun_quest, @railgun_objective, route)
  end

  defp assert_analyst_credit(ctx, item_ids, quest_id, objective_id, route) do
    %{character: character, zone: zone} = ctx
    assert [%{slot: slot}] = Enum.filter(bag_items(character.id), &(&1.item_id in item_ids))

    target = native_target(zone, @railgun_target_pos, @railgun_target)
    cast_id = begin_item_cast(ctx, route, slot, @railgun_spell, target, @railgun_pos)

    # Credit can arrive after SpellGo. Finish waits for the cast's effects and child casts.
    assert_receive {:sent, :server_spell_finish, <<^cast_id::little-32>>}, 12_000
    {:ok, info} = Info.get(quest_id)
    {_entry, index, _maximum} = open_objective(info, objective_id)
    assert Enum.at(MemoryStore.dump(character.id).quests[quest_id].objectives, index) == 1
  end

  defp assert_laser_credit(%{character: character, zone: zone} = ctx, route) do
    assert %{slot: slot} = Enum.find(bag_items(character.id), &(&1.item_id == @laser_item))
    target = native_target(zone, @laser_target_pos, @laser_target)
    cast_id = begin_item_cast(ctx, route, slot, @laser_spell, target, @laser_pos)

    # Painting the target has a cast and a channel. Count only after the full cast settles.
    assert_receive {:sent, :server_spell_finish, <<^cast_id::little-32>>}, 20_000
    {:ok, info} = Info.get(@laser_quest)
    {_entry, index, _maximum} = open_objective(info, @laser_objective)
    quest = MemoryStore.dump(character.id).quests[@laser_quest]
    assert Enum.at(quest.objectives, index) == 1
    assert [{@laser_objective, {@laser_target, _spawn_life}, _used_at}] = quest.used_units
  end

  defp native_target(zone, position, creature_id) do
    assert %{entity: %{guid: guid}} =
             Enum.find(Instance.creatures_in_range(zone, position, 1.0), fn creature ->
               creature.entity.creature_id == creature_id
             end)

    guid
  end

  defp begin_item_cast(%{state: state, guid: guid}, :bag, slot, spell, target, position) do
    assert {:ok, _} = use_item(state, slot, target, position)
    assert_receive {:sent, :server_spell_start, data}, 2_000

    assert %{server_unique_id: id, spell4_id: ^spell, caster_id: ^guid} =
             SpellPacketDecode.start(data)

    id
  end

  defp begin_item_cast(%{state: state}, :hotkey, _slot, spell, target, position) do
    payload = Wire.cast_objective_ability(23, spell, target, position)
    assert {:ok, ^state} = CastObjectiveAbility.handle(payload, state)
    assert_receive {:sent, :server_spell_confirm_cast, data}, 2_000
    assert %{client_cast_id: 23, server_unique_id: id} = SpellPacketDecode.confirm(data)
    id
  end

  defp assert_entry_shortcut(quest_id, objective_id, item_ids) do
    assert {:ok, info} = Info.get(quest_id)
    granted = Info.activation_items(info) ++ Enum.map(Info.pushed_items(info), &elem(&1, 0))

    spells =
      Enum.map(item_ids, fn item_id ->
        assert item_id in granted
        assert %{spell4IdOnActivate: spell} = BezgelorData.Store.get_item_special(item_id)
        spell
      end)

    assert [spell] = Enum.uniq(spells)
    {entry, index, maximum} = open_objective(info, objective_id)
    assert entry_shortcuts(entry, spell) == [{spell, 2, objective_id, true}]
    assert Abilities.cast_source(QuestLog.new([entry]), spell) == {:item, item_ids}

    finished = %{entry | objectives: List.replace_at(entry.objectives, index, maximum)}
    assert entry_shortcuts(finished, spell) == []
    assert Abilities.cast_source(QuestLog.new([finished]), spell) == nil
  end

  defp open_objective(info, objective_id) do
    # Earlier objectives are complete so this one is open even if sequential.
    {earlier, [objective | later]} = Enum.split_while(info.objectives, &(&1.id != objective_id))

    entry = %{
      id: info.id,
      state: QuestLog.state(:accepted),
      flags: QuestLog.tracked_flag(),
      objectives: Enum.map(earlier, &Info.max_progress/1) ++ List.duplicate(0, length(later) + 1)
    }

    {entry, length(earlier), Info.max_progress(objective)}
  end

  defp entry_shortcuts(quest, spell) do
    for {:server_quest_spell_shortcut, data} <- Abilities.entry_packets(QuestLog.new([quest])),
        {^spell, _, _, _} = shortcut <- [decode_shortcut(data)],
        do: shortcut
  end

  test "a quest taken without its supplied item gets it once the bags have room, and at a zone change", %{
    character: character,
    zone: zone,
    guid: guid
  } do
    # The state the 2026-10-17 Exile spellslinger run left "Fiery Vengeance" in: Accepted with the
    # bags full, so the grenade was never given (the tester command takes the quest without the
    # accept's bag check, as accepts did before it).
    fill_bags(character.id)
    assert {:ok, {:added, @quest, _}} = Instance.quest_command(zone, guid, {:add, @quest})
    wait_until(fn -> quest_state(character.id) == 1 end)
    assert item_count(character.id, @item) == 0

    # A bag change while the bags are still full gives nothing and says nothing.
    Process.sleep(200)
    flush_sent()
    Instance.items_changed(zone, guid, :all)
    Process.sleep(300)
    assert item_count(character.id, @item) == 0
    refute_received {:sent, :server_item_error, _}

    # A slot freed (an item sold or destroyed): the grenade arrives.
    take_from_bags(character.id, @filler, 1)
    Instance.items_changed(zone, guid, :all)
    wait_until(fn -> item_count(character.id, @item) == 1 end)
    assert item_count(character.id, @item) == 1

    # Only one, however often the bags change.
    Instance.items_changed(zone, guid, :all)
    Process.sleep(300)
    assert item_count(character.id, @item) == 1

    # Gone without a bag message (a log loaded without it): the next zone change gives it again.
    take_from_bags(character.id, @item, 1)
    assert item_count(character.id, @item) == 0
    Instance.zone_entered(zone, guid, 455)
    wait_until(fn -> item_count(character.id, @item) == 1 end)
    assert item_count(character.id, @item) == 1

    # Abandoned, the quest takes it back and nothing gives it again.
    Instance.quest_abandon(zone, guid, @quest)
    wait_until(fn -> item_count(character.id, @item) == 0 end)
    Instance.items_changed(zone, guid, :all)
    Instance.zone_entered(zone, guid, 455)
    Process.sleep(300)
    assert item_count(character.id, @item) == 0
  end

  defp flush_sent do
    receive do
      {:sent, _, _} -> flush_sent()
    after
      0 -> :ok
    end
  end

  test "every item the Exile day-one runs found missing is one the accept supplies" do
    # The quest_item_missing blockers of the Exile runs (2026-10-17 to 2026-10-23): none of these
    # quests pushes an item (Quest2 pushed_itemId*), no creature drops one, and each item is a
    # quest-gated clicky the accept supplies, so a quest left without it was one accepted with the
    # bags full, which `items_changed/2` and a zone change now mend.
    for {quest, items} <- [
          {4951, [12_635]},
          {3769, [6938, 12_639]},
          {4771, [12_452]},
          {4743, [12_444]},
          {4982, [12_689]},
          {4944, [12_573]}
        ] do
      {:ok, info} = Info.get(quest)
      assert Info.pushed_items(info) == [], "quest #{quest} pushes an item"
      assert Info.activation_items(info) == items, "quest #{quest}"
    end
  end

  test "an item the quest pushes or a CollectItem objective asks for is not supplied" do
    # Pushed on accept by quest 2018: never supplied.
    assert BezgelorData.Store.quest_activation_items(2018) == []
    # A CollectItem objective's item (6252 for quest 3252): never supplied either.
    assert BezgelorData.Store.quest_activation_items(3252) == []
  end
end
