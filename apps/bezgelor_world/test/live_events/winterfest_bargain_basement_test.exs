defmodule BezgelorWorld.LiveEvents.WinterfestBargainBasementTest do
  @moduledoc """
  The Bargain Basement station of Protostar Winterfest's SuperMall (public event 679): the mall's
  units it counts and its own lines in the 679 definition, then what the engine does with them.

  Retail: "Everyone gather in front of the Bargain Basement store" (4609, a gather objective at
  WorldLocation2 49199), then "Gather the Protostar Limited-Edition Golden Plushies!" (4485, 40 of
  them, credited by collecting them) with "Find and retrieve the rare gold Protostar Bobbleheads"
  (4572, 5, optional) beside it and "Get all the Golden Plushies in the time limit!" (4608, four
  minutes, the station's gate, met with the count). The step order belongs to the 679 definition
  (`public_event_definitions.json`); these tests drive the station's own two steps.

  The units are the client's: Creature2 68341 "Golden Plushie" and 68415 "Golden Protostar
  Bobblehead", both of which the mall places (the second is a collectable unit, CreationTypeEnum 8).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Instances
  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @mall 3094
  @event 679
  @gather 4609
  @plushies 4485
  @bobbleheads 4572
  @timer 4608
  @main 4577

  @plushie 68_341
  @bobblehead 68_415

  @player %{guid: 0x2000_0001, character_id: 1, name: "Shopper", class: 1, path: 0, level: 20}

  # The definition as the server reads it: the station's lines from the data file, with the step
  # order the run plays (the order is the 679 definition's, driven by the run's own file).
  defp definition do
    Definitions.get(@event)
    |> Map.put(:sequence, [[@gather], [@plushies]])
    |> Map.put(:start, %{kind: :script})
  end

  defp started do
    {e, _out} = PublicEvent.new(Data.template(@event), definition(), 0)
    {e, _} = PublicEvent.join(e, @player, 0)
    e
  end

  # The group stands in front of the store: the gather objective succeeds and the station opens.
  defp at_the_station do
    {e, _out} = PublicEvent.tick(started(), 1_000, %{@gather => 1})
    e
  end

  defp gather(e, creature, n) do
    Enum.reduce(1..n, {e, []}, fn _, {e, out} ->
      {e, more} = PublicEvent.credit(e, @player.guid, {:activate, creature, []}, 2_000)
      {e, out ++ more}
    end)
  end

  defp transitions(out), do: for({:transition, t} <- out, do: t)

  # -- the mall's data -----------------------------------------------------------------------

  test "the mall places the forty plushies and the five bobbleheads the station counts" do
    placed =
      Instances.spawns(Instances.for_world(@mall), :normal)
      |> Enum.frequencies_by(& &1.creature_id)

    assert placed[@plushie] == 40, "the mall places #{placed[@plushie] || 0} golden plushies"

    assert placed[@bobblehead] == 5,
           "the mall places #{placed[@bobblehead] || 0} golden bobbleheads"

    # The bobbleheads are collectable units (the client's Collect activation), and the plushies are
    # plain units a shopper presses: that is how each is gathered.
    spawns = Instances.spawns(Instances.for_world(@mall), :normal)
    assert Enum.all?(spawns, &(&1.creature_id != @bobblehead or &1.entity_type == 8))
    assert Enum.all?(spawns, &(&1.creature_id != @plushie or &1.entity_type == 0))
  end

  test "the units the station counts are the ones the mall stands in the store" do
    in_store =
      for spawn <- Instances.spawns(Instances.for_world(@mall), :normal),
          spawn.creature_id in [@plushie, @bobblehead],
          do: spawn

    # The store's area is WorldLocation2 51215 (62 m round 344.122 -907.238 272.641): every unit
    # stands inside it, so a shopper gathering them stays in the station's store.
    assert length(in_store) == 45

    for %{id: id, position: {x, _, z}} <- in_store do
      assert :math.sqrt((x - 344.122) ** 2 + (z - 272.641) ** 2) <= 62.0,
             "#{id} stands outside the Bargain Basement (WorldLocation2 51215)"
    end
  end

  test "the data gives the station its credit, its four-minute gate and its optional bobbleheads" do
    d = Definitions.get(@event)

    assert %{activate: [@plushie]} = d.credit[@plushies]
    assert %{activate: [@bobblehead]} = d.credit[@bobbleheads]

    # The four-minute goal opens beside the count and is met with it. The bobbleheads open beside it
    # too but are not met with it: each one is worth 100 medal points, which a player who finds none
    # must not be given (corrected: they used to close with the station, scoring 100 for nothing).
    assert @timer in d.alongside[@plushies]
    assert @bobbleheads in d.alongside[@plushies]
    assert @timer in d.succeed_with[@plushies]
    refute @bobbleheads in d.succeed_with[@plushies]
    assert @bobbleheads in d.not_required
    # A station's gate may run out without failing the run, and it is not a step of the run.
    assert @timer in d.may_fail
    assert @timer in d.not_required
  end

  test "the station's script is bound to the event" do
    assert {BezgelorWorld.Scripts.Winterfest.BargainBasement, nil} in BezgelorWorld.Script.Registry.lookup(
             :map,
             @mall
           )
  end

  # -- the station at the engine -------------------------------------------------------------

  test "the gather in front of the store opens the station: the count beside the four-minute goal" do
    e = at_the_station()

    assert e.objectives[@gather].status == :succeeded
    assert e.objectives[@plushies].status == :active
    assert PublicEvent.required(e.objectives[@plushies]) == 40

    # The bobbleheads are optional and open with the count.
    assert e.objectives[@bobbleheads].status == :active
    assert e.objectives[@bobbleheads].def.category == :optional
    assert PublicEvent.required(e.objectives[@bobbleheads]) == 5

    # The gate opens with it and is not one of the steps the run waits for.
    assert e.objectives[@timer].status == :active
    assert e.objectives[@timer].def.failure_ms == 240_000
    assert e.status == :active
  end

  test "collecting a Golden Plushie counts one plushie, forty of them are the station" do
    e = at_the_station()
    assert PublicEvent.crediting(e, {:activate, @plushie, []}) == [@plushies]
    # A bobblehead is the other objective's, not the count's.
    assert PublicEvent.crediting(e, {:activate, @bobblehead, []}) == [@bobbleheads]

    {e, _} = gather(e, @plushie, 1)
    assert e.objectives[@plushies].count == 1
    assert e.objectives[@plushies].status == :active

    {e, out} = gather(e, @plushie, 39)
    assert e.objectives[@plushies].status == :succeeded
    assert e.objectives[@plushies].count == 40

    # In time: the four-minute goal succeeds with the count rather than running out.
    assert e.objectives[@timer].status == :succeeded
    assert Enum.any?(transitions(out), &match?({:objective, @timer, :succeeded, _}, &1))
    # A member's contribution is counted.
    assert PublicEvent.contribution(e, @player.character_id) > 0
  end

  test "the five bobbleheads are optional: the station is done without them and they add nothing" do
    e = at_the_station()

    {e, _} = gather(e, @plushie, 40)
    assert e.objectives[@plushies].status == :succeeded
    assert e.objectives[@timer].status == :succeeded

    # They stay open, optional and uncounted (corrected: closing with the station gave their 100 medal
    # points to a run that found none).
    assert e.objectives[@bobbleheads].status == :active
    assert e.objectives[@bobbleheads].count == 0
    # Forty plushies at the count's own credit each: the bobbleheads' medal points never counted.
    assert PublicEvent.contribution(e, @player.character_id) == 400
  end

  test "out of time: the four-minute goal fails and the count goes on to its forty" do
    e = at_the_station()
    activated_at = e.objectives[@timer].activated_at
    assert is_integer(activated_at)

    {e, out} = PublicEvent.tick(e, activated_at + 240_001, %{@gather => 1})
    assert e.objectives[@timer].status == :failed
    assert Enum.any?(transitions(out), &match?({:objective, @timer, :failed, _}, &1))

    # A goal that may fail does not fail the event, and it closes nothing: the plushies still count.
    assert e.status == :active
    assert e.objectives[@plushies].status == :active

    {e, _} = gather(e, @plushie, 39)
    assert e.objectives[@plushies].status == :active
    {e, _} = gather(e, @plushie, 1)
    assert e.objectives[@plushies].status == :succeeded
    assert e.objectives[@timer].status == :failed, "the missed time limit was made good"
  end

  # The run's event up to the Main Event, with the Basement its only station: the gather, the four minutes run
  # out when `late?`, then the plushies.
  defp played(late?) do
    definition = Stations.with_finished(Stations.definition(), [@gather])
    {e, _} = PublicEvent.new(Data.template(@event), Run.draw(definition, 1), 0)
    {e, _} = PublicEvent.join(e, @player, 1)

    e.definition.sequence
    |> List.flatten()
    |> Enum.take_while(&(&1 != @main))
    |> Enum.reduce(e, fn step, e ->
      {e, _} = PublicEvent.succeed(e, step, 10)
      if late? and step == @gather, do: elem(PublicEvent.fail(e, @timer, 12), 0), else: e
    end)
  end

  test "the four minutes cost their bonus points and nothing else: the station is won either way" do
    in_time = played(false)
    late = played(true)

    assert in_time.objectives[@timer].status == :succeeded
    assert late.objectives[@timer].status == :failed

    bonus = late.objectives[@timer].def.medal_points
    assert bonus > 0

    assert PublicEvent.medal_points(in_time) - PublicEvent.medal_points(late) == bonus,
           "the four minutes' #{bonus} points: #{PublicEvent.medal_points(in_time)} in time, " <>
             "#{PublicEvent.medal_points(late)} late"

    # The station's last step (the plushies) succeeds in time and late alike; the four minutes only decide
    # the bonus points above.
    assert in_time.objectives[@plushies].status == :succeeded
    assert late.objectives[@plushies].status == :succeeded

    assert Run.time_goal(Stations.definition(), @gather) == nil
  end

  # -- the station's script ------------------------------------------------------------------

  test "the plushies no longer hop away from a shopper (retail's do not flee, recordings I 12:16-15:04)" do
    script = BezgelorWorld.Scripts.Winterfest.BargainBasement

    for {name, arity} <- [
          hop: 2,
          station_over?: 1,
          startle_range: 0,
          hop_distance: 0,
          store_radius: 0,
          centre: 0
        ] do
      refute function_exported?(script, name, arity), "the script still has #{name}/#{arity}"
    end
  end

  test "the announcer's four lines are the recorded ones" do
    assert BezgelorWorld.Scripts.Winterfest.BargainBasement.lines() ==
             %{gather: 638_724, start: 638_753, in_time: 638_755, late: 638_751}
  end

  # -- the store's heights and the reach ----------------------------------------------------------

  # The store's floor is the y the mall places its other units at (the instance has no terrain file);
  # its ceiling is not in the client data and is taken as 6.0 m above (guess, designed-values.md).
  @floor -907.3
  @ceiling 6.0
  @jump_height 129
  @device 68_491
  @device_spell 80_318

  defp spawns_of(id),
    do:
      for(s <- Instances.spawns(Instances.for_world(@mall), :normal), s.creature_id == id, do: s)

  defp float(bits) do
    <<value::float-32>> = <<bits::32>>
    value
  end

  # The jump the client allows (UnitProperty2 129's default, metres) and the one the device gives: the
  # device's spell raises it by the factor of its UnitPropertyModifier row.
  defp jump_alone, do: BezgelorData.Store.unit_property_default(@jump_height)

  defp jump_with_device do
    row =
      BezgelorData.Store.get_spell4_effects(@device_spell)
      |> Enum.find(&(&1.effectType == 11 and &1.dataBits00 == @jump_height))

    jump_alone() * float(row.dataBits02)
  end

  test "the client's jump values: 2.5 m alone, 5.4 m with the device" do
    assert_in_delta jump_alone(), 2.5, 0.001
    assert_in_delta jump_with_device(), 5.375, 0.001
    assert jump_with_device() < @ceiling
  end

  test "the mall places the gravity device, one in the middle of the carpet and more in the store" do
    devices = spawns_of(@device)
    assert length(devices) >= 3

    assert Enum.any?(devices, fn %{position: {x, _, z}} ->
             :math.sqrt((x - 344.122) ** 2 + (z - 272.641) ** 2) < 1.0
           end),
           "no device in the middle of the round carpet"

    for d <- devices do
      assert d.entity_type == 32, "a device is a creature-type-20 unit with an activate spell"
      {x, _, z} = d.position
      assert :math.sqrt((x - 344.122) ** 2 + (z - 272.641) ** 2) <= 62.0
    end
  end

  # The touch sphere's radius: a plushie is taken by running or jumping through it (`Zone.PassThrough`).
  defp sphere do
    {:sphere, radius} = BezgelorWorld.Zone.PassThrough.touch_trigger(@plushie)
    radius
  end

  test "every plushie floats (keep_height) and can be reached with the device; about half need it" do
    plushies = spawns_of(@plushie)
    assert length(plushies) == 40
    heights = for %{position: {_, y, _}} = s <- plushies, do: {s, y - @floor}

    # A plushie is had when the player's jump brings them within the sphere of it: the jump's height
    # and the sphere's radius, not the point.
    alone = jump_alone() + sphere()
    with_device = jump_with_device() + sphere()

    for {s, h} <- heights do
      assert s.keep_height == true,
             "#{s.id} stands on the floor: it is placed with no keep_height"

      assert h >= 0.4, "#{s.id} is #{h} m above the floor: below the knee"
      assert h < @ceiling, "#{s.id} is #{h} m above the floor, at the ceiling (#{@ceiling} m)"

      assert h <= with_device,
             "#{s.id} is #{h} m up: out of reach of the jump with the device and the sphere (#{with_device} m)"
    end

    needs_device = Enum.count(heights, fn {_, h} -> h > alone end)

    assert needs_device in 16..24,
           "#{needs_device} of 40 plushies need the device (a jump alone reaches #{alone} m)"
  end

  test "the plushies are spread over the whole store, along its walls and over the shelf rows" do
    spots = for %{position: {x, _, z}} <- spawns_of(@plushie), do: {x - 344.122, z - 272.641}
    reach = for {x, z} <- spots, do: :math.sqrt(x * x + z * z)

    assert Enum.max(reach) <= 41.0, "a plushie stands #{Enum.max(reach)} m from the centre"

    assert Enum.max(reach) >= 38.0,
           "no plushie stands out along the walls (the farthest is #{Enum.max(reach)} m)"

    assert Enum.count(reach, &(&1 > 30.0)) >= 10,
           "fewer than ten plushies stand in the outer part of the store"

    for {x, z} <- spots, do: assert(abs(x) <= 41.0 and abs(z) <= 41.0)

    # More than a ring: the radii cover the store from the carpet to the wall.
    assert length(Enum.uniq(Enum.map(reach, &round(&1 / 5)))) >= 5
  end

  test "the heights, the ceiling and the devices are marked a guess, with the recording as the basis" do
    for s <- Instances.for_world(@mall)["spawns"], s["creature_id"] in [@plushie, @device] do
      assert s["provenance"] == "guess", "#{s["id"]} is not marked a guess"
      assert s["basis"] =~ "recordings", "#{s["id"]} names no recording as its basis"
    end
  end

  test "the plushies stand at least 5 m apart, so the touch sphere takes one at a time" do
    plushies = spawns_of(@plushie)

    for a <- plushies, b <- plushies, a.id < b.id do
      assert distance(a.position, b.position) >= 5.0,
             "#{a.id} and #{b.id} stand #{distance(a.position, b.position)} m apart"
    end
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
