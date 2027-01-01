defmodule BezgelorWorld.Shiphand.QuietDownsTest do
  @moduledoc """
  Issue 1803: "Germinating Concern" (9705, 9706) sends the player through the Mysterious Portal to the town of Quiet Downs (world
  3044), and the portal led nowhere. Here the town is played: from the gatekeeper to the way out behind the Angel, by talking
  to, using and killing what the steps name, with the gate and the morgue's door opening on the way; the quest's last step is
  done by the win; the plague costs its optional objective; and the world is open only while Shade's Eve is on.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorData.Instances, as: Data
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{Instances, LiveEvents}
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Scripts.QuietDowns
  alias BezgelorWorld.Zone.PortalPads

  @world 3044
  @event 597

  @etty 65_085
  @mayor 65_060
  # The errands: the unit of each step.
  @errands %{3066 => 65_193, 3067 => 65_194, 3068 => 65_199, 3069 => 65_206}
  @drink 65_229
  @lab_door 65_332
  @cultists [62_814, 62_815, 62_830, 62_831, 62_832, 63_111]
  @plaguebringers [62_810, 62_812, 63_374]
  @sample 63_027
  @jack 62_681
  @angel 62_682
  @plague 63_134
  @way_out 68_112

  @gate {65_191, {468.98, -832.48, -263.76}}
  @morgue {63_057, {567.6, -954.55, 39.54}}

  # WorldLocation2: where the group gathers for the toast, the bunker, the laboratory, the morgue, the last step's place.
  @toast 47_117
  @bunker 47_213
  @laboratory 46_308
  @inside_the_morgue 46_483
  @end_of_the_way 46_484

  setup do
    before = {LiveEvents.scheduled(), LiveEvents.overrides()}
    Application.put_env(:bezgelor_world, :live_events, [])
    Application.put_env(:bezgelor_world, :live_event_overrides, %{})
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)

    on_exit(fn ->
      {scheduled, overrides} = before
      Application.put_env(:bezgelor_world, :live_events, scheduled)
      Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
    end)
  end

  defp zone do
    start_zone(
      world_id: @world,
      instance_id: 896_000 + System.unique_integer([:positive]),
      instance: %{kind: :expedition, owner: {:solo, 1}},
      scripts: [
        {:map, :all, QuietDowns, nil},
        {:map, :all, QuietDowns.Doors, nil},
        {:map, :all, QuietDowns.Errand, nil},
        {:map, :all, QuietDowns.Plague, nil},
        {:public_event, [@event], QuietDowns.Event, nil}
      ]
    )
  end

  defp arrive(id) do
    LiveEvents.override("shades_eve", :on)
    zone = zone()
    %{position: start} = Data.start(Data.for_world(@world))
    player = enter_sturdy(zone, connection(), position: start, id: id, character: [level: 50])
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)
    {zone, player}
  end

  defp unit(zone, creature_id) do
    assert eventually(fn -> count_of(zone, creature_id) > 0 end, 10_000),
           "creature #{creature_id} is not there"

    hd(creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0))
  end

  defp go_to(zone, player, unit) do
    move(zone, player, unit.entity.position)
    Process.sleep(200)
  end

  defp talk(zone, player, creature_id) do
    unit = unit(zone, creature_id)
    go_to(zone, player, unit)
    Instance.entity_interact(zone, player, unit.entity.guid)
  end

  defp use_unit(zone, player, creature_id) do
    unit = unit(zone, creature_id)
    go_to(zone, player, unit)
    Instance.activate_unit(zone, player, unit.entity.guid, :cast, 1)
  end

  defp open?(zone, {creature_id, at}) do
    assert [door] = creatures_of(zone, creature_id, at, 0.1)
    {12, 2, 4} in ServerEntityCreate.from_creature(door).stats
  end

  # The town: from the gatekeeper to the drink, which takes the group to the bunker.
  defp through_the_town(zone, player) do
    await_status(zone, @event, 3057, :active)
    refute open?(zone, @gate)
    talk(zone, player, @etty)
    await_status(zone, @event, 3057, :succeeded, 5_000)
    assert eventually(fn -> open?(zone, @gate) end, 3_000), "the gate stays shut"

    talk(zone, player, @mayor)
    await_status(zone, @event, 3058, :succeeded, 5_000)

    for {step, creature_id} <- @errands do
      await_status(zone, @event, step, :active, 5_000)
      use_unit(zone, player, creature_id)
      await_status(zone, @event, step, :succeeded, 8_000)
    end

    await_status(zone, @event, 3070, :active, 5_000)
    move(zone, player, wl(@toast))
    await_status(zone, @event, 3070, :succeeded, 5_000)
    await_status(zone, @event, 3113, :active, 5_000)
    use_unit(zone, player, @drink)
    await_status(zone, @event, 3113, :succeeded, 8_000)
    assert arrived?(await_teleport(), @bunker)
    move(zone, player, wl(@bunker))
  end

  defp into_the_laboratory(zone, player) do
    await_status(zone, @event, 3137, :active, 5_000)
    use_unit(zone, player, @lab_door)
    await_status(zone, @event, 3137, :succeeded, 8_000)
    assert arrived?(await_teleport(), @laboratory)
    move(zone, player, wl(@laboratory))
    await_status(zone, @event, 2838, :active, 5_000)
  end

  defp through_the_morgue(zone, player) do
    refute open?(zone, @morgue)
    assert Enum.sum(for id <- @cultists, do: alive_of(zone, id)) == 22
    kill_all(zone, @cultists)
    await_status(zone, @event, 2838, :succeeded, 10_000)
    assert eventually(fn -> open?(zone, @morgue) end, 3_000), "the morgue stays shut"

    move(zone, player, wl(@inside_the_morgue))
    await_status(zone, @event, 2839, :succeeded, 5_000)
    await_status(zone, @event, 2840, :active, 5_000)
    assert alive_of(zone, @jack) == 1
    kill_all(zone, @jack)
    await_status(zone, @event, 2840, :succeeded, 10_000)
    await_status(zone, @event, 2841, :active, 5_000)
  end

  defp to_the_flight(id) do
    {zone, player} = arrive(id)

    for step <- [3057, 3058, 3066, 3067, 3068, 3069, 3070, 3113, 3137],
        do: advance(zone, @event, step)

    await_status(zone, @event, 2838, :active, 5_000)

    assert eventually(
             fn -> Enum.sum(for id <- @cultists, do: alive_of(zone, id)) == 22 end,
             10_000
           )

    move(zone, player, wl(@laboratory))
    through_the_morgue(zone, player)
    assert eventually(fn -> count_of(zone, @plague) == 20 end, 5_000)
    {zone, player}
  end

  defp arrived?(%{position: {x, _y, z}}, marker) do
    {mx, _my, mz} = wl(marker)
    abs(x - mx) < 1.0 and abs(z - mz) < 1.0
  end

  test "issue 1803: the whole run, from the gatekeeper to the way out; gold with every optional objective, and the quest's step" do
    {zone, player} = arrive(7_731)
    through_the_town(zone, player)
    into_the_laboratory(zone, player)

    # Beside the cultists: the samples and the plaguebringers.
    assert eventually(fn -> count_of(zone, @sample) == 9 end, 10_000)
    use_unit(zone, player, @sample)
    assert eventually(fn -> match?(%{count: 1}, objective(zone, @event, 2842)) end, 8_000)
    advance(zone, @event, 2842, 8)
    await_status(zone, @event, 2842, :succeeded, 5_000)
    kill_all(zone, @plaguebringers)
    await_status(zone, @event, 2843, :succeeded, 10_000)

    through_the_morgue(zone, player)

    # The Angel leads the way out of the morgue.
    assert eventually(fn -> elem(unit(zone, @angel).entity.position, 2) > 36.0 end, 20_000),
           "the Angel does not go ahead"

    move(zone, player, wl(@end_of_the_way))
    await_status(zone, @event, 2841, :succeeded, 5_000)
    assert eventually(fn -> match?(%{status: :success}, event(zone, @event)) end, 5_000)
    assert %{status: :succeeded} = objective(zone, @event, 2844)
    assert event(zone, @event).medals == %{7_731 => 3}

    for step <- [18_629, 18_630],
        do: assert_action(zone, {:advance_objective, :players, ^step, 1})

    assert_action(zone, {:match, :finish, :success})
    assert eventually(fn -> count_of(zone, @plague) == 0 end, 5_000)

    # One way out beside the arrival, and one where the run ends.
    assert eventually(fn -> count_of(zone, @way_out) == 2 end, 5_000)
    assert script_errors(zone) == []
    assert_packets_accepted()
  end

  test "the plague stands on both sides of the hall: the middle is free, and a player it catches loses the optional step" do
    {zone, player} = to_the_flight(7_732)

    move(zone, player, {567.5, -952.5, 259.2})
    Process.sleep(1_500)
    assert %{status: :active} = objective(zone, @event, 2844)

    move(zone, player, wl(47_849))
    await_status(zone, @event, 2844, :failed, 5_000)

    # The run goes on, and ends without it.
    move(zone, player, wl(@end_of_the_way))
    assert eventually(fn -> match?(%{status: :success}, event(zone, @event)) end, 5_000)
    assert event(zone, @event).medals[7_732] < 3
    assert script_errors(zone) == []
  end

  test "the quest's last step is only done by a win" do
    ctx = %{}
    assert QuietDowns.Errand.on_public_event_finish(@event, :failure, ctx) == :ok
    assert QuietDowns.Errand.on_public_event_finish(390, :success, ctx) == :ok

    for step <- [18_629, 18_630],
        do:
          assert(
            BezgelorWorld.Script.Registry.owned_objective?(step),
            "#{step} is done by something else as well"
          )
  end

  describe "the way in" do
    test "both cities' portals lead here, each stands where the document says, and the exit leads out" do
      for portal <- [68_111, 66_038] do
        assert {:ok, %{direction: :enter, world_id: @world, levels: {10, 50}}} =
                 Instances.portal(portal)

        assert PortalPads.clickable_portal?(portal)
      end

      assert {:ok, %{direction: :exit, type: 3}} = Instances.portal(@way_out)

      LiveEvents.override("shades_eve", :on)

      illium =
        for d <- LiveEvents.event_spawn_defs("shades_eve"),
            d.world_id == 22,
            into: %{},
            do: {d.creature_id, d.position}

      thayd =
        for s <- BezgelorWorld.DesignedSpawns.for_world(51),
            s.creature_id == 66_038,
            into: %{},
            do: {66_038, s.position}

      entrances =
        for %{"kind" => "open_world_portal"} = e <- Data.for_world(@world)["entrances"],
            into: %{},
            do: {e["creature_id"], e["position"]}

      assert near?(illium[68_111], entrances[68_111])
      assert near?(thayd[66_038], entrances[66_038])
      # The giver of the Dominion's quest stands beside her portal.
      assert is_list(illium[66_037])
    end

    test "the town is a private run for one to five, open only while Shade's Eve is on" do
      assert Rules.kind(@world) == :expedition
      assert Rules.max_players(@world) == 5
      assert Rules.lockout_period(@world) == :none

      session = %{character_id: 1, world_id: 51, instance_id: 1}
      refute LiveEvents.world_open?(@world)

      assert {:error, :event_closed} =
               Instances.destination(session, %{world_id: @world, position: :entrance})

      LiveEvents.override("shades_eve", :on)
      assert LiveEvents.world_open?(@world)
    end
  end

  defp near?(a, b), do: a |> Enum.zip(b) |> Enum.all?(fn {p, q} -> abs(p - q) < 0.05 end)
end
