defmodule BezgelorWorld.Quest.RoadKillTest do
  @moduledoc """
  "Road Kill" (Quest2 5535 Exile, Genesis Installation; 5722 Dominion, Inception's Hold; Whitevale) and the challenge Road
  Rage (263): GitHub #3729, #1184, #2084 and #3263. The player rode the parked hoverbike, which never moved on the server
  and set them down after 5 s, had no bar and no exit, and running over a Squirg Zombie counted for nothing.

  Recordings of the retail quest (docs/design/designed-values.md, "Road Kill (5535, 5722) and Road Rage (263)") show a bike
  of the player's own with a bar and a health of its own; each zombie it touches dies, counts and costs it a tenth.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts
  alias BezgelorWorld.Spell.DamageCalculator
  alias BezgelorWorld.Zone.{Creatures, Mounts, PlayerResources, RunOver, VehicleSeats}

  @moduletag timeout: 300_000

  @bike_health 5_037
  @heart 46_219
  @zombies [24_039, 24_040, 24_041, 24_042, 54_033]
  @road_rage 263
  @turbocharge 30_761
  @warning 520_036

  @sides %{
    5535 => %{
      bike: 24_340,
      faction: 167,
      marker: {4226.262, -943.064, 330.166},
      facing: {-0.156, 0.0, 0.0},
      area: 1252,
      outside: 1965
    },
    5722 => %{
      bike: 46_129,
      faction: 166,
      marker: {3400.636, -962.592, 363.644},
      facing: {-0.335, 0.0, 0.0},
      area: 1250,
      outside: 1248
    }
  }

  setup_all do
    BezgelorWorld.Quest.Relations.warm()
    BezgelorWorld.Challenge.warm()
    :ok
  end

  # The script as the registry binds it.
  defp zone do
    scripts =
      for {Scripts.RoadKill, args} <- Registry.lookup(:map, 51),
          do: {:map, [51], Scripts.RoadKill, args}

    assert [_] = scripts

    charge =
      for {Scripts.RoadKill.Turbocharge, args} <- Registry.lookup(:spell, @turbocharge),
          do: {:spell, [@turbocharge], Scripts.RoadKill.Turbocharge, args}

    assert [_] = charge

    start_zone(
      world_id: 51,
      instance_id: 860_000 + System.unique_integer([:positive]),
      scripts: scripts ++ charge,
      load_timeout: 240_000
    )
  end

  defp player(zone, quest, objectives, position \\ nil, conn \\ nil) do
    side = @sides[quest]
    id = 77_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    if objectives,
      do:
        MemoryStore.save_quest(id, %{
          id: quest,
          state: 1,
          flags: 2,
          objectives: objectives,
          reset: nil
        })

    {x, y, z} = side.marker

    guid =
      enter(zone, conn || connection(),
        id: id,
        position: position || {x + 2.0, y, z},
        health: 9_000,
        character: [level: 26, class: 1, faction_id: side.faction, world_zone_id: side.area]
      )

    Instance.zone_entered(zone, guid, side.area)
    _ = Instance.info(zone)
    {id, guid}
  end

  defp state(zone),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))

  defp riding(zone, guid), do: get_in(state(zone).player_info, [guid, :mount])
  defp entity(zone, guid), do: state(zone).entities[guid]

  defp auras(zone, guid),
    do: for({_, a} <- state(zone).player_info[guid][:auras] || %{}, do: a.spell4_id)

  defp steps(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])

  defp parked(zone, quest) do
    zone
    |> creatures_of(@sides[quest].bike, @sides[quest].marker, 3.0)
    |> Enum.reject(&(Map.get(&1, :despawned, false) or BezgelorCore.AI.dead?(&1.ai)))
  end

  defp board(zone, guid, quest) do
    assert [%{entity: %{guid: unit}}] = parked(zone, quest)
    Instance.board_vehicle(zone, guid, unit, 3, 0)
    assert eventually(fn -> riding(zone, guid) != nil end, 3_000)
    unit
  end

  defp walk(zone, guid, to) do
    Instance.player_moved(zone, guid, to, {0.0, 0.0, 0.0})
    assert eventually(fn -> entity(zone, guid).position == to end, 2_000)
  end

  # The living zombies within 120 m of the marker, by creature id in the order of @zombies.
  defp zombies(zone, quest) do
    for id <- @zombies,
        c <- creatures_of(zone, id, @sides[quest].marker, 120.0),
        not BezgelorCore.AI.dead?(c.ai),
        do: c.entity
  end

  # Rides over `zombie`: a step from 3.8 m before it to 3.8 m behind it, neither end in reach.
  defp run_over(zone, guid, zombie) do
    {x, y, z} = entity_now(zone, zombie).position
    walk(zone, guid, {x - 3.8, y, z})
    walk(zone, guid, {x + 3.8, y, z})
  end

  # The same from beyond the 12 m at which a zombie notices the rider, so that it does not strike first.
  defp charge(zone, guid, zombie) do
    {x, y, z} = entity_now(zone, zombie).position
    walk(zone, guid, {x - 14.0, y, z})
    walk(zone, guid, {x + 4.0, y, z})
  end

  # Where it is now: the zone stores where a walk ends, and a zombie that walks is on its way there.
  defp entity_now(zone, %{guid: unit}) do
    now = System.monotonic_time(:millisecond)
    Creatures.get(state(zone).zone_creatures, unit, now).entity
  end

  defp dead?(zone, %{guid: unit}),
    do: BezgelorCore.AI.dead?(state(zone).zone_creatures.creatures[unit].ai)

  defp panels do
    for {:server_story_panel_custom_show, data} <- collect_packets(50), do: panel_text(data)
  end

  defp panel_text(<<text::little-32, _::binary>>), do: text

  test "the client's bar of the bike: Turbocharge, and the exit" do
    for %{bike: bike} <- Map.values(@sides) do
      assert Mounts.vehicle_bar(%{creature_id: bike}) == 217
      assert Mounts.fights?(%{creature_id: bike})
      assert Mounts.can_disembark?(%{creature_id: bike})
      refute Mounts.wreck?(%{creature_id: bike})
    end

    assert BezgelorData.Store.action_bar_shortcut(217, 0) == {7, @turbocharge}
    assert BezgelorData.Store.action_bar_shortcut(217, 1) == {3, 8}
    # (a Flank Tank still keeps its pilot and leaves a wreck)
    refute Mounts.can_disembark?(%{creature_id: 38_378})
    assert Mounts.wreck?(%{creature_id: 38_378})
  end

  for {name, quest} <- [{"Exile", 5535}, {"Dominion", 5722}] do
    test "#{name}: boarding gives the player a bike of their own, and the parked one comes back" do
      quest = unquote(quest)
      zone = zone()
      pid = GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
      {id, guid} = player(zone, quest, [0, 0])
      [%{entity: %{guid: stood}}] = parked(zone, quest)
      board(zone, guid, quest)

      assert %{creature_id: bike, health: @bike_health, max_health: @bike_health} =
               riding(zone, guid)

      assert bike == @sides[quest].bike
      assert steps(id, quest) == [1, 0]
      # (as the parked one stood, whichever way the player looked)
      assert entity(zone, guid).position == @sides[quest].marker
      assert riding(zone, guid).rotation == @sides[quest].facing
      # (the parked one itself: a new unit would fade in)
      assert riding(zone, guid).guid == stood
      assert eventually(fn -> parked(zone, quest) == [] end, 2_000)

      # The circle under the bike is this aura's telegraph.
      assert eventually(fn -> 30_831 in auras(zone, guid) end, 2_000)

      # No ride time: the rider was set down after 5 s before.
      Process.sleep(VehicleSeats.ride_ms() + 500)
      assert riding(zone, guid) != nil

      # Another player finds one again, and both ride.
      assert eventually(fn -> parked(zone, quest) != [] end, 12_000)
      assert [%{entity: %{guid: next}}] = parked(zone, quest)
      assert next != stood
      {other_id, other} = player(zone, quest, [0, 0])
      board(zone, other, quest)
      assert steps(other_id, quest) == [1, 0]
      assert riding(zone, guid) != nil
      assert script_errors(zone) == []
      assert GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))) == pid
    end

    test "#{name}: a zombie run over dies, counts one, and costs the bike a tenth" do
      quest = unquote(quest)
      zone = zone()
      {id, guid} = player(zone, quest, [1, 0])
      board(zone, guid, quest)
      own = entity(zone, guid).health
      zombie = hd(zombies(zone, quest))

      run_over(zone, guid, zombie)
      assert eventually(fn -> dead?(zone, zombie) end, 2_000)
      [1, count] = steps(id, quest)
      killed = killed(zone, quest)
      assert count == killed

      # (other zombies may strike the bike too; the exact cost: "each zombie costs the bike the same")
      assert eventually(fn -> riding(zone, guid).health <= @bike_health - 503 * killed end, 2_000)
      assert entity(zone, guid).health == own
      assert script_errors(zone) == []
    end
  end

  # The dead zombies within 200 m of the marker, as the zone answers for them. Asked for the whole zone (`dead?/2`), once for
  # each of the sixty, it took 10 to 16 s, and the rider stood among the living ones all the while.
  defp killed(zone, quest) do
    @zombies
    |> Enum.flat_map(&creatures_of(zone, &1, @sides[quest].marker, 200.0))
    |> Enum.count(&BezgelorCore.AI.dead?(&1.ai))
  end

  test "each zombie costs the bike the same: a tenth of its health, rounded down" do
    alias BezgelorWorld.Spell.DamageCalculator
    [row] = BezgelorData.Store.get_spell4_effects(45_009)

    unit = %{
      level: 29,
      health: 3_000,
      max_health: @bike_health,
      shield: 0,
      max_shield: 0,
      properties: %{}
    }

    assert {:hit, %{adjusted_damage: 503, shield_absorb_amount: 0}} =
             DamageCalculator.calculate(unit, unit, row, exact: true, down: true)

    assert {:hit, %{adjusted_damage: 504}} =
             DamageCalculator.calculate(unit, unit, row, exact: true)
  end

  test "the bike stands where the parked one stood from the first frame, as in the recordings; a mount of the player's own drops in" do
    rider = %{guid: 1, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, faction: 167}

    birth = fn creature ->
      {_mount, [{:all, create} | _]} = Mounts.summon(rider, %{spell4_id: 0, creature_id: creature, vehicle_id: 0, item_display_id: 0}, 2)
      Bitwise.band(create.create_flags, 0x01)
    end

    assert birth.(24_340) == 0 and birth.(46_129) == 0
    # (Runt, and a hoverboard)
    assert birth.(33_486) == 1
  end

  # A player whose packets come as `{name, message}`.
  defp named(zone, quest, name, position \\ nil) do
    test = self()
    relay = spawn_link(fn -> Stream.repeatedly(fn -> receive(do: (message -> send(test, {name, message}))) end) |> Stream.run() end)
    conn = connection(relay)
    {_id, guid} = player(zone, quest, [0, 0], position, conn)
    {guid, conn}
  end

  # The opcodes `name` is sent whose packet begins with the id `unit`, up to `last`. (Each packet goes through the client's
  # parser first when there is one, so they come late.)
  defp sent_of(name, unit, last) do
    receive do
      {^name, {:sent, ^last, <<^unit::little-32, _::bitstring>>, _}} -> [last]
      {^name, {:sent, opcode, <<^unit::little-32, _::bitstring>>, _}} -> [opcode | sent_of(name, unit, last)]
      {^name, _} -> sent_of(name, unit, last)
    after
      20_000 -> flunk("#{name} was sent no #{last}")
    end
  end

  test "who has the parked bike keeps it as the rider's, who has it not is sent it, and who sees no rider loses it" do
    zone = zone()
    {rider, has} = named(zone, 5535, :rider)
    {watcher, _has_not} = named(zone, 5535, :watcher)
    {x, y, z} = @sides[5535].marker
    {far, far_has} = named(zone, 5535, :far, {x, y, z + 400.0})
    :ok = Instance.sync_player_views(zone)
    [%{entity: %{guid: unit}}] = parked(zone, 5535)
    for conn <- [has, far_has], do: CreatureViewers.add(unit, conn)

    board(zone, rider, 5535)
    [rider_sent, watcher_sent] = for name <- [:rider, :watcher], do: sent_of(name, unit, :server_unit_in_use)

    refute :server_entity_create in rider_sent
    refute :server_entity_destroy in rider_sent
    assert Enum.count(watcher_sent, &(&1 == :server_entity_create)) == 1
    refute :server_entity_destroy in watcher_sent
    assert sent_of(:far, unit, :server_entity_destroy) == [:server_entity_destroy]
    assert CreatureViewers.viewers(unit) == []

    # A view sync that was under way at the boarding has the unit among its creatures still.
    CreatureViewers.add(unit, has)
    leaving = fn viewer -> zone |> Instance.view_diff({x, y, z}, 200.0, 220.0, MapSet.new([unit]), MapSet.new(), viewer) |> elem(1) end
    assert leaving.(rider) == []
    assert leaving.(watcher) == []
    assert leaving.(far) == [unit]
    assert CreatureViewers.viewers(unit) == []

    Instance.dismount(zone, rider)
    for name <- [:rider, :watcher], do: sent_of(name, unit, :server_entity_destroy)
  end

  test "Turbocharge's shell is sized by the pilot; the circle and the wear are the bike's" do
    shown = Mounts.shown_spells(%{creature_id: 24_340})
    refute @turbocharge in shown
    assert 30_831 in shown and 45_009 in shown
  end

  test "in the zone too: 503 of 5037, with nothing else there to strike the bike" do
    zone = zone()
    {_id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    zombie = alone(zone, 1) |> hd()
    charge(zone, guid, zombie)
    assert eventually(fn -> dead?(zone, zombie) end, 2_000)
    assert eventually(fn -> riding(zone, guid).health == @bike_health - 503 end, 2_000)
  end

  test "one that is run over gives no experience and no loot, unless another player hit it first" do
    zone = zone()
    {id, rider} = player(zone, 5535, [1, 0])
    {_id, walker} = player(zone, 5535, [1, 0])
    board(zone, rider, 5535)
    [first, second, third] = alone(zone, 3)
    # (apart from each other: one step touches one of them)
    edit(zone, fn state ->
      {x, y, z} = first.position

      for {zombie, dx} <- [{first, 0.0}, {second, 40.0}, {third, 80.0}], reduce: state do
        state -> stand(state, zombie, {x + dx, y, z})
      end
    end)

    collect_packets(200)
    charge(zone, rider, first)
    assert eventually(fn -> dead?(zone, first) end, 2_000)
    assert steps(id, 5535) == [1, 1]
    assert rewards(zone, first) == {0, false}

    # Hit by the other player before, it pays; so does one killed on foot.
    Instance.damage_creature(zone, second.guid, walker, 10)
    charge(zone, rider, second)
    assert eventually(fn -> dead?(zone, second) end, 2_000)
    assert {n, _} = rewards(zone, second)
    assert n > 0

    Instance.damage_creature(zone, third.guid, walker, 1_000_000)
    assert eventually(fn -> dead?(zone, third) end, 2_000)
    assert {n, _} = rewards(zone, third)
    assert n > 0
  end

  # What came after a kill: the experience packets, and whether `zombie` dropped something.
  defp rewards(zone, zombie) do
    gained = Enum.count(collect_packets(600), &(elem(&1, 0) == :server_experience_gained))
    drops = Map.get(state(zone), :loot, %{}) |> Map.get(:drops, %{}) |> Map.values()
    {gained, Enum.any?(drops, &(inspect(&1, limit: :infinity) =~ Integer.to_string(zombie.guid)))}
  end

  test "two zombies in one step with a bike on its last health: the first ends the ride, the rider pays nothing" do
    zone = zone()
    {_id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    [first, second] = alone(zone, 2)
    {x, y, z} = first.position

    edit(zone, fn state ->
      state = put_in(state.player_info[guid].mount.health, 7)
      state |> stand(first, {x, y, z}) |> stand(second, {x + 1.0, y, z})
    end)

    own = entity(zone, guid).health
    charge(zone, guid, first)
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
    Process.sleep(500)
    assert entity(zone, guid).health == own
    assert dead?(zone, first)
    refute dead?(zone, second)
  end

  test "a zombie running home is left alone, and nothing is charged for it" do
    zone = zone()
    {_id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    [zombie] = alone(zone, 1)
    state = put_in(state(zone).zone_creatures.creatures[zombie.guid].ai.state, :evade)
    {x, y, z} = zombie.position
    none = fn _state, action -> flunk("touched: #{inspect(action)}") end
    now = System.monotonic_time(:millisecond)
    assert RunOver.moved(state, guid, {x - 3.8, y, z}, {x + 3.8, y, z}, now, none) == state
  end

  test "Turbocharge: the zone leaves the rider where the client says the bike is" do
    zone = zone()
    {_id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    [zombie] = alone(zone, 1)
    {x, y, z} = at = entity(zone, guid).position
    edit(zone, &stand(&1, zombie, {x + 4.0, y, z}))
    collect_packets(300)

    Instance.cast_spell(zone, guid, %{
      spell4_id: @turbocharge,
      target_id: guid,
      client_cast_id: 77,
      user_initiated: true
    })

    sent = collect_packets(1_500)
    assert Enum.any?(sent, &(elem(&1, 0) == :server_spell_go))
    refute Enum.any?(sent, &match?({:server_entity_command, <<^guid::little-32, _::binary>>}, &1))
    assert entity(zone, guid).position == at
    # (4 m ahead is out of reach of both ends of the first step that the client reports)
    refute dead?(zone, zombie)
    walk(zone, guid, {x + 8.0, y, z})
    assert eventually(fn -> dead?(zone, zombie) end, 2_000)
  end

  # The press on Turbocharge, with the bike turned toward `to` just before.
  defp press(zone, guid, to) do
    at = entity(zone, guid).position
    Instance.player_moved(zone, guid, at, {toward(at, to), 0.0, 0.0})
    Instance.cast_spell(zone, guid, %{spell4_id: @turbocharge, target_id: guid, client_cast_id: 77, user_initiated: true})
  end

  defp toward({x, _, z}, {tx, _, tz}), do: :math.atan2(-(tx - x), -(tz - z))

  # `zombies` put at `{ahead, aside}` m from the rider, along x and z; the rider's place.
  defp stand_at(zone, guid, zombies, places) do
    {x, y, z} = entity(zone, guid).position

    edit(zone, fn state ->
      zombies |> Enum.zip(places) |> Enum.reduce(state, fn {zombie, {ahead, aside}}, state -> stand(state, zombie, {x + ahead, y, z + aside}) end)
    end)

    {x, y, z}
  end

  test "Turbocharge runs over all in its cone at once, 0.3 s after the press, before the client says where it is (#4429)" do
    zone = zone()
    {id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    zombies = [near, middle, far, wide, behind, beyond] = alone(zone, 6)
    # (none within the 12 m in which it would notice the rider and strike first; 22 m ahead the cone is 5.9 m wide to each side: B 23:56.8 shows one die that is some 3.5 m off the middle)
    {x, y, z} = stand_at(zone, guid, zombies, [{13.0, 0.0}, {16.0, -1.0}, {22.0, 3.5}, {22.0, 8.0}, {-14.0, 0.0}, {33.0, 0.0}])
    pid = GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
    collect_packets(300)

    press(zone, guid, {x + 30.0, y, z})
    Process.sleep(150)
    before = state(zone).zone_creatures.creatures
    refute Enum.any?(zombies, &BezgelorCore.AI.dead?(before[&1.guid].ai))
    assert eventually(fn -> Enum.all?([near, middle, far], &dead?(zone, &1)) end, 1_000)
    refute Enum.any?([wide, behind, beyond], &dead?(zone, &1))
    assert entity(zone, guid).position == {x, y, z}
    assert steps(id, 5535) == [1, 3]
    # A tenth of the bike for each: three 503 in one frame in B.
    assert eventually(fn -> riding(zone, guid).health == @bike_health - 3 * 503 end, 1_000)
    assert %{count: 4} = challenge(zone, guid)

    assert script_errors(zone) == []
    assert GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))) == pid
  end

  test "the end of a dash comes as one step of 30 m: a heart on its line is taken, and a step farther than a dash takes none" do
    zone = zone()
    {_id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    [heart | _] = creatures_of(zone, @heart, @sides[5535].marker, 150.0)
    {x, y, z} = heart.entity.position
    edit(zone, &put_in(&1.player_info[guid].mount.health, 4_000))
    # (no zombie on the way: it would wear the bike)
    edit(zone, &%{&1 | zone_creatures: only(&1.zone_creatures, [heart.entity.guid])})

    walk(zone, guid, {x - 25.0, y, z})
    edit(zone, &put_in(&1.player_info[guid].mount.health, 4_000))
    walk(zone, guid, {x + 25.0, y, z})
    assert riding(zone, guid).health == 4_000
    walk(zone, guid, {x + 15.0, y, z})
    refute_received {:sent, :server_cinematic_visual_effect_add, _, _}
    walk(zone, guid, {x - 15.0, y, z})
    assert eventually(fn -> riding(zone, guid).health == @bike_health end, 1_000)
    # (the red heart that bursts over the bike)
    assert_receive {:sent, :server_cinematic_visual_effect_add, _, _}, 1_000
  end

  test "Turbocharge on the bike's last health: the first zombie ends the ride, the next one lives, the rider pays nothing" do
    zone = zone()
    {id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    [first, second] = zombies = alone(zone, 2)
    edit(zone, &put_in(&1.player_info[guid].mount.health, 7))
    {x, y, z} = stand_at(zone, guid, zombies, [{8.0, 0.0}, {15.0, 0.0}])
    own = entity(zone, guid).health

    press(zone, guid, {x + 30.0, y, z})
    assert eventually(fn -> dead?(zone, first) end, 600)
    # (the zone hears of the dash's end only now: the rider is set down there, not back at its start)
    assert riding(zone, guid) != nil
    Instance.player_moved(zone, guid, {x + 28.0, y, z}, {0.0, 0.0, 0.0})
    assert eventually(fn -> riding(zone, guid) == nil end, 1_000)
    assert {px, _, _} = entity(zone, guid).position
    assert_in_delta px, x + 28.0, 0.5
    Process.sleep(300)
    refute dead?(zone, second)
    assert steps(id, 5535) == [1, 1]
    assert entity(zone, guid).health == own
    assert script_errors(zone) == []
  end

  test "a bike healed before its last wear lands rides on, and runs over the next zombie" do
    zone = zone()
    {id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    [first, second] = zombies = alone(zone, 2)
    edit(zone, &put_in(&1.player_info[guid].mount.health, 7))
    {x, y, z} = stand_at(zone, guid, zombies, [{13.0, 0.0}, {40.0, 0.0}])

    press(zone, guid, {x + 30.0, y, z})
    assert eventually(fn -> dead?(zone, first) end, 600)
    edit(zone, &put_in(&1.player_info[guid].mount.health, 4_000))
    assert eventually(fn -> riding(zone, guid).health == 4_000 - 503 end, 1_500)

    charge(zone, guid, second)
    assert eventually(fn -> dead?(zone, second) end, 2_000)
    assert steps(id, 5535) == [1, 2]
  end

  # From here a rise of the ground hides what stands at the other place, 27 m off (the client's heightmap).
  @tag :terrain
  test "Turbocharge runs over a zombie behind a rise too, as the bike pays for it" do
    zone = zone()
    {id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    [zombie] = alone(zone, 1)
    from = {4213.0, -940.2, 281.8}
    to = {4189.1, -943.9, 295.2}
    walk(zone, guid, from)
    edit(zone, &stand(&1, zombie, to))
    refute BezgelorWorld.Sight.clear?(51, from, to)

    press(zone, guid, to)
    assert eventually(fn -> dead?(zone, zombie) end, 1_500)
    assert steps(id, 5535) == [1, 1]
  end

  for {name, leave} <- [{"gets off", :off}, {"dies", :dead}, {"leaves the zone", :gone}, {"is on another bike", :other}] do
    test "a rider who #{name} within the 0.3 s runs nothing over" do
      zone = zone()
      {id, guid} = player(zone, 5535, [1, 0])
      board(zone, guid, 5535)
      [zombie] = alone(zone, 1)
      {x, y, z} = stand_at(zone, guid, [zombie], [{10.0, 0.0}])
      pid = GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))

      press(zone, guid, {x + 30.0, y, z})
      _ = Instance.info(zone)
      # (the signal is on its way once the cast has executed)
      assert eventually(fn -> state(zone).player_info[guid].caster.pending == %{} end, 200)

      case unquote(leave) do
        :off -> Instance.dismount(zone, guid)
        :dead -> edit(zone, &put_in(&1.entities[guid].health, 0))
        :gone -> Instance.remove_entity(zone, guid)
        :other -> edit(zone, &update_in(&1.player_info[guid].mount.guid, fn ride -> ride + 1 end))
      end

      Process.sleep(700)
      refute dead?(zone, zombie)
      assert steps(id, 5535) == [1, 0]
      assert script_errors(zone) == []
      assert GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))) == pid
    end
  end

  test "a zombie's strike on the bike: the pilot's shield takes its share, as in two recordings" do
    bike = %{creature_id: 24_340, health: 5_037, max_health: 5_037, level: 29}
    pilot = %{shield: 900, max_shield: 1_000, absorb: 50, absorb_pools: [50], health: 9_000, properties: %{175 => 0.8125}}

    assert %{shield: 900, max_shield: 1_000, absorb: 0, health: 5_037, properties: %{175 => 0.8125}} = Mounts.as_fighter(pilot, bike)
    # (57 beside 244)
    hit = %{adjusted_damage: 301, shield_absorb_amount: 0}
    assert %{adjusted_damage: 57, shield_absorb_amount: 244} = DamageCalculator.apply_shield(Mounts.as_fighter(pilot, bike), hit)
    # A Flank Tank has no part in it.
    assert %{shield: 0, max_shield: 0} = Mounts.as_fighter(pilot, %{bike | creature_id: 38_378})
  end

  test "in the zone: a zombie's strike goes to the pilot's shield and the bike, the bike's wear to the bike alone" do
    zone = zone()
    {_id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    [zombie, striker] = alone(zone, 2)
    {x, y, z} = entity(zone, guid).position

    edit(zone, fn state ->
      state
      |> stand(zombie, {x + 60.0, y, z})
      |> stand(striker, {x + 200.0, y, z})
      |> update_in([Access.key(:player_info), guid], fn info ->
        info |> Map.update!(:properties, &Map.merge(&1, %{41 => 1_000.0, 175 => 0.8125})) |> Map.merge(%{shield: 1_000, shield_hit_at: 0})
      end)
    end)

    shield = fn state -> PlayerResources.shield(state.player_info[guid]) end
    charge(zone, guid, zombie)
    assert eventually(fn -> riding(zone, guid).health == @bike_health - 503 end, 2_000)
    assert shield.(state(zone)) == 1_000
    assert state(zone).player_info[guid].shield_hit_at == 0

    # One strike, read from one state of the zone.
    own = entity(zone, guid).health
    {bx, _, _} = entity(zone, guid).position
    edit(zone, &stand(&1, striker, {bx + 2.0, y, z}))
    assert eventually(fn -> shield.(state(zone)) < 1_000 end, 15_000)

    state = state(zone)
    shielded = 1_000 - shield.(state)
    left = @bike_health - 503 - state.player_info[guid].mount.health
    assert shielded == trunc(0.8125 * (shielded + left))
    assert state.entities[guid].health == own
    assert state.player_info[guid].shield_hit_at != 0
  end

  test "an empty shield waits for the last strike on the bike too" do
    zone = zone()
    {_id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    [striker] = alone(zone, 1)
    {x, y, z} = entity(zone, guid).position
    edit(zone, &put_in(stand(&1, striker, {x + 2.0, y, z}).player_info[guid][:shield_hit_at], 0))
    assert eventually(fn -> riding(zone, guid).health < @bike_health end, 15_000)
    assert state(zone).player_info[guid].shield_hit_at != 0
  end

  test "a press on a bike that has just left counts nothing for the second player" do
    zone = zone()
    {_id, quick} = player(zone, 5535, [0, 0])
    {id, slow} = player(zone, 5535, [0, 0])
    unit = board(zone, quick, 5535)
    Instance.activate_unit(zone, slow, unit, :plain)
    _ = Instance.info(zone)
    assert riding(zone, slow) == nil
    assert steps(id, 5535) == [0, 0]
  end

  test "a player who left their bike can take the next one" do
    zone = zone()
    {id, guid} = player(zone, 5722, [0, 0])
    board(zone, guid, 5722)
    Instance.dismount(zone, guid)
    assert eventually(fn -> riding(zone, guid) == nil end, 1_000)
    assert eventually(fn -> parked(zone, 5722) != [] end, 12_000)
    board(zone, guid, 5722)
    assert steps(id, 5722) == [1, 0]
  end

  # The zone with `count` zombies of Genesis Installation as its only creatures.
  defp alone(zone, count) do
    keep = zone |> zombies(5535) |> Enum.take(count)
    guids = Enum.map(keep, & &1.guid)
    edit(zone, &%{&1 | zone_creatures: only(&1.zone_creatures, guids)})
    keep
  end

  # The zone with `zombie` standing at `position`. One that walks would go on along its way from there, and the zone asks
  # those on its list of walkers for their next walk: `Creatures.reindex/1` takes it off that list.
  defp stand(state, %{guid: guid}, position) do
    creatures =
      Map.update!(state.zone_creatures.creatures, guid, fn creature ->
        %{
          Map.drop(creature, [:wander, :wander_at, :move])
          | ai: BezgelorCore.AI.new(position, wander_enabled: false),
            spawn_position: position,
            entity: %{creature.entity | position: position}
        }
      end)

    %{
      state
      | zone_creatures:
          Creatures.reindex(%{state.zone_creatures | creatures: creatures, grid: %{}})
    }
  end

  # The creatures that the zone will ask for a walk.
  defp walkers(zone),
    do:
      for({_cell, units} <- state(zone).zone_creatures.wanderers, {guid, _at} <- units, do: guid)

  test "a zombie placed by hand is no walker any more" do
    zone = zone()
    walkers = walkers(zone)
    assert zombie = Enum.find(zombies(zone, 5535), &(&1.guid in walkers))
    edit(zone, &stand(&1, zombie, zombie.position))
    refute zombie.guid in walkers(zone)
  end

  defp edit(zone, fun),
    do:
      :sys.replace_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))), fun)

  test "a zombie that is on its way to die is not run over twice" do
    zone = zone()
    {_id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    state = state(zone)
    zombie = hd(zombies(zone, 5535))
    lone = %{state | zone_creatures: only(state.zone_creatures, zombie.guid)}
    {x, y, z} = zombie.position
    me = self()

    count = fn state, action ->
      send(me, action)
      state
    end

    over = fn state, now ->
      RunOver.moved(state, guid, {x - 3.8, y, z}, {x + 3.8, y, z}, now, count)
    end

    now = System.monotonic_time(:millisecond)
    once = over.(lone, now)
    assert_received {:player_cast, ^guid, %{spell4_id: 38_731}}
    twice = over.(once, now + 50)
    refute_received {:player_cast, _, %{spell4_id: 38_731}}
    # (one that lived through it is, later)
    over.(twice, now + 1_100)
    assert_received {:player_cast, ^guid, %{spell4_id: 38_731}}
  end

  test "a zombie beside the way is not touched, and none by a player on foot" do
    zone = zone()
    {id, guid} = player(zone, 5535, [1, 0])
    zombie = hd(zombies(zone, 5535))
    run_over(zone, guid, zombie)
    refute dead?(zone, zombie)

    {x, y, z} = entity_now(zone, zombie).position
    state = zone |> state() |> stand(zombie, {x, y, z})
    none = fn state, action -> flunk("touched: #{inspect(action)} #{map_size(state)}") end
    ride = put_in(state.player_info[guid].mount, %{creature_id: 24_340, guid: 1})
    # 2.2 m of the bike and at most 1.1 m of the zombie
    lone = %{ride | zone_creatures: only(ride.zone_creatures, zombie.guid)}

    assert RunOver.moved(
             lone,
             guid,
             {x - 3.8, y, z + 3.5},
             {x + 3.8, y, z + 3.5},
             System.monotonic_time(:millisecond),
             none
           ) == lone

    assert steps(id, 5535) == [1, 0]
  end

  # (without the indexes of the zone, which are read anew from what is left)
  defp only(creatures, guids) do
    left = Map.take(creatures.creatures, List.wrap(guids))
    %{creatures | creatures: left, by_creature: nil, grid: nil, active: nil, autonomous: nil}
  end

  test "twenty-five zombies do the step, with a heart for the bike on the way" do
    zone = zone()
    {id, guid} = player(zone, 5722, [1, 24])
    board(zone, guid, 5722)
    [zombie | _] = zombies(zone, 5722)
    run_over(zone, guid, zombie)
    assert eventually(fn -> riding(zone, guid).health < @bike_health end, 2_000)
    assert eventually(fn -> steps(id, 5722) == [1, 25] end, 2_000)

    [heart | _] = creatures_of(zone, @heart, @sides[5722].marker, 60.0)
    {x, y, z} = heart.entity.position
    walk(zone, guid, {x - 8.0, y, z})
    walk(zone, guid, {x, y, z})
    assert eventually(fn -> riding(zone, guid).health == @bike_health end, 2_000)
    assert dead?(zone, heart.entity)
  end

  test "a Health Boost is there for the rider alone" do
    zone = zone()
    {_id, guid} = player(zone, 5722, [1, 0])
    [heart | _] = creatures_of(zone, @heart, @sides[5722].marker, 60.0)
    unseen? = fn -> Instance.unseen?(state(zone).player_info[guid], heart.entity.guid) end
    assert eventually(unseen?, 2_000)
    board(zone, guid, 5722)
    refute unseen?.()
    Instance.dismount(zone, guid)
    assert eventually(unseen?, 1_000)
  end

  test "ten Health Boosts, seven for the Exiles and three for the Dominion" do
    hearts =
      for s <- BezgelorWorld.DesignedSpawns.for_world(51),
          s.creature_id == @heart,
          do: hd(s.position)

    assert {length(Enum.filter(hearts, &(&1 > 3800))), length(Enum.filter(hearts, &(&1 < 3800)))} ==
             {7, 3}
  end

  test "a bike whose health is gone goes, and its rider stands there unhurt" do
    zone = zone()
    {_id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    ride = riding(zone, guid).guid
    [zombie] = alone(zone, 1)
    edit(zone, &put_in(&1.player_info[guid].mount.health, 400))
    own = entity(zone, guid).health
    collect_packets(100)
    charge(zone, guid, zombie)
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
    assert entity(zone, guid).health == own

    sent =
      for {op, data} <- collect_packets(300),
          op in [:server_entity_destroy, :server_entity_death_state],
          do: {op, data}

    assert Enum.any?(sent, fn {op, data} ->
             op == :server_entity_destroy and match?(<<^ride::little-32, _::binary>>, data)
           end)
  end

  test "the exit button takes the rider off" do
    zone = zone()
    {_id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    assert eventually(fn -> 30_831 in auras(zone, guid) end, 2_000)
    Instance.dismount(zone, guid)
    assert eventually(fn -> riding(zone, guid) == nil end, 1_000)
    refute 30_831 in auras(zone, guid)
  end

  test "outside the quest's area: the warning, 3, 2, 1, and on foot after six seconds" do
    zone = zone()
    {_id, guid} = player(zone, 5535, [1, 0])
    board(zone, guid, 5535)
    collect_packets(200)
    Instance.zone_entered(zone, guid, @sides[5535].outside)
    assert panel_text(await_packet(:server_story_panel_custom_show)) == @warning

    for text <- [520_035, 520_034, 520_033],
        do: assert(panel_text(await_packet(:server_story_panel_custom_show, 4_000)) == text)

    assert riding(zone, guid) != nil
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
    assert script_errors(zone) == []
  end

  test "back in the area before the count: the ride goes on, and another zone outside warns only once" do
    zone = zone()
    {_id, guid} = player(zone, 5722, [1, 0])
    board(zone, guid, 5722)
    collect_packets(200)
    Instance.zone_entered(zone, guid, 1248)
    Instance.zone_entered(zone, guid, 1965)
    _ = Instance.info(zone)
    assert panels() == [@warning]
    Instance.zone_entered(zone, guid, 1250)
    Process.sleep(6_500)
    assert panels() == []
    assert riding(zone, guid) != nil
  end

  test "Road Rage starts with the first zombie, at 2 of 20, and counts one for each more" do
    zone = zone()
    {_id, guid} = player(zone, 5535, nil)
    board(zone, guid, 5535)
    assert challenge(zone, guid) == nil
    [first | rest] = zombies(zone, 5535)
    run_over(zone, guid, first)
    assert eventually(fn -> challenge(zone, guid) != nil end, 2_000)

    counted? = fn ->
      challenge(zone, guid).count == killed(zone, 5535) + 1
    end

    assert eventually(counted?, 2_000)

    second = Enum.find(rest, &(not dead?(zone, &1)))
    run_over(zone, guid, second)
    assert eventually(fn -> dead?(zone, second) end, 2_000)
    assert eventually(counted?, 2_000)
  end

  defp challenge(zone, guid),
    do: BezgelorWorld.Zone.PlayerChallenges.running(state(zone), guid, @road_rage)
end
