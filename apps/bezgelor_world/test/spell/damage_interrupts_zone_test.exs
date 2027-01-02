defmodule BezgelorWorld.Spell.DamageInterruptsZoneTest do
  @moduledoc """
  Which losses of health end a cast that damage interrupts (Spell4 propertyFlags 0x8, GitHub #2567), in a real
  zone: a fall, drowning and a creature's swing do; a hit the shield takes completely and a health drain that is
  no hit do not. The player and everyone nearby are told once. Damage over time: `DamageInterruptsTest`.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  # Recall - Transmat (0x98000208): 10 s, allowed in combat.
  @recall 8_568
  # Eat (0x2000a49), a channel of 6 s.
  @eat 82_373
  # Equivar (0x608), a mount's summon of 1.5 s.
  @mount 2_823
  # Telekinetic Strike of the Esper: a cast bar without the mark.
  @strike 32_893

  @pos {1000.0, 10.0, 1000.0}
  @near {1004.0, 10.0, 1000.0}
  # UnitProperty2 ShieldCapacityMax and ShieldMitigationMax.
  @shield_max 41
  @shield_share 175

  @moduletag timeout: 120_000

  setup do
    previous = Application.get_env(:bezgelor_world, :fall_damage)
    Application.put_env(:bezgelor_world, :fall_damage, :on)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_world, :fall_damage, previous),
        else: Application.delete_env(:bezgelor_world, :fall_damage)
    end)

    {zone, world_id} = start_zone(979_000)
    {:ok, zone: zone, world_id: world_id}
  end

  # The player `id` with `spell4_id` under way: {guid, cast id}.
  defp casting(zone, id, spell4_id, opts \\ []) do
    guid =
      enter_player(zone, id, Keyword.merge([class: 3, position: @pos, health: 100_000], opts))

    {guid, start(zone, guid, spell4_id)}
  end

  # (pressed again while the global cooldown of the last one runs)
  defp start(zone, guid, spell4_id, target \\ 0) do
    eventually(
      fn ->
        case pending(zone, guid, spell4_id) do
          [{cast_id, _}] ->
            cast_id

          [] ->
            cast(zone, guid, {:spell4, spell4_id}, target)
            nil
        end
      end,
      5_000,
      "Spell4 #{spell4_id} did not start"
    )
  end

  defp pending(zone, guid, spell4_id) do
    Enum.filter(zone_state(zone).player_info[guid].caster.pending, fn {_, cast} ->
      cast.spell4.id == spell4_id
    end)
  end

  # Every ServerSpellInterrupted1 of the cast that player `id` is sent, as CastResults, until
  # `ms` pass without one.
  defp ends(id, cast_id, ms \\ 500) do
    receive do
      {:sent, ^id, :server_spell_interrupted1, data} ->
        {:ok, cast, r} = data |> PacketReader.new() |> PacketReader.read_uint32()
        {:ok, result, _} = PacketReader.read_bits(r, 9)
        if cast == cast_id, do: [result | ends(id, cast_id, ms)], else: ends(id, cast_id, ms)
    after
      ms -> []
    end
  end

  # 9 m past the safe drop: a part of the health, for a player of any level.
  defp fall(zone, guid), do: Instance.fall_landed(zone, guid, 24.0)

  defp change_info(zone, guid, fun) do
    :sys.replace_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), fn state ->
      update_in(state.player_info[guid], fun)
    end)
  end

  test "a fall ends the cast for the player and for who watches, once each", ctx do
    _watcher = enter_player(ctx.zone, 2, class: 1, position: @near, health: 100_000)
    {guid, cast_id} = casting(ctx.zone, 1, @recall)
    before = player(ctx.zone, guid).health
    fall(ctx.zone, guid)

    assert player(ctx.zone, guid).health < before
    assert pending(ctx.zone, guid, @recall) == []
    assert ends(1, cast_id) == [0x13]
    assert ends(2, cast_id) == [0x22]

    # The next one starts.
    assert start(ctx.zone, guid, @recall) != cast_id
  end

  test "it ends a mount's summon and eating too", ctx do
    for {spell4_id, id} <- [{@mount, 3}, {@eat, 4}] do
      {guid, cast_id} = casting(ctx.zone, id, spell4_id)
      fall(ctx.zone, guid)
      assert ends(id, cast_id) == [0x13], "Spell4 #{spell4_id}"
      assert is_nil(zone_state(ctx.zone).player_info[guid][:mount])
    end
  end

  test "a class ability with a cast bar goes on", ctx do
    guid = enter_player(ctx.zone, 5, class: 3, position: @pos, health: 100_000)
    target = spawn_creature(ctx.world_id, @near, health: 1_000_000)
    cast_id = start(ctx.zone, guid, @strike, target)
    fall(ctx.zone, guid)
    assert [{^cast_id, _}] = pending(ctx.zone, guid, @strike)
    refute 0x13 in ends(5, cast_id)
  end

  test "drowning ends the cast", ctx do
    {guid, cast_id} = casting(ctx.zone, 6, @recall)
    change_info(ctx.zone, guid, &Map.put(&1, :breath, 0.0))
    Instance.player_mode(ctx.zone, guid, 1)
    assert ends(6, cast_id, 6_000) == [0x13]
    assert player(ctx.zone, guid).health < player(ctx.zone, guid).max_health
  end

  test "an enemy's hits go on the shield and the cast goes on, until one reaches the health",
       ctx do
    guid = enter_player(ctx.zone, 7, class: 3, position: @pos, health: 100_000)

    change_info(ctx.zone, guid, fn info ->
      %{
        info
        | properties: Map.merge(info.properties, %{@shield_max => 1.0e6, @shield_share => 1.0})
      }
      |> Map.put(:shield, 1_000_000)
    end)

    _enemy = spawn_creature(ctx.world_id, @near, health: 1_000_000)
    # When the shield was last hit: its amount does not tell, it is full again 2.5 s after a hit.
    hit_at = fn -> zone_state(ctx.zone).player_info[guid][:shield_hit_at] end
    # (it has noticed the player and swings)
    eventually(hit_at, 15_000, "the enemy did not hit")

    cast_id = start(ctx.zone, guid, @recall)
    last = hit_at.()
    health = player(ctx.zone, guid).health
    eventually(fn -> hit_at.() != last end, 9_000, "no hit during the cast")
    assert player(ctx.zone, guid).health == health
    assert [{^cast_id, _}] = pending(ctx.zone, guid, @recall)

    # An ordinary shield takes a part of each hit only.
    change_info(ctx.zone, guid, &put_in(&1.properties[@shield_share], 0.5))
    # (the 10 s of the first may end before the next swing: begin again)
    move(ctx.zone, guid, {1003.0, 10.0, 1000.0})
    cast_id = start(ctx.zone, guid, @recall)
    assert ends(7, cast_id, 9_000) == [0x13]
  end

  test "a health drain that is no hit does not end it", ctx do
    # To the Pain (41137): ten drains of 2.5 % after a fatal hit.
    guid = enter_player(ctx.zone, 8, class: 1, level: 50, position: @pos, health: 100_000)
    {:ok, %{spell4IdAugment: augment}} = BezgelorData.Amps.get(71)
    {world_id, instance} = ctx.zone
    zone = GenServer.whereis(Instance.via_tuple(world_id, instance))
    send(zone, {:spec_auras, guid, [], [augment]})

    eventually(fn ->
      zone_state(ctx.zone).player_info[guid]
      |> Map.get(:auras, %{})
      |> Map.values()
      |> Enum.any?(&is_map(&1[:delay_death]))
    end)

    Instance.death_admin(ctx.zone, guid, :kill)
    eventually(fn -> player(ctx.zone, guid).health > 1 end, 5_000, "no heal")

    cast_id = start(ctx.zone, guid, @recall)
    health = player(ctx.zone, guid).health
    eventually(fn -> player(ctx.zone, guid).health < health end, 5_000, "no drain")
    assert [{^cast_id, _}] = pending(ctx.zone, guid, @recall)
    assert ends(8, cast_id) == []
  end
end
