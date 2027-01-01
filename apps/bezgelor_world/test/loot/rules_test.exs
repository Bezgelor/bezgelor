defmodule BezgelorWorld.Loot.RulesTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Loot.Rules

  @a 0x2000_0001
  @b 0x2000_0002
  @c 0x2000_0003
  @opts %{now: 1_000, round_robin_ffa_after_ms: 60_000, roll_time_ms: 60_000, master_ffa_after_ms: 120_000}

  test "the threshold splits the two rules; credits and solo players are free for all" do
    settings = %{loot_rule: 1, loot_rule_threshold: 2, loot_threshold: 3}
    assert Rules.rule_for(2, settings) == :round_robin
    assert Rules.rule_for(3, settings) == :need_before_greed
    assert Rules.rule_for(5, %{settings | loot_rule_threshold: 3}) == :master
    assert Rules.rule_for(:cash, settings) == :ffa
    assert Rules.rule_for(4, nil) == :ffa
    assert Rules.rule_for(1, %{settings | loot_rule: 0}) == :ffa
  end

  test "free for all: anyone in the party" do
    {e, 0} = Rules.open(:ffa, [@a, @b], @opts)
    assert e.state == :open and e.can_loot == MapSet.new([@a, @b])
  end

  test "personal: its owner alone, with no time limit, and no turn taken" do
    {e, 3} = Rules.open({:personal, @b}, [@a, @b, @c], Map.put(@opts, :round_robin, 3))
    assert e.state == :open and e.can_loot == MapSet.new([@b]) and e.owned_by == @b
    assert e.ffa_at == nil and e.master == nil
    # A drop of the group's rules belongs to nobody.
    assert {%{owned_by: nil}, _} = Rules.open(:round_robin, [@a, @b, @c], @opts)
  end

  test "round robin: members take turns, then it is free for all" do
    {e1, 1} = Rules.open(:round_robin, [@a, @b, @c], Map.put(@opts, :round_robin, 0))
    {e2, 2} = Rules.open(:round_robin, [@a, @b, @c], Map.put(@opts, :round_robin, 1))
    {e4, 4} = Rules.open(:round_robin, [@a, @b, @c], Map.put(@opts, :round_robin, 3))
    assert e1.can_loot == MapSet.new([@a])
    assert e2.can_loot == MapSet.new([@b])
    assert e4.can_loot == MapSet.new([@a])
    assert e1.ffa_at == 61_000
  end

  test "need before greed: need beats greed, then the higher roll; passes and leavers don't win" do
    {e, _} = Rules.open(:need_before_greed, [@a, @b, @c], @opts)
    assert e.state == :rolling and e.roll_deadline == 61_000

    {:ok, e, :greed} = Rules.choose(e, @a, :greed, true, fn -> 0.99 end)
    assert {:error, :already_rolled} = Rules.choose(e, @a, :need, true, fn -> 0.5 end)
    {:ok, e, :need} = Rules.choose(e, @b, :need, true, fn -> 0.01 end)
    refute Rules.rolls_complete?(e)
    e = Rules.remove_roller(e, @c)
    assert Rules.rolls_complete?(e)

    {winner, rolls} = Rules.decide(e, fn -> 0.0 end)
    assert winner == @b
    assert {@a, :greed, 100} in rolls
    assert {@b, :need, 2} in rolls
    assert {@c, :pass, 0} in rolls
  end

  test "need is greed for a class that can't use the item; strangers can't roll" do
    {e, _} = Rules.open(:need_before_greed, [@a, @b], @opts)
    assert {:ok, _e, :greed} = Rules.choose(e, @a, :need, false, fn -> 0.5 end)
    assert {:error, :not_a_roller} = Rules.choose(e, @c, :need, true, fn -> 0.5 end)
  end

  test "everyone passing leaves no winner; a tie is drawn" do
    {e, _} = Rules.open(:need_before_greed, [@a, @b], @opts)
    {:ok, e, _} = Rules.choose(e, @a, :pass, true, fn -> 0.5 end)
    {:ok, e, _} = Rules.choose(e, @b, :pass, true, fn -> 0.5 end)
    assert {nil, _} = Rules.decide(e, fn -> 0.5 end)

    {e, _} = Rules.open(:need_before_greed, [@a, @b], @opts)
    {:ok, e, _} = Rules.choose(e, @a, :greed, true, fn -> 0.5 end)
    {:ok, e, _} = Rules.choose(e, @b, :greed, true, fn -> 0.5 end)
    assert {@a, _} = Rules.decide(e, fn -> 0.1 end)
    assert {@b, _} = Rules.decide(e, fn -> 0.9 end)
  end

  test "master loot needs the master in the party, else it is free for all" do
    {e, _} = Rules.open(:master, [@a, @b], Map.put(@opts, :master, @a))
    assert e.state == :master and e.master == @a and e.can_loot == MapSet.new() and e.ffa_at == 121_000

    {e, _} = Rules.open(:master, [@a, @b], Map.put(@opts, :master, @c))
    assert e.state == :open
  end
end
