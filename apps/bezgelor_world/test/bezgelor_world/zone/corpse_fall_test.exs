defmodule BezgelorWorld.Zone.CorpseFallTest do
  @moduledoc """
  A flyer that dies comes down to the floor or terrain below it (`Zone.CorpseFall`):
  who falls, how far and how fast, and the packets a Honeysting Striker killed
  in the air sends (fall, then death state), each checked against the client's
  parser. The terrain is a flat test map at the Striker's spawn, the floors are flat ones over it.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.{ClientOracle, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerEntityCommand, ServerEntityCreate}
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{CorpseFall, Creatures}

  @galeras 51
  @striker 21_644
  @tmp Path.join(System.tmp_dir!(), "bezgelor_corpse_fall_#{System.unique_integer([:positive])}")

  setup do
    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, @tmp)

    on_exit(fn ->
      CreatureViewers.remove_all(self())

      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(@tmp)
    end)

    :ok
  end

  defp now, do: System.monotonic_time(:millisecond)

  # The Eastern map with every cell of the area under {x, z} flat at `height`.
  defp flat_terrain(x, z, height) do
    File.mkdir_p!(@tmp)
    gx = floor((x + 64 * 512) / 512)
    gz = floor((z + 64 * 512) / 512)
    grid_at = 8 + 128 * 128 * 4
    cells_at = grid_at + 256 * 4

    grid_index =
      for i <- 0..(128 * 128 - 1),
          into: <<>>,
          do: <<if(i == gz * 128 + gx, do: grid_at, else: 0)::little-32>>

    cell_index = for i <- 0..255, into: <<>>, do: <<cells_at + i * 578::little-32>>
    cell = :binary.copy(<<round((height + 2048) * 8)::little-16>>, 289)

    File.write!(Path.join(@tmp, "Eastern.bzt"), [
      "BZTR",
      <<1::little-32>>,
      grid_index,
      cell_index,
      :binary.copy(cell, 256)
    ])
  end

  # Floors on the Eastern map, in the 32 m cell under {x, z}.
  defp flat_floors(x, z, heights),
    do: BezgelorWorld.FloorsFixture.write(@tmp, "Eastern", {x, z}, heights)

  defp spawn_def(creature_id) do
    {:ok, zone} = Store.get_creature_spawns(@galeras)
    Enum.find(zone.creature_spawns, &(&1.creature_id == creature_id))
  end

  defp loaded(spawn_def) do
    {1, cs} = Creatures.load_spawns(Creatures.new(@galeras), spawns: [spawn_def])
    [{guid, _}] = Map.to_list(cs.creatures)
    {guid, cs}
  end

  # The creature as stored (not moved to its current position, which is the AI's).
  defp creature(cs, guid), do: Map.fetch!(cs.creatures, guid)

  describe "who falls" do
    test "birds and insects (0x20), hovering units (0x1000); not swimmers, objects or ground creatures" do
      assert CorpseFall.flyer_row?(%{flags: 0x1024, creature2ArcheTypeId: 14})
      assert CorpseFall.flyer_row?(%{flags: 0x24, creature2ArcheTypeId: 10})
      assert CorpseFall.flyer_row?(%{flags: 0x1004, creature2ArcheTypeId: 10})
      refute CorpseFall.flyer_row?(%{flags: 0x204, creature2ArcheTypeId: 20})
      refute CorpseFall.flyer_row?(%{flags: 0x12093, creature2ArcheTypeId: 29})
      refute CorpseFall.flyer_row?(%{flags: 0x4004, creature2ArcheTypeId: 11})
      refute CorpseFall.flyer_row?(%{})
    end

    test "from the client tables: Honeysting Striker, Razorbeak Riptalon fly; a Chaar swims" do
      assert CorpseFall.flyer?(@striker)
      assert CorpseFall.flyer?(16_700)
      refute CorpseFall.flyer?(22_610)
      refute CorpseFall.flyer?(nil)
    end
  end

  describe "fall_to/2" do
    test "the commands: ground state, facing, a straight path at the fall's pace" do
      assert [
               %{type: :set_state, state: 0x100},
               %{type: :set_move_defaults},
               %{type: :set_rotation, rotation: {1.5, +0.0, +0.0}},
               %{
                 type: :set_position_path,
                 positions: [{1.0, -835.0, 3.0}, {1.0, -855.0, 3.0}],
                 speed: speed
               }
             ] =
               CorpseFall.commands(
                 {1.0, -835.0, 3.0},
                 {1.0, -855.0, 3.0},
                 2000,
                 {1.5, 0.0, 0.0},
                 :terrain
               )

      assert_in_delta speed, 10.0, 0.001
    end

    # With it the client drew the corpse on the terrain 1.6 m under the floor (seen 2026-12-23).
    test "on a floor without the ground bit, the rest as on the terrain" do
      commands =
        &CorpseFall.commands({1.0, -835.0, 3.0}, {1.0, -855.0, 3.0}, 2000, {1.5, 0.0, 0.0}, &1)

      assert [%{type: :set_state, state: 0} | rest] = commands.(:floor)
      assert [_ | ^rest] = commands.(:terrain)
    end

    test "from half a metre over a floor, from 2 m over the terrain" do
      assert CorpseFall.fall_to(-855.0, {1.0, -854.5, 3.0}, :floor) == :stay
      assert {:fall, _, _, :floor} = CorpseFall.fall_to(-855.0, {1.0, -854.4, 3.0}, :floor)
      assert CorpseFall.fall_to(-855.0, {1.0, -853.1, 3.0}) == :stay
      assert {:fall, _, _, :terrain} = CorpseFall.fall_to(-855.0, {1.0, -852.9, 3.0})
    end

    test "falls more than 2 m to the terrain, at free-fall pace" do
      assert {:fall, {1.0, -855.0, 3.0}, ms, :terrain} =
               CorpseFall.fall_to(-855.0, {1.0, -835.0, 3.0})

      # sqrt(2 * 20 / 9.8) s
      assert_in_delta ms, 2020, 5
    end

    test "2 m or less is the client's own ground correction; no terrain, no fall" do
      assert CorpseFall.fall_to(-855.0, {1.0, -853.0, 3.0}) == :stay
      assert CorpseFall.fall_to(-855.0, {1.0, -860.0, 3.0}) == :stay
      assert CorpseFall.fall_to(nil, {1.0, -835.0, 3.0}) == :stay
    end

    test "in hover mode the client lowers nothing: the last 2 m are a fall too" do
      assert {:fall, {1.0, -855.0, 3.0}, 553, :terrain} =
               CorpseFall.fall_to(-855.0, {1.0, -853.5, 3.0}, :terrain, 2)

      assert {:fall, _, 250, :terrain} =
               CorpseFall.fall_to(-855.0, {1.0, -854.8, 3.0}, :terrain, 2)

      assert CorpseFall.fall_to(-855.0, {1.0, -854.95, 3.0}, :terrain, 2) == :stay
      assert CorpseFall.fall_to(-855.0, {1.0, -860.0, 3.0}, :terrain, 2) == :stay
    end

    test "landing/4 only for flyers" do
      flat_terrain(1.0, 3.0, -855.0)

      assert {:fall, _, _, :terrain} =
               CorpseFall.landing(@galeras, @striker, {1.0, -835.0, 3.0})

      assert CorpseFall.landing(@galeras, 22_610, {1.0, -835.0, 3.0}) == :stay
      assert CorpseFall.landing(nil, @striker, {1.0, -835.0, 3.0}, -850.0) == :stay
    end
  end

  describe "the surface it comes to rest on" do
    @x 4100.5
    @z -2100.5

    defp rest(y) do
      case CorpseFall.landing(@galeras, @striker, {@x, y, @z}) do
        {:fall, {@x, height, @z}, _ms, _surface} -> Float.round(height, 2)
        :stay -> :stay
      end
    end

    test "the highest floor at or under it, else the terrain" do
      flat_terrain(@x, @z, -900.0)
      flat_floors(@x, @z, [-890.0, -870.0])

      assert rest(-860.0) == -870.0
      assert rest(-875.0) == -890.0
      assert rest(-895.0) == -900.0
    end

    test "no floor file, or a place outside its areas: the terrain, as before" do
      flat_terrain(@x, @z, -900.0)
      assert rest(-860.0) == -900.0

      flat_floors(@x + 1000, @z, [-870.0])
      assert rest(-860.0) == -900.0
    end

    test "on a floor it stays; a metre over one it comes down, a metre over the terrain the client lowers it" do
      flat_terrain(@x, @z, -900.0)
      flat_floors(@x, @z, [-870.0])

      # (the file's floor may be a little over its feet)
      assert rest(-870.4) == :stay
      assert rest(-869.6) == :stay
      assert rest(-869.0) == -870.0
      assert rest(-899.0) == :stay
    end

    test "a floor a little over it is not under it" do
      flat_terrain(@x, @z, -900.0)
      flat_floors(@x, @z, [-870.0])
      assert rest(-871.5) == -900.0
    end

    test "terrain up to 5 m over it is the hill it fought beside: it stays, and does not fall under the ground" do
      check = fn ->
        assert rest(-901.0) == :stay
        assert rest(-904.5) == :stay
        assert rest(-905.5) == -950.0
      end

      flat_floors(@x, @z, [-950.0, {-900.0, :terrain}])
      check.()
      flat_floors(@x, @z, [-950.0])
      flat_terrain(@x, @z, -900.0)
      check.()
    end

    test "a floor under the ground is no place for one killed over the ground, the ground none for one under it" do
      flat_terrain(@x, @z, -900.0)
      flat_floors(@x, @z, [-950.0])

      assert rest(-890.0) == -900.0
      assert rest(-940.0) == -950.0
    end

    test "without a terrain file: the terrain in the floors' file, or the floor" do
      flat_floors(@x, @z, [-950.0, {-900.0, :terrain}, -870.0])

      assert rest(-860.0) == -870.0
      assert rest(-890.0) == -900.0
      assert rest(-940.0) == -950.0
      assert rest(-960.0) == :stay
    end

    test "the terrain file's height goes before the one in the floors' file" do
      flat_terrain(@x, @z, -900.0)
      flat_floors(@x, @z, [{-899.0, :terrain}])
      assert rest(-890.0) == -900.0
    end

    test "it says which of the two it lands on" do
      flat_terrain(@x, @z, -900.0)
      flat_floors(@x, @z, [-870.0])
      landing = &CorpseFall.landing(@galeras, @striker, {@x, &1, @z})

      assert {:fall, _, _, :floor} = landing.(-860.0)
      assert {:fall, _, _, :terrain} = landing.(-880.0)
    end

    test "the floor its spawn names counts only where the floors' file knows nothing" do
      rest = fn y ->
        case CorpseFall.landing(@galeras, @striker, {@x, y, @z}, -880.0) do
          {:fall, {_, height, _}, _, surface} -> {height, surface}
          :stay -> :stay
        end
      end

      flat_terrain(@x, @z, -900.0)
      assert rest.(-860.0) == {-880.0, :floor}
      assert rest.(-880.4) == :stay

      # The file covers another place.
      flat_floors(@x + 1000, @z, [-870.0])
      assert rest.(-860.0) == {-880.0, :floor}

      # It covers this one: a floor over the spawn's, one under it, none.
      flat_floors(@x, @z, [-870.0])
      assert rest.(-860.0) == {-870.0, :floor}
      flat_floors(@x, @z, [-890.0])
      assert rest.(-860.0) == {-890.0, :floor}
      flat_floors(@x, @z, [])
      assert rest.(-860.0) == {-900.0, :terrain}
    end

    test "a ground creature stays, whatever is under it" do
      flat_terrain(@x, @z, -900.0)
      flat_floors(@x, @z, [-870.0])
      assert CorpseFall.landing(@galeras, 22_610, {@x, -860.0, @z}) == :stay
    end
  end

  describe "a Honeysting Striker killed in the air" do
    setup do
      spawn = spawn_def(@striker)
      [x, y, z] = spawn.position
      %{spawn: spawn, x: x, y: y, z: z}
    end

    test "falls to the terrain, the death state follows, the corpse and its loot are on the ground",
         c do
      ground = c.y - 15.0
      flat_terrain(c.x, c.z, ground)
      {guid, cs} = loaded(c.spawn)
      CreatureViewers.add(guid, self())

      assert {{:ok, :killed, _}, cs} = Creatures.damage(cs, guid, 0x2000_0001, 10_000_000, now())

      assert_receive {:"$gen_cast", {:send_packet, :server_entity_command, fall}}
      assert_receive {:"$gen_cast", {:send_packet, :server_entity_death_state, dead}}

      # The path goes from where it died straight down to the terrain (the
      # payload as CorpseFall.commands/6 encodes it, with the packet's time). It hovers
      # (mode 2), so its state has no ground bit.
      terrain = BezgelorData.Terrain.height_at(@galeras, c.x, c.z)
      assert_in_delta terrain, ground, 0.2
      assert {:fall, landing, ms, :terrain} = CorpseFall.fall_to(terrain, {c.x, c.y, c.z})
      rotation = Creatures.get(cs, guid, now()).entity.rotation
      <<_guid::binary-size(4), time::little-32, _::binary>> = fall

      {:ok, w} =
        ServerEntityCommand.write(
          %ServerEntityCommand{
            guid: guid,
            time: time,
            server_controlled: true,
            commands: CorpseFall.commands({c.x, c.y, c.z}, landing, ms, rotation, :terrain, 2)
          },
          PacketWriter.new()
        )

      assert fall == PacketWriter.to_binary(w)

      # Where the server has it (loot, late viewers): on the ground.
      {_, y, _} = Creatures.get(cs, guid, now()).entity.position
      assert_in_delta y, ground, 0.2
      assert is_binary(dead)
    end

    test "over a building it falls to the floor: the path and the corpse", c do
      flat_terrain(c.x, c.z, c.y - 60.0)
      flat_floors(c.x, c.z, [c.y - 60.0, c.y - 8.0, c.y + 5.0])
      {guid, cs} = loaded(c.spawn)
      CreatureViewers.add(guid, self())
      test = self()

      :telemetry.attach(
        "corpse-fall-floor",
        [:bezgelor, :corpse_fall, :fall],
        fn _, m, meta, _ -> send(test, {:fell, m, meta}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach("corpse-fall-floor") end)

      assert {{:ok, :killed, _}, cs} = Creatures.damage(cs, guid, 0x2000_0001, 10_000_000, now())
      assert_receive {:fell, %{drop: drop}, %{creature_id: @striker}}
      assert_in_delta drop, 8.0, 0.1
      assert_receive {:"$gen_cast", {:send_packet, :server_entity_command, fall}}

      # The file's heights are in steps of 1/8 m.
      floor = round((c.y - 8.0 + 2048) * 8) / 8 - 2048
      assert Creatures.get(cs, guid, now()).entity.position == {c.x, floor, c.z}

      assert {:fall, landing, ms, :floor} = CorpseFall.fall_to(floor, {c.x, c.y, c.z}, :floor)
      rotation = Creatures.get(cs, guid, now()).entity.rotation
      <<_guid::binary-size(4), time::little-32, _::binary>> = fall

      {:ok, w} =
        ServerEntityCommand.write(
          %ServerEntityCommand{
            guid: guid,
            time: time,
            server_controlled: true,
            commands: CorpseFall.commands({c.x, c.y, c.z}, landing, ms, rotation, :floor, 2)
          },
          PacketWriter.new()
        )

      assert fall == PacketWriter.to_binary(w)
    end

    test "stays on the floor of a building its spawn names, the terrain far below", c do
      flat_terrain(c.x, c.z, c.y - 15.0)

      for floor <- [c.y - 0.3, c.y - 1.0, c.y - 5.0] do
        {guid, cs} = loaded(Map.put(c.spawn, :floor, floor))
        # The building surface has the same half-metre tolerance in hover mode.
        assert ServerEntityCreate.movement_mode(creature(cs, guid)) == 2

        assert {{:ok, :killed, _}, cs} =
                 Creatures.damage(cs, guid, 0x2000_0001, 10_000_000, now())

        {_, y, _} = Creatures.get(cs, guid, now()).entity.position
        assert_in_delta y, if(floor == c.y - 0.3, do: c.y, else: floor), 0.2
      end
    end

    # The client's own parser takes the fall and the death state as sent (and
    # refuses them cut short).
    @tag :client_oracle
    test "the client accepts the death sequence", c do
      flat_terrain(c.x, c.z, c.y - 30.0)
      {guid, cs} = loaded(c.spawn)
      CreatureViewers.add(guid, self())
      assert {{:ok, :killed, _}, _cs} = Creatures.damage(cs, guid, 0x2000_0001, 10_000_000, now())

      assert_receive {:"$gen_cast", {:send_packet, :server_entity_command, fall}}
      assert_receive {:"$gen_cast", {:send_packet, :server_entity_death_state, dead}}
      assert :ok = ClientOracle.accepts?(:server_entity_command, fall)
      assert :ok = ClientOracle.accepts?(:server_entity_death_state, dead)

      assert {:error, _} =
               ClientOracle.accepts?(
                 :server_entity_command,
                 binary_part(fall, 0, byte_size(fall) - 2)
               )

      assert {:error, _} =
               ClientOracle.accepts?(
                 :server_entity_death_state,
                 binary_part(dead, 0, byte_size(dead) - 2)
               )
    end

    test "1 m above the terrain it falls that metre", c do
      flat_terrain(c.x, c.z, c.y - 1.0)
      {guid, cs} = loaded(c.spawn)
      CreatureViewers.add(guid, self())
      assert {{:ok, :killed, _}, cs} = Creatures.damage(cs, guid, 0x2000_0001, 10_000_000, now())
      assert_receive {:"$gen_cast", {:send_packet, :server_entity_command, _}}
      {_, y, _} = Creatures.get(cs, guid, now()).entity.position
      assert_in_delta y, c.y - 1.0, 0.2
    end
  end

  describe "a Bladetalon Gribbon, a flyer in Walk" do
    test "on the floor of a building its spawn names it falls that floor's drop, the terrain far below" do
      spawn = spawn_def(16_700)
      [x, y, z] = spawn.position
      c = %{x: x, y: y, z: z}
      flat_terrain(c.x, c.z, c.y - 15.0)

      for {floor, rest} <- [{c.y - 0.3, c.y}, {c.y - 1.0, c.y - 1.0}, {c.y - 5.0, c.y - 5.0}] do
        {guid, cs} = loaded(Map.put(spawn, :floor, floor))
        # The client's own correction of up to 2 m in Walk (mode 0) knows the terrain, not a floor: half a metre is the
        # most a floor leaves to it.
        assert ServerEntityCreate.movement_mode(creature(cs, guid)) == 0

        assert {{:ok, :killed, _}, cs} =
                 Creatures.damage(cs, guid, 0x2000_0001, 10_000_000, now())

        {_, y, _} = Creatures.get(cs, guid, now()).entity.position
        assert_in_delta y, rest, 0.2
      end
    end

    test "dying 1 m above the terrain sends no fall (the client's own correction)" do
      spawn = spawn_def(16_700)
      [x, y, z] = spawn.position
      c = %{x: x, y: y, z: z}
      flat_terrain(c.x, c.z, c.y - 1.0)
      {guid, cs} = loaded(spawn)
      CreatureViewers.add(guid, self())

      assert {{:ok, :killed, _}, cs} = Creatures.damage(cs, guid, 0x2000_0001, 10_000_000, now())
      assert_receive {:"$gen_cast", {:send_packet, :server_entity_death_state, _}}
      refute_received {:"$gen_cast", {:send_packet, :server_entity_command, _}}
      assert Creatures.get(cs, guid, now()).entity.position == {c.x, c.y, c.z}
    end
  end
end
