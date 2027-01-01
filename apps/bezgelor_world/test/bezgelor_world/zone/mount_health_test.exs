defmodule BezgelorWorld.Zone.MountHealthTest do
  @moduledoc """
  A player's mount has health of its own, a share of its rider's: a hit on the rider, or a fall, costs both, and the rider
  is off the mount when its health is gone or they are Dazed (docs/design/designed-values.md, "A mount has health of its own").
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{FallDamage, Instance, Mounts}

  # [PMOUNT] Summon Spell - Ground Mount - Equivar: 1.5 s cast.
  @equivar 2_823
  # Generic - Daze - Sprint: crowd control state 23 for 2 s.
  @daze 40_364
  @heal 32_659
  @id 7_921
  @pos {1000.0, 10.0, 1000.0}
  @health 600
  # A quarter of the rider's (Mounts @health_share).
  @mount_health 150

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    rider = enter_player(zone, @id, position: @pos, health: @health, luck: false)
    {:ok, zone: zone, world_id: world_id, rider: rider}
  end

  defp mount(ctx), do: zone_state(ctx.zone).player_info[ctx.rider].mount

  defp mount_up(ctx) do
    Instance.cast_spell(ctx.zone, ctx.rider, %{spell4_id: @equivar})
    eventually(fn -> mount(ctx) end, 6_000, "no mount")
  end

  defp attacker(ctx, opts \\ []) do
    foe = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 2.5), opts)
    view(foe, zone_state(ctx.zone).player_info[ctx.rider].connection)
    foe
  end

  defp via({world_id, instance_id}), do: Instance.via_tuple(world_id, instance_id)

  defp set_mount_health(ctx, health),
    do: :sys.replace_state(GenServer.whereis(via(ctx.zone)), &put_in(&1.player_info[ctx.rider].mount.health, health))

  # A hostile creature too far off to attack by itself.
  defp far_foe(ctx), do: spawn_creature(ctx.world_id, ahead(@pos, 0.0, 80.0))

  # A spell's results on the rider, as they land from `attacker`.
  defp land(ctx, attacker, actions) do
    send(GenServer.whereis(via(ctx.zone)), {:creature_spell_impact, attacker, ctx.rider, actions, nil})
    zone_state(ctx.zone)
  end

  defp damage(ctx, amount), do: {:damage, ctx.rider, amount, %{spell4_id: 3_941, root_spell4_id: 0}}

  defp aura(caster, cc) do
    %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 89_376,
      spell4_id: @daze,
      type: 4,
      cc_state: cc,
      caster_guid: caster,
      duration: 2_000,
      persistence: []
    }
  end

  defp fall(ctx, drop), do: :ok = GenServer.call(via(ctx.zone), {:fall_landed, ctx.rider, drop})

  defp shown_hits(packets), do: SpellPacketDecode.go_hits(packets) ++ SpellPacketDecode.announced_hits(packets)

  # Packets to the rider up to and with the first `match?` accepts.
  defp until(match?, timeout \\ 10_000) do
    receive do
      {:sent, @id, op, data} -> if match?.({op, data}), do: [{op, data}], else: [{op, data} | until(match?, timeout)]
    after
      timeout -> flunk("the expected packet did not come within #{timeout} ms")
    end
  end

  defp unit_of(<<guid::little-32, _::binary>>), do: guid

  # CombatLogMount: type 25 (6 bits), dismounted (1 bit), then caster, target (32 bits each).
  defp mount_log(data) do
    reader = PacketReader.new(data)
    {:ok, type, reader} = PacketReader.read_bits(reader, 6)
    {:ok, dismounted, reader} = PacketReader.read_bits(reader, 1)

    if type == 25 do
      {:ok, caster, reader} = PacketReader.read_bits(reader, 32)
      {:ok, target, _reader} = PacketReader.read_bits(reader, 32)
      {dismounted, caster, target}
    end
  end

  describe "a hit on the rider" do
    test "costs the rider and the mount the same, and its number is the rider's", ctx do
      %{guid: mount, health: @mount_health, max_health: @mount_health} = mount_up(ctx)
      flush_sent()
      foe = attacker(ctx)

      struck = until(&match?({:server_entity_health_update, <<^mount::little-32, _::binary>>}, &1))
      {_, <<_::32, left::little-32, dead>>} = List.last(struck)
      assert left < @mount_health
      assert dead == 0

      struck = struck ++ until(&match?({:server_spell_finish, _}, &1))
      :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :auto_attack, false))
      assert [_ | _] = hits = shown_hits(struck)
      assert Enum.all?(hits, fn {_caster, target, _spell, _amount} -> target == ctx.rider end), inspect(hits)

      rider_guid = ctx.rider
      healths = for {:server_player_health_update, <<^rider_guid::little-32, h::little-32, _::binary>>} <- struck, do: h
      assert @health - hd(healths) == @mount_health - left
      assert %{guid: ^mount} = mount(ctx)
      assert MapSet.member?(zone_state(ctx.zone).players_in_combat, ctx.rider)
    end

    test "costs the mount what the rider's shield took of it too", ctx do
      mount_up(ctx)
      foe = far_foe(ctx)
      land(ctx, foe, [{:consume_shield, ctx.rider, 40}, damage(ctx, 25)])
      assert mount(ctx).health == @mount_health - 65
      assert player(ctx.zone, ctx.rider).health == @health - 25
    end

    test "takes the rider off when it takes the mount's last health, once", ctx do
      %{guid: mount} = mount_up(ctx)
      set_mount_health(ctx, 1)
      flush_sent()
      foe = attacker(ctx)

      sent = until(&match?({:server_entity_destroy, <<^mount::little-32, _::binary>>}, &1))
      :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :auto_attack, false))

      rider = ctx.rider

      order =
        Enum.flat_map(sent, fn
          {:server_entity_health_update, <<^mount::little-32, 0::little-32, 1, _::binary>>} -> [:no_health]
          {:server_combat_log, data} -> if mount_log(data) == {1, rider, rider}, do: [:dismounted], else: []
          {:server_vehicle_passenger_remove, data} -> if unit_of(data) == mount, do: [:passenger_remove], else: []
          {:server_movement_control, _} -> [:control]
          {:server_entity_destroy, data} -> if unit_of(data) == mount, do: [:destroy], else: []
          _ -> []
        end)

      assert order == [:no_health, :dismounted, :passenger_remove, :control, :destroy]
      assert mount(ctx) == nil
      eventually(fn -> player(ctx.zone, ctx.rider).health < @health end, 5_000, "the last hit spared the rider")
    end

    test "a new mount is at full health", ctx do
      %{guid: first} = mount_up(ctx)
      set_mount_health(ctx, 5)
      Instance.dismount(ctx.zone, ctx.rider)
      eventually(fn -> mount(ctx) == nil end)
      assert %{guid: second, health: @mount_health, max_health: @mount_health} = mount_up(ctx)
      assert second != first
    end
  end

  describe "a Daze" do
    test "takes the rider off a mount with health left, and says so", ctx do
      %{guid: mount, health: @mount_health} = mount_up(ctx)
      foe = far_foe(ctx)
      flush_sent()
      land(ctx, foe, [{:apply_aura, ctx.rider, aura(foe, 23)}])

      sent = until(&match?({:server_entity_destroy, <<^mount::little-32, _::binary>>}, &1))
      rider = ctx.rider
      assert [_] = for({:server_combat_log, data} <- sent, mount_log(data) == {1, rider, rider}, do: :dismounted)
      assert mount(ctx) == nil
      assert player(ctx.zone, ctx.rider).health == @health
    end

    test "is the one such state: a Snare leaves the rider mounted", ctx do
      %{guid: mount} = mount_up(ctx)
      foe = far_foe(ctx)
      state = land(ctx, foe, [{:apply_aura, ctx.rider, aura(foe, 5)}])
      assert Enum.any?(Map.values(state.player_info[ctx.rider].auras), &(&1[:cc_state] == 5))
      assert %{guid: ^mount, health: @mount_health} = mount(ctx)
    end
  end

  describe "a fall" do
    test "costs the rider what it costs on foot, and the mount the same", ctx do
      fall(ctx, 18.0)
      on_foot = @health - player(ctx.zone, ctx.rider).health
      assert on_foot in 1..(@mount_health - 1)
      set_player_health(ctx.zone, ctx.rider, @health)

      %{guid: mount} = mount_up(ctx)
      set_player_health(ctx.zone, ctx.rider, @health)
      flush_sent()
      fall(ctx, 18.0)

      left = @health - on_foot
      mask = FallDamage.health_mask()
      sent = until(&match?({:server_player_health_update, _}, &1))
      {_, <<guid::little-32, ^left::little-32, flags::little-16, _::binary>>} = List.last(sent)
      assert {guid, flags} == {ctx.rider, mask}
      refute Enum.any?(sent, &match?({:server_vehicle_passenger_remove, _}, &1))
      mount_left = @mount_health - on_foot
      assert %{guid: ^mount, health: ^mount_left} = mount(ctx)
    end

    test "that takes the mount's last health takes the rider off, who pays for it once", ctx do
      fall(ctx, 18.0)
      on_foot = @health - player(ctx.zone, ctx.rider).health

      %{guid: mount} = mount_up(ctx)
      set_mount_health(ctx, on_foot)
      set_player_health(ctx.zone, ctx.rider, @health)
      flush_sent()
      fall(ctx, 18.0)

      sent = until(&match?({:server_player_health_update, _}, &1))
      rider = ctx.rider
      assert [_] = for({:server_entity_health_update, <<^mount::little-32, 0::little-32, 1, _::binary>>} <- sent, do: :gone)
      assert [_] = for({:server_combat_log, data} <- sent, mount_log(data) == {1, rider, rider}, do: :dismounted)
      assert mount(ctx) == nil
      assert player(ctx.zone, ctx.rider).health == @health - on_foot
    end

    test "that kills leaves no mount behind", ctx do
      %{guid: mount} = mount_up(ctx)
      flush_sent()
      fall(ctx, 200.0)
      until(&match?({:server_entity_destroy, <<^mount::little-32, _::binary>>}, &1))
      assert player(ctx.zone, ctx.rider).health == 0
      assert mount(ctx) == nil
    end
  end

  describe "what is the rider's alone" do
    test "a heal, also one aimed at the mount", ctx do
      %{guid: mount} = mount_up(ctx)
      set_mount_health(ctx, 100)
      set_player_health(ctx.zone, ctx.rider, 100)
      healer = enter_player(ctx.zone, @id + 1, position: ahead(@pos, 0.0, 3.0))
      cast(ctx.zone, healer, {:spell4, @heal}, mount)
      eventually(fn -> player(ctx.zone, ctx.rider).health > 100 end)
      assert mount(ctx).health == 100
    end
  end

  test "the create packet shows the mount's health, also to who comes later", ctx do
    mount_up(ctx)
    set_mount_health(ctx, 120)
    [create | _] = Mounts.introduce(mount(ctx))
    assert Enum.any?(create.stats, &match?({0, _type, 120}, &1))
    assert [{_base_health, 150.0, 150.0}] = create.properties
  end

  test "an ordinary ride has a quarter of its rider's health and shares the hits; one whose pilot acts from its bar does not" do
    player = %{guid: 1, position: @pos, rotation: {0.0, 0.0, 0.0}, faction: 167, max_health: 900}
    ride = fn creature -> elem(Mounts.summon(player, %{spell4_id: 0, creature_id: creature, vehicle_id: 0}, 8), 0) end

    assert %{health: 225, max_health: 225} = mount = ride.(8_725)
    assert Mounts.takes_hits?(mount)
    # (only a tank lends its pilot its stats, its share of a fall and its repairs)
    assert Mounts.as_fighter(%{health: 5}, mount) == %{health: 5}
    assert Mounts.health(mount, {5, 10}) == {5, 10}
    assert Mounts.heal(mount, 5) == :other

    # The Mark IX Rocket Bike, a Flank Tank, no ride at all.
    for other <- [ride.(22_404), ride.(38_378), nil], do: refute Mounts.takes_hits?(other)
  end
end
