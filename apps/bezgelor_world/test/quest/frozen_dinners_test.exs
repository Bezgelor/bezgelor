defmodule BezgelorWorld.Quest.FrozenDinnersTest do
  @moduledoc """
  "Frozen Dinners" (Dominion 7068, Exile 7069; GitHub #3334, report 3732): the Stolen Supplies of Coldburrow Village and
  its cavern are the quest's crates (34055), each of which leaves four or five of the supplies, and the Signal Flare
  starts a holdout of four waves round three crates of its own (34061; `BezgelorData.QuestHoldouts`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.QuestHoldouts
  alias BezgelorWorld.Quest.{Info, KillDrops, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.Instance

  @world 1658
  @crate 34_055
  @defended 34_061
  @flare 34_062
  @scrounger 33_997
  @flare_at {-28123.3, -728.4, -29281.5}
  @patience 30_000

  # {quest, faction, race, the step that collects, the holdout's step}
  @sides [{7068, 166, 13, 12_995, 12_996}, {7069, 167, 1, 12_997, 12_998}]

  setup do
    id = 97_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 889_000 + System.unique_integer([:positive]),
        scripts:
          for({module, args} <- Registry.lookup(:map, @world), do: {:map, :all, module, args})
      )

    {:ok, id: id, zone: zone}
  end

  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp bags(zone),
    do: Enum.filter(Instance.loot_list(pid(zone)).drops, &(&1.drop.kind == :virtual))

  defp objectives(id, quest),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == quest && &1.objectives))

  defp on_quest(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        checklist: %{},
        reset: nil
      })

  defp enter_as(zone, id, {_, faction, race, _, _}, at) do
    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 50, faction_id: faction, race: race],
        health: 5_000_000
      )

    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp living(zone, creature),
    do: for(c <- creatures_of(zone, creature, @flare_at, 60.0), c.entity.health > 0, do: c)

  test "the quest's crates stand in the village and the cavern; the holdout's stand nowhere", %{
    zone: zone
  } do
    crates = creatures_of(zone, @crate, @flare_at, 1_000.0)
    assert length(crates) == 20
    assert creatures_of(zone, @defended, @flare_at, 1_000.0) == []
    # (no crate of another zone's quest)
    assert creatures_of(zone, 16_329, @flare_at, 1_000.0) == []

    # (nor do its attackers, and the ground round the flare is empty)
    assert creatures_of(zone, @scrounger, @flare_at, 1_000.0) == []

    skeech = [33_971, 33_972, 33_975, 33_977, @scrounger, 68_134]

    near =
      for c <- Instance.creatures_in_range(zone, @flare_at, 17.0, true), do: c.entity.creature_id

    assert @flare in near
    assert Enum.filter(near, &(&1 in skeech)) == []

    # (the three the archive saw closest to the flare are the holdout's)
    for c <- crates, do: assert(distance(c.entity.position, @flare_at) > 30.0)
  end

  for {quest, _, _, _, _} = side <- @sides do
    describe "#{quest}" do
      @describetag side: side

      test "a crate leaves four or five of the supplies, and taking them is the progress", %{
        id: id,
        zone: zone,
        side: side
      } do
        {quest, _, _, step, _} = side
        on_quest(id, quest, [0, 0])
        [crate | _] = creatures_of(zone, @crate, @flare_at, 1_000.0)
        guid = enter_as(zone, id, side, crate.entity.position)

        Instance.activate_unit(zone, guid, crate.entity.guid)
        assert eventually(fn -> bags(zone) != [] end, 5_000)
        assert [%{drop: %{item_id: 263, count: pieces}, members: [^guid]} = bag] = bags(zone)
        assert pieces in 4..5
        assert objectives(id, quest) == [0, 0]

        # (the same crate again holds nothing more)
        Instance.activate_unit(zone, guid, crate.entity.guid)
        collect_packets(2_500)
        assert length(bags(zone)) == 1

        Instance.loot(zone, guid, {:loot_item, bag.id})

        assert eventually(fn -> objectives(id, quest) == [pieces, 0] end, 3_000),
               inspect(objectives(id, quest))

        {:ok, info} = Info.get(quest)
        collect = Enum.find(info.objectives, &(&1.id == step))
        assert KillDrops.use_bag(collect, @crate, fn -> 0.0 end) == 4
        assert KillDrops.use_bag(collect, @crate, fn -> 0.999 end) == 5
        # (a kill keeps the general draw, and leaves its own)
        assert KillDrops.drops?(collect)
        refute KillDrops.use_leaves?(collect, @defended)
      end

      test "two crates leave two bags", %{id: id, zone: zone, side: side} do
        on_quest(id, elem(side, 0), [0, 0])
        [one, two | _] = creatures_of(zone, @crate, @flare_at, 1_000.0)
        guid = enter_as(zone, id, side, one.entity.position)
        Instance.activate_unit(zone, guid, one.entity.guid)
        assert eventually(fn -> length(bags(zone)) == 1 end, 5_000)
        Instance.player_moved(zone, guid, two.entity.position, {0.0, 0.0, 0.0})
        Instance.activate_unit(zone, guid, two.entity.guid)
        assert eventually(fn -> length(bags(zone)) == 2 end, 5_000)
      end

      test "the holdout is the step's own, started by the flare", %{side: {quest, _, _, _, step}} do
        assert %{start: {:use, @flare}, event: 339, type: 1, world: @world, vigor?: true} =
                 holdout = QuestHoldouts.get(step)

        assert holdout.max_time_between_waves == 30_000
        assert holdout.max_event_time == 240_000

        assert Enum.map(holdout.waves, & &1.spawns) ==
                 List.duplicate(List.duplicate({@scrounger, 1}, 3), 4)

        {:ok, info} = Info.get(quest)
        objective = Enum.find(info.objectives, &(&1.id == step))
        refute ObjectiveRules.event_stand_in?(objective)
        refute ObjectiveRules.location_objective?(objective)
      end

      # (four waves with the client's parser on every packet)
      @tag timeout: 240_000
      test "the flare brings three crates and four waves of three, whose last death does the step",
           %{id: id, zone: zone, side: side} do
        quest = elem(side, 0)
        on_quest(id, quest, [25, 0])
        before = pid(zone)
        {x, y, z} = @flare_at
        guid = enter_as(zone, id, side, {x + 1.5, y, z})

        # (standing there does nothing)
        collect_packets(3_000)
        assert objectives(id, quest) == [25, 0]
        assert living(zone, @scrounger) == []

        assert [flare] = creatures_of(zone, @flare, @flare_at, 5.0)
        Instance.activate_unit(zone, guid, flare.entity.guid)
        assert eventually(fn -> length(living(zone, @defended)) == 3 end, 5_000)

        yaws =
          for c <- living(zone, @defended),
              do:
                c.entity.rotation
                |> elem(0)
                |> Kernel.*(180 / :math.pi())
                |> round()
                |> Integer.mod(360)

        assert Enum.sort(yaws) == [0, 135, 235]

        for _wave <- 1..4 do
          assert eventually(fn -> length(living(zone, @scrounger)) == 3 end, @patience)
          assert objectives(id, quest) == [25, 0]
          for c <- living(zone, @scrounger), do: damage(zone, c.entity.guid, guid, 10_000_000)
          assert eventually(fn -> living(zone, @scrounger) == [] end, 3_000)
        end

        assert eventually(fn -> objectives(id, quest) == [25, 1] end, @patience)
        assert eventually(fn -> creatures_of(zone, @defended, @flare_at, 60.0) == [] end, 5_000)
        assert pid(zone) == before
      end

      test "the Scroungers go for the crates, not for a player who leaves them alone", %{
        id: id,
        zone: zone,
        side: side
      } do
        on_quest(id, elem(side, 0), [25, 0])
        {x, y, z} = @flare_at
        guid = enter_as(zone, id, side, {x + 1.5, y, z})
        [flare] = creatures_of(zone, @flare, @flare_at, 5.0)
        Instance.activate_unit(zone, guid, flare.entity.guid)

        assert eventually(
                 fn ->
                   Enum.any?(living(zone, @defended), &(&1.entity.health < &1.entity.max_health))
                 end,
                 15_000
               )

        # (nor are they shown in a fight, in which the client drops their frost; the Scroungers are)
        crates = for c <- living(zone, @defended), do: c.entity.guid

        fighting =
          for {:server_unit_entered_combat, <<unit::little-32, 1>>} <- collect_packets_for(2_000),
              do: unit

        assert length(fighting) >= 3
        assert Enum.filter(fighting, &(&1 in crates)) == []
      end
    end
  end

  defp distance({x, _, z}, {a, _, b}), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2)
end
