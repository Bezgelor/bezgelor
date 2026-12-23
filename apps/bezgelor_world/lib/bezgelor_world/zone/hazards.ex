defmodule BezgelorWorld.Zone.Hazards do
  @moduledoc """
  Hazard units (lasers, traps, falling rock, cactoids) cast their spell while a player is in reach.

  Such a unit is at peace with players, is drawn as an object or has no attack of its own, so it
  never enters a fight, and a creature casts only in one: an idle hazard did nothing unless a
  script drove it (reports 551, 1058 and 1152).

  The rule is ours (designed; docs/design/designed-values.md, Hazards): the client tables hold
  the spells but not which unit casts one when. Each entry of the list was checked on its own:
  the spell is the unit's recorded ability (`BezgelorData.CreatureAbilities.spell_ids/1`; the Strainpod's,
  the Strain Mine's and the Sunderstone mine's only by their spell base's names, "Strainpod Proximity",
  "Strain Mine" and "Sunderstone Mine Explosion"), and a zone test shows that the cast hurts a player
  in reach. Reach and period are designed values.

  The Exile Mine (24251, spell 30674) is left out: a trigger on proximity also catches the player
  who is disarming it (quest 5593), and how close retail let a player come is not known.

  A hazard with a fuse (`:arm`, `:fuse_ms`) has a spell of its own for the warning: it casts that one when a
  player comes in reach and its blast when the fuse has run out, whoever is near by then. While a player is using
  it (its activate spell is being cast: disarming it) the fuse stands still; it goes on if that is broken off, and
  one that is disarmed (SetBusy, its use) does not go off. A hazard someone is using does not arm either.
  A fuse nobody saw run out goes out: the zone does not tick without players, and whoever came in next would be
  hit with no warning (`@fuse_late_ms`; so does one held by a player who is gone).

  A hazard with a `:foe` is meant for the players of that faction only: the others neither set it off nor are hurt
  by it. Whom a blast with a `:respite_ms` caught is spared by the blasts of its like for that long (`blast/3`):
  such mines lie close together, and one point is within reach of up to five.

  A hazard casts nothing while a script runs it, while it fights, dies or casts, or at a player
  who is dead, still loading or more than `@height_band` m above or below it. Who the spell hurts
  is the spell's and the faction rules' business (`Faction.units_hostile?/2`).
  """

  alias BezgelorWorld.Zone.CreatureCombat

  @height_band 3.0
  # A fuse this long past its end goes out instead of off.
  @fuse_late_ms 1_000

  # Creature2 id => the spell, the ground distance (m, plus the player's hit radius) at which
  # the unit casts it, and the least time between its casts (ms). The cast is aimed at the
  # player in reach, or at the unit itself when its spell has a telegraph the client draws on
  # the primary target (`at_self?/1`). With `arm` it casts that spell first and the blast
  # `fuse_ms` later, both at itself; `foe` and `respite_ms`: whom the blast hurts, and how often.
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
    # Sunderstone Proximity Mine (Whitevale; Demolitions Disposal 5450 and 5451, the challenge Defusing the
    # Situation 236, "Safely defuse mines without taking any damage from the blast"; GitHub #1139): Sunderstone
    # Mine Explosion (29856: instant, 5 m telegraph, 30% of the maximum health and a knock). Not a recorded
    # ability: the spell's base is named for the mine, no table links them. With the player's own hit radius
    # it is set off at 1.5 m, half the distance it is disarmed from (3 m), so whoever stops there stays safe.
    # The client's Proximity Mine Arming (72840: a 5 m circle that fills for 2 s, no damage) comes first. The
    # Exiles laid the mines and both quests are the Dominion's (166): an Exile is safe from them.
    23_151 => %{
      spell: 29_856,
      reach: 0.5,
      every_ms: 10_000,
      arm: 72_840,
      fuse_ms: 2_000,
      foe: 166,
      respite_ms: 3_000
    }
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
  `players` is the zone's players as `CreatureCombat` sees them. A request with `blast: true` is cast with the units
  `blast/3` spares.
  """
  @spec cast(map(), map(), integer()) :: {map(), [{non_neg_integer(), map()}]}
  def cast(creature_state, players, now) do
    if ready?(creature_state, now),
      do:
        cast(
          Map.fetch!(@hazards, creature_state.entity.creature_id),
          creature_state,
          players,
          now
        ),
      else: {Map.delete(creature_state, :hazard_fuse), []}
  end

  # Armed: the blast comes when the fuse has run out (`{:held, ms, player}`: what was left of it when that player
  # began to disarm the unit). Too late, or with that player gone, the fuse goes out and the hazard arms anew.
  defp cast(hazard, %{hazard_fuse: fuse} = creature_state, players, now) do
    case {user(creature_state, players), fuse} do
      {nil, {:held, left, player}} ->
        if here?(players[player]),
          do: {%{creature_state | hazard_fuse: now + left}, []},
          else: {Map.delete(creature_state, :hazard_fuse), []}

      {_player, {:held, _left, _}} ->
        {creature_state, []}

      {_, blast_at} when now > blast_at + @fuse_late_ms ->
        {Map.delete(creature_state, :hazard_fuse), []}

      {player, blast_at} when player != nil ->
        {%{creature_state | hazard_fuse: {:held, max(blast_at - now, 0), player}}, []}

      {nil, blast_at} when now < blast_at ->
        {creature_state, []}

      {nil, _blast_at} ->
        {guid, request} = at_itself(creature_state, hazard.spell)

        {creature_state
         |> Map.delete(:hazard_fuse)
         |> Map.put(:hazard_ready_at, now + hazard.every_ms),
         [{guid, Map.put(request, :blast, true)}]}
    end
  end

  defp cast(hazard, creature_state, players, now) do
    position = CreatureCombat.current_position(creature_state, now)

    case {players |> foes(hazard) |> nearest(position, hazard.reach), hazard} do
      {nil, _} ->
        {creature_state, []}

      {_, %{arm: arm, fuse_ms: ms}} ->
        if user(creature_state, players),
          do: {creature_state, []},
          else:
            {Map.put(creature_state, :hazard_fuse, now + ms), [at_itself(creature_state, arm)]}

      {{guid, player}, _} ->
        {Map.put(creature_state, :hazard_ready_at, now + hazard.every_ms),
         [{creature_state.entity.guid, request(hazard, creature_state.entity.guid, guid, player)}]}
    end
  end

  @doc """
  Whom the blast of hazard `creature_state` spares and whom it catches: `{spared, caught}`, both player guids, the
  second with the time until which other blasts then spare them (the players' `blast_respite_until`). Who is still
  loading is spared: they have not seen the warning.
  """
  @spec blast(map(), map(), integer()) ::
          {[non_neg_integer()], [{non_neg_integer(), integer()}]}
  def blast(%{entity: %{creature_id: id}} = creature_state, players, now) do
    hazard = Map.fetch!(@hazards, id)
    {x, _, z} = CreatureCombat.current_position(creature_state, now)
    foes = players |> foes(hazard) |> Map.filter(fn {_, p} -> here?(p) end)

    {in_respite, open} =
      Enum.split_with(foes, fn {_, p} -> (Map.get(p, :blast_respite_until) || now) > now end)

    radius = radius(hazard.spell)

    # (a telegraph takes a unit that half its hit radius reaches into, `BezgelorCore.Telegraph.inside?/3`)
    caught =
      for {guid, %{position: {px, _, pz}} = p} <- open,
          p.alive?,
          :math.sqrt((px - x) ** 2 + (pz - z) ** 2) <= radius + p.hit_radius / 2,
          do: {guid, now + hazard.respite_ms}

    spared = for {guid, _} <- players, not Map.has_key?(foes, guid), do: guid
    {spared ++ for({guid, _} <- in_respite, do: guid), caught}
  end

  defp radius(spell4_id) do
    spell4_id
    |> BezgelorData.Store.get_spell4_telegraphs()
    |> Enum.map(&(Map.get(&1, :param00) || 0.0))
    |> Enum.max(fn -> 0.0 end)
  end

  # The players a hazard is meant for: all, or those of its `foe` faction.
  defp foes(players, %{foe: faction}),
    do: Map.filter(players, fn {_, p} -> Map.get(p, :faction) == faction end)

  defp foes(players, _hazard), do: players

  # The player casting the unit's activate spell (`activating`: the unit), or nil.
  defp user(%{entity: %{guid: guid}}, players),
    do: Enum.find_value(players, fn {id, p} -> if Map.get(p, :activating) == guid, do: id end)

  # In the zone, and done loading.
  defp here?(nil), do: false
  defp here?(player), do: not Map.get(player, :arriving?, false)

  defp at_itself(%{entity: %{guid: guid}}, spell),
    do: {guid, %{spell4_id: spell, target_id: guid, user_initiated: false}}

  defp ready?(c, now) do
    hazard?(c) and c.ai.state not in [:combat, :evade, :dead] and (c.entity.health || 0) > 0 and
      Map.get(c, :busy) != true and (Map.get(c, :casting_until) || now) <= now and
      (Map.get(c, :hazard_ready_at) || now) <= now
  end

  defp nearest(players, {x, y, z}, reach) do
    players
    |> Enum.filter(fn {_, p} ->
      {px, py, pz} = p.position

      p.alive? and here?(p) and abs(py - y) <= @height_band and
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
  # targetFlags 0x4). Of the list only 42183 has such a row: the others are drawn on the caster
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
