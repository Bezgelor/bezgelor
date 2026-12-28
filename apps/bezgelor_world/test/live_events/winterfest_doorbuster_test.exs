defmodule BezgelorWorld.LiveEvents.WinterfestDoorbusterTest.Steps do
  @moduledoc false
  # Closes a step the test names: the Main Event's, which this file does not play.
  use BezgelorWorld.Script

  @impl true
  def on_signal(how, objective, _ctx) when how in [:succeed, :fail],
    do: [{:public_event, how, 679, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.WinterfestDoorbusterTest do
  @moduledoc """
  The Doorbuster station of the SuperMall in the Sky (public event 679, world 3094), played in a real zone
  instance: the gather at the stores (`4537`), then four stores one after the other (`4502` to `4505`), each a
  door to break, presents to break and fifteen gifts to take, with the optional time limit for all four
  (`4559`, 270 s) beside them (`BezgelorWorld.Scripts.Winterfest.Doorbuster`).

  The doors and presents are the units the mall places; they are broken by a player's damage (a real cast is
  `BezgelorWorld.LiveEvents.WinterfestDoorbusterCombatTest`) and the gifts are taken with the vacuum. The run
  draws this station alone. The time limit is the zone's own clock: the test that loses to it sets the
  objective's start back, and the event's tick finds it run out. After that the open store's broken presents
  come back every 30 s, so a present nobody can reach does not keep the run open for good.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it.
  setup do
    BezgelorWorld.SuperMallOpen.open()
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorData.Instances
  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Run
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 300_000

  @mall 3094
  @event 679
  @entry 47_085
  @greeter 4388
  @greeter_marker 49_197
  @gather 4537
  @gather_marker 48_965
  @clock 4559
  @showroom_gather 4578
  @main 4577
  @announcer 68_307
  @cold_cash 9
  @everything 100_000_000

  # The stores in the order they open: step, door, wall, present, virtual item.
  @stores [
    {4502, 68_250, 68_187, 68_190, 1180},
    {4503, 68_329, 68_328, 68_373, 1181},
    {4504, 68_331, 68_330, 68_374, 1182},
    {4505, 68_333, 68_332, 68_375, 1183}
  ]
  @first_store hd(@stores)

  # -- the zone and its run ---------------------------------------------------------------

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_537,
      public_events: [Stations.with_finished(Stations.definition(), [@gather])],
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.Doorbuster, nil},
        {:map, [@mall], BezgelorWorld.LiveEvents.WinterfestDoorbusterTest.Steps, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp shopper(zone, opts \\ []) do
    id = 976_800_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    guid =
      enter(zone, connection(),
        id: id,
        position: opts[:position] || wl(@entry),
        character: [level: 50, faction_id: opts[:faction] || 167]
      )

    {id, guid}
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
      nil -> %{status: nil, count: nil}
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp status(zone, id), do: objective(zone, id).status
  defp count(zone, id), do: objective(zone, id).count

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk(
        "objective #{id} is #{inspect(objective(zone, id))}, not #{status}; " <>
          "script errors #{inspect(script_errors(zone), limit: 3)}"
      )
  end

  defp alive(zone, creature) do
    zone
    |> creatures_of(creature, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&(&1.ai.state != :dead and (&1.entity.health || 0) > 0))
  end

  defp health(zone, player) do
    {:ok, entity} = Instance.get_entity(zone, player)
    entity.health
  end

  defp placed(creature) do
    Enum.filter(
      Instances.spawns(Instances.for_world(@mall), :normal),
      &(&1.creature_id == creature)
    )
  end

  # -- playing it -------------------------------------------------------------------------

  # The greeting and the gather: the first store is open.
  defp gather(zone, players) do
    await_status(zone, @greeter, :active)
    for p <- players, do: move(zone, p, wl(@greeter_marker))
    await_status(zone, @gather, :active)
    for p <- players, do: move(zone, p, wl(@gather_marker))
    await_status(zone, elem(@first_store, 0), :active)
  end

  defp break(zone, player, unit) do
    move(zone, player, unit.entity.position)
    damage(zone, unit.entity.guid, player, @everything)
  end

  defp break_door(zone, player, door) do
    [unit] = alive(zone, door)
    break(zone, player, unit)
    assert alive(zone, door) == []
  end

  # Breaks `n` presents and takes their gifts, each where the present stood.
  defp take(zone, player, present, n) do
    units = Enum.take(alive(zone, present), n)
    assert length(units) == n, "#{length(units)} of #{n} presents #{present} stand in the store"

    for unit <- units do
      break(zone, player, unit)
      Instance.loot(zone, player, :vacuum)
    end

    _ = Instance.info(zone)
    :ok
  end

  # What lies on the mall's floor: `{kind, item}`.
  defp gifts({world_id, instance_id}) do
    drops = Instance.loot_list(GenServer.whereis(Instance.via_tuple(world_id, instance_id))).drops
    for d <- drops, do: {d.drop.kind, d.drop[:item_id]}
  end

  defp empty(zone, player, {step, door, _wall, present, _item}) do
    await_status(zone, step, :active)
    break_door(zone, player, door)
    take(zone, player, present, 15)
    await_status(zone, step, :succeeded)
  end

  defp finish_run(zone) do
    for step <- [@showroom_gather, @main] do
      await_status(zone, step, :active)
      assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, step])
    end

    assert eventually(fn -> running(zone) == nil end, 5_000) || flunk("the run did not end")
  end

  defp cold_cash(id), do: get_in(MemoryStore.dump(id), [:currency, @cold_cash]) || 0

  # The announcer's lines among the packets a player was sent: `{text, speaker}`.
  defp lines(packets) do
    for {:server_story_text_communicator, data} <- packets do
      {:ok, text, r} = PacketReader.read_bits(PacketReader.new(data), 32)
      {:ok, _random, r} = PacketReader.read_bits(r, 32)
      {:ok, _, r} = PacketReader.read_bits(r, 8)
      {:ok, speaker, _} = PacketReader.read_bits(r, 18)
      {text, speaker}
    end
  end

  # The time limit's 270 seconds are over: its start is set back by that much.
  defp run_out_the_clock(zone) do
    {world_id, instance_id} = zone
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))

    :sys.replace_state(pid, fn state ->
      update_in(
        state,
        [
          Access.key!(:public_events),
          Access.key!(:events),
          @event,
          Access.key!(:objectives),
          @clock
        ],
        &%{&1 | activated_at: &1.activated_at - 270_000}
      )
    end)
  end

  # -- won --------------------------------------------------------------------------------

  test "one shopper empties the four stores inside the time: every step, every line, and the pay of a station won" do
    zone = zone()
    {id, player} = shopper(zone)
    gather(zone, [player])

    for {step, _, _, _, _} <- tl(@stores), do: assert(status(zone, step) == :inactive)

    # The clock starts eight seconds after the first store opens, with 270 seconds on it.
    assert status(zone, @clock) == :inactive
    refute eventually(fn -> status(zone, @clock) != :inactive end, 6_500), "the clock is early"
    await_status(zone, @clock, :active, 4_000)

    for {step, _door, wall, present, _item} = store <- @stores do
      [shutter] = alive(zone, wall)

      refute Map.get(shutter, :door_open, false),
             "store #{step} stands open before its door broke"

      empty(zone, player, store)
      assert count(zone, step) == 15

      [shutter] = alive(zone, wall)
      assert shutter.door_open, "the shutter of store #{step} is still down"

      # What was not needed bursts with the count.
      assert eventually(fn -> alive(zone, present) == [] end, 2_000) ||
               flunk("#{length(alive(zone, present))} presents are left in store #{step}")
    end

    assert status(zone, @clock) == :succeeded
    await_status(zone, @showroom_gather, :active)

    assert lines(collect_packets(500)) ==
             for(
               line <- [635_724, 635_725, 635_726, 635_727, 635_728, 635_731],
               do: {line, @announcer}
             )

    finish_run(zone)
    {_medal, won} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(id) == won end, 3_000) ||
             flunk("paid #{cold_cash(id)}, not #{won}")

    assert script_errors(zone) == []
  end

  # -- the clock runs out -----------------------------------------------------------------

  test "the time runs out: the stores stay open, the station is played to its end with the other line, and it is a station won" do
    zone = zone()
    {id, player} = shopper(zone)
    gather(zone, [player])

    empty(zone, player, @first_store)
    await_status(zone, @clock, :active, 10_000)
    run_out_the_clock(zone)
    await_status(zone, @clock, :failed, 3_000)

    assert status(zone, 4503) == :active, "the time limit closed a store"
    assert running(zone).status == :active

    for store <- tl(@stores), do: empty(zone, player, store)

    assert status(zone, @clock) == :failed, "the missed time limit was made good"

    told = for {line, _} <- lines(collect_packets(500)), do: line
    assert List.last(told) == 635_730
    refute 635_731 in told

    finish_run(zone)
    {_medal, won} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(id) == won end, 3_000) ||
             flunk("a late Doorbuster was paid #{cold_cash(id)}, not the #{won} of its medal")

    assert script_errors(zone) == []
  end

  # The run's event without a zone, up to the Main Event: the gather, the clock opened (the script's part) and,
  # when `late?`, run out, then the four stores.
  defp played(late?) do
    definition = Stations.with_finished(Stations.definition(), [@gather])
    shopper = %{guid: 1, character_id: 1, name: "Shopper", class: 1, path: 0, level: 50}
    {e, _} = PublicEvent.new(Data.template(@event), Run.draw(definition, 1), 0)
    {e, _} = PublicEvent.join(e, shopper, 1)

    e.definition.sequence
    |> List.flatten()
    |> Enum.take_while(&(&1 != @main))
    |> Enum.reduce(e, fn step, e ->
      {e, _} = PublicEvent.succeed(e, step, 10)

      if step == @gather do
        {e, _} = PublicEvent.activate(e, @clock, 11)
        if late?, do: elem(PublicEvent.fail(e, @clock, 12), 0), else: e
      else
        e
      end
    end)
  end

  test "the clock costs its bonus points and nothing else: the station is won either way" do
    in_time = played(false)
    late = played(true)

    assert in_time.objectives[@clock].status == :succeeded
    assert late.objectives[@clock].status == :failed

    bonus = late.objectives[@clock].def.medal_points
    assert bonus > 0

    assert PublicEvent.medal_points(in_time) - PublicEvent.medal_points(late) == bonus,
           "the clock's #{bonus} points: #{PublicEvent.medal_points(in_time)} in time, " <>
             "#{PublicEvent.medal_points(late)} late"

    assert BezgelorWorld.MallRunStations.won_stations(in_time) == [@gather]

    assert BezgelorWorld.MallRunStations.won_stations(late) == [@gather],
           "a late Doorbuster is not won as the in-time one is: #{inspect(BezgelorWorld.MallRunStations.won_stations(late))}"

    assert Run.time_goal(Stations.definition(), @gather) == nil
  end

  # -- the presents -----------------------------------------------------------------------

  test "a present counts once, when its gift is taken, and gives nothing else" do
    zone = zone()
    {_id, player} = shopper(zone)
    gather(zone, [player])
    {step, door, _wall, present, item} = @first_store
    break_door(zone, player, door)
    assert gifts(zone) == [], "a broken door left #{inspect(gifts(zone))}"

    # The five nearest the door: the store is 36 m across and the vacuum reaches 30 m, so one of any five
    # can lie too far off for a single vacuum.
    [%{position: at}] = placed(door)

    near =
      Enum.sort_by(
        alive(zone, present),
        &BezgelorWorld.Script.Context.distance(&1.entity.position, at)
      )

    for unit <- Enum.take(near, 5), do: break(zone, player, unit)
    _ = Instance.info(zone)
    assert count(zone, step) == 0, "a broken present counted before its gift was taken"

    assert gifts(zone) == List.duplicate({:virtual, item}, 5)

    Instance.loot(zone, player, :vacuum)
    _ = Instance.info(zone)
    assert count(zone, step) == 5
    assert script_errors(zone) == []
  end

  for {name, faction} <- [{"an Exile", 167}, {"a Dominion", 166}] do
    test "the doors and presents of all four stores are no opponents for #{name} shopper: hit, they neither swing nor leave their place" do
      zone = zone()
      units = for {_, door, _, present, _} <- @stores, creature <- [door, present], do: creature
      shoppers = for _ <- units, do: zone |> shopper(faction: unquote(faction)) |> elem(1)
      gather(zone, shoppers)

      # Each shopper stands beside a unit of their own, within reach of a swing, and has hurt it.
      beside =
        for {player, creature} <- Enum.zip(shoppers, units) do
          [unit | _] = alive(zone, creature)
          {x, y, z} = unit.entity.position
          move(zone, player, {x - 2.0, y, z})
          damage(zone, unit.entity.guid, player, 100)
          {player, creature, unit.entity.guid, unit.entity.position, health(zone, player)}
        end

      # (a creature's swing comes every 1.5 s)
      hurt = fn ->
        case for(
               {p, c, _, _, own} <- beside,
               health(zone, p) < own,
               do: {c, health(zone, p), own}
             ) do
          [] -> false
          hits -> hits
        end
      end

      hits = eventually(hurt, 6_000)

      refute hits,
             "these creatures hit back (creature, health left, health before): #{inspect(hits)}"

      for {_, creature, guid, position, _} <- beside do
        unit = Enum.find(alive(zone, creature), &(&1.entity.guid == guid))
        assert unit.entity.position == position, "creature #{creature} left its place"
        assert unit.entity.health < unit.entity.max_health, "creature #{creature} healed"
      end

      assert script_errors(zone) == []
    end
  end

  # A shopper of their own for a door and a present of every store, `off` metres from it.
  defp beside_each(zone, off) do
    units = for {_, door, _, present, _} <- @stores, creature <- [door, present], do: creature
    shoppers = for _ <- units, do: zone |> shopper() |> elem(1)
    gather(zone, shoppers)

    for {player, creature} <- Enum.zip(shoppers, units) do
      [unit | _] = alive(zone, creature)
      {x, y, z} = unit.entity.position
      move(zone, player, {x - off, y, z})
      {player, creature, unit}
    end
  end

  defp now(zone, unit),
    do: Enum.find(alive(zone, unit.entity.creature_id), &(&1.entity.guid == unit.entity.guid))

  test "a door or a present starts no fight with a shopper who stands beside it" do
    zone = zone()
    beside = beside_each(zone, 2.0)

    fighting = fn ->
      found =
        for {_, id, unit} <- beside, (state = now(zone, unit).ai.state) != :idle, do: {id, state}

      found != [] and found
    end

    started = eventually(fighting, 4_000)
    refute started, "these took up a fight with a shopper who did nothing: #{inspect(started)}"
  end

  test "a door or a present hit from fifteen metres off does not run after the shopper" do
    zone = zone()
    beside = beside_each(zone, 15.0)
    for {player, _, unit} <- beside, do: damage(zone, unit.entity.guid, player, 100)

    running = fn ->
      found =
        for {_, id, unit} <- beside,
            now(zone, unit).entity.position != unit.entity.position,
            do: id

      found != [] and found
    end

    gone = eventually(running, 4_000)
    refute gone, "these left their place: #{inspect(gone)}"

    for {_, id, unit} <- beside,
        do:
          assert(now(zone, unit).entity.health < unit.entity.health, "creature #{id} was not hit")
  end

  test "a present broken from across the store leaves its gift too" do
    zone = zone()
    {_id, player} = shopper(zone)
    gather(zone, [player])
    {_step, _door, _wall, present, item} = @first_store

    [unit | _] = alive(zone, present)
    {x, y, z} = unit.entity.position
    move(zone, player, {x - 25.0, y, z})
    damage(zone, unit.entity.guid, player, 100)
    # (a zone tick or two, in which a unit may give up a target it cannot reach)
    Process.sleep(1_000)
    damage(zone, unit.entity.guid, player, @everything)
    _ = Instance.info(zone)
    assert gifts(zone) == [{:virtual, item}]
  end

  test "a store emptied of presents with gifts missing is stocked again" do
    zone = zone()
    {_id, player} = shopper(zone)
    gather(zone, [player])
    {step, door, _wall, present, _item} = @first_store
    break_door(zone, player, door)

    # Every present broken and not one gift taken.
    for unit <- alive(zone, present), do: break(zone, player, unit)
    assert alive(zone, present) == []
    assert status(zone, step) == :active

    stock = length(placed(present))

    assert eventually(fn -> length(alive(zone, present)) == stock end, 13_000) ||
             flunk("#{length(alive(zone, present))} of #{stock} presents came back")

    # (the door stays broken)
    assert alive(zone, door) == []
    assert script_errors(zone) == []
  end

  test "a store that was broken into before its turn is whole when it opens" do
    zone = zone()
    {_id, player} = shopper(zone)
    gather(zone, [player])
    {step, door, wall, present, _item} = Enum.at(@stores, 1)

    break_door(zone, player, door)
    for unit <- alive(zone, present), do: break(zone, player, unit)
    assert count(zone, step) == 0

    empty(zone, player, @first_store)
    await_status(zone, step, :active)

    assert length(alive(zone, door)) == 1
    assert length(alive(zone, present)) == length(placed(present))
    assert [%{door_open: false}] = alive(zone, wall)

    empty(zone, player, Enum.at(@stores, 1))
    assert script_errors(zone) == []
  end

  # -- the refill after the clock ---------------------------------------------------------

  # The refill timers the Doorbuster's script has running (its `:clock` is the 8 s before the time limit).
  defp refills({world_id, instance_id}) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))

    [script] =
      for {{:map, BezgelorWorld.Scripts.Winterfest.Doorbuster, _}, script} <-
            state.scripts.instances,
          do: script

    Map.keys(script.timers) -- [:clock]
  end

  defp clock_out(zone) do
    await_status(zone, @clock, :active, 10_000)
    run_out_the_clock(zone)
    await_status(zone, @clock, :failed, 3_000)
  end

  defp whole(zone, present), do: length(alive(zone, present)) == length(placed(present))

  defp await_stock(zone, present, ms) do
    assert eventually(fn -> whole(zone, present) end, ms) ||
             flunk(
               "#{length(alive(zone, present))} of #{length(placed(present))} presents #{present} " <>
                 "stand after #{ms} ms; refill timers #{inspect(refills(zone))}"
             )
  end

  # The open store when one of its presents is out of reach and too many gifts are lost: ten gifts are
  # taken, and another shopper breaks the other presents but one and leaves the mall with their gifts.
  # Returns the present that nobody touched.
  defp lose_gifts(zone, player, {step, door, _wall, present, _item}) do
    await_status(zone, step, :active)
    break_door(zone, player, door)
    {_id, leaver} = shopper(zone)
    [unreachable | others] = alive(zone, present)
    {mine, lost} = Enum.split(others, 10)
    for unit <- lost, do: break(zone, leaver, unit)
    assert length(gifts(zone)) == length(lost)
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, leaver)
    _ = Instance.info(zone)

    for unit <- mine do
      break(zone, player, unit)
      Instance.loot(zone, player, :vacuum)
    end

    # The gifts of the shopper who left lie there for nobody else.
    Instance.loot(zone, player, :vacuum)
    _ = Instance.info(zone)
    assert count(zone, step) == 10
    unreachable
  end

  # The last five gifts, from the presents that came back.
  defp finish_store(zone, player, {step, _door, _wall, present, _item}, unreachable) do
    guid = unreachable.entity.guid
    back = Enum.reject(alive(zone, present), &(&1.entity.guid == guid))

    assert length(back) == length(placed(present)) - 1,
           "the untouched present is not the one left"

    for unit <- Enum.take(back, 5) do
      break(zone, player, unit)
      Instance.loot(zone, player, :vacuum)
    end

    await_status(zone, step, :succeeded)
    assert count(zone, step) == 15
  end

  defp assert_paid_once(zone, id) do
    finish_run(zone)
    {_medal, won} = Stations.medal_pay(zone)
    assert won > 0

    assert eventually(fn -> cold_cash(id) == won end, 3_000) ||
             flunk("paid #{cold_cash(id)}, not #{won}")

    refute eventually(fn -> cold_cash(id) != won end, 2_000), "paid again: #{cold_cash(id)}"
  end

  test "a present nobody can reach and too many gifts lost: after the clock the others come back, the store is finished and the run pays once" do
    zone = zone()
    {id, player} = shopper(zone)
    gather(zone, [player])
    {_, _, _, present, _} = store = @first_store

    unreachable = lose_gifts(zone, player, store)
    assert length(alive(zone, present)) == 1
    assert refills(zone) == []

    clock_out(zone)
    await_stock(zone, present, 33_000)
    finish_store(zone, player, store, unreachable)

    for next <- tl(@stores), do: empty(zone, player, next)
    assert refills(zone) == [], "the refill goes on after the last store"
    assert_paid_once(zone, id)
    assert script_errors(zone) == []
  end

  test "the same in a store that opens after the clock has run out" do
    zone = zone()
    {id, player} = shopper(zone)
    gather(zone, [player])
    clock_out(zone)
    empty(zone, player, @first_store)

    {_, _, _, present, _} = store = Enum.at(@stores, 1)
    unreachable = lose_gifts(zone, player, store)
    await_stock(zone, present, 33_000)
    assert refills(zone) == [:refill]
    finish_store(zone, player, store, unreachable)

    for next <- Enum.drop(@stores, 2), do: empty(zone, player, next)
    assert refills(zone) == [], "the refill goes on after the last store"
    assert_paid_once(zone, id)
    assert script_errors(zone) == []
  end

  test "before the clock runs out a broken present stays broken while others stand" do
    zone = zone()
    {_id, player} = shopper(zone)
    gather(zone, [player])
    {step, door, _wall, present, _item} = @first_store
    break_door(zone, player, door)
    take(zone, player, present, 5)
    left = length(placed(present)) - 5
    await_status(zone, @clock, :active, 10_000)
    assert refills(zone) == []

    # Longer than the 30 s of the refill after the clock.
    refute eventually(fn -> length(alive(zone, present)) != left end, 33_000),
           "#{length(alive(zone, present))} presents stand before the clock is out, not #{left}"

    assert status(zone, @clock) == :active
    assert count(zone, step) == 5
    assert script_errors(zone) == []
  end

  test "a store with every present broken is stocked after 10 s also around the clock's end, with one refill timer" do
    zone = zone()
    {_id, player} = shopper(zone)
    gather(zone, [player])
    {step, door, _wall, present, _item} = @first_store
    break_door(zone, player, door)
    await_status(zone, @clock, :active, 10_000)

    # Emptied just before the clock runs out: the 10 s go on, the 30 s do not take their place.
    for unit <- alive(zone, present), do: break(zone, player, unit)
    assert refills(zone) == [:refill]
    clock_out(zone)
    assert refills(zone) == [:refill]
    await_stock(zone, present, 13_000)

    # Emptied after it.
    for unit <- alive(zone, present), do: break(zone, player, unit)
    assert refills(zone) == [:refill]
    await_stock(zone, present, 13_000)
    assert eventually(fn -> refills(zone) == [:refill] end, 1_000)
    assert status(zone, step) == :active
    assert script_errors(zone) == []
  end

  test "everybody leaves a late store: the refill ends with the run, and the next run has none" do
    zone = zone()
    {_id, player} = shopper(zone)
    gather(zone, [player])
    take(zone, player, elem(@first_store, 3), 3)
    clock_out(zone)
    assert refills(zone) == [:refill]

    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)

    assert eventually(fn -> running(zone) == nil end, 5_000) ||
             flunk("the run outlived its player")

    assert refills(zone) == [], "the refill outlived the run"

    {_id, player} = shopper(zone)
    await_status(zone, @greeter, :active)
    assert_whole(zone)
    gather(zone, [player])
    take(zone, player, elem(@first_store, 3), 3)
    await_status(zone, @clock, :active, 10_000)
    assert refills(zone) == []
    assert script_errors(zone) == []
  end

  # -- leaving, dying, arriving late ------------------------------------------------------

  test "a shopper who dies in a store gets up and goes on" do
    zone = zone()
    {_id, player} = shopper(zone)
    gather(zone, [player])
    {step, door, _wall, present, _item} = @first_store
    break_door(zone, player, door)
    take(zone, player, present, 4)

    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    _ = Instance.info(zone)
    assert status(zone, step) == :active
    assert count(zone, step) == 4

    assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
    take(zone, player, present, 11)
    await_status(zone, step, :succeeded)
    await_status(zone, 4503, :active)
    assert script_errors(zone) == []
  end

  test "one shopper leaves and another arrives in the middle: the station goes on, and the late one's gifts count" do
    zone = zone()
    {_id, first} = shopper(zone)
    {_id, second} = shopper(zone)
    gather(zone, [first, second])
    empty(zone, first, @first_store)

    {step, door, _wall, present, _item} = store = Enum.at(@stores, 1)
    await_status(zone, step, :active)
    break_door(zone, first, door)
    take(zone, first, present, 4)

    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, first)
    _ = Instance.info(zone)
    assert status(zone, step) == :active
    assert count(zone, step) == 4

    {_id, late} = shopper(zone)
    assert status(zone, step) == :active
    take(zone, late, present, 11)
    await_status(zone, step, :succeeded)

    for next <- Enum.drop(@stores, Enum.find_index(@stores, &(&1 == store)) + 1),
        do: empty(zone, late, next)

    await_status(zone, @showroom_gather, :active)
    assert script_errors(zone) == []
  end

  test "everybody leaves in the middle: the next group finds four whole stores and no old clock" do
    zone = zone()
    {_id, player} = shopper(zone)
    gather(zone, [player])
    empty(zone, player, @first_store)
    break_door(zone, player, elem(Enum.at(@stores, 1), 1))

    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)

    assert eventually(fn -> running(zone) == nil end, 5_000) ||
             flunk("the run outlived its player")

    {_id, player} = shopper(zone)
    await_status(zone, @greeter, :active)
    assert_whole(zone)

    # The clock of the run that was left does not start in the new one, which is still at the greeter.
    refute eventually(fn -> status(zone, @clock) != :inactive end, 9_000),
           "the clock of the run before started in this one"

    gather(zone, [player])
    for store <- @stores, do: empty(zone, player, store)
    await_status(zone, @showroom_gather, :active)
    assert script_errors(zone) == []
  end

  test "a second run in the same mall has its doors and presents again, and can be won" do
    zone = zone()
    {id, player} = shopper(zone)

    Enum.reduce(1..2, 0, fn run, paid ->
      gather(zone, [player])
      assert_whole(zone, elem(@first_store, 0))
      for store <- @stores, do: empty(zone, player, store)
      finish_run(zone)

      # Each run is paid the medal it has, so the expected total is the sum of the two runs' pays.
      {_medal, won} = Stations.medal_pay(zone)
      paid = paid + won

      assert eventually(fn -> cold_cash(id) == paid end, 3_000) ||
               flunk("run #{run} paid up to #{cold_cash(id)}, not #{paid}")

      if run == 1 do
        assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
        _ = Instance.info(zone)
        enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])
      end

      paid
    end)

    assert script_errors(zone) == []
  end

  # Every unit the mall places for the stores stands once, at its place, with the shutters down.
  defp assert_whole(zone, at \\ @greeter) do
    for {_step, door, wall, present, _item} <- @stores, creature <- [door, present] do
      where = fn units ->
        Enum.sort(for {x, y, z} <- units, do: {round(x), round(y), round(z)})
      end

      whole? = fn ->
        where.(for u <- alive(zone, creature), do: u.entity.position) ==
          where.(for s <- placed(creature), do: s.position)
      end

      assert eventually(whole?, 3_000) ||
               flunk(
                 "at #{at}: #{length(alive(zone, creature))} of creature #{creature} stand, " <>
                   "the mall places #{length(placed(creature))}"
               )

      assert Enum.all?(alive(zone, wall), &(not Map.get(&1, :door_open, false))),
             "wall #{wall} stands open"
    end
  end

  # -- the data ---------------------------------------------------------------------------

  test "the script's stores are the client's rows, with a door, a wall and at least fifteen presents each" do
    stores = BezgelorWorld.Scripts.Winterfest.Doorbuster.stores()

    for {step, door, wall, present, item} <- @stores do
      assert %{door: ^door, wall: ^wall, present: ^present} = stores[step]
      row = BezgelorData.PublicEvents.objective(@event, step)
      assert %{type: :virtual_collect, count: 15, object_id: ^item} = row

      assert length(placed(door)) == 1
      assert length(placed(wall)) == 1
      assert length(placed(present)) >= 15
    end

    assert %{failure_ms: 270_000, count: 1} = BezgelorData.PublicEvents.objective(@event, @clock)
  end
end
