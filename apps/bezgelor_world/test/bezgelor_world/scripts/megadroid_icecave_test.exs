defmodule BezgelorWorld.Scripts.MegadroidIcecaveTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, faction}, _ctx),
    do: [{:spawn, creature_id, position, %{faction: faction, keep_height: true}}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.MegadroidIcecaveTest do
  @moduledoc """
  Icecave of the Megadroid (public event 398, Whitevale; GitHub #379): no player could get into the cave, and the event
  in it had no definition.

  `BezgelorWorld.Scripts.MegadroidIcecave` joins the two Conspicuous Holes, and its `Event` plays the course: the
  generator, the Megadroid's three questions, the cultists and the Weak Spots, the Grand Poohbot. The units of the cave
  stand here where the capture of world 51 has them.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ClientGate, only: [assert_offered: 3]

  import BezgelorWorld.ShiphandHelpers,
    only: [await_status: 5, await_teleport: 0, enter_sturdy: 3, objective: 3, wl: 1]

  alias BezgelorData.{Store, UnitFlags}
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Scripts.MegadroidIcecave, as: Icecave
  alias BezgelorWorld.Scripts.MegadroidIcecaveTest.Spawner

  @event 398
  @whitevale 51
  @locus 2446

  @generator 46_665
  @cultists [46_544, 46_550]
  @megadroid 47_074
  @preacher 46_663
  @poohbot 47_119
  @weak_spot 46_741
  @hole 46_654

  @activate 1637
  @queries 1638
  @kill_cultists 1640
  @weak_spots 1644
  @dismantle 1647

  # The centre of the cave (the marker of three of the objectives), and the Poohbot's.
  @centre 38_251
  @pulpit 38_252

  # -- the zone --

  defp zone do
    start_zone(
      public_events: [Definitions.get(@event)],
      scripts: [
        {:map, :all, Spawner, nil},
        {:public_event, [@event], Icecave.Event, nil},
        {:creature, [@hole], Icecave, nil}
      ]
    )
  end

  # Where the capture of Whitevale has a creature, `[{position, faction}]`.
  defp captured(creature_id) do
    {:ok, zone} = Store.get_creature_spawns(@whitevale)

    for %{creature_id: ^creature_id} = s <- zone.creature_spawns,
        do: {position(s.position), s.faction1}
  end

  defp position([x, y, z]), do: {x / 1, y / 1, z / 1}
  defp position({x, y, z}), do: {x / 1, y / 1, z / 1}

  defp put_units(zone, creature_id) do
    places = captured(creature_id)
    assert places != [], "the capture has no #{creature_id}"

    for {at, faction} <- places,
        do: :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {creature_id, at, faction}])

    assert eventually(fn -> length(living(zone, creature_id)) == length(places) end, 5_000)
    places
  end

  defp living(zone, creature_id),
    do: Enum.filter(creatures_of(zone, creature_id, wl(@centre), 400.0), &(&1.ai.state != :dead))

  defp enter_cave(zone) do
    player = enter_sturdy(zone, connection(), position: wl(@centre))
    Instance.zone_entered(zone, player, @locus)
    await(zone, @activate, :active)
    player
  end

  defp await(zone, objective, status), do: await_status(zone, @event, objective, status, 20_000)

  defp kill(zone, unit, player),
    do: assert({:ok, :killed, _} = damage(zone, unit.entity.guid, player, 2_000_000_000))

  defp status(zone, id), do: objective(zone, @event, id).status

  defp use_generator(zone, player) do
    [generator] = living(zone, @generator)
    assert_offered(zone, player, generator)
    Instance.player_moved(zone, player, generator.entity.position, {0.0, 0.0, 0.0})
    Instance.activate_unit(zone, player, generator.entity.guid, :cast)
    await(zone, @activate, :succeeded)
  end

  defp answer(zone, player, vote) do
    assert eventually(fn -> match?(%{id: ^vote}, public_events(zone)[@event].vote) end, 15_000),
           "question #{vote} is not asked"

    Instance.activity(
      zone,
      player,
      {:vote, %{event_id: @event, vote_id: vote, team: 1, choice: 2}}
    )
  end

  # Kills the Weak Spots that stand until the objective is done: `{killed, the most that stood at once}`.
  defp break_weak_spots(zone, player, killed \\ 0, most \\ 0) do
    spots = eventually(fn -> standing_or_done(zone) end, 10_000)
    assert spots, "no Weak Spot came after #{killed}"

    if spots == :done do
      {killed, most}
    else
      kill(zone, hd(spots), player)
      break_weak_spots(zone, player, killed + 1, max(most, length(spots)))
    end
  end

  defp standing_or_done(zone) do
    if status(zone, @weak_spots) == :succeeded do
      :done
    else
      with [] <- living(zone, @weak_spot), do: nil
    end
  end

  test "from the generator to the Grand Poohbot" do
    zone = zone()

    for id <- [@generator, @megadroid, @preacher | @cultists], do: put_units(zone, id)
    [{pulpit, _}] = captured(@preacher)

    player = enter_cave(zone)
    assert status(zone, @queries) == :inactive

    # A cultist killed on the way to the generator is not lost.
    [early | _] = living(zone, hd(@cultists))
    kill(zone, early, player)

    use_generator(zone, player)
    await(zone, @queries, :active)

    for {vote, n} <- Enum.with_index(Icecave.Event.votes(), 1) do
      assert status(zone, @kill_cultists) == :inactive
      answer(zone, player, vote)
      assert eventually(fn -> objective(zone, @event, @queries).count == n end, 5_000)
    end

    await(zone, @kill_cultists, :active)
    await(zone, @weak_spots, :active)
    assert objective(zone, @event, @kill_cultists).count == 1

    assert {15, 8} = break_weak_spots(zone, player)
    assert eventually(fn -> living(zone, @weak_spot) == [] end, 5_000)
    assert status(zone, @dismantle) == :inactive

    for id <- @cultists, unit <- living(zone, id), do: kill(zone, unit, player)
    await(zone, @dismantle, :active)

    # The one who fights stands where the one who preached stood.
    assert [poohbot] = eventually(fn -> with [] <- living(zone, @poohbot), do: nil end, 5_000)
    assert poohbot.entity.level == 25
    assert living(zone, @preacher) == []
    {x, y, z} = pulpit
    {px, py, pz} = poohbot.spawn_position
    assert abs(x - px) < 1.0 and abs(y - py) < 1.0 and abs(z - pz) < 1.0

    kill(zone, poohbot, player)

    assert eventually(
             fn -> match?(%{@event => %{status: :success}}, public_events(zone)) end,
             5_000
           )

    assert script_errors(zone) == []
  end

  test "an event that is stopped takes its Weak Spots along" do
    zone = zone()
    _player = enter_cave(zone)

    for {id, n} <- [{@activate, 1}, {@queries, 3}],
        do: assert(:ok = activity(zone, {:advance, @event, id, n}))

    await(zone, @weak_spots, :active)
    assert eventually(fn -> length(living(zone, @weak_spot)) == 8 end, 5_000)

    assert :ok = activity(zone, {:stop, @event, :failure})
    assert eventually(fn -> living(zone, @weak_spot) == [] end, 5_000)
    assert script_errors(zone) == []
  end

  test "a Conspicuous Hole leads to the other end: into the cave, and out again" do
    zone = zone()
    holes = for {at, _faction} <- captured(@hole), do: at
    assert [inside, outside] = Enum.sort_by(holes, &elem(&1, 1))
    assert elem(outside, 1) - elem(inside, 1) > 200.0
    put_units(zone, @hole)

    player = enter_sturdy(zone, connection(), position: outside)

    for {hole, arrival} <- [{outside, 38_295}, {inside, 37_966}] do
      [unit] = creatures_of(zone, @hole, hole, 3.0)
      assert_offered(zone, player, unit)
      Instance.player_moved(zone, player, hole, {0.0, 0.0, 0.0})
      Instance.activate_unit(zone, player, unit.entity.guid, :cast)

      assert %{world_id: @whitevale, position: at} = await_teleport()
      assert at == wl(arrival)
    end

    # Each arrival lies near the hole at that end.
    assert distance(wl(38_295), inside) < 20.0
    assert distance(wl(37_966), outside) < 20.0
  end

  test "what has to be killed can be hit; the Poohbot who preaches cannot" do
    for id <- [@poohbot, @weak_spot | @cultists] do
      {flags, _} = UnitFlags.shown(id)
      assert Bitwise.band(flags, 1) == 0, "nobody can hit #{id}"
    end

    assert {flags, _} = UnitFlags.shown(@preacher)
    assert Bitwise.band(flags, 1) == 1
  end

  test "the Weak Spots' markers lie in the cave, inside the area of their objective" do
    {:ok, centre} = BezgelorData.get_world_location(@centre)
    assert length(Icecave.Event.places()) == 8

    for id <- Icecave.Event.places() do
      assert {:ok, %{worldId: @whitevale, worldZoneId: @locus}} =
               BezgelorData.get_world_location(id)

      assert distance(wl(id), wl(@centre)) < centre.radius
    end

    assert [{at, _}] = captured(@preacher)
    assert distance(at, wl(@pulpit)) < 1.0
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
