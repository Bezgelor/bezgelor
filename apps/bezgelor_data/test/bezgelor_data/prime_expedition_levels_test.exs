defmodule BezgelorData.PrimeExpeditionLevelsTest do
  @moduledoc """
  GitHub #2715: Evil from the Ether's Prime runs spawned its level 23 creatures. An instance whose
  world has a Prime map (a MatchingGameMap whose MatchingGameType is level 50 only) needs its
  veteran creature level, or `Zone.InstanceHooks` falls back to the normal one.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Instances, Store}

  defp level_50_only?(map_id) do
    with {:ok, map} <- Store.get_matching_game_map(map_id),
         {:ok, type} <- Store.get_matching_game_type(Map.get(map, :matchingGameTypeId)) do
      Map.get(type, :minLevel) == 50 and Map.get(type, :maxLevel) == 50
    else
      _ -> false
    end
  end

  test "every expedition with a Prime map has a level 50 veteran" do
    missing =
      for doc <- Instances.all(),
          doc["kind"] == "expedition",
          Enum.any?(doc["matching_game_map_ids"] || [], &level_50_only?/1),
          get_in(doc, ["level", "veteran_creature_level"]) != 50,
          do: doc["slug"]

    assert missing == []
  end

  test "Evil from the Ether's and Outpost M-13's Prime maps are level 50" do
    assert Enum.all?([106, 130, 80, 116], &level_50_only?/1)
    assert get_in(Instances.get("evil-from-the-ether"), ["level", "veteran_creature_level"]) == 50
    assert get_in(Instances.get("outpost-m-13"), ["level", "veteran_creature_level"]) == 50
  end
end
