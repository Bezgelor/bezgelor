defmodule BezgelorWorld.Zone.FollowUpCastTest do
  @moduledoc """
  bez-nek (player report 18): rescuing an Exile from a Bramble Trap (27768) -
  a yes to its ClientSideInteraction window (33673) credits the rescue, and
  the unit's OTHER activate spell (56669, a 4 s normal cast whose
  property-modifier effect is the break animation the client plays) is cast
  after it: the window decides, the second spell shows. Without it the pod
  credits silently and no break animation plays.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  # A Bramble Trap spawn in Greenleaf Glade, world 990 (Celestion).
  @trap {-722.1, -923.8, -2365.9}

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone = start_zone(world_id: 990, instance_id: 900_000 + System.unique_integer([:positive]))

    {:ok, id: id, zone: zone}
  end

  test "a yes to the trap's window casts its break spell", %{id: id, zone: zone} do
    guid = enter(zone, connection(), id: id, position: @trap, character: [level: 3], health: 1_000)
    collect_packets(300)

    trap = zone |> creatures_of(27_768, @trap, 400.0) |> List.first()
    assert trap != nil, "no Bramble Trap near the report position"

    # The F press opens the window (the CSI spell 33673 starts).
    collect_packets(100)
    Instance.activate_unit(zone, guid, trap.entity.guid)
    assert_receive {:sent, :server_spell_start, start, _}, 3_000
    assert <<_cast::little-32, 33_673::little-32, _::binary>> = start

    # Answer yes: the window's cast succeeds, then the break spell (56669)
    # starts - the animation the client plays.
    {cast_id, _} = cast_of(start)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)

    assert_receive {:sent, :server_spell_start, follow, _}, 5_000
    assert <<_cast2::little-32, 56_669::little-32, _::binary>> = follow,
           "the break spell 56669 never started after the rescue"
  end

  test "a no to the window casts nothing", %{id: id, zone: zone} do
    guid = enter(zone, connection(), id: id, position: @trap, character: [level: 3], health: 1_000)
    collect_packets(300)

    trap = zone |> creatures_of(27_768, @trap, 400.0) |> List.first()
    collect_packets(100)
    Instance.activate_unit(zone, guid, trap.entity.guid)
    assert_receive {:sent, :server_spell_start, start, _}, 3_000
    {cast_id, _} = cast_of(start)

    Instance.client_side_interaction(zone, guid, cast_id, 0)

    refute_receive {:sent, :server_spell_start, <<_, 56_669::little-32, _::binary>>, _}, 3_000
  end

  describe "a GL-04 Auto Turret of quest 6720" do
    @turret 35_583
    @turret_at {-1198.8, -887.4, -994.9}
    @minigame 34_481
    @by_hand 35_838

    setup do
      {:ok,
       whitevale:
         start_zone(world_id: 22, instance_id: 900_000 + System.unique_integer([:positive]))}
    end

    defp press(zone, guid, unit) do
      Instance.activate_unit(zone, guid, unit)
      turret_cast()
    end

    # (creatures nearby may cast too)
    defp turret_cast do
      assert_receive {:sent, :server_spell_start, start, _}, 3_000

      case cast_of(start) do
        {_, spell4_id} = cast when spell4_id in [@minigame, @by_hand] -> cast
        _ -> turret_cast()
      end
    end

    test "can be calibrated by hand after a failed minigame", %{id: id, whitevale: zone} do
      guid =
        enter(zone, connection(),
          id: id,
          position: @turret_at,
          character: [level: 25],
          health: 1_000_000
        )

      assert [turret | _] = creatures_of(zone, @turret, @turret_at, 5.0)
      collect_packets_for(300)

      assert {cast_id, @minigame} = press(zone, guid, turret.entity.guid)
      Instance.client_side_interaction(zone, guid, cast_id, 3)
      Instance.client_side_interaction(zone, guid, cast_id, 0)
      collect_packets_for(500)

      assert {_, @by_hand} = press(zone, guid, turret.entity.guid)
    end

    test "is done after a won minigame: no calibrating by hand on top", %{id: id, whitevale: zone} do
      guid =
        enter(zone, connection(),
          id: id,
          position: @turret_at,
          character: [level: 25],
          health: 1_000_000
        )

      assert [turret | _] = creatures_of(zone, @turret, @turret_at, 5.0)
      collect_packets_for(300)

      assert {cast_id, @minigame} = press(zone, guid, turret.entity.guid)
      Instance.client_side_interaction(zone, guid, cast_id, 3)
      Instance.client_side_interaction(zone, guid, cast_id, 1)

      started =
        for {:server_spell_start, start} <- collect_packets_for(2_000),
            do: start |> cast_of() |> elem(1)

      refute @by_hand in started
    end
  end

  defp cast_of(start) do
    r = BezgelorProtocol.PacketReader.new(start)
    {:ok, cast_id, r} = BezgelorProtocol.PacketReader.read_uint32(r)
    {:ok, spell4_id, _} = BezgelorProtocol.PacketReader.read_bits(r, 18)
    {cast_id, spell4_id}
  end
end
