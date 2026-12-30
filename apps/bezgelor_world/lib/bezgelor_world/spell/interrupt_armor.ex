defmodule BezgelorWorld.Spell.InterruptArmor do
  @moduledoc """
  Interrupt armor: points on a unit (Stat 21 InterruptArmour, which the client
  shows as the pips on a unit frame) that each block one interrupting crowd
  control. Pure rules; the zone keeps the values.

    * A unit's armor is its **base** armor (a creature's spawn stat 21: captured,
      or from the client tables, `Zone.Creatures.with_table_armor/3`; 0 for
      players) plus what its ModifyInterruptArmor auras give
      (`BezgelorWorld.Spell.Auras.interrupt_armor/1`; Phantasmal Armor's
      "Interrupt Armor - 5 Seconds" gives 1).
    * An interrupting CC that lands on a unit with armor takes its points
      (`points/1`: the CCStateSet row's dataBits03, which the tooltips print as
      "Destroys N Interrupt Armor"; aura armor first, oldest aura first; then
      base armor) and is blocked (the client's CCStateApplyRulesResult
      Target_InterruptArmorReduced / Target_InterruptArmorBlocked); with no
      armor left it applies. A CC that destroys more points than are left
      takes what is left and is still blocked (designed).
    * Base armor comes back to full when the unit's crowd control ends after a
      CC got through (the creature's "moment of opportunity" is over) and when
      it leaves combat. The client's UnitProperty2 has recharge properties
      (InterruptArmor_RechargeTime 45 / _AfterCCRechargeTime 23, 1000 ms by
      default) but nothing says when the timer starts; full-on-CC-end is
      designed.

  Which CC states interrupt is designed (the client's CCState enum names them,
  not which ones armor blocks): the ones that take control or stop casting.
  Root, Snare, Daze, Disarm, Taunt, Detaunt, Vulnerability, Tether, Grounded
  and the cinematic/ability restrictions don't use armor.

  Armor blocks a Pushback and a Disorient too, but one that lands stops no cast
  (`stops_cast?/1`), and a Blind that lands stops few (`stops?/2`).
  """

  alias BezgelorData.Store

  # Stun 0, Sleep 1, Silence 4, Polymorph 5, Fear 6, Hold 7, Knockdown 8,
  # Disorient 11, Disable 12, Blind 15, Knockback 16, Pushback 17, Pull 18,
  # PositionSwitch 19, Interrupt 22, Subdue 24.
  @interrupts [0, 1, 4, 5, 6, 7, 8, 11, 12, 15, 16, 17, 18, 19, 22, 24]

  # Armor blocks these, but they stop no cast: Disorient, Pushback.
  @stop_no_cast [11, 17]

  @doc "Is crowd-control state `cc` one that interrupt armor blocks?"
  @spec interrupt?(non_neg_integer()) :: boolean()
  def interrupt?(cc), do: cc in @interrupts

  # Blind.
  @cc_blind 15

  @doc """
  Does crowd-control state `cc`, once past the armor, stop a cast of `spell4`? A Blind stops only a spell whose
  Spell4CCConditions row (the states it can't be cast under) names the Blind: row 14, four spells. A Pushback
  and a Disorient stop none (`stops_cast?/1`). Every other interrupting state stops every cast, whatever the row
  says: in the retail combat logs a Stun, a Knockdown and an Interrupt stopped casts whose row names none of them
  (designed-values.md).
  `nil`: no crowd control did it.
  """
  @spec stops?(non_neg_integer() | nil, map()) :: boolean()
  def stops?(@cc_blind, spell4) do
    case Store.get_spell4_cc_conditions(Map.get(spell4, :caster_cc_conditions_id) || 0) do
      {:ok, %{ccStateMask: mask}} when is_integer(mask) -> Bitwise.band(mask, Bitwise.bsl(1, @cc_blind)) != 0
      _ -> false
    end
  end

  def stops?(nil, _spell4), do: true
  def stops?(cc, _spell4), do: stops_cast?(cc)

  @doc "The CC states that interrupt armor blocks."
  def interrupts, do: @interrupts

  @doc """
  Does crowd-control state `cc` stop the cast of the unit it lands on? Every state that armor blocks but the
  Pushback (Tremor, Whirlwind) and the Disorient. No row of the client's Spell4CCConditions (the states a spell
  can't be cast under) names either. In the retail combat logs none of 3,110 Pushbacks that landed on a creature
  without armor interrupted a cast, where 258 of 1,419 Knockdowns did, and none of 42 Disorients that landed alone
  on a player (31) or a player's pet (11) did; a player's 3 s channel went on through one. (The logs label 12 more
  on players a Disorient, whose spells 72343 to 72346 are other states in the client's tables; none of those
  interrupted either.) On a creature a Disorient was only logged together with a PositionSwitch (Spatial Shift,
  which has an Interrupt row of its own), so there it is derived (designed-values.md).

  Asked where an instant state lands (`Spell.AuraEffects`) and where a lasting one does (`Zone.Instance`).
  Which casts a state stops: `stops?/2`.
  """
  @spec stops_cast?(non_neg_integer()) :: boolean()
  def stops_cast?(cc), do: interrupt?(cc) and cc not in @stop_no_cast

  @doc "A unit's current interrupt armor (`:interrupt_armor` on its spell unit)."
  @spec value(map()) :: non_neg_integer()
  def value(unit), do: max(Map.get(unit, :interrupt_armor, 0) || 0, 0)

  @doc "A unit's armor: its `base` plus what its auras give; infinite armor (-1) stays infinite."
  @spec with_auras(integer(), map()) :: integer()
  def with_auras(base, _auras) when base < 0, do: base
  def with_auras(base, auras), do: base + BezgelorWorld.Spell.Auras.interrupt_armor(auras)

  @doc """
  Does the unit's armor block an interrupting CC? With points left, or with
  infinite armor: base -1, the client's value for a unit that can't be
  interrupted (a boss outside its interrupt windows; Spell4 63627 Storm
  Shield sets InterruptArmor -1).
  """
  @spec blocks?(map()) :: boolean()
  def blocks?(unit) do
    armor = Map.get(unit, :interrupt_armor, 0) || 0
    armor > 0 or armor < 0
  end

  @doc """
  The interrupt armor a CCStateSet row destroys: its dataBits03, printed by 154
  tooltips as "Destroys $(eff=N.data03rawInt) Interrupt Armor" (Paralytic Surge:
  1 up to tier 4, 2 from tier 5).

  A row with 0 takes none, whatever its state, and the armor still blocks it. Shown
  for the Pushback: in the retail combat logs 1,714 of 1,728 on a unit with armor were
  followed by no loss. For the other states it rests on the tooltips' reading of the
  column (designed-values.md).

  -1 (57 rows) is not established; it takes 1, as every CC did before the column was
  read.
  """
  @spec points(map()) :: non_neg_integer()
  def points(effect) do
    case Map.get(effect, :dataBits03) || 0 do
      n when is_integer(n) and n >= 1 and n < 0x8000_0000 -> n
      0 -> 0
      _ -> 1
    end
  end

  @doc """
  An interrupting CC that destroys `points` interrupt armor hit a unit with
  `base` armor and `auras`: the first point decides (`hit/2`); a blocked CC
  then takes up to `points - 1` more while any are left.
  """
  @spec hit(integer(), map(), pos_integer()) :: {:blocked | :applies, integer(), map()}
  def hit(base, auras, points) when points <= 1, do: hit(base, auras)

  def hit(base, auras, points) do
    case hit(base, auras) do
      {:blocked, base, auras} when base >= 0 ->
        {_, base, auras} = hit(base, auras, points - 1)
        {:blocked, base, auras}

      other ->
        other
    end
  end

  @doc """
  An interrupting CC hit a unit with `base` armor and `auras`: take a point.
  Returns `{:blocked, base, auras}` or `{:applies, base, auras}` (no armor).
  """
  @spec hit(non_neg_integer(), map()) :: {:blocked | :applies, non_neg_integer(), map()}
  def hit(base, auras) when base < 0, do: {:blocked, base, auras}

  def hit(base, auras) do
    case BezgelorWorld.Spell.Auras.spend_interrupt_armor(auras) do
      {:ok, auras} -> {:blocked, base, auras}
      :none when base > 0 -> {:blocked, base - 1, auras}
      :none -> {:applies, base, auras}
    end
  end
end
