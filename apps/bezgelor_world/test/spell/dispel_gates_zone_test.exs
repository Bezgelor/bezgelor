defmodule BezgelorWorld.Spell.DispelGatesZoneTest do
  @moduledoc """
  Prerequisite type 93 in a real zone: Antidote's Focus refund at its fourth tier and Expulsion's extra hits at its
  eighth, by the spells the Medic, the Warrior and the foe are under when the ability is cast. The rule itself is tested
  in `BezgelorWorld.Spell.PrerequisiteSpellClassTest`.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Loadout, Persistence}
  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @position {1000.0, 10.0, 1000.0}
  # Spell4s of spellClass 36 (a buff), 38 and 39 (debuffs that can and cannot be dispelled).
  @buff 4
  @debuff 261
  @lasting_debuff 1_231

  @antidote 25_617
  @antidote_t4 52_480
  @antidote_refund 52_484
  @expulsion 31_155
  @expulsion_t8 50_262
  @expulsion_hit 58_396

  test "Antidote pays its Focus back only for a debuff it takes off the Medic" do
    for {id, aura, refunds} <- [{4_931, nil, 0}, {4_932, @lasting_debuff, 0}, {4_933, @debuff, 1}] do
      {zone, _world} = start_zone()
      medic = caster(zone, id, 4, @antidote, 5)
      if aura, do: put_aura(zone, medic, aura)

      cast(zone, medic, @antidote, medic, 1)
      starts = starts(id)

      assert Enum.count(starts, &(&1 == @antidote_t4)) == 1

      assert Enum.count(starts, &(&1 == @antidote_refund)) == refunds,
             "under #{inspect(aura)}: #{inspect(starts)}"

      assert auras(zone, medic, aura) == if(aura == @lasting_debuff, do: [aura], else: [])
    end
  end

  test "Expulsion hits again for a cleanse and again for a purge" do
    for {id, mine, theirs, hits} <- [
          {4_941, nil, nil, 0},
          {4_942, @lasting_debuff, @debuff, 0},
          {4_943, @debuff, nil, 1},
          {4_944, nil, @buff, 1},
          {4_945, @debuff, @buff, 2}
        ] do
      {zone, world} = start_zone()
      warrior = caster(zone, id, 1, @expulsion, 9)
      foe = spawn_creature(world, ahead(@position, 0.0, 3.0), health: 50_000_000, level: 50)
      :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
      if mine, do: put_aura(zone, warrior, mine)
      if theirs, do: :ok = Instance.update_creature(zone, foe, &with_aura(&1, theirs))

      cast(zone, warrior, @expulsion, foe, 1)
      starts = starts(id)

      assert Enum.count(starts, &(&1 == @expulsion_t8)) == 1

      assert Enum.count(starts, &(&1 == @expulsion_hit)) == hits,
             "#{inspect(mine)} on the Warrior, #{inspect(theirs)} on the foe: #{inspect(starts)}"
    end
  end

  defp caster(zone, id, class, base, rank) do
    Persistence.reset(id)
    on_exit(fn -> Persistence.reset(id) end)
    guid = enter_player(zone, id, class: class, level: 50, position: @position, health: 1_000_000)

    changes = %ClientRequestActionSetChanges{
      actions: [base],
      action_set_index: 0,
      action_tiers: [{base, rank}]
    }

    Instance.spec_request(zone, guid, {:changes, changes})
    assert Loadout.tier(zone_state(zone).player_info[guid].spec, base) == rank

    # Kinetic Energy for the Warrior's cast.
    replace(
      zone,
      &update_in(&1.player_info[guid][:vitals], fn vitals -> Map.put(vitals, 6, 1000.0) end)
    )

    flush_sent()
    guid
  end

  defp put_aura(zone, guid, spell4_id),
    do: replace(zone, &update_in(&1.player_info[guid], fn info -> with_aura(info, spell4_id) end))

  defp with_aura(holder, spell4_id) do
    aura = %{
      effect_unique_id: 9_000_001,
      spell4_id: spell4_id,
      caster_guid: 1,
      duration: 60_000,
      effect_id: 0,
      stacks: 1
    }

    {auras, _} =
      Auras.add(Map.get(holder, :auras, %{}), aura, System.monotonic_time(:millisecond))

    Map.put(holder, :auras, auras)
  end

  defp auras(zone, guid, spell4_id) do
    for %{spell4_id: ^spell4_id} <- Instance.spell_state(zone, guid).auras, do: spell4_id
  end

  defp replace({world_id, instance}, fun),
    do: :sys.replace_state(Instance.via_tuple(world_id, instance), fun)

  # The Spell4 ids of the casts the player saw start.
  defp starts(id) do
    for {:server_spell_start, bytes} <- collect(1_500, id),
        do: SpellPacketDecode.start(bytes).spell4_id
  end
end
