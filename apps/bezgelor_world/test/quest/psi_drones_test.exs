defmodule BezgelorWorld.Quest.PsiDronesTest.Hand do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:do, actions, _ctx), do: actions
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Quest.PsiDronesTest do
  @moduledoc """
  "Rocket Surgery" (Quest2 9062 Dominion, 9121 Exile; Cankertube Swamp, GitHub #1256): the controller brings a drone, which
  flies as its pilot steers it, drops a psi-pository at one of sixteen targets and blows up.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, PsiDrones}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts
  alias BezgelorWorld.Zone.Mounts

  @moduletag timeout: 300_000

  @target 52_686
  @controls 55_435
  @glide 55_659
  @morrison 54_236
  @claremont 52_523
  @deploy 55_368
  @destruct 55_703
  @sides %{
    9062 => %{faction: 166, at: {2216.8, -1091.6, -5138.5}},
    9121 => %{faction: 167, at: {2185.3, -1072.3, -5402.0}}
  }

  setup_all do
    BezgelorWorld.Quest.Relations.warm()
    :ok
  end

  defp zone do
    # As the registry binds them, so that a wrong id in a script shows here.
    bar = for id <- [@deploy, @destruct], {Scripts.PsiDrones.Bar, args} <- Registry.lookup(:spell, id), do: {:spell, [id], Scripts.PsiDrones.Bar, args}
    map = for {Scripts.PsiDrones, args} <- Registry.lookup(:map, 1061), do: {:map, [1061], Scripts.PsiDrones, args}
    assert length(bar) == 2 and length(map) == 1
    hand = [{:map, [1061], __MODULE__.Hand, nil}]

    start_zone(
      world_id: 1061,
      instance_id: 830_000 + System.unique_integer([:positive]),
      scripts: bar ++ map ++ hand,
      load_timeout: 240_000
    )
  end

  defp player(zone, quest, objectives) do
    id = 77_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: objectives, reset: nil})

    guid =
      enter(zone, connection(),
        id: id,
        position: @sides[quest].at,
        character: [level: 50, class: 5, faction_id: @sides[quest].faction, world_zone_id: 2227]
      )

    {id, guid}
  end

  defp state(zone), do: :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))
  defp steps(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])
  defp riding(zone, guid), do: get_in(state(zone).player_info, [guid, :mount])

  defp launch(zone, guid, quest) do
    drone = PsiDrones.drone(quest)
    [%{entity: %{guid: controller}} | _] = creatures_of(zone, drone.controller, @sides[quest].at, 15.0)
    Instance.activate_unit(zone, guid, controller, :cast, 1)
    # The controller's key is held (a ClientSideInteraction): the client answers 3 as it opens and 1 when it is done.
    <<cast_id::little-32, _::binary>> = await_spell_start(@controls)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
    assert eventually(fn -> creatures_of(zone, drone.vehicle, drone.hover, 1.0) != [] end, 8_000)
    [%{entity: %{guid: parked}}] = creatures_of(zone, drone.vehicle, drone.hover, 1.0)
    Instance.board_vehicle(zone, guid, parked, 0, 0)
    assert eventually(fn -> riding(zone, guid) != nil end, 3_000)
  end

  # As the client sends it: a spell of the pilot's own names the drone.
  defp press(zone, guid, index, target),
    do: Instance.bar_button(zone, guid, %{set: 0, index: index, target: target, position: nil, client_cast_id: index + 1})

  test "the drones fly, as vehicles in use, with the bar of the quest" do
    pilot = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, faction: 166}

    for quest <- PsiDrones.quests() do
      vehicle = PsiDrones.drone(quest).vehicle
      {mount, out} = Mounts.summon(pilot, %{spell4_id: 0, creature_id: vehicle, vehicle_id: 0}, 8)
      assert Mounts.flies?(mount) and not Mounts.fights?(mount)
      assert Mounts.vehicle_bar(mount) == 469
      assert [{:all, %{entity_type: 3}} | _] = out
      assert Mounts.summon_spells(mount) == [] and Mounts.flight_spell(mount) == @glide
      # The client puts these spells' visuals on the vehicle of the unit they name, so they name the pilot.
      assert Mounts.shown_spells(mount) == []
      assert Enum.sort(Mounts.ending_spells(mount)) == [@deploy, @glide, @destruct, 57_291]
    end

    assert for(i <- 0..2, do: BezgelorData.Store.action_bar_shortcut(469, i)) == [{7, @deploy}, {7, 57_291}, {7, @destruct}]
  end

  test "sixteen targets, each with its own checklist number" do
    spawns = Enum.filter(BezgelorWorld.DesignedSpawns.for_world(1061), &(&1.creature_id == @target))
    assert spawns |> Enum.map(& &1.quest_checklist_idx) |> Enum.sort() == Enum.to_list(0..15)
  end

  # In the drone of 9121 or 9062, without the controller.
  defp seat(zone, guid, quest) do
    [%{entity: %{guid: parked}} | _] = await_parked(zone, quest)
    Instance.board_vehicle(zone, guid, parked, 0, 0)
    assert eventually(fn -> riding(zone, guid) != nil end, 3_000)
    riding(zone, guid).guid
  end

  defp await_parked(zone, quest) do
    drone = PsiDrones.drone(quest)
    assert eventually(fn -> creatures_of(zone, drone.vehicle, drone.hover, 1.0) != [] end, 6_000)
    creatures_of(zone, drone.vehicle, drone.hover, 1.0)
  end

  defp over_target(zone, guid, n) do
    [x, y, z] = Enum.at(Enum.filter(BezgelorWorld.DesignedSpawns.for_world(1061), &(&1.creature_id == @target)), n).position
    Instance.update_entity_position(zone, guid, {x, y + 30.0, z})
    [%{entity: %{guid: target}}] = creatures_of(zone, @target, {x, y, z}, 1.0)
    target
  end

  defp at?(zone, guid, {x, _, z}) do
    {px, _, pz} = state(zone).entities[guid].position
    abs(px - x) < 0.1 and abs(pz - z) < 0.1
  end

  defp said?(zone, text),
    do: Enum.any?(actions(zone), &match?({_, {:talking_head, _, {:text, ^text, _, _}}}, &1))

  # The bug: "yourself or an ally" taken for the friend who is selected, whom the DespawnUnit row then takes from everybody.
  test "the Self-Destruct and the Speed Boost are the pilot's own, whoever is selected" do
    zone = zone()

    for {quest, friend} <- [{9121, @morrison}, {9062, @claremont}] do
      {_id, guid} = player(zone, quest, [1, 0])
      seat(zone, guid, quest)
      [%{entity: %{guid: unit, position: at}} | _] = creatures_of(zone, friend, @sides[quest].at, 60.0)
      assert press(zone, guid, 1, unit) == :cast
      assert eventually(fn -> 57_291 in for({_, a} <- state(zone).player_info[guid][:auras] || %{}, do: a.spell4_id) end, 3_000)
      assert press(zone, guid, 2, unit) == :cast
      assert eventually(fn -> riding(zone, guid) == nil end, 12_000)
      Process.sleep(500)
      assert Enum.any?(creatures_of(zone, friend, at, 1.0), &(&1.entity.guid == unit))
    end
  end

  # The bug: the first drone's end throws the pilot out of the next one.
  test "a pilot who left the burning drone keeps the next one" do
    zone = zone()
    {_id, guid} = player(zone, 9121, [1, 0])
    first = seat(zone, guid, 9121)
    assert press(zone, guid, 2, first) == :cast
    Instance.dismount(zone, guid)
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
    assert at?(zone, guid, @sides[9121].at)
    second = seat(zone, guid, 9121)
    assert second != first
    # The end of a ride as its timer brings it, by hand: the first drone's, then this one's own.
    trigger(zone, "Bar", :on_timer, [{:gone, guid}, first])
    assert riding(zone, guid).guid == second
    trigger(zone, "Bar", :on_timer, [{:gone, guid}, second])
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
  end

  # The bug: a sprinting pilot's drone at three times its speed in the boost and one and a half times after it.
  test "the Speed Boost doubles the drone's speed, whatever the pilot's sprint was" do
    zone = zone()
    {_id, guid} = player(zone, 9121, [1, 0])
    Instance.mobility(zone, guid, {:move_speed, 2})
    assert eventually(fn -> 80_529 in for({_, a} <- state(zone).player_info[guid][:auras] || %{}, do: a.spell4_id) end, 3_000)
    drone = seat(zone, guid, 9121)
    assert speed(drone, 2_000) == 1.0
    assert press(zone, guid, 1, drone) == :cast
    # (the flight's beginning tells 1.0 twice: the sprint's end and the drone's start)
    assert speed_other_than(drone, 1.0, 3_000) == 2.0
    assert speed_other_than(drone, 2.0, 7_000) == 1.0
  end

  defp speed_other_than(unit, value, ms) do
    case speed(unit, ms) do
      ^value -> speed_other_than(unit, value, ms)
      other -> other
    end
  end

  # The next MoveSpeedMultiplier (property 100) the client is told of for `unit`.
  defp speed(unit, ms) do
    receive do
      {:sent, :server_entity_properties_update, <<^unit::little-32, 1, 100, _base::little-float-32, value::little-float-32>>, _} -> value
    after
      ms -> flunk("no speed for #{unit} within #{ms} ms")
    end
  end

  test "Override comments on a drop, and on a pilot who waits after the fourth" do
    zone = zone()
    {id, guid} = player(zone, 9121, [1, 3])
    seat(zone, guid, 9121)
    assert press(zone, guid, 0, over_target(zone, guid, 1)) == :cast
    assert eventually(fn -> steps(id, 9121) == [1, 4] end, 6_000)
    assert eventually(fn -> said?(zone, 519_227) end, 2_000)
    # The next Deploy, once it is ready again, takes back the line for a pilot who waits.
    Process.sleep(2_700)
    assert press(zone, guid, 0, over_target(zone, guid, 2)) == :cast

    assert eventually(fn ->
             after_line = Enum.drop_while(actions(zone), &(not match?({_, {:timer, {:waits, ^guid}, _, _}}, &1)))
             Enum.any?(after_line, &match?({_, {:cancel_timer, {:waits, ^guid}}}, &1))
           end, 3_000)

    assert eventually(fn -> steps(id, 9121) == [1, 5] end, 6_000)
  end

  test "a pilot who waits after the fourth drop is asked why" do
    zone = zone()
    {id, guid} = player(zone, 9121, [1, 3])
    seat(zone, guid, 9121)
    assert press(zone, guid, 0, over_target(zone, guid, 1)) == :cast
    assert eventually(fn -> steps(id, 9121) == [1, 4] end, 6_000)
    assert eventually(fn -> said?(zone, 571_590) end, 7_000)
  end

  # The bug: a drone pushed down by rock stays there for good, too low for its targets.
  test "a drone that has come too low is lost, and another comes" do
    zone = zone()
    {_id, guid} = player(zone, 9121, [1, 2])
    first = seat(zone, guid, 9121)
    {x, y, z} = PsiDrones.drone(9121).hover
    watch = fn up -> trigger(zone, "PsiDrones", :on_timer, [{:watch, guid}, {9121, up}]) end
    Instance.update_entity_position(zone, guid, {x + 50.0, y + 60.0, z})
    assert eventually(fn -> elem(state(zone).entities[guid].position, 0) == x + 50.0 end, 2_000)
    watch.(10_000)
    assert riding(zone, guid).guid == first
    Instance.update_entity_position(zone, guid, {x + 50.0, y + 30.0, z})
    assert eventually(fn -> elem(state(zone).entities[guid].position, 1) == y + 30.0 end, 2_000)
    # (on its way up it may be as low as that)
    watch.(8_000)
    assert riding(zone, guid).guid == first
    watch.(10_000)
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
    assert at?(zone, guid, @sides[9121].at)
    assert seat(zone, guid, 9121) != first
  end

  test "a drone button bypasses a busy ability channel and leaves no press for the next ride" do
    {world, instance} = zone = zone()
    {_id, guid} = player(zone, 9121, [1, 0])
    drone = seat(zone, guid, 9121)
    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    for id <- [@deploy, @destruct, 57_291] do
      assert {:ok, %{global_cooldown_enum: 3}} = BezgelorData.Store.get(:spells, id)
    end

    :sys.replace_state(pid, fn state ->
      put_in(state.player_info[guid].caster.global_cooldowns[0], System.monotonic_time(:millisecond) + 60_000)
    end)

    assert press(zone, guid, 1, drone) == :cast
    assert eventually(fn -> Enum.any?(state(zone).player_info[guid][:auras] || %{}, fn {_, a} -> a.spell4_id == 57_291 end) end, 3_000)
    refute state(zone).player_info[guid].caster.queued[0]
    Instance.dismount(zone, guid)
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
    assert seat(zone, guid, 9121) != drone
    refute state(zone).player_info[guid].caster.queued[0]
    refute Enum.any?(state(zone).player_info[guid][:auras] || %{}, fn {_, a} -> a.spell4_id == 57_291 end)
  end

  test "the end that a flight has in store is for that flight alone" do
    zone = zone()
    {_id, guid} = player(zone, 9121, [1, 0])
    drone = seat(zone, guid, 9121)
    pid = GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
    visit = state(zone).player_info[guid].monitor

    due = fn monitor, ride ->
      request = %{spell4_id: @destruct, parent_spell4_id: @glide, user_initiated: false, ride: ride}
      send(pid, {:spell_delayed_cast, guid, monitor, request})
    end

    due.(visit, drone + 1)
    due.(make_ref(), drone)
    Process.sleep(500)
    refute Enum.any?(actions(zone), &match?({_, {:timer, {:gone, ^guid}, _, _}}, &1))
    due.(visit, drone)
    assert_action(zone, {:timer, {:gone, ^guid}, 5_600, ^drone})
  end

  test "the drone stays after the last target, and none comes after its end" do
    zone = zone()
    {id, guid} = player(zone, 9121, [1, 7])
    drone = seat(zone, guid, 9121)
    assert press(zone, guid, 0, over_target(zone, guid, 3)) == :cast
    assert eventually(fn -> steps(id, 9121) == [1, 8] end, 6_000)
    Process.sleep(1_000)
    assert riding(zone, guid).guid == drone
    assert press(zone, guid, 2, drone) == :cast
    assert eventually(fn -> riding(zone, guid) == nil end, 12_000)
    Process.sleep(3_500)
    assert creatures_of(zone, 54_444, PsiDrones.drone(9121).hover, 1.0) == []
  end

  test "giving the quest up in the air, and death there, bring the pilot back to the controller" do
    zone = zone()
    {_id, guid} = player(zone, 9121, [1, 0])
    seat(zone, guid, 9121)
    over_target(zone, guid, 1)
    Instance.quest_abandon(zone, guid, 9121)
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
    assert at?(zone, guid, @sides[9121].at)
    Process.sleep(3_500)
    assert creatures_of(zone, 54_444, PsiDrones.drone(9121).hover, 1.0) == []

    {_id, other} = player(zone, 9121, [1, 0])
    seat(zone, other, 9121)
    over_target(zone, other, 1)
    BezgelorWorld.GodMode.set(other, false)
    trigger(zone, "Hand", :on_signal, [:do, [{:hurt, other, 1_000_000, nil}]])
    assert eventually(fn -> riding(zone, other) == nil end, 3_000)
    assert state(zone).entities[other].health == 0
    assert at?(zone, other, @sides[9121].at)
  end

  test "a drone is seen by its player alone, and idle creatures leave its pilot alone" do
    zone = zone()
    {_id, guid} = player(zone, 9121, [1, 0])
    [parked] = await_parked(zone, 9121)
    {_id, other} = player(zone, 9121, [0, 0])
    assert BezgelorProtocol.CreatureView.shown_to?(parked, guid)
    refute BezgelorProtocol.CreatureView.shown_to?(parked, other)
    assert Mounts.aggro_immune?(%{creature_id: 54_444}) and Mounts.aggro_immune?(%{creature_id: 52_717})
  end

  test "the targets show during the second step only" do
    zone = zone()
    {_id, guid} = player(zone, 9121, [1, 0])
    target = over_target(zone, guid, 1)
    {_id, first_step} = player(zone, 9121, [0, 0])
    assert eventually(fn -> not Instance.unseen?(state(zone).player_info[guid], target) end, 2_000)
    assert Instance.unseen?(state(zone).player_info[first_step], target)
  end

  test "who comes back with targets left finds a drone, others find none" do
    zone = zone()
    hover = PsiDrones.drone(9121).hover
    {_id, _guid} = player(zone, 9121, [0, 0])
    Process.sleep(1_500)
    assert creatures_of(zone, 54_444, hover, 1.0) == []
    {_id, _guid} = player(zone, 9121, [1, 3])
    assert eventually(fn -> length(creatures_of(zone, 54_444, hover, 1.0)) == 1 end, 5_000)
  end

  for {name, quest} <- [{"Dominion", 9062}, {"Exile", 9121}] do
    test "#{name}: from the controller into the drone, a drop, and back with the Self-Destruct" do
      quest = unquote(quest)
      zone = zone()
      {id, guid} = player(zone, quest, [0, 0])
      from = state(zone).entities[guid].position
      launch(zone, guid, quest)
      assert hd(steps(id, quest)) == 1

      drone = PsiDrones.drone(quest)
      mount = riding(zone, guid)
      assert mount.creature_id == drone.vehicle
      # It starts where it hung; the glide takes it up, and the pilot's own client makes that move.
      assert mount.position == drone.hover
      assert eventually(fn -> @glide in for({_, a} <- state(zone).player_info[guid][:auras] || %{}, do: a.spell4_id) end, 2_000)
      assert creatures_of(zone, drone.vehicle, drone.hover, 1.0) == []

      [%{position: [x, y, z]} | _] = Enum.filter(BezgelorWorld.DesignedSpawns.for_world(1061), &(&1.creature_id == @target))
      Instance.update_entity_position(zone, guid, {x, y + 30.0, z})
      [%{entity: %{guid: target}}] = creatures_of(zone, @target, {x, y, z}, 1.0)
      Instance.set_target(zone, guid, target)
      assert press(zone, guid, 0, target) == :cast
      assert eventually(fn -> steps(id, quest) == [1, 1] end, 6_000)
      assert eventually(fn -> Instance.unseen?(state(zone).player_info[guid], target) end, 3_000)

      assert press(zone, guid, 2, riding(zone, guid).guid) == :cast
      assert riding(zone, guid) != nil
      assert_action(zone, {:timer, {:gone, ^guid}, 5_600, _drone})
      assert eventually(fn -> riding(zone, guid) == nil end, 12_000)
      assert state(zone).entities[guid].position == from
      # There are targets left, and the client offers the controller no more: another drone comes.
      assert eventually(fn -> creatures_of(zone, drone.vehicle, drone.hover, 1.0) != [] end, 6_000)
    end
  end
end
