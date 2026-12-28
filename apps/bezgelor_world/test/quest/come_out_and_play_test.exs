defmodule BezgelorWorld.Quest.ComeOutAndPlayTest do
  @moduledoc """
  "Come Out and Play" (Exile 8095, Dominion 7681, issue 2536): the Luring Flare inside the crashed ship, at its exit,
  starts a holdout of three waves (`BezgelorData.QuestHoldouts`). Before, the flare stood at the ship's door outside.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry

  @pest 46_443
  @skulker 46_454
  @triturator 46_470
  @desolator 46_473
  @strain [@pest, @skulker, @triturator, @desolator]
  @waves [%{@pest => 4}, %{@skulker => 3}, %{@desolator => 1}]
  @patience 30_000

  # {quest, faction, flare, the holdout's step, its event, the circle's WorldLocation2, beside the flare}
  @sides [
    {8095, 167, 40_389, 14_619, 445, 32_386, {1998.0, -1530.1, -4262.0}},
    {7681, 166, 38_200, 13_973, 397, 29_999, {1503.0, -1529.8, -4260.0}}
  ]

  for {quest, faction, flare, step, event, circle, beside} <- @sides do
    describe "#{quest}" do
      @describetag side: %{quest: quest, faction: faction, flare: flare, step: step, event: event, circle: circle, beside: beside}

      test "the holdout is the step's event, started by the flare, round the client's circle at the exit", %{side: side} do
        assert %{start: {:use, flare}, event: event, world: 1061, position: {x, y, z}} = holdout = QuestHoldouts.get(side.step)
        assert {flare, event} == {side.flare, side.event}
        assert holdout.initial_spawn_time == 3_000
        assert holdout.max_time_between_waves == 30_000
        {:ok, circle} = Store.get_world_location(side.circle)
        assert abs(x - circle.position0) + abs(y - circle.position1) + abs(z - circle.position2) < 0.5

        {:ok, info} = Info.get(side.quest)
        refute ObjectiveRules.location_objective?(Enum.find(info.objectives, &(&1.id == side.step)))
      end

      # (three waves with the client's parser on every packet)
      @tag timeout: 180_000
      test "the flare brings the Pests, the Skulkers and the Desolator, whose death does the step", %{side: side} do
        id = 98_000 + 10 * System.unique_integer([:positive])
        MemoryStore.reset(id)
        on_exit(fn -> MemoryStore.reset(id) end)
        MemoryStore.save_quest(id, %{id: side.quest, state: 1, flags: 2, objectives: [0, 0], checklist: %{}, reset: nil})

        zone =
          start_zone(
            world_id: 1061,
            instance_id: 887_000 + System.unique_integer([:positive]),
            scripts: for({module, args} <- Registry.lookup(:map, 1061), do: {:map, :all, module, args})
          )

        guid =
          enter(zone, connection(),
            id: id,
            position: side.beside,
            character: [level: 48, faction_id: side.faction, race: 1],
            health: 5_000_000
          )

        :ok = BezgelorWorld.GodMode.set(guid, true)
        on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)

        assert [flare] = creatures_of(zone, side.flare, side.beside, 10.0)
        Instance.activate_unit(zone, guid, flare.entity.guid)

        for wave <- @waves do
          units = living(zone, side.beside, wave)
          assert [_, 0] = objectives(id, side.quest)
          for c <- units, do: damage(zone, c.entity.guid, guid, 10_000_000)
        end

        assert eventually(fn -> objectives(id, side.quest) == [1, 1] end, @patience)
      end
    end
  end

  defp living(zone, at, wave) do
    ours = fn ->
      for kind <- @strain, c <- creatures_of(zone, kind, at, 40.0), c.entity.health > 0, do: c
    end

    kinds = fn -> Enum.frequencies_by(ours.(), & &1.entity.creature_id) end
    assert eventually(fn -> kinds.() == wave end, @patience), inspect(kinds.())
    ours.()
  end

  defp objectives(id, quest),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == quest && &1.objectives))
end
