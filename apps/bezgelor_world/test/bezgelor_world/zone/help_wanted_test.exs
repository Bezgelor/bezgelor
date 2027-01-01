defmodule BezgelorWorld.Zone.HelpWantedTest do
  @moduledoc """
  GitHub #3207 (report 3635): in Help Wanted (challenge 708), the bar of Legion's Way in Illium, handing a
  glass to the bartender did nothing. A glass now counts when it is handed to Sommelier Imbiron, one on each
  trip, and is soon back on its table, as in a retail recording (`BezgelorWorld.Scripts.HelpWanted`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @illium 22
  @bar_zone 2194
  @help_wanted 708
  @sommelier 40_533
  @wine_glass 41_039
  @wine_bottle 41_043
  # How long a glass that was picked up is gone (`HelpWanted.back_ms/0`), and a little.
  @soon_back 23_000
  @sommelier_at {-2941.9, -905.0, -934.9}
  # Off the bar, outside the challenge's start place.
  @aside {-2941.9, -905.2, -1010.0}

  setup_all do
    instance = 708_000 + System.unique_integer([:positive])

    {:ok, pid} =
      BezgelorWorld.Zone.InstanceSupervisor.start_instance(@illium, instance, %{
        id: @illium,
        scripts: []
      })

    on_exit(fn -> BezgelorWorld.Zone.InstanceSupervisor.stop_instance(@illium, instance) end)
    _ = :sys.get_state(pid, 60_000)
    {:ok, zone: {@illium, instance}}
  end

  setup %{zone: zone} do
    guid =
      enter(zone, connection(),
        id: 96_000 + System.unique_integer([:positive]),
        position: @aside,
        character: [level: 20, faction_id: 166, world_zone_id: @bar_zone],
        health: 100_000
      )

    on_exit(fn -> Instance.remove_entity(zone, guid) end)
    {:ok, guid: guid, glasses: glasses(zone), sommelier: sommelier(zone)}
  end

  test "the bar has five glasses, all in the challenge's pane, and asks for up to eighteen", %{
    glasses: glasses
  } do
    info = Challenge.info(@help_wanted)
    assert info.tiers == [9, 12, 18]
    assert length(glasses) == 5

    for creature <- [@wine_glass, @wine_bottle],
        do: assert(info.reward_pane in Challenge.creature_groups(creature))
  end

  test "a glass counts when the bartender gets it, not when it is picked up", ctx do
    %{zone: zone, guid: guid, glasses: [glass | _], sommelier: sommelier} = ctx
    run(zone, guid)

    # Nothing to hand in yet.
    use_unit(zone, guid, sommelier)
    Process.sleep(2_500)
    assert count(zone, guid) == 0

    use_unit(zone, guid, glass)
    assert eventually(fn -> hidden?(zone, guid, glass) end, 6_000), "the glass was not taken"
    assert count(zone, guid) == 0

    use_unit(zone, guid, sommelier)
    assert eventually(fn -> count(zone, guid) == 1 end, 6_000), "the glass did not count"

    # It is handed in once.
    use_unit(zone, guid, sommelier)
    Process.sleep(2_500)
    assert count(zone, guid) == 1
  end

  test "one glass on each trip: a second one stays on its table and does not count", ctx do
    %{zone: zone, guid: guid, glasses: [first, second | _], sommelier: sommelier} = ctx
    run(zone, guid)

    use_unit(zone, guid, first)
    assert eventually(fn -> hidden?(zone, guid, first) end, 6_000)

    use_unit(zone, guid, second)
    Process.sleep(3_500)
    refute hidden?(zone, guid, second)

    use_unit(zone, guid, sommelier)
    assert eventually(fn -> count(zone, guid) == 1 end, 6_000)
    use_unit(zone, guid, sommelier)
    Process.sleep(2_500)
    assert count(zone, guid) == 1

    # The second one can go on the next trip.
    use_unit(zone, guid, second)
    assert eventually(fn -> hidden?(zone, guid, second) end, 6_000)
  end

  test "a glass comes back, and counts again", ctx do
    %{zone: zone, guid: guid, glasses: [glass | _], sommelier: sommelier} = ctx
    run(zone, guid)

    for n <- 1..2 do
      use_unit(zone, guid, glass)
      assert eventually(fn -> hidden?(zone, guid, glass) end, 6_000), "trip #{n}: not taken"
      use_unit(zone, guid, sommelier)
      assert eventually(fn -> count(zone, guid) == n end, 6_000), "trip #{n}: not counted"

      assert eventually(fn -> not hidden?(zone, guid, glass) end, @soon_back),
             "trip #{n}: not back"
    end
  end

  test "a glass of an abandoned run is not handed in in the next", ctx do
    %{zone: zone, guid: guid, glasses: [glass | _], sommelier: sommelier} = ctx
    run(zone, guid)
    use_unit(zone, guid, glass)
    assert eventually(fn -> hidden?(zone, guid, glass) end, 6_000)

    assert activity(zone, {:challenge, guid, :abandon, @help_wanted, 1}) == :ok
    run(zone, guid)
    use_unit(zone, guid, sommelier)
    Process.sleep(2_500)
    assert count(zone, guid) == 0
  end

  # -- helpers ------------------------------------------------------------------------------

  defp glasses(zone),
    do: Enum.flat_map([@wine_glass, @wine_bottle], &creatures_of(zone, &1, @sommelier_at, 60.0))

  defp sommelier(zone) do
    [unit] = creatures_of(zone, @sommelier, @sommelier_at, 60.0)
    unit
  end

  defp run(zone, guid) do
    assert activity(zone, {:challenge, guid, :unlock, @help_wanted, 1}) == :ok
    assert activity(zone, {:challenge, guid, :activate, @help_wanted, 1}) == :ok
    assert count(zone, guid) == 0
  end

  # The count of the run; nil when it does not run.
  defp count(zone, guid) do
    case activity(zone, {:player_challenges, guid}).challenges.active[@help_wanted] do
      %{count: count} -> count
      nil -> nil
    end
  end

  # Walk up to the unit and use it.
  defp use_unit(zone, guid, %{entity: %{guid: unit, position: {x, y, z}}}) do
    Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
    _ = Instance.info(zone)
    Instance.activate_unit(zone, guid, unit, :cast, 0)
    _ = Instance.info(zone)
  end

  # Out of this player's view: taken by a script, or used up.
  defp hidden?({world, instance}, guid, %{entity: %{guid: unit}}) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)))
    info = state.player_info[guid]
    Enum.any?([:script_hidden, :hidden_units], &(unit in Map.get(info, &1, MapSet.new())))
  end
end
