defmodule BezgelorWorld.Script.CreepingSpawnerTest do
  @moduledoc """
  GitHub #1420 (player report 895): the Creeping Spawners of the Creeping Abyss (Creature2 38054 and 58674, Southern
  Grimvault) spawned nothing. A spawner now casts Creeping Crawler Spawn (45121) when a player comes within 12 m, and
  its Creeping Crawler (46330), one at a time, attacks that player (`BezgelorWorld.Scripts.CreepingSpawner`). The
  spawner is the captured one the report was made at; nothing else stands within 60 m of it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.CreepingSpawner
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Test.SpellPacketDecode

  @moduletag timeout: 180_000

  @spawner 38_054
  @spawner_at {2827.533, -983.3788, -417.8535}
  @crawler 46_330
  @spell 45_121
  # What a player of level 46 has in quest gear, and one for the tests that stand there for long: a crawler
  # takes about three hundredths of a player's health each second.
  @health 26_000
  @sturdy 10_000_000
  @knockdown 8
  # The two that stand 11 m apart.
  @pair [{1971.713, -1052.201, -1058.203}, {1976.546, -1048.972, -1067.517}]

  # Its spell could call three. One, so that a player of the quest's level can destroy it alone.
  test "one crawler of a spawner at a time" do
    assert CreepingSpawner.most() == 1
  end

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

    test "a player who comes near is attacked by its crawler, one who stays away is not",
         ctx do
      %{zone: zone, player: player} = ctx
      far = enter_at(zone, connection(), 55.0, 9_202)

      _ = collect_packets_for(2_000)
      assert crawlers(zone) == [], "it is set off from 20 m"

      walk_to(zone, player, 8.0)
      await_spell_start(@spell, 3_000)

      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 5_000),
             "#{length(crawlers(zone))} crawlers"

      assert eventually(fn -> health(zone, player) < @health end, 20_000),
             "nobody hurt the player"

      for c <- crawlers(zone), do: assert(c.ai.target_guid == player)

      _ = collect_packets_for(1_000)
      assert health(zone, player) > 0
      assert health(zone, far) == @health
      assert script_errors(zone) == []
    end

    # The spell's own rows: a quarter circle 10 to 25 m ahead of the spawner (TelegraphDamage 4287), a knockdown of
    # 1 s and a damage row whose parameter (type 6) the server cannot read.
    test "the cast knocks down who stands 15 m ahead, after showing the area; it takes no health and sets nothing on them",
         %{zone: zone, player: player, spawner: spawner} do
      [%{entity: %{guid: ^spawner, rotation: {yaw, _, _}}}] =
        creatures_of(zone, @spawner, @spawner_at, 2.0)

      {x, y, z} = @spawner_at
      ahead = {x - 15.0 * :math.sin(yaw), y, z - 15.0 * :math.cos(yaw)}
      aside = {x + 15.0 * :math.cos(yaw), y, z - 15.0 * :math.sin(yaw)}
      struck = enter_place(zone, connection(), ahead, 9_203)
      missed = enter_place(zone, connection(), aside, 9_204)

      walk_to(zone, player, 8.0)
      start = @spell |> await_spell_start(3_000) |> SpellPacketDecode.start()
      begun = System.monotonic_time(:millisecond)
      assert Enum.any?(start.telegraphs, &(&1.telegraph_id == 4287)), "the area is not shown"
      refute down?(zone, struck), "down before the area was shown"

      assert eventually(fn -> down?(zone, struck) end, 5_000), "the cast does not strike"

      assert System.monotonic_time(:millisecond) - begun >= 1_500,
             "struck too soon to leave the area"

      assert health(zone, struck) == @health
      refute down?(zone, missed)
      refute down?(zone, player)

      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 5_000)

      assert eventually(
               fn -> Enum.all?(crawlers(zone), &(&1.ai.target_guid == player)) end,
               3_000
             )

      assert script_errors(zone) == []
    end

    test "a player four levels above it is left alone, until they hit it", ctx do
      %{zone: zone, spawner: spawner} = ctx
      high = enter_at(zone, connection(), 8.0, 9_205, @health, 50)
      _ = collect_packets_for(3_000)
      assert crawlers(zone) == [], "it is set off by a player of level 50"

      damage(zone, spawner, high, 10)
      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 8_000)
      assert eventually(fn -> Enum.all?(crawlers(zone), &(&1.ai.target_guid == high)) end, 3_000)
      assert script_errors(zone) == []
    end

    test "it notices whom any creature of its level would", %{zone: zone, spawner: spawner} do
      near = enter_at(zone, connection(), 11.5, 9_206, @health, 50)
      state = zone_state(zone)
      with_level = fn level -> put_in(state.entities[near].level, level) end

      assert noticed(state, spawner) == nil
      assert noticed(with_level.(46), spawner) == near

      # (12 m for a player of its level; a higher one it notices on contact only: 11 m, both hit radii)
      assert noticed(with_level.(47), spawner) == nil
      assert noticed(with_level.(43), spawner) == near

      low = with_level.(46)
      stealth = %{1 => %{stealth: true, spell4_id: 38_784}}
      assert noticed(put_in(low.player_info[near][:auras], stealth), spawner) == nil
      assert noticed(put_in(low.player_info[near][:taxi], %{creature_id: 1}), spawner) == nil
      assert noticed(put_in(low.player_info[near][:ghost], %{guid: 1}), spawner) == nil
      assert noticed(put_in(low.entities[near].health, 0), spawner) == nil
    end

    test "its crawlers go for the player who set it off, and for that player's group only if it fights",
         ctx do
      %{zone: zone, player: player, spawner: spawner} = ctx
      mate = enter_at(zone, connection(), 9.0, 9_207)
      stranger = enter_at(zone, connection(), 7.0, 9_208)
      {:ok, _} = Groups.form_group([9_201, 9_207], 9_201)

      on_exit(fn ->
        for cid <- [9_201, 9_207], do: Groups.leave_group(cid, Groups.group_id(cid) || 0)
        Groups.sync()
      end)

      state = zone_state(zone)

      targets = fn fighting ->
        engaged(%{state | players_in_combat: MapSet.new(fighting)}, spawner, player)
      end

      assert targets.([]) == [player]
      assert targets.([stranger]) == [player]
      assert Enum.sort(targets.([mate, stranger])) == Enum.sort([player, mate])
    end

    @tag health: @sturdy
    test "a crawler it sent out counts for nothing when killed; one of the map counts", ctx do
      %{zone: zone, player: player} = ctx
      walk_to(zone, player, 8.0)
      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 10_000)
      _ = collect_packets_for(500)

      for c <- crawlers(zone), do: damage(zone, c.entity.guid, player, 10_000_000)
      refute :server_experience_gained in opcodes(1_500)

      [wild | _] = creatures_of(zone, @crawler, {661.5659, -930.5518, -330.7607}, 40.0)
      damage(zone, wild.entity.guid, player, 10_000_000)
      assert :server_experience_gained in opcodes(1_500)
      assert script_errors(zone) == []
    end

    @tag health: @sturdy
    test "of two spawners side by side one at a time has crawlers out", %{zone: zone} do
      [{x1, y1, z1}, {x2, y2, z2}] = @pair
      between = {(x1 + x2) / 2, (y1 + y2) / 2, (z1 + z2) / 2}
      player = enter_place(zone, connection(), between, 9_209, @sturdy)
      out = fn -> crawlers(zone, between) end

      assert eventually(fn -> length(out.()) == CreepingSpawner.most() end, 10_000)
      [first] = out.() |> Enum.map(& &1.spawn_def.add_of) |> Enum.uniq()

      # (each would have cast within 2 s of the other)
      for _ <- 1..12 do
        _ = collect_packets_for(500)

        assert Enum.map(out.(), & &1.spawn_def.add_of) ==
                 List.duplicate(first, CreepingSpawner.most())
      end

      for c <- out.(), do: damage(zone, c.entity.guid, player, 10_000_000)

      # The other's turn: the first one's next cast is not due yet.
      assert eventually(fn -> length(out.()) == CreepingSpawner.most() end, 8_000)
      assert [second] = out.() |> Enum.map(& &1.spawn_def.add_of) |> Enum.uniq()
      assert second != first
      assert script_errors(zone) == []
    end

    @tag health: @sturdy
    test "there is never more than one at a time", %{zone: zone, player: player} do
      walk_to(zone, player, 8.0)
      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 10_000)

      # (the next cast is due 18 s after the first: not while the first lives)
      for _ <- 1..44 do
        _ = collect_packets_for(500)
        assert length(crawlers(zone)) == CreepingSpawner.most()
      end

      assert script_errors(zone) == []
    end

    @tag health: @sturdy
    test "a crawler that was killed is replaced, and they go with their spawner", ctx do
      %{zone: zone, player: player, spawner: spawner} = ctx
      walk_to(zone, player, 8.0)
      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 10_000)

      [first | _] = crawlers(zone)
      damage(zone, first.entity.guid, player, 10_000_000)
      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() - 1 end, 2_000)

      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 25_000),
             "not replaced"

      damage(zone, spawner, player, 10_000_000)
      assert eventually(fn -> crawlers(zone) == [] end, 3_000)
      assert script_errors(zone) == []
    end

    @tag health: @sturdy
    test "the crawlers go when everybody has left", ctx do
      %{zone: zone, player: player} = ctx
      walk_to(zone, player, 8.0)
      assert eventually(fn -> length(crawlers(zone)) == CreepingSpawner.most() end, 10_000)

      walk_to(zone, player, 75.0)
      assert eventually(fn -> crawlers(zone) == [] end, 5_000)
      assert script_errors(zone) == []
    end
  end

  defp enter_at(zone, conn, distance, id, health \\ @health, level \\ 46),
    do: enter_place(zone, conn, beside(distance), id, health, level)

  defp enter_place(zone, conn, position, id, health \\ @health, level \\ 46) do
    enter(zone, conn,
      id: id,
      position: position,
      character: [faction_id: 166, level: level],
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

  defp zone_state({world, instance}),
    do: :sys.get_state(Instance.via_tuple(world, instance), 30_000)

  defp down?(zone, guid) do
    auras = zone_state(zone).player_info[guid][:auras] || %{}
    Enum.any?(auras, fn {_, aura} -> Map.get(aura, :cc_state) == @knockdown end)
  end

  defp opcodes(ms), do: for({opcode, _} <- collect_packets_for(ms), do: opcode)

  # What the script sees in a zone's state.
  defp context(state, spawner, script_state) do
    key = {:creature, spawner, CreepingSpawner}
    Context.new(state, key, spawner, script_state, [], %{}, System.monotonic_time(:millisecond))
  end

  defp noticed(state, spawner), do: state |> context(spawner, nil) |> Context.noticed()

  # Whom the crawlers of a cast that `foe` set off attack.
  defp engaged(state, spawner, foe) do
    script_state = %{watching: true, ready_at: nil, foe: foe, hit_by: nil}
    actions = CreepingSpawner.on_cast_completed(@spell, [], context(state, spawner, script_state))
    {:engage, _, foes} = List.last(actions)
    foes
  end

  defp crawlers(zone, position \\ @spawner_at) do
    zone
    |> creatures_of(@crawler, position, 100.0)
    |> Enum.filter(&(&1.ai.state != :dead))
  end

  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end
