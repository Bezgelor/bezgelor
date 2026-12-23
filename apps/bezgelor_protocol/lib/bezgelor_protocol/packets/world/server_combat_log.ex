defmodule BezgelorProtocol.Packets.World.ServerCombatLog do
  @moduledoc """
  ServerCombatLog (0x0247): one combat log entry (NexusForever `ServerCombatLog`
  and the `CombatLog*` writers): type (6 bits) then the entry.

  Supported entries:

    * `{:damage, %{...}}` - CombatLogDamage (type 3): mitigated, raw, shield,
      absorption, overkill and glance amounts (uint32 each), target vulnerable,
      killed and periodic bits, damage type (3 bits), effect type (8 bits),
      cast data.
    * `{:multi_hit, %{...}}` - CombatLogMultiHit (type 6): the damage entry's fields, with the
      extra hit's own amounts. The client reads types 3 and 6 with one function (0x14009f280); the
      type-6 event (0x14060cbd0) takes each field from the same place, has no use for the effect
      type, and raises the floating number (FloaterMultiHit) when the player is caster or target.
    * `{:transference, %{mitigated_damage, damage_type, heals: [%{unit_id, amount, overheal}], cast_data}}` -
      CombatLogTransference (type 15): the damage and the heals of a Transference hit (the Stalker's
      Nano Dart); the client logs the damage line and a heal line per heal, each with the spell.
    * `{:deflect, %{multi_hit: bool, cast_data: ...}}` - CombatLogDeflect (type 17).
    * `{:immune, %{cast_data: ...}}` - CombatLogImmune (type 18): cast data only
      (86 bits, the client's struct 0x14009f4f0); the client shows the target
      immune (an evading creature).
    * `{:mount, %{dismounted: bool, cast_data: ...}}` - CombatLogMount (type 25):
      the client's combat log shows "<target> summons a mount" or, with
      `dismounted`, "<target> dismounted".
    * `{:heal, %{amount, overheal, absorption, effect_type, cast_data}}` -
      CombatLogHeal (type 12): heal and overheal amounts, absorption (unused
      by the client, NexusForever), effect type (8 bits), cast data.
    * `{:multi_heal, %{...}}` - CombatLogMultiHeal (type 13): the heal entry's
      fields for the extra heal. The client uses the same reader for types 12 and 13.
    * `{:absorption, %{amount, cast_data}}` - CombatLogAbsorption (type 0).
    * `{:life_steal, %{unit_id, amount, absorption}}` - CombatLogLifeSteal (type 9):
      the unit healed, the health it stole and an absorption (uint32 each; the
      client's combat log reads them as unitCaster, nHealthStolen and nAbsorption).
    * `{:cc_state, %{state, removed, interrupt_armor, result, diminishing_returns, cast_data}}` -
      CombatLogCCState (type 1): the CCState (5 bits), removed (1 bit), the interrupt armor it takes
      (uint32), the CCStateApplyRulesResult (4 bits: 0 Ok, 3 Target_Immune, 4 Target_InfiniteInterruptArmor,
      5 Target_InterruptArmorReduced, 6 Target_InterruptArmorBlocked, 7 Stacking_DoesNotStack,
      9 DiminishingReturns_TriggerCap; the server sends 10 on a removal), the state's
      CCStateDiminishingReturns id (14 bits), cast data. Read by the client at 0x14009f170.
    * `{:kill_streak, %{unit_id, stat, amount}}` - CombatLogKillStreak (type 20): the unit, the
      CombatMomentum it is a streak of (5 bits; 25 KillChain, 23 Impulse) and its length. The client's
      combat log says Double Kill for 2, Triple Kill for 3 and "Multi Kill" with the number above.
    * `{:falling_damage, %{caster_id, damage}}` - CombatLogFallingDamage (type 8):
      the unit that fell and the damage (uint32 each, NexusForever; the client's
      struct 0x14007a040, 64 bits).
    * `{:durability_loss, %{unit_id, amount}}` - CombatLogDurabilityLoss (type
      29): unit id (uint32) and an amount (float). The client's combat log shows
      "Your equipped items suffer a minor durability loss" when it is the
      player's own unit.

  Cast data (CombatLogCastData): caster id, target id (uint32), spell4 id (18 bits),
  combat result (4 bits).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @type_absorption 0
  @type_cc_state 1
  @type_damage 3
  @type_multi_hit 6
  @type_life_steal 9
  @type_heal 12
  @type_multi_heal 13
  @type_transference 15
  @type_deflect 17
  @type_immune 18
  @type_kill_streak 20
  @type_mount 25
  @type_delay_death 10
  @type_durability_loss 29
  @type_falling_damage 8

  defstruct [:entry]

  @impl true
  def opcode, do: :server_combat_log

  @impl true
  def write(%__MODULE__{entry: {:damage, d}}, writer), do: write_damage(writer, @type_damage, d)

  def write(%__MODULE__{entry: {:multi_hit, d}}, writer), do: write_damage(writer, @type_multi_hit, d)

  # CombatLogTransference (client unpack 0x14009f6b0, event 0x14060e330): a Transference's damage and the
  # heals it gave. The client's Lua logs the damage line from it (nDamageAmount, bTargetVulnerable) and
  # one heal line per entry of `heals` (unitHealed, nHealAmount, eVitalType, nOverheal, nAbsorption).
  # The four amounts after the damage type are in the order of the Damage entry (raw, shield,
  # absorption, overkill); the client's Lua reads none of them.
  def write(%__MODULE__{entry: {:transference, t}}, writer) do
    heals = Map.get(t, :heals, [])

    writer =
      writer
      |> PacketWriter.write_bits(@type_transference, 6)
      |> PacketWriter.write_uint32(Map.get(t, :mitigated_damage, 0))
      |> PacketWriter.write_bits(Map.get(t, :damage_type, 0), 3)
      |> PacketWriter.write_uint32(Map.get(t, :raw_damage, 0))
      |> PacketWriter.write_uint32(Map.get(t, :shield, 0))
      |> PacketWriter.write_uint32(Map.get(t, :absorption, 0))
      |> PacketWriter.write_uint32(Map.get(t, :overkill, 0))
      |> write_bool(Map.get(t, :target_vulnerable, false))
      |> PacketWriter.write_uint32(length(heals))

    writer =
      Enum.reduce(heals, writer, fn h, w ->
        w
        |> PacketWriter.write_uint32(h.unit_id)
        |> PacketWriter.write_uint32(h.amount)
        |> PacketWriter.write_bits(Map.get(h, :vital, 0), 5)
        |> PacketWriter.write_uint32(Map.get(h, :overheal, 0))
        |> PacketWriter.write_uint32(Map.get(h, :absorption, 0))
      end)

    {:ok, write_cast_data(writer, t.cast_data)}
  end

  def write(%__MODULE__{entry: {:deflect, d}}, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(@type_deflect, 6)
     |> write_bool(Map.get(d, :multi_hit, false))
     |> write_cast_data(d.cast_data)}
  end

  def write(%__MODULE__{entry: {:falling_damage, d}}, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(@type_falling_damage, 6)
     |> PacketWriter.write_uint32(d.caster_id)
     |> PacketWriter.write_uint32(d.damage)}
  end

  def write(%__MODULE__{entry: {:kill_streak, k}}, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(@type_kill_streak, 6)
     |> PacketWriter.write_uint32(k.unit_id)
     |> PacketWriter.write_bits(k.stat, 5)
     |> PacketWriter.write_uint32(k.amount)}
  end

  def write(%__MODULE__{entry: {:immune, d}}, writer) do
    {:ok, writer |> PacketWriter.write_bits(@type_immune, 6) |> write_cast_data(d.cast_data)}
  end

  def write(%__MODULE__{entry: {:mount, m}}, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(@type_mount, 6)
     |> write_bool(Map.get(m, :dismounted, false))
     |> write_cast_data(m.cast_data)}
  end

  # The unit that healed from its hit, the health it got back and the absorption (0 unless given):
  # the CombatLogLifeSteal event's unitCaster, nHealthStolen and nAbsorption (CombatLog.lua).
  def write(%__MODULE__{entry: {:life_steal, l}}, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(@type_life_steal, 6)
     |> PacketWriter.write_uint32(l.unit_id)
     |> PacketWriter.write_uint32(l.amount)
     |> PacketWriter.write_uint32(Map.get(l, :absorption, 0))}
  end

  def write(%__MODULE__{entry: {:heal, h}}, writer), do: write_heal(writer, @type_heal, h)

  def write(%__MODULE__{entry: {:multi_heal, h}}, writer),
    do: write_heal(writer, @type_multi_heal, h)

  def write(%__MODULE__{entry: {:durability_loss, d}}, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(@type_durability_loss, 6)
     |> PacketWriter.write_uint32(d.unit_id)
     |> PacketWriter.write_float32(Map.get(d, :amount, 0.0) * 1.0)}
  end

  def write(%__MODULE__{entry: {:absorption, a}}, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(@type_absorption, 6)
     |> PacketWriter.write_uint32(Map.get(a, :amount, 0))
     |> write_cast_data(a.cast_data)}
  end

  def write(%__MODULE__{entry: {:cc_state, c}}, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(@type_cc_state, 6)
     |> PacketWriter.write_bits(c.state, 5)
     |> write_bool(Map.get(c, :removed, false))
     |> PacketWriter.write_uint32(Map.get(c, :interrupt_armor, 0))
     |> PacketWriter.write_bits(Map.get(c, :result, 0), 4)
     |> PacketWriter.write_bits(Map.get(c, :diminishing_returns, 0), 14)
     |> write_cast_data(c.cast_data)}
  end

  # A DelayDeath kept the unit alive: only the cast data (the saved unit, no target, the
  # DelayDeath aura's spell).
  def write(%__MODULE__{entry: {:delay_death, d}}, writer) do
    {:ok, writer |> PacketWriter.write_bits(@type_delay_death, 6) |> write_cast_data(d.cast_data)}
  end

  defp write_heal(writer, type, h) do
    {:ok,
     writer
     |> PacketWriter.write_bits(type, 6)
     |> PacketWriter.write_uint32(Map.get(h, :amount, 0))
     |> PacketWriter.write_uint32(Map.get(h, :overheal, 0))
     |> PacketWriter.write_uint32(Map.get(h, :absorption, 0))
     |> PacketWriter.write_bits(Map.get(h, :effect_type, 0), 8)
     |> write_cast_data(h.cast_data)}
  end

  defp write_damage(writer, type, d) do
    {:ok,
     writer
     |> PacketWriter.write_bits(type, 6)
     |> PacketWriter.write_uint32(Map.get(d, :mitigated_damage, 0))
     |> PacketWriter.write_uint32(Map.get(d, :raw_damage, 0))
     |> PacketWriter.write_uint32(Map.get(d, :shield, 0))
     |> PacketWriter.write_uint32(Map.get(d, :absorption, 0))
     |> PacketWriter.write_uint32(Map.get(d, :overkill, 0))
     |> PacketWriter.write_uint32(Map.get(d, :glance, 0))
     |> write_bool(Map.get(d, :target_vulnerable, false))
     |> write_bool(Map.get(d, :killed, false))
     |> write_bool(Map.get(d, :periodic, false))
     |> PacketWriter.write_bits(Map.get(d, :damage_type, 0), 3)
     |> PacketWriter.write_bits(Map.get(d, :effect_type, 0), 8)
     |> write_cast_data(d.cast_data)}
  end

  defp write_cast_data(writer, c) do
    writer
    |> PacketWriter.write_uint32(c.caster_id)
    |> PacketWriter.write_uint32(c.target_id)
    |> PacketWriter.write_bits(c.spell4_id, 18)
    |> PacketWriter.write_bits(c.combat_result, 4)
  end

  defp write_bool(writer, value), do: PacketWriter.write_bits(writer, if(value, do: 1, else: 0), 1)
end
