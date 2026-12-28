defmodule BezgelorWorld.Combat.PlayerTetherAnchorTest do
  @moduledoc """
  The Warrior's Tether Bolt (Spell4Base 32720) holds its foe to a Tether Anchor that has health and
  can be destroyed (`BezgelorWorld.Zone.TetherAnchors`).

  Client data: the Tether rows of tiers 1 to 4 (49557, 49784 to 49786) name CCStateAdditionalData 79,
  which names no unit: the anchor is the client's default, GameFormula 646's "Tether Anchor" (Creature2
  33916). Those of tiers 5 to 9 (49787 to 49791) name row 127, whose unit is Creature2 50698, "Warrior -
  Tether Anchor - Tier 4": the same unit at a higher difficulty, so with more health (text 518465,
  "Tether health increased"). The server placed neither: the foe was held to the Warrior's own position.
  """
  use BezgelorDb.DataCase

  import Bezgelor.Events.TestHelpers, only: [subscribe: 1]
  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Spell.{Caster, Tether, Unit}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Duels, Instance, Pets, PvpHooks, TetherAnchors}

  @tier_1 49_557
  @tier_5 49_787
  @tier_9 49_791
  @anchor 33_916
  @anchor_t4 50_698
  @cc_tether 20
  @base_health 7

  @pos {1000.0, 10.0, 1000.0}

  setup do
    previous_view = Application.get_env(:bezgelor_world, :player_view)
    Application.put_env(:bezgelor_world, :player_view, range: 0.0)

    on_exit(fn ->
      if previous_view,
        do: Application.put_env(:bezgelor_world, :player_view, previous_view),
        else: Application.delete_env(:bezgelor_world, :player_view)
    end)

    packet_log(false)
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp now, do: System.monotonic_time(:millisecond)
  defp via({world_id, instance}), do: Instance.via_tuple(world_id, instance)

  defp foe(ctx, distance \\ 4.0),
    do: spawn_creature(ctx.world_id, ahead(@pos, 0.0, distance), health: 50_000_000, level: 50)

  defp warrior(ctx), do: enter_player(ctx.zone, 1, position: @pos, health: 1_000_000, level: 50)

  defp tether_auras(zone, unit) do
    state = zone_state(zone)
    holder = state.player_info[unit] || state.zone_creatures.creatures[unit] || %{}

    for {_, a} <- Map.get(holder, :auras) || %{},
        a[:cc_state] == @cc_tether,
        not BezgelorWorld.Spell.Auras.expired?(a, now()),
        do: a
  end

  defp anchors(zone, ids \\ [@anchor, @anchor_t4]) do
    for {guid, c} <- zone_state(zone).zone_creatures.creatures,
        c.entity.creature_id in ids,
        do: guid
  end

  # The Warrior shoots `spell` at a foe; returns the Warrior, the foe and the Tether on the foe.
  defp bolt(ctx, spell) do
    warrior = warrior(ctx)
    foe = foe(ctx)
    cast(ctx.zone, warrior, {:spell4, spell}, foe)
    eventually(fn -> tether_auras(ctx.zone, foe) != [] end, 5_000, "the foe was never tethered")
    [aura] = tether_auras(ctx.zone, foe)
    {warrior, foe, aura}
  end

  defp freed(ctx, foe) do
    eventually(
      fn -> tether_auras(ctx.zone, foe) == [] end,
      3_000,
      "the tether outlived its anchor"
    )

    eventually(fn -> anchors(ctx.zone) == [] end, 3_000, "the anchor outlived its tether")
    assert TetherAnchors.anchors(zone_state(ctx.zone)) == %{}
  end

  # A duel between the two, past its countdown.
  defp duel(ctx, a, b) do
    Instance.set_target(ctx.zone, a, b)
    Instance.duel(ctx.zone, a, :initiate)
    Instance.duel(ctx.zone, b, :accept)
    duel = eventually(fn -> Duels.duel_of(zone_state(ctx.zone).duels, a) end)
    send(GenServer.whereis(via(ctx.zone)), {:duel_timer, duel.id, :countdown})

    eventually(
      fn -> zone_state(ctx.zone).player_info[a][:duel_opponent] == b end,
      3_000,
      "the duel never started"
    )
  end

  # The loot lying in the zone.
  defp drops(ctx), do: Instance.loot_list(GenServer.whereis(via(ctx.zone))).drops

  # A unit as the zone's spells see it.
  defp unit(ctx, guid) do
    state = zone_state(ctx.zone)

    state.zone_creatures.creatures[guid]
    |> Unit.from_creature()
    |> Pets.with_owner_side(state.player_info)
  end

  test "the data: tiers 1 to 4 name no anchor unit (the client's default), tiers 5 to 9 the Tier 4 anchor" do
    for spell <- [@tier_1, 49_784, 49_785, 49_786], do: assert(Tether.anchor_creature(spell) == 0)
    for spell <- @tier_5..@tier_9, do: assert(Tether.anchor_creature(spell) == @anchor_t4)
    assert {:ok, %{dataint0: @anchor}} = Store.get_game_formula(646)

    # The two are one unit but for the difficulty.
    {:ok, plain} = Store.get_creature_full(@anchor)
    {:ok, tier4} = Store.get_creature_full(@anchor_t4)

    for field <- [
          :unitRaceId,
          :creature2ArcheTypeId,
          :creature2TierId,
          :creature2DisplayGroupId,
          :factionId,
          :flags
        ],
        do: assert({field, Map.fetch!(plain, field)} == {field, Map.fetch!(tier4, field)})

    assert {plain.creature2DifficultyId, tier4.creature2DifficultyId} == {3, 5}
  end

  for {name, spell, creature_id} <- [{"base", @tier_1, @anchor}, {"Tier 4", @tier_5, @anchor_t4}] do
    test "#{name} Tether Bolt places its anchor on the foe, with that unit's health at the Warrior's level",
         ctx do
      {warrior, foe, aura} = bolt(ctx, unquote(spell))

      assert [anchor] = anchors(ctx.zone), "no Tether Anchor stands in the zone"
      assert %{anchor_id: ^anchor, length: 5.0, anchor_position: at} = aura.tether
      refute anchor == warrior

      placed = creature(ctx.zone, anchor)
      assert placed.entity.creature_id == unquote(creature_id)
      # Where the bolt landed: on the foe, not on the Warrior.
      assert placed.entity.position == at
      assert_in_delta elem(at, 0), elem(ahead(@pos, 0.0, 4.0), 0), 0.5
      assert_in_delta elem(at, 2), elem(ahead(@pos, 0.0, 4.0), 2), 0.5
      refute at == @pos

      assert placed.entity.level == 50
      health = CreatureProperties.property(unquote(creature_id), 50, @base_health)
      assert_in_delta placed.entity.health, health, 1.0
      assert placed.entity.max_health == placed.entity.health
      assert %{passive: true, stationary: true} = placed.script_flags
      assert [%{tether: %{anchor_id: ^anchor}}] = tether_auras(ctx.zone, foe)
    end
  end

  test "the Tier 4 anchor has more health than the base one, by their difficulties" do
    base = CreatureProperties.property(@anchor, 50, @base_health)
    tier4 = CreatureProperties.property(@anchor_t4, 50, @base_health)
    assert_in_delta tier4 / base, 0.9627 / 0.6483, 0.01
  end

  for {name, spell} <- [{"base", @tier_1}, {"Tier 4", @tier_5}] do
    test "destroying the #{name} anchor frees the foe", ctx do
      {_warrior, foe, _aura} = bolt(ctx, unquote(spell))
      assert [anchor] = anchors(ctx.zone), "no Tether Anchor stands in the zone"
      health = creature(ctx.zone, anchor).entity.health

      # Hurt, it still holds.
      Instance.damage_creature(ctx.zone, anchor, foe, health - 1)
      Process.sleep(400)
      assert [_] = tether_auras(ctx.zone, foe)
      assert anchors(ctx.zone) == [anchor]

      Instance.damage_creature(ctx.zone, anchor, foe, 1)
      freed(ctx, foe)
    end
  end

  test "the tether running out takes the anchor away", ctx do
    {_warrior, foe, aura} = bolt(ctx, @tier_1)
    assert [_] = anchors(ctx.zone), "no Tether Anchor stands in the zone"
    assert aura.duration == 7_000

    # Its 7 s are up.
    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(state.zone_creatures.creatures[foe].auras, fn auras ->
        Map.new(auras, fn {k, a} ->
          {k, if(a[:cc_state] == @cc_tether, do: %{a | expires_at: now() - 1}, else: a)}
        end)
      end)
    end)

    freed(ctx, foe)
  end

  test "the foe's death takes the anchor away", ctx do
    {warrior, foe, _aura} = bolt(ctx, @tier_1)
    assert [_] = anchors(ctx.zone), "no Tether Anchor stands in the zone"
    Instance.damage_creature(ctx.zone, foe, warrior, 100_000_000)
    freed(ctx, foe)
  end

  test "the Warrior leaving the zone ends the tether and takes the anchor away", ctx do
    {warrior, foe, _aura} = bolt(ctx, @tier_1)
    assert [_] = anchors(ctx.zone), "no Tether Anchor stands in the zone"
    {:ok, _} = Instance.leave(ctx.zone, warrior)
    freed(ctx, foe)
  end

  test "the Warrior out of combat keeps the tether: only a creature's ends with its fight", ctx do
    {_warrior, foe, _aura} = bolt(ctx, @tier_1)

    Instance.update_creature(
      ctx.zone,
      foe,
      &%{&1 | ai: %{&1.ai | state: :idle, threat_table: %{}}}
    )

    Process.sleep(600)
    assert [_] = tether_auras(ctx.zone, foe)
    assert [_] = anchors(ctx.zone), "the anchor went before its time"
  end

  test "a second bolt on the same foe takes the first anchor's place", ctx do
    {_warrior, foe, _aura} = bolt(ctx, @tier_1)
    [first] = anchors(ctx.zone)

    other = enter_player(ctx.zone, 2, position: @pos, health: 1_000_000, level: 50)
    cast(ctx.zone, other, {:spell4, @tier_5}, foe)
    eventually(fn -> anchors(ctx.zone) not in [[], [first]] end, 5_000, "no second anchor")
    Process.sleep(300)

    assert [second] = anchors(ctx.zone)
    assert creature(ctx.zone, second).entity.creature_id == @anchor_t4
    assert [%{tether: %{anchor_id: ^second}}] = tether_auras(ctx.zone, foe)
  end

  test "a foe that takes no crowd control is not held, and no anchor stays behind", ctx do
    warrior = warrior(ctx)
    immune = foe(ctx)

    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(state.zone_creatures.creatures[immune], fn c ->
        Map.update(c, :script_flags, %{cc_immune: true}, &Map.put(&1 || %{}, :cc_immune, true))
      end)
    end)

    cast(ctx.zone, warrior, {:spell4, @tier_1}, immune)

    # (the bolt lands within this: the tests above see its Tether well before)
    for _ <- 1..15 do
      Process.sleep(100)
      assert tether_auras(ctx.zone, immune) == []
    end

    assert anchors(ctx.zone) == []
    assert TetherAnchors.anchors(zone_state(ctx.zone)) == %{}

    # The same bolt holds a foe without that immunity: one that stands nearer, for the bolt takes one unit, the closest.
    # A second Warrior casts it: the first one's is on its cooldown.
    other = foe(ctx, 2.0)
    second = enter_player(ctx.zone, 2, position: @pos, health: 1_000_000, level: 50)
    cast(ctx.zone, second, {:spell4, @tier_1}, other)
    eventually(fn -> tether_auras(ctx.zone, other) != [] end, 5_000, "the other foe was never tethered")
  end

  test "Tier 8 holds two foes, each to its own anchor", ctx do
    warrior = warrior(ctx)
    foes = [foe(ctx, 4.0), foe(ctx, 5.0)]
    cast(ctx.zone, warrior, {:spell4, @tier_9}, hd(foes))

    eventually(
      fn -> Enum.all?(foes, &(tether_auras(ctx.zone, &1) != [])) end,
      5_000,
      "not both foes tethered"
    )

    held = for foe <- foes, [aura] = tether_auras(ctx.zone, foe), do: aura.tether.anchor_id
    assert Enum.sort(held) == Enum.sort(anchors(ctx.zone, [@anchor_t4]))
    assert length(Enum.uniq(held)) == 2
  end

  test "the Warrior and other players at peace with them can't hurt the anchor; a creature foe can",
       ctx do
    {warrior, foe, _aura} = bolt(ctx, @tier_1)
    assert [anchor] = anchors(ctx.zone), "no Tether Anchor stands in the zone"
    victim = unit(ctx, anchor)

    refute Caster.damageable?(victim, %{type: :player, guid: warrior, faction: 166})
    refute Caster.damageable?(victim, %{type: :player, guid: 2, faction: 166})
    assert Caster.damageable?(victim, unit(ctx, foe))
  end

  test "a duel opponent is held to the anchor, is told so, and can destroy it", ctx do
    warrior = warrior(ctx)

    rival =
      enter_player(ctx.zone, 2,
        class: 5,
        position: ahead(@pos, 0.0, 4.0),
        health: 1_000_000,
        level: 50
      )

    duel(ctx, warrior, rival)

    flush_sent()
    cast(ctx.zone, warrior, {:spell4, @tier_1}, rival)

    eventually(
      fn -> tether_auras(ctx.zone, rival) != [] end,
      5_000,
      "the rival was never tethered"
    )

    assert [anchor] = anchors(ctx.zone), "no Tether Anchor stands in the zone"
    assert [%{tether: %{anchor_id: ^anchor}}] = tether_auras(ctx.zone, rival)

    # The rival's client has the unit before it is told it is held to it.
    sent = collect(300, 2)
    created = Enum.find_index(sent, &(elem(&1, 0) == :server_entity_create))

    told =
      Enum.find_index(
        sent,
        &match?({:server_entity_cc_tether_unit, <<^anchor::little-32, _::bits>>}, &1)
      )

    assert created != nil and told != nil and created < told

    victim = unit(ctx, anchor)
    assert Caster.damageable?(victim, %{type: :player, guid: rival, faction: 166})

    refute Caster.damageable?(victim, %{
             type: :player,
             guid: warrior,
             faction: 166,
             duel_opponent: rival
           })

    # A hit that travels (Stalker, Razor Disk) asks for the duel again as it lands (`Zone.DuelHooks.health_after_hit/4`).
    # The rival has stepped 3 m away from it, inside its circle, and looks at it.
    whole = creature(ctx.zone, anchor).entity.health
    move(ctx.zone, rival, ahead(@pos, 0.0, 1.0))
    cast(ctx.zone, rival, {:spell4, 39_269}, anchor)

    eventually(
      fn ->
        c = creature(ctx.zone, anchor)
        c == nil or c.entity.health < whole
      end,
      3_000,
      "the rival's travelling hit took nothing from the anchor"
    )

    Instance.damage_creature(ctx.zone, anchor, rival, 100_000_000)
    freed(ctx, rival)
  end

  describe "the reward for destroying an anchor" do
    # A kill below level 50 pays experience, and every standard or elite one here drops an item with its credits.
    setup do
      previous = Application.get_env(:bezgelor_world, :loot)
      tier = %{junk: 1.0, junk_max: 1, material: 0.0, sign: 0.0, gear: [], gear_rolls: 0}
      Application.put_env(:bezgelor_world, :loot, %{tiers: %{standard: tier, elite: tier}})

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_world, :loot, previous),
          else: Application.delete_env(:bezgelor_world, :loot)
      end)

      subscribe([:combat_kill, :combat_damage_dealt])
      :ok
    end

    # What killing `unit` paid player `id`.
    defp paid(ctx, unit, killer, id) do
      creature_id = creature(ctx.zone, unit).entity.creature_id
      flush_sent()
      {:ok, :killed, _} = Instance.damage_creature(ctx.zone, unit, killer, 2_000_000_000)
      sent = for {opcode, _} <- collect(500, id), do: opcode

      kill? =
        receive do
          {:event, :combat_kill, %{creature_id: ^creature_id}} -> true
        after
          0 -> false
        end

      damage? =
        receive do
          {:event, :combat_damage_dealt, %{target_id: ^creature_id}} -> true
        after
          0 -> false
        end

      %{
        damage: damage?,
        experience: :server_experience_gained in sent,
        loot: Enum.any?(drops(ctx), &(&1.owner == unit)),
        kill: kill?,
        tag: :server_unit_tag_owner in sent
      }
    end

    @nothing %{damage: false, experience: false, loot: false, kill: false, tag: false}

    for {name, spell, creature_id} <- [
          {"base", @tier_1, @anchor},
          {"Tier 4", @tier_5, @anchor_t4}
        ] do
      test "a duel opponent below level 50 gets nothing for the #{name} anchor", ctx do
        warrior = enter_player(ctx.zone, 1, position: @pos, health: 1_000_000, level: 10)
        at = ahead(@pos, 0.0, 4.0)
        rival = enter_player(ctx.zone, 2, position: at, health: 1_000_000, level: 10)

        duel(ctx, warrior, rival)

        cast(ctx.zone, warrior, {:spell4, unquote(spell)}, rival)

        eventually(
          fn -> tether_auras(ctx.zone, rival) != [] end,
          5_000,
          "the rival was never tethered"
        )

        assert [anchor] = anchors(ctx.zone, [unquote(creature_id)])
        assert paid(ctx, anchor, rival, 2) == @nothing
        freed(ctx, rival)

        # The same unit that is no player's anchor pays as any creature does.
        other = spawn_creature(ctx.world_id, at, creature_id: unquote(creature_id), level: 10)
        assert %{damage: true, experience: true, loot: true, kill: true} = paid(ctx, other, rival, 2)
      end
    end
  end

  describe "in a match" do
    # Stalker, Razor Disk: a missile whose hit is settled when it lands (a Stalker's always is, on a
    # creature too: `PersonalSpellModifiers.live_npc_hit?/3`). Warrior, Kick: a hit with no missile.
    @razor_disk {:spell4, 39_269}
    @kick 38_017
    # UnitProperty2 PvPOffensePctOffset (`Pvp.Combat`): 9.0 makes a hit on the other team 10 times as hard.
    @pvp_offense_offset 166
    @anchor_health 1_000_000_000

    # The Warrior (1, Red) holds a rival (2, Blue) to an anchor that outlasts the test and has the health to be
    # measured. Red also has a mate (3); Blue two Stalkers (4, 5) and two Warriors (6, 7), the second of each
    # with the PvP offense.
    setup ctx do
      teams = %{1 => 0, 2 => 1, 3 => 0, 4 => 1, 5 => 1, 6 => 1, 7 => 1}

      [warrior, rival, mate | attackers] =
        for id <- 1..7 do
          class = if id in [4, 5], do: 5, else: 1
          enter_player(ctx.zone, id, class: class, position: @pos, health: 1_000_000, level: 50)
        end

      Instance.pvp(
        ctx.zone,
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

      Instance.pvp(ctx.zone, {:state, :in_progress})

      # (the match may have moved its members)
      move(ctx.zone, warrior, @pos)
      move(ctx.zone, rival, ahead(@pos, 0.0, 4.0))

      for attacker <- attackers, do: move(ctx.zone, attacker, ahead(@pos, 0.0, -11.0))

      cast(ctx.zone, warrior, {:spell4, @tier_1}, rival)

      eventually(
        fn -> tether_auras(ctx.zone, rival) != [] end,
        5_000,
        "the rival was never tethered"
      )

      :sys.replace_state(via(ctx.zone), fn state ->
        update_in(state.player_info[rival].auras, fn auras ->
          Map.new(auras, fn {k, a} ->
            {k, if(a[:cc_state] == @cc_tether, do: %{a | expires_at: now() + 60_000}, else: a)}
          end)
        end)
      end)

      assert [anchor] = anchors(ctx.zone), "no Tether Anchor stands in the zone"

      # It neither deflects nor glances.
      luck = %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0}

      :ok =
        Instance.update_creature(ctx.zone, anchor, fn c ->
          entity = %{c.entity | health: @anchor_health, max_health: @anchor_health}
          properties = Map.merge(Map.get(entity, :properties) || %{}, luck)
          %{c | entity: Map.put(entity, :properties, properties)}
        end)

      # Now the attackers take their places: the Stalkers throw from 15 m, the Warriors kick from 2 m.
      for {attacker, offset, away} <-
            Enum.zip([attackers, [0.0, 9.0, 0.0, 9.0], [-11.0, -11.0, 2.0, 2.0]]) do
        # (154: no Multi-Hit; 34 and 102: no critical hit, which is the attacker's to roll)
        properties = %{154 => 0.0, 34 => 0.0, 102 => 0.0, @pvp_offense_offset => offset}
        :ok = Instance.update_entity(ctx.zone, attacker, &Map.put(&1, :properties, properties))
        move(ctx.zone, attacker, ahead(@pos, 0.0, away))
      end

      {:ok, warrior: warrior, mate: mate, rival: rival, attackers: attackers, anchor: anchor}
    end

    defp anchor_health(ctx), do: creature(ctx.zone, ctx.anchor).entity.health

    # What `attacker`'s `spell` takes off the anchor, and whether it was settled as it landed (its result is
    # announced then).
    defp hit(ctx, attacker, spell) do
      before = anchor_health(ctx)
      flush_sent()
      cast(ctx.zone, attacker, spell, ctx.anchor)

      eventually(
        fn -> anchor_health(ctx) < before end,
        5_000,
        "#{inspect(spell)} did not hurt the anchor"
      )

      missile? =
        Enum.any?(collect(300, 4), fn {opcode, data} ->
          opcode == :server_spell_effect_result_announce and
            SpellPacketDecode.effect_result_announce(data).target_id == ctx.anchor
        end)

      {before - anchor_health(ctx), missile?}
    end

    test "the other team can hurt the anchor while the match runs, a teammate and the Warrior can't",
         ctx do
      hurts? = fn attacker ->
        unit = Instance.spell_world(zone_state(ctx.zone)).unit
        Caster.damageable?(unit.(ctx.anchor), unit.(attacker))
      end

      for foe <- [ctx.rival | ctx.attackers],
          do: assert(hurts?.(foe), "#{foe} can't hurt the anchor")

      refute hurts?.(ctx.mate), "a teammate can hurt the anchor"
      refute hurts?.(ctx.warrior), "the Warrior can hurt their own anchor"

      Instance.pvp(ctx.zone, {:state, :preparation})
      refute hurts?.(ctx.rival), "the anchor can be hurt outside the match"
    end

    test "the other team gets no loot and no kill for destroying the anchor", ctx do
      subscribe([:combat_kill])
      {:ok, :killed, _} = Instance.damage_creature(ctx.zone, ctx.anchor, ctx.rival, 2_000_000_000)
      freed(ctx, ctx.rival)

      refute_received {:event, :combat_kill, _}
      assert drops(ctx) == []
    end

    test "PvP offense scales a missile's hit on the anchor as it does an instant one", ctx do
      [stalker, strong_stalker, kicker, strong_kicker] = ctx.attackers

      assert {instant, false} = hit(ctx, kicker, @kick)
      assert {strong_instant, false} = hit(ctx, strong_kicker, @kick)
      assert {missile, true} = hit(ctx, stalker, @razor_disk)
      assert {strong_missile, true} = hit(ctx, strong_stalker, @razor_disk)

      # (10 times, give or take the damage roll)
      assert_in_delta strong_instant / instant,
                      10.0,
                      4.0,
                      "the instant hit was not scaled: #{instant}, #{strong_instant}"

      assert_in_delta strong_missile / missile,
                      10.0,
                      4.0,
                      "the missile's hit was not scaled: #{missile}, #{strong_missile}"
    end

    test "a truce stops a missile on its way to the anchor", ctx do
      stalker = hd(ctx.attackers)

      in_flight? = fn state ->
        casts = Map.values(state.player_info[stalker].caster.finishing)
        Enum.any?(casts, &(Map.get(&1, :impact_results, 0) > 0))
      end

      cast(ctx.zone, stalker, @razor_disk, ctx.anchor)

      # The truce comes while the disk is in the air.
      eventually(
        fn ->
          state =
            :sys.replace_state(via(ctx.zone), fn state ->
              if in_flight?.(state), do: PvpHooks.set_truce(state, true), else: state
            end)

          state.pvp.truce
        end,
        3_000,
        "no disk was thrown"
      )

      assert anchor_health(ctx) == @anchor_health, "the disk landed before the truce"
      eventually(fn -> not in_flight?.(zone_state(ctx.zone)) end, 3_000, "the disk never landed")
      assert anchor_health(ctx) == @anchor_health, "the missile hurt the anchor in a truce"
    end
  end

  test "marking: only a player's Tether falls back on the client's default anchor" do
    aura = fn spell -> %{spell4_id: spell, caster_guid: 7, tether: %{anchor_id: 7}} end

    assert %{tether: %{place: @anchor}} = Tether.to_place(aura.(@tier_1), :player)
    assert %{tether: %{place: @anchor_t4}} = Tether.to_place(aura.(@tier_5), :player)

    # A creature's Tether that names no unit stays on the creature, and so does one not to be placed.
    assert Tether.to_place(aura.(@tier_1), true) == aura.(@tier_1)
    assert Tether.to_place(aura.(@tier_5), false) == aura.(@tier_5)

    # A trap's Tether (Tether Mine) stays on the trap; an aura that is no Tether is left alone.
    mine = %{spell4_id: 38_861, caster_guid: 7, tether: %{anchor_id: 42}}
    assert Tether.to_place(mine, :player) == mine

    assert Tether.to_place(%{spell4_id: @tier_1, caster_guid: 7}, :player) == %{
             spell4_id: @tier_1,
             caster_guid: 7
           }
  end
end
