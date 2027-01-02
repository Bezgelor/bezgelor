defmodule BezgelorWorld.Scripts.HoloVisionsTest do
  @moduledoc """
  Holo-Visions (challenge 991, Western Grimvault): using the Hololopp did nothing, and the hologram the challenge
  counts stood nowhere. It now starts with one counted, as in a retail recording, and the hologram shows itself
  at the client's nine places (`BezgelorWorld.Scripts.HoloVisions`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3]

  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Scripts.HoloVisions

  @moduletag timeout: 180_000

  @grimvault 1061
  @ship 2751
  @hololopp 50_595
  @start {757.5, -1001.8, -4080.0}

  setup_all do
    instance = 991_000 + System.unique_integer([:positive])

    {:ok, pid} =
      BezgelorWorld.Zone.InstanceSupervisor.start_instance(@grimvault, instance, %{id: @grimvault})

    on_exit(fn -> BezgelorWorld.Zone.InstanceSupervisor.stop_instance(@grimvault, instance) end)
    _ = :sys.get_state(pid, 60_000)
    {:ok, zone: {@grimvault, instance}}
  end

  setup %{zone: zone} do
    guid =
      enter_sturdy(zone, connection(),
        id: 99_100 + System.unique_integer([:positive]),
        position: @start,
        character: [level: 50, faction_id: 166, world_zone_id: @ship]
      )

    on_exit(fn -> Instance.remove_entity(zone, guid) end)

    # On entering the zone its other challenges unlock and this one stays locked: the client offers the Hololopp
    # only until then (`BezgelorWorld.Challenge.unlocked_by_starter?/1`).
    Instance.zone_entered(zone, guid, @ship)
    assert eventually(fn -> unlocked?(zone, guid, 994) end, 5_000), "the zone was not entered"
    refute unlocked?(zone, guid, HoloVisions.challenge())
    {:ok, guid: guid}
  end

  test "the places are the client's, and ten make gold" do
    places =
      for id <- 40_168..40_176 do
        {:ok, wl} = BezgelorData.get_world_location(id)
        assert {wl.worldId, wl.worldZoneId} == {@grimvault, @ship}
        {wl.position0, wl.position1, wl.position2}
      end

    assert length(HoloVisions.places()) == 9
    for {a, b} <- Enum.zip(places, HoloVisions.places()), do: assert(apart(a, b) < 0.01)
    assert Challenge.info(HoloVisions.challenge()).tiers == [4, 8, 10]
  end

  test "using the Hololopp starts it with one counted, and each hologram leads to the next, to gold",
       %{zone: zone, guid: guid} do
    assert holograms(zone) == []
    use_hololopp(zone, guid)
    assert eventually(fn -> count(zone, guid) == 1 end, 5_000), "it did not start"

    for {place, n} <- Enum.with_index(HoloVisions.places(), 1) do
      assert eventually(fn -> match?([_], at(zone, place)) end, 4_000),
             "no hologram at place #{n}"

      [hologram] = holograms(zone)
      assert CreatureView.shown_to?(hologram, guid)
      refute CreatureView.shown_to?(hologram, guid + 1)
      Instance.player_moved(zone, guid, place, nil)
    end

    assert eventually(fn -> count(zone, guid) == nil end, 4_000), "the last one did not end it"

    assert %{completion_count: 1, last_tier: 3} =
             challenges(zone, guid).records[HoloVisions.challenge()]

    assert eventually(fn -> holograms(zone) == [] end, 4_000)
    assert script_errors(zone) == []
  end

  test "a later place counts nothing, and an abandoned run takes its hologram with it", %{
    zone: zone,
    guid: guid
  } do
    use_hololopp(zone, guid)
    [first, second | _] = HoloVisions.places()
    assert eventually(fn -> match?([_], at(zone, first)) end, 5_000)

    Instance.player_moved(zone, guid, second, nil)
    Process.sleep(1_000)
    assert count(zone, guid) == 1
    assert match?([_], at(zone, first))

    assert activity(zone, {:challenge, guid, :abandon, HoloVisions.challenge(), 1}) == :ok
    assert eventually(fn -> holograms(zone) == [] end, 4_000)
  end

  # -- helpers ------------------------------------------------------------------------------

  defp use_hololopp(zone, guid) do
    [unit] = creatures_of(zone, @hololopp, @start, 20.0)
    Instance.activate_unit(zone, guid, unit.entity.guid)
  end

  defp count(zone, guid) do
    case challenges(zone, guid).active[HoloVisions.challenge()] do
      %{count: count} -> count
      nil -> nil
    end
  end

  defp unlocked?(zone, guid, id),
    do: match?(%{unlocked: true}, challenges(zone, guid).records[id])

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges
  defp holograms(zone), do: creatures_of(zone, HoloVisions.hologram(), @start, 500.0)

  defp at(zone, place),
    do: Enum.filter(holograms(zone), &(apart(&1.entity.position, place) < 0.1))

  defp apart({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))
end
