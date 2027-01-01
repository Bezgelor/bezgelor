defmodule BezgelorWorld.Matching.OutpostM13WayBackTest do
  @moduledoc """
  Outpost M-13 (world 1319): the Exit Panel moves the group from the Steady Traveler to the asteroid once (262), and
  no walk leads there. One who dies on the asteroid, who was dead when the group left, or who joins late gets back to the
  group (`routes.holocrypts` of the instance data, `BezgelorWorld.HoloCrypt`, `Scripts.OutpostM13`): on veteran the
  gathering outside the mine (4701) waits for every member. The barracks gate is opened by a real use of its Door
  Controls, in a veteran run with two players.

  The death dialog offers what a server's does in an instance: the test build's Wake Here everywhere
  (`config/test.exs`, `wake_here_everywhere`) would hide all of this, so it is off here.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{Death, HoloCrypt}
  alias BezgelorWorld.Scripts.OutpostM13

  @world 1319
  @event 108
  @ship {9782.39, -932.67, 5269.56}
  @landing {-121.55, -520.33, -158.35}
  @krause {-237.32, -497.93, 22.18}
  @mine {-367.09, -534.4, 321.73}

  @controls 41_221
  @controls_at {-335.64, -501.54, 152.41}
  @gate 41_224
  @gate_at {-332.26, -503.97, 156.84}

  # The steps up to the datachrons, with what completes each (nil: by being in the cargo hold).
  @steps [{1441, 1}, {1442, nil}, {253, 12}, {254, 1}, {262, 1}, {1440, 1}, {656, 10}]

  setup do
    overrides = Application.get_env(:bezgelor_world, :death_overrides, %{})

    Application.put_env(
      :bezgelor_world,
      :death_overrides,
      Map.delete(overrides, :wake_here_everywhere)
    )

    on_exit(fn -> Application.put_env(:bezgelor_world, :death_overrides, overrides) end)
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp m13(difficulty) do
    start_zone(
      world_id: @world,
      instance_id: 895_000 + System.unique_integer([:positive]),
      instance: %{
        kind: :expedition,
        owner: {:solo, 1},
        difficulty: difficulty,
        defeated: []
      },
      scripts: [{:map, :all, OutpostM13, nil}, {:public_event, [@event], OutpostM13.Event, nil}]
    )
  end

  # A player on the ship; where the server sends it comes to the test as `{:to, name, location}`.
  defp join(zone, name, id) do
    test = self()
    conn = connection(spawn_link(fn -> relay(test, name) end))
    enter(zone, conn, position: @ship, id: id, health: 100_000_000)
  end

  defp relay(test, name) do
    receive do
      {:teleport_to, to} -> send(test, {:to, name, to})
      _ -> :ok
    end

    relay(test, name)
  end

  defp move(zone, player, position),
    do: Instance.player_moved(zone, player, position, {0.0, 0.0, 0.0})

  defp objective(zone, id) do
    states = (public_events(zone)[@event] || %{objective_states: []}).objective_states
    Enum.find(states, &(&1.id == id))
  end

  defp await_status(zone, id, status) do
    assert eventually(fn -> match?(%{status: ^status}, objective(zone, id)) end, 20_000),
           "objective #{id} is #{inspect(objective(zone, id))}, not #{status}"
  end

  # The steps from `from` to `to`, each done as it opens. (Clicks and kills through the GM interface, as in
  # expedition_zone_test.)
  defp steps(zone, players, from, to) do
    ids = Enum.map(@steps, &elem(&1, 0))

    wanted =
      Enum.slice(
        @steps,
        Enum.find_index(ids, &(&1 == from))..Enum.find_index(ids, &(&1 == to))//1
      )

    for {id, n} <- wanted do
      await_status(zone, id, :active)

      if n,
        do: assert(:ok = activity(zone, {:advance, @event, id, n})),
        else: for(p <- players, do: move(zone, p, wl(33_115)))

      await_status(zone, id, :succeeded)
    end
  end

  defp members(zone, n),
    do: assert(eventually(fn -> public_events(zone)[@event][:members] == n end, 10_000))

  # The event sends this player down with the group; the fake connection moves nobody, so the test does.
  defp goes_down(zone, name, player) do
    assert_receive {:to, ^name, %{world_id: @world, position: @landing}}, 10_000
    move(zone, player, @landing)
  end

  defp dead?(zone, player), do: match?({:ok, %{health: 0}}, Instance.get_entity(zone, player))

  defp dies(zone, player, position) do
    move(zone, player, position)
    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    assert eventually(fn -> dead?(zone, player) end, 5_000)
  end

  # Wake Here is not offered; the Holo-Crypt is. Where it sends the player.
  defp wakes(zone, name, player) do
    Instance.resurrect(zone, player, Death.flag(:wake_here))
    assert dead?(zone, player), "Wake Here is not offered in an instance"
    Instance.resurrect(zone, player, Death.flag(:holocrypt))
    assert_receive {:to, ^name, %{source: :holocrypt, world_id: @world, position: to}}, 5_000
    refute dead?(zone, player)
    to
  end

  test "the dead wake at the nearest place the group has reached, on the ship only while the group is there" do
    wake = fn at, reached ->
      ctx = %{world_id: @world, position: at, faction_id: 167}
      {:ok, %{position: to}, _label} = HoloCrypt.instance(ctx, &(&1 in reached))
      to
    end

    hall = {-292.0, -506.0, 137.0}
    camp = {-351.0, -510.0, 188.0}
    hive = {-351.43, -540.72, 431.76}

    assert wake.({9781.8, -945.0, 5186.5}, []) == @ship
    assert wake.({-180.0, -523.0, -100.0}, [262]) == @landing
    assert wake.(hall, [262]) == @landing
    assert wake.(hall, [262, 1440]) == @krause
    assert wake.({-180.0, -523.0, -100.0}, [262, 1440]) == @landing

    # (on normal the veteran steps are done as they open, with the gate still shut: no place beyond it yet)
    assert wake.(hall, [262, 1440, 656, 4701, 4697, 4700]) == @krause
    assert wake.(camp, [262, 1440, 656, 4701]) == @krause
    assert wake.(hive, [262, 1440, 656, 4701, 4697, 4700, 1439]) == @mine

    # One who is dead on the ship after the group has left it does not wake there.
    for reached <- [[262], [262, 1440], [262, 1440, 1439]],
        do: assert(elem(wake.(@ship, reached), 0) < 0.0)
  end

  test "the landing place is the one the Exit Panel takes the group to" do
    assert OutpostM13.Event.outpost_arrival().position == @landing
  end

  for {name, difficulty} <- [normal: 0, veteran: 1] do
    test "alone on #{name}: a death on the asteroid does not end the run" do
      zone = m13(unquote(difficulty))
      player = join(zone, :alone, 7_901)
      members(zone, 1)
      steps(zone, [player], 1441, 262)
      goes_down(zone, :alone, player)

      dies(zone, player, {-180.0, -523.0, -100.0})
      assert wakes(zone, :alone, player) == @landing
      move(zone, player, @landing)

      steps(zone, [player], 1440, 656)
      dies(zone, player, {-292.0, -506.0, 137.0})
      assert wakes(zone, :alone, player) == @krause
      assert script_errors(zone) == []
    end
  end

  test "veteran, two players: one uses the Door Controls, one dies and wakes, both gather beyond the gate" do
    zone = m13(1)
    [one, two] = players = [join(zone, :one, 7_901), join(zone, :two, 7_902)]
    members(zone, 2)
    steps(zone, players, 1441, 262)
    goes_down(zone, :one, one)
    goes_down(zone, :two, two)
    steps(zone, players, 1440, 656)
    await_status(zone, 4701, :active)

    # The real use of the controls, with the gate shut and 1439 not open yet.
    assert [gate] = creatures_of(zone, @gate, @gate_at, 1.0)
    refute open?(gate)

    assert eventually(
             fn -> match?([_], creatures_of(zone, @controls, @controls_at, 2.0)) end,
             5_000
           )

    # (their activate spell, 42455, is a 4 s cast from 3 m; the hive's young by the dead miners are put down first)
    [controls] = creatures_of(zone, @controls, @controls_at, 2.0)

    for id <- [69_084, 69_085],
        c <- creatures_of(zone, id, @controls_at, 200.0),
        do: damage(zone, c.entity.guid, one, 100_000_000)

    move(zone, one, {-335.0, -503.5, 151.7})
    Instance.activate_unit(zone, one, controls.entity.guid, :cast)

    assert eventually(
             fn ->
               match?([_], Enum.filter(creatures_of(zone, @gate, @gate_at, 1.0), &open?/1))
             end,
             15_000
           ),
           "the gate opens when the controls are used"

    # They are spent (issue #2698): the client is told, also one that comes into view of them later, and the server
    # refuses the next press.
    in_use = {:server_unit_in_use, <<controls.entity.guid::little-32, 1>>}

    assert eventually(
             fn ->
               [spent] = creatures_of(zone, @controls, @controls_at, 2.0)
               in_use in BezgelorProtocol.CreatureView.packets_for(spent)
             end,
             5_000
           )

    {world_id, instance_id} = zone
    %{zone_creatures: units} = :sys.get_state(Instance.via_tuple(world_id, instance_id))

    for player <- players,
        do: assert(BezgelorWorld.Zone.Creatures.busy?(units, controls.entity.guid, player))

    # One is through; the other dies in the hall. The gathering waits.
    move(zone, one, wl(49_538))
    assert eventually(fn -> match?(%{count: 1}, objective(zone, 4701)) end, 10_000)
    dies(zone, two, {-292.0, -506.0, 137.0})
    assert %{status: :active} = objective(zone, 4701)

    assert wakes(zone, :two, two) == @krause
    move(zone, two, wl(49_538))
    await_status(zone, 4701, :succeeded)
    await_status(zone, 4697, :active)
    assert script_errors(zone) == []
  end

  test "one who is dead when the group leaves the ship wakes on the asteroid" do
    zone = m13(1)
    [one, two] = players = [join(zone, :one, 7_901), join(zone, :two, 7_902)]
    members(zone, 2)
    steps(zone, players, 1441, 254)
    dies(zone, two, {9781.8, -945.0, 5150.0})
    steps(zone, players, 262, 262)
    goes_down(zone, :one, one)

    assert wakes(zone, :two, two) == @landing
    assert script_errors(zone) == []
  end

  test "one who is brought back to life on the ship after the group left is taken after it" do
    zone = m13(1)
    [one, two] = players = [join(zone, :one, 7_901), join(zone, :two, 7_902)]
    members(zone, 2)
    steps(zone, players, 1441, 254)
    dies(zone, two, {9781.8, -945.0, 5150.0})
    steps(zone, players, 262, 1440)
    goes_down(zone, :one, one)

    # (the group's own move goes to the dead one too, whose connection refuses it)
    assert_receive {:to, :two, %{position: @landing}}, 5_000
    assert {:ok, :revived} = Instance.death_admin(zone, two, :revive)
    assert_receive {:to, :two, %{world_id: @world, position: @krause}}, 25_000

    # The one who is with the group is left alone.
    refute_received {:to, :one, _}
    assert script_errors(zone) == []
  end

  test "a member who joins late is taken to the group, and the gathering can be done" do
    zone = m13(1)
    one = join(zone, :one, 7_901)
    members(zone, 1)
    steps(zone, [one], 1441, 262)
    goes_down(zone, :one, one)
    steps(zone, [one], 1440, 656)

    late = join(zone, :late, 7_903)
    members(zone, 2)
    move(zone, one, wl(49_538))
    assert eventually(fn -> match?(%{count: 1}, objective(zone, 4701)) end, 10_000)
    assert %{status: :active} = objective(zone, 4701)

    assert_receive {:to, :late, %{world_id: @world, position: @krause}}, 25_000
    move(zone, late, wl(49_538))
    await_status(zone, 4701, :succeeded)
    refute_received {:to, :one, _}
    assert script_errors(zone) == []
  end

  defp open?(gate), do: {12, 2, 4} in ServerEntityCreate.from_creature(gate).stats
end
