defmodule BezgelorWorld.Spell.SettlerCampfire do
  @moduledoc """
  SettlerCampfire (Spell4Effects type 0x69): the Settler's Campfire path ability puts its fire in
  the world. NexusForever has the type and no handler; the client has no code for it (the fire
  comes to it as any other creature, ServerEntityCreate).

  ## Evidence

    * **The rows.** Only the three tiers of "Settler's Campfire - Base" (Spell4Base 18975: Spell4
      32759, 32771, 32772) have the type, one row each: `dataBits00` the tier less one (0, 1, 2),
      `durationTime` 3,600,000 ms (the ability's own cooldown, and the `delayTime` of the
      DespawnUnit row of the "Takin' a Breather" aura 32760 it proxies), `dataBits01` 91 and
      `dataBits02` 1 in all three (not read: no meaning found).
    * **The fire.** No column names the creature. Creature2 28142, 28161 and 28162 are "Settler's
      Campfire - Tier 1/2/3", Simple entities (CreationTypeEnum 10) with a visible display
      (hit radius 1.8, 3 and 8 m), and their activate spells are 32766, 32777 and 32778, tiers
      1, 2 and 3 of "Settler's Campfire - Activate Buff" (Spell4Base 18982, "Back in Action").
      The row's tier picks the creature whose activate spell is the same tier (derived).
    * **Where.** The ability is ground-targeted (Spell4TargetMechanics 11, targetType 4; range
      30 m) and its base names a positional unit (16341, "Beneficial Invis Unit for fields"):
      the player places it, and the cast's field unit (`Spell.FieldUnit`) is that point. The row
      itself is aimed at the caster (`targetFlags` 1).

  ## What the server does

  `actions/4` turns the row into one `{:summon_creature, caster_guid, summon}`
  (`Spell.Summons.t()`): the tier's fire, one, for the row's duration, at the cast's field unit
  when it has one and at the caster otherwise. `Zone.Summons` leaves it its own faction ("Friendly To
  All", 219) and takes it away when the hour is up or the Settler leaves the zone.

  **Designed** (docs/design/designed-values.md, "Spells: auras and effects"): the fire goes at the
  placed point rather than where the row is aimed (the caster).
  """

  alias BezgelorWorld.Spell.{FieldUnit, Summons}

  @effect_settler_campfire 0x69

  # "Settler's Campfire - Tier 1/2/3" by the row's dataBits00 (derived, see the moduledoc).
  @campfires %{0 => 28_142, 1 => 28_161, 2 => 28_162}

  @doc "The SettlerCampfire effect type."
  @spec type() :: non_neg_integer()
  def type, do: @effect_settler_campfire

  @doc "The Creature2 of the campfire of the row's `dataBits00`, or nil."
  @spec creature_id(map()) :: pos_integer() | nil
  def creature_id(effect), do: Map.get(@campfires, Map.get(effect, :dataBits00) || 0)

  @doc """
  The `{:summon_creature, caster_guid, summon}` action of a SettlerCampfire `effect` of `spell4`
  cast by `caster`, with the cast's `targets` (its field unit, when it has one, is where the fire
  goes). Pure.
  """
  @spec actions(map(), [map()], map(), map()) :: [
          {:summon_creature, non_neg_integer(), Summons.t()}
        ]
  def actions(effect, targets, caster, spell4) do
    case creature_id(effect) do
      nil ->
        []

      creature_id ->
        at = Enum.find_value(targets, caster, &if(FieldUnit.field_unit?(&1.unit), do: &1.unit))

        summon =
          effect
          |> Map.merge(%{
            dataBits00: creature_id,
            dataBits02: 1,
            dataBits03: 0,
            dataBits04: 0,
            dataBits05: 0
          })
          |> Summons.summon(at, caster, spell4)

        [{:summon_creature, caster.guid, summon}]
    end
  end
end
