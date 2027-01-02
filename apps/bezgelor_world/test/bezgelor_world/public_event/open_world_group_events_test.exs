defmodule BezgelorWorld.PublicEvent.OpenWorldGroupEventsTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position}, _ctx),
    do: [{:spawn, creature_id, position, tag: :spawned}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.PublicEvent.OpenWorldGroupEventsTest do
  @moduledoc """
  Three events of the open world that a player could not do, each played from its start to its success in a real zone:

    * Arm a Geddon (185, Asteroid 3C48 in Farside): eight beacons, the Geddon, its defence, Graymatter;
    * Fate of the Frozen (872, Flurryfell in Arcterra): three ritualists, then Flamefoot the Heretic;
    * the Corrupted Cavern (533, Grimvault): an event whose place is that of the creature its text names.

  And their places against the client's own.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3, move: 3, objective: 3, wl: 1]

  alias BezgelorData.Store
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.PublicEvent.OpenWorldGroupEventsTest.Spawner

  @geddon_event 185
  @geddon 28_338
  @graymatter 28_311
  @spikehorde 28_316
  @burrow_hole 28_492
  # The hidden objective of each Power Beacon and its WorldLocation2.
  @beacons %{
    631 => 21_680,
    632 => 21_682,
    633 => 21_684,
    634 => 21_686,
    635 => 21_681,
    636 => 21_683,
    637 => 21_685,
    638 => 21_687
  }
  @crater 21_661
  @arrival 20_861
  @graymatters_place 21_773

  @frozen 872
  # The kill objective, its creature and the WorldLocation2 its QuestDirection points to.
  @ritualists [{5127, 72_450, 51_174}, {5128, 72_451, 51_175}, {5129, 72_452, 51_176}]
  @flamefoot {5130, 72_453, 51_177}
  @cave_entrance 51_130

  @cavern 533
  @eyestalk 56_801

  defp zone(id),
    do: start_zone(public_events: [Definitions.get(id)], scripts: [{:map, :all, Spawner, nil}])

  defp put_unit(zone, creature_id, position) do
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {creature_id, position}])

    assert [unit | _] =
             eventually(fn -> units(zone, creature_id, position, 1.0) end, 3_000) || [],
           "#{creature_id} does not stand"

    unit
  end

  # The living units of a creature within `range` of a place (nil: none).
  defp units(zone, creature_id, position, range) do
    found =
      for c <- creatures_of(zone, creature_id, position, range),
          c.ai.state != :dead,
          do: c.entity.guid

    if found != [], do: found
  end

  defp kill(zone, guid, player), do: damage(zone, guid, player, 2_000_000_000)

  defp status(zone, event, id), do: (objective(zone, event, id) || %{status: nil}).status

  defp await(zone, event, id, status) do
    assert eventually(fn -> status(zone, event, id) == status end, 6_000),
           "objective #{id} is #{inspect(objective(zone, event, id))}, not #{status}"
  end

  defp won?(zone, event), do: match?(%{^event => %{status: :success}}, public_events(zone))

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # Where the event puts a unit of an objective: its anchor and the offset of the spawn.
  defp places(event, objective) do
    %{anchor: {ax, ay, az}} = d = Definitions.get(event)

    for %{creature_id: id, offset: {x, y, z}} <- d.objective_spawns[objective],
        do: {id, {ax + x, ay + y, az + z}}
  end

  describe "Arm a Geddon (185)" do
    test "eight beacons, the Geddon, its defence and Graymatter, one after the other" do
      zone = zone(@geddon_event)
      geddon = put_unit(zone, @geddon, wl(@crater))
      graymatter = put_unit(zone, @graymatter, wl(@graymatters_place))
      player = enter_sturdy(zone, connection(), position: wl(@arrival))
      await(zone, @geddon_event, 643, :active)

      [last | first] = Map.keys(@beacons)

      for {id, n} <- Enum.with_index(first, 1) do
        move(zone, player, wl(@beacons[id]))
        await(zone, @geddon_event, id, :succeeded)
        assert %{count: ^n, status: :active} = objective(zone, @geddon_event, 643)
      end

      assert status(zone, @geddon_event, 624) == :inactive
      move(zone, player, wl(@beacons[last]))
      await(zone, @geddon_event, 643, :succeeded)
      await(zone, @geddon_event, 624, :active)

      assert units(zone, @spikehorde, wl(@crater), 100.0) == nil
      move(zone, player, wl(@crater))
      Instance.activate_unit(zone, player, geddon, :cast)
      await(zone, @geddon_event, 621, :active)

      assert hordes = eventually(fn -> units(zone, @spikehorde, wl(@crater), 100.0) end, 3_000)
      assert length(hordes) == 12
      for guid <- hordes, do: kill(zone, guid, player)
      await(zone, @geddon_event, 640, :active)

      kill(zone, graymatter, player)
      assert eventually(fn -> won?(zone, @geddon_event) end, 4_000)
      assert script_errors(zone) == []
    end

    test "its places are the client's: each beacon's own, and the Burrow Holes for the Spikehordes" do
      d = Definitions.get(@geddon_event)
      assert distance(d.anchor, wl(@crater)) < 0.1
      assert distance(d.anchor, wl(@arrival)) < d.radius

      template = BezgelorData.PublicEvents.template(@geddon_event)

      assert @beacons ==
               for(o <- template.objectives, o.id in 631..638, into: %{}, do: {o.id, o.location})

      holes =
        for z <- Store.get_all_spawn_zones(),
            z.world_id == template.world_id,
            s <- z.creature_spawns,
            s.creature_id == @burrow_hole,
            do: place(s.position)

      assert length(holes) == 4
      spawns = places(@geddon_event, 621)
      assert Enum.all?(spawns, &match?({@spikehorde, _}, &1))

      for hole <- holes,
          do: assert(Enum.any?(spawns, fn {_, at} -> distance(at, hole) < 0.1 end))
    end
  end

  describe "Fate of the Frozen (872)" do
    test "the ritualists stand from the start, Flamefoot comes when all three are dead" do
      zone = zone(@frozen)
      player = enter_sturdy(zone, connection(), position: wl(@cave_entrance))
      {heretic_step, heretic, heretics_place} = @flamefoot

      guids =
        for {step, creature, location} <- @ritualists do
          await(zone, @frozen, step, :active)
          assert [guid] = eventually(fn -> units(zone, creature, wl(location), 1.0) end, 3_000)
          guid
        end

      # (the countdown between two runs does not hold up the fight)
      assert status(zone, @frozen, 5150) == :inactive

      for {guid, {step, _, _}} <- Enum.zip(guids, @ritualists) do
        assert status(zone, @frozen, heretic_step) == :inactive
        assert units(zone, heretic, wl(heretics_place), 50.0) == nil
        kill(zone, guid, player)
        await(zone, @frozen, step, :succeeded)
      end

      await(zone, @frozen, heretic_step, :active)
      assert [guid] = eventually(fn -> units(zone, heretic, wl(heretics_place), 1.0) end, 3_000)
      kill(zone, guid, player)
      assert eventually(fn -> won?(zone, @frozen) end, 4_000)
      assert script_errors(zone) == []
    end

    test "each stands where the client points to, and the cave's entrance is in the area" do
      d = Definitions.get(@frozen)
      assert distance(d.anchor, wl(@cave_entrance)) < d.radius

      for {step, creature, location} <- [@flamefoot | @ritualists] do
        assert [{^creature, at}] = places(@frozen, step)
        assert distance(at, wl(location)) < 0.1, "#{creature} is not at #{location}"
      end
    end
  end

  describe "the Corrupted Cavern (533)" do
    test "it lies where the Creeping Eyestalks were captured, and is won when they are dead" do
      d = Definitions.get(@cavern)
      template = BezgelorData.PublicEvents.template(@cavern)

      captured =
        for z <- Store.get_all_spawn_zones(),
            z.world_id == template.world_id,
            s <- z.creature_spawns,
            s.creature_id == @eyestalk,
            do: place(s.position)

      assert length(captured) == 4
      for at <- captured, do: assert(distance(at, d.anchor) < d.radius)

      zone = zone(@cavern)
      guids = for at <- captured, do: put_unit(zone, @eyestalk, at)
      player = enter_sturdy(zone, connection(), position: d.anchor)
      await(zone, @cavern, 2437, :active)
      assert eventually(fn -> match?(%{units: 4}, public_events(zone)[@cavern]) end, 3_000)

      for guid <- guids do
        refute won?(zone, @cavern)
        kill(zone, guid, player)
      end

      assert eventually(fn -> won?(zone, @cavern) end, 4_000)
    end
  end

  defp place([x, y, z]), do: {x / 1, y / 1, z / 1}
  defp place({x, y, z}), do: {x / 1, y / 1, z / 1}
end
