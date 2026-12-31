defmodule BezgelorWorld.Quest.FieryVengeanceWorldTest do
  @moduledoc """
  "Fiery Vengeance" (4743) in Algoroc's real spawns (world 51, Grim's Lumber Mill): the Cartel
  Slaver Shacks (17397, 17398, 17399; spawns 827 to 829, area 715) have no activate spell, so
  clicking one does nothing; the objective (6553, ActivateTargetGroupChecklist on TargetGroup
  2187) is credited by using the Incendiary Grenade (item 12444, ItemSpecial spell 26663, one
  Activate effect) on them. Player reports 1417 and 2169: Accepted at 0/3, no grenade in the
  bags, no progress.

  From that state the next zone change gives the grenade, the next world entry puts it on the
  tracker, and the grenade used on each of the three shacks the world spawns achieves the quest.
  On the reports' builds every step but the tracker button passed: the item shortcut for this
  objective came with "restore item shortcuts" (PR 1684, in Release 1.2.3).
  `activation_items_test.exs` covers the same rules on units placed by the test.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 1]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.Handler.ItemUseHandler
  alias BezgelorWorld.Quest.{Abilities, MemoryStore}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @world 51
  @area 715
  @quest 4743
  @item 12_444
  @spell 26_663
  @shack_objective 6553
  @shacks [17_397, 17_398, 17_399]
  # The fire of each (`Quest.BurnedUnits`, GitHub #1595).
  @fires %{17_397 => 17_672, 17_398 => 17_673, 17_399 => 17_674}
  # Where report 1417 was filed.
  @reported {4436.0, -919.9, -3351.3}

  # The first zone a test VM loads builds the script registry (every module loaded to find the
  # scripts, about 6 s on the test machine), inside that zone's spawn load: with Algoroc's own
  # spawns that first load takes longer than a zone call waits. Built here, once, outside the zone.
  # The lookup tables a server builds as it starts (`BezgelorWorld.Application`; off in tests) are built here
  # too: the first zone change otherwise builds the challenge tables before it gives the missing item.
  setup_all do
    _ = BezgelorWorld.Script.Registry.all()
    BezgelorWorld.StartUp.run(BezgelorWorld.StartUp.tables(true))
    BezgelorWorld.Quest.Info.warm()
    BezgelorWorld.Warmup.run()
    :ok
  end

  # `@tag progress: {objectives, checklist}`: the state the quest is in as the player enters.
  setup context do
    {:ok, account} =
      Accounts.create_account(
        "fiery#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "Fiery", address: "127.0.0.1", port: 24000, type: :pve}),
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
        world_id: @world,
        world_zone_id: @area
      })

    instance_id = 940_000 + System.unique_integer([:positive])
    zone = {@world, instance_id}

    {:ok, _} =
      InstanceSupervisor.start_instance(@world, instance_id, %{id: @world, name: "Algoroc"})

    # The world's spawns load in handle_continue.
    _ = Instance.info(zone)

    # The reporters' state: Accepted, the shacks at 0/3, the grenade not in the bags.
    MemoryStore.save_quest(character.id, %{
      id: 4737,
      state: 3,
      flags: 0,
      objectives: [],
      reset: nil
    })

    MemoryStore.save_quest(character.id, %{
      id: @quest,
      state: 1,
      flags: 0,
      objectives: elem(context[:progress] || {[0, 0, 0, 0], %{}}, 0),
      checklist: elem(context[:progress] || {[0, 0, 0, 0], %{}}, 1),
      reset: nil
    })

    on_exit(fn ->
      InstanceSupervisor.stop_instance(@world, instance_id)
      MemoryStore.reset(character.id)
    end)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 13,
      position: @reported,
      rotation: {0.0, 0.0, 0.0},
      health: 5_000,
      max_health: 5_000
    }

    char = %{id: character.id, class: 1, race: 1, level: 13, total_xp: 0, faction_id: 167}
    :ok = Instance.enter(zone, entity, char, connection())

    state = %{
      session_data: %{
        character_id: character.id,
        world_id: @world,
        instance_id: instance_id,
        entity_guid: guid
      }
    }

    {:ok, character: character, zone: zone, guid: guid, state: state}
  end

  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp bag_items(character_id), do: BezgelorDb.Inventory.get_items(character_id, :bag)

  defp item_count(character_id, item_id) do
    for i <- bag_items(character_id),
        i.item_id == item_id,
        reduce: 0,
        do: (acc -> acc + i.quantity)
  end

  defp quest(character_id), do: get_in(MemoryStore.dump(character_id), [:quests, @quest])

  defp shacks(zone) do
    zone
    |> Instance.creatures_in_range(@reported, 200.0, true)
    |> Enum.filter(&(&1.entity.creature_id in @shacks))
  end

  defp fires(zone) do
    for c <- Instance.creatures_in_range(zone, @reported, 200.0, true),
        c.entity.creature_id in Map.values(@fires),
        into: %{},
        do: {c.entity.creature_id, c.entity.guid}
  end

  # The guids of the units the player's client was sent so far.
  defp created(guids \\ []) do
    receive do
      {:sent, :server_entity_create, <<guid::little-32, _::binary>>} -> created([guid | guids])
    after
      0 -> guids
    end
  end

  # ClientItemUse: CastingId, Location (bags), TargetUnitId, no target location, position.
  defp use_item(state, slot, target, {x, y, z}) do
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
    |> ItemUseHandler.handle(state)
  end

  # Walk up to the shack and throw the grenade; the spell's 2 s cooldown refuses a throw right
  # after the last one, so throw again until the objective counts it (a player waits it out).
  defp burn(ctx, shack, done, tries \\ 6) do
    {x, y, z} = shack.entity.position
    near = {x + 4.0, y, z}
    Instance.player_moved(ctx.zone, ctx.guid, near, {0.0, 0.0, 0.0})
    %{slot: slot} = Enum.find(bag_items(ctx.character.id), &(&1.item_id == @item))
    use_item(ctx.state, slot, shack.entity.guid, near)

    deadline = System.monotonic_time(:millisecond) + 1_000

    cond do
      poll(fn -> done.(quest(ctx.character.id)) end, deadline) -> :ok
      tries > 1 -> burn(ctx, shack, done, tries - 1)
      true -> flunk("the grenade never credited shack #{shack.entity.creature_id}")
    end
  end

  defp poll(fun, deadline) do
    cond do
      fun.() -> true
      System.monotonic_time(:millisecond) > deadline -> false
      true -> Process.sleep(50) && poll(fun, deadline)
    end
  end

  defp decode_shortcut(payload) do
    {:ok, spell, reader} = PacketReader.read_bits(PacketReader.new(payload), 18)
    {:ok, reason, reader} = PacketReader.read_bits(reader, 3)
    {:ok, source, reader} = PacketReader.read_uint32(reader)
    {:ok, add, _reader} = PacketReader.read_bits(reader, 1)
    {spell, reason, source, add == 1}
  end

  test "an Accepted quest without its grenade gets it at the zone change, and burning the three shacks achieves it",
       ctx do
    %{character: character, zone: zone, guid: guid} = ctx
    assert item_count(character.id, @item) == 0

    Instance.zone_entered(zone, guid, @area)
    wait_until(fn -> item_count(character.id, @item) == 1 end)
    assert item_count(character.id, @item) == 1

    # The quest log the next world entry loads puts the grenade on the tracker for the shacks.
    {log, []} = PlayerQuests.load(%{id: character.id}, [])

    assert Enum.map(Abilities.entry_packets(log), fn {_, data} -> decode_shortcut(data) end) ==
             [{@spell, 2, @shack_objective, true}]

    # The world spawns the three shacks the objective names, one checklist bit each.
    found = shacks(zone)
    assert found |> Enum.map(& &1.entity.creature_id) |> Enum.sort() == @shacks

    assert found |> Enum.map(&(&1.spawn_def[:quest_checklist_idx] || 0)) |> Enum.sort() == [
             0,
             1,
             2
           ]

    fires = fires(zone)

    for {shack, n} <- Enum.with_index(found, 1) do
      _ = created()
      burn(ctx, shack, fn q -> q && hd(q.objectives) >= n end)
      # Its own fire comes into view, and the shack does not go.
      fire = fires[@fires[shack.entity.creature_id]]
      wait_until(fn -> fire in created() end)
      refute_received {:sent, :server_entity_destroy, _}
    end

    assert %{state: 2, objectives: [3 | _]} = quest(character.id)
  end

  # The record of the use ends after some minutes; the shack still burns.
  @tag progress: {[1, 1, 0, 0], %{0 => 0b001}}
  test "a grenade at a shack that burns already does not count again", ctx do
    Instance.zone_entered(ctx.zone, ctx.guid, @area)
    wait_until(fn -> item_count(ctx.character.id, @item) == 1 end)
    [burned, other | _] = Enum.sort_by(shacks(ctx.zone), & &1.spawn_def.quest_checklist_idx)

    {x, y, z} = burned.entity.position
    Instance.player_moved(ctx.zone, ctx.guid, {x + 4.0, y, z}, {0.0, 0.0, 0.0})
    %{slot: slot} = Enum.find(bag_items(ctx.character.id), &(&1.item_id == @item))
    use_item(ctx.state, slot, burned.entity.guid, {x + 4.0, y, z})
    assert_receive {:sent, :server_spell_go, _}, 5_000

    refute poll(
             fn -> hd(quest(ctx.character.id).objectives) > 1 end,
             System.monotonic_time(:millisecond) + 1_500
           )

    burn(ctx, other, fn q -> hd(q.objectives) == 2 end)
    assert %{objectives: [2, 1, 1, 0]} = quest(ctx.character.id)
  end
end
