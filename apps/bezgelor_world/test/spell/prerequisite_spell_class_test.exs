defmodule BezgelorWorld.Spell.PrerequisiteSpellClassTest do
  @moduledoc """
  Prerequisite type 93: the unit is under a spell of Spell4Base.spellClass `objectId` (36 a buff that can be
  dispelled, 38 a debuff that can be). It says whether a dispel has something to take: the refund of Antidote's fourth
  tier ("Dispelling a debuff with Antidote will refund the focus cost.") and the two extra hits of Expulsion's eighth
  ("... if you successfully cleanse a debuff", "... if you successfully purge a buff from a foe"), with the client's
  tables.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{AoeTargets, Auras, Caster, PlayerProperties, Prerequisite}
  alias BezgelorWorld.Test.SpellPacketDecode

  @me 0x2000_0001
  @ally 0x2000_0002
  @foe 0x4000_0001
  @other_foe 0x4000_0002
  @pos {100.0, 0.0, 100.0}

  # A Spell4 of each class.
  @buff 4
  @lasting_buff 110
  @debuff 261
  @lasting_debuff 1_231

  @under_debuff 23_731
  @under_buff 23_732

  @antidote_t4 52_480
  @antidote_refund 52_484
  @focus 15
  @expulsion_t4 50_258
  @expulsion_t8 50_262
  @expulsion_hit 58_396

  defp player(class, auras, guid \\ @me) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 50_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 50),
      alive?: true,
      class: class,
      vitals: %{@focus => 500.0, 6 => 1000.0},
      abilities: [],
      action_set: [],
      auras: auras
    }
  end

  defp foe(guid, auras) do
    %{
      guid: guid,
      type: :creature,
      entity_type: 0,
      position: BezgelorCore.Telegraph.point_for_telegraph(@pos, :math.pi() / 2, 3.0),
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 50,
      health: 5_000_000,
      max_health: 5_000_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      vitals: %{},
      interrupt_armor: 0,
      auras: auras
    }
  end

  # Cast `spell4_id` and run every execution and proxied cast.
  defp run(spell4_id, unit, units \\ []) do
    counter = :counters.new(1, [])
    all = [unit | units]

    world = %{
      units_near: fn _position, _radius -> all end,
      unit: fn guid -> Enum.find(all, &(&1.guid == guid)) end,
      random: fn _low, high -> high end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }

    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: spell4_id}, unit, 0)
    drain(caster, unit, actions, [], world)
  end

  defp drain(_caster, _unit, [], done, _world), do: Enum.reverse(done)

  defp drain(caster, unit, [action | rest], done, world) do
    {caster, more} =
      case action do
        {:schedule, delay, id} -> Caster.execute(caster, id, unit, delay, world)
        {:delayed_cast, delay, request} -> Caster.cast(caster, request, unit, delay)
        _ -> {caster, []}
      end

    drain(caster, unit, rest ++ more, [action | done], world)
  end

  defp started(actions, spell4_id) do
    for {_, :server_spell_start, bytes} <- actions,
        %{spell4_id: ^spell4_id} = start <- [SpellPacketDecode.start(bytes)],
        do: start
  end

  defp refunds(actions), do: for({:modify_vital, @me, @focus, n} <- actions, n > 0, do: n)

  # The units the extra hit went at, one entry a hit.
  defp extra_hits(actions) do
    for {_, :server_spell_go, bytes} <- actions,
        go = SpellPacketDecode.go(bytes),
        target <- go.targets,
        Enum.any?(target.effects, &(&1.spell4_effect_id == 139_682)),
        do: target.unit_id
  end

  defp dispels(actions),
    do:
      for(
        {:remove_auras, guid, {:spell_class, class}, :dispelled, _} <- actions,
        do: {guid, class}
      )

  test "the four auras of these tests are one of each class" do
    assert [36, 37, 38, 39] ==
             Enum.map([@buff, @lasting_buff, @debuff, @lasting_debuff], &Auras.spell_class/1)
  end

  describe "the condition" do
    test "holds under a spell of the class it names, and under no other" do
      for {id, holds} <- [
            {@under_debuff, @debuff},
            {43_043, @debuff},
            {@under_buff, @buff},
            {24_119, @buff},
            {43_044, @buff}
          ] do
        assert Prerequisite.handled?(id)

        for aura <- [@buff, @lasting_buff, @debuff, @lasting_debuff] do
          assert Prerequisite.met?(id, %{auras: [aura]}) == (aura == holds),
                 "prerequisite #{id} under #{aura}"
        end

        refute Prerequisite.met?(id, %{auras: []})
        refute Prerequisite.met?(id, %{})
        assert Prerequisite.met?(id, %{auras: [@lasting_buff, holds, @lasting_debuff]})
      end
    end
  end

  describe "Antidote's fourth tier" do
    test "gives the Focus back when the Medic has a debuff it dispels" do
      actions = run(@antidote_t4, player(4, [@debuff]))

      assert [_] = started(actions, @antidote_refund)
      assert refunds(actions) == [34]
      assert {@me, 38} in dispels(actions)
    end

    test "gives nothing back with no debuff, or with none it can dispel" do
      for auras <- [[], [@lasting_debuff], [@buff]] do
        actions = run(@antidote_t4, player(4, auras))

        assert [_] = started(actions, @antidote_t4)
        assert refunds(actions) == [], "refunded under #{inspect(auras)}"
      end
    end
  end

  describe "Expulsion's eighth tier" do
    test "hits once and no more with nothing to cleanse or purge" do
      for {mine, theirs} <- [{[], []}, {[@lasting_debuff], [@lasting_buff]}, {[@buff], [@debuff]}] do
        actions = run(@expulsion_t8, player(1, mine), [foe(@foe, theirs)])

        assert [_] = started(actions, @expulsion_t8)

        assert extra_hits(actions) == [],
               "extra hit with #{inspect(mine)} on the Warrior, #{inspect(theirs)} on the foe"
      end
    end

    test "a cleanse alone adds one hit on every foe" do
      actions = run(@expulsion_t8, player(1, [@debuff]), [foe(@foe, []), foe(@other_foe, [])])

      assert Enum.sort(extra_hits(actions)) == [@foe, @other_foe]
    end

    test "a purge alone adds one hit, on the foe that had the buff" do
      actions = run(@expulsion_t8, player(1, []), [foe(@foe, [@buff]), foe(@other_foe, [])])

      assert extra_hits(actions) == [@foe]
    end

    test "a cleanse and a purge add two" do
      actions = run(@expulsion_t8, player(1, [@debuff]), [foe(@foe, [@buff])])

      assert extra_hits(actions) == [@foe, @foe]
      assert {@me, 38} in dispels(actions)
      assert {@foe, 36} in dispels(actions)
    end

    test "the fourth tier has no extra hit" do
      actions = run(@expulsion_t4, player(1, [@debuff]), [foe(@foe, [@buff])])

      assert [_] = started(actions, @expulsion_t4)
      assert started(actions, @expulsion_hit) == []
    end
  end

  # Spell4 prerequisiteIdAoePreferredTarget 43043: the allies with a debuff to dispel come first.
  test "Antidote takes an ally with a debuff ahead of nearer allies without one" do
    {:ok, spell4} = BezgelorData.Store.get(:spells, @antidote_t4)
    count = BezgelorData.Store.spell4_aoe_target_constraints(@antidote_t4).targetCount
    {x, y, z} = @pos

    near =
      for n <- 1..count, do: %{player(4, [@lasting_debuff], @ally + n) | position: {x + n, y, z}}

    far = %{player(4, [@debuff], @ally) | position: {x + 20.0, y, z}}

    chosen =
      AoeTargets.limit(%{spell4: spell4}, player(4, []), near ++ [far], fn _, _ -> false end)

    assert length(chosen) == count
    assert @ally in Enum.map(chosen, & &1.guid)
  end
end
