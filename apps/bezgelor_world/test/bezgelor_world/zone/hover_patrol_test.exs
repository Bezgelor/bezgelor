defmodule BezgelorWorld.Zone.HoverPatrolTest do
  @moduledoc """
  A hovering creature that follows a client spline stays in hover mode (2). The launch said Walk (0) for
  every creature, and nothing puts the mode back: a Buzzbing or a Steamglider has hover animations only,
  so it moved in its standing pose and stayed standing when it was killed.
  Its state is the one the client derives for that mode, without the ground bit: with it the client would
  draw most of these models up to 1 m in the ground.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity, Spline}
  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.Creatures

  # Needs no client data: the Creature2 rows are given.
  @moduletag :no_client_data

  # ServerEntityCommand's SetMode and SetState
  @set_mode 27
  @set_state 24
  # Moving, as the client derives it itself in each mode: only Walk has the ground bit 0x100
  @moving_hover 0x482
  @moving_on_ground 0x102
  @start {5000.0, 0.0, 5000.0}
  # A player 40 m away: in the zone's activity range, out of aggro reach.
  @player_at {5040.0, 0.0, 5000.0}
  @hover_row %{flags: 0x1000, creature2ArcheTypeId: 0}
  @ground_row %{flags: 0, creature2ArcheTypeId: 0}

  defp spline do
    nodes =
      for d <- [0.0, 10.0, 20.0, 30.0],
          do: %{position: {5000.0 + d, 0.0, 5000.0}, delay: 0.0, frame_time: 0.0}

    {:ok, spline} = Spline.new(1, nodes, 1, 0, 8.0)
    spline
  end

  defp patrol, do: AI.new(@start, patrol_spline: spline(), patrol_spline_elapsed: 0.0)

  defp player do
    %{
      position: @player_at,
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 1,
      connection: nil,
      stealthed?: false
    }
  end

  # The mode and the state in a ServerEntityCommand that starts with SetMode and SetState: guid, time,
  # two flags, the count, then each command's id and value.
  defp mode_and_state(payload) do
    {_, reader} =
      Enum.reduce([32, 32, 1, 1, 5], {nil, PacketReader.new(payload)}, fn bits, {_, reader} ->
        {:ok, value, reader} = PacketReader.read_bits(reader, bits)
        {value, reader}
      end)

    {:ok, @set_mode, reader} = PacketReader.read_bits(reader, 5)
    {:ok, mode, reader} = PacketReader.read_bits(reader, 32)
    {:ok, @set_state, reader} = PacketReader.read_bits(reader, 5)
    {:ok, state, _reader} = PacketReader.read_bits(reader, 32)
    {mode, state}
  end

  # The mode and state in the command that players near the creature get when it sets out.
  defp launched(row) do
    {{:ok, guid}, cs} = Creatures.spawn(Creatures.new(1), 1, @start)

    cs =
      Creatures.update(cs, guid, fn c ->
        c |> Map.put(:creature_row, row) |> Map.put(:ai, patrol())
      end)

    viewer = self()
    CreatureViewers.add(guid, viewer)
    on_exit(fn -> CreatureViewers.remove_all(viewer) end)
    Creatures.tick(cs, %{1 => player()}, System.monotonic_time(:millisecond), idle: true)

    assert_receive {:"$gen_cast", {:send_packet, :server_entity_command, payload}}
    CreatureViewers.remove(guid, viewer)
    mode_and_state(payload)
  end

  # The same in the command a player gets who comes into view while it is on its way.
  defp seen(row) do
    {:start_spline_patrol, ai, position} = AI.tick(patrol(), %{})

    creature = %{
      entity: %Entity{guid: 77, type: :creature, position: position, creature_id: 1},
      template: %{display_info: 0, max_health: 100, level: 1},
      ai: ai,
      spawn_def: %{},
      creature_row: row
    }

    assert {:server_entity_command, payload} =
             creature |> CreatureView.packets_for() |> List.keyfind(:server_entity_command, 0)

    mode_and_state(payload)
  end

  test "a hovering creature sets out in hover mode, one on the ground in Walk" do
    assert launched(@hover_row) == {2, @moving_hover}
    assert launched(@ground_row) == {0, @moving_on_ground}
  end

  test "who comes into view on its way is told the same" do
    assert seen(@hover_row) == {2, @moving_hover}
    assert seen(@ground_row) == {0, @moving_on_ground}
  end

  test "the mode is the one the creature is created in, its spawn's own first" do
    creature = %{
      entity: %Entity{guid: 77, type: :creature, creature_id: 1},
      creature_row: @hover_row
    }

    assert ServerEntityCreate.movement_mode(creature) == 2
    assert ServerEntityCreate.movement_mode(Map.put(creature, :spawn_def, %{mode: 3})) == 3
    assert ServerEntityCreate.movement_mode(%{creature | creature_row: @ground_row}) == 0
  end
end
