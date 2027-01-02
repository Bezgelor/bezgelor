defmodule BezgelorWorld.Combat.CreatureAbilityKitsTest do
  @moduledoc """
  Creatures of the open world no capture and no page of the levelling zones lists cast the spells of their kit
  (`creature_ability_kits.json`, issue #232), on the shipped data in a real zone instance: a
  Warpwood Splintertooth of Wilderrun (Creature2 27506, a level 35 Stumpkin) casts Root
  Eruption (35400, a 2.2 s cast), which other Stumpkins are known to cast. Before, it only
  swung its auto-attack.

  What an ability may take from a player of the creature's level is limited (docs/design/designed-values.md); the tool
  works that out with its own port of the damage formula, and here the server's own code checks it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{CreatureAbilities, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.EncounterSim.Kit
  alias BezgelorWorld.Spell.{CastMethod, DamageCalculator, PlayerProperties, Prerequisite}
  alias BezgelorWorld.Zone.{CreatureAbilityRotation, CreatureCombat, Instance}

  @splintertooth 27506
  @root_eruption 35400
  @pos {1000.0, 10.0, 1000.0}

  setup do
    CreatureAbilities.reload()
    on_exit(&CreatureAbilities.reload/0)
  end

  # The Spell4 id of a ServerSpellStart (after the uint32 cast id, 18 bits).
  defp started?({:server_spell_start, data}, spell4) do
    {:ok, _cast_id, r} = data |> PacketReader.new() |> PacketReader.read_uint32()
    match?({:ok, ^spell4, _}, PacketReader.read_bits(r, 18))
  end

  defp started?(_packet, _spell4), do: false

  test "a creature of a kit casts it in a fight and swings between" do
    packet_log()
    {zone, world_id} = start_zone()
    # A player who outlives the fight: the zone works out the health from the level.
    player = enter_player(zone, 1, position: @pos, yaw: 0.0, level: 50)
    full = player(zone, player).health

    creature =
      spawn_creature(world_id, ahead(@pos, 0.0, 3.0),
        creature_id: @splintertooth,
        level: 35,
        health: 1_000_000
      )

    view(creature, zone_state(zone).player_info[player].connection)
    flush_sent()
    Instance.creature_enter_combat(zone, creature, player)

    eventually(
      fn -> Enum.any?(collect(200, 1), &started?(&1, @root_eruption)) end,
      12_000,
      "the creature never cast its ability"
    )

    eventually(fn -> player(zone, player).health < full end, 6_000, "never hit")
    assert_consistent(zone)
  end

  # Dominion units of the Temple of Osiric (Galeras, level 21), whose lists are from the archive's public copy: a Front
  # Gunner and an Advance Sharpshooter with a heavy gun, an Advance Scout and a Forward Dragoon with a sword, a Field
  # Commander with a hammer. They only swung.
  for {name, id} <- [
        {"Front Gunner", 23_771},
        {"Advance Sharpshooter", 61_719},
        {"Advance Scout", 23_773},
        {"Forward Dragoon", 61_718},
        {"Field Commander", 61_759}
      ] do
    test "a Dominion #{name} of the Temple of Osiric casts an ability in a fight" do
      packet_log()
      {zone, world_id} = start_zone()
      player = enter_player(zone, 1, position: @pos, yaw: 0.0, level: 50)

      creature =
        spawn_creature(world_id, ahead(@pos, 0.0, 3.0),
          creature_id: unquote(id),
          level: 21,
          health: 1_000_000
        )

      view(creature, zone_state(zone).player_info[player].connection)
      flush_sent()
      Instance.creature_enter_combat(zone, creature, player)
      spells = CreatureAbilities.spell_ids(unquote(id))

      eventually(
        fn ->
          Enum.any?(collect(200, 1), fn packet -> Enum.any?(spells, &started?(packet, &1)) end)
        end,
        12_000,
        "the creature never cast an ability"
      )

      assert_consistent(zone)
    end
  end

  test "no kit is empty once the world has left out swings and hits without a warning" do
    kits =
      for {id, {source, _spells}} when source in [:kit, :page] <- CreatureAbilities.index(),
          do: id

    assert length(kits) > 1_000

    silent =
      for id <- kits,
          CreatureAbilityRotation.for_creature(id, CreatureCombat.auto_attacks(id)) == [],
          do: id

    assert silent == []
  end

  # Spell4Effects types: Transference, Damage, DistanceDependentDamage, DistributedDamage; Proxy.
  @damages [0x05, 0x08, 0x0C, 0x21]
  @proxy 0x1A
  @hits_others 0x6
  @all_phases 0xFFFFFFFF
  # Every hit is rounded to a whole number.
  @rounding 0.005

  defp caster(creature_id, row, level) do
    health = CreatureProperties.max_health(creature_id, level)

    %{
      type: :creature,
      entity_type: 0,
      creature_id: creature_id,
      creature_difficulty: row.creature2DifficultyId,
      level: level,
      health: health,
      max_health: health,
      shield: 0,
      max_shield: 0,
      properties: CreatureProperties.properties(creature_id, level)
    }
  end

  # An Esper in quest gear, whom a hit takes the largest share from: no shield, no deflect, no glance.
  defp victim(level) do
    gear = Kit.gear(3, level, :quest)
    properties = PlayerProperties.for_character(%{class: 3, level: level, equipped: gear}, gear)
    health = PlayerProperties.max_health(properties)

    %{
      type: :player,
      entity_type: 20,
      level: level,
      health: health,
      max_health: health,
      shield: 0,
      max_shield: 0,
      properties: Map.merge(properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})
    }
  end

  # The value itself, as the tool counts it, and every chance missed.
  defp plain_roll(95, _high), do: 100
  defp plain_roll(_low, high), do: high

  # The damage rows of each execution of this caster's cast, and whether all of them hit the same place (the tool looks
  # for the worst spot of one whose phases do not); nil for a spell that casts others or ticks.
  defp strikes(spell4_id, caster) do
    {:ok, spell} = Store.get(:spells, spell4_id)
    effects = Store.get_spell4_effects(spell4_id)

    rows =
      for effect <- effects,
          effect.effectType in @damages,
          Bitwise.band(Map.get(effect, :targetFlags) || 0, @hits_others) != 0,
          Prerequisite.met?(Map.get(effect, :prerequisiteIdCasterApply, 0), caster),
          do: effect

    if Enum.all?(effects, &(&1.effectType != @proxy)) and
         Enum.all?(rows, &((Map.get(&1, :tickTime) || 0) == 0)) do
      schedule = CastMethod.schedule(spell, 0)

      steps =
        for %{phase: phase} <- schedule.steps,
            do: Enum.filter(rows, &CastMethod.in_phase?(&1, phase))

      steps = Enum.reject(steps, &(&1 == []))
      telegraphs = Store.get_spell4_telegraphs(spell4_id)
      {length(steps) == 1 or Enum.all?(telegraphs, &(&1.phaseFlags == @all_phases)), steps}
    end
  end

  test "no hit and no cast takes more than the limits: 25 and 50 %, from rank Prime 40 and 80 %" do
    checked =
      for {id, {source, spells}} when source in [:kit, :page] <- CreatureAbilities.index(),
          {:ok, row} = Store.get_creature_full(id),
          level = row.maxLevel |> max(row.minLevel) |> min(50) |> max(1),
          caster = caster(id, row, level),
          spell <- spells,
          {same_place?, [_ | _] = steps} <- [strikes(spell, caster)] do
        victim = victim(level)

        hits =
          for rows <- steps do
            Enum.sum(
              for effect <- rows do
                {:hit, hit} =
                  DamageCalculator.calculate(caster, victim, effect, random: &plain_roll/2)

                hit.adjusted_damage / victim.max_health
              end
            )
          end

        whole = if same_place?, do: Enum.sum(hits)
        {id, spell, row.creature2DifficultyId, Enum.max(hits), whole}
      end

    too_much =
      for {_id, _spell, rank, hit, whole} = one <- checked,
          {most_hit, most_cast} = if(rank >= 6, do: {0.40, 0.80}, else: {0.25, 0.50}),
          hit > most_hit + @rounding or (whole || 0) > most_cast + @rounding,
          do: one

    assert too_much == []
    # Of the 1,726 pairs, those of a spell that casts others or ticks are left to the tool.
    assert length(checked) > 800
    assert Enum.count(checked, &elem(&1, 4)) > 350
  end
end
