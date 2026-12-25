defmodule BezgelorWorld.Zone.Hazards do
  @moduledoc """
  Hazard units (lasers, traps, falling rock, cactoids) cast their spell while a player is in reach.

  Such a unit is at peace with players, is drawn as an object or has no attack of its own, so it
  never enters a fight, and a creature casts only in one: an idle hazard did nothing unless a
  script drove it (reports 551, 1058 and 1152).

  The rule is ours (designed; docs/design/designed-values.md, Hazards): the client tables hold
  the spells but not which unit casts one when. Each entry of the list was checked on its own:
  the spell is the unit's recorded ability (`BezgelorData.CreatureAbilities.spell_ids/1`; the Strainpod's
  and the Strain Mine's only by their spell base's names, "Strainpod Proximity" and "Strain Mine", the Land Mine's by the
  ability its archived page names, "Land Mine Proximity"), and a
  zone test shows that the cast hurts a player in reach. Reach and period are designed values.

  The Exile Mine (24251, spell 30674) is left out: a trigger on proximity also catches the player
  who is disarming it (quest 5593), and how close retail let a player come is not known.

  A hazard casts nothing while a script runs it, while it fights, dies or casts, or at a player
  who is dead, still loading or more than `@height_band` m above or below it. Who the spell hurts
  is the spell's and the faction rules' business (`Faction.units_hostile?/2`).
  """

  alias BezgelorWorld.Zone.CreatureCombat

  @height_band 3.0

  # Creature2 id => the spell, the ground distance (m, plus the player's hit radius) at which
  # the unit casts it, and the least time between its casts (ms). The cast is aimed at the
  # player in reach, or at the unit itself when its spell has a telegraph the client draws on
  # the primary target (`at_self?/1`).
  @hazards %{
    # Eldan Security Beam, the moving spot on the floor: Exo-Lab 71 (Everstar), Celestion.
    36_198 => %{spell: 35_998, reach: 2.0, every_ms: 1_000},
    33_874 => %{spell: 35_998, reach: 2.0, every_ms: 1_000},
    # Snap Trap (Celestion): the cast takes the trap away after 7 s.
    31_507 => %{spell: 46_537, reach: 1.5, every_ms: 10_000},
    # Strain Mine (Western Grimvault, Boiling Cauldron; the Demolition Expert challenge 658, "Set off
    # Strain Mines without getting hit"; GitHub #2067): coming near one sets off Strain Mine - C658
    # (41567: 2 s cast, 15 m telegraph, damage to the players in it, and 200% of its own health to the
    # mine). Not a recorded ability: the spell's base is named for the mine, no table links them.
    39_679 => %{spell: 41_567, reach: 3.0, every_ms: 10_000},
    # Elderoot Tendril (Everstar): the ground strike, 2 s warning.
    52_367 => %{spell: 54_518, reach: 6.0, every_ms: 6_000},
    # Falling rock (Celestion): the marked spot, 3 s warning.
    39_598 => %{spell: 38_114, reach: 2.5, every_ms: 8_000},
    # Lightning strike (Celestion): the marked spot, 2.5 s warning.
    38_674 => %{spell: 41_004, reach: 2.5, every_ms: 8_000},
    # Everstar Bee Swarm: stings for 6 s.
    46_431 => %{spell: 45_211, reach: 3.0, every_ms: 6_000},
    # Cactoid (Deradune; The Defile): Spines of Shezka, a 1 s cast whose 4 m circle poisons
    # and snares for 10 s. Hostile, but with no attack of its own it never starts a fight.
    23_155 => %{spell: 29_862, reach: 4.0, every_ms: 8_000},
    48_281 => %{spell: 46_676, reach: 4.0, every_ms: 8_000},
    # Strainpod of Vitara's Refuge (Wilderrun; Clearing the Air 7790, the Podsweeper challenge 683,
    # "Destroy Strainpods while avoiding blasts"; GitHub #1955): stepping onto one sets off Strainpod
    # Proximity (42183: 1.25 s cast, 5 m telegraph, damage and a knock-up; the pod despawns itself
    # 400 ms later). Not a recorded ability: the spell's base is named for the pod, no table links them.
    # Destroying a pod from its 4 m activate range stays safe.
    39_170 => %{spell: 42_183, reach: 1.5, every_ms: 10_000},
    # Land Mine of the Volatile Field (Malgrave; Buried Shinies! Exploding Mines! 7149, GitHub #3465): Land Mine
    # Proximity (39279: 1.25 s cast, 5 m telegraph, a knock-up at once, damage 250 ms and DespawnUnit 400 ms after the
    # cast). In a retail recording (https://www.youtube.com/watch?v=hT6By_uK4Sc&t=1194) a player who comes within the
    # circle's 5 m sets one off, who runs on is out of it in time, and the mines beside it stay.
    34_807 => %{spell: 39_279, reach: 5.0, every_ms: 10_000},
    # Rage Logic's Fire Hazard and Electrified Puddle (the Ragebot factory, Axiom's control room; GitHub #356): the
    # burn "w1627 - Flame Spout" (3 m) and the shock "w1627 - Puddle Shock" (4 m), each a fifth or a tenth of the
    # maximum health. The spells are named for them, no table links them; the reach and the pause are guesses.
    32_376 => %{spell: 35_914, reach: 1.5, every_ms: 2_000},
    32_377 => %{spell: 35_913, reach: 2.0, every_ms: 2_000}
  }

  @doc "The designed hazard list."
  @spec all() :: %{non_neg_integer() => map()}
  def all, do: @hazards

  @doc "Is this creature state a hazard on the list that no script runs?"
  @spec hazard?(map()) :: boolean()
  def hazard?(%{entity: %{creature_id: id}} = c),
    do: Map.has_key?(@hazards, id) and not Map.has_key?(c, :script_flags)

  def hazard?(_), do: false

  @doc """
  The cast an idle hazard makes now, if any: `{creature_state, [{guid, request}]}`.
  `players` is the zone's players as `CreatureCombat` sees them.
  """
  @spec cast(map(), map(), integer()) :: {map(), [{non_neg_integer(), map()}]}
  def cast(creature_state, players, now) do
    with true <- ready?(creature_state, now),
         hazard = Map.fetch!(@hazards, creature_state.entity.creature_id),
         position = CreatureCombat.current_position(creature_state, now),
         {guid, player} <- nearest(players, position, hazard.reach) do
      {Map.put(creature_state, :hazard_ready_at, now + hazard.every_ms),
       [{creature_state.entity.guid, request(hazard, creature_state.entity.guid, guid, player)}]}
    else
      _ -> {creature_state, []}
    end
  end

  defp ready?(c, now) do
    hazard?(c) and c.ai.state not in [:combat, :evade, :dead] and (c.entity.health || 0) > 0 and
      Map.get(c, :busy) != true and (Map.get(c, :casting_until) || now) <= now and
      (Map.get(c, :hazard_ready_at) || now) <= now
  end

  defp nearest(players, {x, y, z}, reach) do
    players
    |> Enum.filter(fn {_, p} ->
      {px, py, pz} = p.position

      p.alive? and not Map.get(p, :arriving?, false) and abs(py - y) <= @height_band and
        :math.sqrt((px - x) ** 2 + (pz - z) ** 2) <= reach + p.hit_radius
    end)
    |> Enum.min_by(
      fn {_, %{position: {px, _, pz}}} -> (px - x) ** 2 + (pz - z) ** 2 end,
      fn -> nil end
    )
  end

  defp request(hazard, self, guid, player) do
    if at_self?(hazard.spell),
      do: %{spell4_id: hazard.spell, target_id: self, user_initiated: false},
      else: %{
        spell4_id: hazard.spell,
        target_id: guid,
        target_position: player.position,
        user_initiated: false
      }
  end

  # A TelegraphDamage row with targetTypeFlags 0 and neither 0x1000 nor 0x4000 is drawn by the
  # client on the spell's primary target, moving with it (WildStar64.exe 0x140546e60, the branch
  # `targetTypeFlags == 0 or & 0x2`; docs/research/2026-10-13-telegraph-rows.md), while the
  # server places it on the caster (`Spell.Caster.telegraphs/3`). Cast at the player, the
  # Strainpod's 5 m circle (42183, row 2011) followed the player who stepped on the pod while the
  # blast hit round the pod (1.2.4 test, GitHub #1955). Cast at the unit itself, both are round
  # the unit; such a spell reaches the player through its telegraph rows (Spell4Effects
  # targetFlags 0x4). Of the list only 42183 and the Land Mine's 39279 have such a row (2011, both): the others are drawn on the caster
  # (0x1), at its InitialPosition (falling rock, 0x1000) or at the field point (the tendril, 0x8),
  # and the beam's, the Snap Trap's and the Bee Swarm's hits are on the primary target itself.
  @drawn_at_position 0x1000
  @drawn_at_server_position 0x4000

  @doc "Is the hazard spell cast at the hazard itself (a telegraph the client draws on the target)?"
  @spec at_self?(non_neg_integer()) :: boolean()
  def at_self?(spell4_id) do
    spell4_id
    |> BezgelorData.Store.get_spell4_telegraphs()
    |> Enum.any?(fn row ->
      flags = Map.get(row, :telegraphDamageFlags) || 0

      (Map.get(row, :targetTypeFlags) || 0) == 0 and
        Bitwise.band(flags, @drawn_at_position) == 0 and
        Bitwise.band(flags, @drawn_at_server_position) == 0
    end)
  end
end
