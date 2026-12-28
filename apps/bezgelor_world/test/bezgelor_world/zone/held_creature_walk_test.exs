defmodule BezgelorWorld.Zone.HeldCreatureWalkTest.Driver do
  @moduledoc false
  # Puts a creature in the zone, one that starts no fight with the player who stands there, and has it patrol, as a
  # test names. (Kraggar is a world boss: without the flag he fights first, and the walk waits for the end of the fight.)
  use BezgelorWorld.Script

  @creature 26_732

  @impl true
  def on_signal(:walk, {home, points, opts}, _ctx),
    do: [
      {:spawn, @creature, home, tag: :walker},
      {:set_flags, {:spawned, :walker}, %{passive: true}},
      {:patrol, {:spawned, :walker}, points, opts}
    ]

  def on_signal(:stand, home, _ctx),
    do: [
      {:spawn, @creature, home, tag: :walker},
      {:set_flags, {:spawned, :walker}, %{passive: true}}
    ]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Zone.HeldCreatureWalkTest do
  @moduledoc """
  A creature that walks its own patrol or wanders, in a zone of its own, and is held by crowd control that stops it
  acting (`BezgelorWorld.Zone.CreatureCombat.incapacitated?/2`: Stun 0, Hold 7, ...): it stops where it is within a
  tick, stays there while the crowd control lasts, and goes on to the same waypoint (or wanders again) after it.
  Before, the creature's AI went on moving it through the crowd control (it was told to stop once, when the
  crowd control landed, and the next leg or wander began again).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Zone.HeldCreatureWalkTest.Driver
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @creature 26_732
  @home {100.0, 0.0, 100.0}
  @goal {120.0, 0.0, 100.0}
  # CCState: Stun 0, Hold 7.
  @stun 0
  @hold 7

  setup do
    # A world with no captured units: it loads at once, and nothing else walks or fights in it.
    world_id = 970_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: world_id, scripts: [{:map, [world_id], Driver, nil}])

    enter(zone, connection(), position: @home)
    {:ok, zone: zone}
  end

  defp walker(zone) do
    case creatures_of(zone, @creature, @home, 200.0) do
      [c] -> c
      other -> flunk("expected one walker, got #{length(other)}")
    end
  end

  defp where(zone), do: walker(zone).entity.position

  # Where it has got to on its way (its entity's position is where the leg ends).
  defp walks_at(zone),
    do: CreatureCombat.current_position(walker(zone), System.monotonic_time(:millisecond))

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))

  # The crowd control as an aura of the creature, for `ms` from now.
  defp hold(zone, cc, ms) do
    guid = walker(zone).entity.guid
    expires = System.monotonic_time(:millisecond) + ms

    Instance.update_creature(zone, guid, fn creature ->
      aura = %{
        effect_unique_id: System.unique_integer([:positive]),
        effect_id: 1,
        spell4_id: 58_591,
        type: 17,
        cc_state: cc,
        caster_guid: guid,
        cast_id: System.unique_integer([:positive]),
        duration: ms,
        applied_at: System.monotonic_time(:millisecond),
        expires_at: expires
      }

      Map.put(
        creature,
        :auras,
        Map.put(Map.get(creature, :auras) || %{}, aura.effect_unique_id, aura)
      )
    end)
  end

  defp patrol(zone) do
    trigger(zone, "Driver", :on_signal, [
      :walk,
      {@home, [@home, @goal], [speed: 4.0, pause_ms: 0]}
    ])

    assert eventually(fn -> walker(zone).ai.state == :patrol end, 5_000)
    # It was walking: a second on, it has left its place.
    assert eventually(fn -> dist(where(zone), @home) > 1.0 end, 3_000) ||
             flunk("the patrolling creature does not move")
  end

  for {name, cc} <- [stun: @stun, hold: @hold] do
    test "a patrolling creature held by #{name} stops, stays, and walks on to its waypoint", %{
      zone: zone
    } do
      patrol(zone)
      hold(zone, unquote(cc), 3_000)

      # It stops within a tick (1 s) where it is, and stays while the crowd control lasts.
      Process.sleep(1_200)
      stopped = where(zone)

      assert dist(stopped, @home) > 0.5 and dist(stopped, @goal) > 0.5,
             "it stopped at its start or goal"

      Process.sleep(1_000)
      assert where(zone) == stopped, "the held creature walked on"

      # After the crowd control it goes on to the same waypoint.
      assert eventually(fn -> dist(where(zone), @goal) < 1.0 end, 12_000) ||
               flunk("the creature did not reach its waypoint: #{inspect(where(zone))}")
    end
  end

  for mode <- [:cyclic, :one_shot] do
    test "a creature held on the second leg of a #{mode} route goes on along the route", %{zone: zone} do
      {corner, far} = {{112.0, 0.0, 100.0}, {112.0, 0.0, 118.0}}

      trigger(zone, "Driver", :on_signal, [
        :walk,
        {@home, [@home, corner, far, {100.0, 0.0, 118.0}],
         [speed: 6.0, pause_ms: 0, mode: unquote(mode)]}
      ])

      assert eventually(fn -> dist(walks_at(zone), {112.0, 0.0, 108.0}) < 4.0 end, 15_000) ||
               flunk("the creature is never on its second leg: #{inspect(walks_at(zone))}")

      hold(zone, @stun, 2_000)

      # It reaches the corner it was walking to, and leaves the line to it nowhere on the way.
      assert eventually(
               fn ->
                 {x, _, _} = at = walks_at(zone)
                 near = dist(at, far)
                 assert near < 1.5 or abs(x - 112.0) < 0.1, "it left its route at #{inspect(at)}"
                 near < 1.5
               end,
               12_000
             ) || flunk("the creature did not reach its waypoint: #{inspect(walks_at(zone))}")
    end
  end

  for {name, cc} <- [stun: @stun, hold: @hold] do
    test "a wandering creature held by #{name} stops, stays, and wanders again", %{zone: zone} do
      trigger(zone, "Driver", :on_signal, [:stand, @home])
      guid = walker(zone).entity.guid

      Instance.update_creature(zone, guid, fn c ->
        %{
          c
          | ai: %{
              c.ai
              | wander_enabled: true,
                wander_range: 25.0,
                wander_cooldown: 300,
                spawn_position: @home
            }
        }
      end)

      assert eventually(fn -> walker(zone).ai.state == :wandering end, 10_000) ||
               flunk("the creature does not wander")

      assert eventually(fn -> dist(where(zone), @home) > 0.5 end, 5_000) ||
               flunk("the wandering creature does not move")

      hold(zone, unquote(cc), 4_000)
      Process.sleep(1_200)
      stopped = where(zone)
      Process.sleep(1_500)
      assert where(zone) == stopped, "the held creature wandered on"

      # After the crowd control it wanders again.
      assert eventually(fn -> where(zone) != stopped end, 12_000) ||
               flunk("the creature did not wander again")
    end
  end
end
