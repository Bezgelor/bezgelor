defmodule BezgelorWorld.Quest.SoldierRescueUnitsTest do
  @moduledoc """
  "RESCUE OP: Gallow's Duskfall" (Soldier path mission 717, Algoroc; issue 4217): whom a Soldier has freed stayed where
  they were and could be used again, which counted nothing. A Skeech Prisoner Bag goes from the view of the player it
  has counted for, as a used quest object does (`BezgelorWorld.Zone.PlayerPaths.unit_recorded?/2`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.MemoryStore

  @moduletag :path_missions
  @moduletag timeout: 600_000

  @mission 717
  @beacon 19_710
  @bag 19_708
  @needed 6
  # The beacon's place outside Duskfall Caverns; the seven bags lie within 400 m of it.
  @at_beacon {4151.6, -1052.1, -4215.4}
  # Algoroc's WorldZone (path episode 40).
  @algoroc 13
  @exile 167

  defp mission_update(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, _} = PacketReader.read_bits(r, 32)
    %{id: id, completed: completed == 1, flags: flags}
  end

  defp await_mission(timeout \\ 60_000) do
    case mission_update(await_packet(:server_path_mission_update, timeout)) do
      %{id: @mission} = update -> update
      _ -> await_mission(timeout)
    end
  end

  defp soldier(zone, id) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    guid =
      enter(zone, connection(),
        id: id,
        position: @at_beacon,
        health: 100_000,
        character: [active_path: 0, world_zone_id: @algoroc, faction_id: @exile, level: 11]
      )

    _ = collect_packets(300)
    guid
  end

  test "each bag goes from the view of who opened it, to the last one, and stays for everybody else" do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 830_000 + System.unique_integer([:positive]),
        load_timeout: 240_000
      )

    other = soldier(zone, 9_104_218)
    guid = soldier(zone, 9_104_217)
    gone? = fn player, bag -> bag in Instance.hidden_units(zone, player) end

    bags =
      for bag <- creatures_of(zone, @bag, @at_beacon, 500.0),
          do: {bag.entity.guid, bag.entity.position}

    assert length(bags) > @needed
    {opened, [{spare, _} | _]} = Enum.split(bags, @needed)

    [beacon] = creatures_of(zone, @beacon, @at_beacon, 10.0)
    Instance.activate_unit(zone, guid, beacon.entity.guid, :plain)
    assert %{completed: false, flags: 0} = await_mission()

    for {{bag, at}, n} <- Enum.with_index(opened, 1) do
      Instance.player_moved(zone, guid, at, nil)

      # (A press that comes while the last bag's cast still runs out is refused: press again, as a player does.)
      opened? =
        Enum.any?(1..5, fn _ ->
          Instance.activate_unit(zone, guid, bag, :cast)
          eventually(fn -> gone?.(guid, bag) end, 6_000)
        end)

      assert opened?, "bag #{n} is still in view"
      assert %{flags: ^n, completed: done} = await_mission()
      assert done == (n == @needed)
      refute gone?.(other, bag)
    end

    refute gone?.(guid, spare)
    assert script_errors(zone) == []
  end
end
