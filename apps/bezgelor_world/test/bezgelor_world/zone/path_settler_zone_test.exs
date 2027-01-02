defmodule BezgelorWorld.Zone.PathSettlerZoneTest do
  @moduledoc """
  Settler missions through a zone (`BezgelorWorld.Zone.PathHooks`), with the
  real inventory: resource nodes placed for the episode's hubs and gathered,
  a depot's build window, building an improvement (costs taken, status,
  hub mission credit), a refused build; and an Explorer scavenger hunt
  started at its creature. Every packet is checked by the client oracle.
  """
  use BezgelorWorld.ScriptCase

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorData.Paths
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Bank.Access
  alias BezgelorWorld.Handler.MailHandler
  alias BezgelorWorld.{Inventory, SupplySatchel}
  alias BezgelorWorld.Path.{MemoryStore, Missions, Settler}
  alias BezgelorWorld.Zone.{Creatures, PlayerPaths}

  @moduletag :database

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
    :ok
  end

  defmodule Spawner do
    @moduledoc false
    use BezgelorWorld.Script, name: "SettlerTestSpawner"

    @impl true
    def on_signal({:spawn, creature_id, position}, _data, _ctx),
      do: [{:spawn, creature_id, position, %{tag: :test}}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  # Northern Wilds: Settler episode 82 (hubs 46, 47, 48); resource place 17542.
  @resource_place {4041.0, -728.0, -5424.0}
  @salvaged_parts 14_400
  @resource_node 25_492
  @depot 18_717
  @hub_mission 650
  @display_point {4253.0, -742.0, -5661.0}

  defp start(path, done_missions \\ []) do
    {_account, character} = account_with_character(%{world_id: 426, world_zone_id: 35})
    MemoryStore.reset(character.id)

    for id <- done_missions do
      mission = Missions.new(BezgelorData.Paths.mission(id))
      MemoryStore.save_mission(character.id, %{mission | completed: true})
    end

    on_exit(fn -> MemoryStore.reset(character.id) end)
    world_id = 962_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: world_id, scripts: [{:map, [world_id], Spawner, nil}])
    conn = connection()

    guid =
      enter(zone, conn,
        id: character.id,
        position: @resource_place,
        character: [active_path: path, world_zone_id: 35, name: character.name]
      )

    _ = collect_packets(500)
    {zone, guid, character}
  end

  defp spawn_at(zone, creature_id, position) do
    [%{id: spawner}] = for s <- script_list(zone), s.name == "SettlerTestSpawner", do: s

    Instance.scripts(
      zone,
      {:trigger, spawner, :on_signal, [{:spawn, creature_id, position}, nil]}
    )

    [c | _] = eventually(fn -> creatures_of(zone, creature_id, position, 5.0) end, 3_000)
    c.entity.guid
  end

  defp mission_update(mission) do
    data = await_packet(:server_path_mission_update, 60_000)
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, _} = PacketReader.read_bits(r, 32)

    if id == mission,
      do: %{completed: completed == 1, flags: flags},
      else: mission_update(mission)
  end

  defp build_result do
    decode_build_result(await_packet(:server_path_settler_build_result, 60_000))
  end

  defp decode_build_result(data) do
    r = PacketReader.new(data)
    {:ok, result, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = PacketReader.read_bits(r, 15)
    {:ok, group, _} = PacketReader.read_bits(r, 14)
    {result, group}
  end

  # Every packet up to and with the build result: the first build of a run reads the client's whole creature
  # table, which can take longer than the second of quiet `collect_packets/1` waits for.
  defp packets_to_build_result do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        if op == :server_path_settler_build_result, do: [{op, data}], else: [{op, data} | packets_to_build_result()]
    after
      60_000 -> flunk("no build result")
    end
  end

  # A Settler's gathered parts, wherever they sit: the supply satchel (a material) plus the bags.
  defp parts_held(character_id) do
    Inventory.item_count(Inventory.load(character_id), @salvaged_parts) +
      SupplySatchel.count(SupplySatchel.load(character_id), @salvaged_parts)
  end

  test "the parts lie all over the areas the client names, one at each place" do
    {zone, guid, _character} = start(1)
    # Hubs 46 and 48 name the same three areas, hub 47 one place of its own.
    wanted =
      for(
        id <- [17_542, 17_543, 17_544],
        place <- BezgelorData.SettlerPlaces.area(id, 0),
        do: place
      )

    standing = fn ->
      for c <-
            Map.values(
              :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1))).zone_creatures.creatures
            ),
          c.entity.creature_id == @resource_node,
          do: {c.entity.guid, c.entity.position}
    end

    nodes = eventually(fn -> if length(standing.()) > 36, do: standing.() end, 5_000)
    assert length(nodes) == 37
    places = Enum.map(nodes, &elem(&1, 1))
    assert wanted -- places == []
    assert Enum.uniq(places) == places

    # A gathered one leaves its place empty: no second one stood in it.
    {node, place} = Enum.find(nodes, fn {_, at} -> at == hd(wanted) end)
    Instance.activate_unit(zone, guid, node)
    assert eventually(fn -> length(standing.()) == 36 end, 3_000)
    refute Enum.any?(standing.(), fn {_, at} -> at == place end)
  end

  test "resource nodes are placed and gathered; a depot builds an improvement for the hub mission" do
    {zone, guid, character} = start(1)

    # The hub's resource places got nodes; activating one gives a part, sometimes two
    # (`Settler.resource_count/1`), to the satchel first when the part is a material.
    [node | _] =
      eventually(fn -> creatures_of(zone, @resource_node, @resource_place, 10.0) end, 3_000)

    Instance.activate_unit(zone, guid, node.entity.guid)

    gathered =
      eventually(
        fn ->
          case parts_held(character.id) do
            n when n in [1, 2] -> n
            _ -> nil
          end
        end,
        10_000
      )

    assert eventually(
             fn ->
               creatures_of(zone, @resource_node, @resource_place, 1.0)
               |> Enum.all?(&(&1.entity.guid != node.entity.guid))
             end,
             3_000
           )

    # Enough parts for the Medical Station (5) and one more build.
    {:ok, model} =
      Inventory.create(Inventory.load(character.id), @salvaged_parts, 9, :path_reward)

    {:ok, _} = Inventory.commit(model)

    depot = spawn_at(zone, @depot, @resource_place)
    Instance.activate_unit(zone, guid, depot)
    _ = await_packet(:server_path_settler_build_invoke, 60_000)

    Instance.path_mission(zone, guid, {:build_tier, 11, 0})
    assert build_result() == {0, 11}
    _ = await_packet(:server_path_settler_build_status, 60_000)
    assert %{completed: false, flags: 1} = mission_update(@hub_mission)
    assert parts_held(character.id) == gathered + 9 - 5

    # The Medical Station stands while the improvement does: the test's depot stands far from
    # Settler's Reach, so at the groups' display point (WorldLocation2 17552, the real depot's place).
    assert [_] = eventually(fn -> creatures_of(zone, 16_579, @display_point, 10.0) end, 3_000)

    # A second group, then not enough parts for a third build.
    Instance.path_mission(zone, guid, {:build_tier, 12, 0})
    assert build_result() == {0, 12}
    assert %{flags: 2} = mission_update(@hub_mission)
    # Its display spell 31503 activates the Basic Shield Charging Booster (25873).
    assert [_] = eventually(fn -> creatures_of(zone, 25_873, @display_point, 10.0) end, 3_000)
    Instance.path_mission(zone, guid, {:build_tier, 13, 0})
    assert build_result() == {1, 13}
    assert parts_held(character.id) == gathered + 9 - 10

    assert %{improvements: improvements} = Instance.path_summary(zone)
    assert Enum.map(improvements, & &1.group_id) |> Enum.sort() == [11, 12]
  end

  # Reports 3305, 3307: the player built at Elderoot Refuge's depot (28512) and was "stuck in the attribute selection".
  # That depot builds the Attribute Boost Selector (736) and the Aurin War Council (1453). The selector's display spell
  # 31308 "Settler Template Improvement Activate - Attribute Action Bar" puts a bar of attributes in place of the
  # player's, with no time limit; it was cast on everyone near the depot at the build and every 30 s after it.
  test "a selector's bar comes up for the player who uses its station, not for everyone near the depot" do
    {zone, guid, character} = start(1)

    {:ok, model} = Inventory.create(Inventory.load(character.id), @salvaged_parts, 30, :path_reward)
    {:ok, _} = Inventory.commit(model)

    depot = spawn_at(zone, 28_512, @resource_place)
    Instance.activate_unit(zone, guid, depot)
    _ = await_packet(:server_path_settler_build_invoke, 60_000)

    # The selector, then the War Council twice.
    for group <- [736, 1453, 1453] do
      Instance.path_mission(zone, guid, {:build_tier, group, 0})
      packets = packets_to_build_result() ++ collect_packets(1_000)
      refute List.keymember?(packets, :server_show_action_bar, 0), "the build of #{group} put up a bar"
    end

    assert %{improvements: improvements} = Instance.path_summary(zone)
    assert improvements |> Enum.map(& &1.group_id) |> Enum.sort() == [736, 1453]

    # Its station (25697) still does.
    station = spawn_at(zone, 25_697, @resource_place)
    Instance.activate_unit(zone, guid, station)
    _ = await_packet(:server_show_action_bar, 10_000)
  end

  # Issue #3080: the bars of the Expansion mission's window are each player's own.
  test "a build moves the builder's bar and nobody else's" do
    world_id = 964_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: world_id, scripts: [{:map, [world_id], Spawner, nil}])

    [{first, one}, {second, two}] =
      for _ <- 1..2 do
        {_account, character} = account_with_character(%{world_id: 51, world_zone_id: 29})
        MemoryStore.reset(character.id)
        on_exit(fn -> MemoryStore.reset(character.id) end)

        guid =
          enter(zone, connection(),
            id: character.id,
            position: @resource_place,
            character: [active_path: 1, world_zone_id: 29, name: character.name]
          )

        {guid, character}
      end

    _ = collect_packets(500)

    # Nibben's Fields, hub 21: Recycling Aurin (economy, 18), then the Travel Speed Booster (quality of
    # life, 20) by the other player. One message each, to the builder.
    build(zone, first, one, 164)
    assert hub_updates(collect_packets(1_000)) == [{21, 18, 0, 0}]
    build(zone, second, two, 165)
    assert hub_updates(collect_packets(1_000)) == [{21, 0, 0, 20}]
  end

  defp hub_updates(packets) do
    for {:server_path_settler_hub_update, data} <- packets do
      r = PacketReader.new(data)
      {:ok, hub, r} = PacketReader.read_bits(r, 14)
      {:ok, economy, r} = PacketReader.read_bits(r, 32)
      {:ok, security, r} = PacketReader.read_bits(r, 32)
      {:ok, quality_of_life, _} = PacketReader.read_bits(r, 32)
      {hub, economy, security, quality_of_life}
    end
  end

  # Build the first tier of `group_id` at its own depot, the resources given. The depot and the place the
  # improvement's structure goes to (the group's display point).
  defp build(zone, guid, character, group_id) do
    group = Paths.row(:improvement_group, group_id)
    hub = Paths.row(:settler_hub, group.pathSettlerHubId)

    for {item, count} <- Settler.costs(hub, Settler.tier(group, 0)) do
      {:ok, model} = Inventory.create(Inventory.load(character.id), item, count, :path_reward)
      {:ok, _} = Inventory.commit(model)
    end

    depot = spawn_at(zone, group.creature2IdDepot, @resource_place)
    Instance.activate_unit(zone, guid, depot)
    _ = await_packet(:server_path_settler_build_invoke, 60_000)
    Instance.path_mission(zone, guid, {:build_tier, group_id, 0})
    assert build_result() == {0, group_id}

    {:ok, at} = BezgelorData.Store.get_world_location(group.worldLocation2IdDisplayPoint)
    {depot, {at.position0, at.position1, at.position2}}
  end

  defp end_improvement({world_id, instance_id}, group_id) do
    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      put_in(
        state.path_hooks.settler.improvements[group_id].expires_at,
        System.monotonic_time(:millisecond) - 1
      )
    end)
  end

  defp session_at({world_id, instance_id}, position),
    do: %{world_id: world_id, instance_id: instance_id, entity: %{position: position}}

  # 2618: Northern Wilds, Exile. 1136: Dominion, hub 12.
  for group_id <- [2618, 1136] do
    test "a built bank box (group #{group_id}) opens the bank within reach, and goes when the improvement ends" do
      {zone, guid, character} = start(1)
      {depot, place} = build(zone, guid, character, unquote(group_id))

      assert [box] = eventually(fn -> creatures_of(zone, 18_838, place, 10.0) end, 3_000)
      # It only stands there: no tick looks at it while nobody is near.
      refute Creatures.autonomous?(box)
      {x, y, z} = box.entity.position

      assert {:ok, opened} = Access.open(session_at(zone, {x + 2.0, y, z}), box.entity.guid)
      assert Access.open?(opened)
      assert {:error, :too_far} = Access.open(session_at(zone, {x + 60.0, y, z}), box.entity.guid)
      assert {:error, :not_a_banker} = Access.open(session_at(zone, @resource_place), depot)

      end_improvement(zone, unquote(group_id))
      assert eventually(fn -> creatures_of(zone, 18_838, place, 10.0) == [] end, 10_000)
      refute Access.open?(opened)
    end
  end

  # 33: Exile, hub 13. 683: Dominion, hub 11.
  for group_id <- [33, 683] do
    test "a built mailbox (group #{group_id}) is one within reach, and goes when the improvement ends" do
      {zone, guid, character} = start(1)
      {depot, place} = build(zone, guid, character, unquote(group_id))

      assert [box] = eventually(fn -> creatures_of(zone, 18_829, place, 10.0) end, 3_000)
      # It only stands there: no tick looks at it while nobody is near.
      refute Creatures.autonomous?(box)
      {x, y, z} = box.entity.position
      near = session_at(zone, {x + 2.0, y, z})
      far = session_at(zone, {x + 60.0, y, z})

      assert MailHandler.mailbox_in_range?(near, box.entity.guid)
      assert MailHandler.any_mailbox_in_range?(near)
      refute MailHandler.mailbox_in_range?(far, box.entity.guid)
      refute MailHandler.any_mailbox_in_range?(far)
      refute MailHandler.mailbox_in_range?(session_at(zone, @resource_place), depot)

      end_improvement(zone, unquote(group_id))
      assert eventually(fn -> creatures_of(zone, 18_829, place, 10.0) == [] end, 10_000)
      refute MailHandler.mailbox_in_range?(near, box.entity.guid)
    end
  end

  # GitHub #993, "the build button does nothing": looted Settler resources go to the supply satchel
  # (`Zone.Loot`), gathered ones to the bags. The client counts both and offers the build; the server
  # counted the bags alone and refused it.
  @parts_material 192

  defp stock(character, bags, satchel) do
    if bags > 0 do
      {:ok, model} =
        Inventory.create(Inventory.load(character.id), @salvaged_parts, bags, :path_reward)

      {:ok, _} = Inventory.commit(model)
    end

    if satchel > 0,
      do: :ok = BezgelorDb.Tradeskills.put_satchel(character.id, %{@parts_material => satchel})
  end

  defp held(character) do
    {Inventory.item_count(Inventory.load(character.id), @salvaged_parts),
     SupplySatchel.count(SupplySatchel.load(character.id), @salvaged_parts)}
  end

  # The packets up to the build's result, and the result.
  defp until_build_result(packets) do
    receive do
      {:sent, :server_path_settler_build_result, data, verdict} ->
        assert verdict == :ok
        {Enum.reverse(packets), decode_build_result(data)}

      {:sent, opcode, data, verdict} ->
        assert verdict == :ok, "#{opcode} rejected by the client: #{inspect(verdict)}"
        until_build_result([{opcode, data} | packets])
    after
      60_000 -> flunk("no build result")
    end
  end

  defp satchel_update(data) do
    r = PacketReader.new(data)
    {:ok, material, r} = PacketReader.read_bits(r, 14)
    {:ok, count, _} = PacketReader.read_bits(r, 16)
    {material, count}
  end

  # The Medical Station (group 11) costs 5 parts. `{bags, satchel}` before and after.
  for {name, before, result, left} <- [
        {"split between the bags and the satchel", {3, 4}, 0, {2, 0}},
        {"all in the satchel", {0, 7}, 0, {0, 2}},
        {"all in the bags", {7, 0}, 0, {2, 0}},
        {"one short over both: refused, nothing taken", {2, 2}, 1, {2, 2}}
      ] do
    test "a build's parts are #{name}" do
      {bags, satchel} = unquote(before)
      {zone, guid, character} = start(1)
      stock(character, bags, satchel)
      assert held(character) == unquote(before)

      depot = spawn_at(zone, @depot, @resource_place)
      Instance.activate_unit(zone, guid, depot)
      _ = await_packet(:server_path_settler_build_invoke, 60_000)

      Instance.path_mission(zone, guid, {:build_tier, 11, 0})
      {packets, build} = until_build_result([])
      assert build == {unquote(result), 11}
      assert held(character) == unquote(left)

      built = for i <- Instance.path_summary(zone).improvements, do: i.group_id
      assert built == if(unquote(result) == 0, do: [11], else: [])

      # The client is told the satchel's new count, or it would offer the next build on the old one.
      {_, left_in_satchel} = unquote(left)

      told = for {:server_supply_satchel_update, data} <- packets, do: satchel_update(data)

      assert told ==
               if(left_in_satchel == satchel, do: [], else: [{@parts_material, left_in_satchel}])
    end
  end

  # GitHub #993, the price: the depot window shows a tier's own cost plus that of every lower tier
  # that does not stand (`Settler.price/5`); the server took the chosen tier's alone. Tiers count
  # from 0 here, as in the packet.

  # The TradeskillMaterial row that holds each resource item in the supply satchel.
  @materials %{
    14_401 => 194,
    14_402 => 193,
    14_407 => 209,
    14_409 => 197,
    14_410 => 198,
    14_411 => 199,
    14_421 => 210,
    14_423 => 211
  }

  # `parts`, the first of each item's in the satchel and the rest in the bags: 0 of either is fine.
  defp stock_parts(character, parts) do
    {model, satchel} =
      Enum.reduce(parts, {Inventory.load(character.id), %{}}, fn {item, n}, {model, satchel} ->
        in_satchel = div(n + 1, 2)
        satchel = Map.put(satchel, @materials[item], in_satchel)

        if n > in_satchel do
          {:ok, model} = Inventory.create(model, item, n - in_satchel, :path_reward)
          {model, satchel}
        else
          {model, satchel}
        end
      end)

    {:ok, _} = Inventory.commit(model)
    :ok = BezgelorDb.Tradeskills.put_satchel(character.id, satchel)
  end

  defp parts_left(character, items) do
    bags = Inventory.load(character.id)
    satchel = SupplySatchel.load(character.id)
    for item <- items, do: Inventory.item_count(bags, item) + SupplySatchel.count(satchel, item)
  end

  defp open_depot(zone, guid, depot_creature) do
    depot = spawn_at(zone, depot_creature, @resource_place)
    Instance.activate_unit(zone, guid, depot)
    _ = await_packet(:server_path_settler_build_invoke, 60_000)
  end

  defp build_tier(zone, guid, group, tier) do
    Instance.path_mission(zone, guid, {:build_tier, group, tier})
    {_packets, {result, ^group}} = until_build_result([])
    result
  end

  # Gallow's Experience Booster (group 1440): 8 crystals and 3 rods, then 10 and 5.
  @booster {35_951, 1440, [14_401, 14_402]}
  # Three tiers (group 552): 8/6/0, 9/6/1, 10/6/2.
  @three_tiers {26_528, 552, [14_411, 14_410, 14_409]}

  # The parts held before, the tiers asked for in turn with each build's result, and the parts left.
  for {name, depot, held, builds, left} <- [
        {"nothing built, the second tier: both", @booster, [19, 8], [{1, 0}], [1, 0]},
        {"the first tier standing, the second: its own", @booster, [18, 8], [{0, 0}, {1, 0}],
         [0, 0]},
        {"the standing tier again: its own", @booster, [28, 13], [{1, 0}, {1, 0}], [0, 0]},
        {"nothing built, the third tier: all three", @three_tiers, [27, 18, 4], [{2, 0}],
         [0, 0, 1]},
        {"the first tier standing, the third: the upper two", @three_tiers, [27, 18, 3],
         [{0, 0}, {2, 0}], [0, 0, 0]},
        {"one part short of the sum: refused, nothing taken", @booster, [17, 8], [{1, 1}],
         [17, 8]},
        {"one part short of the sum over a standing tier", @three_tiers, [27, 18, 2],
         [{0, 0}, {2, 1}], [19, 12, 2]}
      ] do
    test "a depot build's price: #{name}" do
      {depot, group, items} = unquote(Macro.escape(depot))
      {zone, guid, character} = start(1)
      stock_parts(character, Enum.zip(items, unquote(held)))
      open_depot(zone, guid, depot)

      for {tier, result} <- unquote(Macro.escape(builds)),
          do: assert(build_tier(zone, guid, group, tier) == result, "tier #{tier}")

      assert parts_left(character, items) == unquote(left)

      stands = for {tier, 0} <- unquote(Macro.escape(builds)), do: tier
      improvements = for i <- Instance.path_summary(zone).improvements, do: {i.group_id, i.tier}
      assert improvements == for(tier <- Enum.take(stands, -1), do: {group, tier})
    end
  end

  test "a depot build's price: after the first tier has ended, the second costs both again" do
    {depot, group, items} = @booster
    {zone, guid, character} = start(1)
    stock_parts(character, Enum.zip(items, [26, 11]))
    open_depot(zone, guid, depot)
    assert build_tier(zone, guid, group, 0) == 0

    # The improvement's time is up; the zone's next tick takes it down.
    {world_id, instance_id} = zone

    over = System.monotonic_time(:millisecond) - 1

    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      update_in(state.path_hooks.settler.improvements[group], &%{&1 | expires_at: over})
    end)

    assert eventually(fn -> Instance.path_summary(zone).improvements == [] end, 10_000)
    assert build_tier(zone, guid, group, 1) == 0
    assert parts_left(character, items) == [0, 0]
  end

  # The client's second column (countRecontributionResource00-02) for a player who has done the
  # hub's mission: group 2206 costs 24/4/0 and 26/4/3 at first, 24/4/0 and 26/4/0 after mission 3073.
  for {name, done, result, left} <- [
        {"before the hub's mission is done, its third resource is due", [], 1, [50, 8, 0]},
        {"after the hub's mission is done, the second price", [3073], 0, [0, 0, 0]}
      ] do
    test "a depot build's price: #{name}" do
      items = [14_407, 14_421, 14_423]
      {zone, guid, character} = start(1, unquote(done))
      stock_parts(character, Enum.zip(items, [50, 8, 0]))
      open_depot(zone, guid, 48_386)
      assert build_tier(zone, guid, 2206, 1) == unquote(result)
      assert parts_left(character, items) == unquote(left)
    end
  end

  test "a payment of two items of which one is missing takes nothing" do
    {_account, character} = account_with_character(%{world_id: 426, world_zone_id: 35})
    stock(character, 3, 4)
    crystals = 14_401
    info = %{character: %{id: character.id}}

    assert PlayerPaths.take_items(info, [{@salvaged_parts, 5}, {crystals, 1}]) ==
             {:error, :not_enough_resources}

    assert held(character) == {3, 4}
  end

  # A satchel slot holds 250 (`SupplySatchel.limit/0`). `{bags, satchel}` before and after a node gives two parts.
  for {name, before, left} <- [
        {"room for both", {3, 4}, {3, 6}},
        {"room for one", {0, 249}, {1, 250}},
        {"a full satchel", {0, 250}, {2, 250}}
      ] do
    test "gathered parts go to the satchel while it has room, the rest to the bags: #{name}" do
      {_account, character} = account_with_character(%{world_id: 426, world_zone_id: 35})
      {bags, satchel} = unquote(before)
      stock(character, bags, satchel)
      info = %{character: %{id: character.id}}

      assert {^info, packets} = PlayerPaths.give_items(info, [{@salvaged_parts, 2}])
      assert held(character) == unquote(left)

      # The client hears of the slot's new count, and only when it changed.
      {_, now} = unquote(left)
      told = for {:player, :server_supply_satchel_update, data} <- packets, do: satchel_update(data)
      assert told == if(now == satchel, do: [], else: [{@parts_material, now}])
    end
  end

  # ServerPathSettlerBuildStatusList: hub (14 bits), count (32), then per group: id (14), tier
  # (32), time left (32), bundles (32). `%{group_id => tier}`.
  defp status_list do
    r = PacketReader.new(await_packet(:server_path_settler_build_status_list, 60_000))
    {:ok, hub, r} = PacketReader.read_bits(r, 14)
    {:ok, count, r} = PacketReader.read_bits(r, 32)

    {tiers, _} =
      Enum.map_reduce(1..count//1, r, fn _, r ->
        {:ok, group, r} = PacketReader.read_bits(r, 14)
        {:ok, tier, r} = PacketReader.read_bits(r, 32)
        {:ok, _left, r} = PacketReader.read_bits(r, 32)
        {:ok, _bundles, r} = PacketReader.read_bits(r, 32)
        {{group, tier}, r}
      end)

    {hub, Map.new(tiers)}
  end

  # Report 1570: at the Coldburrow depot (18738, hub 48, groups 14-17, one tier each) the build
  # window listed all four with a blank button. The client never sets an improvement group's
  # tier itself (its object, built at load by 0x140492ef0, leaves +0x6c as the allocator gave
  # it); only the status messages do (0x140618400, 0x1406187e0). Its "none" is -1
  # (SettlerImprovement:GetImprovements, 0x140681e58 and 0x140682053): a tier equal to the
  # group's is bIsActive, and BuildMap shows an active tier's time left ("" at 0) as its button.
  test "opening a depot tells the client which of its groups are not built (tier -1)" do
    {zone, guid, _character} = start(1)

    depot = spawn_at(zone, 18_738, @resource_place)
    Instance.activate_unit(zone, guid, depot)

    assert {48, tiers} = status_list()
    assert tiers == %{14 => 0xFFFF_FFFF, 15 => 0xFFFF_FFFF, 16 => 0xFFFF_FFFF, 17 => 0xFFFF_FFFF}
    _ = await_packet(:server_path_settler_build_invoke, 60_000)
  end

  test "a build away from any opened depot is refused" do
    {zone, guid, _character} = start(1)
    Instance.path_mission(zone, guid, {:build_tier, 11, 0})
    assert build_result() == {1, 11}
  end

  # Vendbot 9000 (group 406, 5 parts) waits for the Invasion Point (393, 6 parts) of the same depot.
  test "a build that waits for another is refused with a line that names it, and costs nothing" do
    {zone, guid, character} = start(1)
    stock(character, 5, 6)
    open_depot(zone, guid, 24_975)
    _ = collect_packets(500)

    assert build_tier(zone, guid, 406, 0) == 1
    {:ok, first} = BezgelorData.get_text(Paths.row(:improvement_group, 393).localizedTextIdName)
    assert first != ""
    line = system_line(await_packet(:server_chat, 60_000))
    assert line =~ first, "the line does not name #{first}: #{line}"

    assert held(character) == {5, 6}
    assert Instance.path_summary(zone).improvements == []

    # Once that one stands the same build is taken.
    assert build_tier(zone, guid, 393, 0) == 0
    assert build_tier(zone, guid, 406, 0) == 0
    assert held(character) == {0, 0}
  end

  # ServerChat up to its text: channel (14 bits), chat id (64), three flags, realm (14), sender (64).
  defp system_line(data) do
    r = PacketReader.new(data)

    r =
      Enum.reduce([14, 64, 3, 14, 64], r, fn bits, r ->
        {:ok, _, r} = PacketReader.read_bits(r, bits)
        r
      end)

    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _} = PacketReader.read_wide_string(r)
    text
  end

  test "an Explorer's scavenger hunt starts at its creature and lists its clues" do
    {_account, character} = account_with_character(%{world_id: 51, world_zone_id: 13})
    MemoryStore.reset(character.id)
    world_id = 963_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: world_id, scripts: [{:map, [world_id], Spawner, nil}])
    conn = connection()

    guid =
      enter(zone, conn,
        id: character.id,
        position: {0.0, 0.0, 0.0},
        character: [active_path: 3, world_zone_id: 13, level: 10]
      )

    _ = collect_packets(500)

    hunt = BezgelorData.Paths.row(:scavenger_hunt, BezgelorData.Paths.mission(700).objectId)
    start = spawn_at(zone, hunt.creature2IdStart, {2.0, 0.0, 0.0})
    Instance.activate_unit(zone, guid, start)

    packets = collect_packets(5_000)

    clue_messages =
      Enum.filter(packets, fn {op, _} ->
        op in [
          :server_path_explorer_scavenger_hunt_clue_add_unit_list,
          :server_path_explorer_scavenger_hunt_clue_add_world_location
        ]
      end)

    assert length(clue_messages) == 3
  end
end
