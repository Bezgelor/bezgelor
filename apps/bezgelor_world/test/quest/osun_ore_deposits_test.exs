defmodule BezgelorWorld.Quest.OsunOreDepositsTest do
  @moduledoc """
  The Osun Ore Deposits (30872) of "Exanite Examination" (6733) as they are broken (GitHub #2888). Two recordings of the
  retail quest (https://www.youtube.com/watch?v=XXW_VmBTDus&t=610, https://www.youtube.com/watch?v=Ss462DYsxRg&t=1275)
  show the ore drawn whole until it breaks, with a piece of ore falling off for each 852 health it loses.
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @quest 6733
  @ore 137
  @deposit 30_872
  @step 852
  # Relentless Strikes, the Warrior's builder (Spell4Base).
  @strike 18_309

  setup do
    {zone, world_id} = start_zone()
    pid = GenServer.whereis(Instance.via_tuple(world_id, 1))

    {:ok,
     zone: zone,
     world_id: world_id,
     pid: pid,
     id: 80_000 + 10 * System.unique_integer([:positive])}
  end

  # A deposit of world 22 as the zone defines it, and where it stands.
  defp deposit(c) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(22)
    spawn_def = Enum.find(defs, &(&1[:creature_id] == @deposit))
    [x, y, z] = spawn_def.position
    send(c.pid, {:harvest_respawn, spawn_def})
    [%{entity: node}] = deposits(c, {x, y, z})
    # (no hit is deflected: the avoid rating and base avoid chance)
    luckless = &put_in(&1.entity, Map.put(&1.entity, :properties, %{33 => 0.0, 101 => 0.0}))
    :ok = Instance.update_creature(c.zone, node.guid, luckless)
    {node, {x, y, z}}
  end

  defp deposits(c, place),
    do:
      c.zone
      |> Instance.creatures_in_range(place, 1.0)
      |> Enum.filter(&(&1.entity.creature_id == @deposit))

  # A player two metres from `place`, on the quest with `count` samples (nil: without it).
  defp miner(c, place, count \\ 0, n \\ 0) do
    guid =
      enter_player(c.zone, c.id + n, level: 21, position: ahead(place, 0.0, -2.0), luck: false)

    quests = if count, do: [%{id: @quest, state: 1, objectives: [count]}], else: []
    :sys.replace_state(c.pid, &put_in(&1.player_info[guid].quests, QuestLog.new(quests)))
    guid
  end

  defp samples(c, guid), do: zone_state(c.zone).player_info[guid].quests.quests[@quest].objectives

  # The pieces of ore that lie there for the player, one number for each.
  defp ore(c, guid) do
    for {_, %{drop: %{kind: :virtual, item_id: @ore, count: count}, members: [^guid]}} <-
          zone_state(c.zone).loot.drops,
        do: count
  end

  # The players `n` of `miner/4` as a group.
  defp group(c, ns) do
    ids = [leader | _] = for n <- ns, do: c.id + n

    for id <- ids do
      Manager.player_online(id, %{
        name: "Miner#{id}",
        faction: 166,
        race: 1,
        class: 1,
        sex: 0,
        level: 21,
        path: 0,
        realm_id: 1,
        world_id: c.world_id,
        zone_id: 0,
        position: {0.0, 0.0, 0.0},
        health: 600,
        health_max: 600
      })
    end

    {:ok, _} = Manager.form_group(ids, leader)
    Manager.sync()
    on_exit(fn -> Enum.each(ids, &Manager.player_offline/1) end)
  end

  defp hit(c, node, guid, amount), do: Instance.damage_creature(c.zone, node.guid, guid, amount)

  # The messages about unit `guid` its viewer `id` was sent, up to and with its tag owner.
  defp until_tagged(id, guid, seen \\ []) do
    receive do
      {:sent, ^id, opcode, <<^guid::little-32, _::binary>>} ->
        seen = seen ++ [opcode]
        if opcode == :server_unit_tag_owner, do: seen, else: until_tagged(id, guid, seen)

      {:sent, _, _, _} ->
        until_tagged(id, guid, seen)
    after
      5_000 -> flunk("never tagged, only #{inspect(seen)}")
    end
  end

  # The client draws a unit's effects for the last thing that befell it, and the ore is an effect of the deposit's
  # appearing: told that the deposit has noticed somebody, for which it has none, the client takes the ore down.
  test "a hit does not tell the client that a deposit noticed the player, so the ore stays drawn",
       c do
    {node, place} = deposit(c)
    guid = miner(c, place)
    view(node.guid, connection(:viewer))

    cast(c.zone, guid, @strike, node.guid)

    assert until_tagged(:viewer, node.guid) == [
             :server_entity_health_update,
             :server_unit_tag_owner
           ]
  end

  test "nor does the hit that breaks it", c do
    {node, place} = deposit(c)
    guid = miner(c, place)
    view(node.guid, connection(:viewer))

    assert {:ok, :killed, _} = hit(c, node, guid, node.max_health)
    refute :server_unit_aware in until_tagged(:viewer, node.guid)
  end

  test "a creature that fights still notices who hits it", c do
    mob = spawn_creature(c.world_id, {1000.0, 10.0, 1000.0}, health: 100_000)
    guid = miner(c, {1000.0, 10.0, 1000.0})
    view(mob, connection(:viewer))

    cast(c.zone, guid, @strike, mob)
    assert :server_unit_aware in until_tagged(:viewer, mob)
  end

  test "a piece of ore falls for each 852 health it loses, and counts when it is picked up", c do
    {node, place} = deposit(c)
    guid = miner(c, place)
    assert div(node.max_health, @step) == 10

    assert {:ok, :damaged, _} = hit(c, node, guid, @step - 1)
    assert ore(c, guid) == []
    assert {:ok, :damaged, _} = hit(c, node, guid, 1)
    assert ore(c, guid) == [1]
    assert {:ok, :damaged, _} = hit(c, node, guid, 3 * @step)
    assert ore(c, guid) == [1, 1, 1, 1]
    assert samples(c, guid) == [0]

    Instance.loot(c.zone, guid, :vacuum)
    assert eventually(fn -> samples(c, guid) == [4] end)
    assert ore(c, guid) == []

    # (the break drops what is left of the ten, and nothing on top)
    assert {:ok, :killed, _} = hit(c, node, guid, node.max_health)
    assert ore(c, guid) == List.duplicate(1, 6)
    Instance.loot(c.zone, guid, :vacuum)
    assert eventually(fn -> samples(c, guid) == [10] end)

    # (back, it holds its ore again)
    {again, ^place} = deposit(c)
    hit(c, again, guid, 2 * @step)
    assert ore(c, guid) == [1, 1]
  end

  test "whoever is not collecting gets none: without the quest, or with the step done", c do
    {node, place} = deposit(c)
    without = miner(c, place, nil)
    done = miner(c, place, 35, 1)
    hit(c, node, without, 2 * @step)
    hit(c, node, done, 2 * @step)
    assert ore(c, without) == [] and ore(c, done) == []
  end

  test "each player has the pieces of their own hits, a group shares them", c do
    {node, place} = deposit(c)
    [first, second, third] = for n <- 0..2, do: miner(c, place, 0, n)
    hit(c, node, first, 2 * @step)
    hit(c, node, second, 1 * @step)
    assert {length(ore(c, first)), length(ore(c, second)), ore(c, third)} == {2, 1, []}

    group(c, [1, 2])
    hit(c, node, second, 2 * @step)
    assert {length(ore(c, first)), length(ore(c, second)), length(ore(c, third))} == {2, 3, 2}
  end
end
