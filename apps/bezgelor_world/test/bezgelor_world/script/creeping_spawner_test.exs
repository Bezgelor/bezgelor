defmodule BezgelorWorld.Script.CreepingSpawnerTest do
  @moduledoc """
  GitHub #1420 (player report 895): the Creeping Spawners of the Creeping Abyss (Creature2 38054 and 58674, Southern
  Grimvault) spawned nothing. A spawner now casts Creeping Crawler Spawn (45121) when a player comes within 12 m, and
  its Creeping Crawlers (46330), three at most, attack that player (`BezgelorWorld.Scripts.CreepingSpawner`). The
  spawner is the captured one the report was made at; nothing else stands within 60 m of it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.CreepingSpawner

  @moduletag timeout: 180_000

  @spawner 38_054
  @spawner_at {2827.533, -983.3788, -417.8535}
  @crawler 46_330
  @spell 45_121
  # What a player of level 46 has in quest gear, and one for the tests that stand there for long: three crawlers
  # take about a tenth of a player's health each second.
  @health 26_000
  @sturdy 10_000_000

  test "both spawners have the script" do
    for id <- [38_054, 58_674],
        do:
          assert(
            {CreepingSpawner, _} =
              List.keyfind(Registry.lookup(:creature, id), CreepingSpawner, 0)
          )
  end

  # (12 of the 59 spawners stand in caves, 65 m and more under the terrain; this one in the open.)
  test "a crawler comes out at the spell's distance on open ground, and beside a spawner in a cave" do
    {x, y, z} = @spawner_at
    in_a_cave = {x, y - 100.0, z}

    for yaw <- [0.0, 1.5, 3.0, 4.5] do
      assert_in_delta flat(CreepingSpawner.spot(1061, in_a_cave, yaw), in_a_cave), 4.0, 0.01

      {_, height, _} = spot = CreepingSpawner.spot(1061, @spawner_at, yaw)
      distance = flat(spot, @spawner_at)
      assert abs(distance - 4.0) < 0.01 or (distance > 14.9 and distance < 25.1)
      assert abs(height - y) <= 5.0
    end
  end

  describe "in the Creeping Abyss" do
    setup context do
      scripts =
        for {module, args} <- Registry.lookup(:creature, @spawner),
            do: {:creature, [@spawner], module, args}

      zone =
        start_zone(
          world_id: 1061,
          instance_id: 996_000 + System.unique_integer([:positive]),
          scripts: scripts
        )

      conn = connection()
      player = enter_at(zone, conn, 20.0, 9_201, Map.get(context, :health, @health))
      [%{entity: %{guid: spawner}}] = creatures_of(zone, @spawner, @spawner_at, 2.0)
      BezgelorWorld.CreatureViewers.add(spawner, conn)
      {:ok, zone: zone, player: player, spawner: spawner}
    end

    test "a player who comes near is attacked by three crawlers, one who stays away is not",
         ctx do
      %{zone: zone, player: player} = ctx
      far = enter_at(zone, connection(), 55.0, 9_202)

      _ = collect_packets_for(2_000)
      assert crawlers(zone) == [], "it is set off from 20 m"

      walk_to(zone, player, 8.0)
      await_spell_start(@spell, 3_000)

      assert eventually(fn -> length(crawlers(zone)) == 3 end, 5_000),
             "#{length(crawlers(zone))} crawlers"

      assert eventually(fn -> health(zone, player) < @health end, 20_000),
             "nobody hurt the player"

      for c <- crawlers(zone), do: assert(c.ai.target_guid == player)

      _ = collect_packets_for(1_000)
      assert health(zone, player) > 0
      assert health(zone, far) == @health
      assert script_errors(zone) == []
    end

    @tag health: @sturdy
    test "there are never more than three at a time", %{zone: zone, player: player} do
      walk_to(zone, player, 8.0)
      assert eventually(fn -> length(crawlers(zone)) == 3 end, 10_000)

      # (the next cast is due 18 s after the first: not while the three live)
      for _ <- 1..44 do
        _ = collect_packets_for(500)
        assert length(crawlers(zone)) == 3
      end

      assert script_errors(zone) == []
    end

    @tag health: @sturdy
    test "a crawler that was killed is replaced, and they go with their spawner", ctx do
      %{zone: zone, player: player, spawner: spawner} = ctx
      walk_to(zone, player, 8.0)
      assert eventually(fn -> length(crawlers(zone)) == 3 end, 10_000)

      [first | _] = crawlers(zone)
      damage(zone, first.entity.guid, player, 10_000_000)
      assert eventually(fn -> length(crawlers(zone)) == 2 end, 2_000)
      assert eventually(fn -> length(crawlers(zone)) == 3 end, 25_000), "not replaced"

      damage(zone, spawner, player, 10_000_000)
      assert eventually(fn -> crawlers(zone) == [] end, 3_000)
      assert script_errors(zone) == []
    end

    @tag health: @sturdy
    test "the crawlers go when everybody has left", ctx do
      %{zone: zone, player: player} = ctx
      walk_to(zone, player, 8.0)
      assert eventually(fn -> length(crawlers(zone)) == 3 end, 10_000)

      walk_to(zone, player, 75.0)
      assert eventually(fn -> crawlers(zone) == [] end, 5_000)
      assert script_errors(zone) == []
    end
  end

  defp enter_at(zone, conn, distance, id, health \\ @health) do
    enter(zone, conn,
      id: id,
      position: beside(distance),
      character: [faction_id: 166, level: 46],
      health: health,
      luck: false
    )
  end

  defp beside(distance) do
    {x, y, z} = @spawner_at
    {x + distance, y, z}
  end

  defp walk_to(zone, guid, distance),
    do: Instance.player_moved(zone, guid, beside(distance), {0.0, 0.0, 0.0})

  defp health(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity.health
  end

  defp crawlers(zone) do
    zone
    |> creatures_of(@crawler, @spawner_at, 100.0)
    |> Enum.filter(&(&1.ai.state != :dead))
  end

  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end
