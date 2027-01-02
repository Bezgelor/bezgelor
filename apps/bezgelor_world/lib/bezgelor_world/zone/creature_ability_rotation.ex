defmodule BezgelorWorld.Zone.CreatureAbilityRotation do
  @moduledoc """
  An unscripted creature's abilities in a fight: which of its spells it casts
  in place of a swing, and when (`BezgelorWorld.Zone.CreatureCombat`).

  Scripted creatures (bosses, dungeon trash with an encounter block) keep their
  own rotations (`BezgelorWorld.Script.Encounter`). Every other creature had
  only its auto-attack, because the client tables do not say which spells a
  creature casts. The lists come from `BezgelorData.CreatureAbilities` (the
  archived Jabbithole lists merged with the spells seen cast in captured
  traffic, and designed overrides); the timing here is
  designed (docs/design/designed-values.md, Combat: creatures):

    * each ability first comes up 4 to 8 s after the creature first
      reaches its target, so a pull opens with swings and abilities do not all
      fire together; one that recordings show the creature begin with
      (`CreatureAbilities.opens/1`) is up first, at 4 s;
    * an ability is not used again for its Spell4 cooldown, and never sooner
      than 8 s (10 s for a creature up to level 6, one made for a group and one in an
      instance) or than its creature's record says (`CreatureAbilities.pauses/1`), plus up
      to 3 s at random (a pack does not cast in step);
    * two abilities of one creature are at least 5 s apart;
    * an ability takes the creature's next swing: it is cast only when a
      swing is due, and the next swing waits for the swing interval or the
      ability's cast bar, whichever is longer;
    * a creature whose list was worked out (`creature_ability_kits.json`) leaves room for
      its pack: for each other creature on the same player its abilities come up 6 s later,
      and as long after the last such ability of any of them on that player
      (`kit_clock/4`). Whoever fights whom, 6 s pass after another one's cast at that player
      or at one beside them (`crossed?/5`), so that two casts do not fall together.

  Of the listed spells, the creature leaves out its auto-attacks, passives
  (`usable?/1`), spells with no effects, and spells another listed spell
  casts through a Proxy effect (those are part of that spell, not an
  ability of their own). Pets have none.

  It also holds back (`unwarned?/1`) every ability that would hit as its
  telegraph appears, or within 250 ms of it, as the spell pipeline runs it
  today: there is no time to step out (#273). One that a recording shows
  the creature cast, or that its page lists and a recording shows another creature
  cast, is not held back (`CreatureAbilities.unwarned/1`). A spell's NpcExecutionDelay
  (Spell4Effects type 35) is how long its caster waits before acting again
  (`CastMethod.stand_ms/1`): it does not delay the hit.

  A spell the client aims at its caster, with no telegraph and no damage, is
  cast at the creature itself (`aimed_at_self?/1`): the idle-scene spells of the
  captures, which knocked a player down with no warning.
  """

  alias BezgelorData.{CreatureAbilities, Store}
  alias BezgelorWorld.Spell.{CastMethod, Tether}
  alias BezgelorWorld.Zone.TetherAnchors

  import Bitwise

  @first_use_min_ms 4_000
  @first_use_max_ms 8_000
  # Of a creature that fights its target alone.
  @alone_first_use_min_ms 2_000
  @alone_first_use_max_ms 4_000
  @min_cooldown_ms 8_000
  # Of a creature up to level 6, one made for a group and one in an instance (`CreatureCombat`).
  @long_cooldown_ms 10_000
  @cooldown_jitter_ms 3_000
  @gap_ms 5_000
  # An ability of a kit waits this long for each other creature on its target.
  @pack_wait_ms 6_000
  # Players this near each other can both stand in the marks of one creature. The marks of the heaviest casts of a kit
  # reach as far from their caster (Ice Field, 49880); this is from player to player, so one between two reaches farther.
  @beside 26.0
  # A telegraphed hit this soon after its telegraph, or sooner, gives no time to step out.
  @min_warning_ms 250

  # Spell4Effects targetFlags: the primary target (0x2) and the units in a telegraph (0x4).
  @hits_others 0x6
  # Abilities held back by name, per Creature2.
  @held_by_name %{
    # The Yeti Snowstalker of the Landing Site: Freeze Breath, of the staged fights the recordings show it in ("[Flavor]").
    # Its cast bar runs 3 s, and it has no telegraph and hurts no player. Its Ice Breath (55635) is the breath of a fight.
    51_126 => [47_146],
    # The Mobius Physics Constructor of Avatus's yellow room: the Explorer Phase Laser Grid covers the whole floor for eight
    # seconds. The room it is made for, with its platforms, is not built: he stands among the raid at Avatus's side.
    46_267 => [45_321]
  }

  # NpcExecutionDelay: a wait, not a hit.
  @effect_npc_execution_delay 0x23

  # A Spell4 description that is not a combat ability of its own.
  @not_ability ~r/auto.?attack|\bpassive\b/i

  # Spell4Effects type Proxy (NexusForever SpellEffectType 0x1A): dataBits00 is the
  # proxied Spell4 (a Spell4Base when dataBits08 is 1).
  @effect_proxy 0x1A

  # `at_self` is there, and true, only for a spell cast at the creature itself (`aimed_at_self?/1`).
  @type ability :: %{
          required(:spell4_id) => pos_integer(),
          required(:range) => float(),
          required(:stand_ms) => non_neg_integer(),
          required(:cooldown_ms) => non_neg_integer(),
          optional(:at_self) => true
        }

  # Spell4TargetMechanics targetType of a spell whose target is its caster ("Self"), as the client aims it.
  @self_target_types [0, 2]

  # Spell4Effects types that hurt: Damage, Transference, DistanceDependentDamage, DistributedDamage (those of
  # `Spell.SupportEffects`).
  @damage_effects [0x05, 0x08, 0x0C, 0x21]

  # The exceptions of `aimed_at_self?/1`: Spell4 id => the retail recording that shows the spell land on the creature's
  # target. A spell named here is cast at the target again; `@self_aimed` in creature_self_aimed_test.exs changes with
  # it. None is known yet.
  @cast_at_target %{}

  @doc "The designed timings, for the docs and tests."
  @spec timings() :: map()
  def timings,
    do: %{
      first_use_ms: {@first_use_min_ms, @first_use_max_ms},
      alone_first_use_ms: {@alone_first_use_min_ms, @alone_first_use_max_ms},
      min_cooldown_ms: @min_cooldown_ms,
      long_cooldown_ms: @long_cooldown_ms,
      cooldown_jitter_ms: @cooldown_jitter_ms,
      gap_ms: @gap_ms,
      pack_wait_ms: @pack_wait_ms,
      min_warning_ms: @min_warning_ms
    }

  @doc """
  The abilities a Creature2 casts, from its listed spells
  (`BezgelorData.CreatureAbilities`), without the spells in `swings` (its
  auto-attacks), those `usable?/1` refuses and those held back (`held_back/2`). [] when it
  has none.
  """
  @spec for_creature(term(), [pos_integer()]) :: [ability()]
  def for_creature(creature_id, swings) do
    pauses = CreatureAbilities.pauses(creature_id)

    for spell <- listed(creature_id, swings), not held?(creature_id, spell) do
      Map.update!(aimed(spell), :cooldown_ms, &max(&1, Map.get(pauses, spell.id, 0)))
    end
  end

  defp aimed(spell) do
    if aimed_at_self?(spell),
      do: Map.put(ability(spell), :at_self, true),
      else: ability(spell)
  end

  @doc """
  The Spell4 ids of a Creature2's list held back: for want of a warning (`unwarned?/1`),
  because their tether's anchor is a unit the server does not place (`anchor_missing?/1`), or by
  name (`@held_by_name`).
  """
  @spec held_back(term(), [pos_integer()]) :: [pos_integer()]
  def held_back(creature_id, swings),
    do: for(spell <- listed(creature_id, swings), held?(creature_id, spell), do: spell.id)

  defp held?(creature_id, spell),
    do:
      (unwarned?(spell) and spell.id not in CreatureAbilities.unwarned(creature_id)) or
        anchor_missing?(spell) or
        spell.id in Map.get(@held_by_name, creature_id, [])

  @doc """
  Does `spell4` put a Tether (CCStateSet, CCState 20) whose anchor is a unit of its own that the
  server does not place?

  The CCStateAdditionalData row a Tether names (`dataBits07`) gives in `dataInt00` the Creature2
  the target is held to (`Spell.Tether.anchor_creature/1`): Loftite Lob's row 146 names the Loftite
  Tether (51942, "Loftitle Lob - Loftite Tether"; the tooltip: "Destroy the tether object to free
  yourself"), the Kel Voreth rows 86 to 88 Drokk's Enslavement Units. The zone places that unit
  where the tether lands and anchors the leash on it (`Zone.TetherAnchors`). Before it did, the
  leash was anchored on the caster, and the player's client held the player within the length of
  the caster's position: a Shoveljaw Boulderback that dug into the ground took the player under the
  terrain with it. So such an ability is held back when its anchor is not placed: when the unit is
  no Creature2. Designed (docs/design/designed-values.md). A Tether whose
  row names no unit (Tether Mine's 193) is anchored on its trap or caster as before.
  """
  @spec anchor_missing?(map()) :: boolean()
  def anchor_missing?(spell4) do
    case Tether.anchor_creature(spell4.id) do
      0 -> false
      unit -> not TetherAnchors.placeable?(unit)
    end
  end

  @doc """
  Does an ability's cast place the anchor unit its Tether names (`Zone.TetherAnchors`)? The
  request of the cast says so (`place_tether_anchor`).
  """
  @spec places_anchor?(ability()) :: boolean()
  def places_anchor?(%{spell4_id: id}), do: Tether.anchor_creature(id) > 0

  # The Spell4 rows of a creature's list that are abilities of their own.
  defp listed(creature_id, swings) do
    spells =
      creature_id
      |> CreatureAbilities.spell_ids()
      |> Enum.reject(&(&1 in swings))
      |> Enum.flat_map(fn id ->
        case Store.get(:spells, id) do
          {:ok, spell} -> [spell]
          _ -> []
        end
      end)

    effects = Map.new(spells, &{&1.id, Store.get_spell4_effects(&1.id)})
    proxied = proxied(spells, effects)

    for spell <- spells,
        usable?(spell),
        Map.get(effects, spell.id, []) != [],
        not MapSet.member?(proxied, {:spell, spell.id}),
        not MapSet.member?(proxied, {:base, Map.get(spell, :base_spell_id)}),
        do: spell
  end

  @doc """
  Would a creature's cast of `spell4` hit someone with 250 ms of warning or
  less? The warning is the cast's telegraph, or that of the spell whose Proxy
  casts it, drawn from the start of that cast (plus the row's
  `telegraphTimeStartMs`). The hits are the executions the server runs
  (`CastMethod.schedule/2`) of rows aimed at the primary target or at a
  telegraph's units; proxied spells are followed as if cast at once. (The
  server casts a creature's when its Proxy row says, `Spell.Caster`
  `proxy_wait/3`, so a late one may give more warning than is counted here.)
  Every Spell4Telegraph row counts, whether or not the client draws it (an
  undrawn one is an area hit with nothing to step out of).
  A spell with no telegraph anywhere in the chain is aimed at its target, not
  an area, and is not held back.
  """
  @spec unwarned?(map()) :: boolean()
  def unwarned?(spell4), do: unwarned?(spell4, 0, nil, MapSet.new())

  # `start`: when this cast starts, in ms after the first of the chain; `warned`: when the
  # first telegraph of the chain appears, or nil.
  defp unwarned?(spell4, start, warned, seen) do
    effects = Store.get_spell4_effects(spell4.id)
    warned = earliest(warned, telegraph_at(spell4.id, start))
    delay = effects |> Enum.map(&(Map.get(&1, :delayTime) || 0)) |> Enum.min(fn -> 0 end)
    seen = MapSet.put(seen, spell4.id)

    spell4
    |> CastMethod.schedule((Map.get(spell4, :cast_time) || 0) + delay)
    |> Map.fetch!(:steps)
    |> Enum.any?(fn step ->
      at = start + step.at

      effects
      |> Enum.filter(&CastMethod.in_phase?(&1, step.phase))
      |> Enum.any?(&unwarned_row?(&1, at, warned, seen))
    end)
  end

  defp unwarned_row?(%{effectType: @effect_proxy} = effect, at, warned, seen) do
    with {:ok, child} <- proxy_spell(effect),
         false <- MapSet.member?(seen, child.id) do
      unwarned?(child, at + (Map.get(effect, :tickTime) || 0), warned, seen)
    else
      _ -> false
    end
  end

  defp unwarned_row?(%{effectType: @effect_npc_execution_delay}, _at, _warned, _seen), do: false

  defp unwarned_row?(effect, at, warned, _seen),
    do:
      warned != nil and at - warned <= @min_warning_ms and
        band(Map.get(effect, :targetFlags) || 0, @hits_others) != 0

  defp proxy_spell(effect) do
    case proxy_target(effect) do
      {:spell, id} -> Store.get(:spells, id)
      {:base, base} -> Store.get_spell4_for_tier(base, 1)
      nil -> :error
    end
  end

  defp telegraph_at(spell4_id, start) do
    case Store.get_spell4_telegraphs(spell4_id) do
      [] -> nil
      rows -> start + (rows |> Enum.map(&(Map.get(&1, :telegraphTimeStartMs) || 0)) |> Enum.min())
    end
  end

  defp earliest(nil, other), do: other
  defp earliest(time, nil), do: time
  defp earliest(a, b), do: min(a, b)

  @doc """
  Does a creature cast `spell4` at itself instead of at its target?

  Yes for a spell that the client aims at its caster (Spell4TargetMechanics `targetType` 0 or 2), that has rows for
  its primary target or for telegraph targets (targetFlags 0x2, 0x4), and that has neither a telegraph nor damage, in
  itself or in a spell its Proxy rows cast. On the creature lists of today four spells change by it: Gnashing Jaws
  (44804) and Maul (47143), whose rows then land on nobody, and Bolster Shields (55186) and Prey Damage Taken Increase
  (38225), whose rows land on the creature.

  They were cast at the player, who was knocked down with nothing to step out of, or was given the creature's own
  shield. Derived, not proven: the client's own target search for the knockdowns (Spell4AoeTargetConstraints,
  the nearest unit, foe or ally) would allow a player. The recordings and what they are worth are in
  docs/design/designed-values.md. A recording that shows one of the spells land on a player puts it in
  `@cast_at_target` (`exceptions`), with the recording as its basis.

  "Harmless" means no damage and no telegraph, nothing more: a stun, a push or a summon passes. That is right for the
  spells listed today, each looked at. A spell added to the lists later turns the list test red and is to be looked at.

  A spell with damage is left as it was: many bosses' attacks are aimed this way, and would hit nobody. So is one
  whose Proxy names a spell we do not have, and one with rows for its caster only, which land on it anyway.
  """
  @spec aimed_at_self?(map(), %{pos_integer() => String.t()}) :: boolean()
  def aimed_at_self?(spell4, exceptions \\ @cast_at_target) do
    not is_map_key(exceptions, spell4.id) and
      Store.spell4_target_type(spell4) in @self_target_types and
      Enum.any?(Store.get_spell4_effects(spell4.id), &reaches_others?/1) and
      harmless?(spell4, MapSet.new())
  end

  defp reaches_others?(%{effectType: @effect_npc_execution_delay}), do: false
  defp reaches_others?(effect), do: band(Map.get(effect, :targetFlags) || 0, @hits_others) != 0

  # No telegraph and no damage row, in the spell or in any its Proxy rows cast.
  defp harmless?(spell4, seen) do
    seen = MapSet.put(seen, spell4.id)

    Store.get_spell4_telegraphs(spell4.id) == [] and
      Enum.all?(Store.get_spell4_effects(spell4.id), &harmless_row?(&1, seen))
  end

  defp harmless_row?(%{effectType: type}, _seen) when type in @damage_effects, do: false

  defp harmless_row?(%{effectType: @effect_proxy} = effect, seen) do
    case proxy_spell(effect) do
      {:ok, child} -> MapSet.member?(seen, child.id) or harmless?(child, seen)
      _ -> false
    end
  end

  defp harmless_row?(_effect, _seen), do: true

  @doc """
  Whether a Spell4 row is a combat ability a creature casts of its own accord:
  not an auto-attack and not a passive (by its developer description).
  """
  @spec usable?(map()) :: boolean()
  def usable?(spell) do
    description = Map.get(spell, :description) || ""
    not Regex.match?(@not_ability, description)
  end

  @doc "An ability entry for a Spell4 row: its range, how long its caster stands for it, its cooldown."
  @spec ability(map()) :: ability()
  def ability(spell) do
    %{
      spell4_id: spell.id,
      range: (Map.get(spell, :max_range) || 0) / 1,
      stand_ms: CastMethod.stand_ms(spell),
      cooldown_ms: max(Map.get(spell, :cooldown) || 0, @min_cooldown_ms)
    }
  end

  # The spells (and bases) the listed spells' Proxy effects cast.
  defp proxied(spells, effects) do
    for spell <- spells,
        effect <- Map.get(effects, spell.id, []),
        Map.get(effect, :effectType) == @effect_proxy,
        proxied = proxy_target(effect),
        proxied != nil,
        into: MapSet.new(),
        do: proxied
  end

  defp proxy_target(effect) do
    case {Map.get(effect, :dataBits08, 0), Map.get(effect, :dataBits00, 0)} do
      {_, 0} -> nil
      {1, base} -> {:base, base}
      {_, id} -> {:spell, id}
    end
  end

  @doc """
  When each ability first comes up in a fight that reaches its target at `now`:
  `%{spell4_id => ready_at}`. Sooner (2 to 4 s, not 4 to 8) when no other creature fights that target (`alone?`): in a
  short fight the later one never comes. The caller leaves creatures up to level 6 at 4 to 8 s (`CreatureCombat`).
  """
  @spec start([ability()], integer(), boolean()) :: %{pos_integer() => integer()}
  def start(abilities, now, alone? \\ false) do
    {first, last} =
      if alone?, do: {@alone_first_use_min_ms, @alone_first_use_max_ms}, else: {@first_use_min_ms, @first_use_max_ms}

    Map.new(abilities, fn a -> {a.spell4_id, now + first + :rand.uniform(last - first + 1) - 1} end)
  end

  @doc "The first times of `start/2` with `spell4_id` (one of them, or nil) up before every other."
  @spec opening(%{pos_integer() => integer()}, pos_integer() | nil, integer()) :: %{pos_integer() => integer()}
  def opening(ready, spell4_id, now) when is_map_key(ready, spell4_id),
    do: Map.put(ready, spell4_id, now + @first_use_min_ms - 1)

  def opening(ready, _spell4_id, _now), do: ready

  @doc """
  The ability to cast now, or nil: of those whose time has come and that reach
  the target (`edge_distance`, the distance between the two units' edges; an
  ability with no range reaches whatever is in swing reach), the one that has
  waited longest. None within the gap after the last one (`last_at`).
  """
  @spec pick([ability()], map(), integer() | nil, number(), integer()) :: ability() | nil
  def pick(abilities, ready, last_at, edge_distance, now) do
    if is_integer(last_at) and now - last_at < @gap_ms do
      nil
    else
      abilities
      |> Enum.filter(fn a ->
        at = Map.get(ready, a.spell4_id)
        is_integer(at) and at <= now and reaches?(a, edge_distance)
      end)
      |> Enum.min_by(&Map.fetch!(ready, &1.spell4_id), &<=/2, fn -> nil end)
    end
  end

  defp reaches?(%{range: range}, edge_distance) when range > 0, do: edge_distance <= range
  defp reaches?(_ability, _edge_distance), do: true

  @doc """
  The time `pick/5` goes by for a creature of a kit: `now` less 6 s for each of the `others`, the
  creatures that fight the same player besides it. nil while the last ability of a kit on that player
  (at `last_kit_at`, whoever cast it) is not that long ago. `more` counts as further ones: a Prime,
  which hits two and a half times as hard as a Grunt, leaves room for itself as well.
  """
  @spec kit_clock(non_neg_integer(), non_neg_integer(), integer() | nil, integer()) ::
          integer() | nil
  def kit_clock(others, more, last_kit_at, now) do
    clock = now - @pack_wait_ms * (others + more)
    if is_integer(last_kit_at) and last_kit_at > clock, do: nil, else: clock
  end

  @typedoc "The last ability of a kit cast at each player: when, by which creature, and where the player stood."
  @type kit_casts :: %{
          non_neg_integer() => {integer(), non_neg_integer(), {float(), float(), float()}}
        }

  @doc """
  Would an ability of a kit of creature `me` at player `target`, who stands at `position`, fall together with
  another creature's? One was cast less than 6 s ago at that player, wherever they stood, or at one beside them.
  """
  @spec crossed?(kit_casts(), non_neg_integer(), non_neg_integer(), tuple(), integer()) ::
          boolean()
  def crossed?(kit_casts, me, target, position, now) do
    Enum.any?(kit_casts, fn {player, {at, caster, there}} ->
      caster != me and now - at < @pack_wait_ms and (player == target or beside?(there, position))
    end)
  end

  defp beside?({x1, y1, z1}, {x2, y2, z2}),
    do: (x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2 <= @beside ** 2

  @doc """
  After `ability` is cast at `now`: it comes up again after its cooldown (and the jitter), 10 s at least for a creature
  that keeps the `long?` one (`CreatureCombat` says which).
  """
  @spec used(map(), ability(), integer(), boolean()) :: map()
  def used(ready, ability, now, long? \\ false) do
    cooldown = if long?, do: max(ability.cooldown_ms, @long_cooldown_ms), else: ability.cooldown_ms
    Map.put(ready, ability.spell4_id, now + cooldown + :rand.uniform(@cooldown_jitter_ms + 1) - 1)
  end
end
