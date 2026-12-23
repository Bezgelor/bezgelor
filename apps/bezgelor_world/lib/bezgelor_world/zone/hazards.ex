defmodule BezgelorWorld.Zone.Hazards do
  @moduledoc """
  Hazard units (lasers, traps, falling rock, cactoids) cast their spell while a player is in reach.

  Such a unit is at peace with players, is drawn as an object or has no attack of its own, so it
  never enters a fight, and a creature casts only in one: an idle hazard did nothing unless a
  script drove it (reports 551, 1058 and 1152).

  The rule is ours (designed; docs/design/designed-values.md, Hazards): the client tables hold
  the spells but not which unit casts one when. Each entry of the list was checked on its own:
  the spell is the unit's recorded ability (`BezgelorData.CreatureAbilities.spell_ids/1`; the Strainpod's
  and the mines' only by their spell base's names, "Strainpod Proximity", "Strain Mine" and "Mine Detonation"), and a
  zone test shows that the cast hurts a player in reach. Reach and period are designed values.

  The Exile Mine of quest 5593 (24251, spell 30674) is left out: a trigger on proximity also catches the player
  who is disarming it, and how close retail let a player come is not known. The mines of quests 7079 and 7080 are on
  the list, since those say that a mine explodes; they go off well inside the distance from which they are disarmed.

  An Eldan Security Beam is not set off by the player: it holds its spell on (`hold_ms`) for as long as anyone has it
  in view, so its circle is there to be seen before it hits, and the spell takes whoever is in the circle. That is
  what its own spell says (Spell4 35997 "Eldan Security Beam - Base": no end, every 250 ms Spell4 35998 at whoever is
  in its 2 m circle; the Everstar Grove has a pair of its own, 83281 and 83282).

  Another hazard casts nothing while a script runs it, while it fights, dies or casts, or at a player
  who is dead, still loading or more than `@height_band` m above or below it. Who the spell hurts
  is the spell's and the faction rules' business (`Faction.units_hostile?/2`).
  """

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.CreatureCombat

  @height_band 3.0

  # Creature2 id => the spell, the ground distance (m, plus the player's hit radius) at which
  # the unit casts it, and the least time between its casts (ms). The cast is aimed at the
  # player in reach, or at the unit itself when its spell has a telegraph the client draws on
  # the primary target (`at_self?/1`) or the entry says so (`at_self`). With `hold_ms` the unit
  # holds the spell on itself instead, and it goes off that often at whoever is in its circle
  # (`reach`, the circle's radius).
  @hazards %{
    # Eldan Security Beam, the moving spot on the floor: Exo-Lab 71 (Everstar), Celestion.
    36_198 => %{spell: 83_281, reach: 2.0, hold_ms: 250},
    33_874 => %{spell: 35_997, reach: 2.0, hold_ms: 250},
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
    # Exile Mine and Dominion Mine of the Northern Wastes (quests 7079 and 7080, "Find the mines and disarm them safely
    # before they explode"; GitHub #2696): stepping onto one sets off Mine Detonation (38258: 1 s cast, 8 m telegraph,
    # a knock and 25% of the maximum health; it despawns its primary target a second later, so the mine casts it at
    # itself). Not a recorded ability: the spell's base is named for it, no table links them. With the player's own
    # hit radius it goes off at 1.5 m; it is disarmed (38424) from up to 3 m, so whoever stops there stays safe.
    34_017 => %{spell: 38_258, reach: 0.5, every_ms: 10_000, at_self: true},
    34_018 => %{spell: 38_258, reach: 0.5, every_ms: 10_000, at_self: true}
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
    if ready?(creature_state, now),
      do: cast(Map.fetch!(@hazards, creature_state.entity.creature_id), creature_state, players, now),
      else: {creature_state, []}
  end

  # Held on from the moment someone has the unit in view (`:held_casts`: it is). Its repeats that strike nobody send
  # nothing (`quiet_repeats`), and it does not stop to face anywhere (`track`): a beam moves on.
  defp cast(%{hold_ms: ms, spell: spell}, %{entity: %{guid: guid}} = creature_state, _players, _now) do
    if Map.has_key?(creature_state, :held_casts) or not seen?(guid),
      do: {creature_state, []},
      else:
        {creature_state,
         [
           {guid,
            %{
              spell4_id: spell,
              target_id: guid,
              user_initiated: false,
              repeat_ms: ms,
              quiet_repeats: true,
              track: true
            }}
         ]}
  end

  defp cast(hazard, creature_state, players, now) do
    with position = CreatureCombat.current_position(creature_state, now),
         {guid, player} <- nearest(players, position, hazard.reach) do
      {Map.put(creature_state, :hazard_ready_at, now + hazard.every_ms),
       [{creature_state.entity.guid, request(hazard, creature_state.entity.guid, guid, player)}]}
    else
      _ -> {creature_state, []}
    end
  end

  @doc "Is this a hazard that holds its spell on, and that nobody has in view?"
  @spec unseen?(map()) :: boolean()
  def unseen?(%{entity: %{guid: guid, creature_id: id}} = c),
    do: hazard?(c) and is_map_key(@hazards[id], :hold_ms) and not seen?(guid)

  defp seen?(guid), do: CreatureViewers.viewers(guid) != []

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
    if Map.get(hazard, :at_self, false) or at_self?(hazard.spell),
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
  # targetFlags 0x4). Of the list only 42183 has such a row: the others are drawn on the caster
  # (0x1), at its InitialPosition (falling rock, 0x1000) or at the field point (the tendril, 0x8),
  # and the Snap Trap's and the Bee Swarm's hits are on the primary target itself.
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
