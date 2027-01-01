defmodule BezgelorWorld.Zone.RunHooksTest do
  @moduledoc """
  The notes a zone takes for the feed of runs, each kind once, with real spells against real creatures in a real
  zone instance: what was lost, who did it, and what is not in a run at all (Zone.RunHooks,
  docs/design/run-feed.md).
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.CombatCase
  import BezgelorWorld.RunsCase

  alias Bezgelor.Runs
  alias Bezgelor.Runs.Notes
  alias BezgelorData.Store
  alias BezgelorWorld.{CreatureManager, Group}
  alias BezgelorWorld.Spell.{Caster, DamageCalculator, Unit}
  alias BezgelorWorld.Zone.{Instance, RunHooks}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @health 1_000_000

  # Creature2 ids that stand for "a boss" and "its cloud" here; the zone looks at nothing but the id.
  @boss 17_160
  @other_boss 17_163

  # Ice Yeti Swing: a creature's direct hit.
  @yeti_swing 3_941
  @yeti_damage_effect 42_521
  # Runes of Protection's absorb.
  @runes_absorb 78_708
  # Triage, a Medic's heal.
  @triage 16_336
  # A Warrior's Relentless Strikes (Spell4Base).
  @strikes 18_309
  @bruiserbot 27_082
  # Recharge (Medic, 2000 ms cast on itself).
  @recharge 42_596

  setup do
    start_runs()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp fighter(ctx, id, opts \\ []),
    do:
      enter_player(
        ctx.zone,
        id,
        Keyword.merge(
          [level: 50, health: @health, position: @pos, report: false, luck: false],
          opts
        )
      )

  defp foe(ctx, opts \\ []) do
    guid =
      spawn_creature(
        ctx.world_id,
        ahead(@pos, 0.0, 2.0),
        Keyword.merge([level: 50, health: @health, creature_id: @boss], opts)
      )

    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  # One Ice Yeti Swing from `attacker` on `defender` through the zone's impact path.
  defp swing(ctx, attacker, defender) do
    caster = Unit.from_creature(creature(ctx.zone, attacker))
    effect = Enum.find(Store.get_spell4_effects(@yeti_swing), &(&1.id == @yeti_damage_effect))

    victim = %{
      guid: defender,
      type: :player,
      level: 50,
      alive?: true,
      health: player(ctx.zone, defender).health,
      properties: %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0, 61 => 0.0, 195 => 0.3}
    }

    random = fn
      95, 103 -> 100
      _min, max -> max
    end

    {:hit, roll} =
      DamageCalculator.calculate(caster, victim, effect,
        random: random,
        defer_hit: true,
        defer_shield: true
      )

    hit = %{
      roll: roll,
      caster: caster,
      effect: effect,
      spell4: %{id: @yeti_swing},
      source: %{spell4_id: @yeti_swing, root_spell4_id: 0},
      announce_cast_id: nil
    }

    :sys.replace_state(via(ctx.zone), fn state ->
      {:noreply, after_hit} =
        Instance.handle_info(
          {:creature_spell_impact, attacker, defender, [{:resolve_hit, defender, hit}], nil},
          state
        )

      after_hit
    end)
  end

  defp free_cast(ctx, caster, spell4, target),
    do:
      Instance.cast_spell(ctx.zone, caster, %{
        spell4_id: spell4,
        target_id: target,
        user_initiated: false
      })

  defp set_health(ctx, guid, health) do
    :sys.replace_state(via(ctx.zone), fn state -> put_in(state.entities[guid].health, health) end)
  end

  defp lost(notes, target),
    do: Enum.sum(for {_key, {:hit, _, _, ^target, n, _, _}} <- notes, do: n)

  describe "in an instance" do
    setup ctx do
      {:ok, player: fighter(ctx, 4_001), key: ctx.zone}
    end

    defp instance(ctx, ids \\ [@boss]), do: watch(ctx.zone, {:instance, ids})

    test "who is in it: character, class and level, then who leaves", ctx do
      instance(ctx)
      player = ctx.player
      assert {:enter, _, ^player, 4_001, 1, 50} = note(ctx.key, :enter)
      later = fighter(ctx, 4_002, class: 4)
      assert {:enter, _, ^later, 4_002, 4, 50} = note(ctx.key, :enter)
      Instance.leave(ctx.zone, later)
      assert {:leave, _, ^later} = note(ctx.key, :leave)
    end

    test "hits on a creature: the spell, its detail, and exactly the health it lost", ctx do
      instance(ctx)
      %{player: player} = ctx
      boss = foe(ctx)

      for n <- 1..4 do
        cast(ctx.zone, player, @strikes, boss, n)
        Process.sleep(700)
      end

      notes = notes(1_000)
      gone = @health - creature(ctx.zone, boss).entity.health
      assert gone > 0, "Relentless Strikes never hit"
      assert lost(notes, boss) == gone

      assert {_, {:unit, _, ^boss, @boss, true}} =
               Enum.find(notes, &match?({_, {:unit, _, ^boss, _, _}}, &1))

      hits =
        for {key, {:hit, _, from, ^boss, n, spell, detail}} <- notes,
            do: {key, from, n, spell, detail}

      assert Enum.all?(hits, &match?({_, ^player, _, _, _}, &1))
      assert Enum.all?(hits, &(elem(&1, 0) == ctx.key))

      for {_, _, _, spell, detail} <- hits do
        assert {:ok, %{description: "Warrior - Relentless Strikes" <> _}} =
                 Store.get(:spells, spell)

        assert {shield, absorbed, over, type, crit?, false, multi?} = detail
        assert shield == 0 and absorbed == 0 and over == 0
        assert is_integer(type) and is_boolean(crit?) and is_boolean(multi?)
      end
    end

    test "the detail is out of the source again before anything else reads it", ctx do
      instance(ctx)
      source = %{spell4_id: 1, root_spell4_id: 0}

      roll = %{
        shield_absorb_amount: 1,
        absorbed_amount: 2,
        overkill_amount: 3,
        damage_type: 0,
        combat_result: 1,
        multi_hit: %{absorbed_amount: 5}
      }

      marked = in_zone(ctx.zone, fn _ -> RunHooks.detail(source, roll, true) end)
      assert marked != source
      assert RunHooks.take(marked) == {{1, 7, 3, 0, true, true, true}, source}
      assert RunHooks.take(nil) == {nil, nil}
      assert RunHooks.take(:vital_drain) == {nil, :vital_drain}
    end

    test "a hit on a player: the health it lost, and who did it", ctx do
      instance(ctx)
      %{player: player} = ctx
      boss = foe(ctx)
      before = player(ctx.zone, player).health
      swing(ctx, boss, player)
      gone = before - player(ctx.zone, player).health

      assert {:hit, _, ^boss, ^player, ^gone, @yeti_swing, {0, 0, 0, _type, false, false, false}} =
               note(ctx.key, :hit)

      assert gone > 0
    end

    test "a hit that an absorb takes whole: no health lost, and what was absorbed", ctx do
      instance(ctx)
      %{player: player} = ctx
      boss = foe(ctx)
      free_cast(ctx, player, @runes_absorb, player)

      eventually(fn ->
        Enum.any?(
          Map.values(zone_state(ctx.zone).player_info[player][:auras] || %{}),
          &(&1.spell4_id == @runes_absorb)
        )
      end)

      before = player(ctx.zone, player).health
      swing(ctx, boss, player)

      assert {:hit, _, ^boss, ^player, 0, @yeti_swing, {0, absorbed, 0, _, _, _, _}} =
               note(ctx.key, :hit)

      assert absorbed > 0
      assert player(ctx.zone, player).health == before
    end

    test "an attack that misses is a miss and no hit", ctx do
      instance(ctx)
      %{player: player} = ctx
      boss = foe(ctx)

      :ok =
        Instance.update_creature(
          ctx.zone,
          boss,
          &%{&1 | entity: Map.put(&1.entity, :properties, %{33 => 0.0, 101 => 1.0})}
        )

      cast(ctx.zone, player, @strikes, boss)
      assert {:miss, _, ^player, ^boss, spell} = note(ctx.key, :miss)
      assert is_integer(spell)
      assert lost(notes(), boss) == @health - creature(ctx.zone, boss).entity.health
    end

    test "a creature that evades takes no hit", ctx do
      instance(ctx)
      boss = foe(ctx)
      :ok = Instance.update_creature(ctx.zone, boss, &put_in(&1.ai.state, :evade))
      in_zone(ctx.zone, fn _ -> :ok end)

      assert {:error, :evading} =
               CreatureManager.damage_creature(ctx.world_id, boss, ctx.player, 500)

      assert for({_, note} <- notes(), elem(note, 0) in [:hit, :unit], do: note) == []
    end

    test "a pet's hit is its owner's", ctx do
      owner = fighter(ctx, 4_003, class: 2)
      instance(ctx)
      cast(ctx.zone, owner, @bruiserbot, owner)

      bot =
        eventually(fn ->
          zone_state(ctx.zone).player_info[owner][:pets]
          |> Kernel.||(%{})
          |> Map.keys()
          |> List.first()
        end)

      boss = foe(ctx)
      assert {:ok, :damaged, _} = CreatureManager.damage_creature(ctx.world_id, boss, bot, 500)
      assert {:hit, _, ^owner, ^boss, 500, nil, nil} = note(ctx.key, :hit, &(elem(&1, 4) == 500))
      refute Enum.any?(notes(), &match?({_, {:unit, _, ^bot, _, _}}, &1))
    end

    test "a creature's last hit comes before its fall, and the hit is only what it still had",
         ctx do
      instance(ctx)
      %{player: player} = ctx
      boss = foe(ctx, health: 300)

      assert {:ok, :killed, _} =
               CreatureManager.damage_creature(ctx.world_id, boss, player, 1_000)

      kinds = for {_, note} <- notes(), elem(note, 0) in [:hit, :fell], do: note
      assert [{:hit, _, ^player, ^boss, 300, nil, nil}, {:fell, _, ^boss, :killed}] = kinds
    end

    test "a creature that gives up falls too, and keeps the health it has left", ctx do
      instance(ctx)
      %{player: player} = ctx
      boss = foe(ctx, health: 1_000)
      :ok = Instance.update_creature(ctx.zone, boss, &put_in(&1.spawn_def[:yields_at], 25))

      assert {:ok, :damaged, %{yielded: true}} =
               CreatureManager.damage_creature(ctx.world_id, boss, player, 5_000)

      kinds = for {_, note} <- notes(), elem(note, 0) in [:hit, :fell], do: note
      assert [{:hit, _, ^player, ^boss, 999, nil, nil}, {:fell, _, ^boss, :yielded}] = kinds
    end

    test "a player dies of a hit and gets up again", ctx do
      instance(ctx)
      %{player: player} = ctx
      boss = foe(ctx)
      set_health(ctx, player, 1)
      swing(ctx, boss, player)

      assert {:hit, _, ^boss, ^player, 1, @yeti_swing, {_, _, over, _, _, _, _}} =
               note(ctx.key, :hit)

      assert over > 0
      assert {:death, _, ^player, ^boss} = note(ctx.key, :death)
      Instance.resurrect(ctx.zone, player, BezgelorWorld.Death.flag(:wake_here))
      assert {:alive, _, ^player} = note(ctx.key, :alive)
    end

    test "a heal: what it gave, what was too much, and the spell", ctx do
      medic = fighter(ctx, 4_004, class: 4, position: ahead(@pos, :math.pi(), 4.0))
      instance(ctx)
      %{player: player} = ctx
      {:ok, %{id: triage}} = Store.get_spell4_for_tier(@triage, 1)
      set_health(ctx, player, 1_000)
      free_cast(ctx, medic, triage, player)

      assert {:heal, _, ^medic, ^player, given, 0, ^triage, {0, crit?, false, _multi?}} =
               note(ctx.key, :heal, &(elem(&1, 3) == player))

      assert is_boolean(crit?)
      assert given > 0

      # (with 10 health missing nearly all of it is too much)
      Process.sleep(1_500)
      set_health(ctx, player, player(ctx.zone, player).max_health - 10)
      free_cast(ctx, medic, triage, player)

      assert {:heal, _, ^medic, ^player, few, 0, ^triage, {over, _, false, _}} =
               note(ctx.key, :heal, &(elem(&1, 3) == player))

      assert few <= 10 and over > 0
    end

    test "an interrupted cast: who stopped whom", ctx do
      medic = fighter(ctx, 4_005, class: 4)
      instance(ctx)
      boss = foe(ctx)

      :sys.replace_state(via(ctx.zone), fn state ->
        unit =
          Instance.spell_world(state).unit.(medic)
          |> Map.update(:vitals, %{6 => 1}, &Map.put(&1, 6, 1))

        {caster, _} =
          Caster.cast(
            state.player_info[medic].caster,
            %{spell4_id: @recharge, target_id: medic},
            unit,
            System.monotonic_time(:millisecond)
          )

        put_in(state.player_info[medic].caster, caster)
      end)

      assert Caster.casting_spell4_id(zone_state(ctx.zone).player_info[medic].caster) == @recharge

      stun = %{
        effect_unique_id: 1,
        effect_id: 0,
        spell4_id: @yeti_swing,
        type: 4,
        cc_state: 0,
        caster_guid: boss,
        duration: 2_000,
        persistence: []
      }

      send(
        via(ctx.zone),
        {:creature_spell_impact, boss, medic, [{:apply_aura, medic, stun}], nil}
      )

      assert {:interrupt, _, ^boss, ^medic, @recharge} = note(ctx.key, :interrupt)
    end

    test "health once a second, only of those it changed for, and which bosses fight", ctx do
      instance(ctx)
      %{player: player} = ctx
      boss = foe(ctx)
      assert {:health, _, [{^player, 100}], []} = note(ctx.key, :health)
      CreatureManager.damage_creature(ctx.world_id, boss, player, 250_000)
      assert {:health, _, [{^boss, 75}], [^boss]} = note(ctx.key, :health)

      assert for({_, {:health, _, _, _} = n} <- notes(2_500), do: n) == [],
             "said again though nothing changed"
    end

    test "an unknown process is told everybody again, before the notes of the tick", ctx do
      instance(ctx)
      %{player: player} = ctx
      boss = foe(ctx)
      CreatureManager.damage_creature(ctx.world_id, boss, player, 100)
      assert_receive {:run, _, _, pid}, 5_000
      assert {:hit, _, _, _, 100, _, _} = note(ctx.key, :hit)
      notes()
      Process.exit(pid, :kill)
      Process.sleep(300)
      CreatureManager.damage_creature(ctx.world_id, boss, player, 200)
      assert_receive {:run, _, _, other} when other != pid, 5_000
      kinds = for {_, note} <- notes(1_000), do: put_elem(note, 1, 0)
      assert [{:here, 0, [^player]} | kinds] = kinds

      assert Enum.sort(Enum.take(kinds, 2)) ==
               Enum.sort([{:enter, 0, player, 4_001, 1, 50}, {:unit, 0, boss, @boss, true}])

      assert {:hit, 0, player, boss, 200, nil, nil} in kinds
    end
  end

  describe "an instance that was completed" do
    test "is said once a script says so, and not when it failed", ctx do
      RunHooks.attach()
      on_exit(fn -> :telemetry.detach(RunHooks) end)
      fighter(ctx, 4_001)
      watch(ctx.zone, {:instance, [@boss]})

      say = fn outcome ->
        in_zone(ctx.zone, fn _ ->
          Bezgelor.Events.emit(:instance_completed, %{
            character_id: 4_001,
            world_id: ctx.world_id,
            outcome: outcome
          })
        end)
      end

      say.("failure")
      assert for({_, {:completed, _}} = n <- notes(), do: n) == []
      say.("success")
      assert {:completed, _} = note(ctx.zone, :completed)
    end

    test "what a run is told about itself: the place, the version, and who leads the group",
         ctx do
      fighter(ctx, 4_001)
      watch(ctx.zone, {:instance, [@boss]})
      assert_receive {:run, _, about, _}, 5_000
      {world_id, instance_id} = ctx.zone

      assert %{
               world_id: ^world_id,
               instance_id: ^instance_id,
               kind: :instance,
               difficulty: 0,
               version: version,
               leader: leader
             } = about

      assert is_binary(version) and version != ""
      assert leader.([4_001]) == nil
      {:ok, _} = Group.Manager.form_group([4_001, 4_002], 4_002)

      on_exit(fn ->
        for id <- [4_001, 4_002], do: Group.Manager.leave_group(id, Group.Manager.group_id(id))
      end)

      assert leader.([4_001, 4_002]) == 4_002
      assert leader.([4_001]) == nil
    end
  end

  describe "at a world boss" do
    # The key of the run about this boss.
    defp run(ctx, boss), do: Tuple.insert_at(ctx.zone, 2, boss)

    defp who(notes, key),
      do: for({^key, {:enter, _, guid, _, _, _}} <- notes, uniq: true, do: guid)

    test "only its fight is in the run: not what others do close by", ctx do
      watch(ctx.zone, {:bosses, [@boss]})
      [fighter, bystander] = for id <- [4_101, 4_102], do: fighter(ctx, id)
      boss = foe(ctx)
      wolf = foe(ctx, creature_id: 11_441)
      CreatureManager.damage_creature(ctx.world_id, wolf, bystander, 300)
      swing(ctx, wolf, bystander)
      assert notes(1_000) == [], "a run without the boss"

      CreatureManager.damage_creature(ctx.world_id, boss, fighter, 400)
      CreatureManager.damage_creature(ctx.world_id, wolf, bystander, 300)
      swing(ctx, wolf, bystander)
      notes = notes(1_500)
      assert who(notes, run(ctx, boss)) == [fighter]
      assert Enum.map(notes, &elem(&1, 0)) |> Enum.uniq() == [run(ctx, boss)]
      assert [400] = for({_, {:hit, _, _, _, n, _, _}} <- notes, do: n)
      assert_receive {:run, _, %{kind: :bosses, boss: @boss}, _}
    end

    test "a creature the boss brought is on its side", ctx do
      watch(ctx.zone, {:bosses, [@boss]})
      player = fighter(ctx, 4_103)
      boss = foe(ctx)

      for {mark, id} <- [summon: 26_762, add_of: 26_763] do
        cloud = foe(ctx, creature_id: id)
        :ok = Instance.update_creature(ctx.zone, cloud, &put_in(&1.spawn_def[mark], boss))
        swing(ctx, cloud, player)
        assert {:hit, _, ^cloud, ^player, _, _, _} = note(run(ctx, boss), :hit)
      end
    end

    test "who heals a fighter is in it, who heals a bystander isn't", ctx do
      watch(ctx.zone, {:bosses, [@boss]})
      behind = ahead(@pos, :math.pi(), 4.0)
      fighter = fighter(ctx, 4_104)
      bystander = fighter(ctx, 4_105)

      [healer, other, second] =
        for id <- [4_106, 4_107, 4_108], do: fighter(ctx, id, class: 4, position: behind)

      boss = foe(ctx)
      CreatureManager.damage_creature(ctx.world_id, boss, fighter, 400)
      {:ok, %{id: triage}} = Store.get_spell4_for_tier(@triage, 1)
      for guid <- [fighter, bystander], do: set_health(ctx, guid, 1_000)
      # (Triage heals whoever stands in its telegraph; the potion heals whoever drinks it)
      free_cast(ctx, other, 34_985, other)
      set_health(ctx, other, 1_000)
      in_zone(ctx.zone, fn state -> RunHooks.healed(state, other, bystander, 50, 0) end)
      in_zone(ctx.zone, fn state -> RunHooks.healed(state, healer, fighter, 60, 0) end)

      in_zone(ctx.zone, fn state ->
        RunHooks.healed_by(state, healer, fighter, %{spell4_id: triage}, {5, false, false, false})
      end)

      # (the healer counts as a fighter from then on, and so does who heals the healer)
      in_zone(ctx.zone, fn state -> RunHooks.healed(state, second, healer, 70, 0) end)
      notes = notes(1_500)
      assert Enum.sort(who(notes, run(ctx, boss))) == Enum.sort([fighter, healer, second])

      assert [
               {:heal, _, ^healer, ^fighter, 60, 0, ^triage, {5, false, false, false}},
               {:heal, _, ^second, ^healer, 70, 0, nil, nil}
             ] = for({_, {:heal, _, _, _, _, _, _, _} = n} <- notes, do: n)
    end

    test "two bosses at once are two runs, and a player is in one of them at a time", ctx do
      watch(ctx.zone, {:bosses, [@boss, @other_boss]})
      [one, two] = for id <- [4_108, 4_109], do: fighter(ctx, id)
      boss = foe(ctx)
      other = foe(ctx, creature_id: @other_boss)
      CreatureManager.damage_creature(ctx.world_id, boss, one, 100)
      CreatureManager.damage_creature(ctx.world_id, other, two, 200)
      notes = notes(1_500)
      assert who(notes, run(ctx, boss)) == [one]
      assert who(notes, run(ctx, other)) == [two]

      CreatureManager.damage_creature(ctx.world_id, other, one, 300)
      notes = notes()
      assert {run(ctx, boss), one} in for({key, {:leave, _, guid}} <- notes, do: {key, guid})
      assert who(notes, run(ctx, other)) == [one]
    end

    test "a player who does nothing for a minute is out, and a fight nobody is in has no list",
         ctx do
      watch(ctx.zone, {:bosses, [@boss]})
      player = fighter(ctx, 4_110)
      boss = foe(ctx)
      CreatureManager.damage_creature(ctx.world_id, boss, player, 100)
      assert who(notes(), run(ctx, boss)) == [player]

      in_zone(ctx.zone, fn _ ->
        Process.put(:bezgelor_runs_members, %{player => {run(ctx, boss), Notes.now() - 60_001}})
      end)

      assert {:leave, _, ^player} = note(run(ctx, boss), :leave)
      eventually(fn -> in_zone(ctx.zone, fn _ -> Notes.keys() end) == [] end)
    end
  end

  describe "off" do
    test "a zone that takes no notes sends none and marks no hit", ctx do
      player = fighter(ctx, 4_201)
      boss = foe(ctx)
      CreatureManager.damage_creature(ctx.world_id, boss, player, 100)
      swing(ctx, boss, player)
      source = %{spell4_id: 1}
      assert in_zone(ctx.zone, fn _ -> RunHooks.detail(source, %{}, false) end) == source
      assert notes() == []
      refute_received {:run, _, _, _}
    end

    test "switched off and on again while the zone runs", ctx do
      player = fighter(ctx, 4_202)
      watch(ctx.zone, {:instance, [@boss]})
      boss = foe(ctx)
      Runs.switch(:all, false)
      Process.sleep(1_500)
      notes()
      CreatureManager.damage_creature(ctx.world_id, boss, player, 100)
      assert notes(1_500) == []
      Runs.switch(:all, true)
      Process.sleep(1_500)
      CreatureManager.damage_creature(ctx.world_id, boss, player, 200)
      assert {:hit, _, ^player, ^boss, 200, _, _} = note(ctx.zone, :hit)
    end
  end

  describe "which zones take notes (zone_loaded/1)" do
    defp mode(world_id) do
      Task.async(fn ->
        RunHooks.zone_loaded(%{zone_id: world_id, instance_id: 7})
        Notes.watching()
      end)
      |> Task.await()
    end

    test "dungeons and expeditions, with their bosses" do
      # Stormtalon's Lair; Aethros is one of its bosses.
      assert {:instance, {382, 7}, bosses} = mode(382)
      assert 17_166 in bosses
      # Deep Space Exploration
      assert {:instance, _, _} = mode(2_188)
    end

    test "a world with world bosses, unless they are switched off" do
      # Algoroc's world has Kraggar.
      assert {:bosses, {51, 7}, bosses} = mode(51)
      assert MapSet.size(bosses) > 0
      Runs.switch(:world_bosses, false)
      assert mode(51) == nil
      assert {:instance, _, _} = mode(382)
    end

    test "no raid, no battleground, no world without a boss" do
      for doc <- BezgelorData.Instances.all(),
          doc["kind"] in ~w(raid adventure pvp tutorial micro),
          do: assert(mode(doc["world_id"]) == nil)

      assert mode(960_001) == nil
    end
  end
end
