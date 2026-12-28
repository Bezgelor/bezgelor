defmodule BezgelorWorld.Quest.FirebombTheForgesTest do
  @moduledoc """
  "Firebomb the Forges" (7911, Wilderrun; reports 666, 2012, 2510 and 3532, GitHub #3054). The Timed Explosives are planted
  on target signs (Creature2 38957) that lie on the hoods of the Kel Ulgar Forges (38061), where Jabbithole's users saw
  them. They were placed on the centres of the step's markers (out of reach), then 2 m beside the middle of each forge
  (inside it). A planted bomb (38052) blows the forge up 3 s later, and only then counts for the hidden step 14311
  (`BezgelorWorld.Scripts.FirebombTheForges`), as in https://www.youtube.com/watch?v=TgZX9iYvPZw&t=630.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.{DesignedSpawns, Script}
  alias BezgelorWorld.Quest.{ChecklistIndex, Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.FirebombTheForges

  @moduletag timeout: 300_000

  @quest 7911
  @sign 38_957
  @forge 38_061
  @bomb 38_052
  @wait 20_000
  # https://datacube.nexus/#/creatures/12347: x and z in whole metres, the fraction cut off.
  @seen [
    {3242, -3931},
    {3275, -3888},
    {3286, -3848},
    {3315, -3964},
    {3331, -4462},
    {3331, -4398},
    {3288, -4513},
    {3331, -4538},
    {3265, -4366},
    {3463, -4113},
    {3495, -4090},
    {3464, -4207},
    {3333, -3890},
    {3244, -4537},
    {3286, -3931},
    {3242, -3822},
    {3389, -3890},
    {3495, -4230}
  ]

  defp signs, do: Enum.filter(DesignedSpawns.for_world(22), &(&1.creature_id == @sign))

  defp forges do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(22)
    Enum.filter(spawns, &(&1.creature_id == @forge))
  end

  defp flat([x, _, z]), do: {x, z}
  defp apart({a, b}, {c, d}), do: :math.sqrt((a - c) ** 2 + (b - d) ** 2)

  describe "the data" do
    test "one sign for each forge, at one end of it and above it" do
      assert length(signs()) == length(forges())

      for forge <- forges() do
        near = Enum.filter(signs(), &(apart(flat(&1.position), flat(forge.position)) < 17.0))
        assert [%{position: [_, y, _] = at}] = near, "forge #{forge.id} has #{length(near)} signs"
        assert apart(flat(at), flat(forge.position)) > 6.0
        assert_in_delta y - Enum.at(forge.position, 1), 3.5, 3.0
      end
    end

    test "every sign seen on the live servers has one of ours at its metre, and one of ours was not seen" do
      ours = for %{position: [x, _, z]} <- signs(), do: {x, z}

      for {x, z} <- @seen do
        assert Enum.any?(ours, &(apart(&1, {x + 0.5, z - 0.5}) < 0.8)), "no sign at #{x}, #{z}"
      end

      assert length(ours) == length(@seen) + 1
    end

    test "a sign lies on the hood's face: tipped by 15 degrees or more, kept at its height" do
      for %{rotation: [_yaw, pitch, _roll]} = sign <- signs() do
        assert pitch < -0.26 and pitch > -0.78
        assert sign.keep_height
      end
    end

    test "signs and forges have a checklist bit each" do
      for units <- [signs(), forges()] do
        bits = units |> ChecklistIndex.assign() |> Enum.map(& &1.quest_checklist_idx)
        assert Enum.sort(bits) == Enum.to_list(0..18)
      end
    end

    test "the hidden step waits for the forges" do
      {:ok, %{objectives: [plant, destroyed]}} = Info.get(@quest)
      assert {plant.id, destroyed.id} == {14_310, 14_311}
      refute Info.undriven?(destroyed)
      # A hidden step nobody has units for still finishes by itself.
      assert Info.undriven?(%{destroyed | id: 13_391})
    end
  end

  test "/c why names the hidden step only when no visible one is left" do
    {:ok, info} = Info.get(@quest)

    assert ["Plant Timed Explosives" <> _] =
             BezgelorWorld.Why.Quest.unfinished(%{objectives: [2, 1]}, info)

    assert [hidden] = BezgelorWorld.Why.Quest.unfinished(%{objectives: [4, 3]}, info)
    assert hidden =~ "(3 of 4)"
  end

  describe "in Wilderrun" do
    setup do
      id = 78_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: 22,
          instance_id: 40_000 + System.unique_integer([:positive]),
          scripts: [{:map, 22, FirebombTheForges, nil}],
          load_timeout: 60_000
        )

      {:ok, id: id, zone: zone}
    end

    test "a bomb goes on the sign, and its explosion counts the forge", %{id: id, zone: zone} do
      save(id, [0, 0])
      sign = sign(zone, 0)
      guid = arrive(zone, id, sign)
      forge = forge_of(zone, sign)

      Instance.activate_unit(zone, guid, sign.entity.guid, :cast, 1)
      assert eventually(fn -> steps(id) == [1, 0] end, 5_000)

      assert [%{entity: bomb}] =
               eventually(
                 fn -> some(creatures_of(zone, @bomb, sign.entity.position, 1.0)) end,
                 1_000
               )

      assert bomb.rotation == sign.entity.rotation
      refute bit?(zone, guid, 1, forge)
      # As long as the detonation's cast.
      assert {:ok, %{cast_time: 3_000}} = Store.get(:spells, 41_142)
      assert_action(zone, {:timer, {:explosion, ^guid, _}, 3_000, _})

      assert eventually(fn -> steps(id) == [1, 1] end, 5_000)
      assert bit?(zone, guid, 1, forge)

      # Out of view 1.1 s after the blast, though its cast lasts as long as the player it caught is down.
      assert_action(zone, {:hide_from, :players, {:spawned, {:bomb, ^guid, _}}}, 1_600)
      assert eventually(fn -> bombs(zone, sign) == [] end, 8_000)
      assert script_errors(zone) == []
    end

    test "a used sign brings no second bomb", %{id: id, zone: zone} do
      save(id, [1, 1])
      sign = sign(zone, 0)
      guid = arrive(zone, id, sign)

      press = [
        %{guid: guid},
        Map.take(sign.entity, [:guid, :creature_id, :position, :rotation]),
        :activate
      ]

      trigger(zone, "FirebombTheForges", :on_activate, press)
      _ = Instance.info(zone)
      refute Enum.any?(actions(zone), &match?({_, {:spawn, @bomb, _, _}}, &1))
      assert bombs(zone, sign) == []
    end

    test "four forges, one after the other: a bomb on each, and done with the last explosion", %{
      id: id,
      zone: zone
    } do
      save(id, [0, 0])

      guid = arrive(zone, id, sign(zone, 1))

      for n <- 1..4 do
        sign = sign(zone, n)
        stand_by(zone, guid, sign)
        Instance.activate_unit(zone, guid, sign.entity.guid, :cast, n)
        assert eventually(fn -> steps(id) == [n, n - 1] end, 5_000)
        assert eventually(fn -> bombs(zone, sign) != [] end, 1_000)
        assert eventually(fn -> steps(id) == [n, n] end, 5_000)
      end

      assert state(id) == QuestLog.state(:achieved)
    end

    test "the quest is done with the fourth explosion, not with the fourth bomb", %{
      id: id,
      zone: zone
    } do
      save(id, [3, 3])
      sign = sign(zone, 5)
      guid = arrive(zone, id, sign)

      Instance.activate_unit(zone, guid, sign.entity.guid, :cast, 1)
      assert eventually(fn -> steps(id) == [4, 3] end, 5_000)
      assert state(id) == QuestLog.state(:accepted)
      assert eventually(fn -> state(id) == QuestLog.state(:achieved) end, 5_000)
      assert steps(id) == [4, 4]
    end

    test "an explosion the player missed is made up for on the way in, a burning fuse is not", %{
      id: id,
      zone: zone
    } do
      save(id, [2, 0])
      sign = sign(zone, 0)
      guid = arrive(zone, id, sign)
      trigger(zone, "FirebombTheForges", :on_enter_zone, [%{guid: guid}, 2071])
      assert eventually(fn -> steps(id) == [2, 2] end, 3_000)

      Instance.activate_unit(zone, guid, sign.entity.guid, :cast, 1)
      assert eventually(fn -> steps(id) == [3, 2] end, 5_000)
      trigger(zone, "FirebombTheForges", :on_enter_zone, [%{guid: guid}, 2071])
      Process.sleep(300)
      assert steps(id) == [3, 2]
      assert eventually(fn -> steps(id) == [3, 3] end, 5_000)
    end
  end

  test "the script is bound to Wilderrun" do
    assert Enum.any?(Script.Registry.lookup(:map, 22), &(elem(&1, 0) == FirebombTheForges))
  end

  defp bombs(zone, sign), do: creatures_of(zone, @bomb, sign.entity.position, 1.0)

  defp some([]), do: nil
  defp some(list), do: list

  defp save(id, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp quest(id), do: Enum.find(MemoryStore.load(id), &(&1.id == @quest))
  defp steps(id), do: quest(id).objectives
  defp state(id), do: quest(id).state

  # Is the checklist bit of `unit` in objective `index` set, as the client reads it?
  defp bit?(zone, guid, index, unit) do
    log = BezgelorWorld.CombatCase.zone_state(zone).player_info[guid].quests
    {:ok, %{objectives: objectives}} = Info.get(@quest)

    QuestLog.checklist_bit?(
      log.quests[@quest],
      Enum.at(objectives, index),
      index,
      unit.spawn_def.quest_checklist_idx
    )
  end

  defp sign(zone, n) do
    [x, y, z] = Enum.at(signs(), n).position
    assert [sign] = eventually(fn -> some(creatures_of(zone, @sign, {x, y, z}, 1.0)) end, @wait)
    sign
  end

  defp forge_of(zone, sign) do
    assert [forge] = creatures_of(zone, @forge, sign.entity.position, 20.0)
    forge
  end

  defp arrive(zone, id, sign) do
    guid =
      enter(zone, connection(),
        id: id,
        position: beside(sign),
        character: [faction_id: 166, level: 38],
        health: 500_000
      )

    stand_by(zone, guid, sign)
    guid
  end

  defp stand_by(zone, guid, sign) do
    near = beside(sign)
    facing = {Telegraph.angle_to(near, sign.entity.position), 0.0, 0.0}
    Instance.player_moved(zone, guid, near, facing)
    _ = collect_packets(300)
  end

  defp beside(%{entity: %{position: {x, y, z}}}), do: {x + 2.0, y, z}
end
