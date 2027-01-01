defmodule BezgelorWorld.Tradeskills.ArchiveTreesTest do
  @moduledoc """
  The trees of the four worlds that are placed from the archive (creature_spawns_jabbithole.json). The client draws such a
  tree only when it is told its health, and the archive has none: the trees could be used and not seen. Their rows carry the
  health and level the captured trees of their kind have, as every captured node does (`NodeHealthTest`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Tradeskills
  alias BezgelorWorld.Zone.{Creatures, Harvest}

  @moduletag :capture_log
  @moduletag timeout: 300_000

  @farside 1421
  @survivalist 15
  @logicwood 29_536
  # the Laser Chainsaw of tier 3, the tier of a Logicwood Tree
  @chainsaw 22_159
  @tier_3_xp 4_500

  # world => {tree, how many, health, level}
  @trees %{
    @farside => {@logicwood, 57, 17_839, 30},
    1658 => {24_861, 15, 1_992, 8},
    2979 => {29_506, 10, 1_992, 8},
    2997 => {29_548, 44, 28_452, 42}
  }

  for world <- Map.keys(@trees) do
    test "world #{world}: the client is told the health, the maximum and the level of each tree" do
      world = unquote(world)
      {tree, count, health, level} = @trees[world]
      state = %{zone_creatures: Creatures.new(world)}
      {:ok, defs, _designed} = Creatures.world_spawn_defs(world)

      told =
        for %{entity_type: 5, creature_id: id} = spawn_def <- defs, tree?(id) do
          packet =
            state |> Harvest.respawn(spawn_def) |> tree_of() |> ServerEntityCreate.from_creature()

          stats = for {stat, _type, value} <- packet.stats, into: %{}, do: {stat, value}

          %{
            tree: id,
            health: stats[0],
            level: stats[10] && trunc(stats[10]),
            base_health: packet.properties
          }
        end

      assert Enum.frequencies(told) == %{
               %{
                 tree: tree,
                 health: health,
                 level: level,
                 base_health: [{7, health / 1, health / 1}]
               } => count
             }
    end
  end

  test "a Logicwood Tree, which no capture has, has the health the server works out for its level" do
    {tree, _count, health, level} = @trees[@farside]
    assert BezgelorWorld.CreatureProperties.max_health(tree, level) == health
  end

  describe "a Logicwood Tree of Farside" do
    @describetag :database

    setup do
      BezgelorDb.DataCase.checkout_sandbox(%{async: false})

      zone =
        start_zone(
          world_id: @farside,
          instance_id: 845_900 + System.unique_integer([:positive]),
          load_timeout: 120_000
        )

      pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, zone)
      {:ok, data} = BezgelorData.Store.get_creature_spawns(@farside)
      %{position: [x, y, z]} = Enum.find(data.object_spawns, &(&1.creature_id == @logicwood))
      place = {x, y, z}

      %{character: %{id: cid, name: name}} =
        player("Woodman#{System.unique_integer([:positive])}", level: 35)

      {:ok, _} = learn(cid, name)

      guid =
        enter(zone, connection(),
          id: cid,
          position: place,
          character: [level: 35, name: name],
          health: 90_000
        )

      %{zone: zone, pid: pid, place: place, guid: guid}
    end

    test "pays by a press and by a hit, and comes back whole", ctx do
      for how <- [:press, :hit] do
        assert [tree] = trees(ctx.zone, ctx.place)
        assert %{health: 17_839, max_health: 17_839, level: 30} = tree.entity
        before = drops(ctx.pid)

        case how do
          :press -> Instance.activate_unit(ctx.zone, ctx.guid, tree.entity.guid, :plain)
          :hit -> Instance.damage_creature(ctx.zone, tree.entity.guid, ctx.guid, 17_839)
        end

        wood = wood()

        assert eventually(
                 fn -> Enum.any?(drops(ctx.pid) -- before, &(&1.item == wood)) end,
                 5_000
               ),
               "#{how}: no wood (item #{wood})"

        assert trees(ctx.zone, ctx.place) == [], "#{how}: the tree is still there"
        send(ctx.pid, {:harvest_respawn, tree.spawn_def})
      end

      assert [%{entity: %{health: 17_839}}] = trees(ctx.zone, ctx.place)
    end

    test "loses health to a hit and stands until it is out of it", ctx do
      [%{entity: %{guid: tree}}] = trees(ctx.zone, ctx.place)
      Instance.damage_creature(ctx.zone, tree, ctx.guid, 17_000)

      assert [%{entity: %{guid: ^tree, health: 839, max_health: 17_839}}] =
               trees(ctx.zone, ctx.place)

      Instance.damage_creature(ctx.zone, tree, ctx.guid, 839)
      assert trees(ctx.zone, ctx.place) == []
    end
  end

  defp tree?(creature_id),
    do: match?(%{tradeskill_id: @survivalist}, Harvest.gathering_node(creature_id))

  # (a node comes with an invisible unit that carries its "F" prompt)
  defp tree_of(state) do
    [tree] =
      for c <- Map.values(state.zone_creatures.creatures), c.spawn_def[:entity_type] == 5, do: c

    tree
  end

  defp trees(zone, place),
    do:
      for(c <- Instance.creatures_in_range(zone, place, 5.0), tree?(c.entity.creature_id), do: c)

  defp drops(pid),
    do: for(d <- Instance.loot_list(pid).drops, do: %{id: d.id, item: d.drop[:item_id]})

  defp wood,
    do:
      @logicwood
      |> Harvest.gathering_node()
      |> BezgelorWorld.Harvest.Yields.roll()
      |> hd()
      |> Map.fetch!(:item_id)

  defp learn(cid, name) do
    Tradeskills.learn(%{id: cid, name: name}, @survivalist, 0)
    Tradeskills.admin_set_xp(cid, @survivalist, @tier_3_xp)

    {:ok, model} =
      cid
      |> BezgelorWorld.Inventory.load()
      |> BezgelorWorld.Inventory.create(@chainsaw, 1, :admin)

    {:ok, _} = BezgelorWorld.Inventory.commit(model)
    tool = cid |> BezgelorDb.Inventory.get_items() |> Enum.find(&(&1.item_id == @chainsaw))
    BezgelorDb.Inventory.move_item(tool, :equipped, 0, 6)
  end
end
