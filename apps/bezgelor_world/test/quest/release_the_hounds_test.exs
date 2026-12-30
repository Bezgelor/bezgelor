defmodule BezgelorWorld.Quest.ReleaseTheHoundsTest do
  @moduledoc """
  "Release the Hounds" (4948, Algoroc, #1323) as a recording of the retail quest shows it
  (`BezgelorWorld.Scripts.ReleaseTheHounds`): a Deadstar Dagun Cage opens when it is used and stays open, and the dagun
  in it comes out, goes along with the player and fights what fights them.
  """
  use BezgelorWorld.ScriptCase, async: false

  # A zone of world 51 can take up to a minute to load on a loaded machine, and the setup counts in the test's time.
  @moduletag timeout: 180_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @quest 4948
  @cage 18_899
  @caged 17_500
  @follower 34_942
  # Two cages 8 m apart, the daguns captured in them, and a place between them.
  @cage_a {3146.3, -1029.2, -4338.6}
  @cage_b {3153.6, -1029.1, -4343.8}
  @between {3151.0, -1029.0, -4337.0}
  @open 4
  @closed 3

  # How long a test waits for what has to come (ms). Only one that fails waits that long: a busy machine is slow.
  @patience 30_000

  setup do
    id = 84_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    scripts = for {module, args} <- Registry.lookup(:map, 51), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 51,
        instance_id: 880_000 + System.unique_integer([:positive]),
        scripts: scripts,
        load_timeout: 60_000
      )

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0],
      checklist: %{},
      reset: nil
    })

    conn = connection()

    guid =
      enter(zone, conn,
        id: id,
        position: @between,
        character: [level: 10],
        health: 5_000_000
      )

    {:ok, id: id, zone: zone, guid: guid, conn: conn}
  end

  test "a cage used opens for the player and stays, and its dagun comes out to them", c do
    a = unit(c.zone, @cage, @cage_a)
    inside = unit(c.zone, @caged, @cage_a)
    use_cage(c, a)

    assert opening(a) == [@closed, @open]
    assert in_use(a) == true
    assert panel_text() == 312_164
    assert eventually(fn -> objectives(c.id) == [1] end, @patience), inspect(objectives(c.id))

    # The cage is spent for the player but not taken from before them; the dagun in it is, for them only.
    assert eventually(fn -> hidden?(c, a) end, @patience)
    assert hidden?(c, inside)
    assert creatures_of(c.zone, @caged, @cage_a, 3.0) != []

    assert eventually(fn -> near?(c, companion(c), @between, 4.0) end, @patience)
    assert script_errors(c.zone) == []
  end

  test "it follows the player, at its own level, with no pet frame", c do
    use_cage(c, unit(c.zone, @cage, @cage_a))
    assert eventually(fn -> companion(c) != nil end, @patience)
    assert companion(c).entity.level == 6
    refute_received {:sent, :server_pet_spawned, _, _}

    away = {3170.0, -1030.0, -4320.0}
    Instance.player_moved(c.zone, c.guid, away, nil)
    assert eventually(fn -> near?(c, companion(c), away, 8.0) end, @patience)
  end

  test "it attacks what fights the player, and nothing else", c do
    use_cage(c, unit(c.zone, @cage, @cage_a))
    assert eventually(fn -> companion(c) != nil end, @patience)

    [marauder | _] = marauders(c)
    health = marauder.entity.health
    Process.sleep(3_000)
    assert health_of(c, marauder) == health, "it started a fight of its own"

    Instance.creature_enter_combat(c.zone, marauder.entity.guid, c.guid)
    assert eventually(fn -> health_of(c, marauder) < health end, 15_000)
  end

  test "a dagun that falls is gone, and the next cage gives another", c do
    use_cage(c, unit(c.zone, @cage, @cage_a))
    assert eventually(fn -> companion(c) != nil end, @patience)
    first = companion(c).entity.guid
    Instance.damage_creature(c.zone, first, 0, 1_000_000)
    assert eventually(fn -> companion(c) == nil end, @patience)

    use_cage(c, unit(c.zone, @cage, @cage_b))
    assert eventually(fn -> companion(c) != nil end, @patience)
    assert companion(c).entity.guid != first
  end

  test "with one along, the next dagun runs off", c do
    use_cage(c, unit(c.zone, @cage, @cage_a))
    assert eventually(fn -> objectives(c.id) == [1] end, @patience)
    assert eventually(fn -> companion(c) != nil end, @patience)
    first = companion(c).entity.guid

    b = unit(c.zone, @cage, @cage_b)
    use_cage(c, b)
    assert eventually(fn -> objectives(c.id) == [2] end, @patience)

    # (the runner is there for 2 s: read from the script's log, not from a look at the zone in time)
    player = c.guid

    assert eventually(
             fn ->
               log = actions(c.zone)

               Enum.any?(log, &match?({_, {:spawn, @follower, _, [{:only_for, ^player} | _]}}, &1)) and
                 Enum.any?(log, &match?({_, {:despawn, {:spawned, {:ran_off, ^player, _}}}}, &1))
             end,
             @patience
           )

    assert eventually(fn -> length(followers(c)) == 1 end, @patience)
    assert companion(c).entity.guid == first
  end

  test "a cage used again while it is open gives neither credit nor a dagun", c do
    a = unit(c.zone, @cage, @cage_a)
    use_cage(c, a)
    assert eventually(fn -> objectives(c.id) == [1] end, @patience)
    assert eventually(fn -> length(followers(c)) == 1 end, @patience)
    use_cage(c, a)
    Process.sleep(3_500)
    assert objectives(c.id) == [1]
    assert length(followers(c)) == 1
  end

  test "handing the quest in sends the dagun away, and the cage stays open", c do
    for {cage, n} <- [{@cage_a, 1}, {@cage_b, 2}, {{3169.7, -1031.9, -4295.1}, 3}] do
      Instance.player_moved(c.zone, c.guid, cage, nil)
      use_cage(c, unit(c.zone, @cage, cage))
      assert eventually(fn -> objectives(c.id) == [n] end, @patience)
      assert opening(unit(c.zone, @cage, cage)) == [@closed, @open]
    end

    assert companion(c) != nil
    Instance.quest_complete(c.zone, c.guid, @quest, 0, true)
    assert eventually(fn -> followers(c) == [] end, @patience)
    refute_receive {:sent, :server_entity_stand_state, _, _}, 500
  end

  test "dropping the quest sends the dagun away and shuts the cages", c do
    a = unit(c.zone, @cage, @cage_a)
    use_cage(c, a)
    assert eventually(fn -> companion(c) != nil end, @patience)
    assert opening(a) == [@closed, @open]
    Instance.quest_abandon(c.zone, c.guid, @quest)
    assert eventually(fn -> followers(c) == [] end, @patience)
    assert stand_state(a) == @closed
    assert eventually(fn -> in_use(a) == false end, @patience)
    refute hidden?(c, unit(c.zone, @caged, @cage_a))
  end

  test "a cage shut by dropping the quest is no longer kept in view for its next use", c do
    a = unit(c.zone, @cage, @cage_a)
    use_cage(c, a)
    assert eventually(fn -> kept(c) == [a] end, @patience)
    Instance.quest_abandon(c.zone, c.guid, @quest)
    assert eventually(fn -> kept(c) == [] end, @patience)
  end

  test "nor is one that shut when its 300 s were over", c do
    a = unit(c.zone, @cage, @cage_a)
    use_cage(c, a)
    assert eventually(fn -> kept(c) == [a] end, @patience)
    [%{name: name} | _] = Enum.filter(script_list(c.zone), &(&1.name =~ "ReleaseTheHounds"))
    trigger(c.zone, name, :on_timer, [{:shut, c.guid, a}, nil])
    assert eventually(fn -> kept(c) == [] end, @patience)
  end

  test "a hit it survives leaves it wounded", c do
    use_cage(c, unit(c.zone, @cage, @cage_a))
    assert eventually(fn -> companion(c) != nil end, @patience)
    %{entity: %{guid: dagun, max_health: max}} = companion(c)
    [marauder | _] = marauders(c)
    Instance.damage_creature(c.zone, dagun, marauder.entity.guid, 100)
    Process.sleep(1_000)
    assert companion(c).entity.health == max - 100
    assert companion(c).ai.state == :idle
  end

  test "a cage opened before a trip out of the zone stays out of view until its time is over",
       c do
    a = unit(c.zone, @cage, @cage_a)
    inside = unit(c.zone, @caged, @cage_a)
    use_cage(c, a)
    assert eventually(fn -> companion(c) != nil end, @patience)
    Instance.leave(c.zone, c.guid)
    enter(c.zone, connection(), id: c.id, position: @between, character: [level: 10])
    hidden = Instance.hidden_units(c.zone, c.guid)
    assert a in hidden and inside in hidden
    assert shuts_in(c, a) in 280_000..300_000

    [%{name: name} | _] = Enum.filter(script_list(c.zone), &(&1.name =~ "ReleaseTheHounds"))
    trigger(c.zone, name, :on_timer, [{:shut, c.guid, a}, nil])
    hidden = Instance.hidden_units(c.zone, c.guid)
    refute a in hidden or inside in hidden
  end

  test "the open cage is not taken from the client; the dagun in it is", c do
    a = unit(c.zone, @cage, @cage_a)
    inside = unit(c.zone, @caged, @cage_a)
    for u <- [a, inside], do: BezgelorWorld.CreatureViewers.add(u, c.conn)
    use_cage(c, a)
    assert_receive {:connection_message, {:hide_creature_later, ^a}}, @patience

    assert eventually(
             fn -> c.conn not in BezgelorWorld.CreatureViewers.viewers(inside) end,
             @patience
           )

    assert c.conn in BezgelorWorld.CreatureViewers.viewers(a)
    Process.sleep(300)
    gone = destroyed()
    assert inside in gone
    refute a in gone
  end

  test "the cage shuts when its 300 s are over", c do
    a = unit(c.zone, @cage, @cage_a)
    inside = unit(c.zone, @caged, @cage_a)
    use_cage(c, a)
    assert opening(a) == [@closed, @open]
    assert eventually(fn -> hidden?(c, inside) end, @patience)
    assert shuts_in(c, a) in 280_000..300_000
    [%{name: name} | _] = Enum.filter(script_list(c.zone), &(&1.name =~ "ReleaseTheHounds"))
    trigger(c.zone, name, :on_timer, [{:shut, c.guid, a}, nil])
    assert stand_state(a) == @closed
    assert in_use(a) == false
    refute hidden?(c, inside)
    assert script_state(c.zone, name).open == %{}
  end

  test "it starts no fight of its own with any Marauder near", c do
    use_cage(c, unit(c.zone, @cage, @cage_a))
    assert eventually(fn -> companion(c) != nil end, @patience)
    before = Map.new(marauders(c), &{&1.entity.guid, &1.entity.health})
    assert before != %{}
    Process.sleep(3_000)
    # (the same units, wherever they are now: one that strolls may have left the circle)
    now = state(c.zone).zone_creatures.creatures

    assert Map.new(before, fn {guid, _} -> {guid, now[guid] && now[guid].entity.health} end) ==
             before
  end

  test "another player at the cage still has it shut with its dagun in it, and sees the one that follows",
       c do
    test = self()
    relay = spawn_link(fn -> relay(test) end)
    other = connection(relay)
    guid = enter(c.zone, other, id: c.id + 1, position: @between, character: [level: 10])
    a = unit(c.zone, @cage, @cage_a)
    inside = unit(c.zone, @caged, @cage_a)

    for u <- [a, inside], conn <- [c.conn, other], do: BezgelorWorld.CreatureViewers.add(u, conn)

    use_cage(c, a)
    assert opening(a) == [@closed, @open]

    for op <- [:server_entity_stand_state, :server_unit_in_use, :server_story_panel_custom_show],
        do: refute_receive({:other, {:sent, ^op, _, _}}, 300)

    sees = &(&1 in BezgelorWorld.CreatureViewers.viewers(&2))
    # (once the zone has taken the opener off the caged dagun's viewers)
    assert eventually(fn -> not sees.(c.conn, inside) end, @patience)
    assert sees.(other, a) and sees.(other, inside)
    refute sees.(c.conn, inside)
    hidden = Instance.hidden_units(c.zone, guid)
    refute a in hidden or inside in hidden

    assert eventually(fn -> companion(c) != nil end, @patience)
    follower = companion(c).entity.guid
    assert sees.(c.conn, follower) and sees.(other, follower)
  end

  test "with nothing fighting the owner, it asks no range query", c do
    use_cage(c, unit(c.zone, @cage, @cage_a))
    assert eventually(fn -> companion(c) != nil end, @patience)
    s = state(c.zone)

    {_r, n} =
      BezgelorWorld.Test.CallCount.calls({BezgelorWorld.Zone.Creatures, :in_range, 5}, fn ->
        BezgelorWorld.Zone.Pets.tick(s, System.monotonic_time(:millisecond))
      end)

    assert n == 0
  end

  test "the view sync keeps an open cage until it is left behind, and does not bring it back",
       c do
    a = unit(c.zone, @cage, @cage_a)
    {w, i} = c.zone

    at = fn pos, s ->
      BezgelorProtocol.CreatureView.maybe_sync(%{
        session_data: s |> Map.put(:entity, %{position: pos}) |> Map.put(:last_view_sync, nil)
      }).session_data
    end

    s = at.(@cage_a, %{world_id: w, instance_id: i, visible_creatures: MapSet.new()})
    assert a in s.visible_creatures

    {:noreply, %{session_data: s}} =
      BezgelorProtocol.Connection.handle_info({:hide_creature_later, a}, %{session_data: s})

    s = at.(@cage_a, s)
    assert a in s.visible_creatures
    {x, y, z} = @cage_a
    s = at.({x + 300.0, y, z}, s)
    refute a in s.visible_creatures
    s = at.(@cage_a, s)
    refute a in s.visible_creatures
  end

  test "it is an ordinary creature with its own power; the one that runs off is for its player alone",
       c do
    use_cage(c, unit(c.zone, @cage, @cage_a))
    assert eventually(fn -> companion(c) != nil end, @patience)
    first = companion(c)
    assert first.spawn_def.entity_type == 0
    assert BezgelorWorld.Zone.Pets.owner(state(c.zone), first.entity.guid) == c.guid
    assert BezgelorWorld.Zone.Pets.power_owner(state(c.zone), first.entity.guid) == nil

    assert eventually(fn -> objectives(c.id) == [1] end, @patience)
    # (the runner's 2 s held, so that it is still there to be looked at)
    hold_timers(c.zone, script(c.zone, "ReleaseTheHounds").id)
    use_cage(c, unit(c.zone, @cage, @cage_b))
    both = eventually(fn -> (f = followers(c)) |> length() == 2 and f end, @patience)
    assert both
    [second] = Enum.reject(both, &(&1.entity.guid == first.entity.guid))
    assert second.spawn_def[:only_for] == c.guid
  end

  test "its hits land with its own power, not its owner's", c do
    use_cage(c, unit(c.zone, @cage, @cage_a))
    assert eventually(fn -> companion(c) != nil end, @patience)

    near =
      Enum.min_by(
        marauders(c),
        &BezgelorWorld.Script.Context.distance(&1.entity.position, @between)
      )

    Instance.creature_enter_combat(c.zone, near.entity.guid, c.guid)

    {hit?, n} =
      BezgelorWorld.Test.CallCount.calls({BezgelorWorld.Zone.Pets, :with_owner_power, 2}, fn ->
        eventually(fn -> health_of(c, near) < near.entity.health end, 15_000)
      end)

    assert hit?
    assert n == 0
  end

  test "a cage opened before the quest was dropped away from the zone opens again", c do
    a = unit(c.zone, @cage, @cage_a)
    use_cage(c, a)
    assert eventually(fn -> companion(c) != nil end, @patience)
    Instance.leave(c.zone, c.guid)

    # Back without the quest, then back with it taken again.
    MemoryStore.reset(c.id)
    enter(c.zone, connection(), id: c.id, position: @between, character: [level: 10])
    refute a in Instance.hidden_units(c.zone, c.guid)
    Instance.leave(c.zone, c.guid)

    MemoryStore.save_quest(c.id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0],
      checklist: %{},
      reset: nil
    })

    enter(c.zone, connection(), id: c.id, position: @between, character: [level: 10])

    use_cage(c, a)
    assert eventually(fn -> objectives(c.id) == [1] end, @patience)

    assert eventually(fn -> companion(c) != nil end, @patience),
           "the cage counted and let no dagun out"
  end

  test "the dagun stays for as long as the quest does, also once its cage has shut", c do
    a = unit(c.zone, @cage, @cage_a)
    use_cage(c, a)
    assert eventually(fn -> companion(c) != nil end, @patience)
    first = companion(c).entity.guid

    {later, _} =
      BezgelorWorld.Zone.Pets.tick(state(c.zone), System.monotonic_time(:millisecond) + 3_600_000)

    assert Map.keys(later.player_info[c.guid].pets) == [first]

    [%{name: name} | _] = Enum.filter(script_list(c.zone), &(&1.name =~ "ReleaseTheHounds"))
    trigger(c.zone, name, :on_timer, [{:shut, c.guid, a}, nil])
    Process.sleep(600)
    assert companion(c).entity.guid == first
  end

  test "a dagun along is no bot: an order to every bot passes it by", c do
    use_cage(c, unit(c.zone, @cage, @cage_a))
    assert eventually(fn -> companion(c) != nil end, @patience)
    before = state(c.zone)
    assert BezgelorWorld.Zone.Pets.live_bot_count(before, c.guid) == 0
    orders = &Map.take(&1, [:stance, :attack, :spot, :hold_off])
    [{dagun, pet}] = Map.to_list(before.player_info[c.guid].pets)
    none = %{stance: pet.stance, attack: nil, spot: nil, hold_off: nil}

    # (stance 2: stay; command 2: despawn)
    for order <- [{:stance, 0, 2}, {:command, 1}, {:command, 2}, {:go_to, @cage_b}] do
      later = BezgelorWorld.Zone.Pets.order(before, c.guid, order, 0)
      assert Map.keys(later.player_info[c.guid].pets) == [dagun], inspect(order)

      assert Map.merge(none, orders.(later.player_info[c.guid].pets[dagun])) == none,
             inspect(order)
    end

    for slot <- 0..10,
        do: assert(BezgelorWorld.Zone.Pets.bar_unit(before.player_info[c.guid], slot) == nil)
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp unit(zone, creature_id, at) do
    [c | _] = creatures_of(zone, creature_id, at, 3.0)
    c.entity.guid
  end

  # ms left on the script's timer that shuts `cage` for the player, or nil.
  defp shuts_in(c, cage) do
    instances = BezgelorWorld.Zone.ScriptHooks.scripts(state(c.zone)).instances

    Enum.find_value(instances, fn {_key, %{timers: timers}} ->
      with {ref, _token} <- timers[{:shut, c.guid, cage}], do: Process.read_timer(ref) || nil
    end)
  end

  defp use_cage(c, cage), do: Instance.activate_unit(c.zone, c.guid, cage)

  defp objectives(id) do
    with %{objectives: objectives} <- Enum.find(MemoryStore.load(id), &(&1.id == @quest)),
         do: objectives
  end

  defp state({world, instance}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)), @patience)

  defp companion(c) do
    state = state(c.zone)
    pets = get_in(state.player_info, [c.guid, :pets]) || %{}

    Enum.find_value(pets, fn {guid, _} ->
      with %{entity: %{creature_id: @follower}} = unit <- state.zone_creatures.creatures[guid],
           do: unit
    end)
  end

  defp followers(c), do: creatures_of(c.zone, @follower, @between, 60.0)

  # The Deadstar Marauders about the cages.
  defp marauders(c) do
    for u <- Instance.creatures_in_range(c.zone, @between, 40.0),
        BezgelorWorld.Faction.units_hostile?(
          %{type: :player, faction: 167, reputation: %{}},
          %{type: :creature, faction: u.entity.faction, creature_id: u.entity.creature_id}
        ),
        do: u
  end

  defp health_of(c, unit),
    do: state(c.zone).zone_creatures.creatures[unit.entity.guid].entity.health

  defp hidden?(c, unit) do
    info = state(c.zone).player_info[c.guid]

    MapSet.member?(info[:script_hidden] || MapSet.new(), unit) or
      MapSet.member?(info[:hidden_units] || MapSet.new(), unit)
  end

  # The used units a script keeps in the player's view (`{:keep_used, ...}`).
  defp kept(c), do: Enum.to_list(state(c.zone).player_info[c.guid][:kept_units] || [])

  defp near?(_c, nil, _at, _range), do: false

  defp near?(_c, unit, at, range) do
    position =
      BezgelorWorld.Zone.CreatureCombat.current_position(
        unit,
        System.monotonic_time(:millisecond)
      )

    BezgelorWorld.Script.Context.distance(position, at) <= range
  end

  # The next stand state (ServerEntityStandState: unit 32, state 4) sent for `unit`.
  defp stand_state(unit) do
    r = PacketReader.new(await_packet(:server_entity_stand_state, @patience))

    case PacketReader.read_bits(r, 32) do
      {:ok, ^unit, r} ->
        {:ok, state, _} = PacketReader.read_bits(r, 4)
        state

      _ ->
        stand_state(unit)
    end
  end

  # The two stand states that open `unit`: the client plays the opening swing only from State0 to State1.
  defp opening(unit), do: [stand_state(unit), stand_state(unit)]

  # The units taken from the player's client so far (ServerEntityDestroy: unit 32).
  defp destroyed(acc \\ []) do
    receive do
      {:sent, :server_entity_destroy, payload, _} ->
        {:ok, unit, _} = PacketReader.read_bits(PacketReader.new(payload), 32)
        destroyed([unit | acc])
    after
      0 -> acc
    end
  end

  # ServerUnitInUse: unit 32, in use 1.
  defp in_use(unit) do
    r = PacketReader.new(await_packet(:server_unit_in_use, @patience))

    case PacketReader.read_bits(r, 32) do
      {:ok, ^unit, r} ->
        {:ok, in_use, _} = PacketReader.read_bits(r, 1)
        in_use == 1

      _ ->
        in_use(unit)
    end
  end

  defp panel_text do
    {:ok, text, _} =
      PacketReader.read_bits(
        PacketReader.new(await_packet(:server_story_panel_custom_show, @patience)),
        32
      )

    text
  end

  defp relay(test) do
    receive do
      message -> send(test, {:other, message})
    end

    relay(test)
  end
end
