defmodule BezgelorWorld.Zone.HoverHeightTest do
  @moduledoc """
  A hovering creature keeps its height when it walks a path, runs after somebody or falls dead. Its state was
  Move with the ground bit 0x100, as for a creature that walks, and its corpse got the ground bit alone. With
  that bit the client lowers a unit in hover mode to `groundOffsetHover` above the terrain (0x1405b5553), -1 on
  most models: up to 1 m into the ground. Each mode gets the state the client derives for it itself.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity, Movement}
  alias BezgelorProtocol.{CreatureMovement, CreatureView, PacketReader}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{CorpseFall, CreatureCombat, Creatures}

  # Needs no client data: the Creature2 rows are given.
  @moduletag :no_client_data

  # ServerEntityCommand's SetState
  @set_state 24
  @moving_hover 0x482
  @moving_on_ground 0x102
  @start {5000.0, 0.0, 5000.0}
  @goal {5020.0, 0.0, 5000.0}
  # A player 40 m away: in the zone's activity range, out of aggro reach.
  @player_at {5040.0, 0.0, 5000.0}
  @hover_row %{flags: 0x1000, creature2ArcheTypeId: 0}
  @ground_row %{flags: 0, creature2ArcheTypeId: 0}

  # The state in a ServerEntityCommand that starts with SetState: guid, time, two flags, the count, then
  # each command's id and value.
  defp state(payload) do
    {_, reader} =
      Enum.reduce([32, 32, 1, 1, 5], {nil, PacketReader.new(payload)}, fn bits, {_, reader} ->
        {:ok, value, reader} = PacketReader.read_bits(reader, bits)
        {value, reader}
      end)

    {:ok, @set_state, reader} = PacketReader.read_bits(reader, 5)
    {:ok, state, _reader} = PacketReader.read_bits(reader, 32)
    state
  end

  defp creature(guid, row, ai) do
    %{
      entity: %Entity{guid: guid, type: :creature, position: @start, creature_id: 1},
      template: %{display_info: 0, max_health: 100, level: 1},
      ai: ai,
      spawn_def: %{},
      creature_row: row
    }
  end

  defp patrol do
    AI.new(@start,
      patrol_waypoints: [%{position: @start}, %{position: @goal}],
      patrol_speed: 3.0
    )
  end

  # What this process is told, as a player in sight of the unit, while `fun` runs.
  defp told(guid, fun) do
    viewer = self()
    CreatureViewers.add(guid, viewer)
    on_exit(fn -> CreatureViewers.remove_all(viewer) end)
    fun.()
    assert_receive {:"$gen_cast", {:send_packet, :server_entity_command, payload}}
    CreatureViewers.remove(guid, viewer)
    state(payload)
  end

  defp patrols(row) do
    {{:ok, guid}, cs} = Creatures.spawn(Creatures.new(1), 1, @start)

    cs =
      Creatures.update(cs, guid, fn c ->
        c |> Map.put(:creature_row, row) |> Map.put(:ai, patrol())
      end)

    player = %{
      position: @player_at,
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 1,
      connection: nil,
      stealthed?: false
    }

    told(guid, fn ->
      Creatures.tick(cs, %{1 => player}, System.monotonic_time(:millisecond), idle: true)
    end)
  end

  # A guid no other test's viewers have.
  defp guid, do: 0x3000_0000 + System.unique_integer([:positive])

  test "on its path, one that hovers has no ground bit and one that walks has it" do
    assert patrols(@hover_row) == @moving_hover
    assert patrols(@ground_row) == @moving_on_ground
  end

  test "running at somebody or along a script's path, the same" do
    for {row, expected} <- [{@hover_row, @moving_hover}, {@ground_row, @moving_on_ground}] do
      c = creature(guid(), row, AI.new(@start, wander_enabled: false))

      assert told(c.entity.guid, fn -> CreatureCombat.script_move(c, @goal, 5.0, 0) end) ==
               expected

      c = creature(guid(), row, AI.new(@start, wander_enabled: false))

      assert told(c.entity.guid, fn -> CreatureCombat.script_path(c, [@goal], 5.0, 0) end) ==
               expected
    end
  end

  test "who comes into view on its way is told the same" do
    path = [@start, @goal]

    ai = %{
      patrol()
      | state: :patrol,
        movement_path: path,
        movement_start_time: System.monotonic_time(:millisecond) - 1_000,
        movement_duration: Movement.path_duration(path, 3.0)
    }

    for {row, expected} <- [{@hover_row, @moving_hover}, {@ground_row, @moving_on_ground}] do
      assert {:server_entity_command, payload} =
               creature(77, row, ai)
               |> CreatureView.packets_for()
               |> List.keyfind(:server_entity_command, 0)

      assert state(payload) == expected
    end
  end

  test "one that walks on a prop is drawn at the height of its walk, and only then" do
    path = [@start, @goal]
    c = creature(77, @ground_row, AI.new(@start, wander_enabled: false))
    raised = %{c | spawn_def: %{raised: path}}

    walking =
      &%{
        &1
        | ai: %{
            &1.ai
            | state: :wandering,
              movement_path: path,
              movement_start_time: System.monotonic_time(:millisecond) - 1_000,
              movement_duration: Movement.path_duration(path, 3.0)
          }
      }

    # Who comes into view on its way.
    for {c, expected} <- [{raised, 0x002}, {c, @moving_on_ground}] do
      assert {:server_entity_command, payload} =
               c
               |> walking.()
               |> CreatureView.packets_for()
               |> List.keyfind(:server_entity_command, 0)

      assert state(payload) == expected
    end

    # Running at somebody it keeps its height as long as it is on its prop, and moves like all others elsewhere.
    guid = guid()
    raised = put_in(raised.entity.guid, guid)
    off = {5030.0, 0.0, 5000.0}

    for {goal, expected} <- [{@goal, 0x002}, {off, @moving_on_ground}] do
      assert told(guid, fn -> CreatureCombat.script_move(raised, goal, 5.0, 0) end) == expected
    end

    assert [%{type: :set_state, state: 0} | _] = CreatureMovement.stop_commands(@start, :raised)
    assert [%{type: :set_state_default} | _] = CreatureMovement.stop_commands(@start, 0)

    # A hovering one has its mode's state, on a prop too.
    assert ServerEntityCreate.walk_mode(%{raised | creature_row: @hover_row}) == 2
  end

  test "a corpse that falls lies on the terrain: the ground bit only for one that walked" do
    fall = fn mode ->
      {x, y, z} = @start

      [first | _] =
        CorpseFall.commands({x, y + 20.0, z}, @start, 2_000, {0.0, 0.0, 0.0}, :terrain, mode)

      first
    end

    assert fall.(0) == %{type: :set_state, state: 0x100}
    assert fall.(2) == %{type: :set_state, state: 0x480}
  end

  test "the state of each mode, moving and at rest, is the client's own" do
    states =
      for mode <- 0..3 do
        [%{type: :set_state, state: moving} | _] =
          CreatureMovement.path_commands([@start, @goal], 3.0, mode)

        {moving, CreatureMovement.resting_state(mode)}
      end

    assert states == [{0x102, 0x100}, {0x282, 0x280}, {0x482, 0x480}, {0x082, 0x080}]
  end
end
