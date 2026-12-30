defmodule BezgelorWorld.Spell.VoidTiersTest do
  @moduledoc """
  GitHub #1039: what the tiers of Void Slip and the AMP Homeward Bound do goes on while nothing crosses the planes:
  tier 4 takes debuffs off (SpellDispel 53), tier 8 heals each second for 4 s, and Homeward Bound's spell (56975, cast
  as a hit would kill) dispels, heals 5 % and puts its holder in the Void for 4 s.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Planes
  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @moduletag timeout: 60_000

  @pos {1000.0, 10.0, 1000.0}
  # Damage every second for 10 s, of the class dispels name (Spell4Base spellClass 38).
  @dot 35_287

  setup do
    {zone, world_id} = start_zone(950_000)

    slinger =
      enter_player(zone, 1, class: 7, level: 12, position: @pos, luck: false, report: false)

    foe = spawn_creature(world_id, ahead(@pos, 0.0, 10.0), health: 1_000_000, level: 12)

    :ok =
      Instance.update_creature(
        zone,
        foe,
        &Map.merge(&1, %{auto_attack: false, script_flags: %{passive: true, stationary: true}})
      )

    {:ok, zone: zone, world_id: world_id, slinger: slinger, foe: foe}
  end

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.slinger]
  defp health(ctx), do: zone_state(ctx.zone).entities[ctx.slinger].health
  defp dot?(ctx), do: Enum.any?(Map.values(info(ctx)[:auras] || %{}), &(&1.spell4_id == @dot))
  defp void?(ctx), do: PlayerAuras.planes(info(ctx)) == Planes.void()

  defp suffer(ctx) do
    zone = GenServer.whereis(Instance.via_tuple(ctx.world_id, 1))

    send(
      zone,
      {:creature_delayed_cast, ctx.foe,
       %{spell4_id: @dot, target_id: ctx.slinger, user_initiated: false, fight: nil}}
    )

    eventually(fn -> dot?(ctx) end, 2_000, "no damage over time")
  end

  defp server_cast(ctx, spell4),
    do:
      Instance.cast_spell(ctx.zone, ctx.slinger, %{
        spell4_id: spell4,
        target_id: 0,
        client_cast_id: 0,
        user_initiated: false
      })

  test "tier 0 leaves a debuff on, tier 4 takes it off", ctx do
    suffer(ctx)
    server_cast(ctx, 58_428)
    eventually(fn -> void?(ctx) end, 2_000)
    assert dot?(ctx)
    eventually(fn -> not void?(ctx) end, 5_000)

    suffer(ctx)
    server_cast(ctx, 58_440)
    eventually(fn -> void?(ctx) end, 2_000)
    refute dot?(ctx)
  end

  # 2 % of 2400 each second. A little comes back by itself too, so against what does in the same time with no heal.
  test "tier 8 heals its holder in the Void", ctx do
    in_3_s = fn spell4 ->
      server_cast(ctx, spell4)
      eventually(fn -> void?(ctx) end, 2_000)
      set_player_health(ctx.zone, ctx.slinger, 100)
      Process.sleep(3_200)
      assert void?(ctx)
      health(ctx) - 100
    end

    without = in_3_s.(58_428)
    eventually(fn -> not void?(ctx) end, 2_000)
    assert (in_3_s.(58_444) - without) in 100..200
  end

  test "Homeward Bound's spell heals and enters the Void", ctx do
    suffer(ctx)
    set_player_health(ctx.zone, ctx.slinger, 100)
    max = zone_state(ctx.zone).entities[ctx.slinger].max_health
    server_cast(ctx, 56_975)
    eventually(fn -> health(ctx) >= 90 + max * 0.05 end, 400, "no heal")
    eventually(fn -> void?(ctx) end, 2_000)
    refute dot?(ctx)
    eventually(fn -> not void?(ctx) end, 5_000)
  end
end
