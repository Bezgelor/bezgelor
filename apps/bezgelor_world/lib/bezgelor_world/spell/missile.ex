defmodule BezgelorWorld.Spell.Missile do
  @moduledoc """
  When a missile spell's hit lands: the client's own rule for the hits it times by a missile.

  On ServerSpellGo the client sets up each listed effect (0x140718120). For Damage (0x08), Heal
  (0x0A), DistanceDependentDamage (0x0C), DistributedDamage (0x21), HealShields (0x76) and
  DamageShields (0x8A) the setup is 0x1405d77a0: it shows the result (the number, the hit) after a
  delay, through a timer (0x1405642c0 -> 0x140195960) when the delay is not 0. The delay is the
  EffectInfo DelayTime plus the client's own part. For a row whose Spell4Effects `flags` have 0x1,
  the client's part is the missile's flight (0x140543460), from the spell's first client missile
  (Spell4 `spell4ClientMissileId00`, a Spell4ClientMissile row):

      clientDelay + birthDuration (a missile born at the Go, castStage 0)
                  + distance / speedMps x 1000 + Spell4 minMissileSpeed   (when speedMps > 0)

  where the distance is from the caster to the unit hit, in three dimensions, or to the spell's
  primary target when the unit hit is the caster. A unit that close (under 0.00001 m) is hit at
  once. A missile that waits for an animation event (`modelEventIdDelayedBy`) waits for it too
  (0x140542e70, from the caster's model): `BezgelorWorld.Spell.HitTiming` adds that part.

  Without 0x1 the client's part comes from the caster's animation (the Hit event), also in
  `BezgelorWorld.Spell.HitTiming`. Periodic rows are auras and keep their own ticks.

  The server applies a timed hit (the health it takes, the combat log, the threat) after
  `impact_ms/3`, so the health bar, the death and the number come when the missile arrives
  (Mind Burst: 99 + 500 ms of birth, then 175 m/s).
  """

  alias BezgelorData.Store

  @timed_types [0x08, 0x0A, 0x0C, 0x21, 0x76, 0x8A]
  @flag_missile 0x1
  # 0x140543460: below this distance (0x140b79cc4) the hit is at once.
  @min_distance 1.0e-5
  # A flight lasts a minute at most (designed). The slowest missile the server waits for takes 40 s over the view range
  # (200 m at 5 m/s).
  @longest_ms 60_000

  @doc "The effect types whose hits the client can time by a missile."
  @spec timed_types() :: [non_neg_integer()]
  def timed_types, do: @timed_types

  @doc """
  The missile `effect`'s hits are timed by, when the client times them by one: a row of a timed
  type with flags 0x1, not periodic, of a spell with a first client missile. `nil` otherwise.
  """
  @spec timing(map(), map()) :: map() | nil
  def timing(effect, spell4) do
    if Map.get(effect, :effectType) in @timed_types and
         Bitwise.band(Map.get(effect, :flags, 0) || 0, @flag_missile) != 0 and
         (Map.get(effect, :tickTime, 0) || 0) == 0,
       do: Store.spell4_timing_missile(Map.get(spell4, :id, 0))
  end

  @doc """
  How long after the Go a hit timed by `missile` (`timing/2`) lands on a unit at `to`, cast
  from `from` (ms), a minute at most.
  """
  @spec impact_ms(map(), {number(), number(), number()}, {number(), number(), number()}) ::
          non_neg_integer()
  def impact_ms(missile, {x1, y1, z1}, {x2, y2, z2}) do
    distance = :math.sqrt((x2 - x1) ** 2 + (y2 - y1) ** 2 + (z2 - z1) ** 2)

    if distance < @min_distance do
      0
    else
      speed = Map.get(missile, :speedMps, 0) || 0

      flight =
        if speed > 0,
          do: trunc(distance / speed * 1000 + (Map.get(missile, :extra_ms, 0) || 0)),
          else: 0

      birth =
        if (Map.get(missile, :castStage, 0) || 0) == 0,
          do: trunc(Map.get(missile, :birthDuration, 0) || 0),
          else: 0

      ((Map.get(missile, :clientDelay, 0) || 0) + birth + flight) |> max(0) |> min(@longest_ms)
    end
  end

  def impact_ms(_missile, _from, _to), do: 0
end
