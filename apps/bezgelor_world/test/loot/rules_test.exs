defmodule BezgelorWorld.Loot.RulesTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Loot.Rules

  @a 0x2000_0001
  @b 0x2000_0002
  @c 0x2000_0003
  # `rand` draws the first of those it is asked to draw from.
  @opts %{
    now: 1_000,
    round_robin_ffa_after_ms: 60_000,
    roll_time_ms: 60_000,
    master_ffa_after_ms: 120_000,
    rand: &__MODULE__.first/0
  }

  def first, do: 0.0

  test "the threshold splits the two rules; credits and solo players are free for all" do
    settings = %{loot_rule: 1, loot_rule_threshold: 2, loot_threshold: 3}
    assert Rules.rule_for(2, settings) == :round_robin
    assert Rules.rule_for(3, settings) == :need_before_greed
    assert Rules.rule_for(5, %{settings | loot_rule_threshold: 3}) == :master
    assert Rules.rule_for(:cash, settings) == :ffa
    assert Rules.rule_for(4, nil) == :ffa
    assert Rules.rule_for(1, %{settings | loot_rule: 0}) == :ffa
    # Settings that name no rule are a new group's: in turn below the threshold (#1167).
    assert Rules.rule_for(1, %{}) == :round_robin
    assert Rules.rule_for(3, %{}) == :need_before_greed
  end

  test "free for all: anyone in the party" do
    {e, []} = Rules.open(:ffa, [@a, @b], @opts)
    assert e.state == :open and e.can_loot == MapSet.new([@a, @b])
  end

  test "personal: its owner alone, with no time limit, and no turn taken" do
    {e, [@a]} = Rules.open({:personal, @b}, [@a, @b, @c], Map.put(@opts, :round_robin, [@a]))
    assert e.state == :open and e.can_loot == MapSet.new([@b]) and e.owned_by == @b
    assert e.ffa_at == nil and e.master == nil
    # A drop of the group's rules belongs to nobody.
    assert {%{owned_by: nil}, _} = Rules.open(:round_robin, [@a, @b, @c], @opts)
  end

  test "round robin: members take turns, then it is free for all" do
    {e1, turns} = Rules.open(:round_robin, [@a, @b, @c], @opts)
    {e2, turns} = Rules.open(:round_robin, [@a, @b, @c], Map.put(@opts, :round_robin, turns))
    {e3, turns} = Rules.open(:round_robin, [@a, @b, @c], Map.put(@opts, :round_robin, turns))
    {e4, turns} = Rules.open(:round_robin, [@a, @b, @c], Map.put(@opts, :round_robin, turns))
    assert e1.can_loot == MapSet.new([@a])
    assert e2.can_loot == MapSet.new([@b])
    assert e3.can_loot == MapSet.new([@c])
    assert e4.can_loot == MapSet.new([@a])
    assert e1.ffa_at == 61_000
    # Each member is in the list once, the latest turn first.
    assert turns == [@a, @c, @b]
  end

  # The owners of one round robin drop for each party in `parties`, one after the other.
  defp owners(parties, turns \\ []) do
    {owners, _turns} =
      Enum.map_reduce(parties, turns, fn members, turns ->
        {e, turns} = Rules.open(:round_robin, members, Map.put(@opts, :round_robin, turns))
        assert [owner] = MapSet.to_list(e.can_loot)
        {owner, turns}
      end)

    owners
  end

  test "round robin: ten drops for three members are 4, 3 and 3" do
    got = owners(List.duplicate([@a, @b, @c], 10))
    assert Enum.frequencies(got) == %{@a => 4, @b => 3, @c => 3}
  end

  test "round robin: an absent member leaves no gap and comes next on returning, once" do
    all = [@a, @b, @c]
    got = owners([all, all, all, [@a, @b], [@a, @b], [@a, @b], all, all, all, all])
    assert got == [@a, @b, @c, @a, @b, @a, @c, @b, @a, @c]
  end

  test "round robin: one who leaves is passed over, one who joins has the next turn" do
    d = 0x2000_0004

    got =
      owners([
        [@a, @b, @c],
        [@a, @b, @c],
        [@a, @c],
        [@a, @c],
        [@a, @c, d],
        [@a, @c, d],
        [@a, @c, d],
        [@a, @c, d]
      ])

    assert got == [@a, @b, @c, @a, d, @c, @a, d]
  end

  test "round robin: who starts is drawn, and then every member has a turn before anyone has two" do
    round = fn draw ->
      {owners, _} =
        Enum.map_reduce(1..6, [], fn _, turns ->
          opts = Map.merge(@opts, %{round_robin: turns, rand: fn -> draw end})
          {e, turns} = Rules.open(:round_robin, [@a, @b, @c], opts)
          {hd(MapSet.to_list(e.can_loot)), turns}
        end)

      owners
    end

    assert Enum.map([0.0, 0.5, 0.99], &hd(round.(&1))) == [@a, @b, @c]

    for draw <- [0.0, 0.5, 0.99] do
      {first, second} = Enum.split(round.(draw), 3)
      assert Enum.sort(first) == [@a, @b, @c] and second == first
    end
  end

  test "round robin: the other rules leave the turns as they are" do
    opts = Map.merge(@opts, %{round_robin: [@a], master: @a})

    for rule <- [:ffa, :need_before_greed, :master],
        do: assert({_, [@a]} = Rules.open(rule, [@a, @b], opts))
  end

  test "round robin: the number a zone kept before the turns were a list is nobody's turn" do
    assert owners([[@a, @b], [@a, @b]], 7) == [@a, @b]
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

  test "one member alone rolls against nobody and waits for no master" do
    for rule <- [:need_before_greed, :master] do
      {e, [@b]} = Rules.open(rule, [@a], Map.merge(@opts, %{master: @a, round_robin: [@b]}))
      assert %{rule: :ffa, state: :open, roll_deadline: nil, master: nil} = e
      assert e.can_loot == MapSet.new([@a])
    end

    assert {%{state: :rolling}, _} = Rules.open(:need_before_greed, [@a, @b], @opts)
    assert {%{rule: :round_robin}, [@a]} = Rules.open(:round_robin, [@a], @opts)
  end

  test "master loot needs the master in the party, else it is free for all" do
    {e, _} = Rules.open(:master, [@a, @b], Map.put(@opts, :master, @a))
    assert e.state == :master and e.master == @a and e.can_loot == MapSet.new() and e.ffa_at == 121_000

    {e, _} = Rules.open(:master, [@a, @b], Map.put(@opts, :master, @c))
    assert e.state == :open
  end
end
