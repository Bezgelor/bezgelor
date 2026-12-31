defmodule BezgelorWorld.Script.RavenokRacerTest do
  @moduledoc """
  "Ravenok Racer" (Challenge 511, Ellevar; GitHub #3262): the timer ran, and there was nothing to ride and nobody to race. Two
  recordings of the retail race and the client's tables show it (`BezgelorWorld.Scripts.RavenokRacer`). It also started, and
  failed, for whoever walked up to Dio.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Scripts.RavenokRacer
  alias BezgelorWorld.Scripts.RavenokRacer.Course
  alias BezgelorWorld.Zone.Mounts

  @moduletag timeout: 180_000

  @challenge 511
  @runt 33_486
  @rivals [33_549, 33_550, 33_552]
  @boost 33_553
  @flag 33_547
  @rio 34_088
  @question 38_238
  @get_off 36_826
  @boosted 36_827
  @held 36_772
  @dominion 166
  @road 4289
  @camp {-2481.0, -763.9, -2941.0}
  @finish {-2348.5, -769.8, -3397.4}

  defmodule Hand do
    @moduledoc "Runs the actions a test gives it."
    use BezgelorWorld.Script, map: :none

    @impl true
    def on_timer({:run, actions}, _data, _ctx), do: actions
  end

  setup do
    Challenge.warm()

    zone =
      start_zone(
        world_id: 22,
        instance_id: 867_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, :all, RavenokRacer, nil},
          {:map, :all, Hand, nil},
          {:spell, [@get_off], RavenokRacer.GetOff, nil}
        ],
        load_timeout: 120_000
      )

    {:ok, zone: zone, guid: join(zone)}
  end

  defp join(zone, position \\ @camp) do
    guid =
      enter(zone, connection(),
        id: 78_000 + System.unique_integer([:positive]),
        position: position,
        health: 100_000,
        character: [level: 9, faction_id: @dominion, race: 5, world_zone_id: @road]
      )

    Instance.zone_entered(zone, guid, @road)
    guid
  end

  test "walking up to Dio starts nothing" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @challenge, 0)
    there = %{position: @camp, zones: [@road], world_id: 22}
    {s, _} = Challenge.arrived(s, now, %{there | position: {-2400.0, -760.0, -2960.0}})
    {s, _} = Challenge.arrived(s, now + 1_000, there)
    refute Challenge.active?(s, @challenge)
  end

  test "who gets on Runt has a ravenok of their own, a countdown and three rivals, and the clock runs from GO",
       %{
         zone: zone,
         guid: guid
       } do
    board(zone, guid)
    assert riding(zone, guid) == @runt
    parked = parked(zone)

    assert MapSet.member?(Instance.hidden_units(zone, guid), parked),
           "the parked one is out of the rider's view"

    {rx, _, rz} = parked_at = state(zone).zone_creatures.creatures[parked].entity.position
    {x, _, z} = state(zone).entities[guid].position
    assert distance({x, 0.0, z}, {rx, 0.0, rz}) < 1.0, "from where #{inspect(parked_at)} stands"
    assert eventually(fn -> length(units(zone, guid, @rivals)) == 3 end, 2_000)
    assert eventually(fn -> panels(zone, guid) == [298_308] end, 1_000)
    refute running?(zone, guid)
    starts = positions(zone, guid)

    assert eventually(
             fn -> panels(zone, guid) == [298_308, 298_309, 298_310, 298_311, 298_312] end,
             8_000
           )

    assert eventually(fn -> running?(zone, guid) end, 1_000)
    Process.sleep(2_000)

    for {creature, at} <- positions(zone, guid),
        do: assert(distance(at, starts[creature]) > 15.0, "#{creature} runs")
  end

  test "the rivals need 40, 50 and 60 s" do
    for {{_creature, _place, spline, metres, ms}, want} <-
          Enum.zip(RavenokRacer.rivals(), [40_000, 50_000, 60_000]) do
      assert ms == want
      nodes = BezgelorData.Store.get_spline_nodes(spline)
      points = Enum.map(nodes, &{&1.position0, &1.position1, &1.position2})

      assert_in_delta points
                      |> Enum.zip(tl(points))
                      |> Enum.map(fn {a, b} -> distance(a, b) end)
                      |> Enum.sum(),
                      metres,
                      3.0
    end
  end

  test "a boost is one rider's, once: twice the speed", %{zone: zone, guid: guid} do
    race(zone, guid)
    boosts = units(zone, guid, [@boost])
    assert length(boosts) == length(Course.boosts())

    {{fx, fy, fz}, {tx, _, tz}} = hd(Course.boosts())
    middle = {(fx + tx) / 2, fy, (fz + tz) / 2}
    first = Enum.min_by(boosts, &distance(where(zone, &1), middle))
    ride(zone, guid, middle)

    assert eventually(
             fn ->
               ride(zone, guid, where(zone, first) || middle)
               length(units(zone, guid, [@boost])) == length(boosts) - 1
             end,
             6_000
           )

    assert Enum.count(actions(zone), &match?({_, {:apply_aura, ^guid, @boosted}}, &1)) == 1
    ravenok = state(zone).player_info[guid].mount.guid

    assert eventually(fn -> {ravenok, 2.0} in speeds() end, 2_000),
           "the client moves the ravenok, at its own speed"

    assert 298_722 in panels(zone, guid)
  end

  test "through the finish: the challenge is won, the scene plays, and the course goes with it",
       %{zone: zone, guid: guid} do
    race(zone, guid)
    ride(zone, guid, @finish)

    assert eventually(
             fn -> Enum.any?(actions(zone), &match?({_, {:cinematic, ^guid, _}}, &1)) end,
             3_000
           )

    assert eventually(fn -> not running?(zone, guid) end, 3_000)
    assert riding(zone, guid) == @runt, "still in the saddle in the scene"
    assert eventually(fn -> riding(zone, guid) == nil end, 16_000)
    assert races(zone) == %{}
    assert eventually(fn -> units(zone, guid, [@boost, @flag]) == [] end, 2_000)
    assert length(units(zone, guid, @rivals)) == 3, "the rivals run on to the finish"

    timers = Enum.map(script(zone, "RavenokRacer").timers, &inspect/1) |> Enum.join(" ")

    for n <- 0..2,
        do: assert(timers =~ "{:home, #{guid}, #{n}}", "rival #{n} goes once it has come in")

    # A new race has three of its own, not those too.
    ride(zone, guid, @camp)
    board(zone, guid)
    assert eventually(fn -> length(units(zone, guid, @rivals)) == 3 end, 2_000)
    run(zone, [{:dismount, guid}])
    assert eventually(fn -> own(zone, guid) == [] end, 4_000)
  end

  test "a rival comes in after the player's race, and goes", %{zone: zone, guid: guid} do
    race(zone, guid)
    trigger(zone, "RavenokRacer", :on_timer, [{:home, guid, 0}, nil])
    assert eventually(fn -> length(units(zone, guid, @rivals)) == 2 end, 2_000)
  end

  test "what already speeds the rider up is the ravenok's from the start", %{
    zone: zone,
    guid: guid
  } do
    run(zone, [{:apply_aura, guid, @boosted}])
    board(zone, guid)
    ravenok = state(zone).player_info[guid].mount.guid
    assert eventually(fn -> {ravenok, 2.0} in speeds() end, 1_000)
  end

  test "who comes on a mount of their own changes over to Runt", %{zone: zone, guid: guid} do
    run(zone, [{:mount, guid, 22_404}])
    assert eventually(fn -> riding(zone, guid) == 22_404 end, 2_000)
    board(zone, guid)
    assert riding(zone, guid) == @runt
  end

  for how <- [:gets_off, :leaves, :dies] do
    test "a rider who #{how} half way has no race left, and can ride again", %{
      zone: zone,
      guid: guid
    } do
      race(zone, guid)

      case unquote(how) do
        :gets_off ->
          Instance.cast_spell(zone, guid, %{spell4_id: @get_off, client_cast_id: 9})

        :leaves ->
          Instance.leave(zone, guid)

        :dies ->
          run(zone, [{:hurt, guid, 10_000_000, hd(units(zone, guid, @rivals))}])
      end

      assert eventually(fn -> races(zone) == %{} end, 4_000)
      assert eventually(fn -> own(zone, guid) == [] end, 2_000)
      if unquote(how) != :leaves, do: refute(running?(zone, guid))
    end
  end

  test "who is off the ravenok during the countdown is out, and nothing starts", %{
    zone: zone,
    guid: guid
  } do
    board(zone, guid)
    run(zone, [{:dismount, guid}])
    assert eventually(fn -> races(zone) == %{} end, 3_500), "out at the next panel, before GO"
    refute held?(zone, guid)
    Process.sleep(4_500)
    refute Enum.any?(actions(zone), &match?({_, {:challenge, ^guid, _, @challenge}}, &1))
    assert own(zone, guid) == []
  end

  test "the rider is held until GO, on the ravenok the client moves", %{zone: zone, guid: guid} do
    board(zone, guid)
    assert eventually(fn -> held?(zone, guid) end, 1_000)
    ravenok = state(zone).player_info[guid].mount.guid
    assert @held in Mounts.shown_spells(state(zone).player_info[guid].mount)
    assert_receive {:sent, :server_unit_in_use, <<^ravenok::little-32, _::binary>>, _}, 2_000
    assert eventually(fn -> running?(zone, guid) end, 9_000)
    refute held?(zone, guid), "let go at GO, not at the next tick"
  end

  test "a challenge that runs before the race begins anew at GO", %{zone: zone, guid: guid} do
    run(zone, [{:challenge, guid, :start, @challenge}])
    assert eventually(fn -> running?(zone, guid) end, 3_000)
    before = ends_at(zone, guid)
    board(zone, guid)

    assert eventually(
             fn -> Enum.any?(actions(zone), &match?({_, {:follow_spline, _, _, _}}, &1)) end,
             9_000
           )

    assert eventually(
             fn -> running?(zone, guid) and ends_at(zone, guid) >= before + 5_000 end,
             2_000
           )
  end

  # The challenge's own look comes once a second and reaches 6 m.
  test "who crosses the finish 9 m beside its middle has won, at that moment", %{
    zone: zone,
    guid: guid
  } do
    race(zone, guid)
    {x, y, z} = @finish
    ride(zone, guid, {x + 9.0, y, z})
    assert eventually(fn -> completions(zone, guid) == 1 end, 700)
  end

  # The three stand there with "Raving Ravenok" done.
  test "a racer does not see the camp's own birds until the race is over", %{
    zone: zone,
    guid: guid
  } do
    # (the zone's own birds of those kinds are there for quest 6597 only: not for this player)
    placed = MapSet.new(Map.keys(state(zone).zone_creatures.creatures))

    run(
      zone,
      for(
        {creature, at, _spline, _m, _ms} <- RavenokRacer.rivals(),
        do: {:spawn, creature, at, tag: :camp, level: 9}
      )
    )

    camp = fn ->
      for {unit, c} <- state(zone).zone_creatures.creatures,
          c.entity.creature_id in @rivals,
          get_in(c, [:spawn_def, :only_for]) == nil,
          not MapSet.member?(placed, unit),
          do: unit
    end

    assert eventually(fn -> length(camp.()) == 3 end, 2_000)
    birds = MapSet.new(camp.())
    board(zone, guid)
    assert eventually(fn -> MapSet.subset?(birds, Instance.hidden_units(zone, guid)) end, 1_000)
    run(zone, [{:dismount, guid}])
    assert eventually(fn -> races(zone) == %{} end, 3_500)
    assert eventually(fn -> MapSet.disjoint?(birds, Instance.hidden_units(zone, guid)) end, 1_000)
  end

  test "two race at once, each against rivals of their own", %{zone: zone, guid: guid} do
    other = join(zone)
    board(zone, guid)
    Process.sleep(500)
    board(zone, other)
    assert eventually(fn -> map_size(races(zone)) == 2 end, 3_000)
    assert length(units(zone, guid, @rivals)) == 3 and length(units(zone, other, @rivals)) == 3
    assert units(zone, guid, @rivals) -- units(zone, other, @rivals) == units(zone, guid, @rivals)

    Instance.leave(zone, guid)
    assert eventually(fn -> own(zone, guid) == [] end, 3_000)
    assert length(units(zone, other, @rivals)) == 3
    assert units(zone, other, [@flag]) != []
  end

  test "Rio asks, and a yes takes the player back to the camp on his ravenok", %{
    zone: zone,
    guid: _guid
  } do
    guid = join(zone, {-2342.0, -770.5, -3410.0})
    [rio] = creatures_of(zone, @rio, @finish, 60.0)
    Instance.activate_unit(zone, guid, rio.entity.guid)
    assert_action(zone, {:player_cast, ^guid, @question, _})
    refute_receive {:connection_message, {:vehicle_route, _}}, 1_000
    trigger(zone, "RavenokRacer", :on_interaction_answer, [guid, @question, :failed])
    refute_receive {:connection_message, {:vehicle_route, _}}, 1_000
    trigger(zone, "RavenokRacer", :on_interaction_answer, [guid, @question, :succeeded])
    assert_receive {:connection_message, {:vehicle_route, route}}, 3_000
    {x, _, z} = route.destination.position
    assert distance({x, 0.0, z}, {-2468.9, 0.0, -2944.1}) < 2.0
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp parked(zone) do
    [runt | _] =
      creatures_of(zone, @runt, @camp, 20.0) |> Enum.reject(&get_in(&1, [:spawn_def, :only_for]))

    runt.entity.guid
  end

  # What the player's client was told of speeds so far: `{unit, MoveSpeedMultiplier}`.
  defp speeds do
    receive do
      {:sent, :server_entity_properties_update, data, _} ->
        <<unit::little-32, _::binary>> = data

        Process.put(:speeds, [
          {unit,
           if(:binary.match(data, <<2.0::little-float-32>>) != :nomatch, do: 2.0, else: 1.0)}
          | Process.get(:speeds, [])
        ])

        speeds()
    after
      0 -> Process.get(:speeds, [])
    end
  end

  defp board(zone, guid) do
    Instance.board_vehicle(zone, guid, parked(zone), 3, 0)
    assert eventually(fn -> is_map_key(races(zone), guid) end, 3_000), "a race"
  end

  defp race(zone, guid) do
    board(zone, guid)
    assert eventually(fn -> running?(zone, guid) end, 9_000)
  end

  defp run(zone, actions), do: trigger(zone, "Hand", :on_timer, [{:run, actions}, nil])

  defp held?(zone, guid),
    do:
      (Map.get(state(zone).player_info[guid], :auras) || %{})
      |> BezgelorWorld.Spell.Auras.stack_counts()
      |> Map.has_key?(@held)

  defp completions(zone, guid) do
    %{challenges: %{records: records}} = activity(zone, {:player_challenges, guid})
    records[@challenge].completion_count
  end

  defp ends_at(zone, guid) do
    %{challenges: %{active: %{@challenge => run}}} = activity(zone, {:player_challenges, guid})
    run.deadline
  end

  defp races(zone), do: script_state(zone, "RavenokRacer").races

  defp riding(zone, guid) do
    case get_in(state(zone).player_info, [guid, :mount]) do
      %{creature_id: creature} -> creature
      _ -> nil
    end
  end

  defp running?(zone, guid) do
    case activity(zone, {:player_challenges, guid}) do
      %{challenges: %{active: active}} -> is_map_key(active, @challenge)
      _ -> false
    end
  end

  # The living units spawned for this player alone.
  defp own(zone, guid) do
    for {unit, c} <- state(zone).zone_creatures.creatures,
        get_in(c, [:spawn_def, :only_for]) == guid,
        c.ai.state != :dead,
        do: {unit, c}
  end

  defp units(zone, guid, creatures),
    do: for({unit, c} <- own(zone, guid), c.entity.creature_id in creatures, do: unit)

  defp positions(zone, guid),
    do:
      for(
        {unit, c} <- own(zone, guid),
        c.entity.creature_id in @rivals,
        into: %{},
        do: {c.entity.creature_id, where(zone, unit)}
      )

  defp where(zone, unit) do
    with %{} = c <- state(zone).zone_creatures.creatures[unit],
         do:
           BezgelorWorld.Zone.CreatureCombat.current_position(
             c,
             System.monotonic_time(:millisecond)
           )
  end

  defp panels(zone, guid),
    do:
      for(
        {_, {:packet, ^guid, %ServerStoryPanelCustomShow{text_id: text}}} <- actions(zone),
        do: text
      )

  defp ride(zone, guid, to), do: Instance.player_moved(zone, guid, to, nil)
  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
