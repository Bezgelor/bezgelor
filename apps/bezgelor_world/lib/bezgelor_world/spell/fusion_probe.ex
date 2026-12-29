defmodule BezgelorWorld.Spell.FusionProbe do
  @moduledoc """
  The Medic's Fusion Probe in flight (GitHub #2911): "Launches a healing probe forward 30m. The probe heals all nearby
  allies ... every 0.5s. After 4s the probe detonates, healing all allies within 15m ... Casting Fusion Probe again
  will detonate the probe early" (text 769840).

  ## Evidence (the client's tables; rank 1, the other eight have the same rows)

    * The launch 87959 (Spell4Base 63021) names the probe as its positional unit (Creature2 75688, "Medic - Fusion
      Probe") and lasts until removed. Its Heal row 230265 ticks every 500 ms in a 6 m circle at its target. Three rows
      are aimed at that target: a Fluff 230266, a ForcedMove 230269 (kind 3, forward: 30 m in 4000 ms) and a Proxy
      230277 that casts the detonation 87960 after 4000 ms.
    * The detonation (base 63022) heals in a 15 m circle at its target and has a DespawnUnit row 231392 for it.
    * A second press casts the detector 88569 (base 63411), whose Proxy row casts the detonation at one unit within
      100 m (constraints 326) that has the launch's Fluff row 230266 on it (prerequisite 44534): the probe.

  ## What the server does

  The launch is a laid field (`Spell.Caster` `laid_field?/3`) that moves: the caster's state machine runs its Heal row at
  each tick where the probe is then. A probe is `t:t/0`, kept with its launch from the moment it goes off, so a caster
  knows its own probes and where they are. Its launch ends with its detonation, whichever cast brings it, and a
  detonation at a probe that is gone casts nothing: one detonation a probe.

  **Designed** (docs/design/designed-values.md): the first tick at once and none at the end, a level flight at an even
  speed that no wall stops, and what ends a probe besides its detonation.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{FieldUnit, SupportEffects}

  @launch 63_021
  @detector 63_411

  @effect_forced_move 0x03
  @effect_heal 0x0A
  @effect_proxy 0x1A

  # The launch's Finish waits this much longer than its flight, so that the detonation, due as the flight ends, finds
  # the probe. It is also what takes the probe away when nothing detonates it (its Medic is dead).
  @finish_margin_ms 250

  @type t :: %{
          field: FieldUnit.t(),
          launched_at: integer(),
          life_ms: pos_integer(),
          metres: float(),
          move_ms: pos_integer()
        }

  @doc "Is `spell4` the launch of a probe?"
  @spec launch?(map()) :: boolean()
  def launch?(%{base_spell_id: @launch}), do: true
  def launch?(_spell4), do: false

  @doc "Is `spell4` what a second press casts to find the probe?"
  @spec detector?(map()) :: boolean()
  def detector?(%{base_spell_id: @detector}), do: true
  def detector?(_spell4), do: false

  @doc "The probe on `field`, launched by `spell4` at `now`: its rows say how long and how far it flies."
  @spec new(map(), FieldUnit.t(), integer()) :: t()
  def new(spell4, field, now) do
    rows = Store.get_spell4_effects(spell4.id)
    move = Enum.find(rows, &(Map.get(&1, :effectType) == @effect_forced_move))
    fuse = Enum.find(rows, &(Map.get(&1, :effectType) == @effect_proxy))

    %{
      field: field,
      launched_at: now,
      life_ms: fuse.delayTime,
      metres: SupportEffects.bits_to_float(move.dataBits01),
      move_ms: move.dataBits03
    }
  end

  @doc "The probe's field unit where it is at `now`."
  @spec at(t(), integer()) :: FieldUnit.t()
  def at(%{field: %{position: {x, y, z}, yaw: yaw} = field} = probe, now) do
    flown = min(max(now - probe.launched_at, 0), probe.move_ms)
    metres = probe.metres * flown / probe.move_ms
    %{field | position: {x - :math.sin(yaw) * metres, y, z - :math.cos(yaw) * metres}}
  end

  @doc "When its launch's Finish is due, in ms from `now`."
  @spec finish_hold(t(), integer()) :: pos_integer()
  def finish_hold(probe, now), do: probe.launched_at + probe.life_ms + @finish_margin_ms - now

  @doc "Is `row` a Heal row that the probe runs at each tick?"
  @spec tick_row?(map()) :: boolean()
  def tick_row?(row),
    do: Map.get(row, :effectType) == @effect_heal and (Map.get(row, :tickTime) || 0) > 0
end
