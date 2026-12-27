defmodule BezgelorCore.Breath do
  @moduledoc """
  A player's breath under water: a meter of 0 to 100 that runs down while they are submerged,
  fills again at the surface, and hurts them once it is empty.

  What the client fixes: the meter is the player's float stat 19 (`ServerEntityStatUpdateFloat`);
  the client's setter for it (WildStar64.exe 0x140466490, reached from the stat handler's case 19)
  raises the interface event `BreathChanged` for the local player, the Hazards add-on draws the bar
  against a maximum of 100 and hides it at 100; the damage of an empty meter reaches the client as a
  health update with the Suffocate flag (0x200), which raises `Breath_FlashEvent`
  (handler 0x1403da0b0); the decay is the unit property BreathDecay (UnitProperty2 125, default 0.8).
  Spells that change the property (20 effects: the water-breathing buffs) change the rate.

  What a recording of the live game shows (docs/design/designed-values.md, "Breath under water"): the decay is points a
  second, and the meter fills in steps, `refill_step/0` points every `refill_every_ms/0`, at the surface and beside a unit
  that gives air alike. Designed: an empty meter costs `damage_fraction/0` of the maximum health a second.

  Pure: `step/4` takes the meter and returns the new one and the damage fraction, `refill/1` is one step of filling.
  """

  @max 100.0
  @default_decay 0.8
  @refill_step 25.0
  @refill_every_ms 2_000
  @damage_fraction 0.05

  @doc "The full meter (the client's maximum)."
  @spec max() :: float()
  def max, do: @max

  @doc "BreathDecay's value with no modifier (UnitProperty2 125)."
  @spec default_decay() :: float()
  def default_decay, do: @default_decay

  @doc "Points the meter fills by at a time."
  @spec refill_step() :: float()
  def refill_step, do: @refill_step

  @doc "Milliseconds between two steps of filling."
  @spec refill_every_ms() :: pos_integer()
  def refill_every_ms, do: @refill_every_ms

  @doc "The meter after one step of filling."
  @spec refill(number()) :: float()
  def refill(breath), do: Kernel.min(breath + @refill_step, @max)

  @doc "Does the meter run down: a `submerged?` player whose `decay` is more than 0 (one of 0 or less needs no air)?"
  @spec drains?(boolean(), number()) :: boolean()
  def drains?(submerged?, decay), do: submerged? and decay > 0

  @doc "The share of the maximum health an empty meter costs each second."
  @spec damage_fraction() :: float()
  def damage_fraction, do: @damage_fraction

  @doc """
  The meter after `seconds` with the player `submerged?` or not, at `decay` points a second (a meter that does not run
  down, `drains?/2`, stays as it is: `refill/1` fills it), and the share of their maximum health they
  lose: the time the meter was empty, so a meter that runs out half way through the interval is
  charged for the rest of it.
  """
  @spec step(number(), boolean(), number(), number()) :: {float(), float()}
  def step(breath, submerged?, decay, seconds)

  def step(breath, true, decay, seconds) when decay > 0 do
    left = breath - decay * seconds
    # The seconds spent at zero: all of them when it was already empty.
    empty_for = if left < 0, do: Kernel.min(seconds, -left / decay), else: 0.0
    {Kernel.max(left, 0.0), empty_for * @damage_fraction}
  end

  def step(breath, _submerged?, _decay, _seconds), do: {breath, 0.0}
end
