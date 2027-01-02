defmodule BezgelorWorld.Combat.SpellslingerTierPassivesTest do
  @moduledoc """
  The Tier 4 and Tier 8 passives of Arcane Missiles, Rapid Fire and True Shot, in a real zone
  instance. Each is a holder spell with one Proc row that no client row casts
  (`Spell.DesignedLinks.on_start/1`): 77184 and 77186 (Arcane Missiles, a hit), 77240 (Rapid Fire, a
  critical), 77226 (True Shot, a hit). The player saves an action set with the ability at a tier,
  casts it at a creature, and the holder and what it procs show as casts of the player's
  (ServerSpellStart). A Spell4's tier index is one more than the displayed tier: 5 is Tier 4, 9 is
  Tier 8.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Persistence, Wallet}
  alias BezgelorWorld.Spell.{Auras, Caster, DesignedLinks}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @pos {1000.0, 10.0, 1000.0}
  @id 7_701
  @health 50_000_000
  @resources [{6, 1_000}, {8, 100}, {9, 100}, {15, 1_000}, {19, 100}]

  @arcane_missiles 27_736
  @rapid_fire 21_056
  @true_shot 21_650
  @quick_draw 27_638

  # Holders, and what they cast.
  @missiles_t4 77_184
  @missiles_power 77_180
  @missiles_t8 77_186
  @missiles_empower 77_181
  @rapid_t4 77_240
  @rapid_empower 70_316
  @true_t4 77_226
  @true_proc 77_172
  @true_stack 77_171
  @true_power 77_173
  @holders [@missiles_t4, @missiles_t8, @rapid_t4, @true_t4]

  @spell_surge_buff 47_439
  @base_crit_chance 102

  setup tags do
    previous = Application.fetch_env(:bezgelor_world, :ability_store)
    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Persistence.reset(@id)
    Wallet.set_memory(@id, 0)

    on_exit(fn ->
      Persistence.reset(@id)

      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :ability_store, value)
        :error -> Application.delete_env(:bezgelor_world, :ability_store)
      end
    end)

    packet_log()
    {zone, world_id} = start_zone()
    player = enter_player(zone, @id, class: 7, level: 50, position: @pos, health: 1_000_000)

    # The one creature, `@tag distance:` m in front of the player: it deflects nothing.
    position = ahead(@pos, 0.0, Map.get(tags, :distance, 4.0))
    creature = spawn_creature(world_id, position, health: @health, level: 50, luck: false)
    view(creature, zone_state(zone).player_info[player].connection)
    Instance.set_target(zone, player, creature)
    {:ok, zone: zone, player: player, creature: creature}
  end

  describe "Arcane Missiles" do
    test "Tier 4 gives Spell Power on each hit, Tier 8 an Empower too, and neither below its tier",
         ctx do
      equip(ctx, @arcane_missiles, 4)
      started = press(ctx, @arcane_missiles, 1, 3_000)
      assert hits?(ctx), "Arcane Missiles did not hit: #{inspect(started)}"
      assert holders(started) == []
      refute @missiles_power in started
      refute @missiles_empower in started

      equip(ctx, @arcane_missiles, 5)
      started = three_hits(ctx, 10, [@missiles_power])
      assert holders(started) == [@missiles_t4]
      refute @missiles_empower in started

      equip(ctx, @arcane_missiles, 8)
      started = press(ctx, @arcane_missiles, 20, 3_000)
      assert holders(started) == [@missiles_t4]
      refute @missiles_empower in started

      equip(ctx, @arcane_missiles, 9)
      started = three_hits(ctx, 30, [@missiles_power, @missiles_empower])
      assert holders(started) == [@missiles_t4, @missiles_t8]
      assert stacks(ctx, @missiles_empower) == 3

      # The loadout goes back to Tier 0: so do the passives.
      equip(ctx, @arcane_missiles, 1)
      started = press(ctx, @arcane_missiles, 40, 3_000)
      assert holders(started) == []
      refute @missiles_power in started
      refute @missiles_empower in started
    end

    @tag distance: 24.5
    test "Tier 8: all three missiles count near the ability's 25 m range", ctx do
      equip(ctx, @arcane_missiles, 9)
      started = three_hits(ctx, 1, [@missiles_power, @missiles_empower])
      assert holders(started) == [@missiles_t4, @missiles_t8]
      assert stacks(ctx, @missiles_empower) == 3
    end

    # Launches at 500, 1000 and 1500 ms and a flight of up to 500 ms: 2000 ms passives put on
    # with the press would end as the third missile lands at the longest range.
    test "the passives go on with the first launch, not with the press" do
      {:ok, %{id: tier8}} = Store.get_spell4_for_tier(@arcane_missiles, 9)
      request = %{spell4_id: tier8, target_id: 2}
      {caster, actions} = Caster.cast(Caster.new(), request, unit(), 0)
      assert [{:schedule, 500, cast_id}] = for({:schedule, _, _} = s <- actions, do: s)
      assert pending(caster) == [tier8]

      {caster, actions} = Caster.execute(caster, cast_id, unit(), 500, world())
      assert [@missiles_t4, @missiles_t8] -- pending(caster) == []
      # Before the missile's own cast, which could land at once.
      scheduled = for {:schedule, 0, id} <- actions, do: caster.pending[id].spell4.id
      assert [@missiles_t4, @missiles_t8 | _] = scheduled

      # Once a press: the second launch puts none on.
      {_caster, actions} = Caster.execute(caster, cast_id, unit(), 1_000, world())
      assert Enum.count(actions, &match?({:schedule, 0, _}, &1)) == length(scheduled) - 2
    end

    test "surged, Tier 8 gives the same for each of its hits", ctx do
      equip(ctx, @arcane_missiles, 9)
      surge(ctx)
      started = three_hits(ctx, 1, [@missiles_power, @missiles_empower])
      assert 54_996 in started, "not surged: #{inspect(started)}"
      assert holders(started) == [@missiles_t4, @missiles_t8]
      assert stacks(ctx, @missiles_empower) == 3
    end

    # Press Arcane Missiles; each of `grants` must be cast exactly once a hit, three times. The
    # client's 400 ms proc window leaves two launches 500 ms apart 100 ms of slack, so a launch a
    # busy test machine runs late can lose one: up to three presses for a clean one. More than
    # three never passes.
    defp three_hits(ctx, n, grants, left \\ 3) do
      update_info(ctx, fn info ->
        empower? = fn {_, aura} -> aura.spell4_id == @missiles_empower end
        Map.put(info, :auras, Map.reject(Map.get(info, :auras) || %{}, empower?))
      end)

      started = press(ctx, @arcane_missiles, n, 3_300)
      counts = Enum.map(grants, &count(started, &1))
      assert Enum.max(counts) <= 3, "more than once a hit: #{inspect(started)}"

      cond do
        Enum.all?(counts, &(&1 == 3)) -> started
        left > 1 -> three_hits(ctx, n + 1, grants, left - 1)
        true -> flunk("not once a hit: #{inspect(started)}")
      end
    end

    test "a change from Tier 8 to Tier 7 takes off the Tier 8 passive and leaves Tier 4's", ctx do
      equip(ctx, @arcane_missiles, 9)
      press(ctx, @arcane_missiles, 1, 800)
      assert aura?(ctx, @missiles_t4) and aura?(ctx, @missiles_t8)

      equip(ctx, @arcane_missiles, 8)
      refute aura?(ctx, @missiles_t8)
      assert aura?(ctx, @missiles_t4)
    end

    test "another ability of the bar neither puts the passive on nor sets it off", ctx do
      equip(ctx, @arcane_missiles, 9, [@quick_draw])
      started = press(ctx, @quick_draw, 1, 2_000)
      assert hits?(ctx), "Quick Draw did not hit: #{inspect(started)}"
      assert holders(started) == []

      Instance.cast_spell(ctx.zone, ctx.player, %{
        spell4_id: @missiles_t4,
        target_id: ctx.player,
        user_initiated: false
      })

      eventually(fn -> aura?(ctx, @missiles_t4) end)
      started = press(ctx, @quick_draw, 2, 1_000)
      refute @missiles_power in started, "Quick Draw set off Arcane Missiles' passive"
    end
  end

  describe "Rapid Fire" do
    test "Tier 4 gives an Empower on a critical only", ctx do
      equip(ctx, @rapid_fire, 5)
      crit_chance(ctx, 0.0)
      started = press(ctx, @rapid_fire, 1, 1_500)
      assert hits?(ctx), "Rapid Fire did not hit: #{inspect(started)}"
      assert holders(started) == [@rapid_t4]
      refute @rapid_empower in started, "an Empower without a critical"
    end

    test "Tier 4: a critical gives the Empower on every tap, Tier 3 gives none", ctx do
      equip(ctx, @rapid_fire, 4)
      crit_chance(ctx, 1.0)
      started = press(ctx, @rapid_fire, 1, 1_500)
      assert hits?(ctx), "Rapid Fire did not hit: #{inspect(started)}"
      assert holders(started) == []
      refute @rapid_empower in started

      equip(ctx, @rapid_fire, 5)
      crit_chance(ctx, 1.0)

      for tap <- 2..4 do
        started = press(ctx, @rapid_fire, tap, 1_200, fresh: tap == 2)
        assert holders(started) == [@rapid_t4], "press #{tap}: #{inspect(started)}"
        assert @rapid_empower in started, "press #{tap}: #{inspect(started)}"
      end

      assert aura?(ctx, @rapid_empower)
    end

    # GitHub #3995: Spell Surge goes off after the first of three surged taps.
    test "a surged chain ends surged without Spell Surge, and the normal chain after it starts the cooldown", ctx do
      equip(ctx, @rapid_fire, 1)
      surge(ctx)
      assert 76_834 in press(ctx, @rapid_fire, 1, 1_050)

      update_info(ctx, fn info ->
        Map.update!(info, :auras, &Map.reject(&1, fn {_, aura} -> aura.spell4_id == @spell_surge_buff end))
      end)

      for {tap, spell4} <- [{2, 76_835}, {3, 76_837}, {4, 35_356}, {5, 35_357}, {6, 35_359}] do
        assert info(ctx).caster.shared_cooldowns == %{}
        started = press(ctx, @rapid_fire, tap, 1_050, fresh: false)
        assert spell4 in started, "press #{tap}: #{inspect(started)}"
      end

      assert %{212 => {35_356, _}} = info(ctx).caster.shared_cooldowns
      refute 35_356 in press(ctx, @rapid_fire, 7, 1_050, fresh: false)
    end
  end

  describe "True Shot" do
    test "Tier 4 builds True Power, which becomes Spell Power; Tier 3 builds none", ctx do
      equip(ctx, @true_shot, 4)
      started = press(ctx, @true_shot, 1, 3_000)
      assert hits?(ctx), "True Shot did not hit: #{inspect(started)}"
      assert holders(started) == []
      refute @true_proc in started

      equip(ctx, @true_shot, 5)
      true_power_chain(ctx, 2)
    end

    test "surged, Tier 4 builds and spends True Power the same way", ctx do
      equip(ctx, @true_shot, 5)
      surge(ctx)
      first = true_power_chain(ctx, 1)
      assert 49_117 in first, "not surged: #{inspect(first)}"
    end

    # Its passive lasts 8 s and its cooldown starts only when the tap window closes, so a shot
    # of the lower tier can follow at once. Nothing is cleared between the two presses.
    test "a change to Tier 3 in the tap window takes the passive off: the next shot builds none",
         ctx do
      equip(ctx, @true_shot, 5)
      first = press(ctx, @true_shot, 1, 2_600)
      assert @true_proc in first
      assert aura?(ctx, @true_t4)

      equip(ctx, @true_shot, 4)
      second = press(ctx, @true_shot, 2, 2_600, fresh: false)
      assert 49_080 in second, "Tier 3 did not start: #{inspect(second)}"
      assert hits?(ctx), "True Shot did not hit: #{inspect(second)}"
      assert holders(second) == []
      refute @true_proc in second, "Tier 3 set off Tier 4's passive: #{inspect(second)}"
      refute aura?(ctx, @true_t4)
    end

    # The same loadout saved again is no change of tier.
    test "saving the same tier again leaves the passive on", ctx do
      equip(ctx, @true_shot, 5)
      press(ctx, @true_shot, 1, 500)
      equip(ctx, @true_shot, 5, [@quick_draw])
      assert aura?(ctx, @true_t4)

      equip(ctx, @quick_draw, 1)
      refute aura?(ctx, @true_t4), "the passive of an ability no longer on the bar"
    end

    # Three shots: a stack, a second one, then 15 Spell Power for both (Prerequisite 35953 and
    # 35954: at 2 stacks or more the Spell Power, below 2 a stack). Returns the first's casts.
    defp true_power_chain(ctx, n) do
      # The taps cast for 2000, 1000 and 500 ms, and the third must come within the 4000 ms window.
      first = press(ctx, @true_shot, n, 2_300)
      assert holders(first) == [@true_t4]
      assert {count(first, @true_stack), count(first, @true_power)} == {1, 0}, inspect(first)
      assert stacks(ctx, @true_stack) == 1

      second = press(ctx, @true_shot, n + 1, 1_250, fresh: false)
      assert {count(second, @true_stack), count(second, @true_power)} == {1, 0}, inspect(second)
      assert stacks(ctx, @true_stack) == 2

      third = press(ctx, @true_shot, n + 2, 1_000, fresh: false)
      assert count(third, @true_power) == 1, inspect(third)
      first
    end
  end

  # -- the player ------------------------------------------------------------------------------

  # Save an action set with `base` at tier index `tier` (and `others` at their first), out of
  # combat: the fight of an earlier press ends first, since a change is refused in one.
  defp equip(ctx, base, tier, others \\ []) do
    packet = %ClientRequestActionSetChanges{
      actions: [base | others],
      action_set_index: 0,
      action_tiers: [{base, tier}]
    }

    {world_id, instance} = ctx.zone

    eventually(
      fn ->
        :ok =
          Instance.update_creature(ctx.zone, ctx.creature, &%{&1 | ai: AI.exit_combat(&1.ai)})

        :sys.replace_state(
          Instance.via_tuple(world_id, instance),
          &%{&1 | players_in_combat: MapSet.new()}
        )

        Instance.spec_request(ctx.zone, ctx.player, {:changes, packet})
        set = info(ctx).spec.sets[0]
        set.slots[0] == base and Map.get(set.tiers, base, 1) == tier
      end,
      5_000,
      "the action set with #{base} at tier index #{tier} was refused"
    )
  end

  # Press the ability and return the Spell4 ids the player started within `ms`, oldest first. A
  # `fresh` press comes with no cooldown or tap window left from an earlier one; auras stay.
  defp press(ctx, base, n, ms, opts \\ []) do
    if Keyword.get(opts, :fresh, true),
      do: update_info(ctx, &Map.put(&1, :caster, Caster.new()))

    for {vital, amount} <- @resources,
        do: Instance.change_vital(ctx.zone, ctx.player, vital, amount)

    :ok =
      Instance.update_creature(ctx.zone, ctx.creature, fn c ->
        %{c | entity: %{c.entity | health: @health}}
      end)

    # Entering gives the health of the level (not the million of the setup): the creature's swings would kill the
    # Spellslinger in the longer tests.
    :ok = Instance.update_entity(ctx.zone, ctx.player, &%{&1 | health: &1.max_health})

    flush_sent()
    cast(ctx.zone, ctx.player, base, ctx.creature, n)
    player = ctx.player

    for {:server_spell_start, d} <- collect(ms, @id),
        {spell4, ^player} <- [start_of(d)],
        do: spell4
  end

  # Spell Surge's buff, with the Spell Power it needs: a press casts the surged spell.
  defp surge(ctx) do
    Instance.change_vital(ctx.zone, ctx.player, 19, 100)

    Instance.cast_spell(ctx.zone, ctx.player, %{
      spell4_id: @spell_surge_buff,
      target_id: ctx.player,
      user_initiated: false
    })

    eventually(fn -> aura?(ctx, @spell_surge_buff) end)
  end

  defp crit_chance(ctx, chance) do
    update_info(ctx, fn info ->
      Map.put(info, :properties, Map.put(info.properties, @base_crit_chance, chance))
    end)
  end

  defp update_info(ctx, fun) do
    {world_id, instance} = ctx.zone

    :sys.replace_state(
      Instance.via_tuple(world_id, instance),
      &update_in(&1.player_info[ctx.player], fun)
    )
  end

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]

  defp aura?(ctx, spell4_id),
    do: Enum.any?(Map.values(Map.get(info(ctx), :auras) || %{}), &(&1.spell4_id == spell4_id))

  defp stacks(ctx, spell4_id),
    do: Map.get(Auras.stack_counts(Map.get(info(ctx), :auras) || %{}), spell4_id, 0)

  defp hits?(ctx), do: creature(ctx.zone, ctx.creature).entity.health < @health

  defp holders(started), do: started |> Enum.filter(&(&1 in @holders)) |> Enum.sort()
  defp count(started, spell4_id), do: Enum.count(started, &(&1 == spell4_id))

  defp start_of(data) do
    r = PacketReader.new(data)
    {:ok, _id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {spell4, caster}
  end

  # Which passives a cast puts on, by tier index, normal and surged (the client's alternate spell).
  test "each ability and its surged version give their passives at tier index 5 and 9 only" do
    for {base, t4, t8} <- [
          {@arcane_missiles, [@missiles_t4], [@missiles_t4, @missiles_t8]},
          {@rapid_fire, [@rapid_t4], [@rapid_t4]},
          {@true_shot, [@true_t4], [@true_t4]}
        ],
        tier <- 1..9 do
      {:ok, spell4} = Store.get_spell4_for_tier(base, tier)

      {:ok, surged} =
        Store.get(:spells, Store.get_spell4_aura(spell4.id).spell4IdMechanicAlternateSpell)

      expected = if tier == 9, do: t8, else: if(tier >= 5, do: t4, else: [])

      assert surged.base_spell_id != base
      assert DesignedLinks.on_start(spell4) == expected, "#{base} tier #{tier}"
      assert DesignedLinks.on_start(surged) == expected, "surged #{base} tier #{tier}"
    end

    {:ok, quick_draw} = Store.get_spell4_for_tier(@quick_draw, 9)
    assert DesignedLinks.on_start(quick_draw) == []
  end

  test "only a player's own press puts a passive on: not a server cast, not a creature's" do
    # The casts waiting once the ability's cast has started, and its first execution has run.
    casts = fn base, unit, request ->
      {:ok, %{id: tier4}} = Store.get_spell4_for_tier(base, 5)
      request = Map.merge(%{spell4_id: tier4, target_id: 2}, request)
      {caster, _} = Caster.cast(Caster.new(), request, unit, 0)
      [cast_id] = for {id, %{spell4: %{id: ^tier4}}} <- caster.pending, do: id
      {after_, _} = Caster.execute(caster, cast_id, unit, 2_000, world())
      pending(caster) ++ pending(after_)
    end

    for {base, holder} <- [{@arcane_missiles, @missiles_t4}, {@true_shot, @true_t4}] do
      assert holder in casts.(base, unit(), %{})
      refute holder in casts.(base, unit(), %{user_initiated: false})
      refute holder in casts.(base, %{unit() | type: :creature}, %{})
    end
  end

  test "the client data: each holder has one proc, on a hit or a critical" do
    for {holder, trigger, cast} <- [
          {@missiles_t4, 12, @missiles_power},
          {@missiles_t8, 12, @missiles_empower},
          {@rapid_t4, 145, @rapid_empower},
          {@true_t4, 12, @true_proc}
        ] do
      procs = for %{effectType: 14} = row <- Store.get_spell4_effects(holder), do: row

      assert Enum.any?(procs, &(&1.dataBits00 == trigger and &1.dataBits01 == cast)),
             inspect(procs)
    end
  end

  test "Tier 8: the extra taps of Rapid Fire and True Shot keep the passive of the ability's tier",
       ctx do
    equip(ctx, @rapid_fire, 9)
    crit_chance(ctx, 1.0)

    # The fourth press is Tier 8's own (Spell4Thresholds: 38937), a spell of tier index 1.
    presses =
      for tap <- 1..4 do
        started = press(ctx, @rapid_fire, tap, 1_200, fresh: tap == 1)
        assert holders(started) == [@rapid_t4], "Rapid Fire press #{tap}: #{inspect(started)}"
        started
      end

    assert 38_937 in List.last(presses)

    equip(ctx, @true_shot, 9)

    # And True Shot's: 70845.
    presses =
      for {tap, ms} <- [{5, 2_300}, {6, 1_100}, {7, 1_100}, {8, 1_100}] do
        started = press(ctx, @true_shot, tap, ms, fresh: tap == 5)
        assert holders(started) == [@true_t4], "True Shot press #{tap}: #{inspect(started)}"
        started
      end

    assert 70_845 in List.last(presses)
  end

  test "what the passives give: 5 Spell Power a hit, and 15 for True Power's stacks" do
    # Spell Power refills by itself, so the grant is read from the cast's own actions.
    for {spell4_id, amount} <- [{@missiles_power, 5}, {@true_power, 15}] do
      request = %{spell4_id: spell4_id, target_id: 1, user_initiated: false}
      {caster, _} = Caster.cast(Caster.new(), request, unit(), 0)
      [cast_id] = Map.keys(caster.pending)

      {_caster, actions} = Caster.execute(caster, cast_id, unit(), 0, world())
      assert [^amount] = for({:modify_vital, 1, _vital, given} <- actions, do: given)
    end
  end

  defp pending(caster), do: for({_, %{spell4: %{id: id}}} <- caster.pending, do: id)

  # A world of one creature, the casts' target.
  defp world do
    target = %{unit() | guid: 2, type: :creature, position: ahead(@pos, 0.0, 4.0)}

    %{
      units_near: fn _, _ -> [] end,
      unit: fn id -> if id == 2, do: target end,
      random: fn _, _ -> 1 end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  defp unit do
    %{
      guid: 1,
      type: :player,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      class: 7,
      level: 50,
      health: 1_000,
      max_health: 1_000,
      alive?: true,
      properties: %{},
      auras: [],
      vitals: %{8 => 100, 9 => 100, 15 => 1_000}
    }
  end
end
