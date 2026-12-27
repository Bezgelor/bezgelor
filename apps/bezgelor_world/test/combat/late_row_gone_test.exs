defmodule BezgelorWorld.Combat.LateRowGoneTest do
  @moduledoc """
  A hit that lands later than its spell's first row (`Spell.Caster` `late/2`) lands by the rules of a missile
  that is still in the air (`Zone.Instance` `{:spell_impact, ...}`, `{:creature_spell_impact, ...}`):

    * a target that has died, left the zone or logged out by then takes nothing, and nothing breaks;
    * the same for a caster who is gone from the zone;
    * a caster who has died but is still in the zone lands it.

  The Decontamination Cannon (55204, a Soldier's tool), whose hit is due 4.25 s after the shot, and an
  Elemental Horror's Elemental Strike (28547: its hit 900 ms after the cast) at a player.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 60_000

  @pos {1000.0, 10.0, 1000.0}
  @full 1_000_000
  @cannon 55_204
  @elemental_strike 28_547
  @strike_hit 49_178
  @cannon_hit 131_718
  @due_ms 4_250
  @all_landed_ms 5_000

  setup do
    {zone, world_id} = start_zone()
    # Keeps the foe in the fight whatever happens to the other one.
    witness = enter_player(zone, 1, position: ahead(@pos, 1.5, 6.0), health: @full)
    # (Not linked to the test, which ends it.)
    conn = spawn(&deaf/0)
    on_exit(fn -> Process.exit(conn, :kill) end)

    fighter =
      enter_player(zone, 2, class: 4, level: 50, position: @pos, health: @full, connection: conn)

    foe = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: @full)

    :ok =
      Instance.update_creature(zone, foe, fn c ->
        c
        |> Map.put(:script_flags, %{stationary: true})
        |> Map.put(:auto_attack, false)
        # Gone for good with its corpse.
        |> put_in([:spawn_def, :respawn_time_ms], 0)
      end)

    # Nothing is deflected and nothing is critical. (Entering gives a player its level's health, whatever `health:`
    # asks.)
    :ok =
      Instance.update_entity(
        zone,
        fighter,
        &Map.merge(&1, %{
          health: @full,
          max_health: @full,
          properties: %{
            33 => 0.0,
            35 => 1_000.0,
            36 => 1_000.0,
            101 => 0.0,
            102 => 0.0
          }
        })
      )

    :ok = Instance.creature_enter_combat(zone, foe, witness)
    eventually(fn -> Map.has_key?(creature(zone, foe).ai.threat_table, witness) end)
    {:ok, zone: zone, witness: witness, fighter: fighter, foe: foe, conn: conn}
  end

  describe "a player's late hit" do
    setup ctx do
      flush_sent()

      Instance.cast_spell(ctx.zone, ctx.fighter, %{
        spell4_id: @cannon,
        target_id: ctx.foe,
        user_initiated: false
      })

      # (The witness sees it.)
      eventually(fn -> went_off?(@cannon_hit) end, 3_000, "no shot")
      # Nothing has landed with the Go.
      assert foe_health(ctx) == @full
      :ok
    end

    test "lands on a creature that is still there", ctx do
      assert foe_health(ctx) == @full
      eventually(fn -> foe_health(ctx) < @full end, @due_ms + 2_000, "the late hit never landed")
    end

    test "does nothing to a creature that died", ctx do
      {:ok, :killed, _} =
        Instance.damage_creature(ctx.zone, ctx.foe, ctx.witness, 2_000_000_000)

      assert_nothing_lands(ctx, fn -> assert foe_health(ctx) == 0 end)
    end

    test "does nothing when the creature is gone", ctx do
      remove_foe(ctx)
      assert_nothing_lands(ctx, fn -> assert foe(ctx) == nil end)
    end

    test "does not land when its caster left the zone", ctx do
      assert {:ok, _} = Instance.leave(ctx.zone, ctx.fighter)
      assert_nothing_lands(ctx, fn -> assert foe_health(ctx) == @full end)
    end

    test "does not land when its caster logged out", ctx do
      log_out(ctx)
      assert_nothing_lands(ctx, fn -> assert foe_health(ctx) == @full end)
    end

    test "lands when its caster died and is still in the zone", ctx do
      assert {:ok, :killed} = Instance.death_admin(ctx.zone, ctx.fighter, :kill)
      eventually(fn -> foe_health(ctx) < @full end, @due_ms + 2_000, "the late hit never landed")
      # The shot kills the foe, and with the zone's next tick nobody is in combat any more.
      assert %{ai: %{state: :dead}} = foe(ctx)
      eventually(fn -> MapSet.size(zone_state(ctx.zone).players_in_combat) == 0 end, 1_000, "still in combat")
      assert_consistent(ctx.zone)
    end
  end

  describe "a creature's late hit" do
    setup ctx do
      view(ctx.foe, zone_state(ctx.zone).player_info[ctx.witness].connection)
      flush_sent()

      send(
        zone_pid(ctx.zone),
        {:creature_delayed_cast, ctx.foe,
         %{spell4_id: @elemental_strike, target_id: ctx.fighter, user_initiated: false}}
      )

      # (The witness sees it.)
      eventually(fn -> went_off?(@strike_hit) end, 3_000, "no Elemental Strike")
      # Nothing has landed with the Go.
      assert player(ctx.zone, ctx.fighter).health == @full
      :ok
    end

    test "lands on a player who is still there", ctx do
      eventually(fn -> fighter_struck?(ctx) end, 3_000, "it never landed")
    end

    test "does nothing to a player who died", ctx do
      assert {:ok, :killed} = Instance.death_admin(ctx.zone, ctx.fighter, :kill)
      assert_nothing_lands(ctx, fn -> assert player(ctx.zone, ctx.fighter).health == 0 end)
    end

    test "does nothing to a player who left the zone", ctx do
      assert {:ok, %{health: @full}} = Instance.leave(ctx.zone, ctx.fighter)
      assert_nothing_lands(ctx, fn -> refute in_zone?(ctx) end)
    end

    test "does nothing to a player who logged out", ctx do
      log_out(ctx)
      assert_nothing_lands(ctx, fn -> refute in_zone?(ctx) end)
    end

    test "does not land when the creature is gone", ctx do
      remove_foe(ctx)

      assert_nothing_lands(ctx, fn -> assert player(ctx.zone, ctx.fighter).health == @full end)
    end

    test "lands when the creature died and its body is still there", ctx do
      {:ok, :killed, _} =
        Instance.damage_creature(ctx.zone, ctx.foe, ctx.witness, 2_000_000_000)

      assert %{ai: %{state: :dead}} = foe(ctx)
      eventually(fn -> fighter_struck?(ctx) end, 3_000, "it never landed")
      assert_consistent(ctx.zone)
    end
  end

  # The ServerSpellGo with this row, sent to the witness.
  defp went_off?(row) do
    receive do
      {:sent, 1, :server_spell_go, bin} ->
        Enum.any?(SpellPacketDecode.go(bin).targets, fn target ->
          Enum.any?(target.effects, &(&1.spell4_effect_id == row))
        end)
    after
      0 -> false
    end
  end

  # The witness was sent a health of the fighter's below full. (Not read from the zone: a player out of combat has a
  # hit this small back with the next tick.)
  defp fighter_struck?(%{fighter: fighter}) do
    receive do
      {:sent, 1, :server_entity_health_update, <<^fighter::little-32, health::little-32, _::binary>>} ->
        health < @full
    after
      0 -> false
    end
  end

  # Until the late hit is due and after: no combat log of a hit, `check`, and the zone runs on as it was.
  defp assert_nothing_lands(ctx, check) do
    pid = zone_pid(ctx.zone)
    # (What the death or the leaving itself sent.)
    collect(200, 1)
    packets = collect(@all_landed_ms, 1)

    refute Enum.any?(packets, &match?({:server_combat_log, _}, &1)),
           "a combat log entry of the late hit"

    refute Enum.any?(packets, &match?({:server_spell_effect_result_announce, _}, &1)),
           "a result of the late hit"

    refute Enum.any?(packets, &struck?(&1, ctx.fighter)), "the fighter was struck"

    check.()
    assert zone_pid(ctx.zone) == pid
    assert_consistent(ctx.zone)
  end

  defp struck?({:server_entity_health_update, <<guid::little-32, health::little-32, _::binary>>}, fighter),
    do: guid == fighter and health < @full

  defp struck?(_packet, _fighter), do: false

  defp remove_foe(ctx) do
    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, ctx.foe, ctx.witness, 2_000_000_000)
    send(zone_pid(ctx.zone), {:despawn_corpse, ctx.foe})
    refute is_map_key(zone_state(ctx.zone).zone_creatures.creatures, ctx.foe)
  end

  # The zone notices that the player's connection is down, as when the game closes.
  defp log_out(ctx) do
    Process.exit(ctx.conn, :kill)
    eventually(fn -> not in_zone?(ctx) end, 500, "the zone kept the player")
  end

  defp in_zone?(ctx), do: is_map_key(zone_state(ctx.zone).player_info, ctx.fighter)
  defp foe(ctx), do: Map.get(zone_state(ctx.zone).zone_creatures.creatures, ctx.foe)
  defp foe_health(ctx), do: foe(ctx).entity.health

  defp zone_pid({world_id, instance_id}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance_id))

  defp deaf do
    receive do
      _ -> deaf()
    end
  end
end
