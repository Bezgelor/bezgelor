defmodule BezgelorWorld.Scripts.EverstarFlitterflyTest do
  @moduledoc """
  Flitterfly Chaser (challenge 410, Everstar Grove) is a General challenge with no target, so it was
  read as "reach the indicator": it started at its start place and ended there, and the flitterflies
  (Creature2 28977, "CH410 - Everstar Butterfly - Challenge NPC") did nothing. Its tier is 6
  (ChallengeTier 929) and its achievement, 3505 "Flitter Flyin'", asks for six catches.

  Catching a flitterfly (`BezgelorWorld.Scripts.EverstarFlitterfly`) now gives the buff 50157,
  counts for the challenge (and starts it), steps achievement 3505, and hides that flitterfly from
  its catcher for a while.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.AI
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Progress.{Achievements, Engine, ScriptedAwards}
  alias BezgelorWorld.Scripts.EverstarFlitterfly
  alias BezgelorWorld.Zone.CreatureWander

  @chaser 410
  @flitterfly 28_977
  @flitter_flyin 3505
  @now ~U[2026-12-04 12:00:00Z]

  describe "the challenge" do
    test "its challenge NPCs are the flitterflies, and only touches of them count" do
      assert Challenge.touch_creatures(@chaser) == [@flitterfly]
      assert %{type: 2, target: 0, tiers: [6], touch: [@flitterfly]} = Challenge.info(@chaser)

      {s, _} = Challenge.unlock(%Challenge{}, @chaser, 0)
      {s, _} = Challenge.activate(s, @chaser, 1_000, %{force: true})
      {s, _} = Challenge.event(s, {:touch, @flitterfly}, 2_000)
      {s, _} = Challenge.event(s, {:touch, 1}, 2_100)
      {s, _} = Challenge.event(s, {:activate, @flitterfly, []}, 2_200)
      assert s.active[@chaser].count == 1
    end

    test "a catch starts it anywhere in its area, and six complete it" do
      {s, _} = Challenge.unlock(%Challenge{}, @chaser, 0)
      ctx = %{zones: [1414, 1415]}

      {s, _} = Challenge.event(s, {:touch, @flitterfly}, 1_000, ctx)
      assert s.active[@chaser].count == 1

      {s, out} =
        Enum.reduce(2..6, {s, []}, fn n, {s, _} ->
          Challenge.event(s, {:touch, @flitterfly}, 1_000 + n, ctx)
        end)

      refute Map.has_key?(s.active, @chaser)
      assert Enum.any?(out, &match?({:reward, @chaser, _tiers, _gold}, &1))
    end

    test "reaching its indicator no longer completes it" do
      {s, _} = Challenge.unlock(%Challenge{}, @chaser, 0)
      {s, _} = Challenge.activate(s, @chaser, 1_000, %{force: true})
      {:ok, wl} = BezgelorData.get_world_location(Challenge.info(@chaser).indicator)
      at = {wl.position0, wl.position1, wl.position2}

      {s, _} = Challenge.tick(s, 2_000, %{zones: [1414, 1415], position: at})
      assert s.active[@chaser].count == 0
    end
  end

  describe "the achievement" do
    defp engine do
      Engine.new(
        1,
        "Tester",
        %{level: 5, race: 4, class: 1, faction_id: 166, active_path: 0, world_id: 990},
        %{achievements: [], titles: [], active_title: 0, reputations: %{}}
      )
    end

    test "each catch is one step of Flitter Flyin', complete at six" do
      assert ScriptedAwards.for_touch(@flitterfly) == [@flitter_flyin]
      assert @flitter_flyin in ScriptedAwards.achievement_ids()

      s =
        Enum.reduce(1..5, engine(), fn _, s ->
          s |> Engine.handle({:scripted_step, @flitter_flyin}, @now) |> elem(0)
        end)

      refute Achievements.completed?(s.achievements, @flitter_flyin)
      assert s.achievements.rows[@flitter_flyin].data0 == 5

      {s, effects} = Engine.handle(s, {:scripted_step, @flitter_flyin}, @now)
      assert Achievements.completed?(s.achievements, @flitter_flyin)
      assert Enum.any?(effects, &match?({:save_achievements, _}, &1))

      {s, _} = Engine.handle(s, {:scripted_step, @flitter_flyin}, @now)
      assert s.achievements.rows[@flitter_flyin].data0 == 6
    end
  end

  describe "a player in Mystwood Forest" do
    setup do
      zone =
        start_zone(
          world_id: 990,
          instance_id: 903_000 + System.unique_integer([:positive]),
          scripts: [{:creature, [@flitterfly], EverstarFlitterfly, nil}]
        )

      [fly | _] = creatures_of(zone, @flitterfly, {-522.2, -984.2, -2680.2}, 2.0)
      {x, y, z} = position(fly.entity.position)

      guid =
        enter(zone, connection(),
          id: 9_301_000 + System.unique_integer([:positive]),
          position: {x + 20.0, y, z},
          character: [world_zone_id: 1415]
        )

      _ = collect_packets(300)
      # It stays where it is until a test sends it off.
      later = System.monotonic_time(:millisecond) + 600_000
      Instance.update_creature(zone, fly.entity.guid, &Map.put(&1, :wander_at, later))
      {:ok, zone: zone, guid: guid, fly: fly, at: {x, y, z}}
    end

    test "running through a flitterfly catches it once: buff, touch, and it leaves the catcher's view",
         %{zone: zone, guid: guid, fly: fly, at: {x, y, z}} do
      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
      assert eventually(fn -> touched?(zone) end, 3_000)
      _ = await_spell_start(EverstarFlitterfly.buff())

      assert {:ok, %{entity: %{guid: guid_of_fly}}} = {:ok, fly}
      assert eventually(fn -> hidden?(zone, guid, guid_of_fly) end, 3_000)

      # Out and back in: still caught, nothing more.
      Instance.player_moved(zone, guid, {x + 20.0, y, z}, nil)
      Process.sleep(600)
      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
      Process.sleep(600)
      assert touches(zone) == 1
    end

    test "one in mid-flight, 5 m from its start, is caught there and counts for Flitterfly Chaser",
         %{zone: zone, guid: guid, fly: %{entity: %{guid: unit}}, at: {x, y, z} = home} do
      Instance.zone_entered(zone, guid, 1415)
      assert eventually(fn -> match?(%{unlocked: true}, record(zone, guid)) end, 5_000)

      # It flies its longest way out, and rests there.
      test = self()

      Instance.update_creature(zone, unit, fn %{wander: walks} = c ->
        away = fn {_, to, _} -> AI.distance(CreatureWander.place(walks, home, to), home) end
        leg = walks.legs |> Enum.filter(&match?({0, _, _}, &1)) |> Enum.max_by(away)
        send(test, {:place, CreatureWander.place(walks, home, elem(leg, 1))})
        %{c | wander: %{walks | legs: [leg]}, wander_at: now()}
      end)

      assert_receive {:place, {px, _, pz} = place}
      assert AI.distance(place, home) > 5.2

      assert eventually(
               fn -> match?({:idle, d} when d > 5.2, flight(zone, unit, home)) end,
               30_000
             )

      # Whoever comes to the spot it left gets nothing.
      far = :math.sqrt((px - x) ** 2 + (pz - z) ** 2)
      Instance.player_moved(zone, guid, {x - (px - x) / far, y, z - (pz - z) / far}, nil)
      Process.sleep(600)
      refute touched?(zone)

      # On its way again, it is caught where it is. (It goes back and forth without a rest until it is seen so far out.)
      assert eventually(
               fn ->
                 case flight(zone, unit, home) do
                   {:wandering, d} ->
                     d >= 5.0

                   {:idle, _d} ->
                     Instance.update_creature(zone, unit, &%{&1 | wander_at: now()})
                     false
                 end
               end,
               30_000
             )

      Instance.player_moved(zone, guid, where(zone, unit, home), nil)
      assert eventually(fn -> touched?(zone) end, 2_000)

      assert eventually(
               fn -> match?(%{count: 1}, challenges(zone, guid).active[@chaser]) end,
               5_000
             )

      assert script_errors(zone) == []
    end
  end

  defp now, do: System.monotonic_time(:millisecond)

  # What a flitterfly does, and how far it is from its home just now.
  defp flight(zone, unit, home) do
    c = creature(zone, unit, home)
    {c.ai.state, AI.distance(position(c.entity.position), home)}
  end

  defp where(zone, unit, home), do: position(creature(zone, unit, home).entity.position)

  defp creature(zone, unit, home),
    do: zone |> creatures_of(@flitterfly, home, 12.0) |> Enum.find(&(&1.entity.guid == unit))

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges
  defp record(zone, guid), do: challenges(zone, guid).records[@chaser]

  defp position({_, _, _} = p), do: p
  defp position([x, y, z]), do: {x, y, z}

  defp touches(zone),
    do: Enum.count(actions(zone), &match?({"EverstarFlitterfly", {:touch, _, :self}}, &1))

  defp touched?(zone), do: touches(zone) > 0

  defp hidden?(zone, player, unit) do
    {world_id, instance_id} = zone
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
    hidden = get_in(state, [Access.key(:player_info), player, :script_hidden]) || MapSet.new()
    unit in hidden
  end
end
