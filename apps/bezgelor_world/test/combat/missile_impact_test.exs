defmodule BezgelorWorld.Combat.MissileImpactTest do
  @moduledoc """
  A missile's hit in a real zone instance (real timers): Mind Burst's damage, its combat log
  and its threat come when the psychic bird reaches the creature (99 ms, a 500 ms birth, then
  175 m/s: 684 ms at 15 m), not at ServerSpellGo; a creature that dies on the way takes nothing
  and the zone stays consistent. Every packet is checked by the client's parser.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @mind_burst 19019

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp conn(zone, guid), do: zone_state(zone).player_info[guid].connection

  defp health(zone, guid), do: creature(zone, guid).entity.health

  defp wait_go(id) do
    eventually(
      fn -> Enum.any?(collect(20, id), &match?({:server_spell_go, _}, &1)) end,
      3_000,
      "no ServerSpellGo"
    )
  end

  test "Mind Burst's damage lands when its missile arrives, not at the Go", ctx do
    yaw = 0.0

    player =
      enter_player(ctx.zone, 1, class: 3, level: 15, position: @pos, yaw: yaw, health: 1_000_000)

    target = spawn_creature(ctx.world_id, ahead(@pos, yaw, 15.0), health: 100_000)
    view(target, conn(ctx.zone, player))
    Instance.change_vital(ctx.zone, player, 6, 5)

    flush_sent()
    cast(ctx.zone, player, @mind_burst, target)
    wait_go(1)

    # The Go is out; the bird is still flying (684 ms at 15 m).
    assert health(ctx.zone, target) == 100_000, "the damage landed with ServerSpellGo"
    refute Map.has_key?(creature(ctx.zone, target).ai.threat_table, player)

    eventually(fn -> health(ctx.zone, target) < 100_000 end, 3_000, "the missile never landed")
    assert Map.has_key?(creature(ctx.zone, target).ai.threat_table, player)
    assert_consistent(ctx.zone)
  end

  test "Mind Burst finishes after impact even if its caster dies in flight", %{zone: zone} do
    caster = enter_player(zone, 1, class: 3, level: 15, position: @pos)
    target = enter_player(zone, 2, level: 15, position: ahead(@pos, 0.0, 15.0), faction: 167)

    # A single hit against a player who cannot deflect it.
    :ok = Instance.update_entity(zone, caster, &Map.put(&1, :properties, %{154 => 0.0}))
    :ok = Instance.update_entity(zone, target, &Map.put(&1, :properties, %{33 => 0.0, 101 => 0.0}))

    Instance.pvp(zone, {
      :setup,
      %{
        match_id: 61,
        map_id: 27,
        world_id: 797,
        teams: %{1 => 0, 2 => 1},
        names: %{1 => "Esper", 2 => "Enemy"},
        prep_ms: 1_000,
        match_ms: 60_000,
        wave_ms: 30_000
      }
    })

    Instance.pvp(zone, {:state, :in_progress})
    Instance.change_vital(zone, caster, 6, 1)
    flush_sent()
    cast(zone, caster, @mind_burst, target)

    assert_receive {:sent, 1, :server_spell_go, <<cast_id::little-32, _::binary>>}, 2_000
    assert %{impact_results: 1} = zone_state(zone).player_info[caster].caster.finishing[cast_id]
    assert {:ok, :killed} = Instance.death_admin(zone, caster, :kill)
    assert zone_state(zone).player_info[caster].ghost

    assert_receive {:sent, 1, opcode, <<^cast_id::little-32, _::binary>>}
                   when opcode in [:server_spell_effect_result_announce, :server_spell_finish],
                   3_000

    assert opcode == :server_spell_effect_result_announce
    assert_receive {:sent, 1, :server_spell_finish, <<^cast_id::little-32>>}, 2_000
    refute Map.has_key?(zone_state(zone).player_info[caster].caster.finishing, cast_id)
  end

  # Mortar Strike's blast is a second spell, cast as the shell arrives (500 ms at 15 m): a dead player casts none.
  test "a player who dies with the shell in the air: no blast, and Mortar Strike finishes", ctx do
    target = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 15.0), health: 100_000)
    {player, cast_id} = shoot_and_die(ctx.zone, target)

    assert_receive {:sent, 1, :server_spell_finish, <<^cast_id::little-32>>}, 3_000
    refute Map.has_key?(zone_state(ctx.zone).player_info[player].caster.finishing, cast_id)
    assert health(ctx.zone, target) == 100_000
  end

  test "the same with no foe in the lane: the unit at its end goes too", ctx do
    {player, cast_id} = shoot_and_die(ctx.zone, 0)

    assert_receive {:sent, 1, :server_spell_finish, <<^cast_id::little-32>>}, 3_000
    refute Map.has_key?(zone_state(ctx.zone).player_info[player].caster.finishing, cast_id)
    eventually(fn -> field_units(ctx.zone) == [] end, 2_000, "the unit at the lane's end stayed")
  end

  @mortar_strike 25_739

  defp mortar_blast?(packets) do
    Enum.any?(packets, fn
      {:server_spell_start, data} ->
        {:ok, _, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell, _} = PacketReader.read_bits(reader, 18)
        spell == 41_457

      _ ->
        false
    end)
  end

  test "an empty lane loses its field unit when the shooter leaves before impact", %{zone: zone} do
    player = enter_player(zone, 1, class: 2, level: 15, position: @pos)
    Instance.change_vital(zone, player, 6, 50)
    flush_sent()
    cast(zone, player, @mortar_strike, 0)
    assert_receive {:sent, 1, :server_spell_go, _}, 2_000
    assert [_] = field_units(zone)
    Instance.leave(zone, player)
    refute zone_state(zone).player_info[player]
    eventually(fn -> field_units(zone) == [] end, 2_000, "the old visit left a field unit behind")
  end

  for scenario <- [:same_visit, :new_visit] do
    test "the player who fired the mortar at impact: #{scenario}", ctx do
      zone = ctx.zone
      connection = connection(1)
      opts = [class: 2, level: 15, position: @pos, connection: connection]
      player = enter_player(zone, 1, opts)
      before = zone_state(zone).player_info[player].monitor
      target = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 20.0), health: 100_000)
      view(target, connection)
      Instance.change_vital(zone, player, 6, 50)
      flush_sent()
      cast(zone, player, @mortar_strike, target)
      assert_receive {:sent, 1, :server_spell_go, <<cast_id::little-32, _::binary>>}, 2_000
      assert health(zone, target) == 100_000
      assert zone_state(zone).player_info[player].caster.finishing[cast_id]

      if unquote(scenario) == :new_visit do
        Instance.leave(zone, player)
        refute zone_state(zone).player_info[player]
        assert ^player = enter_player(zone, 1, opts)
        refute zone_state(zone).player_info[player].monitor == before
        refute zone_state(zone).player_info[player].caster.finishing[cast_id]
        assert health(zone, target) == 100_000
      end

      packets = collect(1_500, 1)

      if unquote(scenario) == :new_visit do
        assert health(zone, target) == 100_000
        refute mortar_blast?(packets)
      else
        assert health(zone, target) < 100_000
        assert mortar_blast?(packets)
      end
    end
  end

  defp shoot_and_die(zone, target) do
    player = enter_player(zone, 1, class: 2, level: 15, position: @pos)
    if target != 0, do: view(target, conn(zone, player))
    Instance.change_vital(zone, player, 6, 50)
    flush_sent()
    cast(zone, player, @mortar_strike, target)

    assert_receive {:sent, 1, :server_spell_go, <<cast_id::little-32, _::binary>>}, 2_000
    if target == 0, do: assert([_] = field_units(zone))
    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    assert zone_state(zone).player_info[player].ghost
    {player, cast_id}
  end

  defp field_units(zone) do
    for {guid, %{spawn_def: %{field_unit: _}}} <- zone_state(zone).zone_creatures.creatures, do: guid
  end

  test "a creature that dies before the missile arrives takes nothing; no crash", ctx do
    yaw = 0.0

    player =
      enter_player(ctx.zone, 2, class: 3, level: 15, position: @pos, yaw: yaw, health: 1_000_000)

    target = spawn_creature(ctx.world_id, ahead(@pos, yaw, 15.0), health: 10_000)
    view(target, conn(ctx.zone, player))
    Instance.change_vital(ctx.zone, player, 6, 5)

    flush_sent()
    cast(ctx.zone, player, @mind_burst, target)
    wait_go(2)

    # Someone else kills it while the bird flies.
    Instance.damage_creature(ctx.zone, target, 0, 10_000)
    assert creature(ctx.zone, target).ai.state == :dead

    packets = collect(1_500, 2)

    refute Enum.any?(packets, &match?({:server_combat_log, _}, &1)),
           "a combat log for a dead target"

    assert health(ctx.zone, target) == 0
    assert_consistent(ctx.zone)
  end
end
