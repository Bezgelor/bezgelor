defmodule BezgelorWorld.Spell.Charges do
  @moduledoc """
  Ability charges (Spell4 abilityChargeCount / abilityRechargeTime /
  abilityRechargeCount), ported from NexusForever `CharacterSpell`: an ability
  with charges starts full; each cast uses one (`Spell.CheckCast` fails with
  SpellNoCharges at 0); while below the maximum, every abilityRechargeTime it
  regains abilityRechargeCount. Each change is sent as
  ServerSpellAbilityCharges (Spell4Base id, count). Concentrated Blade (Esper,
  level 4) and Punish (Stalker, level 5) have two.

  A pool belongs to the same Spell4Base the client sees. Store charges spent,
  not charges left, so changing the cap does not undo a spend. The held rank
  sets the cap and recharge amount. Keep the last charged rank for recharging
  while an uncharged rank is held, and keep the due time across map changes.

  A ModifySpellCooldown that matches the ability changes its running recharge as
  it changes a cooldown (`modify/6`). The client does the same to its recharge bar:
  the action bar's copy of the effect (WildStar64.exe 1.7.8.16042, 0x1405a7380)
  walks the ability charges (the map at +0x6da0 that ServerSpellAbilityCharges
  fills, 0x1405a6c90), and for each one below its maximum with its timer running
  and matched by the selector, reads the timer's remaining time, applies the mode
  and restarts the timer with the result. Impale's "Punish - Fluff" (70775) takes
  1.5 s off Punish's recharge this way. Each change replaces the pool's timer
  reference so a superseded timer cannot refill a later spend.

  CooldownReductionModifier (UnitProperty2 136) scales each recharge as it starts: the client
  multiplies its bar's time by the same property (WildStar64.exe 0x1405a6e32, and 0x1405a7160 for
  each further charge). The pool keeps the factor its recharge started with, because a map change
  restores the pools before the player's AMPs are back on it.
  """

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellAbilityCharges
  alias BezgelorWorld.Spell.CooldownModifier

  @doc "The ability's maximum charges (0: it has none)."
  @spec max(map()) :: non_neg_integer()
  def max(spell4), do: Map.get(spell4, :ability_charge_count, 0) || 0

  @doc "Charges left (the maximum when unused)."
  @spec count(map(), map()) :: non_neg_integer()
  def count(charges, spell4) do
    case Map.get(charges, spell4.base_spell_id) do
      %{spent: spent} -> Kernel.max(max(spell4) - spent, 0)
      nil -> max(spell4)
    end
  end

  @doc "Can the ability be cast (no charges, or one left)?"
  @spec available?(map(), map()) :: boolean()
  def available?(charges, spell4), do: max(spell4) == 0 or count(charges, spell4) > 0

  @doc "Use a charge: the new state and the actions (the charge packet, and the recharge timer if it wasn't running)."
  @spec use(map(), map(), integer(), float()) :: {map(), list()}
  def use(charges, spell4, now, factor \\ 1.0) do
    if max(spell4) == 0 do
      {charges, []}
    else
      base = spell4.base_spell_id

      {charges, timer} =
        case Map.get(charges, base) do
          nil ->
            set_pool(charges, spell4, 1, now + recharge_time(spell4, factor), now, factor)

          entry ->
            entry = %{entry | spent: entry.spent + 1, spell4_id: spell4.id}
            {Map.put(charges, base, entry), []}
        end

      {charges, [packet(spell4, count(charges, spell4)) | timer]}
    end
  end

  @doc "A recharge timer fired: regain charges and start the next interval if needed."
  @spec recharge(map(), map(), integer(), boolean(), float()) :: {map(), list()}
  def recharge(charges, spell4, now, publish?, factor \\ 1.0) do
    base = spell4.base_spell_id

    case Map.get(charges, base) do
      %{spent: spent, due_at: due_at} when due_at <= now ->
        spent = Kernel.max(spent - recharge_count(spell4), 0)
        due_at = now + recharge_time(spell4, factor)
        {charges, timer} = set_pool(charges, spell4, spent, due_at, now, factor)
        actions = if publish?, do: [packet(spell4, count(charges, spell4)) | timer], else: timer
        {charges, actions}

      _ ->
        {charges, []}
    end
  end

  @doc """
  ModifySpellCooldown (`Spell.CooldownModifier`) on the running recharges: each one the selector
  (`selector`, `id`) matches gets the mode's new remaining time, and a timer for it. Returns the
  new state and the `{:schedule_recharge, ...}` actions. No packet: the client applies the effect
  to its own recharge bar when ServerSpellGo lists it.
  """
  @spec modify(map(), integer(), integer(), integer(), float(), integer()) :: {map(), list()}
  def modify(charges, selector, id, mode, value, now) do
    for {base, %{spell4_id: spell4_id, due_at: due} = entry} <- Enum.sort(charges, :desc),
        due > now,
        CooldownModifier.matches?(selector, id, spell4_id),
        remaining = CooldownModifier.remaining(mode, due - now, value),
        remaining != due - now,
        reduce: {charges, []} do
      {pools, actions} ->
        ref = make_ref()
        updated = %{entry | due_at: now + remaining, recharge_ref: ref}
        {Map.put(pools, base, updated), [{:schedule_recharge, remaining, base, ref} | actions]}
    end
  end

  @doc "Apply recharges due in transit, then schedule the next one in the destination."
  @spec resume(map(), map(), integer()) :: {map(), list()}
  def resume(charges, spell4, now) do
    base = spell4.base_spell_id
    %{spent: spent, due_at: due_at, factor: factor} = Map.fetch!(charges, base)
    interval = recharge_time(spell4, factor)
    ticks = if due_at <= now, do: div(now - due_at, interval) + 1, else: 0
    spent = Kernel.max(spent - ticks * recharge_count(spell4), 0)

    set_pool(charges, spell4, spent, due_at + ticks * interval, now, factor)
  end

  defp set_pool(charges, spell4, spent, due_at, now, factor) do
    base = spell4.base_spell_id

    if spent == 0 do
      {Map.delete(charges, base), []}
    else
      recharge_ref = make_ref()

      entry = %{
        spent: spent,
        due_at: due_at,
        spell4_id: spell4.id,
        recharge_ref: recharge_ref,
        factor: factor
      }

      {Map.put(charges, base, entry), [{:schedule_recharge, due_at - now, base, recharge_ref}]}
    end
  end

  defp recharge_count(spell4), do: Kernel.max(Map.get(spell4, :ability_recharge_count, 1) || 1, 1)

  @doc """
  ModifyAbilityCharges: add `delta` charges (up to the maximum; the recharge
  timer keeps running while still below it).
  """
  @spec add(map(), map(), integer()) :: {map(), list()}
  def add(charges, spell4, delta) do
    base = spell4.base_spell_id
    cap = max(spell4)

    case Map.get(charges, base) do
      %{spent: spent} = entry when cap > 0 and delta != 0 ->
        # A grant at a smaller cap still restores only the quantity it names.
        spent = spent |> Kernel.-(delta) |> Kernel.max(0) |> min(Kernel.max(spent, cap))

        charges =
          if spent == 0,
            do: Map.delete(charges, base),
            else: Map.put(charges, base, %{entry | spent: spent, spell4_id: spell4.id})

        {charges, [packet(spell4, count(charges, spell4))]}

      _ ->
        {charges, []}
    end
  end

  defp recharge_time(spell4, factor) do
    time = Map.get(spell4, :ability_recharge_time, 0) || 0
    Kernel.max(round(time * factor), 1000)
  end

  @doc "ServerSpellAbilityCharges for a spell and count, as a caster action."
  @spec packet(map(), non_neg_integer()) :: tuple()
  def packet(spell4, count) do
    {:ok, writer} =
      ServerSpellAbilityCharges.write(
        %ServerSpellAbilityCharges{spell_id: spell4.base_spell_id, ability_charge_count: count},
        PacketWriter.new()
      )

    {:to_caster, :server_spell_ability_charges, PacketWriter.to_binary(writer)}
  end
end
