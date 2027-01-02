defmodule BezgelorWorld.Spell.VectorSlide do
  @moduledoc """
  VectorSlide (Spell4Effects effectType 142): while it lasts, its target slides at a steady pace on top of its own
  movement. Portable Black Hole's hole (Spell4Base 63072, issue 2911) is the one class ability with such a row: the foes
  in it drift towards its middle, where the foe it opened on stood, at 4 m/s.

  ## Evidence (WildStar64.exe 1.7.8.16042)

  The client reads the type in one place, the step that moves the player's own unit (0x1403a56c5). For every VectorSlide on
  the player it adds a velocity to those that act on the unit:

    * `dataBits01`: the speed, a float in m/s (negative pushes away);
    * `dataBits02`: whose place it is about, the caster (0) or the cast's primary target (1), where that unit is then;
    * `dataBits00`: 0 slides along the ground straight to that unit, 1 the way that unit faces.

  A slide towards a unit stops 0.1 m from it, and nearer than 1 m its speed falls with the square of the distance. A unit in
  a crowd-control state with flag 0x40 of CCStates (Root, Hold, Disable, 26) does not slide.

  So a player's own client does the sliding, from the row in ServerSpellGo (`Spell.Caster` lists it), and ends it with the
  cast's entry for the unit. No client moves a creature by it: the server does (`drift/4`), to the middle of the hole,
  which stays where it opened when that foe walks off (designed, docs/design/designed-values.md). Mordechai's Shatter Shock (row
  226803) has the row on its caster, the boss itself.

  Only the spells of `@spells` run. The other rows of the type are creature spells of raids and events.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.SupportEffects

  @effect_vector_slide 0x8E
  @effect_forced_move 0x03
  # Spell4Base: the hole of Portable Black Hole, every tier (88034, 88143 to 88150).
  @spells [63_072]

  # CCStates with flag 0x40.
  @held [2, 7, 12, 26]

  @near 1.0
  @arrived 0.1

  @type position :: {number(), number(), number()}

  @doc "Is this Spell4Effects row a slide that runs here?"
  @spec runs?(map()) :: boolean()
  def runs?(%{effectType: @effect_vector_slide, spellId: id}),
    do: match?({:ok, %{base_spell_id: base}} when base in @spells, Store.get(:spells, id))

  def runs?(_effect), do: false

  @doc "The speed (m/s) at which `spell4` draws the units it takes to its primary target, or nil."
  @spec pull_speed(map()) :: float() | nil
  def pull_speed(spell4) do
    if Map.get(spell4, :base_spell_id) in @spells do
      Enum.find_value(Store.get_spell4_effects(spell4.id), fn row ->
        if runs?(row) and Map.get(row, :dataBits00, 0) == 0 and Map.get(row, :dataBits02, 0) == 1,
          do: SupportEffects.bits_to_float(Map.get(row, :dataBits01, 0))
      end)
    end
  end

  @doc "May a slide move this creature? A player's own client moves the player."
  @spec moves?(map()) :: boolean()
  def moves?(unit) do
    immune = Map.get(unit, :effect_immunities) || []

    Map.get(unit, :type) == :creature and Map.get(unit, :alive?, true) and
      Map.get(unit, :entity_type) != 5 and
      not Map.get(unit, :cc_immune?, false) and (Map.get(unit, :interrupt_armor) || 0) >= 0 and
      not Enum.any?([@effect_vector_slide, @effect_forced_move], &(&1 in immune)) and
      not Enum.any?(Map.get(unit, :cc_states) || [], &(&1 in @held))
  end

  @doc "Where a unit at `from` is after sliding to `anchor` at `speed` m/s for `ms`, or nil when it stays."
  @spec drift(position(), position(), number(), pos_integer()) :: position() | nil
  def drift({x, y, z}, {ax, ay, az}, speed, ms) do
    distance = :math.sqrt((ax - x) ** 2 + (az - z) ** 2)
    left = after_slide(distance, speed, ms / 1000)

    if distance - left >= @arrived do
      share = (distance - left) / distance
      {x + (ax - x) * share, y + (ay - y) * share, z + (az - z) * share}
    end
  end

  # The distance left: at `speed` down to 1 m, then at speed x distance^2, whose path is d / (1 + speed x d x t).
  defp after_slide(distance, speed, seconds) when distance > @near do
    to_near = (distance - @near) / speed

    if seconds <= to_near,
      do: distance - speed * seconds,
      else: after_slide(@near, speed, seconds - to_near)
  end

  defp after_slide(distance, speed, seconds),
    do: max(distance / (1 + speed * distance * seconds), min(distance, @arrived))
end
