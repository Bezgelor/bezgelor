defmodule BezgelorWorld.Quest.VeggieLauncherTest do
  @moduledoc """
  Veggie Launcher (6601, Ellevar, GitHub #1429): "Shoot the Veggie Launcher at targets to lure the Prized Kurg Bull back
  to his pen" (QuestObjective 10499 and 10525-10528). Spell4 34617 is the five steps' quest ability, and the player's own
  bull (30983) runs to where each shot falls
  (`BezgelorWorld.Scripts.VeggieLauncher`).
  """
  use BezgelorWorld.ScriptCase, async: false

  # A zone of a continent can take up to a minute to load on a loaded machine.
  @moduletag timeout: 180_000

  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Registry

  @quest 6601
  @cannon 34_617
  @bull 30_983
  @target 30_989
  # Glitterfur Caravan, the area all five markers are in: the launcher fires only there (Spell4 34617, Prerequisite 13398,
  # InSubZone), and the area is what the client reports.
  @caravan 1901
  # The captured bull of those not on the quest.
  @other_bull 31_051
  # {step, its marker in the client}
  @steps [
    {10_499, 23_958},
    {10_525, 23_959},
    {10_526, 23_960},
    {10_527, 23_961},
    {10_528, 23_963}
  ]

  defp done(n), do: List.duplicate(1, n) ++ List.duplicate(0, 5 - n)

  defp quest(n, state \\ 1),
    do: %{id: @quest, state: state, flags: 2, objectives: done(n), reset: nil}

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  defp marker(n) do
    {:ok, at} = BezgelorData.Store.get(:world_locations, @steps |> Enum.at(n) |> elem(1))
    {at.position0, at.position1, at.position2}
  end

  # `n` steps done, the player by `position`.
  defp start(n, position, quest \\ nil) do
    id = 98_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, quest || quest(n))

    # (the scripts as the server finds them)
    scripts =
      for(
        {module, args} <- Registry.lookup(:spell, @cannon),
        do: {:spell, [@cannon], module, args}
      ) ++
        for {module, args} <- Registry.lookup(:map, 22),
            String.contains?(inspect(module), "VeggieLauncher"),
            do: {:map, [22], module, args}

    zone =
      start_zone(
        world_id: 22,
        instance_id: 892_000 + System.unique_integer([:positive]),
        scripts: scripts,
        load_timeout: 60_000
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 7, faction_id: 166],
        health: 5_000_000
      )

    Instance.zone_entered(zone, guid, @caravan)
    collect_packets(200)
    {id, zone, guid}
  end

  test "the launcher is on the tracker for the five steps, one at a time" do
    {:ok, info} = Info.get(@quest)

    for {o, n} <- Enum.with_index(info.objectives) do
      refute ObjectiveRules.location_objective?(o), "objective #{o.id} is a place"
      assert MapSet.to_list(Abilities.wanted(QuestLog.new([quest(n)]))) == [{@cannon, o.id}]
    end

    refute Abilities.allowed?(QuestLog.new([quest(5)]), @cannon)
  end

  test "five shots bring the bull from the field to its pen" do
    {id, zone, guid} = start(0, near(marker(0)))

    assert eventually(fn -> length(units(zone, @bull)) == 1 end, 5_000), "no bull"
    [other] = units(zone, @other_bull)
    [bull] = units(zone, @bull)
    assert distance(bull.entity.position, other.entity.position) < 1.0

    for n <- 0..4 do
      Instance.player_moved(zone, guid, near(marker(n)), nil)
      Process.sleep(500)
      assert progress(id) == done(n), "the step was done without a shot"
      assert [target] = units(zone, @target)
      assert distance(target.entity.position, marker(n)) < 1.5

      press(zone, guid, marker(n), n + 1)
      assert eventually(fn -> progress(id) == done(n + 1) end, 6_000), inspect(progress(id))

      assert eventually(
               fn ->
                 [bull] = units(zone, @bull)
                 match?(%{to: {_, _, _}}, bull.move) and distance(bull.move.to, marker(n)) < 1.0
               end,
               3_000
             ),
             "the bull does not run to shot #{n + 1}"

      Process.sleep(2_200)
    end

    assert units(zone, @target) == []
    assert %{state: 2} = id |> MemoryStore.dump() |> get_in([:quests, @quest])
    assert script_errors(zone) == []
  end

  test "a shot from farther off than the launcher reaches does nothing" do
    {x, y, z} = marker(0)
    {id, zone, guid} = start(0, {x + 40.0, y, z})
    press(zone, guid, {x + 38.0, y, z}, 1)
    Process.sleep(2_500)
    assert progress(id) == done(0)
  end

  test "come back in the middle, the bull stands by the last target; back with all done, in its pen" do
    {_id, zone, _guid} = start(2, near(marker(2)))
    assert eventually(fn -> length(units(zone, @bull)) == 1 end, 5_000)
    assert distance(hd(units(zone, @bull)).entity.position, marker(1)) < 1.5
    assert distance(hd(units(zone, @target)).entity.position, marker(2)) < 1.5

    {_id, zone, guid} = start(5, near(marker(4)), quest(5, 2))
    assert eventually(fn -> length(units(zone, @bull)) == 1 end, 5_000)
    assert distance(hd(units(zone, @bull)).entity.position, marker(4)) < 1.5
    assert units(zone, @target) == []

    Instance.leave(zone, guid)
    assert eventually(fn -> units(zone, @bull) == [] end, 5_000), "the bull goes with its player"
    assert script_errors(zone) == []
  end

  defp units(zone, creature), do: creatures_of(zone, creature, marker(2), 400.0)

  defp near({x, y, z}), do: {x + 10.0, y, z}

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp press(zone, guid, at, client_cast_id) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @cannon,
      target_id: 0,
      client_cast_id: client_cast_id,
      ground_position: at
    })
  end
end
