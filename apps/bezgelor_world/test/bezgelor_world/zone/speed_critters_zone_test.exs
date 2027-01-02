defmodule BezgelorWorld.Zone.SpeedCrittersZoneTest do
  @moduledoc """
  The touch pickups of `Zone.SpeedPads`, end to end in the Northern Wilds: a player on foot who
  runs through a Speed Boost critter (Creature2 62476, the burning figures of the Landing Site)
  gets Speed Boost (72259, MoveSpeedMultiplier x2.0 for 5 s) and the critter leaves; an Explorer
  trail marker fires for an Explorer only.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}

  @world 426
  @critter 62_476
  @boost 72_259
  # The Explorer trail marker's boost (Creature2 47945's spell).
  @trail 46_279
  @explorer 3

  @runner EntityId.player(72)
  @character %{id: 72, name: "Runner", race: 1, sex: 0, class: 1, level: 24, faction_id: 166}

  setup do
    {:ok, _pid} =
      InstanceSupervisor.start_instance(@world, 1, %{id: @world, name: "Northern Wilds"})

    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)
    {:ok, zone: {@world, 1}}
  end

  test "a player on foot running through a Speed Boost critter gets x2 run speed; the critter leaves",
       %{zone: zone} do
    state = wait_for_pads(zone)
    critters = for pad <- state.speed_pads, pad.creature_id == @critter, do: pad
    # The Landing Site alone has 15 (creature_spawns.json, world 426).
    assert length(critters) >= 15
    assert [%{on_foot: true, moving: true, despawn: true} = pad | _] = critters

    {x, y, z} = position(zone, pad.guid)
    enter(zone, {x - 6.0, y, z})

    # Through where the critter is now, on foot.
    {x, y, z} = position(zone, pad.guid)
    Instance.player_moved(zone, @runner, {x + 6.0, y, z}, {0.0, 0.0, 0.0})

    assert wait_until(fn -> has_aura?(zone, @boost) end, 3_000), "no Speed Boost aura"
    assert wait_until(fn -> despawned?(zone, pad.guid) end, 3_000), "the critter did not leave"
  end

  test "an Explorer trail marker fires for an Explorer, not for another path", %{zone: zone} do
    state = wait_for_pads(zone)
    [critter | _] = for pad <- state.speed_pads, pad.creature_id == @critter, do: pad

    # A Trailblazing marker standing still at a point (the markers aren't spawned in this zone;
    # a live unit stands in for one).
    {x, y, z} = position(zone, critter.guid)
    point = {x, y, z + 40.0}

    marker = %{
      critter
      | creature_id: 47_945,
        spell4_id: @trail,
        kind: "trailblazing",
        moving: false,
        despawn: false,
        path: "explorer",
        position: point,
        cooldown_ms: 1_000
    }

    via = Instance.via_tuple(@world, 1)
    :sys.replace_state(via, &BezgelorWorld.Zone.SpeedPads.install(&1, [marker]))

    {px, py, pz} = point
    enter(zone, {px - 6.0, py, pz})
    Instance.player_moved(zone, @runner, {px + 6.0, py, pz}, {0.0, 0.0, 0.0})
    refute wait_until(fn -> has_aura?(zone, @trail) end, 500)

    :sys.replace_state(via, fn s ->
      update_in(s.player_info[@runner], fn info ->
        Map.put(info, :path, Map.merge(Map.get(info, :path) || %{}, %{active: @explorer}))
      end)
    end)

    Instance.player_moved(zone, @runner, {px - 6.0, py, pz}, {0.0, 0.0, 0.0})
    assert wait_until(fn -> has_aura?(zone, @trail) end, 3_000), "no Trailblazing aura"
  end

  test "two Cloudblazing markers give an Explorer two stacks of run speed", %{zone: zone} do
    state = wait_for_pads(zone)
    [critter | _] = for pad <- state.speed_pads, pad.creature_id == @critter, do: pad
    {x, y, z} = position(zone, critter.guid)

    # (Two live units stand in for the markers, which aren't spawned in this zone.)
    guids = for {guid, _} <- Enum.take(creatures(zone).creatures, 2), do: guid

    markers =
      for {guid, n} <- Enum.with_index(guids) do
        %{
          critter
          | guid: guid,
            creature_id: 60_274,
            spell4_id: 70_728,
            kind: "trailblazing",
            moving: false,
            despawn: false,
            path: "explorer",
            position: {x + 20.0 * n, y, z + 40.0},
            cooldown_ms: 10_000
        }
      end

    via = Instance.via_tuple(@world, 1)
    :sys.replace_state(via, &BezgelorWorld.Zone.SpeedPads.install(&1, markers))
    enter(zone, {x - 10.0, y, z + 40.0})

    :sys.replace_state(via, fn s ->
      update_in(s.player_info[@runner], fn info ->
        Map.put(info, :path, Map.merge(Map.get(info, :path) || %{}, %{active: @explorer}))
      end)
    end)

    Instance.player_moved(zone, @runner, {x + 10.0, y, z + 40.0}, {0.0, 0.0, 0.0})
    assert wait_until(fn -> has_aura?(zone, 70_728) end, 3_000), "no Cloudblazing aura"
    Instance.player_moved(zone, @runner, {x + 30.0, y, z + 40.0}, {0.0, 0.0, 0.0})

    speed = fn ->
      auras = Map.get(:sys.get_state(via).player_info[@runner], :auras) || %{}

      for {_, %{spell4_id: 70_728, modifier: %{property: 100}} = aura} <- auras,
          do: {Map.get(aura, :stacks, 1), aura}
    end

    assert wait_until(fn -> match?([{2, _}], speed.()) end, 3_000), inspect(speed.())
    [{2, aura}] = speed.()

    assert_in_delta BezgelorWorld.Spell.PropertyModifiers.apply(%{100 => 1.0}, [aura], 1)[100],
                    1.4,
                    1.0e-5
  end

  defp connection do
    spawn_link(fn ->
      loop = fn loop ->
        receive do
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, position) do
    player = %Entity{
      guid: @runner,
      type: :player,
      name: "Runner",
      level: 24,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 1_000,
      max_health: 1_000
    }

    :ok = Instance.enter(zone, player, @character, connection())
  end

  defp position(zone, guid) do
    creature = Creatures.get(creatures(zone), guid, System.monotonic_time(:millisecond))
    creature.entity.position
  end

  defp despawned?(zone, guid) do
    case Map.get(creatures(zone).creatures, guid) do
      %{despawned: true} -> true
      _ -> false
    end
  end

  defp creatures({world, instance}),
    do: :sys.get_state(Instance.via_tuple(world, instance)).zone_creatures

  defp has_aura?(zone, spell4_id),
    do: Enum.any?(Instance.spell_state(zone, @runner)[:auras] || [], &(&1.spell4_id == spell4_id))

  defp wait_for_pads({world, instance}) do
    via = Instance.via_tuple(world, instance)
    assert wait_until(fn -> :sys.get_state(via).speed_pads != [] end, 20_000)
    :sys.get_state(via)
  end

  defp wait_until(fun, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_wait(fun, deadline)
  end

  defp do_wait(fun, deadline) do
    cond do
      fun.() ->
        true

      System.monotonic_time(:millisecond) > deadline ->
        false

      true ->
        Process.sleep(20)
        do_wait(fun, deadline)
    end
  end
end
