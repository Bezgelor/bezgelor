defmodule BezgelorWorld.Combat.MeleeCloseInTerrainTest do
  @moduledoc """
  Issue 1617 at the Plagued Strawgrazer Bull's own spawns: every captured spawn of Creature2 24115
  in world 22 (Auroria, the Western map), on the client's terrain (`BezgelorData.Terrain`, so
  line of sight and the ground are those of the map). A level 14 player stands 11 m in front of
  the Bull, on the ground; the Bull notices them, closes to its reach and its swing lands
  (`BezgelorWorld.Combat.MeleeCloseInTest` has the same fight on flat empty ground).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{AI, Telegraph}
  alias BezgelorData.{Store, Terrain}
  alias BezgelorWorld.Zone.CreatureCombat

  @moduletag :terrain
  @moduletag timeout: 300_000

  @world 22
  @bull 24_115
  @health 1_000_000
  # Roan Auto-Attack #1 (5 m) plus half of both hit radii (1 and 1).
  @reach 5.0 + 0.5 * (1.0 + 1.0)
  @park {-9_000.0, 0.0, -9_000.0}

  setup do
    if Terrain.map_name(@world) == nil or Terrain.height_at(@world, -2450.0, -1616.0) == nil,
      do: flunk("no terrain for world #{@world} (BEZGELOR_TERRAIN_DIR)")

    zone = start_zone(world_id: @world, instance_id: 730_000 + System.unique_integer([:positive]))
    {:ok, zone: zone}
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp distance({x, y, z}, {px, py, pz}),
    do: :math.sqrt((x - px) * (x - px) + (y - py) * (y - py) + (z - pz) * (z - pz))

  defp spawns do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(@world)
    spawns |> Enum.filter(&(&1.creature_id == @bull)) |> Enum.sort_by(& &1.id)
  end

  defp tuple([x, y, z]), do: {x / 1, y / 1, z / 1}
  defp tuple({_, _, _} = p), do: p

  # The zone's own Bull of each spawn (the nearest Bull to its spot), found before any is moved.
  defp bulls(zone, spawns) do
    Map.new(spawns, fn spawn ->
      at = tuple(spawn.position)

      bull =
        zone
        |> Instance.creatures_in_range(at, 15.0, false)
        |> Enum.filter(&(&1.entity.creature_id == @bull))
        |> Enum.min_by(&distance(&1.entity.position, at), fn -> nil end)

      assert bull, "no Bull at spawn #{spawn.id}, #{inspect(at)}"
      {spawn.id, bull.entity.guid}
    end)
  end

  # The Bull put back on its spot (standing, out of any fight), and every other unit within 80 m
  # sent far away, so that only this Bull fights.
  defp alone(zone, guid, at) do
    near = Instance.creatures_in_range(zone, at, 80.0, false)

    for c <- near, c.entity.guid != guid do
      :ok =
        Instance.update_creature(zone, c.entity.guid, fn c ->
          %{c | entity: %{c.entity | position: @park}, ai: AI.new(@park, wander_enabled: false)}
          |> Map.put(:spawn_position, @park)
          |> Map.delete(:leash_position)
          |> Map.put(:move, nil)
        end)
    end

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        %{
          c
          | entity: %{c.entity | position: at, level: 14},
            ai: AI.new(at, wander_enabled: false)
        }
        |> Map.put(:spawn_position, at)
        |> Map.delete(:leash_position)
        |> Map.put(:move, nil)
      end)

    guid
  end

  # Every spawn in turn: `{spawn, noticed?, in reach?, swing landed?, distance at the end, the
  # player's height over the Bull}` for those that failed.
  defp sweep(zone) do
    spawns = spawns()
    assert length(spawns) == 21
    guids = bulls(zone, spawns)

    results =
      for {spawn, i} <- Enum.with_index(spawns) do
        at = tuple(spawn.position)
        {yaw, _, _} = tuple(spawn.rotation)
        bull = alone(zone, guids[spawn.id], at)

        {px, _, pz} = Telegraph.point_for_telegraph(at, yaw + :math.pi() / 2, 11.0)
        player_at = {px, Terrain.height_at(@world, px, pz) || elem(at, 1), pz}
        id = 64_000 + i

        guid =
          enter(zone, connection(),
            id: id,
            position: player_at,
            character: [faction_id: 166, level: 14],
            luck: false
          )

        :ok = Instance.update_entity(zone, guid, &%{&1 | health: @health, max_health: @health})

        noticed? =
          eventually(fn -> Instance.get_creature(zone, bull).ai.state == :combat end, 3_000)

        closed? =
          noticed? &&
            eventually(
              fn ->
                distance(
                  CreatureCombat.current_position(Instance.get_creature(zone, bull), now()),
                  player_at
                ) <= @reach
              end,
              5_000
            )

        swung? =
          noticed? &&
            eventually(fn -> elem(Instance.get_entity(zone, guid), 1).health < @health end, 5_000)

        left_at = CreatureCombat.current_position(Instance.get_creature(zone, bull), now())
        Instance.leave(zone, guid)

        {spawn.id, noticed? == true, closed? == true, swung? == true,
         Float.round(distance(left_at, player_at), 1),
         Float.round(elem(player_at, 1) - elem(at, 1), 1)}
      end

    Enum.reject(results, fn {_, n, c, s, _, _} -> n and c and s end)
  end

  defp assert_all(failed) do
    assert failed == [],
           "#{length(failed)} of 21 spawns " <>
             "({spawn, noticed?, in reach?, swing landed?, distance at the end, player's height over the Bull}): " <>
             inspect(failed, limit: :infinity)
  end

  test "at every captured spawn, a Bull noticed at 11 m closes in and its swing lands", %{
    zone: zone
  } do
    assert_all(sweep(zone))
  end

  test "with creature abilities on (the default outside tests), the same", %{zone: zone} do
    Application.put_env(:bezgelor_world, :creature_abilities, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :creature_abilities, false) end)
    assert_all(sweep(zone))
  end
end
