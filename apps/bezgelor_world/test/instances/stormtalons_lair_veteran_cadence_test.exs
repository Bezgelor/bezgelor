defmodule BezgelorWorld.Instances.StormtalonsLairVeteranCadenceTest do
  @moduledoc """
  The bosses of Stormtalon's Lair cast at their own pace on veteran (read from the cast bar of 2015 veteran runs, named in each
  ability's basis), and separately on normal. Checked on the parsed scripts, one per creature row.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Script.EncounterSpec

  setup_all do
    specs =
      for {"stormtalons-lair.json" <> _, spec} <- EncounterSpec.load_instance_encounters(),
          into: %{},
          do: {spec.creature_id, spec}

    {:ok, specs: specs}
  end

  # The abilities of this spell in this phase, each as {first, every}.
  defp cadence(specs, creature_id, spell4_id, phase) do
    for a <- specs[creature_id].abilities,
        a.spell4_id == spell4_id,
        a.phases == nil or phase in a.phases,
        do: {a.first_ms, a.every_ms}
  end

  test "Blade-Wind: each phase has one Lightning Strike at most, and veteran has none before the second",
       %{specs: specs} do
    normal = 17_160
    veteran = 33_405
    assert specs[normal].difficulty == "normal" and specs[veteran].difficulty == "veteran"

    assert cadence(specs, normal, 38_751, 1) == []
    assert cadence(specs, normal, 38_751, 2) == [{9_000, 4_000}]
    assert cadence(specs, normal, 38_751, 3) == [{6_000, 8_000}]
    assert cadence(specs, veteran, 38_751, 1) == []
    assert cadence(specs, veteran, 38_751, 2) == [{6_000, 5_800}]
    assert cadence(specs, veteran, 38_751, 3) == [{3_000, 10_000}]
  end

  test "Thunder Cross, Electrostatic Pulse, Torrent and Static Charge follow each difficulty's timings",
       %{specs: specs} do
    for {what, spell, phase, {normal, normal_ms}, {veteran, veteran_ms}} <- [
          {"Thunder Cross", 38_786, 1, {17_160, 12_000}, {33_405, 11_500}},
          {"Electrostatic Pulse", 39_074, 3, {17_160, 18_000}, {33_405, 8_500}},
          {"Torrent", 36_028, 1, {17_166, 16_000}, {32_703, 10_000}},
          {"Static Charge", 39_613, 1, {17_163, 12_000}, {33_406, 32_500}}
        ] do
      assert [{_, ^normal_ms}] = cadence(specs, normal, spell, phase), "#{what} on normal"
      assert [{_, ^veteran_ms}] = cadence(specs, veteran, spell, phase), "#{what} on veteran"
    end
  end
end
