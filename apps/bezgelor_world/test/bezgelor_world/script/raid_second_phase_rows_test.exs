defmodule BezgelorWorld.Script.RaidSecondPhaseRowsTest do
  @moduledoc """
  Attacks of Laveka's fight (Redmoon Terror) with a row for each of its two phases: those of the phase we run land, alone.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.RaidAttackCase

  describe "Necrotic Breath (the Risen Titan, Redmoon Terror) and the other rows with a second phase" do
    @titan 72_773
    @breath 75_600

    # `{spell, the rows of the phase we run, the rows of the other}`
    for {name, rows, others} <- [
          {"Necrotic Breath", [224_923, 224_924], [225_220]},
          {"the skeletons' stroke from the left", [224_675], [225_225]},
          {"the skeletons' stroke from the right", [225_226], [225_227]},
          {"Soulfire", [224_590, 224_593, 224_594, 224_595, 224_596, 224_597, 224_598], [229_802]}
        ] do
      test "#{name}: the rows of the phase we run land, those of the other do not" do
        for row <- unquote(rows), do: assert(lands?(row, creature(@titan), target(%{world_id: 3_032})), "row #{row} is gone")
        for row <- unquote(others), do: refute(lands?(row, creature(@titan), target(%{world_id: 3_032})), "row #{row} lands")
      end
    end

    # The shared row alone is 140,000.
    test "one breath of the Titan costs its own hit and the bomb it leaves, not the shared one on top" do
      {zone, titan, player, args} = fight(@titan)
      use_ability(zone, titan, args, @breath)
      lost = Enum.sum(losses(zone, player, 5_000))
      assert lost > 5_000, "it hits nobody"
      assert lost < 100_000, "both phases' rows: #{lost}"
      assert script_errors(zone) == []
    end
  end
end
