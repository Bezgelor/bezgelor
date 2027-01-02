defmodule BezgelorWorld.Quest.AugmentationCaseStudyTest do
  @moduledoc """
  Augmentation Case Study (7635, Exo-Site 14, Algoroc; GitHub #4361): Belle's Recording Consoles did their steps and Bolt, whom
  they summon to the cage, never came. He comes now for the player who used the console, scans the prisoner, says his line and
  is gone (`BezgelorWorld.Scripts.AugmentationCaseStudy`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.AugmentationCaseStudy

  @quest 7635
  # The console of each cage: step index => {creature, its captured place, progress before it, progress after it}.
  @consoles %{
    1 => {37_594, {4532.4, -1099.6, -4126.3}, [1, 0, 0, 0, 0, 0], [1, 1, 0, 0, 0, 0]},
    3 => {37_596, {4500.5, -1097.5, -4258.0}, [1, 1, 1, 0, 0, 0], [1, 1, 1, 1, 0, 0]},
    5 => {37_598, {4699.9, -1078.4, -4295.1}, [1, 1, 1, 1, 1, 0], [1, 1, 1, 1, 1, 1]}
  }

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  # (Alizar with its own creatures: the consoles and the prisoners)
  defp zone do
    start_zone(
      world_id: 51,
      instance_id: 851_000 + System.unique_integer([:positive]),
      scripts: [{:map, [51], AugmentationCaseStudy, nil}]
    )
  end

  defp at(zone, {x, y, z}, objectives) do
    id = 77_635_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: {x - 1.0, y, z},
        character: [level: 15, faction_id: 167],
        health: 100_000
      )

    collect_packets(300)
    {guid, id}
  end

  defp use_console(zone, guid, creature_id, place) do
    assert [console] = creatures_of(zone, creature_id, place, 3.0)
    Instance.activate_unit(zone, guid, console.entity.guid, :cast, 1)
  end

  for step <- [1, 3, 5] do
    test "the console of step #{step} brings its Bolt, who scans the prisoner, speaks and goes" do
      step = unquote(step)
      {console, place, before, done} = @consoles[step]
      cage = AugmentationCaseStudy.cages()[step]
      zone = zone()
      {guid, id} = at(zone, place, before)

      use_console(zone, guid, console, place)
      assert eventually(fn -> progress(id) == done end, 8_000), inspect(progress(id))

      assert eventually(fn -> creatures_of(zone, cage.bolt, cage.at, 1.0) != [] end, 2_000)
      assert [bolt] = creatures_of(zone, cage.bolt, cage.at, 1.0)
      assert bolt.spawn_def.only_for == guid

      # He scans that cage's own prisoner.
      assert [prisoner] = creatures_of(zone, cage.prisoner, cage.cage, 6.0)
      seen = prisoner.entity.guid
      assert eventually(fn -> scans(zone, seen) == 2 end, 8_000), inspect(actions(zone))

      line = cage.line

      assert eventually(
               fn -> Enum.any?(actions(zone), &match?({_, {:say, _, {:line, ^line}}}, &1)) end,
               6_000
             )

      assert eventually(fn -> creatures_of(zone, cage.bolt, cage.at, 5.0) == [] end, 9_000)
      assert script_errors(zone) == []
    end
  end

  test "each of two players has a Bolt of their own, and one who leaves takes theirs along" do
    {console, place, before, done} = @consoles[1]
    cage = AugmentationCaseStudy.cages()[1]
    zone = zone()
    {first, first_id} = at(zone, place, before)
    {second, second_id} = at(zone, place, before)

    use_console(zone, first, console, place)
    use_console(zone, second, console, place)

    assert eventually(fn -> progress(first_id) == done and progress(second_id) == done end, 9_000)

    owners = fn ->
      for(b <- creatures_of(zone, cage.bolt, cage.at, 1.0), do: b.spawn_def.only_for)
      |> Enum.sort()
    end

    assert eventually(fn -> owners.() == Enum.sort([first, second]) end, 2_000),
           inspect(owners.())

    Instance.remove_entity(zone, first)
    assert eventually(fn -> owners.() == [second] end, 3_000), inspect(owners.())
  end

  test "the consoles' own spell does the steps, not the script" do
    for objective <- [13_909, 13_910, 13_911],
        do: refute(BezgelorWorld.Script.Registry.owned_objective?(objective))
  end

  test "a step that is not a console's brings nobody" do
    {_console, place, _before, _done} = @consoles[1]
    zone = zone()
    {_guid, _id} = at(zone, place, [1, 0, 0, 0, 0, 0])

    for {_step, cage} <- AugmentationCaseStudy.cages(),
        do: assert(creatures_of(zone, cage.bolt, cage.at, 5.0) == [])
  end

  defp scans(zone, prisoner) do
    Enum.count(actions(zone), fn
      {_, {:cast, _, 45_403, ^prisoner}} -> true
      _ -> false
    end)
  end
end
