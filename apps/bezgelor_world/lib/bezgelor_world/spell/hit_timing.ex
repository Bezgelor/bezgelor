defmodule BezgelorWorld.Spell.HitTiming do
  @moduledoc """
  When the client shows a hit, so the server lands it then: the client's own delay for the
  results it times (0x1405d77a0).

  On ServerSpellGo the client shows a Damage, Heal, DistanceDependentDamage, DistributedDamage,
  HealShields or DamageShields result after a delay (the EffectInfo DelayTime, in which we send how
  much later than the Go the row is due, `Spell.Caster` `target_infos/5`, plus its own part):

    * a Spell4Effects row with flags 0x1 waits for the spell's first missile
      (`BezgelorWorld.Spell.Missile`), and, when that missile has a `modelEventIdDelayedBy`, for
      that event of the caster's animation too (0x140542e70);
    * any other row waits for the caster's animation to reach its Hit (ModelEvent 2, 0x1405d77a0
      -> the caster's model, vtable +0x1b0 = 0x1402f6fd0): a creature's swing shows its number
      when the blow connects, not when it starts.

  The animation is the spell's primary caster sequence (`Store.spell_sequence/2`: the visual
  group's `visualEffectIdPrimaryCaster`, swapped by ModelSequenceByWeapon for the caster's
  weapon), played by the caster's model: a creature's Creature2DisplayInfo, a player's Race model
  (male or female). The event times come from the models (`ModelEvents.json`,
  `tools/tbl_extractor/model_events.py`). A caster without a model there, a spell without an
  animation, or an animation without the event, has no delay, as in the client.

  A player's weapon is the class's (Warrior greatsword, Engineer heavy gun, Esper psyblade,
  Medic resonators, Stalker claws, Spellslinger pistols; the client reads the equipped weapon's
  Item2Type, 0x1401e0b40, and each class has one weapon type). The client also swaps the
  sequence for swimming, hovering, flying and seats (ModelSequenceByMode, BySeatPosture); those
  are not modelled. See docs/research/2026-10-22-hit-timing.md.

  Periodic rows are auras and keep their own ticks.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Missile

  @flag_missile 0x1
  @hit_event 2

  # Class -> ModelSequenceByWeapon index of its weapon's Item2Type (0x1401e0b40): Warrior
  # Greatsword (51) 2, Engineer Heavy Gun (204) 10, Esper Psyblade (46) 9, Medic Resonators (79)
  # 7, Stalker Claws (48) 6, Spellslinger Pistols (45) 5.
  @class_weapons %{1 => 2, 2 => 10, 3 => 9, 4 => 7, 5 => 6, 7 => 5}

  @typedoc "How the client times a row's hits: by a missile, an animation event, or both."
  @type t :: %{missile: map() | nil, animation_ms: non_neg_integer()}

  @doc """
  How the client times `effect`'s hits for this caster, or `nil` when it shows them at once:
  `%{missile: missile | nil, animation_ms: ms}`.
  """
  @spec timing(map(), map(), map()) :: t() | nil
  def timing(effect, spell4, caster_unit) do
    cond do
      Map.get(effect, :effectType) not in Missile.timed_types() or
          (Map.get(effect, :tickTime, 0) || 0) != 0 ->
        nil

      Bitwise.band(Map.get(effect, :flags, 0) || 0, @flag_missile) != 0 ->
        effect |> Missile.timing(spell4) |> served_by(spell4, caster_unit) |> missile_timing(spell4, caster_unit)

      true ->
        case animation_ms(spell4, caster_unit, @hit_event) do
          0 -> nil
          ms -> %{missile: nil, animation_ms: ms}
        end
    end
  end

  @doc """
  When the spell a Proxy row casts goes off: `%{missile: missile, animation_ms: ms}` for a row with flags 0x1 of a
  spell with a first client missile (as the missile arrives), nil for any other (with the Go). A row that ticks is an
  aura's and keeps its ticks. Only the client's rule for Damage and Heal rows is read (`timing/3`); that the server
  took the same flag of a Proxy row the same way is a conclusion from recordings
  (docs/research/2026-12-24-missile-proxies.md). The speed is Spell4 missileSpeed where that is higher than
  the client missile's speedMps.
  """
  @spec proxy_timing(map(), map(), map()) :: t() | nil
  def proxy_timing(effect, spell4, caster_unit) do
    if Bitwise.band(Map.get(effect, :flags, 0) || 0, @flag_missile) != 0 and
         (Map.get(effect, :tickTime, 0) || 0) == 0,
       do: spell4 |> Map.get(:id, 0) |> proxy_missile() |> missile_timing(spell4, caster_unit)
  end

  # The spell's timing missile at Spell4 missileSpeed where that is higher than its own speed. Unsteady Miasma (41484:
  # 120 against 30) starts on the preview after 0.13 s, its missile half way. A missile without a speed keeps none.
  defp proxy_missile(spell4_id) do
    with %{speedMps: speed} = missile when is_number(speed) and speed > 0 <- Store.spell4_timing_missile(spell4_id),
         {:ok, %{missileSpeed: faster}} when is_number(faster) and faster > speed <-
           Store.get(:spell4_missiles, spell4_id) do
      %{missile | speedMps: faster}
    else
      %{} = missile -> missile
      nil -> nil
      _ -> Store.spell4_timing_missile(spell4_id)
    end
  end

  # A rocket of the vehicle its caster sits in (`Missile.vehicle_speed/2`).
  defp served_by(nil, _spell4, _caster_unit), do: nil

  defp served_by(missile, spell4, caster_unit) do
    case Missile.vehicle_speed(caster_unit, Map.get(spell4, :id, 0)) do
      nil -> missile
      speed -> Map.merge(missile, %{speedMps: speed, homing: true})
    end
  end

  defp missile_timing(nil, _spell4, _caster_unit), do: nil

  defp missile_timing(missile, spell4, caster_unit) do
    event = Map.get(missile, :modelEventIdDelayedBy, 0) || 0
    ms = if event > 0, do: animation_ms(spell4, caster_unit, event), else: 0
    %{missile: missile, animation_ms: ms}
  end

  @doc """
  How long after the Go a hit timed by `timing` (`timing/3`) lands on a unit at `to`, cast from
  `from` (ms).
  """
  @spec impact_ms(t(), {number(), number(), number()}, {number(), number(), number()}) ::
          non_neg_integer()
  def impact_ms(%{missile: nil, animation_ms: ms}, _from, _to), do: ms

  def impact_ms(%{missile: missile, animation_ms: ms}, from, to),
    do: Missile.impact_ms(missile, from, to) + ms

  @doc """
  How long into its animation for `spell4` the caster's model reaches ModelEvent `event` (ms; 0
  when the caster, the spell or the animation has none).
  """
  @spec animation_ms(map(), map(), pos_integer()) :: non_neg_integer()
  def animation_ms(spell4, caster_unit, event \\ @hit_event) do
    case caster_model(caster_unit) do
      {model, weapon} ->
        Store.model_event_ms(model, Store.spell_sequence(Map.get(spell4, :id, 0), weapon), event)

      nil ->
        0
    end
  end

  @doc """
  The model a unit shows and the ModelSequenceByWeapon index of its weapon: a creature's
  Creature2DisplayInfo model and the weapon its Creature2 row gives it (`Store.held_weapon/1`), a player's
  Race model and class weapon. A pet that wears its owner's look (`mimic`, the Stalker's Clone) has its owner's model
  and weapon. `nil` when unknown.
  """
  @spec caster_model(map()) :: {pos_integer(), non_neg_integer()} | nil
  def caster_model(%{type: :player} = unit) do
    case Store.race_model(Map.get(unit, :race), Map.get(unit, :sex)) do
      nil -> nil
      model -> {model, Map.get(@class_weapons, Map.get(unit, :class), 0)}
    end
  end

  def caster_model(%{mimic: %{race: _, sex: _, class: _} = owner}),
    do: owner |> Map.take([:race, :sex, :class]) |> Map.put(:type, :player) |> caster_model()

  def caster_model(unit) do
    with {model, _} = shown <- Store.display_model(Map.get(unit, :display_info)) do
      case Store.held_weapon(Map.get(unit, :creature_id)) do
        {_type, weapon} -> {model, weapon}
        nil -> shown
      end
    end
  end
end
