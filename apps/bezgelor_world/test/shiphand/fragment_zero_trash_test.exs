defmodule BezgelorWorld.Shiphand.FragmentZeroTrashTest do
  @moduledoc """
  They Came from Fragment Zero!: each Skeech casts what the archived pages list for it at its own level. The K-486 "Striker"
  (level 6) had the page of the X-825 "Exploder", a level 50 creature of the veteran mission alone, and with it Volatile Death
  (Spell4 79027): 25,000 damage, whatever the level of who stands in it.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Script.EncounterSpec

  @right_hook 55_844
  @frenzy 38_918
  @konk 54_595
  @volatile_death 79_027

  defp kit(creature_id) do
    [spec] =
      for {"fragment-zero.json#" <> _, spec} <- EncounterSpec.load_instance_encounters(),
          spec.creature_id == creature_id,
          do: spec

    spec
  end

  defp casts(creature_id), do: creature_id |> kit() |> Map.fetch!(:abilities) |> Enum.map(& &1.spell4_id)

  test "the Striker casts Right Hook at level 6 and Frenzy on veteran, not the Exploder's attacks" do
    assert casts(68_883) == [@right_hook]
    assert casts(69_687) == [@frenzy]
  end

  test "the Fighter, the Berserker and the Trapper cast Right Hook at level 6 and Frenzy on veteran" do
    for {normal, veteran} <- [{67_518, 69_630}, {67_519, 69_631}, {68_000, 69_682}] do
      assert casts(normal) == [@right_hook]
      assert casts(veteran) == [@frenzy]
    end
  end

  test "the Exploder of the veteran mission blows itself up once it is nearly beaten, not before" do
    spec = kit(69_794)
    assert spec.difficulty == "veteran"
    assert Enum.map(spec.phases, &{&1.id, &1.health_below}) == [{1, 100.0}, {2, 25.0}]

    assert Map.new(spec.abilities, &{&1.spell4_id, &1.phases}) ==
             %{@konk => [1], @frenzy => [1], @volatile_death => [2]}
  end

  test "no Skeech or Xenobite of the normal mission casts a spell with a fixed damage that takes a level 6 player's whole life" do
    # dataBits01 of a Damage row: what it deals beside the parts that go with the caster's strength (a row without it: 0).
    for {"fragment-zero.json#" <> id, %{difficulty: "normal"} = spec} <- EncounterSpec.load_instance_encounters(),
        a <- spec.abilities,
        is_integer(a.spell4_id),
        %{effectType: 0x08} = row <- Store.get_spell4_effects(a.spell4_id) do
      fixed = Map.get(row, :dataBits01) || 0
      assert fixed < 1_000, "#{id}: #{a.name} (#{a.spell4_id}) deals #{fixed}"
    end
  end
end
