defmodule BezgelorWorld.Scripts.BiophageIncubatorTest do
  @moduledoc """
  "Incorruptible" (challenge 657, Spineridge in Southern Grimvault) counts the Bio-Phage Illusions (Creature2 39516), which
  stood nowhere, and the captured Bio-Phage Incubators (39513) did nothing. The challenge starts as a player walks into its
  circle; while it runs, whoever comes near an incubator is infected and has an illusion to fight
  (`BezgelorWorld.Scripts.BiophageIncubator`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3]

  @moduletag timeout: 180_000

  alias BezgelorWorld.Scripts.BiophageIncubator
  alias BezgelorWorld.Zone.Instance

  @world 1061
  @challenge 657
  @incubator 39_513
  @illusion 39_516
  @biophage 41_500
  # The challenge's marker (WorldLocation2 44542, 150 m).
  @spineridge_nest 2128
  @spineridge {2005.0, -962.0, -1761.0}
  # 226 m from it, and 60 m from every incubator.
  @outside {1845.0, -962.0, -1920.0}

  setup do
    zone =
      start_zone(
        scripts: nil,
        world_id: @world,
        instance_id: 983_000 + System.unique_integer([:positive])
      )

    {:ok, zone: zone, incubators: creatures_of(zone, @incubator, @spineridge, 150.0)}
  end

  # A player in Spineridge, outside the challenge's circle and away from every incubator.
  defp join(zone, opts \\ []) do
    conn = connection()
    # Its client has the incubators: a unit's casts go to those who do.
    for %{entity: %{guid: guid}} <- creatures_of(zone, @incubator, @spineridge, 150.0),
        do: BezgelorWorld.CreatureViewers.add(guid, conn)

    player =
      enter_sturdy(zone, conn,
        id: 83_000 + System.unique_integer([:positive]),
        position: @outside,
        character: [level: 48]
      )

    # Its area puts the challenge in the log.
    if Keyword.get(opts, :in_log, true) do
      Instance.zone_entered(zone, player, @spineridge_nest)

      assert eventually(
               fn -> match?(%{unlocked: true}, challenges(zone, player).records[@challenge]) end,
               5_000
             )

      # Where the player stands has been seen once: what follows is a walk in.
      assert eventually(fn -> challenges(zone, player).inside != nil end, 5_000)
      assert count(zone, player) == nil
    end

    player
  end

  defp go_to(zone, player, %{entity: %{position: {x, y, z}}}),
    do: Instance.player_moved(zone, player, {x + 2.0, y, z}, nil)

  # The fullest cluster: another incubator within reach of the same spot.
  defp crowded(incubators) do
    Enum.max_by(incubators, fn a ->
      Enum.count(incubators, &(distance(a, &1) <= 4.0))
    end)
  end

  defp illusions(zone, player) do
    for c <- creatures_of(zone, @illusion, @spineridge, 400.0),
        c.ai.state != :dead,
        c.spawn_def[:only_for] == player,
        do: c
  end

  defp challenges(zone, player), do: activity(zone, {:player_challenges, player}).challenges

  defp count(zone, player) do
    case challenges(zone, player).active[@challenge] do
      %{count: n} -> n
      _ -> nil
    end
  end

  # What a failure says of the player and the incubator beside them.
  defp seen(zone, player, incubator) do
    state = challenges(zone, player)
    {:ok, entity} = Instance.get_entity(zone, player)

    %{
      at: entity.position,
      incubator: incubator.entity.position,
      inside: state.inside,
      walked_in: state.walked_in,
      count: count(zone, player),
      viewers: BezgelorWorld.CreatureViewers.viewers(incubator.entity.guid),
      illusions: Enum.map(illusions(zone, player), &{&1.entity.position, &1.ai.state}),
      errors: script_errors(zone)
    }
  end

  test "a player walks in, is infected at the incubators, fells fifteen illusions and wins gold",
       %{
         zone: zone,
         incubators: incubators
       } do
    assert length(incubators) >= 15
    player = join(zone)

    for {incubator, n} <- incubators |> Enum.take(15) |> Enum.with_index(1) do
      go_to(zone, player, incubator)

      if n == 1 do
        try do
          await_spell_start([@biophage], 5_000)
        rescue
          e in ExUnit.AssertionError ->
            flunk("#{e.message}: #{inspect(seen(zone, player, incubator), limit: 60)}")
        end

        assert count(zone, player) == 0
      end

      assert eventually(fn -> illusions(zone, player) != [] end, 10_000), "no illusion #{n}"
      [illusion | _] = illusions(zone, player)
      # It is at the heels of the one it is for.
      assert eventually(
               fn ->
                 match?(%{^player => _}, threat(zone, illusion))
               end,
               5_000
             )

      damage(zone, illusion.entity.guid, player, 100_000_000)

      if n < 15,
        do: assert(eventually(fn -> count(zone, player) == n end, 5_000), "illusion #{n}")
    end

    assert eventually(
             fn ->
               match?(
                 %{completion_count: 1, best_tier: 3},
                 challenges(zone, player).records[@challenge]
               )
             end,
             5_000
           )

    assert script_errors(zone) == []
  end

  # A pet of the player's draws it off, or it walks home: it is their illusion still.
  test "no second illusion while the player's own is near them and leaves them alone", %{
    zone: zone,
    incubators: incubators
  } do
    player = join(zone)
    go_to(zone, player, crowded(incubators))
    assert eventually(fn -> length(illusions(zone, player)) == 1 end, 5_000)
    [%{entity: %{guid: guid}}] = illusions(zone, player)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        c
        |> Map.put(
          :script_flags,
          Map.merge(Map.get(c, :script_flags) || %{}, %{never_fights: true, passive: true})
        )
        |> put_in([:ai, Access.key(:threat_table)], %{})
      end)

    assert eventually(
             fn -> not match?([%{ai: %{state: :combat}}], illusions(zone, player)) end,
             5_000
           )

    # (The infection itself lasts 2 s, the incubators look every second and rest 15 s.)
    refute eventually(
             fn -> length(illusions(zone, player)) > 1 end,
             BiophageIncubator.rest_ms() + 5_000
           )

    assert [%{entity: %{guid: ^guid}, ai: %{state: state}}] = illusions(zone, player)
    assert state != :combat
    assert script_errors(zone) == []
  end

  test "one illusion at a time, and none for who has just done the challenge", %{
    zone: zone,
    incubators: incubators
  } do
    player = join(zone)
    crowded = crowded(incubators)
    go_to(zone, player, crowded)
    assert eventually(fn -> length(illusions(zone, player)) == 1 end, 5_000)
    refute eventually(fn -> length(illusions(zone, player)) > 1 end, 4_000)

    assert :ok = activity(zone, {:challenge, player, :advance, @challenge, 15})
    assert eventually(fn -> count(zone, player) == nil end, 5_000)
    assert eventually(fn -> illusions(zone, player) == [] end, 5_000)

    far = Enum.max_by(incubators, &distance(crowded, &1))
    go_to(zone, player, far)
    refute eventually(fn -> illusions(zone, player) != [] end, 4_000)
    assert script_errors(zone) == []
  end

  test "who gives the challenge up and stays is left alone, and infected again once it runs", %{
    zone: zone,
    incubators: incubators
  } do
    player = join(zone)
    # Well inside the circle, where the client offers the start.
    go_to(zone, player, Enum.min_by(incubators, &distance(&1.entity.position, @spineridge)))
    assert eventually(fn -> illusions(zone, player) != [] end, 10_000)

    # The illusion goes with the challenge, and no other comes.
    assert :ok = activity(zone, {:challenge, player, :abandon, @challenge, 0})
    assert eventually(fn -> illusions(zone, player) == [] end, 5_000)

    refute eventually(
             fn -> illusions(zone, player) != [] end,
             BiophageIncubator.rest_ms() + 3_000
           )

    assert count(zone, player) == nil

    # Again from the log, as the client asks for it (ClientChallengeChoice).
    Instance.activity(zone, player, {:challenge, %{challenge_id: @challenge, choice: :activate}})
    assert eventually(fn -> count(zone, player) == 0 end, 5_000)
    assert eventually(fn -> illusions(zone, player) != [] end, 10_000)
    assert script_errors(zone) == []
  end

  test "outside the circle, with the challenge only in the log, a player is left alone", %{
    zone: zone
  } do
    player = join(zone)

    # One of the 68 that stand outside it.
    [far | _] =
      for %{entity: %{position: at}} = c <- creatures_of(zone, @incubator, @spineridge, 500.0),
          distance(at, @spineridge) > 170.0,
          do: c

    go_to(zone, player, far)
    refute eventually(fn -> illusions(zone, player) != [] end, 4_000)
    assert count(zone, player) == nil
  end

  test "a player without the challenge is left alone", %{zone: zone, incubators: [first | _]} do
    player = join(zone, in_log: false)
    go_to(zone, player, first)
    refute eventually(fn -> illusions(zone, player) != [] end, 4_000)
  end

  defp threat(zone, %{entity: %{guid: guid}}) do
    zone
    |> creatures_of(@illusion, @spineridge, 400.0)
    |> Enum.find_value(%{}, &(&1.entity.guid == guid && &1.ai.threat_table))
  end

  defp distance(%{entity: %{position: a}}, %{entity: %{position: b}}), do: distance(a, b)

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
