defmodule BezgelorWorld.Zone.HealThreat do
  @moduledoc """
  Threat from healing and absorbs (combat audit #37, issue #111).

  NexusForever has no heal threat. Retail evidence (docs/research/2026-10-11-combat-audit.md):
  the Heal, Absorption and HealShields effect rows in Spell4Effects carry a
  `threatMultiplier` (3,098 heals, 581 absorbs), so retail scaled threat on
  heals; Carbine's 07/31/2014 patch notes make absorbs "generate 50% less
  threat", which means heals generate it.

  The designed rule (docs/design/designed-values.md, "Threat from healing"):

    * a heal generates threat equal to the **effective** health restored (not
      the overheal) times the effect's `threatMultiplier` times the healer's
      ThreatMultiplier property (the tank stances' +275% applies, as for
      damage);
    * an absorb generates the same on the shield's size, times 0.5;
    * the threat is **split evenly** among the creatures in combat that have
      the healed unit on their threat list, and goes onto each of their lists
      for the healer (a healer who isn't there yet is added: the creature may
      turn on them);
    * the healer does not become a combat participant (no kill credit from
      healing alone; a group shares credit as for any member);
    * ThreatTransfer auras on the healer (`Auras.threat_transfers/1`) send
      their share to their casters first, as for damage (`split/3`).

  A heal or shield on somebody else marks the healer as having taken part in
  the kill of each creature that lists the healed unit (`CreatureCombat.helped/2`),
  and of the one that called it (`Creatures.part_in_callers_fight/3`), without
  making them a combat participant. One on oneself does not.

  `action/5` is pure and called by the spell effects; `apply/4` changes the
  zone's creatures and is a one-line hook from `Zone.Instance`.
  """

  require Logger

  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Zone.{ActivityHooks, CreatureCombat, Creatures, EventHooks}

  @property_threat_multiplier 132

  # Heal threat per point of effective healing (designed: the same as damage;
  # the effect's own threatMultiplier scales it).
  @heal_rate 1.0
  # "Absorbs generate 50% less threat" (PN-07/31/2014).
  @absorb_factor 0.5

  @doc """
  The `{:heal_threat, healer, target, threat}` action for a heal of `amount`
  effective health (`kind: :heal`) or an absorb of `amount` (`kind: :absorb`),
  cast by `caster` with `effect`. Empty for anything but a player healer or an
  empty heal.
  """
  @spec action(map(), map(), map(), number(), :heal | :absorb) :: [tuple()]
  def action(%{type: :player} = caster, target, effect, amount, kind) when amount > 0 do
    case amount(caster, effect, amount, kind) do
      0 -> []
      threat -> [{:heal_threat, caster.guid, target.guid, threat}]
    end
  end

  def action(_caster, _target, _effect, _amount, _kind), do: []

  @doc "The threat of a heal or absorb of `amount` (before it is split)."
  @spec amount(map(), map(), number(), :heal | :absorb) :: non_neg_integer()
  def amount(caster, effect, amount, kind) do
    multiplier =
      (Map.get(effect, :threatMultiplier, 1.0) || 1.0) *
        (Map.get(Map.get(caster, :properties, %{}) || %{}, @property_threat_multiplier, 1.0) || 1.0)

    factor = if kind == :absorb, do: @absorb_factor, else: @heal_rate
    max(round(amount * factor * multiplier), 0)
  end

  @doc """
  Divide `total` threat of `holder` by its ThreatTransfer auras
  (`[{to, share}]`): what the holder keeps and what each caster gets. Shares
  over 100% are scaled down together; an aura of the holder's own changes
  nothing.
  """
  @spec split([{non_neg_integer(), float()}], non_neg_integer(), number()) ::
          {number(), [{non_neg_integer(), pos_integer()}]}
  def split(transfers, holder, total) do
    transfers = for {to, share} <- transfers, to != holder, do: {to, share}
    sum = transfers |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    scale = if sum > 1.0, do: 1.0 / sum, else: 1.0
    given = for {to, share} <- transfers, (amount = round(total * share * scale)) > 0, do: {to, amount}

    {total * (1 - sum * scale), given}
  end

  @doc """
  Split `threat` evenly among the creatures in combat that have `target` on
  their threat list and put each share on the list for `healer`. Returns the
  creatures and the guids that had not listed the healer before.
  """
  @spec distribute(Creatures.t(), non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          {Creatures.t(), [{non_neg_integer(), non_neg_integer() | nil}], non_neg_integer()}
  def distribute(%Creatures{} = cs, healer, target, threat) when threat > 0,
    do: share_out(cs, holders(cs, target), healer, threat)

  def distribute(cs, _healer, _target, _threat), do: {cs, [], 0}

  defp share_out(cs, holders, _healer, threat) when holders == [] or threat <= 0, do: {cs, [], 0}

  defp share_out(cs, holders, healer, threat) do
    # At least 1 each, so a small heal still registers.
    share = max(div(threat, length(holders)), 1)

    Enum.reduce(holders, {cs, [], 0}, fn guid, {cs, added, total} ->
      {new?, cs} = add_share(cs, guid, healer, share)
      added = if new?, do: [{guid, creature_id(cs, guid)} | added], else: added
      {cs, added, total + share}
    end)
  end

  # The creatures in combat that have `target` on their threat list.
  defp holders(cs, target) do
    for {guid, _} <- cs.active || cs.creatures,
        %{ai: %{state: :combat, threat_table: table}} <- [Map.get(cs.creatures, guid)],
        Map.has_key?(table, target),
        do: guid
  end

  # Healing oneself is no part in the fight: one who only drew a creature's attention could do that.
  defp mark_helped(cs, _holders, healer, healer), do: cs

  defp mark_helped(cs, holders, healer, _target) do
    Enum.reduce(holders, cs, fn guid, cs ->
      cs = Creatures.part_in_callers_fight(cs, guid, healer)

      if CreatureCombat.took_part?(cs.creatures[guid], healer),
        do: cs,
        else: Creatures.update(cs, guid, &CreatureCombat.helped(&1, healer))
    end)
  end

  defp add_share(cs, guid, healer, share) do
    present? = Map.has_key?(cs.creatures[guid].ai.threat_table, healer)

    # Heal threat is an exchange with the healer (CreatureCombat.touch/3, the threat timeout).
    cs =
      Creatures.update(cs, guid, fn c ->
        ai = %{c.ai | threat_table: Map.update(c.ai.threat_table, healer, share, &(&1 + share))}
        CreatureCombat.touch(%{c | ai: ai}, healer, System.monotonic_time(:millisecond))
      end)

    {not present?, cs}
  end

  defp creature_id(cs, guid), do: get_in(cs.creatures, [guid, :entity, Access.key(:creature_id)])

  @doc """
  Apply a `{:heal_threat, healer, target, threat}` action to the zone: split
  the threat, emit `combat.heal_threat` (rollup, the threat generated) and
  `combat.heal_aggro` for each creature the healer's healing put them on the
  list of.
  """
  @spec apply(map(), non_neg_integer(), non_neg_integer(), non_neg_integer()) :: map()
  def apply(state, healer, target, threat) do
    case Map.fetch(state.player_info, healer) do
      {:ok, info} ->
        holders = holders(state.zone_creatures, target)

        state = %{
          state
          | zone_creatures: mark_helped(state.zone_creatures, holders, healer, target)
        }

        {own, given} = split(Auras.threat_transfers(Map.get(info, :auras) || %{}), healer, threat)
        given = Enum.filter(given, fn {to, _} -> Map.has_key?(state.player_info, to) end)

        Enum.reduce([{healer, round(own)} | given], state, fn {unit, amount}, state ->
          apply_share(state, holders, unit, target, amount)
        end)

      :error ->
        state
    end
  end

  defp apply_share(state, holders, unit, target, threat) do
    {cs, added, total} = share_out(state.zone_creatures, holders, unit, threat)

    if total > 0 do
      state = %{state | zone_creatures: cs}
      Logger.debug("[Threat] heal on #{target}: #{total} threat for #{unit}, #{length(added)} new lists")
      EventHooks.heal_threat(state, unit, target, total, Enum.map(added, &elem(&1, 1)))
      ActivityHooks.healed(state, unit, target)
    else
      state
    end
  end
end
