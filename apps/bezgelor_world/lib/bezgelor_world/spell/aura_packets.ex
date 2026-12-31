defmodule BezgelorWorld.Spell.AuraPackets do
  @moduledoc """
  The packets a unit's aura events (`BezgelorWorld.Spell.Auras`) send to
  whoever sees the unit, each encoded once:

    * crowd control applied / removed: ServerEntityCCStateSet /
      ServerEntityCCStateRemove (with the cast and effect unique ids), each with its combat log entry
      (ServerCombatLog CCState, `cc_log/5`: result Ok when it lands, removed with result 10 when it
      goes, interrupt armor 0, and the state's diminishing returns category). An application the
      stacking rules turn away logs Stacking_DoesNotStack;
    * an application gone (every aura of that cast on the unit removed):
      ServerSpellBuffRemoveSingle when its time ran out, else
      ServerSpellBuffRemove, for the cast and the unit (the client's handler
      0x1405a5aa0 drops the cast's entry for the unit, and with it the buff
      icon). An aura that expires while others of its cast stay is left to
      the client's own timer (the ServerSpellGo entry carried its
      TimeRemaining). So is one that expires while its cast still shows
      a later hit on the unit (`cast_shown_longer`: Tremor's Aftershock,
      Ignite's last hit): the cast's ServerSpellFinish takes the icon away
      after that hit. A crowd control whose row lasts until removed in the client's own table but
      which the server ends by time (`client_holds`: the knocked-down Pugilist, 87571) goes with the
      full ServerSpellBuffRemove, sent before its ServerEntityCCStateRemove: seen in the client, after
      the single message, or with the buff still there, the state's removal does nothing and the unit
      stays down;
    * a stack count: ServerSpellBuffsUpdate (0x1405a5980 sets the count). A stacked Scale (effect
      18) is set back to one stack before its cast is removed: the client draws the size once for a
      cast, but takes it off once for each stack the cast counts (a tester, 2026-12-22, the Protostar
      Snowfield's ball, drawn smaller and smaller). Only a spell that does more than change the size
      counts its stacks on one cast; the others keep a cast for each (`BezgelorWorld.Spell.Auras`).

  Applied buffs need no packet of their own: the cast's ServerSpellGo lists
  each effect on each target with its TimeRemaining, which is how the client
  shows them (NexusForever's ServerSpellBuffsAdd only re-applies an active
  spell's effects to a target).
  """

  alias BezgelorProtocol.PacketWriter

  alias BezgelorProtocol.Packets.World.{
    ServerCombatLog,
    ServerEntityCCStateRemove,
    ServerEntityCCStateSet,
    ServerSpellUpdateEffectDuration,
    ServerSpellBuffRemove,
    ServerSpellBuffRemoveSingle,
    ServerSpellBuffsUpdate
  }

  @type outbound :: [{atom(), binary()}]

  # Spell4Effects effectType: the unit's size.
  @effect_scale 0x12

  # CCStateApplyRulesResult, the result of a crowd control combat log entry. 0-9 are the client's
  # enum (registered from 0x140753940; NexusForever's CCStateApplyRulesResult agrees). 10, for a
  # removal, is ours: the enum has no value for it, the client's Lua ignores the result of a
  # removal on oneself, and only 0 would float text for another unit (designed-values.md).
  @cc_results %{
    ok: 0,
    invalid_cc_state: 1,
    no_target_specified: 2,
    target_immune: 3,
    target_infinite_interrupt_armor: 4,
    target_interrupt_armor_reduced: 5,
    target_interrupt_armor_blocked: 6,
    stacking_does_not_stack: 7,
    stacking_shorter_duration: 8,
    diminishing_returns_trigger_cap: 9,
    removed: 10
  }

  @doc "The CCStateApplyRulesResult value of `name` (see `@cc_results`)."
  @spec cc_result(atom()) :: non_neg_integer()
  def cc_result(name), do: Map.fetch!(@cc_results, name)

  @doc """
  Packets for `events` on unit `guid`; `auras` is its container after them
  (to tell whether a cast still has auras on the unit).
  """
  @spec for_events(non_neg_integer(), [BezgelorWorld.Spell.Auras.event()], map()) :: outbound()
  def for_events(guid, events, auras) do
    remaining = auras |> Map.values() |> MapSet.new(&Map.get(&1, :cast_key))

    sized =
      for {:removed, %{type: @effect_scale, stacks: n} = aura, _reason} when is_integer(n) and n > 1 <- events,
          into: MapSet.new(),
          do: Map.get(aura, :cast_key)

    held =
      for {:removed, %{client_holds: true} = aura, _reason} <- events,
          into: MapSet.new(),
          do: Map.get(aura, :cast_key)

    {packets, _gone} =
      Enum.reduce(events, {[], MapSet.new()}, fn
        {:added, %{cc_state: cc} = aura}, {acc, gone} when is_integer(cc) ->
          {[cc_entry(guid, aura, false), cc_set(guid, aura) | acc], gone}

        {:removed, aura, reason}, {acc, gone} ->
          state =
            if is_integer(aura[:cc_state]), do: [cc_entry(guid, aura, true), cc_remove(guid, aura)], else: []

          key = Map.get(aura, :cast_key)

          cond do
            MapSet.member?(held, key) and not MapSet.member?(gone, key) ->
              {state ++ [buff_remove(guid, aura, :removed) | acc], MapSet.put(gone, key)}

            MapSet.member?(remaining, key) or MapSet.member?(gone, key) or
                (reason == :expired and Map.get(aura, :cast_shown_longer, false)) ->
              {state ++ acc, gone}

            true ->
              acc = state ++ acc
              acc = if MapSet.member?(sized, key), do: [stacks(guid, aura, 1) | acc], else: acc
              {[buff_remove(guid, aura, reason) | acc], MapSet.put(gone, key)}
          end

        # An application the stacking rules turned away (Stacking_DoesNotStack).
        {:refused, %{cc_state: cc} = aura}, {acc, gone} when is_integer(cc) ->
          caster = Map.get(aura, :caster_guid) || 0
          entry = cc_log(guid, caster, Map.get(aura, :spell4_id) || 0, cc, result: cc_result(:stacking_does_not_stack))
          {[entry | acc], gone}

        {:stacks, aura, count}, {acc, gone} ->
          {[stacks(guid, aura, count) | acc], gone}

        _event, acc ->
          acc
      end)

    Enum.reverse(packets)
  end

  @doc """
  The message that one cast's lasting effects left one unit: a buff of one stack whose
  time ran out (`:expired`) is ServerSpellBuffRemoveSingle, any other removal
  ServerSpellBuffRemove. The client takes one stack off for the single message (handler
  0x1403ee349) and the server ends all stacks at once, so a stacked buff needs the full one.
  """
  def buff_remove(guid, aura, reason \\ :removed)

  def buff_remove(guid, %{stacks: stacks} = aura, :expired) when is_integer(stacks) and stacks > 1,
    do: buff_remove(guid, aura, :removed)

  def buff_remove(guid, aura, :expired),
    do: encode(%ServerSpellBuffRemoveSingle{server_unique_id: Map.get(aura, :cast_id, 0), target_id: guid})

  def buff_remove(guid, aura, _reason),
    do: encode(%ServerSpellBuffRemove{server_unique_id: Map.get(aura, :cast_id, 0), targets: [guid]})

  defp stacks(guid, aura, count),
    do:
      encode(%ServerSpellBuffsUpdate{
        buffs: [%{server_unique_id: Map.get(aura, :cast_id, 0), target_id: guid, count: count}]
      })

  @doc "Encode the control-state Set for an already known spell effect."
  @spec cc_set(non_neg_integer(), map()) :: {atom(), binary()}
  def cc_set(guid, aura),
    do:
      encode(%ServerEntityCCStateSet{
        unit_id: guid,
        cc_type: aura.cc_state,
        spell_effect_unique_id: aura.effect_unique_id
      })

  @doc "Encode the exact control-state removal for one aura effect."
  @spec cc_remove(non_neg_integer(), map(), boolean()) :: {atom(), binary()}
  def cc_remove(guid, aura, removed \\ true),
    do:
      encode(%ServerEntityCCStateRemove{
        unit_id: guid,
        cc_type: aura.cc_state,
        spell_cast_unique_id: Map.get(aura, :cast_id, 0),
        spell_effect_unique_id: aura.effect_unique_id,
        removed: removed
      })

  @doc "Update the client's remaining lifetime for an existing aura effect."
  @spec update_effect_duration(non_neg_integer(), map(), non_neg_integer()) :: {atom(), binary()}
  def update_effect_duration(guid, aura, remaining),
    do:
      encode(%ServerSpellUpdateEffectDuration{
        server_unique_id: Map.get(aura, :cast_id, 0),
        spell_effect_unique_id: aura.effect_unique_id,
        time_remaining: remaining,
        target_unit_id: guid
      })

  # CCStates.ccStateDiminishingReturnsId by CCState (0 for none).
  @diminishing_returns %{0 => 3, 2 => 4, 8 => 8, 11 => 11, 13 => 10, 14 => 5, 15 => 6, 16 => 14, 17 => 17, 18 => 13, 19 => 16, 20 => 9, 24 => 12}
  # The combat result of a crowd control entry's cast data: designed (NexusForever lists 0-7, and
  # the client's use of it in these entries was not found).
  @cc_combat_result 8

  # A state that landed (Ok) or went (removed). A CC that lands took no interrupt armor: armor
  # blocks the CC it is taken by (`Zone.Instance`, `:interrupt_armor_hit`).
  defp cc_entry(guid, aura, removed?) do
    cc_log(guid, Map.get(aura, :caster_guid) || 0, Map.get(aura, :spell4_id) || 0, aura.cc_state,
      removed: removed?,
      result: cc_result(if(removed?, do: :removed, else: :ok))
    )
  end

  @doc """
  A crowd control combat log entry (`{opcode, binary}`) for `target`: `opts` `:removed`, `:result` (a
  CCStateApplyRulesResult) and `:interrupt_armor` (the armor it takes).
  """
  @spec cc_log(non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer(), keyword()) :: {atom(), binary()}
  def cc_log(target, caster, spell4_id, cc, opts) do
    encode(%ServerCombatLog{
      entry:
        {:cc_state,
         %{
           state: cc,
           removed: Keyword.get(opts, :removed, false),
           interrupt_armor: Keyword.get(opts, :interrupt_armor, 0),
           result: Keyword.get(opts, :result, cc_result(:ok)),
           diminishing_returns: Map.get(@diminishing_returns, cc, 0),
           cast_data: %{caster_id: caster, target_id: target, spell4_id: spell4_id, combat_result: @cc_combat_result}
         }}
    })
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    {module.opcode(), PacketWriter.to_binary(writer)}
  end
end
