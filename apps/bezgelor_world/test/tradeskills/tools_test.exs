defmodule BezgelorWorld.Harvest.ToolsTest do
  @moduledoc """
  Gathering tools: which items they are, their tiers from their power level,
  and the tool a node needs (with the zone flow in zone_harvest_test).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Harvest.Tools

  # Novice's / Apprentice's / Expert's Laser Pickaxe, Novice's Relic Blaster and Laser Chainsaw, the Multi-Tool
  @novice_pickaxe 12_631
  @apprentice_pickaxe 19_023
  @expert_pickaxe 19_026
  @relic_blaster 17_978
  @chainsaw 16_051
  @multi_tool 81_893

  @mining 13
  @survivalist 15
  @relic_hunter 18
  @farmer 20

  describe "pure rules" do
    test "tool item types and the tradeskills that need one" do
      for t <- [201, 272, 273, 538], do: assert(Tools.tool_type?(t))
      refute Tools.tool_type?(218)
      for ts <- [@mining, @survivalist, @relic_hunter], do: assert(Tools.needs_tool?(ts))
      refute Tools.needs_tool?(@farmer)
      refute Tools.needs_tool?(nil)
    end

    test "tiers follow the power level; tools match their tradeskill, the Multi-Tool every one" do
      assert Enum.map([@novice_pickaxe, @apprentice_pickaxe, @expert_pickaxe], &Tools.tier/1) == [1, 2, 5]
      assert Tools.tier(@multi_tool) == 5
      assert Tools.tier(26_828) == 0
      assert Tools.matches?(@novice_pickaxe, @mining)
      refute Tools.matches?(@novice_pickaxe, @relic_hunter)
      assert Tools.matches?(@relic_blaster, @relic_hunter)
      assert Tools.matches?(@chainsaw, @survivalist)
      for ts <- [@mining, @survivalist, @relic_hunter], do: assert(Tools.matches?(@multi_tool, ts))
      refute Tools.matches?(14_426, @mining)
    end

    test "what a node allows: no tool, the wrong tool, a weak tool, a good one" do
      iron = %{tradeskill_id: @mining, tier: 1}
      titanium = %{tradeskill_id: @mining, tier: 2}
      assert Tools.check(nil, nil) == :ok
      assert Tools.check(iron, nil) == {:error, :no_tool}
      assert Tools.check(iron, @relic_blaster) == {:error, :no_tool}
      assert Tools.check(iron, @novice_pickaxe) == :ok
      assert Tools.check(titanium, @novice_pickaxe) == {:error, :tool_tier}
      assert Tools.check(titanium, @apprentice_pickaxe) == :ok
      assert Tools.check(%{tradeskill_id: @mining, tier: 5}, @multi_tool) == :ok
      # farming needs none
      assert Tools.check(%{tradeskill_id: @farmer, tier: 1}, nil) == :ok
    end

    test "the channel a press casts: the tool's own, the Multi-Tool's by the node's tradeskill (#3226)" do
      assert Tools.gathering_spell(@novice_pickaxe, @mining) == 42_389
      assert Tools.gathering_spell(@expert_pickaxe, @mining) == 42_393
      assert Tools.gathering_spell(@chainsaw, @survivalist) == 42_394
      assert Tools.gathering_spell(@relic_blaster, @relic_hunter) == 35_736

      assert for(
               ts <- [@mining, @survivalist, @relic_hunter],
               do: Tools.gathering_spell(@multi_tool, ts)
             ) ==
               [82_522, 82_520, 82_526]

      # The channels its activate spell proxies, in the client's rows.
      proxied =
        for %{effectType: 26, dataBits00: id} <- BezgelorData.Store.get_spell4_effects(82_517),
            do: id

      assert Enum.sort(proxied) == [82_520, 82_522, 82_526]
      for id <- [82_517 | proxied], do: assert(Tools.tool_spell?(id))

      assert Tools.gathering_spell(@novice_pickaxe, @relic_hunter) == nil
      assert Tools.gathering_spell(@multi_tool, @farmer) == nil
      assert Tools.gathering_spell(@multi_tool, nil) == nil
      assert Tools.gathering_spell(nil, @mining) == nil
    end

    test "what a hit may break: tier 1 with anything, above it the tool of that tier (#2990)" do
      iron = %{tradeskill_id: @mining, tier: 1}
      titanium = %{tradeskill_id: @mining, tier: 2}

      for tool <- [nil, @relic_blaster, @novice_pickaxe, 26_828],
          do: assert(Tools.hit_check(iron, tool) == :ok)

      # Refused as a press is, and for the same reason.
      for {tool, reason} <- [
            {nil, :no_tool},
            {@relic_blaster, :no_tool},
            {@novice_pickaxe, :tool_tier},
            {26_828, :tool_tier}
          ] do
        assert Tools.hit_check(titanium, tool) == {:error, reason}
        assert Tools.check(titanium, tool) == {:error, reason}
      end

      for tool <- [@apprentice_pickaxe, @expert_pickaxe, @multi_tool],
          do: assert(Tools.hit_check(titanium, tool) == :ok)

      # Farming has no tools, and a quest object no tradeskill.
      assert Tools.hit_check(%{tradeskill_id: @farmer, tier: 3}, nil) == :ok
      assert Tools.hit_check(%{tradeskill_id: nil, tier: nil}, nil) == :ok
      assert Tools.hit_check(nil, nil) == :ok
    end

    test "the equipped tool is the one in the Tool slot (6)" do
      assert Tools.equipped_tool([%{slot: 3, item_id: 1}, %{slot: 6, item_id: @novice_pickaxe}]) == @novice_pickaxe
      assert Tools.equipped_tool([%{slot: 3, item_id: 1}]) == nil
    end
  end
end
