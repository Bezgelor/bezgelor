defmodule BezgelorWorld.Shiphand.FragmentZeroBlackBoxTest do
  @moduledoc """
  They Came from Fragment Zero! on veteran: "Locate the ship's Black Box somewhere on Fragment Zero" (4693). The box,
  Creature2 69834, is for veteran groups (its visibility prerequisite 14893 is the instance difficulty Veteran). It stands at
  one of the three places where the Jabbithole archive saw it, and using it (spell 1817) is the step.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Scripts.FragmentZero

  @event 680
  @objective 4693
  @black_box 69_834
  # x, z of the archive's three sightings
  @seen [{9979, -6229}, {9791, -6227}, {10_002, -5988}]

  defp zone(difficulty),
    do:
      start_zone(
        scripts: [
          {:map, :all, FragmentZero, nil},
          {:public_event, [@event], FragmentZero.Event, nil}
        ],
        instance: %{kind: :expedition, owner: nil, difficulty: difficulty, defeated: []}
      )

  defp start(difficulty) do
    zone = zone(difficulty)
    player = enter_sturdy(zone, connection(), position: wl(48_725), character: [level: 50])
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)
    advance(zone, @event, 4397)
    await_status(zone, @event, 4422, :active)
    {zone, player}
  end

  test "a veteran group finds one Black Box, at a place where it was seen, and using it is the step" do
    {zone, player} = start(1)
    await_status(zone, @event, @objective, :active)
    assert eventually(fn -> count_of(zone, @black_box) == 1 end, 5_000)

    [box] = creatures_of(zone, @black_box, {0.0, 0.0, 0.0}, 100_000.0)
    {x, _y, z} = box.entity.position

    assert Enum.any?(@seen, fn {sx, sz} -> abs(x - sx) < 1.5 and abs(z - sz) < 1.5 end),
           "the box stands at #{inspect(box.entity.position)}"

    at = box.entity.position
    move(zone, player, at)
    # (the zone takes the move before it takes the use: both go to its one process, in order)
    assert eventually(
             fn -> match?({:ok, %{position: ^at}}, Instance.get_entity(zone, player)) end,
             3_000
           )

    Instance.activate_unit(zone, player, box.entity.guid, :cast, 1)
    await_status(zone, @event, @objective, :succeeded, 6_000)

    # a step beside the way through the mission: the mission goes on where it was
    assert %{status: :active} = objective(zone, @event, 4422)
    assert script_errors(zone) == []
  end

  test "a veteran group that never finds it finishes the mission all the same" do
    {zone, _player} = start(1)
    await_status(zone, @event, @objective, :active)

    definition = Definitions.get(@event)
    template = BezgelorData.PublicEvents.template(@event)

    needed = fn id ->
      count = definition.counts[id] || Enum.find(template.objectives, &(&1.id == id)).count
      max(count || 1, 1)
    end

    # Every step of the way, in order (the first is done).
    for step <- tl(definition.sequence), id <- step do
      assert eventually(
               fn -> objective(zone, @event, id).status in [:active, :succeeded] end,
               10_000
             ),
             "step #{id} did not open: #{inspect(objective(zone, @event, id))}"

      if objective(zone, @event, id).status == :active,
        do: advance(zone, @event, id, needed.(id))

      await_status(zone, @event, id, :succeeded)
    end

    assert eventually(fn -> event(zone, @event).status == :success end, 3_000)
    refute objective(zone, @event, @objective).status == :succeeded
    assert map_size(event(zone, @event).medals) == 1
    assert_action(zone, {:match, :finish, :success})
    assert script_errors(zone) == []
  end

  test "a normal group is not asked for it" do
    {zone, _player} = start(0)
    # (phase 1's own creature is there, so the phase has begun)
    assert eventually(fn -> count_of(zone, 67_991) == 1 end, 5_000)
    assert count_of(zone, @black_box) == 0
    assert %{status: :inactive} = objective(zone, @event, @objective)
    assert script_errors(zone) == []
  end
end
