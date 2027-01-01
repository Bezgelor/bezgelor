defmodule BezgelorWorld.Tradeskills.WurmTunnelDataTest do
  @moduledoc """
  The Wurm Tunnels' data and rules without a zone: which gathered node may send up a wurm
  (`BezgelorWorld.Zone.OreWurms.wurm_instead?/4`), the Algoroc tunnel's ropes, nodes and starts
  (`wurm_tunnels.json`, `instances/wurm-tunnel-algoroc.json`), the tunnel being a solo instance, and
  the tunnel's timer (`BezgelorWorld.Scripts.WurmTunnel`).
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.WurmTunnel
  alias BezgelorWorld.Zone.OreWurms

  @algoroc_tunnel 3_158
  @escape_rope 67_438
  @underground_iron_node 24_518
  @rope_hole 67_442
  @iron_mining %{tradeskill_id: 13, tier: 1}

  describe "wurm_instead?/4" do
    @open_world %{zone_id: 51}

    test "a mining node of the open world, when the draw is under the chance" do
      assert OreWurms.wurm_instead?(@open_world, %{creature_id: 18_563}, @iron_mining, 0.005)
      refute OreWurms.wurm_instead?(@open_world, %{creature_id: 18_563}, @iron_mining, 0.5)
    end

    test "each mining tier has its wurm; other tradeskills have none" do
      assert Enum.map(1..5, &OreWurms.wurm/1) == [22_763, 34_004, 34_006, 34_007, 34_008]
      refute OreWurms.wurm_instead?(@open_world, %{}, %{tradeskill_id: 15, tier: 1}, 0.0)
      refute OreWurms.wurm_instead?(@open_world, %{}, nil, 0.0)
    end

    test "never a wurm itself, a node of a tunnel or a residence's plug" do
      refute OreWurms.wurm_instead?(@open_world, %{ore_wurm: %{tunnel_world: nil}}, @iron_mining, 0.0)
      refute OreWurms.wurm_instead?(%{zone_id: @algoroc_tunnel}, %{}, @iron_mining, 0.0)
      refute OreWurms.wurm_instead?(@open_world, %{housing: %{}}, @iron_mining, 0.0)
    end

    test "the chance is a designed 1 %, not a setting" do
      assert OreWurms.chance() == 0.01
      assert OreWurms.wurm_instead?(@open_world, %{}, @iron_mining, 0.0099)
      refute OreWurms.wurm_instead?(@open_world, %{}, @iron_mining, 0.01)
    end
  end

  describe "the Algoroc tunnel" do
    test "leads from Algoroc into world 3158, a solo instance with three starts" do
      assert %{world_id: @algoroc_tunnel, world_zone_id: 2_120, starts: [48_236, 48_238, 48_239]} =
               OreWurms.tunnel_for_zone(13)

      assert OreWurms.tunnel_world?(@algoroc_tunnel)
      assert Rules.kind(@algoroc_tunnel) == :micro
      assert Rules.max_players(@algoroc_tunnel) == 1
      assert Rules.solo?(@algoroc_tunnel)

      doc = BezgelorData.Instances.for_world(@algoroc_tunnel)
      assert BezgelorData.Instances.validate(doc) == []
    end

    test "a dungeon is not solo" do
      refute Rules.solo?(1_000_000_123)
    end

    test "an escape rope stands at each start, and the nodes are underground iron nodes" do
      spawns = BezgelorWorld.DesignedSpawns.for_world(@algoroc_tunnel)
      ropes = for s <- spawns, s.creature_id == @escape_rope, do: s
      nodes = for s <- spawns, s.creature_id not in [@escape_rope, @rope_hole], do: s

      assert OreWurms.node_ids(@algoroc_tunnel) == [@underground_iron_node]

      starts =
        for e <- BezgelorData.Instances.for_world(@algoroc_tunnel)["entrances"], e["kind"] == "start", do: e["position"]

      assert length(ropes) == 3
      assert Enum.all?(ropes, &(&1.entity_type == 14))

      for start <- starts do
        # The rope hangs above the start, where the player comes in from.
        assert Enum.any?(ropes, &(flat_distance(&1.position, start) < 1.0)), "no rope above the start #{inspect(start)}"
      end

      assert length(nodes) >= 20
      assert Enum.all?(nodes, &(&1.creature_id == @underground_iron_node))
    end
  end

  describe "every tunnel world" do
    # The 15 worlds of WorldType 10 'Map\MiningMicro<Zone>' (BezgelorWorld.Scripts.WurmTunnel's map list).
    @tunnel_worlds [3158, 3159, 3160, 3161, 3162, 3163, 3164, 3165, 3166, 3167, 3168, 3169, 3170, 3187, 3457]

    test "is a solo instance with its starts, a rope at each start and underground nodes of one kind" do
      assert Enum.sort(Enum.map(OreWurms.tunnels(), & &1.world_id)) == @tunnel_worlds

      for %{world_id: world, starts: starts} <- OreWurms.tunnels() do
        doc = BezgelorData.Instances.for_world(world)
        assert BezgelorData.Instances.validate(doc) == [], "world #{world}"
        assert Rules.solo?(world), "world #{world}"

        entrances = for e <- doc["entrances"], e["kind"] == "start", do: e
        assert Enum.map(entrances, & &1["world_location_id"]) == starts

        spawns = BezgelorWorld.DesignedSpawns.for_world(world)
        ropes = for s <- spawns, s.creature_id == @escape_rope, do: s
        assert length(ropes) == length(starts), "world #{world}"

        for %{"position" => start} <- entrances do
          assert Enum.any?(ropes, &(flat_distance(&1.position, start) < 1.0)), "world #{world}: no rope at #{inspect(start)}"
        end

        # GitHub #2645: the rope is sunk into the floor, so a burrow beside each landing is a way out to walk into. Not so
        # near that a player lands in it, and in sight of the landing.
        holes = for s <- spawns, s.creature_id == @rope_hole, do: s
        assert length(holes) == length(starts), "world #{world}"

        for %{"position" => start} <- entrances do
          assert Enum.any?(holes, &(flat_distance(&1.position, start) > 4.0 and flat_distance(&1.position, start) < 6.0)),
                 "world #{world}: no way out beside #{inspect(start)}"
        end

        # Arcterra (3457) has no nodes yet: a known issue (no sightings, no ground in its map).
        if world != 3457 do
          assert [node] = OreWurms.node_ids(world)
          # A health step, so it drops its chunks while it is mined (`Harvest.damaged/4`).
          assert is_integer(BezgelorData.NodeHealthSteps.step(node)), "node #{node} of world #{world}"
          assert length(spawns) - length(ropes) >= 5, "world #{world} has too few nodes"
        end
      end
    end

    test "each leads from its open-world zone" do
      assert %{world_id: 3168} = OreWurms.tunnel_for_zone(2033)
      assert %{world_id: 3166} = OreWurms.tunnel_for_zone(1402)
    end
  end

  describe "the tunnel's timer" do
    defp ctx(state), do: %Context{world_id: @algoroc_tunnel, state: state}

    test "the first player gets the timer bar and starts the countdown" do
      player = %{type: :player, guid: 7, name: "Spelunker"}
      {actions, state} = WurmTunnel.on_add_to_map(player, ctx(%{left: nil, run: 0}))

      assert state.left == WurmTunnel.seconds()
      assert {:timer, :tick, 1_000, 1} in actions

      assert [%{hazard_id: 103, type: 4}] =
               Enum.find_value(actions, fn
                 {:packet, 7, %{hazards: h}} -> h
                 _ -> nil
               end)
    end

    test "each second counts down; at zero the bar goes and the nodes left despawn" do
      {actions, %{left: 1}} = WurmTunnel.on_timer(:tick, 3, ctx(%{left: 2, run: 3}))
      assert {:timer, :tick, 1_000, 3} in actions

      {actions, %{left: 0}} = WurmTunnel.on_timer(:tick, 3, ctx(%{left: 1, run: 3}))
      refute Enum.any?(actions, &match?({:timer, :tick, _, _}, &1))
      assert {:despawn, {:creature_id, @underground_iron_node}} in actions
      assert {:despawn, {:creature_id, 6_153}} in actions
      refute {:despawn, {:creature_id, @escape_rope}} in actions
    end

    test "a player who leaves or logs out loses the bar, and the next arrival starts from the full time" do
      player = %{type: :player, guid: 7, name: "Spelunker"}

      {actions, state} = WurmTunnel.on_remove_from_map(player, ctx(%{left: 40, run: 1}))
      assert Enum.any?(actions, &match?({:packet, 7, %{hazards: []}}, &1))
      # No ServerHazardAction: the client may already have left the world, and fails one for a hazard
      # it does not list.
      refute Enum.any?(actions, &match?({:packet, 7, %{hazard_id: 103}}, &1))
      assert %{left: nil, run: 2} = state

      # The tick of the stopped countdown is dropped.
      assert :ok = WurmTunnel.on_timer(:tick, 1, ctx(state))

      {_actions, state} = WurmTunnel.on_add_to_map(player, ctx(state))
      assert %{left: left, run: 3} = state
      assert left == WurmTunnel.seconds()
    end
  end

  test "anyone may fight an ore wurm; a mining node stays a miner's" do
    node_rows(@underground_iron_node)
    pet = %{type: :creature}
    assert BezgelorWorld.Zone.Harvest.refusal(%{entity_type: 5, creature_id: 22_763}, pet) == nil
    assert BezgelorWorld.Zone.Harvest.refusal(%{entity_type: 5, creature_id: 34_008}, pet) == nil
    assert BezgelorWorld.Zone.Harvest.refusal(%{entity_type: 5, creature_id: @underground_iron_node}, pet) == :not_a_gatherer
  end

  test "a wurm is gathered by the miner who dug it up while they are in the zone, else by its killer" do
    wurm = %{ore_wurm: %{tunnel_world: 3158, dug_up_by: 1}}
    assert OreWurms.finder(%{player_info: %{1 => %{}, 2 => %{}}}, 2, wurm) == 1
    assert OreWurms.finder(%{player_info: %{2 => %{}}}, 2, wurm) == 2
    assert OreWurms.finder(%{player_info: %{1 => %{}, 2 => %{}}}, 2, %{creature_id: 1}) == 2
  end

  test "an escape rope hanging 10 m above the player is in reach, another unit there is not" do
    session = %{entity: %{position: {0.0, 0.0, 0.0}}}
    assert OreWurms.rope_in_reach?(session, %{creature_id: @escape_rope, position: {0.0, 10.0, 0.0}})
    refute OreWurms.rope_in_reach?(session, %{creature_id: @escape_rope, position: {0.0, 31.0, 0.0}})
    refute OreWurms.rope_in_reach?(session, %{creature_id: 1, position: {0.0, 10.0, 0.0}})
  end

  # What makes `creature_id` a mining node is in the client's tradeskill tables. With them, the node's own
  # rows are used (`insert_new` leaves them alone); without them, these stand in for the test.
  defp node_rows(creature_id) do
    row_id = 990_000_001

    for {table, id, row} <- [
          {:tradeskill_creatures, creature_id,
           %{tradeskillHarvestingInfoId: row_id, minLevel: 1}},
          {:tradeskill_harvesting_infos, row_id, %{tradeSkillTierId: row_id, prerequisiteId: 0}},
          {:tradeskill_tiers, row_id, %{tradeSkillId: 13, tier: 1}}
        ] do
      name = :"bezgelor_data_#{table}"

      if :ets.insert_new(name, {id, Map.put(row, :id, id)}),
        do: on_exit(fn -> :ets.delete(name, id) end)
    end
  end

  defp flat_distance([x1, _, z1], [x2, _, z2]), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end
