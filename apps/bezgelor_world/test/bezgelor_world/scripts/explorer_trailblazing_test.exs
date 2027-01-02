defmodule BezgelorWorld.Scripts.ExplorerTrailblazingTest do
  @moduledoc """
  The Explorer Trailblazing flags (Creature2 47945) did nothing and every player saw them
  (`Scripts.ExplorerTrailblazing`, `Scripts.ExplorerTrailblazingFlags`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Scripts.{ExplorerTrailblazing, ExplorerTrailblazingFlags}

  @flag 47_945

  test "the flag's buff is the stackable run speed buff on the caster" do
    assert {:ok, %{description: description}} =
             BezgelorData.get_spell(ExplorerTrailblazing.buff())

    assert description =~ "PathExplorer Trailblazing - x5 Stackable Runspeed Travel Buff"

    assert Enum.all?(
             BezgelorData.Store.get_spell4_effects(ExplorerTrailblazing.buff()),
             &(&1.targetFlags == 1)
           )
  end

  test "the scripts are bound to the flags and to the worlds that have them" do
    assert {ExplorerTrailblazing, nil} in BezgelorWorld.Script.Registry.lookup(:creature, @flag)

    for world <- ExplorerTrailblazingFlags.worlds(),
        do:
          assert(
            {ExplorerTrailblazingFlags, nil} in BezgelorWorld.Script.Registry.lookup(:map, world)
          )
  end

  describe "in the Everstar Grove" do
    setup do
      zone =
        start_zone(
          world_id: 990,
          instance_id: 911_000 + System.unique_integer([:positive]),
          scripts: [
            {:creature, [@flag], ExplorerTrailblazing, nil},
            {:map, :all, ExplorerTrailblazingFlags, nil}
          ]
        )

      [flag | _] = creatures_of(zone, @flag, {-300.0, -1000.0, -3300.0}, 2_000.0)
      {:ok, zone: zone, flag: flag.entity.guid, at: flag.entity.position}
    end

    defp player(zone, at, path) do
      {x, y, z} = at

      guid =
        enter(zone, connection(),
          id: 9_308_000 + System.unique_integer([:positive]),
          position: {x + 30.0, y, z},
          character: [level: 10, active_path: path, world_zone_id: 1414]
        )

      _ = collect_packets(300)
      guid
    end

    defp hidden(zone, guid) do
      {world_id, instance_id} = zone
      state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
      get_in(state, [Access.key(:player_info), guid, :script_hidden]) || MapSet.new()
    end

    defp auras(zone, guid) do
      {world_id, instance_id} = zone
      state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
      get_in(state, [Access.key(:player_info), guid, :auras]) || %{}
    end

    defp mine(zone, verb, guid),
      do: for({"ExplorerTrailblazing", {^verb, ^guid, _} = a} <- actions(zone), do: a)

    test "an Explorer running through a flag gets the buff and the flag leaves their view",
         %{zone: zone, flag: flag, at: {x, y, z} = at} do
      guid = player(zone, at, 3)
      refute flag in hidden(zone, guid)

      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
      assert eventually(fn -> mine(zone, :apply_aura, guid) != [] end, 3_000)
      assert mine(zone, :apply_aura, guid) == [{:apply_aura, guid, 46_279}]
      assert eventually(fn -> flag in hidden(zone, guid) end, 3_000)

      # run speed (UnitProperty 100) x1.3 and mount speed (191) x1.15, from 46279
      modifiers =
        for {_, %{spell4_id: 46_279, modifier: m}} <- auras(zone, guid),
            do: {m.property, Float.round(m.percentage, 2)}

      assert Enum.sort(modifiers) == [{100, 1.3}, {191, 1.15}]
    end

    test "a run back through a flag already taken gives one more stack, once",
         %{zone: zone, flag: flag, at: {x, y, z} = at} do
      guid = player(zone, at, 3)

      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
      assert eventually(fn -> flag in hidden(zone, guid) end, 3_000)
      assert length(mine(zone, :apply_aura, guid)) == 1

      # out of range, then back in
      Instance.player_moved(zone, guid, {x + 30.0, y, z}, nil)
      Process.sleep(700)
      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
      assert eventually(fn -> length(mine(zone, :apply_aura, guid)) == 2 end, 3_000)
      Process.sleep(1_000)
      assert length(mine(zone, :apply_aura, guid)) == 2
      assert flag in hidden(zone, guid)

      assert [2] =
               for(
                 {_, %{spell4_id: 46_279, modifier: %{property: 100}} = aura} <- auras(zone, guid),
                 do: Map.get(aura, :stacks, 1)
               )
    end

    # The flag was a speed pad (`Zone.SpeedPads`) as well as a scripted unit: a run straight over it gave
    # two stacks.
    test "one run over a flag gives one stack, however the Explorer moves about on it (#1314)",
         %{zone: zone, flag: flag, at: {x, y, z} = at} do
      guid = player(zone, at, 3)

      stacks = fn ->
        for {_, %{spell4_id: 46_279, modifier: %{property: 100}} = aura} <- auras(zone, guid),
            do: Map.get(aura, :stacks, 1) || 1
      end

      Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)
      Instance.player_moved(zone, guid, {x - 2.0, y, z}, nil)
      assert eventually(fn -> flag in hidden(zone, guid) end, 3_000)
      Process.sleep(700)
      assert Enum.sum(stacks.()) == 1

      Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)
      Process.sleep(700)
      assert Enum.sum(stacks.()) == 1
    end

    # The script's range is looked at every 250 ms: a mount is through it between two looks, so the movement counts.
    test "an Explorer who rushes past between two looks takes the flag, once (#1314)",
         %{zone: zone, flag: flag, at: {x, y, z} = at} do
      guid = player(zone, at, 3)

      Instance.player_moved(zone, guid, {x + 8.0, y, z + 3.0}, nil)
      Process.sleep(700)
      refute flag in hidden(zone, guid)

      Instance.player_moved(zone, guid, {x - 8.0, y, z + 3.0}, nil)
      assert eventually(fn -> flag in hidden(zone, guid) end, 3_000)
      Process.sleep(700)
      assert mine(zone, :apply_aura, guid) == [{:apply_aura, guid, 46_279}]

      stacks =
        for {_, %{spell4_id: 46_279, modifier: %{property: 100}} = aura} <- auras(zone, guid),
            do: Map.get(aura, :stacks, 1) || 1

      assert Enum.sum(stacks) == 1
    end

    test "rushing back past it within the boost's ten seconds gives one more stack",
         %{zone: zone, at: {x, y, z} = at} do
      guid = player(zone, at, 3)

      Instance.player_moved(zone, guid, {x + 8.0, y, z + 3.0}, nil)
      Process.sleep(700)
      Instance.player_moved(zone, guid, {x - 8.0, y, z + 3.0}, nil)
      assert eventually(fn -> length(mine(zone, :apply_aura, guid)) == 1 end, 3_000)

      Process.sleep(1_500)
      Instance.player_moved(zone, guid, {x + 8.0, y, z + 3.0}, nil)

      assert eventually(fn -> length(mine(zone, :apply_aura, guid)) == 2 end, 3_000),
             "the way back gave nothing"

      Process.sleep(700)
      assert length(mine(zone, :apply_aura, guid)) == 2
    end

    test "another path does not see the flags and takes nothing",
         %{zone: zone, flag: flag, at: {x, y, z} = at} do
      guid = player(zone, at, 1)
      assert eventually(fn -> flag in hidden(zone, guid) end, 3_000)

      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
      Process.sleep(1_000)
      assert mine(zone, :apply_aura, guid) == []
    end
  end
end
