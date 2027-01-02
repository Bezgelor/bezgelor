defmodule BezgelorWorld.Scripts.RoanTippingTest do
  @moduledoc """
  "Roan Tipping" (challenge 138, Gallow Fields, Algoroc, #982): the Sleeping Longhorns stand where a recording of the
  retail challenge has them, a shove counts and starts the challenge, and the shoved longhorn falls over, gets up angry
  and attacks (`BezgelorWorld.Scripts.RoanTipping`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3]

  @moduletag timeout: 180_000

  alias BezgelorWorld.Scripts.RoanTipping
  alias BezgelorWorld.Zone.Instance

  @world 51
  @challenge 138
  @longhorn 19_937
  @gallow_fields {3985.0, -1045.0, -4250.0}
  @friendly 219
  @hostile 218

  setup do
    zone =
      start_zone(
        scripts: nil,
        world_id: @world,
        instance_id: 980_000 + System.unique_integer([:positive])
      )

    longhorns = creatures_of(zone, @longhorn, @gallow_fields, 200.0)
    {:ok, zone: zone, longhorns: longhorns}
  end

  defp join(zone, at, had \\ []) do
    conn = connection()
    guid = enter_sturdy(zone, conn, position: beside(at), character: [level: 10])
    # Its client has the longhorn (and those it `had`): a unit's casts go to those who do.
    for unit <- [at | had], do: BezgelorWorld.CreatureViewers.add(unit.entity.guid, conn)

    assert :ok = activity(zone, {:challenge, guid, :unlock, @challenge, 1})
    guid
  end

  defp beside(%{entity: %{position: {x, y, z}}}), do: {x + 2.0, y, z}

  defp shove(zone, player, longhorn) do
    Instance.player_moved(zone, player, beside(longhorn), nil)
    Instance.activate_unit(zone, player, longhorn.entity.guid)
  end

  defp challenges(zone, player), do: activity(zone, {:player_challenges, player}).challenges

  defp count(zone, player) do
    case challenges(zone, player).active[@challenge] do
      %{count: n} -> n
      _ -> nil
    end
  end

  defp longhorn(zone, %{entity: %{guid: guid}}) do
    zone
    |> creatures_of(@longhorn, @gallow_fields, 400.0)
    |> Enum.find(&(&1.entity.guid == guid))
  end

  defp angry?(zone, longhorn) do
    case longhorn(zone, longhorn) do
      %{entity: %{faction: @hostile}, ai: %{state: :combat}} -> true
      _ -> false
    end
  end

  # What a failure says of the longhorn and its player.
  defp seen(zone, player, at) do
    with %{entity: e, ai: ai} <- longhorn(zone, at),
         do:
           {Map.take(e, [:guid, :faction, :health, :position]), ai,
            Instance.get_entity(zone, player), script_errors(zone)}
  end

  test "six Sleeping Longhorns stand in the Gallow Fields, friendly to everybody", %{
    longhorns: longhorns
  } do
    assert length(longhorns) == 6
    assert Enum.all?(longhorns, &(&1.entity.faction == @friendly))
  end

  test "a player tips six longhorns and finishes the challenge; the first shove starts it", %{
    zone: zone,
    longhorns: [first | _] = longhorns
  } do
    player = join(zone, first, longhorns)
    assert count(zone, player) == nil

    for {longhorn, n} <- Enum.with_index(longhorns, 1) do
      shove(zone, player, longhorn)

      if n < 6 do
        assert eventually(fn -> count(zone, player) == n end, 10_000), "shove #{n} did not count"
      else
        assert eventually(
                 fn ->
                   match?(
                     %{completion_count: 1},
                     challenges(zone, player).records[@challenge]
                   )
                 end,
                 10_000
               )
      end

      # Each fights before the next is shoved, as a player meets them.
      assert eventually(fn -> angry?(zone, longhorn) end, 15_000),
             "longhorn #{n} did not get up: #{inspect(seen(zone, player, longhorn))}"

      damage(zone, longhorn.entity.guid, player, 10_000_000)
    end

    refute Map.has_key?(challenges(zone, player).active, @challenge)
    assert script_errors(zone) == []
  end

  test "a shoved longhorn falls, gets up angry and attacks; dead, it is a sleeping one again", %{
    zone: zone,
    longhorns: [longhorn | _]
  } do
    player = join(zone, longhorn)
    shove(zone, player, longhorn)
    assert eventually(fn -> count(zone, player) == 1 end, 10_000)
    assert longhorn(zone, longhorn).entity.faction == @friendly

    # It is named the Angry Longhorn as it gets up.
    await_spell_start([RoanTipping.angry_spell()], 10_000)
    assert eventually(fn -> angry?(zone, longhorn) end, 15_000)
    assert Map.has_key?(longhorn(zone, longhorn).ai.threat_table, player)

    # Used up for the player, it still stands before them, and it keeps fighting them.
    assert eventually(
             fn -> MapSet.member?(Instance.hidden_units(zone, player), longhorn.entity.guid) end,
             10_000
           )

    refute eventually(fn -> not angry?(zone, longhorn) end, 3_000)

    # The same longhorn counts once.
    Instance.activate_unit(zone, player, longhorn.entity.guid)
    _ = Instance.info(zone)
    assert count(zone, player) == 1

    damage(zone, longhorn.entity.guid, player, 10_000_000)
    assert eventually(fn -> longhorn(zone, longhorn).entity.faction == @friendly end, 5_000)
    assert script_errors(zone) == []
  end

  test "a longhorn the player's client no longer has gives up the fight", %{
    zone: zone,
    longhorns: [longhorn | _]
  } do
    player = join(zone, longhorn)
    guid = longhorn.entity.guid
    shove(zone, player, longhorn)
    assert eventually(fn -> angry?(zone, longhorn) end, 20_000)

    assert eventually(
             fn -> MapSet.member?(Instance.hidden_units(zone, player), guid) end,
             10_000
           )

    # Out of range and back: it is used up for the player, so their client is not sent it again.
    for conn <- BezgelorWorld.CreatureViewers.viewers(guid),
        do: BezgelorWorld.CreatureViewers.remove(guid, conn)

    assert eventually(fn -> not angry?(zone, longhorn) end, 5_000)
    refute eventually(fn -> angry?(zone, longhorn) end, 3_000)
    assert script_errors(zone) == []
  end
end
