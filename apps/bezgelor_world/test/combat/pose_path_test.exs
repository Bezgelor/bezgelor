defmodule BezgelorWorld.Combat.PosePathTest do
  @moduledoc """
  A script's pose through several points (`CreatureCombat.script_pose/3`): on its way the unit is on
  its path (`CreatureCombat.current_position/2`), not on the straight line from its first point to
  its last; a Steamglider's lap round the Anti-Air Defense Tower ends where it began.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.CreatureCombat

  defp unit,
    do: %{
      entity: %{guid: 900_001, position: {0.0, 5.0, 0.0}, rotation: {0.0, 0.0, 0.0}},
      ai: nil,
      move: nil
    }

  defp close?({ax, ay, az}, {bx, by, bz}),
    do: abs(ax - bx) < 1.0e-6 and abs(ay - by) < 1.0e-6 and abs(az - bz) < 1.0e-6

  test "a motion through four points: the unit is where its path is, at each moment" do
    path = [{0.0, 5.0, 0.0}, {10.0, 5.0, 0.0}, {10.0, 5.0, 10.0}, {0.0, 5.0, 10.0}]
    samples = for {p, i} <- Enum.with_index(path), do: {i * 1_000, p, p}
    c = CreatureCombat.script_pose(unit(), samples, 0)

    assert close?(CreatureCombat.current_position(c, 0), {0.0, 5.0, 0.0})
    assert close?(CreatureCombat.current_position(c, 500), {5.0, 5.0, 0.0})
    assert close?(CreatureCombat.current_position(c, 1_500), {10.0, 5.0, 5.0})
    assert close?(CreatureCombat.current_position(c, 2_500), {5.0, 5.0, 10.0})
    assert close?(CreatureCombat.current_position(c, 3_000), {0.0, 5.0, 10.0})
    assert close?(CreatureCombat.current_position(c, 9_000), {0.0, 5.0, 10.0})
  end

  test "a lap that ends where it began is on its way round, not standing at its start" do
    path = [
      {0.0, 5.0, 0.0},
      {10.0, 5.0, 0.0},
      {10.0, 5.0, 10.0},
      {0.0, 5.0, 10.0},
      {0.0, 5.0, 0.0}
    ]

    samples = for {p, i} <- Enum.with_index(path), do: {i * 1_000, p, p}
    c = CreatureCombat.script_pose(unit(), samples, 0)

    assert close?(CreatureCombat.current_position(c, 2_000), {10.0, 5.0, 10.0})
    assert close?(CreatureCombat.current_position(c, 3_500), {0.0, 5.0, 5.0})
    assert close?(CreatureCombat.current_position(c, 4_000), {0.0, 5.0, 0.0})
  end

  test "a motion between two points is on the line between them" do
    samples = [{0, {0.0, 5.0, 0.0}, {0.0, 5.0, 0.0}}, {2_000, {8.0, 5.0, 0.0}, {8.0, 5.0, 0.0}}]
    c = CreatureCombat.script_pose(unit(), samples, 0)

    assert close?(CreatureCombat.current_position(c, 1_000), {4.0, 5.0, 0.0})
  end

  test "off the ground a unit runs at the heights given: Move (2) without the ground bit; without it no state is sent" do
    guid = unit().entity.guid
    :ok = CreatureViewers.add(guid, self())
    on_exit(fn -> CreatureViewers.remove_all(self()) end)
    samples = [{0, {0.0, 5.0, 0.0}, {8.0, 5.0, 0.0}}, {1_000, {8.0, -20.0, 0.0}, {16.0, -20.0, 0.0}}]

    CreatureCombat.script_pose(unit(), samples, 0, off_ground: true)
    assert first_command() == {24, 2}

    CreatureCombat.script_pose(unit(), samples, 0, still: true)
    assert first_command() == {24, 0}

    CreatureCombat.script_pose(unit(), samples, 0)
    assert {type, _} = first_command()
    assert type != 24
  end

  test "carried as it is turned, a unit keeps its rotation, the roll too; else it looks where its samples say" do
    turned = {2.141833, -1.556611, 2.706461}
    arrow = put_in(unit().entity.rotation, turned)
    samples = [{0, {0.0, 0.0, 0.0}, {0.0, 6.0, 0.0}}, {2_500, {0.0, 6.0, 0.0}, {0.0, 6.0, 0.0}}]

    c = CreatureCombat.script_pose(arrow, samples, 0, still: true, as_turned: true)
    assert c.entity.rotation == turned
    assert close?(CreatureCombat.current_position(c, 1_250), {0.0, 3.0, 0.0})

    assert CreatureCombat.script_pose(arrow, Enum.take(samples, 1), 0, as_turned: true).entity.rotation == turned
    assert {_, _, +0.0} = CreatureCombat.script_pose(arrow, samples, 0, still: true).entity.rotation
  end

  # The first command sent to the unit's viewer: {type, the 32 bits after it}. 24 is SetState.
  defp first_command do
    assert_receive {:"$gen_cast", {:send_packet, :server_entity_command, data}}
    {:ok, _guid, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, _time, r} = PacketReader.read_uint32(r)
    {:ok, _flags_and_count, r} = PacketReader.read_bits(r, 7)
    {:ok, type, r} = PacketReader.read_bits(r, 5)
    {:ok, value, _} = PacketReader.read_uint32(r)
    {type, value}
  end
end
