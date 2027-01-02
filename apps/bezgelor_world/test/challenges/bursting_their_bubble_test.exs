defmodule BezgelorWorld.Challenges.BurstingTheirBubbleTest do
  @moduledoc """
  GitHub #3233 (report 3662): Bursting Their Bubble (challenge 1004) could not be played in Thayd's Arborian Gardens.
  Tender Kaira (54474) starts it (`Challenge.starters/1`), the challenge tracker gives its ability (Spell4 57610), and
  the Thayd Vinds (53365) to use it on, which stood nowhere, stand where a retail recording shows them
  (`designed_spawns.json`; docs/design/designed-values.md, "The vinds of Bursting Their Bubble").
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3]

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Challenge

  @moduletag timeout: 240_000

  @bubble 1004
  @ability 57_610
  @kaira 54_474
  @kaira_at {3746.559, -839.3586, -1837.069}
  @vind 53_365
  # The Arborian Gardens, the challenge's area.
  @gardens 2545
  # The middle of the garden; the client's marker (43592) covers only its north-east.
  @garden_at {3600.0, -840.0, -1910.0}

  setup do
    zone =
      start_zone(
        scripts: nil,
        world_id: 51,
        instance_id: 987_000 + System.unique_integer([:positive]),
        load_timeout: 120_000
      )

    {:ok, zone: zone}
  end

  test "Kaira starts it, it gives the ability, and the ability used on a vind counts", %{
    zone: zone
  } do
    vinds = creatures_of(zone, @vind, @garden_at, 200.0)
    assert length(vinds) == 19

    {x, y, z} = @kaira_at

    player =
      enter_sturdy(zone, connection(),
        id: 87_000 + System.unique_integer([:positive]),
        position: {x + 2.0, y, z},
        character: [level: 20, faction_id: 167, world_zone_id: @gardens]
      )

    Instance.zone_entered(zone, player, @gardens)

    # Nothing runs yet: the vinds are out of view.
    assert eventually(fn -> hidden(zone, player, vinds) == 19 end, 5_000)
    refute Challenge.active?(challenges(zone, player), @bubble)
    collect_packets_for(300)

    [kaira] = creatures_of(zone, @kaira, @kaira_at, 5.0)
    Instance.activate_unit(zone, player, kaira.entity.guid, :cast)

    assert eventually(fn -> count(zone, player) == 0 end, 10_000), "Kaira did not start it"
    assert Challenge.duration_ms(@bubble) == 180_000
    assert eventually(fn -> hidden(zone, player, vinds) == 0 end, 5_000)

    # Reason 4, a challenge: the button on the challenge tracker.
    assert [%{spell: @ability, reason: 4, source: @bubble, add: true}] =
             shortcuts(collect_packets_for(1_000))

    vind = Enum.min_by(vinds, &distance(&1.entity.position, @kaira_at))
    {vx, vy, vz} = vind.entity.position
    Instance.player_moved(zone, player, {vx + 3.0, vy, vz}, nil)

    Instance.cast_objective_ability(zone, player, %{
      spell4_id: @ability,
      target_id: vind.entity.guid,
      client_cast_id: 7
    })

    assert eventually(fn -> count(zone, player) == 1 end, 10_000), "the cast did not count"
    # The ability takes the vind away (its DespawnUnit row, 750 ms on); it is back after its respawn time.
    assert eventually(fn -> gone?(zone, vind.entity.guid) end, 5_000)

    # Given up: they are out of view again.
    assert :ok = activity(zone, {:challenge, player, :abandon, @bubble, 0})
    assert eventually(fn -> hidden(zone, player, vinds) == 19 end, 5_000)
    assert script_errors(zone) == []
  end

  # -- helpers --------------------------------------------------------------------------------

  defp challenges(zone, player), do: activity(zone, {:player_challenges, player}).challenges

  defp count(zone, player) do
    case challenges(zone, player).active[@bubble] do
      %{count: n} -> n
      _ -> nil
    end
  end

  # How many of the units the client does not show this player.
  defp hidden(zone, player, units) do
    hidden = Instance.hidden_units(zone, player)
    Enum.count(units, &(&1.entity.guid in hidden))
  end

  defp gone?(zone, guid), do: match?(%{despawned: true}, Instance.get_creature(zone, guid))

  defp distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  defp shortcuts(packets) do
    for {:server_quest_spell_shortcut, data} <- packets do
      {:ok, spell, r} = PacketReader.read_bits(PacketReader.new(data), 18)
      {:ok, reason, r} = PacketReader.read_bits(r, 3)
      {:ok, source, r} = PacketReader.read_uint32(r)
      {:ok, add, _} = PacketReader.read_bits(r, 1)
      %{spell: spell, reason: reason, source: source, add: add == 1}
    end
  end
end
