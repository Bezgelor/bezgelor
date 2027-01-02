defmodule BezgelorWorld.Zone.PlayerAuras do
  @moduledoc """
  A player's auras as its zone instance keeps them (player info `:auras`, a
  `BezgelorWorld.Spell.Auras` container), as pure functions. Each returns the
  new player info, the packets to send, and a changes map the zone acts on.
  Packets can go to every player, the aura holder, or everyone except the holder.

    * `:properties` - properties a modifier aura changed (send the player
      its new values);
    * `:stealth` - `:entered` / `:left` (procs 217 / 218, creatures lose
      the player);
    * `:interrupt_armor` - the new total when it changed (Stat 21 went out);
    * `:reputation_overrides` - `{set, removed}` when a ReputationModify aura changed them: the
      overrides now in force that are new or changed (`%{faction => amount}`) and the factions
      that have none any more (`reputation_overrides/1`);
    * `:faction` - `{:set, faction}` or `:restored` when a FactionSet aura changed the player's
      faction (`faction/1`);
    * `:cc` - CC states that landed (interrupt the player's cast);
    * `:events` - the raw `Spell.Auras` events.

  Players have no base interrupt armor; theirs comes from ModifyInterruptArmor
  auras (`BezgelorWorld.Spell.InterruptArmor`). The client shows it only with a
  maximum, which it is sent first (`armor_packets/2`).
  """

  import Bitwise
  require Logger

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{
    ServerCCStateStunDirection,
    ServerEntityCCTetherUnit,
    ServerEntityStatUpdateInteger,
    ServerPlaneVisibility,
    ServerUnitStatBonus,
    ServerUnitStealth
  }
  alias BezgelorWorld.Spell.{AuraPackets, Auras, DiminishingReturns, InterruptArmor, Prerequisite}
  alias BezgelorWorld.Zone.{PlayerResources, ZoneAuras}
  alias BezgelorProtocol.Packets.World.Housing.ServerShowActionBar

  @stat_interrupt_armor 21
  @diminishing_cc DiminishingReturns.ruled()
  @resting_spells Map.keys(DiminishingReturns.rests())
  @stun 0
  @stun_directions [1, 2, 4, 8]
  # GameFormula 1108 in client build 16042. The zone samples at the same 250 ms cadence.
  @stun_tick_ms 250
  @stun_breakout_percent 65
  # Absorbs whose tooltip grants an amount "per tick" that "stacks up to" the spell's own cap: Tier 8
  # Bolster (87531, text 507879, 25 stacks) and Tier 8 Warden (56072, text 507952, 5 stacks). The other
  # absorbs in a stack group with a cap above 1 have no such text.
  @adding_absorbs [87_531, 56_072]

  @type outbound :: [{:to_all | :to_others | :to_player, atom(), binary()}]

  @doc "An aura lands on the player."
  @spec apply(map(), non_neg_integer(), map(), integer(), non_neg_integer() | nil) ::
          {map(), outbound(), map()}
  def apply(info, guid, aura, now, stack_count \\ nil)

  def apply(info, guid, %{cc_state: cc, spell4_id: spell} = aura, now, stack_count)
      when cc in @diminishing_cc or spell in @resting_spells do
    case DiminishingReturns.apply_to_player(Map.get(info, :cc_dr, %{}), aura, now) do
      {:ok, aura, history} ->
        add(Map.put(info, :cc_dr, history), guid, aura, now, stack_count)

      {:immune, history} ->
        {opcode, data} =
          AuraPackets.cc_log(guid, aura.caster_guid, aura.spell4_id, cc,
            result: AuraPackets.cc_result(:diminishing_returns_trigger_cap)
          )

        {Map.put(info, :cc_dr, history), [{:to_all, opcode, data}], %{}}
    end
  end

  def apply(info, guid, aura, now, stack_count), do: add(info, guid, aura, now, stack_count)

  defp add(info, guid, aura, now, stack_count) do
    before = auras(info)
    {after_auras, events} = Auras.add(before, aura, now, stack_count)

    info =
      case List.keyfind(events, :added, 0) do
        {:added, %{absorb: _} = added} ->
          previous = replaced_absorb(events, added)

          info
          |> rebind_recast_absorb(previous, added)
          |> PlayerResources.retain_absorbs(after_auras)
          |> grant_absorb(previous, added, now)

        _ ->
          info
      end

    finish(info, guid, before, after_auras, events, now)
  end

  @doc "Update an existing aura's stack count from zone state."
  @spec set_stack_count(map(), non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          {map(), outbound(), map()}
  def set_stack_count(info, guid, spell4_id, count) do
    before = auras(info)
    {after_auras, events} = Auras.set_stack_count(before, spell4_id, count)
    finish(info, guid, before, after_auras, events, System.monotonic_time(:millisecond))
  end

  @doc "Remove the auras `selector` picks (`Spell.Auras.selector/1`)."
  @spec remove(map(), non_neg_integer(), term(), atom(), keyword()) :: {map(), outbound(), map()}
  def remove(info, guid, selector, reason, opts \\ []),
    do: remove_at(info, guid, selector, reason, opts, System.monotonic_time(:millisecond))

  defp remove_at(info, guid, selector, reason, opts, now) do
    before = auras(info)
    {after_auras, events} = Auras.remove(before, selector, reason, opts)

    if events != [],
      do: Logger.debug("[Auras] #{guid}: #{length(events)} aura(s) removed (#{reason})")

    finish(info, guid, before, after_auras, events, now)
  end

  @doc "Auras that ran out by `now`."
  @spec expire(map(), non_neg_integer(), integer()) :: {map(), outbound(), map()}
  def expire(info, guid, now) do
    before = auras(info)

    if map_size(before) == 0 do
      {info, [], %{}}
    else
      {after_auras, events} = Auras.expire(before, now)
      finish(info, guid, before, after_auras, events, now)
    end
  end

  @doc """
  Auras whose persistence prerequisites (`aura.persistence`) the player no
  longer meets (`unit` is its spell unit), removed with reason `:persistence`.
  The caster-persistence prerequisites are in the same list, and for a player's
  aura on itself the caster is the player: a Power Charge stack (gate 903, in
  combat) goes when the player leaves combat. A zone aura (`Zone.ZoneAuras`) goes too when
  the player has left its zones.
  """
  @spec check_persistence(map(), non_neg_integer(), map()) :: {map(), outbound(), map()}
  def check_persistence(info, guid, unit) do
    # A persistence condition that compares the holder with another unit (60, the stacks that unit put on it)
    # reads the aura's own caster: Augmented Blade's "Stack Removal" (82838) lasts while the Warrior has stacks
    # of "Kinetic Rage Stack" (79757) it put on itself (Prerequisite 38758; GitHub #2142). Without it no other
    # unit held, the condition failed at once and the stacks stayed.
    failing = fn a ->
      checked = Map.put_new(unit, :prerequisite_other, Map.get(a, :caster_guid))

      Enum.any?(Map.get(a, :persistence, []), &(not Prerequisite.met?(&1, checked))) or
        ZoneAuras.left?(a, unit)
    end

    if Enum.any?(Map.values(auras(info)), &conditional?/1),
      do: remove(info, guid, failing, :persistence),
      else: {info, [], %{}}
  end

  @doc "Does the aura last on a condition `check_persistence/3` checks?"
  @spec conditional?(map()) :: boolean()
  def conditional?(aura), do: Map.get(aura, :persistence, []) != [] or ZoneAuras.zone_aura?(aura)

  @doc "Periodic auras due a tick: `{info, due}`."
  @spec advance_ticks(map(), integer()) :: {map(), [map()]}
  def advance_ticks(info, now) do
    case auras(info) do
      auras when map_size(auras) == 0 ->
        {info, []}

      auras ->
        {auras, due} = Auras.advance_ticks(auras, now)
        {Map.put(info, :auras, auras), due}
    end
  end

  @doc """
  An interrupting CC that destroys `points` armor hit the player: up to that many of its auras'
  interrupt armor points go (`:blocked`), or there was none (`:applies`).
  """
  @spec interrupt_armor_hit(map(), non_neg_integer(), pos_integer()) ::
          {:blocked | :applies, map(), outbound()}
  def interrupt_armor_hit(info, guid, points \\ 1) do
    case InterruptArmor.hit(0, auras(info), points) do
      {:blocked, _base, auras} ->
        info = Map.put(info, :auras, auras)
        {:blocked, info, [armor_stat(guid, Auras.interrupt_armor(auras))]}

      {:applies, _base, _auras} ->
        {:applies, info, []}
    end
  end

  @doc "The player's current interrupt armor."
  @spec interrupt_armor(map()) :: non_neg_integer()
  def interrupt_armor(info), do: Auras.interrupt_armor(auras(info))

  @doc "Is the player stealthed?"
  @spec stealthed?(map()) :: boolean()
  def stealthed?(info), do: Auras.stealthed?(auras(info))

  @doc "The planes a ChangePlane aura puts the player in, `{seen_in, sees}` (`Spell.Auras.planes/1`)."
  @spec planes(map()) :: {non_neg_integer(), non_neg_integer()}
  def planes(info), do: Auras.planes(auras(info))

  @doc "Does an AggroImmune aura keep creatures from starting a fight with the player?"
  @spec aggro_immune?(map()) :: boolean()
  def aggro_immune?(info), do: Auras.aggro_immune?(auras(info))

  @doc """
  Fire the player's procs for `trigger` (`Spell.Procs`, `opts` passed on): `{info, outbound,
  changes, casts}`.
  """
  @spec fire_procs(map(), non_neg_integer(), atom(), non_neg_integer() | nil, integer(), keyword()) ::
          {map(), outbound(), map(), [{non_neg_integer(), map()}]}
  def fire_procs(info, guid, trigger, other, now, opts \\ []) do
    before = auras(info)

    case BezgelorWorld.Spell.Procs.fire(before, trigger, guid, other, now, opts) do
      {_auras, [], []} ->
        {info, [], %{}, []}

      {after_auras, events, casts} ->
        {info, out, changes} = finish(info, guid, before, after_auras, events, now)
        {info, out, changes, casts}
    end
  end

  defp auras(info), do: Map.get(info, :auras) || %{}

  # The same caster's earlier aura of the same absorb row, which `added` replaced, or nil.
  defp replaced_absorb(events, %{spell4_id: spell, caster_guid: caster, effect_id: row}) do
    Enum.find_value(events, fn
      {:removed, %{spell4_id: ^spell, caster_guid: ^caster, effect_id: ^row} = aura, :replaced} ->
        aura

      _ ->
        nil
    end)
  end

  # A recast keeps its existing remainder and deadline under the new id.
  defp rebind_recast_absorb(info, nil, _added), do: info

  defp rebind_recast_absorb(info, previous, added),
    do: PlayerResources.rebind_absorb(info, previous.effect_unique_id, added.effect_unique_id)

  # A stack of an adding absorb goes on top of the remainder. Any other recast keeps the larger of the two.
  defp grant_absorb(info, %{stacks: stacks}, %{spell4_id: spell} = added, now)
       when spell in @adding_absorbs,
       do: PlayerResources.stack_absorb(info, added, stacks, Auras.rule(spell).cap, now)

  defp grant_absorb(info, _previous, added, now), do: PlayerResources.add_absorb(info, added, now)

  defp finish(info, guid, before, after_auras, events, now) do
    info = info |> PlayerResources.retain_absorbs(after_auras) |> Map.put(:auras, after_auras)
    {info, prompt} = stun_events(info, events, now)
    packets = for {opcode, bin} <- AuraPackets.for_events(guid, events, after_auras), do: {:to_all, opcode, bin}
    packets = with_stun_direction(packets, guid, prompt)
    {info, packets} = stun_removal_delivery(info, guid, events, packets, prompt)
    # A Tether: the player's own client holds it to the anchor (Spell.Tether).
    packets = packets ++ for({:added, %{tether: %{anchor_id: anchor}}} <- events, do: tether_unit(anchor))
    # An ActionBarSet: the holder's client shows the bar while the aura lasts.
    packets = packets ++ for(event <- events, bar = action_bar_event(info, guid, event), do: bar)
    changes = changes(before, after_auras, events)

    # The maximum too when an aura whose points are all spent ends: the value stays 0.
    armor =
      if Auras.interrupt_armor_max(before) != Auras.interrupt_armor_max(after_auras) or
           is_map_key(changes, :interrupt_armor),
         do: armor_packets(guid, after_auras),
         else: []

    # The client sets a unit's stealth state only from this message (or the create flag): without it
    # the stealth aura is just a buff, and its own Stealth prerequisite (Analyze Weakness) fails.
    stealth =
      case changes do
        %{stealth: change} -> [stealth_packet(guid, change == :entered)]
        _ -> []
      end

    # Whatever the events: `expire/3` comes here every tick, and an absorb's deadline can pass while its aura lasts
    # (a weaker recast keeps the earlier one).
    {info, absorb} = PlayerResources.show_absorb(info, guid, now)

    {info, packets ++ stealth ++ armor ++ absorb ++ plane_change(before, after_auras), changes}
  end

  # The holder's client draws the Void's sky while it is told that it sees plane 4
  # (ServerPlaneVisibility), so it hears of every change, however the aura ended.
  defp plane_change(before, after_auras) do
    planes = Auras.planes(after_auras)
    if planes == Auras.planes(before), do: [], else: [planes_packet(planes)]
  end

  @doc "ServerPlaneVisibility (0x0172) for `{seen_in, sees}` (`planes/1`), to the player itself."
  @spec planes_packet({non_neg_integer(), non_neg_integer()}) :: {:to_player, atom(), binary()}
  def planes_packet({seen_in, sees}) do
    {:ok, writer} =
      ServerPlaneVisibility.write(
        %ServerPlaneVisibility{seen_in: seen_in, planes_seen: sees},
        PacketWriter.new()
      )

    {:to_player, ServerPlaneVisibility.opcode(), PacketWriter.to_binary(writer)}
  end

  # Keep one prompt for the newest timed Stun. If it goes away, restart input
  # for the newest survivor without reapplying or extending the server aura.
  defp stun_events(info, events, now) do
    was_tracking? = Map.has_key?(info, :stun_breakout)

    {info, prompt} =
      Enum.reduce(events, {info, nil}, fn
        {:added, %{cc_state: @stun, applied_at: started_at, expires_at: deadline} = aura},
        {info, _}
        when is_integer(deadline) ->
          {info, direction} = start_stun_breakout(info, aura, started_at)
          {info, {:new, direction}}

        {:removed, %{cc_state: @stun, effect_unique_id: id}, _},
        {%{stun_breakout: %{id: id}} = info, _} ->
          {Map.delete(info, :stun_breakout), nil}

        _, acc ->
          acc
      end)

    if was_tracking? and not Map.has_key?(info, :stun_breakout) do
      survivor =
        info.auras
        |> Map.values()
        |> Enum.filter(
          &(&1[:cc_state] == @stun and is_integer(&1[:expires_at]) and &1.expires_at > now)
        )
        |> Enum.max_by(&{&1.applied_at, &1.effect_unique_id}, fn -> nil end)

      case survivor do
        nil ->
          {info, nil}

        aura ->
          {info, direction} = start_stun_breakout(info, aura, now)
          {info, {:resume, aura, direction, aura.expires_at - now}}
      end
    else
      {info, prompt}
    end
  end

  defp start_stun_breakout(info, aura, started_at) do
    duration = aura.expires_at - started_at
    direction = Enum.random(@stun_directions)

    breakout = %{
      id: aura.effect_unique_id,
      started_at: started_at,
      first_input_at: started_at + @stun_tick_ms,
      deadline: aura.expires_at,
      direction: direction,
      ticks: max(div(duration, @stun_tick_ms), 1),
      needed: div(duration - div((100 - @stun_breakout_percent) * duration, 100), @stun_tick_ms),
      correct: 0,
      samples: []
    }

    {Map.put(info, :stun_breakout, breakout), direction}
  end

  # Build 16042 clears its one local Stun prompt before it checks the effect ID
  # in ServerEntityCCStateRemove (0x14045DAE6, then 0x14045DB7B). Let the server
  # and other players remove the older Stun now, but preserve the victim's
  # newer prompt until we can deliver that exact removal without clearing it.
  defp stun_removal_delivery(
         %{stun_breakout: %{id: tracked}, auras: auras} = info,
         guid,
         events,
         packets,
         nil
       )
       when is_map_key(auras, tracked) do
    removed =
      for {:removed, %{cc_state: @stun, effect_unique_id: id} = aura, _reason} <- events,
          id != tracked,
          do: elem(AuraPackets.cc_remove(guid, aura), 1)

    if removed == [] do
      {info, packets}
    else
      {packets, pending} =
        Enum.map_reduce(packets, Map.get(info, :deferred_stun_removals, []), fn
          {:to_all, :server_entity_cc_state_remove = opcode, data} = packet, pending ->
            if data in removed,
              do: {{:to_others, opcode, data}, [{:to_player, opcode, data} | pending]},
              else: {packet, pending}

          packet, pending ->
            {packet, pending}
        end)

      {Map.put(info, :deferred_stun_removals, pending), packets}
    end
  end

  defp stun_removal_delivery(info, _guid, _events, packets, _prompt) do
    {pending, info} = Map.pop(info, :deferred_stun_removals, [])
    {info, Enum.reverse(pending, packets)}
  end

  defp with_stun_direction(packets, _guid, nil), do: packets

  defp with_stun_direction(packets, guid, {:resume, aura, direction, remaining}) do
    # Build 16042 separates its active CC record from the underlying spell
    # effect. Detach the victim's old CC record to avoid duplicating it, then
    # refresh the existing effect's timer (0x14053F684). The first Set queues
    # the effect ID and the second consumes it to start the Stun prompt
    # (0x14045D310, 0x14045D5B3). Other viewers keep their existing CC record.
    set = to_holder(AuraPackets.cc_set(guid, aura))

    packets ++
      [
        to_holder(AuraPackets.cc_remove(guid, aura, false)),
        to_holder(AuraPackets.update_effect_duration(guid, aura, remaining)),
        stun_direction_packet(direction),
        set,
        set
      ]
  end

  defp with_stun_direction(packets, _guid, {:new, direction}) do
    # On a recast the previous stun's removal still goes before the new prompt.
    {before, from_set} =
      Enum.split_while(packets, fn {_, opcode, _} -> opcode != :server_entity_cc_state_set end)

    before ++ [stun_direction_packet(direction) | from_set]
  end

  defp to_holder({opcode, data}), do: {:to_player, opcode, data}

  defp stun_direction_packet(direction) do
    {:ok, writer} =
      ServerCCStateStunDirection.write(
        %ServerCCStateStunDirection{direction: direction},
        PacketWriter.new()
      )

    {:to_player, ServerCCStateStunDirection.opcode(), PacketWriter.to_binary(writer)}
  end

  # A prompt cannot produce a sample until its first client tick. 0x00C3 has
  # no aura ID, so input before then can only be from an earlier prompt.
  @doc "Record one client sample, which carries a tap mask and the current held mask."
  def stun_keys(
        %{stun_breakout: %{first_input_at: first, deadline: deadline} = breakout} = info,
        pressed,
        held,
        now
      )
      when now >= first and now < deadline do
    slot = elapsed_stun_samples(breakout, now)

    # Bound input to the elapsed sample budget. In particular, a burst just
    # after application cannot pre-credit a whole stun's worth of samples.
    if length(breakout.samples) < slot do
      sample = {slot, pressed &&& 0xF, held &&& 0xF}
      %{info | stun_breakout: %{breakout | samples: [sample | breakout.samples]}}
    else
      info
    end
  end

  def stun_keys(info, _pressed, _held, _now), do: info

  @doc "Whether confirmed input is enough to end the live Stun."
  def stun_ready?(%{stun_breakout: %{deadline: deadline} = breakout}, now) when now < deadline,
    do: elem(stun_score(breakout, now), 1)

  def stun_ready?(_info, _now), do: false

  @doc "Score a live Stun after aura persistence has been checked."
  def stun_tick(%{stun_breakout: %{deadline: deadline} = breakout} = info, guid, now)
      when now < deadline do
    case stun_score(breakout, now) do
      {_correct, true} ->
        remove_at(
          info,
          guid,
          {:effect_unique_id, breakout.id},
          :broken,
          [whole_application: false],
          now
        )

      {correct, false} ->
        {%{info | stun_breakout: %{breakout | correct: correct}}, [], %{}}
    end
  end

  def stun_tick(info, _guid, _now), do: {info, [], %{}}

  defp stun_score(breakout, now) do
    elapsed = elapsed_stun_samples(breakout, now)

    observed =
      case breakout.samples do
        [{slot, _, _} | _] -> slot
        [] -> 0
      end

    # A held-mask change for the newest silent sample may still be in flight.
    # Give it one sample interval to arrive. For readiness, treating an
    # unsettled sample as non-correct is conservative: a later correct sample
    # adds one credit and can raise the requirement by at most one.
    settled = min(elapsed, max(elapsed - 1, observed))
    correct = stun_correct_samples(breakout, settled)
    non_correct = elapsed - correct
    needed = max(div(breakout.needed * (breakout.ticks - non_correct), breakout.ticks), 1)
    {correct, breakout.needed > 0 and correct >= needed}
  end

  defp elapsed_stun_samples(breakout, now),
    do: min(div(max(now - breakout.started_at, 0), @stun_tick_ms), breakout.ticks)

  defp stun_correct_samples(_breakout, 0), do: 0

  defp stun_correct_samples(breakout, elapsed) do
    # 0x00C3 has no sample number. Fit the received packets into the latest
    # available slots in receive order, even when multiple arrive together.
    # Rebuild the score so a late packet can replace an earlier silent estimate.
    {_, ordered} =
      Enum.reduce(breakout.samples, {elapsed + 1, []}, fn {received_slot, pressed, held},
                                                          {next, ordered} ->
        slot = min(received_slot, next - 1)
        {slot, [{slot, pressed, held} | ordered]}
      end)

    {next, held, correct} =
      Enum.reduce(ordered, {1, 0, 0}, fn {slot, pressed, held}, {next, previous_held, correct} ->
        # The client sends only a tap or a held-mask change. In a silent slot
        # it scores the last held mask. Idle and mixed directions are non-correct.
        silent = if previous_held == breakout.direction, do: slot - next, else: 0
        input = if (pressed ||| held) == breakout.direction, do: 1, else: 0
        {slot + 1, held, correct + silent + input}
      end)

    correct + if(held == breakout.direction, do: elapsed + 1 - next, else: 0)
  end

  @doc """
  The Faction2 a FactionSet aura gives the player (the newest such aura's), or nil: the player is
  of its character's faction.
  """
  @spec faction(map()) :: non_neg_integer() | nil
  def faction(info), do: info |> auras() |> faction_of()

  @doc """
  The reputation a player's ReputationModify auras stand in for, `%{faction => amount}` (the newest
  aura of a faction wins): its client reads them first (ServerReputationOverrideAdd), and so does
  the zone (`with_overrides/2`).
  """
  @spec reputation_overrides(map()) :: %{non_neg_integer() => float()}
  def reputation_overrides(info), do: info |> auras() |> overrides_of()

  @doc "A player's reputation (`Faction2 id -> amount`) as its ReputationModify auras make it."
  @spec with_overrides(map(), map()) :: map()
  def with_overrides(reputation, info), do: Map.merge(reputation || %{}, reputation_overrides(info))

  defp overrides_of(auras) do
    auras
    |> Map.values()
    |> Enum.filter(&match?({_, _}, Map.get(&1, :reputation_override)))
    |> Enum.sort_by(&Map.get(&1, :effect_unique_id, 0))
    |> Map.new(& &1.reputation_override)
  end

  defp faction_of(auras) do
    auras
    |> Map.values()
    |> Enum.filter(&is_integer(Map.get(&1, :faction_set)))
    |> Enum.max_by(&Map.get(&1, :effect_unique_id, 0), fn -> nil end)
    |> case do
      nil -> nil
      aura -> aura.faction_set
    end
  end

  @doc "ServerUnitStealth (0x08F5) for a unit, to everyone who sees it."
  @spec stealth_packet(non_neg_integer(), boolean()) :: {:to_all, atom(), binary()}
  def stealth_packet(guid, stealthed?) do
    {:ok, writer} =
      ServerUnitStealth.write(
        %ServerUnitStealth{unit_id: guid, stealthed: stealthed?},
        PacketWriter.new()
      )

    {:to_all, :server_unit_stealth, PacketWriter.to_binary(writer)}
  end

  @doc """
  The spells whose last aura on the player `events` took away, `held` being the auras now on it. A spell
  recast or refreshed (its old aura `:replaced`) is still held, so it has not ended.
  """
  @spec ended_spells([Auras.event()], map()) :: [non_neg_integer()]
  def ended_spells(events, held) do
    for {:removed, %{spell4_id: spell4_id}, _reason} <- events,
        not Enum.any?(held, fn {_id, aura} -> aura.spell4_id == spell4_id end),
        uniq: true,
        do: spell4_id
  end

  @doc "What `events` changed (see the module doc)."
  @spec changes(map(), map(), [Auras.event()]) :: map()
  def changes(before, after_auras, events) do
    touched = for {kind, a, _} <- events, kind == :removed, do: a
    touched = touched ++ for({:added, a} <- events, do: a)

    # One stack update describes the whole application, including other rows
    # with property changes that did not have their own event.
    changed_stacks =
      for {:stacks, %{cast_key: key, spell4_id: spell, effect_unique_id: id}, count} <- events,
          match?(%{stacks: old} when old != count, before[id]),
          into: MapSet.new(),
          do: {key, spell}

    touched =
      if MapSet.size(changed_stacks) > 0,
        do: touched ++ Enum.filter(Map.values(after_auras), &MapSet.member?(changed_stacks, {&1.cast_key, &1.spell4_id})),
        else: touched

    properties = for %{modifier: %{property: p}} <- touched, uniq: true, do: p

    # Updating a conversion's source changes its destination while the conversion is active.
    properties =
      if properties == [] do
        []
      else
        dependent =
          for {_, %{modifier: %{property: destination, conversion: {source, _}}}} <- after_auras,
              source in properties,
              do: destination

        Enum.uniq(properties ++ dependent)
      end

    stealth =
      case {Auras.stealthed?(before), Auras.stealthed?(after_auras)} do
        {false, true} -> :entered
        {true, false} -> :left
        _ -> nil
      end

    armor_before = Auras.interrupt_armor(before)
    armor_after = Auras.interrupt_armor(after_auras)

    faction =
      case {faction_of(before), faction_of(after_auras)} do
        {same, same} -> nil
        {_, nil} -> :restored
        {_, set} -> {:set, set}
      end

    {old_overrides, new_overrides} = {overrides_of(before), overrides_of(after_auras)}

    overrides =
      if old_overrides == new_overrides,
        do: nil,
        else:
          {Map.reject(new_overrides, fn {f, v} -> Map.get(old_overrides, f) == v end),
           Map.keys(old_overrides) -- Map.keys(new_overrides)}

    %{events: events, properties: properties}
    |> put_if(stealth != nil, :stealth, stealth)
    |> put_if(overrides != nil, :reputation_overrides, overrides)
    |> put_if(faction != nil, :faction, faction)
    |> put_if(armor_before != armor_after, :interrupt_armor, armor_after)
    |> put_if(true, :cc, for({:added, %{cc_state: cc}} when is_integer(cc) <- events, do: cc))
  end

  defp put_if(map, true, key, value), do: Map.put(map, key, value)
  defp put_if(map, false, _key, _value), do: map

  @doc """
  A player's interrupt armor from `auras`, to everyone: the maximum the auras gave
  (ServerUnitStatBonus), then what is left of it (Stat 21). The client clamps the second to the
  first, which is 0 until it is told, and shows no armor without a maximum (GitHub #2783).
  """
  @spec armor_packets(non_neg_integer(), Auras.t()) :: [{:to_all, atom(), binary()}]
  def armor_packets(guid, auras) do
    {:ok, writer} =
      ServerUnitStatBonus.write(
        %ServerUnitStatBonus{
          unit_id: guid,
          stat: @stat_interrupt_armor,
          value: Auras.interrupt_armor_max(auras)
        },
        PacketWriter.new()
      )

    [
      {:to_all, ServerUnitStatBonus.opcode(), PacketWriter.to_binary(writer)},
      armor_stat(guid, Auras.interrupt_armor(auras))
    ]
  end

  @doc "The packets that show a player's interrupt armor to someone who sees it only now; [] without any."
  @spec armor_shown(map(), non_neg_integer()) :: [{:to_all, atom(), binary()}]
  def armor_shown(info, guid) do
    auras = auras(info)
    if Auras.interrupt_armor_max(auras) > 0, do: armor_packets(guid, auras), else: []
  end

  @doc "Stat 21 (InterruptArmour) for a unit, to everyone."
  def armor_stat(guid, value) do
    {:ok, writer} =
      ServerEntityStatUpdateInteger.write(
        %ServerEntityStatUpdateInteger{unit_id: guid, stat: @stat_interrupt_armor, value: value},
        PacketWriter.new()
      )

    {:to_all, :server_entity_stat_update_integer, PacketWriter.to_binary(writer)}
  end

  @doc """
  The ActionBarShortcutSet an ActionBarSet aura shows in ShortcutSet slot `slot`, or nil. Of several, the
  one applied last: its bar was sent last, so it is the one the client shows.
  """
  @spec shown_bar(map() | nil, non_neg_integer()) :: non_neg_integer() | nil
  def shown_bar(info, slot) do
    (info || %{})
    |> auras()
    |> Map.values()
    |> Enum.filter(&match?(%{action_bar: %{shortcut_set: ^slot}}, &1))
    |> Enum.max_by(
      &{Map.get(&1, :applied_at, 0), Map.get(&1, :effect_unique_id, 0)},
      fn -> nil end
    )
    |> case do
      nil -> nil
      aura -> aura.action_bar.set_id
    end
  end

  @doc "The ShortcutSet slots the player's ActionBarSet auras show a bar in."
  @spec bar_slots(map()) :: [non_neg_integer()]
  def bar_slots(info),
    do: for({_id, %{action_bar: %{shortcut_set: slot}}} <- auras(info), uniq: true, do: slot)

  # A ride's bar (the rocket bike's, the blimp's) stays up in its slot while the ride lasts: it is how the pilot acts.
  defp action_bar_event(info, guid, {:added, %{action_bar: %{shortcut_set: slot} = bar}}),
    do: action_bar(guid, slot, BezgelorWorld.Zone.Mounts.ride_bar(info, slot) || bar.set_id)

  # The slot goes back to a bar another source still shows there (the ride's, another aura's, the bots',
  # which names the bot), else to the house's own in a residence, else it is hidden.
  defp action_bar_event(info, guid, {:removed, %{action_bar: %{shortcut_set: slot}}, _}) do
    alias BezgelorWorld.Zone.Pets

    case {BezgelorWorld.Zone.Mounts.ride_bar(info, slot) || shown_bar(info, slot), Pets.bar_unit(info, slot)} do
      {nil, bot} when bot != nil -> action_bar(bot, slot, Pets.shown_bar(info, slot))
      {set, _} -> action_bar(guid, slot, set || BezgelorWorld.Zone.HouseBar.under(info, slot))
    end
  end

  defp action_bar_event(_info, _guid, _event), do: nil

  @doc """
  ServerShowActionBar (0x016C) to the player: show ActionBarShortcutSet `set_id` in
  `shortcut_set` (ActionSetLib.CodeEnumShortcutSet) for the unit `guid`, or hide that bar
  with set 0, which names no unit.
  """
  @spec action_bar(non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          {:to_player, atom(), binary()}
  def action_bar(guid, shortcut_set, set_id) do
    {:ok, writer} =
      ServerShowActionBar.write(
        %ServerShowActionBar{
          shortcut_set: shortcut_set,
          shortcut_set_id: set_id,
          unit_id: if(set_id == 0, do: 0, else: guid)
        },
        PacketWriter.new()
      )

    {:to_player, ServerShowActionBar.opcode(), PacketWriter.to_binary(writer)}
  end

  @doc "ServerEntityCCTetherUnit to the tethered player: the unit its Tether is measured from."
  @spec tether_unit(non_neg_integer()) :: {:to_player, atom(), binary()}
  def tether_unit(anchor) do
    {:ok, writer} =
      ServerEntityCCTetherUnit.write(
        %ServerEntityCCTetherUnit{unit_id: anchor},
        PacketWriter.new()
      )

    {:to_player, ServerEntityCCTetherUnit.opcode(), PacketWriter.to_binary(writer)}
  end
end
