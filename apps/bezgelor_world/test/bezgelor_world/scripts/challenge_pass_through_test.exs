defmodule BezgelorWorld.Scripts.ChallengePassThroughTest do
  @moduledoc """
  Larallen Lake Currents (challenge 494, #1219; reports 1478, 2372, 2831): "Swim through Larallen lake currents",
  seven. The currents (Creature2 32094, "Larallen Lake Current - Challenge 494 - Ellevar T1E3") have no activate
  spell and cannot be killed, and the challenge's target, 3513, is a group of two factions, so nothing counted.
  Ride the Updraft (488) is the same: it lists the Floating Embers (32051), which can be neither used nor killed.

  `Challenge.passed_creatures/1` finds such units; `Scripts.ChallengePassThrough` reports passing through them.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 180_000

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Scripts.ChallengePassThrough

  @currents 494
  @current 32_094
  @burst 35_760
  @updraft 488
  @embers 32_051
  # Ellevar's continent; Lake Larallen (WorldZone 77) is the area of the currents' challenge, and one captured
  # current stands at @at, 23 m or more from the next.
  @ellevar 22
  @lake 77
  @at {-2681.865, -826.446, -3199.458}

  describe "the rule" do
    test "five counting challenges name units that can only be passed through" do
      passed =
        for c <- BezgelorData.Store.list(:challenges),
            [_ | _] = units <- [Challenge.passed_creatures(c.id)],
            into: %{},
            do: {c.id, units}

      assert passed == %{
               @currents => [@current],
               @updraft => [@embers],
               496 => [32_188],
               832 => [43_413],
               845 => [43_443]
             }
    end

    test "a touch counts for the challenge that names the unit, and for no other" do
      for {id, unit, other} <- [{@currents, @current, @embers}, {@updraft, @embers, @current}] do
        {s, _} = Challenge.unlock(%Challenge{}, id, 0)
        {s, _} = Challenge.activate(s, id, 1_000, %{force: true})
        {s, _} = Challenge.event(s, {:touch, unit}, 2_000)
        {s, _} = Challenge.event(s, {:touch, other}, 2_100)
        assert s.active[id].count == 1
      end
    end

    test "the seventh current completes the challenge" do
      {s, _} = Challenge.unlock(%Challenge{}, @currents, 0)
      {s, _} = Challenge.activate(s, @currents, 1_000, %{force: true})

      {s, out} =
        Enum.reduce(1..7, {s, []}, fn n, {s, _} ->
          Challenge.event(s, {:touch, @current}, 1_000 + n)
        end)

      refute Map.has_key?(s.active, @currents)
      assert Enum.any?(out, &match?({:reward, @currents, _tiers, _gold}, &1))
    end

    test "every such unit the world has is bound to the script, with its own challenge" do
      units = ChallengePassThrough.units()

      assert Enum.sort(ChallengePassThrough.__script__().ids) ==
               units |> Map.keys() |> Enum.sort()

      for {unit, {id, _spell}} <- units, do: assert(unit in Challenge.passed_creatures(id))

      # And looked at for the players of those challenges only.
      assert Enum.sort(ChallengePassThrough.__script__().challenges) ==
               units |> Map.values() |> Enum.map(&elem(&1, 0)) |> Enum.sort()
    end
  end

  describe "a player in the lake" do
    setup do
      zone =
        start_zone(
          world_id: @ellevar,
          instance_id: 922_000 + System.unique_integer([:positive]),
          scripts: [{:creature, [@current, @embers], ChallengePassThrough, nil}],
          load_timeout: 60_000
        )

      assert [current] = creatures_of(zone, @current, @at, 2.0)
      id = 9_494_000 + System.unique_integer([:positive])
      {:ok, zone: zone, guid: enter_lake(zone, id), id: id, current: current.entity.guid}
    end

    test "swimming through a current counts it once and speeds the player up", %{
      zone: zone,
      guid: guid
    } do
      assert activity(zone, {:challenge, guid, :activate, @currents, 1}) == :ok
      assert count(zone, guid) == 0

      # Past it between two position updates.
      swim(zone, guid, 6.0)
      swim(zone, guid, -6.0)
      assert eventually(fn -> count(zone, guid) == 1 end, 3_000)
      _ = await_spell_start(@burst)

      # Back through the same one: already counted.
      swim(zone, guid, 6.0)
      _ = collect_packets(600)
      swim(zone, guid, -6.0)
      _ = collect_packets(600)
      assert count(zone, guid) == 1
      assert script_errors(zone) == []
    end

    test "a run that failed starts again with every current: the same one counts again (#1219)",
         %{
           zone: zone,
           guid: guid,
           current: current
         } do
      assert activity(zone, {:challenge, guid, :activate, @currents, 1}) == :ok
      swim(zone, guid, 6.0)
      swim(zone, guid, -6.0)
      assert eventually(fn -> count(zone, guid) == 1 end, 3_000)
      assert hidden?(zone, guid, current)

      # Its time runs out with no tier reached.
      {world_id, instance_id} = zone

      :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
        put_in(state.player_challenges[guid].challenges.active[@currents].deadline, 0)
      end)

      assert eventually(fn -> count(zone, guid) == nil end, 4_000)
      assert eventually(fn -> not hidden?(zone, guid, current) end, 4_000)

      assert activity(zone, {:challenge, guid, :activate, @currents, 1}) == :ok
      assert count(zone, guid) == 0
      swim(zone, guid, 6.0)
      swim(zone, guid, -6.0)
      assert eventually(fn -> count(zone, guid) == 1 end, 3_000)
      assert hidden?(zone, guid, current)
      assert script_errors(zone) == []
    end

    test "after a relog in the middle of a run the same current counts for the next one (#1219)",
         %{
           zone: zone,
           guid: guid,
           id: id,
           current: current
         } do
      assert activity(zone, {:challenge, guid, :activate, @currents, 1}) == :ok
      swim(zone, guid, 6.0)
      swim(zone, guid, -6.0)
      assert eventually(fn -> count(zone, guid) == 1 end, 3_000)

      Instance.remove_entity(zone, guid)
      assert enter_lake(zone, id) == guid
      assert count(zone, guid) == nil
      refute hidden?(zone, guid, current)

      assert activity(zone, {:challenge, guid, :activate, @currents, 1}) == :ok
      swim(zone, guid, 6.0)
      swim(zone, guid, -6.0)
      assert eventually(fn -> count(zone, guid) == 1 end, 3_000)
      assert script_errors(zone) == []
    end

    test "a current the player is in as the challenge starts counts (#1219)", %{
      zone: zone,
      guid: guid
    } do
      swim(zone, guid, 0.0)
      _ = collect_packets(600)
      assert count(zone, guid) == nil

      assert activity(zone, {:challenge, guid, :activate, @currents, 1}) == :ok
      assert eventually(fn -> count(zone, guid) == 1 end, 3_000)
      assert script_errors(zone) == []
    end

    test "with the challenge not running nothing happens", %{zone: zone, guid: guid} do
      swim(zone, guid, 6.0)
      swim(zone, guid, 0.0)
      _ = collect_packets(800)
      refute Enum.any?(actions(zone), &match?({_, {:touch, _, _}}, &1))
      assert count(zone, guid) == nil
      assert script_errors(zone) == []
    end
  end

  describe "a jump down the Vein of the Flow" do
    @flow 496
    @crystal 32_188
    # The crystal beside the fall that starts the challenge (32248), and WorldZone 397.
    @start {-3409.966, -758.641, -3457.757}
    @vein 397
    # Over the edge and down, in the steps of a fall that passes a little beside the crystals.
    @jump [
      {-3396.0, -757.0, -3466.0},
      {-3391.0, -757.0, -3466.0},
      {-3387.0, -766.0, -3466.5},
      {-3384.0, -776.0, -3467.0},
      {-3381.0, -788.0, -3467.5},
      {-3379.0, -800.0, -3468.0}
    ]

    test "one jump through the Flow Energy Crystals finishes Getting into the Flow" do
      zone =
        start_zone(
          world_id: @ellevar,
          instance_id: 923_000 + System.unique_integer([:positive]),
          scripts: [{:creature, [@crystal], ChallengePassThrough, nil}],
          load_timeout: 60_000
        )

      assert length(creatures_of(zone, @crystal, @start, 60.0)) == 5

      guid =
        enter(zone, connection(),
          id: 9_496_000 + System.unique_integer([:positive]),
          position: @start,
          character: [world_zone_id: @vein, level: 15],
          health: 100_000
        )

      assert activity(zone, {:challenge, guid, :unlock, @flow, 1}) == :ok
      assert activity(zone, {:challenge, guid, :activate, @flow, 1}) == :ok
      _ = collect_packets(300)

      # Four of the five are asked for: the challenge ends with the fourth.
      for step <- @jump, do: Instance.player_moved(zone, guid, step, nil)

      assert eventually(fn -> flow(zone, guid).records[@flow].completion_count == 1 end, 3_000)
      refute Map.has_key?(flow(zone, guid).active, @flow)
      assert script_errors(zone) == []
    end
  end

  defp flow(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges

  # A player 15 m from the current, with the challenge unlocked.
  defp enter_lake(zone, id) do
    {x, y, z} = @at

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 15.0, y, z},
        character: [world_zone_id: @lake, level: 15]
      )

    assert activity(zone, {:challenge, guid, :unlock, @currents, 1}) == :ok
    _ = collect_packets(300)
    guid
  end

  # Is the unit out of the player's view (`{:hide_from, ...}`)?
  defp hidden?({world_id, instance_id}, guid, unit) do
    state = :sys.get_state(Instance.via_tuple(world_id, instance_id), 30_000)
    unit in (Map.get(state.player_info[guid], :script_hidden) || [])
  end

  defp swim(zone, guid, dx) do
    {x, y, z} = @at
    Instance.player_moved(zone, guid, {x + dx, y, z}, nil)
  end

  defp count(zone, guid) do
    case activity(zone, {:player_challenges, guid}).challenges.active[@currents] do
      %{count: n} -> n
      nil -> nil
    end
  end
end
