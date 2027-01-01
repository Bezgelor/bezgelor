defmodule BezgelorWorld.Zone.Sparring do
  @moduledoc """
  Staged fights: creatures the world builders placed squaring off trade blows while no player is
  involved. The Northern Wilds Landing Site's Crash Survivors (Creature2 11172 / 11173, Friendly
  To All 219) and the Yeti Snowstalkers made for them (51126 "Northern Wilds - Bruiser [NW-CBC] -
  Survivor", faction 1208) stand in 28 pairs 1.4 to 5.8 m apart, each facing the other within a
  few degrees, and stood still on this server (player report, 2026-12-02).

  The client data has the scene but not its script: the yetis' faction is Beloved (10) towards
  the survivors (Faction2Relationship 2363), so neither side may hurt the other, and Creature2
  has no field for a staged fight. Designed (docs/design/designed-values.md, Combat: creatures):

    * **Who.** Two spawned creatures that fight (an auto-attack and a difficulty; not an object,
      a critter, a unit drawn as an object (Creature2 uiFlags 0xAF), a scene prop, a corpse, a
      quest-scene creature or a scripted unit), standing (no patrol path), within #{6.0} m of
      each other, each facing the other within #{35} degrees (the spawn's yaw: a unit faces
      atan2(dx, dz) = yaw + 180 degrees, as the Landing Site pairs show), where players may fight
      one (`Faction.units_hostile?/2` for an Exile or a Dominion player: the yetis) and not the
      other (the survivors, at peace with everyone), or the two factions are hostile to each
      other (`Faction.client_disposition/3`). Each fighter spars with its nearest such partner
      (`pairs/1`). A unit whose description names it a captive, a prisoner, a scan target, a
      quest NPC or livestock is not a fighter; two monsters of friendly factions side by side
      and a cult's ritual circle don't qualify. Nor is a unit players have business with (it gives
      or receives a quest, sells, or has an activate spell: the Protostar Crash Survivor 18880),
      or one named injured, wounded, dead or a survivor, unless it only cowers (the Landing
      Site's Crash Survivors, who are attacked and never swing).
      Across every zone this pairs about 180 fighters: the
      Landing Site's 28 yetis and survivors, Whitevale's prison riot, Galeras' "Endless Combat"
      troopers, Everstar Grove's Bloodbloom Vale defense, the Grimvault Tract 1.2 battle, ...
    * **What.** While both are idle, alive and at hand, each swings its auto-attack (one its model
      can animate) at the other every 3 to 5 s: ServerSpellStart, then ServerSpellGo naming the
      partner (TargetInfo flags 0x6, so the client plays the hit reaction, `Spell.Caster`'s
      target_infos) with no effect, and ServerSpellFinish at the next idle tick, to the players
      within 40 m who see both (every pair in view at the Landing Site filled the client's sound
      channels and cut the music off). No damage, threat, combat state or aggro: only the
      animation, with weapons out once per bout (`CreatureCombat.combat_stance/2`).
    * **Cowering.** A fighter whose captured idle emote is a cower (`cowers?/1`: both kinds of Crash
      Survivor, every 5 to 7 s) does not swing back: it keeps cowering, and its partner attacks it.
      One that swings plays no ambient emotes during the bout (`Zone.Creatures.may_emote?/2`): each
      ends in the idle stand state, which would put its fighting pose away between two swings.
    * **Ending.** A fighter busy (a player uses it, SetBusy), dead or despawned stops the sparring for
      both until it is idle and alive again; its partner puts its weapons away. A fighter in combat (a
      player engaged it) leaves the bout for its own fight, and its next swing at the partner brings the
      weapons out again. The partner goes on striking at it while it is at hand and in front (within
      60 degrees): a player who takes the foe of a friendly fighter does not fight it alone (GitHub
      #4935). These blows are for show too. In an instance's own staged fight (below) both stop.

  `config :bezgelor_world, :sparring, false` turns it off for the zones that load after it (those a running
  server has loaded go on; off in the test config, so zone tests that watch spell packets see only their own).

  An instance can place a staged fight itself (opt-in): its spawns with `"spar": true` pair with
  each other by place and facing alone (within #{6.0} m, facing the partner within #{35}
  degrees: the gladiator its slave in front, the slaves at its sides the gladiator), whatever their factions, descriptions or scripts, and whether or not the setting is
  on (Ruins of Kel Voreth: the Blood Pit's gladiators and their slaves, a show fight with no
  damage); they swing every 1.5 to 2.5 s and their swings go to the players within #{100.0} m. A fighter that a script walks away
  (`{:move_to, ...}`) stops.
  """

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.{ServerSpellFinish, ServerSpellGo, ServerSpellStart}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.{CreatureViewers, Faction}
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, SceneProps}

  @object_archetype 29
  @critter_archetype 3
  # Creature2 uiFlags of an object's display (Zone.SceneProps): props, consoles, datacubes.
  @object_ui_flags 0xAF
  @max_distance 6.0
  @max_facing 35 * :math.pi() / 180
  # A partner that has moved this much farther than the pairing distance is not at hand.
  @drift 2.0
  # How far to the side of a fighter a partner that fights a player may be to be struck at still.
  @ahead 60 * :math.pi() / 180
  @player_factions [166, 167]
  @interval 3_000..5_000
  # An instance's own staged fight is a busy one (a community tester: the Blood Pit's paused between blows).
  @placed_interval 1_500..2_500
  @first_swing 0..3_000
  @retry_ms 1_000
  # A swing goes to the players this close (m): every pair in view swinging at every player
  # in view filled the client's sound channels at the Landing Site (56 fighters), and the
  # music and ambience cut out (player report, 2026-12-02).
  @hear_range 40.0
  # An instance's own staged fight (`"spar": true`, a few pairs in one arena) is seen from its entrance: a
  # community tester saw the Blood Pit's fight start only within 40 m; in retail it ran from 100 m.
  @placed_hear_range 100.0
  # A swing after this long without one (a fight with a player, a death, a partner away) is
  # the start of a new bout: the weapons come out again (`CreatureCombat.combat_stance/2`).
  @new_bout_ms 6_000
  # ServerSpellGo TargetInfo: primary target (0x2) and a target of the spell (0x4); a hit.
  @target_flags 0x6
  @combat_result_hit 2

  # The Emotes rows whose animation is a cower (Default_Emote_Cower and its kin, ModelSequence).
  @cower_emotes [40, 92, 132, 239, 339]

  @type fighter :: %{
          guid: term(),
          position: {float(), float(), float()},
          yaw: float(),
          fightable?: boolean()
        }

  @doc "Is the feature on? `config :bezgelor_world, :sparring, false` turns it off; `mark/1` asks when a zone loads."
  @spec enabled?() :: boolean()
  def enabled?, do: Application.get_env(:bezgelor_world, :sparring, true)

  @doc "The zone's creatures with each staged fighter marked with its partner (`:spar_partner`)."
  @spec mark(Creatures.t()) :: Creatures.t()
  def mark(%Creatures{} = cs) do
    list = Creatures.list(cs)
    found =
      if enabled?(),
        do: list |> Enum.flat_map(&List.wrap(fighter(&1))) |> pairs(),
        else: %{}
    placed = list |> Enum.flat_map(&List.wrap(placed_fighter(&1))) |> placed_pairs()

    found
    |> Map.merge(placed)
    |> Enum.reduce(cs, fn {guid, partner}, cs ->
      Creatures.update(cs, guid, &Map.put(&1, :spar_partner, partner))
    end)
  end

  # An instance's own staged fighter (`"spar": true`): paired by place and facing alone.
  defp placed_fighter(c) do
    if (Map.get(c, :spawn_def) || %{})[:spar] == true and not AI.dead?(c.ai) do
      {yaw, _, _} = c.entity.rotation
      %{
        guid: c.entity.guid,
        position: Map.get(c, :spawn_position) || c.entity.position,
        yaw: yaw / 1
      }
    end
  end

  defp placed_pairs(fighters) do
    for a <- fighters,
        candidates = for(b <- fighters, placed_pair?(a, b), do: b),
        candidates != [],
        into: %{},
        do: {a.guid, Enum.min_by(candidates, &distance(a.position, &1.position)).guid}
  end

  defp placed_pair?(a, b),
    do: a.guid != b.guid and distance(a.position, b.position) <= @max_distance and facing?(a, b)

  @doc """
  The staged fight partners among `fighters` (`%{guid, position, yaw, fightable?}`, as spawned):
  `%{guid => partner_guid}`, each fighter's nearest partner (see the moduledoc's "Who").
  """
  @spec pairs([fighter()]) :: %{term() => term()}
  def pairs(fighters) do
    grid = Enum.group_by(fighters, &cell(&1.position))

    for a <- fighters, b = nearest(a, grid), b != nil, into: %{}, do: {a.guid, b.guid}
  end

  @doc "Do `a` and `b` (fighters) square off (see the moduledoc's \"Who\")?"
  @spec pair?(fighter(), fighter()) :: boolean()
  def pair?(a, b) do
    a.guid != b.guid and opponents?(a, b) and
      distance(a.position, b.position) <= @max_distance and facing?(a, b) and facing?(b, a)
  end

  # Players may fight one and not the other (the Landing Site's yetis and survivors), or the two
  # factions are hostile to each other (the client's level 0-2, Faction.client_level/3).
  defp opponents?(a, b) do
    a.fightable? != b.fightable? or
      (is_integer(Map.get(a, :faction)) and is_integer(Map.get(b, :faction)) and
         a.faction != b.faction and
         (Faction.client_disposition(a.faction, b.faction) == :hostile or
            Faction.client_disposition(b.faction, a.faction) == :hostile))
  end

  @doc """
  A spawn record (`creature_spawns.json`, as the store holds it) as a fighter with `guid`
  (default the spawn's id), or nil: the "Who" rule on the spawn's own data, for surveys and tests
  (a zone marks its live creatures with `mark/1`, the same rule on their state).
  """
  @spec spawn_fighter(map(), term()) :: fighter() | nil
  def spawn_fighter(spawn, guid \\ nil) do
    creature_id = spawn[:creature_id]

    with {:ok, row} <- Store.get_creature_full(creature_id),
         true <- (spawn[:entity_type] || 0) == 0 and spawn[:patrol_path_id] in [nil, 0],
         true <- fighting_row?(row),
         marks = SceneProps.mark(%{}, creature_id),
         false <- Map.get(marks, :scene_prop, false) or Map.get(marks, :corpse, false),
         [_ | _] <- CreatureCombat.auto_attacks(creature_id),
         [x, y, z] <- spawn[:position],
         [yaw | _] <- spawn[:rotation] do
      unit = %{
        type: :creature,
        entity_type: 0,
        creature_id: creature_id,
        faction: spawn[:faction1] || row[:factionId]
      }

      %{
        guid: guid || spawn[:id],
        position: {x / 1, y / 1, z / 1},
        yaw: yaw / 1,
        faction: unit.faction,
        fightable?: fightable?(unit)
      }
    else
      _ -> nil
    end
  end

  @doc """
  May a player (of either faction, with no reputation) fight `unit` (`Faction.units_hostile?/2`)?
  The yetis yes; the Friendly To All survivors, guards and quest givers no.
  """
  @spec fightable?(map()) :: boolean()
  def fightable?(unit),
    do: Enum.any?(@player_factions, &Faction.units_hostile?(%{type: :player, faction: &1}, unit))

  # The Creature2 row of a unit that fights: not an object or a critter, not drawn as an object,
  # with a difficulty, shown to everyone (no quest-state visibility), and not one the designers'
  # description names as a captive, a prisoner, a scan target, a quest NPC or livestock (the
  # survey of every zone paired captors with "Captured Dagun", "Kidnapped ..." and "Draken
  # Prisoner Shocked", a farmer with his "Domesticated Roan", a shaman with a "Soupy Lopp").
  @not_a_fighter ~r/captur|prisoner|kidnap|captive|slave|hostage|chained|roast|shocked|soup|\bscan\b|quest npc|quest giver|domesticat|deactivat|cowering/i

  defp fighting_row?(row) do
    (row[:creature2ArcheTypeId] || 0) not in [@object_archetype, @critter_archetype] and
      Bitwise.band(row[:uiFlags] || 0, @object_ui_flags) != @object_ui_flags and
      (row[:creature2DifficultyId] || 0) != 0 and (row[:prerequisiteIdVisibility] || 0) == 0 and
      not Regex.match?(@not_a_fighter, row[:description] || "") and not has_business?(row) and
      not hurt?(row[:ID])
  end

  # Players come to it for something else: it gives or receives a quest, sells, or is used (an activate spell).
  @activate_spells [
    :spell4IdActivate00,
    :spell4IdActivate01,
    :spell4IdActivate02,
    :spell4IdActivate03
  ]
  defp has_business?(row) do
    Relations.service_creature?(row[:ID]) or Enum.any?(@activate_spells, &((row[&1] || 0) != 0))
  end

  @hurt ~r/\b(injured|wounded|dead|survivors?)\b/i

  @doc """
  Does the name of a Creature2 say it is past fighting (whole words: a "Deadly Deadrock Inmate" fights)? One that
  only cowers isn't: it never swings, and being attacked is its scene (the Crash Survivors).
  """
  @spec hurt?(non_neg_integer()) :: boolean()
  def hurt?(creature_id),
    do: Regex.match?(@hurt, BezgelorData.Names.name(:creature, creature_id)) and not cowers?(creature_id)

  defp nearest(a, grid) do
    {cx, cz} = cell(a.position)

    candidates =
      for dx <- -1..1, dz <- -1..1, b <- Map.get(grid, {cx + dx, cz + dz}, []), pair?(a, b), do: b

    if candidates == [],
      do: nil,
      else: Enum.min_by(candidates, &distance(a.position, &1.position))
  end

  defp cell({x, _y, z}), do: {floor(x / 10), floor(z / 10)}

  @doc "Does `a` (`%{position, yaw}`) face `b` within `most` radians? A unit faces atan2(dx, dz) = yaw + pi."
  @spec facing?(map(), map(), float()) :: boolean()
  def facing?(%{position: {ax, _, az}, yaw: yaw}, %{position: {bx, _, bz}}, most \\ @max_facing) do
    angle_between(:math.atan2(bx - ax, bz - az), yaw + :math.pi()) <= most
  end

  defp angle_between(x, y) do
    d = :math.fmod(x - y, 2 * :math.pi())
    d = if d < 0, do: d + 2 * :math.pi(), else: d
    min(d, 2 * :math.pi() - d)
  end

  # A creature as a fighter: one that fights and stands, at its spawn.
  defp fighter(c) do
    spawn_def = Map.get(c, :spawn_def) || %{}

    if standing_fighter?(c, spawn_def) do
      {yaw, _, _} = c.entity.rotation
      unit = Unit.from_creature(c)

      %{
        guid: c.entity.guid,
        position: Map.get(c, :spawn_position) || c.entity.position,
        yaw: yaw / 1,
        faction: unit.faction,
        fightable?: fightable?(unit)
      }
    end
  end

  defp standing_fighter?(c, spawn_def) do
    (spawn_def[:entity_type] || 0) == 0 and spawn_def[:patrol_path_id] in [nil, 0] and
      not Map.get(spawn_def, :scene_prop, false) and not Map.get(spawn_def, :corpse, false) and
      not Map.has_key?(c, :script_flags) and not AI.dead?(c.ai) and
      CreatureCombat.combatant?(c) and not CreatureCombat.scene_creature?(c) and
      CreatureCombat.auto_attacks(c.entity.creature_id) != [] and
      fighting_creature?(c.entity.creature_id)
  end

  defp fighting_creature?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, row} -> fighting_row?(row)
      _ -> false
    end
  end

  @doc """
  Is creature `c` a staged fighter standing idle (`mark/1`)? Its idle tick spars instead of
  wandering (`Zone.Creatures`).
  """
  @spec staged?(map()) :: boolean()
  def staged?(%{spar_partner: partner, ai: %{state: :idle}}) when is_integer(partner), do: true
  def staged?(_c), do: false

  @doc """
  Does a creature cower when nobody fights it: is what the captures show it playing out of combat
  (`BezgelorData.AmbientEmotes`) mostly a cower?
  """
  @spec cowers?(non_neg_integer() | nil) :: boolean()
  def cowers?(creature_id) do
    case BezgelorData.AmbientEmotes.get(creature_id) do
      %{emotes: [_ | _] = emotes} ->
        {emote, _seen} = Enum.max_by(emotes, &elem(&1, 1))
        emote in @cower_emotes

      _ ->
        false
    end
  end

  @doc """
  Is creature `c` in a bout (it has its weapons out and swung not long ago)?
  """
  @spec in_bout?(map()) :: boolean()
  def in_bout?(c), do: Map.get(c, :spar_stance, false) and staged?(c)

  @doc """
  An idle tick of creature `c` (`Zone.Creatures`): a staged fighter whose swing is due swings at
  its partner, or stops when the partner isn't there to spar with. One that cowers (`cowers?/1`)
  only stands there. Others are left alone.
  `players` are the zone's players as `Zone.CreatureCombat` sees them (`position`,
  `connection`): a swing goes to those within #{40.0} m who see both fighters.
  """
  @spec tick(Creatures.t(), map(), integer(), map()) :: Creatures.t()
  def tick(cs, c, now, players \\ %{})

  def tick(cs, %{spar_partner: partner} = c, now, players) when is_integer(partner) do
    c = finish_swing(c)

    cond do
      cowers?(c.entity.creature_id) ->
        cs

      not Map.has_key?(c, :spar_next_at) ->
        put(cs, Map.put(c, :spar_next_at, now + Enum.random(@first_swing)))

      Map.get(c, :spar_next_at) > now ->
        put(cs, c)

      sparring?(cs, c, partner, now) ->
        put(cs, swing(c, Map.fetch!(cs.creatures, partner), now, players))

      true ->
        put(cs, c |> stop() |> Map.put(:spar_next_at, now + @retry_ms))
    end
  end

  def tick(cs, _c, _now, _players), do: cs

  @doc """
  A fight of its own ends creature `c`'s bout (`CreatureCombat.entered_combat/2`): the last swing's end is sent now,
  as its next idle tick comes only after the fight, and the next bout draws the weapons again.
  """
  @spec end_bout(map()) :: map()
  def end_bout(c), do: c |> finish_swing() |> Map.drop([:spar_stance, :spar_swung_at])

  defp put(cs, c), do: Creatures.update(cs, c.entity.guid, fn _ -> c end)

  defp sparring?(cs, c, partner_guid, now) do
    with %{} = partner <- Map.get(cs.creatures, partner_guid),
         true <- ready?(c) and (ready?(partner) or fights_ahead?(c, partner, now)) do
      distance(
        CreatureCombat.current_position(c, now),
        CreatureCombat.current_position(partner, now)
      ) <=
        @max_distance + @drift
    else
      _ -> false
    end
  end

  # (a fighter a script walks away, `CreatureCombat.script_move/4`, is not at hand; nor is one a
  # player is using, SetBusy)
  defp ready?(c),
    do:
      c.ai.state == :idle and not AI.dead?(c.ai) and not Map.get(c, :despawned, false) and
        Map.get(c, :move) == nil and Map.get(c, :busy) != true

  # Does the partner fight somebody else (a player took it on) in front of `c`? Who is in a fight moves, so `c`, which
  # stands, strikes at it only where it faces.
  defp fights_ahead?(c, partner, now) do
    {yaw, _, _} = c.entity.rotation
    at = CreatureCombat.current_position(c, now)

    partner.ai.state == :combat and not AI.dead?(partner.ai) and
      not Map.get(partner, :despawned, false) and
      (Map.get(c, :spawn_def) || %{})[:spar] != true and
      facing?(
        %{position: at, yaw: yaw / 1},
        %{position: CreatureCombat.current_position(partner, now)},
        @ahead
      )
  end

  defp swing(c, partner, now, players) do
    guid = c.entity.guid
    cast_id = rem(System.unique_integer([:positive, :monotonic]) - 1, 0xFFFFFFFF) + 1
    # The attack its model can animate (CreatureCombat swaps a humanoid's for one it can play).
    [spell4_id | _] =
      CreatureCombat.auto_attacks(c.entity.creature_id, Map.get(c.entity, :display_info))

    position = CreatureCombat.current_position(c, now)
    {yaw, _, _} = c.entity.rotation
    initial = %{unit_id: guid, position: position, yaw: yaw / 1}
    pids = hearers(c, partner, position, players)

    # Weapons out once per bout, not every swing (each one could replay the draw).
    if now - Map.get(c, :spar_swung_at, now - @new_bout_ms - 1) > @new_bout_ms or
         not Map.get(c, :spar_stance, false),
       do: CreatureCombat.combat_stance(c, true)

    send_to(pids, %ServerSpellStart{
      server_unique_id: cast_id,
      spell4_id: spell4_id,
      root_spell4_id: 0,
      parent_spell4_id: 0,
      caster_id: guid,
      primary_target_id: partner.entity.guid,
      field_position: position,
      yaw: yaw / 1,
      initial_positions: [initial],
      telegraph_positions: [],
      user_initiated_spell_cast: false,
      use_creature_overrides: false
    })

    send_to(pids, %ServerSpellGo{
      server_unique_id: cast_id,
      primary_destination: position,
      target_infos: [
        %{
          unit_id: partner.entity.guid,
          target_flags: @target_flags,
          instance_count: 1,
          combat_result: @combat_result_hit,
          effects: []
        }
      ],
      initial_positions: [initial],
      telegraph_positions: []
    })

    # (an ambient emote it was playing is over: the swing's stance replaced it)
    c
    |> Map.delete(:emote_ends_at)
    |> Map.put(:spar_cast, {cast_id, pids})
    |> Map.put(:spar_stance, true)
    |> Map.put(:spar_swung_at, now)
    |> Map.put(:spar_next_at, now + Enum.random(interval(c)))
  end

  # The last swing's ServerSpellFinish, a tick after its Go (the swing's animation has played),
  # to the players who were sent the swing.
  defp finish_swing(%{spar_cast: {cast_id, pids}} = c) do
    send_to(pids, %ServerSpellFinish{server_unique_id: cast_id})
    Map.delete(c, :spar_cast)
  end

  defp finish_swing(c), do: c

  defp stop(%{spar_stance: true} = c) do
    CreatureCombat.combat_stance(c, false)
    Map.delete(c, :spar_stance)
  end

  defp stop(c), do: c

  # The players a swing goes to: within @hear_range of the fighter, and shown both units (only
  # players who were sent a unit know it, BezgelorWorld.CreatureViewers).
  defp hearers(c, partner, position, players) do
    near =
      for {_guid, %{position: p, connection: pid}} <- players,
          pid != nil,
          distance(p, position) <= hear_range(c),
          into: MapSet.new(),
          do: pid

    partner_viewers = MapSet.new(CreatureViewers.viewers(partner.entity.guid))

    Enum.filter(
      CreatureViewers.viewers(c.entity.guid),
      &(MapSet.member?(partner_viewers, &1) and MapSet.member?(near, &1))
    )
  end

  defp interval(c) do
    if (Map.get(c, :spawn_def) || %{})[:spar] == true, do: @placed_interval, else: @interval
  end

  defp hear_range(c) do
    if (Map.get(c, :spawn_def) || %{})[:spar] == true, do: @placed_hear_range, else: @hear_range
  end

  defp send_to([], _packet), do: :ok

  defp send_to(pids, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    data = PacketWriter.to_binary(writer)
    Enum.each(pids, &BezgelorProtocol.Connection.send_packet(&1, module.opcode(), data))
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
