defmodule BezgelorWorld.Scripts.EldanEchoesTest do
  @moduledoc """
  Eldan Echoes (challenge 1091, Star-Comm Basin): tuning an antenna played nothing and did not start the challenge.
  As in a retail recording the first tuning now starts it at 0, the
  antenna's hologram shows itself and speaks, and each of the four antennas counts once in a run
  (`BezgelorWorld.Scripts.EldanEchoes`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3]

  alias BezgelorProtocol.CreatureView
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Scripts.EldanEchoes

  @moduletag timeout: 180_000

  @basin 2979
  @basin_zone 4197
  @antenna 59_687
  @tune 70_013

  setup_all do
    instance = 1_091_000 + System.unique_integer([:positive])

    {:ok, pid} =
      BezgelorWorld.Zone.InstanceSupervisor.start_instance(@basin, instance, %{id: @basin})

    on_exit(fn -> BezgelorWorld.Zone.InstanceSupervisor.stop_instance(@basin, instance) end)
    _ = :sys.get_state(pid, 60_000)
    {:ok, zone: {@basin, instance}}
  end

  setup %{zone: zone} do
    guid =
      enter_sturdy(zone, connection(),
        id: 109_100 + System.unique_integer([:positive]),
        position: beside(hd(EldanEchoes.recordings())),
        character: [level: 50, faction_id: 166, world_zone_id: @basin_zone]
      )

    on_exit(fn -> Instance.remove_entity(zone, guid) end)

    # On entering the zone its other challenges unlock and this one stays locked: the client offers an antenna
    # only until then (`BezgelorWorld.Challenge.unlocked_by_starter?/1`).
    Instance.zone_entered(zone, guid, @basin_zone)
    assert eventually(fn -> unlocked?(zone, guid, 1093) end, 5_000), "the zone was not entered"
    refute unlocked?(zone, guid, EldanEchoes.challenge())
    {:ok, guid: guid}
  end

  test "the four recordings are the client's, one for each antenna that stands there", %{
    zone: zone,
    guid: guid
  } do
    names = [
      "The Caretaker Hologram",
      "Artemis Zin Hologram",
      "Kevo Hologram",
      "Lieutenant Marcellus Hologram"
    ]

    for {recording, name} <- Enum.zip(EldanEchoes.recordings(), names) do
      assert [_] = creatures_of(zone, @antenna, recording.antenna, 1.0)
      {:ok, creature} = BezgelorData.Store.get_creature_full(recording.hologram)
      assert {:ok, ^name} = BezgelorData.get_text(creature[:localizedTextIdName])
      assert {:ok, <<_, _::binary>>} = BezgelorData.get_text(recording.text)
      # (it shows itself only when the antenna is tuned)
      assert holograms(zone, guid, recording) == []
    end
  end

  test "the first tuning starts it at 0, each antenna counts once, and four make gold", %{
    zone: zone,
    guid: guid
  } do
    [first, second, third, fourth] = EldanEchoes.recordings()

    tune(zone, guid, first)
    assert eventually(fn -> count(zone, guid) == 0 end, 5_000), "the tuning did not start it"
    assert eventually(fn -> match?([_], holograms(zone, guid, first)) end, 4_000)
    [hologram] = holograms(zone, guid, first)
    assert CreatureView.shown_to?(hologram, guid)
    refute CreatureView.shown_to?(hologram, guid + 1)

    tune(zone, guid, second)
    assert eventually(fn -> count(zone, guid) == 1 end, 5_000)
    assert eventually(fn -> match?([_], holograms(zone, guid, second)) end, 4_000)

    # The same one again plays its recording and counts nothing.
    tune(zone, guid, second)
    collect_packets_for(1_000)
    assert count(zone, guid) == 1

    for {recording, n} <- [{third, 2}, {fourth, 3}] do
      tune(zone, guid, recording)
      assert eventually(fn -> count(zone, guid) == n end, 5_000), "count #{n} did not come"
    end

    # The one that started it counts now.
    tune(zone, guid, first)
    assert eventually(fn -> count(zone, guid) == nil end, 5_000), "the fourth did not end it"

    assert %{completion_count: 1, last_tier: 3} =
             challenges(zone, guid).records[EldanEchoes.challenge()]

    assert script_errors(zone) == []
  end

  test "the hologram says its recording and goes after its time", %{zone: zone, guid: guid} do
    artemis = Enum.at(EldanEchoes.recordings(), 1)
    tune(zone, guid, artemis)
    assert_receive {:sent, :server_story_text_unit, _, _}, 5_000
    assert eventually(fn -> match?([_], holograms(zone, guid, artemis)) end, 4_000)

    assert eventually(
             fn -> holograms(zone, guid, artemis) == [] end,
             EldanEchoes.stay_ms() + 4_000
           ),
           "the hologram stayed"
  end

  # -- helpers ------------------------------------------------------------------------------

  # The player goes to the antenna and holds the button until it is tuned (the client's answers 3 and 1).
  defp tune(zone, guid, recording) do
    Instance.player_moved(zone, guid, beside(recording), nil)
    [antenna] = creatures_of(zone, @antenna, recording.antenna, 1.0)
    collect_packets_for(200)
    Instance.activate_unit(zone, guid, antenna.entity.guid)
    cast_id = await_tuning()
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
  end

  # (other units of the basin cast as well)
  defp await_tuning do
    assert_receive {:sent, :server_spell_start, start, _}, 5_000
    {:ok, cast_id, r} = start |> PacketReader.new() |> PacketReader.read_uint32()

    case PacketReader.read_bits(r, 18) do
      {:ok, @tune, _} -> cast_id
      _ -> await_tuning()
    end
  end

  defp beside(%{antenna: {x, y, z}}), do: {x + 1.5, y, z}

  # The ones this player sees: each tuning shows its own, and the one of an earlier test's player still stands
  # for the rest of its time.
  defp holograms(zone, guid, %{hologram: creature_id, at: at}),
    do: for(h <- creatures_of(zone, creature_id, at, 5.0), CreatureView.shown_to?(h, guid), do: h)

  defp count(zone, guid) do
    case challenges(zone, guid).active[EldanEchoes.challenge()] do
      %{count: count} -> count
      nil -> nil
    end
  end

  defp unlocked?(zone, guid, id),
    do: match?(%{unlocked: true}, challenges(zone, guid).records[id])

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges
end
