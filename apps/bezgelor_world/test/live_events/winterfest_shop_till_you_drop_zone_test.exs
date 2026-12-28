defmodule BezgelorWorld.LiveEvents.MallShopZoneTest.Steps do
  @moduledoc false
  # Names a step of another station, or the Shop's own goal running out, to the zone, as the mall
  # run's zone test does for the Ferris Wheel's captures.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  def on_signal(:fail, {event, objective}, _ctx),
    do: [{:public_event, :fail, event, objective}]

  def on_signal(:advance, {event, objective, n}, _ctx),
    do: [{:public_event, :advance, event, objective, n}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.MallShopZoneTest do
  @moduledoc """
  The Shop Till You Drop station of the SuperMall's run (public event 679) in a real zone instance
  (world 3094): a shopper picks gifts up off the shop floor, is slowed by the load, carries it to the
  drop-off chest and banks it. The count (4601, eighty gifts) and the goal (4602, 250 s, four minutes
  ten seconds) are the zone's own objectives; the gather (4603) is a walk to its marker.

  What is played: every gift and the chest are used as a player uses them (`Instance.activate_unit/4`)
  and every move is a walk. What is not played: the 250 s clock. The test names its running out to the
  zone (`Steps`, a `{:public_event, :fail, ...}`), as the Ferris Wheel's captures are named. The gifts'
  regrowth is the one wait the test shortens (`BezgelorCore.TimeScale` at a factor of 100: a designed
  10 s comes back in 100 ms here).

  The Bargain Basement and the Ferris Wheel Heights are named to the zone when the run draws them
  before the Shop, so the Shop's own turn comes; the last test plays every drawn station the same way
  and checks that the run goes on to the showroom after the Shop.
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag timeout: 600_000

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it.
  # Bargain Basement (4609) is closed in the run; its plushie is a station's unit, so these tests play the
  # station as though the run had finished it (a test-local copy of the definition, restored after).
  setup do
    BezgelorWorld.SuperMallOpen.open()
    original = BezgelorWorld.OpenStation.open([4609])
    on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)
    :ok
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorCore.TimeScale
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorProtocol.Packets.World.{ServerHazardAction, ServerHazardList}
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @event 679

  @greeter 4388
  @greeter_marker 49_197
  @entry 47_085

  @shop_gather 4603
  @shop_count 4601
  @shop_timer 4602
  @showroom_gather 4578

  @light 68_832
  @normal 68_833
  @heavy 68_834
  # A Golden Plushie of the Bargain Basement: a unit of another station, on the same floor.
  @plushie 68_341
  @chest 68_855
  # The gather marker of the Shop's objective (creature 68604 in the instance, WorldLocation2 49187).
  @shop_marker {530.16, -908.09, 273.74}

  @light_slow 77_924
  @heavy_slow 77_927
  @load_slows [77_924, 77_926, 77_927]
  # The five removal spells of the load (effect type 80, ForceRemove): never applied to a shopper.
  @removal_spells 77_907..77_911
  @bank_spell 80_171
  @target 80

  # The Carrying Weight meter (Hazard 249, meter 0 to 101) and the speed pads (creature 68923, aura 80273).
  @meter 249
  @speed_pad 68_923
  @speed_aura 80_273
  @speed_boost 78_054
  @normal_cast_ms 2_000

  setup do
    id = 975_950_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    TimeScale.put_factor!(100)
    on_exit(fn -> TimeScale.put_factor!(1) end)

    {:ok, id: id}
  end

  defp zone(instance_id, extra \\ []) do
    start_zone(
      world_id: @mall,
      instance_id: instance_id,
      scripts:
        [
          {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
          {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisWheel, nil},
          {:map, [@mall], BezgelorWorld.LiveEvents.MallShopZoneTest.Steps, nil},
          # The station's own script: a public event's script loads when the event starts, from the
          # zone's bindings (the registry supplies them in a running world).
          {:public_event, [@event], BezgelorWorld.Scripts.Winterfest.ShopTillYouDrop, nil}
        ] ++ extra,
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp enter_player(zone, id),
    do: enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])

  defp another_player(zone, n) do
    id = 975_960_000 + n * 1_000_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {id, enter_player(zone, id)}
  end

  # -- the event as the test reads it -------------------------------------------------------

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

  # The drawn stations in the order the run plays them, each as its steps (gather, then count).
  defp drawn(zone), do: for(group <- running(zone).run.stations, do: List.flatten(group))

  defp status(zone, id), do: (objective(zone, id) || %{})[:status]
  defp count(zone, id), do: (objective(zone, id) || %{})[:count] || 0

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk(
        "objective #{id} is #{inspect(status(zone, id))}, not #{status}: #{inspect(running(zone))}"
      )
  end

  defp await_count(zone, id, n, ms \\ 8_000) do
    eventually(fn -> count(zone, id) == n end, ms) ||
      flunk("objective #{id} counts #{count(zone, id)}, not #{n}: #{inspect(running(zone))}")
  end

  # -- the shop floor ------------------------------------------------------------------------

  # The living units of a creature on the floor, with where they stand.
  defp floor(zone, creature_id) do
    zone
    |> creatures_of(creature_id, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&(&1.ai.state != :dead and (&1.entity.health || 0) > 0))
  end

  defp chest(zone), do: hd(creatures_of(zone, @chest, {0.0, 0.0, 0.0}, 100_000.0))

  # The player's auras by Spell4 id, read from the zone's own record of the player.
  defp auras(zone, guid) do
    {world, instance} = zone
    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    pid
    |> :sys.get_state()
    |> get_in([:player_info, guid, :auras])
    |> Kernel.||(%{})
    |> Map.values()
    |> Enum.map(& &1.spell4_id)
  end

  defp load_slows(zone, guid), do: Enum.filter(auras(zone, guid), &(&1 in @load_slows))

  # The modifier of the player's aura of this spell (its UnitPropertyModifier row: property and percentage), or nil.
  defp modifier_of(zone, guid, spell) do
    {world, instance} = zone
    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    pid
    |> :sys.get_state()
    |> get_in([:player_info, guid, :auras])
    |> Kernel.||(%{})
    |> Map.values()
    |> Enum.find_value(fn aura -> if aura.spell4_id == spell, do: Map.get(aura, :modifier) end)
  end

  # A pickup's slow is applied a moment after the gift leaves the floor: wait for it.
  defp await_aura(zone, guid, spell) do
    eventually(fn -> spell in auras(zone, guid) end, 3_000) ||
      flunk("spell #{spell} not on the shopper: #{inspect(auras(zone, guid))}")
  end

  # A removal spell is an effect that takes auras off, so it leaves no aura to see: the script's own
  # log is where an apply of one would show.
  defp removal_applied?(zone) do
    Enum.any?(actions(zone), fn
      {_, {:apply_aura, _, spell}} -> spell in @removal_spells
      _ -> false
    end)
  end

  # A state that should hold is checked after its time has passed: this waits until the clock reads `ms`.
  defp now_ms, do: System.monotonic_time(:millisecond)
  defp sleep_until(ms), do: Process.sleep(max(ms - now_ms(), 0))

  # Walks to a gift and uses it, as a client does (a cast with a cast id); the gift is gone from the
  # floor once picked up.
  defp pick_up(zone, player, creature_id, unit) do
    move(zone, player, unit.entity.position)
    # A gift's activate spell has a 250 ms cooldown: a client does not press again inside it.
    Process.sleep(300)
    Instance.activate_unit(zone, player, unit.entity.guid, :cast)

    gone = fn ->
      not Enum.any?(floor(zone, creature_id), &(&1.entity.guid == unit.entity.guid))
    end

    eventually(gone, 8_000) ||
      flunk("gift #{unit.entity.guid} stayed on the floor after its pickup")
  end

  # Picks up up to `n` gifts of a kind that stand; returns how many were picked up.
  defp pick_up_some(zone, player, creature_id, n) do
    units = Enum.take(floor(zone, creature_id), n)
    for unit <- units, do: pick_up(zone, player, creature_id, unit)
    length(units)
  end

  # Carries the load to the chest, banks it, and waits for the count to show it.
  defp bank_and_wait(zone, player, expect) do
    before = count(zone, @shop_count)
    chest = chest(zone)
    move(zone, player, chest.entity.position)
    Instance.activate_unit(zone, player, chest.entity.guid, :cast)
    await_count(zone, @shop_count, before + expect)
  end

  # -- the station's steps -------------------------------------------------------------------

  defp greet(zone, player) do
    move(zone, player, wl(@entry))
    await_status(zone, @greeter, :active)
    move(zone, player, wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)
  end

  # The group stands in front of the store: the gather succeeds and the station opens.
  defp open_station(zone, players) do
    await_status(zone, @shop_gather, :active)
    for p <- players, do: move(zone, p, @shop_marker)
    await_status(zone, @shop_gather, :succeeded)
    await_status(zone, @shop_count, :active)
    await_status(zone, @shop_timer, :active)
  end

  # The greeting, then the stations drawn before the Shop named to the zone, then the Shop's gather.
  defp open_shop(zone, player) do
    greet(zone, player)

    # The stations the run plays before the Shop's own turn.
    for station <- Enum.take_while(drawn(zone), &(hd(&1) != @shop_gather)),
        do: succeed_station(zone, station)

    open_station(zone, [player])
  end

  # A station named to the zone: its gather, then its other steps (the Bargain's four minutes succeed with its count).
  defp succeed_station(zone, [gather | _] = station) do
    await_status(zone, gather, :active)
    trigger(zone, "Steps", :on_signal, [:succeed, {@event, gather}])
    await_status(zone, gather, :succeeded)

    # Every other step of the station (AutoMania's last group is two steps: the displays and Chua).
    for step <- station, step != gather do
      trigger(zone, "Steps", :on_signal, [:succeed, {@event, step}])
      await_status(zone, step, :succeeded)
    end
  end

  # Eighty gifts banked: each round picks up the light gifts on the floor (they always fit) and banks
  # them; the gifts regrow between the rounds.
  defp win(zone, player) do
    if count(zone, @shop_count) < @target do
      eventually(fn -> floor(zone, @light) != [] end, 5_000) ||
        flunk("no light gift came back to the floor: #{inspect(running(zone))}")

      want = min(12, @target - count(zone, @shop_count))
      picked = pick_up_some(zone, player, @light, want)
      bank_and_wait(zone, player, picked)
      win(zone, player)
    else
      await_status(zone, @shop_count, :succeeded, 15_000)
    end
  end

  # -- tests ---------------------------------------------------------------------------------

  test "a gift picked up is the station's: its slow is applied, its spell plays, and it leaves the floor",
       %{id: id} do
    zone = zone(4_303)
    player = enter_player(zone, id)
    open_shop(zone, player)

    [light | _] = floor(zone, @light)
    before = length(floor(zone, @light))
    pick_up(zone, player, @light, light)

    await_aura(zone, player, @light_slow)

    assert length(floor(zone, @light)) == before - 1
    await_spell_start(77_915)

    assert not removal_applied?(zone),
           "a removal spell (77907 to 77911) was applied to a shopper: #{inspect(actions(zone))}"

    assert script_errors(zone) == []
  end

  test "a heavy load puts the client's heavy slow on; a lighter gift on top keeps it", %{id: id} do
    zone = zone(4_304)
    player = enter_player(zone, id)
    open_shop(zone, player)

    [heavy | _] = floor(zone, @heavy)
    pick_up(zone, player, @heavy, heavy)
    await_aura(zone, player, @heavy_slow)

    [light | _] = floor(zone, @light)
    pick_up(zone, player, @light, light)
    await_aura(zone, player, @heavy_slow)
    assert @light_slow not in auras(zone, player)

    assert not removal_applied?(zone),
           "a removal spell (77907 to 77911) was applied to a shopper: #{inspect(actions(zone))}"

    assert script_errors(zone) == []
  end

  test "a shopper at the limit (25 units) cannot pick a gift up; the gift stays on the floor", %{
    id: id
  } do
    zone = zone(4_305)
    player = enter_player(zone, id)
    open_shop(zone, player)

    # Six heavy gifts (18), two normal (4) and three light (3) fill the meter to 25 units.
    assert pick_up_some(zone, player, @heavy, 6) == 6
    assert pick_up_some(zone, player, @normal, 2) == 2
    assert pick_up_some(zone, player, @light, 3) == 3

    # The next light gift (26 > 25) is the one refused.
    [light | _] = floor(zone, @light)
    move(zone, player, light.entity.position)
    Instance.activate_unit(zone, player, light.entity.guid, :plain)
    Process.sleep(300)

    assert Enum.any?(floor(zone, @light), &(&1.entity.guid == light.entity.guid)),
           "a light gift left the floor for a load at the limit"

    assert script_errors(zone) == []
  end

  test "the chest banks what is carried, counts it on 4601, and takes the load's slow off", %{
    id: id
  } do
    zone = zone(4_306)
    player = enter_player(zone, id)
    open_shop(zone, player)

    [heavy | _] = floor(zone, @heavy)
    pick_up(zone, player, @heavy, heavy)
    [light | _] = floor(zone, @light)
    pick_up(zone, player, @light, light)
    assert count(zone, @shop_count) == 0

    # The chest banks by weight: a heavy gift (3) and a light one (1) are four of the eighty.
    bank_and_wait(zone, player, 4)

    assert load_slows(zone, player) == [], "the chest left a slow on the shopper"

    # The chest's own spell is cast on the shopper (its heal and its look); the spell packet is the check.
    # A longer absolute deadline: the recording connection can hand the packet over seconds late after the rounds.
    await_spell_start(@bank_spell, 10_000)

    assert not removal_applied?(zone),
           "a removal spell (77907 to 77911) was applied to a shopper: #{inspect(actions(zone))}"

    assert script_errors(zone) == []
  end

  test "the station is WON: eighty gifts banked in time, and the count and the goal succeed", %{
    id: id
  } do
    zone = zone(4_307)
    player = enter_player(zone, id)
    open_shop(zone, player)

    win(zone, player)

    assert status(zone, @shop_timer) == :succeeded,
           "the goal did not succeed with the count: #{inspect(running(zone))}"

    assert script_errors(zone) == []
  end

  test "the clock running out costs only the bonus: the station goes on to eighty, with its goal failed",
       %{id: id} do
    zone = zone(4_308)
    player = enter_player(zone, id)
    open_shop(zone, player)

    picked = pick_up_some(zone, player, @light, 3)
    bank_and_wait(zone, player, picked)

    trigger(zone, "Steps", :on_signal, [:fail, {@event, @shop_timer}])
    await_status(zone, @shop_timer, :failed)
    Process.sleep(300)

    # The clock closed nothing: the count runs on and takes what is banked after the clock.
    assert status(zone, @shop_count) == :active,
           "the clock closed the station at #{count(zone, @shop_count)}"

    assert count(zone, @shop_count) == 3

    win(zone, player)

    assert status(zone, @shop_count) == :succeeded
    assert status(zone, @shop_timer) == :failed
    assert script_errors(zone) == []
  end

  test "a shopper who leaves drops the load: the bank does not count it", %{id: id} do
    zone = zone(4_309)
    leaver = enter_player(zone, id)
    open_shop(zone, leaver)

    # Another shopper stays: a run whose last member leaves ends, so the stayer joins first.
    {_id, stayer} = another_player(zone, 1)
    move(zone, stayer, @shop_marker)

    assert pick_up_some(zone, leaver, @light, 2) == 2
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, leaver)
    _ = Instance.info(zone)

    pick_up_some(zone, stayer, @light, 1)
    bank_and_wait(zone, stayer, 1)
    before = count(zone, @shop_count)

    # The same character comes back with empty hands: its two gifts were dropped when it left, so
    # its one new gift banks as one, not as three.
    back = enter_player(zone, id)
    sleep_until(now_ms() + 1_000)

    assert load_slows(zone, back) == [],
           "the leaver's slow came back with it: #{inspect(auras(zone, back))}"

    assert pick_up_some(zone, back, @light, 1) == 1
    bank_and_wait(zone, back, 1)
    assert count(zone, @shop_count) == before + 1

    assert script_errors(zone) == []
  end

  test "a shopper who joins late carries and banks for the station like any other", %{id: id} do
    zone = zone(4_310)
    first = enter_player(zone, id)
    open_shop(zone, first)

    {_id, late} = another_player(zone, 2)
    move(zone, late, @shop_marker)
    picked = pick_up_some(zone, late, @light, 1)
    bank_and_wait(zone, late, picked)

    assert script_errors(zone) == []
  end

  test "a shopper who dies drops the load and its slow; the next load starts with empty hands", %{
    id: id
  } do
    zone = zone(4_311)
    player = enter_player(zone, id)
    open_shop(zone, player)

    [heavy | _] = floor(zone, @heavy)
    pick_up(zone, player, @heavy, heavy)
    await_aura(zone, player, @heavy_slow)

    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)

    assert eventually(fn -> @heavy_slow not in auras(zone, player) end, 5_000) ||
             flunk("the dead shopper kept the heavy slow: #{inspect(auras(zone, player))}")

    assert eventually(fn -> meter_removed?(zone, player) end, 3_000),
           "the dead shopper's meter was not taken off: #{inspect(actions(zone))}"

    Instance.death_admin(zone, player, :revive)

    # The load is gone: one light gift banks one, not the heavy gift as well.
    [light | _] = floor(zone, @light)
    pick_up(zone, player, @light, light)
    bank_and_wait(zone, player, 1)
    assert script_errors(zone) == []
  end

  test "the station cleans up: the gifts are back on the floor and no slow or meter is left on a shopper who still carries",
       %{id: id} do
    zone = zone(4_312)
    player = enter_player(zone, id)
    open_shop(zone, player)

    # The shopper holds a heavy and a light gift when the station ends (its count fails: the goal's
    # clock is not the station's end, the count is).
    [heavy | _] = floor(zone, @heavy)
    pick_up(zone, player, @heavy, heavy)
    [light | _] = floor(zone, @light)
    pick_up(zone, player, @light, light)
    await_aura(zone, player, @heavy_slow)
    seen = now_ms()
    sleep_until(seen + 1_000)

    assert @heavy_slow in auras(zone, player),
           "the heavy slow was gone a second on: #{inspect(auras(zone, player))}"

    trigger(zone, "Steps", :on_signal, [:fail, {@event, @shop_count}])

    assert eventually(fn -> script_took_slow_off?(zone, player) end, 3_000),
           "the station ended and the script took no load slow off the shopper: #{inspect(actions(zone))}"

    assert eventually(fn -> length(floor(zone, @light)) == 12 end, 8_000) ||
             flunk(
               "the gifts did not come back to the floor: #{length(floor(zone, @light))} of 12"
             )

    assert eventually(fn -> load_slows(zone, player) == [] end, 3_000),
           "the station ended with a load slow on the shopper: #{inspect(auras(zone, player))}"

    assert eventually(fn -> meter_removed?(zone, player) end, 3_000),
           "the meter was not taken off at the end: #{inspect(actions(zone))}"

    assert script_errors(zone) == []
  end

  test "the count met while a shopper carries (an advance to eighty): the load's slow and meter are taken off",
       %{id: id} do
    zone = zone(4_320)
    player = enter_player(zone, id)
    open_shop(zone, player)

    [heavy | _] = floor(zone, @heavy)
    pick_up(zone, player, @heavy, heavy)
    await_aura(zone, player, @heavy_slow)
    seen = now_ms()
    sleep_until(seen + 1_000)

    assert @heavy_slow in auras(zone, player),
           "the heavy slow was gone a second on: #{inspect(auras(zone, player))}"

    trigger(zone, "Steps", :on_signal, [:advance, {@event, @shop_count, @target}])
    await_status(zone, @shop_count, :succeeded)

    assert eventually(fn -> script_took_slow_off?(zone, player) end, 3_000),
           "the count met and the script took no load slow off the shopper: #{inspect(actions(zone))}"

    assert eventually(fn -> load_slows(zone, player) == [] end, 3_000),
           "the met count left a load slow on a shopper: #{inspect(auras(zone, player))}"

    assert eventually(fn -> meter_removed?(zone, player) end, 3_000),
           "the meter stayed up after the count: #{inspect(actions(zone))}"

    assert script_errors(zone) == []
  end

  test "a press of a gift the shopper cannot carry is refused before its cast: no cast starts, the gift stays",
       %{id: id} do
    zone = zone(4_321)
    player = enter_player(zone, id)
    open_shop(zone, player)

    # Six heavy (18), two normal (4) and three light (3): 25 units, the meter's 100%.
    assert pick_up_some(zone, player, @heavy, 6) == 6
    assert pick_up_some(zone, player, @normal, 2) == 2
    assert pick_up_some(zone, player, @light, 3) == 3
    # The packets of the pickups above are not the press's: drain them before the press.
    collect_packets(500)

    # A light gift pressed as the client's cast (ClientActivateUnitCast), not as a plain use.
    [light | _] = floor(zone, @light)
    move(zone, player, light.entity.position)
    Instance.activate_unit(zone, player, light.entity.guid, :cast)

    packets = collect_packets(1_000)

    refute Enum.any?(packets, fn {op, _} -> op == :server_spell_start end),
           "a cast of the full shopper's gift started: its cast bar runs and then nothing is picked up"

    # (The gifts picked up above regrow in this test build within 100 ms, so the count is not compared.)
    assert Enum.any?(floor(zone, @light), &(&1.entity.guid == light.entity.guid))
    assert meter_values(zone, player) == [] or List.last(meter_values(zone, player)) == 100.0
    assert script_errors(zone) == []
  end

  test "two shoppers casting on one gift: one gets it, the other gets nothing and no weight", %{
    id: id
  } do
    zone = zone(4_322)
    first = enter_player(zone, id)
    open_shop(zone, first)
    {_id, second} = another_player(zone, 3)
    move(zone, second, @shop_marker)

    [gift | _] = floor(zone, @light)
    move(zone, first, gift.entity.position)
    move(zone, second, gift.entity.position)
    Instance.activate_unit(zone, first, gift.entity.guid, :cast)
    Instance.activate_unit(zone, second, gift.entity.guid, :cast)

    eventually(
      fn -> not Enum.any?(floor(zone, @light), &(&1.entity.guid == gift.entity.guid)) end,
      5_000
    ) ||
      flunk("the gift stayed on the floor after both casts")

    eventually(
      fn -> Enum.any?([first, second], &(load_slows(zone, &1) != [])) end,
      3_000
    )

    holders = Enum.filter([first, second], &(load_slows(zone, &1) != []))

    assert length(holders) == 1,
           "the gift went to #{length(holders)} shoppers, not one: #{inspect(Enum.take(actions(zone), -12))}"

    [other] = [first, second] -- holders

    assert meter_values(zone, other) == [] or List.last(meter_values(zone, other)) == 0.0,
           "the shopper who lost the gift carries weight: #{inspect(meter_values(zone, other))}"

    assert script_errors(zone) == []
  end

  test "drawn as one of the run's stations, the Shop is played and the run goes on after it", %{
    id: id
  } do
    zone = zone(4_313)
    player = enter_player(zone, id)
    greet(zone, player)

    assert Enum.any?(drawn(zone), &(hd(&1) == @shop_gather)),
           "the Shop is not drawn: #{inspect(drawn(zone))}"

    for station <- drawn(zone) do
      if hd(station) == @shop_gather do
        open_station(zone, [player])
        win(zone, player)
      else
        succeed_station(zone, station)
      end
    end

    # The Shop's station is over and the run goes on: the showroom's gather is the next step.
    await_status(zone, @showroom_gather, :active)
    assert script_errors(zone) == []
  end

  test "a second run in the same zone starts the station clean: the first run's gifts come back once, no load carries over",
       %{id: id} do
    # A one-second regrowth (factor 10), so the gifts picked up below are still off the floor when the
    # run ends and its script unloads.
    TimeScale.put_factor!(10)

    zone = zone(4_314)
    first = enter_player(zone, id)
    open_shop(zone, first)

    assert pick_up_some(zone, first, @light, 3) == 3

    # Some of the three are still off the floor (with the one-second regrowth a slow run has one back already).
    assert length(floor(zone, @light)) < 12
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, first)
    _ = Instance.info(zone)

    assert eventually(fn -> running(zone) == nil end, 5_000) ||
             flunk("the run did not end with its last member: #{inspect(running(zone))}")

    second = enter_player(zone, id)
    open_shop(zone, second)
    assert count(zone, @shop_count) == 0

    assert eventually(fn -> length(floor(zone, @light)) == 12 end, 5_000) ||
             flunk(
               "on_unload did not put the first run's gifts back: #{length(floor(zone, @light))} of 12 on the floor"
             )

    # Longer than the one-second regrowth: a regrowth timer the unload did not cancel would spawn a
    # thirteenth gift here, or a duplicate of one that is already on the floor.
    Process.sleep(1_500)

    assert length(floor(zone, @light)) == 12,
           "a regrowth timer of the first run fired in the second run: #{length(floor(zone, @light))} of 12 on the floor"

    assert load_slows(zone, second) == []
    assert pick_up_some(zone, second, @light, 1) == 1
    bank_and_wait(zone, second, 1)
    assert script_errors(zone) == []
  end

  test "each gift's pickup plays its own activate spell: 77915 light, 77917 normal, 77918 heavy",
       %{
         id: id
       } do
    zone = zone(4_316)
    player = enter_player(zone, id)
    open_shop(zone, player)

    [light | _] = floor(zone, @light)
    pick_up(zone, player, @light, light)
    await_spell_start(77_915)

    [normal | _] = floor(zone, @normal)
    pick_up(zone, player, @normal, normal)
    await_spell_start(77_917)

    bank_and_wait(zone, player, 3)

    [heavy | _] = floor(zone, @heavy)
    pick_up(zone, player, @heavy, heavy)
    await_spell_start(77_918)

    assert script_errors(zone) == []
  end

  test "the chest never banks past the station's eighty: a load of twelve at 78 leaves the count at 80",
       %{
         id: id
       } do
    zone = zone(4_317)
    player = enter_player(zone, id)
    open_shop(zone, player)
    trigger(zone, "Steps", :on_signal, [:advance, {@event, @shop_count, 78}])
    await_count(zone, @shop_count, 78)

    assert pick_up_some(zone, player, @light, 12) == 12

    chest = chest(zone)
    move(zone, player, chest.entity.position)
    Instance.activate_unit(zone, player, chest.entity.guid, :plain)
    await_status(zone, @shop_count, :succeeded)
    Process.sleep(300)

    assert count(zone, @shop_count) == @target,
           "the count is #{count(zone, @shop_count)}, not #{@target}: the chest banked past the station"

    assert script_errors(zone) == []
  end

  test "the Shop ignores a use of a unit that is not its own: a Bargain Basement plushie changes nothing",
       %{
         id: id
       } do
    zone = zone(4_318)
    player = enter_player(zone, id)
    open_shop(zone, player)

    [plushie | _] = floor(zone, @plushie)
    move(zone, player, plushie.entity.position)
    Instance.activate_unit(zone, player, plushie.entity.guid, :plain)
    Process.sleep(300)

    assert status(zone, @shop_count) == :active
    assert count(zone, @shop_count) == 0

    refute Enum.any?(actions(zone), &(inspect(&1) =~ "#{plushie.entity.guid}")),
           "the Shop acted on another station's unit: #{inspect(actions(zone))}"

    assert script_errors(zone) == []
  end

  # -- the Carrying Weight meter, the collecting cast and the speed pads ----------------------

  # The meter values the client is sent for a shopper, in order (ServerHazardList of Hazard 249).
  defp meter_values(zone, guid) do
    for {_hook, {:packet, ^guid, %ServerHazardList{hazards: [%{hazard_id: @meter} = h]}}} <-
          actions(zone),
        do: h.meter
  end

  # The Carrying Weight meter is taken off: its list is empty and the hazard is removed (as the
  # radioactive pools end theirs), so no 0% bar stays on the screen.
  defp meter_removed?(zone, guid), do: meter_action(zone, guid, ServerHazardAction.remove())

  defp meter_action(zone, guid, action) do
    Enum.any?(
      actions(zone),
      &match?({_, {:packet, ^guid, %ServerHazardAction{hazard_id: @meter, action: ^action}}}, &1)
    )
  end

  test "the Carrying Weight meter (Hazard 249) reads 4% a unit: it rises on pickup, reads 0 at the chest, and stops at 100% with 25 units",
       %{id: id} do
    zone = zone(4_310)
    player = enter_player(zone, id)
    open_shop(zone, player)

    assert pick_up_some(zone, player, @heavy, 1) == 1

    eventually(fn -> meter_values(zone, player) == [12.0] end, 3_000) ||
      flunk("the meter after a heavy gift is #{inspect(meter_values(zone, player))}, not [12.0]")

    assert meter_action(zone, player, 0), "the meter was not enabled (ServerHazardAction enable)"

    assert pick_up_some(zone, player, @light, 1) == 1

    eventually(fn -> List.last(meter_values(zone, player)) == 16.0 end, 3_000) ||
      flunk("the meter after a light gift on top is #{inspect(meter_values(zone, player))}")

    bank_and_wait(zone, player, 4)

    eventually(fn -> meter_removed?(zone, player) end, 3_000) ||
      flunk("the meter at the chest was not taken off: #{inspect(actions(zone))}")

    # Twenty-five units: six heavy (18), two normal (4) and three light (3). The meter reads 100%.
    eventually(fn -> length(floor(zone, @heavy)) >= 6 end, 5_000) ||
      flunk("fewer than six heavy gifts on the floor")

    assert pick_up_some(zone, player, @heavy, 6) == 6
    assert pick_up_some(zone, player, @normal, 2) == 2
    assert pick_up_some(zone, player, @light, 3) == 3

    eventually(fn -> List.last(meter_values(zone, player)) == 100.0 end, 3_000) ||
      flunk("the meter at 25 units is #{inspect(meter_values(zone, player))}, not 100")

    # One unit more does not fit: the gift stays on the floor, and the meter is not sent above 100.
    [extra | _] = floor(zone, @light)
    Instance.activate_unit(zone, player, extra.entity.guid, :plain)
    Process.sleep(500)
    assert Enum.any?(floor(zone, @light), &(&1.entity.guid == extra.entity.guid))

    assert Enum.all?(meter_values(zone, player), &(&1 <= 100.0)),
           "the meter passed 100%: #{inspect(meter_values(zone, player))}"

    assert script_errors(zone) == []
  end

  test "a normal gift is a 2 s collecting cast: the client gets ServerSpellStart, and the gift is picked up at the cast's end",
       %{id: id} do
    zone = zone(4_311)
    player = enter_player(zone, id)
    open_shop(zone, player)

    [gift | _] = floor(zone, @normal)
    move(zone, player, gift.entity.position)
    started = System.monotonic_time(:millisecond)
    Instance.activate_unit(zone, player, gift.entity.guid, :cast)
    await_spell_start(77_917)

    assert Enum.any?(floor(zone, @normal), &(&1.entity.guid == gift.entity.guid)),
           "the gift left the floor before its cast ended"

    assert eventually(
             fn -> not Enum.any?(floor(zone, @normal), &(&1.entity.guid == gift.entity.guid)) end,
             5_000
           )

    cast_ms = System.monotonic_time(:millisecond) - started

    assert cast_ms >= @normal_cast_ms - 500,
           "the gift was picked up #{cast_ms} ms after the cast began, not after its #{@normal_cast_ms} ms"

    assert script_errors(zone) == []
  end

  test "the load's slow is the client's move-speed modifier: 0.85 with a heavy gift, 0.95 with a light one",
       %{id: id} do
    zone = zone(4_319)
    player = enter_player(zone, id)
    open_shop(zone, player)

    [heavy | _] = floor(zone, @heavy)
    pick_up(zone, player, @heavy, heavy)
    await_aura(zone, player, @heavy_slow)

    # Spell4 77927 (Heavy Hardware - Heavy Slow): a percentage on property 100, the move-speed
    # multiplier.
    modifier = modifier_of(zone, player, @heavy_slow)

    assert modifier.property == 100,
           "the heavy slow does not modify the move speed: #{inspect(modifier)}"

    assert_in_delta modifier.percentage, 0.85, 0.001

    assert script_errors(zone) == []
  end

  # -- the speed pads: the crossing, the client's aura on the pad, the other events ----------

  # The boost a shopper holds: Spell4 78054's modifier (property 100, the move-speed multiplier), or nil.
  defp boost_of(zone, guid), do: modifier_of(zone, guid, @speed_boost)

  # The pad's aura (80273) as the creature holds it: the zone's own record of the creature.
  defp cooldown_over?(zone, guid, pad_guid) do
    {world, instance} = zone
    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    until =
      pid
      |> :sys.get_state()
      |> get_in([:player_info, guid, :speed_pads, pad_guid])

    is_nil(until) or until <= System.monotonic_time(:millisecond)
  end

  # The speed pads report each crossing that fires (`Zone.SpeedPads`, telemetry :crossed) for the mall's
  # world: a pad the gate keeps shut is never reported, although the boost's own prerequisite would stop
  # its aura anyway.
  defp watch_pad_crossings do
    me = self()
    handler = "shop-pad-watch-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:bezgelor, :speed_pad, :crossed],
      fn _event, _measurements, meta, _config ->
        if meta.world_id == @mall, do: send(me, {:pad_crossed, meta})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
  end

  # The script's own removal of a load's slow from the shopper (its actions, as the zone logged them).
  # The prerequisite would drop the slow too once 4587 ends, so the removal is checked where the script makes it.
  defp script_took_slow_off?(zone, guid) do
    Enum.any?(actions(zone), fn
      {"ShopTillYouDrop", {:remove_aura, ^guid, spell}} -> spell in @load_slows
      _ -> false
    end)
  end

  defp pad_aura?(zone, guid, spell) do
    {world, instance} = zone
    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    pid
    |> :sys.get_state()
    |> get_in([:zone_creatures, Access.key(:creatures), guid, :auras])
    |> Kernel.||(%{})
    |> Map.values()
    |> Enum.any?(&(&1.spell4_id == spell))
  end

  # The pad's centre and the two ends of a straight run past it, along x (`side` metres off the pad along z).
  defp run_past(zone, player, side, reach) do
    [pad | _] = floor(zone, @speed_pad)
    {px, py, pz} = pad.entity.position
    from = {px - reach, py, pz + side}
    to = {px + reach, py, pz + side}
    move(zone, player, from)
    {pad, from, to}
  end

  test "a shopper running across a pad in one movement step gets the boost: 78054 at 1.5 move speed",
       %{
         id: id
       } do
    zone = zone(4_331)
    player = enter_player(zone, id)
    open_shop(zone, player)

    {_pad, _from, to} = run_past(zone, player, 0.0, 5.0)
    refute boost_of(zone, player), "boosted before the crossing"

    # One movement packet from 5 m before the pad to 5 m behind it: the segment crosses the pad.
    move(zone, player, to)

    eventually(fn -> boost_of(zone, player) != nil end, 3_000) ||
      flunk("a run across the pad gave no boost: #{inspect(auras(zone, player))}")

    modifier = boost_of(zone, player)
    assert modifier.property == 100
    assert_in_delta modifier.percentage, 1.5, 0.001
    assert script_errors(zone) == []
  end

  test "a shopper passing 2 m beside a pad gets no boost", %{id: id} do
    zone = zone(4_332)
    player = enter_player(zone, id)
    open_shop(zone, player)

    {_pad, _from, to} = run_past(zone, player, 2.0, 5.0)
    move(zone, player, to)
    Process.sleep(800)

    refute boost_of(zone, player), "boosted 2 m from the pad: #{inspect(auras(zone, player))}"
    assert script_errors(zone) == []
  end

  test "a second crossing gives the boost again, once the first has run out", %{id: id} do
    zone = zone(4_333)
    player = enter_player(zone, id)
    open_shop(zone, player)

    {_pad, _from, to} = run_past(zone, player, 0.0, 5.0)
    move(zone, player, to)
    eventually(fn -> boost_of(zone, player) != nil end, 3_000) || flunk("no first boost")

    # The boost runs out, and the pad's cooldown (the spell's longest duration) has passed with it.
    [pad | _] = floor(zone, @speed_pad)

    assert eventually(
             fn ->
               boost_of(zone, player) == nil and cooldown_over?(zone, player, pad.entity.guid)
             end,
             10_000
           ),
           "the boost did not run out, or the pad's cooldown did not pass"

    # Back to the start side without touching the pad (a 3 m side-step, then a run 5 m from it), and
    # across it again: the second crossing gives the boost again.
    [pad | _] = floor(zone, @speed_pad)
    {px, py, pz} = pad.entity.position
    move(zone, player, {px + 5.0, py, pz + 3.0})
    move(zone, player, {px - 5.0, py, pz + 3.0})
    move(zone, player, {px - 5.0, py, pz})
    move(zone, player, {px + 5.0, py, pz})

    eventually(fn -> boost_of(zone, player) != nil end, 3_000) ||
      flunk("the second crossing gave no boost: #{inspect(auras(zone, player))}")

    assert script_errors(zone) == []
  end

  test "an open station's pad carries the Speed Boost Aura (80273) itself; the shopper never has it",
       %{
         id: id
       } do
    zone = zone(4_334)
    player = enter_player(zone, id)
    open_shop(zone, player)

    [pad | _] = floor(zone, @speed_pad)

    assert eventually(fn -> pad_aura?(zone, pad.entity.guid, @speed_aura) end, 3_000),
           "the open station's pad has no Speed Boost Aura"

    {_pad, _from, to} = run_past(zone, player, 0.0, 5.0)
    move(zone, player, to)
    eventually(fn -> boost_of(zone, player) != nil end, 3_000) || flunk("no boost")

    refute @speed_aura in auras(zone, player), "the shopper holds the pad's aura"

    # The count met, the station is over: the pads go dark.
    win(zone, player)

    assert eventually(fn -> not pad_aura?(zone, pad.entity.guid, @speed_aura) end, 5_000),
           "the finished station's pad still carries its aura"

    assert script_errors(zone) == []
  end

  test "a pad gives nothing while its station is closed: a run across it gives no boost", %{
    id: id
  } do
    zone = zone(4_335)
    player = enter_player(zone, id)
    greet(zone, player)
    watch_pad_crossings()

    # The pad is on the floor from the start, but its station is closed until the gather is made.
    {pad, _from, to} = run_past(zone, player, 0.0, 5.0)
    move(zone, player, to)
    Process.sleep(800)

    # The 4587 prerequisite would stop the boost from landing anyway, so the pad's own gate is seen
    # where it fires: no crossing is counted.
    refute_received {:pad_crossed, _}

    refute boost_of(zone, player),
           "a closed station's pad boosted: #{inspect(auras(zone, player))}"

    refute pad_aura?(zone, pad.entity.guid, @speed_aura),
           "a closed station's pad carries its aura"

    assert script_errors(zone) == []
  end

  test "a full shopper's refused press stays in its zone: a light press in a second zone is cast",
       %{id: id} do
    zone_a = zone(4_349)
    full = enter_player(zone_a, id)
    open_shop(zone_a, full)

    # Six heavy (18), two normal (4) and three light (3): 25 units, the meter's 100%.
    assert pick_up_some(zone_a, full, @heavy, 6) == 6
    assert pick_up_some(zone_a, full, @normal, 2) == 2
    assert pick_up_some(zone_a, full, @light, 3) == 3
    collect_packets(500)

    [light_a | _] = floor(zone_a, @light)
    move(zone_a, full, light_a.entity.position)
    Instance.activate_unit(zone_a, full, light_a.entity.guid, :cast)

    refute Enum.any?(collect_packets(1_000), fn {op, _} -> op == :server_spell_start end),
           "the full shopper's press in its own zone started a cast"

    # A second zone, its own station open, a shopper with an empty load: the same press is cast.
    zone_b = zone(4_350)
    {_id_b, other} = another_player(zone_b, 1)
    open_shop(zone_b, other)
    collect_packets(500)

    [light_b | _] = floor(zone_b, @light)
    move(zone_b, other, light_b.entity.position)
    Instance.activate_unit(zone_b, other, light_b.entity.guid, :cast)

    assert Enum.any?(collect_packets(1_000), fn {op, _} -> op == :server_spell_start end),
           "a light press in the second zone was refused: a full shopper in another zone refused it"

    assert script_errors(zone_a) == []
    assert script_errors(zone_b) == []
  end

  # An effect that should last is checked after time has passed, not right after it starts.
  test "the boost holds for its 5 s: on at 1 s and at 4 s, and gone once the 5 s have run", %{
    id: id
  } do
    zone = zone(4_336)
    player = enter_player(zone, id)
    open_shop(zone, player)

    {_pad, _from, to} = run_past(zone, player, 0.0, 5.0)
    move(zone, player, to)

    eventually(fn -> boost_of(zone, player) != nil end, 3_000) ||
      flunk("no boost on the crossing")

    seen = now_ms()

    sleep_until(seen + 1_000)

    assert boost_of(zone, player) != nil,
           "the boost was gone 1 s after the touch: #{inspect(auras(zone, player))}"

    sleep_until(seen + 4_000)

    assert boost_of(zone, player) != nil,
           "the boost was gone 4 s after the touch: #{inspect(auras(zone, player))}"

    assert eventually(fn -> boost_of(zone, player) == nil end, 3_000),
           "the boost did not end"

    ended = now_ms() - seen
    assert ended >= 4_500, "the boost ended #{ended} ms after the touch, not after its 5 s"
    assert script_errors(zone) == []
  end

  test "a load's slow holds for as long as the load is carried, and the chest takes it off", %{
    id: id
  } do
    zone = zone(4_337)
    player = enter_player(zone, id)
    open_shop(zone, player)

    [light | _] = floor(zone, @light)
    pick_up(zone, player, @light, light)
    await_aura(zone, player, @light_slow)
    seen = now_ms()

    sleep_until(seen + 1_000)

    assert @light_slow in auras(zone, player),
           "the slow was gone 1 s after the pickup: #{inspect(auras(zone, player))}"

    sleep_until(seen + 5_000)

    assert @light_slow in auras(zone, player),
           "the slow was gone 5 s after the pickup: #{inspect(auras(zone, player))}"

    bank_and_wait(zone, player, 1)

    assert eventually(fn -> load_slows(zone, player) == [] end, 3_000),
           "the chest left a slow on the shopper: #{inspect(auras(zone, player))}"

    assert script_errors(zone) == []
  end

  test "the drop-off chest's cast takes its row's 2 s", %{id: id} do
    zone = zone(4_338)
    player = enter_player(zone, id)
    open_shop(zone, player)

    [light | _] = floor(zone, @light)
    pick_up(zone, player, @light, light)

    chest = chest(zone)
    move(zone, player, chest.entity.position)
    started = now_ms()
    Instance.activate_unit(zone, player, chest.entity.guid, :cast)

    # The cast is the row's 2 s. Not shorter: the count has not moved at 1.5 s (a loaded box only
    # makes the cast later, so this holds under load). Not longer by much: 3.5 s leaves room for the
    # tick and the poll that see the count, and still tells the row from a doubled cast.
    sleep_until(started + 1_500)

    assert count(zone, @shop_count) == 0,
           "the chest took the gift 1.5 s after the press: its cast is shorter than 2 s"

    await_count(zone, @shop_count, 1)
    took = now_ms() - started

    assert took <= 3_500,
           "the chest's cast took #{took} ms; its activateSpellCastTime row says 2000 ms"
  end

  test "after the run's end the pads are dark: a run across one gives no boost, and the aura is gone",
       %{
         id: id
       } do
    zone = zone(4_339)
    player = enter_player(zone, id)
    open_shop(zone, player)

    [pad | _] = floor(zone, @speed_pad)
    assert eventually(fn -> pad_aura?(zone, pad.entity.guid, @speed_aura) end, 3_000)

    trigger(zone, "Steps", :on_signal, [:fail, {@event, @shop_count}])

    assert eventually(fn -> not pad_aura?(zone, pad.entity.guid, @speed_aura) end, 3_000),
           "the pad kept its aura after the station ended"

    {_pad, _from, to} = run_past(zone, player, 0.0, 5.0)
    move(zone, player, to)
    Process.sleep(800)

    refute boost_of(zone, player),
           "a pad after the run's end boosted: #{inspect(auras(zone, player))}"

    assert script_errors(zone) == []
  end

  test "a shopper who joins after the station opens finds the pads lit", %{id: id} do
    zone = zone(4_340)
    first = enter_player(zone, id)
    open_shop(zone, first)

    [pad | _] = floor(zone, @speed_pad)
    {_id, _late} = another_player(zone, 3)

    assert eventually(fn -> pad_aura?(zone, pad.entity.guid, @speed_aura) end, 3_000),
           "a late joiner found the pad unlit"

    sleep_until(now_ms() + 1_000)

    assert pad_aura?(zone, pad.entity.guid, @speed_aura),
           "the pad's aura went out after a late join"

    assert script_errors(zone) == []
  end
end
