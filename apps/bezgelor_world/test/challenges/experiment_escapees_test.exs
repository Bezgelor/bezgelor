defmodule BezgelorWorld.Challenges.ExperimentEscapeesTest do
  @moduledoc """
  GitHub #3208, #3211: Experiment Escapees (challenge 703, Illium) had no creature to use its Capture Net (Spell4 42120)
  on. The four kinds it counts stand where Jabbithole's users saw them (`designed_spawns.json`;
  docs/design/designed-values.md, "The creatures of Experiment Escapees").
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3]

  alias BezgelorWorld.Challenge

  @moduletag timeout: 240_000

  @escapees 703
  @net 42_120
  @illium 2191
  # Jabbit, Rowsdower, Vind, Splorg
  @kinds [40_540, 40_570, 40_593, 40_599]
  # The middle of the places, and the client's marker of the challenge (WorldLocation2 32516).
  @city {-3300.0, -895.0, -650.0}
  @gardens {-3121.35, -904.44, -705.5}

  setup do
    zone =
      start_zone(
        scripts: nil,
        world_id: 22,
        instance_id: 987_000 + System.unique_integer([:positive]),
        load_timeout: 120_000
      )

    {:ok, zone: zone}
  end

  test "its creatures stand in Illium, and the net used on one counts and takes it away", %{
    zone: zone
  } do
    assert Challenge.ability_spell(@escapees) == @net

    for kind <- @kinds,
        do: assert(creatures_of(zone, kind, @city, 600.0) != [], "no creature #{kind}")

    # Enough for the gold medal (30), with the ones on their way back.
    assert @kinds |> Enum.flat_map(&creatures_of(zone, &1, @city, 600.0)) |> length() > 40

    # In the Luminous Gardens, where the client's map marks the challenge.
    assert [unit | _] = Enum.flat_map(@kinds, &creatures_of(zone, &1, @gardens, 100.0))
    {x, y, z} = unit.entity.position

    player =
      enter_sturdy(zone, connection(),
        id: 87_000 + System.unique_integer([:positive]),
        position: {x + 3.0, y, z},
        character: [level: 20, faction_id: 166, world_zone_id: @illium]
      )

    Instance.zone_entered(zone, player, @illium)

    assert eventually(
             fn -> match?(%{unlocked: true}, challenges(zone, player).records[@escapees]) end,
             5_000
           )

    # Started from the challenge log.
    Instance.activity(
      zone,
      player,
      {:challenge, %{challenge_id: @escapees, choice: :activate, data: 0}}
    )

    assert eventually(fn -> count(zone, player) == 0 end, 5_000), "it did not start"

    Instance.cast_objective_ability(zone, player, %{
      spell4_id: @net,
      target_id: unit.entity.guid,
      client_cast_id: 7
    })

    assert eventually(fn -> count(zone, player) == 1 end, 10_000), "the cast did not count"
    # The net's DespawnUnit row: the creature is gone until its respawn time has passed.
    assert eventually(fn -> gone?(zone, unit.entity.guid) end, 5_000)
    assert script_errors(zone) == []
  end

  defp challenges(zone, player), do: activity(zone, {:player_challenges, player}).challenges

  defp count(zone, player) do
    case challenges(zone, player).active[@escapees] do
      %{count: n} -> n
      _ -> nil
    end
  end

  defp gone?(zone, guid), do: match?(%{despawned: true}, Instance.get_creature(zone, guid))
end
