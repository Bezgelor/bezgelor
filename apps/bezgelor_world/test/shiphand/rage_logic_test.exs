defmodule BezgelorWorld.Shiphand.RageLogicTest do
  @moduledoc """
  Rage Logic in a real zone instance (ScriptCase), every packet checked by the client oracle when it is available: the vehicle
  choice on the Positron (event 213) takes the group down to the asteroid and begins event 214; the Ragebots and the thrusters, the
  Overseerbots, the factory, the signal relay, the teleporter (the group is taken to the corridor before Axiom's control room) and
  Axiom. The thrusters and the factory's machines are used by the player, as in the game, not advanced.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.{RageLogic, RageLogicAsteroid, RageLogicHack, RageLogicRam, RageLogicSpeeders}
  alias BezgelorWorld.Zone.{CreatureShield, Instance, Mounts}

  @lobby 213
  @event 214

  @scripts [
    {:map, :all, RageLogic, nil},
    {:map, :all, RageLogicAsteroid, nil},
    {:map, :all, RageLogicSpeeders, nil},
    {:public_event, [@event], RageLogic.Event, nil},
    {:spell, [43_616], RageLogicHack, nil},
    {:spell, [35_859], RageLogicRam, nil}
  ]

  defp zone, do: start_zone(scripts: @scripts)
  defp veteran_zone, do: start_zone(scripts: @scripts, instance: %{kind: :expedition, owner: nil, difficulty: 1, defeated: []})

  # The mission's own world: with the Positron's units (phase 0).
  defp ship do
    start_zone(
      world_id: 1627,
      instance_id: 896_000 + System.unique_integer([:positive]),
      instance: %{kind: :expedition, owner: {:solo, 1}},
      scripts: @scripts
    )
  end

  # On the asteroid, event 214 running.
  defp landed(zone \\ zone()) do
    player = enter_sturdy(zone, connection(), position: wl(24_958), id: 7_701)
    flush()
    assert eventually(fn -> event(zone, @lobby) end, 3_000)
    advance(zone, @lobby, 781)
    assert eventually(fn -> match?(%{status: :active}, event(zone, @event)) end, 10_000)
    {zone, player}
  end

  defp all(zone, id), do: creatures_of(zone, id, {0.0, 0.0, 0.0}, 100_000.0)
  defp living(zone, id), do: zone |> all(id) |> Enum.reject(&(&1.ai.state == :dead))
  defp kill(zone, guid), do: damage(zone, guid, player_guid(), 100_000_000)
  defp health(zone, guid), do: Instance.get_creature(zone, guid).entity.health
  defp whole(zone, guid), do: zone |> Instance.get_creature(guid) |> whole()

  # What is left of a creature's health and shield: {both together, health, shield}.
  defp whole(%{entity: %{health: health}} = creature) do
    {shield, _max} = CreatureShield.values(creature)
    {health + shield, health, shield}
  end

  defp health(zone, guid, :player), do: zone |> Instance.get_entity(guid) |> elem(1) |> Map.get(:health)

  defp hack(zone, player, %{entity: %{guid: guid, position: at}}, cast) do
    move(zone, player, at)
    Instance.cast_objective_ability(zone, player, %{spell4_id: 43_616, target_id: guid, client_cast_id: cast, confirm_cast: true})
  end

  # The player walks to each unit of the ids and uses it: every one counts once, and has an entry of the checklist of its own.
  defp use_each(zone, player, creature_ids, objective) do
    assert eventually(fn -> Enum.all?(creature_ids, &(count_of(zone, &1) > 0)) end, 10_000)
    units = Enum.flat_map(creature_ids, &creatures_of(zone, &1, {0.0, 0.0, 0.0}, 100_000.0))
    entries = Enum.map(units, & &1.spawn_def.quest_checklist_idx)
    assert Enum.sort(entries) == Enum.to_list(0..(length(units) - 1))

    for {unit, n} <- Enum.with_index(units, 1) do
      {x, y, z} = unit.entity.position
      # (the thrusters' spell has a cooldown of a second)
      Process.sleep(1_200)
      move(zone, player, {x + 3.0, y, z})
      Instance.activate_unit(zone, player, unit.entity.guid, :cast, n)

      counted? = fn ->
        answer_interactions(zone, player)
        match?(%{count: ^n}, objective(zone, @event, objective)) or match?(%{status: :succeeded}, objective(zone, @event, objective))
      end

      assert eventually(counted?, 10_000),
             "unit #{n} (#{unit.entity.creature_id}) did not count: #{inspect(objective(zone, @event, objective))}"
    end
  end

  # The machines' spells open the client's interaction window: the player finishes it, as the client answers.
  defp answer_interactions(zone, player) do
    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, player, cast_id, 3)
        Instance.client_side_interaction(zone, player, cast_id, 1)
        answer_interactions(zone, player)
    after
      0 -> :ok
    end
  end

  # A quest the test character holds before entering, with its one step at 0.
  defp hold(quest_id) do
    on_exit(fn -> MemoryStore.reset(7_701) end)

    MemoryStore.save_quest(7_701, %{id: quest_id, state: 1, flags: 0, objectives: [0], reset: nil})
  end

  defp held(quest_id), do: MemoryStore.dump(7_701).quests[quest_id]

  test "the vehicle choice begins the assault; the assault ends with Axiom; gold with every optional objective" do
    # "Expedition: Rage Logic" (6837), and "Expedition: Evil from the Ether!" (10114), whose step
    # names the same placeholder unit.
    hold(6837)
    hold(10_114)
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(24_958), id: 7_701)
    flush()

    # The Positron: event 213, one objective.
    assert eventually(fn -> event(zone, @lobby) end, 3_000)
    assert %{status: :active} = objective(zone, @lobby, 781)
    assert event(zone, @event) == nil
    advance(zone, @lobby, 781)
    assert eventually(fn -> match?(%{status: :active}, event(zone, @event)) end, 10_000)
    down = await_teleport()
    assert_in_delta elem(down.position, 0), elem(wl(24_756), 0), 1.0

    assert held(6837).objectives == [0],
           "the vehicle choice (213) is not the end of the expedition"

    # The asteroid: the Ragebots, the thrusters and the scanners from the start of event 214; the Overseerbots and the
    # Drillers are not on the tracker yet, and the infected Freebots' objective never is.
    for id <- [783, 784, 1493, 4704], do: assert(%{status: :active} = objective(zone, @event, id))
    for id <- [786, 787, 788, 789, 1496, 1499], do: assert(%{status: :inactive} = objective(zone, @event, id))
    assert eventually(fn -> count_of(zone, 43_827) == 6 and count_of(zone, 32_365) == 3 end, 10_000)

    # A kill is credit like any other (a Ragebot Swarmer is on the surface).
    swarmer = hd(creatures_of(zone, 32_302, {0.0, 0.0, 0.0}, 100_000.0))
    damage(zone, swarmer.entity.guid, player_guid(), 100_000_000)
    assert eventually(fn -> match?(%{count: 1}, objective(zone, @event, 783)) end, 10_000)

    kill_all(zone, [43_827])
    await_status(zone, @event, 1493, :succeeded)

    # The Overseerbots come when the Ragebots are done.
    assert count_of(zone, 44_232) == 0
    advance(zone, @event, 783, 50)
    await_status(zone, @event, 783, :succeeded)
    await_status(zone, @event, 1499, :active)
    assert eventually(fn -> count_of(zone, 44_232) == 3 end, 10_000)
    kill_all(zone, [44_232])
    await_status(zone, @event, 1499, :succeeded)

    # With the Ragebots done, the three thrusters open the factory's door (phase 2 comes in when 786 opens).
    use_each(zone, player, [32_365], 784)
    await_status(zone, @event, 784, :succeeded)
    await_status(zone, @event, 786, :active)
    assert eventually(fn -> count_of(zone, 32_420) == 1 and count_of(zone, 44_528) == 2 and count_of(zone, 43_273) > 0 end, 10_000)
    move(zone, player, wl(36_417))
    await_status(zone, @event, 786, :succeeded)

    # The factory: six machines, twenty defenders; the Drillers hacked for the medal.
    for id <- [787, 789, 1496], do: await_status(zone, @event, id, :active)
    use_each(zone, player, [44_528, 32_422, 32_423], 787)
    await_status(zone, @event, 787, :succeeded)
    advance(zone, @event, 789, 20)
    await_status(zone, @event, 789, :succeeded)
    advance(zone, @event, 1496, 3)
    assert %{status: :inactive} = objective(zone, @event, 788)

    # The signal relay, the teleporter: the group is taken to Axiom's control room (phase 3).
    advance(zone, @event, 1529)
    await_status(zone, @event, 790, :active)
    move(zone, player, wl(24_994))
    await_status(zone, @event, 790, :succeeded)
    up = await_teleport()
    assert_in_delta elem(up.position, 0), elem(wl(24_962), 0), 1.0
    assert eventually(fn -> count_of(zone, 32_326) == 1 end, 10_000)
    move(zone, player, wl(51_033))
    await_status(zone, @event, 5107, :succeeded)

    # Axiom.
    await_status(zone, @event, 791, :active)
    kill_all(zone, [32_326])
    assert eventually(fn -> match?(%{status: :success}, event(zone, @event)) end, 10_000)
    assert event(zone, @event).medals == %{7_701 => 3}

    # The end of the run does its quest, and not the other expedition's.
    assert eventually(fn -> held(6837).objectives == [1] end, 5_000),
           "6837 is not done: #{inspect(held(6837))}"

    assert held(6837).state == QuestLog.state(:achieved)
    assert held(10_114).objectives == [0]
    assert_action(zone, {:match, :finish, :success})
    assert_packets_accepted()
  end

  test "the way into the factory opens when the Ragebots and the thrusters are both done" do
    {zone, player} = landed()
    use_each(zone, player, [32_365], 784)
    await_status(zone, @event, 784, :succeeded)
    assert %{status: :active} = objective(zone, @event, 783)
    assert %{status: :inactive} = objective(zone, @event, 786)
    advance(zone, @event, 783, 49)
    assert %{status: :active} = objective(zone, @event, 783)
    assert %{status: :inactive} = objective(zone, @event, 786)
    advance(zone, @event, 783, 1)
    await_status(zone, @event, 786, :active)
  end

  test "ending the vehicle choice does not end the match" do
    {zone, _player} = landed()
    refute Enum.any?(actions(zone), &match?({_, {:match, :finish, _}}, &1))
  end

  test "the Overseerbots count when all three fall within the minute; else the fallen ones are back and the count is 0" do
    {zone, _player} = landed()
    advance(zone, @event, 783, 50)
    await_status(zone, @event, 1499, :active)
    assert eventually(fn -> length(living(zone, 44_232)) == 3 end, 10_000)
    places = fn -> zone |> living(44_232) |> Enum.map(& &1.entity.position) |> Enum.map(fn {x, _, z} -> {round(x), round(z)} end) |> Enum.sort() end
    before = places.()

    # Two of three, and the minute is over.
    for c <- Enum.take(living(zone, 44_232), 2), do: kill(zone, c.entity.guid)
    assert eventually(fn -> match?(%{count: 2}, objective(zone, @event, 1499)) end, 5_000)
    assert_action(zone, {:timer, :overseers, 60_000})
    trigger(zone, "RageLogicAsteroid", :on_timer, [:overseers, nil])
    assert eventually(fn -> length(living(zone, 44_232)) == 3 end, 5_000)
    assert %{status: :active, count: 0} = objective(zone, @event, 1499)
    assert places.() == before
    assert Enum.count(living(zone, 44_232), &match?(%{script_flags: %{no_loot: true}}, &1)) == 2

    # All three.
    for c <- living(zone, 44_232), do: kill(zone, c.entity.guid)
    await_status(zone, @event, 1499, :succeeded)
    # A minute that ends afterwards brings none back.
    trigger(zone, "RageLogicAsteroid", :on_timer, [:overseers, nil])
    Process.sleep(300)
    assert living(zone, 44_232) == []
  end

  test "a hacked Driller fights the Ragebots; one helps at a time, and each counts once" do
    {zone, player} = landed()
    advance(zone, @event, 783, 50)
    advance(zone, @event, 784, 3)
    await_status(zone, @event, 786, :active)
    move(zone, player, wl(36_417))
    flush()
    await_status(zone, @event, 1496, :active)

    # The button beside 1496 (ServerQuestSpellShortcut, reason 3 = a public event objective, source = its id).
    shortcut = PacketReader.new(await_packet(:server_quest_spell_shortcut))
    assert {:ok, 43_616, shortcut} = PacketReader.read_bits(shortcut, 18)
    assert {:ok, 3, shortcut} = PacketReader.read_bits(shortcut, 3)
    assert {:ok, 1496, _} = PacketReader.read_uint32(shortcut)

    assert eventually(fn -> length(living(zone, 32_325)) > 3 end, 10_000)
    ragebots = fn -> Enum.flat_map([43_273, 43_276, 43_284], &living(zone, &1)) end
    near = fn c -> ragebots.() |> Enum.map(&BezgelorWorld.Script.Context.distance(&1.entity.position, c.entity.position)) |> Enum.min() end
    [first, second | _] = zone |> living(32_325) |> Enum.sort_by(near)
    guid = first.entity.guid
    hurt = fn -> Enum.count(ragebots.(), &(&1.entity.health < &1.entity.max_health)) end
    alive = length(ragebots.())
    assert hurt.() == 0

    hack(zone, player, first, 1)
    assert eventually(fn -> match?(%{count: 1}, objective(zone, @event, 1496)) end, 6_000)
    player_faction = zone |> Instance.get_entity(player) |> elem(1) |> Map.get(:faction)
    assert Instance.get_creature(zone, guid).entity.faction in [player_faction, 166, 167]

    # It drills a Ragebot (the player strikes nobody here) and takes its blows.
    assert eventually(fn -> hurt.() > 0 or length(ragebots.()) < alive end, 15_000)
    assert eventually(fn -> health(zone, guid) < first.entity.max_health end, 5_000)

    # Neither is at full health again after a blow: both lose health round by round, the player far from the fight.
    move(zone, player, {-300.0, -709.0, -20.0})
    lost = fn -> Enum.sum(Enum.map(ragebots.(), &(&1.entity.max_health - &1.entity.health))) end
    readings = for _ <- 1..12, do: (Process.sleep(500); {health(zone, guid), lost.(), length(ragebots.())})
    own = Enum.map(readings, &elem(&1, 0))
    assert own == Enum.sort(own, :desc) and List.last(own) < hd(own)
    assert Enum.chunk_every(readings, 2, 1, :discard) |> Enum.all?(fn [{_, a, n}, {_, b, m}] -> b >= a or m < n end)
    assert elem(List.last(readings), 1) > elem(hd(readings), 1) or elem(List.last(readings), 2) < elem(hd(readings), 2)

    # A second one is not turned while the first helps, and the first does not count twice.
    trigger(zone, "RageLogicAsteroid", :on_signal, [:hack, %{player: player, unit: second.entity.guid}])
    trigger(zone, "RageLogicAsteroid", :on_signal, [:hack, %{player: player, unit: guid}])
    Process.sleep(200)
    assert %{count: 1} = objective(zone, @event, 1496)
    assert Instance.get_creature(zone, second.entity.guid).entity.faction == second.entity.faction

    # The first is destroyed: the next can be hacked.
    kill(zone, guid)
    assert eventually(fn -> Enum.all?(living(zone, 32_325), &(&1.entity.guid != guid)) end, 3_000)
    trigger(zone, "RageLogicAsteroid", :on_signal, [:hack, %{player: player, unit: second.entity.guid}])
    assert eventually(fn -> match?(%{count: 2}, objective(zone, @event, 1496)) end, 3_000)
    assert script_errors(zone) == []
    assert_packets_accepted()
  end

  defp mount(zone, player), do: :sys.get_state(zone_pid(zone)).player_info[player].mount
  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  # The player boards the parked speeder nearest `at`, as the client does.
  defp board(zone, player, creature_id, at) do
    assert eventually(fn -> creatures_of(zone, creature_id, at, 30.0) != [] end, 5_000)
    [%{entity: %{guid: guid, position: {x, y, z}}} | _] = creatures_of(zone, creature_id, at, 30.0)
    move(zone, player, {x - 2.0, y, z})
    Instance.board_vehicle(zone, player, guid)
    assert eventually(fn -> match?(%{creature_id: ^creature_id}, mount(zone, player)) end, 5_000)
    guid
  end

  # A press of button `index` of the speeder's bar.
  defp press(zone, player, index, target, at, cast),
    do: Instance.bar_button(zone, player, %{set: 0, index: index, target: target, position: at, client_cast_id: cast})

  for {creature, set} <- [{32_249, 311}, {43_809, 398}, {43_810, 399}] do
    test "speeder #{creature}: aboard it through the hatch, down on the asteroid with it, and its weapons work" do
      creature = unquote(creature)
      zone = ship()
      conn = connection()
      player = enter_sturdy(zone, conn, position: wl(24_958), id: 7_701)
      assert eventually(fn -> match?(%{status: :active}, objective(zone, @lobby, 781)) end, 3_000)
      flush()

      board(zone, player, creature, {1251.0, 9.0, -1791.0})
      assert Mounts.shown_bar(mount(zone, player), 0) == unquote(set)
      # Its own UnitVehicle, with the pilot's seat: without one the client shows the rider standing in the model.
      assert [%{creature_id: ^creature, unit_vehicle_id: vehicle} | _] = Mounts.introduce(mount(zone, player))
      assert vehicle == %{32_249 => 407, 43_809 => 471, 43_810 => 472}[creature]
      await_status(zone, @lobby, 781, :succeeded)
      assert %{status: :active} = event(zone, @lobby)
      # The hatch stands open; the player is still aboard the ship.
      assert Enum.any?(actions(zone), &match?({_, {:door, _, :open}}, &1))
      Process.sleep(1_000)
      assert event(zone, @event) == nil

      # Through the hatch: black, no end of event 213 with its medals, the group taken down.
      move(zone, player, {1200.0, 7.0, -1789.0})
      Process.sleep(600)
      assert event(zone, @event) == nil
      # (20 m before it: the hatch is at x 1151.6, and the fade takes a second)
      move(zone, player, {1172.0, 7.0, -1789.0})
      await_packet(:server_cinematic_white_out)
      down = await_teleport()
      assert_in_delta elem(down.position, 0), elem(wl(24_756), 0), 1.0
      assert %{status: :active} = event(zone, @event)
      refute_packet(:server_public_event_end, 300)

      # The world change: the player leaves the zone and joins it again at the landing place.
      Instance.remove_entity(zone, player)
      flush()
      assert enter_sturdy(zone, conn, position: wl(24_756), id: 7_701) == player

      # The arrival plays, out of the black, and only its end (or the player's Esc) puts them on their speeder.
      assert <<_flags_and_cancel::binary-size(4), 27_667::little-32, _::binary>> = await_packet(:server_cinematic_notify)
      Process.sleep(1_500)
      assert mount(zone, player) == nil
      Instance.cinematic_state(zone, player, 3)
      assert eventually(fn -> match?(%{creature_id: ^creature}, mount(zone, player)) end, 5_000)

      # The third button is the speeder's own weapon, the second the chain gun, the fourth the bomb for a thruster.
      [swarmer | _] = living(zone, 32_302)
      {x, y, z} = at = swarmer.entity.position
      move(zone, player, {x - 8.0, y, z})
      aim(zone, player, at)
      assert press(zone, player, 2, swarmer.entity.guid, at, 11) == :cast
      assert eventually(fn -> Enum.all?(living(zone, 32_302), &(&1.entity.guid != swarmer.entity.guid)) end, 6_000)
      assert match?(%{creature_id: ^creature}, mount(zone, player))

      [thruster | _] = all(zone, 32_365)
      {x, y, z} = at = thruster.entity.position
      move(zone, player, {x - 8.0, y, z})
      aim(zone, player, at)
      assert press(zone, player, 3, thruster.entity.guid, at, 12) == :cast
      assert eventually(fn -> match?(%{count: 1}, objective(zone, @event, 784)) end, 8_000)
      assert match?(%{creature_id: ^creature}, mount(zone, player))

      # The factory's entrance ends the ride.
      advance(zone, @event, 783, 50)
      advance(zone, @event, 784, 3)
      await_status(zone, @event, 786, :active)
      # The blue ring there, and the speeder's end 20 m from its middle, with the client's line (StoryPanel 2102).
      {rx, ry, rz} = wl(36_417)
      assert eventually(fn -> count_of(zone, 58_819) == 1 end, 3_000)
      move(zone, player, {rx + 25.0, ry, rz})
      Process.sleep(1_500)
      assert %{status: :active} = objective(zone, @event, 786)
      assert match?(%{creature_id: ^creature}, mount(zone, player))
      flush()
      move(zone, player, {rx + 20.0, ry, rz})
      await_status(zone, @event, 786, :succeeded)
      assert eventually(fn -> mount(zone, player) == nil end, 3_000)
      assert <<410_256::little-32, _::binary>> = await_packet(:server_story_panel_custom_show)
      assert eventually(fn -> count_of(zone, 58_819) == 0 end, 3_000)
      assert script_errors(zone) == []
      assert_packets_accepted()
    end
  end

  defp aim(zone, player, _at), do: Instance.player_moved(zone, player, Instance.get_entity(zone, player) |> elem(1) |> Map.get(:position), {-:math.pi() / 2, 0.0, 0.0})

  # Every weapon's two Damage rows (43402, 43281, 43766, 43699): 180% of the maximum health for a Ragebot, 2.5 to 20% for an Overseerbot.
  for creature <- [32_249, 43_809, 43_810] do
    test "speeder #{creature}: a shot destroys a Ragebot, an Overseerbot survives it" do
      {zone, player} = landed()
      advance(zone, @event, 783, 50)
      assert eventually(fn -> count_of(zone, 44_232) == 3 end, 10_000)
      at = %{32_249 => {-300.0, -709.0, -20.0}, 43_809 => {-289.0, -709.0, -51.0}, 43_810 => {-299.0, -710.0, -45.0}}[unquote(creature)]
      board(zone, player, unquote(creature), at)

      shoot = fn unit, index, cast ->
        {x, y, z} = at = unit.entity.position
        move(zone, player, {x - 6.0, y, z})
        aim(zone, player, at)
        Process.sleep(1_100)
        assert press(zone, player, index, unit.entity.guid, at, cast) == :cast
      end

      exterminator = hd(living(zone, 32_324))
      shoot.(exterminator, 1, 21)
      assert eventually(fn -> Enum.all?(living(zone, 32_324), &(&1.entity.guid != exterminator.entity.guid)) end, 3_000)

      # (the hits, a critical hit and the mitigation vary the share)
      for {index, overseer} <- [{1, 0}, {2, 1}] do
        overseer = Enum.at(living(zone, 44_232), overseer)
        max = overseer.entity.max_health
        shoot.(overseer, index, 30 + index)
        assert eventually(fn -> health(zone, overseer.entity.guid) < max end, 3_000)
        Process.sleep(600)
        lost = (max - health(zone, overseer.entity.guid)) / max
        assert lost > 0 and lost < 0.5, "button #{index} took #{lost}"
      end

      assert script_errors(zone) == []
    end
  end

  # The first button: 35858 lasts 6 s and casts 35859 every 0.25 s at up to 10 units in the 8 m ahead of the rider (90 degrees).
  test "a speeder's shield destroys the Ragebots ahead of it, not those behind; an Overseerbot loses a fifth and is thrown back" do
    {zone, player} = landed()
    advance(zone, @event, 783, 50)
    assert eventually(fn -> count_of(zone, 44_232) == 3 end, 10_000)
    board(zone, player, 32_249, {-300.0, -709.0, -20.0})
    exterminator = hd(living(zone, 32_324))
    {x, y, z} = at = exterminator.entity.position

    # Driven away from it, with the shield up: nothing.
    move(zone, player, {x + 4.0, y, z})
    aim(zone, player, at)
    assert press(zone, player, 0, 0, at, 41) == :cast
    Process.sleep(1_500)
    assert health(zone, exterminator.entity.guid) == exterminator.entity.max_health

    # Into it, the shield still up.
    move(zone, player, {x - 3.0, y, z})
    aim(zone, player, at)
    assert eventually(fn -> Enum.all?(living(zone, 32_324), &(&1.entity.guid != exterminator.entity.guid)) end, 2_500)

    # The fifth is what the pulse deals; the Overseerbot's own shield, about as large as its health (retail:
    # docs/research/2026-12-22-creature-shields.md), takes half of it.
    overseer = hd(living(zone, 44_232))
    {x, y, z} = at = overseer.entity.position
    max = overseer.entity.max_health
    {both, ^max, shield} = whole(overseer)
    assert shield > 0
    move(zone, player, {x - 3.0, y, z})
    aim(zone, player, at)
    assert eventually(fn -> health(zone, overseer.entity.guid) < max end, 2_500)
    {both_left, health_left, shield_left} = whole(zone, overseer.entity.guid)
    lost = (both - both_left) / max
    assert lost > 0.1 and lost < 0.45, "a pulse took #{lost}"
    # (an odd hit's last point goes to the health)
    assert_in_delta max - health_left, shield - shield_left, 2
    assert eventually(fn -> elem(Instance.get_creature(zone, overseer.entity.guid).entity.position, 0) > x + 2.0 end, 1_000)
    assert match?(%{creature_id: 32_249}, mount(zone, player))
    assert script_errors(zone) == []
  end

  test "veteran: each Ragebot a speeder's shield rams counts once for 4688; the normal mission has no such objective" do
    {zone, _player} = landed()
    assert %{status: :inactive} = objective(zone, @event, 4688)

    {zone, player} = landed(veteran_zone())
    await_status(zone, @event, 4688, :active)
    board(zone, player, 32_249, {-300.0, -709.0, -20.0})
    exterminator = hd(living(zone, 69_097))
    {x, y, z} = at = exterminator.entity.position
    near = fn -> Enum.count([69_094, 69_095, 69_096, 69_097], &(creatures_of(zone, &1, at, 14.0) != [])) end
    assert near.() > 0

    # Beside it, without the shield: nothing.
    move(zone, player, {x - 3.0, y, z})
    aim(zone, player, at)
    Process.sleep(600)
    assert %{count: 0} = objective(zone, @event, 4688)

    assert press(zone, player, 0, 0, at, 43) == :cast
    assert eventually(fn -> objective(zone, @event, 4688).count > 0 end, 2_500)
    # (the shield is up for 6 s, 24 pulses: a Ragebot that stays in it is not counted again)
    Process.sleep(6_500)
    counted = objective(zone, @event, 4688).count
    around = Enum.sum(for id <- [69_094, 69_095, 69_096, 69_097, 69_106], do: length(creatures_of(zone, id, at, 40.0)))
    assert counted <= around, "#{counted} of #{around}"
    trigger(zone, "RageLogicAsteroid", :on_signal, [:rammed, [exterminator.entity.guid, player]])
    Process.sleep(200)
    assert objective(zone, @event, 4688).count == counted
    assert script_errors(zone) == []
    assert_packets_accepted()
  end

  # Retail, Normal: 588 of about 3,400 health a pulse, 0.6 to 1 s apart (https://www.youtube.com/watch?v=FTnnJb4gIVo&t=356s).
  # Every pulse landed before: six in 1.6 s. The rider stays 3 m from the Overseerbot, however far it is thrown.
  # The fifth is of its health and is dealt to health and shield alike, half each, so both are counted.
  test "an Overseerbot kept in a speeder's shield loses a fifth of its health at most every 0.7 s" do
    {zone, player} = landed()
    advance(zone, @event, 783, 50)
    assert eventually(fn -> count_of(zone, 44_232) == 3 end, 10_000)
    board(zone, player, 32_249, {-300.0, -709.0, -20.0})
    %{entity: %{guid: guid, max_health: max}} = overseer = hd(living(zone, 44_232))
    {both, ^max, _shield} = whole(overseer)

    chase = fn ->
      {x, y, z} = at = Instance.get_creature(zone, guid).entity.position
      move(zone, player, {x - 3.0, y, z})
      aim(zone, player, at)
      at
    end

    assert press(zone, player, 0, 0, chase.(), 41) == :cast

    # [{ms, health and shield}], newest first, one for each loss
    losses =
      Enum.reduce_while(Stream.cycle([0]), [{0, both}], fn _, [{_, last} | _] = seen ->
        {now, _health, _shield} = whole(zone, guid)
        seen = if now < last, do: [{System.monotonic_time(:millisecond), now} | seen], else: seen
        if length(seen) == 4 or now == 0, do: {:halt, seen}, else: (chase.(); Process.sleep(10); {:cont, seen})
      end)

    assert [{t3, h3}, {t2, h2}, {t1, h1}, {0, ^both}] = losses
    for lost <- [h1 - h2, h2 - h3], do: assert(lost / max > 0.1 and lost / max < 0.35, "a pulse took #{lost} of #{max}")
    for gap <- [t2 - t1, t3 - t2], do: assert(gap > 500, "the pulses landed #{gap} ms apart")
    assert script_errors(zone) == []
  end

  test "the thrusters and the machines stand on the map's own props, bound to them and turned with them" do
    {zone, player} = landed()
    advance(zone, @event, 783, 50)
    advance(zone, @event, 784, 3)
    await_status(zone, @event, 786, :active)
    move(zone, player, wl(36_417))
    assert eventually(fn -> count_of(zone, 32_420) == 1 and count_of(zone, 32_422) == 2 end, 10_000)

    for unit <- all(zone, 32_365) do
      assert unit.spawn_def.active_prop_id in [2_612_890, 2_612_889, 2_612_876]
      assert unit.spawn_def.mode == 3
      {yaw, pitch, roll} = unit.entity.rotation
      assert_in_delta yaw, -1.56, 0.02
      assert pitch > 0.7 and pitch < 1.0
      assert_in_delta roll, -3.05, 0.02
    end

    for id <- [44_528, 32_422, 32_423, 32_420], unit <- all(zone, id) do
      assert Bitwise.band(unit.spawn_def.active_prop_id, 0xFFFFFFFF) == 1_346_535
      assert abs(elem(unit.entity.rotation, 0)) > 0.1
    end

    # The teleporter is the map's own ring (prop 559), not the creature's floating platform on top of it.
    assert [teleporter] = all(zone, 32_410)
    assert teleporter.spawn_def.active_prop_id == 559 * 4_294_967_296 + 1_346_535
    assert teleporter.entity.display_info == 27_559
  end

  test "no fire burns on a shut vent; Axiom is the players' enemy" do
    {zone, player} = landed()
    advance(zone, @event, 783, 50)
    advance(zone, @event, 784, 3)
    await_status(zone, @event, 786, :active)
    move(zone, player, wl(36_417))
    assert eventually(fn -> count_of(zone, 32_420) == 1 end, 10_000)
    assert count_of(zone, 32_376) == 0

    advance(zone, @event, 786)
    for {id, n} <- [{787, 6}, {789, 20}, {1529, 1}, {790, 1}], do: (await_status(zone, @event, id, :active); advance(zone, @event, id, n))
    assert eventually(fn -> count_of(zone, 32_326) == 1 end, 10_000)
    assert count_of(zone, 32_377) == 6
    {:ok, entity} = Instance.get_entity(zone, player)

    for unit <- all(zone, 32_326), do: assert(BezgelorWorld.Faction.units_hostile?(unit.entity, entity))

    assert script_errors(zone) == []
    assert_packets_accepted()
  end

  test "the arrival plays once for each player of the group, who may skip it on their own" do
    {zone, first} = landed()
    second = enter_sturdy(zone, connection(), position: wl(24_756), id: 7_702)
    third = enter_sturdy(zone, connection(), position: wl(24_756), id: 7_703)
    played = fn -> Enum.count(actions(zone), &match?({_, {:cinematic, _, BezgelorWorld.Cinematic.RageLogicArrival}}, &1)) end
    assert eventually(fn -> played.() == 2 end, 3_000)

    Instance.cinematic_state(zone, second, 3)
    assert eventually(fn -> match?(%{creature_id: 32_249}, mount(zone, second)) end, 3_000)
    assert mount(zone, third) == nil

    # Back after a world change: no second showing, the speeder at once.
    Instance.remove_entity(zone, third)
    assert enter_sturdy(zone, connection(), position: wl(24_756), id: 7_703) == third
    assert eventually(fn -> match?(%{creature_id: 32_249}, mount(zone, third)) end, 3_000)
    assert played.() == 2
    assert mount(zone, first) == nil
    assert script_errors(zone) == []
    assert_packets_accepted()
  end

  test "a player who gets off a speeder on the asteroid takes a parked one" do
    {zone, player} = landed()
    board(zone, player, 43_810, {-299.0, -710.0, -45.0})
    Instance.dismount(zone, player)
    assert eventually(fn -> mount(zone, player) == nil end, 3_000)
    Process.sleep(600)
    board(zone, player, 32_249, {-300.0, -709.0, -20.0})
    assert script_errors(zone) == []
  end

  test "no speeder gets into the factory: not past its door before the way is open, nor through the ring afterwards" do
    {zone, player} = landed()
    board(zone, player, 43_810, {-299.0, -710.0, -45.0})
    move(zone, player, {212.0, -757.0, -112.0})
    assert eventually(fn -> mount(zone, player) == nil end, 3_000)

    advance(zone, @event, 783, 50)
    advance(zone, @event, 784, 3)
    await_status(zone, @event, 786, :active)
    move(zone, player, wl(36_417))
    await_status(zone, @event, 786, :succeeded)
    Process.sleep(600)
    board(zone, player, 32_249, {-300.0, -709.0, -20.0})
    {x, y, z} = wl(36_417)
    move(zone, player, {x + 18.0, y, z})
    assert eventually(fn -> mount(zone, player) == nil end, 3_000)
    assert script_errors(zone) == []
  end

  test "a player who runs to the open hatch on foot goes down too; before the choice nobody does" do
    zone = ship()
    player = enter_sturdy(zone, connection(), position: wl(24_958), id: 7_701)
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @lobby, 781)) end, 3_000)
    move(zone, player, {1172.0, 7.0, -1789.0})
    Process.sleep(600)
    assert event(zone, @event) == nil
    board(zone, player, 32_249, {1251.0, 9.0, -1791.0})
    Instance.dismount(zone, player)
    assert eventually(fn -> mount(zone, player) == nil end, 3_000)
    move(zone, player, {1172.0, 7.0, -1789.0})
    assert eventually(fn -> match?(%{status: :active}, event(zone, @event)) end, 4_000)
    assert script_errors(zone) == []
  end

  test "the six Scanners fly along routes of their own, at the height they were seen" do
    {zone, player} = landed()
    move(zone, player, {0.0, -707.0, 0.0})
    assert eventually(fn -> length(living(zone, 43_827)) == 6 end, 10_000)
    now = fn -> System.monotonic_time(:millisecond) end
    places = fn -> Map.new(living(zone, 43_827), &{&1.entity.guid, BezgelorWorld.Zone.CreatureCombat.current_position(&1, now.())}) end
    before = places.()
    Process.sleep(2_500)
    later = places.()

    for {guid, at} <- before do
      assert BezgelorWorld.Script.Context.distance(at, later[guid]) > 3.0
      nearest = RageLogicAsteroid.scanner_routes() |> List.flatten() |> Enum.min_by(&BezgelorWorld.Script.Context.distance(&1, later[guid]))
      assert abs(elem(nearest, 1) - elem(later[guid], 1)) < 8.0
    end

    assert before |> Map.values() |> Enum.uniq() |> length() == 6
  end
end
