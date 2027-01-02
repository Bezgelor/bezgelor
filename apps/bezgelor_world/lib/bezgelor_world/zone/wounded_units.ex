defmodule BezgelorWorld.Zone.WoundedUnits do
  @moduledoc """
  Units that are there to be healed. A unit whose own activate spell (Creature2
  `spell4IdActivate00-03`) needs its target below a share of its health (Spell4
  `targetBeginInnateRequirement` 1, Health, with eval 8, "below N%") cannot be used at full
  health: the client checks the requirement before it sends ClientActivateUnitCast and shows
  "Target requirements not met" (Spell4CastResult 0x62) itself, so the server never hears of the
  press. A Healing Hand (6575, production report 1008): the medkit 34519 needs each Injured
  Radiant Guard (30616, 30617, 30619, 30621) below 100% health, and the guards stood at full.

  Such a unit spawns, respawns and comes home from an evade at its wounded health: the health it
  was captured with, or the share the captured Wounded Exile Soldiers of "Helping Hand" (4765: 18721,
  56369, 56370) had, 281 of their own 1880, of what the spell names (docs/design/designed-values.md, "Wounded
  quest units"). The Radiant Legionnaires and Messhall Bouncers of Illium and Wilderrun whose
  activate spells carry the same requirement were captured at the full health of their kind and
  keep it.

  Its health rises with every heal, up to its maximum. The spell that heals it is a treatment
  (`treatment?/1`): a channel of 5 s with a Heal every 0.5 s and nothing else, which counts for the player
  when it is through (`Spell.Caster`). `again_ms/0` after its last heal the unit is wounded again for
  the next player (`Creatures.wounded_again/3`).
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.CastMethod

  # Spell4 targetBeginInnateRequirement: Vital 1 is Health.
  @vital_health 1
  # targetBeginInnateRequirementEval 8: below the value, a percent of the maximum (the Repair Bot's
  # repair needs 100, the Warrior finishers 25).
  @eval_below_percent 8
  # The share of its maximum a wounded unit has when no capture says: that of the 18 captured Wounded
  # Exile Soldiers of quest 4765, the other quest with a treatment (stat 0: 281; their own health,
  # Creature2OverrideProperties: 1880).
  @wounded_share 281 / 1880
  # Spell4Effects effectType Heal.
  @effect_heal 0x0A
  # Designed: how long after its last heal a unit is wounded again. Longer than a pulse of the
  # treatment (0.5 s) and than the healed unit stays before its healer (`treated_look_ms/0`).
  @again_ms 4_000
  # Designed: how long the player sees the unit healed before it goes from their view, as a unit
  # with a look of its own for done (`Zone.Instance`, @done_look_ms).
  @treated_look_ms 2_000

  @doc """
  The health a unit of `creature_id` with `max_health` spawns at when it is there to be healed,
  or nil. `spawn_def` is its spawn definition: a captured health (stat 0) wins, and is the wounded
  health of a unit with a treatment.
  """
  @spec health(non_neg_integer() | nil, non_neg_integer() | nil, map()) :: pos_integer() | nil
  def health(creature_id, max_health, spawn_def \\ %{})

  def health(creature_id, max_health, spawn_def)
      when is_integer(creature_id) and is_integer(max_health) and max_health > 0 do
    case captured_health(spawn_def) do
      nil ->
        with percent when is_number(percent) <- threshold(creature_id),
             do: max(trunc(max_health * percent / 100 * @wounded_share), 1)

      health ->
        if health >= 1 and health < max_health and
             Enum.any?(activate_spells(creature_id), &treatment?/1),
           do: trunc(health)
    end
  end

  def health(_creature_id, _max_health, _spawn_def), do: nil

  @doc """
  The health share (percent) a unit of `creature_id` must be below for its own activate spell
  to start, or nil when no activate spell of it asks for one.
  """
  @spec threshold(non_neg_integer()) :: number() | nil
  def threshold(creature_id) do
    creature_id |> activate_spells() |> Enum.find_value(&spell_threshold/1)
  end

  @doc """
  Is `spell4_id` a treatment: a channel whose only effects are Heals? Two activate spells are, the
  Ellevarian Medkit (34519) and the Galerian Bandages (54204).
  """
  @spec treatment?(non_neg_integer()) :: boolean()
  def treatment?(spell4_id) do
    with {:ok, spell4} <- Store.get(:spells, spell4_id),
         :channel <- CastMethod.schedule(spell4, 0).kind,
         [_ | _] = effects <- Store.get_spell4_effects(spell4_id) do
      Enum.all?(effects, &(Map.get(&1, :effectType) == @effect_heal))
    else
      _ -> false
    end
  end

  @doc "How long after its last heal a unit is wounded again (ms)."
  @spec again_ms() :: pos_integer()
  def again_ms, do: @again_ms

  @doc "How long a player sees the unit they treated before it goes from their view (ms)."
  @spec treated_look_ms() :: pos_integer()
  def treated_look_ms, do: @treated_look_ms

  defp activate_spells(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        for key <- [
              :spell4IdActivate00,
              :spell4IdActivate01,
              :spell4IdActivate02,
              :spell4IdActivate03
            ],
            id = Map.get(creature, key),
            is_integer(id) and id > 0,
            do: id

      _ ->
        []
    end
  end

  defp spell_threshold(spell4_id) do
    case Store.get_spell4_casting(spell4_id) do
      %{
        targetBeginInnateRequirement: @vital_health,
        targetBeginInnateRequirementEval: @eval_below_percent,
        targetBeginInnateRequirementValue: value
      }
      when is_number(value) and value > 0 and value <= 100 ->
        value

      _ ->
        nil
    end
  end

  defp captured_health(spawn_def) do
    Enum.find_value(Map.get(spawn_def || %{}, :stat_overrides) || [], fn
      %{stat_id: 0, value: health} -> health
      _ -> nil
    end)
  end

  @doc """
  The health a creature state rests at: its wounded health when it has one, else its maximum.
  """
  @spec rest_health(map()) :: non_neg_integer() | nil
  def rest_health(%{wounded_health: wounded}) when is_integer(wounded), do: wounded
  def rest_health(%{entity: %{max_health: max}}) when is_integer(max), do: max
  def rest_health(%{template: %{max_health: max}}), do: max
  def rest_health(_), do: nil
end
