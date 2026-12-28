defmodule BezgelorWorld.LiveEvents.WinterfestBatteriesTest.Relay do
  @moduledoc false
  # (a test's hand: `trigger(zone, "Relay", :on_signal, [action])` runs that public event action)
  use BezgelorWorld.Script

  @impl true
  def on_signal(:do, action, _ctx), do: [action]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.WinterfestBatteriesTest.SweepOnly do
  @moduledoc false
  # The station's script without its arrival grant: every hook is the station's own, except
  # on_add_to_map, so a boost can only come from the sweep (on_timer).
  use BezgelorWorld.Script

  alias BezgelorWorld.Scripts.Winterfest.Batteries

  @impl true
  def on_load(ctx), do: Batteries.on_load(ctx)

  @impl true
  def on_public_event_objective(event, objective, status, count, ctx),
    do: Batteries.on_public_event_objective(event, objective, status, count, ctx)

  @impl true
  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_timer(name, data, ctx), do: Batteries.on_timer(name, data, ctx)

  @impl true
  def on_public_event_finish(event, result, ctx),
    do: Batteries.on_public_event_finish(event, result, ctx)
end

defmodule BezgelorWorld.LiveEvents.WinterfestBatteriesTest do
  @moduledoc """
  BATTERIES NOT INCLUDED in a real zone instance (`BezgelorWorld.ScriptCase`): the toy store's station
  of the SuperMall's public event 679, world 3094.

  The 22 Disenergized Toybots (Creature2 68226) stand in the store, disenergized. The station's beam
  (Spell4 80344, the client's Recharging Beam) is on the members' tracker while 4581 is active, and
  its own caster prerequisite asks for the client's "Battery Boost" (Spell4 80343), which the store's
  Battery Boost units cast as something else: the station gives it for as long as the station runs. A
  beam that reaches a toybot credits 4581 and plays the client's own recharged spell (77311) on the
  toybot the station marks; with the 22nd toybot the station succeeds, its countdown (4509)
  succeeding with it (`succeed_with`), the client's "Toybots Start Knockdown" (77731) playing and the
  boost going.

  The station's data is `BezgelorWorld.WinterfestStations`'s, its objectives' lines are the run's own
  (the definition is read through `Definitions`), and the toybots' places are the run's instance
  document's; the test checks the data and the zone.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it.
  setup do
    BezgelorWorld.SuperMallOpen.open()
    original = BezgelorWorld.OpenStation.open([4562])
    on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)
    :ok
  end

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.WinterfestStations

  @event 679
  @station 4581
  @timer 4509
  @toybot 68_226
  # The client's Recharging Beam, its caster's Battery Boost, and the two visuals of a recharge.
  @beam 80_344
  @boost 80_343
  @recharged 77_311
  @knockdown 77_731
  @sweep :boost_sweep
  @mall 3094

  # The station's own lines of the run, opened by the event's start.
  defp definition do
    [d] =
      Definitions.parse(%{
        "events" => [
          %{
            "id" => @event,
            "start" => %{"kind" => "script"},
            "anchor" => [199.667, -862.932, 123.89],
            "radius" => 60,
            "sequence" => [[@station]],
            "alongside" => %{"#{@station}" => [@timer]},
            "succeed_with" => %{"#{@station}" => [@timer]},
            "may_fail" => [@timer],
            "not_required" => [@timer],
            "abilities" => %{"#{@station}" => %{"spell4_id" => @beam, "creatures" => [@toybot]}}
          }
        ]
      })
      |> Map.values()

    d
  end

  defp zone(station_script \\ BezgelorWorld.Scripts.Winterfest.Batteries) do
    start_zone(
      world_id: @mall,
      instance_id: 4_401 + System.unique_integer([:positive]),
      public_events: [definition()],
      scripts: [
        {:map, [@mall], station_script, nil},
        {:map, :all, BezgelorWorld.LiveEvents.WinterfestBatteriesTest.Relay, nil}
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

  defp spell_start_id(data) do
    {:ok, _cast, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
    spell4_id
  end

  defp shortcut(data) do
    r = PacketReader.new(data)
    {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
    {:ok, reason, r} = PacketReader.read_bits(r, 3)
    {:ok, source_id, r} = PacketReader.read_uint32(r)
    {:ok, add, _} = PacketReader.read_bits(r, 1)
    {spell4_id, reason, source_id, add == 1}
  end

  defp toybots(zone) do
    {x, y, z} = WinterfestStations.center(:batteries)
    creatures_of(zone, @toybot, {x, y, z}, 60.0)
  end

  defp has_aura?(%{auras: auras}, spell4_id) when is_list(auras) do
    Enum.any?(auras, &(Map.get(&1, :spell4_id) == spell4_id))
  end

  defp has_aura?(%{auras: auras}, spell4_id) when is_map(auras) do
    Enum.any?(auras, fn {_key, aura} -> Map.get(aura, :spell4_id) == spell4_id end)
  end

  defp has_aura?(_state, _spell4_id), do: false

  # A connection that has the store's toybots in view, so the packets about them reach the test (a
  # packet about one unit goes to the players that have it, `Zone.PlayerViews`).
  defp watching(zone) do
    conn = connection()

    for toybot <- toybots(zone), do: BezgelorWorld.CreatureViewers.add(toybot.entity.guid, conn)

    conn
  end

  # The station opens and gives its boost: the event started, the beam on the tracker.
  defp open(zone, player) do
    assert :ok = activity(zone, {:start, @event, :gm})
    await_packet(:server_public_event_start, 3_000)

    assert {@beam, 3, @station, true} =
             shortcut(await_packet(:server_quest_spell_shortcut, 3_000))

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @station)) end, 3_000)
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @timer)) end, 3_000)

    gave_boost? =
      eventually(fn -> has_aura?(Instance.spell_state(zone, player), @boost) end, 3_000)

    if not gave_boost?, do: flunk("the station did not give the beam's boost")
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}) do
    :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
  end

  test "the toy store places its 22 toybots, and the station's data names the client's spells" do
    placed = toybots(zone())

    # The run's document places 23 Disenergized Toybots in the store, one more than 4581 counts (the
    # objective's count is the client's 22): the station's data keeps the count the objective needs.
    assert length(placed) == WinterfestStations.station(:batteries).placed
    assert WinterfestStations.station(:batteries).placed >= 22
    assert WinterfestStations.station(:batteries).toybots == 22

    data = WinterfestStations.station(:batteries)
    assert data.recharge_spell == @beam
    assert data.recharged_spell == @recharged
    assert data.knockdown_spell == @knockdown

    for id <- WinterfestStations.creature_ids(:batteries) do
      assert {:ok, _} = BezgelorData.get_creature(id), "Creature2 #{id}"
    end
  end

  test "the station gives the beam's boost, and a beam at a toybot credits 4581 with its recharged look" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:batteries)
    player = enter(zone, watching(zone), position: {x, y, z}, health: 10_000_000)
    open(zone, player)

    # The toybot nearest the member: the beam's own reach is Spell4 80344's 15 m, and the store's
    # toybots stand up to 25 m from its centre.
    [first | _] = Enum.sort_by(toybots(zone), &distance(&1.entity.position, {x, y, z}))
    assert distance(first.entity.position, {x, y, z}) <= 15.0

    Instance.cast_objective_ability(zone, player, %{
      spell4_id: @beam,
      target_id: first.entity.guid,
      client_cast_id: 7
    })

    # The client's own cast of the beam, and then the recharged look on the toybot it reached.
    await_spell_start(@beam, 3_000)
    assert eventually(fn -> match?(%{count: 1}, objective(zone, @station)) end, 4_000)
    await_spell_start(@recharged, 3_000)

    assert script_errors(zone) == []
  end

  test "the 22nd toybot wins the station: the countdown succeeds with it, the knockdown plays, the boost goes" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:batteries)
    player = enter(zone, watching(zone), position: {x, y, z}, health: 10_000_000)
    open(zone, player)

    # The store's toybots recharged (the ability's own credit is counted one cast at a time).
    assert :ok = activity(zone, {:advance, @event, @station, 22})

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 4_000),
           "the station did not succeed: #{inspect(objective(zone, @station))}"

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @timer)) end, 4_000),
           "succeed_with: the countdown did not succeed with the station"

    # The client's "Toybots Start Knockdown" plays on the store, and the beam leaves the tracker with
    # the ability (`abilities`: 4581 is done).
    packets = collect_packets(2_000)

    assert Enum.any?(
             packets,
             fn {op, data} -> op == :server_spell_start and spell_start_id(data) == @knockdown end
           ),
           "the client's Toybots Start Knockdown was not cast: #{inspect(Enum.map(packets, &elem(&1, 0)))}"

    assert Enum.any?(
             packets,
             fn
               {:server_quest_spell_shortcut, data} ->
                 shortcut(data) == {@beam, 3, @station, false}

               _ ->
                 false
             end
           ),
           "the beam was not taken off the tracker"

    assert eventually(fn -> not has_aura?(Instance.spell_state(zone, player), @boost) end, 3_000)

    assert script_errors(zone) == []
  end

  test "the countdown running out ends the station without a win: the boost goes and the run moves on" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:batteries)
    player = enter(zone, watching(zone), position: {x, y, z}, health: 10_000_000)
    open(zone, player)

    # The 250 s countdown running out (the client's own failure time), without waiting for it: the
    # station's script hears 4509 fail. The time goal failing is what makes the station not won (the
    # run's `time_goals`), and the step ends so the run moves on, as the Chain Store's does.
    assert :ok = trigger(zone, "Relay", :on_signal, [:do, {:public_event, :fail, @event, @timer}])
    assert eventually(fn -> match?(%{status: :failed}, objective(zone, @timer)) end, 3_000)

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 4_000),
           "the countdown ran out and the station did not end: #{inspect(objective(zone, @station))}"

    assert eventually(fn -> not has_aura?(Instance.spell_state(zone, player), @boost) end, 4_000)

    assert script_errors(zone) == []
  end

  test "a member who joins while the station runs gets the beam's boost" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:batteries)
    player = enter(zone, watching(zone), position: {x, y, z}, health: 10_000_000)
    open(zone, player)

    # Hold the station's sweep, so the only way the late member can get the boost within a second
    # is the grant on arrival.
    hold_timers(zone, script(zone, "Batteries").id)

    late = enter(zone, watching(zone), id: 7_702, position: {x, y, z}, health: 10_000_000)

    assert eventually(fn -> has_aura?(Instance.spell_state(zone, late), @boost) end, 1_000),
           "late member 7702 joined the running station and got no boost within 1 s (the sweep is held)"

    assert script_errors(zone) == []
  end

  test "the sweep alone gives a member revived during the station the boost, within its period" do
    zone = zone(BezgelorWorld.LiveEvents.WinterfestBatteriesTest.SweepOnly)
    {x, y, z} = WinterfestStations.center(:batteries)
    player = enter(zone, watching(zone), position: {x, y, z}, health: 10_000_000)
    Instance.death_admin(zone, player, :kill)

    assert :ok = activity(zone, {:start, @event, :gm})
    await_packet(:server_public_event_start, 3_000)
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @station)) end, 3_000)

    # No arrival grant in this script: the revived member can only get the boost from the sweep.
    Instance.death_admin(zone, player, :revive)

    assert eventually(fn -> has_aura?(Instance.spell_state(zone, player), @boost) end, 3_000),
           "the sweep gave the revived member no boost within 3 s (no arrival grant in this script)"

    assert script_errors(zone) == []
  end

  test "a member who is dead when the station opens gets the boost once alive again" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:batteries)
    player = enter(zone, watching(zone), position: {x, y, z}, health: 10_000_000)
    Instance.death_admin(zone, player, :kill)

    assert :ok = activity(zone, {:start, @event, :gm})
    await_packet(:server_public_event_start, 3_000)
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @station)) end, 3_000)

    Instance.death_admin(zone, player, :revive)

    assert eventually(fn -> has_aura?(Instance.spell_state(zone, player), @boost) end, 5_000),
           "a member revived while the station ran got no boost"

    assert script_errors(zone) == []
  end

  test "a member who leaves the store does not stop it: the station goes on for the others" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:batteries)
    player = enter(zone, watching(zone), position: {x, y, z}, health: 10_000_000)
    open(zone, player)

    Instance.leave(zone, player)
    assert :ok = activity(zone, {:advance, @event, @station, 22})

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 4_000),
           "the station did not end after its member left: #{inspect(objective(zone, @station))}"

    assert script_errors(zone) == []
  end

  defp timer_actions(zone),
    do: for({_name, {:timer, _, _} = action} <- actions(zone), do: action)

  test "the run's finish takes the boost off every member and cancels the sweep, with no stop and no restart" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:batteries)
    player = enter(zone, watching(zone), position: {x, y, z}, health: 10_000_000)
    open(zone, player)

    assert :ok = trigger(zone, "Batteries", :on_public_event_finish, [@event, :success])

    assert eventually(fn -> not has_aura?(Instance.spell_state(zone, player), @boost) end, 2_000),
           "the run's finish left the boost on a member"

    cancelled? =
      Enum.any?(actions(zone), fn
        {_, {:cancel_timer, @sweep}} -> true
        _ -> false
      end)

    assert cancelled?, "the run's finish did not cancel the boost sweep"

    refute script_state(zone, "Batteries").open?,
           "the store still counts as open after the finish"

    assert script_errors(zone) == []
  end

  test "a second open of the station arms no second boost sweep" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:batteries)
    player = enter(zone, watching(zone), position: {x, y, z}, health: 10_000_000)
    open(zone, player)

    # Hold the station's own sweep so only the re-open's timers show in the log.
    hold_timers(zone, script(zone, "Batteries").id)
    before = length(timer_actions(zone))

    assert :ok =
             trigger(zone, "Batteries", :on_public_event_objective, [@event, @station, :active, 0])

    assert length(timer_actions(zone)) == before,
           "a second open armed a second sweep: #{inspect(timer_actions(zone))}"

    assert script_errors(zone) == []
  end

  test "a second run in the same zone starts clean: the boost goes at the finish, the count is 0 again, the toybots stay" do
    zone = zone()
    {x, y, z} = WinterfestStations.center(:batteries)
    player = enter(zone, watching(zone), position: {x, y, z}, health: 10_000_000)
    open(zone, player)

    assert :ok = activity(zone, {:advance, @event, @station, 22})

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 4_000)

    assert :ok = activity(zone, {:stop, @event, :success})
    assert :ok = trigger(zone, "Batteries", :on_public_event_finish, [@event, :success])

    assert eventually(fn -> not has_aura?(Instance.spell_state(zone, player), @boost) end, 3_000),
           "the boost outlived the first run"

    assert length(toybots(zone)) == WinterfestStations.station(:batteries).placed

    open(zone, player)
    assert match?(%{count: 0}, objective(zone, @station)), "the second run began counted"

    assert :ok = activity(zone, {:advance, @event, @station, 22})

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @station)) end, 4_000),
           "the second run did not win: #{inspect(objective(zone, @station))}"

    assert script_errors(zone) == []
  end
end
