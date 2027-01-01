defmodule BezgelorWorld.Spell.Distraction do
  @moduledoc """
  The Scientist's Holographic Distraction (Spell4Base 46819: Spell4 69724, 69725, 69726): a hologram of the
  Scientist stands at the placed point for 30 s, and the foes round it notice less.

  ## Evidence

    * **The ability** is ground-targeted (Spell4TargetMechanics 10) and its tiers have one row, a Fluff. Nothing in
      the tables names what it puts in the world: that was the retail server's own code.
    * **The text** (566555): "Dazzles the target with holographic imagery, reducing enemy awareness within a 5m
      radius of the hologram."
    * **The aura** "Holographic Distraction - Aura - Tier 1/2/3" (Spell4Base 47891) has the time, 30 s, and the reach,
      in its telegraph: 5, 10 and 15 m. Its row casts 69674 on whoever is alive, out of combat and no player
      (prerequisite 30697).
    * **The debuff** 69674, "Reduces the target's awareness of enemies.", is a Fluff for 30 s. No table says by how
      much.
    * **The units** are Creature2 61413, the projector, and 61414, "Mimic Hologram", whose model is the InvisibleMan
      every copy of a player has (`BezgelorWorld.Zone.Pets.mimic/2`).

  ## What the server does

  `actions/3` puts both units at the point (`BezgelorWorld.Zone.Summons`); the hologram's record has `distracts`, its
  reach, and `BezgelorWorld.Zone.Distraction` casts the debuff on the foes in it. A creature under the debuff starts
  a fight at `awareness/1` of its range (`BezgelorWorld.Zone.CreatureCombat`). Nothing else of it changes.

  **Designed** (docs/design/designed-values.md, "Paths"): half the range.
  """

  alias BezgelorData.Store

  @base 46_819
  @aura_base 47_891
  @debuff 69_674
  @projector 61_413
  @hologram 61_414
  @awareness 0.5

  @doc "The Spell4 that lessens a creature's awareness."
  @spec debuff() :: pos_integer()
  def debuff, do: @debuff

  @doc "The share of its notice range a creature under the debuff keeps (designed)."
  @spec lessened() :: float()
  def lessened, do: @awareness

  @doc "The `{:summon_creature, guid, summon}` actions of `unit`'s cast of `spell4`: none for any other spell. Pure."
  @spec actions(map(), map(), map()) :: [{:summon_creature, non_neg_integer(), map()}]
  def actions(unit, %{base_spell_id: @base} = spell4, %{ground_position: {_, _, _} = point}) do
    with {:ok, %{duration: ms} = aura} when is_integer(ms) and ms > 0 <- Store.get_spell4_for_tier(@aura_base, spell4.tier_index),
         [%{param00: radius} | _] when is_number(radius) and radius > 0 <- Store.get_spell4_telegraphs(aura.id) do
      summon = %{
        creature_id: @projector,
        source_spell4_id: spell4.id,
        count: 1,
        position: point,
        yaw: yaw(unit),
        angle: 0.0,
        min_distance: 0.0,
        max_distance: 0.0,
        duration_ms: ms
      }

      hologram = Map.merge(summon, %{creature_id: @hologram, distracts: radius / 1})
      [{:summon_creature, unit.guid, summon}, {:summon_creature, unit.guid, hologram}]
    else
      _ -> []
    end
  end

  def actions(_unit, _spell4, _cast), do: []

  @doc "The share of its notice range a creature has under its `auras` (`%{id => aura}`): 1.0 without the debuff."
  @spec awareness(map() | nil) :: float()
  def awareness(auras) when is_map(auras) and map_size(auras) > 0 do
    Enum.reduce(auras, 1.0, fn
      {_id, %{awareness: share}}, least -> min(share, least)
      _aura, least -> least
    end)
  end

  def awareness(_auras), do: 1.0

  defp yaw(%{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  defp yaw(_unit), do: 0.0
end
