defmodule BezgelorWorld.Spell.CritProcsTest do
  @moduledoc """
  Procs on a critical (Spell.Procs trigger 145) and the Warrior's Breaching Strikes, which
  needs the Fluff 54378 that the Warrior's "On Start" passive 46707 gives on a critical hit
  (Spell4Effects 112765) and that nothing else grants (cast prerequisite 22726, type 15).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, ForcedAction, PlayerProperties, Prerequisite, Procs}
  alias BezgelorWorld.Zone.SpecHooks

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5

  # Warrior: Kick (its own damage row, no missile).
  # Smackdown's hit (Spell4 29541); Kick never crits (DamageCalculator.hit_rules/1).
  @smackdown_hit 15_997
  @on_start 46_707
  @breaching_fluff 54_378
  @spellslinger_start 69_704
  @flame_burst 30_666
  @flame_fluff 69_706

  defp warrior(auras, crit_rating \\ 100_000.0) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 10,
      health: 600,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      # A crit chance rating far above the cap by default: every roll is a crit.
      properties: PlayerProperties.base(1, 10) |> Map.put(34, crit_rating),
      alive?: true,
      class: 1,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: auras
    }
  end

  # No deflect, glance or crit avoidance (as `CombatCase.spawn_creature/3`'s luck: false).
  defp enemy do
    %{
      guid: 0x4000_0001,
      type: :creature,
      entity_type: 0,
      position: Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, 2.0),
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 3,
      health: 50_000,
      max_health: 50_000,
      shield: 0,
      max_shield: 0,
      properties: %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0, 34 => 0.0, 102 => 0.0},
      alive?: true,
      vitals: %{}
    }
  end

  # Variance 100%; every 1-in-10,000 roll gives `roll` (1: crits land, 10,000: none do).
  defp world(units, roll) do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> roll
        0, _total -> 0
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  # Cast and run every execution; the actions of the cast and of them.
  defp cast_and_execute(unit, request, foe, roll) do
    {c, actions} = Caster.cast(Caster.new(), request, unit, 0)
    run(c, actions, unit, world([foe], roll), actions)
  end

  defp run(c, [], _unit, _world, acc), do: {c, acc}

  defp run(c, [{:schedule, delay, id} | rest], unit, world, acc) do
    {c, more} = Caster.execute(c, id, unit, delay, world)
    run(c, rest ++ more, unit, world, acc ++ more)
  end

  defp run(c, [_ | rest], unit, world, acc), do: run(c, rest, unit, world, acc)

  # A timed hit's actions wait in `{:impact, ms, unit, landed, blocked}` until it lands.
  defp landed(actions),
    do: Enum.flat_map(actions, fn {:impact, _ms, _unit, landed, _blocked} -> landed; action -> [action] end)

  defp crits(actions), do: for({:dealt_crit, _, _, _} = a <- landed(actions), do: a)

  test "a critical hit fires the attacker's procs on a critical; a normal hit does not" do
    foe = enemy()
    me = warrior([])
    request = %{spell4_base_id: @smackdown_hit, target_id: foe.guid}

    {_c, actions} = cast_and_execute(me, request, foe, 1)
    assert [{:dealt_crit, attacker, victim, _} | _] = crits(actions)
    assert {attacker, victim} == {me.guid, foe.guid}

    # No crit rating: the base chance, and the roll is the highest.
    {_c, actions} = cast_and_execute(warrior([], 0.0), request, foe, 10_000)
    assert Enum.any?(landed(actions), &match?({:damage, _, _, _}, &1))
    assert crits(actions) == []
  end

  test "Lethal's first stealth attack crits through Shred's damage proxy after stealth breaks" do
    foe = enemy()

    me =
      warrior([45_057], 0.0)
      |> Map.merge(%{
        class: 5,
        stealthed?: true,
        properties: PlayerProperties.base(5, 10) |> Map.put(34, 0.0)
      })

    {_c, passive} = cast_and_execute(me, %{spell4_id: 45_057, user_initiated: false}, foe, 9_999)

    assert [listener] =
             for(
               {:apply_aura, guid, %{effect_id: 147_119} = aura} <- passive,
               guid == me.guid,
               do: aura
             )

    {stance_auras, _events} = Auras.add(%{}, listener, 0)
    assert {^stance_auras, [], []} = Procs.fire(stance_auras, :left_stealth, me.guid, nil, 0)

    assert {_auras, _events, [{holder, %{spell4_id: 60_724} = proc_request}]} =
             Procs.fire(stance_auras, :entered_stealth, me.guid, nil, 0, random: fn -> 0.0 end)

    assert holder == me.guid
    {_c, buff} = cast_and_execute(me, proc_request, foe, 9_999)

    assert [aura] =
             for(
               {:apply_aura, guid, %{effect_id: 146_910} = aura} <- buff,
               guid == me.guid,
               do: aura
             )

    {auras, _events} = Auras.add(%{}, aura, 0)
    me = Map.put(me, :forced_actions, ForcedAction.auras(auras))

    # Shred's parent 38765 is not in direct-attack group 333. Its damage child 38767 is.
    refute 333 in Store.get_spell4_groups(38_765)
    assert 333 in Store.get_spell4_groups(38_767)
    request = %{spell4_id: 38_765, target_id: foe.guid}

    {caster, start} = Caster.cast(Caster.new(), request, me, 0)
    assert {:cast_started, me.guid, 38_765, true} in start

    visible = %{me | stealthed?: false}
    after_break = %{visible | forced_actions: %{}}
    {_caster, actions} = run(caster, start, after_break, world([foe], 9_999), start)

    # The child has one damage row, 83788, enabled in all three of its SpellPhase rows.
    target = foe.guid
    source = %{spell4_id: 38_767, root_spell4_id: 38_765}

    damage = fn actions ->
      # (a damage's source also names its damage type and whether it is periodic)
      for {:damage, ^target, amount, %{spell4_id: 38_767, root_spell4_id: 38_765}} <- landed(actions), do: amount
    end

    assert crits(actions) == List.duplicate({:dealt_crit, me.guid, target, source}, 3)
    forced_damage = damage.(actions)
    assert length(forced_damage) == 3

    for {unit, press} <- [
          {visible, request},
          {%{me | forced_actions: %{}}, request},
          {me, Map.put(request, :periodic_origin, true)}
        ] do
      {caster, start} = Caster.cast(Caster.new(), press, unit, 0)
      {_caster, actions} = run(caster, start, after_break, world([foe], 9_999), start)
      assert crits(actions) == []
      ordinary_damage = damage.(actions)
      assert length(ordinary_damage) == 3

      assert Enum.all?(Enum.zip(forced_damage, ordinary_damage), fn {forced, ordinary} ->
               ordinary > 0 and forced > ordinary
             end)
    end
  end

  # The client checks Breaching Strikes' cast prerequisite 22726 (type 15, under spell 54378)
  # and only lights the ability while the Fluff is on the player.
  test "Breaching Strikes asks for the Fluff; the proc's cast puts it on the Warrior for 6 s" do
    {:ok, %{prerequisiteTypeId0: 15, value0: @breaching_fluff}} = Store.get_prerequisite(22_726)
    {:ok, %{base_spell_id: _}} = Store.get(:spells, 32_353)
    refute Prerequisite.met?(22_726, warrior([]))
    assert Prerequisite.met?(22_726, warrior([@breaching_fluff]))

    me = warrior([])
    {c, actions} = Caster.cast(Caster.new(), %{spell4_id: @breaching_fluff, user_initiated: false}, me, 0)
    {_c, actions} = run(c, actions, me, world([], 10_000), actions)
    assert [%{spell4_id: @breaching_fluff, duration: 6_000}] = for({:apply_aura, guid, aura} <- actions, guid == me.guid, do: aura)
  end

  describe "the Warrior's On Start passive" do
    # Its Proc row: trigger 145, 54378 on the holder, 250 ms internal cooldown, dataBits05 60.
    defp passive_proc(spell4_id, times) do
      %{
        effect_unique_id: 1,
        effect_id: 112_765,
        spell4_id: spell4_id,
        type: 14,
        caster_guid: 7,
        cast_id: 1,
        duration: 0,
        proc: %{trigger: 145, spell4_id: @breaching_fluff, chance: 1.0, target: 1, cooldown_ms: 250, times: times, window_at: nil}
      }
    end

    # The Engineer's and Medic's are cast for their Multi-Hit rows only (multi_hit_test.exs).
    test "only class passives with supported rows are cast" do
      for cast <- [@on_start, 58_450, 75_261, 52_081, 70_634, @spellslinger_start],
          do: assert(SpecHooks.class_start_passive?(cast))

      # The Fluff and the Esper's instant Pyrokinetic Flame are what such passives give, not passives.
      for given <- [@breaching_fluff, 78_231], do: refute(SpecHooks.class_start_passive?(given))
    end

    test "its crit proc gives the Fluff on every critical, past its 60 'charges'" do
      {auras, _} = Auras.add(%{}, passive_proc(@on_start, 60), 0)

      auras =
        Enum.reduce(0..69, auras, fn i, auras ->
          {auras, events, casts} = Procs.fire(auras, :dealt_crit, 7, 9, i * 250)
          assert events == []
          assert [{7, %{spell4_id: @breaching_fluff, user_initiated: false}}] = casts
          auras
        end)

      assert [_] = Auras.procs(auras, 145)
    end

    test "another lasting proc is not used up either: dataBits05 1 is once per window" do
      {auras, _} = Auras.add(%{}, passive_proc(38_784, 1), 0)
      assert {auras, [], [_]} = Procs.fire(auras, :dealt_crit, 7, 9, 0)
      assert {_, [], []} = Procs.fire(auras, :dealt_crit, 7, 9, 100)
      assert {left, [], [_]} = Procs.fire(auras, :dealt_crit, 7, 9, 250)
      assert [_] = Auras.procs(left, 145)
    end
  end

  test "a Quick Draw crit readies slotted Flame Burst on the Spellslinger once every 500 ms" do
    holder = %{warrior([]) | class: 7}
    foe = enemy()

    start_spells =
      SpecHooks.aura_spells(%{class: 7}, BezgelorDb.ActionSets.new_state(), holder.level)

    assert @spellslinger_start in start_spells

    startup = %{spell4_id: @spellslinger_start, user_initiated: false}
    {_caster, actions} = cast_and_execute(holder, startup, foe, 10_000)

    crit_auras =
      for {:apply_aura, guid, %{proc: %{trigger: 145}} = aura} <- actions,
          guid == holder.guid,
          do: aura

    assert [%{effect_id: 175_756} = proc] = crit_auras
    {auras, _} = Auras.add(%{}, proc, 0)

    fire = fn auras, unit, spell, root, at ->
      Procs.fire(auras, :dealt_crit, unit.guid, foe.guid, at,
        source: %{spell4_id: spell, root_spell4_id: root},
        met?: fn id, guid, other ->
          assert {guid, other} == {unit.guid, foe.guid}
          Prerequisite.met?(id, unit, foe)
        end
      )
    end

    assert {_, [], []} = fire.(auras, holder, 43_498, 43_468, 0)

    slotted = %{holder | action_set: [@flame_burst]}
    # Quick Draw's impact belongs to group 333. Ignite's initiating spell does not.
    assert {_, [], []} = fire.(auras, slotted, 34_756, 0, 0)
    assert {auras, [], [{caster_guid, request}]} = fire.(auras, slotted, 43_498, 43_468, 0)
    assert caster_guid == slotted.guid
    # Procs.fire names the unit the proc is cast at, the caster itself included (#2206, PR #2285).
    assert request == %{spell4_id: @flame_fluff, target_id: caster_guid, user_initiated: false}

    {_caster, actions} = cast_and_execute(slotted, request, foe, 10_000)

    applied = Enum.filter(actions, &match?({:apply_aura, _, _}, &1))
    assert [{:apply_aura, ^caster_guid, %{spell4_id: @flame_fluff, duration: 5_000}}] = applied

    assert {_, [], []} = fire.(auras, slotted, 43_498, 43_468, 499)
    assert {_, [], [{^caster_guid, ^request}]} = fire.(auras, slotted, 43_498, 43_468, 500)
  end
end
