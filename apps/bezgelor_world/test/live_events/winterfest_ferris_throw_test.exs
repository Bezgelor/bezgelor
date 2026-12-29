defmodule BezgelorWorld.LiveEvents.WinterfestFerrisThrowTest.Steps do
  @moduledoc false
  # Plays the steps before the Ferris Wheel gather, as a group would: the test names a step and the
  # zone succeeds it (`{:public_event, :succeed, ...}`), so the run moves on to the station.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.WinterfestFerrisThrowTest do
  @moduledoc """
  The slanks of the Ferris Wheel Heights (SuperMall in the Sky, public event 679, world 3094), as retail
  played them (`winterfest-stations-recordings.md`, Ferris Wheel Heights): the Festive Slanks wander about
  the streets, and a destroyed nest lets its Nest Slanks run out. Before a nest is destroyed no Nest Slank
  stands in the world (`BezgelorWorld.Scripts.Winterfest.FerrisSlanks`).

  The nest's slank count is the script's own choice (the client's rows give none), so the tests read it from
  the script. A caught slank lies in the client's net (Spell4 77192, a Disable) and counts once
  (`BezgelorWorld.Scripts.Winterfest.FerrisNet`); the circuits walk on the terrain (a written heightmap of
  the map "ProtostarWinterfest").
  """
  use BezgelorWorld.ScriptCase, async: false

  setup do
    BezgelorWorld.SuperMallOpen.open()
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Scripts.Winterfest.FerrisSlanks
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @event 679
  @greeter 4388
  @greeter_marker 49_197

  @gather 4567
  @gather_marker 49_035
  @captures 4566
  @nests 4488
  @mall_slank 4489

  @throw 77_191
  @festive 68_121
  @net 77_192
  # The Festive Slank's Nest of the station: the catcher's constraints 277 take the 3 nearest within 5 m.
  @takes 3
  @reach 20.0

  defp run_view(zone) do
    case running(zone) do
      nil -> nil
      e -> e[:run]
    end
  end

  # Succeed the steps the drawn run plays before the Ferris Wheel gather. The station is drawn with
  # the others and the run plays it in its drawn place, after whatever it drew before: the gather
  # opens only when its step comes, so a test that wants it open plays what came first.
  defp play_steps_before_gather(zone) do
    steps =
      zone
      |> run_view()
      |> Map.fetch!(:sequence)
      |> Enum.take_while(&(@gather not in &1))

    for step <- steps, id <- step do
      assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, id}])

      assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, id)) end, 5_000) ||
               flunk("step #{id} before the gather is #{inspect(objective(zone, id))}")
    end

    _ = Instance.info(zone)
    :ok
  end

  # The definition the zone runs. The station is drawn by chance among the finished stations once
  # more than `run.draw` of them are finished, and this test is about the Ferris Wheel, so it
  # takes the real definition with `run.finished` led by this station: it is drawn in every run, with
  # up to `run.draw - 1` of the others (their steps are succeeded by name, as before the gather).
  defp definition do
    real = BezgelorWorld.PublicEvent.Definitions.get(@event)
    others = Enum.take(real.run.finished -- [@gather], real.run.draw - 1)
    BezgelorWorld.MallRunStations.with_finished(real, [@gather | others])
  end

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_401,
      public_events: [definition()],
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisWheel, nil},
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisSlanks, nil},
        {:spell, [77_191], BezgelorWorld.Scripts.Winterfest.FerrisNet, nil},
        {:map, [@mall], BezgelorWorld.LiveEvents.WinterfestFerrisThrowTest.Steps, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  defp objective(zone, id) do
    case running(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp on(zone, id), do: objective(zone, id).count

  # A player who has gathered at the Ferris Wheel Heights: the station's three objectives are open.
  # The station's gather is a step of the run, so the run plays whatever it drew before it first
  # (`play_steps_before_gather/1`); then it is the step open on the tracker, and walking to its
  # marker completes it.
  defp at_the_ferris_wheel do
    {zone, player, nil} = at_the_ferris_wheel(false)
    {zone, player}
  end

  # With `two?`, a second player (character 7702) is in the zone from the start and walks to the same markers.
  defp at_the_ferris_wheel(two?) do
    zone = zone()
    player = enter(zone, connection(), position: wl(47_085), character: [level: 20])

    second =
      if two?,
        do: enter(zone, connection(), id: 7_702, position: wl(47_085), character: [level: 20])

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    move(zone, player, wl(@greeter_marker))
    if second, do: move(zone, second, wl(@greeter_marker))
    _ = Instance.info(zone)

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @greeter)) end, 5_000) ||
             flunk("the greeting did not complete: #{inspect(objective(zone, @greeter))}")

    # The greeting done, the run plays its stations in the drawn order: the first drawn station's
    # first step opens, and the other station's waits. The Ferris Wheel Heights is a station like
    # the Bargain Basement, so its gather is open now only if this run drew it first.
    stations = run_view(zone).stations
    assert length(stations) == BezgelorWorld.MallRunStations.stations_in_run(definition())
    [first | rest] = stations
    first_step = first |> List.flatten() |> List.first()

    assert eventually(fn -> match?(%{status: :active}, objective(zone, first_step)) end, 5_000) ||
             flunk("the first station did not open: #{inspect(objective(zone, first_step))}")

    for group <- rest do
      waiting = group |> List.flatten() |> List.first()

      assert %{status: :inactive} = objective(zone, waiting),
             "station #{waiting} opened before its turn: #{inspect(objective(zone, waiting))}"
    end

    # (the gather does not open with the run: it waits its turn in the drawn order, and a group
    # plays what was drawn before it)
    if first_step != @gather do
      assert %{status: :inactive} = objective(zone, @gather)
      play_steps_before_gather(zone)
    end

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @gather)) end, 5_000) ||
             flunk("the Ferris Wheel gather step is #{inspect(objective(zone, @gather))}")

    move(zone, player, wl(@gather_marker))
    if second, do: move(zone, second, wl(@gather_marker))
    _ = Instance.info(zone)

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @gather)) end, 5_000) ||
             flunk("the Ferris Wheel gather step is #{inspect(objective(zone, @gather))}")

    for id <- [@captures, @nests, @mall_slank] do
      assert eventually(fn -> match?(%{status: :active}, objective(zone, id)) end, 5_000) ||
               flunk("objective #{id} is #{inspect(objective(zone, id))}, not active")
    end

    {zone, player, second}
  end

  defp slanks(zone), do: creatures_of(zone, @festive, {0.0, 0.0, 0.0}, 100_000.0)

  # (a slank that is gone is in no net)
  defp aura?(zone, guid) do
    case Instance.get_creature(zone, guid) do
      nil ->
        false

      creature ->
        Enum.any?(Map.get(creature, :auras) || %{}, fn {_, a} -> a.spell4_id == @net end)
    end
  end

  defp gone?(zone, guid), do: Enum.all?(slanks(zone), &(&1.entity.guid != guid))

  defp where(zone, guid) do
    [%{entity: %{position: at}}] = Enum.filter(slanks(zone), &(&1.entity.guid == guid))
    at
  end

  # A slank stands still at `at`: the circuit it walked is over (the test places the slanks it throws at).
  defp stand(zone, guid, at) do
    Instance.update_creature(zone, guid, fn creature ->
      ai = %{
        creature.ai
        | state: :idle,
          wander_enabled: false,
          patrol_enabled: false,
          patrol_waypoints: [],
          movement_path: [],
          movement_start_time: nil,
          patrol_pause_until: nil
      }

      %{creature | ai: ai, entity: %{creature.entity | position: at}}
    end)

    assert eventually(fn -> where(zone, guid) == at end, 2_000) ||
             flunk("the slank did not stand at #{inspect(at)}: #{inspect(where(zone, guid))}")
  end

  # Every Festive Slank stands far from the thrower, except those the test then places.
  defp clear_the_street(zone, {x, y, z}) do
    for {u, i} <- Enum.with_index(slanks(zone)),
        do: stand(zone, u.entity.guid, {x + 400.0 + i * 3.0, y, z})
  end

  defp netted(zone), do: for(u <- slanks(zone), aura?(zone, u.entity.guid), do: u.entity.guid)

  # The cast the real client sends for the catcher (a ground-targeted spell: Spell4TargetMechanics targetType 4):
  # no unit and the point of the reticle (ClientCastObjectiveAbility, `Handler.QuestHandler.CastObjectiveAbility`).
  # The cooldown of the catcher is 4 s, so a throw that follows another waits it out.
  defp throw_at(zone, player, point) do
    Instance.cast_objective_ability(zone, player, %{
      spell4_id: @throw,
      target_id: 0,
      client_cast_id: 700 + System.unique_integer([:positive]),
      ground_position: point,
      confirm_cast: true
    })

    _ = Instance.info(zone)
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))

  # The slanks within reach of the catcher's 5 m round the slank are stood away: a throw at one takes up to 3
  # (the throw tests that want several place them themselves).
  defp lone(zone, guid) do
    at = where(zone, guid)

    others =
      for u <- slanks(zone),
          u.entity.guid != guid,
          dist(u.entity.position, at) <= 8.0,
          do: u.entity.guid

    {x, y, z} = at
    for {other, i} <- Enum.with_index(others), do: stand(zone, other, {x + 400.0 + i * 3.0, y, z})
  end

  defp client_throw(zone, player, slank, stand) do
    guid = slank.entity.guid
    lone(zone, guid)
    {x, y, z} = where(zone, guid)
    move(zone, player, {x + stand, y, z})
    _ = Instance.info(zone)
    point = where(zone, guid)
    before = on(zone, @captures)

    throw_at(zone, player, point)

    assert eventually(fn -> on(zone, @captures) > before end, 3_000) ||
             flunk("a ground throw at a slank #{stand} m from the thrower credited nothing")

    assert on(zone, @captures) == before + 1
    assert eventually(fn -> aura?(zone, guid) end, 3_000) || flunk("the slank is not netted")
  end

  # Nothing counts and nothing is netted for a while after a throw that reached no one.
  defp assert_nothing_caught(zone, before) do
    refute eventually(fn -> on(zone, @captures) != before or netted(zone) != [] end, 1_500),
           "a throw that reached no slank caught one: #{inspect(objective(zone, @captures))}"
  end

  test "a ground-targeted throw lands on a slank 2 m from the thrower" do
    {zone, player} = at_the_ferris_wheel()
    [a | _] = slanks(zone)
    client_throw(zone, player, a, 2.0)
  end

  test "a ground-targeted throw lands on a slank 8 m from the thrower (the point it is aimed at)" do
    {zone, player} = at_the_ferris_wheel()
    [a | _] = slanks(zone)
    client_throw(zone, player, a, 8.0)
  end

  test "a ground-targeted throw lands on a slank 15 m from the thrower" do
    {zone, player} = at_the_ferris_wheel()
    [a | _] = slanks(zone)
    client_throw(zone, player, a, 15.0)
  end

  test "a point 10 m from every slank catches none, though one stands beside the thrower" do
    {zone, player} = at_the_ferris_wheel()
    {x, y, z} = base = wl(@gather_marker)
    clear_the_street(zone, base)
    [beside | _] = slanks(zone)
    stand(zone, beside.entity.guid, {x + 1.5, y, z})
    move(zone, player, base)
    _ = Instance.info(zone)

    before = on(zone, @captures)
    throw_at(zone, player, {x - 10.0, y, z})
    assert_nothing_caught(zone, before)

    # The same throw aimed at the slank beside the thrower catches it: the cast itself was allowed.
    Process.sleep(4_200)
    throw_at(zone, player, {x + 1.5, y, z})
    assert eventually(fn -> on(zone, @captures) == before + 1 end, 3_000)
    assert netted(zone) == [beside.entity.guid]
  end

  # The server pulls a ground point back to the spell's reach (`Spell.Caster.within_reach/3`: 20 m and 5 m of
  # margin), as the client's reticle stops there, so a slank well beyond it is not reached.
  test "a throw to a point 35 m away, beyond the reach, does not reach a slank there" do
    {zone, player} = at_the_ferris_wheel()
    {x, y, z} = base = wl(@gather_marker)
    clear_the_street(zone, base)
    [far | _] = slanks(zone)
    stand(zone, far.entity.guid, {x + @reach + 15.0, y, z})
    move(zone, player, base)
    _ = Instance.info(zone)

    before = on(zone, @captures)
    throw_at(zone, player, {x + @reach + 15.0, y, z})
    assert_nothing_caught(zone, before)

    # From 15 m away the same point is in reach, and the slank there is caught.
    Process.sleep(4_200)
    move(zone, player, {x + 20.0, y, z})
    _ = Instance.info(zone)
    throw_at(zone, player, {x + @reach + 15.0, y, z})
    assert eventually(fn -> on(zone, @captures) == before + 1 end, 3_000)
    assert netted(zone) == [far.entity.guid]
  end

  test "a throw takes the 3 nearest slanks within 5 m of its point, and each counts once" do
    {zone, player} = at_the_ferris_wheel()
    {x, y, z} = base = wl(@gather_marker)
    clear_the_street(zone, base)
    point = {x + 12.0, y, z}
    {px, py, pz} = point

    # Five slanks within 5 m (1, 2, 3, 4 and 4.5 m from the point) and one at 7 m.
    placed =
      for {u, d} <- Enum.zip(slanks(zone), [1.0, 2.0, 3.0, 4.0, 4.5, 7.0]) do
        stand(zone, u.entity.guid, {px, py, pz + d})
        {u.entity.guid, d}
      end

    nearest = for {guid, d} <- placed, d <= 3.0, do: guid
    move(zone, player, base)
    _ = Instance.info(zone)

    throw_at(zone, player, point)

    assert eventually(fn -> on(zone, @captures) == @takes end, 3_000) ||
             flunk("the throw counted #{on(zone, @captures)}, not #{@takes}")

    assert Enum.sort(netted(zone)) == Enum.sort(nearest)

    # Thrown again at the same point it counts nothing more: each slank counts once, and the three nearest
    # are still the ones it takes.
    Process.sleep(4_200)
    throw_at(zone, player, point)
    refute eventually(fn -> on(zone, @captures) != @takes end, 1_500)
    assert Enum.sort(netted(zone)) == Enum.sort(nearest)
  end

  # -- the net: how long a caught slank lies in it ---------------------------------------

  # Recording B of the Ferris Wheel Heights (3:24 to about 3:30): the net lasts 5 to 6 s, then the slank is gone.
  @net_ms 5_500

  test "a caught slank lies in its net for 5.5 s, then it is gone, and does not come back in this run" do
    {zone, player} = at_the_ferris_wheel()
    all = length(slanks(zone))
    [a | _] = slanks(zone)
    guid = a.entity.guid

    client_throw(zone, player, a, 3.0)
    caught = System.monotonic_time(:millisecond)

    # Held at the end of 4 s: still there, in its net.
    Process.sleep(4_000)
    assert aura?(zone, guid), "the net is off after 4 s"

    assert Map.get(Instance.get_creature(zone, guid), :busy) == true,
           "the net's SetBusy did not land"

    refute gone?(zone, guid), "the slank is gone after 4 s"

    assert eventually(fn -> gone?(zone, guid) end, 3_000) ||
             flunk(
               "the caught slank is still there #{System.monotonic_time(:millisecond) - caught} ms after"
             )

    elapsed = System.monotonic_time(:millisecond) - caught
    assert elapsed in (@net_ms - 500)..(@net_ms + 1_000), "the slank went after #{elapsed} ms"

    # Not back in this run: the others stand, and this one does not return.
    Process.sleep(3_000)
    assert length(slanks(zone)) == all - 1
    assert gone?(zone, guid)
    assert on(zone, @captures) == 1
    assert script_errors(zone) == []
  end

  test "a second run has all its slanks again, and they walk" do
    {zone, player} = at_the_ferris_wheel()
    all = length(slanks(zone))
    [a, b | _] = slanks(zone)
    client_throw(zone, player, a, 3.0)
    Process.sleep(4_100)
    client_throw(zone, player, b, 3.0)

    assert eventually(fn -> gone?(zone, a.entity.guid) and gone?(zone, b.entity.guid) end, 8_000) ||
             flunk("the caught slanks are still there")

    assert length(slanks(zone)) == all - 2

    # The next run's gather opens.
    assert :ok =
             trigger(zone, "FerrisSlanks", :on_public_event_objective, [
               @event,
               @gather,
               :active,
               0
             ])

    assert eventually(fn -> length(slanks(zone)) == all end, 5_000) ||
             flunk("#{length(slanks(zone))} slanks at the second run, not #{all}")

    # Asked again, nothing doubles.
    assert :ok =
             trigger(zone, "FerrisSlanks", :on_public_event_objective, [
               @event,
               @gather,
               :active,
               0
             ])

    _ = Instance.info(zone)
    assert length(slanks(zone)) == all

    # ...and they walk about, the new ones with the rest.
    before = Map.new(slanks(zone), &{&1.entity.guid, &1.entity.position})
    Process.sleep(4_000)
    after_ = Map.new(slanks(zone), &{&1.entity.guid, &1.entity.position})
    assert Enum.count(after_, fn {guid, at} -> Map.get(before, guid) != at end) > all / 2
    assert script_errors(zone) == []
  end

  test "a netted slank counts once: a throw at it within the net's time counts nothing more" do
    {zone, player} = at_the_ferris_wheel()
    {x, y, z} = base = wl(@gather_marker)
    clear_the_street(zone, base)
    [a | _] = slanks(zone)
    stand(zone, a.entity.guid, {x + 3.0, y, z})
    move(zone, player, base)
    _ = Instance.info(zone)

    throw_at(zone, player, {x + 3.0, y, z})
    assert eventually(fn -> on(zone, @captures) == 1 end, 3_000)
    assert eventually(fn -> aura?(zone, a.entity.guid) end, 3_000)

    # The catcher's cooldown is 4 s; the net lasts until 5.5 s.
    Process.sleep(4_100)
    _ = collect_packets(50)
    throw_at(zone, player, {x + 3.0, y, z})
    assert aura?(zone, a.entity.guid), "the net is gone before the second throw"

    assert Enum.any?(
             collect_packets_for(700),
             fn {op, _} -> op in [:server_spell_start, :server_spell_go] end
           ),
           "the second throw was not cast"

    assert on(zone, @captures) == 1
    assert script_errors(zone) == []
  end
end
