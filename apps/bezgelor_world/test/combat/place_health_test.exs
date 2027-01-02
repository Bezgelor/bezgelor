defmodule BezgelorWorld.Combat.PlaceHealthTest do
  @moduledoc """
  The health value of every dungeon, adventure, expedition and raid (`BezgelorWorld.Script.PlaceHealth`, `place_health.json`;
  "One health value for each place" in docs/design/designed-values.md): each is the original health, and a lower one lowers
  that place alone and leaves its damage as it is.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Script.{Context, EncounterSpec, HeldHazards, PlaceHealth}

  # The documents alone.
  @document %{}

  test "every dungeon, adventure, expedition and raid has its value, and every value is the original health" do
    worlds = for doc <- BezgelorData.Instances.all(), doc["kind"] in ~w(dungeon adventure expedition raid), doc["encounters"] not in [nil, []], do: doc["world_id"]
    assert Enum.sort(Map.keys(PlaceHealth.all())) == Enum.sort(worlds)
    for {world, value} <- PlaceHealth.all(), do: assert(value == %{"normal" => 1.0, "veteran" => 1.0}, "#{world}")
    assert specs(PlaceHealth.all()) == specs(@document)
  end

  test "a lower value lowers the health its place sets at that difficulty, and nothing else" do
    whole = specs(@document)

    for {world, value} <- [{1333, %{"normal" => 0.45, "veteran" => 1.0}}, {3173, %{"normal" => 1.0, "veteran" => 0.5}}, {3032, %{"normal" => 0.1, "veteran" => 0.1}}] do
      now = specs(%{world => value})
      assert length(now) == length(whole)
      assert Enum.any?(now, &(world(&1) == world))

      for {{source, spec}, {source, full}} <- Enum.zip(now, whole), difficulty <- ["normal", "veteran"] do
        share = if world({source, spec}) == world, do: value[difficulty], else: 1.0
        {was, is} = {full.tuning[difficulty][:health], spec.tuning[difficulty][:health]}
        assert is == (was && PlaceHealth.scaled(was, share)), "#{source} #{difficulty}: #{inspect(was)} to #{inspect(is)}"
        assert %{spec | tuning: nil} == %{full | tuning: nil}
        assert spec.tuning[difficulty][:damage_scale] == full.tuning[difficulty][:damage_scale]
      end
    end
  end

  test "a share of a health is whole and never nothing" do
    assert PlaceHealth.scaled(14_400_014, 1.0) == 14_400_014
    assert PlaceHealth.scaled(14_400_014, 0.45) == 6_480_006
    assert PlaceHealth.scaled(1, 0.1) == 1
  end

  test "a helper a script brings gets the health it is given in a place at the original health, and in a world without a value" do
    for world <- [1333, 51], do: assert(PlaceHealth.of(%Context{world_id: world, zone: {world, 1}}, 630_000) == 630_000)
  end

  defp specs(health), do: EncounterSpec.load_instance_encounters(HeldHazards.all(), health)

  defp world({source, _spec}) do
    file = source |> String.split("#") |> hd()
    Enum.find_value(BezgelorData.Instances.all(), &if((BezgelorData.Instances.source_file(&1["slug"]) || "#{&1["slug"]}.json") == file, do: &1["world_id"]))
  end
end
