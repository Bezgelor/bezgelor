defmodule BezgelorWorld.Spell.UnitEffects do
  @moduledoc """
  Effects that change the state of the unit a spell lands on, run by
  `BezgelorWorld.Spell.Caster` on each selected creature: SetBusy (0x6B) and
  DespawnUnit (0x61). NexusForever has no handler for either (`SetBusy` there is
  a public event objective's flag, unrelated); both are designed from the data.

  ## Evidence

  Every creature activate spell (Creature2 `spell4IdActivate00..03`) that carries
  one of them carries them on the unit that was used (`targetFlags` 2), next to
  its Activate row:

    * Imprisoned Survivor 14124 (the Rescue Exile Prisoners objective of Q3668):
      spell 46773 = Activate, SetBusy (`dataBits00` 1), QuestAdvanceObjective.
    * Infected Alchemist 45535 / 45537 (Q4523, Q5101): spell 49908 = Activate,
      SetBusy (`dataBits00` 1), DespawnUnit (`delayTime` 900 ms).

  The 571 SetBusy rows: 306 have `dataBits00` 1 and no duration (busy until
  something clears it), 9 `dataBits00` 1 with a `durationTime` of 10 s, 68 have
  no `dataBits00` at all (the same row with the value 0: not busy), the rest
  differ only in `flags`. Of the 855 DespawnUnit rows 396 are on the primary
  target (2), 267 on the caster (1: a summoned helper leaving), 48 on 4; most have
  no data at all, a `delayTime` (900 ms: the unit's leaving animation) or a
  `dataBits00` of 1. The client's SpellEffectType table names both
  (`Spell.CodeEnumSpellEffectType`); the client code that reads the rows has not
  been decompiled, so the meaning below is the reading the data and the quest
  text agree on ("Rescue" a prisoner: it is freed, walks off and leaves), not a
  capture. **Designed where the data is silent** (marked below).

  ## What the server does

    * **SetBusy.** `dataBits00` 1 marks the creature busy with the player whose spell it is,
      0 clears it. A player outside their group cannot activate a busy creature (`Zone.Instance`
      refuses the press), so two strangers cannot free the same prisoner at once. The player who set
      it is not held back, because what they may use the unit for again is the business of their
      own used-unit records (a unit used up for one player stays usable by the others, and the
      mark must not make it global), and neither is their group: the cages of Predators and Prey
      are busy for 33 s and each member has to open four (#1425). A unit that counts for a running
      public event objective makes the group wait too, since that count is shared by all. The mark
      ends with the row's `durationTime` when it has one. **Designed:** otherwise after `default_busy_ms/0` (5 s: the
      unit's reaction to being used, as long as the leaving animation of the Alchemist, and far
      shorter than a respawn), and always at its next incarnation. The mark itself sends the client
      nothing; a press it refuses is answered with CastResult 0x64 ("Can't do that to this
      target"). The client takes the prompt from a unit when it is
      sent ServerUnitInUse; that retail sent it with every SetBusy is open (the tanks of
      "Heavy Armor" get it from their script, `Scripts.SabotagedTanks`).
    * **DespawnUnit.** The creature leaves: ServerEntityDestroy to its viewers and
      out of every view, for `delayTime` ms after the cast (the leaving
      animation). It comes back when its spawn's respawn period has passed, as a
      new incarnation, so the activation used-unit records (keyed by incarnation,
      `Zone.Instance.unit_key/3`) treat it as a new unit; a spawn with no
      respawn (a script's) is removed for good. A creature that is already dead
      is left alone. **Designed:** the respawn period is the one a killed unit of
      its rank has (`Zone.Respawn`), since the data has no timer.

  The caster actions are `{:set_busy, guid, busy?, duration_ms}` and
  `{:despawn_unit, guid, delay_ms}`; the zone applies them
  (`Zone.Instance.apply_state_action/3`). Only creatures are targets: a player
  is never busy-marked or despawned by these.
  """

  @effect_despawn_unit 0x61
  @effect_set_busy 0x6B

  @default_busy_ms 5_000

  @doc "How long a SetBusy row without a duration holds (designed, see the moduledoc)."
  @spec default_busy_ms() :: pos_integer()
  def default_busy_ms, do: @default_busy_ms

  @doc "Effect types handled here."
  @spec types() :: [non_neg_integer()]
  def types, do: [@effect_despawn_unit, @effect_set_busy]

  @doc """
  The caster actions of `effect` on the targets whose flags match it
  (`flags`, the row's targetFlags). Pure.
  """
  @spec actions(map(), [map()]) :: list()
  def actions(effect, targets) do
    flags = Map.get(effect, :targetFlags, 0)

    for t <- targets,
        Bitwise.band(t.flags, flags) != 0 and Map.get(t.unit, :type) == :creature,
        do: action(Map.get(effect, :effectType, 0), effect, t.unit.guid)
  end

  defp action(@effect_set_busy, effect, guid),
    do: {:set_busy, guid, Map.get(effect, :dataBits00, 0) == 1, Map.get(effect, :durationTime, 0) || 0}

  defp action(@effect_despawn_unit, effect, guid),
    do: {:despawn_unit, guid, Map.get(effect, :delayTime, 0) || 0}
end
