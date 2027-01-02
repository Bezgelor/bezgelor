defmodule BezgelorWorld.Progress.DistrictCleanerTest do
  @moduledoc """
  "District Cleaner" (achievement 2804, Exile): "You burned the Ravenous Corpses left behind by the hostile Mordesh that
  assaulted District Falls", 15 uses of TargetGroup 6169. Its two corpses stood nowhere (GitHub #4424).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{AchievementTypes, Store}
  alias BezgelorWorld.Progress.{Engine, Targets}
  alias BezgelorWorld.Zone.Creatures

  @achievement 2804
  @corpses [44_924, 44_925]
  @district_falls 1805

  defp corpses do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)
    Enum.filter(defs, &(&1.creature_id in @corpses))
  end

  test "as many corpses as the achievement asks for lie in District Falls, apart from each other" do
    {:ok, achievement} = Store.get(:achievements, @achievement)
    corpses = corpses()

    assert length(corpses) >= achievement.value
    assert Enum.uniq(Enum.map(corpses, & &1.creature_id)) |> Enum.sort() == @corpses
    assert Enum.all?(corpses, &(&1.area_id == @district_falls and &1.faction1 == 219 and &1.respawn_time_ms > 0))

    places = Enum.map(corpses, fn %{position: [x, _y, z]} -> {x, z} end)

    for {{ax, az}, i} <- Enum.with_index(places), {bx, bz} <- Enum.drop(places, i + 1),
        do: assert(:math.sqrt((ax - bx) ** 2 + (az - bz) ** 2) > 5.0)
  end

  test "the use of each of them counts for it" do
    {:ok, achievement} = Store.get(:achievements, @achievement)
    assert %{kind: :use_group} = AchievementTypes.info(achievement.achievementTypeId)

    for %{creature_id: creature} <- corpses() do
      assert achievement.objectId in Targets.groups(creature)
      assert {:use_group, achievement.objectId, 0, 1} in Engine.probes({:activate, creature, 0, :cast})

      # Its activate spell has the Activate effect (7), which counts the use, and the corpse goes (DespawnUnit).
      {:ok, full} = Store.get_creature_full(creature)
      effects = for effect <- Store.get_spell4_effects(full.spell4IdActivate00), do: effect.effectType
      assert 0x07 in effects and 0x61 in effects
    end
  end
end
