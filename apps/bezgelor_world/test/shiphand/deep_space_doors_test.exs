defmodule BezgelorWorld.Shiphand.DeepSpaceDoorsTest do
  @moduledoc """
  Issue 3748: in Deep Space Exploration (world 2188) the door from the airlock to the Galactic Observer does not open.
  Report 4094 stood in the airlock at (1009.6, 4.6, -863.6), 3 m before the shut door at z -866.4.

  The client keeps a door prop of its own map shut until a door unit bound to it (ActivePropId) says it is open, and the
  instance spawned none, so every door of the way was shut, on the ship right side up, on end and upside down and on the
  Steel Serpent. The recordings show two kinds (the table in `tools/research/expedition_door_props.py`): open when first
  seen, and opening by itself for who comes near. The Airlock Hatch of step 2000 is a ship door as well: the players
  open the shut door itself, so its unit stands on that prop.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.DeepSpaceExploration
  alias BezgelorWorld.Zone.Instance

  @event 447
  # The mission's own rows: "Shiphand Hull Door - Shiphand: Deep-Space Disappearance", and "Ikthian Barrier - Door" for
  # Rotfin's, the only door of the Steel Serpent.
  @hull_door 49_125
  @ikthian_door 50_037
  @rotfins 3_717_601
  # The upside-down ship's layout, placed by the map as prop 3032788: (prop << 32) | placement.
  @upside_down 3_032_788

  @open_from_the_start [
    # on end: the command deck, and the Starlab to the Cryo-Cabin
    {3_371_756, {1094.89, -65.05, 1176.1}},
    {3_371_759, {1026.97, 32.51, 1075.12}},
    # upside down: the engine room
    {11_230 * 4_294_967_296 + @upside_down, {-1069.81, -0.35, 1124.71}}
  ]

  # {prop, its position, the floor before it, the way through it, how far off along the floor it opens}
  @by_itself [
    # right side up: the airlock to the Starlab, the corridor to the Starhelm Command Deck
    {3_371_749, {1009.69, 4.86, -866.41}, 4.6, {0, -1}, 10},
    {3_371_755, {1128.14, 14.97, -863.23}, 14.9, {0, 1}, 10},
    # the Steel Serpent: the central hall to Rotfin's Command Quarters
    {@rotfins, {-441.55, -88.12, -608.63}, -88.0, {1, 0}, 12},
    # upside down: the airlock to the Starlab. The prop hangs from what is the ceiling now, 8 m above the floor.
    {3_371_763, {-1032.96, -5.32, 863.49}, -13.3, {0, 1}, 10},
    # right side up again: the Datacenter to the Cryo-Cabin, the Cryo-Cabin to the Starlab
    {3_368_941, {1009.67, 4.83, -1004.13}, 4.6, {0, 1}, 10},
    {3_368_943, {1009.67, 4.83, -963.87}, 4.6, {0, 1}, 10}
  ]
  # on end: the hatch between the Starlab and the airlock
  @hatch {3_371_758, {1026.97, 32.51, 1173.02}}

  defp zone(settings \\ %{}) do
    start_zone(
      world_id: 2188,
      instance_id: 895_000 + System.unique_integer([:positive]),
      instance: Map.merge(%{kind: :expedition, owner: {:solo, 1}}, settings),
      scripts: [
        {:map, :all, DeepSpaceExploration, nil},
        {:map, :all, DeepSpaceExploration.Doors, nil},
        {:public_event, [@event], DeepSpaceExploration.Event, nil}
      ]
    )
  end

  defp create(zone, prop, at) do
    row = if prop == @rotfins, do: @ikthian_door, else: @hull_door

    case creatures_of(zone, row, at, 0.1) do
      [door] -> ServerEntityCreate.from_creature(door)
      doors -> flunk("#{length(doors)} door units on prop #{prop} at #{inspect(at)}, not one")
    end
  end

  defp open?(zone, door), do: {12, 2, 4} in create(zone, elem(door, 0), elem(door, 1)).stats

  # On the floor, `metres` before the door on the way through it (behind it: less than none).
  defp before({_, {x, _, z}, floor, {dx, dz}, _}, metres),
    do: {x - dx * metres, floor, z - dz * metres}

  for {difficulty, name} <- [{0, "normal"}, {1, "veteran"}] do
    test "issue 3748: every door on the way has its unit, bound to its prop, and three are open (#{name})" do
      zone = zone(%{difficulty: unquote(difficulty)})

      for door <- @open_from_the_start ++ @by_itself do
        prop = elem(door, 0)
        assert %{active_prop_id: ^prop, entity_type: 4} = create(zone, prop, elem(door, 1))
      end

      for door <- @open_from_the_start,
          do: assert(open?(zone, door), "the door #{inspect(door)} is shut")

      for door <- @by_itself,
          do: refute(open?(zone, door), "the door #{inspect(door)} is open")
    end

    test "a door opens for who comes near on its floor, and shuts when they are gone (#{name})" do
      zone = zone(%{difficulty: unquote(difficulty)})
      player = enter_sturdy(zone, connection(), position: wl(38_906), id: 7_731)

      for {_, _, _, _, reach} = door <- @by_itself do
        move(zone, player, before(door, reach + 2))
        Process.sleep(600)
        refute open?(zone, door), "#{inspect(door)} opens from too far"

        move(zone, player, before(door, reach - 2))
        assert eventually(fn -> open?(zone, door) end, 3_000), "#{inspect(door)} stays shut"
        # (the others mind their own business)
        for other <- @by_itself -- [door], do: refute(open?(zone, other))

        move(zone, player, before(door, -reach - 2))
        assert eventually(fn -> not open?(zone, door) end, 3_000), "#{inspect(door)} stays open"
      end

      assert script_errors(zone) == []
    end
  end

  test "the Airlock Hatch is the ship's own shut door, and leads to the Steel Serpent" do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(39_025), id: 7_732)
    assert eventually(fn -> event(zone, @event) end, 3_000)
    move(zone, player, wl(39_025))
    await_status(zone, @event, 1843, :succeeded)
    advance(zone, @event, 1844)
    # (to the Starlab of the ship on end)
    await_teleport()

    {prop, at} = @hatch

    assert eventually(fn -> creatures_of(zone, 49_043, at, 0.1) != [] end, 5_000),
           "no hatch on the door"

    [%{entity: %{guid: guid}} = unit] = creatures_of(zone, 49_043, at, 0.1)
    hatch = ServerEntityCreate.from_creature(unit)
    assert hatch.active_prop_id == prop
    refute {12, 2, 4} in hatch.stats

    # The life support works again: the hatch can be used, from the frame under the door.
    advance(zone, @event, 1851, 8)
    await_status(zone, @event, 2000, :active)
    move(zone, player, {1031.0, 28.3, 1171.0})
    Instance.activate_unit(zone, player, guid, :cast, 1)
    await_status(zone, @event, 2000, :succeeded, 8_000)

    # The Steel Serpent.
    assert_in_delta elem(await_teleport().position, 2), elem(wl(39_172), 2), 1.0
  end
end
