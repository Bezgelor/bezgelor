defmodule BezgelorWorld.Quest.SatchelCollectTest do
  @moduledoc """
  CollectItem (4) objectives that ask for a crafting material count the supply satchel as well as
  the bags: gathered and looted materials go to the satchel. In a zone instance with a real
  inventory (database): the mining work order 9058 asks for 5 Iron Chunks (81821). The turn-in
  takes them from the bags first and the rest from the satchel; abandoning takes nothing from
  the satchel.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{Inventory, SupplySatchel}
  alias BezgelorWorld.Quest.{MemoryStore, Relations}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @quest 9058
  @ore 81_821
  @pos {1000.0, -800.0, 1000.0}

  setup do
    {_account, character} = account_with_character()
    world_id = 980_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(character.id)
    end)

    # Talk and equip done; "collect 5 Iron Chunks" is the third objective.
    MemoryStore.save_quest(character.id, %{id: @quest, state: 1, flags: 2, objectives: [1, 1, 0], reset: nil})

    zone = {world_id, 1}

    player = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: 10,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    char = %{id: character.id, class: 1, race: 1, level: 10, total_xp: 0, faction_id: 167}
    :ok = Instance.enter(zone, player, char, connection())

    {:ok, cid: character.id, zone: zone, guid: player.guid}
  end

  defp connection do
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

  defp objective_update do
    assert_receive {:sent, :server_quest_objective_update, data}, 2_000
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, completed, _} = PacketReader.read_uint32(r)
    {quest_id, index, completed}
  end

  defp satchel!(cid, n) do
    satchel = SupplySatchel.load(cid)
    {satchel2, ^n, 0} = SupplySatchel.add(satchel, @ore, n)
    SupplySatchel.save(cid, satchel, satchel2)
  end

  defp bags!(cid, n) do
    {:ok, model} = Inventory.create(Inventory.load(cid), @ore, n, :loot)
    {:ok, _} = Inventory.commit(model)
  end

  defp in_satchel(cid), do: SupplySatchel.count(SupplySatchel.load(cid), @ore)
  defp in_bags(cid), do: Inventory.item_count(Inventory.load(cid), @ore)

  defp turn_in(zone, guid) do
    [receiver | _] = Relations.receivers(@quest)
    {:ok, unit} = Instance.spawn_creature(zone, 1, @pos)
    :ok = Instance.update_creature(zone, unit, fn c -> %{c | entity: %{c.entity | creature_id: receiver}} end)
    Instance.quest_complete(zone, guid, @quest, 0, false)
    handled(zone)
    assert_receive {:sent, :server_quest_state_change, _}, 3_000
  end

  # The zone takes the items while it handles the turn-in, and answers this call after that. A fixed wait was too
  # short for the first turn-in of a run: it builds a table (`Quest.StarterItems`) that a server builds at its start.
  defp handled(zone), do: _ = Instance.info(zone)

  test "materials in the satchel count, and the turn-in takes them", %{cid: cid, zone: zone, guid: guid} do
    satchel!(cid, 7)
    Instance.items_changed(zone, guid, [@ore])
    assert {@quest, 2, 5} = objective_update()

    turn_in(zone, guid)
    assert MemoryStore.dump(cid).quests[@quest].state == 3
    assert in_satchel(cid) == 2
  end

  test "bags and satchel add up; the turn-in takes the bags first, then the satchel", %{cid: cid, zone: zone, guid: guid} do
    bags!(cid, 2)
    satchel!(cid, 4)
    Instance.items_changed(zone, guid, [@ore])
    assert {@quest, 2, 5} = objective_update()

    turn_in(zone, guid)
    assert in_bags(cid) == 0
    assert in_satchel(cid) == 1
  end

  test "abandoning takes nothing from the satchel", %{cid: cid, zone: zone, guid: guid} do
    satchel!(cid, 3)
    Instance.items_changed(zone, guid, [@ore])
    assert {@quest, 2, 3} = objective_update()

    Instance.quest_abandon(zone, guid, @quest)
    handled(zone)
    assert_receive {:sent, :server_quest_state_change, _}, 2_000
    assert in_satchel(cid) == 3
  end
end
