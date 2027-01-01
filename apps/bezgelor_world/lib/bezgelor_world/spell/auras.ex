defmodule BezgelorWorld.Spell.Auras do
  @moduledoc """
  A unit's auras (lasting spell effects) as pure functions: the one aura
  container players (zone player info `:auras`) and creatures (`Zone.Creatures`
  state `:auras`) share. Each function returns the new container and the
  events the zone turns into packets and side effects
  (`BezgelorWorld.Spell.AuraPackets`, `Zone.Instance`, `Zone.Creatures`).

  An aura is one Spell4Effects row on one unit, keyed by its effect unique id:

      %{effect_unique_id, effect_id, spell4_id, type, cast_id, caster_guid,
        duration, expires_at (nil: until removed), stacks, cc_state, modifier,
        periodic, proc, interrupt_armor, stealth, ...}

  The effects of one cast on one unit form an **application** (same
  `cast_id` and caster). Its later phases add no stack, except for a spell that
  counts its own (`counts_own_stacks?/1`: Fissure). A cast that is held on (`:held_on`)
  puts its endless visual (a Fluff row) on once: a repeat that finds it there changes
  nothing. Stacking works on applications:

    * Spell4.spell4StackGroupId names a Spell4StackGroup (stackCap,
      stackTypeEnum). Group 2 (cap 0, type 4: 26,699 spells) and the other
      type 4/5 groups don't group spells: a spell re-applied by the same
      caster refreshes its earlier application (replaces it).
    * Other groups: the applications on a unit of spells in the group are
      counted per caster (stackTypeEnum 0 and 2) or across casters (1 and 3);
      upgraded Bolster also counts per caster, as its cast gate does, and
      keeps its applications on separate timers. Other spells replace an
      earlier application of the same spell and, with a cap above 1, carry
      one more stack, or as many as the new one brings (`:stacks`, a Proxy
      row's dataBits09), up to the cap; the client shows the count
      (ServerSpellBuffsUpdate). With a cap above 1, a spell that does
      nothing but change its target's size (Build Snowlopp) keeps an
      application for each cast instead: the client multiplies the unit's
      size when a cast lands (0x1405d8c60) and divides it again when that
      cast is removed (0x1405d8a50), so a replaced one would undo its change. A cast competing for a slot in a full group
      replaces the application with the lowest Spell4.stackPriority (oldest
      first). When every application outranks it, the new one is refused.

  The stackTypeEnum meanings are designed (no client or NexusForever source
  names them): type 1 is what debuffs from different players use (Analyze
  Weakness' debuff, Mending Probes' HoT, Medic Power Charge cap 2), type 0
  what self buffs use (Volatile Injection, Phantasmal Armor, Stagger). See
  docs/design/designed-values.md "Spells: auras and effects".
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.TickTimes

  @type aura :: map()
  @type t :: %{non_neg_integer() => aura()}

  @typedoc """
  What changed: an aura `{:added, aura}`, `{:removed, aura, reason}` (reason
  `:expired`, `:replaced`, `:dispelled`, `:removed`, `:cancelled`,
  `:consumed`, `:persistence`, `:death`), `{:stacks, aura, count}` (the stack
  count of the application `aura` belongs to) or `{:refused, aura}`.
  """
  @type event ::
          {:added, aura()}
          | {:removed, aura(), atom()}
          | {:stacks, aura(), pos_integer()}
          | {:refused, aura()}

  @ungrouped_types [4, 5]
  @default_group 2
  # Ranked Bolster's type-60 cast prerequisite limits only this caster's stacks.
  @bolster_stack_group 2_410
  # Type-1 groups that retail keeps per caster. Fatal Wounds (Stalker AMP 798, proxy 40935, group 707):
  # in a WildStar Logs raid report with four Stalkers, their copies tick on the boss in the same second.
  # Tier 8 Fissure (group 1363, its proxy 60111 alone): like Bolster's, its type-60 condition counts this caster's stacks.
  @per_caster_groups [@bolster_stack_group, 707, 1_363]
  # A spell kept per caster in a type-1 group whose other spells are not. Annihilation's Tier 8 mark 77045 (group
  # 1267, cap 1, with the wave spells' counter 60067): its condition, prerequisite 40089, asks for the Medic's own
  # mark, so two Medics' overlapping fields must not take each other's off with every pulse.
  @per_caster_spells [77_045]

  @doc """
  Does a player's death end `aura`? A timed aura does, except a reward bonus (a RewardPropertyModifier,
  `reward_bonus`: the experience or reputation boost of a Flask of Experience, 4 hours, a Settler's
  Experience Station or a store boost). GitHub #1828: a used Flask of Experience was gone after the
  player died. Nor does it end a Provisionary mount licence (`CarriedBuffs.licence?/1`): a death used to take
  its buff off until the next zone entry. Designed (docs/design/designed-values.md, "Auras at death"); a
  lasting-until-removed aura stays, as before.
  """
  @spec ends_on_death?(aura()) :: boolean()
  def ends_on_death?(aura), do: is_integer(aura[:expires_at]) and not outlasts_death?(aura)

  defp outlasts_death?(aura) do
    Map.has_key?(aura, :reward_bonus) or
      BezgelorWorld.Spell.CarriedBuffs.licence?(aura[:spell4_id])
  end

  @doc """
  The selector for `remove/4` at the death of the player who has `auras`: those that end (`ends_on_death?/1`), but none of a
  cast that also put on one that outlasts it. A removal takes a cast's auras together, so the store's experience
  flasks (81727 to 81729, 87210: a reward bonus and two timed properties) were lost whole at every death (GitHub #4278).
  """
  @spec ending_at_death(t()) :: (aura() -> boolean())
  def ending_at_death(auras) do
    kept =
      for {_id, aura} <- auras,
          outlasts_death?(aura),
          into: MapSet.new(),
          do: application_of(aura)

    &(ends_on_death?(&1) and not MapSet.member?(kept, application_of(&1)))
  end

  defp application_of(aura), do: {aura[:cast_key], aura[:spell4_id]}

  @doc "An empty container."
  @spec new() :: t()
  def new, do: %{}

  @doc """
  Add `aura` (from `Spell.Caster` `{:apply_aura, target, aura}`) at `now`,
  applying the stacking rules. Sets `expires_at` (nil for a duration of 0,
  "until removed") and the first periodic tick.
  A supplied `stack_count` replaces the normal increment for counters
  maintained by the zone. Zero removes the old and newly reported buff.
  """
  @spec add(t(), aura(), integer(), non_neg_integer() | nil) :: {t(), [event()]}
  def add(auras, aura, now, stack_count \\ nil) do
    aura =
      aura
      |> Map.put(:stacks, stack_count || Map.get(aura, :stacks, 1))
      |> Map.put(:cast_key, {aura.caster_guid, Map.get(aura, :cast_id, 0)})
      |> Map.put(:applied_at, now)
      |> Map.put(:expires_at, expires_at(aura, now))
      |> first_tick(now)

    cond do
      stack_count == 0 ->
        {auras, events} = remove(auras, {:spell4, aura.spell4_id}, :removed)
        {auras, events ++ [{:removed, aura, :removed}]}

      true ->
        case application(auras, aura) do
          [] ->
            add_application(auras, aura, stack_count)

          rows ->
            if still_held?(aura, rows),
              do: {auras, []},
              else: add_to_application(auras, aura, rows)
        end
    end
  end

  # A repeat of a held cast (`Spell.Caster`, `held_on/2`) brings its endless Fluff row, which only shows, while the
  # one of an earlier repeat is still on the unit. Each repeat has a new effect id, so they piled up for as long as the
  # cast was held on.
  # (Until removed: a duration of 0, or that of a spell of endless duration, 0xFFFFFFFF ms, `AuraEffects.bounded/2`.
  # Not for a spell that removes its own earlier copy with each execution, `AuraEffects.landed_before/2`: held on, its
  # visual would go with the old copy. None that is held on does.)
  @effect_fluff 0x11
  @until_removed [0, 0xFFFF_FFFF]

  defp still_held?(%{held_on: true, type: @effect_fluff, duration: ms, effect_id: row}, rows)
       when ms in @until_removed,
       do: Enum.any?(rows, &(&1.effect_id == row and &1.duration in @until_removed))

  defp still_held?(_aura, _rows), do: false

  defp add_to_application(auras, aura, rows) do
    counted? = counts_own_stacks?(aura.spell4_id)

    stacks =
      if counted?,
        do: execution_stacks(aura, rows),
        else: rows |> Enum.map(& &1.stacks) |> Enum.max()

    aura = %{aura | stacks: stacks}
    events = [{:added, aura}] ++ if(counted?, do: stack_event(aura, stacks), else: [])

    {auras, aura} =
      case Enum.find(rows, &Map.has_key?(&1, :renewal_ticks)) do
        nil ->
          {auras, aura}

        lead ->
          {aura, waiting} = take_waiting_tick(aura, lead.renewal_ticks)
          {Map.put(auras, lead.effect_unique_id, put_waiting_ticks(lead, waiting)), aura}
      end

    {Map.put(auras, aura.effect_unique_id, aura), events}
  end

  # The stacks a cast's application has once `aura` lands: one more than the copy an earlier phase of the cast
  # put on with the same row, if that copy still lasts. Another row of the same phase adds none.
  defp execution_stacks(aura, rows) do
    lasting = Enum.reject(rows, &expired?(&1, aura.applied_at))

    case Enum.filter(lasting, &(&1.effect_id == aura.effect_id)) do
      [] ->
        lasting |> Enum.map(& &1.stacks) |> Enum.max(fn -> 1 end)

      copies ->
        min((copies |> Enum.map(& &1.stacks) |> Enum.max()) + 1, max(rule(aura.spell4_id).cap, 1))
    end
  end

  # Does a row of the spell ask its target for stacks of the spell itself from its caster (a target prerequisite
  # of type 60 that names the spell)? Its phases are what stacks it: Tier 8 Fissure's proxy (60111) deals row
  # 145014 in its third phase to a foe with 2 of them (Prerequisite 24181), "after landing a hit with all ticks"
  # (GitHub #2588). No other spell in the client's tables has such a row and more than one execution.
  @prerequisite_spell_stack 60

  defp counts_own_stacks?(spell4_id) do
    spell4_id
    |> Store.get_spell4_effects()
    |> Enum.any?(fn row ->
      with id when is_integer(id) and id > 0 <- Map.get(row, :prerequisiteIdTargetApply),
           {:ok, prerequisite} <- Store.get_prerequisite(id) do
        Enum.any?(0..2, fn i ->
          Map.get(prerequisite, :"prerequisiteTypeId#{i}") == @prerequisite_spell_stack and
            Map.get(prerequisite, :"objectId#{i}") == spell4_id
        end)
      else
        _ -> false
      end
    end)
  end

  defp add_application(auras, aura, stack_count) do
    rule = rule(aura.spell4_id)

    # A new cast must not inherit or compete with stacks that have already
    # expired, even if the zone has not run its next expiry sweep.
    {expired, candidates} =
      auras
      |> scope(aura, rule)
      |> Enum.split_with(&(rule.cap > 1 and expired?(&1, aura.applied_at)))

    # The zone ticks before expiring an aura. Retain any periodic action due
    # by its deadline for that sweep, without letting it compete for a slot.
    expired = Enum.reject(expired, &pending_tick?/1)
    {auras, expired_events} = drop(auras, expired, :expired)
    {auras, events} = add_application(auras, aura, stack_count, rule, candidates)
    {auras, expired_events ++ events}
  end

  defp add_application(auras, aura, stack_count, rule, candidates) do
    # Every ranked Bolster cast takes its own slot, with its own tick and
    # expiry timers. Only the effects of that cast share the application.
    # So does every cast of a stacking spell that only changes the size.
    {same, others} =
      if rule.group == @bolster_stack_group or (rule.cap > 1 and size_only?(aura.spell4_id)),
        do: {[], candidates},
        else: Enum.split_with(candidates, &(&1.spell4_id == aura.spell4_id))

    # The stacks this cast brings: usually one, more when the Proxy row that cast it says so (Steadfast's 3).
    aura = %{aura | stacks: stack_count || min(aura.stacks, max(rule.cap, 1))}
    added = [{:added, aura}] ++ stack_event(aura, aura.stacks)

    cond do
      same != [] ->
        stacks =
          stack_count ||
            if rule.cap > 1,
              do: min((same |> Enum.map(& &1.stacks) |> Enum.max()) + aura.stacks, rule.cap),
              else: 1

        {auras, removed} = drop(auras, same, :replaced)
        waiting = waiting_ticks(same, aura.caster_guid)
        {aura, waiting} = take_waiting_tick(%{aura | stacks: stacks}, waiting)
        aura = aura |> put_waiting_ticks(waiting) |> carry_interrupt_armor(same, rule)

        events = removed ++ [{:added, aura}] ++ stack_event(aura, stacks)
        {Map.put(auras, aura.effect_unique_id, aura), events}

      rule.grouped and length(applications(others)) >= max(rule.cap, 1) ->
        victim =
          others
          |> applications()
          |> Enum.min_by(fn app -> {priority(hd(app)), oldest(app)} end)

        if priority(hd(victim)) <= rule.priority do
          {auras, removed} = drop(auras, victim, :replaced)
          {Map.put(auras, aura.effect_unique_id, aura), removed ++ added}
        else
          {auras, [{:refused, aura}]}
        end

      true ->
        {Map.put(auras, aura.effect_unique_id, aura), added}
    end
  end

  # A stacking interrupt armor spell adds its points to what the replaced application has left:
  # Phantasmal Armor casts "Interrupt Armor - 5 Seconds" (76766, group 1756, cap 999) once, and twice
  # from tier 4 ("Grant an additional Interrupt Armor", text 508465). Points already spent stay spent,
  # so the stack count is only the ceiling.
  defp carry_interrupt_armor(%{interrupt_armor: points} = aura, replaced, %{cap: cap})
       when cap > 1 do
    left =
      replaced
      |> Enum.filter(&(&1.effect_id == aura.effect_id))
      |> Enum.map(&(Map.get(&1, :interrupt_armor) || 0))
      |> Enum.sum()

    %{aura | interrupt_armor: min(left + points, aura.stacks * points)}
  end

  defp carry_interrupt_armor(aura, _replaced, _rule), do: aura

  # What the replaced rows leave to the ones that renew them. A shared stack group
  # may replace another caster's application, but that is not a renewal.
  #
  # A row that ticks by itself (`TickTimes`) begins anew with every renewal: at once, or after its delay. It takes over no
  # more than when the old one last ticked and would again (`{:own, ticked_at, next}`). Any other row (a creature's, a
  # class's field) keeps the tick that is waiting, if the old one could still have delivered it.
  defp waiting_ticks(replaced, caster_guid) do
    Enum.reduce(replaced, %{}, fn
      %{
        caster_guid: ^caster_guid,
        ticks_by_row: true,
        effect_id: effect,
        periodic: %{tick_ms: tick},
        next_tick_at: next
      } = aura,
      waiting ->
        Map.put(waiting, {effect, tick}, {:own, aura[:ticked_at], next})

      %{
        caster_guid: ^caster_guid,
        effect_id: effect,
        periodic: %{tick_ms: tick},
        next_tick_at: at
      } = aura,
      waiting
      when is_integer(at) ->
        if ticks_at?(aura, at),
          do: Map.update(waiting, {effect, tick}, at, &min(&1, at)),
          else: waiting

      _, waiting ->
        waiting
    end)
  end

  # A field that casts a burn again just as the burn ticks (Nullifier: a pulse each second, a tick each second) renews it
  # with the zone's sweep that ran the tick, or right after. The old tick and the one of the renewal are then one, as in the
  # retail logs (9 ticks for a foe in the whole field, not 15), and the next comes when the old one was to tick again. The
  # time is counted from when the old tick was due: a sweep may come 250 ms after that, and take a while. Only what a
  # periodic effect casts (`periodic_origin`) keeps step with the ticks so; a player's own renewal always ticks.
  @same_pulse_ms 300

  defp take_waiting_tick(%{periodic: %{tick_ms: tick}, next_tick_at: fresh} = aura, waiting) do
    case Map.pop(waiting, {aura.effect_id, tick}) do
      {nil, waiting} ->
        {aura, waiting}

      {{:own, ticked, next}, waiting} ->
        {%{aura | next_tick_at: renewed_tick(aura, ticked, next)}, waiting}

      {at, waiting} ->
        {%{aura | next_tick_at: min(fresh, at)}, waiting}
    end
  end

  defp take_waiting_tick(aura, waiting), do: {aura, waiting}

  # A delayed row without an end (Resource Probes' Focus 82564, every 2 s) keeps the waiting tick when a proc puts it on
  # again: the logs show renewals of timed rows only, and one that waited anew each time might never tick.
  defp renewed_tick(%{periodic: %{tick_ms: tick}, next_tick_at: fresh} = aura, ticked, next) do
    cond do
      aura[:periodic_origin] == true and is_integer(ticked) and fresh - ticked <= @same_pulse_ms ->
        min(fresh + tick, next)

      endless?(aura) and fresh > aura.applied_at ->
        min(fresh, next)

      true ->
        fresh
    end
  end

  # (Energy Pulse's 79284 has a spell duration of 0xFFFFFFFF ms, so an end 50 days away)
  @endless_ms 0xFFFF_FFFF
  defp endless?(aura),
    do: aura.expires_at == nil or (Map.get(aura, :duration) || 0) >= @endless_ms

  # The first row replaces the whole application. Carry unused deadlines on
  # that row so subsequent rows of this cast can renew their own matching ticks.
  defp put_waiting_ticks(aura, waiting) when map_size(waiting) == 0,
    do: Map.delete(aura, :renewal_ticks)

  defp put_waiting_ticks(aura, waiting), do: Map.put(aura, :renewal_ticks, waiting)

  defp pending_tick?(%{periodic: %{tick_ms: _}, next_tick_at: next, expires_at: deadline} = aura)
       when is_integer(next) and is_integer(deadline),
       do: ticks_at?(aura, next)

  defp pending_tick?(_aura), do: false

  defp stack_event(aura, stacks) when is_integer(stacks) and stacks > 1,
    do: [{:stacks, aura, stacks}]

  defp stack_event(_aura, _stacks), do: []

  @doc "Update an existing zone-controlled aura's stack count without recasting it."
  @spec set_stack_count(t(), non_neg_integer(), non_neg_integer()) :: {t(), [event()]}
  def set_stack_count(auras, spell4_id, 0), do: remove(auras, {:spell4, spell4_id}, :removed)

  def set_stack_count(auras, spell4_id, count) when count > 0 do
    Enum.reduce(auras, {auras, []}, fn
      {id, %{spell4_id: ^spell4_id, stacks: old_count} = aura}, {current, events}
      when old_count != count ->
        aura = %{aura | stacks: count}
        {Map.put(current, id, aura), [{:stacks, aura, count} | events]}

      _aura, acc ->
        acc
    end)
  end

  # The applications the new one competes with: grouped spells by stack group
  # (per caster when not shared), ungrouped ones by spell and caster. A proc an ally's passive keeps on
  # the unit (`placed`, `Zone.AllyListeners`) is not a copy of the unit's own passive of that spell:
  # two Medics with Emergency (stack group 2218, cap 1) would take each other's AMP off.
  defp scope(auras, aura, rule) do
    Enum.filter(Map.values(auras), fn a ->
      a.cast_key != aura.cast_key and
        Map.get(a, :placed, false) == Map.get(aura, :placed, false) and
        if rule.grouped do
          rule(a.spell4_id).group == rule.group and
            (rule.shared or a.caster_guid == aura.caster_guid)
        else
          a.spell4_id == aura.spell4_id and a.caster_guid == aura.caster_guid
        end
    end)
  end

  @doc "Do applications of `spell4_id` by these two casters share one place on a unit (`scope/3`)?"
  @spec one_place?(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: boolean()
  def one_place?(_spell4_id, caster_guid, caster_guid), do: true
  def one_place?(spell4_id, _caster_guid, _other), do: one_place_for_all?(spell4_id)

  @doc "Do applications of `spell4_id` by any two casters share one place on a unit?"
  @spec one_place_for_all?(non_neg_integer()) :: boolean()
  def one_place_for_all?(spell4_id) do
    rule = rule(spell4_id)
    rule.grouped and rule.shared
  end

  @doc """
  A spell's stacking rule: `%{group, cap, type, priority, grouped, shared}`
  (Spell4.spell4StackGroupId / stackPriority, Spell4StackGroup).
  """
  @spec rule(non_neg_integer()) :: map()
  def rule(spell4_id) do
    row = Store.get_spell4_aura(spell4_id)
    group = Map.get(row, :spell4StackGroupId, @default_group)

    {cap, type} =
      case Store.get_spell4_stack_group(group) do
        {:ok, g} -> {Map.get(g, :stackCap, 0) || 0, Map.get(g, :stackTypeEnum, 4) || 4}
        :error -> {0, 4}
      end

    %{
      group: group,
      cap: cap,
      type: type,
      priority: Map.get(row, :stackPriority, 100),
      grouped: group != @default_group and type not in @ungrouped_types,
      shared:
        type in [1, 3] and group not in @per_caster_groups and spell4_id not in @per_caster_spells
    }
  end

  @doc """
  Of the spells `spells`, cast in that order, the ones that hold the stack groups of the spells `of`: as many as a
  group's cap allows, the highest priorities first and of equal ones the last cast (`add/4`). Spells of other
  groups, and of none, are left out.
  """
  @spec stack_winners([non_neg_integer()], [non_neg_integer()]) :: [non_neg_integer()]
  def stack_winners(spells, of) do
    groups =
      for spell <- of, %{grouped: true, group: group} <- [rule(spell)], uniq: true, do: group

    spells
    |> Enum.map(&{&1, rule(&1)})
    |> Enum.with_index()
    |> Enum.filter(fn {{_spell, rule}, _index} -> rule.group in groups end)
    |> Enum.group_by(fn {{_spell, rule}, _index} -> rule.group end)
    |> Enum.flat_map(fn {_group, [{{_, %{cap: cap}}, _} | _] = held} ->
      held
      |> Enum.sort_by(fn {{_spell, rule}, index} -> {rule.priority, index} end, :desc)
      |> Enum.take(max(cap, 1))
      |> Enum.map(fn {{spell, _rule}, _index} -> spell end)
    end)
  end

  # SpellEffectType Scale.
  @scale 18
  defp size_only?(spell4_id) do
    rows = Store.get_spell4_effects(spell4_id)
    rows != [] and Enum.all?(rows, &(Map.get(&1, :effectType) == @scale))
  end

  defp priority(aura), do: rule(aura.spell4_id).priority
  defp oldest(app), do: app |> Enum.map(&(&1[:applied_at] || 0)) |> Enum.min()

  defp application(auras, aura),
    do:
      Enum.filter(
        Map.values(auras),
        &(&1.cast_key == aura.cast_key and &1.spell4_id == aura.spell4_id)
      )

  defp applications(list), do: list |> Enum.group_by(&{&1.cast_key, &1.spell4_id}) |> Map.values()

  defp drop(auras, victims, reason) do
    {Map.drop(auras, Enum.map(victims, & &1.effect_unique_id)),
     Enum.map(victims, &{:removed, &1, reason})}
  end

  @doc """
  Remove the auras `fun` selects (SpellForceRemove, dispel, cancel, death).
  With `whole_application: true` (default) every aura of an application one
  selected aura belongs to goes too, so the client's buff (one per cast)
  goes away cleanly.

  `caster_guid: guid` restricts selection to applications from that caster.

  `stacks: n` subtracts that many stacks per selected application, removing
  the application only if no stacks remain. `one_stack: true` is shorthand for one.

  `keep: ids` leaves the auras with these effect unique ids alone: what the removing cast itself has just
  put on the unit. Those the removal named start again at one stack (`fresh_stack/2`).
  """
  @spec remove(t(), (aura() -> boolean()) | term(), atom(), keyword()) :: {t(), [event()]}
  def remove(auras, fun, reason, opts \\ []) do
    matches? = selector(fun)
    caster = opts[:caster_guid]

    selected =
      Enum.filter(Map.values(auras), fn aura ->
        (is_nil(caster) or aura.caster_guid == caster) and matches?.(aura)
      end)

    keep = Keyword.get(opts, :keep, [])

    {auras, kept_events} =
      fresh_stack(auras, Enum.filter(selected, &(&1.effect_unique_id in keep)))

    selected =
      if Keyword.get(opts, :whole_application, true) do
        keys = MapSet.new(selected, &{&1.cast_key, &1.spell4_id})
        auras |> Map.values() |> Enum.filter(&MapSet.member?(keys, {&1.cast_key, &1.spell4_id}))
      else
        selected
      end

    selected = Enum.reject(selected, &(&1.effect_unique_id in keep))

    selected =
      case Keyword.get(opts, :limit) do
        n when is_integer(n) ->
          selected |> applications() |> Enum.take(n) |> List.flatten()

        _ ->
          selected
      end

    stacks = Keyword.get(opts, :stacks, if(opts[:one_stack], do: 1))

    {auras, events} =
      case stacks do
        n when is_integer(n) and n > 0 -> remove_stacks(auras, selected, n, reason)
        _ -> drop(auras, selected, reason)
      end

    {auras, kept_events ++ events}
  end

  # The kept auras that the removal named start again at one stack: the cast took over the stacks of the
  # application it replaced (`add_application/5`, a stack group with a cap), and the removal is the spell's
  # own way of clearing that application. The Settler Experience Booster (25859, stack group 399) gained a
  # stack with each cast of its station instead of starting anew.
  defp fresh_stack(auras, kept) do
    kept
    |> Enum.filter(&(Map.get(&1, :stacks, 1) > 1))
    |> applications()
    |> Enum.reduce({auras, []}, fn [first | _] = app, {auras, events} ->
      auras = Enum.reduce(app, auras, &Map.put(&2, &1.effect_unique_id, %{&1 | stacks: 1}))
      {auras, events ++ [{:stacks, %{first | stacks: 1}, 1}]}
    end)
  end

  defp remove_stacks(auras, selected, count, reason) do
    Enum.reduce(applications(selected), {auras, []}, fn [first | _] = app, {auras, events} ->
      remaining = Enum.max_by(app, & &1.stacks).stacks - count

      if remaining > 0 do
        auras =
          Enum.reduce(app, auras, &Map.put(&2, &1.effect_unique_id, %{&1 | stacks: remaining}))

        {auras, events ++ [{:stacks, %{first | stacks: remaining}, remaining}]}
      else
        {auras, removed} = drop(auras, app, reason)
        {auras, events ++ removed}
      end
    end)
  end

  @doc """
  The stack count of each Spell4 in the container, applications summed:
  `%{spell4_id => stacks}` (SpellStack prerequisites, `Spell.Prerequisite`
  type 59, read Power Charge's stacks off the holder). Several effect rows
  of a single application contribute one count.
  """
  @spec stack_counts(t() | [map()]) :: %{non_neg_integer() => non_neg_integer()}
  def stack_counts(auras), do: stack_totals(caster_stacks(auras))

  @doc "Sum per-caster stack counts by spell without grouping the applications again."
  @spec stack_totals(map()) :: %{non_neg_integer() => non_neg_integer()}
  def stack_totals(caster_stacks) do
    Enum.reduce(caster_stacks, %{}, fn {{spell4_id, _caster}, count}, counts ->
      Map.update(counts, spell4_id, count, &(&1 + count))
    end)
  end

  @doc """
  Each aura's Spell4 and its caster: `[{spell4_id, caster_guid}]` (the Spell130 prerequisite,
  `Spell.Prerequisite` type 130, asks whether a unit carries a spell its caster put on it).
  """
  @spec casters(t()) :: [{non_neg_integer(), non_neg_integer() | nil}]
  def casters(auras),
    do: for(aura <- Map.values(auras), do: {aura.spell4_id, Map.get(aura, :caster_guid)})

  @doc """
  The PersonalDmgHealMod auras on a unit, with their owner and expiry.
  Each scales damage or healing between the unit and the aura's caster. The multiplier of
  a `stacking` one is that of all its stacks: each adds the row's change to 1.0.
  """
  @spec personal_mods(t()) :: [map()]
  def personal_mods(auras) do
    for aura <- Map.values(auras),
        %{} = mod <- [Map.get(aura, :personal_mod)],
        do:
          mod
          |> stacked_multiplier(Map.get(aura, :stacks, 1))
          |> Map.merge(%{
            caster: Map.get(aura, :caster_guid),
            expires_at: Map.get(aura, :expires_at)
          })
  end

  defp stacked_multiplier(%{stacking: true, multiplier: m} = mod, stacks),
    do: %{mod | multiplier: 1.0 + (m - 1.0) * stacks}

  defp stacked_multiplier(mod, _stacks), do: mod

  @doc """
  The stacks of each aura Spell4 by caster: `%{{spell4_id, caster_guid} => stacks}` (the
  prerequisite type 60 counts only the stacks the other unit put on, `Spell.Prerequisite`).
  An application can have several effects that all carry the same stack count.
  """
  @spec caster_stacks(t() | [map()]) :: %{
          {non_neg_integer(), non_neg_integer() | nil} => non_neg_integer()
        }
  def caster_stacks(auras) when is_map(auras), do: caster_stacks(Map.values(auras))

  def caster_stacks(auras) when is_list(auras) do
    auras
    |> applications()
    |> Enum.reduce(%{}, fn [aura | _] = application, acc ->
      stacks = application |> Enum.map(&Map.get(&1, :stacks, 1)) |> Enum.max()
      Map.update(acc, {aura.spell4_id, Map.get(aura, :caster_guid)}, stacks, &(&1 + stacks))
    end)
  end

  @doc """
  A predicate for `remove/4` from an effect's selector:

    * `{:spell4, id}`, `{:spell4_base, id}`, `{:spell_group, id}`
      (SpellForceRemove modes 2, 3 and 1),
    * `{:spell_class, class}` (SpellDispel: Spell4Base.spellClass),
    * `{:cc_mask, mask}` (CCStateBreak: the CC states whose bit is set),
    * `:stealth`, `:all`, `{:cast_id, id}`, `{:effect_unique_id, id}`,
    * `{:field_rows, cast_id}` (what a field does to the units in it: the cast's rows without a durationTime of their own),
    * `:breaks_on_damage` (the Stealth auras a hit ends, `Spell.AuraEffects`).
  """
  @spec selector((aura() -> boolean()) | term()) :: (aura() -> boolean())
  def selector(fun) when is_function(fun, 1), do: fun
  def selector({:spell4, id}), do: &(&1.spell4_id == id)
  def selector({:spell4_base, id}), do: &(base_spell(&1.spell4_id) == id)
  def selector({:spell_group, id}), do: &(id in Store.get_spell4_groups(&1.spell4_id))
  def selector({:spell_class, class}), do: &(spell_class(&1.spell4_id) == class)

  def selector({:cc_mask, mask}),
    do: &(is_integer(&1[:cc_state]) and Bitwise.band(mask, Bitwise.bsl(1, &1.cc_state)) != 0)

  def selector(:stealth), do: &Map.get(&1, :stealth, false)
  def selector(:breaks_on_damage), do: &Map.get(&1, :breaks_on_damage, false)
  def selector(:all), do: fn _ -> true end
  def selector({:cast_id, id}), do: &(Map.get(&1, :cast_id) == id)
  def selector({:effect_unique_id, id}), do: &(&1.effect_unique_id == id)

  def selector({:field_rows, cast_id}),
    do: &(Map.get(&1, :cast_id) == cast_id and row_duration(Map.get(&1, :effect_id)) == 0)

  def selector(_other), do: fn _ -> false end

  defp row_duration(effect_id) do
    case Store.get(:spell4_effects, effect_id) do
      {:ok, row} -> Map.get(row, :durationTime) || 0
      :error -> 0
    end
  end

  @doc "A Spell4's Spell4Base id (nil when unknown)."
  def base_spell(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, spell4} -> spell4.base_spell_id
      :error -> nil
    end
  end

  # Spell4Base.spellClass: 36 BuffDispellable, 37 BuffNonDispellable, 38
  # DebuffDispellable, 39 DebuffNonDispellable, 14 BuffNonDispelRightClickOk
  # (the client's Spell.CodeEnumSpellClass; values from NexusForever SpellClass).
  @doc "A Spell4's Spell4Base.spellClass (dispel category), or nil."
  def spell_class(spell4_id) do
    with base when is_integer(base) <- base_spell(spell4_id),
         {:ok, entry} <- Store.get_spell4_base(base) do
      Map.get(entry, :spellClass)
    else
      _ -> nil
    end
  end

  @doc """
  May the holder cancel this aura itself (ClientCancelEffect, a right-click
  on the buff)? Buffs of class BuffDispellable (36) and
  BuffNonDispelRightClickOk (14), as the class names say.
  """
  @spec cancellable?(aura()) :: boolean()
  def cancellable?(aura), do: spell_class(aura.spell4_id) in [14, 36]

  @doc "Drop the auras that ran out by `now`."
  @spec expire(t(), integer()) :: {t(), [event()]}
  def expire(auras, now),
    do: remove(auras, &expired?(&1, now), :expired, whole_application: false)

  @doc "Has `aura` run out by `now`? (Never, for one without an end.)"
  @spec expired?(aura(), integer()) :: boolean()
  def expired?(%{expires_at: nil}, _now), do: false
  def expired?(%{expires_at: at}, now) when is_integer(at), do: at <= now
  def expired?(_aura, _now), do: false

  @doc """
  The periodic auras due a tick by `now` (HoTs, DoTs, periodic proxies), with
  their next tick scheduled: `{auras, due}`.
  """
  @spec advance_ticks(t(), integer()) :: {t(), [aura()]}
  def advance_ticks(auras, now) do
    Enum.reduce(auras, {auras, []}, fn
      {id, %{next_tick_at: at, periodic: %{tick_ms: tick}} = a}, {auras, due}
      when is_integer(at) and at <= now ->
        if ticks_at?(a, at),
          do: {Map.put(auras, id, ticked(%{a | next_tick_at: at + tick}, at)), [a | due]},
          else: {auras, due}

      _, acc ->
        acc
    end)
    |> then(fn {auras, due} -> {auras, Enum.reverse(due)} end)
  end

  # When the tick was due.
  defp ticked(%{ticks_by_row: true} = aura, at), do: Map.put(aura, :ticked_at, at)
  defp ticked(aura, _at), do: aura

  # Does a tick due at `at` come before the aura is over? One due just as it ends still does, but for a row of a field that
  # says otherwise (`field_ticks`, `Spell.GroundField.ticks/2`, or `tick_at_end?` and `last_tick_at`, `Spell.TickTimes.of/1`).
  defp ticks_at?(%{last_tick_at: last}, at) when is_integer(last) and at > last, do: false
  defp ticks_at?(%{expires_at: nil}, _at), do: true
  defp ticks_at?(%{expires_at: ends, field_ticks: {_first, false}}, at), do: at < ends
  defp ticks_at?(%{expires_at: ends, tick_at_end?: false}, at), do: at < ends
  defp ticks_at?(%{expires_at: ends}, at), do: at <= ends

  @doc """
  Schedule a periodic aura's first tick. A player's comes at its row's own delayTime, 0 for most: as it lands
  (`Spell.TickTimes`). A field's row says how long after it took the unit (`field_ticks`, `Spell.GroundField.ticks/2`).
  Any other's (a creature's) comes one tick after it lands. A creature's
  timed row that starts later than its spell's first row (`late_start/2`) ticks that much later and lasts as much
  longer: Squirg Toss (72194) has ten rows of one tick each with delays of 1 s to 10 s, so they tick 2 s to 11 s in.
  """
  @spec first_tick(aura(), integer()) :: aura()
  def first_tick(%{carried_tick: at, periodic: %{tick_ms: tick}} = aura, now)
      when is_integer(at) and is_integer(tick) and tick > 0 do
    # Skip the ticks spent loading without resetting the interval or repeating a landing tick.
    next = if at >= now, do: at, else: now + Integer.mod(at - now, tick)
    aura = aura |> Map.delete(:carried_tick) |> Map.put(:next_tick_at, next)
    if TickTimes.of(aura), do: Map.put(aura, :ticks_by_row, true), else: aura
  end

  def first_tick(%{periodic: %{tick_ms: tick}, field_ticks: {first, _at_end?}} = aura, now)
      when is_integer(tick) and tick > 0,
      do: Map.put(aura, :next_tick_at, now + first)

  def first_tick(%{periodic: %{tick_ms: tick}} = aura, now) when is_integer(tick) and tick > 0 do
    case TickTimes.of(aura) do
      %{first: first, longer: longer, at_end?: at_end?, last: last} ->
        aura
        |> Map.merge(%{
          ticks_by_row: true,
          next_tick_at: now + first,
          tick_at_end?: at_end?,
          last_tick_at: last && now + last
        })
        |> longer(longer)

      nil ->
        late = creature_late_start(aura) || 0
        aura |> Map.put(:next_tick_at, now + late + tick) |> longer(late)
    end
  end

  def first_tick(aura, _now), do: aura

  defp longer(aura, ms), do: Map.update(aura, :expires_at, nil, &(&1 && &1 + ms))

  defp creature_late_start(%{
         periodic: %{caster: %{type: :creature}},
         spell4_id: spell4_id,
         effect_id: id
       }),
       do: late_start(spell4_id, id)

  defp creature_late_start(_aura), do: nil

  @doc """
  How much later than its spell's first row a timed periodic row starts, in ms; nil for a row without a tickTime or a
  durationTime of its own (one that lasts as long as its spell's field). The cast's effects land with the spell's first
  row (`Spell.Caster` `effect_delay/1`), so such a row waits that much longer for its first tick (`first_tick/2`), and
  its buff lasts as much longer.
  """
  @spec late_start(pos_integer(), pos_integer()) :: non_neg_integer() | nil
  def late_start(spell4_id, effect_id) do
    rows = Store.get_spell4_effects(spell4_id)
    delay = &(Map.get(&1, :delayTime) || 0)

    case Enum.find(rows, &(&1.id == effect_id)) do
      %{tickTime: tick, durationTime: ms} = row
      when is_integer(tick) and tick > 0 and is_integer(ms) and ms > 0 ->
        delay.(row) - (rows |> Enum.map(delay) |> Enum.min())

      _ ->
        nil
    end
  end

  # Loading and applying a carried buff both count against its original duration.
  defp expires_at(%{carried_until: deadline}, _now), do: deadline

  defp expires_at(aura, now) do
    case Map.get(aura, :duration, 0) do
      d when is_integer(d) and d > 0 -> now + d
      _ -> nil
    end
  end

  @doc "Spell4 ids of the auras (for UnderSpell prerequisites), without duplicates."
  @spec spell_ids(t()) :: [non_neg_integer()]
  def spell_ids(auras), do: auras |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.uniq()

  @doc "Is the unit stealthed (a Stealth aura)?"
  @spec stealthed?(t()) :: boolean()
  def stealthed?(auras), do: Enum.any?(Map.values(auras), &Map.get(&1, :stealth, false))

  # Every unit is in plane 1 and sees plane 1 until a ChangePlane aura moves it.
  @default_planes {1, 1}

  @doc """
  The plane masks the auras put their holder in, `{seen_in, sees}`: a ChangePlane (133) aura's
  (`Spell.AuraEffects`; the newest when there are several), else plane 1 for both.
  """
  @spec planes(t()) :: {non_neg_integer(), non_neg_integer()}
  def planes(auras) do
    auras
    |> Map.values()
    |> Enum.filter(&Map.has_key?(&1, :planes))
    |> Enum.max_by(&Map.get(&1, :applied_at, 0), fn -> %{planes: @default_planes} end)
    |> Map.fetch!(:planes)
  end

  @doc "Do the auras keep creatures from starting a fight with their holder (AggroImmune)?"
  @spec aggro_immune?(t()) :: boolean()
  def aggro_immune?(auras), do: Enum.any?(Map.values(auras), &Map.get(&1, :aggro_immune, false))

  @doc "Interrupt armor the auras give (ModifyInterruptArmor), what's left of it."
  @spec interrupt_armor(t()) :: non_neg_integer()
  def interrupt_armor(auras),
    do: auras |> Map.values() |> Enum.map(&(Map.get(&1, :interrupt_armor) || 0)) |> Enum.sum()

  @doc """
  Spend one point of aura interrupt armor (the oldest aura that has some):
  `{:ok, auras}`, or `:none` when the auras give none.
  """
  @spec spend_interrupt_armor(t()) :: {:ok, t()} | :none
  def spend_interrupt_armor(auras) do
    case auras |> Map.values() |> Enum.filter(&((Map.get(&1, :interrupt_armor) || 0) > 0)) do
      [] ->
        :none

      holders ->
        a = Enum.min_by(holders, &(&1[:applied_at] || 0))
        {:ok, Map.put(auras, a.effect_unique_id, %{a | interrupt_armor: a.interrupt_armor - 1})}
    end
  end

  @doc "SpellEffectTypes the unit is immune to (SpellEffectImmunity auras, `Spell.AuraEffects`)."
  @spec effect_immunities(t()) :: MapSet.t(non_neg_integer())
  def effect_immunities(auras),
    do:
      for(
        %{effect_immunity: type} <- Map.values(auras),
        is_integer(type),
        into: MapSet.new(),
        do: type
      )

  @doc "Spells the unit is immune to, as `{selector, id}` (SpellImmunity auras, `Spell.AuraEffects`)."
  @spec spell_immunities(t()) :: [{non_neg_integer(), non_neg_integer()}]
  def spell_immunities(auras),
    do: for(%{spell_immunity: {_, id} = s} <- Map.values(auras), id != 0, uniq: true, do: s)

  @doc "The lasting cooldown modifiers a unit holds (ModifySpellCooldown auras, `Spell.AuraEffects`)."
  @spec cooldown_mods(t()) :: [tuple()]
  def cooldown_mods(auras) do
    case for(%{cooldown_mod: _} = aura <- Map.values(auras), do: aura) do
      [] -> []
      mods -> mods |> Enum.sort_by(& &1.effect_unique_id) |> Enum.map(& &1.cooldown_mod)
    end
  end

  @doc "Crowd-control states from CCStateSet auras, ignoring expired auras when given a time."
  @spec cc_states(t()) :: [non_neg_integer()]
  @spec cc_states(t(), integer() | nil) :: [non_neg_integer()]
  def cc_states(auras, now \\ nil) do
    for {_key, %{cc_state: state} = aura} <- auras,
        is_integer(state),
        is_nil(now) or not expired?(aura, now),
        uniq: true,
        do: state
  end

  @doc "Where a unit's threat goes (ThreatTransfer auras): `[{caster_guid, share}]`."
  def threat_transfers(auras),
    do:
      for(
        %{threat_transfer: share, caster_guid: to} <- Map.values(auras),
        share > 0,
        do: {to, share}
      )

  @doc "Scoped damage and healing modifiers, with their owner and expiry."
  def personal_damage_modifiers(auras),
    do: for({_id, %{personal_modifier: _} = aura} <- auras, do: aura)

  @doc "The auras whose DelayDeath (`delay_death`) is held."
  def delay_deaths(auras), do: for(%{delay_death: %{}} = aura <- Map.values(auras), do: aura)

  @doc "Proc auras listening for `trigger`."
  @spec procs(t(), non_neg_integer()) :: [aura()]
  def procs(auras, trigger),
    do: for(%{proc: %{trigger: ^trigger}} = a <- Map.values(auras), do: a)

  # A proc's dataBits04 of 0xFFFFFFFF: no window, so no limit (`Spell.Procs`).
  @no_window 0xFFFF_FFFF

  @doc """
  A proc fired at `now`: it counts in its window (dataBits04 ms from the first
  firing of the window, `Spell.Procs`). A proc is never used up.
  """
  @spec proc_fired(t(), aura(), integer()) :: {t(), [event()]}
  def proc_fired(auras, %{effect_unique_id: id, proc: proc} = aura, now) do
    proc =
      if window_open?(proc, now),
        do: Map.put(proc, :fired, Map.get(proc, :fired, 0) + 1),
        else: proc |> Map.put(:window_at, now) |> Map.put(:fired, 1)

    {Map.put(auras, id, %{aura | proc: proc}), []}
  end

  @doc """
  Can a proc aura fire at `now`? Up to its dataBits05 times (at least once)
  in each window of dataBits04 ms; with no window (0 or 0xFFFFFFFF), always.
  """
  @spec proc_ready?(aura(), integer()) :: boolean()
  def proc_ready?(%{proc: proc}, now),
    do:
      not window_open?(proc, now) or Map.get(proc, :fired, 0) < max(Map.get(proc, :times) || 1, 1)

  def proc_ready?(_aura, _now), do: false

  defp window_open?(proc, now) do
    case {Map.get(proc, :window_at), Map.get(proc, :cooldown_ms) || 0} do
      {nil, _} -> false
      {_at, ms} when ms <= 0 or ms >= @no_window -> false
      {at, ms} -> now < at + ms
    end
  end
end
