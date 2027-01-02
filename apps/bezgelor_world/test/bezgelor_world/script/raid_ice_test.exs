defmodule BezgelorWorld.Script.RaidIceTest do
  @moduledoc """
  Ice of the Deep Freeze Survival Process (Datascape): a block the group can break, and the cold that goes with it.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.RaidAttackCase

  @sturdy BezgelorWorld.RaidAttackCase.sturdy()
  # The Deep Freeze Survival Process (Datascape), its Ice and the block it holds a player in ("Water Room - Tether Unit").
  @yeti 48_365
  @ice 48_539
  @block 50_331

  describe "Ice (the Deep Freeze Survival Process, Datascape)" do
    # A hit of the cold is 15 % of the health of whom it holds, one a second for 15 s, for as long as they are held
    # (Prerequisite 13428).
    @cold 5_000_000..16_000_000

    defp iced do
      {zone, yeti, player, args} = fight(@yeti)
      use_ability(zone, yeti, args, @ice)
      aura = eventually(fn -> held(zone, player) end, 5_000)
      assert aura, "the player was never held: #{inspect(script_errors(zone), limit: 3)}"
      {zone, yeti, player, aura}
    end

    test "a block of ice stands where the player is, and holds them" do
      {zone, yeti, player, aura} = iced()
      assert [block] = creatures_of(zone, @block, {0.0, 0.0, 8.0}, 2.0)
      assert aura.tether.anchor_id == block.entity.guid
      refute aura.tether.anchor_id == yeti
      refute get_in(block, [Access.key(:script_flags, %{}), :invulnerable])
      assert block.entity.health in 50_000..500_000
      heal(zone, player)
    end

    test "the block broken by another player, the held one is free and the cold ends at once" do
      {zone, yeti, player, _aura} = iced()
      friend = enter(zone, connection(), id: 7_702, position: {3.0, 0.0, 8.0}, character: [level: 50])
      :ok = Instance.update_entity(zone, friend, &%{&1 | health: @sturdy, max_health: @sturdy})
      {:ok, :damaged, _} = damage(zone, yeti, friend, 1)
      before = losses(zone, player, 2_500)
      assert length(before) in 1..4 and Enum.all?(before, &(&1 in @cold)), "the cold before: #{inspect(before)}"

      [block] = creatures_of(zone, @block, {0.0, 0.0, 8.0}, 2.0)
      assert {:ok, :killed, _} = damage(zone, block.entity.guid, friend, block.entity.health + 1)
      assert eventually(fn -> held(zone, player) == nil end, 1_000), "still held"
      assert eventually(fn -> not Enum.any?(auras(zone, player), &(&1.spell4_id == @ice)) end, 1_000), "the cold stays"
      heal(zone, player)
      assert losses(zone, player, 4_000) == []
      assert script_errors(zone) == []
    end

    test "the block left standing, the cold goes on for its 15 s, and is over with the hold" do
      {zone, _yeti, player, _aura} = iced()
      all = losses(zone, player, 13_000)
      assert length(all) in 12..14 and Enum.all?(all, &(&1 in @cold)), "in 13 s: #{inspect(all)}"
      assert held(zone, player), "let go before its time"
      assert eventually(fn -> held(zone, player) == nil end, 4_000), "held for longer than 15 s"
      assert eventually(fn -> creatures_of(zone, @block, {0.0, 0.0, 8.0}, 5.0) == [] end, 2_000), "the block stays"
      Process.sleep(500)
      heal(zone, player)
      assert losses(zone, player, 3_000) == []
      assert script_errors(zone) == []
    end
  end
end
