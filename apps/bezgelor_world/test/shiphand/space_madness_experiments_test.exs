defmodule BezgelorWorld.Shiphand.SpaceMadnessExperimentsTest do
  @moduledoc """
  Space Madness on veteran: the escaped experiments of the lab. During each of the lab's first three waves one stands in the
  lab and its objective is open (4709 to 4711, Creature2 69899 to 69901); a player who uses it collects it, and the three
  together are "Collect escaped Experiments from the stages of madness" (4712). On normal there are none, and the medal of a
  run is the same with and without them.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Scripts.SpaceMadness

  @event 390
  @all 4712
  @slank 69_899
  @rockmite 69_900
  @downgrazer 69_901

  # The lab's first three waves on veteran (46131 has no veteran row).
  @waves [[46_131, 69_206], [69_207, 69_214], [69_209, 69_208]]

  # The nightmares of the observation deck, normal and veteran: the same creatures as the lab's first waves.
  @deck [46_131, 46_720, 46_721, 69_206, 69_207]

  defp zone(difficulty),
    do:
      start_zone(
        scripts: [
          {:map, :all, SpaceMadness, nil},
          {:public_event, [@event], SpaceMadness.Event, nil}
        ],
        instance: %{kind: :expedition, owner: nil, difficulty: difficulty, defeated: []}
      )

  # The run up to the lab's waves (1662 opens); the earlier steps are advanced (not what is tested here).
  defp to_the_lab(difficulty) do
    zone = zone(difficulty)
    player = enter_sturdy(zone, connection(), position: wl(37_466), id: 7_701)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)

    for id <- [1579, 1588], do: advance(zone, @event, id)
    move(zone, player, wl(37_702))
    await_status(zone, @event, 1602, :succeeded)
    await_status(zone, @event, 1590, :active)
    advance(zone, @event, 1589)

    assert eventually(
             fn -> @deck |> Enum.map(&alive_of(zone, &1)) |> Enum.sum() == 8 end,
             10_000
           )

    advance(zone, @event, 1590, 8)
    kill_all(zone, @deck)
    await_status(zone, @event, 1591, :active)
    move(zone, player, wl(37_621))
    await_status(zone, @event, 1591, :succeeded)
    advance(zone, @event, 1592)
    await_status(zone, @event, 1656, :active)
    advance(zone, @event, 1656)
    await_status(zone, @event, 1662, :active)
    {zone, player}
  end

  # Goes to the experiment and uses it as the client does (ClientActivateUnitCast). The waves fight meanwhile, so a cast that
  # one of them stops is pressed again.
  defp collect(zone, player, creature_id, objective, tries \\ 4) do
    [unit | _] = creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0)
    move(zone, player, unit.entity.position)
    Process.sleep(200)
    Instance.activate_unit(zone, player, unit.entity.guid, :cast, tries)

    cond do
      eventually(
        fn -> match?(%{status: :succeeded}, objective(zone, @event, objective)) end,
        3_000
      ) ->
        :ok

      tries > 1 ->
        collect(zone, player, creature_id, objective, tries - 1)

      true ->
        flunk("#{creature_id} was not collected: #{inspect(objective(zone, @event, objective))}")
    end
  end

  # Brings the lab's wave in and kills it, and waits until it is counted.
  defp clear_wave(zone, creature_ids, n) do
    look = fn -> trigger(zone, "SpaceMadness", :on_timer, [{:holdout, "lab"}, nil]) end

    assert eventually(
             fn ->
               look.()
               Enum.all?(creature_ids, &(alive_of(zone, &1) > 0))
             end,
             20_000
           ),
           "wave #{n} did not come"

    kill_all(zone, creature_ids)

    assert eventually(
             fn ->
               look.()
               objective(zone, @event, 1662).count == n
             end,
             10_000
           ),
           "wave #{n} was not counted"
  end

  test "on veteran each of the first three stages has its experiment, and using it collects it" do
    {zone, player} = to_the_lab(1)
    [first, second, third] = @waves

    # The first stage: the Slank alone.
    await_status(zone, @event, 4709, :active)
    assert %{status: :active, count: 0} = objective(zone, @event, @all)
    assert %{status: :inactive} = objective(zone, @event, 4710)
    assert eventually(fn -> alive_of(zone, @slank) == 1 end, 5_000)
    assert alive_of(zone, @rockmite) == 0

    collect(zone, player, @slank, 4709)
    assert %{status: :active, count: 1} = objective(zone, @event, @all)

    assert eventually(fn -> alive_of(zone, @slank) == 0 end, 5_000),
           "the collected Slank still stands there"

    # The second stage: the Rockmite, left alone for now.
    clear_wave(zone, first, 1)
    await_status(zone, @event, 4710, :active)
    assert eventually(fn -> alive_of(zone, @rockmite) == 1 end, 5_000)

    # The third stage: the Down-Grazer. The Rockmite still stands there and still counts.
    clear_wave(zone, second, 2)
    await_status(zone, @event, 4711, :active)
    assert eventually(fn -> alive_of(zone, @downgrazer) == 1 end, 5_000)
    assert alive_of(zone, @rockmite) == 1

    collect(zone, player, @downgrazer, 4711)
    collect(zone, player, @rockmite, 4710)
    await_status(zone, @event, @all, :succeeded)

    # The last stage is the boss's: nothing new to collect.
    clear_wave(zone, third, 3)
    for id <- [@slank, @rockmite, @downgrazer], do: assert(alive_of(zone, id) == 0)
    assert script_errors(zone) == []
    assert_packets_accepted()
  end

  test "on normal there is no experiment and nothing to collect" do
    {zone, _player} = to_the_lab(0)
    # (the lab's first wave stands: the stage has begun)
    assert eventually(fn -> alive_of(zone, 46_131) > 0 end, 20_000)

    for id <- [4709, 4710, 4711, @all],
        do: assert(%{status: :inactive} = objective(zone, @event, id))

    assert alive_of(zone, @slank) == 0
  end

  test "the medal does not ask for them: gold with the helms, the datapads and the time" do
    {event, _} =
      PublicEvent.new(BezgelorData.PublicEvents.template(@event), Definitions.get(@event), 0)

    event =
      Enum.reduce([@all, 4709, 4710, 4711], event, fn id, event ->
        {event, _} = PublicEvent.activate(event, id, 1_000)
        event
      end)

    event =
      Enum.reduce([1594, 1596, 4705], event, fn id, event ->
        {event, _} = PublicEvent.succeed(event, id, 2_000)
        event
      end)

    assert event.objectives[@all].status == :active
    assert PublicEvent.medal_tier(event, 0) == 3
  end
end
