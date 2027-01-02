defmodule BezgelorWorld.Zone.SettlerCapturedNodesTest do
  @moduledoc """
  Settler resource nodes that the world has of its own (issue 4512, player report 4987): 1,502 captured units in
  Farside, Galeras, Celestion, Algoroc, Whitevale, Deradune, Ellevar, Auroria, Wilderrun, Malgrave and The Defile. The zone gave
  a resource only for the nodes it had placed itself round the hubs' depots, so a captured one took the press, ran its
  cast and stayed, and the player got nothing.

  What the live game did, from recordings of 2014 to 2017: the cast of two seconds ends, the node turns into a light
  that flies to the player, the resource is there at once (1 to 7 of it, by the node's grade), and the place stays
  empty for more than six minutes.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{CreatureViewers, Inventory, SupplySatchel}
  alias BezgelorWorld.Zone.{Instance, PlayerPaths}

  @moduletag :database
  @moduletag timeout: 300_000

  @settler 1
  @scientist 2
  @exile 167
  @dominion 166

  # Farside's Bio-Domes (world 1421), where all three resources stand.
  @farside {4299.0, -902.5, -1378.0}
  @plating {25_542, 14_419}
  @fuel_cell {25_539, 14_418}
  @rock {25_507, 14_406}

  # Crosswind Fields in Galeras (world 51), where the player stood: `/c teleport coordinates 5930.3 -899.6 -2310.0 51`.
  @crosswind {5930.3, -899.6, -2310.0}
  @clay {25_497, 14_403}
  @uncommon_steel {25_501, 14_404}

  # Settler's Reach hub, Northern Wilds (world 426): a settler resource place (17542), with a node the zone places.
  @northern_wilds {4041.0, -728.0, -5424.0}
  @parts {25_492, 14_400}

  # Failed Craft: it does not stack.
  @filler 81_889

  # The cast takes two seconds.
  @cast_ms 2_000

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
    :ok
  end

  defp zone(world_id),
    do:
      start_zone(
        world_id: world_id,
        instance_id: 880_000 + System.unique_integer([:positive]),
        load_timeout: 120_000
      )

  # A character on `path`, standing at `position`.
  defp gatherer(zone, position, path, opts \\ []) do
    level = Keyword.get(opts, :level, 50)
    %{character: c} = player("Gath", level: level)
    client = connection()

    guid =
      enter(zone, client,
        id: c.id,
        position: position,
        character: [
          level: level,
          name: c.name,
          active_path: path,
          world_zone_id: Keyword.get(opts, :zone, 0),
          faction_id: Keyword.get(opts, :faction, @exile)
        ]
      )

    %{id: c.id, guid: guid, client: client}
  end

  # The cast a player has under way, by its server id.
  defp cast_id({world_id, instance_id}, guid) do
    eventually(
      fn ->
        state = :sys.get_state(Instance.via_tuple(world_id, instance_id))
        state.player_info[guid].caster.pending |> Map.keys() |> List.first()
      end,
      1_000
    )
  end

  defp nearest(zone, creature_id, {x, _, z} = position) do
    zone
    |> creatures_of(creature_id, position, 250.0)
    |> Enum.min_by(fn %{entity: %{position: {nx, _, nz}}} ->
      :math.pow(nx - x, 2) + :math.pow(nz - z, 2)
    end)
  end

  defp stands?(zone, node), do: Instance.get_creature(zone, node.entity.guid) != nil

  defp held(character_id, item) do
    :ok = BezgelorDb.WriteBehind.flush(character_id)

    Inventory.item_count(Inventory.load(character_id), item) +
      SupplySatchel.count(SupplySatchel.load(character_id), item)
  end

  # Press `node` and wait until it goes: how many of `item` the player has more.
  defp gather(zone, player, node, item) do
    before = held(player.id, item)
    Instance.activate_unit(zone, player.guid, node.entity.guid)

    assert eventually(fn -> not stands?(zone, node) end, @cast_ms + 5_000),
           "#{node.entity.creature_id} stays"

    eventually(fn -> held(player.id, item) > before end, 3_000)
    held(player.id, item) - before
  end

  # Press `node`, wait for longer than its cast: it stands, and the player has nothing of `item`.
  defp assert_refused(zone, player, node, item) do
    Instance.activate_unit(zone, player.guid, node.entity.guid)
    Process.sleep(@cast_ms + 1_000)
    assert stands?(zone, node), "#{node.entity.creature_id} went"
    assert held(player.id, item) == 0
  end

  defp settler_state({world_id, instance_id}),
    do: :sys.get_state(Instance.via_tuple(world_id, instance_id)).path_hooks.settler

  # Every gathered node is due to come back now.
  defp bring_back({world_id, instance_id}) do
    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      update_in(state.path_hooks.settler.respawns, fn respawns ->
        for {_at, node} <- respawns, do: {System.monotonic_time(:millisecond) - 1, node}
      end)
    end)
  end

  # In how many ms the nodes that are gone come back.
  defp back_in(zone) do
    now = System.monotonic_time(:millisecond)
    for {at, _node} <- settler_state(zone).respawns, do: at - now
  end

  test "Farside: each captured node gives its resource to a Settler, and comes back where it stood" do
    zone = zone(1421)
    settler = gatherer(zone, @farside, @settler)

    # In the Bio-Domes the rock is the hubs' first resource, the plating the second and the fuel cell the third.
    gathered =
      for {{creature_id, item}, yield} <- [{@rock, 3..7}, {@plating, 2..4}, {@fuel_cell, 1..3}] do
        node = nearest(zone, creature_id, @farside)
        count = gather(zone, settler, node, item)
        assert count in yield, "#{creature_id} gave #{count} of #{item}, not #{inspect(yield)}"
        node
      end

    # Seven minutes, not the 60 s of a placed node.
    for ms <- back_in(zone), do: assert(ms in 390_000..420_000)
    assert length(back_in(zone)) == 3

    bring_back(zone)

    for %{entity: %{creature_id: creature_id, position: position}} = node <- gathered do
      assert [again] =
               eventually(fn -> one(creatures_of(zone, creature_id, position, 0.1)) end, 5_000),
             "#{creature_id} did not come back to #{inspect(position)}"

      assert again.entity.guid != node.entity.guid
      assert again.spawn_def.entity_type == node.spawn_def.entity_type
    end

    # And it is a node again.
    {creature_id, item} = @plating
    assert gather(zone, settler, nearest(zone, creature_id, @farside), item) in 2..4
  end

  defp one([_] = list), do: list
  defp one(_), do: nil

  test "Crosswind Fields: the nodes of the report give theirs, to a Settler of their level and to nobody else" do
    zone = zone(51)
    {clay, clay_item} = @clay
    {steel, steel_item} = @uncommon_steel
    clay_node = nearest(zone, clay, @crosswind)
    steel_node = nearest(zone, steel, @crosswind)

    # Galeras' nodes ask for the Settler path and level 12 (Creature2 prerequisiteIdAnimState).
    scientist = gatherer(zone, @crosswind, @scientist)
    assert_refused(zone, scientist, clay_node, clay_item)
    beginner = gatherer(zone, @crosswind, @settler, level: 11)
    assert_refused(zone, beginner, clay_node, clay_item)

    settler = gatherer(zone, @crosswind, @settler)
    assert gather(zone, settler, clay_node, clay_item) in 2..5
    assert gather(zone, settler, steel_node, steel_item) in 1..3
  end

  # The hubs that have nodes of the zone's own making round their depots.
  defp hubs_with_placed_nodes(zone),
    do:
      for(
        {_guid, %{hub_slot: {hub_id, _}}} <- settler_state(zone).resource_nodes,
        uniq: true,
        do: hub_id
      )
      |> Enum.sort()

  # The hubs of the Settler's episode have been looked at.
  defp await_hubs(zone, hub_ids),
    do:
      assert(
        eventually(
          fn -> Enum.all?(hub_ids, &({19, &1} in settler_state(zone).spawned)) end,
          5_000
        )
      )

  test "no nodes are placed round the depots of Farside: its own are enough, also just after some were taken" do
    zone = zone(1421)
    exile = gatherer(zone, @farside, @settler, zone: 1_413)
    await_hubs(zone, [163, 228])
    assert hubs_with_placed_nodes(zone) == []

    # Of the 82 fuel cells of the Bio-Domes, 80 make a full set.
    {cell, item} = @fuel_cell
    for _ <- 1..3, do: gather(zone, exile, nearest(zone, cell, @farside), item)

    gatherer(zone, @farside, @settler, zone: 1_413, faction: @dominion)
    await_hubs(zone, [164, 231])
    assert hubs_with_placed_nodes(zone) == []
  end

  test "of the hubs of Galeras only Eastern Galeras goes without placed nodes" do
    zone = zone(51)
    gatherer(zone, @crosswind, @settler, zone: 121)
    await_hubs(zone, [21, 22, 23, 24])
    assert hubs_with_placed_nodes(zone) == [21, 22, 23]
  end

  # Northern Wilds, with the nodes the zone places for the first Settler.
  defp placed_node(zone) do
    settler = gatherer(zone, @northern_wilds, @settler, level: 5, zone: 595)
    {creature_id, _item} = @parts

    assert [node | _] =
             eventually(fn -> creatures_of(zone, creature_id, @northern_wilds, 10.0) end, 5_000)

    {settler, node}
  end

  test "a placed node is a Settler's too, and is back after a minute" do
    zone = zone(426)
    {settler, node} = placed_node(zone)
    {creature_id, item} = @parts

    # (Salvaged Machine Parts ask for the path alone.)
    assert_refused(zone, gatherer(zone, @northern_wilds, @scientist, level: 5), node, item)

    assert gather(zone, settler, node, item) in 1..2
    assert [ms] = back_in(zone)
    assert ms in 30_000..60_000
    bring_back(zone)

    assert eventually(
             fn -> creatures_of(zone, creature_id, node.entity.position, 1.0) != [] end,
             5_000
           )
  end

  test "of two Settlers whose casts end together one gets the node" do
    zone = zone(426)
    {first, node} = placed_node(zone)
    {_, item} = @parts
    second = gatherer(zone, @northern_wilds, @settler, level: 5)

    for p <- [first, second], do: Instance.activate_unit(zone, p.guid, node.entity.guid)
    assert eventually(fn -> not stands?(zone, node) end, @cast_ms + 5_000)
    Process.sleep(1_000)

    assert [0, count] = Enum.sort([held(first.id, item), held(second.id, item)])
    assert count in 1..2
    assert length(back_in(zone)) == 1
  end

  test "a cast that is broken off takes nothing" do
    zone = zone(426)
    {settler, node} = placed_node(zone)
    {_, item} = @parts

    Instance.activate_unit(zone, settler.guid, node.entity.guid)
    Instance.stop_cast(zone, settler.guid, cast_id(zone, settler.guid))
    Process.sleep(@cast_ms + 1_000)

    assert stands?(zone, node)
    assert held(settler.id, item) == 0
    assert back_in(zone) == []

    # A whole cast takes it.
    assert gather(zone, settler, node, item) in 1..2
  end

  # ServerLootGrant: the unit the light comes from, who it flies to, the light's own id, then the item.
  defp grant(data) do
    {fields, _} =
      Enum.map_reduce(1..6, PacketReader.new(data), fn _, r ->
        {:ok, n, r} = PacketReader.read_bits(r, 32)
        {n, r}
      end)

    Enum.zip([:owner, :looter, :light, :type, :item, :amount], fields) |> Map.new()
  end

  # The client flies a CollectableUnit's own model to the looter when the unit is a loot grant's owner
  # (WildStar64.exe 0x1403dab40), as long as it still has the unit.
  test "the node flies to the player as a light, and goes" do
    zone = zone(426)
    {settler, node} = placed_node(zone)
    {_, item} = @parts
    _ = collect_packets(500)
    CreatureViewers.add(node.entity.guid, settler.client)

    count = gather(zone, settler, node, item)
    packets = collect_packets(1_000)
    opcodes = Enum.map(packets, &elem(&1, 0))

    grants = for {:server_loot_grant, data} <- packets, do: grant(data)
    assert length(grants) == 1, "#{length(grants)} lights, not one: #{inspect(opcodes)}"
    [grant] = grants
    assert %{owner: owner, looter: looter, type: 0, item: ^item, amount: ^count} = grant
    assert {owner, looter} == {node.entity.guid, settler.guid}
    refute grant.light == node.entity.guid

    # The node goes once, and after its light.
    destroyed = <<node.entity.guid::little-32>>

    gone =
      for {{:server_entity_destroy, <<^destroyed::binary-4, _::binary>>}, i} <-
            Enum.with_index(packets),
          do: i

    assert [_] = gone

    assert Enum.find_index(opcodes, &(&1 == :server_loot_grant)) < hd(gone),
           "gone before its light: #{inspect(opcodes)}"
  end

  defp fill_bags(character_id, model) do
    case Inventory.create(model, @filler, 1, :loot) do
      {:ok, model} -> fill_bags(character_id, model)
      {:error, :item_inventory_full} -> {:ok, _} = Inventory.commit(model)
    end
  end

  # As loot (`Zone.Loot`): the satchel, then the bags, then the mail.
  test "with the satchel and the bags full the rest comes by mail" do
    {_, item} = @parts
    %{character: %{id: id}} = player("Full", level: 5)
    material = SupplySatchel.material_id(item)
    :ok = BezgelorDb.Tradeskills.put_satchel(id, %{material => SupplySatchel.limit() - 1})
    fill_bags(id, Inventory.load(id))

    info = %{character: %{id: id}}
    assert {^info, _packets} = PlayerPaths.give_items(info, [{item, 3}])

    assert held(id, item) == SupplySatchel.limit()

    assert [2] ==
             for(
               m <- BezgelorDb.Mail.list_all(id),
               i <- m.attachments,
               i.item_id == item,
               do: i.quantity
             )
  end
end
