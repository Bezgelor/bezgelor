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
  alias BezgelorProtocol.{CreatureView, PacketReader, StandingSpells}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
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
        {49_808, "Wilderrun Trap", 166},
        {39_679, "Strain Mine of the Boiling Cauldron", 166},
        {52_367, "Elderoot Tendril", 167},
        {39_598, "falling rock", 167},
        {38_674, "lightning strike", 167},
        {46_431, "Bee Swarm", 167},
        {23_155, "Cactoid of Deradune", 166},
        {48_281, "Cactoid of the Defile", 167},
        {39_170, "Strainpod of Vitara's Refuge", 166},
        {34_807, "Land Mine of the Volatile Field", 167},
        {23_151, "Sunderstone Proximity Mine", 166},
        {38_434, "Soulrot Canister of Kel Ulgar", 167}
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
    test "the security beam of #{name} shows its circle before it hits, once, to who sees it and who comes later",
         %{
           zone: zone,
           world_id: w
         } do
      enter(zone, 167, self())
      full = health(zone)
      guid = hazard(w, unquote(creature_id), {1010.0, 10.0, 1000.0})

      refute eventually?(fn -> :server_spell_start in seen_as(zone, guid) end, 1_000),
             "nobody has it in view"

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

  # Each hit of a held cast brought the beam's endless visual again, one more aura on the beam every time.
  for {creature_id, name} <- [{36_198, "Exo-Lab 71"}, {33_874, "Celestion"}] do
    test "the security beam of #{name} has one aura however long it is in view, and who comes later sees it",
         %{
           zone: zone,
           world_id: w
         } do
      enter(zone, 167, self())
      guid = hazard(w, unquote(creature_id), {1010.0, 10.0, 1000.0})
      CreatureViewers.add(guid, self())
      assert eventually?(fn -> auras_of(zone, guid) != [] end, 3_000), "the beam has no visual"

      Process.sleep(5 * Hazards.all()[unquote(creature_id)].hold_ms + 500)
      assert [%{type: 0x11}] = auras_of(zone, guid)

      packets = seen_as(zone, guid)
      assert :server_spell_start in packets and :server_spell_go in packets

      # Let go and held on anew: the visual is the new cast's, and there is one.
      [%{cast_id: before}] = auras_of(zone, guid)
      CreatureViewers.remove(guid, self())
      assert eventually?(fn -> :server_spell_start not in seen_as(zone, guid) end, 3_000)
      CreatureViewers.add(guid, self())
      anew? = &(match?([%{type: 0x11}], &1) and hd(&1).cast_id != before)
      assert eventually?(fn -> anew?.(auras_of(zone, guid)) end, 3_000)
    end
  end

  # GitHub #1322: the tendrils stood in the open like any other creature. The client's Burrow (54551) plays the loop of
  # lying in the ground, and the strike has a row that takes it off.
  describe "the Elderoot Tendril (52367)" do
    @tendril 52_367
    @burrow 54_551

    test "the client's rows: an endless Burrow, which the strike takes off" do
      assert [%{id: row} = burrow] =
               Enum.filter(BezgelorData.Store.get_spell4_effects(@burrow), &(&1.effectType == 0x11))

      # (a column that is 0 can be left out of the extracted tables)
      assert Map.get(burrow, :durationTime, 0) == 0
      assert StandingSpells.of(@tendril) == {@burrow, row}
      strike = BezgelorData.Store.get_spell4_effects(Hazards.all()[@tendril].spell)
      assert Enum.any?(strike, &(&1.effectType == 0x50 and &1.dataBits01 == @burrow))
    end

    test "it lies in the ground for who comes to see it, comes out for its strike and goes back", %{zone: zone, world_id: w} do
      enter(zone, 167, self())
      guid = hazard(w, @tendril, {1000.5, 10.0, 1000.0})
      cast = StandingSpells.cast_id(guid)

      assert [%{spell4_id: @burrow, server_unique_id: ^cast}] =
               zone |> creature(guid) |> ServerEntityCreate.from_creature() |> Map.fetch!(:spell_inits)

      CreatureViewers.add(guid, self())

      # (server_unique_id, a count of 32 bits, the units)
      assert_receive {:"$gen_cast", {:send_packet, :server_spell_buff_remove, <<^cast::little-32, 1::little-32, ^guid::little-32, _::bits>>}},
                     15_000

      assert_receive {:"$gen_cast", {:send_packet, :server_spell_go, <<^cast::little-32, _::bits>>}}, 10_000
      assert_receive {:"$gen_cast", {:send_packet, :server_spell_finish, <<^cast::little-32, _::bits>>}}, 1_000
    end

    test "it comes out as the strike falls, and is in the ground again before the next one" do
      {tendril, near} = in_reach(@tendril, {1000.5, 10.0, 1000.0})
      %{every_ms: every, out_ms: {out, back}, spell: strike} = Hazards.all()[@tendril]
      assert out == strike |> BezgelorData.Store.get_spell_phases() |> Enum.map(& &1.phaseDelay) |> Enum.sum()
      assert out < back and back < every

      assert {nil, ^tendril} = Hazards.surfaced(tendril, 0)
      assert {struck, [_strike]} = Hazards.cast(tendril, near, 0)
      assert {nil, ^struck} = Hazards.surfaced(struck, out - 1)
      assert {:out, struck} = Hazards.surfaced(struck, out)
      assert {nil, ^struck} = Hazards.surfaced(struck, back - 1)
      assert {:back, struck} = Hazards.surfaced(struck, back)
      assert {nil, ^struck} = Hazards.surfaced(struck, every)
    end

    test "a dead one is not put back into the ground" do
      {tendril, _near} = in_reach(@tendril, {1000.5, 10.0, 1000.0})
      assert [_ | _] = CreatureView.standing_spell_packets(tendril)
      assert CreatureView.standing_spell_packets(%{tendril | ai: %{tendril.ai | state: :dead}}) == []
    end
  end

  # Celestion's beam takes 15 % of the maximum health a hit, once a second (designed), where its spell says every 250 ms.
  test "the security beam of Celestion hits once a second", %{zone: zone, world_id: w} do
    enter(zone, 167, self())
    full = health(zone)
    guid = hazard(w, 33_874, {1000.5, 10.0, 1000.0})
    CreatureViewers.add(guid, self())

    # (a hit can be deflected)
    assert hurt_within?(zone, full, 20_000), "no damage"
    left = health(zone)
    Process.sleep(500)
    assert health(zone) >= left, "hit again within half a second"
  end

  # The Exo-Lab 71 beam asks for a hold every 250 ms, the interval of its own spell's periodic row (Spell4 83281 ->
  # 83282, 3.5 % of the maximum health): `Hazards.cast/3` hands the zone that interval, and the hazard starts no cast of
  # its own at the times before and between the hits, so nothing of it falls sooner. The held cast's four executions a
  # second are the caster's, not this hazard's (`test/spell/repeat_cast_test.exs` checks that scheduling). Celestion's
  # once-a-second hold is the designed exception, told apart here.
  test "the security beam of Exo-Lab 71 asks for a 250 ms hold and starts nothing of its own between the hits" do
    assert [%{tickTime: 250, dataBits01: 83_282}] =
             for(
               row <- BezgelorData.Store.get_spell4_effects(83_281),
               Map.get(row, :tickTime, 0) > 0,
               do: row
             )

    {beam, near} = in_reach(36_198, {1000.5, 10.0, 1000.0})
    guid = beam.entity.guid

    # (the viewer table outlives the test process, so the row added here is removed whatever the assertions below do)
    viewer = self()
    CreatureViewers.add(guid, viewer)
    on_exit(fn -> CreatureViewers.remove(guid, viewer) end)

    try do
      assert {holding, [{^guid, request}]} = Hazards.cast(beam, near, 0)

      assert %{spell4_id: 83_281, target_id: ^guid, repeat_ms: 250, quiet_repeats: true} = request,
             "the beam is held on at #{inspect(request[:repeat_ms])} ms"

      assert div(1_000, request.repeat_ms) == 4,
             "#{request.repeat_ms} ms is not four hits a second"

      # (what the zone keeps of a held cast: `Caster.held_view/1`, `Instance.put_creature_caster/3`)
      holding = Map.put(holding, :held_casts, [{:server_spell_start, :held}])

      # The hazard starts nothing of its own between the held cast's hits, so the next one falls 250 ms after it and no
      # sooner: at 1 ms and 249 ms as at the hit's own time, there is no second cast.
      for now <- [1, 249, 250, 749, 999] do
        assert {^holding, []} = Hazards.cast(holding, near, now)
      end

      assert Hazards.all()[33_874].hold_ms == 1_000,
             "Celestion's beam is not the once-a-second one"
    after
      CreatureViewers.remove(guid, viewer)
      refute viewer in CreatureViewers.viewers(guid), "the beam's viewer row outlives the test"
    end
  end

  # The beams run to and fro over the floor, and the packets of a held cast carry places. A player who comes later
  # gets the places of now, as good as the last hit.
  for {creature_id, name} <- [{36_198, "Exo-Lab 71"}, {33_874, "Celestion"}] do
    test "the circle of #{name}'s moving beam is sent to who comes later where the beam has got to",
         %{
           zone: zone,
           world_id: w
         } do
      enter(zone, 167, self())
      from = {1010.0, 10.0, 1000.0}
      guid = hazard(w, unquote(creature_id), from)

      :ok =
        Instance.update_creature(zone, guid, fn c ->
          ends = [%{position: from}, %{position: {1040.0, 10.0, 1000.0}}]
          %{c | ai: AI.new(from, patrol_waypoints: ends, patrol_speed: 4.0)}
        end)

      CreatureViewers.add(guid, self())
      assert eventually?(fn -> x_of(zone, guid) > 1020.0 end, 8_000), "the beam does not move"

      packets = zone |> creature(guid) |> CreatureView.packets_for()
      {_, start} = List.keyfind(packets, :server_spell_start, 0)
      {_, go} = List.keyfind(packets, :server_spell_go, 0)

      # (what it moves between two hits at 4 m a second, and 2 m for the time the test takes)
      off = 4.0 * Hazards.all()[unquote(creature_id)].hold_ms / 1_000 + 2.0

      for %{initial_positions: [%{unit_id: ^guid, position: {x, _, _}}]} <- [
            SpellPacketDecode.start(start),
            SpellPacketDecode.go(go)
          ] do
        assert abs(x - x_of(zone, guid)) < off,
               "the circle is at #{x}, the beam at #{x_of(zone, guid)}"
      end
    end
  end

  defp creature(zone, guid) do
    zone
    |> Instance.creatures_in_range(@at, 100.0)
    |> Enum.find(&(&1.entity.guid == guid))
  end

  defp auras_of(zone, guid), do: zone |> creature(guid) |> Map.get(:auras, %{}) |> Map.values()

  defp x_of(zone, guid) do
    %{entity: %{position: {x, _, _}}} = creature(zone, guid)
    x
  end

  # Hazards whose spell no table links to the unit: the spell's base is named for it (#1955, #2067, #2696, #3644, #356):
  # the unit's name, then the base's name.
  @named_by_base %{
    49_808 => {"Wilderrun - Wilderrun Trap", "Wilderrun Trap"},
    33_874 => {"Eldan Security Beam", "Eldan Security Beam"},
    34_017 => {"Exile Mine", "Mine Detonation"},
    34_018 => {"Dominion Mine", "Mine Detonation"},
    36_198 => {"Eldan Security Beam", "Eldan Security Beam"},
    34_807 => {"Q7149 - Landmine", "Land Mine Proximity"},
    38_434 => {"Wilderrun - 2 - Q7907 - Soulrot Survivor - Soulrot Canister", "Soulrot Mist"},
    39_170 => {"Strainpod", "Strainpod Proximity"},
    39_679 => {"Strain Mine", "Strain Mine"},
    23_151 => {"Whitevale - Tract 2 - Q5450 - Q5451 - Ch236", "Sunderstone Mine Explosion"},
    32_376 => {"w1627 - Fire Hazard", "Flame Spout"},
    32_377 => {"w1627 - Electrified Puddle", "Puddle Shock"}
  }

  # The client colours the circle a creature's spell draws (WildStar64.exe 0x14054cf70): with bit 0x1 of the spell base's
  # telegraphFlagsEnum by the row itself (telegraphSubtypeEnum 1 and 3 green, the others red), whoever casts it;
  # without it by what the caster is to the player who looks (green when friendly). Rows with 0x140 are not drawn.
  test "the circle of every hazard is red for the players it hurts" do
    for {creature_id, hazard} <- Hazards.all(),
        spell <- Enum.filter([hazard.spell, hazard[:arm]], & &1),
        {:ok, row} = BezgelorData.Store.get(:spells, spell),
        {:ok, base} = BezgelorData.Store.get_spell4_base(row.base_spell_id),
        circle <- BezgelorData.Store.get_spell4_telegraphs(spell),
        Bitwise.band(circle.telegraphDamageFlags, 0x140) == 0,
        player <- List.wrap(hazard[:foe] || [166, 167]) do
      green? =
        if Bitwise.band(base.telegraphFlagsEnum, 1) == 1,
          do: circle.telegraphSubtypeEnum in [1, 3],
          else:
            BezgelorWorld.Faction.client_disposition(player, captured(creature_id).faction1) ==
              :friendly

      refute green?, "#{creature_id}: spell #{spell}, row #{circle.id}, faction #{player}"
    end

    # (a warning that draws nothing warns of nothing)
    for {creature_id, %{arm: arm}} <- Hazards.all() do
      rows = BezgelorData.Store.get_spell4_telegraphs(arm)

      assert Enum.any?(rows, &(Bitwise.band(&1.telegraphDamageFlags, 0x140) == 0)),
             "#{creature_id}: spell #{arm} draws no circle"
    end
  end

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

  test "every standing hazard is shown with the unit, and every standing aura strikes or gives air" do
    standing = for {id, %{standing: true, spell: spell}} <- Hazards.all(), into: %{}, do: {id, spell}
    air = BezgelorWorld.Zone.AirCircles.units()
    assert Map.keys(standing) -- air == Map.keys(standing)
    assert standing == Map.drop(BezgelorData.StandingAuras.all(), air)
    assert Enum.all?(air, &BezgelorData.StandingAuras.get/1)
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

    foe = Map.get(Hazards.all()[creature_id], :foe, 166)
    players = %{@player => %{position: @at, alive?: true, hit_radius: 0.5, faction: foe}}
    {state, players}
  end

  # The Wilderrun Trap (#1912) holds for 3.5 s and is ready again 25 s after it sprang.
  test "a trap leaves the player it caught alone until they have left it, and catches others meanwhile" do
    {trap, near} = in_reach(49_808, {1000.5, 10.0, 1000.0})
    away = put_in(near[@player][:position], {1006.0, 10.0, 1000.0})
    other = EntityId.player(93)

    assert {caught, [{_, %{target_id: @player}}]} = Hazards.cast(trap, near, 0)
    assert {caught, []} = Hazards.cast(caught, near, 20_000)
    assert {caught, []} = Hazards.cast(caught, near, 900_000)

    both = Map.put(near, other, near[@player])
    assert {_, [{_, %{target_id: ^other}}]} = Hazards.cast(caught, both, 900_000)

    # Steps off while it could not spring yet, and back at once: it is not caught again before the 25 s are up.
    for ms <- [19_000, 20_000, 24_999] do
      {caught, [_]} = Hazards.cast(trap, near, 0)
      {free, []} = Hazards.cast(caught, away, 12_000)
      assert {_, []} = Hazards.cast(free, near, ms), "caught again #{ms} ms after it sprang"
    end

    {caught, [_]} = Hazards.cast(trap, near, 0)
    {free, []} = Hazards.cast(caught, away, 12_000)
    assert {_, [{_, %{target_id: @player}}]} = Hazards.cast(free, near, 25_000)
  end

  # The trap is a plant drawn as an attached effect: the unit is an invisible box with no pose of its own, so it never
  # sends one. Its size is its model's 1 m hit radius at modelScale 1.4.
  test "the Wilderrun Trap is a plant with no pose, and reaches 1.4 m plus the player's own radius" do
    hazard = Hazards.all()[49_808]
    assert hazard.reach == 1.4
    assert hazard.every_ms == 25_000

    {trap, near} = in_reach(49_808, {1000.5, 10.0, 1000.0})
    at = fn distance -> put_in(near[@player][:position], {1000.5 + distance, 10.0, 1000.0}) end

    # (the walker's own 0.5 m hit radius counts too: caught at 1.89 m, left alone at 1.91 m)
    assert {^trap, []} = Hazards.cast(trap, at.(1.91), 0)
    assert {_, [{_, %{target_id: @player}}]} = Hazards.cast(trap, at.(1.89), 0)
  end

  test "a trap that pulls leaves alone who stands more than 1 m above or below it" do
    {trap, near} = in_reach(31_507, {1000.5, 10.0, 1000.0})
    at_height = fn y -> put_in(near[@player][:position], {1000.0, y, 1000.0}) end

    for y <- [9.1, 10.9], do: assert({_, [_]} = Hazards.cast(trap, at_height.(y), 0))
    for y <- [8.9, 11.1], do: assert({^trap, []} = Hazards.cast(trap, at_height.(y), 0))
  end

  # The Soulrot Mist (#3644): a canister is out of the view of the player who destroyed it for a while, also when it has come
  # back for the others.
  test "the mist spares who does not see its canister or is still loading, also when somebody else sets the tick off" do
    {canister, near} = in_reach(38_434, {1000.5, 10.0, 1000.0})
    guid = canister.entity.guid
    {unseeing, loading} = {EntityId.player(93), EntityId.player(94)}

    blind = Map.put(near[@player], :unseen, [guid])
    assert {^canister, []} = Hazards.cast(canister, %{unseeing => blind}, 0)

    players = Map.merge(near, %{unseeing => blind, loading => Map.put(near[@player], :arriving?, true)})
    assert {_, [{^guid, %{blast: true, max_height: 3.0, aura_tick_of: _}}]} = Hazards.cast(canister, players, 0)
    assert {spared, []} = Hazards.blast(canister, players, 0)
    assert Enum.sort(spared) == Enum.sort([unseeing, loading])
  end

  # The Sunderstone mine (#1139): its warning (34072) when a player comes near, its blast (29856) 2 s later.
  test "a mine with a fuse warns first and goes off when the fuse has run out" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    guid = mine.entity.guid

    assert {armed, [{^guid, %{spell4_id: 34_072, target_id: ^guid, visual_only: true}}]} =
             Hazards.cast(mine, near, 0)

    assert {^armed, []} = Hazards.cast(armed, near, 1_900)

    # (whoever has left by then: it goes off all the same)
    assert {spent, [{^guid, %{spell4_id: 29_856, target_id: ^guid}}]} =
             Hazards.cast(armed, %{}, 2_000)

    assert {^spent, []} = Hazards.cast(spent, near, 11_900)
    assert {_, [{^guid, %{spell4_id: 34_072}}]} = Hazards.cast(spent, near, 12_000)
  end

  test "a mine that is disarmed before its fuse has run out does not go off, and later warns again" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    {armed, [_]} = Hazards.cast(mine, near, 0)
    assert {disarmed, []} = Hazards.cast(Map.put(armed, :busy, true), near, 1_000)
    assert {disarmed, []} = Hazards.cast(disarmed, near, 2_500)

    assert {_, [{_, %{spell4_id: 34_072}}]} =
             Hazards.cast(Map.put(disarmed, :busy, false), near, 34_000)
  end

  test "a mine's fuse stands still while a player disarms it, and goes on from there" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    guid = mine.entity.guid
    disarming = put_in(near[@player][:activating], guid)

    assert {^mine, []} = Hazards.cast(mine, disarming, 0)

    {armed, [_]} = Hazards.cast(mine, near, 0)
    {held, []} = Hazards.cast(armed, disarming, 500)
    assert {^held, []} = Hazards.cast(held, disarming, 9_000)

    # (another unit's use holds nothing)
    elsewhere = put_in(near[@player][:activating], guid + 1)
    {going, []} = Hazards.cast(held, elsewhere, 10_000)
    assert {^going, []} = Hazards.cast(going, elsewhere, 11_400)
    assert {_, [{^guid, %{spell4_id: 29_856, blast: true}}]} = Hazards.cast(going, near, 11_500)
  end

  # The zone does not tick without players: the last one logged out while the mine was armed.
  test "a fuse nobody saw run out goes out, and the mine warns again" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    guid = mine.entity.guid
    {armed, [_]} = Hazards.cast(mine, near, 0)
    assert {_, [{^guid, %{blast: true}}]} = Hazards.cast(armed, near, 3_000)

    loading = put_in(near[@player][:arriving?], true)
    assert {out, []} = Hazards.cast(armed, loading, 60_000)
    assert {^out, []} = Hazards.cast(out, loading, 60_250)
    assert {_, [{^guid, %{spell4_id: 34_072}}]} = Hazards.cast(out, near, 62_000)
  end

  test "a fuse held by a player who is gone goes out too" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    guid = mine.entity.guid
    {armed, [_]} = Hazards.cast(mine, near, 0)
    {held, []} = Hazards.cast(armed, put_in(near[@player][:activating], guid), 500)

    # (they come back, or somebody else comes)
    for players <- [put_in(near[@player][:arriving?], true), %{(@player + 1) => near[@player]}] do
      assert {out, []} = Hazards.cast(held, players, 60_000)
      assert {_, [{^guid, %{spell4_id: 34_072}}]} = Hazards.cast(out, near, 60_250)
    end
  end

  test "a blast spares who is still loading" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    assert Hazards.blast(mine, put_in(near[@player][:arriving?], true), 0) == {[@player], []}
    assert {[], [_]} = Hazards.blast(mine, near, 0)
  end

  test "a mine is for its foes only, and spares for 3 s whom another has caught" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    exile = put_in(near[@player][:faction], 167)
    assert {^mine, []} = Hazards.cast(mine, exile, 0)
    assert Hazards.blast(mine, exile, 0) == {[@player], []}

    assert {[], [{@player, 3_000}]} = Hazards.blast(mine, near, 0)
    caught = put_in(near[@player][:blast_respite_until], 3_000)
    assert Hazards.blast(mine, caught, 2_999) == {[@player], []}
    assert {[], [{@player, 6_000}]} = Hazards.blast(mine, caught, 3_000)

    # Out of the circle: not caught, so the next blast is not spared them.
    away = put_in(near[@player][:position], {1006.0, 10.0, 1000.0})
    assert Hazards.blast(mine, away, 0) == {[], []}
  end

  # The mine a player has disarmed is out of their view for minutes and busy for 33 s only.
  test "a mine a player does not see is neither set off by them nor hurts them" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    guid = mine.entity.guid
    unseen = put_in(near[@player][:unseen], MapSet.new([guid]))

    assert {^mine, []} = Hazards.cast(mine, unseen, 0)
    assert Hazards.blast(mine, unseen, 0) == {[@player], []}

    # (somebody else who does see it sets it off, and is hurt)
    both = Map.put(unseen, @player + 1, near[@player])
    assert {_, [{^guid, %{spell4_id: 34_072}}]} = Hazards.cast(mine, both, 0)
    assert Hazards.blast(mine, both, 0) == {[@player], [{@player + 1, 3_000}]}

    # (another unit out of their view changes nothing)
    other = put_in(near[@player][:unseen], MapSet.new([guid + 1]))
    assert {_, [{^guid, %{spell4_id: 34_072}}]} = Hazards.cast(mine, other, 0)
  end

  test "a blast takes who is within 3 m of its height only" do
    {mine, near} = in_reach(23_151, {1000.5, 10.0, 1000.0})
    at_height = fn y -> put_in(near[@player][:position], {1000.0, y, 1000.0}) end

    {armed, [_]} = Hazards.cast(mine, near, 0)
    assert {_, [{_, %{blast: true, max_height: 3.0}}]} = Hazards.cast(armed, near, 2_000)

    for y <- [7.1, 12.9], do: assert({[], [_]} = Hazards.blast(mine, at_height.(y), 0))
    for y <- [6.9, 13.1], do: assert({[], []} = Hazards.blast(mine, at_height.(y), 0))
  end

  # The mines of quests 7079 and 7080 (#2696): each is disarmed by the faction that did not lay it.
  test "a mine of the Northern Wastes warns its foes, waits while they disarm it, and leaves its own side alone" do
    for {id, foe, own} <- [{34_017, 166, 167}, {34_018, 167, 166}] do
      {mine, near} = in_reach(id, {1000.5, 10.0, 1000.0})
      guid = mine.entity.guid
      side = fn faction -> put_in(near[@player][:faction], faction) end

      assert {^mine, []} = Hazards.cast(mine, side.(own), 0)
      assert Hazards.blast(mine, side.(own), 0) == {[@player], []}
      assert Hazards.blast(mine, side.(foe), 0) == {[], []}

      {armed, [{^guid, %{spell4_id: 34_072}}]} = Hazards.cast(mine, side.(foe), 0)
      {held, []} = Hazards.cast(armed, put_in(side.(foe), [@player, :activating], guid), 1_900)
      {going, []} = Hazards.cast(held, side.(foe), 4_000)

      assert {_, [{^guid, %{spell4_id: 38_258, target_id: ^guid, blast: true}}]} =
               Hazards.cast(going, side.(foe), 4_100)
    end
  end

  test "a mine's warning is as long as its fuse and its circle as wide as the blast, or the blast shows its own" do
    for {_, %{arm: arm, spell: blast, fuse_ms: ms}} <- Hazards.all() do
      assert {:ok, %{cast_time: ^ms}} = BezgelorData.Store.get(:spells, arm)
      assert {:ok, %{cast_time: shown}} = BezgelorData.Store.get(:spells, blast)
      assert radii(arm) == radii(blast) or shown >= 1_000
    end
  end

  defp radii(spell4_id),
    do: for(row <- BezgelorData.Store.get_spell4_telegraphs(spell4_id), do: row.param00)

  test "a scripted unit is left to its script" do
    c = %{entity: %Entity{creature_id: 36_198}}
    assert Hazards.hazard?(c)
    refute Hazards.hazard?(Map.put(c, :script_flags, %{}))
  end
end
