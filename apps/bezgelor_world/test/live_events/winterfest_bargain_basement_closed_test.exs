defmodule BezgelorWorld.LiveEvents.WinterfestBargainBasementClosedTest do
  @moduledoc """
  The Bargain Basement while the run does not finish it (4609 is not in `run.finished`): the store has
  no Golden Plushies, no Gravity Reduction Devices and no Golden Protostar Bobbleheads, so a shopper
  walking through the mall finds nothing of it standing. Its units are tied to the station by the event
  definition: the credit creatures of its groups and its `run.units` (the devices).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.PublicEvent.Run

  @moduletag timeout: 120_000

  @mall 3094
  @event 679
  @station 4609
  @units [68_341, 68_415, 68_491]

  setup do
    BezgelorWorld.SuperMallOpen.open()
    original = BezgelorWorld.OpenStation.close([@station])
    on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)
    :ok
  end

  test "the station is closed, and its plushies, bobbleheads and devices are closed with it" do
    definition = Stations.definition()
    assert @station not in definition.run.finished
    closed = Run.closed_creatures(definition)

    for id <- @units,
        do:
          assert(
            id in closed,
            "creature #{id} is not closed with the station: it would stand in the mall"
          )
  end

  test "no plushie, device or bobblehead stands in the mall while the station is closed" do
    placed = Instances.spawns(Instances.for_world(@mall), :normal)

    for id <- @units,
        do: assert(Enum.any?(placed, &(&1.creature_id == id)), "#{id} is placed nowhere")

    zone =
      start_zone(
        world_id: @mall,
        instance_id: 4_702,
        public_events: [Stations.definition()],
        scripts: Stations.zone_scripts(),
        instance: %{kind: :expedition, difficulty: 0, defeated: []}
      )

    assert is_tuple(zone)

    for id <- @units do
      assert creatures_of(zone, id, {0.0, 0.0, 0.0}, 100_000.0) == [],
             "creature #{id} of the closed Bargain Basement stands in the mall"
    end

    assert @event == 679
  end
end
