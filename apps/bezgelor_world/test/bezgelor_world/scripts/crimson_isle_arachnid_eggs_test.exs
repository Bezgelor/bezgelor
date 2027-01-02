defmodule BezgelorWorld.Scripts.CrimsonIsleArachnidEggsTest do
  @moduledoc """
  GitHub #983: "Egg Smasher" (challenge 253, Crimson Isle) asks for Arachnid Eggs (Creature2 24716). Players ran
  over them as in Coldburrow Cavern: the client played the squish, the eggs stayed and nothing counted; only an
  attack broke one. Walking over an egg (`BezgelorWorld.Scripts.CrimsonIsleArachnidEggs`) kills it for that player.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Registry

  @egg 24_716
  # A captured egg with no other within 5 m.
  @egg_at {-7338.865, -987.2319, -450.7458}

  setup do
    # The scripts of the egg as the server finds them.
    scripts =
      for {module, args} <- Registry.lookup(:creature, @egg),
          do: {:creature, [@egg], module, args}

    {:ok,
     zone:
       start_zone(
         world_id: 870,
         instance_id: 850_000 + System.unique_integer([:positive]),
         scripts: scripts
       )}
  end

  test "walking over an egg smashes it, passing at a distance does not", %{zone: zone} do
    {x, y, z} = @egg_at
    assert [%{entity: %{guid: egg}}] = creatures_of(zone, @egg, @egg_at, 1.0)

    player =
      enter(zone, connection(), position: {x + 6.0, y, z}, character: [faction_id: 166, race: 12])

    Process.sleep(1_000)
    assert alive?(zone, egg)

    Instance.player_moved(zone, player, @egg_at, nil)
    assert eventually(fn -> not alive?(zone, egg) end, 5_000), "the egg stands"
    assert script_errors(zone) == []
  end

  test "a fast mount's step across the egg, out of its range at both ends, smashes it", %{
    zone: zone
  } do
    {x, y, z} = @egg_at
    assert [%{entity: %{guid: egg}}] = creatures_of(zone, @egg, @egg_at, 1.0)

    player =
      enter(zone, connection(), position: {x + 4.0, y, z}, character: [faction_id: 166, race: 12])

    Process.sleep(500)
    assert alive?(zone, egg)

    Instance.player_moved(zone, player, {x - 4.0, y, z}, nil)
    assert eventually(fn -> not alive?(zone, egg) end, 5_000), "the egg stands"
    assert script_errors(zone) == []
  end

  test "an egg's death counts for Egg Smasher" do
    alias BezgelorWorld.Challenge
    {s, _} = Challenge.unlock(%Challenge{}, 253, 0)
    {s, _} = Challenge.activate(s, 253, 1_000, %{force: true})
    {s, _} = Challenge.event(s, {:kill, @egg, Challenge.creature_groups(@egg)}, 2_000)
    assert s.active[253].count == 1
  end

  defp alive?(zone, guid) do
    case Instance.get_creature(zone, guid) do
      %{entity: %{health: health}} -> health > 0
      _ -> false
    end
  end
end
