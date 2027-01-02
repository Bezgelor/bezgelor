defmodule BezgelorWorld.Path.SwatTools do
  @moduledoc """
  What a Soldier SWAT mission's tool counts.

  A SWAT mission (PathSoldierSWAT) counts each target its tool takes effect on, not the target's death: in recordings of
  the game the count goes up as the tool lands and the target lives on ("SWAT: Deep Water Devolver",
  https://www.youtube.com/watch?v=awIx49kWsW0, 0:27, the target dies at 0:52 and adds nothing; "SWAT: Air Superiority",
  https://www.youtube.com/watch?v=k5HiwWX-0eE, 1:32 and 3:18; "SWAT: Emberwood Extinguisher",
  https://www.youtube.com/watch?v=xxmGd8y-ACY). Some tools do no damage at all (the extinguisher 34673), so using them
  counted nothing.

  The tool is `BezgelorData.Paths.soldier_mission/1`'s spell, with the other spells tagged with the mission and every spell
  these lead to (`BezgelorWorld.Spell.EffectCoverage.closure/1`: proxies, procs): the extinguisher's cone only casts 34716
  at each plant in it, and the Lightning Shield (51752) answers an attacker with 51753. A Proxy or Proc row is no effect on
  the unit: the spell it casts counts as that one lands. Nor is a Summon (the decoy of 1521). A spell of Fluff rows alone
  (58413 of Twister, 41660 of the Pulp-Gulp Blaster) comes with the hit of a spell that does damage, also when the target
  deflects that one, so it does not count beside one.

  Left out: 2424, which a spell of its own adds to (effect 119, PathMissionIncrement): what its tool takes hold of counts by
  that rule (`BezgelorData.Paths.counted_by_tool/0`). A mission without a tool spell in `path_mission_targets.json` (3085
  among them) counts kills only. "SWAT: Stimulus Pack-Age!" (3256) names no target and counts the uses of its tool
  (`BezgelorWorld.Path.Missions.driver/1`).
  Where: docs/design/designed-values.md, "A SWAT mission counts what its tool hits".
  """

  alias BezgelorData.{Paths, Store}
  alias BezgelorWorld.Spell.EffectCoverage

  @swat "SWAT"
  @effect_proxy 0x1A
  @effect_proc 0x0E
  @effect_summon 0x15
  @effect_fluff 0x11
  @damage_effects [0x08, 0x0C, 0x05]
  @effect_path_mission_increment 0x77

  @doc "The SWAT missions this Spell4 counts for when it takes effect on one of their targets."
  @spec missions(non_neg_integer()) :: [non_neg_integer()]
  def missions(spell4_id), do: Map.get(by_spell(), spell4_id, [])

  @doc "Is this effect row (Spell4Effects) one that takes effect on the unit it reaches itself?"
  @spec lands?(map()) :: boolean()
  def lands?(row),
    do: Map.get(row, :effectType) not in [@effect_proxy, @effect_proc, @effect_summon]

  defp by_spell do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        links = build()
        # (static data not loaded yet: an empty answer is not kept)
        if links != %{}, do: :persistent_term.put(__MODULE__, links)
        links

      links ->
        links
    end
  end

  defp build do
    for %{pathMissionTypeEnum: 7, id: id} <- Store.list(:path_missions),
        %{type_name: @swat, spell: tool} = mission when is_integer(tool) <- [
          Paths.soldier_mission(id)
        ],
        tagged = [tool | mission.other_spells || []],
        not Enum.any?(tagged, &increments?/1),
        spell <- tagged |> EffectCoverage.closure() |> counting(),
        reduce: %{} do
      links -> Map.update(links, spell, [id], &Enum.uniq([id | &1]))
    end
  end

  defp counting(spells) do
    if Enum.any?(spells, &rows?(&1, @damage_effects)),
      do: Enum.reject(spells, &only_fluff?/1),
      else: spells
  end

  defp increments?(spell4_id), do: rows?(spell4_id, [@effect_path_mission_increment])

  defp rows?(spell4_id, types), do: Enum.any?(types(spell4_id), &(&1 in types))
  defp only_fluff?(spell4_id), do: Enum.uniq(types(spell4_id)) == [@effect_fluff]

  defp types(spell4_id),
    do: for(row <- Store.get_spell4_effects(spell4_id), do: Map.get(row, :effectType))
end
