defmodule BezgelorWorld.Zone.DoneLookTwiceTest do
  @moduledoc """
  A unit with a look of its own for done (`PlayerQuests.done_look?/1`; here the Trapped Scanbot 25036 of quest 5697) goes 2 s
  after its use, once, however often it is pressed within them, and for each player by that player's own use.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerEntityDestroy
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{Instance, PlayerQuests}

  @scanbot 25_036
  @quest 5_697
  @spot {-5113.4, -959.0, -1893.0}

  setup do
    zone = start_zone(world_id: 22, instance_id: 861_000 + System.unique_integer([:positive]))
    {:ok, unit} = Instance.spawn_creature(zone, 1, {-5111.4, -959.0, -1893.0})

    :ok =
      Instance.update_creature(
        zone,
        unit,
        &%{&1 | entity: %{&1.entity | creature_id: @scanbot, level: 8}}
      )

    assert PlayerQuests.done_look?(@scanbot)
    {:ok, zone: zone, unit: unit}
  end

  # A player with the quest who has the unit in view; their connection tells the test each time it sends the client the unit's end.
  defp player(zone, tag, unit) do
    test = self()

    {:ok, writer} =
      ServerEntityDestroy.write(%ServerEntityDestroy{guid: unit}, PacketWriter.new())

    destroy = PacketWriter.to_binary(writer)

    conn =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, :server_entity_destroy, ^destroy}} ->
              send(test, {:gone, tag, System.system_time(:millisecond)})

            _ ->
              :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    id = 73_900 + System.unique_integer([:positive])
    guid = enter(zone, conn, id: id, position: @spot, character: [level: 10, faction_id: 166])
    {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
    CreatureViewers.add(unit, conn)
    guid
  end

  defp record({w, i}, guid) do
    :sys.get_state(Instance.via_tuple(w, i)).player_info[guid]
    |> get_in([:quests, Access.key(:quests), @quest])
  end

  # Presses it until it has counted: when that was (the used unit's record).
  defp use_it(zone, guid, unit) do
    :ok = Instance.activate_unit(zone, guid, unit)
    assert eventually(fn -> record(zone, guid).objectives == [1] end, 5_000)
    [{_objective, _key, at}] = record(zone, guid).used_units
    at
  end

  test "pressed again twice within the 2 s it goes once its look is over, and counts once", %{
    zone: zone,
    unit: unit
  } do
    a = player(zone, :a, unit)
    at = use_it(zone, a, unit)
    Instance.activate_unit(zone, a, unit)
    Process.sleep(500)
    Instance.activate_unit(zone, a, unit)

    assert_receive {:gone, :a, gone}, 4_000
    assert (gone - at) in 1_900..3_000, "gone #{gone - at} ms after its use"
    refute_receive {:gone, :a, _}, 3_000
    assert MapSet.member?(Instance.hidden_units(zone, a), unit)
    assert record(zone, a).objectives == [1]
    assert length(record(zone, a).used_units) == 1
  end

  test "of two players at one unit each loses it by the own use, 2 s later", %{
    zone: zone,
    unit: unit
  } do
    a = player(zone, :a, unit)
    b = player(zone, :b, unit)
    at_a = use_it(zone, a, unit)
    refute MapSet.member?(Instance.hidden_units(zone, b), unit)
    at_b = use_it(zone, b, unit)

    assert_receive {:gone, :a, gone_a}, 5_000
    assert_receive {:gone, :b, gone_b}, 5_000
    assert (gone_a - at_a) in 1_900..3_000, "gone #{gone_a - at_a} ms after its use"
    assert (gone_b - at_b) in 1_900..3_000, "gone #{gone_b - at_b} ms after its use"

    assert eventually(
             fn -> Enum.all?([a, b], &MapSet.member?(Instance.hidden_units(zone, &1), unit)) end,
             2_000
           )

    assert record(zone, a).objectives == [1]
    assert record(zone, b).objectives == [1]
  end

  test "one who never used it keeps it while the other loses it", %{zone: zone, unit: unit} do
    a = player(zone, :a, unit)
    b = player(zone, :b, unit)
    _ = use_it(zone, a, unit)
    assert_receive {:gone, :a, _}, 4_000
    refute_receive {:gone, :b, _}, 2_500
    refute MapSet.member?(Instance.hidden_units(zone, b), unit)
  end
end
