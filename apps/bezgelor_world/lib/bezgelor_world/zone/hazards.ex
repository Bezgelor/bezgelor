defmodule BezgelorWorld.Zone.Hazards do
  @moduledoc """
  Hazard units (lasers, traps, falling rock, cactoids) cast their spell while a player is in reach.

  Such a unit is at peace with players, is drawn as an object or has no attack of its own, so it
  never enters a fight, and a creature casts only in one: an idle hazard did nothing unless a
  script drove it (reports 551, 1058 and 1152).

  The rule is ours (designed; docs/design/designed-values.md, Hazards): the client tables hold
  the spells but not which unit casts one when. Each entry of the list was checked on its own:
  the spell is the unit's recorded ability (`BezgelorData.CreatureAbilities.spell_ids/1`; the Strainpod's,
  the Strain Mine's, the Wilderrun Trap's and the Sunderstone mine's only by their spell base's names, "Strainpod
  Proximity", "Strain Mine", "Wilderrun Trap" and "Sunderstone Mine Explosion", the mines' of the
  Northern Wastes by "Mine Detonation", the Land Mine's and the Soulrot
  Canister's by the ability their archived pages name, "Land Mine Proximity" and "Soulrot Mist"), and a zone test
  shows that the cast hurts a player in reach. Reach and period are designed values, but for the period of the
  Soulrot Canister, the tickTime of its spell's Damage row.

  The Exile Mine of quest 5593 (24251, spell 30674) is left out: a trigger on proximity also catches the player
  who is disarming it, and how close retail let a player come is not known. The mines of quests 7079 and 7080 are on
  the list, since those say that a mine explodes; they go off well inside the distance from which they are disarmed,
  and not while they are being disarmed.

  A hazard with a fuse (`:arm`, `:fuse_ms`) has a spell of its own for the warning: it casts that one, for its picture
  alone (none of its effects runs), when a player comes in reach and its blast when the fuse has run out, whoever is
  near by then. While a player is using it (its activate spell is being cast: disarming it) the fuse stands still; it
  goes on if that is broken off, and one that is disarmed (SetBusy, its use) does not go off. A hazard someone is using
  does not arm either.
  A fuse nobody saw run out goes out: the zone does not tick without players, and whoever came in next would be
  hit with no warning (`@fuse_late_ms`; so does one held by a player who is gone).

  A hazard with a `:foe` is meant for the players of that faction only: the others neither set it off nor are hurt
  by it. Whom a blast with a `:respite_ms` caught is spared by the blasts of its like for that long (`blast/3`):
  such mines lie close together, and one point is within reach of up to five.

  An Eldan Security Beam is not set off by the player: it holds its spell on (`hold_ms`) for as long as anyone has it
  in view, so its circle is there to be seen before it hits, and the spell takes whoever is in the circle. That is
  what its own spell says (Spell4 35997 "Eldan Security Beam - Base": no end, every 250 ms Spell4 35998 at whoever is
  in its 2 m circle; the Everstar Grove has a pair of its own, 83281 and 83282). Celestion's beam goes off once a second
  instead (designed): its hit takes 15 % of the maximum health, and it went off at most that often before.

  A player whose client is not sent a hazard (`unseen`) does not set it off, and the blast of one with a fuse
  spares them: a mine is out of the view of the player who disarmed it for minutes (`Zone.Instance`, a spent unit)
  while it lies there for everybody else, and arms again as soon as it is no longer busy.

  A `standing` hazard carries its spell as an aura that is always there (`BezgelorData.StandingAuras`): the players see it
  with the unit, and what the hazard casts is one tick of it on the players in it and the units there that a player owns
  (`Spell.Caster`, `aura_tick_of`). It spares whom a blast spares (`blast/3`): who does not see the unit or is still
  loading, also when somebody else sets the tick off.

  A hazard with `out_ms` lies in the ground (the spell it was created in, `BezgelorProtocol.StandingSpells`) and is out of
  it only from its strike until it has dug itself in again (`surfaced/2`).

  Another hazard casts nothing while a script runs it, while it fights, dies or casts, or at a player
  who is dead, still loading or more than `@height_band` m above or below it. Who the spell hurts
  is the spell's and the faction rules' business (`Faction.units_hostile?/2`); of those, a `standing` hazard's tick strikes
  only players and units a player owns. One that `pulls` takes only
  a player within `@pull_band` m of its own height, or it would pull down who stands on something above it.
  """

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.CreatureCombat

  @height_band 3.0
  @pull_band 1.0
  # A fuse this long past its end goes out instead of off.
  @fuse_late_ms 1_000

  # Creature2 id => the spell, the ground distance (m, plus the player's hit radius) at which
  # the unit casts it, and the least time between its casts (ms). The cast is aimed at the
  # player in reach, or at the unit itself when its spell has a telegraph the client draws on
  # the primary target (`at_self?/1`) or when it is `standing`. With `once` it leaves a player it has caught alone
  # until they have been out of its reach. With `pulls: true` the zone puts that player onto the unit
  # as it casts (the request's `pull_to`). With `arm` it casts that spell first and the blast
  # `fuse_ms` later, both at itself; `foe` and `respite_ms`: whom the blast hurts, and how often. With `hold_ms` the
  # unit holds the spell on itself instead, and it goes off that often at whoever is in its circle (`reach`, the
  # circle's radius). `out_ms`: when, counted from the start of its cast, it comes out of the ground and is in it again.
  @hazards %{
    # Eldan Security Beam, the moving spot on the floor: Exo-Lab 71 (Everstar), Celestion.
    36_198 => %{spell: 83_281, reach: 2.0, hold_ms: 250},
    33_874 => %{spell: 35_997, reach: 2.0, hold_ms: 1_000},
    # Snap Trap (Celestion): the cast takes the trap away after 7 s. It springs at the size its model
    # has (Creature2ModelInfo hitRadius 1.0 at modelScale 0.5) and `pulls`: the player it catches is
    # put onto it, so that who is held is held in the trap and not beside it (GitHub #1527).
    31_507 => %{spell: 46_537, reach: 0.5, every_ms: 10_000, pulls: true},
    # Wilderrun Trap (Giant's Wall; GitHub #1912): the client's one spell of that name (47818) holds the
    # player (Disable) and hurts every second, both for as long as the trap holds the player; ours is 3.5 s,
    # as the Ruins of Kel Voreth's Bone Cages hold (spell_effect_overrides.json), where the client's rows hold
    # 10 s and let a player break out by tapping a key quickly. It reaches as far as its model is large
    # (Creature2ModelInfo hitRadius 1.0 at modelScale 1.4), and the player's own hit radius is added, as for
    # every hazard. Not a recorded ability: the spell's base is named for the trap, no table links them. It is
    # ready again 25 s after it sprang, but not for the player it caught before they have left it (`once`): who
    # is away from the keyboard would die in it. Its open plant is a picture attached to an invisible box, which no
    # pose reaches: the plant that closes is a second unit (`Scripts.SprungTraps`).
    49_808 => %{spell: 47_818, reach: 1.4, every_ms: 25_000, once: true},
    # Strain Mine (Western Grimvault, Boiling Cauldron; the Demolition Expert challenge 658, "Set off
    # Strain Mines without getting hit"; GitHub #2067): coming near one sets off Strain Mine - C658
    # (41567: 2 s cast, 15 m telegraph, damage to the players in it, and 200% of its own health to the
    # mine). Not a recorded ability: the spell's base is named for the mine, no table links them.
    39_679 => %{spell: 41_567, reach: 3.0, every_ms: 10_000},
    # Elderoot Tendril (Everstar; GitHub #1322): the ground strike, 2 s warning. The strike ("Undermine Hazard") takes the
    # tendril's Burrow (54551) off it (its SpellForceRemove row 129371) and falls in its last phase, 2.5 s after the start
    # (SpellPhase: 0, 2000 and 500 ms). Half a second later the client plays the way down (VisualEffect 28175), for which
    # it has 2 s here.
    52_367 => %{spell: 54_518, reach: 6.0, every_ms: 6_000, out_ms: {2_500, 5_000}},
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
    # Sunderstone Proximity Mine (Whitevale; Demolitions Disposal 5450 and 5451, the challenge Defusing the
    # Situation 236, "Safely defuse mines without taking any damage from the blast"; GitHub #1139): Sunderstone
    # Mine Explosion (29856: instant, 5 m telegraph, 30% of the maximum health and a knock). Not a recorded
    # ability: the spell's base is named for the mine, no table links them. With the player's own hit radius
    # it is set off at 1.5 m, half the distance it is disarmed from (3 m), so whoever stops there stays safe.
    # Its warning comes first: the picture alone (`warning/2`) of the client's Asteroid Environmental Hazard (34072: a
    # 5 m circle, red for everybody, for a cast of 2 s; it grows to that size in the first). Proximity Mine Arming
    # (72840) is a player's own mine: the client draws its circle green for everybody, whoever casts it. The Exiles laid
    # the mines and both quests are the Dominion's (166): an Exile is safe from them.
    23_151 => %{
      spell: 29_856,
      reach: 0.5,
      every_ms: 10_000,
      arm: 34_072,
      fuse_ms: 2_000,
      foe: 166,
      respite_ms: 3_000
    },
    # Exile Mine and Dominion Mine of the Northern Wastes (quests 7079 and 7080, "Find the mines and disarm them safely
    # before they explode"; GitHub #2696): stepping onto one sets off Mine Detonation (38258: 1 s cast, 8 m telegraph,
    # a knock and 25% of the maximum health; it despawns its primary target a second later, so the mine casts it at
    # itself). Not a recorded ability: the spell's base is named for it, no table links them. With the player's own
    # hit radius it goes off at 1.5 m; it is disarmed (38424, 2 s) from up to 3 m, so whoever stops there stays safe.
    # It arms first, as the Sunderstone mine does: whoever walks right up to it has time to disarm it. Each faction
    # laid its own and the other has the quest ("Now we can walk freely without fear of fatalities", 7080), so a mine
    # is for the faction that disarms it. They lie 25 m and more apart: no respite.
    34_017 => %{
      spell: 38_258,
      reach: 0.5,
      every_ms: 10_000,
      arm: 34_072,
      fuse_ms: 2_000,
      foe: 166
    },
    34_018 => %{
      spell: 38_258,
      reach: 0.5,
      every_ms: 10_000,
      arm: 34_072,
      fuse_ms: 2_000,
      foe: 167
    },
    # Soulrot Canister (Wilderrun, Kel Ulgar; Soulrot Survivor 7907, GitHub #3644): its standing aura, the Soulrot Mist
    # (69079), by its Damage row: 0.2 of the target's maximum health every 500 ms in its 5 m circle.
    38_434 => %{spell: 69_079, reach: 5.0, every_ms: 500, standing: true},
    # Rage Logic's Fire Hazard and Electrified Puddle (the Ragebot factory, Axiom's control room; GitHub #356): the
    # burn "w1627 - Flame Spout" (3 m) and the shock "w1627 - Puddle Shock" (4 m), each a fifth of a player's
    # maximum health. While Rage Logic is held at the old damage scale, a puddle's shock is too (`Scripts.RageLogicVents`). The spells are named for them, no table links them; the reach and the pause are guesses.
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
  `players` is the zone's players as `CreatureCombat` sees them. A request with `blast: true` is cast with the units
  `blast/3` spares.
  """
  @spec cast(map(), map(), integer()) :: {map(), [{non_neg_integer(), map()}]}
  def cast(creature_state, players, now) do
    creature_state = let_go(creature_state, players, now)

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
         [{guid, Map.merge(request, %{blast: true, max_height: @height_band})}]}
    end
  end

  # Held on from the moment someone has the unit in view (`:held_casts`: it is). Its repeats that strike nobody send
  # nothing (`quiet_repeats`), and it does not stop to face anywhere (`track`): a beam moves on.
  defp cast(
         %{hold_ms: ms, spell: spell},
         %{entity: %{guid: guid}} = creature_state,
         _players,
         _now
       ) do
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
    position = CreatureCombat.current_position(creature_state, now)

    free =
      players
      |> foes(hazard, creature_state)
      |> Map.drop(Map.get(creature_state, :hazard_caught, []))

    case {nearest(free, position, hazard), hazard} do
      {nil, _} ->
        {creature_state, []}

      {_, %{arm: arm, fuse_ms: ms}} ->
        if user(creature_state, players),
          do: {creature_state, []},
          else:
            {Map.put(creature_state, :hazard_fuse, now + ms), [warning(creature_state, arm)]}

      {{guid, player}, _} ->
        {creature_state
         |> Map.put(:hazard_ready_at, now + hazard.every_ms)
         |> surfaces(hazard, now)
         |> caught(hazard, guid),
         [
           {creature_state.entity.guid,
            request(hazard, creature_state.entity.guid, guid, player, position)}
         ]}
    end
  end

  # When a buried hazard that strikes comes out of the ground, and when it is in it again (`:hazard_out`).
  defp surfaces(c, %{out_ms: {out, back}}, now), do: Map.put(c, :hazard_out, [out: now + out, back: now + back])
  defp surfaces(c, _hazard, _now), do: c

  @doc """
  Does a buried hazard (`out_ms`) come out of the ground now (`:out`: the spell it was created in is to be taken off it),
  or is it in it again (`:back`)? `{nil, creature_state}` when neither.
  """
  @spec surfaced(map(), integer()) :: {:out | :back | nil, map()}
  def surfaced(%{hazard_out: [{what, at} | later]} = c, now) when at <= now,
    do: {what, if(later == [], do: Map.delete(c, :hazard_out), else: %{c | hazard_out: later})}

  def surfaced(c, _now), do: {nil, c}

  # The players a `once` hazard has caught and who have not left it since (`:hazard_caught`).
  defp caught(c, %{once: true}, guid), do: Map.update(c, :hazard_caught, [guid], &[guid | &1])
  defp caught(c, _hazard, _guid), do: c

  defp let_go(%{hazard_caught: caught, entity: %{creature_id: id}} = c, players, now) do
    position = CreatureCombat.current_position(c, now)

    case Enum.filter(
           caught,
           &(players[&1] && in_reach?(players[&1], position, @hazards[id]))
         ) do
      [] -> Map.delete(c, :hazard_caught)
      still -> %{c | hazard_caught: still}
    end
  end

  defp let_go(c, _players, _now), do: c

  @doc """
  Whom the blast of hazard `creature_state` spares and whom it catches: `{spared, caught}`, both player guids, the
  second with the time until which other blasts then spare them (the players' `blast_respite_until`; nobody, of a
  hazard without `:respite_ms`). Who is still loading is spared, they have not seen the warning, and so is who does not
  see the hazard.
  """
  @spec blast(map(), map(), integer()) ::
          {[non_neg_integer()], [{non_neg_integer(), integer()}]}
  def blast(%{entity: %{creature_id: id}} = creature_state, players, now) do
    hazard = Map.fetch!(@hazards, id)
    {x, y, z} = CreatureCombat.current_position(creature_state, now)
    foes = players |> foes(hazard, creature_state) |> Map.filter(fn {_, p} -> here?(p) end)

    {in_respite, open} =
      Enum.split_with(foes, fn {_, p} -> (Map.get(p, :blast_respite_until) || now) > now end)

    radius = radius(hazard.spell)

    # (a telegraph takes a unit that half its hit radius reaches into, `BezgelorCore.Telegraph.inside?/3`)
    caught =
      for {guid, %{position: {px, py, pz}} = p} <- open,
          is_map_key(hazard, :respite_ms) and p.alive? and abs(py - y) <= @height_band,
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

  # The players a hazard is meant for: all who see it, or those of its `foe` faction.
  defp foes(players, hazard, %{entity: %{guid: guid}}) do
    foe = Map.get(hazard, :foe)

    Map.filter(players, fn {_, p} ->
      (foe == nil or Map.get(p, :faction) == foe) and guid not in Map.get(p, :unseen, [])
    end)
  end

  # The player casting the unit's activate spell (`activating`: the unit), or nil.
  defp user(%{entity: %{guid: guid}}, players),
    do: Enum.find_value(players, fn {id, p} -> if Map.get(p, :activating) == guid, do: id end)

  # In the zone, and done loading.
  defp here?(nil), do: false
  defp here?(player), do: not Map.get(player, :arriving?, false)

  defp at_itself(%{entity: %{guid: guid}}, spell),
    do: {guid, %{spell4_id: spell, target_id: guid, user_initiated: false}}

  # A warning is a circle and nothing else: whatever its spell does in the client's rows stays out, and does not keep
  # the cast open either (34072 has a DespawnUnit 5 s after its Go: a mine disarmed meanwhile would leave the client's view
  # with its own cast still open there).
  defp warning(creature_state, spell) do
    {guid, request} = at_itself(creature_state, spell)
    {guid, Map.merge(request, %{visual_only: true, ends_at_go: true})}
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

  defp band(%{pulls: true}), do: @pull_band
  defp band(_hazard), do: @height_band

  defp nearest(players, {x, _, z} = position, hazard) do
    players
    |> Enum.filter(fn {_, p} ->
      p.alive? and here?(p) and in_reach?(p, position, hazard)
    end)
    |> Enum.min_by(
      fn {_, %{position: {px, _, pz}}} -> (px - x) ** 2 + (pz - z) ** 2 end,
      fn -> nil end
    )
  end

  defp in_reach?(%{position: {px, py, pz}} = p, {x, y, z}, hazard),
    do:
      abs(py - y) <= band(hazard) and
        :math.sqrt((px - x) ** 2 + (pz - z) ** 2) <= hazard.reach + p.hit_radius

  defp request(%{pulls: true} = hazard, _self, guid, _player, position) do
    %{
      spell4_id: hazard.spell,
      target_id: guid,
      target_position: position,
      pull_to: position,
      user_initiated: false
    }
  end

  # (`blast: true`: who does not see the unit or is still loading is spared, also when somebody else sets the tick off)
  defp request(%{standing: true} = hazard, self, _guid, _player, _position),
    do: %{
      spell4_id: hazard.spell,
      target_id: self,
      user_initiated: false,
      aura_tick_of: BezgelorData.StandingAuras.cast_id(self),
      blast: true,
      max_height: @height_band
    }

  defp request(hazard, self, guid, player, _position) do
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
  # targetFlags 0x4). Of the list only 42183 and the Land Mine's 39279 have such a row (2011, both). The Soulrot Canister's
  # 69079 (row 10876, targetTypeFlags 2) is drawn on the primary target too; it is `standing`, so it is always cast at the
  # canister. The others are drawn on the caster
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
