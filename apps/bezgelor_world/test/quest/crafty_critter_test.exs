defmodule BezgelorWorld.Quest.CraftyCritterTest do
  @moduledoc """
  "Crafty Critter" (8910, Fool's Hope in Wilderrun; GitHub #3324, report 3721: the potion transformed nobody and the ICI
  operatives were not there), as a recording of the quest on the retail servers shows it
  (`BezgelorWorld.Scripts.CraftyCritter`; docs/design/designed-values.md, "Crafty Critter").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.CraftyCritter
  alias BezgelorWorld.Spell.AuraEffects
  alias BezgelorWorld.Zone.DisguiseAuras

  @quest 8910
  @lucy 49_385
  @splorg 47_545
  @rowsdower 47_578
  @remove_visuals 64_864
  @ability_restriction 27
  @ring 58_321
  @explosion 58_473

  @at_lucy {2168.0, -850.5, -1788.0}
  @far {2140.0, -850.5, -1740.0}
  @charge_1 {2040.86, -850.766, -1656.191}
  @charge_2 {2365.404, -838.088, -1789.152}

  @potion_1 50_364
  @potion_2 50_369
  @explosives_1 49_717
  @explosives_2 58_338

  @moduletag timeout: 300_000

  setup ctx do
    id = 78_100 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      if ctx[:no_zone],
        do: nil,
        else:
          start_zone(
            world_id: 22,
            instance_id: 871_000 + System.unique_integer([:positive]),
            scripts: [
              {:map, :all, CraftyCritter, nil},
              {:creature, [@explosives_1, @explosives_2], CraftyCritter.Charge, nil},
              {:spell, [47_537, 47_749], CraftyCritter.Detonation, nil}
            ],
            load_timeout: 240_000
          )

    {:ok, id: id, zone: zone}
  end

  test "the first half: the potion, the splorg, the charge, and Lucy's ring", ctx do
    guid = at(ctx, [0, 0, 0, 0, 0, 0], @far)
    assert seen?(ctx.zone, guid, @ring, @at_lucy)

    # Into the ring: no talk.
    move(ctx.zone, guid, @at_lucy)

    assert eventually(fn -> objectives(ctx.id) == [1, 0, 0, 0, 0, 0] end, 3_000),
           inspect(objectives(ctx.id))

    assert_action(ctx.zone, {:say, {:creature_id, @lucy}, {:text_id, 455_534}})
    refute seen?(ctx.zone, guid, @ring, @at_lucy)
    refute said?(ctx.zone, 455_547)
    assert_action(ctx.zone, {:say, {:creature_id, @lucy}, {:text_id, 455_547}}, 7_000)

    use_unit(ctx.zone, guid, @potion_1, @at_lucy)
    assert eventually(fn -> worn(ctx.zone, guid) == [@splorg] end, 6_000)
    assert objectives(ctx.id) == [1, 1, 0, 0, 0, 0]

    # The flash plays first; the player changes 500 ms later, under it (recording: 0.55 s and 0.53 s after it).

    assert eventually(fn -> look(ctx.zone, guid) == 32_327 end, 2_000),
           inspect(look(ctx.zone, guid))

    [first, last] =
      ctx.zone
      |> auras(guid)
      |> Enum.filter(&(&1.spell4_id == @splorg))
      |> Enum.map(& &1.applied_at)
      |> Enum.min_max()
      |> Tuple.to_list()

    assert last - first >= 450, "the splorg came with the flash (#{last - first} ms)"
    assert @ability_restriction in cc_states(ctx.zone, guid)
    assert_action(ctx.zone, {:say, {:creature_id, @lucy}, {:text_id, 546_433}})

    # The first charge's operatives are there now, and the other's are not.
    move(ctx.zone, guid, @charge_1)
    for operative <- [49_549, 49_553], do: assert(seen?(ctx.zone, guid, operative, @charge_1))
    for operative <- [49_551, 49_556], do: refute(seen?(ctx.zone, guid, operative, @charge_2))
    assert_action(ctx.zone, {:say, {:creature_id, 49_549}, {:text_id, 449_033}})
    assert_action(ctx.zone, {:timer, {:line, ^guid, 449_034}, 3_000, _})
    assert_action(ctx.zone, {:say, {:creature_id, 49_553}, {:text_id, 449_034}}, 5_000)
    refute in_combat?(ctx.zone, guid)

    # The step's own timer is fired by hand, so that a slow zone cannot do it in between.
    hold_timers(ctx.zone, script(ctx.zone, "CraftyCritter").id)
    use_unit(ctx.zone, guid, @explosives_1, @charge_1)
    assert_action(ctx.zone, {:say, {:creature_id, 49_549}, {:text_id, 452_122}}, 5_000)
    assert [_] = creatures_of(ctx.zone, @explosion, @charge_1, 2.0)
    assert_action(ctx.zone, {:timer, {:done, ^guid}, 1_200, _})
    # The operatives fall first (the client's, under 72391), then the step is done and they go.
    assert eventually(fn -> 72_391 in spells(ctx.zone, guid) end, 3_000)
    assert objectives(ctx.id) == [1, 1, 0, 0, 0, 0]
    assert seen?(ctx.zone, guid, 49_549, @charge_1)
    trigger(ctx.zone, "CraftyCritter", :on_timer, [{:done, guid}, {2, 15_999}])

    assert eventually(fn -> objectives(ctx.id) == [1, 1, 1, 0, 0, 0] end, 2_000),
           inspect(objectives(ctx.id))

    assert eventually(fn -> not seen?(ctx.zone, guid, 49_549, @charge_1) end, 1_000)
    trigger(ctx.zone, "CraftyCritter", :on_timer, [{:explosion_over, guid}, nil])
    assert eventually(fn -> creatures_of(ctx.zone, @explosion, @charge_1, 2.0) == [] end, 2_000)
    release_timers(ctx.zone, script(ctx.zone, "CraftyCritter").id)

    # Back in the ring: themselves again.
    assert worn(ctx.zone, guid) == [@splorg]
    move(ctx.zone, guid, @at_lucy)

    assert eventually(fn -> objectives(ctx.id) == [1, 1, 1, 1, 0, 0] end, 3_000),
           inspect(objectives(ctx.id))

    assert eventually(fn -> worn(ctx.zone, guid) == [] end, 1_000)
    assert look(ctx.zone, guid) == nil
    refute @ability_restriction in cc_states(ctx.zone, guid)
    assert_action(ctx.zone, {:visual, ^guid, @remove_visuals})
    assert_action(ctx.zone, {:say, {:creature_id, @lucy}, {:text_id, 455_537}})
    assert_action(ctx.zone, {:say, {:creature_id, @lucy}, {:text_id, 455_616}}, 6_000)
    assert script_errors(ctx.zone) == []
  end

  test "the second half: the rowsdower stays one until the hand-in", ctx do
    guid = at(ctx, [1, 1, 1, 1, 0, 0], @at_lucy)
    use_unit(ctx.zone, guid, @potion_2, @at_lucy)
    assert eventually(fn -> look(ctx.zone, guid) == 68_829 end, 6_000)
    assert objectives(ctx.id) == [1, 1, 1, 1, 1, 0]
    assert_action(ctx.zone, {:say, {:creature_id, @lucy}, {:text_id, 447_575}})

    # Its persistence names a trigger volume (8011); the zone looks at it every tick.
    Process.sleep(1_500)
    assert worn(ctx.zone, guid) == [@rowsdower]

    move(ctx.zone, guid, @charge_2)
    for operative <- [49_551, 49_556], do: assert(seen?(ctx.zone, guid, operative, @charge_2))
    assert_action(ctx.zone, {:say, {:creature_id, 49_556}, {:text_id, 449_007}})
    assert_action(ctx.zone, {:say, {:creature_id, 49_551}, {:text_id, 449_008}})
    use_unit(ctx.zone, guid, @explosives_2, @charge_2)
    assert_action(ctx.zone, {:say, {:creature_id, 49_556}, {:text_id, 452_121}}, 5_000)
    assert eventually(fn -> quest_state(ctx.id) == 2 end, 4_000), inspect(objectives(ctx.id))
    assert worn(ctx.zone, guid) == [@rowsdower]

    assert {:ok, _} = Instance.quest_command(ctx.zone, guid, {:finish, @quest})
    assert eventually(fn -> worn(ctx.zone, guid) == [] end, 2_000)
    assert look(ctx.zone, guid) == nil
    assert_action(ctx.zone, {:visual, ^guid, @remove_visuals})
    assert script_errors(ctx.zone) == []
  end

  test "a potion can be drunk again while the next step is open; dropping the quest ends the polymorph",
       ctx do
    guid = at(ctx, [1, 0, 0, 0, 0, 0], @at_lucy)
    use_unit(ctx.zone, guid, @potion_1, @at_lucy)
    assert eventually(fn -> look(ctx.zone, guid) == 32_327 end, 6_000)

    foe = fight(ctx.zone, guid, @at_lucy)
    assert eventually(fn -> worn(ctx.zone, guid) == [] end, 3_000)
    refute @ability_restriction in cc_states(ctx.zone, guid)
    assert unit(ctx.zone, @potion_1, @at_lucy) not in hidden(ctx.zone, guid)

    # (in a fight it would not last)
    damage(ctx.zone, foe, guid, 1_000_000)
    assert eventually(fn -> not in_combat?(ctx.zone, guid) end, 10_000), "the fight did not end"

    use_unit(ctx.zone, guid, @potion_1, @at_lucy)
    assert eventually(fn -> look(ctx.zone, guid) == 32_327 end, 6_000)
    assert objectives(ctx.id) == [1, 1, 0, 0, 0, 0]

    Instance.quest_abandon(ctx.zone, guid, @quest)
    assert eventually(fn -> worn(ctx.zone, guid) == [] end, 2_000)
    assert_action(ctx.zone, {:visual, ^guid, @remove_visuals})
  end

  test "the second potion can be drunk again as well", ctx do
    guid = at(ctx, [1, 1, 1, 1, 0, 0], @at_lucy)
    use_unit(ctx.zone, guid, @potion_2, @at_lucy)
    assert eventually(fn -> look(ctx.zone, guid) == 68_829 end, 6_000)
    Instance.cancel_effect(ctx.zone, guid, cast_id(ctx.zone, guid, @rowsdower))
    assert eventually(fn -> worn(ctx.zone, guid) == [] end, 2_000)
    assert unit(ctx.zone, @potion_2, @at_lucy) not in hidden(ctx.zone, guid)
    use_unit(ctx.zone, guid, @potion_2, @at_lucy)
    assert eventually(fn -> look(ctx.zone, guid) == 68_829 end, 6_000)
  end

  test "a quest dropped while the potion is drunk leaves no polymorph", ctx do
    guid = at(ctx, [1, 0, 0, 0, 0, 0], @at_lucy)

    # The late look is fired by hand, so that a slow zone cannot do it before the polymorph is seen.
    hold_timers(ctx.zone, script(ctx.zone, "CraftyCritter").id)
    use_unit(ctx.zone, guid, @potion_1, @at_lucy)
    Instance.quest_abandon(ctx.zone, guid, @quest)
    assert_action(ctx.zone, {:timer, {:late_potion, ^guid}, 4_000})

    # It takes hold all the same: the cast was under way.
    assert eventually(fn -> look(ctx.zone, guid) == 32_327 end, 8_000)
    trigger(ctx.zone, "CraftyCritter", :on_timer, [{:late_potion, guid}, nil])
    assert eventually(fn -> worn(ctx.zone, guid) == [] and look(ctx.zone, guid) == nil end, 3_000)
    refute @ability_restriction in cc_states(ctx.zone, guid)
  end

  test "a player in a hurry: what was not said before the potion or the charge stays unsaid",
       ctx do
    guid = at(ctx, [0, 0, 0, 0, 0, 0], @far)
    move(ctx.zone, guid, @at_lucy)
    assert_action(ctx.zone, {:say, {:creature_id, @lucy}, {:text_id, 455_534}})
    use_unit(ctx.zone, guid, @potion_1, @at_lucy)
    assert_action(ctx.zone, {:say, {:creature_id, @lucy}, {:text_id, 546_433}}, 6_000)
    assert cancelled?(ctx.zone, "CraftyCritter", guid, 455_547)

    move(ctx.zone, guid, @charge_1)
    assert_action(ctx.zone, {:say, {:creature_id, 49_549}, {:text_id, 449_033}})
    use_unit(ctx.zone, guid, @explosives_1, @charge_1)
    assert eventually(fn -> objectives(ctx.id) == [1, 1, 1, 0, 0, 0] end, 6_000)
    assert cancelled?(ctx.zone, "Charge", guid, 449_034)
  end

  test "nobody can fight the operatives, who aim their rifles", ctx do
    guid = at(ctx, [1, 1, 0, 0, 0, 0], @charge_1)
    operative = unit(ctx.zone, 49_549, @charge_1)
    damage(ctx.zone, operative, guid, 50)
    [creature] = creatures_of(ctx.zone, 49_549, @charge_1, 20.0)
    assert creature.entity.health == creature.entity.max_health
    refute in_combat?(ctx.zone, guid)

    for {id, near} <- [
          {49_549, @charge_1},
          {49_553, @charge_1},
          {49_551, @charge_2},
          {49_556, @charge_2}
        ] do
      assert [operative] = creatures_of(ctx.zone, id, near, 20.0)

      assert %{passive: true, stationary: true, invulnerable: true, untargetable: true} =
               operative.script_flags

      assert operative.held_stand == {7, 88}
    end
  end

  @tag :no_zone
  test "the live server binds the scripts" do
    alias BezgelorWorld.Script.Registry
    assert {CraftyCritter, nil} in Registry.lookup(:map, 22)

    for id <- [@explosives_1, @explosives_2],
        do: assert([{CraftyCritter.Charge, nil}] == Registry.lookup(:creature, id))

    for id <- [47_537, 47_749],
        do: assert([{CraftyCritter.Detonation, nil}] == Registry.lookup(:spell, id))

    for id <- [15_999, 16_002], do: assert(Registry.owned_objective?(id))
  end

  # The rows 161656 and 161655 of the potions' spells land; the Veggie Disguise's (126310), which no fight ends, does not.
  @tag :no_zone
  test "the action bar is held by a polymorph that a fight ends, and by no other disguise" do
    player = %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      unit_type: :player,
      properties: %{},
      auras: [],
      aura_casters: []
    }

    held =
      for spell <- [@splorg, @rowsdower, 34_861],
          %{effectType: 4} = row <- BezgelorData.Store.get_spell4_effects(spell) do
        t = %{flags: 1, unit: player, effects: []}

        {_, actions, _} =
          AuraEffects.apply(row, row.id, t, 0, %{id: spell}, player, {[t], [], []})

        {spell, for({:apply_aura, _, %{cc_state: state}} <- actions, do: state)}
      end

    assert held == [
             {@splorg, [@ability_restriction]},
             {@rowsdower, [@ability_restriction]},
             {34_861, []}
           ]
  end

  @tag :no_zone
  test "both potions play their flash before the disguise lands" do
    alias BezgelorWorld.Spell.{Caster, PlayerProperties}

    player = %{
      guid: 0x2000_0001,
      type: :player,
      unit_type: :player,
      entity_type: 20,
      position: @at_lucy,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      class: 3,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      alive?: true,
      properties: PlayerProperties.base(3, 50),
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: [],
      aura_casters: []
    }

    world = %{
      unit: fn _guid -> player end,
      units_near: fn _, _ -> [player] end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    for {spell, model} <- [{@splorg, 32_327}, {@rowsdower, 68_829}] do
      {caster, start} = Caster.cast(Caster.new(), %{spell4_id: spell, user_initiated: false}, player, 0)
      assert [{ms, id}] = for {:schedule, delay, cast_id} <- start, do: {delay, cast_id}
      {_, actions} = Caster.execute(caster, id, player, ms, world)
      guid = player.guid

      assert [] = for {:apply_aura, ^guid, %{disguise: _}} <- actions, do: :immediate

      assert [{500, ^model, ^id}] =
               for {:impact, delay, ^guid, landed, _} <- actions,
                   {:apply_aura, ^guid, %{disguise: look, cast_id: cast}} <- landed,
                   do: {delay, look, cast}
    end
  end

  for {potion, steps, spell, model} <- [
        {@potion_1, [1, 0, 0, 0, 0, 0], @splorg, 32_327},
        {@potion_2, [1, 1, 1, 1, 0, 0], @rowsdower, 68_829}
      ] do
    test "late cleanup respects a new drink of potion #{potion}", ctx do
      guid = at(ctx, unquote(steps), @at_lucy)
      hold_timers(ctx.zone, script(ctx.zone, "CraftyCritter").id)
      use_unit(ctx.zone, guid, unquote(potion), @at_lucy)
      assert eventually(fn -> look(ctx.zone, guid) == unquote(model) end, 6_000)

      # Deliver the old quest's cleanup after this drink has taken effect.
      trigger(ctx.zone, "CraftyCritter", :on_timer, [{:late_potion, guid}, nil])
      assert worn(ctx.zone, guid) == [unquote(spell)]
      assert look(ctx.zone, guid) == unquote(model)
      assert @ability_restriction in cc_states(ctx.zone, guid)

      Instance.quest_abandon(ctx.zone, guid, @quest)
      assert_action(ctx.zone, {:timer, {:late_potion, ^guid}, 4_000})
      assert eventually(fn -> worn(ctx.zone, guid) == [] and look(ctx.zone, guid) == nil end, 3_000)
      refute @ability_restriction in cc_states(ctx.zone, guid)
    end
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp at(ctx, objectives, position) do
    MemoryStore.save_quest(ctx.id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    guid = enter(ctx.zone, connection(), id: ctx.id, position: position, character: [level: 36])
    Instance.zone_entered(ctx.zone, guid, 1403)
    guid
  end

  defp move(zone, guid, position), do: Instance.player_moved(zone, guid, position, nil)

  defp use_unit(zone, guid, creature_id, near),
    do:
      Instance.activate_unit(
        zone,
        guid,
        unit(zone, creature_id, near),
        :cast,
        System.unique_integer([:positive])
      )

  defp unit(zone, creature_id, near) do
    [creature | _] = creatures_of(zone, creature_id, near, 20.0)
    creature.entity.guid
  end

  defp info(zone, guid), do: zone_state(zone).player_info[guid]
  defp zone_state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

  defp seen?(zone, guid, creature_id, near),
    do: not MapSet.member?(info(zone, guid).gated_units, unit(zone, creature_id, near))

  defp hidden(zone, guid), do: Map.get(info(zone, guid), :hidden_units, MapSet.new())

  defp in_combat?(zone, guid), do: MapSet.member?(zone_state(zone).players_in_combat, guid)

  # A creature hit by the player fights back.
  defp fight(zone, guid, {x, y, z}) do
    {:ok, foe} = Instance.spawn_creature(zone, 1, {x + 3.0, y, z})
    damage(zone, foe, guid, 1)
    assert eventually(fn -> in_combat?(zone, guid) end, 3_000), "no fight began"
    foe
  end

  defp auras(zone, guid),
    do: info(zone, guid) |> Map.get(:auras, %{}) |> Map.values() |> List.flatten()

  defp spells(zone, guid), do: zone |> auras(guid) |> Enum.map(& &1.spell4_id) |> Enum.uniq()
  defp worn(zone, guid), do: Enum.filter(spells(zone, guid), &(&1 in [@splorg, @rowsdower]))

  defp cast_id(zone, guid, spell),
    do: Enum.find(auras(zone, guid), &(&1.spell4_id == spell)).cast_id

  defp cc_states(zone, guid), do: zone |> auras(guid) |> Enum.map(&Map.get(&1, :cc_state))
  defp look(zone, guid), do: DisguiseAuras.creature(info(zone, guid))

  defp said?(zone, text),
    do: Enum.any?(actions(zone), &match?({_, {:say, _, {:text_id, ^text}}}, &1))

  # The script took back a line it had not said yet (its own timer, so the name counts).
  defp cancelled?(zone, name, guid, text),
    do: eventually(fn -> {name, {:cancel_timer, {:line, guid, text}}} in actions(zone) end, 3_000)

  defp objectives(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])
  defp quest_state(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :state])
end
