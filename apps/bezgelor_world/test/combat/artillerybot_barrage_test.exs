defmodule BezgelorWorld.Combat.ArtillerybotBarrageTest do
  @moduledoc """
  The Artillerybot's Barrage against its tooltip (text 465895): physical damage to 10 foes within 10 m
  of the target every 0.5 s for 3 s, fired by the bot.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @artillerybot 27_002
  @health 1_000_000_000

  setup do
    {zone, world_id} = start_zone()

    engineer =
      enter_player(zone, 1,
        class: 2,
        position: @pos,
        level: 50,
        health: 100_000_000,
        report: false
      )

    %{zone: zone, world_id: world_id, engineer: engineer}
  end

  # The foes stand where they are put, so that only the distances decide who is hit.
  defp foe(world_id, distance) do
    guid = spawn_creature(world_id, ahead(@pos, 0.0, distance), level: 50, health: @health)

    :ok =
      Instance.update_creature(
        {world_id, 1},
        guid,
        &Map.put(&1, :script_flags, %{stationary: true})
      )

    guid
  end

  defp lost(zone, guid), do: @health - creature(zone, guid).entity.health

  # Each distinct health seen on the way down is one hit.
  defp hits(zone, guid, ms) do
    stop = System.monotonic_time(:millisecond) + ms

    Stream.repeatedly(fn ->
      Process.sleep(20)
      lost(zone, guid)
    end)
    |> Stream.take_while(fn _ -> System.monotonic_time(:millisecond) < stop end)
    |> Enum.uniq()
    |> Enum.count(&(&1 > 0))
  end

  defp summon(zone, engineer) do
    cast(zone, engineer, @artillerybot, engineer)
    eventually(fn -> map_size(zone_state(zone).player_info[engineer][:pets] || %{}) == 1 end)
    # The button is Barrage while the bot is out; past the summon's 1 s cooldown.
    Process.sleep(1200)
  end

  test "the bot hits the foes round the target every 0.5 s for 3 s", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    beside_bot = foe(world_id, 5.0)
    npc = foe(world_id, 20.0)
    near = foe(world_id, 25.0)
    far = foe(world_id, 34.0)
    summon(zone, engineer)

    # The foe beside the bot fights its owner, whom the bot has begun to help on Assist: Passive, and its shots land.
    Instance.pet_order(zone, engineer, {:stance, 0, 4})
    Process.sleep(1_000)
    before = lost(zone, beside_bot)
    Instance.set_target(zone, engineer, npc)
    cast(zone, engineer, @artillerybot, npc, 2)

    # Only Barrage reaches the foe beside the target: the bot's own attack hits one.
    count = hits(zone, near, 5_000)
    assert count in 6..7, "Barrage hit the foe 5 m from its target #{count} times"
    assert lost(zone, npc) > 0, "Barrage did not hit its target"
    assert lost(zone, far) == 0, "Barrage hit a foe 14 m from its target"

    assert lost(zone, beside_bot) == before,
           "Barrage hit a foe beside the bot, 15 m from its target"
  end

  test "pressed with no unit targeted, the bot fires at the foe the press found", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    npc = foe(world_id, 20.0)
    near = foe(world_id, 25.0)
    summon(zone, engineer)
    cast(zone, engineer, @artillerybot, 0, 2)

    count = hits(zone, near, 5_000)
    assert count in 6..7, "Barrage hit the foe beside the one it found #{count} times"
    assert lost(zone, npc) > 0, "Barrage did not hit the foe it found"
  end

  # Stay keeps the bot out of the fight (text 563861); its button is an order.
  test "on Stay the bot fires its Barrage when told to, and nothing after it", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    npc = foe(world_id, 20.0)
    near = foe(world_id, 25.0)
    summon(zone, engineer)
    Instance.pet_order(zone, engineer, {:stance, 0, 2})
    Instance.set_target(zone, engineer, npc)
    cast(zone, engineer, @artillerybot, npc, 2)

    count = hits(zone, near, 5_000)
    assert count in 6..7, "Barrage hit the foe 5 m from its target #{count} times"

    before = lost(zone, npc)
    assert before > 0, "Barrage did not hit its target"
    Process.sleep(4_000)
    assert lost(zone, npc) == before, "the bot on Stay went on with its own attack"
  end

  test "pressed with a friend selected, the bot fires at the foe the press found", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    npc = foe(world_id, 20.0)
    near = foe(world_id, 25.0)
    friend = spawn_creature(world_id, ahead(@pos, 0.0, -10.0), level: 50, faction: 170)
    summon(zone, engineer)
    Instance.set_target(zone, engineer, friend)
    cast(zone, engineer, @artillerybot, friend, 2)

    count = hits(zone, near, 5_000)
    assert count in 6..7, "Barrage hit the foe beside the one it found #{count} times"
    assert lost(zone, npc) > 0, "Barrage did not hit the foe it found"
  end
end
