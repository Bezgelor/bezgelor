defmodule BezgelorWorld.LiveEvents.WinterfestChainStoreTest.Relay do
  @moduledoc false
  # (a test's hand: `trigger(zone, "Relay", :on_signal, [action])` runs that public event action)
  use BezgelorWorld.Script

  @impl true
  def on_signal(:do, action, _ctx), do: [action]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.WinterfestChainStoreTest do
  @moduledoc """
  CHAIN STORE in a real zone instance (`BezgelorWorld.ScriptCase`): the SuperMall's public event
  679, world 3094.

  Retail: a room with swinging chains and patrolling chain bots; the player collects fourteen
  trinkets without being hit. The store's goal is 4479 (14 trinkets), its three-minute goal 4539
  runs beside it, and 4540 ("Don't get hit by a Chain Anchor or a Protostar Chainbot") is an
  optional objective beside the goal, whose points a catch costs.

  The trinkets (68214), the anchors (68245) and the bots (68150) are the client's units, placed by
  the mall's instance document. Their places, the sweep's reach and period, the faction and the
  rules a catch and a time-out play are designed (`BezgelorWorld.Scripts.Winterfest.ChainStore`,
  `docs/design/designed-values.md`, "The Winterfest Chain Store").
  """
  use BezgelorWorld.ScriptCase, async: false

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it.
  setup do
    BezgelorWorld.SuperMallOpen.open()
    original = BezgelorWorld.OpenStation.open([4615])
    on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)
    :ok
  end

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @event 679
  @station 4479
  @timer 4539
  @lose_rule 4540
  @mall 3094
  @trinket 68_214
  @anchor 68_245
  @chainbot 68_150
  @anchor_spell 77_322
  @chainbot_spell 77_324
  @center {434.739, -885.248, 496.667}
  @friendly 219
  # (an earlier step of the run: the store's step is not yet its turn while it is active)
  @before 4388
  # The station's group in the run: its gather step, then the store's goal.
  @gather 4615

  # The run's lines for the store, as the definition will carry them (the store's own goal, its
  # optional lose rule and its three-minute goal; the goal is not may_fail, a catch fails 4540 only).
  defp definition(sequence \\ [[@station]], run \\ nil) do
    event = %{
      "id" => @event,
      "start" => %{"kind" => "script"},
      "anchor" => [434.739, -885.248, 496.667],
      "radius" => 200,
      "sequence" => sequence,
      "alongside" => %{"#{@station}" => [@timer, @lose_rule]},
      "succeed_with" => %{"#{@station}" => [@timer]},
      "may_fail" => [@timer, @lose_rule],
      "not_required" => [@timer, @lose_rule],
      "credit" => %{"#{@station}" => %{"activate" => [@trinket]}}
    }

    [d] =
      Definitions.parse(%{
        "events" => [if(run, do: Map.put(event, "run", run), else: event)]
      })
      |> Map.values()

    d
  end

  defp zone(sequence \\ [[@station]], run \\ nil) do
    start_zone(
      world_id: @mall,
      instance_id: 4_502 + System.unique_integer([:positive]),
      public_events: [definition(sequence, run)],
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.ChainStore, nil},
        {:map, :all, BezgelorWorld.LiveEvents.WinterfestChainStoreTest.Relay, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp objective(zone, id) do
    public_events(zone)
    |> Map.get(@event, %{objective_states: []})
    |> Map.get(:objective_states, [])
    |> Enum.find(&(&1.id == id))
  end

  defp trinkets(zone), do: creatures_of(zone, @trinket, @center, 60.0)

  defp at_the_store(zone),
    do: enter(zone, connection(), position: @center, health: 10_000_000)

  defp open(zone) do
    assert :ok = activity(zone, {:start, @event, :gm})

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @station)) end, 4_000),
           "the station did not open: #{inspect(objective(zone, @station))}"

    # The chains and the bots sweep from the moment the store opens.
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @timer)) end, 4_000)
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @lose_rule)) end, 4_000)
  end

  # The trinkets are used one at a time, each from where the player stands by it: a cast takes its
  # time, a second cast cannot start while the first is under way, and the client offers a trinket
  # within 5 m. Each use must count before the next starts.
  defp collect(zone, player, trinkets) do
    for {trinket, n} <- Enum.with_index(trinkets, 1) do
      Instance.player_moved(zone, player, trinket.entity.position, {0.0, 0.0, 0.0})
      Instance.activate_unit(zone, player, trinket.entity.guid, :cast)

      assert eventually(fn -> match?(%{count: ^n}, objective(zone, @station)) end, 5_000),
             "trinket #{n} did not count: #{inspect(objective(zone, @station))}"
    end
  end

  # The player stands on `position` again, so the sweep reaches them.
  defp stand_at(zone, player, position),
    do: Instance.player_moved(zone, player, position, {0.0, 0.0, 0.0})

  defp anchor(zone) do
    [anchor | _] = creatures_of(zone, @anchor, @center, 60.0)
    anchor
  end

  defp bots(zone), do: creatures_of(zone, @chainbot, @center, 60.0)

  test "the mall's document places the store's units: 14 trinkets, 3 anchors and 2 bots, all on the friendly faction" do
    spawns = Instances.spawns(Instances.for_world(@mall), :normal)
    placed = Enum.frequencies_by(spawns, & &1.creature_id)

    assert placed[@trinket] == 14
    assert placed[@anchor] == 3
    assert placed[@chainbot] == 2

    for spawn <- spawns, spawn.creature_id in [@trinket, @anchor, @chainbot] do
      assert spawn.faction1 == @friendly and spawn.faction2 == @friendly
    end

    for id <- [@trinket, @anchor, @chainbot] do
      assert {:ok, _} = BezgelorData.get_creature(id),
             "Creature2 #{id} is not in the client's table"
    end

    zone = zone()
    assert length(trinkets(zone)) == 14
    assert length(creatures_of(zone, @anchor, @center, 60.0)) == 3
    assert length(bots(zone)) == 2
  end

  test "fourteen trinkets are the store, and its three-minute goal succeeds with it" do
    zone = zone()
    player = at_the_store(zone)
    open(zone)

    collect(zone, player, trinkets(zone))

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 5_000),
           "the fourteen trinkets did not win the store: #{inspect(objective(zone, @station))}"

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @timer)) end, 3_000),
           "succeed_with: the three-minute goal did not succeed with the store"

    assert script_errors(zone) == []
  end

  test "a timed-out store is not recorded as won: its station's time goal is found through the real definition" do
    # The run's station: the gather, then the store. The engine finds a station by its first step
    # (`Run.station_id/2`) and checks the time goal under that id (`station_timed_out?`), so the
    # goal of a store that ran out is found only when `run.time_goals` is keyed by the gather.
    group = [[@gather], [@station]]
    d = definition(group, %{"stations" => [group], "time_goals" => %{"#{@gather}" => @timer}})

    station = Run.station_won(d, @station)
    assert station == @gather, "the store's station is #{inspect(station)}, not its first step"

    assert Run.time_goal(d, station) == @timer,
           "the store's station has no time goal: a timed-out store would be recorded as won"
  end

  test "a trinket used before the store's step opens does not open it, by either use" do
    # The run's earlier step is still active: the store's step is not yet its turn.
    zone = zone([[@before], [@station]])
    player = at_the_store(zone)
    assert :ok = activity(zone, {:start, @event, :gm})

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @before)) end, 4_000)

    for {trinket, n} <- Enum.with_index(Enum.take(trinkets(zone), 6)) do
      mode = if rem(n, 2) == 0, do: :plain, else: :cast
      Instance.player_moved(zone, player, trinket.entity.position, {0.0, 0.0, 0.0})
      Instance.activate_unit(zone, player, trinket.entity.guid, mode)
    end

    collect_packets_for(500)

    refute match?(%{status: :active}, objective(zone, @station)),
           "a trinket used before the store's step opened it: #{inspect(objective(zone, @station))}"
  end

  test "once the store is open, a plain use of a trinket counts nothing; its collect cast counts" do
    zone = zone()
    player = at_the_store(zone)
    open(zone)
    [first | _] = trinkets(zone)

    Instance.player_moved(zone, player, first.entity.position, {0.0, 0.0, 0.0})
    Instance.activate_unit(zone, player, first.entity.guid, :plain)
    collect_packets_for(500)
    assert %{count: 0} = objective(zone, @station)

    collect(zone, player, [first])
  end

  test "a chain catches a member standing by an anchor: 4540 fails, the store goes on" do
    zone = zone()
    player = enter(zone, connection(), position: anchor(zone).entity.position, health: 10_000_000)
    open(zone)

    # Two trinkets collected before the catch: the store's attempt is under way.
    [first, second | _] = trinkets(zone)
    collect(zone, player, [first, second])
    stand_at(zone, player, anchor(zone).entity.position)

    assert :ok = trigger(zone, "ChainStore", :on_timer, [:chain_sweep, nil])

    assert eventually(fn -> match?(%{status: :failed}, objective(zone, @lose_rule)) end, 5_000),
           "the chain did not catch the player: #{inspect(objective(zone, @lose_rule))}"

    # The caught member carries the client's Chained spell of what caught them: the anchor's, or a
    # bot's if one of the patrolling bots came within reach first.
    await_spell_start([@anchor_spell, @chainbot_spell], 2_000)

    # A catch costs the lose rule's points only: the store is not lost, its goal stays open and
    # its count stays where it was.
    collect_packets_for(500)
    assert %{status: :active, count: 2} = objective(zone, @station)
    assert %{caught?: true} = script_state(zone, "ChainStore")
    assert script_errors(zone) == []
  end

  test "a member outside the chain's reach is not caught: the sweep passes them by" do
    zone = zone()
    # Fifty metres from the store's anchors and bots: well outside the 3.5 m reach.
    {x, y, z} = @center
    _player = enter(zone, connection(), position: {x + 50.0, y, z}, health: 10_000_000)
    open(zone)

    assert :ok = trigger(zone, "ChainStore", :on_timer, [:chain_sweep, nil])
    collect_packets_for(500)

    assert %{caught?: false} = script_state(zone, "ChainStore")
    refute match?(%{status: :failed}, objective(zone, @lose_rule))
    assert script_errors(zone) == []
  end

  test "a caught store is still won: the other twelve trinkets win it after a catch" do
    zone = zone()
    player = enter(zone, connection(), position: anchor(zone).entity.position, health: 10_000_000)
    open(zone)
    assert :ok = trigger(zone, "ChainStore", :on_timer, [:chain_sweep, nil])
    assert eventually(fn -> match?(%{status: :failed}, objective(zone, @lose_rule)) end, 5_000)

    collect(zone, player, trinkets(zone))

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 5_000),
           "the store was not won after a catch: #{inspect(objective(zone, @station))}"

    assert script_errors(zone) == []
  end

  test "the sweep runs one timer after a catch: about one sweep per period, not two" do
    zone = zone()

    _player =
      enter(zone, connection(), position: anchor(zone).entity.position, health: 10_000_000)

    open(zone)
    assert :ok = trigger(zone, "ChainStore", :on_timer, [:chain_sweep, nil])
    assert eventually(fn -> match?(%{status: :failed}, objective(zone, @lose_rule)) end, 5_000)

    before = script_state(zone, "ChainStore").sweeps
    collect_packets_for(4_500)
    sweeps = script_state(zone, "ChainStore").sweeps - before

    # Two sweeps every period (two timers) would walk the room about four or five times here.
    assert sweeps in 1..3, "the sweep ran #{sweeps} times in 4.5 s (a 2 s period)"
  end

  test "a member killed in the store is not caught by its sweep" do
    zone = zone()
    player = enter(zone, connection(), position: anchor(zone).entity.position, health: 10_000_000)
    open(zone)

    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    assert :ok = trigger(zone, "ChainStore", :on_timer, [:chain_sweep, nil])
    collect_packets_for(500)

    assert %{status: :active} = objective(zone, @lose_rule)
    assert script_errors(zone) == []
  end

  test "a member who joins the store after it opened is caught by a sweep" do
    zone = zone()
    open(zone)

    _late = enter(zone, connection(), position: anchor(zone).entity.position, health: 10_000_000)
    assert :ok = trigger(zone, "ChainStore", :on_timer, [:chain_sweep, nil])

    assert eventually(fn -> match?(%{status: :failed}, objective(zone, @lose_rule)) end, 5_000),
           "a late member was not caught"

    assert %{status: :active} = objective(zone, @station)
  end

  test "a member who leaves is no longer swept, and the others still win the store" do
    zone = zone()
    leaver = enter(zone, connection(), position: anchor(zone).entity.position, health: 10_000_000)
    open(zone)
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, leaver)

    assert :ok = trigger(zone, "ChainStore", :on_timer, [:chain_sweep, nil])
    collect_packets_for(500)
    assert %{status: :active} = objective(zone, @lose_rule)

    stayer = at_the_store(zone)
    collect(zone, stayer, trinkets(zone))

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 5_000),
           "the store was not won by the members who stayed"

    assert script_errors(zone) == []
  end

  test "out of time: the three-minute goal running out moves the run on, and the store is not won" do
    zone = zone()
    player = at_the_store(zone)
    open(zone)

    [first, second | _] = trinkets(zone)
    collect(zone, player, [first, second])

    assert :ok = trigger(zone, "Relay", :on_signal, [:do, {:public_event, :fail, @event, @timer}])
    assert eventually(fn -> match?(%{status: :failed}, objective(zone, @timer)) end, 3_000)

    # The store's count is met for the run: the run moves on. It is not won (2 of 14 trinkets).
    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 3_000),
           "the store did not move the run on: #{inspect(objective(zone, @station))}"

    assert %{count: 2} = objective(zone, @station)
    assert script_errors(zone) == []
  end

  test "the chain bots stand down when the store is won: each is left on a one-point patrol" do
    zone = zone()
    player = at_the_store(zone)
    open(zone)
    collect(zone, player, trinkets(zone))

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 5_000)

    assert eventually(
             fn ->
               bots(zone) != [] and Enum.all?(bots(zone), &(length(&1.ai.patrol_waypoints) <= 1))
             end,
             3_000
           ),
           "a chain bot still walks its square after the store is won"
  end

  test "a second run in the same instance starts clean: the bots walk their rounds again" do
    zone = zone()
    player = at_the_store(zone)
    open(zone)
    collect(zone, player, trinkets(zone))
    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 5_000)

    assert :ok = activity(zone, {:stop, @event, :gm})
    assert :ok = activity(zone, {:start, @event, :gm})

    assert eventually(
             fn ->
               bots(zone) != [] and Enum.all?(bots(zone), &(length(&1.ai.patrol_waypoints) == 4))
             end,
             4_000
           ),
           "the second run's bots did not walk their rounds"

    assert %{caught?: false} = script_state(zone, "ChainStore")
  end

  test "a chain bot's catch plays the client's bot spell, and the store stays open" do
    zone = zone()
    bot = hd(bots(zone))

    _player = enter(zone, connection(), position: bot.entity.position, health: 10_000_000)
    open(zone)
    assert :ok = trigger(zone, "ChainStore", :on_timer, [:chain_sweep, nil])

    assert eventually(fn -> match?(%{status: :failed}, objective(zone, @lose_rule)) end, 5_000),
           "the bot did not catch the player: #{inspect(objective(zone, @lose_rule))}"

    await_spell_start(@chainbot_spell, 2_000)

    collect_packets_for(500)
    assert %{status: :active} = objective(zone, @station)
    assert script_errors(zone) == []
  end
end
