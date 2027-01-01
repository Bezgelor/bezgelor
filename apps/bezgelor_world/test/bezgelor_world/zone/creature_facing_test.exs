defmodule BezgelorWorld.Zone.CreatureFacingTest do
  @moduledoc """
  Creatures face the direction they were captured facing (the retail spawn
  captures' rotation: yaw, pitch, roll), not north: the rotation ServerEntityCreate
  sends for Thayd's NPCs is read back from the packet bytes and compared with the
  capture, and every packet is checked against the client's parser. Also what a
  creature that has been fighting turns back to.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.{ClientOracle, PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  @moduletag :client_oracle

  @thayd 51
  # Known Thayd NPCs of the NexusForever captures: {name, Creature2 id, x, z,
  # captured yaw}. The Thayd Guardsman stands at the Transmat Terminal.
  @thayd_npcs [
    {"Thayd Guardsman", 44_886, 4257.0, -2210.0, -3.14},
    {"Thayd Warbot Guard", 52_579, 4241.0, -2225.0, 1.84},
    {"Pilgrim", 66_016, 4249.0, -2236.0, 0.44},
    {"Pilgrim", 66_018, 4245.0, -2239.0, 3.0},
    {"Apprentice Chronicler", 66_009, 4245.0, -2241.0, 3.02},
    {"Protostar Housing Representative", 54_197, 4263.0, -2166.0, -2.8}
  ]

  defp world_spawns do
    {:ok, zone} = Store.get_creature_spawns(@thayd)
    zone.creature_spawns
  end

  defp spawned(spawn_defs) do
    {count, cs} = Creatures.load_spawns(Creatures.new(@thayd), spawns: spawn_defs)
    assert count == length(spawn_defs)
    Map.values(cs.creatures)
  end

  # The SetRotation command's vector in the packet's initial commands, read
  # back from the bytes (the layout `ServerEntityCreateTest` walks).
  defp sent_rotation(payload) do
    r = PacketReader.new(payload)
    {r, _} = bits(r, [32, 6, 18, 8, 8])
    {:ok, stat_count, r} = PacketReader.read_bits(r, 5)

    r =
      Enum.reduce(1..stat_count//1, r, fn _, r ->
        {:ok, _stat, r} = PacketReader.read_bits(r, 5)
        {:ok, type, r} = PacketReader.read_bits(r, 2)
        {r, _} = bits(r, if(type == 2, do: [32, 32], else: [32]))
        r
      end)

    {r, _} = bits(r, [32])
    {:ok, count, r} = PacketReader.read_bits(r, 5)

    Enum.reduce_while(1..count, r, fn _, r ->
      {:ok, id, r} = PacketReader.read_bits(r, 5)

      widths =
        case id do
          1 -> [32]
          2 -> [32, 32, 32, 1]
          8 -> [16, 16, 16, 1]
          10 -> [1]
          11 -> [16, 16, 16, 1]
          13 -> [1]
          14 -> [32, 32, 32, 1]
          22 -> [16, 1]
          24 -> [32]
          26 -> [1]
          27 -> [32]
          29 -> [1]
        end

      {r, values} = bits(r, widths)

      if id == 14 do
        [_blend, z, y, x] = values
        {:halt, {f32(x), f32(y), f32(z)}}
      else
        {:cont, r}
      end
    end)
  end

  defp f32(bits) do
    <<f::float-32>> = <<bits::32>>
    f
  end

  defp bits(r, widths) do
    Enum.reduce(widths, {r, []}, fn w, {r, acc} ->
      {:ok, v, r} = PacketReader.read_bits(r, w)
      {r, [v | acc]}
    end)
  end

  defp payload(creature_state) do
    {:ok, writer} = ServerEntityCreate.write(ServerEntityCreate.from_creature(creature_state), PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp close?({a, b, c}, [x, y, z]), do: Enum.all?([{a, x}, {b, y}, {c, z}], fn {got, want} -> abs(got - want) < 1.0e-5 end)

  test "Thayd's NPCs are sent facing their captured direction" do
    spawns = world_spawns()

    for {name, creature_id, x, z, yaw} <- @thayd_npcs do
      # (Spawn ids repeat between the captured zones; a creature and a place name a spawn.)
      spawn =
        Enum.find(spawns, fn s ->
          [sx, _, sz] = s.position
          s.creature_id == creature_id and abs(sx - x) < 1.0 and abs(sz - z) < 1.0
        end)

      assert spawn, "#{name} (#{creature_id}) is not in the capture near #{x}, #{z}"
      [captured_yaw | _] = spawn.rotation
      assert abs(captured_yaw - yaw) < 0.01

      [c] = spawned([spawn])
      sent = c |> payload() |> sent_rotation()

      assert close?(sent, spawn.rotation), "#{name}: sent #{inspect(sent)}, captured #{inspect(spawn.rotation)}"
      assert elem(sent, 0) != 0.0
      assert :ok = ClientOracle.accepts?(:server_entity_create, payload(c))
    end
  end

  test "every spawn in Thayd's streets sends its captured rotation; they do not all face the same way" do
    # The Transmat Terminal's surroundings (BindPoint 'Thayd': 4261, -2211), 120 units.
    defs =
      for s <- world_spawns(),
          (s[:entity_type] || 0) == 0,
          [x, _, z] = s.position,
          :math.sqrt(:math.pow(x - 4261.0, 2) + :math.pow(z + 2211.0, 2)) < 120.0,
          do: s

    assert length(defs) > 40

    rotations =
      for c <- spawned(defs) do
        sent = payload(c) |> sent_rotation()
        want = Enum.find(defs, &(&1.creature_id == c.entity.creature_id and &1.position == Tuple.to_list(c.entity.position))).rotation
        assert close?(sent, want)
        sent
      end

    yaws = rotations |> Enum.map(fn {yaw, _, _} -> Float.round(yaw, 1) end) |> Enum.uniq()
    assert length(yaws) > 20
  end

  test "script spawns keep the yaw they were given" do
    {{:ok, guid}, cs} =
      Creatures.spawn_dynamic(Creatures.new(@thayd), %{
        creature_id: 44_886,
        position: [4257.0, -810.0, -2210.0],
        rotation: {1.25, 0.0, 0.0}
      })

    assert close?(sent_rotation(payload(cs.creatures[guid])), [1.25, 0.0, 0.0])
  end

  describe "after a fight" do
    defp standing(rotation) do
      [c] =
        spawned([
          %{creature_id: 44_886, position: [4257.0, -810.0, -2210.0], rotation: rotation, entity_type: 0, respawn_time_ms: 300_000}
        ])

      c
    end

    test "a creature that stands where it was put turns back to its spawn facing" do
      c = standing([2.0, 0.0, 0.0])
      assert [%{type: :set_rotation, rotation: {2.0, +0.0, +0.0}, blend: true}] = CreatureCombat.facing_commands(c)
      assert [%{type: :set_rotation, blend: false}] = CreatureCombat.facing_commands(c, false)
    end

    test "a patroller or wanderer faces where it walks, so is not turned" do
      c = standing([2.0, 0.0, 0.0])
      assert CreatureCombat.facing_commands(%{c | ai: %{c.ai | wander_enabled: true}}) == []

      waypoints = [%{position: {0.0, 0.0, 0.0}, pause_ms: 0}, %{position: {5.0, 0.0, 0.0}, pause_ms: 0}]
      assert CreatureCombat.facing_commands(%{c | ai: %{c.ai | patrol_waypoints: waypoints}}) == []
    end

    test "the turn command is accepted by the client" do
      c = standing([2.0, 0.0, 0.0])
      data = BezgelorProtocol.CreatureMovement.encode(c.entity.guid, CreatureCombat.facing_commands(c))
      assert :ok = ClientOracle.accepts?(:server_entity_command, data)
    end
  end
end
