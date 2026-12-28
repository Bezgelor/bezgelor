defmodule BezgelorWorld.Combat.BotOwnerSideTest do
  @moduledoc """
  Between two players' sides a pet counts as its owner (`Zone.Pets.with_owner_side/2`): it can be hurt and
  controlled only by those who may hurt its owner, a duel opponent or the other team of a running match, and it
  can hurt only those its owner may. A creature hurts an Engineer's bot as before (GitHub #2451).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.{AuraEffects, Caster}
  alias BezgelorWorld.Zone.{Duels, Instance}

  @pos {1000.0, 10.0, 1000.0}
  @bruiserbot 27_082
  # Warrior, Plasma Blast: damage and a 5 s Taunt on every foe of a lane 5 m wide.
  @plasma_blast 18_569
  @taunt 13
  @health 100_000
  @dominion 166
  @exile 167

  setup do
    {zone, world_id} = start_zone()
    engineer = enter(zone, 1, 2, @pos)
    %{zone: zone, world_id: world_id, engineer: engineer, bot: summon(zone, engineer)}
  end

  defp enter(zone, id, class, position, faction \\ @dominion) do
    enter_player(zone, id,
      class: class,
      position: position,
      level: 50,
      health: @health,
      faction: faction,
      report: false
    )
  end

  # The owner's bot, which never deflects (33, 101), so that one hit is enough to see.
  defp summon(zone, owner) do
    cast(zone, owner, @bruiserbot, owner)

    bot =
      eventually(fn ->
        case Map.keys(zone_state(zone).player_info[owner][:pets] || %{}) do
          [bot] -> bot
          _ -> nil
        end
      end)

    :ok =
      Instance.update_creature(zone, bot, fn c ->
        properties = Map.merge(Map.get(c.entity, :properties) || %{}, %{33 => 0.0, 101 => 0.0})
        %{c | entity: Map.put(c.entity, :properties, properties)}
      end)

    bot
  end

  # Behind the bot (2 m behind the Engineer), looking at it and at the Engineer.
  defp behind_the_bot, do: ahead(@pos, 0.0, -6.0)

  # A creature the Warrior may fight, in the same lane as the bot: it shows that the blast went off.
  defp bystander(world_id, zone, faction) do
    guid = spawn_creature(world_id, ahead(@pos, 0.0, -3.0), level: 50, health: 1_000_000_000, faction: faction)
    :ok = Instance.update_creature(zone, guid, &Map.put(&1, :script_flags, %{passive: true}))
    guid
  end

  defp unit(zone, guid), do: Instance.spell_world(zone_state(zone)).unit.(guid)

  defp may_hurt?(zone, attacker, victim), do: Caster.damageable?(unit(zone, victim), unit(zone, attacker))

  # Does crowd control (a Taunt row) of `attacker` land on `victim`?
  defp may_control?(zone, attacker, victim) do
    [row | _] = for %{effectType: 4, dataBits00: @taunt} = row <- BezgelorData.Store.get_spell4_effects(32_342), do: row
    target = %{unit: unit(zone, victim), flags: 4, effects: []}
    {:ok, spell4} = BezgelorData.Store.get(:spells, 32_342)

    AuraEffects.apply(row, 1, target, 0, spell4, unit(zone, attacker), {[target], [], []}) != {[target], [], []}
  end

  defp taunted?(zone, guid, caster) do
    auras = Map.values(Map.get(creature(zone, guid), :auras, %{}))
    Enum.any?(auras, &(&1[:cc_state] == @taunt and &1.caster_guid == caster))
  end

  defp hurt?(zone, guid) do
    entity = creature(zone, guid).entity
    entity.health < entity.max_health
  end

  defp blast_spares_the_bot(zone, warrior, bot, npc) do
    cast(zone, warrior, @plasma_blast, npc)
    eventually(fn -> taunted?(zone, npc, warrior) and hurt?(zone, npc) end, 5_000, "the blast did not go off")
    Process.sleep(300)
    refute hurt?(zone, bot), "the blast hurt the bot"
    refute taunted?(zone, bot, warrior), "the blast taunted the bot"
  end

  defp blast_hits_the_bot(zone, warrior, bot) do
    cast(zone, warrior, @plasma_blast, bot)
    eventually(fn -> hurt?(zone, bot) end, 5_000, "the blast did not hurt the bot")
    eventually(fn -> taunted?(zone, bot, warrior) end, 5_000, "the blast did not taunt the bot")
  end

  # `sides`: {a side's units, the other side's units}. Does everyone of one hurt and control everyone of the other?
  defp assert_foes(zone, {ours, theirs}, foes?) do
    for a <- ours, b <- theirs, {attacker, victim} <- [{a, b}, {b, a}] do
      assert may_hurt?(zone, attacker, victim) == foes?, "#{attacker} hurting #{victim}: not #{foes?}"
      assert may_control?(zone, attacker, victim) == foes?, "#{attacker} controlling #{victim}: not #{foes?}"
    end
  end

  defp start_duel({world_id, instance} = zone, challenger, opponent) do
    Instance.set_target(zone, challenger, opponent)
    Instance.duel(zone, challenger, :initiate)
    Instance.duel(zone, opponent, :accept)
    duel = eventually(fn -> Duels.duel_of(zone_state(zone).duels, challenger) end)
    # (the countdown is 5 s; it ends now)
    send(GenServer.whereis(Instance.via_tuple(world_id, instance)), {:duel_timer, duel.id, :countdown})
    eventually(fn -> zone_state(zone).player_info[challenger][:duel_opponent] == opponent end)
  end

  defp set_up_match(zone, teams) do
    Instance.pvp(
      zone,
      {:setup,
       %{
         match_id: 61,
         map_id: 27,
         world_id: 797,
         teams: teams,
         names: Map.new(teams, fn {id, _team} -> {id, "Fighter#{id}"} end),
         prep_ms: 60_000,
         match_ms: 60_000,
         wave_ms: 30_000
       }}
    )
  end

  describe "in the open world" do
    test "a player of the other faction hurts and controls no bot, and the bot does neither to it", ctx do
      warrior = enter(ctx.zone, 2, 1, behind_the_bot(), @exile)
      # (170 is the Dominion's own, a foe of the Exile only)
      npc = bystander(ctx.world_id, ctx.zone, 170)

      assert_foes(ctx.zone, {[ctx.engineer, ctx.bot], [warrior]}, false)
      blast_spares_the_bot(ctx.zone, warrior, ctx.bot, npc)
    end

    test "two bots of the two factions are no foes of each other", ctx do
      other = enter(ctx.zone, 2, 2, behind_the_bot(), @exile)
      other_bot = summon(ctx.zone, other)

      assert_foes(ctx.zone, {[ctx.engineer, ctx.bot], [other, other_bot]}, false)
    end

    test "a creature still hurts the bot, and the bot the creature", ctx do
      npc = bystander(ctx.world_id, ctx.zone, 171)
      assert_foes(ctx.zone, {[ctx.engineer, ctx.bot], [npc]}, true)
    end
  end

  describe "in a duel" do
    test "the opponent hurts and controls the bot, and the two bots fight for their owners", ctx do
      warrior = enter(ctx.zone, 2, 1, behind_the_bot())
      start_duel(ctx.zone, ctx.engineer, warrior)

      assert_foes(ctx.zone, {[ctx.engineer, ctx.bot], [warrior]}, true)
      blast_hits_the_bot(ctx.zone, warrior, ctx.bot)
    end

    test "the opponent's bot is a foe of the bot and of its owner", ctx do
      other = enter(ctx.zone, 2, 2, behind_the_bot())
      other_bot = summon(ctx.zone, other)
      assert_foes(ctx.zone, {[ctx.engineer, ctx.bot], [other, other_bot]}, false)

      start_duel(ctx.zone, ctx.engineer, other)
      assert_foes(ctx.zone, {[ctx.engineer, ctx.bot], [other, other_bot]}, true)
    end

    test "a third player still hurts neither the duellist nor the bot", ctx do
      opponent = enter(ctx.zone, 2, 1, ahead(@pos, 0.0, 6.0))
      third = enter(ctx.zone, 3, 1, behind_the_bot())
      npc = bystander(ctx.world_id, ctx.zone, 171)
      start_duel(ctx.zone, ctx.engineer, opponent)

      assert_foes(ctx.zone, {[ctx.engineer, ctx.bot], [third]}, false)
      blast_spares_the_bot(ctx.zone, third, ctx.bot, npc)
    end
  end

  describe "in a match" do
    test "the other team hurts and controls the bot while the match runs, a teammate of the other faction never", ctx do
      warrior = enter(ctx.zone, 2, 1, behind_the_bot())
      mate = enter(ctx.zone, 3, 1, ahead(@pos, 0.0, 6.0), @exile)
      set_up_match(ctx.zone, %{1 => 0, 2 => 1, 3 => 0})

      Instance.pvp(ctx.zone, {:state, :preparation})
      assert_foes(ctx.zone, {[ctx.engineer, ctx.bot], [warrior, mate]}, false)

      Instance.pvp(ctx.zone, {:state, :in_progress})
      assert_foes(ctx.zone, {[ctx.engineer, ctx.bot], [warrior]}, true)
      assert_foes(ctx.zone, {[ctx.engineer, ctx.bot], [mate]}, false)

      # (the match may have moved its members)
      move(ctx.zone, warrior, beside(ctx.zone, ctx.bot))
      blast_hits_the_bot(ctx.zone, warrior, ctx.bot)
    end

    test "a bot summoned in a match has its owner's team faction", ctx do
      other = enter(ctx.zone, 2, 2, behind_the_bot())
      set_up_match(ctx.zone, %{1 => 0, 2 => 1})
      team = BezgelorWorld.Pvp.Rules.team_faction(1)
      eventually(fn -> zone_state(ctx.zone).player_info[other][:pvp_team] == 1 end)

      assert %{faction1: ^team, faction2: ^team} = creature(ctx.zone, summon(ctx.zone, other)).spawn_def
    end
  end

  # 4 m behind the bot, looking at it (yaw 0).
  defp beside(zone, guid), do: ahead(creature(zone, guid).entity.position, 0.0, -4.0)
end
