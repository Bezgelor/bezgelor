defmodule BezgelorProtocol.Packets.World.ServerEntityCreateTest do
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorProtocol.{PacketReader, PacketWriter}

  defp creature_state(spawn_def \\ %{}) do
    %{
      entity: %BezgelorCore.Entity{
        guid: 0x4000_0001,
        type: :creature,
        level: 3,
        position: {91.0, -850.0, -470.0},
        rotation: {1.5, 0.0, 0.0},
        health: 100,
        max_health: 100,
        creature_id: 73416,
        faction: 219
      },
      template: %{display_info: 29333, max_health: 100, level: 3},
      spawn_def: Map.merge(%{entity_type: 0, faction1: 219, faction2: 219}, spawn_def)
    }
  end

  # Read up to the initial movement commands and return their ids.
  defp command_ids(packet), do: Enum.map(commands(packet), &elem(&1, 0))

  # The initial movement commands as `{id, [values]}`.
  defp commands(packet) do
    {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
    r = PacketReader.new(PacketWriter.to_binary(writer))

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

    {ids, _r} =
      Enum.map_reduce(1..count, r, fn _, r ->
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
        {{id, Enum.reverse(values)}, r}
      end)

    ids
  end

  defp bits(r, widths) do
    Enum.reduce(widths, {r, []}, fn w, {r, acc} ->
      {:ok, v, r} = PacketReader.read_bits(r, w)
      {r, [v | acc]}
    end)
  end

  describe "from_creature/1" do
    test "uses NexusForever's initial commands, letting the client derive state and mode" do
      packet = ServerEntityCreate.from_creature(creature_state())
      assert packet.initial_commands == :client_defaults

      # Platform, Position, VelocityDefaults, MoveDefaults, Rotation, Scale,
      # StateDefault (26, not SetState(0) which leaves units floating), ModeDefault
      assert command_ids(packet) == [1, 2, 10, 13, 14, 22, 26, 29]
    end

    # Iruki Boldbeard (67663): Creature2 flags 0x1886 (0x1000 hover), an Eeklu model with only
    # hover animations (Default_Hover_Death, no Default_Death).
    test "a hover creature (Creature2 flag 0x1000) is created in hover mode: SetMode 2, not ModeDefault" do
      state = Map.put(creature_state(), :creature_row, %{flags: 0x1886, creature2ArcheTypeId: 17})
      packet = ServerEntityCreate.from_creature(state)

      assert command_ids(packet) == [1, 2, 10, 13, 14, 22, 26, 27]
      assert List.last(commands(packet)) == {27, [2]}
    end

    test "objects and swimmers with flag 0x1000, and ground creatures, keep ModeDefault" do
      for row <- [
            %{flags: 0x1000, creature2ArcheTypeId: 29},
            %{flags: 0x1200, creature2ArcheTypeId: 17},
            %{flags: 0x4886, creature2ArcheTypeId: 17}
          ] do
        packet = ServerEntityCreate.from_creature(Map.put(creature_state(), :creature_row, row))
        assert List.last(command_ids(packet)) == 29, inspect(row)
      end
    end

    test "a spawn placed tipped over keeps its own mode (3, Free), in which the client applies pitch and roll" do
      packet = ServerEntityCreate.from_creature(creature_state(%{mode: 3}))
      assert List.last(commands(packet)) == {27, [3]}

      packet = ServerEntityCreate.from_creature(creature_state(%{mode: 3, keep_height: true}))
      assert List.last(commands(packet)) == {27, [3]}
    end

    test "the explicit initial commands (players) are unchanged" do
      # (a NonPlayer model so the test reader can skip it)
      packet = %ServerEntityCreate{entity_type: 0, creature_id: 1}
      assert packet.initial_commands == :explicit
      assert command_ids(packet) == [1, 2, 8, 11, 14, 22, 24, 27]
    end

    test "vendors get HasInteractionPrereq so the client shows them as vendors" do
      assert ServerEntityCreate.from_creature(creature_state(%{vendor: true})).create_flags == 0x04
      assert ServerEntityCreate.from_creature(creature_state()).create_flags == 0
    end

    test "a harvest node is not offered as a vendor (#1737)" do
      node = creature_state(%{entity_type: ServerEntityCreate.harvest_unit_type()})
      assert Bitwise.band(ServerEntityCreate.from_creature(node).create_flags, 0x04) == 0
    end

    test "a Destructible (2) is written with its creature alone, and with the health a player can take from it" do
      spawn_def = %{entity_type: 2, faction1: 988, faction2: 988, quest_checklist_idx: 5}
      state = put_in(creature_state(spawn_def).entity.level, 46)
      packet = ServerEntityCreate.from_creature(state)

      assert packet.entity_type == 2
      assert packet.stats == [{0, 0, 100}, {10, 0, 46}]
      assert packet.properties == [{7, 100.0, 100.0}]

      # Guid, type and creature (18 bits), then 8 bits and the count of the stats: no quest checklist index between.
      {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
      r = PacketReader.new(PacketWriter.to_binary(writer))
      {_r, read} = bits(r, [32, 6, 18, 8, 5])
      assert [_guid, 2, 73_416, _, 2] = Enum.reverse(read)
    end

    test "sends both spawn factions" do
      packet = ServerEntityCreate.from_creature(creature_state(%{faction1: 174, faction2: 166}))
      assert {packet.faction1, packet.faction2} == {174, 166}
    end

    test "uses the spawn's captured stats except health and shield" do
      overrides = [
        %{stat_id: 0, value: 51_803_840.0},
        %{stat_id: 10, value: 50.0},
        %{stat_id: 12, value: 1.0},
        %{stat_id: 14, value: 4745.0},
        %{stat_id: 15, value: 1.0},
        %{stat_id: 20, value: 46_024_420.0}
      ]

      packet = ServerEntityCreate.from_creature(creature_state(%{stat_overrides: overrides}))
      stats = Map.new(packet.stats, fn {id, type, value} -> {id, {type, value}} end)

      assert stats[0] == {0, 100}
      assert stats[10] == {0, 50.0}
      # StandState is a Data stat
      assert stats[12] == {2, 1.0}
      assert stats[14] == {0, 4745.0}
      assert stats[15] == {0, 1.0}
      refute Map.has_key?(stats, 20)
      # still decodes
      assert length(command_ids(packet)) == 8
    end

    test "a Simple unit is created without health, level or a maximum: its name, no health bar (issue 2242)" do
      unit = ServerEntityCreate.from_creature(creature_state(%{entity_type: 10}))
      assert {unit.entity_type, unit.creature_id} == {10, 73_416}
      assert {unit.stats, unit.properties} == {[], []}
      # still decodes
      assert length(command_ids(unit)) == 8

      # The other kinds keep both: a non-player, an AI turret, a unit one can walk into (captured with health).
      for type <- [0, 13, 32] do
        other = ServerEntityCreate.from_creature(creature_state(%{entity_type: type}))
        assert [{0, 0, 100}, {10, 0, 3} | _] = other.stats
        assert other.properties == [{7, 100.0, 100.0}]
      end
    end

    test "a Simple unit keeps the stats captured with it, and the pose it rests in" do
      captured = [%{stat_id: 12, value: 1.0}, %{stat_id: 13, value: 0.0}]
      unit = ServerEntityCreate.from_creature(creature_state(%{entity_type: 10, stat_overrides: captured}))
      assert Enum.sort(unit.stats) == [{12, 2, 1.0}, {13, 0, 0.0}]
      assert unit.properties == []
      assert length(command_ids(unit)) == 8

      opened = ServerEntityCreate.from_creature(Map.put(creature_state(%{entity_type: 10}), :door_open, true))
      assert opened.stats == [{12, 2, 4}]
    end

    test "a Simple unit a script has hurt or killed is sent with the health it has" do
      for health <- [40, 0] do
        state = creature_state(%{entity_type: 10})
        unit = ServerEntityCreate.from_creature(put_in(state.entity.health, health))
        assert {0, 0, health} in unit.stats
        assert unit.properties == [{7, 100.0, 100.0}]
      end
    end

    test "a creature whose script set its interrupt armor is created with the maximum (property 44)" do
      plain = ServerEntityCreate.from_creature(creature_state(%{stat_overrides: [%{stat_id: 21, value: 2.0}]}))
      assert plain.properties == [{7, 100.0, 100.0}]

      for max <- [3, 0, -1] do
        set = ServerEntityCreate.from_creature(creature_state(%{interrupt_armor_max: max}))
        assert set.properties == [{7, 100.0, 100.0}, {44, max / 1.0, max / 1.0}]
        # still decodes
        assert length(command_ids(set)) == 8
      end
    end

    test "a spawn with an ActivePropId writes WorldPlacement type 1 (the unit replaces a prop of the client's world)" do
      plain = ServerEntityCreate.from_creature(creature_state(%{entity_type: 10}))
      bound = ServerEntityCreate.from_creature(creature_state(%{entity_type: 10, active_prop_id: 4_435_923}))

      assert plain.active_prop_id == 0
      assert bound.active_prop_id == 4_435_923

      size = fn packet ->
        {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
        writer |> PacketWriter.flush_bits() |> PacketWriter.to_binary() |> byte_size()
      end

      # 77 more bits than a placement of type 0 (3 bits): 10 bytes or 9, whatever the padding.
      assert size.(bound) - size.(plain) in [9, 10]
    end

    test "the placement names the world socket of a prop that stands on a housing plot" do
      # The packet as one number, its first bit the lowest (PacketWriter's order).
      bits = fn spawn ->
        # At one time: two packets made a millisecond apart also differ in it.
        packet = %{ServerEntityCreate.from_creature(creature_state(spawn)) | time: 0}
        {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
        writer |> PacketWriter.flush_bits() |> PacketWriter.to_binary() |> :binary.decode_unsigned(:little)
      end

      spawn = %{entity_type: 10, active_prop_id: 2_368_695}
      map_prop = bits.(spawn)
      changed = Bitwise.bxor(map_prop, bits.(Map.put(spawn, :socket_id, 1159)))
      at = Enum.find(0..20_000, &(Bitwise.band(Bitwise.bsr(changed, &1), 1) == 1))

      # Only the socket differs (1159 is odd: its lowest bit is the first that does), right after the prop's 64 bits.
      assert Bitwise.bsr(changed, at) == 1159
      assert map_prop |> Bitwise.bsr(at - 64) |> Bitwise.band(0xFFFF_FFFF_FFFF_FFFF) == 2_368_695
    end

    test "a unit on a housing plot writes WorldPlacement type 1 with its WorldSocket and no prop" do
      bits = fn spawn ->
        # At one time: two packets made a millisecond apart also differ in it.
        packet = %{ServerEntityCreate.from_creature(creature_state(spawn)) | time: 0}
        {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
        bytes = writer |> PacketWriter.flush_bits() |> PacketWriter.to_binary()
        # The wire's order: each byte from its lowest bit.
        for <<b <- bytes>>, i <- 0..7, into: "", do: if(Bitwise.band(Bitwise.bsr(b, i), 1) == 1, do: "1", else: "0")
      end

      placed = fn socket ->
        for v <- [{1, 2}, {0, 64}, {socket, 14}], into: "" do
          {value, size} = v
          value |> Integer.to_string(2) |> String.pad_leading(size, "0") |> String.reverse()
        end
      end

      plain = bits.(%{entity_type: 0})
      on_plot = bits.(%{entity_type: 0, socket_id: 1159})

      # The two are one message up to the placement: type 1, prop 0, socket 1159 in the place of type 0's three bits.
      same = Enum.find(0..String.length(plain), &(String.at(plain, &1) != String.at(on_plot, &1)))
      assert same, "the plot is nowhere in the message"
      assert String.slice(on_plot, same, 80) == placed.(1159)
      assert String.slice(on_plot, same + 80, 40) == String.slice(plain, same + 3, 40)
    end

    test "a plug's or a housing plant's socket is in its model, not in its WorldPlacement" do
      size = fn packet ->
        {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
        writer |> PacketWriter.flush_bits() |> PacketWriter.to_binary() |> byte_size()
      end

      for type <- [ServerEntityCreate.plug_type(), 34, 35] do
        packet = %{ServerEntityCreate.from_creature(creature_state(%{})) | entity_type: type}
        assert size.(%{packet | socket_id: 1159}) == size.(packet)
      end
    end
  end
end
