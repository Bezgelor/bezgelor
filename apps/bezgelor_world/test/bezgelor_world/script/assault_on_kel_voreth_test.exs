defmodule BezgelorWorld.Script.AssaultOnKelVorethTest do
  @moduledoc """
  The Assault on Kel Voreth (public event 203; GitHub #369): Toric Antevian's own window "Begin Assault on Kel Voreth"
  was asked and answered, and nothing followed. `Scripts.AssaultOnKelVoreth` starts the event, and its `Event` script
  plays the 21 steps.

  The whole run is played in the zone's own spawns; the rest in an empty world, where the script brings all it needs.
  Toric and the Destroyers walk their real ways at a pace of 400 m/s here.

  Every use asks first whether the client would offer it (`BezgelorWorld.ClientGate`). A Warbot Part is an item in the
  bags, so the players here are characters of the database.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1, checkout_sandbox: 1]
  import BezgelorWorld.ClientGate, only: [assert_offered: 3, refute_offered: 3]

  alias BezgelorCore.Entity
  alias BezgelorData.{AchievementIndex, Store, UnitFlags}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{ClientGate, Inventory, Progress, PublicEvent}
  alias BezgelorWorld.Progress.Achievements
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.AssaultOnKelVoreth, as: Assault
  alias BezgelorWorld.Scripts.AssaultOnKelVoreth.Event, as: Course
  alias BezgelorWorld.Zone.PublicEvents

  @moduletag :database

  @event 203
  # The Ruins of Kel Voreth, and the Voreth Kennels inside them.
  @ruins 1546
  @kennels 1551
  @world 22
  # Southern Auroria around the ruins (the parent of 1546).
  @auroria 1303

  @friend_to_all 219
  @voreth 1112

  @chain_base 30_803
  @gorgesh 30_394
  @lola 30_433
  @cage 31_496
  @statue 32_252
  @part 31_142
  # The beasts and their keepers in the Thrall Pit (TargetGroup 3644).
  @thralls [30_618, 30_374, 30_380, 30_597]
  # An item with no use and no quest: a filler for the bags.
  @filler 17_581

  defmodule Helper do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:spawn, {creature_id, position, opts}, _ctx),
      do: [{:spawn, creature_id, position, opts}]

    def on_signal(:take_away, guid, _ctx), do: [{:despawn, guid}]
    def on_signal(_name, _data, _ctx), do: :ok
  end

  setup :checkout_sandbox

  setup do
    before = Application.get_env(:bezgelor_world, :kel_voreth_assault_pace)
    pace(400.0)

    on_exit(fn ->
      if before,
        do: Application.put_env(:bezgelor_world, :kel_voreth_assault_pace, before),
        else: Application.delete_env(:bezgelor_world, :kel_voreth_assault_pace)
    end)
  end

  defp pace(pace), do: Application.put_env(:bezgelor_world, :kel_voreth_assault_pace, pace)

  # -- the zone and its players --

  defp zone(opts \\ []) do
    definition = Map.merge(Definitions.get(@event), Map.new(opts[:definition] || []))

    start_zone(
      [
        scripts: [
          {:map, :all, Assault, nil},
          {:map, :all, Helper, nil},
          {:public_event, [@event], Course, nil}
        ],
        public_events: [definition],
        # (the part is saved by the character's writer)
        shared_database: true
      ] ++ Keyword.delete(opts, :definition)
    )
  end

  defp somebody(zone, position \\ {-968.0, -853.6, -772.0}, world_zone \\ @ruins) do
    {_account, %{id: id}} = account_with_character(%{world_id: @world, world_zone_id: world_zone})
    come(zone, id, position, world_zone)
  end

  # The character comes into the zone (again).
  defp come(zone, id, position \\ {-968.0, -853.6, -772.0}, world_zone \\ @ruins) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    player =
      enter(zone, connection(),
        id: id,
        position: position,
        health: 2_000_000_000,
        character: [level: 20]
      )

    # (it enters with the bar of its level: the troops of the ruins would kill it before the last cage)
    :ok =
      Instance.update_entity(
        zone,
        player,
        &%{&1 | health: 2_000_000_000, max_health: 2_000_000_000}
      )

    Instance.zone_entered(zone, player, world_zone)
    Process.put({:character, player}, id)
    player
  end

  # The achievements of a character of `faction`.
  defp progress(player, faction) do
    id = Process.get({:character, player})

    {:ok, _} =
      Progress.start_tracker(connection(), %{
        id: id,
        name: "Assault#{id}",
        level: 20,
        race: 1,
        class: 1,
        faction_id: faction,
        active_path: 0,
        world_id: @world,
        world_zone_id: @ruins
      })

    on_exit(fn -> Progress.stop(id) end)
  end

  defp castle?(player) do
    {:ok, state} = Progress.state(Process.get({:character, player}))
    Achievements.completed?(state.achievements, 3_954)
  end

  # -- the bags --

  defp parts_held(player) do
    Process.get({:character, player})
    |> Inventory.load()
    |> Inventory.item_count(Course.part_item())
  end

  defp give_part(id) do
    {:ok, model} = Inventory.create(Inventory.load(id), Course.part_item(), 1, :loot)
    {:ok, _} = Inventory.commit(model)
  end

  defp throw_part_away(id) do
    {:ok, _} =
      id
      |> Inventory.load()
      |> Inventory.remove_count(Course.part_item(), 1)
      |> Inventory.commit()
  end

  defp fill_bags(model) do
    case Inventory.create(model, @filler, 1, :loot) do
      {:ok, model} -> fill_bags(model)
      {:error, :item_inventory_full} -> {:ok, _} = Inventory.commit(model)
    end
  end

  defp has_part?(zone, player), do: carrying?(zone, player) and parts_held(player) == 1
  defp empty_handed?(zone, player), do: not carrying?(zone, player) and parts_held(player) == 0

  defp started(zone) do
    assert :ok = activity(zone, {:start, @event, :gm})
    assert running(zone), "the event does not run"
    zone
  end

  defp running(zone), do: Enum.find(activity(zone, :public_events).running, &(&1.id == @event))

  defp objective(zone, id) do
    case running(zone) do
      nil -> %{status: nil, count: nil}
      event -> Enum.find(event.objective_states, &(&1.id == id))
    end
  end

  defp await_status(zone, id, status, ms \\ 30_000) do
    eventually(fn -> objective(zone, id).status == status end, ms) ||
      flunk("objective #{id} is not #{status}: #{inspect(running(zone), limit: :infinity)}")
  end

  # Opens step `id` by finishing the ones before it.
  defp up_to(zone, id) do
    for before <- Enum.take_while(Course.steps(), &(&1 != id)),
        objective(zone, before).status != :succeeded do
      eventually(fn -> objective(zone, before).status in [:active, :succeeded] end, 10_000) ||
        flunk("step #{before} did not open: #{inspect(running(zone), limit: :infinity)}")

      n = max(objective(zone, before).required - objective(zone, before).count, 1)

      if objective(zone, before).status == :active,
        do: activity(zone, {:advance, @event, before, n})
    end

    await_status(zone, id, :active)
  end

  # -- its units --

  defp all(zone, creature_id), do: creatures_of(zone, creature_id, Course.camp(), 3_000.0)
  defp alive(zone, creature_id), do: Enum.filter(all(zone, creature_id), &(&1.entity.health > 0))

  defp factions(zone, creature_id),
    do: zone |> all(creature_id) |> Enum.map(& &1.entity.faction) |> Enum.uniq()

  defp spawn_unit(zone, creature_id, position, opts \\ %{}) do
    before = for c <- all(zone, creature_id), do: c.entity.guid
    :ok = trigger(zone, "Helper", :on_signal, [:spawn, {creature_id, position, Map.new(opts)}])
    [guid] = for(c <- all(zone, creature_id), do: c.entity.guid) -- before
    guid
  end

  defp take_away(zone, guid), do: :ok = trigger(zone, "Helper", :on_signal, [:take_away, guid])

  defp near({x, y, z}), do: {x + 1.0, y, z + 1.0}
  defp flat({x, _, z}, {tx, _, tz}), do: :math.sqrt((x - tx) ** 2 + (z - tz) ** 2)

  defp walker(zone),
    do: Enum.find(alive(zone, Assault.toric()), &(flat(&1.entity.position, Course.camp()) > 2.0))

  defp stand_at(zone, player, position) do
    Instance.player_moved(zone, player, near(position), nil)
    _ = Instance.info(zone)
  end

  defp marker(objective) do
    row = Enum.find(Store.list(:public_event_objectives), &(&1.id == objective))
    {:ok, w} = BezgelorData.get_world_location(row.worldLocation2Id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp kill(zone, player, creature_ids, step, count) do
    units = Enum.flat_map(creature_ids, &alive(zone, &1))

    assert length(units) >= count,
           "only #{length(units)} of #{inspect(creature_ids)} are there for step #{step}"

    for u <- Enum.take(units, count), do: strike_down(zone, u.entity.guid, player)
  end

  # One that has chased the player and is on its way home takes no damage until it is there.
  defp strike_down(zone, guid, player) do
    assert eventually(
             fn ->
               case damage(zone, guid, player, 2_000_000_000) do
                 {:ok, :killed, _} -> true
                 {:error, :evading} -> false
               end
             end,
             30_000
           ),
           "#{guid} never came home"
  end

  defp use_unit(zone, player, unit) do
    stand_at(zone, player, unit.entity.position)
    Instance.activate_unit(zone, player, unit.entity.guid, :cast)
  end

  defp carrying?(zone, player) do
    case Instance.spell_state(zone, player) do
      %{auras: auras} when is_map(auras) ->
        Enum.any?(auras, fn {_, a} -> Map.get(a, :spell4_id) == Course.carrying() end)

      %{auras: auras} when is_list(auras) ->
        Enum.any?(auras, &(Map.get(&1, :spell4_id) == Course.carrying()))

      _ ->
        false
    end
  end

  # Presses until `done?` holds: a use takes 2 s, and the troops around can break one off. Each press only when the
  # client offers it.
  defp press(zone, player, unit, done?, what) do
    Enum.any?(1..4, fn _ ->
      offered(zone, player, unit)
      use_unit(zone, player, unit)
      eventually(done?, 4_000)
    end) || flunk(what)
  end

  # A cage also asks for its own bit of the step's count (PrerequisiteType 119), which the server's evaluator does not
  # decide: there it is enough that no other condition closes it.
  defp offered(zone, player, %{entity: %{creature_id: @cage}} = unit) do
    refute match?({:closed, _}, ClientGate.offer(zone, player, unit)),
           "the client offers no use of the cage: #{inspect(ClientGate.offer(zone, player, unit))}"
  end

  defp offered(zone, player, unit), do: assert_offered(zone, player, unit)

  defp takes_part(zone, player, part),
    do:
      press(
        zone,
        player,
        part,
        fn -> has_part?(zone, player) end,
        "no part in the player's hands"
      )

  defp counts(zone, player, unit, id, n) do
    counted? = fn ->
      objective(zone, id).count == n or objective(zone, id).status == :succeeded
    end

    press(
      zone,
      player,
      unit,
      counted?,
      "objective #{id} does not count #{n}: #{inspect(objective(zone, id))}"
    )
  end

  # The zone keeps its last 100 script actions, and the walkers fill that in a second or two: this keeps them all.
  defp record(zone) do
    {:ok, kept} = Agent.start_link(fn -> MapSet.new() end)
    spawn_link(fn -> record(zone, kept) end)
    kept
  end

  defp record(zone, kept) do
    seen = for {_, action} <- actions(zone), do: action
    Agent.update(kept, &MapSet.union(&1, MapSet.new(seen)))
    Process.sleep(50)
    record(zone, kept)
  end

  defp recorded?(kept, action), do: Agent.get(kept, &MapSet.member?(&1, action))

  # Nothing of the event is left, and the friends are friends again (a boss may lie there with their loot).
  defp restored?(zone) do
    gone = for d <- Map.values(Course.depots()), id <- [d.creature, d.destroyer], do: id
    bosses = for b <- Map.values(Course.bosses()), do: b.creature

    running(zone) == nil and walker(zone) == nil and
      Enum.all?(gone, &(all(zone, &1) == [])) and
      Enum.all?(bosses, &(alive(zone, &1) == [])) and
      Enum.all?([@chain_base, @gorgesh, @lola], &(factions(zone, &1) in [[], [@friend_to_all]]))
  end

  # -- the data --

  test "the definition plays the client's 21 objectives, each once" do
    definition = Definitions.get(@event)

    ids =
      for o <- Store.list(:public_event_objectives),
          Map.get(o, :publicEventId) == @event,
          do: o.id

    assert length(ids) == 21
    assert Enum.sort(Course.steps()) == Enum.sort(ids)
    assert definition.scope == :zone
    assert definition.takes_part == :by_deed
    assert definition.idle_reset_ms == 300_000
  end

  test "\"Cool the Castle\" asks for a medal, and whoever takes part has one: a healer has no contribution" do
    castle = AchievementIndex.definition(3_954)
    assert %{kind: :public_event, object_id: @event, alt: :at_least} = castle

    tier = PublicEvent.tier(%PublicEvent{thresholds: Definitions.get(@event).thresholds}, 0)
    assert tier >= castle.object_id_alt
  end

  test "every unit that has to be killed can be hit: the client refuses a cast on a unit with flags bit 0" do
    credit = for {_, %{kill: ids}} <- Definitions.get(@event).credit, id <- ids, do: id
    bosses = for b <- Map.values(Course.bosses()), do: b.creature

    for id <- credit ++ bosses ++ @thralls do
      {flags, ui_flags} = UnitFlags.shown(id)
      assert Bitwise.band(flags, 1) == 0, "nobody can hit #{id}: \"Invalid Target\""
      # (the mouse pick skips a unit with uiFlags 0x80)
      assert Bitwise.band(ui_flags, 0x80) == 0, "nobody can click #{id}"
    end
  end

  test "Toric's ways are the client's routes, and each rally leg ends at its marker" do
    for {step, at} <- Course.rally() do
      leg = Course.leg(step)

      assert length(leg) > 10,
             "the leg of #{step} has #{length(leg)} points: client routes missing?"

      assert List.last(leg) == {at, {:arrived, step}}
      {route_end, _} = Enum.at(leg, -2)
      assert flat(route_end, at) < 15.0, "the route of #{step} ends #{flat(route_end, at)} m away"
    end

    for {objective, depot} <- Course.depots() do
      [{first, nil} | _] = way = Course.destroyer_way(objective)
      {last, nil} = List.last(way)
      assert length(way) > 3

      assert flat(first, depot.at) < 15.0,
             "the Destroyer of #{objective} starts #{flat(first, depot.at)} m from its depository"

      assert flat(last, {-855.8, 0.0, -604.6}) < 60.0,
             "the Destroyer of #{objective} ends far from the monument"
    end
  end

  test "the seventeen cages of the ruins have a number each, so that twelve opened ones count twelve" do
    {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(@world)
    cages = for d <- defs, d[:creature_id] == @cage, do: d[:quest_checklist_idx]
    assert length(cages) == 17
    # (which bits is open: "Heroes of the Osun" (1745) scans the doors too, and five of its units keep theirs)
    assert Enum.uniq(cages) == cages
    assert Enum.all?(cages, &(&1 in 0..31))
  end

  # -- the start --

  test "a zone in which nobody began it runs nothing of it" do
    zone = zone()
    somebody(zone)
    assert script(zone, "Event") == nil
    assert running(zone) == nil
  end

  test "a yes begins it; a yes to a second open window only makes Toric answer" do
    pace(5.0)
    zone = zone()
    player = somebody(zone)
    toric = spawn_unit(zone, Assault.toric(), Course.camp())

    trigger(zone, "AssaultOnKelVoreth", :on_interaction_answer, [
      player,
      Assault.begin_assault(),
      :failed
    ])

    assert running(zone) == nil

    trigger(zone, "AssaultOnKelVoreth", :on_interaction_answer, [
      player,
      Assault.begin_assault(),
      :succeeded
    ])

    assert eventually(fn -> running(zone) != nil end, 3_000), "a yes did not begin the assault"
    await_status(zone, 1434, :active, 3_000)

    trigger(zone, "AssaultOnKelVoreth", :on_interaction_answer, [
      player,
      Assault.begin_assault(),
      :succeeded
    ])

    assert_action(zone, {:say, ^toric, {:line, 264_779}})

    assert [{_, {:public_event, :start, @event, {:by, ^player}}}] =
             Enum.filter(actions(zone), &match?({_, {:public_event, :start, _, _}}, &1))

    assert script_errors(zone) == []
  end

  test "thirty minutes lie between two starts, after one that was won or lost" do
    zone = zone()
    player = somebody(zone)
    yes = [player, Assault.begin_assault(), :succeeded]

    trigger(zone, "AssaultOnKelVoreth", :on_interaction_answer, yes)
    assert eventually(fn -> running(zone) != nil end, 3_000)
    assert :ok = activity(zone, {:stop, @event, :failure})
    assert eventually(fn -> running(zone) == nil end, 5_000)

    _ = collect_packets(200)
    trigger(zone, "AssaultOnKelVoreth", :on_interaction_answer, yes)
    # (the player is told how long it is still)
    await_packet(:server_chat)
    assert running(zone) == nil

    assert Assault.minutes_left(nil, 5) == 0
    assert Assault.minutes_left(1_000, 1_000) == 30
    assert Assault.minutes_left(1_000, 1_000 + 29 * 60_000 + 1) == 1
    assert Assault.minutes_left(1_000, 1_000 + 30 * 60_000) == 0
    assert Assault.minutes_left(1_000, 1_000 + 90 * 60_000) == 0
    assert script_errors(zone) == []
  end

  # -- the whole run --

  @tag timeout: 600_000
  test "from Toric's window to \"Cool the Castle\", in the ruins as they stand" do
    Bezgelor.Events.TestHelpers.subscribe([:public_event_finished])

    zone =
      zone(
        world_id: @world,
        instance_id: 880_000 + System.unique_integer([:positive]),
        load_timeout: 120_000
      )

    player = somebody(zone)
    kept = record(zone)

    # His own window, answered with a yes.
    [camp] = all(zone, Assault.toric())
    assert_offered(zone, player, camp)
    use_unit(zone, player, camp)

    {:ok, cast_id, _} =
      Assault.begin_assault()
      |> await_spell_start(5_000)
      |> PacketReader.new()
      |> PacketReader.read_uint32()

    Instance.client_side_interaction(zone, player, cast_id, 3)
    Instance.client_side_interaction(zone, player, cast_id, 1)
    assert eventually(fn -> running(zone) != nil end, 5_000), "Toric's window began nothing"

    # The Kennels: he walks, the camp keeps its Toric, and the player meets him.
    assert eventually(fn -> walker(zone) != nil end, 5_000), "nobody walks"
    assert length(alive(zone, Assault.toric())) == 2
    await_status(zone, 1434, :succeeded, 60_000)
    stand_at(zone, player, marker(703))
    await_status(zone, 683, :active)

    # The friends of the rest of the day are enemies for their step.
    assert eventually(fn -> factions(zone, @chain_base) == [@voreth] end, 3_000)
    kill(zone, player, [@chain_base], 683, 4)
    kill(zone, player, [30_386, 30_377, 30_359], 686, 14)
    await_status(zone, 689, :active)
    assert eventually(fn -> factions(zone, @chain_base) == [@friend_to_all] end, 3_000)

    assert eventually(
             fn ->
               factions(zone, @gorgesh) == [@voreth] and factions(zone, @lola) == [@voreth]
             end,
             3_000
           )

    kill(zone, player, [@gorgesh, @lola], 689, 2)

    # The Parade Ground.
    await_status(zone, 1435, :succeeded, 60_000)
    assert factions(zone, @gorgesh) in [[], [@friend_to_all]]
    stand_at(zone, player, marker(731))
    await_status(zone, 708, :active)
    parts = all(zone, @part)
    assert length(parts) >= 8

    for {{id, depot}, i} <- Enum.with_index(Course.depots()), n <- 1..2 do
      takes_part(zone, player, Enum.at(parts, i * 2 + n - 1))
      [unit] = all(zone, depot.creature)
      counts(zone, player, unit, id, n)

      assert eventually(fn -> empty_handed?(zone, player) end, 3_000),
             "the part stayed in the player's hands"
    end

    for {_id, depot} <- Course.depots(),
        do:
          assert(
            eventually(fn -> length(all(zone, depot.destroyer)) == 1 end, 3_000),
            "no Destroyer #{depot.destroyer}"
          )

    kill(zone, player, [30_347, 30_558, 30_549, 61_989], 708, 12)

    # The monument: the Destroyers walk and fire.
    await_status(zone, 723, :active)
    await_status(zone, 723, :succeeded, 60_000)

    for {id, _} <- Course.depots(),
        do:
          assert(
            recorded?(
              kept,
              {:cast, {:spawned, {:destroyer, id}}, 35_034, {:creature_id, @statue}}
            )
          )

    # The Thrall Pit.
    await_status(zone, 1436, :succeeded, 60_000)
    stand_at(zone, player, marker(735))
    await_status(zone, 733, :active)

    for {cage, n} <- zone |> all(@cage) |> Enum.take(12) |> Enum.with_index(1) do
      counts(zone, player, cage, 733, n)
    end

    await_status(zone, 733, :succeeded)
    thralls = Enum.flat_map(@thralls, &alive(zone, &1))
    assert length(thralls) >= 16, "only #{length(thralls)} beasts and keepers"
    for u <- Enum.take(thralls, 16), do: strike_down(zone, u.entity.guid, player)

    # The two bosses. (An Exile fights the second one too.)
    await_status(zone, 732, :succeeded)
    exile = somebody(zone)
    progress(player, 166)
    progress(exile, 167)

    for step <- [734, 738] do
      if step == 738 do
        await_status(zone, 1437, :succeeded, 60_000)
        stand_at(zone, player, marker(737))
      end

      await_status(zone, step, :active)
      %{creature: creature, at: at} = Course.bosses()[step]

      assert eventually(fn -> match?([_], alive(zone, creature)) end, 5_000),
             "the boss of #{step} did not come"

      assert [%{entity: %{level: 22, faction: @voreth}} = boss] = alive(zone, creature)
      assert flat(boss.entity.position, at) < 40.0

      if step == 738, do: assert({:ok, _, _} = damage(zone, boss.entity.guid, exile, 1))
      assert {:ok, :killed, _} = damage(zone, boss.entity.guid, player, 2_000_000_000)
    end

    assert eventually(
             fn -> match?(%{@event => %{status: :success}}, public_events(zone)) end,
             10_000
           )

    # "Cool the Castle" is for the Dominion alone (Achievement 3954, prerequisite 18); the Exile is paid without it.
    fought = Process.get({:character, exile})

    assert_receive {:event, :public_event_finished,
                    %{character_id: ^fought, public_event_id: @event, tier: 1}},
                   10_000

    assert eventually(fn -> castle?(player) end, 10_000), "no achievement for who won it"
    Bezgelor.Events.flush()
    refute castle?(exile)

    # He stays a little, then only the camp's Toric is left, and the ruins are what they were.
    assert eventually(fn -> restored?(zone) end, 40_000), inspect(actions(zone) |> Enum.take(-30))
    assert length(alive(zone, Assault.toric())) == 1

    for line <- [
          264_962,
          263_729,
          263_730,
          264_228,
          265_005,
          267_638,
          267_642,
          273_624,
          274_344,
          278_042,
          279_169,
          279_170
        ],
        do:
          assert(
            recorded?(kept, {:say, {:spawned, :toric}, {:line, line}}),
            "Toric never said #{line}"
          )

    assert script_errors(zone) == []
  end

  # -- what can go wrong on the way --

  @tag timeout: 120_000
  test "Toric taken from the way comes back at the point he had reached, and his step ends" do
    pace(12.0)
    zone = started(tap(zone(), &somebody/1))
    assert eventually(fn -> walker(zone) != nil end, 5_000)
    Process.sleep(4_000)
    lost = walker(zone)
    take_away(zone, lost.entity.guid)
    pace(400.0)

    came_back = fn ->
      match?(%{}, walker(zone)) and walker(zone).entity.guid != lost.entity.guid
    end

    assert eventually(came_back, 12_000), "Toric did not come back"
    await_status(zone, 1434, :succeeded, 60_000)
    assert length(alive(zone, Assault.toric())) == 1
    assert script_errors(zone) == []
  end

  @tag timeout: 120_000
  test "steps finished faster than he walks: he catches up, and no step waits for good" do
    zone = started(tap(zone(), &somebody/1))
    up_to(zone, 1436)
    assert length(alive(zone, Assault.toric())) == 1
    await_status(zone, 1436, :succeeded, 60_000)
    assert script_errors(zone) == []
  end

  @tag timeout: 120_000
  test "the monument falls although its Destroyers are gone" do
    zone = started(tap(zone(), &somebody/1))
    up_to(zone, 723)

    for {_, d} <- Course.depots(),
        u <- all(zone, d.destroyer),
        do: take_away(zone, u.entity.guid)

    await_status(zone, 723, :succeeded, 60_000)
    assert script_errors(zone) == []
  end

  @tag timeout: 120_000
  test "a boss who is gone before he fell comes again" do
    zone = started(tap(zone(), &somebody/1))

    for {step, health} <- [{734, 34_961}, {738, 63_420}] do
      up_to(zone, step)
      creature = Course.bosses()[step].creature
      assert eventually(fn -> match?([_], alive(zone, creature)) end, 5_000)
      [boss] = alive(zone, creature)
      # (the client's own health for the creature, no tuning of ours)
      assert_in_delta boss.entity.max_health, health, 2
      take_away(zone, boss.entity.guid)

      assert eventually(fn -> match?([_], alive(zone, creature)) end, 12_000),
             "the boss of #{step} is gone for good"
    end

    assert script_errors(zone) == []
  end

  # -- the parts --

  test "a part goes from hand to depository: one at a time, no empty hand, and a minute later it is back" do
    zone = zone()
    player = somebody(zone)
    %{at: at, creature: creature} = Course.depots()[704]

    [one, two] =
      for dx <- [6.0, 9.0],
          do: spawn_unit(zone, @part, {elem(at, 0) + dx, elem(at, 1), elem(at, 2)})

    unit = fn guid -> Enum.find(all(zone, @part), &(&1.entity.guid == guid)) end

    # No depository is open: the part stays where it is.
    started(zone)
    refute_offered(zone, player, unit.(one))
    use_unit(zone, player, unit.(one))
    Process.sleep(3_000)
    assert empty_handed?(zone, player)

    up_to(zone, 704)
    [depot] = all(zone, creature)

    # An empty hand gives nothing.
    refute_offered(zone, player, depot)
    use_unit(zone, player, depot)
    Process.sleep(3_000)
    assert objective(zone, 704).count == 0

    takes_part(zone, player, unit.(one))
    # (longer than the zone's look at the auras: the part is still in hand)
    Process.sleep(1_000)
    assert has_part?(zone, player)
    refute_offered(zone, player, unit.(two))
    use_unit(zone, player, unit.(two))
    Process.sleep(3_000)

    assert MapSet.size(script_state(zone, "Event").parts) == 1,
           "a second part was taken with full hands"

    counts(zone, player, depot, 704, 1)
    assert eventually(fn -> empty_handed?(zone, player) end, 3_000)
    assert objective(zone, 704).count == 1
    refute_offered(zone, player, depot)

    trigger(zone, "Event", :on_timer, [{:part_back, player, one}, nil])
    assert MapSet.size(script_state(zone, "Event").parts) == 0
    assert script_errors(zone) == []
  end

  test "a part counts when it is handed in" do
    zone = zone()
    player = somebody(zone)
    [part | _] = parts_ready(zone, 1)
    [depot] = all(zone, Course.depots()[704].creature)

    # Parts and depositories are used by their cast: what else a player can do with them moves nothing.
    interact = fn unit ->
      for _ <- 1..3, do: Instance.entity_interact(zone, player, unit.entity.guid)
      _ = Instance.info(zone)
    end

    stand_at(zone, player, depot.entity.position)
    interact.(depot)
    interact.(part)
    assert objective(zone, 704).count == 0
    assert empty_handed?(zone, player)

    takes_part(zone, player, part)
    interact.(depot)
    assert objective(zone, 704).count == 0
    assert has_part?(zone, player), "the part went without being handed in"

    counts(zone, player, depot, 704, 1)
    assert eventually(fn -> empty_handed?(zone, player) end, 3_000)
    interact.(depot)
    assert objective(zone, 704).count == 1
    assert script_errors(zone) == []
  end

  # Opens the first depository with `n` parts beside it.
  defp parts_ready(zone, n) do
    {x, y, z} = Course.depots()[704].at
    for i <- 1..n, do: spawn_unit(zone, @part, {x + 3.0 + 3.0 * i, y, z})
    started(zone)
    up_to(zone, 704)
    all(zone, @part)
  end

  @tag timeout: 120_000
  test "who falls, leaves the game or walks out of the ruins has no part any more" do
    zone = zone()
    [falls, leaves, walks] = players = for _ <- 1..3, do: somebody(zone)

    for {player, part} <- Enum.zip(players, parts_ready(zone, 3)),
        do: takes_part(zone, player, part)

    trigger(zone, "Event", :on_death, [%{guid: falls}, nil])
    assert eventually(fn -> empty_handed?(zone, falls) end, 3_000)

    {:ok, _} = Instance.leave(zone, leaves)
    assert eventually(fn -> parts_held(leaves) == 0 end, 3_000)

    # Out of the ruins: no member any more.
    Instance.zone_entered(zone, walks, @auroria)
    assert eventually(fn -> empty_handed?(zone, walks) end, 12_000)

    assert eventually(fn -> MapSet.size(script_state(zone, "Event").carriers) == 0 end, 3_000)
    assert script_errors(zone) == []
  end

  @tag timeout: 120_000
  test "the end takes the parts back, and one left over goes when its owner comes in again" do
    zone = zone()
    player = somebody(zone)
    [part | _] = parts_ready(zone, 1)
    takes_part(zone, player, part)

    assert :ok = activity(zone, {:stop, @event, :failure})
    assert eventually(fn -> empty_handed?(zone, player) end, 3_000)

    # The server went down with a part in the bags.
    {:ok, _} = Instance.leave(zone, player)
    id = Process.get({:character, player})
    give_part(id)
    player = come(zone, id)
    assert eventually(fn -> parts_held(player) == 0 end, 3_000)
    assert script_errors(zone) == []
  end

  @tag timeout: 120_000
  test "a part needs a free slot, and one thrown away can be fetched again" do
    zone = zone()
    player = somebody(zone)
    id = Process.get({:character, player})
    [one, two] = parts_ready(zone, 2)

    fill_bags(Inventory.load(id))
    _ = collect_packets(200)
    use_unit(zone, player, one)
    await_packet(:server_item_error, 5_000)
    assert empty_handed?(zone, player)

    assert MapSet.size(script_state(zone, "Event").parts) == 0,
           "the part went although it was not taken"

    {:ok, _} = id |> Inventory.load() |> Inventory.remove_count(@filler, 1) |> Inventory.commit()
    takes_part(zone, player, one)

    throw_part_away(id)
    # (the aura holds only with the item, and the watch notes that the hands are empty)
    assert eventually(fn -> not carrying?(zone, player) end, 3_000)
    assert eventually(fn -> MapSet.size(script_state(zone, "Event").carriers) == 0 end, 8_000)
    takes_part(zone, player, two)
    assert script_errors(zone) == []
  end

  # The script by itself, in the ruins with one member `guid` whose bags cannot be read (no character is known).
  defp unread(guid, state) do
    zone_state = %{
      zone_id: @world,
      instance_id: 1,
      player_info: %{guid => %{auras: %{}}},
      entities: %{guid => %Entity{guid: guid, type: :player, name: "Carrier"}},
      zone_creatures: %{creatures: %{}},
      public_events: %PublicEvents{
        events: %{@event => %{objectives: %{}, members: %{guid => 1}}}
      }
    }

    ctx = &Context.new(zone_state, {:public_event, @event, Course}, nil, &1, nil, %{}, 0)
    {_actions, loaded} = Course.on_load(ctx.(nil))
    ctx.(Map.merge(loaded, state))
  end

  test "bags that cannot be read say nothing: the carrier stays one, and the part can be handed in" do
    guid = 0x2000_0001
    has = MapSet.new([guid])
    ctx = unread(guid, %{carriers: has, given: has})
    assert Context.item_count(ctx, guid, Course.part_item()) == :unknown

    {actions, state} = Course.on_timer(:watch, nil, ctx)
    assert state.carriers == has
    refute Enum.any?(actions, &match?({:take_item, _, _, _}, &1))

    depot = Course.depots()[704].creature
    assert Course.hands_in?(guid, depot, :activate, ctx)
    refute Course.hands_in?(guid, depot, :activate, unread(guid, %{}))
  end

  test "leaving and the end take from everybody who was given a part and may hold it still" do
    guid = 0x2000_0001
    taken = [{:remove_aura, guid, Course.carrying()}, {:take_item, guid, Course.part_item(), 1}]
    # (no carrier any more for the script, but the bags cannot be read)
    ctx = unread(guid, %{given: MapSet.new([guid])})

    {actions, _state} = Course.on_remove_from_map(%{guid: guid}, ctx)
    assert actions == taken
    assert taken -- Course.on_unload(ctx) == []

    # Who was never given one is not asked, and who has left gave theirs up then.
    assert {[], _state} = Course.on_remove_from_map(%{guid: guid}, unread(guid, %{}))
    gone = Course.on_unload(unread(guid, %{given: MapSet.new([guid + 1])}))
    refute Enum.any?(gone, &match?({:take_item, _, _, _}, &1))
  end

  # -- who takes part, and the end --

  @tag timeout: 120_000
  test "a player who comes in the middle is in it, and one player's presence ends a \"meet Toric\" step" do
    zone = started(tap(zone(), &somebody/1))
    up_to(zone, 731)
    assert running(zone).members == 1

    somebody(zone, marker(731), @kennels)
    assert eventually(fn -> running(zone).members == 2 end, 5_000)
    await_status(zone, 731, :succeeded, 5_000)
    assert script_errors(zone) == []
  end

  test "a friend who turned attacks nobody who left him alone, and fights who hits him" do
    zone = zone()
    passer_by = somebody(zone, {-598.0, -841.5, -656.0}, @kennels)
    fighter = somebody(zone, {-603.0, -841.5, -656.0}, @kennels)
    spawn_unit(zone, @gorgesh, {-600.0, -841.5, -656.0}, faction: @friend_to_all)
    started(zone)
    up_to(zone, 689)
    assert eventually(fn -> factions(zone, @gorgesh) == [@voreth] end, 3_000)

    threat = fn -> hd(all(zone, @gorgesh)).ai.threat_table end
    refute eventually(fn -> map_size(threat.()) > 0 end, 3_000), "Gorgesh attacked a passer-by"

    {:ok, _, _} = damage(zone, hd(all(zone, @gorgesh)).entity.guid, fighter, 10)
    assert eventually(fn -> Map.has_key?(threat.(), fighter) end, 3_000)
    refute Map.has_key?(threat.(), passer_by)
    assert script_errors(zone) == []
  end

  test "who did nothing for it is not paid" do
    Bezgelor.Events.TestHelpers.subscribe([:public_event_finished])
    zone = zone()
    passer_by = somebody(zone)
    fighter = somebody(zone)
    spawn_unit(zone, @gorgesh, {-600.0, -841.5, -656.0}, faction: @friend_to_all)
    started(zone)
    up_to(zone, 689)

    {:ok, _, _} = damage(zone, hd(all(zone, @gorgesh)).entity.guid, fighter, 10)
    assert running(zone).members == 2
    assert :ok = activity(zone, {:stop, @event, :success})
    paid = Process.get({:character, fighter})
    unpaid = Process.get({:character, passer_by})

    assert_receive {:event, :public_event_finished,
                    %{character_id: ^paid, public_event_id: @event}},
                   3_000

    refute_receive {:event, :public_event_finished, %{character_id: ^unpaid}}, 1_000
    assert script_errors(zone) == []
  end

  @tag timeout: 120_000
  test "who fights while Toric walks, or fetched a part that was never handed in, is paid" do
    Bezgelor.Events.TestHelpers.subscribe([:public_event_finished])
    zone = zone()
    fetches = somebody(zone)
    fights = somebody(zone)
    spawn_unit(zone, 30_386, {-600.0, -841.5, -656.0})
    [part | _] = parts_ready(zone, 1)
    takes_part(zone, fetches, part)

    # On the way to the Thrall Pit, no step asks for a kill any more or yet.
    pace(5.0)
    up_to(zone, 1436)
    {:ok, _, _} = damage(zone, hd(alive(zone, 30_386)).entity.guid, fights, 10)
    assert objective(zone, 1436).status == :active
    assert :ok = activity(zone, {:stop, @event, :success})

    # (neither has done anything that counts: no contribution, and still the medal the achievement asks for)
    for player <- [fetches, fights] do
      paid = Process.get({:character, player})

      assert_receive {:event, :public_event_finished,
                      %{character_id: ^paid, public_event_id: @event, tier: 1, contribution: 0}},
                     3_000
    end

    assert eventually(fn -> empty_handed?(zone, fetches) end, 3_000)
    assert script_errors(zone) == []
  end

  @tag timeout: 120_000
  test "who began it keeps it going, a passer-by does not" do
    zone = zone(definition: [idle_reset_ms: 1_000])
    passer_by = somebody(zone)
    player = somebody(zone)

    trigger(zone, "AssaultOnKelVoreth", :on_interaction_answer, [
      player,
      Assault.begin_assault(),
      :succeeded
    ])

    assert eventually(fn -> running(zone) != nil end, 3_000)
    Process.sleep(3_500)
    assert running(zone).members == 2, "it ended although who began it is there"

    # (Toric has walked to the first rally point by himself; nobody has met him there)
    await_status(zone, 1434, :succeeded)
    assert objective(zone, 703).status == :active

    {:ok, _} = Instance.leave(zone, player)

    assert eventually(fn -> running(zone) == nil end, 10_000),
           "a passer-by keeps the event going"

    # Nobody has to wait for an assault that everybody left before a step was done.
    trigger(zone, "AssaultOnKelVoreth", :on_interaction_answer, [
      passer_by,
      Assault.begin_assault(),
      :succeeded
    ])

    assert eventually(fn -> running(zone) != nil end, 3_000), "an abandoned start still holds it"

    assert script_errors(zone) == []
  end

  @tag timeout: 120_000
  test "one that everybody left after a step was done keeps its thirty minutes" do
    zone = zone(definition: [idle_reset_ms: 1_000])
    passer_by = somebody(zone)
    player = somebody(zone)
    yes = [Assault.begin_assault(), :succeeded]

    trigger(zone, "AssaultOnKelVoreth", :on_interaction_answer, [player | yes])
    assert eventually(fn -> running(zone) != nil end, 3_000)
    # (the player has met Toric at the Kennels)
    up_to(zone, 683)

    {:ok, _} = Instance.leave(zone, player)
    assert eventually(fn -> running(zone) == nil end, 10_000)

    _ = collect_packets(200)
    trigger(zone, "AssaultOnKelVoreth", :on_interaction_answer, [passer_by | yes])
    # (the player is told how long it is still)
    await_packet(:server_chat)
    assert running(zone) == nil
    assert script_errors(zone) == []
  end

  @tag timeout: 120_000
  test "when the last player has left it ends by itself, and the ruins are what they were" do
    zone = zone(definition: [idle_reset_ms: 1_000])
    player = somebody(zone)

    for {id, dx} <- [{@chain_base, 0.0}, {@gorgesh, 5.0}, {@lola, 9.0}],
        do: spawn_unit(zone, id, {-600.0 + dx, -841.5, -656.0}, faction: @friend_to_all)

    trigger(zone, "AssaultOnKelVoreth", :on_interaction_answer, [
      player,
      Assault.begin_assault(),
      :succeeded
    ])

    up_to(zone, 683)
    assert eventually(fn -> factions(zone, @chain_base) == [@voreth] end, 3_000)

    {:ok, _} = Instance.leave(zone, player)

    assert eventually(fn -> running(zone) == nil end, 10_000),
           "the event runs on with nobody in it"

    assert eventually(fn -> restored?(zone) end, 5_000)
    assert script(zone, "Event") == nil

    assert script_errors(zone) == []
  end

  @tag timeout: 600_000
  test "a lost assault leaves nothing behind, whatever step it stood at" do
    zone = zone()
    somebody(zone)

    for {id, dx} <- [{@chain_base, 0.0}, {@gorgesh, 5.0}, {@lola, 9.0}],
        do: spawn_unit(zone, id, {-600.0 + dx, -841.5, -656.0}, faction: @friend_to_all)

    for step <- [1434, 683, 689, 704, 723, 733, 734, 738] do
      started(zone)
      up_to(zone, step)
      assert :ok = activity(zone, {:stop, @event, :failure})

      assert eventually(fn -> restored?(zone) end, 5_000),
             "something is left of the assault lost at #{step}"

      assert eventually(fn -> running(zone) == nil and script(zone, "Event") == nil end, 90_000)
    end

    assert script_errors(zone) == []
  end
end
