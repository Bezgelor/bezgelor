defmodule BezgelorWorld.LiveEvents.WinterfestBargainBasementZoneTest do
  @moduledoc """
  The Bargain Basement played in a real zone: the plushies float and are taken by touching them, for
  everybody, only while the count (4485) is open; the announcer speaks at the recorded moments; the four
  minutes (4608) end nothing: the count stays open until forty plushies are gathered, the station is then
  won and counted in the run's medal (a station alone pays nothing: a run pays by its medal, once, at its
  finish), and only the clock's own medal points are missing (in the recordings
  of the SuperMall a group gathered on for about 5:20 and the run went on); the gravity device lifts a
  shopper and stays; and the station played a second time in the same instance finds its plushies again,
  at their height. After the four minutes the spots already gathered are filled again every 30 s until the
  forty are counted, so a plushie nobody can reach does not keep the run open for good.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it;
  # the Bargain Basement (4609) is closed in the run unless it is among the stations the run finished.
  setup do
    BezgelorWorld.SuperMallOpen.open()
    original = BezgelorWorld.OpenStation.open([4609])
    on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)
    :ok
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorData.Instances
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @mall 3094
  @event 679
  @cold_cash 9
  @entry 47_085
  @greeter 4388
  @greeter_marker 49_197
  @gather 4609
  @gather_marker 49_199
  @plushies 4485
  @plushie 68_341
  @clock 4608
  @showroom_gather 4578
  @main 4577
  @announcer 68_307
  @device 68_491
  @bobblehead 68_415
  @bobbleheads 4572
  @device_spell 80_318
  @renewal_spell 80_332
  # Far from the store (a step over 20 m is a relocation: only where it ends counts).
  @far {560.9, -908.1, 119.0}

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_609,
      public_events: [Stations.with_finished(Stations.definition(), [@gather])],
      scripts:
        Stations.zone_scripts([
          {:map, [@mall], BezgelorWorld.Scripts.Winterfest.BargainBasement, nil}
        ]),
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
      nil -> %{status: nil, count: nil}
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp status(zone, id), do: objective(zone, id).status

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk("objective #{id} is #{inspect(objective(zone, id))}, not #{status}")
  end

  defp cold_cash(id), do: get_in(MemoryStore.dump(id), [:currency, @cold_cash]) || 0

  defp succeed(zone, step) do
    await_status(zone, step, :active)
    assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, step}])
  end

  # The plushies that stand (a taken one is despawned).
  defp plushies(zone) do
    zone
    |> creatures_of(@plushie, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.reject(&Map.get(&1, :despawned, false))
  end

  # The plushies' places, `n` of them from the lowest, as they stand now.
  defp places(zone), do: for(unit <- plushies(zone), do: {unit.entity.guid, unit.entity.position})

  # Takes the plushies at `spots`, one after the other, by running through each: no key, no cast.
  defp collect(zone, player, spots) do
    for {_guid, spot} <- spots do
      taken = objective(zone, @plushies).count

      # From far away (a step over 20 m is a relocation: only where it ends counts), so that the way
      # from one plushie to the next takes no other.
      move(zone, player, wl(@entry))
      move(zone, player, spot)

      assert eventually(fn -> objective(zone, @plushies).count == taken + 1 end, 3_000),
             "plushie #{taken + 1} did not count: #{inspect(objective(zone, @plushies))}"
    end
  end

  defp lines(packets) do
    for {:server_story_text_communicator, data} <- packets do
      {:ok, text, r} = PacketReader.read_bits(PacketReader.new(data), 32)
      {:ok, _random, r} = PacketReader.read_bits(r, 32)
      {:ok, _, r} = PacketReader.read_bits(r, 8)
      {:ok, speaker, _} = PacketReader.read_bits(r, 18)
      {text, speaker}
    end
  end

  # The mall's own step after the Basement and the Main Event, closed by the test.
  defp finish_run(zone) do
    succeed(zone, @showroom_gather)
    succeed(zone, @main)
    assert eventually(fn -> running(zone) == nil end, 5_000) || flunk("the run did not end")
  end

  defp start(zone, player) do
    await_status(zone, @greeter, :active)
    move(zone, player, wl(@greeter_marker))
    await_status(zone, @gather, :active)
    move(zone, player, wl(@gather_marker))
    await_status(zone, @plushies, :active)
  end

  # The Bargain Basement's station is done when its last step (the plushies) has succeeded.
  defp wins({world_id, instance_id}) do
    state = Instance.via_tuple(world_id, instance_id) |> GenServer.whereis() |> :sys.get_state()

    for {id, o} <- state.public_events.events[@event].objectives,
        id == @plushies and o.status == :succeeded,
        into: MapSet.new(),
        do: id
  end

  # The four minutes are over: their start is set back by that much.
  defp run_out_the_clock({world_id, instance_id}) do
    path = [
      Access.key!(:public_events),
      Access.key!(:events),
      @event,
      Access.key!(:objectives),
      @clock
    ]

    Instance.via_tuple(world_id, instance_id)
    |> GenServer.whereis()
    |> :sys.replace_state(fn state ->
      update_in(state, path, &%{&1 | activated_at: &1.activated_at - 240_000})
    end)
  end

  test "the four minutes run out: the plushies go on to forty, and a Basement alone pays nothing (a run pays by its medal at the finish)" do
    zone = zone()
    id = 976_900_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])

    start(zone, player)

    spots = places(zone)
    assert length(spots) == 40
    {first, rest} = Enum.split(spots, 10)
    collect(zone, player, first)

    run_out_the_clock(zone)
    await_status(zone, @clock, :failed, 3_000)

    # The clock ends nothing, and a group that stands still is given nothing: the store's count stands
    # where it was, no station is won, and the next step stays closed.
    refute eventually(fn -> status(zone, @plushies) != :active end, 2_500),
           "the four minutes closed the store: #{inspect(objective(zone, @plushies))}"

    assert objective(zone, @plushies).count == 10
    assert status(zone, @showroom_gather) == :inactive
    assert wins(zone) == MapSet.new(), "a store nobody emptied is done: #{inspect(wins(zone))}"

    collect(zone, player, rest)
    await_status(zone, @plushies, :succeeded)
    assert objective(zone, @plushies).count == 40
    assert status(zone, @clock) == :failed, "the missed time limit was made good"
    assert wins(zone) == MapSet.new([@plushies])

    succeed(zone, @showroom_gather)
    succeed(zone, @main)
    assert eventually(fn -> running(zone) == nil end, 5_000) || flunk("the run did not end")

    # Told at the recorded moments, and the end line for a clock that was missed.
    told = for {line, speaker} <- lines(collect_packets(300)), do: {line, speaker}
    # (the mall's own end line, 638728, follows)
    assert told -- [{638_728, @announcer}] ==
             for(line <- [638_724, 638_753, 638_751], do: {line, @announcer})

    # A station won alone pays nothing: the run pays its medal once, at the finish.
    assert Stations.pay(Stations.definition(), :bronze) == 10
    assert cold_cash(id) == 0, "a Basement alone paid #{cold_cash(id)}"

    assert script_errors(zone) == []
  end

  # -- the refill after the four minutes ----------------------------------------------------------

  # What a player's jump alone reaches (2.5 m) and the touch sphere (2.0 m), over the store's floor.
  @floor -907.3
  @without_device 4.5

  # The plushies that stand where a shopper reaches them without the gravity device, and the others.
  defp by_reach(zone) do
    Enum.split_with(places(zone), fn {_guid, {_x, y, _z}} -> y - @floor <= @without_device end)
  end

  # The names of the timers the Basement's script has running.
  defp timers({world_id, instance_id}) do
    state = Instance.via_tuple(world_id, instance_id) |> GenServer.whereis() |> :sys.get_state()

    [script] =
      for {{:map, BezgelorWorld.Scripts.Winterfest.BargainBasement, _}, script} <-
            state.scripts.instances,
          do: script

    Map.keys(script.timers)
  end

  # The next refill: the store holds all forty again. Every 30 s, so one is due within that time.
  defp await_refill(zone) do
    assert eventually(fn -> length(plushies(zone)) == 40 end, 33_000),
           "no refill: #{length(plushies(zone))} of 40 plushies stand, " <>
             "#{inspect(objective(zone, @plushies))}, timers #{inspect(timers(zone))}"
  end

  defp late(zone) do
    run_out_the_clock(zone)
    await_status(zone, @clock, :failed, 3_000)
  end

  @tag timeout: 300_000
  test "twenty plushies out of reach, the four minutes over: the others come back until the count is forty, and the run pays once" do
    zone = zone()
    {id, player} = shopper(zone)
    start(zone, player)
    {low, high} = by_reach(zone)
    assert {length(low), length(high)} == {20, 20}

    # Five are taken when the four minutes run out: one refill gives these five, 25 in all.
    collect(zone, player, Enum.take(low, 5))
    late(zone)
    assert timers(zone) == [:refill]
    await_refill(zone)

    {low, _} = by_reach(zone)
    assert length(low) == 20
    collect(zone, player, low)
    assert objective(zone, @plushies).count == 25
    assert status(zone, @plushies) == :active

    await_refill(zone)

    # As they were placed: at their height, harmless, not to be pressed.
    assert standing_heights(zone) == placed_heights()

    for unit <- plushies(zone) do
      assert get_in(unit, [:spawn_def, :keep_height]) == true
      assert Map.get(unit, :script_flags, %{})[:untargetable] == true
      assert Map.get(unit, :auto_attack) == false
    end

    {low, _} = by_reach(zone)
    collect(zone, player, Enum.take(low, 15))
    await_status(zone, @plushies, :succeeded)
    assert objective(zone, @plushies).count == 40
    assert status(zone, @clock) == :failed, "the missed time limit was made good"
    assert timers(zone) == [], "the refill goes on after the count is done"

    # Nobody touched the twenty out of reach.
    standing = MapSet.new(places(zone))
    assert Enum.all?(high, &MapSet.member?(standing, &1))

    # With the bobbleheads a late Basement and the Main Event are a bronze run: paid once.
    succeed(zone, @bobbleheads)
    finish_run(zone)
    assert %{tier: 1} = Stations.run_medal(zone)
    bronze = Stations.pay(Stations.definition(), :bronze)
    assert eventually(fn -> cold_cash(id) == bronze end, 3_000), "paid #{cold_cash(id)}"
    refute eventually(fn -> cold_cash(id) != bronze end, 2_000), "paid again: #{cold_cash(id)}"
    assert script_errors(zone) == []
  end

  test "one plushie nobody can reach: 39 are gathered, the four minutes pass, and one that came back is the fortieth" do
    zone = zone()
    {_id, player} = shopper(zone)
    start(zone, player)
    {_low, [{unreachable, _} | _]} = by_reach(zone)

    collect(zone, player, Enum.reject(places(zone), fn {guid, _} -> guid == unreachable end))
    assert objective(zone, @plushies).count == 39
    late(zone)
    assert [{^unreachable, _}] = places(zone)

    await_refill(zone)
    {[back | _], _} = by_reach(zone)
    collect(zone, player, [back])
    await_status(zone, @plushies, :succeeded)
    assert objective(zone, @plushies).count == 40
    assert List.keymember?(places(zone), unreachable, 0)
    assert timers(zone) == []
    assert script_errors(zone) == []
  end

  test "within the four minutes nothing comes back" do
    zone = zone()
    {_id, player} = shopper(zone)
    start(zone, player)
    collect(zone, player, Enum.take(places(zone), 5))
    assert length(plushies(zone)) == 35
    assert timers(zone) == []

    # Longer than the refill's 30 s.
    refute eventually(fn -> length(plushies(zone)) != 35 end, 33_000),
           "#{length(plushies(zone))} plushies stand within the four minutes, not 35"

    assert status(zone, @clock) == :active
    assert objective(zone, @plushies).count == 5
    assert script_errors(zone) == []
  end

  test "the last shopper leaves a late store: the refill ends with the run, and the next run starts with forty and its own four minutes" do
    zone = zone()
    {id, player} = shopper(zone)
    start(zone, player)
    collect(zone, player, Enum.take(places(zone), 3))
    late(zone)
    assert timers(zone) == [:refill]

    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
    assert eventually(fn -> running(zone) == nil end, 3_000), "the run goes on with nobody in it"
    assert timers(zone) == [], "the refill outlived the run"

    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])
    start(zone, player)
    assert eventually(fn -> standing_heights(zone) == placed_heights() end, 3_000)
    assert length(plushies(zone)) == 40
    assert objective(zone, @plushies).count == 0
    assert status(zone, @clock) == :active
    assert timers(zone) == []

    # The first run's refill, had it stayed, would be due within 30 s.
    collect(zone, player, Enum.take(places(zone), 2))
    refute eventually(fn -> length(plushies(zone)) != 38 end, 31_000), "an old refill came"
    assert script_errors(zone) == []
  end

  test "a shopper who loses the connection in a late store has not left: the refill waits with the run" do
    zone = zone()
    {id, player} = shopper(zone)
    start(zone, player)
    collect(zone, player, Enum.take(places(zone), 3))
    late(zone)

    assert {:ok, _} = Instance.leave(zone, player)
    _ = Instance.info(zone)
    assert running(zone) != nil
    assert timers(zone) == [:refill]

    enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])
    await_refill(zone)
    assert objective(zone, @plushies).count == 3
    assert timers(zone) == [:refill]
    assert script_errors(zone) == []
  end

  defp shopper(zone) do
    id = 976_900_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {id, enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])}
  end

  defp standing_heights(zone) do
    for(unit <- plushies(zone), do: elem(unit.entity.position, 1))
    |> Enum.sort()
  end

  defp placed_heights do
    for(
      s <- Instances.spawns(Instances.for_world(@mall), :normal),
      s.creature_id == @plushie,
      do: s.position
    )
    |> Enum.map(&elem(&1, 1))
    |> Enum.sort()
  end

  test "in time, twice in one instance: each run pays its bronze medal (10) at its finish, not per station, and the second run finds all forty at their height" do
    zone = zone()
    {id, player} = shopper(zone)

    for run <- 1..2 do
      start(zone, player)

      assert eventually(fn -> standing_heights(zone) == placed_heights() end, 3_000) ||
               flunk("run #{run}: the plushies do not stand at their placed heights")

      assert length(standing_heights(zone)) == 40

      # Each is sent at its own height: the client does not set a restocked one down on the floor.
      for unit <- plushies(zone) do
        assert get_in(unit, [:spawn_def, :keep_height]) == true,
               "run #{run}: a plushie at #{inspect(unit.entity.position)} has no keep_height"
      end

      collect(zone, player, places(zone))
      await_status(zone, @plushies, :succeeded)
      assert status(zone, @clock) == :succeeded
      assert eventually(fn -> standing_heights(zone) == [] end, 2_000), "a taken plushie stands"
      finish_run(zone)

      told = lines(collect_packets(300))

      assert told -- [{638_728, @announcer}] ==
               for(line <- [638_724, 638_753, 638_755], do: {line, @announcer})

      # The run finished with success (finish_run) and so with a medal: bronze, 10 ColdCash, paid once at its
      # finish, on top of the earlier runs. The Basement pays nothing of its own (the run's pay is the medal's).
      bronze = Stations.pay(Stations.definition(), :bronze)

      assert eventually(fn -> cold_cash(id) == run * bronze end, 3_000) ||
               flunk(
                 "run #{run} paid #{cold_cash(id)}, not #{run * bronze} (bronze per finished run)"
               )

      if run == 1 do
        assert {:ok, _} = Instance.leave(zone, player)
        _ = Instance.info(zone)
        enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])
      end
    end

    assert script_errors(zone) == []
  end

  test "the plushies do not flee and do nothing to a shopper standing beside them" do
    zone = zone()
    {_id, player} = shopper(zone)
    start(zone, player)

    before = places(zone)
    {_guid, {x, y, z}} = hd(before)
    move(zone, player, {x + 2.5, y, z})
    Process.sleep(2_500)
    assert places(zone) |> Enum.sort() == Enum.sort(before), "a plushie moved"
    assert objective(zone, @plushies).count == 0, "standing beside a plushie took it"

    # Harmless and unbreakable: the script's flags and no auto attack are set on every plushie.
    for unit <- plushies(zone) do
      assert unit.ai.state != :combat
      assert (unit.entity.health || 1) > 0

      for flag <- [:invulnerable, :untargetable, :passive, :stationary, :no_loot] do
        assert Map.get(unit, :script_flags, %{})[flag] == true, "a plushie has no #{flag} flag"
      end

      assert Map.get(unit, :auto_attack) == false, "a plushie can attack"
    end
  end

  test "a shopper leaves, one arrives late and dies on the way: the station goes on and the forty are gathered" do
    zone = zone()
    {_id, first} = shopper(zone)
    start(zone, first)
    {taken, rest} = Enum.split(places(zone), 15)
    collect(zone, first, taken)

    {_id, late} = shopper(zone)
    assert {:ok, _} = Instance.leave(zone, first)
    _ = Instance.info(zone)
    assert status(zone, @plushies) == :active
    assert objective(zone, @plushies).count == 15

    assert {:ok, :killed} = Instance.death_admin(zone, late, :kill)
    Instance.death_admin(zone, late, :revive)
    assert objective(zone, @plushies).count == 15

    collect(zone, late, rest)
    await_status(zone, @plushies, :succeeded)
    assert objective(zone, @plushies).count == 40
    assert script_errors(zone) == []
  end

  defp aura(zone, player, spell),
    do: Enum.find(Instance.spell_state(zone, player)[:auras] || [], &(&1.spell4_id == spell))

  defp use_device(zone, player) do
    [device | _] = creatures_of(zone, @device, {0.0, 0.0, 0.0}, 100_000.0)
    {x, y, z} = device.entity.position
    move(zone, player, {x + 1.0, y, z})
    Instance.activate_unit(zone, player, device.entity.guid)

    assert eventually(fn -> aura(zone, player, @device_spell) end, 4_000) ||
             flunk("no anti-gravity aura: #{inspect(auras(zone, player))}")

    device
  end

  defp take(zone, player, {_guid, spot}) do
    taken = objective(zone, @plushies).count
    move(zone, player, @far)
    move(zone, player, spot)
    assert eventually(fn -> objective(zone, @plushies).count == taken + 1 end, 3_000)
  end

  test "the gravity device lifts the shopper for seven seconds, stays where it stands and can be used again" do
    zone = zone()
    {_id, player} = shopper(zone)
    start(zone, player)
    _ = collect_packets(200)

    for use <- 1..2 do
      use_device(zone, player)

      assert Enum.any?(
               properties(collect_packets(300)),
               &match?({129, base, v} when abs(v / base - 2.15) < 0.01, &1)
             ),
             "use #{use}: the client was not told the JumpHeight"

      assert length(creatures_of(zone, @device, {0.0, 0.0, 0.0}, 100_000.0)) == 6
      assert eventually(fn -> @device_spell not in auras(zone, player) end, 9_000)
    end

    assert script_errors(zone) == []
  end

  test "taking a plushie under the gravity effect renews it to seven seconds, once, with no stacking" do
    zone = zone()
    {_id, player} = shopper(zone)
    start(zone, player)
    use_device(zone, player)
    [first, second | _] = places(zone)
    _ = collect_packets(300)

    # The effect ticks down, then a plushie is taken: its countdown starts again.
    Process.sleep(3_000)
    before = aura(zone, player, @device_spell)
    assert before.remaining_ms < 5_000, "the effect did not run down: #{before.remaining_ms} ms"
    take(zone, player, first)

    assert eventually(fn -> aura(zone, player, @renewal_spell) end, 3_000) ||
             flunk("no renewal: #{inspect(auras(zone, player))}")

    assert aura(zone, player, @device_spell) == nil, "the device's aura stands beside its twin"
    # (one aura for each of the spell's two modifiers)
    held = Enum.count(auras(zone, player), &(&1 == @renewal_spell))
    assert held == 2
    assert_in_delta aura(zone, player, @renewal_spell).remaining_ms, 7_000, 1_000

    # The factor is the device's, applied once, whatever the number of renewals.
    Process.sleep(2_000)
    take(zone, player, second)
    Process.sleep(300)

    assert Enum.count(auras(zone, player), &(&1 == @renewal_spell)) == held,
           "the twin stands twice"

    assert_in_delta aura(zone, player, @renewal_spell).remaining_ms, 7_000, 1_000

    # The aura it replaces goes first (the factor is 1.0 for an instant) and the twin brings 2.15 again:
    # never 2.15 twice (4.6), and the last word is 2.15.
    jumps = for {129, base, v} <- properties(collect_packets(300)), do: v / base

    assert jumps != [] and Enum.all?(jumps, &(abs(&1 - 1.0) < 0.01 or abs(&1 - 2.15) < 0.01)),
           "the JumpHeight was told #{inspect(jumps)} times its base"

    assert abs(List.last(jumps) - 2.15) < 0.01,
           "the last JumpHeight told is #{List.last(jumps)} times the base"

    assert script_errors(zone) == []
  end

  test "taking a plushie without the gravity effect gives none" do
    zone = zone()
    {_id, player} = shopper(zone)
    start(zone, player)
    take(zone, player, hd(places(zone)))
    Process.sleep(300)
    assert Enum.filter(auras(zone, player), &(&1 in [@device_spell, @renewal_spell])) == []
  end

  test "leaving the mall under the gravity effect leaves it behind, and its end in mid-air costs no health" do
    zone = zone()
    {id, player} = shopper(zone)
    start(zone, player)
    use_device(zone, player)
    {:ok, %{health: health}} = Instance.get_entity(zone, player)

    # Up with the jump, then the effect ends high above the floor and the shopper comes down.
    {x, y, z} = wl(@gather_marker)
    move(zone, player, {x, y + 5.0, z})
    assert eventually(fn -> aura(zone, player, @device_spell) == nil end, 10_000)
    move(zone, player, {x, y, z})
    _ = Instance.info(zone)
    assert {:ok, %{health: ^health}} = Instance.get_entity(zone, player)

    use_device(zone, player)
    assert {:ok, _} = Instance.leave(zone, player)
    _ = Instance.info(zone)
    enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])

    assert Enum.filter(auras(zone, player), &(&1 in [@device_spell, @renewal_spell])) == [],
           "the effect came back with the shopper"
  end

  # A cast a client makes of a unit (ClientActivateUnitCast, a real cast id): the ServerSpellConfirmCast that
  # answers it, the ServerSpellGo that ends it, and the milliseconds from the press to each.
  defp press_cast(zone, player, unit_guid, cast_id) do
    _ = collect_packets(100)
    pressed = System.monotonic_time(:millisecond)
    Instance.activate_unit(zone, player, unit_guid, :cast, cast_id)

    assert_receive {:sent, :server_spell_confirm_cast, confirm, _}, 3_000
    confirmed_ms = System.monotonic_time(:millisecond) - pressed
    assert_receive {:sent, :server_spell_go, go, _}, 4_000
    went_ms = System.monotonic_time(:millisecond) - pressed
    {SpellPacketDecode.confirm(confirm), SpellPacketDecode.go(go), confirmed_ms, went_ms}
  end

  test "a bobblehead is collected with the client's own 2 s cast, and counts for 4572 and not for 4485" do
    zone = zone()
    {_id, player} = shopper(zone)
    start(zone, player)
    [bobblehead | _] = creatures_of(zone, @bobblehead, {0.0, 0.0, 0.0}, 100_000.0)
    {x, y, z} = bobblehead.entity.position
    move(zone, player, {x + 0.5, y, z})

    {confirmed, _go, _confirmed_ms, went_ms} =
      press_cast(zone, player, bobblehead.entity.guid, 41)

    assert confirmed.client_cast_id == 41
    assert confirmed.primary_target_id == bobblehead.entity.guid

    # The cast bar runs 2 s (Creature2 68415 activateSpellCastTime 2000): the cast ends no sooner.
    assert went_ms >= 1_800, "the cast ended after #{went_ms} ms"

    assert eventually(fn -> objective(zone, @bobbleheads).count == 1 end, 3_000),
           "the bobblehead was not counted: #{inspect(objective(zone, @bobbleheads))}"

    assert objective(zone, @plushies).count == 0, "a bobblehead counted as a plushie"
    assert script_errors(zone) == []
  end

  test "the gravity device is a cast of 1.5 s: the effect starts when the cast ends" do
    zone = zone()
    {_id, player} = shopper(zone)
    start(zone, player)
    [device | _] = creatures_of(zone, @device, {0.0, 0.0, 0.0}, 100_000.0)
    {x, y, z} = device.entity.position
    move(zone, player, {x + 1.0, y, z})

    {confirmed, _go, _confirmed_ms, went_ms} = press_cast(zone, player, device.entity.guid, 42)
    assert confirmed.client_cast_id == 42
    assert confirmed.primary_target_id == device.entity.guid
    assert went_ms >= 1_300, "the cast ended after #{went_ms} ms"

    assert eventually(fn -> aura(zone, player, @device_spell) end, 3_000) ||
             flunk("no effect after the cast: #{inspect(auras(zone, player))}")
  end

  defp auras(zone, player),
    do: for(a <- Instance.spell_state(zone, player)[:auras] || [], do: a.spell4_id)

  # {property, base, value} of each ServerEntityPropertiesUpdate row.
  defp properties(packets) do
    for {:server_entity_properties_update,
         <<_unit::little-32, 1, prop, base::little-float-32, value::little-float-32, _::binary>>} <-
          packets,
        do: {prop, base, value}
  end
end
