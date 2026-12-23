defmodule BezgelorWorld.Zone.HazardsTest do
  @moduledoc """
  Idle hazard units cast their spell while a player is in reach (reports 551 and 1058: the
  Exo-Lab 71 beam did nothing; report 1448: a Deradune Cactoid never went off). Each hazard of the designed list is walked
  into in a live zone and must hurt the player; out of reach it must do nothing. A security beam's circle is there
  before it hurts anyone (report 2037), also for a player who comes later.
  """
  # Real zone timers.
  use BezgelorDb.DataCase

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorWorld.{CreatureManager, CreatureViewers}
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Hazards, Instance, InstanceSupervisor, Respawn}

  @player EntityId.player(92)
  @at {1000.0, 10.0, 1000.0}

  setup do
    world_id = 950_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  # The captured faction and level of a spawn of the unit.
  defp captured(creature_id) do
    Enum.find_value(BezgelorData.Store.get_all_spawn_zones(), fn zone ->
      Enum.find(zone.creature_spawns, &(&1.creature_id == creature_id))
    end)
  end

  defp hazard(world_id, creature_id, position) do
    spawn = captured(creature_id)
    assert spawn, "no captured spawn of #{creature_id}"
    {:ok, guid} = CreatureManager.spawn_creature(1, position, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        %{
          c
          | entity: %{c.entity | creature_id: creature_id, level: 3, faction: spawn.faction1},
            ai: AI.new(position, wander_enabled: false)
        }
        |> Map.put(:spawn_def, %{
          faction1: spawn.faction1,
          faction2: spawn.faction2,
          entity_type: spawn.entity_type
        })
      end)

    guid
  end

  defp sink do
    spawn_link(fn ->
      loop = fn loop ->
        receive do
          _ -> loop.(loop)
        end
      end

      loop.(loop)
    end)
  end

  defp enter(zone, faction, conn \\ nil) do
    conn = conn || sink()

    player = %Entity{
      guid: @player,
      type: :player,
      name: "Walker",
      level: 3,
      position: @at,
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    character = %{
      id: 92,
      name: "Walker",
      race: 1,
      sex: 0,
      class: 1,
      level: 3,
      faction_id: faction
    }

    :ok = Instance.enter(zone, player, character, conn)
    conn
  end

  defp health(zone) do
    {:ok, %Entity{health: health}} = Instance.get_entity(zone, @player)
    health
  end

  defp hurt_within?(zone, full, ms) do
    cond do
      health(zone) < full -> true
      ms <= 0 -> false
      true -> Process.sleep(100) && hurt_within?(zone, full, ms - 100)
    end
  end

  # The player faction each hazard is met by (166 Dominion, 167 Exile).
  for {creature_id, name, faction} <- [
        {36_198, "Eldan Security Beam of Exo-Lab 71", 167},
        {33_874, "Eldan Security Beam of Celestion", 167},
        {31_507, "Snap Trap", 167},
        {39_679, "Strain Mine of the Boiling Cauldron", 166},
        {52_367, "Elderoot Tendril", 167},
        {39_598, "falling rock", 167},
        {38_674, "lightning strike", 167},
        {46_431, "Bee Swarm", 167},
        {23_155, "Cactoid of Deradune", 166},
        {48_281, "Cactoid of the Defile", 167},
        {39_170, "Strainpod of Vitara's Refuge", 166}
      ] do
    test "the #{name} (#{creature_id}) hurts a player who walks into it", %{
      zone: zone,
      world_id: w
    } do
      conn = enter(zone, unquote(faction))
      full = health(zone)
      guid = hazard(w, unquote(creature_id), {1000.5, 10.0, 1000.0})
      CreatureViewers.add(guid, conn)

      # Long enough for a second cast: a first one can be deflected.
      assert hurt_within?(zone, full, 20_000), "no damage"
      IO.puts("#{unquote(name)}: #{full} -> #{health(zone)}")
    end

    test "the #{name} (#{creature_id}) does nothing to a player out of reach", %{
      zone: zone,
      world_id: w
    } do
      conn = enter(zone, unquote(faction))
      full = health(zone)
      reach = Hazards.all()[unquote(creature_id)].reach
      guid = hazard(w, unquote(creature_id), {1000.0 + reach + 4.0, 10.0, 1000.0})
      CreatureViewers.add(guid, conn)

      refute hurt_within?(zone, full, 2_500)
    end
  end

  # The mines of quests 7079 (Exile Mine, disarmed by the Dominion) and 7080: one goes off once and is gone, so three
  # lie together (a hit can be deflected). They are disarmed from up to 3 m.
  for {creature_id, name, faction} <- [
        {34_017, "Exile Mine", 166},
        {34_018, "Dominion Mine", 167}
      ] do
    test "the #{name} (#{creature_id}) explodes under a player who steps on it, and is gone", %{
      zone: zone,
      world_id: w
    } do
      conn = enter(zone, unquote(faction))
      full = health(zone)

      mines =
        for z <- [999.8, 1000.0, 1000.2], do: hazard(w, unquote(creature_id), {1000.5, 10.0, z})

      for guid <- mines, do: CreatureViewers.add(guid, conn)

      assert hurt_within?(zone, full, 5_000), "no damage"

      assert eventually?(fn -> Enum.all?(mines, &(creature(zone, &1) == nil)) end, 5_000),
             "still there"
    end

    # (the player's hit radius of 1 m counts too: it goes off at 1.5 m)
    test "the #{name} (#{creature_id}) does nothing to a player who is as close as it is disarmed from",
         %{zone: zone, world_id: w} do
      conn = enter(zone, unquote(faction))
      full = health(zone)

      mines =
        for m <- [2.0, 3.0], do: hazard(w, unquote(creature_id), {1000.0 + m, 10.0, 1000.0})

      for guid <- mines, do: CreatureViewers.add(guid, conn)

      refute hurt_within?(zone, full, 2_500)
      for guid <- mines, do: assert(creature(zone, guid), "it went off")
    end

    test "the #{name} (#{creature_id}) is back within a minute or so" do
      {:ok, %{difficulty_id: rank}} = BezgelorData.get_creature(unquote(creature_id))
      ms = captured(unquote(creature_id)).respawn_time_ms

      for pick <- [fn low, _ -> low end, fn _, high -> high end] do
        assert Respawn.for_creature(ms, rank, unquote(creature_id), pick) in 45_000..75_000
      end
    end
  end

  # `{caster, spell4_id}` of a ServerSpellStart.
  defp start(data) do
    r = PacketReader.new(data)
    {:ok, _cast, r} = PacketReader.read_uint32(r)
    {:ok, spell, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {caster, spell}
  end

  # The spells `guid` starts for this process within `ms`.
  defp starts_of(guid, ms) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, data}} ->
        case start(data) do
          {^guid, spell} -> [spell | starts_of(guid, ms)]
          _ -> starts_of(guid, ms)
        end
    after
      ms -> []
    end
  end

  defp seen_as(zone, guid) do
    zone
    |> creature(guid)
    |> CreatureView.packets_for()
    |> Enum.map(&elem(&1, 0))
  end

  defp eventually?(fun, ms) do
    cond do
      fun.() -> true
      ms <= 0 -> false
      true -> Process.sleep(100) && eventually?(fun, ms - 100)
    end
  end

  # The beam of each place, and the spell that draws its circle and hits whoever is in it.
  for {creature_id, name, base} <- [{36_198, "Exo-Lab 71", 83_281}, {33_874, "Celestion", 35_997}] do
    test "the security beam of #{name} shows its circle before it hits, once, to who sees it and who comes later", %{
      zone: zone,
      world_id: w
    } do
      enter(zone, 167, self())
      full = health(zone)
      guid = hazard(w, unquote(creature_id), {1010.0, 10.0, 1000.0})
      refute eventually?(fn -> :server_spell_start in seen_as(zone, guid) end, 1_000), "nobody has it in view"

      CreatureViewers.add(guid, self())
      assert unquote(base) in starts_of(guid, 1_500)
      assert health(zone) == full
      assert starts_of(guid, 1_500) == [], "its circle is drawn again and again"

      # A player who comes into its view now is sent the circle with the beam.
      packets = seen_as(zone, guid)
      assert :server_spell_start in packets and :server_spell_go in packets

      # Nobody left to see it: it lets go, and starts again for the next one.
      CreatureViewers.remove(guid, self())
      assert eventually?(fn -> :server_spell_start not in seen_as(zone, guid) end, 3_000)
      CreatureViewers.add(guid, self())
      assert unquote(base) in starts_of(guid, 1_500)
    end
  end

  # The beams run to and fro over the floor, and the packets of a held cast carry places. A player who comes later
  # gets the places of now, as good as the last hit (250 ms).
  test "a moving beam's circle is sent to who comes later where the beam has got to", %{zone: zone, world_id: w} do
    enter(zone, 167, self())
    from = {1010.0, 10.0, 1000.0}
    guid = hazard(w, 33_874, from)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        ends = [%{position: from}, %{position: {1040.0, 10.0, 1000.0}}]
        %{c | ai: AI.new(from, patrol_waypoints: ends, patrol_speed: 4.0)}
      end)

    CreatureViewers.add(guid, self())
    assert eventually?(fn -> x_of(zone, guid) > 1016.0 end, 8_000), "the beam does not move"

    packets = zone |> creature(guid) |> CreatureView.packets_for()
    {_, start} = List.keyfind(packets, :server_spell_start, 0)
    {_, go} = List.keyfind(packets, :server_spell_go, 0)

    # (4 m a second: a metre in 250 ms, and another for the time the test takes)
    for %{initial_positions: [%{unit_id: ^guid, position: {x, _, _}}]} <- [
          SpellPacketDecode.start(start),
          SpellPacketDecode.go(go)
        ] do
      assert abs(x - x_of(zone, guid)) < 3.0, "the circle is at #{x}, the beam at #{x_of(zone, guid)}"
    end
  end

  defp creature(zone, guid) do
    zone
    |> Instance.creatures_in_range(@at, 100.0)
    |> Enum.find(&(&1.entity.guid == guid))
  end

  defp x_of(zone, guid) do
    %{entity: %{position: {x, _, _}}} = creature(zone, guid)
    x
  end

  # Hazards whose spell no table links to the unit: the spell's base is named for it (#1955, #2067, #2696):
  # the unit's name, then the base's name.
  @named_by_base %{
    33_874 => {"Eldan Security Beam", "Eldan Security Beam"},
    34_017 => {"Exile Mine", "Mine Detonation"},
    34_018 => {"Dominion Mine", "Mine Detonation"},
    36_198 => {"Eldan Security Beam", "Eldan Security Beam"},
    39_170 => {"Strainpod", "Strainpod Proximity"},
    39_679 => {"Strain Mine", "Strain Mine"}
  }

  test "every listed hazard casts the spell recorded as its ability, or one named for it" do
    for {creature_id, %{spell: spell}} <- Hazards.all() do
      assert {:ok, row} = BezgelorData.Store.get(:spells, spell)

      case @named_by_base[creature_id] do
        nil ->
          assert spell in BezgelorData.CreatureAbilities.spell_ids(creature_id)

        {name, base_name} ->
          assert {:ok, creature} = BezgelorData.get_creature(creature_id)
          assert String.starts_with?(creature.description, name)
          assert {:ok, base} = BezgelorData.Store.get(:spell4_bases, row.base_spell_id)
          assert BezgelorData.Names.text(base.localizedTextIdName) == base_name
      end
    end
  end

  # The client draws a TelegraphDamage row with targetTypeFlags 0 or 0x2 and neither 0x1000 nor
  # 0x4000 on the cast's primary target, moving with it (WildStar64.exe 0x140546e60). The server
  # must place such a row where that target stands, or the circle the player sees is not where
  # the hit is: the Strainpod's (42183) followed the player while the blast hit round the pod.
  test "every hazard's telegraph the client draws on its target is placed where the target stands" do
    pod = {1000.5, 10.0, 1000.0}

    for {creature_id, %{spell: spell}} <- Hazards.all() do
      {state, players} = in_reach(creature_id, pod)
      # (a beam holds its spell on while someone has it in view)
      CreatureViewers.add(state.entity.guid, self())
      assert {_, [{guid, request}]} = Hazards.cast(state, players, 0)
      assert {:ok, spell4} = BezgelorData.Store.get(:spells, spell)

      target_at =
        cond do
          request.target_id == guid -> pod
          request.target_id == @player -> @at
        end

      unit = %{guid: guid, position: pod, rotation: {0.0, 0.0, 0.0}, hit_radius: 0.5}

      telegraphs = Caster.telegraphs(spell4, unit, Map.get(request, :target_position))

      for t <- telegraphs, on_target?(t.telegraph_damage) do
        assert t.position == target_at,
               "#{creature_id} (#{spell}): row #{t.telegraph_damage.id} at #{inspect(t.position)}, " <>
                 "drawn on the target at #{inspect(target_at)}"
      end
    end

    # The Strainpod is its own target: its circle is round the pod, and the walker is hit through it.
    assert Hazards.at_self?(42_183)
    refute Hazards.at_self?(35_998)
  end

  defp on_target?(td) do
    flags = td.telegraphDamageFlags || 0
    ttf = td.targetTypeFlags || 0

    (ttf == 0 or Bitwise.band(ttf, 0x2) != 0) and Bitwise.band(flags, 0x1000) == 0 and
      Bitwise.band(flags, 0x4000) == 0
  end

  # A hazard's state and a walker at `@at` within its reach.
  defp in_reach(creature_id, position) do
    guid = EntityId.build(:creature, 900_001)

    state = %{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: creature_id,
        position: position,
        health: 100,
        max_health: 100
      },
      ai: AI.new(position, wander_enabled: false)
    }

    players = %{@player => %{position: @at, alive?: true, hit_radius: 0.5}}
    {state, players}
  end

  test "a scripted unit is left to its script" do
    c = %{entity: %Entity{creature_id: 36_198}}
    assert Hazards.hazard?(c)
    refute Hazards.hazard?(Map.put(c, :script_flags, %{}))
  end
end
