defmodule BezgelorWorld.Quest.NoRefundsTest do
  @moduledoc """
  No Refunds (6779, Ellevar, GitHub #1725): its four "Use Prototype Veggie Cannon N.0 to shoot veggies at the
  target near Glitterfur Caravan" steps (QuestObjective 10594-10597) are ActivateEntity with no `data` and no
  TargetGroup and a marker at the caravan, so they were places: arriving there after talking to Watti did them
  all and the quest was done. Each prototype (Spell4 34887, 35581, 35582, 35627) is now the step's quest
  ability, and its cast does the step (`BezgelorWorld.Scripts.NoRefunds`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Scripts.NoRefunds

  @quest 6779
  @steps [10_594, 10_595, 10_596, 10_597]
  @cannons [34_887, 35_581, 35_582, 35_627]
  @caravan {-2620.4, -799.0, -3722.5}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "the cannon steps are no places, and each prototype is its step's ability in turn" do
    {:ok, info} = Info.get(@quest)

    for o <- info.objectives, o.id in @steps do
      refute ObjectiveRules.location_objective?(o), "objective #{o.id} is done by arriving"
    end

    assert {34_887, 10_594} in Abilities.wanted(log([1, 0, 0, 0, 0]))
    refute {35_581, 10_595} in Abilities.wanted(log([1, 0, 0, 0, 0]))
    assert {35_581, 10_595} in Abilities.wanted(log([1, 1, 0, 0, 0]))
    assert MapSet.new() == Abilities.wanted(log([1, 1, 1, 1, 1]))

    for {step, cannon} <- Enum.zip(@steps, @cannons),
        do: assert(Abilities.designed_cast_objective(cannon) == step)
  end

  test "the target the steps speak of stands on their marker" do
    # Creature2 31716 "Veggie Cannon Marker" was never captured, so nothing stood there to shoot at (GitHub #2807).
    {:ok, at} = BezgelorData.Store.get(:world_locations, 24_474)

    assert [target] =
             Enum.filter(BezgelorWorld.DesignedSpawns.for_world(22), &(&1.creature_id == 31_716))

    assert target.quest_id == @quest
    [x, y, z] = target.position

    assert :math.sqrt((x - at.position0) ** 2 + (z - at.position2) ** 2) <= 1.0
    assert abs(y - at.position1) <= 2.0
  end

  test "the script is bound to the four prototypes" do
    for cannon <- @cannons,
        do: assert({NoRefunds, nil} in BezgelorWorld.Script.Registry.lookup(:spell, cannon))
  end

  test "at the caravan: arriving does nothing, each cannon's cast does its step" do
    id = 76_790 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [1, 0, 0, 0, 0],
      reset: nil
    })

    zone =
      start_zone(scripts: [{:spell, @cannons, NoRefunds, nil}])

    guid =
      enter(zone, connection(),
        id: id,
        position: @caravan,
        character: [level: 7, faction_id: 166, world_zone_id: 330]
      )

    collect_packets(200)
    Instance.player_moved(zone, guid, @caravan, nil)
    Process.sleep(500)
    assert progress(id) == [1, 0, 0, 0, 0]

    for {cannon, n} <- Enum.with_index(@cannons, 1) do
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: cannon,
        target_id: 0,
        client_cast_id: n
      })

      want = [1] ++ List.duplicate(1, n) ++ List.duplicate(0, 4 - n)

      assert eventually(fn -> progress(id) == want end, 6_000),
             "after #{cannon}: #{inspect(progress(id))}"

      Process.sleep(2_200)
    end
  end
end
