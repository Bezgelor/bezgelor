defmodule BezgelorWorld.Matching.EvilFromTheEtherEscapeTest do
  @moduledoc """
  The escape of Evil from the Ether (phase 24, "Escape to the Teleporter" 4927; GitHub #4267): after the last boss the
  exploding portals go on opening under the players, and one that hits costs "Don't get hit" (4942). The player stands or
  walks in a real zone; only the event's phase is set by hand.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Scripts.EvilFromTheEther

  @moduletag timeout: 120_000

  @event 781
  @dont_get_hit 4942
  @escape 24
  @back_on_the_ship 25
  @portal 71_132
  # The bridge (WorldLocation2 50349).
  @bridge {-53.37, -842.34, 282.62}

  setup do
    zone =
      start_zone(
        scripts: [
          {:map, :all, EvilFromTheEther, nil},
          {:public_event, [@event], EvilFromTheEther.Event, nil}
        ]
      )

    player = enter(zone, connection(), position: @bridge, luck: false)
    # (the zone gives who enters the health of their level; a death would cost the step too)
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 100_000_000, max_health: 100_000_000})
    assert eventually(fn -> medal(zone) == :active end, 5_000)
    hook(zone, EvilFromTheEther, :on_signal, [:bridge, nil])
    {:ok, zone: zone, player: player}
  end

  defp hook(zone, module, hook, args) do
    %{id: id} = Enum.find(script_list(zone), &(&1.module == module))
    :ok = Instance.scripts(zone, {:trigger, id, hook, args})
  end

  defp phase(zone, n), do: hook(zone, EvilFromTheEther.Event, :on_public_event_phase, [n])

  defp medal(zone) do
    with %{objective_states: objectives} <- public_events(zone)[@event],
         %{status: status} <- Enum.find(objectives, &(&1.id == @dont_get_hit)),
         do: status
  end

  defp portals(zone), do: for(c <- creatures_of(zone, @portal, @bridge), do: c.entity)

  test "a portal opens where a player stands, and who stays there is hit", %{zone: zone} do
    phase(zone, @escape)
    assert [%{position: {x, _, z}} | _] = eventually(fn -> with([] <- portals(zone), do: nil) end, 6_000)
    {px, _, pz} = @bridge
    assert abs(x - px) < 0.1 and abs(z - pz) < 0.1
    assert eventually(fn -> medal(zone) == :failed end, 6_000), "the portal hit nobody"
    assert script_errors(zone) == []
  end

  test "who walks out of the circle is not hit, and none opens once the group is back on the ship", %{
    zone: zone,
    player: player
  } do
    phase(zone, @escape)
    assert [%{guid: first} | _] = eventually(fn -> with([] <- portals(zone), do: nil) end, 6_000)

    {x, y, z} = @bridge
    Instance.player_moved(zone, player, {x, y, z - 10.0}, {0.0, 0.0, 0.0})
    assert eventually(fn -> not Enum.any?(portals(zone), &(&1.guid == first)) end, 6_000), "the portal stayed"
    assert medal(zone) == :active

    phase(zone, @back_on_the_ship)
    assert eventually(fn -> portals(zone) == [] end, 2_000)
    # (longer than the time between two portals)
    Process.sleep(4_000)
    assert portals(zone) == []
    assert medal(zone) == :active
    assert script_errors(zone) == []
  end
end
