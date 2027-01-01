defmodule BezgelorWorld.Shiphand.SpaceMadnessDoorsTest do
  @moduledoc """
  Issue 3747: in Space Madness (world 2149) the first door does not open. Reports 4093, 4273 and 4282 stood in the
  Shuttle Corridor at (-35.1, 5.2, 329.6) and (-35.3, 5.0, 324.3), before the shut door at z 316.6; Major Lee Barmy, whom
  the second step asks to talk to, stands behind it.

  The client keeps a door prop of its own map shut until a door unit bound to it (ActivePropId) says it is open, and the
  instance spawned none, so all nine doors of the way were shut. The recordings show three kinds (the table in
  `tools/research/expedition_door_props.py`): open when the player gets there, opening by itself for who comes near (and
  shut again behind them), and the airlock's inner door, which opens when the group has gathered in the airlock.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.SpaceMadness

  @event 390
  @door 22_494
  # The station's layout, placed by the map as prop 5799525: (prop << 32) | placement.
  @station 5_799_525

  @open_from_the_start [
    {135 * 4_294_967_296 + @station, {-35.29, 4.96, 316.61}},
    {2_801_029, {-0.55, 0.3, 79.03}},
    {2_801_024, {20.97, -2.96, 150.97}},
    {2_800_992, {72.8, -2.94, 202.81}},
    {2_800_572, {163.46, -2.94, 293.41}}
  ]
  @airlock_out {2_801_146, {-35.34, 5.15, 278.54}}
  @airlock_in {2_801_143, {-35.36, 5.15, 263.2}}
  @access_control {2_801_138, {-35.32, 5.15, 215.17}}
  @lab {2_801_064, {-72.28, 0.15, 140.0}}
  @by_itself [@airlock_out, @access_control, @lab]
  @corridor {-35.3, 5.0, 324.3}

  defp zone(settings \\ %{}) do
    start_zone(
      world_id: 2149,
      instance_id: 894_000 + System.unique_integer([:positive]),
      instance: Map.merge(%{kind: :expedition, owner: {:solo, 1}}, settings),
      scripts: [
        {:map, :all, SpaceMadness, nil},
        {:map, :all, SpaceMadness.Doors, nil},
        {:public_event, [@event], SpaceMadness.Event, nil}
      ]
    )
  end

  defp create(zone, {prop, at}) do
    case creatures_of(zone, @door, at, 0.1) do
      [door] -> ServerEntityCreate.from_creature(door)
      doors -> flunk("#{length(doors)} door units on prop #{prop} at #{inspect(at)}, not one")
    end
  end

  defp open?(zone, door), do: {12, 2, 4} in create(zone, door).stats

  # `metres` before the door, on the side the group comes from (all three stand across the way south, or west to the lab).
  defp before(@lab, metres), do: {-72.28 - metres, 0.15, 140.0}
  defp before({_, {x, y, z}}, metres), do: {x, y, z + metres}

  for {difficulty, name} <- [{0, "normal"}, {1, "veteran"}] do
    test "issue 3747: every door on the way has its unit, bound to its prop, and the first ones are open (#{name})" do
      zone = zone(%{difficulty: unquote(difficulty)})

      for {prop, _} = door <- @open_from_the_start ++ [@airlock_in | @by_itself] do
        assert %{active_prop_id: ^prop, entity_type: 4} = create(zone, door)
      end

      for door <- @open_from_the_start,
          do: assert(open?(zone, door), "the door #{inspect(door)} is shut")

      for door <- [@airlock_in | @by_itself],
          do: refute(open?(zone, door), "the door #{inspect(door)} is open")
    end
  end

  test "a door opens for who comes near, and shuts when they are gone" do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: @corridor, id: 7_721)

    for door <- @by_itself do
      move(zone, player, before(door, 14.0))
      Process.sleep(600)
      refute open?(zone, door), "#{inspect(door)} opens from too far"

      move(zone, player, before(door, 7.0))
      assert eventually(fn -> open?(zone, door) end, 3_000), "#{inspect(door)} stays shut"
      # (the others mind their own business)
      for other <- @by_itself -- [door], do: refute(open?(zone, other))

      move(zone, player, before(door, -14.0))
      assert eventually(fn -> not open?(zone, door) end, 3_000), "#{inspect(door)} stays open"
    end

    assert script_errors(zone) == []
  end

  test "a door stays open while anybody is near it" do
    zone = zone()
    first = enter_sturdy(zone, connection(), position: before(@airlock_out, 5.0), id: 7_722)
    second = enter_sturdy(zone, connection(), position: before(@airlock_out, 6.0), id: 7_723)
    assert eventually(fn -> open?(zone, @airlock_out) end, 3_000)

    move(zone, first, before(@airlock_out, 40.0))
    Process.sleep(800)
    assert open?(zone, @airlock_out), "it shuts on the one who is still there"

    move(zone, second, before(@airlock_out, 40.0))
    assert eventually(fn -> not open?(zone, @airlock_out) end, 3_000)
  end

  test "the airlock's inner door waits for the group in the airlock, and stays open" do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: @corridor, id: 7_724)
    assert eventually(fn -> event(zone, @event) end, 3_000)
    advance(zone, @event, 1579)
    await_status(zone, @event, 1588, :active)

    # (standing before it is not enough, nor is the step's beginning)
    move(zone, player, before(@airlock_in, 4.0))
    Process.sleep(800)
    refute open?(zone, @airlock_in), "it opens for who comes near"
    move(zone, player, @corridor)
    advance(zone, @event, 1588)
    await_status(zone, @event, 1602, :active)
    refute open?(zone, @airlock_in), "it opens before the group is in the airlock"

    move(zone, player, wl(37_702))
    await_status(zone, @event, 1602, :succeeded)
    assert eventually(fn -> open?(zone, @airlock_in) end, 3_000)

    move(zone, player, before(@airlock_in, -60.0))
    Process.sleep(800)
    assert open?(zone, @airlock_in), "it shuts behind the group"
    assert script_errors(zone) == []
  end
end
