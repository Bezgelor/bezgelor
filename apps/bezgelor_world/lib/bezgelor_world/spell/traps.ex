defmodule BezgelorWorld.Spell.Traps do
  @moduledoc """
  SummonTrap (Spell4Effects type 0x6A): a unit that waits where the spell put it and casts a spell
  when a unit that spell is for (a foe, or an ally) comes near. NexusForever has the type and no
  handler.

  ## Evidence

  The 64 rows all aim at the primary target (targetFlags 2) and read, by the values they share:

    * `dataBits00`: the trap's Creature2 (Tether Mine's 26850 "Stealth Proximity Mine", display
      `PRP_TetherOff_000_BLU.m3`; the Medic's and Engineer's stations, the Esper's Mirage);
    * `dataBits01`: the spell it casts (Tether Mine's 38861 "Stalker - Tether Mine - CC": CCStateSet
      Tether, 7.5 s, on one unit within 5 m by its AoE constraints, `Spell.AoeTargets`);
    * `dataBits02`: 0, 500, 1000 or 2000 (a delay before it is armed, ms);
    * `dataBits04`: a float, 1 to 5.2 m (Tether Mine 5.2: the reach it notices a unit at);
    * `dataBits05`: a Prerequisite the unit that sets it off must meet (58 of the 64 rows). Tether
      Mine's 29445 is OtherPrerequisite (11) on 29442, 29443 and 29444, each "not InTargetGroup"
      (44, NotEqual) of TargetGroups 9019-9024, 10493 and 8414: the Esper's phantoms, geists,
      figments and companions, the Stalker's clones. A class pet doesn't set the mine off. The
      healing traps' (the Medic's 40653, the Esper's Mirage 40682) name allies' conditions;
    * `durationTime`: how long it stays (Tether Mine 30 s; 15 s to 120 s, one 9,999,999).

  Read and not used: `dataBits03` (1 in 19 rows: the Engineer's Personal Defense Unit, the
  Medic's Rejuvenator), `dataBits06` (1 in 47 rows: the healing and pickup traps, the quest
  traps; not Tether Mine's), `dataBits07` (1 in 10: the Rejuvenator, a Pell trap), `dataBits08`
  (1 in 1). They look like flags; none is set on Tether Mine, and no client code was found that
  reads them (the client has no SummonTrap handler). Tether's own AoE constraints (108) have
  `targetSelection` 1, the value of 457 of the 690 rows, read as the nearest (`Spell.AoeTargets`);
  its base names no AoE TargetGroup (`targetGroupIdAoeGroup` 0).

  The tooltip of Tether Mine 38860 (Spell4 localizedTextIdActionBarTooltip 311984): "Deploy a mine,
  lasting 30s, at the targeted area. The first foe that walks into the mine will be Tethered."
  Its row lands on the cast's field unit (`Spell.FieldUnit`), the point the player placed.

  ## What the server does

  `actions/4` turns each row into `{:summon_trap, caster_guid, trap}`; `BezgelorWorld.Zone.Traps`
  places the unit, arms it, and when the first unit it waits for comes within the reach, the
  owner casts the trap's spell at that unit, placed at the trap (so the spell's AoE
  constraints are counted from it) and from it (a Tether is anchored on it, `Spell.Tether`); the
  spent trap stays while its spell's effects last. Only a unit meeting `dataBits05` sets it off.

  Whom it waits for (`for`) is whom its spell is for, by the spell's Spell4TargetMechanics flags
  (0x10 foes, 0x8 allies): a unit the owner may hurt, or, for allies, one the owner may heal, the
  owner included. The prerequisite then says which of them:

    * Mirage's 40682: injured (Health below 100%), and in the owner's party (type 106) or holding an
      aura of spell group 700 that the owner put on it, which Mirage's own fluff row does on the caster;
    * Rejuvenator's 40653: the same with group 697, injured or not;
    * the Rupture orb's 37192: injured and under 79337, which only the Esper gets;
    * the Medic's Health Probe's 13867 (60886): injured, in the owner's party or not.

  **Designed** (docs/design/designed-values.md, "Spells: auras and effects"): the owner casts the
  spell (its rows aimed at the caster land on the player: Tether Mine's AMP proc, prerequisite
  37037), the trap is used up by the first unit that sets it off, and `dataBits03` and `dataBits06`
  to `dataBits08` are not read. Rejuvenator's row aims at the primary target, so its field lies where
  the Medic stands and the Medic sets it off at once; its tooltip puts it ahead of the Medic (#2280).

  ## Pickups

  A trap whose spell does nothing but raise a vital (`pickup?/1`: every row a VitalModifier with a
  positive amount) is no trap for a foe but something its owner collects. Two spells do: Make It
  Rain's 41232 (+20 Suit Power; the "Suit Power Spark" of 41247 and 41250 to 41253, "which can be
  picked up to restore 20 Suit Power", text 359341) and the deprecated Medic globes' 43602 (+1
  Actuator). Only the owner sets it off, meeting `dataBits05` as any unit does (the spark's 15239:
  under the AMP, 41220). **Designed**: no source says whether another Stalker with the AMP could
  take a spark; here none can.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AoeTargets, Vital}

  @effect_summon_trap 0x6A
  @effect_vital_modifier 0x01

  @type trap :: %{
          creature_id: non_neg_integer(),
          spell4_id: non_neg_integer(),
          source_spell4_id: non_neg_integer(),
          position: {float(), float(), float()},
          yaw: float(),
          arm_ms: non_neg_integer(),
          radius: float(),
          prerequisite: non_neg_integer(),
          for: :foes | :allies,
          duration_ms: non_neg_integer(),
          pickup: boolean()
        }

  @doc "The SummonTrap effect type."
  @spec type() :: non_neg_integer()
  def type, do: @effect_summon_trap

  @doc """
  The `{:summon_trap, caster_guid, trap}` actions of a SummonTrap `effect` on the targets whose
  flags match its targetFlags: one trap at each such target's position. Pure.
  """
  @spec actions(map(), [map()], map(), map()) :: [{:summon_trap, non_neg_integer(), trap()}]
  def actions(effect, targets, caster, spell4) do
    flags = Map.get(effect, :targetFlags, 0) || 0

    for t <- targets,
        Bitwise.band(t.flags, flags) != 0,
        (Map.get(effect, :dataBits00) || 0) > 0,
        do: {:summon_trap, caster.guid, trap(effect, t.unit, caster, spell4)}
  end

  @doc "The trap a SummonTrap `effect` of `spell4` places at `at` (a Spell.Unit) for `caster`."
  @spec trap(map(), map(), map(), map()) :: trap()
  def trap(effect, at, caster, spell4) do
    %{
      creature_id: Map.get(effect, :dataBits00) || 0,
      spell4_id: Map.get(effect, :dataBits01) || 0,
      source_spell4_id: Map.get(spell4, :id, 0),
      position: at.position,
      yaw: yaw(caster),
      arm_ms: Map.get(effect, :dataBits02) || 0,
      radius: float(Map.get(effect, :dataBits04) || 0),
      # The Prerequisite the unit that sets it off meets.
      prerequisite: Map.get(effect, :dataBits05) || 0,
      for: set_off_by(Map.get(effect, :dataBits01) || 0),
      duration_ms: Map.get(effect, :durationTime) || 0,
      pickup: pickup?(Map.get(effect, :dataBits01) || 0)
    }
  end

  @doc "Does the spell a trap casts only raise vitals, so that the trap is its owner's to pick up?"
  @spec pickup?(non_neg_integer()) :: boolean()
  def pickup?(spell4_id) do
    effects = Store.get_spell4_effects(spell4_id)

    effects != [] and
      Enum.all?(effects, fn e ->
        Map.get(e, :effectType) == @effect_vital_modifier and
          Vital.signed(Map.get(e, :dataBits01)) > 0
      end)
  end

  # Whom the trap's spell is for: its base's Spell4TargetMechanics flags, 0x8 allies without 0x10 foes. Any
  # other (Tether Mine's and the quest traps' 0x10, a spell on its own caster) waits for a foe, as before.
  defp set_off_by(spell4_id) do
    with {:ok, spell4} <- Store.get(:spells, spell4_id),
         :allies <- AoeTargets.mechanic_disposition(spell4) do
      :allies
    else
      _ -> :foes
    end
  end

  # dataBits are u32 holding a float's bits.
  defp float(bits) do
    <<f::little-float-32>> = <<bits::little-unsigned-32>>
    f
  end

  defp yaw(%{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  defp yaw(_), do: 0.0
end
