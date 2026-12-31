defmodule BezgelorData.PrimalMatrixTest do
  @moduledoc "The Primal Matrix's rules, on the client's own board."
  use ExUnit.Case, async: true

  alias BezgelorData.PrimalMatrix

  @warrior 1
  # The board around the starter node (1): 1 - 2 - 3, 1 - 6 - 8 - 13 - 12 - 11 - 18 (the Warrior's
  # Atomic Slash, one of its three nodes: 18, 28, 38). Nodes 11, 12 and 13 can be bought three times.
  @to_ability [{1, 1}, {6, 1}, {8, 1}, {13, 1}, {12, 1}, {11, 1}, {18, 1}]
  @atomic_slash 63026
  @center 7

  test "120 nodes can be bought, 444 times in all, and the starter node opens the board" do
    nodes = PrimalMatrix.nodes()
    assert length(nodes) == 120
    assert nodes |> Enum.map(& &1.maxAllocations) |> Enum.sum() == 444

    # Crimson, 5000
    assert PrimalMatrix.add(%{}, [{1, 1}]) == {:ok, %{1 => 1}, %{15 => 5000}}

    for %{id: id} <- nodes,
        id != 1,
        do: assert(PrimalMatrix.add(%{}, [{id, 1}]) == {:error, :node_locked})
  end

  test "a save may open nodes one through another, in any order, and pays for each" do
    assert {:ok, bought, cost} = PrimalMatrix.add(%{}, @to_ability)
    assert bought == Map.new(@to_ability)
    assert PrimalMatrix.add(%{}, Enum.reverse(@to_ability)) == {:ok, bought, cost}
    assert cost == %{15 => 12_500, 16 => 12_500, 17 => 7_500, 18 => 12_500}

    # A gap in the way: the nodes behind it stay shut.
    assert PrimalMatrix.add(%{}, List.delete(@to_ability, {8, 1})) == {:error, :node_locked}
  end

  test "a node is bought up to its count, over one save or several" do
    {:ok, bought, _} = PrimalMatrix.add(%{}, @to_ability)
    assert {:ok, %{11 => 3}, %{16 => 15_000}} = PrimalMatrix.add(bought, [{11, 2}])
    assert PrimalMatrix.add(bought, [{11, 3}]) == {:error, :node_full}
    assert PrimalMatrix.add(bought, [{11, 2}, {11, 1}]) == {:error, :node_full}
    assert PrimalMatrix.add(bought, [{1, 1}]) == {:error, :node_full}
  end

  test "what is no purchase is refused" do
    assert PrimalMatrix.add(%{}, []) == {:error, :empty}
    assert PrimalMatrix.add(%{}, [{1, 0}]) == {:error, :invalid_count}
    assert PrimalMatrix.add(%{}, [{0, 1}]) == {:error, :unknown_node}
    # the middle of a cluster is only drawn
    refute Enum.any?(PrimalMatrix.nodes(), &(&1.id == @center))
    assert PrimalMatrix.add(%{1 => 1}, [{@center, 1}]) == {:error, :unknown_node}
  end

  test "the rewards add up, once per purchase" do
    # Node 1: Tenacity rating 30, 25 health and Heroism 25 (properties 168, 7 and 153); node 8: an AMP point.
    assert PrimalMatrix.rewards(@warrior, %{}) == %{properties: %{}, tier_points: 0, amp_power: 0}

    assert PrimalMatrix.rewards(@warrior, %{1 => 1}).properties == %{
             168 => 30.0,
             7 => 25.0,
             153 => 25.0
           }

    assert %{amp_power: 1, tier_points: 0} = PrimalMatrix.rewards(@warrior, %{8 => 1})
    assert %{amp_power: 0, tier_points: 1} = PrimalMatrix.rewards(@warrior, %{10 => 1})

    assert PrimalMatrix.rewards(@warrior, %{13 => 3}).properties == %{
             168 => 90.0,
             7 => 120.0,
             153 => 75.0
           }

    full = Map.new(PrimalMatrix.nodes(), &{&1.id, &1.maxAllocations})

    for class <- [1, 2, 3, 4, 5, 7],
        do: assert(%{amp_power: 9, tier_points: 9} = PrimalMatrix.rewards(class, full))
  end

  test "one of its three nodes opens an ability, two its tiers to 5, all three the rest" do
    open = fn nodes ->
      for tier <- 1..9,
          PrimalMatrix.tier_open?(@warrior, @atomic_slash, tier, Map.new(nodes, &{&1, 1})),
          do: tier
    end

    assert open.([]) == []
    for node <- [18, 28, 38], do: assert(open.([node]) == [1])
    for pair <- [[18, 28], [18, 38], [28, 38]], do: assert(open.(pair) == [1, 2, 3, 4, 5])
    assert open.([18, 28, 38]) == Enum.to_list(1..9)
  end

  test "every class has two abilities behind the board" do
    for class <- [1, 2, 3, 4, 5, 7] do
      gated =
        for row <- BezgelorData.Store.get_class_spell_levels(class),
            PrimalMatrix.gate(row.prerequisiteId, %{}) == false,
            uniq: true,
            do: base(row.spell4Id)

      assert length(gated) == 2, "class #{class}: #{inspect(gated)}"
    end
  end

  test "saved nodes are read with the keys JSON gives them" do
    assert PrimalMatrix.allocations(%{primal_matrix: %{"1" => 1, "13" => 2}}) == %{
             1 => 1,
             13 => 2
           }

    assert PrimalMatrix.allocations(%{primal_matrix: %{1 => 1}}) == %{1 => 1}
    assert PrimalMatrix.allocations(%{name: "no board"}) == %{}
  end

  defp base(spell4_id) do
    {:ok, %{base_spell_id: base}} = BezgelorData.Store.get(:spells, spell4_id)
    base
  end
end
