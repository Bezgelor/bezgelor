defmodule BezgelorWorld.Quest.NotOnMyWatchTest do
  @moduledoc """
  "Not On My Watch" (Quest2 8057, Southern Grimvault; GitHub #2528) was done by standing at the E-Med Station: its
  "Lead Injured Troopers to the E-Med Station" (QuestObjective 14577) is an EnterArea with a count, and no trooper
  followed anybody. In retail (recording, docs/design/designed-values.md) a trooper talked to follows, one at a
  time, and counts when the trooper is at the station. `BezgelorWorld.Scripts.NotOnMyWatch` runs it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{ClientActivation, MemoryStore}
  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorData.Terrain
  alias BezgelorWorld.Zone.CreatureCombat
  alias BezgelorWorld.Scripts.NotOnMyWatch

  @moduletag timeout: 120_000

  @exile 167
  @leading_exile 66_473
  @ring 58_609
  @cankertail 50_691

  for mission <- NotOnMyWatch.missions() do
    describe "quest #{mission.quest}" do
      @describetag mission: mission.quest

      setup do
        start(unquote(mission.quest))
      end

      test "standing at the station alone counts nothing", %{zone: zone, guid: guid} = c do
        # (walking in, as the area counts an arrival: who stands there from the start never arrives)
        {x, y, z} = c.mission.station
        Instance.player_moved(zone, guid, {x - 60.0, y, z}, nil)
        Process.sleep(300)
        Instance.player_moved(zone, guid, c.mission.station, nil)
        Process.sleep(1_500)
        assert progress(c) == [0, 0, 0]
      end

      test "the talk is offered until the quest is done", %{zone: zone, guid: guid} = c do
        injured = nearest(c)
        talk(zone, guid, injured)
        assert eventually(fn -> led(c) != nil end, 3_000)
        assert progress(c) == [0, 0, 0], "the hidden talk step stays open"

        quests = %{c.mission.quest => {1, progress(c)}}

        assert {:talk_to, c.mission.quest} in ClientActivation.dialog(
                 injured.entity.creature_id,
                 quests
               )
      end

      test "one follows, runs behind the player and counts at the station, not before", c do
        %{zone: zone, guid: guid, mission: mission} = c
        injured = nearest(c)
        talk(zone, guid, injured)

        assert eventually(fn -> led(c) != nil end, 3_000)
        assert led(c).entity.creature_id == injured.entity.creature_id
        assert led(c).entity.health == injured.entity.health
        assert injured.entity.guid in hidden(zone, guid)

        assert eventually(fn -> leading?(c) end, 2_000),
               "the client's one-at-a-time rule reads this aura"

        # A second one does not come along.
        other = nearest(c)
        refute other.entity.guid == injured.entity.guid
        Instance.entity_interact(zone, guid, other.entity.guid)
        Process.sleep(300)
        refute other.entity.guid in hidden(zone, guid)

        # The player is at the station at once; the trooper takes its time.
        Instance.player_moved(zone, guid, mission.station, nil)
        away = distance(injured.entity.position, mission.station)
        Process.sleep(1_500)
        assert Enum.at(progress(c), 1) == 0, "the player alone does not count"

        ms = round(away / 9.0 * 1000) + 6_000
        assert eventually(fn -> progress(c) == [0, 1, 0] end, ms), inspect(progress(c))
        assert eventually(fn -> led(c) == nil and not leading?(c) end, 2_000)
        assert length(in_bed(c)) == 1
      end

      test "the tenth ends the quest, and the ring goes", c do
        MemoryStore.save_quest(c.id, log_row(c.mission.quest, [0, 9, 0]))
        c = reenter(c)

        assert eventually(fn -> length(in_bed(c)) == 9 end, 5_000),
               "those delivered before are in their beds"

        assert eventually(fn -> own(c, @ring) != [] end, 2_000)

        injured = nearest(c)
        talk(c.zone, c.guid, injured)
        assert eventually(fn -> led(c) != nil end, 3_000)
        Instance.player_moved(c.zone, c.guid, c.mission.station, nil)

        ms = round(distance(injured.entity.position, c.mission.station) / 9.0 * 1000) + 6_000
        assert eventually(fn -> state_of(c) == 2 end, ms), inspect(progress(c))
        assert eventually(fn -> own(c, @ring) == [] end, 2_000)
      end

      test "abandoning the quest lets the follower go", %{zone: zone, guid: guid} = c do
        injured = nearest(c)
        talk(zone, guid, injured)
        assert eventually(fn -> led(c) != nil end, 3_000)

        Instance.quest_abandon(zone, guid, c.mission.quest)
        assert eventually(fn -> led(c) == nil and not leading?(c) end, 3_000)
        refute injured.entity.guid in hidden(zone, guid)
        assert own(c, @ring) == []
      end

      test "a follower left far behind is lost, and lies where it lay",
           %{zone: zone, guid: guid} = c do
        injured = nearest(c)
        talk(zone, guid, injured)
        assert eventually(fn -> led(c) != nil end, 3_000)

        {x, y, z} = injured.entity.position
        Instance.player_moved(zone, guid, {x - 400.0, y, z}, nil)
        assert eventually(fn -> led(c) == nil and not leading?(c) end, 3_000)
        refute injured.entity.guid in hidden(zone, guid)
        assert progress(c) == [0, 0, 0]
      end

      test "a Hunting Cankertail comes for them on the way", c do
        # (one far enough from the station for the way to have room for it)
        injured =
          c |> wild() |> Enum.find(&(distance(&1.entity.position, c.mission.station) > 80.0))

        talk(c.zone, c.guid, injured)
        assert eventually(fn -> hunters(c.zone) != [] end, 5_000)
        [hunter] = hunters(c.zone)

        {hx, _, hz} = hunter.spawn_position
        {ix, _, iz} = injured.entity.position
        assert_in_delta distance({hx, 0, hz}, {ix, 0, iz}), 30.0, 4.0

        assert distance(hunter.spawn_position, c.mission.station) <
                 distance(injured.entity.position, c.mission.station)

        assert eventually(
                 fn -> Enum.any?(hunters(c.zone), &(&1.ai.target_guid == c.guid)) end,
                 3_000
               )

        # One the player killed stays where it fell when the run ends.
        Instance.damage_creature(c.zone, hunter.entity.guid, c.guid, hunter.entity.max_health)
        assert eventually(fn -> hunters(c.zone) == [] end, 3_000)
        Instance.quest_abandon(c.zone, c.guid, c.mission.quest)
        assert eventually(fn -> led(c) == nil end, 3_000)
        assert Map.has_key?(state(c.zone).zone_creatures.creatures, hunter.entity.guid)
      end

      test "a living Cankertail goes when the run ends", c do
        injured =
          c |> wild() |> Enum.find(&(distance(&1.entity.position, c.mission.station) > 80.0))

        talk(c.zone, c.guid, injured)
        assert eventually(fn -> hunters(c.zone) != [] end, 5_000)
        Instance.quest_abandon(c.zone, c.guid, c.mission.quest)
        assert eventually(fn -> hunters(c.zone) == [] end, 3_000)
      end

      test "the follower goes to its player, away from the station too", c do
        injured = nearest(c)
        talk(c.zone, c.guid, injured)
        assert eventually(fn -> led(c) != nil end, 3_000)

        {x, y, z} = injured.entity.position
        {sx, _, sz} = c.mission.station
        away = distance({x, 0, z}, {sx, 0, sz})
        to = {x + (x - sx) * 30 / away, y, z + (z - sz) * 30 / away}
        Instance.player_moved(c.zone, c.guid, to, nil)

        assert eventually(fn -> led(c) && flat(now_at(led(c)), to) <= 6.0 end, 8_000),
               "not at its player: #{inspect(led(c) && now_at(led(c)))}, progress #{inspect(progress(c))}"

        assert progress(c) == [0, 0, 0]
      end

      test "one who comes to a player among the beds counts", c do
        # (at the bed farthest from the marker, and by the outpost's Protector Villos, 38410, for the Dominion's)
        {at, _yaw} =
          Enum.max_by(c.mission.beds, fn {at, _} -> distance(at, c.mission.station) end)

        at = if c.mission.quest == 7667, do: {3139.47, -968.05, 707.57}, else: at

        # One whose straight way there keeps clear of the marker, or it would count for passing it.
        injured =
          Enum.find(wild(c), fn u ->
            {x, _, z} = u.entity.position
            {tx, _, tz} = at

            Enum.all?(0..100, fn n ->
              flat({x + (tx - x) * n / 100, 0, z + (tz - z) * n / 100}, c.mission.station) > 12.0
            end)
          end)

        talk(c.zone, c.guid, injured)
        assert eventually(fn -> led(c) != nil end, 3_000)
        Instance.player_moved(c.zone, c.guid, at, nil)

        ms = round(distance(injured.entity.position, at) / 9.0 * 1000) + 6_000
        assert eventually(fn -> progress(c) == [0, 1, 0] end, ms), inspect({progress(c), at})
      end

      test "an open quest saved under the old rules goes on", c do
        for {saved, read} <- [
              {[1, 0, 1], [0, 0, 0]},
              {[0, 10, 0], [0, 9, 0]},
              {[0, 8, 0], [0, 8, 0]}
            ] do
          MemoryStore.save_quest(c.id, log_row(c.mission.quest, saved))
          c = reenter(c)
          log = state(c.zone).player_info[c.guid].quests
          assert log.quests[c.mission.quest].objectives == read
        end
      end

      test "an accepted quest brings the ring", c do
        Instance.quest_abandon(c.zone, c.guid, c.mission.quest)
        assert eventually(fn -> own(c, @ring) == [] end, 3_000)
        Instance.quest_command(c.zone, c.guid, {:add, c.mission.quest})
        assert eventually(fn -> own(c, @ring) != [] end, 3_000)
      end

      test "the player's death lets the follower go", c do
        injured = nearest(c)
        talk(c.zone, c.guid, injured)
        assert eventually(fn -> led(c) != nil end, 3_000)
        Instance.death_admin(c.zone, c.guid, :kill)
        assert eventually(fn -> led(c) == nil and not leading?(c) end, 3_000)
        refute injured.entity.guid in hidden(c.zone, c.guid)
      end

      test "a delivered one is at the crash site again later", c do
        injured = nearest(c)
        unit = injured.entity.guid
        guid = c.guid
        talk(c.zone, guid, injured)
        assert eventually(fn -> led(c) != nil end, 3_000)
        Instance.player_moved(c.zone, guid, c.mission.station, nil)
        ms = round(distance(injured.entity.position, c.mission.station) / 9.0 * 1000) + 6_000
        assert_action(c.zone, {:timer, {:back, ^guid, ^unit}, _}, ms)
        assert unit in hidden(c.zone, guid)
        trigger(c.zone, script_name(c.zone), :on_timer, [{:back, guid, unit}, nil])
        assert eventually(fn -> unit not in hidden(c.zone, guid) end, 2_000)
      end

      @tag :terrain
      test "its way to a player far ahead follows the ground", c do
        # The farthest one the player may run 100 m ahead of.
        injured =
          c
          |> wild()
          |> Enum.filter(&(distance(&1.entity.position, c.mission.station) < 150.0))
          |> List.last()

        talk(c.zone, c.guid, injured)
        assert eventually(fn -> led(c) != nil end, 3_000)
        {x, _, z} = injured.entity.position
        {sx, _, sz} = c.mission.station
        share = 100 / distance({x, 0, z}, {sx, 0, sz})
        {tx, tz} = {x + (sx - x) * share, z + (sz - z) * share}
        Instance.player_moved(c.zone, c.guid, {tx, Terrain.height_at(1061, tx, tz), tz}, nil)

        offs =
          for _ <- 1..40 do
            Process.sleep(200)
            {ax, ay, az} = now_at(led(c))
            {abs(ay - Terrain.height_at(1061, ax, az)), {ax, ay, az}}
          end

        assert flat(offs |> List.last() |> elem(1), {x, 0, z}) > 40.0, "it is on its way"
        {off, at} = Enum.max(offs)
        assert off <= 2.0, "#{Float.round(off, 1)} m off the ground at #{inspect(at)}"
      end
    end
  end

  test "the steps are the script's own, and its world loads it" do
    assert {NotOnMyWatch, nil} in Registry.lookup(:map, 1061)

    for mission <- NotOnMyWatch.missions(),
        id <- [mission.help, mission.lead],
        do: assert(Registry.owned_objective?(id))
  end

  defp start(quest_id) do
    mission = Enum.find(NotOnMyWatch.missions(), &(&1.quest == quest_id))
    id = 78_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, log_row(quest_id, [0, 0, 0]))

    zone =
      start_zone(
        world_id: 1061,
        instance_id: 868_000 + System.unique_integer([:positive]),
        load_timeout: 60_000,
        scripts: [{:map, :all, NotOnMyWatch, nil}]
      )

    guid = come(zone, id, mission)
    # (the scrab and the wild creatures of the site would kill who stands about)
    BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    {:ok, id: id, zone: zone, guid: guid, mission: mission}
  end

  defp come(zone, id, mission) do
    faction = if mission.aura == @leading_exile, do: @exile, else: 166

    enter(zone, connection(),
      id: id,
      position: mission.station,
      character: [level: 46, faction_id: faction, race: 1]
    )
  end

  defp reenter(c) do
    Instance.leave(c.zone, c.guid)
    eventually(fn -> state(c.zone).entities[c.guid] == nil end, 3_000)
    %{c | guid: come(c.zone, c.id, c.mission)}
  end

  defp log_row(quest, progress),
    do: %{id: quest, state: 1, flags: 2, objectives: progress, reset: nil}

  defp row(c), do: c.id |> MemoryStore.dump() |> get_in([:quests, c.mission.quest]) || %{}
  defp progress(c), do: row(c)[:objectives]
  defp state_of(c), do: row(c)[:state]

  # The crash site's own injured whom the player sees, nearest the station first.
  defp wild(c) do
    hidden = hidden(c.zone, c.guid)

    for(
      u <- Map.values(state(c.zone).zone_creatures.creatures),
      Map.has_key?(c.mission.injured, u.entity.creature_id),
      get_in(u, [:spawn_def, :only_for]) == nil,
      u.entity.guid not in hidden,
      do: u
    )
    |> Enum.sort_by(&distance(&1.entity.position, c.mission.station))
  end

  defp nearest(c), do: c |> wild() |> hd()

  # From 3 m away, as the client's talk reaches 6 m.
  defp talk(zone, guid, unit) do
    {x, y, z} = unit.entity.position
    Instance.player_moved(zone, guid, {x - 3.0, y, z}, nil)
    Instance.entity_interact(zone, guid, unit.entity.guid)
  end

  defp own(c, creature_id) do
    for u <- Map.values(state(c.zone).zone_creatures.creatures),
        u.entity.creature_id == creature_id,
        get_in(u, [:spawn_def, :only_for]) == c.guid,
        do: u
  end

  defp led(c), do: c.mission.injured |> Map.keys() |> Enum.flat_map(&own(c, &1)) |> List.first()
  defp in_bed(c), do: c.mission.injured |> Map.values() |> Enum.flat_map(&own(c, &1))

  # (the captured one of the Exile site is the world's own)
  defp hunters(zone) do
    for u <- Map.values(state(zone).zone_creatures.creatures),
        u.entity.creature_id == @cankertail,
        u.ai.state != :dead,
        distance(u.entity.position, {530.6, -951.3, 388.9}) > 1.0,
        do: u
  end

  defp hidden(zone, guid),
    do: Map.get(state(zone).player_info[guid], :script_hidden) || MapSet.new()

  defp leading?(c) do
    (Map.get(state(c.zone).player_info[c.guid], :auras) || %{})
    |> Enum.any?(fn {_, aura} -> Map.get(aura, :spell4_id) == c.mission.aura end)
  end

  defp script_name(zone), do: Enum.find(script_list(zone), &(&1.name =~ "NotOnMyWatch")).name

  # Where a unit is now: a moving one's entity position is the end of its leg.
  defp now_at(unit),
    do: CreatureCombat.current_position(unit, System.monotonic_time(:millisecond))

  defp flat({x1, _, z1}, {x2, _, z2}), do: distance({x1, 0, z1}, {x2, 0, z2})

  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance), 30_000)
  defp distance(a, b), do: Context.distance(a, b)
end
