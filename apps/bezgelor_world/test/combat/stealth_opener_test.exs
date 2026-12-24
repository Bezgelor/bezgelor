defmodule BezgelorWorld.Combat.StealthOpenerTest do
  @moduledoc """
  A press that breaks stealth is still an attack from stealth: what its spell and its procs ask of
  the caster's stealth is what the press found, not what the broken stealth left (GitHub #2911, #2264).

  Client data:

    * Frenzy (39366) row 160494 proxies Stealth Protection 63796, Nano Field (39180) row 160465
      proxies Guard 69470, each under caster prerequisite 6527 (type 116, stealthed).
    * Neutralize (38838) has two damage rows: 201909 under 6527 and 84049 under 7050 (not stealthed).
    * Impale (38779) casts 39426 (coefficient 0.722) under 38587 (not stealthed) and 5735 (not from
      behind), and 39427 (0.7942) under 38585 (stealthed) or from behind (5734).
    * Shred's Tier 5 damage spell 59248 has row 180658 for an attack neither stealthed (13654) nor
      from behind; its other rows (141976: 13653, stealthed, not from behind) pierce 0.38 of armor.
      The second hit's 59256 has the same four rows (180661: neither).
    * Ruin (38841) keeps its caster's stealth (spellCastStealthChange 2). Its damage-over-time rows
      are 84106 under 38587 and 230133 under 38585.
    * Blood Rush (augment spell 40946) puts 79269 on the holder as it enters stealth (trigger 217)
      and casts 79270, which removes it, as it leaves (218). Its damage proc (trigger 12, group 333)
      casts 40942 under holder condition 37089: under spell 79269.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @moduletag timeout: 180_000

  @id 2_911
  @pos {1000.0, 10.0, 1000.0}
  @stealth_on 46_073
  # "Stealth - Cancel", which the innate casts when it is pressed in stealth. 46074 is the Evasive
  # stance's innate: it shares 46073's 25 s cooldown, so a press right after it is refused in combat.
  @stealth_cancel 38_783
  @suit_power 8

  @shred {:spell4, 38_765}
  @impale {:spell4, 38_779}
  @frenzy {:spell4, 39_366}
  @nano_field {:spell4, 39_180}
  @neutralize {:spell4, 38_838}

  @stealth_protection 63_796
  @guard 69_470
  @neutralize_normal 84_049
  @neutralize_stealth 201_909

  @impale_normal 39_426
  @impale_strong 39_427

  @shred_t5 {:spell4, 59_232}
  @shred_normal 180_658
  @shred_stealth 141_976
  @shred_second_normal 180_661
  @shred_rows [141_976, 180_656, 180_657, 180_658, 142_016, 180_659, 180_660, 180_661]

  @ruin {:spell4, 38_841}
  @ruin_stealth 230_133
  @ruin_rows [84_106, 230_133]

  @blood_rush 40_946
  @blood_rush_flag 79_269
  @blood_rush_empower 40_942

  setup do
    packet_log()
    {zone, world_id} = start_zone()

    player =
      enter_player(zone, @id, class: 5, level: 50, position: @pos, health: 1_000_000)

    creature = spawn_creature(world_id, ahead(@pos, 0.0, 3.0), level: 50, health: 50_000_000)
    :ok = Instance.update_creature(zone, creature, &Map.put(&1, :auto_attack, false))
    view(creature, zone_state(zone).player_info[player].connection)
    Instance.set_target(zone, player, creature)

    {:ok, zone: zone, player: player, creature: creature}
  end

  describe "a spell's own stealth rows" do
    test "Frenzy grants Stealth Protection once as the opener, and not on the follow-up", ctx do
      enter_stealth(ctx)
      opener = attack(ctx, @frenzy, 3_500)

      refute stealthed?(ctx)
      assert count(opener, @stealth_protection) == 1

      follow_up = attack(ctx, @frenzy, 3_500)
      assert count(follow_up, 39_366) == 1
      assert count(follow_up, @stealth_protection) == 0
    end

    test "Nano Field grants Guard as the opener, and not on the second press", ctx do
      enter_stealth(ctx)
      opener = attack(ctx, @nano_field, 1_000)

      refute stealthed?(ctx)
      assert count(opener, @guard) == 1

      second = attack(ctx, {:spell4, 39_188}, 1_000)
      assert count(second, 39_188) == 1
      assert count(second, @guard) == 0
    end

    test "Neutralize lands its stealth damage row as the opener, instead of the normal one",
         ctx do
      enter_stealth(ctx)
      rows = effect_rows(attack(ctx, @neutralize, 1_200))

      refute stealthed?(ctx)
      assert @neutralize_stealth in rows
      refute @neutralize_normal in rows
    end

    test "ordinary casts get none of them", ctx do
      assert count(attack(ctx, @frenzy, 3_500), @stealth_protection) == 0
      assert count(attack(ctx, @nano_field, 1_000), @guard) == 0

      rows = effect_rows(attack(ctx, @neutralize, 1_200))
      assert @neutralize_normal in rows
      refute @neutralize_stealth in rows
    end
  end

  # The target faces the player, so the rows for an attack from behind it (5734) never apply.
  describe "the damage of an attack on a target's front" do
    setup ctx do
      face(ctx, :math.pi())
    end

    test "Impale casts its stronger damage spell as the opener only", ctx do
      assert impale(ctx) == [@impale_normal]

      enter_stealth(ctx)
      assert impale(ctx) == [@impale_strong]
      refute stealthed?(ctx)

      assert impale(ctx) == [@impale_normal]
    end

    test "an ordinary Impale from behind casts the stronger one without stealth", ctx do
      face(ctx, 0.0)
      assert impale(ctx) == [@impale_strong]
    end

    test "Shred (Tier 5) lands its armor-piercing row as the opener, and not on its second hit",
         ctx do
      enter_stealth(ctx)
      assert damage_rows(ctx, @shred_t5, @shred_rows, 1_500) == [@shred_stealth]
      refute stealthed?(ctx)

      # The next press within 4 s casts the second hit, 59240 and its damage spell 59256.
      assert damage_rows(ctx, @shred_t5, @shred_rows, 1_500) == [@shred_second_normal]
    end

    test "an ordinary Shred lands its normal row", ctx do
      assert damage_rows(ctx, @shred_t5, @shred_rows, 1_500) == [@shred_normal]
    end

    test "Ruin, which keeps stealth, leaves the stealth for the attack that breaks it", ctx do
      enter_stealth(ctx)
      assert damage_rows(ctx, @ruin, @ruin_rows, 1_500) == [@ruin_stealth]
      assert stealthed?(ctx)

      assert impale(ctx) == [@impale_strong]
      refute stealthed?(ctx)
    end
  end

  describe "Blood Rush" do
    setup ctx do
      {world_id, instance} = ctx.zone

      send(
        GenServer.whereis(Instance.via_tuple(world_id, instance)),
        {:spec_auras, ctx.player, [], [@blood_rush]}
      )

      eventually(fn -> aura?(ctx, @blood_rush) end, 5_000, "Blood Rush never landed")
      :ok
    end

    # The follow-up of Shred is its second hit, 38766.
    for {name, spell, next} <- [{"Shred", 38_765, 38_766}, {"Impale", 38_779, 38_779}] do
      test "#{name} from stealth grants its Empower, and the follow-up does not", ctx do
        enter_stealth(ctx)
        eventually(fn -> aura?(ctx, @blood_rush_flag) end, 3_000, "no Blood Rush flag")

        opener = attack(ctx, {:spell4, unquote(spell)}, 1_500)

        refute stealthed?(ctx)
        refute aura?(ctx, @blood_rush_flag)
        assert count(opener, @blood_rush_empower) == 1
        assert aura?(ctx, @blood_rush_empower)

        follow_up = attack(ctx, {:spell4, unquote(spell)}, 1_500)
        assert count(follow_up, unquote(next)) == 1
        assert count(follow_up, @blood_rush_empower) == 0
      end
    end

    test "a channel from stealth grants it once, not again on its later pulses", ctx do
      enter_stealth(ctx)
      eventually(fn -> aura?(ctx, @blood_rush_flag) end, 3_000, "no Blood Rush flag")

      # Its pulses last 2.5 s, past the proc's one-second window.
      assert count(attack(ctx, @frenzy, 3_500), @blood_rush_empower) == 1
    end

    test "an ordinary attack, or one after stealth was cancelled, does not grant it", ctx do
      ordinary = attack(ctx, @shred, 1_500)
      assert count(ordinary, 38_765) == 1
      assert count(ordinary, @blood_rush_empower) == 0

      enter_stealth(ctx)
      eventually(fn -> aura?(ctx, @blood_rush_flag) end, 3_000, "no Blood Rush flag")
      cast(ctx.zone, ctx.player, {:spell4, @stealth_cancel})
      eventually(fn -> not stealthed?(ctx) end, 3_000, "stealth never cancelled")

      late = attack(ctx, @impale, 1_500)
      assert count(late, 38_779) == 1
      assert count(late, @blood_rush_empower) == 0
    end
  end

  defp enter_stealth(ctx) do
    cast(ctx.zone, ctx.player, {:spell4, @stealth_on})
    eventually(fn -> stealthed?(ctx) end, 3_000, "stealth never applied")
  end

  defp stealthed?(ctx), do: PlayerAuras.stealthed?(info(ctx))

  defp aura?(ctx, spell4_id),
    do: Enum.any?(Map.get(info(ctx), :auras) || %{}, fn {_, a} -> a.spell4_id == spell4_id end)

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]

  # Cast at the creature with full Suit Power: the packets of the next `ms`.
  defp attack(ctx, spell, ms) do
    Instance.change_vital(ctx.zone, ctx.player, @suit_power, 100)
    flush_sent()
    cast(ctx.zone, ctx.player, spell, ctx.creature)
    collect(ms, @id)
  end

  # Turn the target: at yaw 0 its back is to the player, at pi its front.
  defp face(ctx, yaw) do
    Instance.update_creature(
      ctx.zone,
      ctx.creature,
      &put_in(&1, [:entity, Access.key(:rotation)], {yaw, 0.0, 0.0})
    )
  end

  # The damage spells one Impale casts.
  defp impale(ctx) do
    packets = attack(ctx, @impale, 1_500)

    for id <- [@impale_normal, @impale_strong], _ <- 1..count(packets, id)//1, do: id
  end

  # Which of `rows` one attack lands within `ms`.
  defp damage_rows(ctx, spell, rows, ms) do
    landed = effect_rows(attack(ctx, spell, ms))
    landed |> Enum.filter(&(&1 in rows)) |> Enum.uniq()
  end

  # How many casts of `spell4_id` the player started.
  defp count(packets, spell4_id) do
    Enum.count(packets, fn
      {:server_spell_start, data} -> SpellPacketDecode.start(data).spell4_id == spell4_id
      _ -> false
    end)
  end

  defp effect_rows(packets) do
    for {:server_spell_go, data} <- packets,
        target <- SpellPacketDecode.go(data).targets,
        effect <- target.effects,
        do: effect.spell4_effect_id
  end
end
