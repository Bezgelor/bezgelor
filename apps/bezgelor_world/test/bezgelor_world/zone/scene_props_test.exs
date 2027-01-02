defmodule BezgelorWorld.Zone.ScenePropsTest do
  @moduledoc """
  Scene props (`BezgelorWorld.Zone.SceneProps`): the Stormwing Striker that
  Skywatch's Holographic Data Transmitter projects, and the other non-combat
  units of quest scenes. The rule on the client's Creature2 rows, the captured
  Skywatch spawn as the zone loads it (not attackable, never aggroes), and its
  ServerEntityCreate: sent at its captured height with the explicit state (no
  Walk bit, so the client doesn't lower it into the device), accepted by the
  client's parser.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.{ClientOracle, PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, SceneProps}

  @galeras_world 51
  @striker 23_679
  @transmitter 23_682
  @researcher 23_681

  # Command ids of ServerEntityCreate's initial commands
  @set_state 24
  @set_state_default 26

  defp skywatch_spawn(creature_id) do
    {:ok, zone} = Store.get_creature_spawns(@galeras_world)

    Enum.find(zone.creature_spawns, fn s ->
      [x, _, z] = s.position
      s.creature_id == creature_id and abs(x - 5744.2) < 2.0 and abs(z + 2525.7) < 2.0
    end)
  end

  defp spawned(spawn_def) do
    {1, cs} = Creatures.load_spawns(Creatures.new(@galeras_world), spawns: [spawn_def])
    [c] = Map.values(cs.creatures)
    c
  end

  defp payload(creature_state, time \\ nil) do
    packet = ServerEntityCreate.from_creature(creature_state)
    packet = if time, do: %{packet | time: time}, else: packet
    {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  # The initial commands' ids and the SetPosition vector, read back from the bytes.
  defp commands(payload) do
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

    {_, ids, position} =
      Enum.reduce(1..count, {r, [], nil}, fn _, {r, ids, position} ->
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

        position =
          if id == 2 do
            [_blend, z, y, x] = values
            {f32(x), f32(y), f32(z)}
          else
            position
          end

        {r, [id | ids], position}
      end)

    {Enum.reverse(ids), position}
  end

  defp bits(r, widths) do
    Enum.reduce(widths, {r, []}, fn w, {r, acc} ->
      {:ok, v, r} = PacketReader.read_bits(r, w)
      {r, [v | acc]}
    end)
  end

  defp f32(bits) do
    <<f::float-32>> = <<bits::32>>
    f
  end

  describe "the rule (client Creature2 rows)" do
    test "the Skywatch Striker is a scene prop; its neighbours and a fighting Striker are not" do
      assert SceneProps.scene_prop?(@striker)
      # The XAS Researcher shares the scene's gate but is drawn as a person (uiFlags 7).
      refute SceneProps.scene_prop?(@researcher)
      # The transmitter is an object (archetype 29): a prop already.
      refute SceneProps.scene_prop?(@transmitter)
      # Supplier Merribell (no gate) and the other Stormwing Striker (uiFlags 0).
      refute SceneProps.scene_prop?(19_596)
      refute SceneProps.scene_prop?(23_953)
      refute SceneProps.scene_prop?(nil)
    end

    test "it picks out a scene's displays, not the units a player uses" do
      # Deceased Deadstar, Mysterious Apparition, Megadroid Pulverizer: nothing to use. The incubating Silverscale
      # flavour creature (26561) was a scan target only by a name guess; the archived scan lists (#1016) do not name
      # it and no client table makes it a target, so it is decor (docs/design/designed-values.md, scene props).
      for id <- [16_880, 56_143, 59_407, 26_561], do: assert(SceneProps.scene_prop?(id))

      # Units with an activate spell (a plague victim, a dead soldier, a prisoner) and the SWAT
      # beacon are left alone.
      for id <- [25_264, 39_905, 52_802, 53_559], do: refute(SceneProps.scene_prop?(id))
    end

    test "no Soldier beacon, holdout unit, scan target, datacube or resource node is a scene prop" do
      for mission <- [3181, 3187, 716, 667, 669, 664],
          b <- BezgelorData.Paths.soldier_mission(mission).beacons,
          do: refute(SceneProps.scene_prop?(b))

      for mission <- [33, 34, 156],
          h = BezgelorData.Paths.holdout(mission),
          c <- h.beacons ++ h.defend ++ h.boss,
          do: refute(SceneProps.scene_prop?(c))

      for {creature, _} <- BezgelorData.Paths.datacube_creatures(),
          do: refute(SceneProps.scene_prop?(creature))
    end
  end

  describe "the Ikthian Abductor Ship of Abduction Junction (#2284)" do
    @ship 26_136
    @beam 26_137
    @captive 26_138

    defp whitevale(creature_id) do
      {:ok, zone} = Store.get_creature_spawns(@galeras_world)

      Enum.filter(
        zone.creature_spawns,
        &(&1.creature_id == creature_id and &1[:designed] != true)
      )
    end

    test "is a scene prop; its beam and the employee in it are not" do
      assert SceneProps.scene_prop?(@ship)
      refute SceneProps.scene_prop?(@beam)
      refute SceneProps.scene_prop?(@captive)
    end

    test "the ten captured ships cannot be attacked, never aggro and hang at their captured height" do
      ships = whitevale(@ship)
      assert length(ships) == 10

      for s <- ships do
        c = spawned(s)
        refute Unit.attackable?(Unit.from_creature(c))

        player = %{
          alive?: true,
          position: c.entity.position,
          hit_radius: 0.5,
          level: 26,
          faction: 167
        }

        assert CreatureCombat.aggro_target(c, %{1 => player}, c.entity.position) == nil
        {ids, {x, y, z}} = commands(payload(c, 0))
        assert @set_state in ids
        refute @set_state_default in ids
        [cx, cy, cz] = s.position
        assert_in_delta x, cx, 0.01
        assert_in_delta y, cy, 0.01
        assert_in_delta z, cz, 0.01
      end
    end
  end

  describe "the Chua Datacenter's holographic Chua (#1578)" do
    # Creature2 13097 "Chua Datacenter Interface", one beside each of Disturbing Data's four
    # datacenters (Algoroc, world 51): a Chua figure with the object archetype 29 but the creation
    # type of an ordinary unit (0), shown only while the quest runs (visibility 6010), uiFlags 0xAF
    # and nothing to use. The object archetype was taken to mean a prop already, so it was a
    # fighting unit: players hit it, it dropped loot and, hit by an area attack, fought back.
    @interface 13_097

    test "it is a scene prop; a datacenter you use and the object it stands beside are not changed" do
      assert SceneProps.scene_prop?(@interface)
      # the datacenter itself: an object with an activate spell
      refute SceneProps.scene_prop?(13_096)
      # Quest giver and receiver versions of the interface carry no visibility gate
      refute SceneProps.scene_prop?(13_098)
    end

    test "a floor pod spawner never changes" do
      assert SceneProps.scene_prop?(@interface)
      # Eldan floor pod spawner of 4987: archetype 29, creation type 0, but a path scan unit
      refute SceneProps.scene_prop?(23_566)
    end

    test "the captured spawns are not attackable and never aggro" do
      {:ok, zone} = Store.get_creature_spawns(@galeras_world)
      spawns = Enum.filter(zone.creature_spawns, &(&1.creature_id == @interface))
      assert length(spawns) == 4

      for spawn <- spawns do
        c = spawned(spawn)
        assert c.spawn_def.scene_prop
        refute Unit.attackable?(Unit.from_creature(c))
      end
    end
  end

  describe "the SWAT beacon (Creature2 53559)" do
    @describetag :client_oracle

    test "is sent exactly as before scene props existed, and the client accepts it" do
      {:ok, zone} = Store.get_creature_spawns(@galeras_world)
      spawn = Enum.find(zone.creature_spawns, &(&1.creature_id == 53_559))
      assert spawn, "no captured spawn of the SWAT beacon in Galeras"
      c = spawned(spawn)

      refute Map.has_key?(c.spawn_def, :scene_prop)
      refute Map.has_key?(c.spawn_def, :keep_height)

      plain = %{c | spawn_def: Map.drop(c.spawn_def, [:scene_prop, :keep_height])}
      data = payload(c, 0)
      assert data == payload(plain, 0)
      {ids, _} = commands(data)
      assert @set_state_default in ids
      assert :ok = ClientOracle.accepts?(:server_entity_create, data)
    end
  end

  # The bust near each console of Exo-Lab 14 (Last One In, Shut the Door 4853) hangs over its disc in a recording
  # (https://www.youtube.com/watch?v=yRHgZK6BuXQ&t=1496), where it was captured; the client drew it half in the disc.
  describe "the holograms of the Caretaker" do
    test "the captured ones are sent at their captured height, and are ordinary units otherwise" do
      # 26213, in Exo-Lab A37 (world 22), is the only captured spawn with model row 4745.
      for {world, ids} <- [
            {@galeras_world, [23_479, 23_582, 23_583, 23_836]},
            {22, [26_213, 26_214]}
          ],
          {:ok, zone} = Store.get_creature_spawns(world),
          id <- ids do
        assert [spawn] = for(s <- zone.creature_spawns, s.creature_id == id, do: s), "#{id}"
        c = spawned(spawn)
        assert c.spawn_def.keep_height, "#{id}"
        refute Map.has_key?(c.spawn_def, :scene_prop), "#{id}"
        {ids, position} = commands(payload(c, 0))
        assert @set_state in ids and @set_state_default not in ids, "#{id}"
        assert_in_delta elem(position, 1), Enum.at(spawn.position, 1), 0.01
      end
    end

    test "so are the green ones the scenery puts in their place" do
      {:ok, defs, _} = Creatures.world_spawn_defs(@galeras_world)

      for id <- [23_584, 23_585],
          do: assert([%{keep_height: true}] = for(d <- defs, d.creature_id == id, do: d))
    end

    # (at a map marker's height, 1.45 m higher than the captured panel 26050 beside it)
    test "one that a rule of ours placed is set on the ground as before" do
      {:ok, defs, _} = Creatures.world_spawn_defs(@galeras_world)
      assert [spawn | _] = for(d <- defs, d.creature_id == 26_058, do: d)
      refute Map.has_key?(spawned(spawn).spawn_def, :keep_height)
    end

    test "an object with one of their model rows is, too: a terminal of Star-Comm Basin" do
      refute Map.has_key?(SceneProps.mark(%{}, 59_472), :keep_height)
      assert SceneProps.mark(%{}, 23_582).keep_height
    end
  end

  describe "the captured Skywatch spawn" do
    @describetag :client_oracle

    test "is not attackable and never aggroes" do
      spawn = skywatch_spawn(@striker)
      assert spawn, "no Stormwing Striker captured at the Skywatch transmitter"
      c = spawned(spawn)

      assert c.spawn_def.scene_prop and c.spawn_def.keep_height
      refute Unit.attackable?(Unit.from_creature(c))

      player = %{
        alive?: true,
        position: c.entity.position,
        hit_radius: 0.5,
        level: 21,
        faction: 167
      }

      assert CreatureCombat.aggro_target(c, %{1 => player}, c.entity.position) == nil
    end

    test "is sent at its captured height, on the projector, and the client accepts it" do
      striker = skywatch_spawn(@striker)
      transmitter = skywatch_spawn(@transmitter)
      [_, striker_y, _] = striker.position
      [_, transmitter_y, _] = transmitter.position
      # Captured 1.6 m above the device's base.
      assert striker_y - transmitter_y > 1.0

      data = payload(spawned(striker))
      {ids, {_, y, _}} = commands(data)
      assert @set_state in ids
      refute @set_state_default in ids
      assert abs(y - striker_y) < 1.0e-3
      assert :ok = ClientOracle.accepts?(:server_entity_create, data)

      # The device itself keeps the usual commands (StateDefault).
      {ids, _} = transmitter |> spawned() |> payload() |> commands()
      assert @set_state_default in ids
    end
  end
end
