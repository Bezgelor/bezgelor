defmodule BezgelorWorld.Combat.CreatureFollowUpTest do
  @moduledoc """
  A creature's follow-up spell comes when its Proxy row says (its delayTime), not with the first, for every creature
  (#303). Two bosses' attacks:

    * Mordechai's Pin (39481) stuns a player until 4.7 s in, his Big Bang (39491, a 3 s cast) starts 1.5 s in and
      strikes at 4.5 s: who breaks free has till then to leave its line, waiting the stun out is too late. At once, it
      struck after 3 s.
    * Goonbot's and Overbot's Electrostatic Field (31059) lasts 4 s and bursts (31060) at its end, on those who then
      stand in its circle of 8 m.

  Such a follow-up is a cast of its own: it takes those in its area when it strikes. One with no telegraph is not
  among them: Living Fireball's (29286, 29287) hits the player it was cast at wherever they stand, so it still comes at once.

  A creature that died, gave up the fight or has reset meanwhile casts it no more, nor does one that is in its next
  fight by then.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.AI
  alias BezgelorData.{Instances, Store}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 60_000

  @pos {1000.0, 10.0, 1000.0}
  @pin 39_481
  @big_bang 39_491
  @field 31_059
  @burst 31_060
  @fireball 29_286
  @fireball_hit 29_287

  for {name, world, spell, follow_up, ms, encounters} <- [
        {"Mordechai's Big Bang", 1263, @pin, @big_bang, 1_500, 1},
        {"Goonbot's and Overbot's Electrostatic Burst", 1323, @field, @burst, 4_000, 2}
      ] do
    test "#{name}: the row and its bosses" do
      specs =
        for %{"script" => %{"encounter" => spec}} <-
              Instances.for_world(unquote(world))["encounters"],
            Enum.any?(spec["abilities"] || [], &(&1["spell4_id"] == unquote(spell))),
            do: spec

      assert length(specs) == unquote(encounters)

      assert [unquote(ms)] =
               for(
                 %{effectType: 26, dataBits00: unquote(follow_up)} = row <-
                   Store.get_spell4_effects(unquote(spell)),
                 do: row.delayTime
               )
    end
  end

  setup do
    {zone, world_id} = start_zone()
    test = self()

    player =
      enter_player(zone, 1,
        position: @pos,
        health: 1_000_000,
        connection: spawn_link(fn -> spell_starts(test) end)
      )

    boss = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 1_000_000)
    # The player sees the boss, so it is sent the boss's casts.
    view(boss, zone_state(zone).player_info[player].connection)
    hardy(zone, player)

    :ok =
      Instance.update_creature(zone, boss, fn c ->
        c
        |> Map.put(:script_flags, %{stationary: true})
        |> Map.put(:auto_attack, false)
      end)

    Instance.creature_enter_combat(zone, boss, player)
    eventually(fn -> AI.in_combat?(creature(zone, boss).ai) end)
    {:ok, zone: zone, player: player, boss: boss}
  end

  test "Big Bang starts 1.5 s after the Pin", ctx do
    pinned_at = pin(ctx)
    assert_receive {:start, @big_bang, at}, 3_000
    assert at - pinned_at >= 1_400
  end

  test "a boss who died after the Pin starts no Big Bang", ctx do
    pin(ctx)
    # (The Pin has gone off: its follow-up is on its way.)
    assert_receive {:go, @pin, _}, 3_000
    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, ctx.boss, ctx.player, 2_000_000_000)
    refute_receive {:start, @big_bang, _}, 2_500
  end

  test "a boss who goes home after the Pin starts no Big Bang", ctx do
    pin(ctx)
    assert_receive {:go, @pin, _}, 3_000
    goes_home(ctx)
    refute_receive {:start, @big_bang, _}, 2_500
  end

  test "a boss who went home and is pulled again starts no Big Bang of the fight before", ctx do
    pin(ctx)
    assert_receive {:go, @pin, _}, 3_000
    goes_home(ctx)
    Instance.creature_enter_combat(ctx.zone, ctx.boss, ctx.player)
    assert AI.in_combat?(creature(ctx.zone, ctx.boss).ai)
    refute_receive {:start, @big_bang, _}, 2_500
    assert AI.in_combat?(creature(ctx.zone, ctx.boss).ai)
  end

  test "Living Fireball's hit comes at once", ctx do
    start(ctx, @fireball, ctx.player)
    assert_receive {:go, @fireball, gone_off_at}, 4_000
    assert_receive {:start, @fireball_hit, at}, 1_000
    assert at - gone_off_at < 1_000
  end

  test "the Burst strikes those who stand in its circle when it goes off, not those who left it",
       ctx do
    # Beside the boss, as the first player is.
    stays = enter_player(ctx.zone, 2, position: ahead(@pos, 0.0, 8.0), health: 1_000_000)

    hardy(ctx.zone, stays)

    # In the fight too: a player out of combat has the Burst's 200 or so back within a quarter of a second.
    {:ok, _, _} = Instance.damage_creature(ctx.zone, ctx.boss, stays, 1)
    eventually(fn -> stays in zone_state(ctx.zone).players_in_combat end)

    field_at = start(ctx, @field, ctx.boss)
    # Both stand in the circle when the Field goes off.
    assert_receive {:go, @field, _}, 2_000
    move(ctx.zone, ctx.player, ahead(@pos, 0.0, -12.0))
    assert_receive {:start, @burst, at}, 6_000
    assert at - field_at >= 4_000

    assert_receive {:targets, @burst, struck}, 2_000
    assert stays in struck
    refute ctx.player in struck
    eventually(fn -> player(ctx.zone, stays).health < 1_000_000 end, 2_000, "nobody was struck")
    # (Still in the fight, so nothing it lost would have come back.)
    assert ctx.player in zone_state(ctx.zone).players_in_combat
    assert player(ctx.zone, ctx.player).health == 1_000_000
  end

  # A player who outlives it all and deflects nothing. (Entering gives a player its level's health, whatever
  # `health:` asks.)
  defp hardy(zone, guid) do
    :ok =
      Instance.update_entity(zone, guid, fn player ->
        player
        |> Map.merge(%{health: 1_000_000, max_health: 1_000_000})
        |> Map.put(:properties, %{33 => 0.0, 101 => 0.0})
      end)
  end

  # The player's connection: every ServerSpellStart it is sent goes to the test as `{:start, spell4, ms}`, every
  # ServerSpellGo as `{:go, spell4, ms}` and `{:targets, spell4, guids}`.
  defp spell_starts(test, casts \\ %{}) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        start = SpellPacketDecode.start(bin)
        send(test, {:start, start.spell4_id, System.monotonic_time(:millisecond)})
        spell_starts(test, Map.put(casts, start.server_unique_id, start.spell4_id))

      {:"$gen_cast", {:send_packet, :server_spell_go, bin}} ->
        go = SpellPacketDecode.go(bin)
        spell4 = casts[go.server_unique_id]
        send(test, {:go, spell4, System.monotonic_time(:millisecond)})
        send(test, {:targets, spell4, go.target_ids})
        spell_starts(test, casts)

      _ ->
        spell_starts(test, casts)
    end
  end

  defp goes_home(ctx),
    do: :ok = Instance.update_creature(ctx.zone, ctx.boss, &%{&1 | ai: AI.complete_evade(&1.ai)})

  # The boss casts the Pin; when it started.
  defp pin(ctx), do: start(ctx, @pin, ctx.player)

  defp start(ctx, spell, target) do
    {world_id, instance_id} = ctx.zone
    request = %{spell4_id: spell, target_id: target, user_initiated: false}

    send(
      GenServer.whereis(Instance.via_tuple(world_id, instance_id)),
      {:creature_delayed_cast, ctx.boss, request}
    )

    assert_receive {:start, ^spell, at}, 3_000
    at
  end
end
