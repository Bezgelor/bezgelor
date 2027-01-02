defmodule BezgelorWorld.Challenges.SnowballFightTest do
  @moduledoc """
  GitHub #2750: "Snow's Fall: Snowball Fight" (challenge 286, Wigwalli Playgrounds, Whitevale), "Hit Lopp
  children with snowballs before time runs out". Its spell 31138 is aimed at the ground (25 m, a 5 m
  circle: Spell4Telegraph 7453, TelegraphDamage 3958). In a retail recording each throw counted the
  children it hit, one or two, and not the throw (docs/design/designed-values.md).
  """
  use BezgelorWorld.ScriptCase, async: false

  @snowball_fight 286
  @snowball 31_138
  # The reward pane's units (TargetGroup 2694), and the Snow Pile, which is not one.
  @lopp_child 25_364
  @other_lopp_child 25_369
  @snow_pile 25_366

  @moduletag timeout: 120_000

  # The client's own creatures, which only a script of the zone sends out.
  defmodule Playground do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:spawn, {creature_id, position}, _ctx),
      do: [{:spawn, creature_id, position, []}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  test "a snowball counts each Lopp child in its circle, and none outside it" do
    zone = start_zone(scripts: [{:map, :all, Playground, nil}])

    guid =
      enter(zone, connection(),
        id: 79_000 + System.unique_integer([:positive]),
        position: {0.0, 0.0, 0.0},
        character: [level: 27]
      )

    for {creature, at} <- [
          {@lopp_child, {15.0, 0.0, 0.0}},
          {@other_lopp_child, {16.0, 0.0, 1.0}},
          {@snow_pile, {15.0, 0.0, 1.0}},
          {@lopp_child, {-15.0, 0.0, 0.0}}
        ] do
      Instance.scripts(zone, {:signal_maps, :spawn, {creature, at}})
      assert eventually(fn -> creatures_of(zone, creature, at, 0.5) != [] end, 5_000)
    end

    assert activity(zone, {:challenge, guid, :unlock, @snowball_fight, 1}) == :ok
    assert activity(zone, {:challenge, guid, :activate, @snowball_fight, 1}) == :ok
    assert count(zone, guid) == 0

    throw_at(zone, guid, {15.0, 0.0, 0.0})

    assert eventually(fn -> count(zone, guid) == 2 end, 3_000),
           "a throw at two children counted #{count(zone, guid)}"

    # It stays at two: nothing else of the throw counts.
    collect_packets(500)
    assert count(zone, guid) == 2
  end

  defp throw_at(zone, guid, point) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @snowball,
      target_id: 0,
      client_cast_id: 7,
      ground_position: point
    })
  end

  defp count(zone, guid),
    do: activity(zone, {:player_challenges, guid}).challenges.active[@snowball_fight].count
end
